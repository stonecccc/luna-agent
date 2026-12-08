import Foundation


/// 本地各 Store 当前值的轻量只读快照（仅含外观皮肤、画布/对话展示偏好等非敏感偏好，严禁包含域名、昵称或密钥）
public struct LunaICloudLocalPreferencesSnapshot: Equatable, Sendable {
    public var deviceTag: String
    public var primaryBotAvatarSkin: String?
    public var botAvatarOverrides: [String: String]
    public var officeNameOverrides: [String: String]?
    public var officeAppearanceOverrides: [String: String]?
    public var chatWorkspaceOverrides: [String: String]
    public var chatWorkspaceEnabledOverrides: [String: Bool]
    public var contextAutoCompactMode: String?
    public var hiddenBoardThreadIds: [String]

    public init(
        deviceTag: String = "",
        primaryBotAvatarSkin: String? = nil,
        botAvatarOverrides: [String: String] = [:],
        officeNameOverrides: [String: String]? = nil,
        officeAppearanceOverrides: [String: String]? = nil,
        chatWorkspaceOverrides: [String: String] = [:],
        chatWorkspaceEnabledOverrides: [String: Bool] = [:],
        contextAutoCompactMode: String? = nil,
        hiddenBoardThreadIds: [String] = []
    ) {
        self.deviceTag = deviceTag
        self.primaryBotAvatarSkin = primaryBotAvatarSkin
        self.botAvatarOverrides = botAvatarOverrides
        self.officeNameOverrides = officeNameOverrides
        self.officeAppearanceOverrides = officeAppearanceOverrides
        self.chatWorkspaceOverrides = chatWorkspaceOverrides
        self.chatWorkspaceEnabledOverrides = chatWorkspaceEnabledOverrides
        self.contextAutoCompactMode = contextAutoCompactMode
        self.hiddenBoardThreadIds = hiddenBoardThreadIds
    }
}

