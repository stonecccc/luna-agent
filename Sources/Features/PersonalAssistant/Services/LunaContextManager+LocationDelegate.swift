import CoreLocation
import Foundation

extension LunaContextManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        #if os(iOS)
            let reduced = manager.accuracyAuthorization == .reducedAccuracy
        #else
            let reduced = false
        #endif
        Task { @MainActor in
            self.locationAuthStatus = status
            self.isReducedLocationAccuracy = !self.usesPhoneAsSingleSource && self.isLocationAuthorized && reduced
            if self.isLocationAuthorized {
                if self.isReducedLocationAccuracy {
                    self.lastStatusNote = "系统关闭了精确位置，定位可能偏移，点进轨迹地图可一键开启精确位置。"
                }
                self.syncContinuousTrackingState()
                self.startLocationFetch()
            } else if status == .denied || status == .restricted {
                self.syncContinuousTrackingState()
                self.stopLocationFallbackIfNeeded()
                self.isLocationRequesting = false
                self.lastStatusNote = "系统定位权限已关闭，点击位置栏可一键前往系统设置开启。"
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !locations.isEmpty else { return }
        let sorted = locations.sorted { $0.timestamp < $1.timestamp }
        Task { @MainActor in await self.handleLocationBatch(sorted, finishRequesting: true) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            if denied {
                self.refreshPermissionFlags()
                self.syncContinuousTrackingState()
                self.stopLocationFallbackIfNeeded()
                self.isLocationRequesting = false
                self.lastStatusNote = "系统定位权限已关闭，点击位置栏可一键前往系统设置开启。"
            } else if !self.isContinuousTrackingActive, !self.didTryUpdatingFallback, self.isLocationAuthorized {
                self.startShortUpdatingFallback()
            } else {
                self.finishLocationFailure()
            }
        }
    }

    func handleLocationBatch(_ locations: [CLLocation], finishRequesting: Bool = true) async {
        locations.forEach { LunaLocationTrackStore.shared.appendLocation($0) }
        guard let latest = LunaLocationAccuracyPolicy.selectBestCurrentLocation(
            from: locations,
            hasExistingLocation: snapshot.currentLocation != nil
        ) else {
            if finishRequesting, snapshot.currentLocation != nil {
                completeLocationRequestIndicator()
            }
            return
        }
        await handleNewLocation(latest, finishRequesting: finishRequesting)
    }

    private func completeLocationRequestIndicator() {
        if !isContinuousTrackingActive {
            stopLocationFallbackIfNeeded()
        } else {
            locationTimeoutTask?.cancel()
            locationTimeoutTask = nil
        }
        isLocationRequesting = false
        if !isReducedLocationAccuracy {
            lastStatusNote = nil
        }
    }

    private func shouldReverseGeocode(_ location: CLLocation) -> Bool {
        LunaLocationAccuracyPolicy.shouldReverseGeocode(
            newLocation: location,
            lastGeocodedLocation: lastGeocodedLocation,
            lastGeocodedAt: lastGeocodedAt,
            hasCity: !(snapshot.currentLocation?.city.isEmpty ?? true),
            isGeocodingInFlight: isGeocodingInFlight
        )
    }

    private func resolvePlaceFields(for location: CLLocation) async
        -> (city: String, sub: String, place: String, addr: String, tzId: String)
    {
        var city = snapshot.currentLocation?.city ?? ""
        var sub = snapshot.currentLocation?.subLocality ?? ""
        var place = snapshot.currentLocation?.placeName ?? ""
        var addr = snapshot.currentLocation?.formattedAddress ?? ""
        var tzId = snapshot.currentLocation?.timeZoneId ?? TimeZone.current.identifier
        guard shouldReverseGeocode(location) else {
            return (city, sub, place, addr, tzId)
        }
        isGeocodingInFlight = true
        defer { isGeocodingInFlight = false }
        // CLGeocoder 在中国大陆原生对接高德，直接传 WGS-84 原始定位，严禁先转 GCJ-02
        if let pm = await (try? geocoder.reverseGeocodeLocation(location))?.first {
            city = pm.locality ?? pm.administrativeArea ?? ""
            sub = pm.subLocality ?? ""
            place = pm.name ?? pm.thoroughfare ?? ""
            var dedup: [String] = []
            let parts = [pm.administrativeArea, pm.locality, pm.subLocality, pm.thoroughfare, pm.subThoroughfare]
            for raw in parts.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
                where !raw.isEmpty && !dedup.contains(raw)
            {
                dedup.append(raw)
            }
            addr = dedup.joined(separator: " ")
            if let tz = pm.timeZone { tzId = tz.identifier }
            lastGeocodedLocation = location
            lastGeocodedAt = Date()
        }
        return (city, sub, place, addr, tzId)
    }

    private func handleNewLocation(_ location: CLLocation, finishRequesting: Bool = true) async {
        if finishRequesting {
            completeLocationRequestIndicator()
        }
        let resolved = await resolvePlaceFields(for: location)
        let formattedAddress = resolved.addr.isEmpty
            ? String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
            : resolved.addr
        let point = LunaLocationPoint(
            timestamp: location.timestamp,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            city: resolved.city,
            subLocality: resolved.sub,
            placeName: resolved.place,
            formattedAddress: formattedAddress,
            timeZoneId: resolved.tzId
        )
        if !point.shortDisplay.isEmpty {
            LunaLocationTrackStore.shared.attachPlaceName(point.shortDisplay, near: location)
        }
        snapshot.currentLocation = point
        if !resolved.city.isEmpty {
            let home = snapshot.homeCity.replacingOccurrences(of: "市", with: "")
            let current = resolved.city.replacingOccurrences(of: "市", with: "")
            snapshot.isAwayFromHome = !home.isEmpty && !current.isEmpty && home != current
        }
        let todayKey = Self.dayKey(for: Date())
        if snapshot.dayKey != todayKey {
            snapshot.dayKey = todayKey
            snapshot.todayFootprints = []
        }
        let shouldAppendFootprint = snapshot.todayFootprints.last.map {
            location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) > 120
                || $0.shortDisplay != point.shortDisplay
        } ?? true
        if shouldAppendFootprint {
            snapshot.todayFootprints.append(point)
            if snapshot.todayFootprints.count > 60 {
                snapshot.todayFootprints = Array(snapshot.todayFootprints.suffix(60))
            }
        }
        let now = Date()
        snapshot.locationUpdatedAt = now
        snapshot.updatedAt = now
        persistSnapshot()
    }
}
