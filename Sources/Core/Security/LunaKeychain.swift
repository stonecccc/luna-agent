import Foundation
import LunaConnectKit
import Security

/// Unified Keychain token storage (never writes secrets to UserDefaults or plaintext files).
enum LunaKeychain {
    private static let service = "ai.luna.agent.multica"
    private static let mausBotAccount = "mausbot-token"
    private static let relayAPIKeyAccount = "relay-api-key"
    private static let remoteConfigAccount = "remote-config-token"
    private static let legacyGroupBoardAccount = "group-board-token"
    private static let vaultwardenServerURLAccount = "vaultwarden-server-url"
    private static let vaultwardenClientIDAccount = "vaultwarden-client-id"
    private static let vaultwardenClientSecretAccount = "vaultwarden-client-secret"
    private static let e2eeLocalPrivateKeyAccount = "e2ee-local-private-key-v1"
    private static let e2eePeerPublicKeyAccount = "e2ee-peer-public-key-v1"
    private static let e2eeRelayRoomIDAccount = "e2ee-relay-room-id-v1"
    private static let e2eeRelayWSURLAccount = "e2ee-relay-ws-url-v1"
    private static let googleLiveAPIKeyAccount = "google-live-api-key-v1"

    private static let cacheLock = NSLock()
    private static var cache: [String: String?] = [:]

