#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Network/LunaEndpointRouter.swift 的核心逻辑，
// 验证 luna-pair-v3 四格式解析、回环过滤、HTTPS 边界、双通道竞速选路（600ms LAN 优先 + envId 防误连）与 11 项人话报错映射。
// 运行方式：swift Scripts/test_onboarding_pair_v3.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Core/Network/LunaEndpointRouter.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_LUNA_PAIR_V3_CORE"
let endMarker = "// END_LUNA_PAIR_V3_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import CryptoKit
import Foundation
import Security

\(coreCode)

var passed = 0
var failed = 0

func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)] \\(detail)\\n", stderr)
        failed += 1
    }
}

// 1. 生成并解析 luna-pair-v3（自动过滤 127.0.0.1，公网拒绝 http://）
let futureExp = Date().timeIntervalSince1970 + 300
let builtURL = LunaPairPayloadParser.buildV3PairURL(
    pairCode: "omb_pair_test_secret_43chars_abcdefghijklmnopq",
    expiresAtEpochSeconds: futureExp,
    envId: "env-mac-001",
    hostName: "Studio Mac",
    endpoints: [
        LunaPairEndpointSpec(kind: .lan, url: "http://127.0.0.1:8799", priority: 1),
        LunaPairEndpointSpec(kind: .lan, url: "http://10.0.1.25:8799", priority: 10),
        LunaPairEndpointSpec(kind: .bonjour, url: "http://studio-mac.local:8799", priority: 20),
        LunaPairEndpointSpec(kind: .tailnet, url: "http://insecure.ts.net", priority: 25),
        LunaPairEndpointSpec(kind: .tailnet, url: "https://studio-mac.tailnet.ts.net", priority: 30),
        LunaPairEndpointSpec(kind: .tunnel, url: "https://c-demo.openmausbot.app", priority: 40)
    ],
    e2eePubKey: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
    e2eeRoomId: "abcdef0123456789"
)
expect("v3 build URL succeeds", builtURL != nil && builtURL!.hasPrefix("luna-agent://pair?v=3&d="))
expect("v3 URL never contains 127.0.0.1", !(builtURL ?? "").contains("127.0.0.1"))

