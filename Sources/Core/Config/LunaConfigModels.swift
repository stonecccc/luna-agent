import Foundation

// MARK: - Schema v4 统一配置模型（兼容旧 JSON 解码）

// BEGIN_LUNA_DEPLOYMENT_MODE_CORE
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
// END_LUNA_DEPLOYMENT_MODE_CORE

public enum LunaChannelRoute: String, Codable, Hashable, CaseIterable, Sendable {
    case mausBot = "mausbot", modelRelay = "model-relay", remoteConfig = "remote-config"
    public var badgeTitle: String { switch self { case .mausBot: return "电脑直连"; case .modelRelay: return "快速对话线路"; case .remoteConfig: return "配置同步" } }
}

public enum LunaEndpointKind: String, Codable, Hashable, CaseIterable, Sendable {
    case lan = "lan"
    case bonjour = "bonjour"
    case ipv6Direct = "ipv6_direct"
    case tailnet = "tailnet"
    case tunnel = "tunnel"
    case publicEndpoint = "public"

    public var isLocalNetwork: Bool { self == .lan || self == .bonjour }
    public var isDirectChannel: Bool { self == .lan || self == .bonjour || self == .ipv6Direct }

    public var defaultPriority: Int {
        switch self {
        case .lan: return 10
        case .bonjour: return 20
        case .ipv6Direct: return 25
        case .tailnet: return 30
        case .tunnel: return 40
        case .publicEndpoint: return 50
        }
    }

    /// 零黑话通道状态徽章文案（不暴露 IP、端口或工程术语）
    public var channelBadgeText: String {
        switch self {
        case .lan, .bonjour: return "家里极速直连"
        case .ipv6Direct: return "外出直连中"
        case .tailnet, .tunnel, .publicEndpoint: return "安全云端通道"
        }
    }

    /// 对应原生 SF Symbol 图标名
    public var channelSymbolName: String {
        switch self {
        case .lan, .bonjour: return "house.fill"
        case .ipv6Direct: return "bolt.fill"
        case .tailnet, .tunnel, .publicEndpoint: return "cloud.fill"
        }
    }

    public var displayName: String { channelBadgeText }

    public static func parseRawKind(_ raw: String?) -> LunaEndpointKind? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else { return nil }
        if let exact = LunaEndpointKind(rawValue: normalized) {
            return exact
        }
        switch normalized {
        case "lan_direct", "lan-direct", "landirect":
            return .lan
        case "ipv6-direct", "ipv6direct", "ipv6":
            return .ipv6Direct
        case "relay":
            return .publicEndpoint
        default:
            return nil
        }
    }
}

public struct LunaEndpointCandidate: Codable, Hashable, Sendable {
    public var kind: LunaEndpointKind
    public var url: String
    public var priority: Int
    public var certFingerprint: String?

    public init(kind: LunaEndpointKind, url: String, priority: Int? = nil, certFingerprint: String? = nil) {
        self.kind = kind
        self.url = url
        self.priority = priority ?? kind.defaultPriority
        let trimmedFP = certFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.certFingerprint = (trimmedFP?.isEmpty == false) ? trimmedFP : nil
    }

    enum CodingKeys: String, CodingKey { case kind, url, priority, p, certFingerprint }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try? c.decodeIfPresent(String.self, forKey: .kind)
        self.kind = LunaEndpointKind.parseRawKind(rawKind) ?? .publicEndpoint
        self.url = (try? c.decodeIfPresent(String.self, forKey: .url))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.priority = (try? c.decodeIfPresent(Int.self, forKey: .priority))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .p))
            ?? self.kind.defaultPriority
        let rawFP = (try? c.decodeIfPresent(String.self, forKey: .certFingerprint))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.certFingerprint = (rawFP?.isEmpty == false) ? rawFP : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind.rawValue, forKey: .kind)
        try c.encode(url, forKey: .url)
        try c.encode(priority, forKey: .priority)
        if let fp = certFingerprint, !fp.isEmpty {
            try c.encode(fp, forKey: .certFingerprint)
        }
    }
}

