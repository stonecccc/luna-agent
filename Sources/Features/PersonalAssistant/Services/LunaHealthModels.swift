import Foundation
#if canImport(HealthKit)
import HealthKit
#endif
import SwiftUI

// MARK: - 健康数据快照、基线、双指标预警与因果账单模型

struct LunaHealthDimensionScore: Codable, Identifiable, Equatable {
    let id: String
    let title: String; let icon: String; let weight: Double
    let score: Int?
    let primaryMetric: String; let secondaryMetric: String; let detailHint: String

    var gradeText: String {
        guard let score else { return "暂无数据" }
        return score >= 85 ? "极佳" : (score >= 70 ? "良好" : (score >= 55 ? "一般" : "需关注"))
    }
}

struct LunaHealthRawSample: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var category: String
    var valueText: String; var startDate: Date; var endDate: Date; var sourceName: String
}

struct LunaWatchHealthSupplement: Codable, Equatable {
    var latestHeartRateBpm: Double?
    var latestHRVMs: Double?
    var latestBloodOxygenPct: Double?
    var todaySteps: Int?
    var syncedAt: Date
}

struct LunaHealthBaseline: Codable, Equatable {
    var windowDays: Int = 21
    var restingHeartRateAvg: Double?; var hrvAvg: Double?
    var sleepTotalMinutesAvg: Double?; var sleepDeepMinutesAvg: Double?
    var respiratoryRateAvg: Double?; var wristTempDeltaAvg: Double?
    var dailyStepsAvg: Double?; var dailyActiveEnergyAvg: Double?; var dailyExerciseMinutesAvg: Double?
    var sampleDaysCount: Int = 0
    var computedAt: Date = Date()

    var hasAnyBaseline: Bool {
        [restingHeartRateAvg, hrvAvg, sleepTotalMinutesAvg, respiratoryRateAvg,
         wristTempDeltaAvg, dailyStepsAvg, dailyActiveEnergyAvg, dailyExerciseMinutesAvg].contains { $0 != nil }
    }
}

struct LunaBaselineDeltaItem: Codable, Identifiable, Equatable {
    var id: String; var metricName: String; var deltaText: String; var isNightCoreDeviation: Bool
}

struct LunaDualMetricAlert: Codable, Equatable {
    var title: String; var detail: String; var triggeredMetrics: [String]
}

struct LunaWorkoutSummary: Codable, Identifiable, Equatable, Sendable {
    var id: String = UUID().uuidString
    var activityName: String
    var durationMinutes: Double
    var energyKcal: Double?
    var startDate: Date

    var shortDisplay: String {
        let mins = max(1, Int(durationMinutes.rounded()))
        if let kcal = energyKcal, kcal >= 10 {
            return "\(activityName) \(mins)分（\(Int(kcal.rounded()))千卡）"
        }
        return "\(activityName) \(mins)分"
    }
}

struct LunaWeeklyCausalReport: Codable, Equatable, Sendable {
    var headline: String
    var sampleDaysCount: Int
    var energyDrains: [String]
    var energyBoosters: [String]
    var voiceAndMoodPattern: String
    var nextWeekActions: [String]
    var modelUsed: String
    var updatedAt: Date
    var dataFingerprint: String
}

struct LunaHealthDailyHistoryEntry: Codable, Identifiable, Equatable {
    var id: String { dayKey }
    var dayKey: String; var updatedAt: Date
    var restingHeartRateBpm: Double?; var hrvMs: Double?
    var sleepTotalMinutes: Double?; var sleepDeepMinutes: Double?
    var respiratoryRate: Double?; var wristTempDeltaC: Double?
    var steps: Int?; var activeEnergyKcal: Double?; var exerciseMinutes: Double?
    var walkingHeartRateBpm: Double?; var vo2Max: Double?
    var timeInDaylightMinutes: Double? = nil
    var environmentalAudioDb: Double? = nil
    var workoutSummaryText: String? = nil
    var moodLabel: String?; var behaviorTags: [String]
    var city: String?; var isAwayFromHome: Bool

