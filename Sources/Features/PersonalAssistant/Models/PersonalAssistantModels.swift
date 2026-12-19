import Foundation

// MARK: - Luna 个人助理统一领域模型

public enum PersonalAssistantSection: String, CaseIterable, Identifiable, Sendable {
    case health = "健康与情境"
    case diary = "语音日记"
    case medical = "病历归档"

    public var id: String { rawValue }
    public var icon: String {
        switch self {
        case .health: return "heart.text.square.fill"
        case .diary: return "waveform.badge.mic"
        case .medical: return "doc.text.viewfinder"
        }
    }
}

public enum PersonalAssistantBehaviorTag: String, CaseIterable, Identifiable, Codable, Sendable {
    case alcohol = "应酬喝酒"
    case lateMeal = "晚吃"
    case coffee = "咖啡"
    case businessTrip = "出差"
    case medicine = "吃药/补剂"
    case intenseWorkout = "高强度运动"
    case discomfort = "身体不适"
    case nap = "午睡"
    case lateNight = "熬夜/晚睡"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .alcohol: return "wineglass.fill"
        case .lateMeal: return "fork.knife"
        case .coffee: return "cup.and.saucer.fill"
        case .businessTrip: return "airplane"
        case .medicine: return "pills.fill"
        case .intenseWorkout: return "flame.fill"
        case .discomfort: return "bandage.fill"
        case .nap: return "powersleep"
        case .lateNight: return "moon.stars.fill"
        }
    }

    public var matchKeywords: [String] {
        switch self {
        case .alcohol: return ["喝酒", "应酬", "茅台", "白酒", "红酒", "啤酒", "威士忌", "微醺", "喝多了", "酒局", "二两", "干杯"]
        case .lateMeal: return ["晚吃", "夜宵", "宵夜", "吃得晚", "很晚才吃", "加班餐", "吃太饱"]
        case .coffee: return ["咖啡", "美式", "拿铁", "瑞幸", "星巴克", "浓缩", "冷萃", "生椰", "喝茶提神"]
        case .businessTrip: return ["出差", "飞往", "航班", "高铁", "机场", "酒店", "异地"]
        case .medicine: return ["吃药", "补剂", "维生素", "褪黑素", "鱼油", "镁", "服药", "感冒药", "降压药", "布洛芬"]
        case .intenseWorkout: return ["高强度", "撸铁", "力量训练", "长跑", "马拉松", "羽毛球", "网球", "游泳", "HIIT", "剧烈运动", "跑步"]
        case .discomfort: return ["头疼", "头痛", "感冒", "发烧", "嗓子疼", "喉咙痛", "咳嗽", "胃疼", "拉肚子", "头晕", "不舒服", "上火", "鼻塞"]
        case .nap: return ["午睡", "午休", "打了个盹", "小睡", "眯了一会儿"]
        case .lateNight: return ["熬夜", "睡太晚", "失眠", "睡不着", "半夜醒", "凌晨才睡", "通宵", "太晚睡"]
        }
    }

    public static func extract(from text: String) -> [PersonalAssistantBehaviorTag] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return allCases.filter { trimmed.contains($0.rawValue) || $0.matchKeywords.contains(where: trimmed.contains) }
    }
}

public struct LunaHealthMemorySourceRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var fileName: String
    public var note: String
    public var category: String
    public var recordedAt: String

    public init(id: String = UUID().uuidString, fileName: String, note: String = "", category: String = "", recordedAt: String = "") {
        self.id = id; self.fileName = fileName; self.note = note; self.category = category; self.recordedAt = recordedAt
    }
}

public struct LunaHealthMemory: Codable, Equatable, Sendable {
    public var updatedAt: String
    public var focusMetrics: [String]
    public var medications: [String]
    public var doctorNotes: [String]
    public var lifestyleRules: [String]
    public var summary: String
    public var sourceRecords: [LunaHealthMemorySourceRecord]
    public var disclaimer: String

    public static let defaultDisclaimer = "仅作日常健康参考，不构成医疗诊断"

    public init(
        updatedAt: String = "", focusMetrics: [String] = [], medications: [String] = [],
        doctorNotes: [String] = [], lifestyleRules: [String] = [], summary: String = "",
        sourceRecords: [LunaHealthMemorySourceRecord] = [], disclaimer: String = LunaHealthMemory.defaultDisclaimer
    ) {
        self.updatedAt = updatedAt; self.focusMetrics = focusMetrics; self.medications = medications
        self.doctorNotes = doctorNotes; self.lifestyleRules = lifestyleRules; self.summary = summary
        self.sourceRecords = sourceRecords; self.disclaimer = disclaimer
    }

