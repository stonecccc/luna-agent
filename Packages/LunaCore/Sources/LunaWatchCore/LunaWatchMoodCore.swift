import Foundation

// MARK: - HRV 相对基线 → 苹果风五档心情与表盘共享模型

public enum WatchMoodTier: String, Codable, Sendable, CaseIterable {
    case awaiting
    case peak
    case calm
    case tired
    case tense

    public var label: String {
        switch self {
        case .peak: "状态满格"
        case .calm: "平静舒适"
        case .tired: "略显疲惫"
        case .tense: "紧绷高压"
        case .awaiting: "等待感知"
        }
    }

    public var shortLabel: String {
        switch self {
        case .peak: "满格"
        case .calm: "平静"
        case .tired: "略累"
        case .tense: "紧绷"
        case .awaiting: "等待"
        }
    }

    public var subtitle: String {
        switch self {
        case .peak: "身心松弛 · 适合专注"
        case .calm: "节奏正好 · 状态稳健"
        case .tired: "消耗偏高 · 歇 5 分钟"
        case .tense: "有点紧绷 · 深呼吸放松"
        case .awaiting: "戴好手表 · 稍后更新"
        }
    }

    public var compactAdvice: String {
        switch self {
        case .peak: "适合专注"
        case .calm: "状态稳健"
        case .tired: "歇 5 分钟"
        case .tense: "深呼吸放松"
        case .awaiting: "稍后更新"
        }
    }

    public var fullness: Double {
        switch self {
        case .peak: 1.0
        case .calm: 0.75
        case .tired: 0.45
        case .tense: 0.20
        case .awaiting: 0.08
        }
    }

    public var petalCount: Int {
        switch self {
        case .peak: 6
        case .calm: 5
        case .tired: 4
        case .tense: 3
        case .awaiting: 5
        }
    }

    public var breathCycleSeconds: Double {
        switch self {
        case .peak: 4.5
        case .calm: 4.0
        case .tired: 3.2
        case .tense: 2.4
        case .awaiting: 5.0
        }
    }
}

public enum WatchMoodCheckInterval: Int, Codable, Sendable, CaseIterable, Identifiable {
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case manualOnly = 0

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .minutes15: "每 15 分钟"
        case .minutes30: "每 30 分钟（推荐）"
        case .minutes60: "每 60 分钟"
        case .manualOnly: "仅手动"
        }
    }

    public var shortTitle: String {
        switch self {
        case .minutes15: "15 分钟"
        case .minutes30: "30 分钟"
        case .minutes60: "60 分钟"
        case .manualOnly: "仅手动"
        }
    }
}

public struct WatchHRVReading: Codable, Sendable, Equatable {
    public let date: Date
    public let sdnnMs: Double

    public init(date: Date, sdnnMs: Double) {
        self.date = date
        self.sdnnMs = sdnnMs
    }
}

public struct WatchMoodTrendSlot: Codable, Sendable, Equatable, Identifiable {
    public let index: Int
    public let periodLabel: String
    public let tier: WatchMoodTier
    public let hrvMs: Double?

    public var id: Int { index }

    public init(index: Int, periodLabel: String, tier: WatchMoodTier, hrvMs: Double?) {
        self.index = index
        self.periodLabel = periodLabel
        self.tier = tier
        self.hrvMs = hrvMs
    }
}

public struct WatchMoodSharedSnapshot: Codable, Sendable, Equatable {
    public var tier: WatchMoodTier
    public var latestHRVMs: Double?
    public var baselineHRVMs: Double?
    public var deltaPercent: Int?
    public var sampleDate: Date?
    public var updatedAt: Date
    public var displayAsMood: Bool
    public var checkIntervalMinutes: Int
    public var todaySlots: [WatchMoodTrendSlot]
    public var isRecordingActive: Bool
    public var pendingUploadCount: Int

