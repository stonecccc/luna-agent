import Foundation

// MARK: - Luna Mesh 多机对等互联数据模型（Phase 1 无痛预埋，单机 UI 零感知）

/// 单个节点的可序列化候选端点（与 App 侧 LunaEndpointCandidate 解耦，可独立在 SPM 单测）。
public struct LunaMeshNodeEndpoint: Codable, Hashable, Sendable {
    public var kindRaw: String
    public var url: String
    public var priority: Int
    public var certFingerprint: String?

    public init(kindRaw: String, url: String, priority: Int, certFingerprint: String? = nil) {
        self.kindRaw = kindRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.priority = priority
        let cleanedFP = certFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.certFingerprint = (cleanedFP?.isEmpty == false) ? cleanedFP : nil
    }

    enum CodingKeys: String, CodingKey { case kindRaw, kind, url, priority, certFingerprint }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = (try? c.decodeIfPresent(String.self, forKey: .kindRaw))
            ?? (try? c.decodeIfPresent(String.self, forKey: .kind))
            ?? "public"
        self.kindRaw = rawKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.url = (try? c.decodeIfPresent(String.self, forKey: .url))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.priority = (try? c.decodeIfPresent(Int.self, forKey: .priority)) ?? 50
        let fp = (try? c.decodeIfPresent(String.self, forKey: .certFingerprint))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.certFingerprint = (fp?.isEmpty == false) ? fp : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kindRaw, forKey: .kindRaw)
        try c.encode(url, forKey: .url)
        try c.encode(priority, forKey: .priority)
        if let certFingerprint, !certFingerprint.isEmpty {
            try c.encode(certFingerprint, forKey: .certFingerprint)
        }
    }
}

