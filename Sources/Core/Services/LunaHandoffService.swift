import Foundation

// BEGIN_LUNA_HANDOFF_CORE

/// 苹果原生 Handoff 活动类型常量（与 iOS / macOS 双端 Info.plist 中 NSUserActivityTypes 严格一致）
public enum LunaHandoffActivityType {
    public static let chat = "ai.llmrelay.pilink.activity.chat"
    public static let task = "ai.llmrelay.pilink.activity.task"
    public static let tab = "ai.llmrelay.pilink.activity.tab"

    public static let allTypes: [String] = [chat, task, tab]
}

/// 仅包含非敏感会话/页面标识的 Handoff 负载（严禁携带消息正文、密钥、Token、URL 或个人隐私）
public struct LunaHandoffPayload: Codable, Equatable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case chat
        case task
        case tab
    }

    public let schemaVersion: Int
    public let kind: Kind
    public let tab: String?
    public let botId: String?
    public let threadId: String?
    public let itemId: String?
    public let isPrimary: Bool

    public init(
        schemaVersion: Int = LunaHandoffPayload.currentSchemaVersion,
        kind: Kind,
        tab: String? = nil,
        botId: String? = nil,
        threadId: String? = nil,
        itemId: String? = nil,
        isPrimary: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.tab = LunaHandoffCodec.sanitizeTab(tab)
        self.botId = LunaHandoffCodec.sanitizeIdentifier(botId)
        self.threadId = LunaHandoffCodec.sanitizeIdentifier(threadId)
        self.itemId = LunaHandoffCodec.sanitizeIdentifier(itemId)
        self.isPrimary = isPrimary
    }

    public var activityType: String {
        switch kind {
        case .chat: return LunaHandoffActivityType.chat
        case .task: return LunaHandoffActivityType.task
        case .tab: return LunaHandoffActivityType.tab
        }
    }

    /// 系统级接力展示标题：仅使用通用非敏感文案，不泄露对话标题或私密正文
    public var safeDisplayTitle: String {
        switch kind {
        case .chat:
            return "Luna Agent · 对话"
        case .task:
            return "Luna Agent · 任务详情"
        case .tab:
            switch tab {
            case "results": return "Luna Agent · 工作台"
            case "board": return "Luna Agent · 看板"
            default: return "Luna Agent · 智能助理"
            }
        }
    }

    public static func chat(botId: String?, threadId: String?, isPrimary: Bool) -> LunaHandoffPayload? {
        let cleanBotId = LunaHandoffCodec.sanitizeIdentifier(botId)
        let cleanThreadId = LunaHandoffCodec.sanitizeIdentifier(threadId)
        guard isPrimary || cleanBotId != nil || cleanThreadId != nil else { return nil }
        return LunaHandoffPayload(
            kind: .chat,
            tab: "inbox",
            botId: cleanBotId,
            threadId: cleanThreadId,
            itemId: nil,
            isPrimary: isPrimary
        )
    }

    public static func task(botId: String?, threadId: String?, itemId: String?) -> LunaHandoffPayload? {
        let cleanBotId = LunaHandoffCodec.sanitizeIdentifier(botId)
        let cleanThreadId = LunaHandoffCodec.sanitizeIdentifier(threadId)
        let cleanItemId = LunaHandoffCodec.sanitizeIdentifier(itemId)
        guard cleanBotId != nil || cleanThreadId != nil || cleanItemId != nil else { return nil }
        return LunaHandoffPayload(
            kind: .task,
            tab: "board",
            botId: cleanBotId,
            threadId: cleanThreadId,
            itemId: cleanItemId,
            isPrimary: false
        )
    }

    public static func tab(_ rawTab: String) -> LunaHandoffPayload? {
        guard let cleanTab = LunaHandoffCodec.sanitizeTab(rawTab) else { return nil }
        return LunaHandoffPayload(
            kind: .tab,
            tab: cleanTab,
            botId: nil,
            threadId: nil,
            itemId: nil,
            isPrimary: cleanTab == "inbox"
        )
    }
}

