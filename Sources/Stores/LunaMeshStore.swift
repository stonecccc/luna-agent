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
    public var isAuthError: Bool = false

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
    let discoveredNodeName: String?
    let discoveredPlatform: String?
    let discoveredServerId: String?
    let discoveredPeerNodes: [LunaMeshNodeProfile]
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
    public internal(set) var activeNodeId: String = ""
    public private(set) var isRefreshingAll: Bool = false
    public private(set) var lastRefreshAt: Date?

    @ObservationIgnored var clientsByNodeId: [String: LunaGatewayClient] = [:]
    @ObservationIgnored private var switchEpoch: UInt64 = 0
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

    /// 确保既有单机配置在 Mesh 中有主节点档案，自动清理历史重复/脏节点并迁移节点级 Keychain 凭证。
    public func ensurePrimaryNodeSeeded() {
        let cfgStore = AppConfigStore.shared
        let beforeCount = cfgStore.config.mesh.nodes.count
        let dedup = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            cfgStore.config.mesh.nodes,
            activeNodeId: cfgStore.config.mesh.activeNodeId
        )
        if !dedup.mergedNodeIdMap.isEmpty || dedup.nodes.count != beforeCount {
            applyDeduplicationCleanup(dedup)
        }
        cfgStore.config.normalize()
        if let primary = cfgStore.config.mesh.primaryNode,
           LunaKeychain.loadNodeToken(nodeId: primary.nodeId, fallbackToLegacy: false) == nil,
           let legacyToken = LunaKeychain.loadMausBotToken(), !legacyToken.isEmpty
        {
            LunaKeychain.saveNodeToken(legacyToken, nodeId: primary.nodeId)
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
            markNodeRefreshing(node)
        }

        await withTaskGroup(of: LunaMeshProbeResult.self) { group in
            for node in currentNodes {
                let token = resolveToken(for: node)
                let client = gatewayClient(for: node)
                let previous = nodeStates[node.nodeId]
                let previousBots = (previous?.isAuthError == true) ? [] : (previous?.bots ?? [])
                group.addTask {
                    await Self.probeAndFetchNode(node: node, token: token, client: client, previousBots: previousBots)
                }
            }
            var meshConfigChanged = false
            for await result in group {
                if applyProbeResult(result) { meshConfigChanged = true }
            }
            if meshConfigChanged {
                _ = AppConfigStore.shared.save(message: "已自动刷新节点三套链路")
                pushNodesToICloud()
            }
        }

        if activeNodeId.isEmpty,
           let firstOnline = currentNodes.first(where: { nodeStates[$0.nodeId]?.isOnline == true })
        {
            activeNodeId = firstOnline.nodeId
        }
    }

    /// 单节点轻量重连探测（离线节点一键重连时只探测该节点，不阻塞其他在线节点）。
    public func refreshSingleNode(nodeId: String) async {
        ensurePrimaryNodeSeeded()
        guard let node = nodes.first(where: { $0.nodeId == nodeId }) else { return }
        var st = state(for: node.nodeId)
        st.displayName = node.displayName
        st.platform = node.platform
        st.isPrimary = node.isPrimary
        st.isRefreshing = true
        nodeStates[node.nodeId] = st

        let token = resolveToken(for: node)
        let client = gatewayClient(for: node)
        let previousBots = st.isAuthError ? [] : st.bots
        let result = await Self.probeAndFetchNode(
            node: node,
            token: token,
            client: client,
            previousBots: previousBots
        )
        if applyProbeResult(result) {
            _ = AppConfigStore.shared.save(message: "已更新节点链路与名称")
            pushNodesToICloud()
        }
    }

    /// 聚合全部已接入节点与当前活跃会话的可控机器人团队快照。
    public func botTeamSnapshot(
        searchQuery: String = "",
        selectedNodeIdFilter: String? = nil
    ) -> LunaMeshBotTeamSnapshot {
        let maus = LunaMausBotStore.shared
        let resolvedActiveId = activeNode?.nodeId ?? activeNodeId
        let fallbackHost = AppConfigStore.shared.config.profileName
        return LunaMeshBotTeamAggregator.buildSnapshot(
            nodes: nodes,
            nodeStates: nodeStates,
            activeNodeId: resolvedActiveId,
            liveActiveBots: maus.visibleBots,
            liveActiveConnected: maus.isConnected,
            liveActiveAuthExpired: maus.isAuthExpiredError,
            fallbackHostName: fallbackHost,
            searchQuery: searchQuery,
            selectedNodeIdFilter: selectedNodeIdFilter
        )
    }

    /// 切换当前活跃对话节点（完全直连目标节点的优选三套链路 + 该节点专属 Token，不经由主控主机）。
    public func switchActiveNode(to nodeId: String, selectBotId: String? = nil) async {
        _ = await switchActiveNodeAndWait(to: nodeId, selectBotId: selectBotId)
    }

    /// 切换当前活跃节点并等待机器人列表就绪，返回目标机器人供点击即对话直接进入。
    @discardableResult
    public func switchActiveNodeAndWait(
        to nodeId: String,
        selectBotId: String? = nil
    ) async -> (ok: Bool, message: String, selectedBot: LunaMausBot?) {
        let maus = LunaMausBotStore.shared
        if nodeId == "local-active" {
            let hit = selectBotId.flatMap { bid in maus.visibleBots.first(where: { $0.id == bid }) }
                ?? maus.primaryBot
            return (hit != nil, hit == nil ? "当前设备暂无可用助手" : "", hit)
        }
        guard let target = nodes.first(where: { $0.nodeId == nodeId }) else {
            return (false, "未找到这台设备的配置，请刷新后重试。", nil)
        }

        let token = resolveToken(for: target)
        guard !token.isEmpty else {
            return (false, "这台设备还没同步到访问凭证，请到「设备与节点」重新配对。", nil)
        }
        switchEpoch &+= 1
        let myEpoch = switchEpoch

        let preferredURL = await resolveBestURL(for: target)
        guard switchEpoch == myEpoch else {
            return (false, "已切换至其他设备", nil)
        }
        guard !preferredURL.isEmpty else {
            return (false, "这台设备暂时没有可用连接地址，请检查网络后重试。", nil)
        }

        // 先探测校验目标节点可达且未 401/403，再切换活跃连接，避免目标离线时误毁现网会话
        let previous = nodeStates[target.nodeId]
        let previousBots = (previous?.isAuthError == true) ? [] : (previous?.bots ?? [])
        let probeResult = await Self.probeAndFetchNode(
            node: target, token: token, client: gatewayClient(for: target), previousBots: previousBots
        )
        guard switchEpoch == myEpoch else {
            return (false, "已切换至其他设备", nil)
        }
        if applyProbeResult(probeResult) {
            _ = AppConfigStore.shared.save(message: "已更新节点链路")
            pushNodesToICloud()
        }
        if probeResult.state.isAuthError {
            return (false, "这台设备的登录凭证已失效，已保留当前连接，请重新配对后再切换。", nil)
        }
        guard probeResult.state.isOnline else {
            return (false, "暂时连不上「\(target.displayName)」，已保留当前连接，请检查设备是否在线后重试。", nil)
        }

        let targetURL = probeResult.state.activeEndpointURL ?? preferredURL
        activeNodeId = target.nodeId
        AppConfigStore.shared.config.mesh.activeNodeId = target.nodeId

        let connected = await maus.applyMeshNodeConnectionAndWait(
            nodeId: target.nodeId, baseURL: targetURL, token: token, selectBotId: selectBotId
        )
        guard switchEpoch == myEpoch else {
            return (false, "已切换至其他设备", nil)
        }

        let matched = selectBotId.flatMap { bid in
            maus.visibleBots.first(where: { $0.id == bid })
                ?? probeResult.state.bots.first(where: { $0.id == bid })
        } ?? maus.primaryBot ?? probeResult.state.bots.first

        if connected || probeResult.state.isOnline {
            return (true, "已切换到「\(target.displayName)」", matched)
        }
        return (false, "暂时连不上「\(target.displayName)」，请检查这台设备是否在线后重试。", nil)
    }

    private func markNodeRefreshing(_ node: LunaMeshNodeProfile) {
        var st = state(for: node.nodeId)
        st.displayName = node.displayName
        st.platform = node.platform
        st.isPrimary = node.isPrimary
        st.isRefreshing = true
        nodeStates[node.nodeId] = st
    }

    private func applyProbeResult(_ result: LunaMeshProbeResult) -> Bool {
        nodeStates[result.nodeId] = result.state
        return updateNodeEndpointsInConfig(
            nodeId: result.nodeId,
            endpoints: result.discoveredEndpoints ?? [],
            certFingerprint: result.discoveredFingerprint,
            discoveredNodeName: result.discoveredNodeName,
            discoveredPlatform: result.discoveredPlatform,
            discoveredServerId: result.discoveredServerId,
            discoveredPeerNodes: result.discoveredPeerNodes
        )
    }

    /// 解析通用跨平台配对链接（`luna://pair?v=2&payload=...`，Linux / Windows / Mac 节点通用）并一键接入四路链路与 iCloud 同步。
    public func importPairLink(_ rawInput: String) async -> (ok: Bool, message: String, node: LunaMeshNodeProfile?) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              let b64url = comps.queryItems?.first(where: { $0.name == "payload" })?.value,
              !b64url.isEmpty
        else {
            return (false, "未识别到有效的 luna://pair 配对链接，请确认完整复制。", nil)
        }
        var b64 = b64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let jsonData = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let token = (obj["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty
        else {
            return (false, "配对链接解析失败或缺少口令，请重新生成配对链接。", nil)
        }

        let serverId = (obj["serverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nodeName = (obj["nodeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let certFP = (obj["certFingerprint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let relayNodePath = (obj["relayNodePath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoints = Self.parseEndpoints(from: obj, fallbackFingerprint: certFP)
        guard !endpoints.isEmpty || (relayNodePath?.isEmpty == false) else {
            return (false, "配对链接中未包含任何可用节点地址。", nil)
        }

        let finalNodeId = !serverId.isEmpty ? serverId : "luna-node-\(abs(trimmed.hashValue))"
        let finalName = nodeName.isEmpty ? "远程服务器" : nodeName
        let profile = LunaMeshNodeProfile(
            nodeId: finalNodeId, displayName: finalName, platform: "linux", isLocalHost: false,
            isPrimary: AppConfigStore.shared.config.mesh.nodes.isEmpty, serverEnvironmentId: finalNodeId,
            certFingerprint: certFP, endpoints: endpoints, relayNodePath: relayNodePath,
            lastSeenAt: Date(), isEnabled: true
        )
        LunaKeychain.saveNodeToken(token, nodeId: profile.nodeId)
        if !certFP.isEmpty { LunaKeychain.saveNodeCertFingerprint(certFP, nodeId: profile.nodeId) }
        AppConfigStore.shared.config.mesh.upsertNode(profile)
        _ = AppConfigStore.shared.save(message: "已通过配对链接接入节点：\(finalName)")
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()
        pushNodesToICloud()

        await gatewayClient(for: profile).updateEndpoints(profile.toDirectEndpointDefaults())
        await refreshAllNodes()

        let statusHint = (nodeStates[profile.nodeId]?.isOnline == true) ? "直连验证通过" : "已保存档案，等待网络可达"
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