/// 网络中一台已入网的对等宿主节点（台式机 / 笔记本 / Linux 主机，人人平等无主从）。
public struct LunaMeshNodeProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: String { nodeId }

    public let nodeId: String
    public var displayName: String
    public var platform: String
    public var isLocalHost: Bool
    public var isPrimary: Bool
    public var serverEnvironmentId: String
    public var certFingerprint: String
    public var e2eePublicKeyBase64: String?
    public var ed25519PublicKeyBase64: String?
    public var endpoints: [LunaMeshNodeEndpoint]
    public var relayNodePath: String?
    public var lastSeenAt: Date?
    public var isEnabled: Bool

    public init(
        nodeId: String,
        displayName: String = "我的电脑",
        platform: String = "macos",
        isLocalHost: Bool = false,
        isPrimary: Bool = false,
        serverEnvironmentId: String = "",
        certFingerprint: String = "",
        e2eePublicKeyBase64: String? = nil,
        ed25519PublicKeyBase64: String? = nil,
        endpoints: [LunaMeshNodeEndpoint] = [],
        relayNodePath: String? = nil,
        lastSeenAt: Date? = nil,
        isEnabled: Bool = true
    ) {
        self.nodeId = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我的电脑" : displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.platform = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.isLocalHost = isLocalHost
        self.isPrimary = isPrimary
        self.serverEnvironmentId = serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.certFingerprint = certFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.e2eePublicKeyBase64 = Self.normalizedOptional(e2eePublicKeyBase64)
        self.ed25519PublicKeyBase64 = Self.normalizedOptional(ed25519PublicKeyBase64)
        self.endpoints = endpoints
        self.relayNodePath = Self.normalizedOptional(relayNodePath)
        self.lastSeenAt = lastSeenAt
        self.isEnabled = isEnabled
    }

    enum CodingKeys: String, CodingKey {
        case nodeId, displayName, platform, isLocalHost, isPrimary
        case serverEnvironmentId, certFingerprint, e2eePublicKeyBase64, ed25519PublicKeyBase64
        case endpoints, relayNodePath, lastSeenAt, isEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .nodeId))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.nodeId = rawId.isEmpty ? "legacy-primary" : rawId
        let rawName = (try? c.decodeIfPresent(String.self, forKey: .displayName))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.displayName = rawName.isEmpty ? "我的电脑" : rawName
        self.platform = (try? c.decodeIfPresent(String.self, forKey: .platform))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "macos"
        self.isLocalHost = (try? c.decodeIfPresent(Bool.self, forKey: .isLocalHost)) ?? false
        self.isPrimary = (try? c.decodeIfPresent(Bool.self, forKey: .isPrimary)) ?? false
        self.serverEnvironmentId = (try? c.decodeIfPresent(String.self, forKey: .serverEnvironmentId))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.certFingerprint = (try? c.decodeIfPresent(String.self, forKey: .certFingerprint))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        self.e2eePublicKeyBase64 = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .e2eePublicKeyBase64))
        self.ed25519PublicKeyBase64 = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .ed25519PublicKeyBase64))
        self.endpoints = (try? c.decodeIfPresent([LunaMeshNodeEndpoint].self, forKey: .endpoints)) ?? []
        self.relayNodePath = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .relayNodePath))
        self.lastSeenAt = try? c.decodeIfPresent(Date.self, forKey: .lastSeenAt)
        self.isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
    }

    /// 转换为 `LunaConnectKit` 三级竞速端点集合（严格对齐安全策略：仅局域网私有网段或 `.local` 允许 http/https，其余强制 https 且拒绝回环地址）。
    public func toDirectEndpointDefaults(passphrase: String? = nil) -> LunaDirectEndpointDefaults {
        var list: [LunaDirectRouteEndpoint] = []
        var seen: Set<String> = []
        let fallbackFP = certFingerprint.isEmpty ? nil : certFingerprint

        for cand in endpoints {
            guard Self.isAllowedEndpointURL(cand.url, kindRaw: cand.kindRaw),
                  let url = URL(string: cand.url) else { continue }
            guard seen.insert(url.absoluteString.lowercased()).inserted else { continue }

            let tier: LunaDirectRouteTier
            switch cand.kindRaw {
            case "lan", "bonjour", "lan_direct":
                tier = .lan
            case "tailnet", "tailscale":
                tier = .lan
            case "ipv6_direct", "ipv6_literal", "ipv6":
                tier = (url.host?.contains(":") == true) ? .ipv6Literal : .ipv6Domain
            default:
                tier = .relay
            }
            let fp = (tier == .lan || tier == .ipv6Literal) ? (cand.certFingerprint ?? fallbackFP) : nil
            list.append(LunaDirectRouteEndpoint(tier: tier, baseURL: url, certFingerprint: fp))
        }

        if let relayPath = relayNodePath,
           Self.isAllowedEndpointURL(relayPath, kindRaw: "public"),
           let relayURL = URL(string: relayPath),
           seen.insert(relayURL.absoluteString.lowercased()).inserted {
            list.append(LunaDirectRouteEndpoint(tier: .relay, baseURL: relayURL, certFingerprint: nil))
        }

        let expectedId = nodeId.hasPrefix("luna-") ? nodeId : (serverEnvironmentId.isEmpty ? nil : serverEnvironmentId)
        return LunaDirectEndpointDefaults(
            endpoints: list,
            expectedServerId: expectedId,
            defaultPassphrase: passphrase
        )
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        LunaSecureURLPolicy.isLoopbackHost(host)
    }

    public static func isTailscaleHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".ts.net") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4,
              let oct1 = Int(parts[0]), let oct2 = Int(parts[1]), let oct3 = Int(parts[2]), let oct4 = Int(parts[3]),
              (0...255).contains(oct1), (0...255).contains(oct2), (0...255).contains(oct3), (0...255).contains(oct4) else {
            return false
        }
        return oct1 == 100 && (64...127).contains(oct2)
    }

    public static func isLocalNetworkHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".local") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4,
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else {
            return false
        }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        return false
    }

    public static func isAllowedEndpointURL(_ raw: String, kindRaw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty else { return false }
        if isLoopbackHost(host) { return false }
        let normalizedKind = kindRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedKind == "lan" || normalizedKind == "bonjour" || normalizedKind == "lan_direct" {
            return (scheme == "http" || scheme == "https") && isLocalNetworkHost(host)
        }
        if normalizedKind == "tailnet" || normalizedKind == "tailscale" {
            return (scheme == "http" || scheme == "https") && isTailscaleHost(host)
        }
        return scheme == "https"
    }

    private static func normalizedOptional(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 多节点隔离凭证读取策略（默认禁止静默回退旧单机凭证，防止单节点吊销失效）。
public enum LunaMeshCredentialResolver {
    public static func accountName(nodeId: String, field: String) -> String {
        "mesh-node::\(nodeId.trimmingCharacters(in: .whitespacesAndNewlines))::\(field)"
    }

    public static func resolveNodeSecret(
        nodeId: String,
        field: String,
        fallbackToLegacy: Bool = false,
        loadIsolated: (String) -> String?,
        loadLegacy: () -> String?
    ) -> String? {
        let cleaned = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return fallbackToLegacy ? loadLegacy() : nil
        }
        if let isolated = loadIsolated(accountName(nodeId: cleaned, field: field)), !isolated.isEmpty {
            return isolated
        }
        return fallbackToLegacy ? loadLegacy() : nil
    }
}