    public init(
        tier: WatchMoodTier = .awaiting,
        latestHRVMs: Double? = nil,
        baselineHRVMs: Double? = nil,
        deltaPercent: Int? = nil,
        sampleDate: Date? = nil,
        updatedAt: Date = Date(),
        displayAsMood: Bool = true,
        checkIntervalMinutes: Int = WatchMoodCheckInterval.minutes30.rawValue,
        todaySlots: [WatchMoodTrendSlot] = [],
        isRecordingActive: Bool = false,
        pendingUploadCount: Int = 0
    ) {
        self.tier = tier
        self.latestHRVMs = latestHRVMs
        self.baselineHRVMs = baselineHRVMs
        self.deltaPercent = deltaPercent
        self.sampleDate = sampleDate
        self.updatedAt = updatedAt
        self.displayAsMood = displayAsMood
        self.checkIntervalMinutes = checkIntervalMinutes
        self.todaySlots = todaySlots
        self.isRecordingActive = isRecordingActive
        self.pendingUploadCount = pendingUploadCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = try c.decodeIfPresent(WatchMoodTier.self, forKey: .tier) ?? .awaiting
        latestHRVMs = try c.decodeIfPresent(Double.self, forKey: .latestHRVMs)
        baselineHRVMs = try c.decodeIfPresent(Double.self, forKey: .baselineHRVMs)
        deltaPercent = try c.decodeIfPresent(Int.self, forKey: .deltaPercent)
        sampleDate = try c.decodeIfPresent(Date.self, forKey: .sampleDate)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        displayAsMood = try c.decodeIfPresent(Bool.self, forKey: .displayAsMood) ?? true
        checkIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .checkIntervalMinutes) ?? 30
        todaySlots = try c.decodeIfPresent([WatchMoodTrendSlot].self, forKey: .todaySlots) ?? []
        isRecordingActive = try c.decodeIfPresent(Bool.self, forKey: .isRecordingActive) ?? false
        pendingUploadCount = try c.decodeIfPresent(Int.self, forKey: .pendingUploadCount) ?? 0
    }

    public var plainDetailReading: String {
        guard let hrv = latestHRVMs, hrv > 0 else {
            return "暂未收到近期状态数据，佩戴手表静息后会自动更新。"
        }
        let rounded = Int(hrv.rounded())
        guard let delta = deltaPercent else {
            return "心率变异性 \(rounded) 毫秒 · 正在建立你的个人基准"
        }
        if delta > 2 {
            return "心率变异性 \(rounded) 毫秒 · 比平时高 \(delta)%"
        }
        if delta < -2 {
            return "心率变异性 \(rounded) 毫秒 · 比平时低 \(abs(delta))%"
        }
        return "心率变异性 \(rounded) 毫秒 · 与平时基本持平"
    }

    public func relativeUpdateText(now: Date = Date()) -> String {
        guard let date = sampleDate else { return "等待感知" }
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return "刚刚更新" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) 小时前" }
        return "\(hours / 24) 天前"
    }

    public func compactTimeText(now: Date = Date()) -> String {
        guard let date = sampleDate else { return "待测" }
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes)分前" }
        let hours = minutes / 60
        return hours < 24 ? "\(hours)时前" : "\(hours / 24)天前"
    }
}

