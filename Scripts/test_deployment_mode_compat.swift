#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Config/LunaConfigModels.swift 的 LunaDeploymentMode 核心逻辑，
// 并验证双模式默认值、老用户历史 JSON 无损兼容解码、模式切换不丢配置、零技术黑话文案。
// 运行方式：swift Scripts/test_deployment_mode_compat.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Core/Config/LunaConfigModels.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_LUNA_DEPLOYMENT_MODE_CORE"
let endMarker = "// END_LUNA_DEPLOYMENT_MODE_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation

\(coreCode)

// 镜像生产 LunaAPIConfig 的 Codable 与 effectiveRelayBaseURL 关键逻辑用于独立单测
struct TestAPIConfig: Codable, Equatable {
    var deploymentMode: LunaDeploymentMode
    var mausBotURL: String
    var mausBotToken: String
    var relayBaseURL: String
    var relayAPIKey: String
    var relayAPIFormat: String

    init(
        deploymentMode: LunaDeploymentMode = .officialRelay,
        mausBotURL: String = "",
        mausBotToken: String = "",
        relayBaseURL: String = "",
        relayAPIKey: String = "",
        relayAPIFormat: String = "openai"
    ) {
        self.deploymentMode = deploymentMode
        self.mausBotURL = mausBotURL
        self.mausBotToken = mausBotToken
        self.relayBaseURL = relayBaseURL
        self.relayAPIKey = relayAPIKey
        self.relayAPIFormat = relayAPIFormat
    }

    enum CodingKeys: String, CodingKey {
        case deploymentMode, mausBotURL, mausBotToken, relayBaseURL, relayAPIKey, relayAPIFormat
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mausBotURL = (try? c.decodeIfPresent(String.self, forKey: .mausBotURL)) ?? ""
        mausBotToken = (try? c.decodeIfPresent(String.self, forKey: .mausBotToken)) ?? ""
        relayBaseURL = (try? c.decodeIfPresent(String.self, forKey: .relayBaseURL)) ?? ""
        relayAPIKey = (try? c.decodeIfPresent(String.self, forKey: .relayAPIKey)) ?? ""
        relayAPIFormat = (try? c.decodeIfPresent(String.self, forKey: .relayAPIFormat)) ?? "openai"
        if let rawMode = try? c.decodeIfPresent(String.self, forKey: .deploymentMode),
           let parsedMode = LunaDeploymentMode(rawValue: rawMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            deploymentMode = parsedMode
        } else {
            deploymentMode = LunaDeploymentMode.inferred(fromRelayBaseURL: relayBaseURL)
        }
    }

    var effectiveRelayBaseURL: String {
        LunaDeploymentMode.resolveEffectiveRelayBaseURL(mode: deploymentMode, relayBaseURL: relayBaseURL)
    }

    @discardableResult
    mutating func applyDeploymentModeSwitch(to nextMode: LunaDeploymentMode) -> Bool {
        let result = LunaDeploymentMode.transitionRelayConfig(
            previousMode: deploymentMode,
            previousRelayBaseURL: relayBaseURL,
            previousRelayAPIKey: relayAPIKey,
            to: nextMode
        )
        deploymentMode = nextMode
        relayBaseURL = result.relayBaseURL
        relayAPIKey = result.relayAPIKey
        return result.clearedCredential
    }

    var isConfigured: Bool {
        !mausBotURL.isEmpty || !relayBaseURL.isEmpty
    }
}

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

let decoder = JSONDecoder()
let encoder = JSONEncoder()

// 1. 全新安装默认选中官方中转（llmrelay.ai），且不误判为已完成配对
let fresh = TestAPIConfig()
expect("fresh install defaults to officialRelay", fresh.deploymentMode == .officialRelay)
expect("fresh install effectiveRelayBaseURL points to official llmrelay.ai", fresh.effectiveRelayBaseURL == "https://llmrelay.ai")
expect("fresh install keeps isConfigured false so onboarding still shows", !fresh.isConfigured)

// 2. 官方域名识别边界：仅识别根域名 llmrelay.ai，子域名不误判为官方公开中转
expect("recognizes https://llmrelay.ai", LunaDeploymentMode.isOfficialRelayURL("https://llmrelay.ai"))
expect("recognizes https://llmrelay.ai/v1", LunaDeploymentMode.isOfficialRelayURL("https://llmrelay.ai/v1"))
expect("recognizes bare llmrelay.ai", LunaDeploymentMode.isOfficialRelayURL("llmrelay.ai"))
expect("subdomain is NOT treated as official root", !LunaDeploymentMode.isOfficialRelayURL("https://private.llmrelay.ai"))
expect("private corp relay is NOT official", !LunaDeploymentMode.isOfficialRelayURL("https://relay.acme-corp.com"))
expect("empty url is NOT official url", !LunaDeploymentMode.isOfficialRelayURL(""))