    /// 字段级无损合并：保留较新非空指标，同时用较旧记录补齐空字段，行为标签取并集，防止部分同步覆盖已有生理数据
    func merged(with other: LunaHealthDailyHistoryEntry) -> LunaHealthDailyHistoryEntry {
        let primary = other.updatedAt >= self.updatedAt ? other : self
        let secondary = other.updatedAt >= self.updatedAt ? self : other
        var tags: [String] = []
        for t in (self.behaviorTags + other.behaviorTags) where !t.isEmpty && !tags.contains(t) {
            tags.append(t)
        }
        let mergedSteps: Int? = {
            switch (primary.steps, secondary.steps) {
            case let (a?, b?): return max(a, b)
            case let (a?, nil): return a
            case let (nil, b?): return b
            case (nil, nil): return nil
            }
        }()
        let primaryCity = primary.city?.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondaryCity = secondary.city?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrimaryCity = !(primaryCity?.isEmpty ?? true)
        let hasSecondaryCity = !(secondaryCity?.isEmpty ?? true)
        let mergedCity: String? = hasPrimaryCity ? primaryCity : (hasSecondaryCity ? secondaryCity : nil)
        let mergedAway: Bool = hasPrimaryCity ? primary.isAwayFromHome : (hasSecondaryCity ? secondary.isAwayFromHome : (primary.isAwayFromHome || secondary.isAwayFromHome))
        let primaryMood = primary.moodLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondaryMood = secondary.moodLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mergedMood: String? = !(primaryMood?.isEmpty ?? true) ? primaryMood : (!(secondaryMood?.isEmpty ?? true) ? secondaryMood : nil)

        return LunaHealthDailyHistoryEntry(
            dayKey: primary.dayKey.isEmpty ? secondary.dayKey : primary.dayKey,
            updatedAt: max(primary.updatedAt, secondary.updatedAt),
            restingHeartRateBpm: primary.restingHeartRateBpm ?? secondary.restingHeartRateBpm,
            hrvMs: primary.hrvMs ?? secondary.hrvMs,
            sleepTotalMinutes: primary.sleepTotalMinutes ?? secondary.sleepTotalMinutes,
            sleepDeepMinutes: primary.sleepDeepMinutes ?? secondary.sleepDeepMinutes,
            respiratoryRate: primary.respiratoryRate ?? secondary.respiratoryRate,
            wristTempDeltaC: primary.wristTempDeltaC ?? secondary.wristTempDeltaC,
            steps: mergedSteps,
            activeEnergyKcal: primary.activeEnergyKcal ?? secondary.activeEnergyKcal,
            exerciseMinutes: primary.exerciseMinutes ?? secondary.exerciseMinutes,
            walkingHeartRateBpm: primary.walkingHeartRateBpm ?? secondary.walkingHeartRateBpm,
            vo2Max: primary.vo2Max ?? secondary.vo2Max,
            timeInDaylightMinutes: primary.timeInDaylightMinutes ?? secondary.timeInDaylightMinutes,
            environmentalAudioDb: primary.environmentalAudioDb ?? secondary.environmentalAudioDb,
            workoutSummaryText: primary.workoutSummaryText ?? secondary.workoutSummaryText,
            moodLabel: mergedMood,
            behaviorTags: tags,
            city: mergedCity,
            isAwayFromHome: mergedAway
        )
    }
}

struct LunaCausalImpactItem: Identifiable, Equatable {
    var id: String { tag.rawValue }
    let tag: PersonalAssistantBehaviorTag
    let taggedDaysCount: Int
    let hrvDeltaMs: Double?; let deepSleepDeltaMinutes: Double?; let restingHRDeltaBpm: Double?

    var summaryText: String {
        var parts: [String] = []
        if let hrv = hrvDeltaMs, abs(hrv) >= 1 { parts.append(String(format: "次日 HRV %+.0f ms", hrv)) }
        if let deep = deepSleepDeltaMinutes, abs(deep) >= 3 { parts.append(String(format: "深睡 %+.0f 分", deep)) }
        if let rhr = restingHRDeltaBpm, abs(rhr) >= 0.8 { parts.append(String(format: "静息心率 %+.1f 次", rhr)) }
        return parts.isEmpty
            ? "次日恢复指标与平时基本持平（样本 \(taggedDaysCount) 次）"
            : parts.joined(separator: " · ") + "（\(taggedDaysCount) 次记录）"
    }
}

struct LunaCausalLedgerSummary: Equatable {
    let loggedDaysCount: Int; let targetDays: Int; let isReady: Bool
    let items: [LunaCausalImpactItem]; let statusHint: String
}

