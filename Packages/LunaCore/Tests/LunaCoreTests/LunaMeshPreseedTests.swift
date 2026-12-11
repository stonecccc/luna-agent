import Foundation
import Testing
@testable import LunaConnectKit

@Suite("Luna Mesh Phase 1 底座预埋测试")
struct LunaMeshPreseedTests {

    @Test("老用户单机配置无损迁移为单节点 Mesh（保留 serverId/SPKI/端点且单机 isMultiNode 为 false）")
    func legacySingleNodeMigrationPreservesEndpointsAndIdentity() throws {
        let sampleFP = "sha256:" + String(repeating: "a", count: 64)
        let migrated = LunaMeshConfig.migratedFromLegacySingleNode(
            baseURL: "https://gateway.example.invalid",
            endpoints: [
                LunaMeshNodeEndpoint(kindRaw: "lan", url: "https://10.0.0.10:34567", priority: 10, certFingerprint: sampleFP),
                LunaMeshNodeEndpoint(kindRaw: "ipv6_direct", url: "https://[2001:db8::10]:34567", priority: 25, certFingerprint: sampleFP)
            ],
            directConnectServerId: "luna-abcdef1234567890",
            serverEnvironmentId: "env-sample-1",
            certFingerprint: sampleFP,
            displayName: "测试电脑"
        )

        #expect(migrated.nodes.count == 1)
        #expect(migrated.isMultiNode == false)
        #expect(migrated.activeNodeId == "luna-abcdef1234567890")
        let node = try #require(migrated.primaryNode)
        #expect(node.isPrimary == true)
        #expect(node.certFingerprint == sampleFP)
        #expect(node.endpoints.count == 3)

        // 转成 LunaConnectKit 三级端点集合：LAN 和 IPv6 字面量保留 SPKI 指纹，Relay 强制 nil
        let defaults = node.toDirectEndpointDefaults()
        #expect(defaults.expectedServerId == "luna-abcdef1234567890")
        #expect(defaults.endpoints.count == 3)
        #expect(defaults.endpoints.first(where: { $0.tier == .lan })?.certFingerprint == sampleFP)
        #expect(defaults.endpoints.first(where: { $0.tier == .ipv6Literal })?.certFingerprint == sampleFP)
        #expect(defaults.endpoints.first(where: { $0.tier == .relay })?.certFingerprint == nil)

        // JSON 缺省字段解码兜底（模拟旧版或精简 JSON）
        let minimalJSON = Data(#"{"nodes":[{"nodeId":"node-a"}]}"#.utf8)
        var decoded = try JSONDecoder().decode(LunaMeshConfig.self, from: minimalJSON)
        decoded.normalize()
        #expect(decoded.nodes.count == 1)
        #expect(decoded.nodes[0].displayName == "我的电脑")
        #expect(decoded.nodes[0].isPrimary == true)
        #expect(decoded.activeNodeId == "node-a")
    }

    @Test("LunaMeshBotRef 往返编解码与多节点增删自动回退主节点")
    func botRefAndMultiNodeUpsertRemove() {
        let ref = LunaMeshBotRef(nodeId: "luna-node-b", botId: "bot-001")
        #expect(ref.meshKey == "luna-node-b::bot-001")
        #expect(LunaMeshBotRef.parse(meshKey: ref.meshKey) == ref)
        #expect(LunaMeshBotRef.parse(meshKey: "invalid-key") == nil)

        var cfg = LunaMeshConfig.empty
        cfg.upsertNode(LunaMeshNodeProfile(nodeId: "node-a", displayName: "电脑 A", isPrimary: true))
        cfg.upsertNode(LunaMeshNodeProfile(nodeId: "node-b", displayName: "电脑 B", isPrimary: false))
        cfg.activeNodeId = "node-b"
        #expect(cfg.isMultiNode == true)
        #expect(cfg.activeNode?.nodeId == "node-b")

        cfg.removeNode(nodeId: "node-b")
        #expect(cfg.isMultiNode == false)
        #expect(cfg.activeNodeId == "node-a")
    }

    @Test("双节点连接池完全隔离：节点 B 切网重置绝不中断或替换节点 A 的活跃会话")
    func nodeTransportPoolsAreIsolatedOnRouteSwitch() async {
        let transport = LunaNetworkTransport.shared
        let nodeA = "test-iso-node-a-\(UUID().uuidString)"
        let nodeB = "test-iso-node-b-\(UUID().uuidString)"
        defer {
            transport.removeNodePool(nodeId: nodeA)
            transport.removeNodePool(nodeId: nodeB)
        }

        let poolA = transport.nodePool(for: nodeA)
        let poolB = transport.nodePool(for: nodeB)
        let apiABefore = poolA.apiSession
        let sseABefore = poolA.sseSession
        let genABefore = poolA.routeGeneration

        let apiBBefore = poolB.apiSession
        let sseBBefore = poolB.sseSession
        let genBBefore = poolB.routeGeneration

        let clientB = LunaGatewayClient(
            defaults: LunaDirectEndpointDefaults(),
            nodeId: nodeB,
            startNetworkMonitor: false
        )
        // 首次路径建立不触发重置，第二次切网仅重置 nodeB 自己的连接池
        await clientB.handleNetworkPathUpdateForTesting(isSatisfied: true, isOnWiFi: true, isOnCellularOnly: false)
        await clientB.handleNetworkPathUpdateForTesting(isSatisfied: true, isOnWiFi: false, isOnCellularOnly: true)

        #expect(poolB.routeGeneration == genBBefore + 1)
        #expect(poolB.apiSession !== apiBBefore)
        #expect(poolB.sseSession !== sseBBefore)

        // 关键断言：节点 A 的连接池代数与 URLSession 实例 100% 保持原样，未受任何误杀
        #expect(poolA.routeGeneration == genABefore)
        #expect(poolA.apiSession === apiABefore)
        #expect(poolA.sseSession === sseABefore)
    }

    @Test("LunaGatewayClient 动态热更新端点与合入 Bonjour 端点立即生效并刷新 SPKI 钉扎")
    func gatewayClientHotUpdatesEndpointsAndBonjour() async {
        let fp1 = "sha256:" + String(repeating: "1", count: 64)
        let fp2 = "sha256:" + String(repeating: "2", count: 64)
        let initial = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.invalid")!)
            ],
            expectedServerId: "luna-hot-test"
        )
        let client = LunaGatewayClient(defaults: initial, nodeId: "luna-hot-test", startNetworkMonitor: false)
        #expect(await client.defaults.endpoints.count == 1)

