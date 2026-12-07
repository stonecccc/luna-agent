import Foundation
import Observation

// MARK: - 服务端能力清单契约（GET /api/capabilities）

public enum LunaServerCapabilityProfile: String, Codable, Sendable, Equatable {
    /// 未配置服务器（纯单机本地模式）
    case unconfigured
    /// 纯原版 OpenMausBot（/api/capabilities 返回 404），极简干净模式，零扩展 404
    case coreOnly
    /// 伴生网关模式（/api/capabilities 返回 200 JSON），按能力清单精确亮灯
    case companion
}

/// 兼容服务端能力字段的两种 JSON 表达：布尔值 `true/false` 或对象 `{ "enabled": true, "provider": "...", "endpoint": "...", "scriptEdit": true }`
public struct LunaCapabilityToggle: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let provider: String?
    public let endpoint: String?
    public let scriptEdit: Bool?

    public init(enabled: Bool, provider: String? = nil, endpoint: String? = nil, scriptEdit: Bool? = nil) {
        self.enabled = enabled
        self.provider = provider
        self.endpoint = endpoint
        self.scriptEdit = scriptEdit
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, provider, endpoint, scriptEdit
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let boolVal = try? single.decode(Bool.self) {
            self.enabled = boolVal
            self.provider = nil
            self.endpoint = nil
            self.scriptEdit = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        self.provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        self.endpoint = try? c.decodeIfPresent(String.self, forKey: .endpoint)
        self.scriptEdit = try? c.decodeIfPresent(Bool.self, forKey: .scriptEdit)
    }
}

public struct LunaServerBranding: Codable, Sendable, Equatable {
    public let workspaceName: String?
    public let frameworkTitle: String?
    public let glossaryLabel: String?
    public let vaultLabel: String?

    public init(
        workspaceName: String? = nil,
        frameworkTitle: String? = nil,
        glossaryLabel: String? = nil,
        vaultLabel: String? = nil
    ) {
        self.workspaceName = workspaceName
        self.frameworkTitle = frameworkTitle
        self.glossaryLabel = glossaryLabel
        self.vaultLabel = vaultLabel
    }
}

public struct LunaServerAuthCapabilities: Codable, Sendable, Equatable {
    public let mode: String?
    public let providers: [String]?
}

/// Gemini Live 实时语音音频格式描述
public struct LunaGeminiLiveAudioFormat: Codable, Sendable, Equatable {
    public let encoding: String?
    public let sampleRate: Int?
    public let channels: Int?

    public init(encoding: String? = nil, sampleRate: Int? = nil, channels: Int? = nil) {
        self.encoding = encoding
        self.sampleRate = sampleRate
        self.channels = channels
    }
}

