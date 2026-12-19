import Foundation
import Observation
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - 全量 HealthKit 读取、个人基线引擎、双指标预警与因果小账单

@MainActor
@Observable
final class LunaHealthManager {
    static let shared = LunaHealthManager()
    var snapshot = LunaHealthSnapshot()
    var dailyHistory: [LunaHealthDailyHistoryEntry] = []
    var isAvailable = HKHealthStore.isHealthDataAvailable()
    var hasRequestedAuthorization = false
    var isRefreshing = false
    var isAnalyzingWithAI = false
    var aiAnalysisNotice: String? = nil
    var weeklyCausalReport: LunaWeeklyCausalReport? = nil
    var isGeneratingWeeklyReport = false
    var weeklyReportNotice: String? = nil
    var lastError: String? = nil
    var syncedFromDeviceLabel: String? = nil
    var lastCrossDeviceSyncAt: Date? = nil
    var isCrossDeviceSyncing = false

    static let iCloudHealthTodayKey = "luna.icloud.health.today.v1"
    static let cloudKitZoneName = "LunaPersonalZone"
    @ObservationIgnored private var kvObserver: NSObjectProtocol? = nil

    let healthStore = HKHealthStore(), defaults = UserDefaults.standard
    let authRequestedKey = "luna.health.authRequested.v1", manualMoodDayKey = "luna.health.manualMoodDay.v1"
    let manualMoodLabelKey = "luna.health.manualMoodLabel.v1", manualMoodValenceKey = "luna.health.manualMoodValence.v1"
    let behaviorTagsDayKey = "luna.health.behaviorTagsDay.v1", behaviorTagsListKey = "luna.health.behaviorTagsList.v1"

    var dayFormatter: DateFormatter { LunaFormatters.ymd }
    var watchSupplement: LunaWatchHealthSupplement?
    @ObservationIgnored private var inFlightAuthTask: Task<Error?, Never>? = nil
    @ObservationIgnored private var lastRemoteHistoryPullAt: Date? = nil

    var healthDirectoryURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LunaHealth", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }
    var snapshotFileURL: URL { healthDirectoryURL.appendingPathComponent("latest-health-snapshot.json") }
    var historyFileURL: URL { healthDirectoryURL.appendingPathComponent("daily-history-60d.json") }
    var weeklyReportFileURL: URL { healthDirectoryURL.appendingPathComponent("latest-weekly-report.json") }

    private init() {
        hasRequestedAuthorization = defaults.bool(forKey: authRequestedKey)
        loadDailyHistory(); loadCachedSnapshot(); loadWeeklyCausalReport()
        if let src = snapshot.syncedSourceDeviceName, !src.isEmpty {
            syncedFromDeviceLabel = src
        }
        LunaWatchDiaryManager.shared.onReceiveWatchHealthPayload = { [weak self] data in
            Task { @MainActor [weak self] in self?.applyWatchHealthPayload(data) }
        }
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
    }

