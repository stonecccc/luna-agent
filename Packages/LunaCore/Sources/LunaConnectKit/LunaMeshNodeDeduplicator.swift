import Foundation

/// 多节点去重与合并结果（同一台真实物理主机只保留 1 条规范记录，同时返回旧 nodeId → 新规范 nodeId 映射供 Keychain/状态迁移）
public struct LunaMeshNodeDedupResult: Equatable, Sendable {
    public let nodes: [LunaMeshNodeProfile]
    public let remappedActiveNodeId: String?
    /// 被合并清理掉的重复 `nodeId` → 保留的规范 `nodeId`
    public let mergedNodeIdMap: [String: String]

    public init(
        nodes: [LunaMeshNodeProfile],
        remappedActiveNodeId: String?,
        mergedNodeIdMap: [String: String]
    ) {
        self.nodes = nodes
        self.remappedActiveNodeId = remappedActiveNodeId
        self.mergedNodeIdMap = mergedNodeIdMap
    }
}

/// 多节点按服务端真实身份（`serverId` / `serverEnvironmentId` / TLS 指纹 / 共享非回环端点）严格去重与远程节点发现纯函数核心
public enum LunaMeshNodeDeduplicator: Sendable {
    /// 判断两条节点档案是否指向同一台真实物理主机：
    /// 1. `nodeId` 相同；
    /// 2. `serverEnvironmentId`（服务端 `serverId` / `environmentId`）相同，或一方 `nodeId` 命中另一方 `serverEnvironmentId`；
    /// 3. 拥有相同的有效自签证书 SPKI 指纹（64 位十六进制）；
    /// 4. 拥有相同的 `relayNodePath`（如 `https://relay.llmrelay.ai/n/<id>`）或重叠的非回环直连/中转端点 URL。
    public static func representsSamePhysicalHost(_ lhs: LunaMeshNodeProfile, _ rhs: LunaMeshNodeProfile) -> Bool {
        let lid = normalizedId(lhs.nodeId)
        let rid = normalizedId(rhs.nodeId)
        if !lid.isEmpty, lid == rid { return true }

        let lEnv = normalizedId(lhs.serverEnvironmentId)
        let rEnv = normalizedId(rhs.serverEnvironmentId)
        if !lEnv.isEmpty, lEnv == rEnv { return true }
        if !lEnv.isEmpty, !rid.isEmpty, !isSyntheticNodeId(rid), lEnv == rid { return true }
        if !rEnv.isEmpty, !lid.isEmpty, !isSyntheticNodeId(lid), rEnv == lid { return true }

        let lFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(lhs.certFingerprint)
        let rFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(rhs.certFingerprint)
        if let lFP, let rFP, lFP == rFP { return true }

        let lEndpoints = normalizedNonLoopbackEndpoints(of: lhs)
        let rEndpoints = normalizedNonLoopbackEndpoints(of: rhs)
        if !lEndpoints.isEmpty, !rEndpoints.isEmpty, !lEndpoints.isDisjoint(with: rEndpoints) {
            return true
        }
        return false
    }