public struct LunaEnvCustomPaths: Codable, Hashable, Sendable {
    public var vaultRoot: String; public var knowledgeDirs, projectDirs: [String]
    public var healthArchiveTool, healthArchiveDir, workbenchFile, recordsFile: String

    public init(vaultRoot: String = "", knowledgeDirs: [String] = [], projectDirs: [String] = [], healthArchiveTool: String = "", healthArchiveDir: String = "", workbenchFile: String = "", recordsFile: String = "") {
        self.vaultRoot = vaultRoot; self.knowledgeDirs = knowledgeDirs; self.projectDirs = projectDirs
        self.healthArchiveTool = healthArchiveTool; self.healthArchiveDir = healthArchiveDir; self.workbenchFile = workbenchFile; self.recordsFile = recordsFile
    }

    enum CodingKeys: String, CodingKey { case vaultRoot, knowledgeDirs, projectDirs, healthArchiveTool, healthArchiveDir, workbenchFile, recordsFile }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vaultRoot = (try? c.decodeIfPresent(String.self, forKey: .vaultRoot)) ?? ""
        knowledgeDirs = (try? c.decodeIfPresent([String].self, forKey: .knowledgeDirs)) ?? []
        projectDirs = (try? c.decodeIfPresent([String].self, forKey: .projectDirs)) ?? []
        healthArchiveTool = (try? c.decodeIfPresent(String.self, forKey: .healthArchiveTool)) ?? ""
        healthArchiveDir = (try? c.decodeIfPresent(String.self, forKey: .healthArchiveDir)) ?? ""
        workbenchFile = (try? c.decodeIfPresent(String.self, forKey: .workbenchFile)) ?? ""
        recordsFile = (try? c.decodeIfPresent(String.self, forKey: .recordsFile)) ?? ""
    }

    public var effectiveKnowledgeDirs: [String] {
        var out = Self.deduplicatedPaths(knowledgeDirs)
        let vr = vaultRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vr.isEmpty && !out.contains(vr) { out.insert(vr, at: 0) }
        return out
    }
    public var effectiveProjectDirs: [String] { Self.deduplicatedPaths(projectDirs) }
    public var hasWorkspaceDirectories: Bool { !effectiveKnowledgeDirs.isEmpty || !effectiveProjectDirs.isEmpty }

    public mutating func normalize() {
        vaultRoot = vaultRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        knowledgeDirs = Self.deduplicatedPaths(knowledgeDirs); projectDirs = Self.deduplicatedPaths(projectDirs)
        if knowledgeDirs.isEmpty && !vaultRoot.isEmpty { knowledgeDirs = [vaultRoot] }
        else if let first = knowledgeDirs.first { vaultRoot = first }
    }

    private static func deduplicatedPaths(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        return raw.compactMap { let c = $0.trimmingCharacters(in: .whitespacesAndNewlines); return (!c.isEmpty && seen.insert(c).inserted) ? c : nil }
    }
}

public struct LunaAPIConfig: Codable, Hashable, Sendable {
    public var deploymentMode: LunaDeploymentMode
    public var mausBotURL, mausBotToken, relayBaseURL, relayAPIKey, relayAPIFormat, remoteConfigURL, remoteConfigToken, announcementURL: String
    public var mausBotEndpoints: [LunaEndpointCandidate]
    public var serverEnvironmentId: String
    public var e2eeRelayURL: String
    public var directConnectServerId: String
    public var directConnectCertFingerprint: String

