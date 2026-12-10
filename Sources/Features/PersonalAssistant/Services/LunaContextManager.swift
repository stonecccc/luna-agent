import CoreLocation
#if canImport(CoreMotion)
import CoreMotion
#endif
import EventKit
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 全场景情境感知数据模型

struct LunaLocationPoint: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString; var timestamp: Date; var latitude: Double; var longitude: Double
    var city: String; var subLocality: String; var placeName: String; var formattedAddress: String; var timeZoneId: String
    var shortDisplay: String {
        var dedup: [String] = []
        for p in [city, subLocality, placeName].map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !p.isEmpty && !dedup.contains(p) { dedup.append(p) }
        return dedup.isEmpty ? String(format: "%.4f, %.4f", latitude, longitude) : dedup.joined(separator: " · ")
    }
}

struct LunaCalendarEventItem: Codable, Identifiable, Equatable {
    var id: String; var title: String; var startDate: Date; var endDate: Date
    var isAllDay: Bool; var location: String; var notes: String; var calendarName: String
}

struct LunaReminderItem: Codable, Identifiable, Equatable {
    var id: String; var title: String; var dueDate: Date?; var isCompleted: Bool; var listName: String
}

enum LunaTravelKind: String, Codable, Equatable {
    case flight = "航班", train = "高铁/列车"
    var icon: String { self == .flight ? "airplane" : "tram.fill" }
}

struct LunaTravelItem: Codable, Identifiable, Equatable {
    var id: String; var kind: LunaTravelKind; var code: String; var title: String
    var startDate: Date; var endDate: Date; var location: String
    var terminalOrStation: String; var routeHint: String; var rawNotes: String

    var countdownText: String {
        let d = startDate.timeIntervalSinceNow
        if d < -3600 { return "已结束" }
        if d < 0 { return "进行中/已起飞" }
        if d < 3600 { return "\(max(1, Int(d / 60))) 分钟后出发" }
        if d < 86400 { let h = Int(d / 3600), m = Int(d.truncatingRemainder(dividingBy: 3600) / 60); return m > 0 ? "\(h) 小时 \(m) 分后" : "\(h) 小时后" }
        return "\(Int(d / 86400)) 天后"
    }
}

struct LunaContextSnapshot: Codable, Equatable {
    var updatedAt: Date = Date(); var dayKey: String = ""
    var currentLocation: LunaLocationPoint?; var locationUpdatedAt: Date? = nil
    var homeCity: String = "北京市"; var isAwayFromHome: Bool = false; var todayFootprints: [LunaLocationPoint] = []
    var motionActivityLabel: String = "暂无"; var motionUpdatedAt: Date?
    var todayEvents: [LunaCalendarEventItem] = []; var upcomingEvents: [LunaCalendarEventItem] = []; var recentPastEvents: [LunaCalendarEventItem] = []
    var travelItems: [LunaTravelItem] = []; var pendingReminders: [LunaReminderItem] = []
    var calendarUpdatedAt: Date? = nil; var remindersUpdatedAt: Date? = nil
    var batteryPct: Int?; var batteryStateLabel: String = ""
    var locationOrMotionUpdatedAt: Date? { [locationUpdatedAt, motionUpdatedAt].compactMap { $0 }.max() }
    var calendarOrRemindersUpdatedAt: Date? { [calendarUpdatedAt, remindersUpdatedAt].compactMap { $0 }.max() }
    var contextUpdatedAt: Date? { [locationUpdatedAt, motionUpdatedAt, calendarUpdatedAt, remindersUpdatedAt].compactMap { $0 }.max() }
}

/// 跨端情境同步信封（手机采集位置与日历作为唯一主源，同步至 Mac 只读展示）
struct LunaContextCrossDeviceEnvelope: Codable, Equatable, Sendable {
    var snapshot: LunaContextSnapshot
    var sourceDeviceName: String
    var syncedAt: Date

    init(snapshot: LunaContextSnapshot, sourceDeviceName: String = "你的 iPhone", syncedAt: Date = Date(), compactLimit: Bool = true) {
        var trimmed = snapshot
        if compactLimit {
            let cfg = LunaUIConfigStore.shared.current.assistant
            trimmed.todayFootprints = Array(snapshot.todayFootprints.suffix(24))
            trimmed.todayEvents = snapshot.todayEvents.prefix(cfg.contextTodayEventsLimit).map { Self.trimEvent($0) }
            trimmed.upcomingEvents = snapshot.upcomingEvents.prefix(cfg.contextUpcomingEventsLimit).map { Self.trimEvent($0) }
            trimmed.recentPastEvents = snapshot.recentPastEvents.suffix(10).map { Self.trimEvent($0) }
            trimmed.travelItems = snapshot.travelItems.prefix(cfg.contextTravelLimit).map { item in
                var copy = item; if copy.rawNotes.count > cfg.contextNoteMaxChars { copy.rawNotes = String(copy.rawNotes.prefix(cfg.contextNoteMaxChars)) }; return copy
            }
            trimmed.pendingReminders = Array(snapshot.pendingReminders.prefix(cfg.contextRemindersLimit))
        }
        self.snapshot = trimmed
        self.sourceDeviceName = sourceDeviceName
        self.syncedAt = syncedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshot = try c.decodeIfPresent(LunaContextSnapshot.self, forKey: .snapshot) ?? LunaContextSnapshot()
        sourceDeviceName = try c.decodeIfPresent(String.self, forKey: .sourceDeviceName) ?? "你的 iPhone"
        syncedAt = try c.decodeIfPresent(Date.self, forKey: .syncedAt) ?? Date()
    }

    private static func trimEvent(_ ev: LunaCalendarEventItem) -> LunaCalendarEventItem {
        let maxChars = LunaUIConfigStore.shared.current.assistant.contextNoteMaxChars
        var copy = ev; if copy.notes.count > maxChars { copy.notes = String(copy.notes.prefix(maxChars)) }; return copy
    }

