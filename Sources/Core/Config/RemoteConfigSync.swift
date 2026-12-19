import Foundation
import LunaCore
import Observation

// MARK: - 1. 远程配置同步服务（ETag 零流量检查 + 平滑生效）
struct LunaRemoteConfigEnvelope: Codable {
    let ok: Bool?
    let profileId: String?
    let configVersion: Int
    let updatedBy: String
    let updatedAt: String
    let summary: String
    let config: LunaAgentConfigFile
}

@MainActor
@Observable
final class LunaRemoteConfigSyncService {
    static let shared = LunaRemoteConfigSyncService()
    private static let versionKey = "luna.remoteConfig.version.v1"
    private static let etagKey = "luna.remoteConfig.etag.v1"

    var configVersion: Int
    var lastUpdatedBy = ""
    var lastSummary = ""
    var lastSyncAt: Date?
    var bannerMessage: String?
    var isSyncing = false
    var lastError: String?

    private var lastETag: String?
    private var bannerTask: Task<Void, Never>?

    init() {
        self.configVersion = UserDefaults.standard.integer(forKey: Self.versionKey)
        self.lastETag = UserDefaults.standard.string(forKey: Self.etagKey)
    }

    func dismissBanner() {
        bannerTask?.cancel()
        bannerMessage = nil
    }

