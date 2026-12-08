import Foundation

public enum LunaDeploymentMode: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case officialRelay = "official-relay"
    case privateDeployment = "private-deployment"

    public static let officialRelayURL = "https://llmrelay.ai"
    public static let officialRelayHost = "llmrelay.ai"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .officialRelay: return "官方中转"
        case .privateDeployment: return "私有化部署"
        }
    }

    public var fullTitle: String {
        switch self {
        case .officialRelay: return "官方中转服务（LLMRelay）"
        case .privateDeployment: return "私有化部署（自建服务器）"
        }
    }

    public var shortDescription: String {
        switch self {
        case .officialRelay: return "默认由官方中转（llmrelay.ai）提供服务，开箱即用、免自建"
        case .privateDeployment: return "连接企业或个人自建服务器，支持扫码或手动填写地址"
        }
    }

    public var badgeText: String {
        switch self {
        case .officialRelay: return "官方中转"
        case .privateDeployment: return "私有部署"
        }
    }

    public static func normalizedRelayHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        return URL(string: withScheme)?.host?.lowercased() ?? ""
    }

    public static func isOfficialRelayURL(_ raw: String) -> Bool {
        normalizedRelayHost(raw) == officialRelayHost
    }

    public static func inferred(fromRelayBaseURL raw: String) -> LunaDeploymentMode {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .officialRelay }
        return isOfficialRelayURL(trimmed) ? .officialRelay : .privateDeployment
    }

    /// 规范化生效的中转地址：
    /// - 官方模式：始终解析到官方中转（若显式填了官方域名带路径则保留，否则回落标准官方根地址；不沿用私有地址）
    /// - 私有模式：严禁回落或沿用官方域名，若已存地址是官方域名则返回空串
    public static func resolveEffectiveRelayBaseURL(mode: LunaDeploymentMode, relayBaseURL: String) -> String {
        let trimmed = relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .officialRelay:
            return isOfficialRelayURL(trimmed) ? trimmed : officialRelayURL
        case .privateDeployment:
            return isOfficialRelayURL(trimmed) ? "" : trimmed
        }
    }

    /// 判断部署模式或中转域名变更时，是否必须清空旧的中转口令，防止私有口令发往官方域名或跨域名泄露。
    public static func shouldClearRelayCredential(
        previousMode: LunaDeploymentMode,
        previousEffectiveRelayURL: String,
        nextMode: LunaDeploymentMode,
        nextEffectiveRelayURL: String
    ) -> Bool {
        if previousMode != nextMode { return true }
        let prevHost = normalizedRelayHost(previousEffectiveRelayURL)
        let nextHost = normalizedRelayHost(nextEffectiveRelayURL)
        if !prevHost.isEmpty && prevHost != nextHost { return true }
        return false
    }

    /// 执行部署模式切换时的标准地址与凭据清洗结果（纯函数，便于直接单测）。
    public static func transitionRelayConfig(
        previousMode: LunaDeploymentMode,
        previousRelayBaseURL: String,
        previousRelayAPIKey: String,
        to nextMode: LunaDeploymentMode
    ) -> (relayBaseURL: String, relayAPIKey: String, clearedCredential: Bool) {
        let prevEffective = resolveEffectiveRelayBaseURL(mode: previousMode, relayBaseURL: previousRelayBaseURL)
        let trimmed = previousRelayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextRelayBaseURL: String
        switch nextMode {
        case .officialRelay:
            nextRelayBaseURL = isOfficialRelayURL(trimmed) ? trimmed : officialRelayURL
        case .privateDeployment:
            // 切到私有模式时，必须清掉官方域名，防止私有模式下误发官方
            nextRelayBaseURL = isOfficialRelayURL(trimmed) ? "" : trimmed
        }
        let nextEffective = resolveEffectiveRelayBaseURL(mode: nextMode, relayBaseURL: nextRelayBaseURL)
        let shouldClear = shouldClearRelayCredential(
            previousMode: previousMode,
            previousEffectiveRelayURL: prevEffective,
            nextMode: nextMode,
            nextEffectiveRelayURL: nextEffective
        )
        return (nextRelayBaseURL, shouldClear ? "" : previousRelayAPIKey, shouldClear)
    }
}