if let url = builtURL, let parsed = LunaPairPayloadParser.parse(raw: url) {
    expect("v3 format recognized", parsed.format == .lunaPairV3)
    expect("v3 requires one-time redemption", parsed.requiresOneTimeRedemption)
    expect("v3 pairCode matches", parsed.pairCode == "omb_pair_test_secret_43chars_abcdefghijklmnopq")
    expect("v3 envId matches", parsed.envId == "env-mac-001")
    expect("v3 hostName matches", parsed.hostName == "Studio Mac")
    expect("v3 not expired", !parsed.isExpired())
    expect("v3 filtered loopback and insecure public http", parsed.endpoints.count == 4, "got \\(parsed.endpoints.count)")
    expect("v3 endpoints sorted by priority", parsed.endpoints.map(\\.kind) == [.lan, .bonjour, .tailnet, .tunnel])
    expect("v3 e2ee pub preserved", parsed.e2eePubKey == "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
} else {
    expect("v3 parse succeeds", false)
}

// 2. 过期二维码校验
let expiredURL = LunaPairPayloadParser.buildV3PairURL(
    pairCode: "omb_pair_expired_code",
    expiresAtEpochSeconds: Date().timeIntervalSince1970 - 60,
    envId: "env-mac-001",
    hostName: "Studio Mac",
    endpoints: [LunaPairEndpointSpec(kind: .lan, url: "http://10.0.1.25:8799")]
)!
let parsedExpired = LunaPairPayloadParser.parse(raw: expiredURL)
expect("v3 expired payload detected", parsedExpired?.isExpired() == true)

// 3. 解析上游官方 openmausbot://pair?...
let ombURL = "openmausbot://pair?address=http://10.0.1.25:8799&endpoints=https://c-demo.openmausbot.app&token=omb_pair_official_code_123&envId=env-omb-1&host=WorkMac"
if let parsedOmb = LunaPairPayloadParser.parse(raw: ombURL) {
    expect("openmausbot format recognized", parsedOmb.format == .openMausBotNative)
    expect("openmausbot one-time token", parsedOmb.pairCode == "omb_pair_official_code_123")
    expect("openmausbot multi-endpoints parsed", parsedOmb.endpoints.count == 2)
    expect("openmausbot envId parsed", parsedOmb.envId == "env-omb-1")
} else {
    expect("openmausbot parse succeeds", false)
}

// 4. 兼容旧 luna-unified-pair v2 JSON
let v2JSON = #"{"v":2,"type":"luna-unified-pair","mausBotURL":"https://agent.example.com","mausBotToken":"legacy-token-abc","relayBaseURL":"https://relay.example.com"}"#
if let parsedV2 = LunaPairPayloadParser.parse(raw: v2JSON) {
    expect("v2 format recognized", parsedV2.format == .lunaUnifiedV2)
    expect("v2 does not require one-time redemption", !parsedV2.requiresOneTimeRedemption)
    expect("v2 legacy token preserved", parsedV2.legacyToken == "legacy-token-abc")
    expect("v2 endpoint url preserved", parsedV2.endpoints.first?.url == "https://agent.example.com")
} else {
    expect("v2 parse succeeds", false)
}

// 5. 兼容旧 luna-multica-pair v1 URL
let v1URL = "luna://pair?server=https://legacy.example.com&token=old-v1-token&host=LegacyHost"
if let parsedV1 = LunaPairPayloadParser.parse(raw: v1URL) {
    expect("v1 format recognized", parsedV1.format == .lunaMulticaV1)
    expect("v1 token preserved", parsedV1.legacyToken == "old-v1-token")
    expect("v1 endpoint preserved", parsedV1.endpoints.first?.url == "https://legacy.example.com")
} else {
    expect("v1 parse succeeds", false)
}

// 6. 非 Luna 二维码拒绝识别
expect("random url rejected", LunaPairPayloadParser.parse(raw: "https://weixin.qq.com/r/demo") == nil)
expect("plain text rejected", LunaPairPayloadParser.parse(raw: "hello world") == nil)

// 7. 双通道竞速选路：600ms 内 LAN 绝对优先
let lanEp = LunaPairEndpointSpec(kind: .lan, url: "http://10.0.1.25:8799", priority: 10)
let tunnelEp = LunaPairEndpointSpec(kind: .tunnel, url: "https://c-demo.openmausbot.app", priority: 40)

let fastLanWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: tunnelEp, reachable: true, latencyMs: 80, returnedEnvId: "env-1"),
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 120, returnedEnvId: "env-1")
    ],
    expectedEnvId: "env-1"
)
expect("race prefers LAN within 600ms even if tunnel slightly faster", fastLanWinner?.endpoint.kind == .lan)

// 8. LAN 超过 600ms 或不可达时自动取胜出的 HTTPS 通道
let slowLanWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 750, returnedEnvId: "env-1"),
        LunaEndpointProbeOutcome(endpoint: tunnelEp, reachable: true, latencyMs: 180, returnedEnvId: "env-1")
    ],
    expectedEnvId: "env-1"
)
expect("race falls back to HTTPS when LAN > 600ms", slowLanWinner?.endpoint.kind == .tunnel)

// 9. envId 校验防同局域网误连其他主机
let envMismatchWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 15, returnedEnvId: "wrong-host-env"),
        LunaEndpointProbeOutcome(endpoint: tunnelEp, reachable: true, latencyMs: 150, returnedEnvId: "env-1")
    ],
    expectedEnvId: "env-1"
)
expect("race rejects mismatched envId on LAN and picks matching tunnel", envMismatchWinner?.endpoint.kind == .tunnel)

// 9.5 严格校验：期望 envId 非空时，不报 envId（nil 或空串）的局域网主机不得战胜身份正确的 HTTPS 隧道
let missingEnvWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 12, returnedEnvId: nil),
        LunaEndpointProbeOutcome(endpoint: tunnelEp, reachable: true, latencyMs: 180, returnedEnvId: "env-1")
    ],
    expectedEnvId: "env-1"
)
expect("race rejects LAN host with nil envId and picks verified HTTPS tunnel", missingEnvWinner?.endpoint.kind == .tunnel)

let blankEnvWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 10, returnedEnvId: "   "),
        LunaEndpointProbeOutcome(endpoint: tunnelEp, reachable: true, latencyMs: 190, returnedEnvId: "env-1")
    ],
    expectedEnvId: "env-1"
)
expect("race rejects LAN host with blank envId and picks verified HTTPS tunnel", blankEnvWinner?.endpoint.kind == .tunnel)