    private static func fallbackEnvToken(keyPath: KeyPath<LunaAPIConfig, String>) -> String? {
        guard let appSup = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false),
              let data = try? Data(contentsOf: appSup.appendingPathComponent("LunaAgent/luna.env.json")),
              let file = try? APIClient.decoder.decode(LunaAgentConfigFile.self, from: data) else { return nil }
        let val = file.api[keyPath: keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    private static func loadWithFallback(account: String, legacyAccount: String? = nil, envKeyPath: KeyPath<LunaAPIConfig, String>) -> String? {
        if let v = loadSecret(account: account), !v.isEmpty { return v }
        if let legacyAccount, let v = loadSecret(account: legacyAccount), !v.isEmpty { return v }
        if let envTok = fallbackEnvToken(keyPath: envKeyPath) {
            saveSecret(envTok, account: account)
            return envTok
        }
        return nil
    }

    static func loadMausBotToken() -> String? { loadWithFallback(account: mausBotAccount, envKeyPath: \.mausBotToken) }
    static func saveMausBotToken(_ token: String) { saveSecret(token, account: mausBotAccount) }
    static func deleteMausBotToken() { deleteSecret(account: mausBotAccount) }

    static func loadRelayAPIKey() -> String? { loadWithFallback(account: relayAPIKeyAccount, envKeyPath: \.relayAPIKey) }
    static func saveRelayAPIKey(_ token: String) { saveSecret(token, account: relayAPIKeyAccount) }
    static func deleteRelayAPIKey() { deleteSecret(account: relayAPIKeyAccount) }

    static func loadRemoteConfigToken() -> String? {
        loadWithFallback(account: remoteConfigAccount, legacyAccount: legacyGroupBoardAccount, envKeyPath: \.remoteConfigToken)
    }
    static func saveRemoteConfigToken(_ token: String) { saveSecret(token, account: remoteConfigAccount) }
    static func deleteRemoteConfigToken() {
        deleteSecret(account: remoteConfigAccount)
        deleteSecret(account: legacyGroupBoardAccount)
    }

    static func loadVaultwardenServerURL() -> String? { loadSecret(account: vaultwardenServerURLAccount) }
    static func saveVaultwardenServerURL(_ url: String) { saveSecret(url, account: vaultwardenServerURLAccount) }
    static func deleteVaultwardenServerURL() { deleteSecret(account: vaultwardenServerURLAccount) }

    static func loadVaultwardenClientID() -> String? { loadSecret(account: vaultwardenClientIDAccount) }
    static func saveVaultwardenClientID(_ clientID: String) { saveSecret(clientID, account: vaultwardenClientIDAccount) }
    static func deleteVaultwardenClientID() { deleteSecret(account: vaultwardenClientIDAccount) }

    static func loadVaultwardenClientSecret() -> String? { loadSecret(account: vaultwardenClientSecretAccount) }
    static func saveVaultwardenClientSecret(_ clientSecret: String) { saveSecret(clientSecret, account: vaultwardenClientSecretAccount) }
    static func deleteVaultwardenClientSecret() { deleteSecret(account: vaultwardenClientSecretAccount) }

    static func clearVaultwardenCredentials() {
        deleteSecret(account: vaultwardenServerURLAccount)
        deleteSecret(account: vaultwardenClientIDAccount)
        deleteSecret(account: vaultwardenClientSecretAccount)
    }

    // MARK: - E2EE Identity & Pinned Peer Credentials (Additive, backwards-compatible)

    static func loadE2EELocalPrivateKeyBase64() -> String? { loadSecret(account: e2eeLocalPrivateKeyAccount) }
    static func saveE2EELocalPrivateKeyBase64(_ base64: String) { saveSecret(base64, account: e2eeLocalPrivateKeyAccount) }
    static func deleteE2EELocalPrivateKeyBase64() { deleteSecret(account: e2eeLocalPrivateKeyAccount) }

    static func loadE2EEPeerPublicKeyBase64() -> String? { loadSecret(account: e2eePeerPublicKeyAccount) }
    static func saveE2EEPeerPublicKeyBase64(_ base64: String) { saveSecret(base64, account: e2eePeerPublicKeyAccount) }
    static func deleteE2EEPeerPublicKeyBase64() { deleteSecret(account: e2eePeerPublicKeyAccount) }

    static func loadE2EERelayRoomID() -> String? { loadSecret(account: e2eeRelayRoomIDAccount) }
    static func saveE2EERelayRoomID(_ roomID: String) { saveSecret(roomID, account: e2eeRelayRoomIDAccount) }
    static func deleteE2EERelayRoomID() { deleteSecret(account: e2eeRelayRoomIDAccount) }

    static func loadE2EERelayWSURL() -> String? { loadSecret(account: e2eeRelayWSURLAccount) }
    static func saveE2EERelayWSURL(_ url: String) { saveSecret(url, account: e2eeRelayWSURLAccount) }
    static func deleteE2EERelayWSURL() { deleteSecret(account: e2eeRelayWSURLAccount) }

    static func clearE2EEPeerPinning() {
        deleteSecret(account: e2eePeerPublicKeyAccount)
        deleteSecret(account: e2eeRelayRoomIDAccount)
        deleteSecret(account: e2eeRelayWSURLAccount)
    }

    // MARK: - Local Host Public Relay Tunnel Identity (This-device only, never synced across different Macs)

    private static let meshRelayTunnelService = "com.lunaagent.mesh-relay-tunnel.v1"
    private static let meshRelayNodeIdAccount = "mesh-relay-node-id"
    private static let meshRelayTunnelSecretAccount = "mesh-relay-tunnel-secret"

    static func loadExistingMeshRelayNodeId() -> String? {
        guard let raw = loadScopedSecret(service: meshRelayTunnelService, account: meshRelayNodeIdAccount),
              LunaMeshRelayIdentity.isValidNodeId(raw) else { return nil }
        return raw
    }

    static func loadOrCreateMeshRelayIdentity() -> (nodeId: String, tunnelSecret: String) {
        if let existingId = loadScopedSecret(service: meshRelayTunnelService, account: meshRelayNodeIdAccount),
           let existingSecret = loadScopedSecret(service: meshRelayTunnelService, account: meshRelayTunnelSecretAccount),
           LunaMeshRelayIdentity.isValidNodeId(existingId),
           LunaMeshRelayIdentity.isValidTunnelSecret(existingSecret) {
            return (existingId, existingSecret)
        }
        let nodeId = LunaMeshRelayIdentity.generateNodeId()
        let secret = LunaMeshRelayIdentity.generateTunnelSecret()
        saveScopedSecret(nodeId, service: meshRelayTunnelService, account: meshRelayNodeIdAccount)
        saveScopedSecret(secret, service: meshRelayTunnelService, account: meshRelayTunnelSecretAccount)
        return (nodeId, secret)
    }

    // MARK: - Multi-Node Mesh Isolated Credentials (Keyed by nodeId, backwards-compatible with legacy single-node keys)

    private static let meshRosterKeyAccount = "mesh-roster-key-v1"

    private static func normalizedNodeKey(_ nodeId: String) -> String? {
        let cleaned = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func meshAccountName(nodeId: String, field: String) -> String {
        "mesh-node::\(nodeId.trimmingCharacters(in: .whitespacesAndNewlines))::\(field)"
    }

    static func saveNodeToken(_ token: String, nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        let account = meshAccountName(nodeId: nid, field: "token")
        saveSecret(token, account: account)
        saveSyncableSecret(token, account: account)
    }

    static func loadNodeToken(nodeId: String, fallbackToLegacy: Bool = false) -> String? {
        LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: nodeId,
            field: "token",
            fallbackToLegacy: fallbackToLegacy,
            loadIsolated: { account in
                if let local = loadSecret(account: account), !local.isEmpty { return local }
                if let synced = loadSyncableSecret(account: account), !synced.isEmpty {
                    saveSecret(synced, account: account)
                    return synced
                }
                return nil
            },
            loadLegacy: { loadMausBotToken() }
        )
    }

    static func deleteNodeToken(nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        let account = meshAccountName(nodeId: nid, field: "token")
        deleteSecret(account: account)
        deleteSyncableSecret(account: account)
    }

    static func saveNodeCertFingerprint(_ fingerprint: String, nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        saveSecret(fingerprint.lowercased(), account: meshAccountName(nodeId: nid, field: "cert-fp"))
    }

    static func loadNodeCertFingerprint(nodeId: String) -> String? {
        guard let nid = normalizedNodeKey(nodeId) else { return nil }
        return loadSecret(account: meshAccountName(nodeId: nid, field: "cert-fp"))
    }

    static func deleteNodeCertFingerprint(nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        deleteSecret(account: meshAccountName(nodeId: nid, field: "cert-fp"))
    }

    static func saveNodeE2EEPeerPublicKey(_ base64: String, nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        let account = meshAccountName(nodeId: nid, field: "e2ee-peer-pub")
        saveSecret(base64, account: account)
        saveSyncableSecret(base64, account: account)
    }

    static func loadNodeE2EEPeerPublicKey(nodeId: String, fallbackToLegacy: Bool = false) -> String? {
        LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: nodeId,
            field: "e2ee-peer-pub",
            fallbackToLegacy: fallbackToLegacy,
            loadIsolated: { account in
                if let local = loadSecret(account: account), !local.isEmpty { return local }
                if let synced = loadSyncableSecret(account: account), !synced.isEmpty {
                    saveSecret(synced, account: account)
                    return synced
                }
                return nil
            },
            loadLegacy: { loadE2EEPeerPublicKeyBase64() }
        )
    }