    static func currentPeriodLabel(now: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: now)
        return (5..<11).contains(h) ? "早间" : ((11..<18).contains(h) ? "午间" : "晚间")
    }

    var coreReadTypes: Set<HKObjectType> {
        let qIds: [HKQuantityTypeIdentifier] = [.heartRate, .restingHeartRate, .heartRateVariabilitySDNN, .walkingHeartRateAverage, .oxygenSaturation, .respiratoryRate, .stepCount, .activeEnergyBurned, .appleExerciseTime, .appleStandTime, .distanceWalkingRunning]
        var types = Set<HKObjectType>(qIds.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        [HKCategoryTypeIdentifier.sleepAnalysis, .mindfulSession].compactMap { HKObjectType.categoryType(forIdentifier: $0) }.forEach { types.insert($0) }
        return types
    }

    var extendedReadTypes: Set<HKObjectType> {
        var qIds: [HKQuantityTypeIdentifier] = [
            .appleSleepingWristTemperature, .vo2Max,
            .environmentalAudioExposure, .headphoneAudioExposure, .flightsClimbed
        ]
        if #available(iOS 17.0, macOS 14.0, *) { qIds.append(.timeInDaylight) }
        var types = Set<HKObjectType>(qIds.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        types.insert(HKObjectType.workoutType())
        if #available(iOS 18.0, macOS 15.0, *) { types.insert(HKObjectType.stateOfMindType()) }
        return types
    }

    func requestAuthorizationResilient() async -> Error? {
        if let existing = inFlightAuthTask {
            return await existing.value
        }
        let task = Task<Error?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            for set in [self.coreReadTypes.union(self.extendedReadTypes), self.coreReadTypes] {
                do {
                    try await self.healthStore.requestAuthorization(toShare: [], read: set)
                    self.hasRequestedAuthorization = true
                    self.defaults.set(true, forKey: self.authRequestedKey)
                    return nil
                } catch {
                    if set == self.coreReadTypes { return error }
                }
            }
            return nil
        }
        inFlightAuthTask = task
        let err = await task.value
        inFlightAuthTask = nil
        return err
    }

    func requestAuthorizationAndRefresh() async {
        guard isAvailable else {
            lastError = nil
            await syncRemoteHealthForCompanionDevice(force: true)
            return
        }
        if let err = await requestAuthorizationResilient() {
            lastError = "健康权限请求未完成，请到系统「设置 → 健康 → Luna Agent」开启读取权限后重试。"
            _ = err
        } else {
            lastError = nil
        }
        await refreshAll()
    }

    func refreshWithAuthorizationEnsure() async {
        guard isAvailable else {
            lastError = nil
            await syncRemoteHealthForCompanionDevice(force: false)
            return
        }
        let authErr = await requestAuthorizationResilient()
        await refreshAll()
        if !snapshot.hasAnyHealthData {
            await syncRemoteHealthForCompanionDevice(force: false)
        }
        if let authErr, !snapshot.hasAnyHealthData, (lastError ?? "").isEmpty {
            lastError = "暂时读不到苹果健康数据，请到系统「设置 → 健康 → Luna Agent」确认已开启读取权限。"
            _ = authErr
        }
    }

    func recordManualMood(_ option: LunaManualMoodOption) {
        let today = dayFormatter.string(from: Date()), now = Date()
        defaults.set(today, forKey: manualMoodDayKey); defaults.set(option.rawValue, forKey: manualMoodLabelKey); defaults.set(option.valence, forKey: manualMoodValenceKey)
        var u = snapshot; u.dayKey = today; u.moodLabel = option.rawValue; u.moodValence = option.valence; u.updatedAt = now; u.moodUpdatedAt = now
        recomputeScoresAndBaselineDeltas(for: &u); snapshot = u; saveCachedSnapshot(); upsertDailyHistory(from: u)
        publishCrossDeviceHealthSnapshot(u)
    }

    func toggleBehaviorTag(_ tag: PersonalAssistantBehaviorTag) {
        let today = dayFormatter.string(from: Date())
        var cur = loadTodayBehaviorTags(for: today)
        if let idx = cur.firstIndex(of: tag.rawValue) { cur.remove(at: idx) } else { cur.append(tag.rawValue) }
        saveTodayBehaviorTags(cur, for: today)
        var u = snapshot; u.dayKey = today; u.behaviorTags = cur; u.updatedAt = Date()
        snapshot = u; saveCachedSnapshot(); upsertDailyHistory(from: u)
        publishCrossDeviceHealthSnapshot(u)
    }

    func mergeBehaviorTags(_ tags: [PersonalAssistantBehaviorTag], forDayKey dayKey: String) {
        guard !tags.isEmpty else { return }
        let today = dayFormatter.string(from: Date()), tagStrings = tags.map(\.rawValue)
        if dayKey == today {
            var cur = loadTodayBehaviorTags(for: today); let before = cur.count
            tagStrings.filter { !cur.contains($0) }.forEach { cur.append($0) }
            guard cur.count != before else { return }
            saveTodayBehaviorTags(cur, for: today)
            var u = snapshot; u.dayKey = today; u.behaviorTags = cur; u.updatedAt = Date()
            snapshot = u; saveCachedSnapshot(); upsertDailyHistory(from: u)
            publishCrossDeviceHealthSnapshot(u)
        } else {
            if let i = dailyHistory.firstIndex(where: { $0.dayKey == dayKey }) {
                tagStrings.filter { !dailyHistory[i].behaviorTags.contains($0) }.forEach { dailyHistory[i].behaviorTags.append($0) }
                dailyHistory[i].updatedAt = Date()
            } else {
                dailyHistory.append(LunaHealthDailyHistoryEntry(dayKey: dayKey, updatedAt: Date(), restingHeartRateBpm: nil, hrvMs: nil, sleepTotalMinutes: nil, sleepDeepMinutes: nil, respiratoryRate: nil, wristTempDeltaC: nil, steps: nil, activeEnergyKcal: nil, exerciseMinutes: nil, walkingHeartRateBpm: nil, vo2Max: nil, moodLabel: nil, behaviorTags: tagStrings, city: nil, isAwayFromHome: false))
            }
            trimAndSaveDailyHistory()
        }
    }

    func loadTodayBehaviorTags(for dayKey: String) -> [String] {
        if defaults.string(forKey: behaviorTagsDayKey) == dayKey, let list = defaults.stringArray(forKey: behaviorTagsListKey) { return list }
        return dailyHistory.first(where: { $0.dayKey == dayKey })?.behaviorTags ?? []
    }

    func saveTodayBehaviorTags(_ tags: [String], for dayKey: String) { defaults.set(dayKey, forKey: behaviorTagsDayKey); defaults.set(tags, forKey: behaviorTagsListKey) }

    func applyWatchHealthPayload(_ data: Data) {
        guard let sup = try? LunaJSON.decoder.decode(LunaWatchHealthSupplement.self, from: data) else { return }
        watchSupplement = sup
        var u = snapshot; mergeWatchSupplement(sup, into: &u); u.healthRefreshedAt = sup.syncedAt; u.updatedAt = sup.syncedAt
        recomputeScoresAndBaselineDeltas(for: &u); snapshot = u; saveCachedSnapshot(); upsertDailyHistory(from: u)
    }

    func mergeWatchSupplement(_ sup: LunaWatchHealthSupplement, into snap: inout LunaHealthSnapshot) {
        if snap.latestHeartRateBpm == nil, let hr = sup.latestHeartRateBpm { snap.latestHeartRateBpm = hr }
        if snap.latestHRVMs == nil, let hrv = sup.latestHRVMs { snap.latestHRVMs = hrv }
        if snap.bloodOxygenPct == nil, let spo2 = sup.latestBloodOxygenPct { snap.bloodOxygenPct = spo2 }
        if let ws = sup.todaySteps, (snap.steps ?? 0) < ws { snap.steps = ws }
        snap.dataSourceNote = "Apple Health + Apple Watch"
    }

    func refreshAll() async {
        guard isAvailable else {
            lastError = nil
            await syncRemoteHealthForCompanionDevice(force: true)
            return
        }
        guard !isRefreshing else { return }
        isRefreshing = true; defer { isRefreshing = false }

        let now = Date(), cal = Calendar.current, startOfToday = cal.startOfDay(for: now)
        let last24h = now.addingTimeInterval(-24 * 3600), last36h = now.addingTimeInterval(-36 * 3600)
        let last7d = cal.date(byAdding: .day, value: -7, to: startOfToday) ?? now.addingTimeInterval(-7 * 86400)
        let baselineWindowDays = 21, baselineStart = cal.date(byAdding: .day, value: -baselineWindowDays, to: startOfToday) ?? now.addingTimeInterval(-21 * 86400)
        let todayKey = dayFormatter.string(from: now)

        var snap = LunaHealthSnapshot(updatedAt: now, dayKey: todayKey)
        snap.healthRefreshedAt = snapshot.healthRefreshedAt; snap.moodUpdatedAt = snapshot.moodUpdatedAt
        snap.aiAnalysis = snapshot.aiAnalysis; snap.behaviorTags = loadTodayBehaviorTags(for: todayKey)

        let bpm = HKUnit.count().unitDivided(by: .minute()), ms = HKUnit.secondUnit(with: .milli)
        let pct = HKUnit.percent(), kcal = HKUnit.kilocalorie(), minU = HKUnit.minute(), vo2U = HKUnit(from: "ml/kg*min")
        let dbU = HKUnit.decibelAWeightedSoundPressureLevel()

        async let latestHR = fetchLatestQuantityWithFallback(.heartRate, unit: bpm, primarySince: last24h, fallbackSince: last7d)
        async let restingHR = fetchLatestQuantity(.restingHeartRate, unit: bpm, since: last7d)
        async let latestHRV = fetchLatestQuantityWithFallback(.heartRateVariabilitySDNN, unit: ms, primarySince: last36h, fallbackSince: last7d)
        async let avg7dHRV = fetchAverageQuantity(.heartRateVariabilitySDNN, unit: ms, since: last7d)
        async let walkingHR = fetchLatestQuantity(.walkingHeartRateAverage, unit: bpm, since: last7d)
        async let spo2Raw = fetchLatestQuantityWithFallback(.oxygenSaturation, unit: pct, primarySince: last36h, fallbackSince: last7d)
        async let respRate = fetchLatestQuantityWithFallback(.respiratoryRate, unit: bpm, primarySince: last36h, fallbackSince: last7d)
        async let wristTemp = fetchLatestQuantityWithFallback(.appleSleepingWristTemperature, unit: .degreeCelsius(), primarySince: last36h, fallbackSince: last7d)
        async let stepsSum = fetchCumulativeSum(.stepCount, unit: .count(), from: startOfToday, to: now)
        async let energySum = fetchCumulativeSum(.activeEnergyBurned, unit: kcal, from: startOfToday, to: now)
        async let exerciseSum = fetchCumulativeSum(.appleExerciseTime, unit: minU, from: startOfToday, to: now)
        async let standSum = fetchCumulativeSum(.appleStandTime, unit: minU, from: startOfToday, to: now)
        async let distanceSum = fetchCumulativeSum(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: startOfToday, to: now)
        async let flightsSum = fetchCumulativeSum(.flightsClimbed, unit: .count(), from: startOfToday, to: now)
        async let envAudioAvg = fetchAverageQuantity(.environmentalAudioExposure, unit: dbU, since: startOfToday, until: now)
        async let headphoneAudioAvg = fetchAverageQuantity(.headphoneAudioExposure, unit: dbU, since: startOfToday, until: now)
        async let daylightSum = fetchTodayDaylightMinutes(from: startOfToday, to: now)
        async let workoutsToday = fetchTodayWorkouts(from: startOfToday, to: now)
        async let vo2Val = fetchLatestQuantity(.vo2Max, unit: vo2U, since: now.addingTimeInterval(-30 * 86400))
        async let sleepStats = fetchSleepSummaryWithFallback(primarySince: last36h, fallbackSince: last7d)
        async let mindfulMins = fetchMindfulMinutes(from: startOfToday, to: now)
        async let moodState = fetchLatestStateOfMind(since: last36h)
        async let recentRawSamples = fetchRecentRawSamples(since: last7d)
        async let baseRHR = fetchAverageQuantity(.restingHeartRate, unit: bpm, since: baselineStart, until: startOfToday)
        async let baseHRV = fetchAverageQuantity(.heartRateVariabilitySDNN, unit: ms, since: baselineStart, until: startOfToday)
        async let baseResp = fetchAverageQuantity(.respiratoryRate, unit: bpm, since: baselineStart, until: startOfToday)
        async let baseTemp = fetchAverageQuantity(.appleSleepingWristTemperature, unit: .degreeCelsius(), since: baselineStart, until: startOfToday)
        async let baseSteps = fetchDailyAverageCumulative(.stepCount, unit: .count(), from: baselineStart, to: startOfToday)
        async let baseEnergy = fetchDailyAverageCumulative(.activeEnergyBurned, unit: kcal, from: baselineStart, to: startOfToday)
        async let baseExercise = fetchDailyAverageCumulative(.appleExerciseTime, unit: minU, from: baselineStart, to: startOfToday)
        async let baseSleep = fetchDailyAverageSleep(from: baselineStart, to: startOfToday)

        let (hrRes, rhrRes, hrvRes, avgHrvRes, walkRes, spo2Res, respRes, tempRes) = await (latestHR, restingHR, latestHRV, avg7dHRV, walkingHR, spo2Raw, respRate, wristTemp)
        let (stepsRes, energyRes, exRes, standRes, distRes, vo2Res, sleep) = await (stepsSum, energySum, exerciseSum, standSum, distanceSum, vo2Val, sleepStats)
        let (flightsRes, envAudioRes, headphoneAudioRes, daylightMins, workoutsList) = await (flightsSum, envAudioAvg, headphoneAudioAvg, daylightSum, workoutsToday)
        let (mindfulRes, moodRes, rawSamplesRes) = await (mindfulMins, moodState, recentRawSamples)
        let (bRHR, bHRV, bResp, bTemp, bSteps, bEnergy, bEx, bSleep) = await (baseRHR.value, baseHRV.value, baseResp.value, baseTemp.value, baseSteps, baseEnergy, baseExercise, baseSleep)

        snap.latestHeartRateBpm = hrRes.value; snap.restingHeartRateBpm = rhrRes.value; snap.latestHRVMs = hrvRes.value
        snap.avg7dHRVMs = avgHrvRes.value; snap.walkingHeartRateBpm = walkRes.value
        if let sp = spo2Res.value { snap.bloodOxygenPct = sp <= 1.5 ? sp * 100.0 : sp }
        snap.respiratoryRate = respRes.value; snap.wristTempDeltaC = tempRes.value
        if let st = stepsRes.value { snap.steps = Int(st.rounded()) }
        snap.activeEnergyKcal = energyRes.value; snap.exerciseMinutes = exRes.value; snap.standMinutes = standRes.value
        snap.walkingRunningDistanceKm = distRes.value; snap.vo2Max = vo2Res.value
        if let fl = flightsRes.value, fl > 0 { snap.flightsClimbed = Int(fl.rounded()) }
        if let db = envAudioRes.value, db > 10 { snap.environmentalAudioDb = db }
        if let hdb = headphoneAudioRes.value, hdb > 10 { snap.headphoneAudioDb = hdb }
        if let dl = daylightMins, dl > 0 { snap.timeInDaylightMinutes = dl }
        if !workoutsList.isEmpty { snap.todayWorkouts = workoutsList }
        snap.sleepTotalMinutes = sleep.total; snap.sleepDeepMinutes = sleep.deep; snap.sleepRemMinutes = sleep.rem
        snap.sleepCoreMinutes = sleep.core; snap.sleepAwakeMinutes = sleep.awake
        snap.mindfulMinutes = mindfulRes; snap.rawSamples = rawSamplesRes

        let computed = LunaHealthBaseline(windowDays: baselineWindowDays, restingHeartRateAvg: bRHR, hrvAvg: bHRV ?? avgHrvRes.value, sleepTotalMinutesAvg: bSleep.avgTotal, sleepDeepMinutesAvg: bSleep.avgDeep, respiratoryRateAvg: bResp, wristTempDeltaAvg: bTemp, dailyStepsAvg: bSteps.avg, dailyActiveEnergyAvg: bEnergy.avg, dailyExerciseMinutesAvg: bEx.avg, sampleDaysCount: max(bSteps.days, max(bEnergy.days, bSleep.days)), computedAt: now)
        snap.baseline = computed.hasAnyBaseline ? computed : snapshot.baseline

        if let m = moodRes { snap.moodValence = m.valence; snap.moodLabel = m.label; snap.moodUpdatedAt = now }
        else if defaults.string(forKey: manualMoodDayKey) == snap.dayKey, let ml = defaults.string(forKey: manualMoodLabelKey) { snap.moodLabel = ml; snap.moodValence = defaults.double(forKey: manualMoodValenceKey) }
        if let sup = watchSupplement, Date().timeIntervalSince(sup.syncedAt) < 86400 { mergeWatchSupplement(sup, into: &snap) }
        if LunaContextManager.shared.snapshot.isAwayFromHome {
            var tags = snap.behaviorTags ?? []
            if !tags.contains(PersonalAssistantBehaviorTag.businessTrip.rawValue) { tags.append(PersonalAssistantBehaviorTag.businessTrip.rawValue); snap.behaviorTags = tags; saveTodayBehaviorTags(tags, for: todayKey) }
        }

        let firstErr = [hrRes.error, rhrRes.error, hrvRes.error, stepsRes.error, spo2Res.error, sleep.error].compactMap { $0 }.first { !Self.isBenignNoDataError($0) }
        // 同日或跨午夜时，若本次查询因锁屏/瞬态不可读返回空数据，但本机已有有效健康缓存，严禁用空快照洗白已有数据
        if !snap.hasAnyHealthData && snapshot.hasAnyHealthData && snap.dayKey == snapshot.dayKey {
            if let qErr = firstErr {
                lastError = "暂时无法刷新苹果健康（已保留今日缓存），请确认手机已解锁并开启健康读取权限。"
                _ = qErr
            }
            return
        }
        if !snap.hasAnyHealthData && snapshot.hasAnyHealthData {
            // 跨日暂未采集到今日样本时，保留昨日有效快照并尝试拉取云端最新快照，避免页面空白
            await syncRemoteHealthForCompanionDevice(force: false)
            return
        }
        if !snap.hasAnyHealthData {
            await syncRemoteHealthForCompanionDevice(force: false)
            if snapshot.hasAnyHealthData {
                return
            }
        }
        if snap.hasAnyHealthData || (hasRequestedAuthorization && firstErr == nil) { snap.healthRefreshedAt = now }
        recomputeScoresAndBaselineDeltas(for: &snap); snapshot = snap; saveCachedSnapshot(); upsertDailyHistory(from: snap)

        if let qErr = firstErr, !snap.hasAnyHealthData {
            lastError = "暂时读不到苹果健康数据，请确认手机已解锁并到系统「设置 → 健康 → Luna Agent」开启读取权限。"
            _ = qErr
        } else {
            lastError = nil
            // 发布跨端快照前，先拉取并无损合并 iCloud 与服务端 60 天健康归档，避免手机仅剩本地少数天数并覆盖远端
            pullFromICloudKVStoreIfNewer()
            _ = await syncRemoteHealthHistoryFromServer(daysBack: 60, force: false)
            if snapshot.hasAnyHealthData {
                publishCrossDeviceHealthSnapshot(snapshot)
                await analyzeTodayWithFastModel(force: false)
                publishCrossDeviceHealthSnapshot(snapshot)
            }
        }
    }

    // MARK: - 跨端健康同步（iCloud 私有同步主轨 + 主控机健康快照兜底）

    private static var currentFriendlyDeviceName: String {
        #if os(iOS)
        return "你的 iPhone"
        #else
        return "你的 Mac"
        #endif
    }

    func publishCrossDeviceHealthSnapshot(_ snap: LunaHealthSnapshot) {
        let sourceName = isAvailable ? Self.currentFriendlyDeviceName : (syncedFromDeviceLabel ?? "你的 iPhone")
        let syncedAt = Date()
        let kvEnvelope = LunaHealthCrossDeviceEnvelope(
            snapshot: snap,
            recentHistory: dailyHistory,
            sourceDeviceName: sourceName,
            syncedAt: syncedAt,
            moodUpdatedAt: snap.moodUpdatedAt,
            behaviorTags: snap.behaviorTags ?? [],
            contextEnvelope: nil
        )
        if let data = try? LunaJSON.encoder.encode(kvEnvelope), data.count <= 60_000 {
            let kv = NSUbiquitousKeyValueStore.default
            kv.set(data, forKey: Self.iCloudHealthTodayKey)
            kv.synchronize()
        }
        // 若主控机支持个人助理归档，静默上报最新今日健康快照（iPhone 同时附带位置与日历快照供无 iCloud 的 Mac 回读）
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maus.isConfigured, !baseURL.isEmpty, ServerCapabilitiesStore.shared.supportsAssistantArchive else { return }
        guard isAvailable || snap.hasAnyHealthData else { return }
        let ctxEnv = isAvailable ? LunaContextManager.shared.makeCrossDeviceEnvelope() : LunaContextManager.shared.lastSyncedEnvelope
        let serverEnvelope = LunaHealthCrossDeviceEnvelope(
            snapshot: snap,
            recentHistory: dailyHistory,
            sourceDeviceName: sourceName,
            syncedAt: syncedAt,
            moodUpdatedAt: snap.moodUpdatedAt,
            behaviorTags: snap.behaviorTags ?? [],
            contextEnvelope: ctxEnv
        )
        let token = maus.resolvedToken
        Task.detached(priority: .utility) {
            guard let bodyData = try? LunaJSON.encoder.encode(serverEnvelope) else { return }
            _ = try? await APIClient.shared.sendRawJSON(
                baseURL: baseURL,
                token: token,
                path: "/api/assistant/health-snapshot",
                method: "POST",
                bodyData: bodyData,
                timeout: 12
            )
        }
    }

    func pullFromICloudKVStoreIfNewer() {
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        guard let data = kv.data(forKey: Self.iCloudHealthTodayKey),
              let envelope = try? LunaJSON.decoder.decode(LunaHealthCrossDeviceEnvelope.self, from: data) else {
            return
        }
        applyRemoteHealthEnvelope(envelope)
    }

    func applyRemoteHealthEnvelope(_ envelope: LunaHealthCrossDeviceEnvelope) {
        let prevMoodAt = snapshot.moodUpdatedAt ?? .distantPast
        let merged = LunaHealthCrossDeviceEnvelope.mergeRemote(envelope, into: snapshot, isCollectorDevice: isAvailable)
        snapshot = merged
        if !isAvailable {
            syncedFromDeviceLabel = envelope.sourceDeviceName
        }
        lastCrossDeviceSyncAt = envelope.syncedAt
        if let ctxEnv = envelope.contextEnvelope {
            LunaContextManager.shared.applyRemoteContextEnvelope(ctxEnv)
        }
        if !envelope.recentHistory.isEmpty {
            mergeRemoteHistoryEntries(envelope.recentHistory)
        }
        // 采集端合入来自 Mac 的同日心情/行为标签后必须写回 UserDefaults 与 dailyHistory，避免下次 refreshAll 冲掉
        let todayKey = dayFormatter.string(from: Date())
        if merged.dayKey == todayKey {
            if let mergedTags = merged.behaviorTags, !mergedTags.isEmpty {
                saveTodayBehaviorTags(mergedTags, for: todayKey)
            }
            if let mergedMoodAt = merged.moodUpdatedAt, mergedMoodAt > prevMoodAt, let ml = merged.moodLabel, !ml.isEmpty {
                defaults.set(todayKey, forKey: manualMoodDayKey)
                defaults.set(ml, forKey: manualMoodLabelKey)
                if let mv = merged.moodValence { defaults.set(mv, forKey: manualMoodValenceKey) }
            }
            if merged.hasAnyHealthData || !(merged.behaviorTags ?? []).isEmpty {
                upsertDailyHistory(from: merged)
            }
        }
        saveCachedSnapshot()
        lastError = nil
    }

    func mergeRemoteHistoryEntries(_ entries: [LunaHealthDailyHistoryEntry]) {
        var byDay: [String: LunaHealthDailyHistoryEntry] = [:]
        for existing in dailyHistory {
            let key = existing.dayKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            var normalized = existing
            normalized.dayKey = key
            byDay[key] = byDay[key].map { $0.merged(with: normalized) } ?? normalized
        }
        for rawEntry in entries {
            let key = rawEntry.dayKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            var entry = rawEntry
            entry.dayKey = key
            if let existing = byDay[key] {
                byDay[key] = existing.merged(with: entry)
            } else {
                byDay[key] = entry
            }
        }
        dailyHistory = byDay.values.sorted { $0.dayKey < $1.dayKey }
        trimAndSaveDailyHistory()
    }

    @discardableResult
    func syncRemoteHealthHistoryFromServer(daysBack: Int = 60, force: Bool = false) async -> [LunaHealthDailyHistoryEntry] {
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maus.isConfigured, !baseURL.isEmpty else { return [] }
        if !force, let lastPull = lastRemoteHistoryPullAt, Date().timeIntervalSince(lastPull) < 180 {
            return []
        }
        let cal = Calendar.current
        let today = Date()
        let start = cal.date(byAdding: .day, value: -max(1, daysBack), to: today) ?? today.addingTimeInterval(-Double(max(1, daysBack)) * 86400)
        let fromKey = dayFormatter.string(from: start)
        let toKey = dayFormatter.string(from: today)
        let archiveEntries = await LunaAssistantArchiveSyncService.shared.fetchRemoteHealthHistory(from: fromKey, to: toKey)
        lastRemoteHistoryPullAt = Date()
        if !archiveEntries.isEmpty {
            mergeRemoteHistoryEntries(archiveEntries)
        }
        return archiveEntries
    }

    func syncRemoteHealthForCompanionDevice(force: Bool) async {
        guard !isCrossDeviceSyncing else { return }
        let wasRefreshing = isRefreshing
        isCrossDeviceSyncing = true
        isRefreshing = true
        defer {
            isCrossDeviceSyncing = false
            if !wasRefreshing { isRefreshing = false }
        }

        // 1. 优先读取 iCloud KVStore 同步快照（三端已签通，秒级到达）
        pullFromICloudKVStoreIfNewer()

        // 2. 主控机兜底：拉取 /api/assistant/health-snapshot 与近 60 天健康归档
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maus.isConfigured, !baseURL.isEmpty else { return }
        let token = maus.resolvedToken

        if let remoteEnv: LunaHealthCrossDeviceEnvelope = try? await APIClient.shared.getDecoded(
            LunaHealthCrossDeviceEnvelope.self,
            baseURL: baseURL,
            token: token,
            path: "/api/assistant/health-snapshot",
            timeout: 8,
            coalesce: !force
        ), remoteEnv.snapshot.hasAnyHealthData {
            applyRemoteHealthEnvelope(remoteEnv)
        }

        // 同时拉取最近 60 天归档历史支撑 Mac 端 7 天柱图与 14 天因果小账单（与 iPhone 保持同口径）
        let archiveEntries = await syncRemoteHealthHistoryFromServer(daysBack: 60, force: true)
        if !archiveEntries.isEmpty {
            if !snapshot.hasAnyHealthData, let latest = archiveEntries.sorted(by: { $0.dayKey > $1.dayKey }).first {
                var rebuilt = LunaHealthSnapshot(updatedAt: latest.updatedAt, dayKey: latest.dayKey)
                rebuilt.healthRefreshedAt = latest.updatedAt
                rebuilt.restingHeartRateBpm = latest.restingHeartRateBpm
                rebuilt.latestHRVMs = latest.hrvMs
                rebuilt.sleepTotalMinutes = latest.sleepTotalMinutes
                rebuilt.sleepDeepMinutes = latest.sleepDeepMinutes
                rebuilt.respiratoryRate = latest.respiratoryRate
                rebuilt.wristTempDeltaC = latest.wristTempDeltaC
                rebuilt.steps = latest.steps
                rebuilt.activeEnergyKcal = latest.activeEnergyKcal
                rebuilt.exerciseMinutes = latest.exerciseMinutes
                rebuilt.walkingHeartRateBpm = latest.walkingHeartRateBpm
                rebuilt.vo2Max = latest.vo2Max
                rebuilt.moodLabel = latest.moodLabel
                rebuilt.behaviorTags = latest.behaviorTags
                rebuilt.syncedSourceDeviceName = "你的 iPhone"
                rebuilt.dataSourceNote = "来自你的 iPhone"
                recomputeScoresAndBaselineDeltas(for: &rebuilt)
                snapshot = rebuilt
                syncedFromDeviceLabel = "你的 iPhone"
                lastCrossDeviceSyncAt = latest.updatedAt
                saveCachedSnapshot()
            }
        }
        lastError = nil
    }

    nonisolated static func isBenignNoDataError(_ error: Error?) -> Bool {
        guard let err = error as NSError? else { return true }
        if err.domain == HKErrorDomain, let code = HKError.Code(rawValue: err.code), code == .errorNoData || code == .errorDatabaseInaccessible { return true }
        let msg = err.localizedDescription.lowercased()
        return msg.contains("no data") || msg.contains("无数据")
    }

    func causalLedgerSummary() -> LunaCausalLedgerSummary {
        let targetDays = 14, sorted = dailyHistory.sorted { $0.dayKey < $1.dayKey }
        let loggedCount = sorted.filter { $0.hrvMs != nil || $0.restingHeartRateBpm != nil || $0.sleepTotalMinutes != nil || ($0.steps ?? 0) > 0 || !$0.behaviorTags.isEmpty }.count
        guard loggedCount >= targetDays else {
            return LunaCausalLedgerSummary(loggedDaysCount: loggedCount, targetDays: targetDays, isReady: false, items: [], statusHint: "已累计 \(loggedCount)/\(targetDays) 天真实记录，还差 \(max(1, targetDays - loggedCount)) 天自动解锁个人因果对比（绝不编造结论）。")
        }
        let byDay = Dictionary(uniqueKeysWithValues: sorted.map { ($0.dayKey, $0) }), cal = Calendar.current
        let pairs: [(day: LunaHealthDailyHistoryEntry, nextDay: LunaHealthDailyHistoryEntry)] = sorted.compactMap { e in
            guard let dt = dayFormatter.date(from: e.dayKey), let nd = cal.date(byAdding: .day, value: 1, to: dt), let next = byDay[dayFormatter.string(from: nd)] else { return nil }
            return (e, next)
        }
        let impacts: [LunaCausalImpactItem] = PersonalAssistantBehaviorTag.allCases.compactMap { tag in
            let withT = pairs.filter { $0.day.behaviorTags.contains(tag.rawValue) }, withoutT = pairs.filter { !$0.day.behaviorTags.contains(tag.rawValue) }
            guard withT.count >= 2, withoutT.count >= 3 else { return nil }
            let hD = meanDelta(withT.compactMap(\.nextDay.hrvMs), withoutT.compactMap(\.nextDay.hrvMs))
            let dD = meanDelta(withT.compactMap(\.nextDay.sleepDeepMinutes), withoutT.compactMap(\.nextDay.sleepDeepMinutes))
            let rD = meanDelta(withT.compactMap(\.nextDay.restingHeartRateBpm), withoutT.compactMap(\.nextDay.restingHeartRateBpm))
            return (hD != nil || dD != nil || rD != nil) ? LunaCausalImpactItem(tag: tag, taggedDaysCount: withT.count, hrvDeltaMs: hD, deepSleepDeltaMinutes: dD, restingHRDeltaBpm: rD) : nil
        }
        let hint = impacts.isEmpty ? "已累计 \(loggedCount) 天数据，继续在有喝酒、晚吃、出差等场景点选标签（同一标签满 2 次即可出对比）。" : "基于最近 \(loggedCount) 天真实次日恢复数据分组统计，仅供个人作息复盘参考。"
        return LunaCausalLedgerSummary(loggedDaysCount: loggedCount, targetDays: targetDays, isReady: true, items: impacts, statusHint: hint)
    }

    func meanDelta(_ groupA: [Double], _ groupB: [Double]) -> Double? {
        guard !groupA.isEmpty, !groupB.isEmpty else { return nil }
        return groupA.reduce(0, +) / Double(groupA.count) - groupB.reduce(0, +) / Double(groupB.count)
    }
}
