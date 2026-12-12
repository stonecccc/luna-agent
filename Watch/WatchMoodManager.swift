import Foundation
import HealthKit
import LunaWatchCore
import Observation
import WatchKit

// MARK: - 手表端 HealthKit HRV → 苹果风心情与后台刷新管家

@MainActor
@Observable
final class WatchMoodManager {
    static let shared = WatchMoodManager()

    var snapshot: WatchMoodSharedSnapshot = WatchMoodSharedStore.loadSnapshot()
    var displayAsMood: Bool = true
    var checkInterval: WatchMoodCheckInterval = .minutes30
    var isRefreshing = false
    var refreshNotice: String?
    var healthPermissionDenied = false

    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var observerQuery: HKObserverQuery?
    @ObservationIgnored private var didSetupObserver = false
    @ObservationIgnored private var isApplyingRemote = false

    private static let displayMoodKey = "luna.watch.mood.displayAsMood.v1"
    private static let intervalKey = "luna.watch.mood.checkInterval.v1"

    private init() {
        if UserDefaults.standard.object(forKey: Self.displayMoodKey) != nil {
            displayAsMood = UserDefaults.standard.bool(forKey: Self.displayMoodKey)
        }
        if let raw = UserDefaults.standard.object(forKey: Self.intervalKey) as? Int,
           let parsed = WatchMoodCheckInterval(rawValue: raw)
        {
            checkInterval = parsed
        }
        snapshot.displayAsMood = displayAsMood
        snapshot.checkIntervalMinutes = checkInterval.rawValue
    }

    func setDisplayAsMood(_ enabled: Bool) {
        guard displayAsMood != enabled else { return }
        displayAsMood = enabled
        UserDefaults.standard.set(enabled, forKey: Self.displayMoodKey)
        snapshot.displayAsMood = enabled
        WatchMoodSharedStore.saveSnapshot(snapshot, requestWidgetReload: true, forceReload: true)
        if !isApplyingRemote {
            WatchDiaryRecorder.shared.pushPreferencesToPhoneIfPossible()
        }
    }

    func setCheckInterval(_ interval: WatchMoodCheckInterval) {
        guard checkInterval != interval else { return }
        checkInterval = interval
        UserDefaults.standard.set(interval.rawValue, forKey: Self.intervalKey)
        snapshot.checkIntervalMinutes = interval.rawValue
        WatchMoodSharedStore.saveSnapshot(snapshot, requestWidgetReload: true, forceReload: true)
        scheduleNextBackgroundRefresh()
        if !isApplyingRemote {
            WatchDiaryRecorder.shared.pushPreferencesToPhoneIfPossible()
        }
    }

