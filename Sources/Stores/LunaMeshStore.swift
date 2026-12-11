import Foundation
import LunaConnectKit
import Observation
import OSLog

/// 单个 Mesh 节点在运行时的独立健康与机器人快照（节点之间完全隔离，任一节点离线不影响其他节点）。
public struct LunaMeshNodeRuntimeState: Equatable, Identifiable, Sendable {
    public var id: String { nodeId }
    public let nodeId: String
    public var displayName: String
    public var platform: String
    public var isPrimary: Bool
    public var isOnline: Bool
    public var isRefreshing: Bool
    public var activeEndpointURL: String?
    public var activeRouteKind: LunaEndpointKind
    public var latencyMs: Int?
    public var bots: [LunaMausBot]
    public var lastSyncedAt: Date?
    public var lastError: String?

    public var workingBotCount: Int {
        bots.filter(\.isWorking).count
    }

    public var routeBadgeText: String {
        if !isOnline { return "离线" }
        return activeRouteKind.channelBadgeText
    }

    public var routeSymbolName: String {
        if !isOnline { return "wifi.slash" }
        return activeRouteKind.channelSymbolName
    }
}

/// 跨设备同步的轻量节点目录封包（仅含非敏感端点与 SPKI 指纹，绝不包含任何 Token）。
struct LunaMeshICloudDirectoryPayload: Codable {
    var schemaVersion: Int = 1
    var updatedAt: TimeInterval = 0
    var nodes: [LunaMeshNodeProfile] = []
}

struct LunaMeshProbeResult: Sendable {
    let nodeId: String
    let state: LunaMeshNodeRuntimeState
    let discoveredEndpoints: [LunaMeshNodeEndpoint]?
    let discoveredFingerprint: String?
}

/// 多节点对等互联总管家（对齐 OpenMausBot `allPlaces` 多地共管 + Apple 原生 iCloud KVS/Keychain 同步 + 三套独立链路）。
/// - 每个节点独立持有自己的 `LunaGatewayClient`（三套 Happy Eyeballs 竞速与连接池完全隔离）
/// - 任一节点（含主控主机）下线，其他节点照常在线、直连聊天与刷新
/// - 节点目录经 Apple 原生 `NSUbiquitousKeyValueStore` 同步，Token 经 Apple 原生 iCloud Keychain 同步
@MainActor
@Observable
public final class LunaMeshStore {
    public static let shared = LunaMeshStore()

    static let iCloudMeshDirectoryKey = "luna.icloud.meshNodes.v1"

    public internal(set) var nodeStates: [String: LunaMeshNodeRuntimeState] = [:]
    public private(set) var activeNodeId: String = ""
    public private(set) var isRefreshingAll: Bool = false
    public private(set) var lastRefreshAt: Date? = nil

    @ObservationIgnored var clientsByNodeId: [String: LunaGatewayClient] = [:]
    @ObservationIgnored private var didStart = false
    @ObservationIgnored private var iCloudObserver: NSObjectProtocol? = nil

    private init() {}