/// Gemini Live 实时语音能力声明（兼容布尔值或完整配置对象，旧服务端缺省时为 nil）
public struct LunaGeminiLiveCapability: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let wsPath: String?
    public let statusPath: String?
    public let defaultModel: String?
    public let audioInputFormat: LunaGeminiLiveAudioFormat?
    public let audioOutputFormat: LunaGeminiLiveAudioFormat?
    public let idleSleepSeconds: Int?
    public let heartbeatIntervalSeconds: Int?
    public let toolsEnabled: Bool?
    public let transcriptionEnabled: Bool?

    public init(
        enabled: Bool,
        wsPath: String? = nil,
        statusPath: String? = nil,
        defaultModel: String? = nil,
        audioInputFormat: LunaGeminiLiveAudioFormat? = nil,
        audioOutputFormat: LunaGeminiLiveAudioFormat? = nil,
        idleSleepSeconds: Int? = nil,
        heartbeatIntervalSeconds: Int? = nil,
        toolsEnabled: Bool? = nil,
        transcriptionEnabled: Bool? = nil
    ) {
        self.enabled = enabled
        self.wsPath = wsPath
        self.statusPath = statusPath
        self.defaultModel = defaultModel
        self.audioInputFormat = audioInputFormat
        self.audioOutputFormat = audioOutputFormat
        self.idleSleepSeconds = idleSleepSeconds
        self.heartbeatIntervalSeconds = heartbeatIntervalSeconds
        self.toolsEnabled = toolsEnabled
        self.transcriptionEnabled = transcriptionEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, wsPath, statusPath, defaultModel
        case audioInputFormat, audioOutputFormat
        case idleSleepSeconds, heartbeatIntervalSeconds
        case toolsEnabled, transcriptionEnabled
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let boolVal = try? single.decode(Bool.self) {
            self.enabled = boolVal
            self.wsPath = nil
            self.statusPath = nil
            self.defaultModel = nil
            self.audioInputFormat = nil
            self.audioOutputFormat = nil
            self.idleSleepSeconds = nil
            self.heartbeatIntervalSeconds = nil
            self.toolsEnabled = nil
            self.transcriptionEnabled = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        self.wsPath = try? c.decodeIfPresent(String.self, forKey: .wsPath)
        self.statusPath = try? c.decodeIfPresent(String.self, forKey: .statusPath)
        self.defaultModel = try? c.decodeIfPresent(String.self, forKey: .defaultModel)
        self.audioInputFormat = try? c.decodeIfPresent(LunaGeminiLiveAudioFormat.self, forKey: .audioInputFormat)
        self.audioOutputFormat = try? c.decodeIfPresent(LunaGeminiLiveAudioFormat.self, forKey: .audioOutputFormat)
        self.idleSleepSeconds = try? c.decodeIfPresent(Int.self, forKey: .idleSleepSeconds)
        self.heartbeatIntervalSeconds = try? c.decodeIfPresent(Int.self, forKey: .heartbeatIntervalSeconds)
        self.toolsEnabled = try? c.decodeIfPresent(Bool.self, forKey: .toolsEnabled)
        self.transcriptionEnabled = try? c.decodeIfPresent(Bool.self, forKey: .transcriptionEnabled)
    }

    public var resolvedWSPath: String {
        let trimmed = (wsPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "/api/ext/gemini-live/ws" : trimmed
    }

    public var resolvedDefaultModel: String {
        let trimmed = (defaultModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "gemini-4-live" : trimmed
    }

    public var resolvedIdleSleepSeconds: Int {
        max(15, idleSleepSeconds ?? 90)
    }

    public var resolvedHeartbeatIntervalSeconds: Int {
        max(5, heartbeatIntervalSeconds ?? 20)
    }
}

public struct LunaServerFeatureFlags: Codable, Sendable, Equatable {
    public let coreChat: LunaCapabilityToggle?
    public let board: LunaCapabilityToggle?
    public let collabFeed: LunaCapabilityToggle?
    public let whiteboards: LunaCapabilityToggle?
    public let notifications: LunaCapabilityToggle?
    public let feishu: LunaCapabilityToggle?
    public let triggers: LunaCapabilityToggle?
    public let workbench: LunaCapabilityToggle?
    public let workbenchSnapshot: LunaCapabilityToggle?
    public let mcphub: LunaCapabilityToggle?
    public let vaultwarden: LunaCapabilityToggle?
    public let vault: LunaCapabilityToggle?
    public let mcpHub: LunaCapabilityToggle?
    public let groupBoard: LunaCapabilityToggle?
    public let automationMonitor: LunaCapabilityToggle?
    public let tokenUsage: LunaCapabilityToggle?
    public let modelTiers: LunaCapabilityToggle?
    public let assistantArchive: LunaCapabilityToggle?
    public let assistantQuickLLM: LunaCapabilityToggle?
    public let mediaTusUpload: LunaCapabilityToggle?
    public let unifiedNotifications: LunaCapabilityToggle?
    public let clientLogs: LunaCapabilityToggle?
    public let videoStudio: LunaCapabilityToggle?
    public let geminiLive: LunaGeminiLiveCapability?
}

public struct LunaWorkbenchSectionsConfig: Codable, Sendable, Equatable {
    public let usage: Bool?
    public let health: Bool?
    public let vault: Bool?
    public let bots: Bool?
    public let framework: Bool?
    public let automationMonitor: Bool?
    public let groupBoard: Bool?
    public let devices: Bool?
    public let triggers: Bool?
    public let notifications: Bool?
    public let whiteboards: Bool?
    public let mcpHub: Bool?
}

public struct LunaServerChatWorkspacesConfig: Codable, Sendable, Equatable {
    public let enabledModes: [String]?
}

public struct LunaServerCapabilitiesPayload: Codable, Sendable, Equatable {
    public let ok: Bool?
    public let schemaVersion: Int?
    public let serverKind: String?
    public let serverVersion: String?
    public let generatedAt: String?
    public let deploymentProfile: String?
    public let branding: LunaServerBranding?
    public let auth: LunaServerAuthCapabilities?
    public let capabilities: LunaServerFeatureFlags?
    public let workbenchSections: LunaWorkbenchSectionsConfig?
    public let chatWorkspaces: LunaServerChatWorkspacesConfig?
    public let endpoints: [LunaEndpointCandidate]?
}

// MARK: - 能力发现门控 Store

@MainActor
@Observable
public final class ServerCapabilitiesStore {
    public static let shared = ServerCapabilitiesStore()

    private struct PersistedCache: Codable {
        let baseURL: String
        let profile: LunaServerCapabilityProfile
        let payload: LunaServerCapabilitiesPayload?
        let fetchedAt: Date
    }

    private let cacheKey = "luna.serverCapabilities.cache.v1"
    private let refreshTTLSeconds: TimeInterval = 60

    public private(set) var profile: LunaServerCapabilityProfile = .unconfigured
    public private(set) var payload: LunaServerCapabilitiesPayload? = nil
    public private(set) var cachedBaseURL: String = ""
    public private(set) var lastFetchedAt: Date? = nil
    public private(set) var isRefreshing: Bool = false

    @ObservationIgnored private var inFlightTask: Task<Void, Never>? = nil

    private init() {
        loadCacheIfMatchingCurrentServer()
    }

    // MARK: - 能力布尔门控（有则亮、无则藏、零 404）

    public var isCompanionServer: Bool {
        LunaMausBotStore.shared.isConfigured && profile == .companion
    }

    public var isCoreOnlyServer: Bool {
        LunaMausBotStore.shared.isConfigured && profile == .coreOnly
    }

    private func flagEnabled(_ keyPath: KeyPath<LunaServerFeatureFlags, LunaCapabilityToggle?>, defaultWhenCompanion: Bool = false) -> Bool {
        guard LunaMausBotStore.shared.isConfigured else { return false }
        guard profile == .companion else { return false }
        guard let flags = payload?.capabilities else { return defaultWhenCompanion }
        return flags[keyPath: keyPath]?.enabled ?? defaultWhenCompanion
    }

    public var supportsWorkbenchSnapshot: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.framework { return section }
        return payload?.capabilities?.workbenchSnapshot?.enabled
            ?? payload?.capabilities?.workbench?.enabled
            ?? false
    }

    public var supportsVault: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.vault { return section }
        return payload?.capabilities?.vault?.enabled
            ?? payload?.capabilities?.vaultwarden?.enabled
            ?? false
    }

    public var supportsMCPHub: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.mcpHub { return section }
        return payload?.capabilities?.mcpHub?.enabled
            ?? payload?.capabilities?.mcphub?.enabled
            ?? false
    }

    public var supportsGroupBoard: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.groupBoard { return section }
        return flagEnabled(\.groupBoard, defaultWhenCompanion: false)
    }

    public var supportsDevices: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.devices { return section }
        return supportsGroupBoard
    }

    public var supportsAutomationMonitor: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.automationMonitor { return section }
        return flagEnabled(\.automationMonitor, defaultWhenCompanion: false)
    }

    public var supportsTokenUsage: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.usage { return section }
        return flagEnabled(\.tokenUsage, defaultWhenCompanion: false)
    }

    public var supportsModelTiers: Bool {
        flagEnabled(\.modelTiers, defaultWhenCompanion: false)
    }

    public var supportsTriggers: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.triggers { return section }
        return flagEnabled(\.triggers, defaultWhenCompanion: false)
    }

    public var supportsWhiteboardSync: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.whiteboards { return section }
        return flagEnabled(\.whiteboards, defaultWhenCompanion: false)
    }

    public var supportsAssistantArchive: Bool {
        flagEnabled(\.assistantArchive, defaultWhenCompanion: false)
    }

    public var supportsAssistantQuickLLM: Bool {
        flagEnabled(\.assistantQuickLLM, defaultWhenCompanion: false)
    }

    public var supportsUnifiedNotifications: Bool {
        guard isCompanionServer else { return false }
        if let section = payload?.workbenchSections?.notifications { return section }
        return payload?.capabilities?.notifications?.enabled
            ?? payload?.capabilities?.unifiedNotifications?.enabled
            ?? true
    }

    public var supportsFeishu: Bool {
        flagEnabled(\.feishu, defaultWhenCompanion: false)
    }

    public var supportsClientLogs: Bool {
        guard LunaMausBotStore.shared.isConfigured, profile == .companion else { return false }
        return payload?.capabilities?.clientLogs?.enabled ?? true
    }

    /// 视频工坊是否支持单镜文案手改秒存与一键回退（旧服务端缺省 scriptEdit 时返回 false，优雅降级）
    public var supportsVideoStudioScriptEdit: Bool {
        guard isCompanionServer else { return false }
        guard let vs = payload?.capabilities?.videoStudio else { return false }
        return vs.enabled && (vs.scriptEdit == true)
    }

    /// 服务端是否开启 Gemini Live 实时语音通话（旧服务端缺省时自动隐藏入口，优雅降级）
    public var supportsGeminiLive: Bool {
        guard isCompanionServer else { return false }
        return payload?.capabilities?.geminiLive?.enabled == true
    }

    /// 当前有效的 Gemini Live 能力配置（未启用时返回 nil）
    public var geminiLiveCapability: LunaGeminiLiveCapability? {
        guard supportsGeminiLive else { return nil }
        return payload?.capabilities?.geminiLive
    }

    /// 服务端显式声明启用的聊天工作台模式（nil 表示服务端未声明，走客户端默认消费级策略）
    public var serverEnabledChatWorkspaceModes: Set<String>? {
        guard LunaMausBotStore.shared.isConfigured,
              profile == .companion,
              let modes = payload?.chatWorkspaces?.enabledModes else {
            return nil
        }
        return Set(modes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    }

    // MARK: - 参数化中性文案（支持服务端 branding 覆盖，默认零私有黑话）

    public var workspaceName: String {
        nonEmpty(payload?.branding?.workspaceName) ?? "我的工作台"
    }

    public var frameworkTitle: String {
        nonEmpty(payload?.branding?.frameworkTitle)
            ?? nonEmpty(payload?.branding?.workspaceName)
            ?? "系统总框架"
    }

    public var glossaryLabel: String {
        nonEmpty(payload?.branding?.glossaryLabel) ?? "常用词典"
    }

    public var vaultLabel: String {
        nonEmpty(payload?.branding?.vaultLabel) ?? "密钥保险箱"
    }

    public var profileSummaryText: String {
        guard LunaMausBotStore.shared.isConfigured else { return "单机本地模式" }
        switch profile {
        case .unconfigured: return "等待连接检测"
        case .coreOnly: return "标准核心模式"
        case .companion: return "完整扩展模式"
        }
    }

    // MARK: - 拉取与优雅降级

    public func refreshIfNeeded(force: Bool = false) async {
        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        guard maus.isConfigured, !baseURL.isEmpty else {
            resetToUnconfigured()
            return
        }

        if cachedBaseURL != baseURL {
            // 切换了服务器地址，重置旧缓存重新探测
            cachedBaseURL = baseURL
            profile = .coreOnly
            payload = nil
            lastFetchedAt = nil
        }

        if !force, let last = lastFetchedAt, Date().timeIntervalSince(last) < refreshTTLSeconds {
            return
        }

        if let existing = inFlightTask {
            await existing.value
            return
        }

        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRefreshing = true
            defer {
                self.isRefreshing = false
                self.inFlightTask = nil
            }
            await self.fetchCapabilities(baseURL: baseURL, token: token)
        }
        inFlightTask = task
        await task.value
    }

    public func resetToUnconfigured() {
        profile = .unconfigured
        payload = nil
        cachedBaseURL = ""
        lastFetchedAt = nil
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    private func fetchCapabilities(baseURL: String, token: String) async {
        guard let url = URL(string: "\(baseURL)/api/capabilities") else { return }
        let req = APIClient.makeBearerRequest(url: url, method: "GET", token: token, timeout: 8)
        do {
            let (data, resp) = try await APIClient.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return }
            if http.statusCode == 404 || http.statusCode == 405 || http.statusCode == 501 {
                // 纯原版 OpenMausBot 或未开启伴生扩展：静默进入干净核心模式，零 404 报错
                applyResult(baseURL: baseURL, profile: .coreOnly, payload: nil)
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                // 鉴权/临时服务端错误：保留已有缓存，不误杀界面
                return
            }
            if let decoded = try? LunaJSON.decoder.decode(LunaServerCapabilitiesPayload.self, from: data) {
                let kind = (decoded.serverKind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let resolvedProfile: LunaServerCapabilityProfile = (kind == "openmausbot-core" || kind == "core-only") ? .coreOnly : .companion
                applyResult(baseURL: baseURL, profile: resolvedProfile, payload: decoded)
            } else {
                // 返回了非 JSON（例如静态页面回退 HTML），视为无伴生能力
                applyResult(baseURL: baseURL, profile: .coreOnly, payload: nil)
            }
        } catch {
            // 弱网或离线：静默保留上次同服务器缓存，不弹错误
        }
    }

    private func applyResult(baseURL: String, profile: LunaServerCapabilityProfile, payload: LunaServerCapabilitiesPayload?) {
        self.cachedBaseURL = baseURL
        self.profile = profile
        self.payload = payload
        self.lastFetchedAt = Date()
        saveCache(PersistedCache(baseURL: baseURL, profile: profile, payload: payload, fetchedAt: Date()))
        if let advertisedEndpoints = payload?.endpoints, !advertisedEndpoints.isEmpty {
            LunaEndpointRouter.shared.mergeCapabilitiesEndpoints(advertisedEndpoints)
        }
    }

    private func loadCacheIfMatchingCurrentServer() {
        let currentURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        guard LunaMausBotStore.shared.isConfigured, !currentURL.isEmpty else {
            profile = .unconfigured
            payload = nil
            return
        }
        guard let raw = UserDefaults.standard.data(forKey: cacheKey),
              let saved = try? LunaJSON.decoder.decode(PersistedCache.self, from: raw),
              saved.baseURL == currentURL else {
            cachedBaseURL = currentURL
            profile = .coreOnly
            payload = nil
            return
        }
        cachedBaseURL = saved.baseURL
        profile = saved.profile
        payload = saved.payload
        lastFetchedAt = saved.fetchedAt
    }

    private func saveCache(_ entry: PersistedCache) {
        if let data = try? LunaJSON.encoder.encode(entry) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
