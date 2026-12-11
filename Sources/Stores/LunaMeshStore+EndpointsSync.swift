import Foundation
import LunaConnectKit

// MARK: - 远程节点接入、每节点独立 GatewayClient / 探测 / iCloud 同步

extension LunaMeshStore {
    /// 通用接入远程服务器节点：只需提供一个入口地址（如通用单域名中继 https://relay.example/n/<serverId> 或局域网地址）与连接口令，
    /// 自动调用 /api/capabilities 发现完整三套链路 + SPKI 指纹 + 节点名，并经 Apple 原生 iCloud 同步到所有苹果设备。
    public func addOrUpdateRemoteNode(
        endpointURL rawURL: String,
        token rawToken: String,
        displayName rawDisplayName: String = ""
    ) async -> (ok: Bool, message: String, node: LunaMeshNodeProfile?) {
        let cleanURL = APIClient.trimBaseURL(rawURL)
        let cleanToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty, let parsedURL = URL(string: cleanURL),
              let scheme = parsedURL.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else {
            return (false, "请输入有效的节点地址（如 https://relay.example/n/节点ID）", nil)
        }
        guard !cleanToken.isEmpty else {
            return (false, "请输入该节点的连接口令", nil)
        }

        let discovery = await discoverRemoteNodeMetadata(
            cleanURL: cleanURL,
            cleanToken: cleanToken,
            fallbackName: rawDisplayName
        )
        guard discovery.ok else {
            return (false, discovery.errorMessage ?? "暂时连不上该节点，请检查地址与网络后重试。", nil)
        }

        guard let botCount = await verifyRemoteNodeBotsCount(cleanURL: cleanURL, cleanToken: cleanToken) else {
            return (false, "连接鉴权失败，请确认口令是否正确。", nil)
        }

        var discoveredEndpoints = discovery.endpoints
        if !discoveredEndpoints.contains(where: { $0.url.caseInsensitiveCompare(cleanURL) == .orderedSame }) {
            let inferredKind = LunaPairPayloadParser.inferEndpointKind(from: cleanURL)
            discoveredEndpoints.append(
                LunaMeshNodeEndpoint(
                    kindRaw: inferredKind.rawValue, url: cleanURL, priority: inferredKind.defaultPriority,
                    certFingerprint: inferredKind.isDirectChannel
                        ? (discovery.certFingerprint.isEmpty ? nil : discovery.certFingerprint) : nil
                )
            )
        }

        let finalNodeId = !discovery.serverId.isEmpty
            ? discovery.serverId
            : "luna-node-\(abs(cleanURL.lowercased().hashValue))"
        let finalName = discovery.nodeName.isEmpty ? (parsedURL.host ?? "远程服务器") : discovery.nodeName
        let profile = LunaMeshNodeProfile(
            nodeId: finalNodeId, displayName: finalName, platform: "linux", isLocalHost: false,
            isPrimary: AppConfigStore.shared.config.mesh.nodes.isEmpty, serverEnvironmentId: finalNodeId,
            certFingerprint: discovery.certFingerprint, endpoints: discoveredEndpoints,
            relayNodePath: discovery.relayNodePath ?? (cleanURL.contains("/n/") ? cleanURL : nil),
            lastSeenAt: Date(), isEnabled: true
        )
        await persistAndSyncAddedNode(profile: profile, token: cleanToken, certFingerprint: discovery.certFingerprint)
        return (true, "已接入「\(finalName)」（发现 \(discoveredEndpoints.count) 条线路、\(botCount) 位机器人）", profile)
    }