/// iCloud 多端同步载荷（Schema v1，全字段 decodeIfPresent 兜底，100% 向后兼容）
/// 仅同步纯外观皮肤、画布/对话展示等非敏感偏好；绝不上传部署域名、用户昵称、助手名或任何凭据。
public struct LunaICloudSyncPayload: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maxEncodedBytes = 48 * 1024
    /// Apple NSUbiquitousKeyValueStore 总配额（1 MB）与 80% 预警线
    public static let totalKVStoreQuotaBytes = 1_048_576
    public static let quotaWarningThresholdBytes = 838_860

    public struct QuotaHealthReport: Equatable, Sendable {
        public let usedBytes: Int
        public let quotaBytes: Int
        public let usageRatio: Double
        public let isWarning: Bool
        public let isOverLimit: Bool
    }

    public static func quotaHealthReport(usedBytes: Int) -> QuotaHealthReport {
        let clamped = max(0, usedBytes)
        let ratio = Double(clamped) / Double(totalKVStoreQuotaBytes)
        return QuotaHealthReport(
            usedBytes: clamped,
            quotaBytes: totalKVStoreQuotaBytes,
            usageRatio: ratio,
            isWarning: clamped >= quotaWarningThresholdBytes,
            isOverLimit: clamped > totalKVStoreQuotaBytes
        )
    }

    public var schemaVersion: Int
    public var updatedAt: TimeInterval
    public var deviceTag: String

    // 1. 外观与皮肤
    public var primaryBotAvatarSkin: String?
    public var primaryBotAvatarSkinUpdatedAt: TimeInterval

    public var botAvatarOverrides: [String: String]
    public var botAvatarOverridesUpdatedAt: TimeInterval

    public var officeNameOverrides: [String: String]
    public var officeAppearanceOverrides: [String: String]
    public var officeOverridesUpdatedAt: TimeInterval

    // 2. 聊天工作台与展示偏好
    public var chatWorkspaceOverrides: [String: String]
    public var chatWorkspaceEnabledOverrides: [String: Bool]
    public var chatWorkspaceUpdatedAt: TimeInterval

    public var contextAutoCompactMode: String?
    public var contextAutoCompactUpdatedAt: TimeInterval

    public var hiddenBoardThreadIds: [String]
    public var hiddenBoardThreadIdsUpdatedAt: TimeInterval

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        updatedAt: TimeInterval = 0,
        deviceTag: String = "",
        primaryBotAvatarSkin: String? = nil,
        primaryBotAvatarSkinUpdatedAt: TimeInterval = 0,
        botAvatarOverrides: [String: String] = [:],
        botAvatarOverridesUpdatedAt: TimeInterval = 0,
        officeNameOverrides: [String: String] = [:],
        officeAppearanceOverrides: [String: String] = [:],
        officeOverridesUpdatedAt: TimeInterval = 0,
        chatWorkspaceOverrides: [String: String] = [:],
        chatWorkspaceEnabledOverrides: [String: Bool] = [:],
        chatWorkspaceUpdatedAt: TimeInterval = 0,
        contextAutoCompactMode: String? = nil,
        contextAutoCompactUpdatedAt: TimeInterval = 0,
        hiddenBoardThreadIds: [String] = [],
        hiddenBoardThreadIdsUpdatedAt: TimeInterval = 0
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deviceTag = deviceTag
        self.primaryBotAvatarSkin = primaryBotAvatarSkin
        self.primaryBotAvatarSkinUpdatedAt = primaryBotAvatarSkinUpdatedAt
        self.botAvatarOverrides = botAvatarOverrides
        self.botAvatarOverridesUpdatedAt = botAvatarOverridesUpdatedAt
        self.officeNameOverrides = officeNameOverrides
        self.officeAppearanceOverrides = officeAppearanceOverrides
        self.officeOverridesUpdatedAt = officeOverridesUpdatedAt
        self.chatWorkspaceOverrides = chatWorkspaceOverrides
        self.chatWorkspaceEnabledOverrides = chatWorkspaceEnabledOverrides
        self.chatWorkspaceUpdatedAt = chatWorkspaceUpdatedAt
        self.contextAutoCompactMode = contextAutoCompactMode
        self.contextAutoCompactUpdatedAt = contextAutoCompactUpdatedAt
        self.hiddenBoardThreadIds = hiddenBoardThreadIds
        self.hiddenBoardThreadIdsUpdatedAt = hiddenBoardThreadIdsUpdatedAt
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, deviceTag
        case primaryBotAvatarSkin, primaryBotAvatarSkinUpdatedAt
        case botAvatarOverrides, botAvatarOverridesUpdatedAt
        case officeNameOverrides, officeAppearanceOverrides, officeOverridesUpdatedAt
        case chatWorkspaceOverrides, chatWorkspaceEnabledOverrides, chatWorkspaceUpdatedAt
        case contextAutoCompactMode, contextAutoCompactUpdatedAt
        case hiddenBoardThreadIds, hiddenBoardThreadIdsUpdatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? Self.currentSchemaVersion
        self.updatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt)) ?? 0
        self.deviceTag = (try? c.decodeIfPresent(String.self, forKey: .deviceTag)) ?? ""
        self.primaryBotAvatarSkin = try? c.decodeIfPresent(String.self, forKey: .primaryBotAvatarSkin)
        self.primaryBotAvatarSkinUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .primaryBotAvatarSkinUpdatedAt)) ?? 0
        self.botAvatarOverrides = (try? c.decodeIfPresent([String: String].self, forKey: .botAvatarOverrides)) ?? [:]
        self.botAvatarOverridesUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .botAvatarOverridesUpdatedAt)) ?? 0
        self.officeNameOverrides = (try? c.decodeIfPresent([String: String].self, forKey: .officeNameOverrides)) ?? [:]
        self.officeAppearanceOverrides = (try? c.decodeIfPresent([String: String].self, forKey: .officeAppearanceOverrides)) ?? [:]
        self.officeOverridesUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .officeOverridesUpdatedAt)) ?? 0
        self.chatWorkspaceOverrides = (try? c.decodeIfPresent([String: String].self, forKey: .chatWorkspaceOverrides)) ?? [:]
        self.chatWorkspaceEnabledOverrides = (try? c.decodeIfPresent([String: Bool].self, forKey: .chatWorkspaceEnabledOverrides)) ?? [:]
        self.chatWorkspaceUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .chatWorkspaceUpdatedAt)) ?? 0
        self.contextAutoCompactMode = try? c.decodeIfPresent(String.self, forKey: .contextAutoCompactMode)
        self.contextAutoCompactUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .contextAutoCompactUpdatedAt)) ?? 0
        self.hiddenBoardThreadIds = (try? c.decodeIfPresent([String].self, forKey: .hiddenBoardThreadIds)) ?? []
        self.hiddenBoardThreadIdsUpdatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .hiddenBoardThreadIdsUpdatedAt)) ?? 0
    }

    public var hasMeaningfulContent: Bool {
        primaryBotAvatarSkinUpdatedAt > 0
            || botAvatarOverridesUpdatedAt > 0
            || officeOverridesUpdatedAt > 0
            || chatWorkspaceUpdatedAt > 0
            || contextAutoCompactUpdatedAt > 0
            || hiddenBoardThreadIdsUpdatedAt > 0
    }
}

