import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - 苹果健康全指标历史波动查询引擎（日/周/月维度 + 睡眠阶段 + 本地与云端归档回退）

extension LunaHealthManager {
    func fetchMetricHistory(
        kind: LunaHealthMetricKind,
        range: LunaHealthTimeRange,
        referenceDate: Date = Date()
    ) async -> LunaHealthMetricDetailSeries {
        let now = Date(), cal = Calendar.current
        let clampedRef = min(referenceDate, now), refDayStart = cal.startOfDay(for: clampedRef)
        let isToday = cal.isDateInToday(clampedRef)
        let baseline = kind.baselineValue(from: snapshot.baseline)
        let endDate = isToday ? now : (cal.date(byAdding: .day, value: 1, to: refDayStart)?.addingTimeInterval(-1) ?? clampedRef)
        let offsetDays = range == .day ? 0 : (range == .week ? -6 : -29)
        let startDate = offsetDays == 0 ? refDayStart : (cal.date(byAdding: .day, value: offsetDays, to: refDayStart) ?? refDayStart.addingTimeInterval(Double(offsetDays) * 86400))

        guard isAvailable else {
            return await buildLocalOrArchiveFallbackSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }
        if kind == .sleep {
            let s = await fetchSleepHistorySeries(range: range, startDate: startDate, endDate: endDate, baseline: baseline)
            return s.hasData ? s : await buildLocalOrArchiveFallbackSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }
        if kind == .mindfulMinutes {
            let buckets = await fetchMindfulBuckets(range: range, startDate: startDate, endDate: endDate)
            return buckets.isEmpty
                ? await buildLocalOrArchiveFallbackSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
                : LunaHealthMetricDetailSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, buckets: buckets, sleepSegments: [], baselineValue: baseline, isFromLocalFallback: false)
        }
        guard let (hkId, unit, mult) = hkDescriptor(for: kind) else {
            return await buildLocalOrArchiveFallbackSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }

