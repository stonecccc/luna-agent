import Foundation

// MARK: - 已停用供应源全局过滤

public enum LunaDeprecatedProviderFilter {
    private static let blockedTokens = ["antigravity-tools", "antigravity_tools", "antigravity tools", "agy-tools", "agy_tools", "agy tools"]

    public static func isDeprecated(_ raw: String?) -> Bool {
        let normalized = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !normalized.isEmpty && blockedTokens.contains(where: normalized.contains)
    }

    public static func isDeprecated(id: String?, label: String? = nil, provider: String? = nil, ref: String? = nil) -> Bool {
        isDeprecated(id) || isDeprecated(label) || isDeprecated(provider) || isDeprecated(ref)
    }
}

// MARK: - 统一模型来源分类（登录账号 / API）

public enum LunaModelSourceType: String, Codable, Hashable, Sendable, CaseIterable {
    case account = "account", api = "api"
    public var displayLabel: String { self == .account ? "登录账号" : "API" }
    public var symbolName: String { self == .account ? "person.crop.circle.badge.checkmark" : "key.horizontal.fill" }

    private static let apiSignals = [
        "llmrelay", "relay", "openai-compat", "openrouter", "deepseek-official", "deepseek",
        "claudeapi", "claude-api", "openai-api", "anthropic-api", "xai", "mistral", "groq",
        "cerebras", "greenference", "meta", "中转", "api"
    ]
    private static let accountSignals = ["antigravity", "gemini", "google", "claude", "codex", "chatgpt", "workbuddy", "oauth"]
    private static let legacySuffixes = [
        "（本机直连）", "(本机直连)", "（第三方供应）", "(第三方供应)",
        "（官方直连）", "(官方直连)", "（原生 Agent）", "(原生 Agent)", "（本机代理）", "(本机代理)"
    ]

    public static func infer(rawSourceType: String? = nil, provider: String? = nil, providerName: String? = nil, access: String? = nil) -> LunaModelSourceType {
        let raw = (rawSourceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["account", "login", "subscription", "oauth"].contains(raw) || raw.contains("账号") { return .account }
        if ["api", "key", "relay", "apikey"].contains(raw) || raw.contains("api") { return .api }

        let acc = (access ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if acc == "api" { return .api }
        if ["subscription", "oauth", "account"].contains(acc) { return .account }

        let combined = "\((provider ?? "").lowercased()) \((providerName ?? "").lowercased())"
        if apiSignals.contains(where: combined.contains) { return .api }
        return accountSignals.contains(where: combined.contains) ? .account : .api
    }

    public static func cleanSourceName(_ raw: String, fallbackProvider: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = fallbackProvider.trimmingCharacters(in: .whitespacesAndNewlines) }
        for suffix in legacySuffixes { text = text.replacingOccurrences(of: suffix, with: "") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "默认来源" : text
    }
}

public struct LunaMausInstance: Identifiable, Hashable {
    public var id: String, label: String, provider: String
    public var access: String = "subscription", state: String = "unknown"
    public var authenticated: Bool? = nil, version: String? = nil, accountEmail: String? = nil, accountOrg: String? = nil
    public var reason: String? = nil, billing: String? = nil, authMethod: String? = nil, endpointUrl: String? = nil
    public var defaultModel: String, modelOptions: [String], effortLevels: [String], defaultEffort: String
    public var usesModelVariants: Bool = false

    public var isAvailable: Bool { state.lowercased() == "available" }
    public var isAPIProvider: Bool { LunaModelSourceType.infer(provider: id, providerName: label, access: access) == .api }
    public var isNativeAgent: Bool { !isAPIProvider }
    public var sourceType: LunaModelSourceType { isAPIProvider ? .api : .account }
    public var sourceTypeLabel: String { sourceType.displayLabel }
    public var cleanSourceName: String { LunaModelSourceType.cleanSourceName(label, fallbackProvider: id) }
    public var isRemovable: Bool {
        id.hasPrefix("openai-compat-") || id.hasPrefix("chatgpt-") || id.hasPrefix("antigravity-")
            || (provider == "claudeAgent" && id != "claude" && id != "claudeApi")
    }
    public var supportsInteractiveAuth: Bool {
        guard let m = authMethod?.lowercased(), !m.isEmpty else { return false }
        return ["device-code", "paste-code", "browser-pkce", "browser"].contains(m)
    }
    public var statusSummaryText: String {
        if isAvailable {
            if let email = accountEmail, !email.isEmpty { return (authenticated == false ? "未登录 · " : "已登录 · ") + email }
            if authenticated == true { return "已登录可用" }
            if authenticated == false { return "待登录" }
            return isAPIProvider ? "已配置可用" : "已连接可用"
        }
        if let reason, !reason.isEmpty { return reason }
        return isAPIProvider ? "还没填写连接密钥" : "未登录"
    }
}

// MARK: - 思考深度大白话映射

public enum LunaThinkingLevelFormatter {
    public static func displayLabel(for raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "", "default", "auto": return "默认"
        case "minimal", "none", "off": return "极速"
        case "low", "fast": return "快速"
        case "medium", "balanced", "normal": return "均衡"
        case "high", "deep": return "深度"
        case "xhigh", "max", "ultra": return "超深"
        default: return raw
        }
    }
}

public struct LunaMausAPIProviderStatus: Equatable, Hashable {
    public var configured: Bool = false, url: String = "", everyClaudeBot: Bool = true
}

public struct LunaMausServerAPIConfig: Equatable {
    public var anthropic: LunaMausAPIProviderStatus = .init(), openai: LunaMausAPIProviderStatus = .init()
    public var openaiCompat: LunaMausAPIProviderStatus = .init(), openrouter: LunaMausAPIProviderStatus = .init()
    public var xai: LunaMausAPIProviderStatus = .init(), mistral: LunaMausAPIProviderStatus = .init()
    public var cerebras: LunaMausAPIProviderStatus = .init(), groq: LunaMausAPIProviderStatus = .init()
    public var greenference: LunaMausAPIProviderStatus = .init(), meta: LunaMausAPIProviderStatus = .init()
    public static let empty = LunaMausServerAPIConfig()

    public func status(for provider: String) -> LunaMausAPIProviderStatus {
        switch provider {
        case "anthropic": return anthropic
        case "openai": return openai
        case "openaiCompat": return openaiCompat
        case "openrouter": return openrouter
        case "xai": return xai
        case "mistral": return mistral
        case "cerebras": return cerebras
        case "groq": return groq
        case "greenference": return greenference
        case "meta": return meta
        default: return .init()
        }
    }
}

public struct LunaMausAuthFlowState: Equatable {
    public var phase: String, flowId: String, userCode: String?, verificationUrl: String?, authorizeUrl: String?, instructions: String?, error: String?
}

public struct LunaMausBoardSessionItem: Identifiable, Hashable {
    public var id: String, bot: LunaMausBot, threadId: String, title: String, isSubThread: Bool, isBusy: Bool, updatedDate: Date?, contextSummary: String?
}