    public init(
        deploymentMode: LunaDeploymentMode = .officialRelay,
        relayBaseURL: String = "",
        relayAPIKey: String = "",
        relayAPIFormat: String = "openai",
        remoteConfigURL: String = "",
        remoteConfigToken: String = "",
        announcementURL: String = "",
        mausBotURL: String = "",
        mausBotToken: String = "",
        mausBotEndpoints: [LunaEndpointCandidate] = [],
        serverEnvironmentId: String = "",
        e2eeRelayURL: String = "",
        directConnectServerId: String = "",
        directConnectCertFingerprint: String = ""
    ) {
        self.deploymentMode = deploymentMode
        self.mausBotURL = mausBotURL; self.mausBotToken = mausBotToken; self.relayBaseURL = relayBaseURL; self.relayAPIKey = relayAPIKey
        self.relayAPIFormat = relayAPIFormat; self.remoteConfigURL = remoteConfigURL; self.remoteConfigToken = remoteConfigToken; self.announcementURL = announcementURL
        self.mausBotEndpoints = mausBotEndpoints; self.serverEnvironmentId = serverEnvironmentId; self.e2eeRelayURL = e2eeRelayURL
        self.directConnectServerId = directConnectServerId
        self.directConnectCertFingerprint = directConnectCertFingerprint
    }

    enum CodingKeys: String, CodingKey {
        case deploymentMode
        case mausBotURL, mausBotToken, relayBaseURL, relayAPIKey, relayAPIFormat, remoteConfigURL, remoteConfigToken, announcementURL
        case mausBotEndpoints, serverEnvironmentId, e2eeRelayURL
        case directConnectServerId, directConnectCertFingerprint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mausBotURL = (try? c.decodeIfPresent(String.self, forKey: .mausBotURL)) ?? ""
        mausBotToken = (try? c.decodeIfPresent(String.self, forKey: .mausBotToken)) ?? ""
        relayBaseURL = (try? c.decodeIfPresent(String.self, forKey: .relayBaseURL)) ?? ""
        relayAPIKey = (try? c.decodeIfPresent(String.self, forKey: .relayAPIKey)) ?? ""
        relayAPIFormat = (try? c.decodeIfPresent(String.self, forKey: .relayAPIFormat)) ?? "openai"
        remoteConfigURL = (try? c.decodeIfPresent(String.self, forKey: .remoteConfigURL)) ?? ""
        remoteConfigToken = (try? c.decodeIfPresent(String.self, forKey: .remoteConfigToken)) ?? ""
        announcementURL = (try? c.decodeIfPresent(String.self, forKey: .announcementURL)) ?? ""
        mausBotEndpoints = (try? c.decodeIfPresent([LunaEndpointCandidate].self, forKey: .mausBotEndpoints)) ?? []
        serverEnvironmentId = (try? c.decodeIfPresent(String.self, forKey: .serverEnvironmentId)) ?? ""
        e2eeRelayURL = (try? c.decodeIfPresent(String.self, forKey: .e2eeRelayURL)) ?? ""
        directConnectServerId = (try? c.decodeIfPresent(String.self, forKey: .directConnectServerId)) ?? ""
        directConnectCertFingerprint = (try? c.decodeIfPresent(String.self, forKey: .directConnectCertFingerprint)) ?? ""
        if let rawMode = try? c.decodeIfPresent(String.self, forKey: .deploymentMode),
           let parsedMode = LunaDeploymentMode(rawValue: rawMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            deploymentMode = parsedMode
        } else {
            deploymentMode = LunaDeploymentMode.inferred(fromRelayBaseURL: relayBaseURL)
        }
    }

    public mutating func normalize() {
        mausBotURL = Self.migrateLegacyCloudServerURL(mausBotURL); mausBotToken = mausBotToken.trimmingCharacters(in: .whitespacesAndNewlines)
        relayBaseURL = Self.migrateLegacyCloudServerURL(relayBaseURL); relayAPIKey = relayAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        relayAPIFormat = relayAPIFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "anthropic" ? "anthropic" : "openai"
        remoteConfigURL = Self.migrateLegacyCloudServerURL(remoteConfigURL); remoteConfigToken = remoteConfigToken.trimmingCharacters(in: .whitespacesAndNewlines)
        announcementURL = Self.migrateLegacyCloudServerURL(announcementURL)
        serverEnvironmentId = serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        e2eeRelayURL = e2eeRelayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        directConnectServerId = directConnectServerId.trimmingCharacters(in: .whitespacesAndNewlines)
        directConnectCertFingerprint = directConnectCertFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seenEndpoints: Set<String> = []
        mausBotEndpoints = mausBotEndpoints.compactMap { cand in
            let clean = Self.migrateLegacyCloudServerURL(cand.url)
            guard !clean.isEmpty, Self.isAllowedEndpointURL(clean, kind: cand.kind), seenEndpoints.insert(clean.lowercased()).inserted else { return nil }
            let safeFP: String? = cand.kind.isDirectChannel ? cand.certFingerprint : nil
            return LunaEndpointCandidate(kind: cand.kind, url: clean, priority: cand.priority, certFingerprint: safeFP)
        }.sorted { $0.priority < $1.priority }
    }