    private func resolveEndpoint(configStore: AppConfigStore, includeSecrets: Bool) -> (url: URL, token: String)? {
        let api = configStore.config.api
        let base = api.resolvedRemoteConfigBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = [api.remoteConfigToken, LunaKeychain.loadRemoteConfigToken() ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard !base.isEmpty, !token.isEmpty else { return nil }
        let profile = configStore.config.profileId.isEmpty ? "default" : configStore.config.profileId
        guard var comps = URLComponents(string: "\(base)/api/luna-config") else { return nil }
        comps.queryItems = [URLQueryItem(name: "profile", value: profile)] + (includeSecrets ? [URLQueryItem(name: "includeSecrets", value: "1")] : [])
        guard let url = comps.url else { return nil }
        return (url, token)
    }

    @discardableResult
    func syncIfNeeded(store: LunaStore, configStore: AppConfigStore? = nil, force: Bool = false) async -> Bool {
        let resolvedConfigStore = configStore ?? .shared
        guard let endpoint = resolveEndpoint(configStore: resolvedConfigStore, includeSecrets: true) else { return false }
        let api = resolvedConfigStore.config.api
        isSyncing = true
        defer { isSyncing = false }

        var headers: [String: String] = [:]
        if !force, let etag = lastETag, !etag.isEmpty { headers["If-None-Match"] = etag }
        let req = APIClient.makeBearerRequest(url: endpoint.url, method: "GET", token: endpoint.token, timeout: 12, headers: headers)

        do {
            let (data, resp) = try await LunaNetworkTransport.shared.data(for: req, pool: .api, resourceTimeout: 20)
            guard let http = resp as? HTTPURLResponse else { return false }
            lastSyncAt = Date()
            if http.statusCode == 304 { lastError = nil; return false }
            guard (200...299).contains(http.statusCode) else {
                lastError = "配置暂时没同步过来，网络恢复后会自动再试。"
                return false
            }
            let env = try APIClient.decoder.decode(LunaRemoteConfigEnvelope.self, from: data)
            if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                lastETag = etag; UserDefaults.standard.set(etag, forKey: Self.etagKey)
            }
            guard force || env.configVersion > configVersion else { lastError = nil; return false }
            var merged = env.config
            if merged.api.relayBaseURL.isEmpty { merged.api.relayBaseURL = api.relayBaseURL }
            if merged.api.relayAPIKey.isEmpty { merged.api.relayAPIKey = api.relayAPIKey }
            if merged.api.mausBotURL.isEmpty { merged.api.mausBotURL = api.mausBotURL }
            if merged.api.mausBotToken.isEmpty { merged.api.mausBotToken = api.mausBotToken }
            if merged.api.mausBotEndpoints.isEmpty && !api.mausBotEndpoints.isEmpty {
                merged.api.mausBotEndpoints = api.mausBotEndpoints
            }
            if merged.api.directConnectServerId.isEmpty { merged.api.directConnectServerId = api.directConnectServerId }
            if merged.api.directConnectCertFingerprint.isEmpty { merged.api.directConnectCertFingerprint = api.directConnectCertFingerprint }
            if !api.mausBotURL.isEmpty,
               LunaPairPayloadParser.inferEndpointKind(from: api.mausBotURL).isDirectChannel,
               !merged.api.mausBotURL.isEmpty,
               !LunaPairPayloadParser.inferEndpointKind(from: merged.api.mausBotURL).isDirectChannel {
                let remoteFallback = merged.api.mausBotURL
                let fallbackKind = LunaEndpointKind(rawValue: LunaPairPayloadParser.inferEndpointKind(from: remoteFallback).rawValue) ?? .publicEndpoint
                if !merged.api.mausBotEndpoints.contains(where: { $0.url.caseInsensitiveCompare(remoteFallback) == .orderedSame }) {
                    merged.api.mausBotEndpoints.append(LunaEndpointCandidate(kind: fallbackKind, url: remoteFallback))
                }
                merged.api.mausBotURL = api.mausBotURL
            }
            if merged.api.remoteConfigURL.isEmpty { merged.api.remoteConfigURL = api.remoteConfigURL }
            if merged.api.remoteConfigToken.isEmpty { merged.api.remoteConfigToken = api.remoteConfigToken }
            if merged.api.announcementURL.isEmpty { merged.api.announcementURL = api.announcementURL }
            let existingPaths = resolvedConfigStore.config.customPaths
            if merged.customPaths.effectiveKnowledgeDirs.isEmpty && !existingPaths.effectiveKnowledgeDirs.isEmpty {
                merged.customPaths.knowledgeDirs = existingPaths.effectiveKnowledgeDirs
                merged.customPaths.vaultRoot = existingPaths.vaultRoot
            }
            if merged.customPaths.effectiveProjectDirs.isEmpty && !existingPaths.effectiveProjectDirs.isEmpty {
                merged.customPaths.projectDirs = existingPaths.effectiveProjectDirs
            }
            merged.normalize()
            LunaUIConfigStore.shared.applyRemoteConfigPatch(merged.uiConfig)
            resolvedConfigStore.config = merged
            _ = resolvedConfigStore.save(message: "已同步远程配置 v\(env.configVersion)")
            store.applyImportedConfigFile(merged)
            configVersion = env.configVersion; lastUpdatedBy = env.updatedBy; lastSummary = env.summary; lastError = nil
            UserDefaults.standard.set(env.configVersion, forKey: Self.versionKey)
            let actor = env.updatedBy.hasPrefix("ai:") ? "助手" : "远端"
            showBanner("\(actor)已为你更新配置：\(env.summary.isEmpty ? "配置已更新至 v\(env.configVersion)" : env.summary)")
            return true
        } catch {
            lastError = "配置暂时没同步过来，网络恢复后会自动再试。"
            return false
        }
    }

