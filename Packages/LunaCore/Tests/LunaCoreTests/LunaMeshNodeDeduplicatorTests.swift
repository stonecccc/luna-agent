import Foundation
import Testing
@testable import LunaConnectKit

struct LunaMeshNodeDeduplicatorTests {

    @Test("同一台 Mac mini 存在 3 个不同 nodeId（legacy/envId/hash）时必须严格去重为 1 台并合并端点")
    func deduplicatesThreeDuplicateMacMiniNodesIntoOne() {
        let fp = String(repeating: "a", count: 64)
        let n1 = LunaMeshNodeProfile(
            nodeId: "legacy-primary",
            displayName: "我的电脑",
            platform: "macos",
            isLocalHost: false,
            isPrimary: true,
            serverEnvironmentId: "env-mac-mini-001",
            certFingerprint: fp,
            endpoints: [
                LunaMeshNodeEndpoint(kindRaw: "lan", url: "https://198.51.100.10:46619", priority: 10, certFingerprint: fp),
            ],
            lastSeenAt: Date(timeIntervalSince1970: 1000)
        )
        let n2 = LunaMeshNodeProfile(
            nodeId: "env-mac-mini-001",
            displayName: "Mac mini",
            platform: "macos",
            isLocalHost: false,
            isPrimary: false,
            serverEnvironmentId: "env-mac-mini-001",
            certFingerprint: fp,
            endpoints: [
                LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini001", priority: 40),
            ],
            relayNodePath: "https://relay.llmrelay.ai/n/ln_macmini001",
            lastSeenAt: Date(timeIntervalSince1970: 2000)
        )
        let n3 = LunaMeshNodeProfile(
            nodeId: "node-0123456789abcdef",
            displayName: "mbp",
            platform: "server",
            isLocalHost: false,
            isPrimary: false,
            serverEnvironmentId: "",
            certFingerprint: "",
            endpoints: [
                LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini001", priority: 40),
            ],
            lastSeenAt: Date(timeIntervalSince1970: 1500)
        )

        let res = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            [n1, n2, n3],
            activeNodeId: "node-0123456789abcdef"
        )
        #expect(res.nodes.count == 1)
        let merged = res.nodes[0]
        #expect(merged.nodeId == "env-mac-mini-001")
        #expect(merged.displayName == "Mac mini")
        #expect(merged.isPrimary == true)
        #expect(merged.endpoints.count == 2)
        #expect(res.remappedActiveNodeId == "env-mac-mini-001")
        #expect(res.mergedNodeIdMap["legacy-primary"] == "env-mac-mini-001")
        #expect(res.mergedNodeIdMap["node-0123456789abcdef"] == "env-mac-mini-001")
    }

    @Test("不同真实物理主机（Mac mini、家庭服务器、测试服务器）绝不被误合并")
    func preservesDistinctPhysicalHosts() {
        let macMini = LunaMeshNodeProfile(
            nodeId: "srv-mac-mini",
            displayName: "Mac mini",
            platform: "macos",
            isPrimary: true,
            serverEnvironmentId: "env-mac-mini",
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini1", priority: 40)]
        )
        let homeServer = LunaMeshNodeProfile(
            nodeId: "srv-home",
            displayName: "家庭服务器",
            platform: "linux",
            isPrimary: false,
            serverEnvironmentId: "env-home-server",
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_homesrv1", priority: 40)]
        )
        let testServer = LunaMeshNodeProfile(
            nodeId: "srv-test",
            displayName: "测试服务器",
            platform: "linux",
            isPrimary: false,
            serverEnvironmentId: "env-test-server",
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_testsrv1", priority: 40)]
        )

        let res = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            [macMini, homeServer, testServer],
            activeNodeId: "srv-mac-mini"
        )
        #expect(res.nodes.count == 3)
        let names = Set(res.nodes.map(\.displayName))
        #expect(names == Set(["Mac mini", "家庭服务器", "测试服务器"]))
    }

    @Test("LunaMeshConfig.normalize 与 upsertNode 自动合并同主机旧脏节点")
    func meshConfigNormalizeAndUpsertAutoDeduplicate() {
        let legacy = LunaMeshNodeProfile(
            nodeId: "legacy-primary",
            displayName: "我的电脑",
            platform: "macos",
            isPrimary: true,
            serverEnvironmentId: "env-mac-mini",
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini2", priority: 40)],
            lastSeenAt: Date(timeIntervalSince1970: 100)
        )
        let fresh = LunaMeshNodeProfile(
            nodeId: "env-mac-mini",
            displayName: "Mac mini",
            platform: "macos",
            isPrimary: false,
            serverEnvironmentId: "env-mac-mini",
            endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini2", priority: 40)],
            lastSeenAt: Date(timeIntervalSince1970: 500)
        )
        var cfg = LunaMeshConfig(networkId: "net1", activeNodeId: "legacy-primary", nodes: [legacy])
        cfg.upsertNode(fresh)
        #expect(cfg.nodes.count == 1)
        #expect(cfg.nodes[0].nodeId == "env-mac-mini")
        #expect(cfg.nodes[0].displayName == "Mac mini")
        #expect(cfg.nodes[0].isPrimary == true)
        #expect(cfg.activeNodeId == "env-mac-mini")
    }

    @Test("从 /api/capabilities 提取真实可管理的远程节点（家庭服务器、测试服务器）并过滤回环/无效节点")
    func extractsManagedPeerNodesFromCapabilities() {
        let caps: [String: Any] = [
            "meshNodes": [
                [
                    "nodeId": "srv-home-01",
                    "serverId": "env-home-01",
                    "nodeName": "家庭服务器",
                    "platform": "linux",
                    "relayNodePath": "https://relay.llmrelay.ai/n/ln_homesrv01",
                    "endpoints": [
                        ["kind": "public", "url": "https://relay.llmrelay.ai/n/ln_homesrv01", "priority": 40],
                    ],
                ],
                [
                    "nodeId": "srv-test-01",
                    "serverId": "env-test-01",
                    "nodeName": "测试服务器",
                    "platform": "linux",
                    "endpoints": [
                        ["kind": "public", "url": "https://relay.llmrelay.ai/n/ln_testsrv01", "priority": 40],
                    ],
                ],
                [
                    "nodeId": "invalid-loopback-only",
                    "nodeName": "假离线节点",
                    "endpoints": [
                        ["kind": "lan", "url": "http://127.0.0.1:8799", "priority": 10],
                    ],
                ],
            ]
        ]

        let peers = LunaMeshNodeDeduplicator.extractCapabilitiesPeerNodes(from: caps)
        #expect(peers.count == 2)
        #expect(peers.map(\.displayName) == ["家庭服务器", "测试服务器"])
        #expect(peers[0].relayNodePath == "https://relay.llmrelay.ai/n/ln_homesrv01")
    }
}