/// 安全红线清洗器：严禁任何明文密钥、口令、私钥或含凭据 URL 写入 iCloud KVStore
public enum LunaICloudSyncSanitizer {
    private static let secretPatterns: [NSRegularExpression] = [
        #"sk-[A-Za-z0-9_\-]{12,}"#,
        #"ghp_[A-Za-z0-9]{16,}"#,
        #"github_pat_[A-Za-z0-9_]{16,}"#,
        #"xox[baprs]-[A-Za-z0-9\-]{10,}"#,
        #"AIza[0-9A-Za-z\-_]{20,}"#,
        #"(?i)bearer\s+[A-Za-z0-9\.\-_]{12,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"(?i)(api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|password|passwd|secret)\s*[:=]\s*[^\s&;]{4,}"#,
        #"://[^/\s:@]+:[^/\s@]+@"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func containsSensitiveSecret(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for rx in secretPatterns {
            if rx.firstMatch(in: trimmed, options: [], range: range) != nil {
                return true
            }
        }
        return false
    }

    public static func sanitizeShortText(_ raw: String, maxLength: Int = 120) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !containsSensitiveSecret(trimmed) else { return "" }
        if trimmed.count <= maxLength { return trimmed }
        return String(trimmed.prefix(maxLength))
    }

    public static func sanitizeStringMap(_ dict: [String: String], maxEntries: Int = 100, maxValueLength: Int = 120) -> [String: String] {
        var out: [String: String] = [:]
        for key in dict.keys.sorted().prefix(maxEntries) {
            let cleanKey = sanitizeShortText(key, maxLength: 80)
            guard !cleanKey.isEmpty, let rawVal = dict[key] else { continue }
            let cleanVal = sanitizeShortText(rawVal, maxLength: maxValueLength)
            if !cleanVal.isEmpty { out[cleanKey] = cleanVal }
        }
        return out
    }

    public static func sanitizeIDList(_ items: [String], maxCount: Int = 200) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for raw in items {
            let clean = sanitizeShortText(raw, maxLength: 100)
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            out.append(clean)
            if out.count >= maxCount { break }
        }
        return out
    }

    public static func sanitizePayload(_ input: LunaICloudSyncPayload) -> LunaICloudSyncPayload {
        var out = input
        out.schemaVersion = LunaICloudSyncPayload.currentSchemaVersion
        out.deviceTag = sanitizeShortText(input.deviceTag, maxLength: 24)
        if let skin = input.primaryBotAvatarSkin {
            let clean = sanitizeShortText(skin, maxLength: 32)
            out.primaryBotAvatarSkin = clean.isEmpty ? nil : clean
        }
        out.botAvatarOverrides = sanitizeStringMap(input.botAvatarOverrides, maxEntries: 120, maxValueLength: 80)
        out.officeNameOverrides = sanitizeStringMap(input.officeNameOverrides, maxEntries: 40, maxValueLength: 60)
        out.officeAppearanceOverrides = sanitizeStringMap(input.officeAppearanceOverrides, maxEntries: 40, maxValueLength: 40)
        out.chatWorkspaceOverrides = sanitizeStringMap(input.chatWorkspaceOverrides, maxEntries: 120, maxValueLength: 40)
        var cleanEnabled: [String: Bool] = [:]
        for key in input.chatWorkspaceEnabledOverrides.keys.sorted().prefix(30) {
            let cleanKey = sanitizeShortText(key, maxLength: 40)
            if !cleanKey.isEmpty, let v = input.chatWorkspaceEnabledOverrides[key] { cleanEnabled[cleanKey] = v }
        }
        out.chatWorkspaceEnabledOverrides = cleanEnabled
        if let mode = input.contextAutoCompactMode {
            let clean = sanitizeShortText(mode, maxLength: 32)
            out.contextAutoCompactMode = clean.isEmpty ? nil : clean
        }
        out.hiddenBoardThreadIds = sanitizeIDList(input.hiddenBoardThreadIds, maxCount: 200)
        return out
    }

    /// 编码并确保体积严格低于 KVStore 单键安全上限（48KB），超限时自动裁剪低优先级列表
    public static func encodeBounded(_ input: LunaICloudSyncPayload, maxBytes: Int = LunaICloudSyncPayload.maxEncodedBytes) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var candidate = sanitizePayload(input)
        if let data = try? encoder.encode(candidate), data.count <= maxBytes {
            return data
        }
        // 第一级裁剪：缩减看板隐藏列表
        candidate.hiddenBoardThreadIds = Array(candidate.hiddenBoardThreadIds.prefix(60))
        if let data = try? encoder.encode(candidate), data.count <= maxBytes {
            return data
        }
        // 第二级裁剪：清空看板隐藏列表
        candidate.hiddenBoardThreadIds = []
        if let data = try? encoder.encode(candidate), data.count <= maxBytes {
            return data
        }
        // 第三级裁剪：清空扩展映射，确保核心外观与展示偏好必能编码落盘
        candidate.botAvatarOverrides = [:]
        candidate.officeNameOverrides = [:]
        candidate.officeAppearanceOverrides = [:]
        candidate.chatWorkspaceOverrides = [:]
        if let data = try? encoder.encode(candidate), data.count <= maxBytes {
            return data
        }
        return nil
    }
}