// 3. 老用户兼容：旧版 JSON 无 deploymentMode 且未填 relayBaseURL -> 默认官方中转，原有网关原样保留
let legacyNoRelayJSON = #"{"mausBotURL":"https://my-mac.example.com","mausBotToken":"tok-123"}"#
let decodedLegacyNoRelay = try! decoder.decode(TestAPIConfig.self, from: Data(legacyNoRelayJSON.utf8))
expect("legacy no-relay decodes as officialRelay", decodedLegacyNoRelay.deploymentMode == .officialRelay)
expect("legacy no-relay preserves mausBotURL", decodedLegacyNoRelay.mausBotURL == "https://my-mac.example.com")
expect("legacy no-relay preserves mausBotToken", decodedLegacyNoRelay.mausBotToken == "tok-123")
expect("legacy no-relay resolves effectiveRelayBaseURL to llmrelay.ai", decodedLegacyNoRelay.effectiveRelayBaseURL == "https://llmrelay.ai")

// 4. 老用户兼容：旧版 JSON 无 deploymentMode 但已有私有中转 -> 自动推断为 privateDeployment 且原样保留
let legacyPrivateJSON = #"{"mausBotURL":"https://corp-gateway.example.com","relayBaseURL":"https://corp-relay.example.com","relayAPIKey":"key-priv"}"#
let decodedLegacyPrivate = try! decoder.decode(TestAPIConfig.self, from: Data(legacyPrivateJSON.utf8))
expect("legacy private relay infers privateDeployment", decodedLegacyPrivate.deploymentMode == .privateDeployment)
expect("legacy private relay preserves relayBaseURL", decodedLegacyPrivate.relayBaseURL == "https://corp-relay.example.com")
expect("legacy private relay effectiveRelayBaseURL stays private", decodedLegacyPrivate.effectiveRelayBaseURL == "https://corp-relay.example.com")
expect("legacy private relay preserves mausBotURL", decodedLegacyPrivate.mausBotURL == "https://corp-gateway.example.com")

// 5. 老用户兼容：旧版 JSON 无 deploymentMode 且 relayBaseURL 为 https://llmrelay.ai -> 自动识别为 officialRelay
let legacyOfficialJSON = #"{"mausBotURL":"https://my-mac.example.com","relayBaseURL":"https://llmrelay.ai"}"#
let decodedLegacyOfficial = try! decoder.decode(TestAPIConfig.self, from: Data(legacyOfficialJSON.utf8))
expect("legacy official relay infers officialRelay", decodedLegacyOfficial.deploymentMode == .officialRelay)
expect("legacy official relay effectiveRelayBaseURL is llmrelay.ai", decodedLegacyOfficial.effectiveRelayBaseURL == "https://llmrelay.ai")

// 6. 新版显式编码与解码往返一致
let explicitPrivate = TestAPIConfig(deploymentMode: .privateDeployment, mausBotURL: "https://gw.example.com", relayBaseURL: "")
let encodedData = try! encoder.encode(explicitPrivate)
let roundTripped = try! decoder.decode(TestAPIConfig.self, from: encodedData)
expect("explicit privateDeployment survives encode/decode even when relayBaseURL empty", roundTripped.deploymentMode == .privateDeployment)
expect("privateDeployment with empty relayBaseURL does not silently fallback to official", roundTripped.effectiveRelayBaseURL.isEmpty)

// 7. P1-1 回归：私有模式 + 官方地址必须返回空串，且 官方→私有→官方→私有 往返切换后绝不残留官方地址
let privateWithOfficialRoot = TestAPIConfig(deploymentMode: .privateDeployment, relayBaseURL: "https://llmrelay.ai")
expect("P1-1: private mode + https://llmrelay.ai => effectiveRelayBaseURL empty", privateWithOfficialRoot.effectiveRelayBaseURL.isEmpty)
let privateWithOfficialPath = TestAPIConfig(deploymentMode: .privateDeployment, relayBaseURL: "https://llmrelay.ai/v1")
expect("P1-1: private mode + https://llmrelay.ai/v1 => effectiveRelayBaseURL empty", privateWithOfficialPath.effectiveRelayBaseURL.isEmpty)
let privateWithBareOfficial = TestAPIConfig(deploymentMode: .privateDeployment, relayBaseURL: "llmrelay.ai")
expect("P1-1: private mode + bare llmrelay.ai => effectiveRelayBaseURL empty", privateWithBareOfficial.effectiveRelayBaseURL.isEmpty)