    @discardableResult
    func pushCurrentConfig(store: LunaStore? = nil, configStore: AppConfigStore? = nil, summary: String = "更新 Agent 与模型配置") async -> (ok: Bool, message: String) {
        let resolvedConfigStore = configStore ?? .shared
        guard let endpoint = resolveEndpoint(configStore: resolvedConfigStore, includeSecrets: false) else {
            return (false, "未配置云端同步地址或口令（仅已同步到 Luna Agent 电脑端）")
        }
        isSyncing = true
        defer { isSyncing = false }

        var snapshot = resolvedConfigStore.config
        snapshot.normalize()
        do {
            let cfgData = try snapshot.encodedJSON(pretty: false, includeSecrets: false)
            guard let cfgObj = try JSONSerialization.jsonObject(with: cfgData) as? [String: Any] else { return (false, "配置序列化失败") }
            #if os(macOS)
            let actorId = "macos:luna-agent"
            #else
            let actorId = "ios:luna-agent"
            #endif
            let bodyData = try JSONSerialization.data(withJSONObject: ["updatedBy": actorId, "summary": summary, "config": cfgObj])
            let req = APIClient.makeBearerRequest(url: endpoint.url, method: "PUT", token: endpoint.token, timeout: 15,
                                                  headers: ["Content-Type": "application/json"], body: bodyData)
            let (data, resp) = try await LunaNetworkTransport.shared.data(for: req, pool: .api, resourceTimeout: 20)
            guard let http = resp as? HTTPURLResponse else { return (false, "云端无响应") }
            guard (200...299).contains(http.statusCode) else {
                lastError = "配置暂时没同步过去，网络恢复后会自动再试。"
                return (false, "配置暂时没同步过去，网络恢复后会自动再试。")
            }
            if let env = try? APIClient.decoder.decode(LunaRemoteConfigEnvelope.self, from: data) {
                configVersion = env.configVersion; UserDefaults.standard.set(env.configVersion, forKey: Self.versionKey)
            }
            if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                lastETag = etag; UserDefaults.standard.set(etag, forKey: Self.etagKey)
            }
            lastSyncAt = Date(); lastSummary = summary; lastError = nil
            showBanner("已一键同步到云端：\(summary)")
            return (true, "已一键同步到云端（v\(configVersion)），另一端将自动拉取生效")
        } catch {
            lastError = "配置暂时没同步过去，网络恢复后会自动再试。"
            return (false, "配置暂时没同步过去，网络恢复后会自动再试。")
        }
    }

    func presentBanner(_ text: String) { showBanner(text) }

    private func showBanner(_ text: String) {
        bannerTask?.cancel()
        bannerMessage = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.bannerMessage = nil
        }
    }
}

// MARK: - 2. 版本更新公告中心
struct LunaAnnouncement: Identifiable, Codable, Hashable {
    let id: String
    let version: String
    let build: String
    let title: String
    let publishedAt: String
    let highlights: [String]
    let actionHint: String

    init(id: String, version: String, build: String = "", title: String, publishedAt: String, highlights: [String], actionHint: String = "") {
        self.id = id; self.version = version; self.build = build; self.title = title
        self.publishedAt = publishedAt; self.highlights = highlights; self.actionHint = actionHint
    }
}

private struct LunaAnnouncementsResponse: Codable {
    let ok: Bool?
    let announcements: [LunaAnnouncement]
}

@MainActor
@Observable
final class LunaAnnouncementCenter {
    static let shared = LunaAnnouncementCenter()
    private static let lastSeenVersionKey = "luna.announcement.lastSeenVersion.v1"
    private static let seenIdsKey = "luna.announcement.seenIds.v1" // gitleaks:allow
    private static let etagKey = "luna.announcement.etag.v1"

    static let builtInReleases: [LunaAnnouncement] = [
        LunaAnnouncement(
            id: "builtin-v1.3.0", version: "1.3.0", build: "20261204",
            title: "Luna Agent 架构重构与极致提速", publishedAt: "2026-12-04",
            highlights: [
                "全量清理旧架构与冗余轮询，代码与后台功耗大幅下降",
                "健康打分/情境/病历上传独立呈现，与手表语音日记彻底解耦",
                "真 SSE 增量更新 + 富文本缓存，长对话滑动丝滑流畅",
                "统一配置真值源，扫码与远程同步不再冲突"
            ],
            actionHint: "随时可在「设置 → 关于与更新公告」里回看历史更新"
        )
    ]

    var remoteAnnouncements: [LunaAnnouncement] = []
    var pendingAnnouncement: LunaAnnouncement?
    var isChecking = false

    private var seenIds: Set<String>
    private var lastSeenVersion: String
    private var lastETag: String?