struct LunaHealthAIAnalysis: Codable, Equatable {
    var score: Int?; var grade: String; var recoveryLevel: String?; var periodLabel: String?
    var headline: String; var actions: [String]?; var signals: [String]; var advice: String
    var alerts: [String]; var analyzedMetrics: [String]; var modelUsed: String
    var updatedAt: Date; var dataFingerprint: String
}

struct LunaHealthSnapshot: Codable, Equatable {
    var updatedAt: Date = Date(); var dayKey: String = ""
    var healthRefreshedAt: Date? = nil; var moodUpdatedAt: Date? = nil
    var latestHeartRateBpm: Double?; var restingHeartRateBpm: Double?
    var latestHRVMs: Double?; var avg7dHRVMs: Double?; var walkingHeartRateBpm: Double?
    var sleepTotalMinutes: Double?; var sleepDeepMinutes: Double?; var sleepRemMinutes: Double?
    var sleepCoreMinutes: Double?; var sleepAwakeMinutes: Double?
    var bloodOxygenPct: Double?; var respiratoryRate: Double?; var wristTempDeltaC: Double?
    var steps: Int?; var activeEnergyKcal: Double?; var exerciseMinutes: Double?
    var standMinutes: Double?; var walkingRunningDistanceKm: Double? = nil; var vo2Max: Double?
    var timeInDaylightMinutes: Double? = nil
    var environmentalAudioDb: Double? = nil
    var headphoneAudioDb: Double? = nil
    var flightsClimbed: Int? = nil
    var todayWorkouts: [LunaWorkoutSummary]? = nil
    var moodValence: Double?; var moodLabel: String?; var mindfulMinutes: Double?
    var behaviorTags: [String]? = nil
    var baseline: LunaHealthBaseline? = nil
    var baselineDeltas: [LunaBaselineDeltaItem]? = nil
    var dualMetricAlert: LunaDualMetricAlert? = nil
    var activityLoadRatioPct: Int? = nil; var activityLoadSummary: String? = nil
    var overallScore: Int?
    var overallSummary: String = "请授权读取苹果健康数据"
    var dimensions: [LunaHealthDimensionScore] = []
    var dataSourceNote: String = "Apple Health"
    var rawSamples: [LunaHealthRawSample]? = nil
    var aiAnalysis: LunaHealthAIAnalysis? = nil
    var syncedSourceDeviceName: String? = nil

    var activeBehaviorTags: [PersonalAssistantBehaviorTag] {
        (behaviorTags ?? []).compactMap(PersonalAssistantBehaviorTag.init(rawValue:))
    }

    var recoveryTone: String {
        if dualMetricAlert != nil { return "red" }
        if let level = aiAnalysis?.recoveryLevel?.lowercased(), ["green", "yellow", "red"].contains(level) { return level }
        guard let s = aiAnalysis?.score ?? overallScore else { return "neutral" }
        return s >= 78 ? "green" : (s >= 60 ? "yellow" : "red")
    }

    var hasAnyHealthData: Bool {
        latestHeartRateBpm != nil || restingHeartRateBpm != nil || latestHRVMs != nil ||
        walkingHeartRateBpm != nil || sleepTotalMinutes != nil || bloodOxygenPct != nil ||
        respiratoryRate != nil || wristTempDeltaC != nil || (steps ?? 0) > 0 ||
        (activeEnergyKcal ?? 0) > 0 || (exerciseMinutes ?? 0) > 0 || (standMinutes ?? 0) > 0 ||
        (walkingRunningDistanceKm ?? 0) > 0 || vo2Max != nil || moodLabel != nil || (mindfulMinutes ?? 0) > 0 ||
        (timeInDaylightMinutes ?? 0) > 0 || environmentalAudioDb != nil || !(todayWorkouts ?? []).isEmpty
    }
}

enum LunaManualMoodOption: String, CaseIterable, Identifiable {
    case great = "很棒", calm = "平稳", tired = "疲惫", stressed = "压力大"
    var id: String { rawValue }
    var valence: Double {
        switch self {
        case .great: return 0.85
        case .calm: return 0.35
        case .tired: return -0.25
        case .stressed: return -0.65
        }
    }
    var icon: String {
        switch self {
        case .great: return "sun.max.fill"
        case .calm: return "leaf.fill"
        case .tired: return "moon.zzz.fill"
        case .stressed: return "bolt.heart.fill"
        }
    }
}

