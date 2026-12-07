import Foundation

// MARK: - Schema v4 统一配置模型（兼容旧 JSON 解码）

public enum LunaChannelRoute: String, Codable, Hashable, CaseIterable, Sendable {
    case mausBot = "mausbot", modelRelay = "model-relay", remoteConfig = "remote-config"
    public var badgeTitle: String { switch self { case .mausBot: return "MausBot 底座"; case .modelRelay: return "模型中转站"; case .remoteConfig: return "远程配置" } }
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
    public var mausBotURL, mausBotToken, relayBaseURL, relayAPIKey, relayAPIFormat, remoteConfigURL, remoteConfigToken, announcementURL: String

    public init(relayBaseURL: String = "", relayAPIKey: String = "", relayAPIFormat: String = "openai", remoteConfigURL: String = "", remoteConfigToken: String = "", announcementURL: String = "", mausBotURL: String = "", mausBotToken: String = "") {
        self.mausBotURL = mausBotURL; self.mausBotToken = mausBotToken; self.relayBaseURL = relayBaseURL; self.relayAPIKey = relayAPIKey
        self.relayAPIFormat = relayAPIFormat; self.remoteConfigURL = remoteConfigURL; self.remoteConfigToken = remoteConfigToken; self.announcementURL = announcementURL
    }

    enum CodingKeys: String, CodingKey { case mausBotURL, mausBotToken, relayBaseURL, relayAPIKey, relayAPIFormat, remoteConfigURL, remoteConfigToken, announcementURL }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mausBotURL = (try? c.decode(String.self, forKey: .mausBotURL)) ?? ""
        mausBotToken = (try? c.decode(String.self, forKey: .mausBotToken)) ?? ""
        relayBaseURL = (try? c.decode(String.self, forKey: .relayBaseURL)) ?? ""
        relayAPIKey = (try? c.decode(String.self, forKey: .relayAPIKey)) ?? ""
        relayAPIFormat = (try? c.decode(String.self, forKey: .relayAPIFormat)) ?? "openai"
        remoteConfigURL = (try? c.decode(String.self, forKey: .remoteConfigURL)) ?? ""
        remoteConfigToken = (try? c.decode(String.self, forKey: .remoteConfigToken)) ?? ""
        announcementURL = (try? c.decode(String.self, forKey: .announcementURL)) ?? ""
    }

    public mutating func normalize() {
        mausBotURL = Self.migrateLegacyCloudServerURL(mausBotURL); mausBotToken = mausBotToken.trimmingCharacters(in: .whitespacesAndNewlines)
        relayBaseURL = Self.migrateLegacyCloudServerURL(relayBaseURL); relayAPIKey = relayAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        relayAPIFormat = relayAPIFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "anthropic" ? "anthropic" : "openai"
        remoteConfigURL = Self.migrateLegacyCloudServerURL(remoteConfigURL); remoteConfigToken = remoteConfigToken.trimmingCharacters(in: .whitespacesAndNewlines)
        announcementURL = Self.migrateLegacyCloudServerURL(announcementURL)
    }

    public var resolvedRemoteConfigBaseURL: String { remoteConfigURL }
    public var resolvedAnnouncementBaseURL: String { !announcementURL.isEmpty ? announcementURL : (!remoteConfigURL.isEmpty ? remoteConfigURL : mausBotURL) }
    public var isConfigured: Bool { !mausBotURL.isEmpty || !relayBaseURL.isEmpty || !remoteConfigURL.isEmpty }

    public static func normalizedHTTPURL(_ raw: String, fallback: String = "") -> String {
        let t = APIClient.trimBaseURL(raw)
        return t.isEmpty ? fallback : ((t.hasPrefix("http://") || t.hasPrefix("https://")) ? t : "https://\(t)")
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
        let targets: [(Int, String, String, LunaChannelRoute, String, String)] = [
            (0, "mausbot", "MausBot 底座", .mausBot, api.mausBotURL.isEmpty ? "" : api.mausBotURL + "/api/bots?messages=0", api.mausBotToken),
            (1, "model-relay", "直连快模型 API", .modelRelay, api.relayBaseURL, ""),
            (2, "remote-config", "远程配置服务", .remoteConfig, api.remoteConfigURL.isEmpty ? "" : api.remoteConfigURL + "/api/health", "")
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
            return LunaEndpointProbeResult(id: id, title: title, urlString: "", statusSummary: "未配置", route: route, reachable: false, latencyMs: nil)
        }
        guard let url = URL(string: urlString) else {
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "地址格式无效", route: route, reachable: false, latencyMs: nil)
        }
        let start = Date()
        do {
            let (_, resp) = try await URLSession.shared.data(for: APIClient.makeBearerRequest(url: url, method: "GET", token: bearerToken, timeout: 8))
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let http = resp as? HTTPURLResponse {
                let ok = (200...404).contains(http.statusCode)
                return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: ok ? "可连通（HTTP \(http.statusCode)，\(ms)ms）" : "服务端返回 \(http.statusCode)（\(ms)ms）", route: route, reachable: ok, latencyMs: ms)
            }
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "已响应（\(ms)ms）", route: route, reachable: true, latencyMs: ms)
        } catch {
            return LunaEndpointProbeResult(id: id, title: title, urlString: urlString, statusSummary: "连接失败：\(error.localizedDescription)", route: route, reachable: false, latencyMs: nil)
        }
    }
}

public enum LunaDirectAPIFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case openai = "openai", anthropic = "anthropic"
    public var id: String { rawValue }
    public var displayName: String { self == .openai ? "OpenAI 格式 (/v1/chat/completions)" : "Anthropic 格式 (/v1/messages)" }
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
        case .invalidURL: return "API 地址格式不正确，请确认以 http:// 或 https:// 开头。"
        case .httpError(let code, let snippet): return "模型接口返回 HTTP \(code)\(snippet.isEmpty ? "" : "：\(snippet)")"
        case .emptyResponse: return "模型未返回有效文本内容。"
        }
    }
}

public enum LunaDirectLLMClient {
    public static func complete(baseURL rawBaseURL: String, apiKey: String, format rawFormat: String, model: String, systemPrompt: String, userPrompt: String, temperature: Double = 0.2, maxTokens: Int = 2048, timeout: TimeInterval = 45) async throws -> String {
        let fmt = LunaDirectAPIFormat.resolved(rawFormat: rawFormat, baseURL: rawBaseURL)
        let norm = APIClient.trimBaseURL(rawBaseURL)
        let suffix = fmt == .openai ? "/chat/completions" : "/messages"
        let target = norm.lowercased().hasSuffix(suffix) ? norm : (norm.lowercased().hasSuffix("/v1") ? norm + suffix : norm + "/v1" + suffix)
        guard let url = URL(string: target) else { throw LunaDirectLLMError.invalidURL }

        var req = URLRequest(url: url, timeoutInterval: timeout); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any]
        if fmt == .openai {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "temperature": temperature, "messages": [["role": "system", "content": systemPrompt], ["role": "user", "content": userPrompt]]]
        } else {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key"); req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": maxTokens, "temperature": temperature, "system": systemPrompt, "messages": [["role": "user", "content": userPrompt]]]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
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
