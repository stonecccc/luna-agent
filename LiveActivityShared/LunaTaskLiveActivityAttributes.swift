import Foundation
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - 灵动岛与锁屏实时活动共享模型（主 App 与 Widget Extension 共用）

public enum LunaLiveActivityPhase: String, Codable, Hashable, Sendable {
    case thinking
    case working
    case needsInput
    case completed
    case failed
    case cancelled

    /// 紧凑态右侧精简状态字（3 字以内，绝不截断）
    public var compactLabel: String {
        switch self {
        case .thinking: return "思考中"
        case .working: return "干活中"
        case .needsInput: return "待拍板"
        case .completed: return "已完成"
        case .failed: return "未完成"
        case .cancelled: return "已停止"
        }
    }

    /// 展开态与锁屏状态徽章文案
    public var badgeLabel: String {
        switch self {
        case .thinking: return "思考中"
        case .working: return "干活中"
        case .needsInput: return "等你拍板"
        case .completed: return "已完成"
        case .failed: return "未完成"
        case .cancelled: return "已停止"
        }
    }

    /// 系统 SF Symbol 图标名
    public var symbolName: String {
        switch self {
        case .thinking: return "sparkles"
        case .working: return "bolt.fill"
        case .needsInput: return "hand.raised.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled:
            return true
        case .thinking, .working, .needsInput:
            return false
        }
    }
}

/// 灵动岛 / 锁屏点击直达 Deep Link 编解码（复用现有 luna-agent:// scheme）
public enum LunaLiveActivityDeepLink {
    public struct Route: Equatable, Sendable {
        public let botId: String
        public let threadId: String?
        public let isPrimary: Bool

        public init(botId: String, threadId: String?, isPrimary: Bool) {
            self.botId = botId
            self.threadId = threadId
            self.isPrimary = isPrimary
        }
    }

    public static func makeURL(botId: String, threadId: String, isPrimary: Bool) -> URL {
        var comps = URLComponents()
        comps.scheme = "luna-agent"
        comps.host = "task"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "primary", value: isPrimary ? "1" : "0"),
        ]
        let cleanBot = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBot.isEmpty {
            items.append(URLQueryItem(name: "botId", value: cleanBot))
        }
        let cleanThread = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanThread.isEmpty {
            items.append(URLQueryItem(name: "threadId", value: cleanThread))
        }
        comps.queryItems = items
        return comps.url ?? URL(string: "luna-agent://task?primary=\(isPrimary ? "1" : "0")")!
    }

    public static func parse(_ url: URL) -> Route? {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "luna-agent" || scheme == "openmausbot" else { return nil }
        let host = (url.host ?? "").lowercased()
        guard host == "task" else { return nil }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = comps?.queryItems ?? []
        let botId = query.first(where: { $0.name == "botId" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawTid = query.first(where: { $0.name == "threadId" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let threadId = (rawTid?.isEmpty == false) ? rawTid : nil
        let primaryVal = (query.first(where: { $0.name == "primary" })?.value ?? "").lowercased()
        let isPrimary = primaryVal == "1" || primaryVal == "true" || (botId.isEmpty && threadId == nil)
        return Route(botId: botId, threadId: threadId, isPrimary: isPrimary)
    }

    public static func formatElapsed(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        if mins >= 60 {
            let hrs = mins / 60
            let remMins = mins % 60
            return String(format: "%d:%02d:%02d", hrs, remMins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}

#if os(iOS) && canImport(ActivityKit)
public struct LunaTaskLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var botId: String
        public var botName: String
        public var threadId: String
        public var taskTitle: String
        public var isPrimary: Bool
        public var phase: LunaLiveActivityPhase
        public var statusText: String
        public var stepCount: Int
        public var progress: Double
        public var activeTaskCount: Int
        public var startedAt: Date
        public var finishedElapsedSeconds: Int?
        public var updatedAt: Date

        public init(
            botId: String,
            botName: String,
            threadId: String,
            taskTitle: String,
            isPrimary: Bool,
            phase: LunaLiveActivityPhase,
            statusText: String,
            stepCount: Int,
            progress: Double,
            activeTaskCount: Int,
            startedAt: Date,
            finishedElapsedSeconds: Int? = nil,
            updatedAt: Date = Date()
        ) {
            self.botId = botId
            self.botName = botName
            self.threadId = threadId
            self.taskTitle = taskTitle
            self.isPrimary = isPrimary
            self.phase = phase
            self.statusText = statusText
            self.stepCount = stepCount
            self.progress = min(max(progress, 0.0), 1.0)
            self.activeTaskCount = max(1, activeTaskCount)
            self.startedAt = startedAt
            self.finishedElapsedSeconds = finishedElapsedSeconds
            self.updatedAt = updatedAt
        }

        public var deepLinkURL: URL {
            LunaLiveActivityDeepLink.makeURL(botId: botId, threadId: threadId, isPrimary: isPrimary)
        }
    }

    public let sessionKey: String

    public init(sessionKey: String = "luna-active-task") {
        self.sessionKey = sessionKey
    }
}
#endif