    private func discoverRemoteNodeMetadata(
        cleanURL: String,
        cleanToken: String,
        fallbackName: String
    ) async -> (
        ok: Bool, serverId: String, nodeName: String, certFingerprint: String,
        relayNodePath: String?, endpoints: [LunaMeshNodeEndpoint], errorMessage: String?
    ) {
        var serverId = ""
        var nodeName = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
        var certFingerprint = ""
        var relayNodePath: String?
        var endpoints: [LunaMeshNodeEndpoint] = []
        do {
            let capRes = try await APIClient.shared.getDataWithCache(
                baseURL: cleanURL, token: cleanToken, path: "/api/capabilities",
                timeout: 12, coalesce: false, useETagCache: false
            )
            if let obj = try? JSONSerialization.jsonObject(with: capRes.data) as? [String: Any] {
                serverId = (obj["serverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if nodeName.isEmpty {
                    nodeName = (obj["nodeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }
                certFingerprint = (obj["certFingerprint"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                relayNodePath = (obj["relayNodePath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                endpoints = Self.parseEndpoints(from: obj, fallbackFingerprint: certFingerprint)
            }
            return (true, serverId, nodeName, certFingerprint, relayNodePath, endpoints, nil)
        } catch let APIClient.ClientError.httpStatus(code, _) {
            let mapped = LunaErrorCatalog.map(statusCode: code)
            return (false, "", "", "", nil, [], "\(mapped.title)：\(mapped.detail)")
        } catch {
            return (false, "", "", "", nil, [], "暂时连不上该节点，请检查地址与网络后重试。")
        }
    }

    private func verifyRemoteNodeBotsCount(cleanURL: String, cleanToken: String) async -> Int? {
        do {
            let botsRes = try await APIClient.shared.getDataWithCache(
                baseURL: cleanURL, token: cleanToken, path: "/api/bots?messages=0&compact=1",
                timeout: 12, coalesce: false, useETagCache: false
            )
            let env = try? APIClient.decoder.decode(MausBotsEnvelope.self, from: botsRes.data)
            return env?.bots?.count ?? 0
        } catch {
            return nil
        }
    }

    private func persistAndSyncAddedNode(profile: LunaMeshNodeProfile, token: String, certFingerprint: String) async {
        LunaKeychain.saveNodeToken(token, nodeId: profile.nodeId)
        if !certFingerprint.isEmpty {
            LunaKeychain.saveNodeCertFingerprint(certFingerprint, nodeId: profile.nodeId)
        }
        AppConfigStore.shared.config.mesh.upsertNode(profile)
        _ = AppConfigStore.shared.save(message: "已添加远程节点：\(profile.displayName)")
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()
        pushNodesToICloud()
        await gatewayClient(for: profile).updateEndpoints(profile.toDirectEndpointDefaults())
        await refreshAllNodes()
    }

    func resolveToken(for node: LunaMeshNodeProfile) -> String {
        LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: node.isPrimary) ?? ""
    }

    func gatewayClient(for node: LunaMeshNodeProfile) -> LunaGatewayClient {
        if let existing = clientsByNodeId[node.nodeId] {
            return existing
        }
        let client = LunaGatewayClient(
            defaults: node.toDirectEndpointDefaults(),
            nodeId: node.nodeId,
            startNetworkMonitor: true
        )
        clientsByNodeId[node.nodeId] = client
        return client
    }

    func resolveBestURL(for node: LunaMeshNodeProfile) async -> String {
        if let cached = nodeStates[node.nodeId], cached.isOnline, let url = cached.activeEndpointURL, !url.isEmpty {
            return url
        }
        let client = gatewayClient(for: node)
        await client.updateEndpoints(node.toDirectEndpointDefaults())
        if let best = try? await client.resolveBestEndpoint(forceRefresh: true) {
            return APIClient.trimBaseURL(best.baseURL.absoluteString)
        }
        if let relay = node.relayNodePath, !relay.isEmpty {
            return APIClient.trimBaseURL(relay)
        }
        return APIClient.trimBaseURL(node.endpoints.first?.url ?? "")
    }

    static func makeOfflineProbeResult(
        node: LunaMeshNodeProfile,
        bestURL: String?,
        routeKind: LunaEndpointKind,
        error: String,
        preservedBots: [LunaMausBot] = [],
        isAuthError: Bool = false
    ) -> LunaMeshProbeResult {
        LunaMeshProbeResult(
            nodeId: node.nodeId,
            state: LunaMeshNodeRuntimeState(
                nodeId: node.nodeId,
                displayName: node.displayName,
                platform: node.platform,
                isPrimary: node.isPrimary,
                isOnline: false,
                isRefreshing: false,
                activeEndpointURL: bestURL,
                activeRouteKind: routeKind,
                latencyMs: nil,
                bots: isAuthError ? [] : preservedBots,
                lastSyncedAt: Date(),
                lastError: error,
                isAuthError: isAuthError
            ),
            discoveredEndpoints: nil,
            discoveredFingerprint: nil,
            discoveredNodeName: nil,
            discoveredPlatform: nil,
            discoveredServerId: nil,
            discoveredPeerNodes: []
        )
    }

    static func probeAndFetchNode(
        node: LunaMeshNodeProfile,
        token: String,
        client: LunaGatewayClient,
        previousBots: [LunaMausBot] = []
    ) async -> LunaMeshProbeResult {
        await client.updateEndpoints(node.toDirectEndpointDefaults())
        let start = Date()
        let selected = try? await client.resolveBestEndpoint(forceRefresh: false)
        let bestURL = selected.map { APIClient.trimBaseURL($0.baseURL.absoluteString) }
            ?? APIClient.trimBaseURL(node.relayNodePath ?? node.endpoints.first?.url ?? "")
        guard !bestURL.isEmpty else {
            return makeOfflineProbeResult(
                node: node,
                bestURL: nil,
                routeKind: .publicEndpoint,
                error: "未配置可用地址",
                preservedBots: previousBots
            )
        }

        let routeKind = resolveEndpointKind(selected: selected, bestURL: bestURL)
        do {
            let res = try await APIClient.shared.getDataWithCache(
                baseURL: bestURL, token: token, path: "/api/bots?messages=0&compact=1",
                timeout: 10, coalesce: false, useETagCache: false
            )
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            let bots = (try? APIClient.decoder.decode(MausBotsEnvelope.self, from: res.data))?.bots ?? []
            let caps = await fetchCapabilitiesDelta(baseURL: bestURL, token: token, fallbackFP: node.certFingerprint)
            let effectiveName = LunaMeshNodeIdentityPolicy.reconciledDisplayNameFromCapabilities(
                currentDisplayName: node.displayName,
                capabilitiesNodeName: caps.nodeName
            ) ?? node.displayName
            let effectivePlatform = caps.platform ?? node.platform
            return LunaMeshProbeResult(
                nodeId: node.nodeId,
                state: LunaMeshNodeRuntimeState(
                    nodeId: node.nodeId, displayName: effectiveName, platform: effectivePlatform,
                    isPrimary: node.isPrimary, isOnline: true, isRefreshing: false,
                    activeEndpointURL: bestURL, activeRouteKind: routeKind, latencyMs: latencyMs,
                    bots: bots, lastSyncedAt: Date(), lastError: nil, isAuthError: false
                ),
                discoveredEndpoints: caps.endpoints,
                discoveredFingerprint: caps.fingerprint,
                discoveredNodeName: caps.nodeName,
                discoveredPlatform: caps.platform,
                discoveredServerId: caps.serverId,
                discoveredPeerNodes: caps.peerNodes
            )
        } catch let APIClient.ClientError.httpStatus(code, _) where code == 401 || code == 403 {
            return makeOfflineProbeResult(
                node: node, bestURL: bestURL, routeKind: routeKind,
                error: "登录凭证已失效，请重新配对这台设备", preservedBots: [], isAuthError: true
            )
        } catch {
            return makeOfflineProbeResult(
                node: node, bestURL: bestURL, routeKind: routeKind,
                error: "节点暂时离线", preservedBots: previousBots
            )
        }
    }

    private static func resolveEndpointKind(
        selected: LunaDirectRouteEndpoint?,
        bestURL: String
    ) -> LunaEndpointKind {
        guard let tier = selected?.tier else {
            let inferred = LunaPairPayloadParser.inferEndpointKind(from: bestURL)
            return LunaEndpointKind.parseRawKind(inferred.rawValue) ?? .publicEndpoint
        }
        switch tier {
        case .lan: return .lan
        case .ipv6Literal, .ipv6Domain: return .ipv6Direct
        case .relay: return .publicEndpoint
        }
    }

    private static func fetchCapabilitiesDelta(
        baseURL: String,
        token: String,
        fallbackFP: String
    ) async -> (
        endpoints: [LunaMeshNodeEndpoint]?,
        fingerprint: String?,
        nodeName: String?,
        platform: String?,
        serverId: String?,
        peerNodes: [LunaMeshNodeProfile]
    ) {
        guard let capRes = try? await APIClient.shared.getDataWithCache(
            baseURL: baseURL, token: token, path: "/api/capabilities",
            timeout: 6, coalesce: false, useETagCache: false
        ), let obj = try? JSONSerialization.jsonObject(with: capRes.data) as? [String: Any] else {
            return (nil, nil, nil, nil, nil, [])
        }
        let fp = (obj["certFingerprint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let latestFP = (fp?.isEmpty == false) ? fp : nil
        let parsed = parseEndpoints(from: obj, fallbackFingerprint: latestFP ?? fallbackFP)
        let identity = LunaMeshNodeIdentityPolicy.extractCapabilitiesIdentity(from: obj)
        let rawServerId = ((obj["serverId"] as? String) ?? (obj["environmentId"] as? String) ?? (obj["envId"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let serverId = (rawServerId?.isEmpty == false) ? rawServerId : nil
        let peerNodes = LunaMeshNodeDeduplicator.extractCapabilitiesPeerNodes(from: obj)
        return (parsed.isEmpty ? nil : parsed, latestFP, identity.nodeName, identity.platform, serverId, peerNodes)
    }

    static func parseEndpoints(from obj: [String: Any], fallbackFingerprint: String) -> [LunaMeshNodeEndpoint] {
        let rawList = (obj["endpoints"] as? [[String: Any]])
            ?? ((obj["directConnect"] as? [String: Any])?["endpoints"] as? [[String: Any]])
            ?? []
        var out: [LunaMeshNodeEndpoint] = []
        var seen: Set<String> = []
        for item in rawList {
            guard let rawKind = (item["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let rawURL = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawURL.isEmpty,
                  seen.insert(rawURL.lowercased()).inserted else { continue }
            let priority = (item["priority"] as? Int) ?? (LunaEndpointKind.parseRawKind(rawKind)?.defaultPriority ?? 50)
            let fp = ((item["certFingerprint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased())
                ?? (fallbackFingerprint.isEmpty ? nil : fallbackFingerprint)
            let isDirect = (
                rawKind == "lan" || rawKind == "bonjour" || rawKind == "lan_direct"
                    || rawKind == "tailnet" || rawKind == "tailscale" || rawKind == "ipv6_direct"
            )
            out.append(LunaMeshNodeEndpoint(
                kindRaw: rawKind,
                url: rawURL,
                priority: priority,
                certFingerprint: isDirect ? fp : nil
            ))
        }
        return out
    }

    @discardableResult
    func updateNodeEndpointsInConfig(
        nodeId: String,
        endpoints: [LunaMeshNodeEndpoint],
        certFingerprint: String?,
        discoveredNodeName: String? = nil,
        discoveredPlatform: String? = nil,
        discoveredServerId: String? = nil,
        discoveredPeerNodes: [LunaMeshNodeProfile] = []
    ) -> Bool {
        guard let idx = AppConfigStore.shared.config.mesh.nodes.firstIndex(where: { $0.nodeId == nodeId }) else {
            return false
        }
        var node = AppConfigStore.shared.config.mesh.nodes[idx]
        var changed = false
        if !endpoints.isEmpty, node.endpoints != endpoints {
            node.endpoints = endpoints
            changed = true
        }
        if let fp = certFingerprint, !fp.isEmpty, node.certFingerprint != fp {
            node.certFingerprint = fp
            changed = true
        }
        if let healedName = LunaMeshNodeIdentityPolicy.reconciledDisplayNameFromCapabilities(
            currentDisplayName: node.displayName,
            capabilitiesNodeName: discoveredNodeName
        ) {
            node.displayName = healedName
            changed = true
        }
        if let p = discoveredPlatform, !p.isEmpty, node.platform != p {
            node.platform = p
            changed = true
        }
        if let sid = discoveredServerId, !sid.isEmpty, node.serverEnvironmentId != sid {
            node.serverEnvironmentId = sid
            changed = true
        }
        if changed {
            node.lastSeenAt = Date()
            AppConfigStore.shared.config.mesh.nodes[idx] = node
        }
        for peer in discoveredPeerNodes {
            let exists = AppConfigStore.shared.config.mesh.nodes.contains {
                LunaMeshNodeDeduplicator.representsSamePhysicalHost($0, peer)
            }
            if !exists {
                AppConfigStore.shared.config.mesh.upsertNode(peer)
                changed = true
            }
        }
        let dedup = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            AppConfigStore.shared.config.mesh.nodes,
            activeNodeId: AppConfigStore.shared.config.mesh.activeNodeId
        )
        if !dedup.mergedNodeIdMap.isEmpty {
            applyDeduplicationCleanup(dedup)
            changed = true
        }
        if changed {
            LunaEndpointRouter.shared.syncTLSPinsFromConfig()
        }
        return changed
    }

    /// 执行重复节点折叠清理：迁移旧重复 nodeId 的 Keychain Token 到规范 nodeId、移除旧运行态与连接池并重映射活跃节点。
    func applyDeduplicationCleanup(_ dedup: LunaMeshNodeDedupResult) {
        for (droppedId, canonicalId) in dedup.mergedNodeIdMap {
            if LunaKeychain.loadNodeToken(nodeId: canonicalId, fallbackToLegacy: false) == nil,
               let oldToken = LunaKeychain.loadNodeToken(nodeId: droppedId, fallbackToLegacy: false),
               !oldToken.isEmpty {
                LunaKeychain.saveNodeToken(oldToken, nodeId: canonicalId)
            }
            if nodeStates[canonicalId] == nil, let oldState = nodeStates[droppedId] {
                nodeStates[canonicalId] = LunaMeshNodeRuntimeState(
                    nodeId: canonicalId, displayName: oldState.displayName, platform: oldState.platform,
                    isPrimary: oldState.isPrimary, isOnline: oldState.isOnline, isRefreshing: oldState.isRefreshing,
                    activeEndpointURL: oldState.activeEndpointURL, activeRouteKind: oldState.activeRouteKind,
                    latencyMs: oldState.latencyMs, bots: oldState.bots, lastSyncedAt: oldState.lastSyncedAt,
                    lastError: oldState.lastError, isAuthError: oldState.isAuthError
                )
            }
            nodeStates.removeValue(forKey: droppedId)
            clientsByNodeId.removeValue(forKey: droppedId)
            if activeNodeId == droppedId {
                activeNodeId = canonicalId
            }
        }
        AppConfigStore.shared.config.mesh.nodes = dedup.nodes
        if let remapped = dedup.remappedActiveNodeId {
            AppConfigStore.shared.config.mesh.activeNodeId = remapped
            if activeNodeId.isEmpty || dedup.mergedNodeIdMap[activeNodeId] != nil {
                activeNodeId = remapped
            }
        }
        _ = AppConfigStore.shared.save(message: "已自动合并重复设备节点")
    }

    // MARK: - Apple 原生 iCloud KVS 节点目录同步（严格零密钥，按 nodeId 并集合并）

    public func pushNodesToICloud() {
        guard FileManager.default.ubiquityIdentityToken != nil else { return }
        let localNodes = AppConfigStore.shared.config.mesh.nodes
        guard !localNodes.isEmpty else { return }
        let payload = LunaMeshICloudDirectoryPayload(
            schemaVersion: 1,
            updatedAt: Date().timeIntervalSince1970,
            nodes: localNodes
        )
        guard let data = try? JSONEncoder().encode(payload), data.count <= 64 * 1024 else { return }
        NSUbiquitousKeyValueStore.default.set(data, forKey: Self.iCloudMeshDirectoryKey)
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    public func pullNodesFromICloud() {
        guard FileManager.default.ubiquityIdentityToken != nil,
              let data = NSUbiquitousKeyValueStore.default.data(forKey: Self.iCloudMeshDirectoryKey),
              let remote = try? JSONDecoder().decode(LunaMeshICloudDirectoryPayload.self, from: data),
              !remote.nodes.isEmpty else { return }

        var combined = AppConfigStore.shared.config.mesh.nodes
        let beforeSnapshot = combined
        for remoteNode in remote.nodes where !remoteNode.nodeId.isEmpty {
            var incoming = remoteNode
            incoming.isPrimary = false
            incoming.isLocalHost = false
            combined.append(incoming)
        }
        let dedup = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            combined,
            activeNodeId: AppConfigStore.shared.config.mesh.activeNodeId
        )
        let changed = dedup.nodes != beforeSnapshot || !dedup.mergedNodeIdMap.isEmpty
        if changed {
            applyDeduplicationCleanup(dedup)
            LunaEndpointRouter.shared.syncTLSPinsFromConfig()
            // 若云端目录本身存在历史重复节点，回写干净去重后的目录同步至全部设备
            if remote.nodes.count > dedup.nodes.count {
                pushNodesToICloud()
            }
        }
    }
}
