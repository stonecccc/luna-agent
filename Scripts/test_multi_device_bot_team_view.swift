#!/usr/bin/env swift
import Foundation

// 真实编译并执行 LunaMeshBotTeamAggregator.swift（非字符串 grep），验证：
// 1. 活跃节点 liveActiveAuthExpired == true 时强制清空 resolvedBots = [] 并标记 isAuthError / 离线
// 2. 单机回退路径 liveActiveAuthExpired == true 时同样清空 bots
// 3. 远端节点 runtime.isAuthError == true 时严禁展示旧缓存 bots
// 4. 远端节点普通离线保留上次已知 bots 并标记离线；搜索与设备筛选行为准确

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let aggregatorPath = root.appendingPathComponent("Sources/Stores/LunaMeshBotTeamAggregator.swift").path
let meshModelsPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaMeshModels.swift").path
let secureURLPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaSecureURLPolicy.swift").path
let transportPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaNetworkTransport.swift").path

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-bot-team-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

// 去掉 `import LunaConnectKit` 以便与真实源码同模块编译执行
let rawAgg = try String(contentsOfFile: aggregatorPath, encoding: .utf8)
let patchedAgg = rawAgg.replacingOccurrences(of: "import LunaConnectKit\n", with: "")
let aggOut = tmpDir.appendingPathComponent("Aggregator.swift")
try patchedAgg.write(to: aggOut, atomically: true, encoding: .utf8)

