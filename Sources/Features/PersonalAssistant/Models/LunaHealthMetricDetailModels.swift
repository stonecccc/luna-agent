import Foundation
import SwiftUI

// MARK: - 苹果健康全指标详情页数据模型

enum LunaHealthTimeRange: String, CaseIterable, Identifiable {
    case day = "日", week = "周", month = "月"
    var id: String { rawValue }
    var subtitle: String { self == .day ? "今天 · 按小时" : (self == .week ? "最近 7 天" : "最近 30 天") }
    var daysCount: Int { self == .day ? 1 : (self == .week ? 7 : 30) }
}

enum LunaHealthChartStyle {
    case rangeBar, bar, lineArea, sleepStages
}

enum LunaHealthMetricKind: String, CaseIterable, Identifiable, Hashable {
    case heartRate, restingHeartRate, hrv, sleep, steps, activeEnergy, exerciseMinutes
    case walkingRunningDistance, bloodOxygen, respiratoryRate, walkingHeartRate
    case wristTemperature, standMinutes, vo2Max, mindfulMinutes

    var id: String { rawValue }

    private var meta: (title: String, short: String?, icon: String, tint: Color, unit: String, style: LunaHealthChartStyle, desc: String) {
        switch self {
        case .heartRate:
            return ("心率", nil, "heart.fill", Color(red: 0.96, green: 0.26, blue: 0.32), "次/分", .rangeBar,
                    "记录全天心跳快慢波动，平时在安静状态下平稳、运动时自然升高属于正常规律。")
        case .restingHeartRate:
            return ("静息心率", nil, "heart.text.square.fill", Color(red: 0.96, green: 0.26, blue: 0.32), "次/分", .lineArea,
                    "安静休息时的心跳速度。长期越平稳偏低通常代表体能恢复越好，连续升高可能是累了或没睡够。")
        case .hrv:
            return ("心率变异性 (HRV)", "手表 HRV", "waveform.path.ecg", Color(red: 0.92, green: 0.28, blue: 0.56), "ms", .lineArea,
                    "反映身体恢复与抗压弹性。数值比自己平时高，通常说明睡得好、状态足；连续走低时适合早点休息。")
        case .sleep:
            return ("睡眠", nil, "bed.double.fill", Color(red: 0.36, green: 0.42, blue: 0.95), "小时", .sleepStages,
                    "记录昨晚到今晨的睡眠总时长与深度、核心、快速眼动等阶段分布，帮助看清睡得够不够、实不实。")
        case .steps:
            return ("步数", nil, "figure.walk", Color(red: 1.0, green: 0.46, blue: 0.16), "步", .bar,
                    "统计手机和手表全天累计行走步数，按小时或按天查看每天活动节奏。")
        case .activeEnergy:
            return ("活动能量", nil, "flame.fill", Color(red: 0.98, green: 0.32, blue: 0.24), "千卡", .bar,
                    "记录走路、站立、运动等日常活动额外消耗的热量，不含基础代谢。")
        case .exerciseMinutes:
            return ("锻炼时长", nil, "figure.run", Color(red: 0.20, green: 0.78, blue: 0.35), "分钟", .bar,
                    "统计每天达到快走及以上强度的活跃锻炼分钟数，帮助保持规律运动习惯。")
        case .walkingRunningDistance:
            return ("步行与跑步距离", "步行距离", "map.fill", Color(red: 1.0, green: 0.46, blue: 0.16), "公里", .bar,
                    "统计每天步行与跑步累计前进的公里数。")
        case .bloodOxygen:
            return ("血氧饱和度", "血氧", "lungs.fill", Color(red: 0.12, green: 0.58, blue: 0.98), "%", .lineArea,
                    "血液中携带氧气的比例，健康人群日常一般在 95% 到 100% 之间。")
        case .respiratoryRate:
            return ("呼吸频率", nil, "wind", Color(red: 0.18, green: 0.74, blue: 0.78), "次/分", .lineArea,
                    "每分钟呼吸次数，主要在夜间睡眠时采集；连续明显偏高可多留意休息和状态。")
        case .walkingHeartRate:
            return ("步行平均心率", "步行心率", "figure.walk.motion", Color(red: 0.96, green: 0.26, blue: 0.32), "次/分", .lineArea,
                    "日常散步或通勤步行时的平均心跳，可侧面反映心肺轻松程度。")
        case .wristTemperature:
            return ("夜间手腕温度", "手腕温度", "thermometer.medium", Color(red: 0.46, green: 0.44, blue: 0.92), "℃", .lineArea,
                    "夜间睡眠时的手腕温度变化，连续波动常与作息变化或身体疲劳有关。")
        case .standMinutes:
            return ("站立时长", nil, "figure.stand", Color(red: 0.18, green: 0.68, blue: 0.92), "分钟", .bar,
                    "每天起身站立与轻度走动的累计分钟数，减少久坐疲劳。")
        case .vo2Max:
            return ("最大摄氧量", "最大摄氧量", "bolt.heart.fill", Color(red: 0.66, green: 0.38, blue: 0.94), "ml/kg·min", .lineArea,
                    "衡量心肺耐力的常用指标，规律有氧运动会让它逐步提升。")
        case .mindfulMinutes:
            return ("正念时长", nil, "brain.head.profile", Color(red: 0.22, green: 0.78, blue: 0.66), "分钟", .bar,
                    "深呼吸、冥想或主动放松的累计时长。")
        }
    }