    public var effectiveRelayBaseURL: String {
        LunaDeploymentMode.resolveEffectiveRelayBaseURL(mode: deploymentMode, relayBaseURL: relayBaseURL)
    }

    @discardableResult
    public mutating func applyDeploymentModeSwitch(to nextMode: LunaDeploymentMode) -> Bool {
        let result = LunaDeploymentMode.transitionRelayConfig(
            previousMode: deploymentMode,
            previousRelayBaseURL: relayBaseURL,
            previousRelayAPIKey: relayAPIKey,
            to: nextMode
        )
        deploymentMode = nextMode
        relayBaseURL = result.relayBaseURL
        relayAPIKey = result.relayAPIKey
        return result.clearedCredential
    }
    public var resolvedRemoteConfigBaseURL: String { remoteConfigURL }
    public var resolvedAnnouncementBaseURL: String { !announcementURL.isEmpty ? announcementURL : (!remoteConfigURL.isEmpty ? remoteConfigURL : mausBotURL) }
    public var isConfigured: Bool { !mausBotURL.isEmpty || !relayBaseURL.isEmpty || !remoteConfigURL.isEmpty }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return low == "127.0.0.1" || low == "localhost" || low == "::1" || low == "[::1]"
    }

    public static func isLoopbackURL(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let host = URL(string: t.contains("://") ? t : "http://\(t)")?.host else { return false }
        return isLoopbackHost(host)
    }

    public static func isLocalNetworkHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".local") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else { return false }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        return false
    }

    public static func isAllowedEndpointURL(_ raw: String, kind: LunaEndpointKind) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else { return false }
        if isLoopbackHost(host) { return false }
        if kind.isLocalNetwork {
            return (scheme == "http" || scheme == "https") && isLocalNetworkHost(host)
        }
        return scheme == "https"
    }

    public static func normalizedHTTPURL(_ raw: String, fallback: String = "") -> String {
        let t = APIClient.trimBaseURL(raw)
        guard !t.isEmpty else { return fallback }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if isLoopbackURL(t) || (URL(string: "http://\(t)")?.host.map(isLocalNetworkHost) == true) {
            return "http://\(t)"
        }
        return "https://\(t)"
    }

    public static func isLegacyDeprecatedHost(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return false }
        let deprecated = ["multica", "ai"].joined(separator: ".")
        if let host = URL(string: t.contains("://") ? t : "https://\(t)")?.host?.lowercased() { return host == deprecated || host.hasSuffix(".\(deprecated)") }
        return t.contains(deprecated)
    }

    public static func migrateLegacyCloudServerURL(_ raw: String) -> String { let n = normalizedHTTPURL(raw); return isLegacyDeprecatedHost(n) ? "" : n }
}

public struct LunaOfficeConfig: Identifiable, Codable, Hashable, Sendable {
    public var id, name, deviceLabel, appearanceRaw, note: String; public var isEnabled: Bool
    public init(id: String = "office-\(UUID().uuidString.prefix(8).lowercased())", name: String, deviceLabel: String = "", appearanceRaw: String = "studio", isEnabled: Bool = true, note: String = "") {
        self.id = id; self.name = name; self.deviceLabel = deviceLabel; self.appearanceRaw = appearanceRaw; self.isEnabled = isEnabled; self.note = note
    }
}

