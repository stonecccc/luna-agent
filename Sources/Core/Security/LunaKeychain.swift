import Foundation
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

    private static func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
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
