import Foundation

/// 线程安全的远程 UI 参数只读快照中心（供 iOS / macOS / Watch 视图与后台构建器零阻塞读取）
public final class LunaUIConfigStore: @unchecked Sendable {
    public static let shared = LunaUIConfigStore()

    private struct PersistedPatches: Codable {
        var relayPatch: LunaRemoteUIConfigPatch?
        var capabilitiesPatch: LunaRemoteUIConfigPatch?
    }

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String

    private var relayPatch: LunaRemoteUIConfigPatch?
    private var capabilitiesPatch: LunaRemoteUIConfigPatch?
    private var resolvedConfig: LunaRemoteUIConfig

    public init(defaults: UserDefaults? = .standard, storageKey: String = "luna.remoteUIConfig.patches.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let raw = defaults?.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(PersistedPatches.self, from: raw)
        {
            relayPatch = saved.relayPatch
            capabilitiesPatch = saved.capabilitiesPatch
            resolvedConfig = LunaRemoteUIConfig.resolve(
                relayPatch: saved.relayPatch,
                capabilitiesPatch: saved.capabilitiesPatch
            )
        } else {
            relayPatch = nil
            capabilitiesPatch = nil
            resolvedConfig = .defaults
        }
    }

    public var current: LunaRemoteUIConfig {
        lock.lock()
        defer { lock.unlock() }
        return resolvedConfig
    }

    public func applyRemoteConfigPatch(_ patch: LunaRemoteUIConfigPatch?) {
        lock.lock()
        relayPatch = patch
        resolvedConfig = LunaRemoteUIConfig.resolve(relayPatch: relayPatch, capabilitiesPatch: capabilitiesPatch)
        let snapshot = PersistedPatches(relayPatch: relayPatch, capabilitiesPatch: capabilitiesPatch)
        lock.unlock()
        persist(snapshot)
    }

    public func applyCapabilitiesPatch(_ patch: LunaRemoteUIConfigPatch?) {
        lock.lock()
        capabilitiesPatch = patch
        resolvedConfig = LunaRemoteUIConfig.resolve(relayPatch: relayPatch, capabilitiesPatch: capabilitiesPatch)
        let snapshot = PersistedPatches(relayPatch: relayPatch, capabilitiesPatch: capabilitiesPatch)
        lock.unlock()
        persist(snapshot)
    }

    public func reset() {
        lock.lock()
        relayPatch = nil
        capabilitiesPatch = nil
        resolvedConfig = .defaults
        lock.unlock()
        defaults?.removeObject(forKey: storageKey)
    }

    private func persist(_ snapshot: PersistedPatches) {
        guard let defaults else { return }
        if snapshot.relayPatch == nil, snapshot.capabilitiesPatch == nil {
            defaults.removeObject(forKey: storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
