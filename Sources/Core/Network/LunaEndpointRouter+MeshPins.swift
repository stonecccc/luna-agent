import Foundation
import LunaConnectKit

extension LunaEndpointRouter {
    private static let sharedRelayTunnelClient = LunaMeshRelayTunnelClient()
    private static var inFlightRelayTunnelTask: Task<LunaPairEndpointSpec?, Never>? = nil
    private static var inFlightRelayTunnelGeneration: UInt64 = 0

    /// 将 `localhost` / `[::1]` 归一化为 `127.0.0.1`，避免同机不同回环写法导致隧道反复断连重建。
    private static func normalizedLoopbackTarget(_ rawURL: String) -> String {
        let trimmed = APIClient.trimBaseURL(rawURL)
        guard var comps = URLComponents(string: trimmed),
              let host = comps.host?.lowercased(),
              host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" else {
            return trimmed
        }
        comps.host = "127.0.0.1"
        return APIClient.trimBaseURL(comps.string ?? trimmed)
    }

    /// 收集全部已启用 Mesh 多节点的直连自签证书指纹（仅局域网与 IPv6 字面量直连，relay 域名绝不入表）。
    static func meshDirectPinSpecs(from config: LunaAgentConfigFile) -> [LunaPairEndpointSpec] {
        var specs: [LunaPairEndpointSpec] = []
        for node in config.mesh.enabledNodes {
            let defaults = node.toDirectEndpointDefaults()
            for ep in defaults.endpoints where ep.tier == .lan || ep.tier == .ipv6Literal {
                specs.append(ep.toPairEndpointSpec())
            }
        }
        return specs
    }

    /// Mac 端开箱出码或本地运行时，自动出站连上默认公网中转（`https://relay.llmrelay.ai`，私有化部署支持自定义覆盖），
    /// 返回可供手机在任意网络环境（5G / 异地 Wi-Fi / 仅听 127.0.0.1）直连的公网中转入口 `https://<relay>/n/<nodeId>`。
    func ensurePublicRelayTunnelEndpointIfNeeded(
        localBaseURL: String,
        existingAuthoritative: [LunaEndpointCandidate],
        timeoutSeconds: TimeInterval = 4.5
    ) async -> LunaPairEndpointSpec? {
        #if os(macOS)
        let cleanLocal = Self.normalizedLoopbackTarget(localBaseURL)
        guard !cleanLocal.isEmpty, LunaAPIConfig.isLoopbackURL(cleanLocal) else { return nil }

        let api = AppConfigStore.shared.config.api
        let relayCandidates = LunaMeshRelayConfig.resolveRelayBaseURLCandidates(
            deploymentModeRaw: api.deploymentMode.rawValue,
            customRelayBaseURL: api.relayBaseURL
        )
        guard !relayCandidates.isEmpty else {
            await Self.sharedRelayTunnelClient.stop()
            return nil
        }

        let existingNodeId = LunaKeychain.loadExistingMeshRelayNodeId()
        let expectedOwnURLs: Set<String> = Set(
            relayCandidates.compactMap { base in
                existingNodeId.flatMap {
                    LunaMeshRelayConfig.publicNodeBaseURL(relayBaseURL: base, nodeId: $0)?.lowercased()
                }
            }
        )
        // 同时检查显式端点列表与当前已配置的远程主地址，避免污染已配远程 HTTPS 主机的用户
        let configuredPrimaryURLs = [api.mausBotURL, LunaMausBotStore.shared.baseURL]
            .map { APIClient.trimBaseURL($0) }
            .filter { !$0.isEmpty && !LunaAPIConfig.isLoopbackURL($0) }
        let hasExternalPrimaryURL = configuredPrimaryURLs.contains { url in
            let lower = url.lowercased()
            return lower.hasPrefix("https://") && !expectedOwnURLs.contains(lower)
        }
        let hasExternalPublicChannel = hasExternalPrimaryURL || existingAuthoritative.contains { ep in
            guard !ep.kind.isLocalNetwork, !ep.kind.isDirectChannel else { return false }
            let lower = APIClient.trimBaseURL(ep.url).lowercased()
            guard lower.hasPrefix("https://") else { return false }
            if expectedOwnURLs.contains(lower) { return false }
            return true
        }
        if hasExternalPublicChannel {
            return nil
        }

        // 单飞去重：避免冷启动时 startMonitoringIfNeeded 与 bootMacStandaloneEngineIfNeeded 并发互打
        if let running = Self.inFlightRelayTunnelTask {
            return await running.value
        }

        Self.inFlightRelayTunnelGeneration &+= 1
        let myGen = Self.inFlightRelayTunnelGeneration
        let task = Task<LunaPairEndpointSpec?, Never> { @MainActor in
            let identity = LunaKeychain.loadOrCreateMeshRelayIdentity()
            let perAttemptTimeout = relayCandidates.count > 1 ? min(timeoutSeconds, 3.0) : timeoutSeconds
            var connectedPublicURL: String? = nil
            for relayBase in relayCandidates {
                guard !Task.isCancelled else { return nil }
                if let publicURL = await Self.sharedRelayTunnelClient.ensureConnected(
                    targetBaseURL: cleanLocal,
                    relayBaseURL: relayBase,
                    nodeId: identity.nodeId,
                    tunnelSecret: identity.tunnelSecret,
                    timeoutSeconds: perAttemptTimeout
                ) {
                    connectedPublicURL = publicURL
                    break
                }
            }
            guard !Task.isCancelled else { return nil }
            guard let publicURL = connectedPublicURL else {
                await Self.sharedRelayTunnelClient.stop()
                return nil
            }

            let cleanPublic = APIClient.trimBaseURL(publicURL)
            let alreadySaved = AppConfigStore.shared.config.api.mausBotEndpoints.contains {
                APIClient.trimBaseURL($0.url).caseInsensitiveCompare(cleanPublic) == .orderedSame
            }
            if !alreadySaved {
                AppConfigStore.shared.updateAPI({ next in
                    next.mausBotEndpoints.append(
                        LunaEndpointCandidate(kind: .publicEndpoint, url: cleanPublic, priority: 40, certFingerprint: nil)
                    )
                }, message: "已接入公网中转跨网通道")
            }
            return LunaPairEndpointSpec(kind: .publicEndpoint, url: cleanPublic, priority: 40, certFingerprint: nil)
        }
        Self.inFlightRelayTunnelTask = task
        let result = await task.value
        if Self.inFlightRelayTunnelGeneration == myGen {
            Self.inFlightRelayTunnelTask = nil
        }
        return result
        #else
        return nil
        #endif
    }

    /// Mac 端重启后，若本机以回环运行且曾启用过公网中转出站隧道，后台静默拉起隧道，确保手机跨网不断连。
    func restoreMacRelayTunnelOnLaunchIfNeeded() {
        #if os(macOS)
        guard LunaKeychain.loadExistingMeshRelayNodeId() != nil else { return }
        let currentBase = Self.normalizedLoopbackTarget(
            LunaMausBotStore.shared.baseURL.isEmpty ? AppConfigStore.shared.mausBotURL : LunaMausBotStore.shared.baseURL
        )
        guard !currentBase.isEmpty, LunaAPIConfig.isLoopbackURL(currentBase) else { return }
        let existing = AppConfigStore.shared.config.api.mausBotEndpoints
        Task { @MainActor [weak self] in
            _ = await self?.ensurePublicRelayTunnelEndpointIfNeeded(
                localBaseURL: currentBase,
                existingAuthoritative: existing,
                timeoutSeconds: 6.0
            )
        }
        #endif
    }

    /// Mac 端内置或接管的本机引擎启动就绪后调用：
    /// 解决冷启动时 `startMonitoringIfNeeded` 早于 `bootMacStandaloneEngineIfNeeded` 的竞态，
    /// 并为新用户提前预热公网中转隧道；若当前用户已配置远程主机或私有化无自建中转则自动跳过。
    func ensureMacRelayTunnelAfterLocalEngineReady(localBaseURL: String) {
        #if os(macOS)
        let cleanLocal = Self.normalizedLoopbackTarget(localBaseURL)
        guard !cleanLocal.isEmpty, LunaAPIConfig.isLoopbackURL(cleanLocal) else { return }
        let activeBase = APIClient.trimBaseURL(
            LunaMausBotStore.shared.baseURL.isEmpty ? AppConfigStore.shared.mausBotURL : LunaMausBotStore.shared.baseURL
        )
        if !activeBase.isEmpty, !LunaAPIConfig.isLoopbackURL(activeBase) {
            return
        }
        let existing = AppConfigStore.shared.config.api.mausBotEndpoints
        Task { @MainActor [weak self] in
            _ = await self?.ensurePublicRelayTunnelEndpointIfNeeded(
                localBaseURL: cleanLocal,
                existingAuthoritative: existing,
                timeoutSeconds: 6.0
            )
        }
        #endif
    }

    /// 部署模式或中转地址变更时调用：立即停止旧隧道，避免切到私有化部署后继续保持官方中转连接。
    func reconcileMacRelayTunnelForConfigChange() {
        #if os(macOS)
        let api = AppConfigStore.shared.config.api
        let relayCandidates = LunaMeshRelayConfig.resolveRelayBaseURLCandidates(
            deploymentModeRaw: api.deploymentMode.rawValue,
            customRelayBaseURL: api.relayBaseURL
        )
        Task { @MainActor in
            Self.inFlightRelayTunnelTask?.cancel()
            Self.inFlightRelayTunnelTask = nil
            await Self.sharedRelayTunnelClient.stop()
            if relayCandidates.isEmpty {
                return
            }
            let currentBase = Self.normalizedLoopbackTarget(
                LunaMausBotStore.shared.baseURL.isEmpty ? api.mausBotURL : LunaMausBotStore.shared.baseURL
            )
            if !currentBase.isEmpty, LunaAPIConfig.isLoopbackURL(currentBase), LunaKeychain.loadExistingMeshRelayNodeId() != nil {
                _ = await self.ensurePublicRelayTunnelEndpointIfNeeded(
                    localBaseURL: currentBase,
                    existingAuthoritative: api.mausBotEndpoints,
                    timeoutSeconds: 6.0
                )
            }
        }
        #endif
    }
}