/// 分区级冲突合并结果
public struct LunaICloudMergeResult: Sendable {
    public let merged: LunaICloudSyncPayload
    public let localChanged: Bool
    public let remoteChanged: Bool
    public let changedSections: Set<String>
}

/// 无损冲突合并器（各偏好分区独立 LWW）
public enum LunaICloudSyncMerger {
    public static func merge(local rawLocal: LunaICloudSyncPayload, remote rawRemote: LunaICloudSyncPayload) -> LunaICloudMergeResult {
        let local = LunaICloudSyncSanitizer.sanitizePayload(rawLocal)
        let remote = LunaICloudSyncSanitizer.sanitizePayload(rawRemote)

        var merged = local
        var localChanged = false
        var remoteChanged = false
        var changedSections: Set<String> = []

        func resolveSection<T: Equatable>(
            name: String,
            localVal: T,
            localTS: TimeInterval,
            remoteVal: T,
            remoteTS: TimeInterval,
            applyToMerged: (T, TimeInterval) -> Void
        ) {
            if remoteTS > localTS {
                applyToMerged(remoteVal, remoteTS)
                if localVal != remoteVal {
                    localChanged = true
                    changedSections.insert(name)
                }
            } else if localTS > remoteTS {
                if localVal != remoteVal {
                    remoteChanged = true
                }
            } else if localVal != remoteVal && localTS > 0 {
                // 仅在双方均已有真实修改时间戳且相同时以本地为准并回推对齐；时间戳均为 0 时绝不拿默认值覆盖远端
                remoteChanged = true
            }
        }

        resolveSection(
            name: "avatarSkin",
            localVal: local.primaryBotAvatarSkin,
            localTS: local.primaryBotAvatarSkinUpdatedAt,
            remoteVal: remote.primaryBotAvatarSkin,
            remoteTS: remote.primaryBotAvatarSkinUpdatedAt
        ) { val, ts in
            merged.primaryBotAvatarSkin = val
            merged.primaryBotAvatarSkinUpdatedAt = ts
        }

        resolveSection(
            name: "botAvatarOverrides",
            localVal: local.botAvatarOverrides,
            localTS: local.botAvatarOverridesUpdatedAt,
            remoteVal: remote.botAvatarOverrides,
            remoteTS: remote.botAvatarOverridesUpdatedAt
        ) { val, ts in
            merged.botAvatarOverrides = val
            merged.botAvatarOverridesUpdatedAt = ts
        }

        struct OfficePair: Equatable { let names: [String: String]; let apps: [String: String] }
        resolveSection(
            name: "officeOverrides",
            localVal: OfficePair(names: local.officeNameOverrides, apps: local.officeAppearanceOverrides),
            localTS: local.officeOverridesUpdatedAt,
            remoteVal: OfficePair(names: remote.officeNameOverrides, apps: remote.officeAppearanceOverrides),
            remoteTS: remote.officeOverridesUpdatedAt
        ) { val, ts in
            merged.officeNameOverrides = val.names
            merged.officeAppearanceOverrides = val.apps
            merged.officeOverridesUpdatedAt = ts
        }

        struct WorkspacePair: Equatable { let modes: [String: String]; let enabled: [String: Bool] }
        resolveSection(
            name: "chatWorkspace",
            localVal: WorkspacePair(modes: local.chatWorkspaceOverrides, enabled: local.chatWorkspaceEnabledOverrides),
            localTS: local.chatWorkspaceUpdatedAt,
            remoteVal: WorkspacePair(modes: remote.chatWorkspaceOverrides, enabled: remote.chatWorkspaceEnabledOverrides),
            remoteTS: remote.chatWorkspaceUpdatedAt
        ) { val, ts in
            merged.chatWorkspaceOverrides = val.modes
            merged.chatWorkspaceEnabledOverrides = val.enabled
            merged.chatWorkspaceUpdatedAt = ts
        }

        resolveSection(
            name: "contextAutoCompact",
            localVal: local.contextAutoCompactMode,
            localTS: local.contextAutoCompactUpdatedAt,
            remoteVal: remote.contextAutoCompactMode,
            remoteTS: remote.contextAutoCompactUpdatedAt
        ) { val, ts in
            merged.contextAutoCompactMode = val
            merged.contextAutoCompactUpdatedAt = ts
        }

        resolveSection(
            name: "hiddenBoardThreads",
            localVal: local.hiddenBoardThreadIds,
            localTS: local.hiddenBoardThreadIdsUpdatedAt,
            remoteVal: remote.hiddenBoardThreadIds,
            remoteTS: remote.hiddenBoardThreadIdsUpdatedAt
        ) { val, ts in
            merged.hiddenBoardThreadIds = val
            merged.hiddenBoardThreadIdsUpdatedAt = ts
        }

        merged.updatedAt = max(local.updatedAt, remote.updatedAt)
        merged = LunaICloudSyncSanitizer.sanitizePayload(merged)

        return LunaICloudMergeResult(
            merged: merged,
            localChanged: localChanged,
            remoteChanged: remoteChanged,
            changedSections: changedSections
        )
    }
}