        // 1. 全量热更新端点（模拟 IPv6 重拨后从 Mesh 目录拿到新地址）
        let updated = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .ipv6Literal, baseURL: URL(string: "https://[2001:db8::22]:45678")!, certFingerprint: fp1),
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.invalid")!)
            ],
            expectedServerId: "luna-hot-test"
        )
        await client.updateEndpoints(updated)
        #expect(await client.defaults.endpoints.count == 2)
        #expect(await client.currentTier == nil)

        // 2. 增量合入 Bonjour 局域网直连端点
        let bonjourEP = LunaDirectRouteEndpoint(
            tier: .lan,
            baseURL: URL(string: "https://10.0.0.88:45678")!,
            certFingerprint: fp2
        )
        await client.mergeBonjourEndpoint(bonjourEP)
        let afterMerge = await client.defaults.endpoints
        #expect(afterMerge.count == 3)
        #expect(afterMerge.first?.tier == .lan)
        #expect(afterMerge.first?.certFingerprint == fp2)
    }

    @Test("节点吊销后默认凭证读取严禁回退旧单机凭证，仅显式传 fallbackToLegacy: true 才回退")
    func revokedNodeDoesNotFallbackToLegacyByDefault() {
        var store: [String: String] = [
            LunaMeshCredentialResolver.accountName(nodeId: "node-a", field: "token"): "tok-a",
            LunaMeshCredentialResolver.accountName(nodeId: "node-b", field: "token"): "tok-b",
            LunaMeshCredentialResolver.accountName(nodeId: "node-b", field: "e2ee-peer-pub"): "pub-b"
        ]
        let legacyToken = "legacy-single-node-token"
        let legacyE2EE = "legacy-single-node-e2ee-pub"

        // 吊销节点 B
        store.removeValue(forKey: LunaMeshCredentialResolver.accountName(nodeId: "node-b", field: "token"))
        store.removeValue(forKey: LunaMeshCredentialResolver.accountName(nodeId: "node-b", field: "e2ee-peer-pub"))

        // 默认 fallbackToLegacy == false：吊销节点 B 必须返回 nil，绝不悄悄回退到旧单机凭证
        let revokedTokenDefault = LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: "node-b",
            field: "token",
            loadIsolated: { store[$0] },
            loadLegacy: { legacyToken }
        )
        let revokedE2EEDefault = LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: "node-b",
            field: "e2ee-peer-pub",
            loadIsolated: { store[$0] },
            loadLegacy: { legacyE2EE }
        )
        #expect(revokedTokenDefault == nil)
        #expect(revokedE2EEDefault == nil)

        // 节点 A 凭证未受影响
        let nodeAToken = LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: "node-a",
            field: "token",
            loadIsolated: { store[$0] },
            loadLegacy: { legacyToken }
        )
        #expect(nodeAToken == "tok-a")

        // 仅老单机迁移主节点显式传 fallbackToLegacy: true 时才允许回退
        let explicitFallback = LunaMeshCredentialResolver.resolveNodeSecret(
            nodeId: "legacy-primary",
            field: "token",
            fallbackToLegacy: true,
            loadIsolated: { store[$0] },
            loadLegacy: { legacyToken }
        )
        #expect(explicitFallback == legacyToken)
    }

    @Test("toDirectEndpointDefaults 严格拦截公网/IPv6/Relay 明文 http 与回环地址，仅局域网私有网段或 .local 允许 http/https")
    func directEndpointDefaultsBlocksPlaintextPublicAndLoopback() {
        let sampleFP = "sha256:" + String(repeating: "c", count: 64)
        let profile = LunaMeshNodeProfile(
            nodeId: "luna-sec-test",
            certFingerprint: sampleFP,
            endpoints: [
                // 允许：局域网私有网段 http & .local https
                LunaMeshNodeEndpoint(kindRaw: "lan", url: "http://10.0.1.5:8799", priority: 10),
                LunaMeshNodeEndpoint(kindRaw: "bonjour", url: "https://workstation.local:34567", priority: 20, certFingerprint: sampleFP),
                // 拦截：LAN 但非私有网段
                LunaMeshNodeEndpoint(kindRaw: "lan", url: "http://203.0.113.5:8799", priority: 15),
                // 拦截：回环地址
                LunaMeshNodeEndpoint(kindRaw: "lan", url: "http://127.0.0.1:8799", priority: 16),
                LunaMeshNodeEndpoint(kindRaw: "public", url: "https://localhost:8799", priority: 17),
                LunaMeshNodeEndpoint(kindRaw: "ipv6_direct", url: "https://[::1]:34567", priority: 18),
                // 拦截：公网 / IPv6 明文 http
                LunaMeshNodeEndpoint(kindRaw: "ipv6_direct", url: "http://[2001:db8::99]:34567", priority: 25),
                LunaMeshNodeEndpoint(kindRaw: "public", url: "http://relay.example.invalid", priority: 50),
                // 允许：IPv6 与公网 https
                LunaMeshNodeEndpoint(kindRaw: "ipv6_direct", url: "https://[2001:db8::99]:34567", priority: 26, certFingerprint: sampleFP),
                LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.example.invalid", priority: 51)
            ],
            // 拦截：明文 http relayNodePath
            relayNodePath: "http://insecure-relay.example.invalid"
        )

        let defaults = profile.toDirectEndpointDefaults()
        let urls = Set(defaults.endpoints.map { $0.baseURL.absoluteString })
        #expect(urls.contains("http://10.0.1.5:8799"))
        #expect(urls.contains("https://workstation.local:34567"))
        #expect(urls.contains("https://[2001:db8::99]:34567"))
        #expect(urls.contains("https://relay.example.invalid"))
        #expect(urls.count == 4)
        #expect(!urls.contains("http://203.0.113.5:8799"))
        #expect(!urls.contains("http://127.0.0.1:8799"))
        #expect(!urls.contains("https://localhost:8799"))
        #expect(!urls.contains("https://[::1]:34567"))
        #expect(!urls.contains("http://[2001:db8::99]:34567"))
        #expect(!urls.contains("http://relay.example.invalid"))
        #expect(!urls.contains("http://insecure-relay.example.invalid"))
    }

    @Test("Tailscale/Tailnet 直连端点支持 CGNAT 网段与 .ts.net 映射到 .lan 且拦截公网伪造")
    func tailscaleDirectEndpointSupport() {
        let lowEdge = [100, 64, 0, 1].map(String.init).joined(separator: ".")
        let highEdge = [100, 127, 255, 254].map(String.init).joined(separator: ".")
        let sampleHost = [100, 100, 10, 2].map(String.init).joined(separator: ".")
        let sampleURL = "http://\(sampleHost):8799"
        #expect(LunaMeshNodeProfile.isTailscaleHost(lowEdge))
        #expect(LunaMeshNodeProfile.isTailscaleHost(highEdge))
        #expect(LunaMeshNodeProfile.isTailscaleHost("node.tailnet-abc.ts.net"))
        #expect(!LunaMeshNodeProfile.isTailscaleHost("100.63.0.1"))
        #expect(!LunaMeshNodeProfile.isTailscaleHost("100.128.0.1"))
        #expect(!LunaMeshNodeProfile.isTailscaleHost("203.0.113.10"))

        let sampleFP = "sha256:" + String(repeating: "d", count: 64)
        let profile = LunaMeshNodeProfile(
            nodeId: "luna-ts-test",
            certFingerprint: sampleFP,
            endpoints: [
                LunaMeshNodeEndpoint(kindRaw: "tailscale", url: sampleURL, priority: 12),
                LunaMeshNodeEndpoint(kindRaw: "tailnet", url: "https://box.tailnet.ts.net:34567", priority: 14, certFingerprint: sampleFP),
                LunaMeshNodeEndpoint(kindRaw: "tailscale", url: "http://203.0.113.10:8799", priority: 15)
            ]
        )
        let defaults = profile.toDirectEndpointDefaults()
        let urls = Set(defaults.endpoints.map { $0.baseURL.absoluteString })
        #expect(urls.contains(sampleURL))
        #expect(urls.contains("https://box.tailnet.ts.net:34567"))
        #expect(!urls.contains("http://203.0.113.10:8799"))
        #expect(defaults.endpoints.allSatisfy { $0.tier == .lan })
    }

    @Test("双端实时联调通道：SSE command 解析、报告 JSON 字段契约与字面量 IP 解析")
    func clientDiagnosticsSSEAndReportContract() throws {
        var parser = LunaClientDiagnosticsSSEParser()
        #expect(parser.feedLine(": keepalive") == nil)
        #expect(parser.feedLine("event: ping") == nil)
        #expect(parser.feedLine(#"data: {"ok":true}"#) == nil)
        #expect(parser.feedLine("") == nil)

        #expect(parser.feedLine("event: command") == nil)
        let parsedCmd = parser.feedLine(#"data: {"commandId":"cmd-42","action":"probe_all"}"#)
        let cmd = try #require(parsedCmd)
        #expect(cmd.commandId == "cmd-42")
        #expect(cmd.action == "probe_all")
        // 空行 flush 不应重复派发已即时消费的指令
        #expect(parser.feedLine("") == nil)

        // 字面量 IPv6 与 IPv4 零耗时解析
        let v6Res = LunaClientDiagnosticsDNSResolver.resolveBlocking(host: "[2001:db8::42]", preferIPv6: true)
        #expect(v6Res.resolvedIp == "2001:db8::42")
        #expect(v6Res.dnsMs == 0)
        #expect(v6Res.errorCode == nil)

        let v4Res = LunaClientDiagnosticsDNSResolver.resolveBlocking(host: "10.0.0.2", preferIPv6: false)
        #expect(v4Res.resolvedIp == "10.0.0.2")
        #expect(v4Res.dnsMs == 0)

        // 上报 JSON 字段完整性检查
        let report = LunaClientDiagnosticsReport(
            deviceId: "dev-unit-test",
            platform: "ios",
            appBuild: "2026120826",
            networkType: "cellular",
            vpnActive: false,
            activeRoute: "relay",
            latencyMs: 120,
            ipv6Resolved: "2001:db8::42",
            ipv6Error: nil,
            commandId: cmd.commandId,
            timestamp: "2026-12-08T05:00:00.000Z",
            probes: [
                LunaClientDiagnosticProbe(
                    route: "ipv6_direct",
                    target: "https://[2001:db8::42]:34567",
                    ok: true,
                    latencyMs: 38,
                    dnsMs: 0,
                    statusCode: 200,
                    resolvedIp: "2001:db8::42",
                    errorCode: nil,
                    error: nil
                )
            ]
        )
        let encoded = try JSONEncoder().encode(report)
        let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(json["deviceId"] as? String == "dev-unit-test")
        #expect(json["platform"] as? String == "ios")
        #expect(json["appBuild"] as? String == "2026120826")
        #expect(json["networkType"] as? String == "cellular")
        #expect(json["vpnActive"] as? Bool == false)
        #expect(json["activeRoute"] as? String == "relay")
        #expect(json["commandId"] as? String == "cmd-42")
        let probes = try #require(json["probes"] as? [[String: Any]])
        #expect(probes.count == 1)
        #expect(probes[0]["route"] as? String == "ipv6_direct")
        #expect(probes[0]["resolvedIp"] as? String == "2001:db8::42")
        #expect(probes[0]["statusCode"] as? Int == 200)
    }

    @Test("双端实时联调通道：无空行 SSE 连续序列（connected 紧跟 command）即时解析")
    func clientDiagnosticsSSENoBlankLinesSequence() throws {
        // 模拟 URLSession.AsyncBytes.lines 跳过所有空行的连续流
        var parser = LunaClientDiagnosticsSSEParser()
        #expect(parser.feedLine("event: connected") == nil)
        #expect(parser.feedLine(#"data: {"deviceId":"dev-stream-1","ok":true}"#) == nil)

        #expect(parser.feedLine("event: command") == nil)
        let firstRaw = parser.feedLine(#"data: {"commandId":"cmd-no-blank-1","action":"probe_all"}"#)
        let first = try #require(firstRaw)
        #expect(first.commandId == "cmd-no-blank-1")
        #expect(first.action == "probe_all")

        // 中间穿插心跳注释与其他事件且无空行，后续 command 仍应准确解析不串脏数据
        #expect(parser.feedLine(": keepalive") == nil)
        #expect(parser.feedLine("event: ping") == nil)
        #expect(parser.feedLine(#"data: {"ts":1700000000}"#) == nil)
        #expect(parser.feedLine("event: command") == nil)
        #expect(parser.feedLine(#"data: {"commandId":"cmd-no-blank-2","#) == nil)
        let secondRaw = parser.feedLine(#"data: "action":"probe_all"}"#)
        let second = try #require(secondRaw)
        #expect(second.commandId == "cmd-no-blank-2")
        #expect(second.action == "probe_all")
        #expect(parser.flushEvent() == nil)
    }

    @Test("reloadConfigFromPersistence 跨节点保护：活跃远程节点不被单机持久化覆写，节点移除后才回退单机")
    func persistenceReloadPreservesActiveMeshNodeAndIsolatedToken() {
        let primary = LunaMeshNodeProfile(
            nodeId: "node-home",
            displayName: "Home Server",
            isPrimary: true,
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "lan", url: "https://home.local:8799", priority: 10)],
            isEnabled: true
        )
        let remote = LunaMeshNodeProfile(
            nodeId: "node-test",
            displayName: "Test Server",
            isPrimary: false,
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://test.example.invalid/nodes/test", priority: 50)],
            isEnabled: true
        )
        let tokens: [String: String] = [
            "node-home": "tok-home",
            "node-test": "tok-test-only"
        ]

        // 1. 已切到远程节点 node-test：reload 必须继续保留 node-test 的地址与专属 Token，严禁回滚到单机默认配置
        let stayRemote = LunaMeshPersistenceReloadResolver.resolve(
            activeMeshNodeId: "node-test",
            activeMeshBaseURL: "https://test.example.invalid/nodes/test",
            enabledNodes: [primary, remote],
            loadNodeToken: { nid, _ in tokens[nid] },
            legacyBaseURL: "https://home.local:8799",
            legacyToken: "tok-legacy-home"
        )
        #expect(stayRemote.isMeshOverride == true)
        #expect(stayRemote.baseURL == "https://test.example.invalid/nodes/test")
        #expect(stayRemote.token == "tok-test-only")

        // 2. 远程节点缺失专属 Token 时，绝不回退读取单机 legacyToken（fallbackToLegacy 必须为 false）
        var receivedFallbackFlag: Bool? = nil
        let missingRemoteTok = LunaMeshPersistenceReloadResolver.resolve(
            activeMeshNodeId: "node-test",
            activeMeshBaseURL: "https://test.example.invalid/nodes/test",
            enabledNodes: [primary, remote],
            loadNodeToken: { _, fallback in
                receivedFallbackFlag = fallback
                return nil
            },
            legacyBaseURL: "https://home.local:8799",
            legacyToken: "tok-legacy-home"
        )
        #expect(receivedFallbackFlag == false)
        #expect(missingRemoteTok.isMeshOverride == true)
        #expect(missingRemoteTok.token.isEmpty)

        // 3. 当活跃节点已被移除或处于单机模式时，正常回退单机持久化配置
        let fallbackLegacy = LunaMeshPersistenceReloadResolver.resolve(
            activeMeshNodeId: "node-deleted",
            activeMeshBaseURL: "https://deleted.example.invalid",
            enabledNodes: [primary],
            loadNodeToken: { nid, _ in tokens[nid] },
            legacyBaseURL: "https://home.local:8799",
            legacyToken: "tok-legacy-home"
        )
        #expect(fallbackLegacy.isMeshOverride == false)
        #expect(fallbackLegacy.baseURL == "https://home.local:8799")
        #expect(fallbackLegacy.token == "tok-legacy-home")
    }
}