    var title: String { meta.title }
    var shortTitle: String { meta.short ?? meta.title }
    var icon: String { meta.icon }
    var tint: Color { meta.tint }
    var unitText: String { meta.unit }
    var chartStyle: LunaHealthChartStyle { meta.style }
    var isCumulative: Bool { chartStyle == .bar }
    var friendlyExplanation: String { meta.desc }

    func formatValue(_ value: Double) -> String {
        switch self {
        case .steps:
            return NumberFormatter.localizedString(from: NSNumber(value: Int(value.rounded())), number: .decimal)
        case .sleep:
            let m = Int((value * 60.0).rounded())
            return m % 60 > 0 ? "\(m / 60)小时\(m % 60)分" : "\(m / 60)小时"
        case .walkingRunningDistance, .wristTemperature:
            return String(format: "%.2f", value)
        case .respiratoryRate, .vo2Max:
            return String(format: "%.1f", value)
        default:
            return "\(Int(value.rounded()))"
        }
    }

    func formatCompactValue(_ value: Double) -> String {
        switch self {
        case .sleep:
            let m = Int((value * 60.0).rounded())
            return m % 60 > 0 ? "\(m / 60)h\(m % 60)m" : "\(m / 60)h"
        case .steps:
            return value >= 10000 ? String(format: "%.1f万", value / 10000.0) : "\(Int(value.rounded()))"
        default:
            return formatValue(value)
        }
    }

    func currentDisplayValue(from s: LunaHealthSnapshot) -> String? {
        switch self {
        case .heartRate: return s.latestHeartRateBpm.map { "\(Int($0.rounded())) 次/分" }
        case .restingHeartRate: return s.restingHeartRateBpm.map { "\(Int($0.rounded())) 次/分" }
        case .hrv: return s.latestHRVMs.map { "\(Int($0.rounded())) ms" }
        case .sleep: return s.sleepTotalMinutes.map { formatCompactValue($0 / 60.0) }
        case .steps: return s.steps.map { "\(NumberFormatter.localizedString(from: NSNumber(value: $0), number: .decimal)) 步" }
        case .activeEnergy: return s.activeEnergyKcal.map { "\(Int($0.rounded())) 千卡" }
        case .exerciseMinutes: return s.exerciseMinutes.map { "\(Int($0.rounded())) 分钟" }
        case .walkingRunningDistance: return s.walkingRunningDistanceKm.map { String(format: "%.2f 公里", $0) }
        case .bloodOxygen: return s.bloodOxygenPct.map { "\(Int($0.rounded()))%" }
        case .respiratoryRate: return s.respiratoryRate.map { String(format: "%.1f 次/分", $0) }
        case .walkingHeartRate: return s.walkingHeartRateBpm.map { "\(Int($0.rounded())) 次/分" }
        case .wristTemperature: return s.wristTempDeltaC.map { String(format: "%.2f ℃", $0) }
        case .standMinutes: return s.standMinutes.map { "\(Int($0.rounded())) 分钟" }
        case .vo2Max: return s.vo2Max.map { String(format: "%.1f", $0) }
        case .mindfulMinutes: return s.mindfulMinutes.map { "\(Int($0.rounded())) 分钟" }
        }
    }