let onlyUnverifiedLanWinner = LunaEndpointRaceSelector.selectWinner(
    from: [
        LunaEndpointProbeOutcome(endpoint: lanEp, reachable: true, latencyMs: 10, returnedEnvId: nil)
    ],
    expectedEnvId: "env-1"
)
expect("race returns nil when expectedEnvId is set and only unverified host responds", onlyUnverifiedLanWinner == nil)

// 10. 11 大高频报错词典全覆盖 + 零技术黑话/零 HTTP 状态码校验
let forbiddenTerms = ["HTTP", "401", "403", "404", "500", "Token", "Relay", "MausBot", "SSE", "WebSocket", "JSON", "Payload", "Loopback", "127.0.0.1", "NSURLError"]
expect("error catalog has all 11 kinds", LunaUserFacingError.Kind.allCases.count == 11)
for kind in LunaUserFacingError.Kind.allCases {
    let err = LunaErrorCatalog.error(for: kind)
    let combined = "\\(err.title) \\(err.detail) \\(err.primaryButtonTitle) \\(err.secondaryButtonTitle)"
    expect("error [\\(kind.rawValue)] non-empty copy", !err.title.isEmpty && !err.detail.isEmpty && !err.primaryButtonTitle.isEmpty)
    for term in forbiddenTerms {
        expect("error [\\(kind.rawValue)] has no jargon '\\(term)'", !combined.localizedCaseInsensitiveContains(term), "found \\(term) in \\(combined)")
    }
}

// 11. 底层错误映射校验
expect("401 maps to authExpired", LunaErrorCatalog.map(statusCode: 401).kind == .authExpired)
expect("410 maps to expiredQR", LunaErrorCatalog.map(statusCode: 410).kind == .expiredQR)
expect("502 midChat maps to midChatDisconnected", LunaErrorCatalog.map(statusCode: 502, isMidChat: true).kind == .midChatDisconnected)
expect("notConnectedToInternet maps to noInternet", LunaErrorCatalog.map(urlErrorCode: .notConnectedToInternet).kind == .noInternet)
expect("cellular only with local endpoints maps to differentNetwork", LunaErrorCatalog.map(urlErrorCode: .timedOut, hasOnlyLocalEndpoints: true, isOnCellularOnly: true).kind == .differentNetwork)
expect("local network EHOSTUNREACH maps to localNetworkDenied", LunaErrorCatalog.map(posixErrorCode: 65, hasOnlyLocalEndpoints: true, isOnCellularOnly: false).kind == .localNetworkDenied)

// 12. 新用户首次对话快捷卡、未配模型拦截与休眠/5G 断连提示校验
expect("starter prompts has 4 items", LunaNewUserChatGuidance.defaultStarterPrompts.count == 4)
expect("detects unconfigured model English error", LunaNewUserChatGuidance.isUnconfiguredModelError("Error: no provider configured / missing API key"))
expect("detects unconfigured model Chinese error", LunaNewUserChatGuidance.isUnconfiguredModelError("尚未配置模型，请先激活"))
expect("does not misclassify normal network timeout as unconfigured model", !LunaNewUserChatGuidance.isUnconfiguredModelError("request timed out"))
let reconnectingBanner = LunaNewUserChatGuidance.connectionBannerCopy(isConfigured: true, isConnected: false, isReconnecting: true, isSwitchingRoute: false, isOnCellularOnly: false, hasNetworkPath: true, activeNetworkHint: nil)
expect("reconnecting shows Mac sleep / remote switch hint", reconnectingBanner?.text.contains("休眠") == true)
let healthyBanner = LunaNewUserChatGuidance.connectionBannerCopy(isConfigured: true, isConnected: true, isReconnecting: false, isSwitchingRoute: false, isOnCellularOnly: false, hasNetworkPath: true, activeNetworkHint: nil)
expect("healthy connection shows no banner", healthyBanner == nil)

print("\\nSummary: \\(passed) passed, \\(failed) failed")
exit(failed == 0 ? 0 : 1)
"""

let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_onboarding_pair_v3_\(UUID().uuidString).swift")
try harnessCode.write(to: tmpURL, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmpURL) }

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", tmpURL.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
