import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

extension LunaHealthManager {
    // MARK: - 通用 HealthKit Async 查询 Helper

    func executeSampleQuery<T: HKSample>(
        type: HKSampleType,
        from start: Date,
        to end: Date = Date(),
        limit: Int = HKObjectQueryNoLimit,
        ascending: Bool? = nil,
        options: HKQueryOptions = []
    ) async -> (samples: [T], error: Error?) {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: options)
        let sort: [NSSortDescriptor]? = ascending.map {
            [NSSortDescriptor(key: $0 ? HKSampleSortIdentifierStartDate : HKSampleSortIdentifierEndDate, ascending: $0)]
        }
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: sort) { _, samples, error in
                cont.resume(returning: ((samples as? [T]) ?? [], Self.isBenignNoDataError(error) ? nil : error))
            }
            healthStore.execute(q)
        }
    }

    func executeStatisticsQuery(
        _ id: HKQuantityTypeIdentifier,
        options: HKStatisticsOptions,
        from start: Date,
        to end: Date = Date()
    ) async -> (stats: HKStatistics?, error: Error?) {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return (nil, nil) }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { cont in
            let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: options) { _, stats, error in
                cont.resume(returning: (stats, Self.isBenignNoDataError(error) ? nil : error))
            }
            healthStore.execute(q)
        }
    }

    func executeStatisticsCollection(
        _ id: HKQuantityTypeIdentifier,
        options: HKStatisticsOptions,
        from start: Date,
        to end: Date,
        interval: DateComponents,
        predicateOptions: HKQueryOptions = []
    ) async -> HKStatisticsCollection? {
        guard let type = HKObjectType.quantityType(forIdentifier: id), end > start else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: predicateOptions)
        return await withCheckedContinuation { cont in
            let q = HKStatisticsCollectionQuery(
                quantityType: type, quantitySamplePredicate: predicate, options: options,
                anchorDate: start, intervalComponents: interval
            )
            q.initialResultsHandler = { _, collection, _ in cont.resume(returning: collection) }
            healthStore.execute(q)
        }
    }

    // MARK: - HealthKit Queries

    func fetchRecentRawSamples(since: Date) async -> [LunaHealthRawSample] {
        async let hrv = fetchRecentQuantitySamples(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), since: since, limit: 8, category: "HRV") { "\(Int($0.rounded())) ms" }
        async let hr = fetchRecentQuantitySamples(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), since: since, limit: 8, category: "心率") { "\(Int($0.rounded())) 次/分" }
        async let spo2 = fetchRecentQuantitySamples(.oxygenSaturation, unit: .percent(), since: since, limit: 6, category: "血氧") { "\(Int(($0 <= 1.5 ? $0 * 100.0 : $0).rounded()))%" }
        async let sleep = fetchRecentSleepSamples(since: since, limit: 12)
        let all = await (hrv, hr, spo2, sleep)
        return (all.0 + all.1 + all.2 + all.3).sorted { $0.endDate > $1.endDate }
    }

    func fetchRecentQuantitySamples(
        _ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, limit: Int,
        category: String, format: @escaping (Double) -> String
    ) async -> [LunaHealthRawSample] {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return [] }
        let res: (samples: [HKQuantitySample], error: Error?) = await executeSampleQuery(type: type, from: since, limit: limit, ascending: false)
        return res.samples.map { s in
            LunaHealthRawSample(id: s.uuid.uuidString, category: category, valueText: format(s.quantity.doubleValue(for: unit)),
                                startDate: s.startDate, endDate: s.endDate, sourceName: s.sourceRevision.source.name)
        }
    }

    func fetchRecentSleepSamples(since: Date, limit: Int) async -> [LunaHealthRawSample] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let res: (samples: [HKCategorySample], error: Error?) = await executeSampleQuery(type: type, from: since, limit: limit, ascending: false)
        return res.samples.compactMap { s in
            let mins = Int((s.endDate.timeIntervalSince(s.startDate) / 60.0).rounded())
            guard mins > 0 else { return nil }
            let prefix: String
            switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
            case .asleepDeep: prefix = "深度睡眠"
            case .asleepREM: prefix = "REM 睡眠"
            case .asleepCore: prefix = "核心睡眠"
            case .awake: prefix = "清醒"
            case .inBed: prefix = "卧床"
            default: prefix = "睡眠"
            }
            return LunaHealthRawSample(id: s.uuid.uuidString, category: "睡眠", valueText: "\(prefix) \(mins) 分",
                                       startDate: s.startDate, endDate: s.endDate, sourceName: s.sourceRevision.source.name)
        }
    }

    func fetchLatestQuantityWithFallback(_ id: HKQuantityTypeIdentifier, unit: HKUnit, primarySince: Date, fallbackSince: Date) async -> (value: Double?, error: Error?) {
        let primary = await fetchLatestQuantity(id, unit: unit, since: primarySince)
        return primary.value != nil ? primary : await fetchLatestQuantity(id, unit: unit, since: fallbackSince)
    }

    func fetchLatestQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date) async -> (value: Double?, error: Error?) {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return (nil, nil) }
        let res: (samples: [HKQuantitySample], error: Error?) = await executeSampleQuery(type: type, from: since, limit: 1, ascending: false)
        return (res.samples.first?.quantity.doubleValue(for: unit), res.error)
    }

    func fetchAverageQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, until end: Date = Date()) async -> (value: Double?, error: Error?) {
        let res = await executeStatisticsQuery(id, options: .discreteAverage, from: since, to: end)
        return (res.stats?.averageQuantity()?.doubleValue(for: unit), res.error)
    }

    func fetchCumulativeSum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> (value: Double?, error: Error?) {
        let res = await executeStatisticsQuery(id, options: .cumulativeSum, from: start, to: end)
        return (res.stats?.sumQuantity()?.doubleValue(for: unit), res.error)
    }

    func fetchDailyAverageCumulative(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> (avg: Double?, days: Int) {
        var interval = DateComponents(); interval.day = 1
        guard let collection = await executeStatisticsCollection(id, options: .cumulativeSum, from: start, to: end, interval: interval, predicateOptions: .strictStartDate) else {
            return (nil, 0)
        }
        var values: [Double] = []
        collection.enumerateStatistics(from: start, to: max(start, end.addingTimeInterval(-1))) { stats, _ in
            if let sum = stats.sumQuantity()?.doubleValue(for: unit), sum > 0 { values.append(sum) }
        }
        return values.isEmpty ? (nil, 0) : (values.reduce(0, +) / Double(values.count), values.count)
    }

    func fetchDailyAverageSleep(from start: Date, to end: Date) async -> (avgTotal: Double?, avgDeep: Double?, days: Int) {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis), end > start else { return (nil, nil, 0) }
        let res: (samples: [HKCategorySample], error: Error?) = await executeSampleQuery(type: type, from: start, to: end, ascending: true)
        guard !res.samples.isEmpty else { return (nil, nil, 0) }
        let cal = Calendar.current
        var totalByDay: [Date: Double] = [:], deepByDay: [Date: Double] = [:]
        for s in res.samples {
            let mins = s.endDate.timeIntervalSince(s.startDate) / 60.0
            guard mins > 0, let stage = HKCategoryValueSleepAnalysis(rawValue: s.value) else { continue }
            let day = cal.startOfDay(for: s.endDate)
            switch stage {
            case .asleepDeep: totalByDay[day, default: 0] += mins; deepByDay[day, default: 0] += mins
            case .asleepREM, .asleepCore, .asleepUnspecified: totalByDay[day, default: 0] += mins
            default: break
            }
        }
        let validTotals = totalByDay.values.filter { $0 >= 120 }, validDeeps = deepByDay.values.filter { $0 > 5 }
        return (
            validTotals.isEmpty ? nil : validTotals.reduce(0, +) / Double(validTotals.count),
            validDeeps.isEmpty ? nil : validDeeps.reduce(0, +) / Double(validDeeps.count),
            validTotals.count
        )
    }

    func fetchSleepSummaryWithFallback(primarySince: Date, fallbackSince: Date) async -> (total: Double?, deep: Double?, rem: Double?, core: Double?, awake: Double?, error: Error?) {
        let primary = await fetchSleepSummary(since: primarySince)
        return primary.total != nil ? primary : await fetchSleepSummary(since: fallbackSince)
    }

    func fetchSleepSummary(since: Date) async -> (total: Double?, deep: Double?, rem: Double?, core: Double?, awake: Double?, error: Error?) {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return (nil, nil, nil, nil, nil, nil) }
        let res: (samples: [HKCategorySample], error: Error?) = await executeSampleQuery(type: type, from: since, ascending: true)
        guard !res.samples.isEmpty else { return (nil, nil, nil, nil, nil, res.error) }
        let cutoff = (res.samples.map(\.endDate).max() ?? Date()).addingTimeInterval(-18 * 3600)
        var deep = 0.0, rem = 0.0, core = 0.0, unspec = 0.0, awake = 0.0, inBed = 0.0
        for s in res.samples where s.endDate >= cutoff {
            let mins = s.endDate.timeIntervalSince(s.startDate) / 60.0
            guard mins > 0, let stage = HKCategoryValueSleepAnalysis(rawValue: s.value) else { continue }
            switch stage {
            case .asleepDeep: deep += mins
            case .asleepREM: rem += mins
            case .asleepCore: core += mins
            case .asleepUnspecified: unspec += mins
            case .awake: awake += mins
            case .inBed: inBed += mins
            default: break
            }
        }
        let asleep = deep + rem + core + unspec
        let total = asleep > 0 ? asleep : (inBed > 30 ? inBed : 0)
        return (total > 0 ? total : nil, deep > 0 ? deep : nil, rem > 0 ? rem : nil, core > 0 ? core : nil, awake > 0 ? awake : nil, res.error)
    }

    func fetchMindfulMinutes(from start: Date, to end: Date) async -> Double? {
        guard let type = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return nil }
        let res: (samples: [HKSample], error: Error?) = await executeSampleQuery(type: type, from: start, to: end)
        let mins = res.samples.reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) / 60.0 }
        return mins > 0 ? mins : nil
    }

    func fetchLatestStateOfMind(since: Date) async -> (valence: Double, label: String)? {
        guard #available(iOS 18.0, macOS 15.0, *) else { return nil }
        let res: (samples: [HKStateOfMind], error: Error?) = await executeSampleQuery(type: HKObjectType.stateOfMindType(), from: since, limit: 1, ascending: false)
        guard let v = res.samples.first?.valence else { return nil }
        let label = v >= 0.45 ? "愉悦" : (v >= 0.05 ? "平稳" : (v >= -0.45 ? "偏低落" : "压力大"))
        return (v, label)
    }

    func fetchTodayDaylightMinutes(from start: Date, to end: Date) async -> Double? {
        guard #available(iOS 17.0, macOS 14.0, *) else { return nil }
        let res = await fetchCumulativeSum(.timeInDaylight, unit: .minute(), from: start, to: end)
        guard let val = res.value, val > 0 else { return nil }
        return val
    }

    func fetchTodayWorkouts(from start: Date, to end: Date) async -> [LunaWorkoutSummary] {
        let res: (samples: [HKWorkout], error: Error?) = await executeSampleQuery(
            type: HKObjectType.workoutType(),
            from: start,
            to: end,
            limit: 12,
            ascending: false
        )
        return res.samples.compactMap { w in
            let mins = w.duration / 60.0
            guard mins >= 3 else { return nil }
            let kcal: Double? = {
                if #available(iOS 16.0, macOS 13.0, *),
                   let activeType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
                   let stats = w.statistics(for: activeType),
                   let sum = stats.sumQuantity()
                {
                    return sum.doubleValue(for: .kilocalorie())
                }
                return nil
            }()
            return LunaWorkoutSummary(
                id: w.uuid.uuidString,
                activityName: Self.workoutActivityDisplayName(w.workoutActivityType),
                durationMinutes: mins,
                energyKcal: kcal,
                startDate: w.startDate
            )
        }
    }

    nonisolated static func workoutActivityDisplayName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "跑步"
        case .walking: return "健走"
        case .cycling: return "骑行"
        case .swimming: return "游泳"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "力量训练"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "瑜伽"
        case .pilates: return "普拉提"
        case .badminton: return "羽毛球"
        case .tennis: return "网球"
        case .tableTennis: return "乒乓球"
        case .basketball: return "篮球"
        case .golf: return "高尔夫"
        case .hiking: return "徒步"
        case .elliptical: return "椭圆机"
        case .rowing: return "划船机"
        case .coreTraining: return "核心训练"
        case .mindAndBody, .flexibility: return "拉伸放松"
        default: return "体能训练"
        }
    }

    // MARK: - Persistence（最新快照 + 最近 60 天按日历史 JSON）

    func loadCachedSnapshot() {
        let todayKey = dayFormatter.string(from: Date())
        guard let data = try? Data(contentsOf: snapshotFileURL),
              var decoded = try? LunaJSON.decoder.decode(LunaHealthSnapshot.self, from: data) else {
            var empty = LunaHealthSnapshot(dayKey: todayKey)
            empty.behaviorTags = loadTodayBehaviorTags(for: todayKey)
            recomputeScoresAndBaselineDeltas(for: &empty)
            snapshot = empty
            return
        }
        if decoded.healthRefreshedAt == nil && decoded.hasAnyHealthData { decoded.healthRefreshedAt = decoded.updatedAt }
        if decoded.moodUpdatedAt == nil && decoded.moodLabel != nil { decoded.moodUpdatedAt = decoded.healthRefreshedAt ?? decoded.updatedAt }
        if decoded.dayKey == todayKey {
            let savedTags = loadTodayBehaviorTags(for: todayKey)
            if !savedTags.isEmpty { decoded.behaviorTags = savedTags }
        }
        recomputeScoresAndBaselineDeltas(for: &decoded)
        snapshot = decoded
    }

    func saveCachedSnapshot() {
        if let data = try? LunaJSON.encoder.encode(snapshot) { try? data.write(to: snapshotFileURL, options: .atomic) }
    }

    func loadWeeklyCausalReport() {
        guard let data = try? Data(contentsOf: weeklyReportFileURL),
              let decoded = try? LunaJSON.decoder.decode(LunaWeeklyCausalReport.self, from: data) else {
            weeklyCausalReport = nil; return
        }
        weeklyCausalReport = decoded
    }

    func saveWeeklyCausalReport() {
        guard let report = weeklyCausalReport,
              let data = try? LunaJSON.encoder.encode(report) else { return }
        try? data.write(to: weeklyReportFileURL, options: .atomic)
    }

    func loadDailyHistory() {
        guard let data = try? Data(contentsOf: historyFileURL),
              let decoded = try? LunaJSON.decoder.decode([LunaHealthDailyHistoryEntry].self, from: data) else {
            dailyHistory = []; return
        }
        dailyHistory = decoded.sorted { $0.dayKey < $1.dayKey }
    }

    func upsertDailyHistory(from snap: LunaHealthSnapshot) {
        let todayKey = dayFormatter.string(from: Date())
        let key = snap.dayKey.isEmpty ? todayKey : snap.dayKey
        let ctx = LunaContextManager.shared.snapshot
        var mergedTags = dailyHistory.first(where: { $0.dayKey == key })?.behaviorTags ?? []
        (snap.behaviorTags ?? []).filter { !mergedTags.contains($0) }.forEach { mergedTags.append($0) }
        let workoutSummary: String? = (snap.todayWorkouts ?? []).isEmpty
            ? nil
            : (snap.todayWorkouts ?? []).prefix(3).map(\.shortDisplay).joined(separator: "、")
        let entry = LunaHealthDailyHistoryEntry(
            dayKey: key, updatedAt: Date(), restingHeartRateBpm: snap.restingHeartRateBpm, hrvMs: snap.latestHRVMs,
            sleepTotalMinutes: snap.sleepTotalMinutes, sleepDeepMinutes: snap.sleepDeepMinutes,
            respiratoryRate: snap.respiratoryRate, wristTempDeltaC: snap.wristTempDeltaC,
            steps: snap.steps, activeEnergyKcal: snap.activeEnergyKcal, exerciseMinutes: snap.exerciseMinutes,
            walkingHeartRateBpm: snap.walkingHeartRateBpm, vo2Max: snap.vo2Max,
            timeInDaylightMinutes: snap.timeInDaylightMinutes,
            environmentalAudioDb: snap.environmentalAudioDb,
            workoutSummaryText: workoutSummary,
            moodLabel: snap.moodLabel,
            behaviorTags: key == todayKey ? (snap.behaviorTags ?? []) : mergedTags,
            city: ctx.currentLocation?.city, isAwayFromHome: ctx.isAwayFromHome
        )
        if let idx = dailyHistory.firstIndex(where: { $0.dayKey == key }) {
            var updated = dailyHistory[idx].merged(with: entry)
            if key == todayKey { updated.behaviorTags = snap.behaviorTags ?? [] }
            dailyHistory[idx] = updated
        } else {
            dailyHistory.append(entry)
        }
        trimAndSaveDailyHistory()
    }

    func trimAndSaveDailyHistory() {
        dailyHistory.sort { $0.dayKey < $1.dayKey }
        // 安全铁律：绝不在此盲删超过 60 天的本地历史；仅在服务端归档确认后由 pruneSyncedHistoryOlderThan 清理
        if let data = try? LunaJSON.encoder.encode(dailyHistory) { try? data.write(to: historyFileURL, options: .atomic) }
    }

    @discardableResult
    func pruneSyncedHistoryOlderThan(cutoffDayKey: String, confirmedDates: Set<String>) -> Int {
        guard !confirmedDates.isEmpty else { return 0 }
        let before = dailyHistory.count
        dailyHistory.removeAll { $0.dayKey < cutoffDayKey && confirmedDates.contains($0.dayKey) }
        let removed = before - dailyHistory.count
        if removed > 0 { trimAndSaveDailyHistory() }
        return removed
    }
}