/// 全局唯一机器人引用（消除多台 Mac 上同名/同 ID 机器人冲突）。
public struct LunaMeshBotRef: Codable, Hashable, Sendable {
    public let nodeId: String
    public let botId: String

    public init(nodeId: String, botId: String) {
        self.nodeId = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.botId = botId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var meshKey: String { "\(nodeId)::\(botId)" }

    public static func parse(meshKey: String) -> LunaMeshBotRef? {
        let parts = meshKey.components(separatedBy: "::")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return LunaMeshBotRef(nodeId: parts[0], botId: parts[1])
    }
}

/// 多节点 Mesh 配置容器（Schema v5 新增字段，v4 老配置自动无损迁移为单节点列表）。
public struct LunaMeshConfig: Codable, Hashable, Sendable {
    public var networkId: String
    public var activeNodeId: String?
    public var nodes: [LunaMeshNodeProfile]

    public static let empty = LunaMeshConfig(networkId: "", activeNodeId: nil, nodes: [])

    public init(networkId: String = "", activeNodeId: String? = nil, nodes: [LunaMeshNodeProfile] = []) {
        self.networkId = networkId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedActive = activeNodeId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.activeNodeId = (trimmedActive?.isEmpty == false) ? trimmedActive : nil
        self.nodes = nodes
    }

    enum CodingKeys: String, CodingKey { case networkId, activeNodeId, nodes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.networkId = (try? c.decodeIfPresent(String.self, forKey: .networkId))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawActive = (try? c.decodeIfPresent(String.self, forKey: .activeNodeId))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.activeNodeId = (rawActive?.isEmpty == false) ? rawActive : nil
        self.nodes = (try? c.decodeIfPresent([LunaMeshNodeProfile].self, forKey: .nodes)) ?? []
    }

    public var enabledNodes: [LunaMeshNodeProfile] {
        nodes.filter(\.isEnabled)
    }

    public var primaryNode: LunaMeshNodeProfile? {
        nodes.first(where: { $0.isPrimary && $0.isEnabled }) ?? nodes.first(where: \.isEnabled) ?? nodes.first
    }

    public var activeNode: LunaMeshNodeProfile? {
        if let activeNodeId, let found = nodes.first(where: { $0.nodeId == activeNodeId && $0.isEnabled }) {
            return found
        }
        return primaryNode
    }

    public var isMultiNode: Bool {
        enabledNodes.count > 1
    }

    public mutating func upsertNode(_ node: LunaMeshNodeProfile) {
        if let idx = nodes.firstIndex(where: { $0.nodeId == node.nodeId }) {
            nodes[idx] = node
        } else {
            nodes.append(node)
        }
        normalize()
    }

    public mutating func removeNode(nodeId: String) {
        nodes.removeAll { $0.nodeId == nodeId }
        if activeNodeId == nodeId {
            activeNodeId = primaryNode?.nodeId
        }
    }