    /// 跨端合并：iPhone 采集端保留本机真值，Mac 只读消费端按时间戳无损合入手机位置与日历
    static func mergeRemote(
        _ remote: LunaContextCrossDeviceEnvelope,
        into local: LunaContextSnapshot,
        usesPhoneAsSingleSource: Bool,
        todayKey: String
    ) -> LunaContextSnapshot {
        guard usesPhoneAsSingleSource else { return local }
        var result = local
        let r = remote.snapshot

        let localLocAt = local.locationOrMotionUpdatedAt ?? .distantPast
        let remoteLocAt = r.locationOrMotionUpdatedAt ?? (r.currentLocation != nil ? r.updatedAt : .distantPast)
        if remoteLocAt >= localLocAt || (local.currentLocation == nil && r.currentLocation != nil) {
            if let loc = r.currentLocation {
                result.currentLocation = loc
                result.locationUpdatedAt = r.locationUpdatedAt ?? loc.timestamp
            }
            if !r.homeCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.homeCity = r.homeCity
            }
            result.isAwayFromHome = r.isAwayFromHome
            if r.dayKey == todayKey {
                result.todayFootprints = r.todayFootprints
            } else if result.dayKey != todayKey {
                result.todayFootprints = []
            }
            if !r.motionActivityLabel.isEmpty && r.motionActivityLabel != "暂无" {
                result.motionActivityLabel = r.motionActivityLabel
                result.motionUpdatedAt = r.motionUpdatedAt ?? r.updatedAt
            }
            if let bat = r.batteryPct {
                result.batteryPct = bat
                result.batteryStateLabel = r.batteryStateLabel
            }
        }

        let localCalAt = local.calendarOrRemindersUpdatedAt ?? .distantPast
        let remoteCalAt = r.calendarOrRemindersUpdatedAt ?? ((!r.todayEvents.isEmpty || !r.upcomingEvents.isEmpty || !r.travelItems.isEmpty || !r.pendingReminders.isEmpty) ? r.updatedAt : .distantPast)
        if remoteCalAt >= localCalAt || (local.calendarOrRemindersUpdatedAt == nil && remoteCalAt > .distantPast) {
            result.todayEvents = r.todayEvents
            result.upcomingEvents = r.upcomingEvents
            result.recentPastEvents = r.recentPastEvents
            result.travelItems = r.travelItems
            result.calendarUpdatedAt = r.calendarUpdatedAt ?? (r.todayEvents.isEmpty && r.upcomingEvents.isEmpty && r.travelItems.isEmpty ? result.calendarUpdatedAt : r.updatedAt)
            result.pendingReminders = r.pendingReminders
            result.remindersUpdatedAt = r.remindersUpdatedAt ?? (r.pendingReminders.isEmpty ? result.remindersUpdatedAt : r.updatedAt)
        }

        result.dayKey = r.dayKey.isEmpty ? todayKey : r.dayKey
        result.updatedAt = max(local.updatedAt, r.updatedAt)
        return result
    }
}

// MARK: - 全场景情境感知管理器

@MainActor
@Observable
final class LunaContextManager: NSObject {
    static let shared = LunaContextManager()
    private(set) var snapshot = LunaContextSnapshot()
    private(set) var locationAuthStatus: CLAuthorizationStatus = .notDetermined
    private(set) var calendarAuthorized = false
    private(set) var remindersAuthorized = false
    private(set) var isRefreshing = false
    private(set) var isLocationRequesting = false
    private(set) var lastStatusNote: String? = nil
    private(set) var isHighFrequencyTrackingEnabled = true
    private(set) var isContinuousTrackingActive = false
    private(set) var syncedFromDeviceLabel: String? = nil
    private(set) var lastCrossDeviceSyncAt: Date? = nil
    private(set) var isCrossDeviceSyncing = false
    private(set) var lastSyncedEnvelope: LunaContextCrossDeviceEnvelope? = nil

    static let iCloudContextSnapshotKey = "luna.icloud.context.snapshot.v1"

    /// 手机单一主源：Mac 端只读消费 iPhone 同步过来的位置与日历，不再独立请求定位或覆盖日历
    var usesPhoneAsSingleSource: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    private let locationManager = CLLocationManager(), geocoder = CLGeocoder(), eventStore = EKEventStore()
    #if os(iOS)
    private let motionManager = CMMotionActivityManager()
    #endif
    private let defaults = UserDefaults.standard, cacheKey = "luna.context.snapshot.v1", highFreqTrackingKey = "luna.location.highFreqTracking.v1"
    @ObservationIgnored private var kvObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var isUsingUpdatingFallback = false
    @ObservationIgnored private var didTryUpdatingFallback = false
    @ObservationIgnored private var isGeocodingInFlight = false
    @ObservationIgnored private var locationTimeoutTask: Task<Void, Never>? = nil
    @ObservationIgnored private var lastGeocodedLocation: CLLocation? = nil
    @ObservationIgnored private var lastGeocodedAt: Date? = nil