    func baselineValue(from b: LunaHealthBaseline?) -> Double? {
        guard let b else { return nil }
        switch self {
        case .restingHeartRate: return b.restingHeartRateAvg
        case .hrv: return b.hrvAvg
        case .sleep: return b.sleepTotalMinutesAvg.map { $0 / 60.0 }
        case .respiratoryRate: return b.respiratoryRateAvg
        case .wristTemperature: return b.wristTempDeltaAvg
        case .steps: return b.dailyStepsAvg
        case .activeEnergy: return b.dailyActiveEnergyAvg
        case .exerciseMinutes: return b.dailyExerciseMinutesAvg
        default: return nil
        }
    }
}

enum LunaSleepStageKind: String, CaseIterable, Identifiable, Hashable {
    case awake = "清醒", rem = "快速眼动", core = "核心睡眠", deep = "深度睡眠"
    var id: String { rawValue }
    var title: String { rawValue }
    var color: Color {
        switch self {
        case .awake: return Color(red: 1.0, green: 0.48, blue: 0.34)
        case .rem: return Color(red: 0.35, green: 0.78, blue: 0.98)
        case .core: return Color(red: 0.16, green: 0.52, blue: 0.98)
        case .deep: return Color(red: 0.34, green: 0.32, blue: 0.88)
        }
    }
}

struct LunaSleepStageSegment: Identifiable, Equatable {
    let id: String
    let stage: LunaSleepStageKind
    let startDate: Date
    let endDate: Date
    var minutes: Double { max(0, endDate.timeIntervalSince(startDate) / 60.0) }
}

struct LunaHealthChartBucket: Identifiable, Equatable {
    let id: String
    let date: Date
    let label: String
    let value: Double
    let minValue: Double?
    let maxValue: Double?
    let sleepDeepHours: Double?
    let sleepCoreHours: Double?
    let sleepRemHours: Double?
    let sleepAwakeHours: Double?

    init(
        id: String, date: Date, label: String, value: Double,
        minValue: Double? = nil, maxValue: Double? = nil,
        sleepDeepHours: Double? = nil, sleepCoreHours: Double? = nil,
        sleepRemHours: Double? = nil, sleepAwakeHours: Double? = nil
    ) {
        self.id = id; self.date = date; self.label = label; self.value = value
        self.minValue = minValue; self.maxValue = maxValue
        self.sleepDeepHours = sleepDeepHours; self.sleepCoreHours = sleepCoreHours
        self.sleepRemHours = sleepRemHours; self.sleepAwakeHours = sleepAwakeHours
    }
}

struct LunaHealthMetricDetailSeries: Equatable {
    let kind: LunaHealthMetricKind
    let range: LunaHealthTimeRange
    let startDate: Date
    let endDate: Date
    let buckets: [LunaHealthChartBucket]
    let sleepSegments: [LunaSleepStageSegment]
    let baselineValue: Double?
    let isFromLocalFallback: Bool
    var isFromServerArchive: Bool = false

    var hasData: Bool { !buckets.isEmpty || !sleepSegments.isEmpty }
    var totalValue: Double? { buckets.isEmpty ? nil : buckets.reduce(0) { $0 + $1.value } }
    var averageValue: Double? { totalValue.map { $0 / Double(buckets.count) } }
    var minValue: Double? { buckets.compactMap { $0.minValue ?? $0.value }.min() }
    var maxValue: Double? { buckets.compactMap { $0.maxValue ?? $0.value }.max() }
    var sleepTotalMinutesFromSegments: Double { sleepSegments.filter { $0.stage != .awake }.reduce(0) { $0 + $1.minutes } }
    func sleepStageMinutes(_ stage: LunaSleepStageKind) -> Double { sleepSegments.filter { $0.stage == stage }.reduce(0) { $0 + $1.minutes } }
}
