import Foundation
import Observation

/// 统一配置真值源（Schema v4）：密钥归 LunaKeychain，非密钥配置异步落盘。
@MainActor
@Observable
public final class AppConfigStore {
    public static let shared = AppConfigStore()

    public var config: LunaAgentConfigFile
    public var lastLoadedAt: Date?
    public var lastSavedAt: Date?
    public var lastMessage: String = ""
    public var lastError: String?

    public let configDirectoryURL: URL
    public let configFileURL: URL

    public var mausBotURL: String { config.api.mausBotURL }
    public var mausBotToken: String { Self.secret(LunaKeychain.loadMausBotToken(), fallback: config.api.mausBotToken) }
    public var isMausBotConfigured: Bool {
        let cleanURL = mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return false }
        return !mausBotToken.isEmpty || LunaAPIConfig.isLoopbackURL(cleanURL)
    }

    public var deploymentMode: LunaDeploymentMode { config.api.deploymentMode }
    public var relayBaseURL: String { config.api.effectiveRelayBaseURL }
    public var relayAPIFormat: String { config.api.relayAPIFormat }
    public var relayAPIKey: String { Self.secret(LunaKeychain.loadRelayAPIKey(), fallback: config.api.relayAPIKey) }

    public var remoteConfigURL: String { config.api.remoteConfigURL }
    public var remoteConfigToken: String { Self.secret(LunaKeychain.loadRemoteConfigToken(), fallback: config.api.remoteConfigToken) }

    public var announcementURL: String { config.api.resolvedAnnouncementBaseURL }
    public var knowledgeDirs: [String] { config.customPaths.effectiveKnowledgeDirs }
    public var projectDirs: [String] { config.customPaths.effectiveProjectDirs }

    private static func secret(_ kc: String?, fallback: String) -> String {
        let s = kc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return s.isEmpty ? fallback : s
    }

    private static func persistSecrets(_ api: LunaAPIConfig) {
        if !api.mausBotToken.isEmpty { LunaKeychain.saveMausBotToken(api.mausBotToken) }
        if !api.relayAPIKey.isEmpty { LunaKeychain.saveRelayAPIKey(api.relayAPIKey) }
        if !api.remoteConfigToken.isEmpty { LunaKeychain.saveRemoteConfigToken(api.remoteConfigToken) }
    }

    public func updateWorkspacePaths(knowledgeDirs: [String]? = nil, projectDirs: [String]? = nil, message: String = "已保存工作目录") {
        if let knowledgeDirs {
            config.customPaths.knowledgeDirs = knowledgeDirs
            config.customPaths.vaultRoot = knowledgeDirs.first ?? ""
        }
        if let projectDirs { config.customPaths.projectDirs = projectDirs }
        config.customPaths.normalize()
        _ = save(message: message)
    }

    public init(directoryURL: URL? = nil) {
        let fm = FileManager.default
        let dir = directoryURL ?? (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
            .appendingPathComponent("LunaAgent", isDirectory: true)
        self.configDirectoryURL = dir
        self.configFileURL = dir.appendingPathComponent("luna.env.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: configFileURL), var decoded = try? LunaAgentConfigFile.decoded(from: data) {
            decoded.normalize()
            self.config = decoded
            self.lastLoadedAt = Date()
        } else {
            self.config = LunaAgentConfigFile()
        }
        migrateLegacyDefaultsIfNeeded()
    }

    private func migrateLegacyDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        var changed = false

        if config.api.mausBotURL.isEmpty,
           let legacy = defaults.string(forKey: "luna.mausbot.baseURL.v1"),
           !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.api.mausBotURL = LunaAPIConfig.migrateLegacyCloudServerURL(legacy)
            changed = true
        }
        if let data = defaults.data(forKey: "luna.unifiedAPIConfig.v1"),
           let legacy = try? APIClient.decoder.decode(LunaAPIConfig.self, from: data) {
            if config.api.mausBotURL.isEmpty && !legacy.mausBotURL.isEmpty { config.api.mausBotURL = legacy.mausBotURL; changed = true }
            if config.api.relayBaseURL.isEmpty && !legacy.relayBaseURL.isEmpty {
                config.api.relayBaseURL = legacy.relayBaseURL
                config.api.relayAPIFormat = legacy.relayAPIFormat
                changed = true
            }
            if config.api.remoteConfigURL.isEmpty && !legacy.remoteConfigURL.isEmpty { config.api.remoteConfigURL = legacy.remoteConfigURL; changed = true }
            if config.api.announcementURL.isEmpty && !legacy.announcementURL.isEmpty { config.api.announcementURL = legacy.announcementURL; changed = true }
        }
        defaults.removeObject(forKey: "luna.groupBoard.baseURL")
        defaults.removeObject(forKey: "luna.multicaConfig.v1")
        if changed {
            config.normalize()
            save(message: "已自动迁移旧配置")
        }
    }

    public func updateAPI(_ mutate: (inout LunaAPIConfig) -> Void, message: String = "配置已保存") {
        let previous = config.api
        var next = previous
        mutate(&next)
        next.normalize()
        let shouldClearRelayKey = LunaDeploymentMode.shouldClearRelayCredential(
            previousMode: previous.deploymentMode,
            previousEffectiveRelayURL: previous.effectiveRelayBaseURL,
            nextMode: next.deploymentMode,
            nextEffectiveRelayURL: next.effectiveRelayBaseURL
        )
        if shouldClearRelayKey {
            // 切换部署模式或中转域名变更时，先删除 Keychain 旧中转口令，防止私有口令发往官方或跨域名泄露
            LunaKeychain.deleteRelayAPIKey()
            if !previous.relayAPIKey.isEmpty && next.relayAPIKey == previous.relayAPIKey {
                next.relayAPIKey = ""
            }
        }
        Self.persistSecrets(next)
        config.api = next
        config.syncPrimaryMeshNodeFromSingleNodeAPI()
        save(message: message)
        if previous.deploymentMode != next.deploymentMode || previous.effectiveRelayBaseURL != next.effectiveRelayBaseURL {
            LunaEndpointRouter.shared.reconcileMacRelayTunnelForConfigChange()
        }
    }

    public func applyImportedFile(_ file: LunaAgentConfigFile) {
        var normalized = file
        normalized.normalize()
        if normalized.api.mausBotURL.isEmpty { normalized.api.mausBotURL = config.api.mausBotURL }
        if normalized.api.relayBaseURL.isEmpty { normalized.api.relayBaseURL = config.api.relayBaseURL }
        if normalized.api.remoteConfigURL.isEmpty { normalized.api.remoteConfigURL = config.api.remoteConfigURL }
        if normalized.api.announcementURL.isEmpty { normalized.api.announcementURL = config.api.announcementURL }
        if normalized.customPaths.effectiveKnowledgeDirs.isEmpty && !config.customPaths.effectiveKnowledgeDirs.isEmpty {
            normalized.customPaths.knowledgeDirs = config.customPaths.effectiveKnowledgeDirs
            normalized.customPaths.vaultRoot = config.customPaths.vaultRoot
        }
        if normalized.customPaths.effectiveProjectDirs.isEmpty && !config.customPaths.effectiveProjectDirs.isEmpty {
            normalized.customPaths.projectDirs = config.customPaths.effectiveProjectDirs
        }
        Self.persistSecrets(normalized.api)
        config = normalized
        save(message: "已导入环境配置")
    }

    @discardableResult
    public func save(message: String = "配置已保存") -> Bool {
        config.normalize()
        let redacted = config.redacted(includeSecrets: false)
        let targetURL = configFileURL
        lastSavedAt = Date()
        lastMessage = message
        lastError = nil
        Task.detached(priority: .utility) { try? await DiskCache.shared.save(redacted, to: targetURL) }
        return true
    }

    @discardableResult
    public func importJSONString(_ raw: String) -> Bool {
        guard let data = raw.data(using: .utf8), let decoded = try? LunaAgentConfigFile.decoded(from: data) else {
            lastError = "无法解析 JSON 环境配置"
            return false
        }
        applyImportedFile(decoded)
        return true
    }

    @discardableResult
    public func importFromFile(_ url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let decoded = try? LunaAgentConfigFile.decoded(from: data) else {
            lastError = "无法读取或解析所选环境文件"
            return false
        }
        applyImportedFile(decoded)
        return true
    }
}