/// KVStore 抽象协议，便于单测无依赖模拟 iCloud 同步与降级
public protocol LunaKeyValueStoreProtocol: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

public enum LunaICloudSyncAvailability: Equatable, Sendable {
    case disabled
    case unavailable
    case ready
}

/// 纯逻辑同步控制器（支持注入内存 KVStore、UserDefaults 与 iCloud 账号探测，便于全覆盖单测）
public final class LunaICloudSyncEngine {
    public static let kvPayloadKey = "luna.icloud.preferences.v1"
    public static let enabledDefaultsKey = "luna.icloud.syncEnabled.v1"
    public static let localSnapshotDefaultsKey = "luna.icloud.localSnapshot.v1"

    private let kvStore: LunaKeyValueStoreProtocol?
    private let localDefaults: UserDefaults
    private let accountAvailableProvider: () -> Bool

    public init(
        kvStore: LunaKeyValueStoreProtocol?,
        localDefaults: UserDefaults = .standard,
        accountAvailableProvider: @escaping () -> Bool
    ) {
        self.kvStore = kvStore
        self.localDefaults = localDefaults
        self.accountAvailableProvider = accountAvailableProvider
    }

    public var isEnabled: Bool {
        get {
            if localDefaults.object(forKey: Self.enabledDefaultsKey) == nil { return true }
            return localDefaults.bool(forKey: Self.enabledDefaultsKey)
        }
        set {
            localDefaults.set(newValue, forKey: Self.enabledDefaultsKey)
        }
    }

    public var availability: LunaICloudSyncAvailability {
        guard isEnabled else { return .disabled }
        guard kvStore != nil, accountAvailableProvider() else { return .unavailable }
        return .ready
    }