    static func saveNodeEd25519PublicKey(_ base64: String, nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        saveSecret(base64, account: meshAccountName(nodeId: nid, field: "ed25519-pub"))
    }

    static func loadNodeEd25519PublicKey(nodeId: String) -> String? {
        guard let nid = normalizedNodeKey(nodeId) else { return nil }
        return loadSecret(account: meshAccountName(nodeId: nid, field: "ed25519-pub"))
    }

    /// 单节点一键吊销：仅清除目标 nodeId 的隔离凭证与指纹，绝不影响其他节点与旧单机默认凭证。
    static func revokeNodeCredentials(nodeId: String) {
        guard let nid = normalizedNodeKey(nodeId) else { return }
        deleteSecret(account: meshAccountName(nodeId: nid, field: "token"))
        deleteSecret(account: meshAccountName(nodeId: nid, field: "cert-fp"))
        deleteSecret(account: meshAccountName(nodeId: nid, field: "e2ee-peer-pub"))
        deleteSecret(account: meshAccountName(nodeId: nid, field: "ed25519-pub"))
    }

    static func saveMeshRosterKey(_ base64: String) { saveSecret(base64, account: meshRosterKeyAccount) }
    static func loadMeshRosterKey() -> String? { loadSecret(account: meshRosterKeyAccount) }
    static func deleteMeshRosterKey() { deleteSecret(account: meshRosterKeyAccount) }