/// 接力恢复后的目标路由决策（纯值类型，便于单元测试验证恢复路径）
public enum LunaHandoffRouteDecision: Equatable, Hashable, Sendable {
    case openPrimaryChat(threadId: String?)
    case openTask(botId: String?, threadId: String?, itemId: String?)
    case switchTab(rawValue: String)
}

/// Handoff 负载编解码、零隐私校验与路由映射核心
public enum LunaHandoffCodec {
    public enum UserInfoKey {
        public static let version = "v"
        public static let kind = "kind"
        public static let tab = "tab"
        public static let botId = "botId"
        public static let threadId = "threadId"
        public static let itemId = "itemId"
        public static let isPrimary = "isPrimary"

        public static let allowedKeys: Set<String> = [
            version, kind, tab, botId, threadId, itemId, isPrimary
        ]
    }

    public static let allowedTabs: Set<String> = ["inbox", "results", "board"]
    public static let maxIdentifierLength = 128

    /// 拒绝常见密钥/令牌前缀与 URL/凭据特征，防止敏感内容误入 NSUserActivity.userInfo（同时避免误杀 task-xxx 等合法 ID）
    private static let forbiddenPrefixes: [String] = [
        "bearer ",
        "sk-",
        "sk_",
        "ghp_",
        "gho_",
        "xoxb-",
        "xoxp-",
        "eyj"
    ]

    private static let forbiddenSubstrings: [String] = [
        "http://",
        "https://",
        "luna-agent://",
        "openmausbot://",
        "password",
        "secret",
        "apikey",
        "api_key",
        "token="
    ]

    public static func sanitizeTab(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allowedTabs.contains(normalized) ? normalized : nil
    }