    public var isEmpty: Bool {
        focusMetrics.isEmpty && medications.isEmpty && doctorNotes.isEmpty && lifestyleRules.isEmpty
            && summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var totalItemCount: Int {
        focusMetrics.count + medications.count + doctorNotes.count + lifestyleRules.count
    }

    public var promptContextText: String {
        var lines: [String] = []
        if !focusMetrics.isEmpty { lines.append("- 长期关注指标：\(focusMetrics.joined(separator: "、"))") }
        if !medications.isEmpty { lines.append("- 常备药/补剂：\(medications.joined(separator: "、"))") }
        if !doctorNotes.isEmpty { lines.append("- 医生叮嘱：\(doctorNotes.joined(separator: "；"))") }
        if !lifestyleRules.isEmpty { lines.append("- 作息与生活注意点：\(lifestyleRules.joined(separator: "；"))") }
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.isEmpty && !cleanSummary.isEmpty { lines.append("- 健康要点摘要：\(cleanSummary)") }
        return lines.joined(separator: "\n")
    }
}

public struct PersonalAssistantOverview: Equatable, Sendable {
    public let healthScore: Int?
    public let healthGrade: String
    public let recoveryTone: String
    public let healthHeadline: String
    public let activityLoadSummary: String
    public let sleepText: String
    public let locationText: String
    public let isAwayFromHome: Bool
    public let todayFootprintsCount: Int
    public let todayEventsCount: Int
    public let nextTravelSummary: String?
    public let warningAlertTitle: String?
    public let todayBehaviorTagsCount: Int
    public let todayDiaryCount: Int
    public let todayTranscribedCount: Int
    public let pendingTranscribeCount: Int
    public let medicalRecordsCount: Int
    public let healthMemoryCount: Int
    public let watchStatusBadge: String
    public let isWatchReachable: Bool
    public let hasAnyContextPermission: Bool
    public let hasAnyDeniedContextPermission: Bool
    public let healthUpdatedAt: Date?
    public let aiAnalysisUpdatedAt: Date?
    public let contextUpdatedAt: Date?
    public let locationUpdatedAt: Date?
    public let calendarUpdatedAt: Date?
    public let watchDiaryUpdatedAt: Date?
    public let medicalUpdatedAt: Date?

    public var latestOverallUpdatedAt: Date? {
        [healthUpdatedAt, aiAnalysisUpdatedAt, contextUpdatedAt, watchDiaryUpdatedAt, medicalUpdatedAt].compactMap { $0 }.max()
    }
}

public enum PersonalAssistantRefreshTimeFormatter {
    private static var crossDayFormatter: DateFormatter { LunaFormatters.mmddHm }

    public static func label(for date: Date?, prefix: String = "刷新于 ") -> String {
        guard let date else { return "未刷新" }
        return Calendar.current.isDateInToday(date)
            ? "\(prefix)\(LunaFormatters.hm.string(from: date))"
            : crossDayFormatter.string(from: date)
    }
}

// MARK: - 个人助理服务连接通道与手表状态统一判定

public enum PersonalAssistantServiceChannel: Equatable, Sendable {
    case directRelay(baseURL: String, apiKey: String)
    case assistantServiceConnected
    case authExpired
    case disconnected
}

public enum PersonalAssistantConnectionPolicy {
    public static func resolveChannel(
        directBaseURL: String,
        directAPIKey: String,
        isMainConfigured: Bool,
        isMainConnected: Bool,
        isSSEConnected: Bool,
        hasLoadedBots: Bool,
        hasActiveEndpoint: Bool,
        isAuthExpired: Bool
    ) -> PersonalAssistantServiceChannel {
        let base = directBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = directAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty && !key.isEmpty {
            return .directRelay(baseURL: base, apiKey: key)
        }
        if isAuthExpired {
            return .authExpired
        }
        if isMainConnected || isSSEConnected || hasActiveEndpoint || (isMainConfigured && hasLoadedBots) || isMainConfigured {
            return .assistantServiceConnected
        }
        return .disconnected
    }

    public static func isServiceConnected(_ channel: PersonalAssistantServiceChannel) -> Bool {
        switch channel {
        case .directRelay, .assistantServiceConnected: return true
        case .authExpired, .disconnected: return false
        }
    }
}

public struct WatchConnectionStateSnapshot: Equatable, Sendable {
    public let pendingTranscribeCount: Int
    public let isWatchSupported: Bool
    public let isSessionActivated: Bool
    public let isWatchPaired: Bool
    public let isWatchAppInstalled: Bool
    public let isWatchReachable: Bool
    public let hasConfirmedWatchTraffic: Bool

    public init(
        pendingTranscribeCount: Int,
        isWatchSupported: Bool,
        isSessionActivated: Bool,
        isWatchPaired: Bool,
        isWatchAppInstalled: Bool,
        isWatchReachable: Bool,
        hasConfirmedWatchTraffic: Bool
    ) {
        self.pendingTranscribeCount = pendingTranscribeCount
        self.isWatchSupported = isWatchSupported
        self.isSessionActivated = isSessionActivated
        self.isWatchPaired = isWatchPaired
        self.isWatchAppInstalled = isWatchAppInstalled
        self.isWatchReachable = isWatchReachable
        self.hasConfirmedWatchTraffic = hasConfirmedWatchTraffic
    }
}

public enum WatchConnectionStatusResolver {
    public static func badgeText(for state: WatchConnectionStateSnapshot) -> String {
        if state.pendingTranscribeCount > 0 { return "待转写 \(state.pendingTranscribeCount) 段" }
        if !state.isWatchSupported { return "仅手机模式" }
        if !state.isSessionActivated {
            return state.hasConfirmedWatchTraffic ? "手表已配对" : "手表检测中"
        }
        if !state.isWatchPaired { return "未配对手表" }
        if state.isWatchReachable { return "手表已连线" }
        if state.isWatchAppInstalled || state.hasConfirmedWatchTraffic { return "手表已配对" }
        return "手表未装应用"
    }
}
