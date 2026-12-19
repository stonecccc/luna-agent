#!/usr/bin/env swift
import Foundation

// 真实编译并执行 LunaMeshBotTeamAggregator.swift（非字符串 grep），验证：
// 1. 活跃节点 liveActiveAuthExpired == true 时强制清空 resolvedBots = [] 并标记 isAuthError / 离线
// 2. 单机回退路径 liveActiveAuthExpired == true 时同样清空 bots
// 3. 远端节点 runtime.isAuthError == true 时严禁展示旧缓存 bots
// 4. 远端节点普通离线保留上次已知 bots 并标记离线；搜索与设备筛选行为准确

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let aggregatorPath = root.appendingPathComponent("Sources/Stores/LunaMeshBotTeamAggregator.swift").path
let dedupPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaMeshNodeDeduplicator.swift").path
let identityPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaMeshNodeIdentityPolicy.swift").path
let meshModelsPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaMeshModels.swift").path
let secureURLPath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaSecureURLPolicy.swift").path
let endpointCorePath = root.appendingPathComponent("Packages/LunaCore/Sources/LunaConnectKit/LunaEndpointRouterCore.swift").path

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

public struct LunaMeshNodeEndpoint: Equatable, Hashable, Sendable {
    public var kindRaw: String
    public var url: String
    public var priority: Int
    public var certFingerprint: String?
    public init(kindRaw: String, url: String, priority: Int, certFingerprint: String? = nil) {
        self.kindRaw = kindRaw; self.url = url; self.priority = priority; self.certFingerprint = certFingerprint
    }
}

public enum LunaSPKIFingerprintVerifier {
    public static func normalizedValidFingerprint(_ raw: String?) -> String? {
        let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return s.count == 64 ? s : nil
    }
}

public struct LunaMeshNodeProfile: Equatable, Sendable {
    public var nodeId: String
    public var displayName: String
    public var platform: String
    public var isLocalHost: Bool = false
    public var isPrimary: Bool
    public var serverEnvironmentId: String = ""
    public var certFingerprint: String = ""
    public var endpoints: [LunaMeshNodeEndpoint] = []
    public var relayNodePath: String? = nil
    public var lastSeenAt: Date? = nil
    public var isEnabled: Bool
    public static func isLoopbackHost(_ host: String) -> Bool { ["127.0.0.1", "localhost", "::1"].contains(host.lowercased()) }
    public static func isAllowedEndpointURL(_ raw: String, kindRaw: String) -> Bool {
        guard let u = URL(string: raw), let h = u.host, !isLoopbackHost(h) else { return false }
        return u.scheme == "https" || u.scheme == "http"
    }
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

// 4. 3 个重复 Mac mini 节点 + 家庭服务器 + 测试服务器 => 严格去重为 3 组，Mac mini 机器人零重复
let dupMac1 = LunaMeshNodeProfile(nodeId: "legacy-primary", displayName: "我的电脑", platform: "macos", isLocalHost: false, isPrimary: true, serverEnvironmentId: "env-mac-mini", certFingerprint: "", endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini9", priority: 40)], relayNodePath: "https://relay.llmrelay.ai/n/ln_macmini9", lastSeenAt: Date(timeIntervalSince1970: 100), isEnabled: true)
let dupMac2 = LunaMeshNodeProfile(nodeId: "env-mac-mini", displayName: "Mac mini", platform: "macos", isLocalHost: false, isPrimary: false, serverEnvironmentId: "env-mac-mini", certFingerprint: "", endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini9", priority: 40)], relayNodePath: "https://relay.llmrelay.ai/n/ln_macmini9", lastSeenAt: Date(timeIntervalSince1970: 200), isEnabled: true)
let dupMac3 = LunaMeshNodeProfile(nodeId: "node-deadbeef1234", displayName: "mbp", platform: "server", isLocalHost: false, isPrimary: false, serverEnvironmentId: "", certFingerprint: "", endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_macmini9", priority: 40)], relayNodePath: nil, lastSeenAt: Date(timeIntervalSince1970: 150), isEnabled: true)
let realHome = LunaMeshNodeProfile(nodeId: "srv-home-1", displayName: "家庭服务器", platform: "linux", isLocalHost: false, isPrimary: false, serverEnvironmentId: "env-home-1", certFingerprint: "", endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_homesrv9", priority: 40)], relayNodePath: "https://relay.llmrelay.ai/n/ln_homesrv9", lastSeenAt: Date(timeIntervalSince1970: 300), isEnabled: true)
let realTest = LunaMeshNodeProfile(nodeId: "srv-test-1", displayName: "测试服务器", platform: "linux", isLocalHost: false, isPrimary: false, serverEnvironmentId: "env-test-1", certFingerprint: "", endpoints: [LunaMeshNodeEndpoint(kindRaw: "public", url: "https://relay.llmrelay.ai/n/ln_testsrv9", priority: 40)], relayNodePath: "https://relay.llmrelay.ai/n/ln_testsrv9", lastSeenAt: Date(timeIntervalSince1970: 300), isEnabled: true)
let botC = LunaMausBot(id: "b3", name: "星垣", roleSummary: "家庭", modelDisplayText: "m", chiefOfStaff: false, isWorking: false)
let snapDedup = LunaMeshBotTeamAggregator.buildSnapshot(
    nodes: [dupMac1, dupMac2, dupMac3, realHome, realTest],
    nodeStates: [
        "env-mac-mini": LunaMeshNodeRuntimeState(nodeId: "env-mac-mini", displayName: "Mac mini", platform: "macos", isPrimary: true, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 8, bots: [botA], lastSyncedAt: nil, lastError: nil, isAuthError: false),
        "srv-home-1": LunaMeshNodeRuntimeState(nodeId: "srv-home-1", displayName: "家庭服务器", platform: "linux", isPrimary: false, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 12, bots: [botC], lastSyncedAt: nil, lastError: nil, isAuthError: false),
        "srv-test-1": LunaMeshNodeRuntimeState(nodeId: "srv-test-1", displayName: "测试服务器", platform: "linux", isPrimary: false, isOnline: true, isRefreshing: false, activeEndpointURL: nil, latencyMs: 15, bots: [botB], lastSyncedAt: nil, lastError: nil, isAuthError: false)
    ],
    activeNodeId: "legacy-primary",
    liveActiveBots: [botA],
    liveActiveConnected: true,
    liveActiveAuthExpired: false
)
expect(snapDedup.allGroups.count == 3, "3 个重复 Mac mini 严格折叠为 1 台，总共 3 台真实设备")
expect(snapDedup.totalBotCount == 3, "总机器人数为 3（绝不因重复节点变成 5 或 7）")
expect(snapDedup.allGroups.first(where: { $0.displayName == "Mac mini" })?.isCurrentActive == true, "活跃节点从旧 legacy-primary 自动重映射到规范 env-mac-mini")
expect(snapDedup.allGroups.first(where: { $0.displayName == "家庭服务器" })?.items.first?.bot.name == "星垣", "家庭服务器机器人精准归属到家庭服务器")

print("总计失败：\\(failures)")
exit(failures == 0 ? 0 : 1)
"""

let mainOut = tmpDir.appendingPathComponent("main.swift")
let binOut = tmpDir.appendingPathComponent("runner")
try harnessSource.write(to: mainOut, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [aggOut.path, dedupPath, identityPath, mainOut.path, "-o", binOut.path]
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