    /// 对节点列表执行传递闭包去重并无损合并端点与元数据（同一物理主机无论历史上留下多少个重复 nodeId，一律折叠为 1 条）。
    public static func deduplicateAndMerge(
        _ rawNodes: [LunaMeshNodeProfile],
        activeNodeId: String?
    ) -> LunaMeshNodeDedupResult {
        let valid = rawNodes.filter { !$0.nodeId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard valid.count > 1 else {
            let trimmedActive = activeNodeId?.trimmingCharacters(in: .whitespacesAndNewlines)
            return LunaMeshNodeDedupResult(
                nodes: valid,
                remappedActiveNodeId: (trimmedActive?.isEmpty == false) ? trimmedActive : valid.first?.nodeId,
                mergedNodeIdMap: [:]
            )
        }

        // Union-Find 传递合并：A 与 B 共享 serverId、B 与 C 共享端点 URL -> A/B/C 归为同一主机组
        var parent = Array(valid.indices)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in valid.indices {
            for j in (i + 1)..<valid.count where representsSamePhysicalHost(valid[i], valid[j]) {
                union(i, j)
            }
        }

        var groupOrder: [Int] = []
        var groupedIndices: [Int: [Int]] = [:]
        for i in valid.indices {
            let root = find(i)
            if groupedIndices[root] == nil { groupOrder.append(root) }
            groupedIndices[root, default: []].append(i)
        }

        var mergedNodes: [LunaMeshNodeProfile] = []
        var idMap: [String: String] = [:]
        for root in groupOrder {
            let members = (groupedIndices[root] ?? []).map { valid[$0] }
            let merged = mergeGroup(members)
            mergedNodes.append(merged)
            for member in members where member.nodeId != merged.nodeId {
                idMap[member.nodeId] = merged.nodeId
            }
        }

        let trimmedActive = activeNodeId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let remappedActive: String? = {
            guard !trimmedActive.isEmpty else { return nil }
            if let mapped = idMap[trimmedActive] { return mapped }
            if mergedNodes.contains(where: { $0.nodeId == trimmedActive }) { return trimmedActive }
            return nil
        }()

        return LunaMeshNodeDedupResult(
            nodes: mergedNodes,
            remappedActiveNodeId: remappedActive,
            mergedNodeIdMap: idMap
        )
    }

    /// 解析 `/api/capabilities` 宣告的已连接/可管理远程节点清单（兼容 `meshNodes` / `managedNodes` / `peers` 字段）。
    /// 仅接纳具备至少一条有效非回环地址或 `relayNodePath` 的真实节点，绝不编造离线假节点。
    public static func extractCapabilitiesPeerNodes(from obj: [String: Any]) -> [LunaMeshNodeProfile] {
        let rawList: [[String: Any]] = (obj["meshNodes"] as? [[String: Any]])
            ?? (obj["managedNodes"] as? [[String: Any]])
            ?? (obj["peers"] as? [[String: Any]])
            ?? []
        var out: [LunaMeshNodeProfile] = []
        for item in rawList {
            if let enabled = item["isEnabled"] as? Bool, !enabled { continue }
            let rawNodeId = firstString(in: item, keys: ["nodeId", "serverId", "environmentId", "id"]) ?? ""
            let rawEnvId = firstString(in: item, keys: ["serverId", "environmentId", "serverEnvironmentId", "envId"]) ?? rawNodeId
            let rawName = firstString(in: item, keys: ["nodeName", "displayName", "name", "label", "hostName"]) ?? ""
            let rawPlatform = firstString(in: item, keys: ["platform", "os"])?.lowercased() ?? "linux"
            let normalizedPlatform = rawPlatform.contains("darwin") || rawPlatform.contains("mac")
                ? "macos"
                : (rawPlatform.contains("win") ? "windows" : "linux")
            let certFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(
                firstString(in: item, keys: ["certFingerprint", "certFp"])
            ) ?? ""
            let relayPath = firstString(in: item, keys: ["relayNodePath", "relayUrl", "relayURL"])
            let endpoints = parsePeerEndpoints(from: item, fallbackFP: certFP, relayNodePath: relayPath)

            let validRelay = relayPath.flatMap { LunaMeshNodeProfile.isAllowedEndpointURL($0, kindRaw: "public") ? $0 : nil }
            guard !endpoints.isEmpty || validRelay != nil else { continue }
            let finalId = !rawNodeId.isEmpty ? rawNodeId : (rawEnvId.isEmpty ? "peer-\(abs((validRelay ?? endpoints[0].url).lowercased().hashValue))" : rawEnvId)
            let finalName = !rawName.isEmpty ? rawName : (URL(string: validRelay ?? endpoints[0].url)?.host ?? "远程服务器")
            out.append(
                LunaMeshNodeProfile(
                    nodeId: finalId,
                    displayName: finalName,
                    platform: normalizedPlatform,
                    isLocalHost: false,
                    isPrimary: false,
                    serverEnvironmentId: rawEnvId,
                    certFingerprint: certFP,
                    endpoints: endpoints,
                    relayNodePath: validRelay,
                    lastSeenAt: Date(),
                    isEnabled: true
                )
            )
        }
        return deduplicateAndMerge(out, activeNodeId: nil).nodes
    }

    // MARK: - Helpers

    private static func mergeGroup(_ members: [LunaMeshNodeProfile]) -> LunaMeshNodeProfile {
        let sorted = members.sorted(by: isBetterCanonicalRecord)
        var winner = sorted[0]

        // 优先挑选来自服务端/非占位/非脏名且最新的显示名称
        if let bestNamed = sorted.first(where: { !isWeakDisplayName($0.displayName) }) {
            winner.displayName = bestNamed.displayName
        }
        if winner.serverEnvironmentId.isEmpty,
           let env = sorted.first(where: { !$0.serverEnvironmentId.isEmpty })?.serverEnvironmentId {
            winner.serverEnvironmentId = env
        }
        if LunaSPKIFingerprintVerifier.normalizedValidFingerprint(winner.certFingerprint) == nil,
           let fp = sorted.compactMap({ LunaSPKIFingerprintVerifier.normalizedValidFingerprint($0.certFingerprint) }).first {
            winner.certFingerprint = fp
        }
        if winner.relayNodePath == nil,
           let relay = sorted.compactMap(\.relayNodePath).first(where: { !$0.isEmpty }) {
            winner.relayNodePath = relay
        }
        if winner.platform == "server" || winner.platform.isEmpty,
           let plat = sorted.first(where: { !$0.platform.isEmpty && $0.platform != "server" })?.platform {
            winner.platform = plat
        }
        winner.isPrimary = members.contains(where: \.isPrimary)
        winner.isLocalHost = members.contains(where: \.isLocalHost)
        winner.isEnabled = members.contains(where: \.isEnabled)
        winner.lastSeenAt = members.compactMap(\.lastSeenAt).max()
        winner.endpoints = mergeEndpoints(members)
        return winner
    }

    private static func isBetterCanonicalRecord(_ lhs: LunaMeshNodeProfile, _ rhs: LunaMeshNodeProfile) -> Bool {
        let lSynthetic = isSyntheticNodeId(lhs.nodeId)
        let rSynthetic = isSyntheticNodeId(rhs.nodeId)
        if lSynthetic != rSynthetic { return !lSynthetic }

        let lWeakName = isWeakDisplayName(lhs.displayName)
        let rWeakName = isWeakDisplayName(rhs.displayName)
        if lWeakName != rWeakName { return !lWeakName }

        let lTime = lhs.lastSeenAt ?? .distantPast
        let rTime = rhs.lastSeenAt ?? .distantPast
        if lTime != rTime { return lTime > rTime }

        if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
        return lhs.endpoints.count > rhs.endpoints.count
    }

    private static func mergeEndpoints(_ members: [LunaMeshNodeProfile]) -> [LunaMeshNodeEndpoint] {
        var byURL: [String: LunaMeshNodeEndpoint] = [:]
        for member in members {
            for ep in member.endpoints {
                let key = normalizedEndpointURL(ep.url)
                guard !key.isEmpty else { continue }
                if var existing = byURL[key] {
                    if ep.priority < existing.priority { existing.priority = ep.priority }
                    if existing.certFingerprint == nil, let fp = ep.certFingerprint { existing.certFingerprint = fp }
                    byURL[key] = existing
                } else {
                    byURL[key] = ep
                }
            }
        }
        return byURL.values.sorted { ($0.priority, $0.url) < ($1.priority, $1.url) }
    }

    private static func isSyntheticNodeId(_ raw: String) -> Bool {
        let lower = normalizedId(raw)
        return lower == "legacy-primary"
            || lower == "local-active"
            || lower.hasPrefix("node-")
            || lower.hasPrefix("luna-node-")
    }

    private static func isWeakDisplayName(_ raw: String) -> Bool {
        LunaMeshNodeIdentityPolicy.isPlaceholderOrLoopbackName(raw)
    }

    private static func normalizedId(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedNonLoopbackEndpoints(of profile: LunaMeshNodeProfile) -> Set<String> {
        var out: Set<String> = []
        for ep in profile.endpoints {
            let key = normalizedEndpointURL(ep.url)
            if !key.isEmpty { out.insert(key) }
        }
        if let relay = profile.relayNodePath {
            let key = normalizedEndpointURL(relay)
            if !key.isEmpty { out.insert(key) }
        }
        return out
    }

    private static func normalizedEndpointURL(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        guard let url = URL(string: clean), let host = url.host, !host.isEmpty else { return "" }
        if LunaMeshNodeProfile.isLoopbackHost(host) { return "" }
        // 裸官方中转根域名（不带 /n/<nodeId>）不能作为单主机唯一标识，防止不同主机误合并
        if (host == "relay.llmrelay.ai" || host == "llmrelay.ai"), !url.path.hasPrefix("/n/") {
            return ""
        }
        return clean
    }

    private static func parsePeerEndpoints(
        from item: [String: Any],
        fallbackFP: String,
        relayNodePath: String?
    ) -> [LunaMeshNodeEndpoint] {
        var out: [LunaMeshNodeEndpoint] = []
        var seen: Set<String> = []
        if let rawEps = item["endpoints"] as? [[String: Any]] {
            for ep in rawEps {
                guard let url = firstString(in: ep, keys: ["url", "address"]),
                      let kind = firstString(in: ep, keys: ["kind", "type"])?.lowercased(),
                      LunaMeshNodeProfile.isAllowedEndpointURL(url, kindRaw: kind),
                      seen.insert(url.lowercased()).inserted else { continue }
                let prio = (ep["priority"] as? Int) ?? (ep["p"] as? Int) ?? 40
                let fp = firstString(in: ep, keys: ["certFingerprint", "fp"]) ?? (fallbackFP.isEmpty ? nil : fallbackFP)
                out.append(LunaMeshNodeEndpoint(kindRaw: kind, url: url, priority: prio, certFingerprint: fp))
            }
        }
        if let relay = relayNodePath,
           LunaMeshNodeProfile.isAllowedEndpointURL(relay, kindRaw: "public"),
           seen.insert(relay.lowercased()).inserted {
            out.append(LunaMeshNodeEndpoint(kindRaw: "public", url: relay, priority: 40, certFingerprint: nil))
        }
        return out.sorted { ($0.priority, $0.url) < ($1.priority, $1.url) }
    }

    private static func firstString(in obj: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = (obj[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }
}