    /// 全部已启用节点（主节点优先，其余按名称稳定排序）
    public var nodes: [LunaMeshNodeProfile] {
        AppConfigStore.shared.config.mesh.enabledNodes.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    /// 是否处于多节点模式（单机用户返回 false，UI 零感知）
    public var isMultiNode: Bool {
        nodes.count > 1
    }

    public var activeNode: LunaMeshNodeProfile? {
        if let hit = nodes.first(where: { $0.nodeId == activeNodeId }) {
            return hit
        }
        return AppConfigStore.shared.config.mesh.activeNode ?? nodes.first
    }

    public func state(for nodeId: String) -> LunaMeshNodeRuntimeState {
        if let existing = nodeStates[nodeId] {
            return existing
        }
        let profile = nodes.first(where: { $0.nodeId == nodeId })
        return LunaMeshNodeRuntimeState(
            nodeId: nodeId,
            displayName: profile?.displayName ?? "远程节点",
            platform: profile?.platform ?? "linux",
            isPrimary: profile?.isPrimary ?? false,
            isOnline: false,
            isRefreshing: false,
            activeEndpointURL: profile?.endpoints.first?.url ?? profile?.relayNodePath,
            activeRouteKind: .publicEndpoint,
            latencyMs: nil,
            bots: [],
            lastSyncedAt: nil,
            lastError: nil
        )
    }

    /// 冷启动初始化：确保本机主节点已迁移进 Mesh、拉取 iCloud 节点目录并启动并发刷新。
    public func startIfNeeded() {
        ensurePrimaryNodeSeeded()
        if activeNodeId.isEmpty {
            activeNodeId = AppConfigStore.shared.config.mesh.activeNodeId
                ?? AppConfigStore.shared.config.mesh.primaryNode?.nodeId
                ?? ""
        }
        guard !didStart else { return }
        didStart = true

        pullNodesFromICloud()
        iCloudObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pullNodesFromICloud()
                await self?.refreshAllNodes()
            }
        }
    }

    /// 确保既有单机配置在 Mesh 中有主节点档案，且其 Token 已同步写入节点级 Keychain（兼容老用户）。
    public func ensurePrimaryNodeSeeded() {
        let cfgStore = AppConfigStore.shared
        cfgStore.config.normalize()
        if let primary = cfgStore.config.mesh.primaryNode {
            if LunaKeychain.loadNodeToken(nodeId: primary.nodeId, fallbackToLegacy: false) == nil,
               let legacyToken = LunaKeychain.loadMausBotToken(), !legacyToken.isEmpty {
                LunaKeychain.saveNodeToken(legacyToken, nodeId: primary.nodeId)
            }
        }
    }

    /// 并发探测所有节点的三套链路并拉取各节点机器人列表（单节点超时/离线绝不阻塞其他节点）。
    public func refreshAllNodes() async {
        ensurePrimaryNodeSeeded()
        let currentNodes = nodes
        guard !currentNodes.isEmpty else { return }
        isRefreshingAll = true
        defer {
            isRefreshingAll = false
            lastRefreshAt = Date()
        }

        for node in currentNodes {
            var st = state(for: node.nodeId)
            st.displayName = node.displayName
            st.platform = node.platform
            st.isPrimary = node.isPrimary
            st.isRefreshing = true
            nodeStates[node.nodeId] = st
        }

        await withTaskGroup(of: LunaMeshProbeResult.self) { group in
            for node in currentNodes {
                let token = resolveToken(for: node)
                let client = gatewayClient(for: node)
                group.addTask {
                    await Self.probeAndFetchNode(node: node, token: token, client: client)
                }
            }
            var meshConfigChanged = false
            for await result in group {
                nodeStates[result.nodeId] = result.state
                if let endpoints = result.discoveredEndpoints, !endpoints.isEmpty {
                    if updateNodeEndpointsInConfig(
                        nodeId: result.nodeId,
                        endpoints: endpoints,
                        certFingerprint: result.discoveredFingerprint
                    ) {
                        meshConfigChanged = true
                    }
                }
            }
            if meshConfigChanged {
                _ = AppConfigStore.shared.save(message: "已自动刷新节点三套链路")
                pushNodesToICloud()
            }
        }

        if activeNodeId.isEmpty,
           let firstOnline = currentNodes.first(where: { nodeStates[$0.nodeId]?.isOnline == true }) {
            activeNodeId = firstOnline.nodeId
        }
    }

    /// 切换当前活跃对话节点（完全直连目标节点的优选三套链路 + 该节点专属 Token，不经由主控主机）。
    public func switchActiveNode(to nodeId: String, selectBotId: String? = nil) async {
        guard let target = nodes.first(where: { $0.nodeId == nodeId }) else { return }
        activeNodeId = target.nodeId
        AppConfigStore.shared.config.mesh.activeNodeId = target.nodeId

        let token = resolveToken(for: target)
        let preferredURL = await resolveBestURL(for: target)
        guard !preferredURL.isEmpty else { return }

        LunaMausBotStore.shared.applyMeshNodeConnection(
            nodeId: target.nodeId,
            baseURL: preferredURL,
            token: token,
            selectBotId: selectBotId
        )

        let client = gatewayClient(for: target)
        let probeResult = await Self.probeAndFetchNode(node: target, token: token, client: client)
        nodeStates[target.nodeId] = probeResult.state
        if let endpoints = probeResult.discoveredEndpoints, !endpoints.isEmpty,
           updateNodeEndpointsInConfig(
               nodeId: target.nodeId,
               endpoints: endpoints,
               certFingerprint: probeResult.discoveredFingerprint
           ) {
            _ = AppConfigStore.shared.save(message: "已更新节点链路")
            pushNodesToICloud()
        }
    }

    /// 解析通用跨平台配对链接（`luna://pair?v=2&payload=...`，Linux / Windows / Mac 节点通用）并一键接入四路链路与 iCloud 同步。
    public func importPairLink(_ rawInput: String) async -> (ok: Bool, message: String, node: LunaMeshNodeProfile?) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              let b64url = comps.queryItems?.first(where: { $0.name == "payload" })?.value,
              !b64url.isEmpty else {
            return (false, "未识别到有效的 luna://pair 配对链接，请确认完整复制。", nil)
        }
        var b64 = b64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let jsonData = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let token = (obj["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return (false, "配对链接解析失败或缺少口令，请重新生成配对链接。", nil)
        }

        let serverId = (obj["serverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nodeName = (obj["nodeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let certFP = (obj["certFingerprint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let relayNodePath = (obj["relayNodePath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoints = Self.parseEndpoints(from: obj, fallbackFingerprint: certFP)
        guard !endpoints.isEmpty || (relayNodePath?.isEmpty == false) else {
            return (false, "配对链接中未包含任何可用节点地址。", nil)
        }

        let finalNodeId = !serverId.isEmpty ? serverId : "luna-node-\(abs(trimmed.hashValue))"
        let finalName = nodeName.isEmpty ? "远程服务器" : nodeName
        let profile = LunaMeshNodeProfile(
            nodeId: finalNodeId,
            displayName: finalName,
            platform: "linux",
            isLocalHost: false,
            isPrimary: AppConfigStore.shared.config.mesh.nodes.isEmpty,
            serverEnvironmentId: finalNodeId,
            certFingerprint: certFP,
            endpoints: endpoints,
            relayNodePath: relayNodePath,
            lastSeenAt: Date(),
            isEnabled: true
        )

        LunaKeychain.saveNodeToken(token, nodeId: profile.nodeId)
        if !certFP.isEmpty { LunaKeychain.saveNodeCertFingerprint(certFP, nodeId: profile.nodeId) }
        AppConfigStore.shared.config.mesh.upsertNode(profile)
        _ = AppConfigStore.shared.save(message: "已通过配对链接接入节点：\(finalName)")
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()
        pushNodesToICloud()

        let client = gatewayClient(for: profile)
        await client.updateEndpoints(profile.toDirectEndpointDefaults())
        await refreshAllNodes()

        let online = nodeStates[profile.nodeId]?.isOnline == true
        let statusHint = online ? "直连验证通过" : "已保存档案，等待网络可达"
        return (true, "已接入「\(finalName)」（\(endpoints.count) 条链路，\(statusHint)）", profile)
    }

    /// 移除指定远程节点（吊销节点隔离 Keychain + 释放专属连接池 + 同步 iCloud）
    public func removeNode(nodeId: String) {
        guard let target = nodes.first(where: { $0.nodeId == nodeId }), !target.isPrimary else { return }
        LunaKeychain.revokeNodeCredentials(nodeId: nodeId)
        LunaNetworkTransport.shared.removeNodePool(nodeId: nodeId)
        clientsByNodeId.removeValue(forKey: nodeId)
        nodeStates.removeValue(forKey: nodeId)
        AppConfigStore.shared.config.mesh.removeNode(nodeId: nodeId)
        _ = AppConfigStore.shared.save(message: "已移除远程节点：\(target.displayName)")
        pushNodesToICloud()

        if activeNodeId == nodeId, let fallback = nodes.first {
            Task { await switchActiveNode(to: fallback.nodeId) }
        }
    }
}