    var currentAppVersion: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0" }
    var currentAppBuild: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "" }
    var allAnnouncements: [LunaAnnouncement] {
        var seen: Set<String> = []
        return (remoteAnnouncements + Self.builtInReleases).filter { seen.insert($0.id).inserted }
    }

    init() {
        let d = UserDefaults.standard
        self.lastSeenVersion = d.string(forKey: Self.lastSeenVersionKey) ?? ""
        self.seenIds = Set(d.stringArray(forKey: Self.seenIdsKey) ?? [])
        self.lastETag = d.string(forKey: Self.etagKey)
    }

    func checkForUpdates(api: LunaAPIConfig, forceRemote: Bool = false) async {
        await fetchRemoteAnnouncements(api: api, force: forceRemote)
        evaluatePendingAnnouncement()
    }

    func fetchRemoteAnnouncements(api: LunaAPIConfig, force: Bool = false) async {
        let dedicated = api.announcementURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = api.resolvedAnnouncementBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let mausBase = api.mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if dedicated.isEmpty && !mausBase.isEmpty && base.caseInsensitiveCompare(mausBase) == .orderedSame { return }
        guard !base.isEmpty, let url = URL(string: "\(base)/api/luna-announcements") else { return }
        isChecking = true
        defer { isChecking = false }
        var headers: [String: String] = [:]
        if !force, let etag = lastETag, !etag.isEmpty { headers["If-None-Match"] = etag }
        let req = APIClient.makeBearerRequest(url: url, method: "GET", timeout: 10, headers: headers)
        do {
            let (data, resp) = try await LunaNetworkTransport.shared.data(for: req, pool: .api, resourceTimeout: 20)
            guard let http = resp as? HTTPURLResponse, http.statusCode != 304, (200...299).contains(http.statusCode) else { return }
            remoteAnnouncements = try APIClient.decoder.decode(LunaAnnouncementsResponse.self, from: data).announcements
            if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                lastETag = etag; UserDefaults.standard.set(etag, forKey: Self.etagKey)
            }
        } catch { LunaLog.network.debug("remoteConfigSync ignored error: \(error.localizedDescription, privacy: .public)") }
    }

    func evaluatePendingAnnouncement() {
        if let unread = remoteAnnouncements.first(where: { !seenIds.contains($0.id) }) {
            pendingAnnouncement = unread; return
        }
        if lastSeenVersion != currentAppVersion, let latest = Self.builtInReleases.first, !seenIds.contains(latest.id) {
            pendingAnnouncement = latest
        }
    }

    func dismissCurrentAnnouncement() {
        if let current = pendingAnnouncement {
            seenIds.insert(current.id)
            UserDefaults.standard.set(Array(seenIds), forKey: Self.seenIdsKey)
        }
        lastSeenVersion = currentAppVersion
        UserDefaults.standard.set(lastSeenVersion, forKey: Self.lastSeenVersionKey)
        pendingAnnouncement = nil
    }
}

// MARK: - 3. 新用户引导状态管理
@MainActor
@Observable
final class LunaOnboardingState {
    static let shared = LunaOnboardingState()
    private static let completedKey = "luna.onboarding.completed.v1"
    var isPresented = false
    var isZeroEngineSetupPresented = false
    private var hasDismissedZeroEngineSetupInSession = false
    private var isEvaluatingZeroEngineSetup = false