    // MARK: - Google Live API Direct Key (BYOK, Keychain-only, never persisted to UserDefaults)

    static func loadGoogleLiveAPIKey() -> String? { loadSecret(account: googleLiveAPIKeyAccount) }
    static func saveGoogleLiveAPIKey(_ apiKey: String) { saveSecret(apiKey, account: googleLiveAPIKeyAccount) }
    static func deleteGoogleLiveAPIKey() { deleteSecret(account: googleLiveAPIKeyAccount) }
    static var hasGoogleLiveAPIKey: Bool {
        guard let key = loadGoogleLiveAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !key.isEmpty
    }

    // MARK: - 手表日记专用钥匙串（严格沿用原 service/account，兼容老用户零迁移读取）

    static let watchDiaryService = "ai.luna.agent.watchdiary"
    static let watchDiarySTTAccount = "stt-api-key"
    static let watchDiaryGeminiSTTAccount = "gemini-stt-api-key"
    static let watchDiarySummaryAccount = "summary-api-key"

    static func loadWatchDiarySTTAPIKey() -> String {
        loadScopedSecret(service: watchDiaryService, account: watchDiarySTTAccount) ?? ""
    }

    static func saveWatchDiarySTTAPIKey(_ value: String) {
        saveScopedSecret(value, service: watchDiaryService, account: watchDiarySTTAccount)
    }

    static func loadWatchDiaryGeminiSTTAPIKey() -> String {
        loadScopedSecret(service: watchDiaryService, account: watchDiaryGeminiSTTAccount) ?? ""
    }

    static func saveWatchDiaryGeminiSTTAPIKey(_ value: String) {
        saveScopedSecret(value, service: watchDiaryService, account: watchDiaryGeminiSTTAccount)
    }

    static func loadWatchDiarySummaryAPIKey() -> String {
        loadScopedSecret(service: watchDiaryService, account: watchDiarySummaryAccount) ?? ""
    }

    static func saveWatchDiarySummaryAPIKey(_ value: String) {
        saveScopedSecret(value, service: watchDiaryService, account: watchDiarySummaryAccount)
    }

    static func loadScopedSecret(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func saveScopedSecret(_ rawValue: String, service: String, account: String) {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ] as CFDictionary)
        guard !cleaned.isEmpty, let data = cleaned.data(using: .utf8) else { return }
        SecItemAdd([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ] as CFDictionary, nil)
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func syncableQuery(account: String) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanTrue as Any
        ]
        #if os(macOS)
        // macOS 上 kSecAttrSynchronizable 必须启用 Data Protection Keychain，否则 SecItemAdd/CopyMatching 会因旧 login keychain 不支持 iCloud 同步而静默失败
        q[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue as Any
        #endif
        return q
    }

    private static func loadSyncableSecret(account: String) -> String? {
        var query = syncableQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty {
            return value
        }
        return nil
    }

    private static func saveSyncableSecret(_ token: String, account: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        let query = syncableQuery(account: account)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func deleteSyncableSecret(account: String) {
        _ = SecItemDelete(syncableQuery(account: account) as CFDictionary)
    }

    private static func loadSecret(account: String) -> String? {
        cacheLock.lock()
        if let cached = cache[account] { cacheLock.unlock(); return cached }
        cacheLock.unlock()

        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty {
            cacheLock.lock(); cache[account] = value; cacheLock.unlock()
            return value
        }
        if status == errSecItemNotFound {
            cacheLock.lock(); cache[account] = .some(nil); cacheLock.unlock()
        }
        return nil
    }

    private static func saveSecret(_ token: String, account: String) {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        deleteSecret(account: account)
        guard !cleaned.isEmpty, let data = cleaned.data(using: .utf8) else { return }
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
        cacheLock.lock(); cache[account] = cleaned; cacheLock.unlock()
    }

    private static func deleteSecret(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
        cacheLock.lock(); cache[account] = .some(nil); cacheLock.unlock()
    }
}