public struct LunaConfigurableAgentProfile: Identifiable, Codable, Hashable, Sendable {
    public var id, displayName, cliPath, defaultModel: String; public var customModels: [String]; public var isEnabled: Bool
    public init(id: String, displayName: String, cliPath: String = "", defaultModel: String = "", customModels: [String] = [], isEnabled: Bool = true) {
        self.id = id; self.displayName = displayName; self.cliPath = cliPath; self.defaultModel = defaultModel; self.customModels = customModels; self.isEnabled = isEnabled
    }
}

public struct LunaAgentModelCatalogConfig: Codable, Hashable, Sendable {
    public var customAgents: [LunaConfigurableAgentProfile]; public var customModelsByInstance: [String: [String]]; public var updatedAt: String
    public init(customAgents: [LunaConfigurableAgentProfile] = [], customModelsByInstance: [String: [String]] = [:], updatedAt: String = "") {
        self.customAgents = customAgents; self.customModelsByInstance = customModelsByInstance; self.updatedAt = updatedAt
    }

    public mutating func normalize() {
        customAgents.removeAll { LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.displayName) }
        for key in Array(customModelsByInstance.keys) {
            if LunaDeprecatedProviderFilter.isDeprecated(key) { customModelsByInstance.removeValue(forKey: key) }
            else if let list = customModelsByInstance[key] { customModelsByInstance[key] = list.filter { !LunaDeprecatedProviderFilter.isDeprecated($0) } }
        }
    }

    public static func defaultSeed() -> LunaAgentModelCatalogConfig {
        let models = ["gemini-4-neon", "gemini-4-argon", "gemini-3.8-flash", "claude-sonnet-5-5"]
        return LunaAgentModelCatalogConfig(
            customAgents: [LunaConfigurableAgentProfile(id: "antigravity", displayName: "Antigravity CLI (agy)", cliPath: "agy", defaultModel: "gemini-4-neon", customModels: models)],
            customModelsByInstance: ["antigravity": models], updatedAt: LunaAgentConfigFile.isoNow()
        )
    }
}

public struct LunaAgentConfigFile: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 4
    private static let prettyEncoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e }()
    private static let compactEncoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }()

    public var schemaVersion: Int
    public var profileId, profileName, userNickname, appDisplayName, updatedAt: String
    public var api: LunaAPIConfig; public var offices: [LunaOfficeConfig]
    public var customPaths: LunaEnvCustomPaths; public var agentCatalog: LunaAgentModelCatalogConfig
    public var paths: LunaEnvCustomPaths { get { customPaths } set { customPaths = newValue } }

    public init(schemaVersion: Int = Self.currentSchemaVersion, profileId: String = "default", profileName: String = "默认环境", userNickname: String = "", appDisplayName: String = "Luna Agent", updatedAt: String = Self.isoNow(), api: LunaAPIConfig = LunaAPIConfig(), offices: [LunaOfficeConfig] = Self.defaultOffices, customPaths: LunaEnvCustomPaths = LunaEnvCustomPaths(), agentCatalog: LunaAgentModelCatalogConfig = .defaultSeed()) {
        self.schemaVersion = schemaVersion; self.profileId = profileId; self.profileName = profileName; self.userNickname = userNickname
        self.appDisplayName = appDisplayName; self.updatedAt = updatedAt; self.api = api; self.offices = offices; self.customPaths = customPaths; self.agentCatalog = agentCatalog
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, profileId, profileName, userNickname, appDisplayName, updatedAt, api, offices, customPaths, agentCatalog }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? Self.currentSchemaVersion
        profileId = (try? c.decode(String.self, forKey: .profileId)) ?? "default"
        profileName = (try? c.decode(String.self, forKey: .profileName)) ?? "默认环境"
        userNickname = (try? c.decode(String.self, forKey: .userNickname)) ?? ""
        appDisplayName = (try? c.decode(String.self, forKey: .appDisplayName)) ?? "Luna Agent"
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? Self.isoNow()
        api = (try? c.decode(LunaAPIConfig.self, forKey: .api)) ?? LunaAPIConfig()
        offices = (try? c.decode([LunaOfficeConfig].self, forKey: .offices)) ?? []
        customPaths = (try? c.decode(LunaEnvCustomPaths.self, forKey: .customPaths)) ?? LunaEnvCustomPaths()
        agentCatalog = (try? c.decode(LunaAgentModelCatalogConfig.self, forKey: .agentCatalog)) ?? .defaultSeed()
    }

    public static func isoNow() -> String { LunaFormatters.iso8601Basic.string(from: Date()) }
    public static var defaultOffices: [LunaOfficeConfig] { [] }

    public mutating func normalize() {
        schemaVersion = Self.currentSchemaVersion
        if profileId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { profileId = "default" }
        if profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { profileName = "默认环境" }
        userNickname = userNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        appDisplayName = "Luna Agent"; updatedAt = Self.isoNow()
        api.normalize(); customPaths.normalize(); agentCatalog.normalize()
    }

    public func redacted(includeSecrets: Bool = false) -> LunaAgentConfigFile {
        guard !includeSecrets else { return self }
        var copy = self; copy.api.mausBotToken = ""; copy.api.relayAPIKey = ""; copy.api.remoteConfigToken = ""; return copy
    }

    public func encodedJSON(pretty: Bool = true, includeSecrets: Bool = false) throws -> Data {
        try (pretty ? Self.prettyEncoder : Self.compactEncoder).encode(redacted(includeSecrets: includeSecrets))
    }

    public static func decoded(from data: Data) throws -> LunaAgentConfigFile {
        var cfg = try APIClient.decoder.decode(LunaAgentConfigFile.self, from: data); cfg.normalize(); return cfg
    }
}

