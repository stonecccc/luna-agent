import CoreLocation
import Foundation
import Observation

// MARK: - 本地按天高精度轨迹持久化存储（保留最近 60 天，单日上限保护防膨胀）

@MainActor
@Observable
final class LunaLocationTrackStore {
    static let shared = LunaLocationTrackStore()

    private(set) var availableDayKeys: [String] = []
    private(set) var todayPointCount: Int = 0
    private(set) var todayDistanceKm: Double = 0
    private(set) var lastSavedAt: Date? = nil
    private(set) var isLoadingRemoteDay: Bool = false
    private(set) var remoteLoadedDayKeys: Set<String> = []

    private var cache: [String: LunaDailyLocationTrack] = [:]
    private var remoteCache: [String: LunaDailyLocationTrack] = [:]
    private let maxPointsPerDay = 6000
    private var pendingSaveTask: Task<Void, Never>? = nil
    private var dirtyDayKeys: Set<String> = []

    private var tracksDirectoryURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LunaLocationTracks", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {
        reloadAvailableDays()
        let todayTrack = track(for: LunaContextManager.dayKey(for: Date()))
        todayPointCount = todayTrack.points.count
        todayDistanceKm = todayTrack.totalDistanceKm
    }

    func track(for dayKey: String) -> LunaDailyLocationTrack {
        if let cached = cache[dayKey] { return cached }
        if let data = try? Data(contentsOf: fileURL(for: dayKey)),
           let decoded = try? LunaJSON.decoder.decode(LunaDailyLocationTrack.self, from: data) {
            cache[dayKey] = decoded
            return decoded
        }
        return LunaDailyLocationTrack(dayKey: dayKey, updatedAt: Date(), points: [])
    }

    func effectiveTrack(for dayKey: String, fallbackFootprints: [LunaLocationPoint]) -> LunaDailyLocationTrack {
        let stored = track(for: dayKey)
        if !stored.points.isEmpty { return stored }
        if let remote = remoteCache[dayKey], !remote.points.isEmpty { return remote }
        guard dayKey == LunaContextManager.dayKey(for: Date()), !fallbackFootprints.isEmpty else { return stored }
        let mapped = fallbackFootprints.map {
            LunaTrackPoint(id: $0.id, timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                           horizontalAccuracy: 50, placeName: $0.shortDisplay)
        }
        return LunaDailyLocationTrack(dayKey: dayKey, updatedAt: Date(), points: mapped)
    }

    func isDayFromRemoteArchive(_ dayKey: String) -> Bool {
        track(for: dayKey).points.isEmpty && (remoteCache[dayKey]?.points.isEmpty == false)
    }

    func loadRemoteTrackIfNeeded(for dayKey: String, force: Bool = false) async {
        guard force || (track(for: dayKey).points.isEmpty && remoteCache[dayKey] == nil) else { return }
        isLoadingRemoteDay = true
        defer { isLoadingRemoteDay = false }
        if let remote = await LunaAssistantArchiveSyncService.shared.fetchRemoteLocationTrack(dayKey: dayKey, forceRefresh: force), !remote.points.isEmpty {
            remoteCache[dayKey] = remote
            remoteLoadedDayKeys.insert(dayKey)
            if dayKey == LunaContextManager.dayKey(for: Date()) {
                let local = track(for: dayKey)
                todayPointCount = max(local.points.count, remote.points.count)
                todayDistanceKm = max(local.totalDistanceKm, remote.totalDistanceKm)
            }
        }
    }

    @discardableResult
    func appendLocation(_ location: CLLocation, placeName: String? = nil) -> Bool {
        let dayKey = LunaContextManager.dayKey(for: location.timestamp)
        var daily = track(for: dayKey)
        let cleanPlace = placeName?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard LunaTrackPointFilter.shouldAccept(candidate: location, lastAccepted: daily.points.last) else {
            if let place = cleanPlace, !place.isEmpty, var last = daily.points.last, (last.placeName ?? "").isEmpty {
                last.placeName = place
                daily.points[daily.points.count - 1] = last
                daily.updatedAt = Date(); cache[dayKey] = daily; scheduleSave(dayKey: dayKey)
            }
            return false
        }

        daily.points.append(LunaTrackPoint(
            timestamp: location.timestamp, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            horizontalAccuracy: location.horizontalAccuracy, speed: location.speed >= 0 ? location.speed : nil,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            placeName: (cleanPlace?.isEmpty == false) ? cleanPlace : nil
        ))
        if daily.points.count > maxPointsPerDay { daily.points = downsample(daily.points, targetCount: maxPointsPerDay - 500) }
        daily.updatedAt = Date(); cache[dayKey] = daily

        if !availableDayKeys.contains(dayKey) { availableDayKeys.append(dayKey); availableDayKeys.sort(by: >) }
        if dayKey == LunaContextManager.dayKey(for: Date()) {
            todayPointCount = daily.points.count
            todayDistanceKm = daily.totalDistanceKm
        }
        lastSavedAt = Date(); scheduleSave(dayKey: dayKey)
        return true
    }

    func attachPlaceName(_ placeName: String, near location: CLLocation) {
        let clean = placeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let dayKey = LunaContextManager.dayKey(for: location.timestamp)
        var daily = track(for: dayKey)
        guard let lastIdx = daily.points.indices.last, daily.points[lastIdx].clLocation.distance(from: location) <= 120 else { return }
        daily.points[lastIdx].placeName = clean
        daily.updatedAt = Date(); cache[dayKey] = daily; scheduleSave(dayKey: dayKey)
    }

    func reloadAvailableDays() {
        let files = (try? FileManager.default.contentsOfDirectory(at: tracksDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        availableDayKeys = files
            .filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0.count == 10 }
            .sorted(by: >)
    }

    func allLocalDayKeys() -> [String] { reloadAvailableDays(); return availableDayKeys }

    /// 安全清理铁律：仅清理早于 60 天且已获得服务端 syncedDates 落盘确认的本地轨迹文件
    @discardableResult
    func pruneSyncedDaysOlderThan(cutoffDayKey: String, confirmedDates: Set<String>) -> Int {
        guard !confirmedDates.isEmpty else { return 0 }
        flushDirtyTracks(); reloadAvailableDays()
        var removed = 0
        for key in availableDayKeys where key < cutoffDayKey && confirmedDates.contains(key) {
            if (try? FileManager.default.removeItem(at: fileURL(for: key))) != nil {
                cache.removeValue(forKey: key); removed += 1
            }
        }
        if removed > 0 { reloadAvailableDays() }
        return removed
    }

    private func fileURL(for dayKey: String) -> URL { tracksDirectoryURL.appendingPathComponent("\(dayKey).json") }

    private func scheduleSave(dayKey: String) {
        dirtyDayKeys.insert(dayKey)
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, !Task.isCancelled else { return }
            self.flushDirtyTracks()
        }
    }

    func flushDirtyTracks() {
        let keys = dirtyDayKeys; dirtyDayKeys.removeAll()
        for key in keys {
            if let track = cache[key], let data = try? LunaJSON.encoder.encode(track) {
                try? data.write(to: fileURL(for: key), options: .atomic)
            }
        }
    }

    private func downsample(_ points: [LunaTrackPoint], targetCount: Int) -> [LunaTrackPoint] {
        guard points.count > targetCount, targetCount >= 2 else { return points }
        let step = Double(points.count - 1) / Double(targetCount - 1)
        return (0..<targetCount).map { points[min(points.count - 1, Int((Double($0) * step).rounded()))] }
    }
}