/// 跨端健康轻量同步信封（去除大体积原始采样数组，单条约 2–10 KB，兼容 CloudKit / iCloud KVStore / 主控机兜底）
struct LunaHealthCrossDeviceEnvelope: Codable, Equatable, Sendable {
    var snapshot: LunaHealthSnapshot
    var recentHistory: [LunaHealthDailyHistoryEntry]
    var sourceDeviceName: String
    var syncedAt: Date
    var moodUpdatedAt: Date?
    var behaviorTags: [String]
    var contextEnvelope: LunaContextCrossDeviceEnvelope?

    init(
        snapshot: LunaHealthSnapshot,
        recentHistory: [LunaHealthDailyHistoryEntry] = [],
        sourceDeviceName: String,
        syncedAt: Date = Date(),
        moodUpdatedAt: Date? = nil,
        behaviorTags: [String] = [],
        contextEnvelope: LunaContextCrossDeviceEnvelope? = nil
    ) {
        var compact = snapshot
        compact.rawSamples = nil
        compact.syncedSourceDeviceName = sourceDeviceName
        self.snapshot = compact
        let sortedHistory = recentHistory
            .filter { !$0.dayKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.dayKey < $1.dayKey }
        self.recentHistory = Array(sortedHistory.suffix(30))
        self.sourceDeviceName = sourceDeviceName
        self.syncedAt = syncedAt
        self.moodUpdatedAt = moodUpdatedAt ?? snapshot.moodUpdatedAt
        self.behaviorTags = behaviorTags.isEmpty ? (snapshot.behaviorTags ?? []) : behaviorTags
        self.contextEnvelope = contextEnvelope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshot = try c.decodeIfPresent(LunaHealthSnapshot.self, forKey: .snapshot) ?? LunaHealthSnapshot()
        recentHistory = try c.decodeIfPresent([LunaHealthDailyHistoryEntry].self, forKey: .recentHistory) ?? []
        sourceDeviceName = try c.decodeIfPresent(String.self, forKey: .sourceDeviceName) ?? "你的 iPhone"
        syncedAt = try c.decodeIfPresent(Date.self, forKey: .syncedAt) ?? Date()
        moodUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .moodUpdatedAt)
        behaviorTags = try c.decodeIfPresent([String].self, forKey: .behaviorTags) ?? []
        contextEnvelope = try c.decodeIfPresent(LunaContextCrossDeviceEnvelope.self, forKey: .contextEnvelope)
    }

    /// 跨端合并：客观生理指标仅由采集端（iPhone）主写，心情取最新时间戳、行为标签取并集
    static func mergeRemote(
        _ remote: LunaHealthCrossDeviceEnvelope,
        into local: LunaHealthSnapshot,
        isCollectorDevice: Bool
    ) -> LunaHealthSnapshot {
        var result: LunaHealthSnapshot
        if isCollectorDevice && local.hasAnyHealthData && local.dayKey == remote.snapshot.dayKey {
            // 采集端保留本地客观生理指标，只合并来自 Mac/iPad 的心情与行为标签
            result = local
        } else if remote.snapshot.hasAnyHealthData {
            result = remote.snapshot
            result.syncedSourceDeviceName = remote.sourceDeviceName
        } else {
            result = local
        }
        // 行为标签取并集（同日）
        if result.dayKey == remote.snapshot.dayKey || result.dayKey.isEmpty {
            var mergedTags = result.behaviorTags ?? []
            for t in (remote.behaviorTags + (remote.snapshot.behaviorTags ?? [])) where !mergedTags.contains(t) {
                mergedTags.append(t)
            }
            if !mergedTags.isEmpty { result.behaviorTags = mergedTags }
        }
        // 心情取最新时间戳
        let localMoodAt = local.moodUpdatedAt ?? .distantPast
        let remoteMoodAt = remote.moodUpdatedAt ?? remote.snapshot.moodUpdatedAt ?? .distantPast
        if remoteMoodAt > localMoodAt, let rMood = remote.snapshot.moodLabel, !rMood.isEmpty {
            result.moodLabel = rMood
            result.moodValence = remote.snapshot.moodValence
            result.moodUpdatedAt = remoteMoodAt
        }
        return result
    }
}