// MARK: - 连通性检查器 & 统一 API 直连调用器

public struct LunaEndpointProbeResult: Identifiable, Hashable, Sendable {
    public let id, title, urlString, statusSummary: String; public let route: LunaChannelRoute; public let reachable: Bool; public let latencyMs: Int?
}

public enum LunaConnectivityTester {
    public static func probeAll(api: LunaAPIConfig) async -> [LunaEndpointProbeResult] {
        let relayTitle = api.deploymentMode == .officialRelay ? "官方中转服务（LLMRelay）" : "私有化中转服务"
        let targets: [(Int, String, String, LunaChannelRoute, String, String)] = [
            (0, "mausbot", "电脑直连状态", .mausBot, api.mausBotURL.isEmpty ? "" : api.mausBotURL + "/api/bots?messages=0&compact=1", api.mausBotToken),
            (1, "model-relay", relayTitle, .modelRelay, api.effectiveRelayBaseURL, ""),
            (2, "remote-config", "配置同步服务", .remoteConfig, api.remoteConfigURL.isEmpty ? "" : api.remoteConfigURL + "/api/health", "")
        ]
        return await withTaskGroup(of: (Int, LunaEndpointProbeResult).self) { group in
            for t in targets { group.addTask { (t.0, await probeSingle(id: t.1, title: t.2, route: t.3, urlString: t.4, bearerToken: t.5)) } }
            var items: [(Int, LunaEndpointProbeResult)] = []
            for await r in group { items.append(r) }
            return items.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func probeSingle(id: String, title: String, route: LunaChannelRoute, urlString: String, bearerToken: String) async -> LunaEndpointProbeResult {
        guard !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return LunaEndpointProbeResult(id: id, title: title, urlString: "", statusSummary: "尚未设置", route: route, reachable: false, latencyMs: nil)
        }
        guard let url = URL(string: urlString) else {
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "连接地址填写有误，请检查后重试", route: route, reachable: false, latencyMs: nil)
        }
        if !bearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !APIClient.isSecureBearerDestination(url) {
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "请使用 https:// 安全连接或局域网地址", route: route, reachable: false, latencyMs: nil)
        }
        let start = Date()
        do {
            let (_, resp) = try await APIClient.shared.data(for: APIClient.makeBearerRequest(url: url, method: "GET", token: bearerToken, timeout: 8))
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let http = resp as? HTTPURLResponse {
                if http.statusCode == 401 || http.statusCode == 403 {
                    return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "连接口令已失效，请重新扫码直连", route: route, reachable: false, latencyMs: ms)
                }
                let ok = (200...404).contains(http.statusCode)
                let speedDesc = ms < 250 ? "响应很快" : (ms < 800 ? "连接正常" : "网络稍慢")
                return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: ok ? "已直连 · \(speedDesc)" : "电脑端暂时繁忙，请稍后再试", route: route, reachable: ok, latencyMs: ms)
            }
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "已直连 · 响应正常", route: route, reachable: true, latencyMs: ms)
        } catch {
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: APIClient.friendlyErrorMessage(error, fallback: "暂时联系不上电脑，请确认电脑端正在运行"), route: route, reachable: false, latencyMs: nil)
        }
    }
}