    public var hasSavedLocalSnapshot: Bool {
        localDefaults.data(forKey: Self.localSnapshotDefaultsKey) != nil
    }

    public func loadLocalSnapshot() -> LunaICloudSyncPayload {
        guard let data = localDefaults.data(forKey: Self.localSnapshotDefaultsKey),
              let decoded = try? JSONDecoder().decode(LunaICloudSyncPayload.self, from: data) else {
            return LunaICloudSyncPayload()
        }
        return LunaICloudSyncSanitizer.sanitizePayload(decoded)
    }

    public func saveLocalSnapshot(_ payload: LunaICloudSyncPayload) {
        if let data = LunaICloudSyncSanitizer.encodeBounded(payload) {
            localDefaults.set(data, forKey: Self.localSnapshotDefaultsKey)
        }
    }

    /// 根据本地各 Store 当前值与已有快照构造待合并载荷：
    /// - 新设备本地快照为空（!hasSavedLocalSnapshot）且非显式改动（changedSection == nil）时，
    ///   出厂默认值一律保留时间戳 0，确保首次拉取合并时优先采用远端老设备的真实设置，绝不覆盖老设备。
    /// - 仅当明确触发了 changedSection，或在已有本地快照基线之后检测到值变化时，才更新为当前时间戳 now。
    public func captureLocalPayload(
        from current: LunaICloudLocalPreferencesSnapshot,
        changedSection: String?,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> LunaICloudSyncPayload {
        let hadSnapshot = hasSavedLocalSnapshot
        var base = loadLocalSnapshot()
        base.deviceTag = current.deviceTag
        if changedSection != nil { base.updatedAt = now }

        // 1. 主助手皮肤
        if changedSection == "avatarSkin" {
            base.primaryBotAvatarSkin = current.primaryBotAvatarSkin
            base.primaryBotAvatarSkinUpdatedAt = now
        } else if !hadSnapshot {
            base.primaryBotAvatarSkin = current.primaryBotAvatarSkin
            base.primaryBotAvatarSkinUpdatedAt = 0
        } else if base.primaryBotAvatarSkin != current.primaryBotAvatarSkin {
            base.primaryBotAvatarSkin = current.primaryBotAvatarSkin
            base.primaryBotAvatarSkinUpdatedAt = now
            base.updatedAt = max(base.updatedAt, now)
        }

        // 2. 各助手自定义头像
        if changedSection == "botAvatarOverrides" {
            base.botAvatarOverrides = current.botAvatarOverrides
            base.botAvatarOverridesUpdatedAt = now
        } else if !hadSnapshot {
            base.botAvatarOverrides = current.botAvatarOverrides
            base.botAvatarOverridesUpdatedAt = 0
        } else if base.botAvatarOverrides != current.botAvatarOverrides {
            base.botAvatarOverrides = current.botAvatarOverrides
            base.botAvatarOverridesUpdatedAt = now
            base.updatedAt = max(base.updatedAt, now)
        }

        // 3. 办公室名称与外观覆盖（仅当提供快照时更新）
        if let names = current.officeNameOverrides, let apps = current.officeAppearanceOverrides {
            if changedSection == "officeOverrides" {
                base.officeNameOverrides = names
                base.officeAppearanceOverrides = apps
                base.officeOverridesUpdatedAt = now
            } else if !hadSnapshot {
                base.officeNameOverrides = names
                base.officeAppearanceOverrides = apps
                base.officeOverridesUpdatedAt = 0
            } else if base.officeNameOverrides != names || base.officeAppearanceOverrides != apps {
                base.officeNameOverrides = names
                base.officeAppearanceOverrides = apps
                base.officeOverridesUpdatedAt = now
                base.updatedAt = max(base.updatedAt, now)
            }
        }

        // 4. 聊天工作台模式偏好
        if changedSection == "chatWorkspace" {
            base.chatWorkspaceOverrides = current.chatWorkspaceOverrides
            base.chatWorkspaceEnabledOverrides = current.chatWorkspaceEnabledOverrides
            base.chatWorkspaceUpdatedAt = now
        } else if !hadSnapshot {
            base.chatWorkspaceOverrides = current.chatWorkspaceOverrides
            base.chatWorkspaceEnabledOverrides = current.chatWorkspaceEnabledOverrides
            base.chatWorkspaceUpdatedAt = 0
        } else if base.chatWorkspaceOverrides != current.chatWorkspaceOverrides
            || base.chatWorkspaceEnabledOverrides != current.chatWorkspaceEnabledOverrides {
            base.chatWorkspaceOverrides = current.chatWorkspaceOverrides
            base.chatWorkspaceEnabledOverrides = current.chatWorkspaceEnabledOverrides
            base.chatWorkspaceUpdatedAt = now
            base.updatedAt = max(base.updatedAt, now)
        }

        // 5. 长对话自动精简模式
        if changedSection == "contextAutoCompact" {
            base.contextAutoCompactMode = current.contextAutoCompactMode
            base.contextAutoCompactUpdatedAt = now
        } else if !hadSnapshot {
            base.contextAutoCompactMode = current.contextAutoCompactMode
            base.contextAutoCompactUpdatedAt = 0
        } else if base.contextAutoCompactMode != current.contextAutoCompactMode {
            base.contextAutoCompactMode = current.contextAutoCompactMode
            base.contextAutoCompactUpdatedAt = now
            base.updatedAt = max(base.updatedAt, now)
        }

        // 6. 看板隐藏偏好
        let sortedHiddenIds = Array(Set(current.hiddenBoardThreadIds)).sorted()
        if changedSection == "hiddenBoardThreads" {
            base.hiddenBoardThreadIds = sortedHiddenIds
            base.hiddenBoardThreadIdsUpdatedAt = now
        } else if !hadSnapshot {
            base.hiddenBoardThreadIds = sortedHiddenIds
            base.hiddenBoardThreadIdsUpdatedAt = 0
        } else if base.hiddenBoardThreadIds != sortedHiddenIds {
            base.hiddenBoardThreadIds = sortedHiddenIds
            base.hiddenBoardThreadIdsUpdatedAt = now
            base.updatedAt = max(base.updatedAt, now)
        }

        return LunaICloudSyncSanitizer.sanitizePayload(base)
    }

    public func loadRemotePayload() -> LunaICloudSyncPayload? {
        guard availability == .ready, let kvStore else { return nil }
        guard let data = kvStore.data(forKey: Self.kvPayloadKey),
              let decoded = try? JSONDecoder().decode(LunaICloudSyncPayload.self, from: data) else {
            return nil
        }
        return LunaICloudSyncSanitizer.sanitizePayload(decoded)
    }

    @discardableResult
    public func pushLocalSnapshot(_ payload: LunaICloudSyncPayload) -> Bool {
        let sanitized = LunaICloudSyncSanitizer.sanitizePayload(payload)
        saveLocalSnapshot(sanitized)
        guard availability == .ready, let kvStore else { return false }
        guard let data = LunaICloudSyncSanitizer.encodeBounded(sanitized) else { return false }
        kvStore.set(data, forKey: Self.kvPayloadKey)
        return kvStore.synchronize()
    }

    /// 双向拉取合并：若关闭同步或未登录 iCloud，静默返回本地快照，不写 KVStore、不报错
    public func pullAndMerge(currentLocal: LunaICloudSyncPayload) -> (result: LunaICloudMergeResult, didSyncCloud: Bool) {
        let sanitizedLocal = LunaICloudSyncSanitizer.sanitizePayload(currentLocal)
        guard availability == .ready, let kvStore else {
            saveLocalSnapshot(sanitizedLocal)
            let noop = LunaICloudMergeResult(merged: sanitizedLocal, localChanged: false, remoteChanged: false, changedSections: [])
            return (noop, false)
        }
        _ = kvStore.synchronize()
        guard let remote = loadRemotePayload() else {
            saveLocalSnapshot(sanitizedLocal)
            if sanitizedLocal.hasMeaningfulContent {
                _ = pushLocalSnapshot(sanitizedLocal)
            }
            let noop = LunaICloudMergeResult(merged: sanitizedLocal, localChanged: false, remoteChanged: false, changedSections: [])
            return (noop, true)
        }
        let mergeResult = LunaICloudSyncMerger.merge(local: sanitizedLocal, remote: remote)
        saveLocalSnapshot(mergeResult.merged)
        if mergeResult.remoteChanged {
            _ = pushLocalSnapshot(mergeResult.merged)
        }
        return (mergeResult, true)
    }
}