    private override init() {
        super.init()
        isHighFrequencyTrackingEnabled = defaults.object(forKey: highFreqTrackingKey) != nil ? defaults.bool(forKey: highFreqTrackingKey) : true
        loadCachedSnapshot()
        if usesPhoneAsSingleSource {
            kvObserver = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: NSUbiquitousKeyValueStore.default,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.pullFromICloudKVStoreIfNewer()
                }
            }
            pullFromICloudKVStoreIfNewer()
        } else {
            locationManager.delegate = self
            configureLocationManagerForHighFrequency()
            locationAuthStatus = locationManager.authorizationStatus
            refreshPermissionFlags(); updateBatterySnapshot(); syncContinuousTrackingState()
        }
    }

    private func configureLocationManagerForHighFrequency() {
        locationManager.desiredAccuracy = kCLLocationAccuracyBest; locationManager.distanceFilter = 10
        #if os(iOS)
        locationManager.activityType = .other; locationManager.pausesLocationUpdatesAutomatically = false
        if (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []).contains("location") {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        #endif
    }

    var isAlwaysLocationAuthorized: Bool { !usesPhoneAsSingleSource && locationAuthStatus == .authorizedAlways }
    #if os(iOS)
    var isLocationAuthorized: Bool { locationAuthStatus == .authorizedWhenInUse || locationAuthStatus == .authorizedAlways }
    #else
    var isLocationAuthorized: Bool { false }
    #endif
    var isLocationDenied: Bool { !usesPhoneAsSingleSource && (locationAuthStatus == .denied || locationAuthStatus == .restricted) }
    var isCalendarDenied: Bool {
        guard !usesPhoneAsSingleSource else { return false }
        let st = EKEventStore.authorizationStatus(for: .event)
        return st == .denied || st == .restricted
    }
    var hasAnyDeniedPermission: Bool { !usesPhoneAsSingleSource && (isLocationDenied || isCalendarDenied) }
    var hasAnySyncedContextData: Bool {
        snapshot.currentLocation != nil || !snapshot.todayEvents.isEmpty || !snapshot.upcomingEvents.isEmpty ||
        !snapshot.travelItems.isEmpty || !snapshot.pendingReminders.isEmpty || snapshot.contextUpdatedAt != nil
    }
    var hasAnyAuthorizedSource: Bool {
        usesPhoneAsSingleSource ? hasAnySyncedContextData : (isLocationAuthorized || calendarAuthorized || remindersAuthorized)
    }

    func setHighFrequencyTrackingEnabled(_ enabled: Bool) {
        guard !usesPhoneAsSingleSource else { return }
        isHighFrequencyTrackingEnabled = enabled; defaults.set(enabled, forKey: highFreqTrackingKey); syncContinuousTrackingState()
    }

    func requestAlwaysLocationAuthorization() {
        guard !usesPhoneAsSingleSource else { return }
        refreshPermissionFlags()
        #if os(iOS)
        if locationManager.authorizationStatus == .notDetermined || locationManager.authorizationStatus == .authorizedWhenInUse { locationManager.requestAlwaysAuthorization() }
        #endif
    }

    func syncContinuousTrackingState() {
        guard !usesPhoneAsSingleSource else { return }
        guard isLocationAuthorized, isHighFrequencyTrackingEnabled else {
            if isContinuousTrackingActive {
                locationManager.stopUpdatingLocation()
                #if os(iOS)
                locationManager.stopMonitoringSignificantLocationChanges()
                #endif
                isContinuousTrackingActive = false
            }
            return
        }
        configureLocationManagerForHighFrequency()
        if !isContinuousTrackingActive {
            locationManager.startUpdatingLocation()
            #if os(iOS)
            if CLLocationManager.significantLocationChangeMonitoringAvailable() { locationManager.startMonitoringSignificantLocationChanges() }
            #endif
            isContinuousTrackingActive = true
        }
    }

    func compactContextTag() -> String? {
        var parts = (snapshot.currentLocation?.shortDisplay).flatMap { $0.isEmpty ? nil : [$0] } ?? []
        let now = Date()
        if let active = snapshot.todayEvents.first(where: { $0.startDate <= now.addingTimeInterval(1800) && $0.endDate >= now.addingTimeInterval(-1800) }) {
            let t = active.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { parts.append("日程：\(String(t.prefix(16)))") }
        } else if !snapshot.motionActivityLabel.isEmpty && snapshot.motionActivityLabel != "暂无" {
            parts.append(snapshot.motionActivityLabel)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func refreshPermissionFlags() {
        locationAuthStatus = locationManager.authorizationStatus
        calendarAuthorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersAuthorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    private func requestEventKitAccess(for type: EKEntityType) async throws -> Bool {
        if #available(iOS 17.0, *) { return type == .event ? try await eventStore.requestFullAccessToEvents() : try await eventStore.requestFullAccessToReminders() }
        return try await withCheckedThrowingContinuation { c in eventStore.requestAccess(to: type) { ok, e in if let e { c.resume(throwing: e) } else { c.resume(returning: ok) } } }
    }

    func requestAllPermissionsAndRefresh() async {
        if usesPhoneAsSingleSource {
            await syncRemoteContextForCompanionDevice(force: true)
            return
        }
        isRefreshing = true; lastStatusNote = nil; defer { isRefreshing = false }
        refreshPermissionFlags()
        do { calendarAuthorized = try await requestEventKitAccess(for: .event) } catch { lastStatusNote = "日历权限未开启，可在系统设置中随时允许。" }
        do { remindersAuthorized = try await requestEventKitAccess(for: .reminder) } catch { if lastStatusNote == nil { lastStatusNote = "提醒事项权限未开启，可在系统设置中随时允许。" } }
        refreshPermissionFlags()
        if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
        await refreshAll()
    }

    func refreshAll() async {
        if usesPhoneAsSingleSource {
            await syncRemoteContextForCompanionDevice(force: false)
            return
        }
        isRefreshing = true; defer { isRefreshing = false }
        refreshPermissionFlags(); updateBatterySnapshot(); snapshot.dayKey = Self.dayKey(for: Date())
        if isLocationAuthorized { syncContinuousTrackingState(); startLocationFetch() }
        await refreshMotionActivity()
        if calendarAuthorized { await refreshCalendarEventsAsync() }
        if remindersAuthorized { await refreshReminders() }
        if let latest = snapshot.contextUpdatedAt { snapshot.updatedAt = latest }
        persistSnapshot()
    }

    func requestLocationOnly() {
        if usesPhoneAsSingleSource {
            Task { @MainActor [weak self] in
                await self?.syncRemoteContextForCompanionDevice(force: true)
            }
            return
        }
        refreshPermissionFlags()
        if locationManager.authorizationStatus == .notDetermined { lastStatusNote = nil; locationManager.requestWhenInUseAuthorization() }
        else if isLocationAuthorized { startLocationFetch() }
        else if isLocationDenied { isLocationRequesting = false; lastStatusNote = "系统定位权限已关闭，点击位置栏可一键前往系统设置开启。" }
    }

    // MARK: - 手机单一主源跨端同步（iCloud KVStore 主轨 + 主控机健康快照附带兜底）

    func makeCrossDeviceEnvelope() -> LunaContextCrossDeviceEnvelope? {
        guard hasAnySyncedContextData else { return nil }
        return LunaContextCrossDeviceEnvelope(
            snapshot: snapshot,
            sourceDeviceName: usesPhoneAsSingleSource ? (syncedFromDeviceLabel ?? "你的 iPhone") : "你的 iPhone",
            syncedAt: Date(),
            compactLimit: true
        )
    }

    func publishCrossDeviceContextSnapshot() {
        guard !usesPhoneAsSingleSource, let envelope = makeCrossDeviceEnvelope() else { return }
        let kv = NSUbiquitousKeyValueStore.default
        if let data = try? LunaJSON.encoder.encode(envelope), data.count <= 60_000 {
            kv.set(data, forKey: Self.iCloudContextSnapshotKey)
            kv.synchronize()
            return
        }
        // 超出单键 60KB 时进一步精简历史日程与足迹，保证必达
        var slim = envelope
        slim.snapshot.recentPastEvents = []
        slim.snapshot.todayFootprints = Array(slim.snapshot.todayFootprints.suffix(10))
        slim.snapshot.upcomingEvents = Array(slim.snapshot.upcomingEvents.prefix(10))
        if let data = try? LunaJSON.encoder.encode(slim), data.count <= 60_000 {
            kv.set(data, forKey: Self.iCloudContextSnapshotKey)
            kv.synchronize()
        }
    }

    func pullFromICloudKVStoreIfNewer() {
        guard usesPhoneAsSingleSource else { return }
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        if let data = kv.data(forKey: Self.iCloudContextSnapshotKey),
           let envelope = try? LunaJSON.decoder.decode(LunaContextCrossDeviceEnvelope.self, from: data) {
            applyRemoteContextEnvelope(envelope)
            return
        }
        // 兼容旧版仅同步城市与是否出差的轻量摘要
        if snapshot.currentLocation == nil,
           let legacy = LunaAssistantArchiveSyncService.shared.pullPersonalContextSummaryFromICloud(),
           let city = legacy.city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
            snapshot.currentLocation = LunaLocationPoint(
                timestamp: legacy.updatedAt, latitude: 0, longitude: 0,
                city: city, subLocality: "", placeName: "", formattedAddress: city,
                timeZoneId: TimeZone.current.identifier
            )
            snapshot.isAwayFromHome = legacy.isAwayFromHome
            snapshot.locationUpdatedAt = legacy.updatedAt
            snapshot.updatedAt = max(snapshot.updatedAt, legacy.updatedAt)
            syncedFromDeviceLabel = "你的 iPhone"
            lastCrossDeviceSyncAt = legacy.updatedAt
            persistSnapshot(publishToICloud: false)
        }
    }

    func applyRemoteContextEnvelope(_ envelope: LunaContextCrossDeviceEnvelope) {
        guard usesPhoneAsSingleSource else { return }
        let todayKey = Self.dayKey(for: Date())
        let merged = LunaContextCrossDeviceEnvelope.mergeRemote(
            envelope,
            into: snapshot,
            usesPhoneAsSingleSource: true,
            todayKey: todayKey
        )
        snapshot = merged
        syncedFromDeviceLabel = envelope.sourceDeviceName
        lastCrossDeviceSyncAt = envelope.syncedAt
        lastSyncedEnvelope = envelope
        lastStatusNote = nil
        persistSnapshot(publishToICloud: false)
    }

    func syncRemoteContextForCompanionDevice(force: Bool) async {
        guard usesPhoneAsSingleSource, !isCrossDeviceSyncing else { return }
        isCrossDeviceSyncing = true
        isRefreshing = true
        defer { isCrossDeviceSyncing = false; isRefreshing = false }

        // 1. 优先从 iCloud KVStore 秒级拉取手机位置与日历快照
        pullFromICloudKVStoreIfNewer()

        // 2. 主控机兜底：拉取 /api/assistant/health-snapshot 附带的手机情境快照
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if maus.isConfigured, !baseURL.isEmpty {
            if let remoteHealth: LunaHealthCrossDeviceEnvelope = try? await APIClient.shared.getDecoded(
                LunaHealthCrossDeviceEnvelope.self,
                baseURL: baseURL,
                token: maus.resolvedToken,
                path: "/api/assistant/health-snapshot",
                timeout: 8,
                coalesce: !force
            ), let ctxEnv = remoteHealth.contextEnvelope {
                applyRemoteContextEnvelope(ctxEnv)
            }
            // 3. 同步拉取手机今日高精度轨迹，确保 Mac 端今日轨迹点与里程与手机一致
            await LunaLocationTrackStore.shared.loadRemoteTrackIfNeeded(for: Self.dayKey(for: Date()), force: force)
        }
    }

    private func startLocationFetch() {
        guard isLocationAuthorized else { return }
        lastStatusNote = nil; isLocationRequesting = true; didTryUpdatingFallback = false
        let cached = locationManager.location.flatMap { ($0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 900) ? $0 : nil }
        if isHighFrequencyTrackingEnabled {
            syncContinuousTrackingState()
            if let c = cached { Task { @MainActor [weak self] in await self?.handleLocationBatch([c], finishRequesting: true) } }
            scheduleLocationTimeout(6) { self.isLocationRequesting = false }; return
        }
        stopLocationFallbackIfNeeded()
        if let c = cached { Task { @MainActor [weak self] in await self?.handleLocationBatch([c], finishRequesting: false) } }
        locationManager.requestLocation()
        scheduleLocationTimeout(8) { self.startShortUpdatingFallback() }
    }

    private func scheduleLocationTimeout(_ seconds: UInt64, action: @escaping @MainActor () -> Void) {
        locationTimeoutTask?.cancel()
        locationTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Int64(seconds)))
            guard let self, !Task.isCancelled, self.isLocationRequesting || self.isUsingUpdatingFallback else { return }
            action()
        }
    }

    private func startShortUpdatingFallback() {
        guard isLocationAuthorized, !didTryUpdatingFallback else { finishLocationFailure(); return }
        didTryUpdatingFallback = true; isUsingUpdatingFallback = true; locationManager.startUpdatingLocation()
        scheduleLocationTimeout(6) { if self.isUsingUpdatingFallback { self.stopLocationFallbackIfNeeded(); self.finishLocationFailure() } }
    }

    private func stopLocationFallbackIfNeeded() {
        locationTimeoutTask?.cancel(); locationTimeoutTask = nil
        if isUsingUpdatingFallback { locationManager.stopUpdatingLocation(); isUsingUpdatingFallback = false }
    }

    private func finishLocationFailure() {
        stopLocationFallbackIfNeeded(); isLocationRequesting = false
        lastStatusNote = snapshot.currentLocation != nil ? "当前室内定位信号偏弱，已先保留上次位置；点击位置栏可重新定位。" : "室内或当前网络暂未获取到定位，点击位置栏可重试。"
    }

    private func updateBatterySnapshot() {
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        if UIDevice.current.batteryLevel >= 0 { snapshot.batteryPct = Int((UIDevice.current.batteryLevel * 100).rounded()) }
        snapshot.batteryStateLabel = UIDevice.current.batteryState == .charging ? "充电中" : (UIDevice.current.batteryState == .full ? "已充满" : (UIDevice.current.batteryState == .unplugged ? "使用电池" : ""))
        #endif
    }

    private func refreshMotionActivity() async {
        #if os(iOS)
        guard CMMotionActivityManager.isActivityAvailable(), [.authorized, .notDetermined].contains(CMMotionActivityManager.authorizationStatus()) else { return }
        let end = Date()
        let label: String? = await withCheckedContinuation { cont in
            let q = OperationQueue(); q.maxConcurrentOperationCount = 1
            motionManager.queryActivityStarting(from: end.addingTimeInterval(-3600), to: end, to: q) { acts, _ in
                guard let a = acts?.last(where: { $0.confidence != .low }) ?? acts?.last else { cont.resume(returning: nil); return }
                cont.resume(returning: a.running ? "跑步中" : (a.cycling ? "骑行中" : (a.automotive ? "乘车/出行中" : (a.walking ? "步行中" : (a.stationary ? "静止/办公" : "日常活动")))))
            }
        }
        if let label { snapshot.motionActivityLabel = label; snapshot.motionUpdatedAt = Date() }
        #endif
    }

    private func refreshCalendarEventsAsync() async {
        let cal = Calendar.current, now = Date(), startOfToday = cal.startOfDay(for: now)
        let endOfToday = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(86400)
        let pastStart = cal.date(byAdding: .day, value: -3, to: startOfToday) ?? now.addingTimeInterval(-3 * 86400)
        let futureEnd = cal.date(byAdding: .day, value: 8, to: startOfToday) ?? now.addingTimeInterval(8 * 86400)
        let mapped = eventStore.events(matching: eventStore.predicateForEvents(withStart: pastStart, end: futureEnd, calendars: nil))
            .sorted { $0.startDate < $1.startDate }.map { ev in
                LunaCalendarEventItem(
                    id: ev.eventIdentifier ?? "\(ev.title ?? "")-\(ev.startDate.timeIntervalSince1970)",
                    title: (ev.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines), startDate: ev.startDate, endDate: ev.endDate,
                    isAllDay: ev.isAllDay, location: (ev.location ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    notes: (ev.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines), calendarName: ev.calendar.title
                )
            }
        let pool = mapped.filter { $0.endDate >= now.addingTimeInterval(-3600) }
        snapshot.travelItems = await Task.detached(priority: .utility) { Self.extractTravelItems(from: pool) }.value
        snapshot.todayEvents = mapped.filter { $0.endDate > startOfToday && $0.startDate < endOfToday }
        snapshot.upcomingEvents = mapped.filter { $0.startDate >= endOfToday }
        snapshot.recentPastEvents = Array(mapped.filter { $0.endDate <= startOfToday }.suffix(15))
        snapshot.calendarUpdatedAt = Date()
    }

    private func refreshReminders() async {
        let pred = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: Calendar.current.date(byAdding: .day, value: 14, to: Date()), calendars: nil)
        snapshot.pendingReminders = await withCheckedContinuation { c in
            eventStore.fetchReminders(matching: pred) { rems in
                c.resume(returning: (rems ?? []).prefix(25).map {
                    LunaReminderItem(id: $0.calendarItemIdentifier, title: ($0.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                     dueDate: $0.dueDateComponents?.date, isCompleted: $0.isCompleted, listName: $0.calendar?.title ?? "提醒事项")
                })
            }
        }
        snapshot.remindersUpdatedAt = Date()
    }

    nonisolated static func extractTravelItems(from events: [LunaCalendarEventItem]) -> [LunaTravelItem] {
        let flightKws = ["航班", "飞机", "起飞", "降落", "航站楼", "登机口", "值机", "机场", "飞往", "flight", "boarding", "airport", "terminal", "airline"]
        let trainKws = ["高铁", "动车", "火车", "列车", "检票口", "车次", "火车站", "高铁站", "train", "railway"]
        let airlines: Set<String> = ["CA","MU","CZ","HU","ZH","MF","FM","SC","HO","GS","KN","JD","EU","BK","3U","9C","G5","8L","TV","GJ","QW","DR","PN","KY","NS","UQ","Y8","RY","CX","HX","KA","CI","BR","NH","JL","KE","OZ","SQ","TG","MH","VN","UA","AA","DL","BA","AF","LH","KL","LX","EK","QR","TK","QF","AC"]
        return events.compactMap { ev -> LunaTravelItem? in
            let combined = "\(ev.title) \(ev.location) \(ev.notes)", lower = combined.lowercased(), ns = combined as NSString, r = NSRange(location: 0, length: ns.length)
            let hasFlight = flightKws.contains { lower.contains($0) }, hasTrain = trainKws.contains { lower.contains($0) }
            let fCode = flightRegex?.matches(in: combined, range: r).first { airlines.contains(ns.substring(with: $0.range(at: 1))) || hasFlight }.map { "\(ns.substring(with: $0.range(at: 1)))\(ns.substring(with: $0.range(at: 2)))" }
            let tCode = (fCode == nil && hasTrain) ? trainRegex?.firstMatch(in: combined, range: r).map { ns.substring(with: $0.range(at: 1)) } : nil
            guard fCode != nil || hasFlight || tCode != nil || hasTrain else { return nil }
            let kind: LunaTravelKind = (fCode != nil || hasFlight) ? .flight : .train
            var unique: [String] = []
            for m in terminalRegex?.matches(in: combined, range: r) ?? [] { let s = ns.substring(with: m.range); if !unique.contains(s) { unique.append(s) } }
            return LunaTravelItem(
                id: ev.id, kind: kind, code: fCode ?? tCode ?? (kind == .flight ? "航班行程" : "列车行程"), title: ev.title,
                startDate: ev.startDate, endDate: ev.endDate, location: ev.location,
                terminalOrStation: unique.isEmpty ? ev.location : unique.prefix(2).joined(separator: " · "),
                routeHint: ev.title.isEmpty ? ev.location : ev.title, rawNotes: ev.notes
            )
        }.sorted { $0.startDate < $1.startDate }
    }

    func crossDomainInsights(health: LunaHealthSnapshot) -> [String] {
        var tips: [String] = []
        if let next = snapshot.travelItems.first(where: { $0.startDate > Date().addingTimeInterval(-1800) }) {
            let loc = next.terminalOrStation.isEmpty ? "" : "（\(next.terminalOrStation)）"
            tips.append((health.sleepTotalMinutes ?? 999) < 390
                ? "昨晚睡眠偏少（\(Int(health.sleepTotalMinutes!)/60)小时\(Int(health.sleepTotalMinutes!)%60)分），且\(next.countdownText)有\(next.kind.rawValue) \(next.code)\(loc)，建议今晚提前休息并留足赴机场/车站时间。"
                : "近期出行：\(next.kind.rawValue) \(next.code)\(loc)，计划 \(Self.shortDateTime(next.startDate)) 出发（\(next.countdownText)），可提前检查证件与登机/检票信息。")
        }
        if snapshot.isAwayFromHome, let loc = snapshot.currentLocation {
            tips.append((health.latestHRVMs != nil && (health.avg7dHRVMs ?? 0) > 0 && health.latestHRVMs! < health.avg7dHRVMs! * 0.85)
                ? "当前在异地（\(loc.shortDisplay)），手表 HRV（\(Int(health.latestHRVMs!.rounded())) ms）低于近 7 天均值，旅途疲劳度偏高，建议减少晚间高强度安排。"
                : "当前处于异地/出差状态（\(loc.shortDisplay)），注意补水与规律作息。")
        } else if let loc = snapshot.currentLocation {
            tips.append("当前位置：\(loc.shortDisplay)\(snapshot.motionActivityLabel == "暂无" ? "" : "，当前状态：\(snapshot.motionActivityLabel)")。")
        }
        let cnt = snapshot.todayEvents.count
        if cnt >= 4 {
            tips.append((health.overallScore ?? 100) < 70
                ? "今天日历排了 \(cnt) 项日程，但当前健康打分偏低（\(health.overallScore ?? 0) 分），建议把非核心事项延后，中午留出 20 分钟放空恢复。"
                : "今天日历有 \(cnt) 项日程，节奏偏满，记得在会议间隙起身活动。")
        } else if cnt > 0 { tips.append("今天共有 \(cnt) 项日程（近期：\(snapshot.todayEvents.first?.title ?? "")），时间安排相对从容。") }
        return tips.isEmpty ? ["授权位置、日历与苹果健康后，这里会自动结合你的睡眠、HRV、出差位置和航班日程给出大白话提醒。"] : tips
    }

    func todayFootprintDistanceKm() -> Double {
        let trackKm = LunaLocationTrackStore.shared.todayDistanceKm
        if trackKm > 0 { return trackKm }
        let pts = snapshot.todayFootprints
        guard pts.count >= 2 else { return 0 }
        return (1..<pts.count).reduce(0.0) { $0 + CLLocation(latitude: pts[$1].latitude, longitude: pts[$1].longitude).distance(from: CLLocation(latitude: pts[$1 - 1].latitude, longitude: pts[$1 - 1].longitude)) } / 1000.0
    }

    func eveningHomeStatusLabel(now: Date = Date()) -> String? {
        let h = Calendar.current.component(.hour, from: now)
        guard (h >= 18 || h < 5), snapshot.currentLocation != nil else { return nil }
        if snapshot.isAwayFromHome { return snapshot.motionActivityLabel == "静止/办公" ? "晚间异地静止休整中" : "晚间异地奔波中（\(snapshot.motionActivityLabel)）" }
        return (snapshot.motionActivityLabel == "乘车/出行中" || snapshot.motionActivityLabel == "步行中") ? "晚间仍在常驻城市外出中（\(snapshot.motionActivityLabel)）" : "晚间已在常驻城市安定休整"
    }

    func locationHighlightCapsuleText() -> String {
        guard let loc = snapshot.currentLocation else {
            if usesPhoneAsSingleSource {
                return isCrossDeviceSyncing ? "正在同步手机位置…" : "位置由 iPhone 同步 · 点此检查"
            }
            return isLocationDenied ? "定位已关闭 · 点此去设置" : (locationAuthStatus == .notDetermined ? "未开启定位 · 点此授权" : (isLocationRequesting ? "正在获取定位…" : "定位暂未获取 · 点此重试"))
        }
        let place = [loc.city, loc.subLocality].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "·")
        let base = "\(place.isEmpty ? loc.shortDisplay : place) · \(snapshot.isAwayFromHome ? "异地出差" : "常驻")"
        let km = todayFootprintDistanceKm(), pts = LunaLocationTrackStore.shared.todayPointCount
        if pts >= 2 && km >= 0.1 { return "\(base) · \(pts)轨迹点(\(String(format: "%.1f", km))km)" }
        if pts > 0 { return "\(base) · \(pts)轨迹点" }
        if snapshot.todayFootprints.count >= 2 && km >= 0.5 { return "\(base) · \(snapshot.todayFootprints.count)足迹(\(String(format: "%.1f", km))km)" }
        return snapshot.todayFootprints.isEmpty ? base : "\(base) · \(snapshot.todayFootprints.count)足迹"
    }

    func promptContextLines(now: Date = Date()) -> [String] {
        let s = snapshot; var lines: [String] = []
        if let loc = s.currentLocation { lines.append("- 当前位置：\(loc.shortDisplay)｜\(s.isAwayFromHome ? "异地出差（常驻：\(s.homeCity)）" : "常驻城市（\(s.homeCity)）")｜时区 \(loc.timeZoneId)") }
        if !s.todayFootprints.isEmpty {
            let km = todayFootprintDistanceKm(), route = s.todayFootprints.suffix(5).map { "\(Self.timeOnly($0.timestamp)) \($0.shortDisplay)" }.joined(separator: " → ")
            lines.append("- 今日足迹（共 \(s.todayFootprints.count) 个点\(km >= 0.3 ? String(format: "，累计移动约 %.1f km", km) : "")）：\(route)")
        }
        if let ev = eveningHomeStatusLabel(now: now) { lines.append("- 晚间位置状态：\(ev)") }
        if s.motionActivityLabel != "暂无" { lines.append("- 当前运动/出行状态：\(s.motionActivityLabel)") }
        if let n = s.travelItems.first(where: { $0.startDate > now.addingTimeInterval(-3600) }) {
            lines.append("- 近期出行：\(n.kind.rawValue) \(n.code) \(n.routeHint)\(n.terminalOrStation.isEmpty ? "" : "（\(n.terminalOrStation)）")，\(Self.shortDateTime(n.startDate))（\(n.countdownText)）")
        }
        if !s.todayEvents.isEmpty { lines.append("- 今日日程（共 \(s.todayEvents.count) 项）：\(s.todayEvents.prefix(5).map { "\(Self.timeOnly($0.startDate)) \($0.title)" }.joined(separator: "；"))") }
        return lines
    }

    func agentReadableContextSummary() -> String {
        let s = snapshot, cfg = LunaUIConfigStore.shared.current.assistant
        var lines = ["## 个人情境快照（位置 · 运动 · 日历 · 航班）", "- 更新时间：\(s.contextUpdatedAt.map(Self.fullDateTime) ?? "未刷新")"]
        lines.append(s.currentLocation.map { "- 当前位置：\($0.shortDisplay) \(s.isAwayFromHome ? "【异地/出差】" : "【常驻城市】")（坐标 \(String(format: "%.4f, %.4f", $0.latitude, $0.longitude))，时区 \($0.timeZoneId)）" } ?? "- 当前位置：暂无（未授权或尚未定位）")
        if !s.todayFootprints.isEmpty { lines.append("- 今日足迹：\(s.todayFootprints.prefix(cfg.summaryFootprintsLimit).map { "\(Self.timeOnly($0.timestamp)) \($0.shortDisplay)" }.joined(separator: " → "))") }
        if s.motionActivityLabel != "暂无" { lines.append("- 当前运动状态：\(s.motionActivityLabel)") }
        if let bat = s.batteryPct { lines.append("- 手机电量：\(bat)% \(s.batteryStateLabel)") }
        lines.append(s.travelItems.isEmpty ? "- 近期航班/高铁：未来 7 天日历中未识别到" : "- 识别到的近期航班/高铁：\n" + s.travelItems.prefix(cfg.summaryTravelLimit).map { "  * [\($0.kind.rawValue)] \($0.code)｜\($0.title)｜\(Self.shortDateTime($0.startDate))（\($0.countdownText)）\($0.terminalOrStation.isEmpty ? "" : " | \($0.terminalOrStation)")" }.joined(separator: "\n"))
        lines.append(s.todayEvents.isEmpty ? "- 今日日程：暂无" : "- 今日日程（共 \(s.todayEvents.count) 项）：\n" + s.todayEvents.prefix(cfg.summaryTodayEventsLimit).map { "  * \(Self.timeOnly($0.startDate))-\(Self.timeOnly($0.endDate)) \($0.title)\($0.location.isEmpty ? "" : " @ \($0.location)")" }.joined(separator: "\n"))
        if !s.upcomingEvents.isEmpty { lines.append("- 未来 7 天重要日程（前 \(cfg.summaryUpcomingEventsLimit) 项）：\n" + s.upcomingEvents.prefix(cfg.summaryUpcomingEventsLimit).map { "  * \(Self.shortDateTime($0.startDate)) \($0.title)" }.joined(separator: "\n")) }
        if !s.pendingReminders.isEmpty { lines.append("- 待办提醒（共 \(s.pendingReminders.count) 项）：\n" + s.pendingReminders.prefix(cfg.summaryRemindersLimit).map { "  * \($0.title)\($0.dueDate.map { "（截止 \(Self.shortDateTime($0))）" } ?? "")" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    private func loadCachedSnapshot() {
        guard let data = defaults.data(forKey: cacheKey), var d = try? LunaJSON.decoder.decode(LunaContextSnapshot.self, from: data) else { return }
        if d.locationUpdatedAt == nil, let loc = d.currentLocation { d.locationUpdatedAt = loc.timestamp }
        if d.calendarUpdatedAt == nil, (!d.todayEvents.isEmpty || !d.upcomingEvents.isEmpty || !d.travelItems.isEmpty) { d.calendarUpdatedAt = d.updatedAt }
        if d.remindersUpdatedAt == nil, !d.pendingReminders.isEmpty { d.remindersUpdatedAt = d.updatedAt }
        snapshot = d
        if snapshot.dayKey != Self.dayKey(for: Date()) { snapshot.todayFootprints = [] }
    }

    private func persistSnapshot(publishToICloud: Bool = true) {
        if let data = try? LunaJSON.encoder.encode(snapshot) { defaults.set(data, forKey: cacheKey) }
        if publishToICloud && !usesPhoneAsSingleSource {
            publishCrossDeviceContextSnapshot()
        }
    }

    private nonisolated static let flightRegex = try? NSRegularExpression(pattern: #"\b([A-Z]{2}|[A-Z]\d|\d[A-Z])\s?(\d{3,4})\b"#)
    private nonisolated static let trainRegex = try? NSRegularExpression(pattern: #"\b([GDCZTK]\d{1,4})\b"#)
    private nonisolated static let terminalRegex = try? NSRegularExpression(pattern: #"(T[1-5]|[1-5]号?航站楼|首都机场|大兴机场|虹桥机场|浦东机场|白云机场|宝安机场|天府机场|双流机场|萧山机场|江北机场|[\u4e00-\u9fa5]{2,6}站)"#)
    private static var shortDateTimeFormatter: DateFormatter { LunaFormatters.mmddHm }
    private static var fullDateTimeFormatter: DateFormatter { LunaFormatters.ymdHm }

    static func dayKey(for date: Date) -> String { LunaFormatters.ymd.string(from: date) }
    static func shortDateTime(_ date: Date) -> String { shortDateTimeFormatter.string(from: date) }
    static func fullDateTime(_ date: Date) -> String { fullDateTimeFormatter.string(from: date) }
    static func timeOnly(_ date: Date) -> String { LunaFormatters.hm.string(from: date) }
}

extension LunaContextManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationAuthStatus = status
            if self.isLocationAuthorized { self.syncContinuousTrackingState(); self.startLocationFetch() }
            else if status == .denied || status == .restricted {
                self.syncContinuousTrackingState(); self.stopLocationFallbackIfNeeded(); self.isLocationRequesting = false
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
                self.refreshPermissionFlags(); self.syncContinuousTrackingState(); self.stopLocationFallbackIfNeeded(); self.isLocationRequesting = false
                self.lastStatusNote = "系统定位权限已关闭，点击位置栏可一键前往系统设置开启。"
            } else if !self.isContinuousTrackingActive && !self.didTryUpdatingFallback && self.isLocationAuthorized { self.startShortUpdatingFallback() }
            else { self.finishLocationFailure() }
        }
    }

    private func handleLocationBatch(_ locations: [CLLocation], finishRequesting: Bool = true) async {
        locations.forEach { LunaLocationTrackStore.shared.appendLocation($0) }
        guard let latest = locations.last(where: { $0.horizontalAccuracy >= 0 }) ?? locations.last else { return }
        await handleNewLocation(latest, finishRequesting: finishRequesting)
    }

    private func shouldReverseGeocode(_ location: CLLocation) -> Bool {
        if isGeocodingInFlight { return false }
        if snapshot.currentLocation == nil || (snapshot.currentLocation?.city.isEmpty ?? true) { return true }
        guard let prevLoc = lastGeocodedLocation, let prevAt = lastGeocodedAt else { return true }
        return location.distance(from: prevLoc) >= 200 || Date().timeIntervalSince(prevAt) >= 180
    }

    private func handleNewLocation(_ location: CLLocation, finishRequesting: Bool = true) async {
        if finishRequesting {
            if !isContinuousTrackingActive { stopLocationFallbackIfNeeded() } else { locationTimeoutTask?.cancel(); locationTimeoutTask = nil }
            isLocationRequesting = false; lastStatusNote = nil
        }
        var city = snapshot.currentLocation?.city ?? "", sub = snapshot.currentLocation?.subLocality ?? ""
        var place = snapshot.currentLocation?.placeName ?? "", addr = snapshot.currentLocation?.formattedAddress ?? ""
        var tzId = snapshot.currentLocation?.timeZoneId ?? TimeZone.current.identifier
        if shouldReverseGeocode(location) {
            isGeocodingInFlight = true; defer { isGeocodingInFlight = false }
            if let pm = (try? await geocoder.reverseGeocodeLocation(location))?.first {
                city = pm.locality ?? pm.administrativeArea ?? ""; sub = pm.subLocality ?? ""; place = pm.name ?? pm.thoroughfare ?? ""
                var dedup: [String] = []
                for p in [pm.administrativeArea, pm.locality, pm.subLocality, pm.thoroughfare, pm.subThoroughfare].compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }) where !p.isEmpty && !dedup.contains(p) { dedup.append(p) }
                addr = dedup.joined(separator: " ")
                if let tz = pm.timeZone { tzId = tz.identifier }
                lastGeocodedLocation = location; lastGeocodedAt = Date()
            }
        }
        let point = LunaLocationPoint(
            timestamp: location.timestamp, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            city: city, subLocality: sub, placeName: place,
            formattedAddress: addr.isEmpty ? String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude) : addr, timeZoneId: tzId
        )
        if !point.shortDisplay.isEmpty { LunaLocationTrackStore.shared.attachPlaceName(point.shortDisplay, near: location) }
        snapshot.currentLocation = point
        if !city.isEmpty {
            let h = snapshot.homeCity.replacingOccurrences(of: "市", with: ""), c = city.replacingOccurrences(of: "市", with: "")
            snapshot.isAwayFromHome = !h.isEmpty && !c.isEmpty && h != c
        }
        let todayKey = Self.dayKey(for: Date())
        if snapshot.dayKey != todayKey { snapshot.dayKey = todayKey; snapshot.todayFootprints = [] }
        if snapshot.todayFootprints.last.map({ location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) > 120 || $0.shortDisplay != point.shortDisplay }) ?? true {
            snapshot.todayFootprints.append(point)
            if snapshot.todayFootprints.count > 60 { snapshot.todayFootprints = Array(snapshot.todayFootprints.suffix(60)) }
        }
        let now = Date(); snapshot.locationUpdatedAt = now; snapshot.updatedAt = now; persistSnapshot()
    }
}