public enum LunaDirectAPIFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case openai = "openai", anthropic = "anthropic"
    public var id: String { rawValue }
    public var displayName: String { self == .openai ? "通用兼容格式（默认）" : "原生格式" }
    public static func resolved(rawFormat: String, baseURL: String) -> LunaDirectAPIFormat {
        if rawFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "anthropic" { return .anthropic }
        let low = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (low.contains("anthropic.com") || low.hasSuffix("/messages")) ? .anthropic : .openai
    }
}

public enum LunaDirectLLMError: LocalizedError {
    case invalidURL, httpError(Int, String), emptyResponse
    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "连接地址格式有误，请检查后重试。"
        case .httpError(let code, _):
            if code == 401 || code == 403 { return "连接口令无效或已过期，请更新后再试。" }
            return "助手暂时繁忙，请稍后再试。"
        case .emptyResponse: return "助手暂时没有返回内容，请再试一次。"
        }
    }
}

public enum LunaDirectLLMClient {
    public static func complete(baseURL rawBaseURL: String, apiKey: String, format rawFormat: String, model: String, systemPrompt: String, userPrompt: String, temperature: Double = 0.2, maxTokens: Int = 2048, timeout: TimeInterval = 45) async throws -> String {
        let fmt = LunaDirectAPIFormat.resolved(rawFormat: rawFormat, baseURL: rawBaseURL)
        let norm = APIClient.trimBaseURL(rawBaseURL)
        let suffix = fmt == .openai ? "/chat/completions" : "/messages"
        let target = norm.lowercased().hasSuffix(suffix) ? norm : (norm.lowercased().hasSuffix("/v1") ? norm + suffix : norm + "/v1" + suffix)
        guard let url = URL(string: target), APIClient.isSecureBearerDestination(url) else { throw LunaDirectLLMError.invalidURL }

        let body: [String: Any]
        var extraHeaders: [String: String] = ["Content-Type": "application/json"]
        let bearerToken: String
        if fmt == .openai {
            bearerToken = apiKey
            body = ["model": model, "temperature": temperature, "messages": [["role": "system", "content": systemPrompt], ["role": "user", "content": userPrompt]]]
        } else {
            bearerToken = ""
            extraHeaders["x-api-key"] = apiKey
            extraHeaders["anthropic-version"] = "2023-06-01"
            body = ["model": model, "max_tokens": maxTokens, "temperature": temperature, "system": systemPrompt, "messages": [["role": "user", "content": userPrompt]]]
        }
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let req = APIClient.makeBearerRequest(url: url, method: "POST", token: bearerToken, timeout: timeout, headers: extraHeaders, body: bodyData)

        let (data, response) = try await APIClient.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw LunaDirectLLMError.emptyResponse }
        guard (200..<300).contains(http.statusCode) else { throw LunaDirectLLMError.httpError(http.statusCode, String(data: data.prefix(200), encoding: .utf8) ?? "") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LunaDirectLLMError.emptyResponse }
        let text: String? = fmt == .openai
            ? ((json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
            : (json["content"] as? [[String: Any]])?.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }.joined(separator: "\n")
        let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw LunaDirectLLMError.emptyResponse }
        return cleaned
    }
}