        let buckets: [LunaHealthChartBucket]
        if kind.isCumulative {
            buckets = await fetchQuantityBuckets(hkId, unit: unit, multiplier: mult, cumulative: true, range: range, startDate: startDate, endDate: endDate)
        } else {
            let primary = await fetchQuantityBuckets(hkId, unit: unit, multiplier: mult, cumulative: false, range: range, startDate: startDate, endDate: endDate)
            if primary.isEmpty && range == .day && isToday {
                let fbStart = cal.date(byAdding: .day, value: -6, to: refDayStart) ?? refDayStart.addingTimeInterval(-6 * 86400)
                buckets = await fetchQuantityBuckets(hkId, unit: unit, multiplier: mult, cumulative: false, range: .week, startDate: fbStart, endDate: endDate)
            } else {
                buckets = primary
            }
        }
        guard !buckets.isEmpty else {
            return await buildLocalOrArchiveFallbackSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }
        return LunaHealthMetricDetailSeries(kind: kind, range: range, startDate: startDate, endDate: endDate, buckets: buckets, sleepSegments: [], baselineValue: baseline, isFromLocalFallback: false)
    }

    private func hkDescriptor(for kind: LunaHealthMetricKind) -> (HKQuantityTypeIdentifier, HKUnit, Double)? {
        let bpm = HKUnit.count().unitDivided(by: .minute()), ms = HKUnit.secondUnit(with: .milli)
        switch kind {
        case .heartRate: return (.heartRate, bpm, 1.0)
        case .restingHeartRate: return (.restingHeartRate, bpm, 1.0)
        case .hrv: return (.heartRateVariabilitySDNN, ms, 1.0)
        case .steps: return (.stepCount, .count(), 1.0)
        case .activeEnergy: return (.activeEnergyBurned, .kilocalorie(), 1.0)
        case .exerciseMinutes: return (.appleExerciseTime, .minute(), 1.0)
        case .walkingRunningDistance: return (.distanceWalkingRunning, .meterUnit(with: .kilo), 1.0)
        case .bloodOxygen: return (.oxygenSaturation, .percent(), 100.0)
        case .respiratoryRate: return (.respiratoryRate, bpm, 1.0)
        case .walkingHeartRate: return (.walkingHeartRateAverage, bpm, 1.0)
        case .wristTemperature: return (.appleSleepingWristTemperature, .degreeCelsius(), 1.0)
        case .standMinutes: return (.appleStandTime, .minute(), 1.0)
        case .vo2Max: return (.vo2Max, HKUnit(from: "ml/kg*min"), 1.0)
        case .sleep, .mindfulMinutes: return nil
        }
    }

    private func fetchQuantityBuckets(
        _ id: HKQuantityTypeIdentifier, unit: HKUnit, multiplier: Double, cumulative: Bool,
        range: LunaHealthTimeRange, startDate: Date, endDate: Date
    ) async -> [LunaHealthChartBucket] {
        var interval = DateComponents()
        if range == .day { interval.hour = 1 } else { interval.day = 1 }
        let opts: HKStatisticsOptions = cumulative ? .cumulativeSum : [.discreteAverage, .discreteMin, .discreteMax]
        guard let collection = await executeStatisticsCollection(
            id, options: opts, from: startDate, to: endDate, interval: interval,
            predicateOptions: cumulative ? .strictStartDate : []
        ) else { return [] }

        var results: [LunaHealthChartBucket] = []
        collection.enumerateStatistics(from: startDate, to: endDate) { stats, _ in
            if cumulative {
                guard let sum = stats.sumQuantity()?.doubleValue(for: unit), sum > 0 else { return }
                results.append(LunaHealthChartBucket(id: "\(stats.startDate.timeIntervalSince1970)", date: stats.startDate,
                                                     label: Self.bucketLabel(for: stats.startDate, range: range), value: sum * multiplier))
            } else {
                guard let avgRaw = stats.averageQuantity()?.doubleValue(for: unit) else { return }
                let scale = (id == .oxygenSaturation) ? (avgRaw <= 1.5 ? 100.0 : 1.0) : multiplier
                let avg = avgRaw * scale
                results.append(LunaHealthChartBucket(
                    id: "\(stats.startDate.timeIntervalSince1970)", date: stats.startDate,
                    label: Self.bucketLabel(for: stats.startDate, range: range), value: avg,
                    minValue: stats.minimumQuantity().map { $0.doubleValue(for: unit) * scale } ?? avg,
                    maxValue: stats.maximumQuantity().map { $0.doubleValue(for: unit) * scale } ?? avg
                ))
            }
        }
        return results
    }

    private func fetchMindfulBuckets(range: LunaHealthTimeRange, startDate: Date, endDate: Date) async -> [LunaHealthChartBucket] {
        guard let type = HKObjectType.categoryType(forIdentifier: .mindfulSession), endDate > startDate else { return [] }
        let res: (samples: [HKSample], error: Error?) = await executeSampleQuery(type: type, from: startDate, to: endDate, ascending: true)
        let cal = Calendar.current
        var grouped: [Date: Double] = [:]
        for s in res.samples {
            let mins = s.endDate.timeIntervalSince(s.startDate) / 60.0
            guard mins > 0 else { continue }
            let bucketDate = range == .day
                ? (cal.date(from: cal.dateComponents([.year, .month, .day, .hour], from: s.startDate)) ?? cal.startOfDay(for: s.startDate))
                : cal.startOfDay(for: s.startDate)
            grouped[bucketDate, default: 0] += mins
        }
        return grouped.keys.sorted().map { dt in
            LunaHealthChartBucket(id: "\(dt.timeIntervalSince1970)", date: dt, label: Self.bucketLabel(for: dt, range: range), value: grouped[dt] ?? 0)
        }
    }

    // MARK: - 睡眠阶段

    private func fetchSleepHistorySeries(range: LunaHealthTimeRange, startDate: Date, endDate: Date, baseline: Double?) async -> LunaHealthMetricDetailSeries {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return await buildLocalOrArchiveFallbackSeries(kind: .sleep, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }
        let qStart = range == .day ? endDate.addingTimeInterval(-36 * 3600) : startDate
        let rawSamples: [HKCategorySample] = await executeSampleQuery(type: sleepType, from: qStart, to: endDate, ascending: true).samples
        guard !rawSamples.isEmpty else {
            return await buildLocalOrArchiveFallbackSeries(kind: .sleep, range: range, startDate: startDate, endDate: endDate, baseline: baseline)
        }

        if range == .day {
            let anchorEnd = rawSamples.map(\.endDate).max() ?? endDate
            let cutoff = anchorEnd.addingTimeInterval(-18 * 3600)
            let segments: [LunaSleepStageSegment] = rawSamples.compactMap { s in
                guard s.endDate >= cutoff, s.endDate > s.startDate,
                      let stage = mapSleepStage(HKCategoryValueSleepAnalysis(rawValue: s.value)) else { return nil }
                return LunaSleepStageSegment(id: s.uuid.uuidString, stage: stage, startDate: s.startDate, endDate: s.endDate)
            }
            let hoursOf: (LunaSleepStageKind) -> Double = { st in segments.filter { $0.stage == st }.reduce(0) { $0 + $1.minutes } / 60.0 }
            let totalH = segments.filter { $0.stage != .awake }.reduce(0.0) { $0 + $1.minutes } / 60.0
            let buckets = totalH > 0 ? [LunaHealthChartBucket(
                id: "sleep-latest", date: anchorEnd, label: "最近一次", value: totalH,
                sleepDeepHours: hoursOf(.deep), sleepCoreHours: hoursOf(.core), sleepRemHours: hoursOf(.rem), sleepAwakeHours: hoursOf(.awake)
            )] : []
            return LunaHealthMetricDetailSeries(
                kind: .sleep, range: range, startDate: segments.first?.startDate ?? startDate,
                endDate: segments.last?.endDate ?? endDate, buckets: buckets, sleepSegments: segments,
                baselineValue: baseline, isFromLocalFallback: false
            )
        } else {
            let cal = Calendar.current
            var byDay: [Date: (d: Double, c: Double, r: Double, a: Double)] = [:]
            for s in rawSamples {
                let hrs = s.endDate.timeIntervalSince(s.startDate) / 3600.0
                guard hrs > 0, let stage = mapSleepStage(HKCategoryValueSleepAnalysis(rawValue: s.value)) else { continue }
                let day = cal.startOfDay(for: s.endDate)
                var cur = byDay[day] ?? (0, 0, 0, 0)
                switch stage {
                case .deep: cur.d += hrs
                case .core: cur.c += hrs
                case .rem: cur.r += hrs
                case .awake: cur.a += hrs
                }
                byDay[day] = cur
            }
            let buckets: [LunaHealthChartBucket] = byDay.keys.sorted().compactMap { day in
                guard let v = byDay[day], v.d + v.c + v.r >= 0.5 else { return nil }
                return LunaHealthChartBucket(
                    id: "\(day.timeIntervalSince1970)", date: day, label: Self.bucketLabel(for: day, range: range),
                    value: v.d + v.c + v.r, sleepDeepHours: v.d, sleepCoreHours: v.c, sleepRemHours: v.r, sleepAwakeHours: v.a
                )
            }
            return LunaHealthMetricDetailSeries(kind: .sleep, range: range, startDate: startDate, endDate: endDate,
                                                buckets: buckets, sleepSegments: [], baselineValue: baseline, isFromLocalFallback: false)
        }
    }

    private func mapSleepStage(_ raw: HKCategoryValueSleepAnalysis?) -> LunaSleepStageKind? {
        switch raw {
        case .awake: return .awake
        case .asleepREM: return .rem
        case .asleepCore, .asleepUnspecified: return .core
        case .asleepDeep: return .deep
        default: return nil
        }
    }

    // MARK: - 本地 60 天缓存 + 已连接服务端历史归档回退

    private func buildLocalOrArchiveFallbackSeries(
        kind: LunaHealthMetricKind, range: LunaHealthTimeRange, startDate: Date, endDate: Date, baseline: Double?
    ) async -> LunaHealthMetricDetailSeries {
        let cal = Calendar.current
        let startDay = cal.startOfDay(for: startDate), endDay = cal.startOfDay(for: endDate)
        let fromKey = dayFormatter.string(from: startDay), toKey = dayFormatter.string(from: endDay)
        var merged = Dictionary(uniqueKeysWithValues: dailyHistory.filter { $0.dayKey >= fromKey && $0.dayKey <= toKey }.map { ($0.dayKey, $0) })

        var usedServerArchive = false
        if fromKey < LunaAssistantArchiveSyncService.shared.retentionCutoffDayKey() || merged.isEmpty {
            let remote = await LunaAssistantArchiveSyncService.shared.fetchRemoteHealthHistory(from: fromKey, to: toKey)
            for entry in remote where entry.dayKey >= fromKey && entry.dayKey <= toKey && merged[entry.dayKey] == nil {
                merged[entry.dayKey] = entry
                usedServerArchive = true
            }
        }

        let buckets: [LunaHealthChartBucket] = merged.values.sorted { $0.dayKey < $1.dayKey }.compactMap { entry in
            guard let date = dayFormatter.date(from: entry.dayKey), date >= startDay, date <= endDate,
                  let v = historyValue(for: kind, entry: entry), v > 0 else { return nil }
            let deepH = (kind == .sleep) ? entry.sleepDeepMinutes.map { $0 / 60.0 } : nil
            let coreH = (kind == .sleep && deepH != nil) ? max(0, v - (deepH ?? 0)) : nil
            return LunaHealthChartBucket(
                id: "hist-\(entry.dayKey)", date: date, label: Self.bucketLabel(for: date, range: range == .day ? .week : range),
                value: v, sleepDeepHours: deepH, sleepCoreHours: coreH
            )
        }
        return LunaHealthMetricDetailSeries(
            kind: kind, range: range, startDate: startDate, endDate: endDate, buckets: buckets, sleepSegments: [],
            baselineValue: baseline, isFromLocalFallback: !usedServerArchive, isFromServerArchive: usedServerArchive
        )
    }

    private func historyValue(for kind: LunaHealthMetricKind, entry: LunaHealthDailyHistoryEntry) -> Double? {
        switch kind {
        case .restingHeartRate: return entry.restingHeartRateBpm
        case .hrv: return entry.hrvMs
        case .sleep: return entry.sleepTotalMinutes.map { $0 / 60.0 }
        case .respiratoryRate: return entry.respiratoryRate
        case .wristTemperature: return entry.wristTempDeltaC
        case .steps: return entry.steps.map(Double.init)
        case .activeEnergy: return entry.activeEnergyKcal
        case .exerciseMinutes: return entry.exerciseMinutes
        case .walkingHeartRate: return entry.walkingHeartRateBpm
        case .vo2Max: return entry.vo2Max
        default: return nil
        }
    }

    private static let hourLabelFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH时"; return f }()
    private static let monthDayFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "M/d"; return f }()
    private static let weekdayFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "E"; return f }()

    nonisolated static func bucketLabel(for date: Date, range: LunaHealthTimeRange) -> String {
        switch range {
        case .day: return hourLabelFormatter.string(from: date)
        case .week: return "\(monthDayFormatter.string(from: date)) \(weekdayFormatter.string(from: date).replacingOccurrences(of: "周", with: ""))"
        case .month: return monthDayFormatter.string(from: date)
        }
    }
}