    var hasCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: Self.completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.completedKey) }
    }

    func evaluateAutoPresent(store: LunaStore, configStore: AppConfigStore? = nil) {
        let resolved = configStore ?? .shared
        let maus = LunaMausBotStore.shared
        maus.reloadConfigFromPersistence()
        let legacyURL = (UserDefaults.standard.string(forKey: "luna.mausbot.baseURL.v1") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let keychainToken = (LunaKeychain.loadMausBotToken() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.isMausBotConfigured || maus.isConfigured || resolved.config.api.isConfigured || (!legacyURL.isEmpty && !keychainToken.isEmpty) {
            hasCompleted = true; isPresented = false; return
        }
        if !hasCompleted { isPresented = true }
    }

    /// 启动分流状态机（条件 A 老用户无感通道 + macOS 条件 B 1.5s 静默探测本机网关直入）
    func evaluateAutoPresentAsync(store: LunaStore, configStore: AppConfigStore? = nil) async {
        let resolved = configStore ?? .shared
        let maus = LunaMausBotStore.shared
        maus.reloadConfigFromPersistence()
        let legacyURL = (UserDefaults.standard.string(forKey: "luna.mausbot.baseURL.v1") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let keychainToken = (LunaKeychain.loadMausBotToken() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // 条件 A：老用户已有配置、钥匙串凭据或已完成过引导 -> 0 弹窗直进主会话
        if hasCompleted || resolved.isMausBotConfigured || maus.isConfigured || resolved.config.api.isConfigured || (!legacyURL.isEmpty && !keychainToken.isEmpty) {
            hasCompleted = true
            isPresented = false
            return
        }

        #if os(macOS)
        // 条件 B1：脱沙盒独立版内置引擎已就绪（或已原位接管本机运行服务）-> 自动绑定本机，跳过远程扫码墙
        if !LunaStandaloneZoneLayout.isRunningInAppSandbox(),
           LunaEngineSupervisor.shared.state.isHealthyRunning,
           let localURL = LunaEngineSupervisor.shared.state.activeLocalBaseURL {
            resolved.updateAPI({ api in
                api.mausBotURL = localURL
            }, message: "已连上本机助手")
            maus.applyConfig(baseURL: localURL, token: nil)
            await maus.refreshBots()
            hasCompleted = true
            isPresented = false
            return
        }

        // 条件 B2：全新安装但 1.5s 内静默探测到本机网关已运行且已有历史助手数据 -> 自动绑定并无感直入主会话
        if let found = await LunaEndpointRouter.shared.discoverLocalMacServer(timeoutSeconds: 1.5) {
            let probe = await maus.testConnection(baseURL: found.baseURL, token: "")
            if probe.ok {
                resolved.updateAPI({ api in
                    api.mausBotURL = found.baseURL
                    if let envId = found.envId, !envId.isEmpty { api.serverEnvironmentId = envId }
                }, message: "已自动连上本机助手")
                maus.applyConfig(baseURL: found.baseURL, token: nil)
                await maus.refreshBots()
                if !maus.bots.isEmpty {
                    hasCompleted = true
                    isPresented = false
                    LunaRemoteConfigSyncService.shared.bannerMessage = "已自动连上本机助手"
                    return
                }
            }
        }
        #endif

        // 条件 C：真正的新用户 -> 展示首次扫码配对引导页
        isPresented = true
    }

    func markCompleted() {
        hasCompleted = true
        isPresented = false
        Task { await evaluateZeroEngineSetupIfNeeded() }
    }

    func reopen() { isPresented = true }

    /// 仅在已连上电脑端且后端明确返回 engines == 0 时弹出 1 屏「选一个 AI 大脑」引导；
    /// 老用户（engines > 0）或离线/探测失败（nil）一律零打扰。
    func evaluateZeroEngineSetupIfNeeded() async {
        let maus = LunaMausBotStore.shared
        guard !isPresented, !hasDismissedZeroEngineSetupInSession, !isEvaluatingZeroEngineSetup, maus.isConfigured else { return }
        isEvaluatingZeroEngineSetup = true
        defer { isEvaluatingZeroEngineSetup = false }
        let engineCount = await maus.fetchAvailableEngineCount()
        if LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: maus.isConfigured,
            engineCount: engineCount,
            dismissedInSession: hasDismissedZeroEngineSetupInSession
        ) {
            await maus.refreshInstances()
            isZeroEngineSetupPresented = true
        }
    }

    func dismissZeroEngineSetup() {
        hasDismissedZeroEngineSetupInSession = true
        isZeroEngineSetupPresented = false
    }
}