public enum WatchMoodEvaluator {
    /// 依据视觉规范五档阈值，用个人 7–14 天基线将 HRV 转换为苹果风心情档位
    public static func evaluate(
        latest: WatchHRVReading?,
        history: [WatchHRVReading],
        todayReadings: [WatchHRVReading],
        displayAsMood: Bool = true,
        checkIntervalMinutes: Int = 30,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WatchMoodSharedSnapshot {
        let validHistory = history.filter { $0.sdnnMs >= 5 && $0.sdnnMs <= 300 }
        let baseline: Double? = validHistory.isEmpty
            ? nil
            : validHistory.map(\.sdnnMs).reduce(0, +) / Double(validHistory.count)

        guard let latest, latest.sdnnMs >= 5 else {
            return WatchMoodSharedSnapshot(
                tier: .awaiting,
                latestHRVMs: nil,
                baselineHRVMs: baseline,
                deltaPercent: nil,
                sampleDate: nil,
                updatedAt: now,
                displayAsMood: displayAsMood,
                checkIntervalMinutes: checkIntervalMinutes,
                todaySlots: buildTodaySlots(todayReadings: todayReadings, baseline: baseline, calendar: calendar)
            )
        }

        let tier: WatchMoodTier
        let deltaPct: Int?
        if let base = baseline, base >= 10 {
            let ratioDelta = (latest.sdnnMs - base) / base
            deltaPct = Int((ratioDelta * 100.0).rounded())
            tier = classify(deltaRatio: ratioDelta)
        } else {
            deltaPct = nil
            tier = classifyFallbackAbsolute(sdnnMs: latest.sdnnMs)
        }

        return WatchMoodSharedSnapshot(
            tier: tier,
            latestHRVMs: latest.sdnnMs,
            baselineHRVMs: baseline,
            deltaPercent: deltaPct,
            sampleDate: latest.date,
            updatedAt: now,
            displayAsMood: displayAsMood,
            checkIntervalMinutes: checkIntervalMinutes,
            todaySlots: buildTodaySlots(todayReadings: todayReadings, baseline: baseline, calendar: calendar)
        )
    }

    public static func classify(deltaRatio: Double) -> WatchMoodTier {
        if deltaRatio >= 0.15 { return .peak }
        if deltaRatio >= -0.10 { return .calm }
        if deltaRatio > -0.25 { return .tired }
        return .tense
    }

    public static func classifyFallbackAbsolute(sdnnMs: Double) -> WatchMoodTier {
        if sdnnMs >= 65 { return .peak }
        if sdnnMs >= 42 { return .calm }
        if sdnnMs >= 28 { return .tired }
        return .tense
    }

    /// 将当日样本聚合成 6 段式早/午/晚走势条（每 4 小时 1 槽）
    public static func buildTodaySlots(
        todayReadings: [WatchHRVReading],
        baseline: Double?,
        calendar: Calendar = .current
    ) -> [WatchMoodTrendSlot] {
        let labels = ["凌", "早", "上", "午", "傍", "晚"]
        return (0 ..< 6).map { idx in
            let startHour = idx * 4
            let endHour = startHour + 4
            let bucket = todayReadings.filter {
                let hour = calendar.component(.hour, from: $0.date)
                return hour >= startHour && hour < endHour && $0.sdnnMs >= 5
            }
            guard !bucket.isEmpty else {
                return WatchMoodTrendSlot(index: idx, periodLabel: labels[idx], tier: .awaiting, hrvMs: nil)
            }
            let avg = bucket.map(\.sdnnMs).reduce(0, +) / Double(bucket.count)
            let tier: WatchMoodTier = if let base = baseline, base >= 10 {
                classify(deltaRatio: (avg - base) / base)
            } else {
                classifyFallbackAbsolute(sdnnMs: avg)
            }
            return WatchMoodTrendSlot(index: idx, periodLabel: labels[idx], tier: tier, hrvMs: avg)
        }
    }
}

// MARK: - 表盘刷新预算闸门（每日 ≤ 45 次，防超 watchOS 40–70 次限流）

public struct WatchWidgetReloadBudget: Codable, Sendable, Equatable {
    public var dayKey: String
    public var usedCount: Int

    public static let maxDailyReloads = 45

    public init(dayKey: String, usedCount: Int = 0) {
        self.dayKey = dayKey
        self.usedCount = usedCount
    }

    public mutating func consumeIfAllowed(forDayKey todayKey: String) -> Bool {
        if dayKey != todayKey {
            dayKey = todayKey
            usedCount = 0
        }
        guard usedCount < Self.maxDailyReloads else { return false }
        usedCount += 1
        return true
    }
}