var roundTripSwitch = TestAPIConfig(deploymentMode: .officialRelay, relayBaseURL: "", relayAPIKey: "sk-official-demo")
_ = roundTripSwitch.applyDeploymentModeSwitch(to: .privateDeployment)
_ = roundTripSwitch.applyDeploymentModeSwitch(to: .officialRelay)
expect("P1-1: switching back to official writes official URL", roundTripSwitch.relayBaseURL == "https://llmrelay.ai")
_ = roundTripSwitch.applyDeploymentModeSwitch(to: .privateDeployment)
expect("P1-1: official->private->official->private clears stored official URL", roundTripSwitch.relayBaseURL.isEmpty)
expect("P1-1: official->private->official->private effectiveRelayBaseURL is empty", roundTripSwitch.effectiveRelayBaseURL.isEmpty)

let officialWithStalePrivate = TestAPIConfig(deploymentMode: .officialRelay, relayBaseURL: "https://corp-relay.example.com")
expect("P1-1: official mode with stale private URL still resolves to official", officialWithStalePrivate.effectiveRelayBaseURL == "https://llmrelay.ai")

// 8. P1-2 回归：切换部署模式或中转域名变更时必须清空/隔离 relayAPIKey，确保私有口令绝不发往官方域名
var privateLegacyUser = TestAPIConfig(
    deploymentMode: .privateDeployment,
    mausBotURL: "https://corp-gw.example.com",
    relayBaseURL: "https://corp-relay.example.com",
    relayAPIKey: "sk-private-secret"
)
let clearedOnToOfficial = privateLegacyUser.applyDeploymentModeSwitch(to: .officialRelay)
expect("P1-2: private->official flags credential clear", clearedOnToOfficial)
expect("P1-2: private->official clears private relayAPIKey", privateLegacyUser.relayAPIKey.isEmpty)
expect("P1-2: private->official points to official llmrelay.ai", privateLegacyUser.effectiveRelayBaseURL == "https://llmrelay.ai")
expect("P1-2: private->official preserves mausBotURL", privateLegacyUser.mausBotURL == "https://corp-gw.example.com")

// 引导页老用户切到官方保存场景（shouldClearRelayCredential 判定）
expect(
    "P1-2: onboarding private->official requires clearing relay credential",
    LunaDeploymentMode.shouldClearRelayCredential(
        previousMode: .privateDeployment,
        previousEffectiveRelayURL: "https://corp-relay.example.com",
        nextMode: .officialRelay,
        nextEffectiveRelayURL: "https://llmrelay.ai"
    )
)
expect(
    "P1-2: official->private requires clearing relay credential",
    LunaDeploymentMode.shouldClearRelayCredential(
        previousMode: .officialRelay,
        previousEffectiveRelayURL: "https://llmrelay.ai",
        nextMode: .privateDeployment,
        nextEffectiveRelayURL: "https://corp-relay.example.com"
    )
)
expect(
    "P1-2: private host A -> private host B requires clearing relay credential",
    LunaDeploymentMode.shouldClearRelayCredential(
        previousMode: .privateDeployment,
        previousEffectiveRelayURL: "https://relay-a.example.com",
        nextMode: .privateDeployment,
        nextEffectiveRelayURL: "https://relay-b.example.com"
    )
)
expect(
    "P1-2: same private host preserves existing relay credential",
    !LunaDeploymentMode.shouldClearRelayCredential(
        previousMode: .privateDeployment,
        previousEffectiveRelayURL: "https://corp-relay.example.com",
        nextMode: .privateDeployment,
        nextEffectiveRelayURL: "https://corp-relay.example.com/v1"
    )
)
expect(
    "P1-2: same official mode (empty -> https://llmrelay.ai) preserves official credential",
    !LunaDeploymentMode.shouldClearRelayCredential(
        previousMode: .officialRelay,
        previousEffectiveRelayURL: "https://llmrelay.ai",
        nextMode: .officialRelay,
        nextEffectiveRelayURL: "https://llmrelay.ai"
    )
)

// 9. apple-pm-ux v2 人话文案检查：不含技术黑话
let forbiddenJargon = ["API", "Token", "Webhook", "Endpoint", "Payload", "JSON", "HTTP", "BaseURL", "Daemon", "Runtime"]
for mode in LunaDeploymentMode.allCases {
    let combined = "\\(mode.title) \\(mode.fullTitle) \\(mode.shortDescription) \\(mode.badgeText)"
    expect("mode [\\(mode.rawValue)] copy non-empty", !mode.title.isEmpty && !mode.shortDescription.isEmpty)
    for term in forbiddenJargon {
        expect("mode [\\(mode.rawValue)] has no jargon '\\(term)'", !combined.localizedCaseInsensitiveContains(term), "found \\(term) in \\(combined)")
    }
}

print("\\nSummary: \\(passed) passed, \\(failed) failed")
exit(failed == 0 ? 0 : 1)
"""

let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_deployment_mode_compat_\(UUID().uuidString).swift")
try harnessCode.write(to: tmpURL, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmpURL) }

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", tmpURL.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