    func applyRemotePreferences(displayAsMood remoteDisplay: Bool?, checkIntervalMinutes remoteMinutes: Int?) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        if let remoteDisplay {
            setDisplayAsMood(remoteDisplay)
        }
        if let remoteMinutes, let interval = WatchMoodCheckInterval(rawValue: remoteMinutes) {
            setCheckInterval(interval)
        }
    }

    /// 首次进入心情页或手动点刷新时按需请求健康读取权限并拉取数据
    func refreshNow(userInitiated: Bool) async {
        guard HKHealthStore.isHealthDataAvailable() else {
            refreshNotice = "当前设备暂不支持读取健康状态。"
            return
        }
        guard let hrvType = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN) else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if !userInitiated {
            let status = await authorizationRequestStatus(hrvType: hrvType)
            guard status == .unnecessary else { return }
        }

        let authorized = await requestReadAuthorization(hrvType: hrvType)
        guard authorized else {
            healthPermissionDenied = true
            refreshNotice = "打开健康读取权限后，才能把身体放松度转换成此刻心情。"
            return
        }
        healthPermissionDenied = false
        setupBackgroundObserverIfNeeded(hrvType: hrvType)

        let previousSampleDate = snapshot.sampleDate
        let now = Date()
        let cal = Calendar.current
        let fourteenDaysAgo = cal.date(byAdding: .day, value: -14, to: now) ?? now.addingTimeInterval(-14 * 86400)
        let history = await fetchHRVSamples(type: hrvType, since: fourteenDaysAgo, limit: 240)
        applyFetchedHRV(
            history: history,
            previousSampleDate: previousSampleDate,
            now: now,
            calendar: cal,
            userInitiated: userInitiated
        )
    }

    private func applyFetchedHRV(
        history: [WatchHRVReading],
        previousSampleDate: Date?,
        now: Date,
        calendar cal: Calendar,
        userInitiated: Bool
    ) {
        let startOfToday = cal.startOfDay(for: now)
        let todayReadings = history.filter { $0.date >= startOfToday }
        let latest = history.max(by: { $0.date < $1.date })

        var updated = WatchMoodEvaluator.evaluate(
            latest: latest,
            history: history,
            todayReadings: todayReadings,
            displayAsMood: displayAsMood,
            checkIntervalMinutes: checkInterval.rawValue,
            now: now,
            calendar: cal
        )
        updated.isRecordingActive = WatchDiaryRecorder.shared.isAllDayActive
        updated.pendingUploadCount = WatchDiaryRecorder.shared.pendingQueue.count
        snapshot = updated

        let hasNewSample = (latest?.date != previousSampleDate)
        WatchMoodSharedStore.saveSnapshot(
            updated,
            requestWidgetReload: hasNewSample || userInitiated,
            forceReload: userInitiated
        )
        forwardHealthSnapshotToPhone(updated)
        scheduleNextBackgroundRefresh()

        if userInitiated {
            WKInterfaceDevice.current().play(.click)
            refreshNotice = hasNewSample
                ? "已同步最新状态"
                : "刚同步完最新记录；想立刻测一次，可用系统「正念」呼吸 1 分钟。"
        }
    }

    func scheduleNextBackgroundRefresh() {
        guard checkInterval != .manualOnly else { return }
        let minutes = max(15, checkInterval.rawValue)
        let targetDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: targetDate, userInfo: nil) { _ in }
    }

    // MARK: - HealthKit Queries

    private func authorizationRequestStatus(hrvType: HKQuantityType) async -> HKAuthorizationRequestStatus {
        await withCheckedContinuation { continuation in
            healthStore.getRequestStatusForAuthorization(toShare: [], read: [hrvType]) { status, _ in
                continuation.resume(returning: status)
            }
        }
    }

    private func requestReadAuthorization(hrvType: HKQuantityType) async -> Bool {
        await withCheckedContinuation { continuation in
            healthStore.requestAuthorization(toShare: [], read: [hrvType]) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    private func setupBackgroundObserverIfNeeded(hrvType: HKQuantityType) {
        guard !didSetupObserver else { return }
        didSetupObserver = true
        let query = HKObserverQuery(sampleType: hrvType, predicate: nil) { [weak self] _, completion, error in
            guard error == nil else {
                completion()
                return
            }
            Task { @MainActor [weak self] in
                await self?.refreshNow(userInitiated: false)
                completion()
            }
        }
        observerQuery = query
        healthStore.execute(query)
        healthStore.enableBackgroundDelivery(for: hrvType, frequency: .immediate) { _, _ in }
    }

    private func fetchHRVSamples(type: HKQuantityType, since startDate: Date, limit: Int) async -> [WatchHRVReading] {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: Date(), options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: limit,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                let unit = HKUnit.secondUnit(with: .milli)
                let readings: [WatchHRVReading] = (samples as? [HKQuantitySample] ?? []).map {
                    WatchHRVReading(date: $0.endDate, sdnnMs: $0.quantity.doubleValue(for: unit))
                }
                continuation.resume(returning: readings)
            }
            healthStore.execute(query)
        }
    }

    private func forwardHealthSnapshotToPhone(_ snap: WatchMoodSharedSnapshot) {
        guard let hrv = snap.latestHRVMs else { return }
        let payload: [String: Any] = [
            "latestHRVMs": hrv,
            "moodLabel": snap.tier.label,
            "capturedAt": snap.updatedAt.timeIntervalSince1970,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            WatchDiaryRecorder.shared.sendHealthSnapshotToPhone(data: data)
        }
    }
}