    public mutating func normalize() {
        networkId = networkId.trimmingCharacters(in: .whitespacesAndNewlines)
        let dedup = LunaMeshNodeDeduplicator.deduplicateAndMerge(nodes, activeNodeId: activeNodeId)
        nodes = dedup.nodes
        if let remapped = dedup.remappedActiveNodeId {
            activeNodeId = remapped
        }
        if !nodes.isEmpty && !nodes.contains(where: \.isPrimary) {
            nodes[0].isPrimary = true
        }
        if let active = activeNodeId, !nodes.contains(where: { $0.nodeId == active }) {
            activeNodeId = primaryNode?.nodeId
        } else if activeNodeId == nil {
            activeNodeId = primaryNode?.nodeId
        }
    }

    /// Schema v4 → v5 老用户单机配置无损迁移构造器（零丢凭据、零丢端点、绝不破坏旧配置）。
    public static func migratedFromLegacySingleNode(
        baseURL: String,
        endpoints: [LunaMeshNodeEndpoint],
        directConnectServerId: String,
        serverEnvironmentId: String,
        certFingerprint: String,
        displayName: String = "我的电脑",
        isLocalHost: Bool = false
    ) -> LunaMeshConfig {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty || !endpoints.isEmpty else { return .empty }

        let resolvedNodeId: String = {
            let sid = directConnectServerId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sid.isEmpty { return sid }
            let envId = serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !envId.isEmpty { return envId }
            return "legacy-primary"
        }()

        var mergedEndpoints = endpoints
        if !trimmedBase.isEmpty && !mergedEndpoints.contains(where: { $0.url.caseInsensitiveCompare(trimmedBase) == .orderedSame }) {
            mergedEndpoints.append(
                LunaMeshNodeEndpoint(
                    kindRaw: "public",
                    url: trimmedBase,
                    priority: 50,
                    certFingerprint: nil
                )
            )
        }

        let primary = LunaMeshNodeProfile(
            nodeId: resolvedNodeId,
            displayName: displayName,
            platform: "macos",
            isLocalHost: isLocalHost,
            isPrimary: true,
            serverEnvironmentId: serverEnvironmentId,
            certFingerprint: certFingerprint,
            endpoints: mergedEndpoints.sorted { $0.priority < $1.priority },
            lastSeenAt: nil,
            isEnabled: true
        )
        return LunaMeshConfig(networkId: "", activeNodeId: primary.nodeId, nodes: [primary])
    }
}

/// 跨节点重载解析器：`reloadConfigFromPersistence()` 必须保留当前活跃 Mesh 节点的地址与节点级 Token，严禁回滚覆写回单机默认配置。
public enum LunaMeshPersistenceReloadResolver {
    public struct ResolvedTarget: Equatable, Sendable {
        public let baseURL: String
        public let token: String
        public let isMeshOverride: Bool

        public init(baseURL: String, token: String, isMeshOverride: Bool) {
            self.baseURL = baseURL
            self.token = token
            self.isMeshOverride = isMeshOverride
        }
    }

    public static func resolve(
        activeMeshNodeId: String?,
        activeMeshBaseURL: String?,
        enabledNodes: [LunaMeshNodeProfile],
        loadNodeToken: (_ nodeId: String, _ fallbackToLegacy: Bool) -> String?,
        legacyBaseURL: String,
        legacyToken: String
    ) -> ResolvedTarget {
        if let activeId = activeMeshNodeId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !activeId.isEmpty,
           let node = enabledNodes.first(where: { $0.nodeId == activeId })
        {
            let overrideURL = activeMeshBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let preferredNodeURL = node.endpoints.sorted { $0.priority < $1.priority }.first?.url
                ?? node.relayNodePath
                ?? ""
            let chosenURL = !overrideURL.isEmpty ? overrideURL : preferredNodeURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosenToken = loadNodeToken(node.nodeId, node.isPrimary)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ResolvedTarget(
                baseURL: chosenURL,
                token: chosenToken,
                isMeshOverride: true
            )
        }
        return ResolvedTarget(
            baseURL: legacyBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            token: legacyToken.trimmingCharacters(in: .whitespacesAndNewlines),
            isMeshOverride: false
        )
    }
}