let harnessSource = """
import Foundation

public struct LunaMausBot: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let roleSummary: String
    public let modelDisplayText: String
    public let chiefOfStaff: Bool?
    public let isWorking: Bool
}

public enum LunaBotRemovalPolicy {
    public static func visibleBots(from bots: [LunaMausBot]) -> [LunaMausBot] { bots }
}

public struct LunaMeshNodeRuntimeState: Equatable, Identifiable, Sendable {
    public var id: String { nodeId }
    public let nodeId: String
    public var displayName: String
    public var platform: String
    public var isPrimary: Bool
    public var isOnline: Bool
    public var isRefreshing: Bool
    public var activeEndpointURL: String?
    public var latencyMs: Int?
    public var bots: [LunaMausBot]
    public var lastSyncedAt: Date?
    public var lastError: String?
    public var isAuthError: Bool
    public var routeBadgeText: String { isOnline ? "直连" : "离线" }
    public var routeSymbolName: String { isOnline ? "bolt.fill" : "wifi.slash" }
}

public struct LunaMeshNodeProfile: Equatable, Sendable {
    public let nodeId: String
    public let displayName: String
    public let platform: String
    public let isPrimary: Bool
    public let isEnabled: Bool
}

var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond {
        print("✅ PASS: \\(msg)")
    } else {
        fputs("❌ FAIL: \\(msg)\\n", stderr)
        failures += 1
    }
}

let homeNode = LunaMeshNodeProfile(nodeId: "node-home", displayName: "家庭服务器", platform: "macos", isPrimary: true, isEnabled: true)
let testNode = LunaMeshNodeProfile(nodeId: "node-test", displayName: "测试服务器", platform: "linux", isPrimary: false, isEnabled: true)
let botA = LunaMausBot(id: "b1", name: "总管", roleSummary: "统筹", modelDisplayText: "Claude", chiefOfStaff: true, isWorking: true)
let botB = LunaMausBot(id: "b2", name: "运维", roleSummary: "巡检", modelDisplayText: "GPT", chiefOfStaff: false, isWorking: false)

// 1. 活跃节点 liveActiveAuthExpired == true -> 强制清空 resolvedBots，绝不展示旧缓存
let snapActive401 = LunaMeshBotTeamAggregator.buildSnapshot(
    nodes: [homeNode, testNode],
    nodeStates: [
        "node-home": LunaMeshNodeRuntimeState(nodeId: "node-home", displayName: "家庭服务器", platform: "macos", isPrimary: true, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 12, bots: [botA], lastSyncedAt: nil, lastError: nil, isAuthError: false),
        "node-test": LunaMeshNodeRuntimeState(nodeId: "node-test", displayName: "测试服务器", platform: "linux", isPrimary: false, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 30, bots: [botB], lastSyncedAt: nil, lastError: nil, isAuthError: false)
    ],
    activeNodeId: "node-home",
    liveActiveBots: [botA],
    liveActiveConnected: true,
    liveActiveAuthExpired: true
)
let homeGroup401 = snapActive401.allGroups.first { $0.nodeId == "node-home" }
let testGroupOk = snapActive401.allGroups.first { $0.nodeId == "node-test" }
expect(homeGroup401?.isAuthError == true, "活跃节点 401/403 透传 isAuthError == true")
expect(homeGroup401?.isOnline == false, "活跃节点 401/403 强制标记离线")
expect(homeGroup401?.items.isEmpty == true, "活跃节点 401/403 强制清空 resolvedBots = []")
expect(testGroupOk?.items.count == 1, "活跃节点 401/403 不误伤其他健康远端节点")

// 2. 单机回退路径 liveActiveAuthExpired == true -> 清空 bots
let snapLocal401 = LunaMeshBotTeamAggregator.buildSnapshot(
    nodes: [],
    nodeStates: [:],
    activeNodeId: "",
    liveActiveBots: [botA],
    liveActiveConnected: true,
    liveActiveAuthExpired: true,
    fallbackHostName: "本机"
)
expect(snapLocal401.allGroups.first?.isAuthError == true, "单机回退 401/403 标记 isAuthError == true")
expect(snapLocal401.allGroups.first?.items.isEmpty == true, "单机回退 401/403 清空 bots")

// 3. 远端节点 401/403 清空旧缓存，普通离线保留旧 bots
let snapRemoteStates = LunaMeshBotTeamAggregator.buildSnapshot(
    nodes: [homeNode, testNode],
    nodeStates: [
        "node-home": LunaMeshNodeRuntimeState(nodeId: "node-home", displayName: "家庭服务器", platform: "macos", isPrimary: true, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 10, bots: [botA], lastSyncedAt: nil, lastError: nil, isAuthError: false),
        "node-test": LunaMeshNodeRuntimeState(nodeId: "node-test", displayName: "测试服务器", platform: "linux", isPrimary: false, isOnline: false, isRefreshing: false, activeEndpointURL: nil, latencyMs: nil, bots: [botB], lastSyncedAt: nil, lastError: "401", isAuthError: true)
    ],
    activeNodeId: "node-home",
    liveActiveBots: [botA],
    liveActiveConnected: true,
    liveActiveAuthExpired: false
)
expect(snapRemoteStates.allGroups.first { $0.nodeId == "node-test" }?.items.isEmpty == true, "远端节点 401/403 清空旧缓存 bots")

let snapRemoteOffline = LunaMeshBotTeamAggregator.buildSnapshot(
    nodes: [homeNode, testNode],
    nodeStates: [
        "node-home": LunaMeshNodeRuntimeState(nodeId: "node-home", displayName: "家庭服务器", platform: "macos", isPrimary: true, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 10, bots: [botA], lastSyncedAt: nil, lastError: nil, isAuthError: false),
        "node-test": LunaMeshNodeRuntimeState(nodeId: "node-test", displayName: "测试服务器", platform: "linux", isPrimary: false, isOnline: false, isRefreshing: false, activeEndpointURL: nil, latencyMs: nil, bots: [botB], lastSyncedAt: nil, lastError: "timeout", isAuthError: false)
    ],
    activeNodeId: "node-home",
    liveActiveBots: [botA],
    liveActiveConnected: true,
    searchQuery: "测试服务器"
)
expect(snapRemoteOffline.allGroups.first { $0.nodeId == "node-test" }?.items.count == 1, "远端节点普通网络离线保留上次已知 bots")
expect(snapRemoteOffline.filteredGroups.count == 1 && snapRemoteOffline.filteredGroups[0].nodeId == "node-test", "按设备名搜索精准命中目标设备")

print("总计失败：\\(failures)")
exit(failures == 0 ? 0 : 1)
"""

let mainOut = tmpDir.appendingPathComponent("main.swift")
let binOut = tmpDir.appendingPathComponent("runner")
try harnessSource.write(to: mainOut, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [aggOut.path, mainOut.path, "-o", binOut.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ FAIL: swiftc 编译 LunaMeshBotTeamAggregator 回归测试失败\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binOut
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