    public static func sanitizeIdentifier(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxIdentifierLength else { return nil }

        let lowered = trimmed.lowercased()
        for prefix in forbiddenPrefixes where lowered.hasPrefix(prefix) {
            return nil
        }
        for forbidden in forbiddenSubstrings where lowered.contains(forbidden) {
            return nil
        }

        // 仅允许安全标识符字符（字母、数字、-、_、:、.、/），禁止空格、换行、引号与控制字符
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            let isASCIIAlphaNum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            let isSafePunct = (v == 0x2D || v == 0x5F || v == 0x3A || v == 0x2E || v == 0x2F) // - _ : . /
            if !isASCIIAlphaNum && !isSafePunct {
                return nil
            }
        }
        return trimmed
    }

    /// 编码为严格白名单 userInfo 字典（零敏感信息）
    public static func encodeUserInfo(_ payload: LunaHandoffPayload) -> [String: Any] {
        var dict: [String: Any] = [
            UserInfoKey.version: payload.schemaVersion,
            UserInfoKey.kind: payload.kind.rawValue,
            UserInfoKey.isPrimary: payload.isPrimary
        ]
        if let tab = sanitizeTab(payload.tab) {
            dict[UserInfoKey.tab] = tab
        }
        if let botId = sanitizeIdentifier(payload.botId) {
            dict[UserInfoKey.botId] = botId
        }
        if let threadId = sanitizeIdentifier(payload.threadId) {
            dict[UserInfoKey.threadId] = threadId
        }
        if let itemId = sanitizeIdentifier(payload.itemId) {
            dict[UserInfoKey.itemId] = itemId
        }
        return dict
    }

    /// 将安全负载写入 NSUserActivity（关闭 Spotlight 公共索引，仅开启设备间 Handoff）
    public static func configure(_ activity: NSUserActivity, with payload: LunaHandoffPayload) {
        let userInfo = encodeUserInfo(payload)
        activity.title = payload.safeDisplayTitle
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        activity.userInfo = userInfo
        activity.requiredUserInfoKeys = Set(userInfo.keys)
    }

    /// 构造完整的 NSUserActivity（主要用于单测或手动创建场景）
    public static func makeActivity(for payload: LunaHandoffPayload) -> NSUserActivity {
        let activity = NSUserActivity(activityType: payload.activityType)
        configure(activity, with: payload)
        return activity
    }

    /// 从 NSUserActivity 恢复并校验安全负载
    public static func decode(_ activity: NSUserActivity) -> LunaHandoffPayload? {
        decode(activityType: activity.activityType, userInfo: activity.userInfo)
    }

    /// 从活动类型与 userInfo 恢复并校验安全负载
    public static func decode(activityType: String, userInfo: [AnyHashable: Any]?) -> LunaHandoffPayload? {
        guard LunaHandoffActivityType.allTypes.contains(activityType) else { return nil }
        guard let userInfo else { return nil }

        let version: Int? = {
            if let v = userInfo[UserInfoKey.version] as? Int { return v }
            if let n = userInfo[UserInfoKey.version] as? NSNumber { return n.intValue }
            return nil
        }()
        guard version == LunaHandoffPayload.currentSchemaVersion else { return nil }

        let expectedKind: LunaHandoffPayload.Kind
        switch activityType {
        case LunaHandoffActivityType.chat: expectedKind = .chat
        case LunaHandoffActivityType.task: expectedKind = .task
        case LunaHandoffActivityType.tab: expectedKind = .tab
        default: return nil
        }

        if let rawKind = userInfo[UserInfoKey.kind] as? String, rawKind != expectedKind.rawValue {
            return nil
        }

        let isPrimary: Bool = {
            if let b = userInfo[UserInfoKey.isPrimary] as? Bool { return b }
            if let n = userInfo[UserInfoKey.isPrimary] as? NSNumber { return n.boolValue }
            return false
        }()

        let tab = sanitizeTab(userInfo[UserInfoKey.tab] as? String)
        let botId = sanitizeIdentifier(userInfo[UserInfoKey.botId] as? String)
        let threadId = sanitizeIdentifier(userInfo[UserInfoKey.threadId] as? String)
        let itemId = sanitizeIdentifier(userInfo[UserInfoKey.itemId] as? String)

        switch expectedKind {
        case .chat:
            guard isPrimary || botId != nil || threadId != nil else { return nil }
            return LunaHandoffPayload(
                schemaVersion: LunaHandoffPayload.currentSchemaVersion,
                kind: .chat,
                tab: tab ?? "inbox",
                botId: botId,
                threadId: threadId,
                itemId: nil,
                isPrimary: isPrimary
            )
        case .task:
            guard botId != nil || threadId != nil || itemId != nil else { return nil }
            return LunaHandoffPayload(
                schemaVersion: LunaHandoffPayload.currentSchemaVersion,
                kind: .task,
                tab: tab ?? "board",
                botId: botId,
                threadId: threadId,
                itemId: itemId,
                isPrimary: false
            )
        case .tab:
            guard let validTab = tab else { return nil }
            return LunaHandoffPayload(
                schemaVersion: LunaHandoffPayload.currentSchemaVersion,
                kind: .tab,
                tab: validTab,
                botId: nil,
                threadId: nil,
                itemId: nil,
                isPrimary: validTab == "inbox"
            )
        }
    }

    /// 将解码后的安全负载映射为确定性的目标路由决策
    public static func resolveRoute(for payload: LunaHandoffPayload) -> LunaHandoffRouteDecision {
        switch payload.kind {
        case .chat:
            if payload.isPrimary {
                return .openPrimaryChat(threadId: payload.threadId)
            }
            if payload.botId != nil || payload.threadId != nil {
                return .openTask(botId: payload.botId, threadId: payload.threadId, itemId: nil)
            }
            return .openPrimaryChat(threadId: nil)
        case .task:
            return .openTask(botId: payload.botId, threadId: payload.threadId, itemId: payload.itemId)
        case .tab:
            return .switchTab(rawValue: payload.tab ?? "inbox")
        }
    }
}

// END_LUNA_HANDOFF_CORE
