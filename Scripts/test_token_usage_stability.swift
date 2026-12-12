#!/usr/bin/env swift
import Foundation

// Token 用量统计准确化与防跳数止血回归单测
// 运行方式：swift Scripts/test_token_usage_stability.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// MARK: - 1. 源码接线门禁

let modelsSrc = readSource("Sources/Features/Workbench/LunaTokenUsageModels.swift")
let stabilityExtSrc = readSource("Sources/Features/Workbench/LunaTokenUsageModels+Stability.swift")
let combinedModelsSrc = modelsSrc + "\n" + stabilityExtSrc
let viewSrc = readSource("Sources/Features/Workbench/LunaTokenUsageView.swift")

expect(
    !modelsSrc.contains("mesh.activeNodeId ?? \"active-host\""),
    "门禁1: 彻底消灭 active-host 占位节点硬编码"
)
expect(
    modelsSrc.contains("case ok, nodeId, nodeName, generatedAt, scopeNote, primaryModel, summary, byBot, byModel")
        || (modelsSrc.contains("let nodeId: String?") && modelsSrc.contains("let scopeNote: String?")),
    "门禁2: LunaUsageResponse 解码服务端真实 nodeId / nodeName / scopeNote"
)
expect(
    combinedModelsSrc.contains("netInputTokens") && combinedModelsSrc.contains("netTotalTokens") && combinedModelsSrc.contains("resolvedNetTotalTokens"),
    "门禁3: LunaUsagePeriodStats 支持 netInputTokens / netTotalTokens 并兼容旧服务端回退计算"
)
expect(
    !modelsSrc.contains("target.isActiveNode ? 8 : 4") && modelsSrc.contains("LunaTokenUsageStabilityGuard.nodeFetchTimeout"),
    "门禁4: 非当前主机拉取超时放宽至 8s（统一使用 StabilityGuard 常量）"
)
expect(
    modelsSrc.contains("LunaTokenUsageStabilityGuard.shouldFallbackToNativeUsage("),
    "门禁5: 已有当日伴侣网关有效快照时禁止降级去拉 UTC 旧接口"
)
expect(
    combinedModelsSrc.contains("LunaTokenUsageStabilityGuard.mergeNativeModelBuckets(")
        && !combinedModelsSrc.contains("LunaUsageModelItem(model: mName, todayTokens: tok, weekTokens: tok"),
    "门禁6: 修复原生降级分支把整月模型用量误填进今日/近 7 天的 Bug"
)
expect(
    modelsSrc.contains("LunaTokenUsageStabilityGuard.beijingDayKey(")
        && combinedModelsSrc.contains("LunaTokenUsageStabilityGuard.applySameDayMonotonicPeriod("),
    "门禁7: 统一使用北京时间日历日并接入同日单调不减护栏"
)
expect(
    viewSrc.contains("resolvedNetTotalTokens")
        && viewSrc.contains("shouldHideEstimatedCost")
        && !viewSrc.contains("if case .window(let rem) = resolvedQuota { return (LunaUsageFormat.percent(rem), \"官方剩余配额\") }"),
    "门禁8: 首页大数字版式固定不在官方剩余 % 与今日 Token 间横跳，优先净消耗且订阅制隐藏估算美元"
)

// MARK: - 2. 运行时真实核心逻辑单测（直接编译执行 LunaTokenUsageStabilityGuard.swift）

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-usage-stability-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let harnessCode = """
import Foundation

@main
struct TokenUsageStabilityRunner {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("❌ RUNTIME FAIL: \\(msg)\\n", stderr)
            exit(1)
        }
        print("✅ RUNTIME PASS: \\(msg)")
    }

    static func main() {
        // 1) 消灭 active-host 占位键，一律优先服务端真实 nodeId
        assertTrue(LunaTokenUsageStabilityGuard.isPlaceholderNodeId("active-host"), "识别 active-host 为占位 ID")
        assertTrue(LunaTokenUsageStabilityGuard.isPlaceholderNodeId("  "), "识别空串为占位 ID")
        assertTrue(!LunaTokenUsageStabilityGuard.isPlaceholderNodeId("node-mac-mini-01"), "正常服务端 nodeId 不误判为占位")

        let idFromServer = LunaTokenUsageStabilityGuard.resolveCanonicalNodeId(
            responseNodeId: "srv-mac-mini-real",
            targetNodeId: "active-host",
            baseURL: "https://node-a.example.invalid:46619"
        )
        assertTrue(idFromServer == "srv-mac-mini-real", "优先采用服务端返回的真实 nodeId")

        let idFromTarget = LunaTokenUsageStabilityGuard.resolveCanonicalNodeId(
            responseNodeId: nil,
            targetNodeId: "mesh-node-home",
            baseURL: "https://node-b.example.invalid:46619"
        )
        assertTrue(idFromTarget == "mesh-node-home", "服务端无 nodeId 时回退真实 target.nodeId")

        let idFromURL = LunaTokenUsageStabilityGuard.resolveCanonicalNodeId(
            responseNodeId: nil,
            targetNodeId: "active-host",
            baseURL: "https://node-a.example.invalid:46619/"
        )
        assertTrue(!idFromURL.isEmpty && idFromURL != "active-host" && idFromURL.hasPrefix("host-"), "两端均无真实 ID 时按归一化 URL 生成稳定非占位 ID")

        // 2) 超时放宽至 8s & 已有当日伴侣快照禁止降级 UTC
        assertTrue(LunaTokenUsageStabilityGuard.nodeFetchTimeout >= 8.0, "节点拉取超时已放宽到至少 8 秒")
        assertTrue(
            !LunaTokenUsageStabilityGuard.shouldFallbackToNativeUsage(hasTodayCompanionSnapshot: true),
            "已有当日伴侣网关有效快照时绝不降级去拉 UTC 旧接口"
        )
        assertTrue(
            LunaTokenUsageStabilityGuard.shouldFallbackToNativeUsage(hasTodayCompanionSnapshot: false),
            "无当日伴侣网关快照（纯原版节点/首连）时允许降级原生 /api/usage"
        )

        // 3) 北京时间日历日切日校验（UTC 2026-12-11T16:30:00Z = 北京 2026-12-12 00:30）
        let iso = ISO8601DateFormatter()
        let utcEvening = iso.date(from: "2026-12-11T16:30:00Z")!
        assertTrue(
            LunaTokenUsageStabilityGuard.beijingDayKey(for: utcEvening) == "2026-12-12",
            "UTC 16:30 正确切入北京时间次日 2026-12-12"
        )

        // 4) 净消耗与缓存命中率兼容新旧服务端
        let oldNet = LunaTokenUsageStabilityGuard.resolvedNetTotalTokens(
            input: 6_594_000_000,
            output: 39_300_000,
            cachedInput: 6_237_000_000,
            explicitNetInput: nil,
            explicitNetTotal: nil
        )
        assertTrue(oldNet == 396_300_000, "旧服务端缺省 netTotalTokens 时精准算出 (input - cached) + output")

        let newNet = LunaTokenUsageStabilityGuard.resolvedNetTotalTokens(
            input: 100_000,
            output: 10_000,
            cachedInput: 90_000,
            explicitNetInput: 10_000,
            explicitNetTotal: 20_000
        )
        assertTrue(newNet == 20_000, "新服务端返回 netTotalTokens 时优先采用服务端真值")

        // 5) 同日单调不减护栏（短时缩水不回退，跨日不阻拦）
        let prev = LunaUsagePeriodValues(
            turns: 18,
            inputTokens: 34_600_000,
            outputTokens: 130_000,
            cachedInputTokens: 32_350_000,
            totalTokens: 34_730_000,
            netInputTokens: 2_250_000,
            netTotalTokens: 2_380_000,
            costUsd: 12.5
        )
        let dip = LunaUsagePeriodValues(
            turns: 12,
            inputTokens: 20_000_000,
            outputTokens: 80_000,
            cachedInputTokens: 19_000_000,
            totalTokens: 20_080_000,
            netInputTokens: 1_000_000,
            netTotalTokens: 1_080_000,
            costUsd: 6.2
        )
        let guarded = LunaTokenUsageStabilityGuard.applySameDayMonotonicPeriod(incoming: dip, previous: prev)
        assertTrue(
            guarded.netTotalTokens == 2_380_000 && guarded.totalTokens == 34_730_000 && guarded.turns == 18,
            "同日短时掉数触发单调不减护栏，净消耗/总消耗/轮次不缩水"
        )

        let growth = LunaUsagePeriodValues(
            turns: 20,
            inputTokens: 38_000_000,
            outputTokens: 150_000,
            cachedInputTokens: 35_000_000,
            totalTokens: 38_150_000,
            netInputTokens: 3_000_000,
            netTotalTokens: 3_150_000,
            costUsd: 14.0
        )
        let grown = LunaTokenUsageStabilityGuard.applySameDayMonotonicPeriod(incoming: growth, previous: prev)
        assertTrue(
            grown.netTotalTokens == 3_150_000 && grown.turns == 20,
            "同日正常增长时顺畅更新为新大值"
        )

        // 6) 原生降级模型榜修复：今日严格取今日桶、近 7 天取周桶，绝不把整月塞入今日
        let nativeModels = LunaTokenUsageStabilityGuard.mergeNativeModelBuckets(
            todayBuckets: [
                LunaNativeModelBucketInput(model: "claude-opus", inputTokens: 100_000, outputTokens: 5_000, cachedInputTokens: 90_000, totalTokens: 105_000, turns: 3)
            ],
            weekBuckets: [
                LunaNativeModelBucketInput(model: "claude-opus", inputTokens: 800_000, outputTokens: 40_000, cachedInputTokens: 700_000, totalTokens: 840_000, turns: 25),
                LunaNativeModelBucketInput(model: "gpt-5", inputTokens: 500_000, outputTokens: 20_000, cachedInputTokens: 400_000, totalTokens: 520_000, turns: 10)
            ]
        )
        let claude = nativeModels.first { $0.model == "claude-opus" }
        let gpt = nativeModels.first { $0.model == "gpt-5" }
        assertTrue(
            claude?.todayTokens == 105_000 && claude?.weekTokens == 840_000 && claude?.todayNetTokens == 15_000 && claude?.todayTurns == 3,
            "今日有消耗的模型：today/week/net/turns 各自准确分离"
        )
        assertTrue(
            gpt?.todayTokens == 0 && gpt?.weekTokens == 520_000 && gpt?.todayTurns == 0,
            "本周用过但今日未用的模型：todayTokens 为 0 而非整月/本周值"
        )

        // 7) 订阅制隐藏估算美元规则 + 官方配额保底
        assertTrue(
            LunaTokenUsageStabilityGuard.shouldHideEstimatedCost(isOfficial: true, isSubscriptionWindows: true, isBalanceKind: false),
            "官方订阅窗口制隐藏估算美元"
        )
        assertTrue(
            !LunaTokenUsageStabilityGuard.shouldHideEstimatedCost(isOfficial: false, isSubscriptionWindows: false, isBalanceKind: false),
            "非官方按量通道保留估算美元"
        )
        assertTrue(
            LunaTokenUsageStabilityGuard.shouldPreservePreviousOfficialQuota(incomingHasValidQuota: false, previousHasValidQuota: true),
            "新快照缺失官方配额时保留同日上次有效官方配额"
        )
    }
}
"""

let harnessURL = tempDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)
let guardURL = rootURL.appendingPathComponent("Sources/Features/Workbench/LunaTokenUsageStabilityGuard.swift")
let binURL = tempDir.appendingPathComponent("usage_stability_test_bin")

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", guardURL.path, harnessURL.path, "-o", binURL.path]
let compilePipe = Pipe()
compile.standardError = compilePipe
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    let errText = String(data: compilePipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("❌ 编译 Token 用量防跳数单测失败:\n\(errText)\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
if run.terminationStatus != 0 {
    fputs("❌ 运行时单测失败\n", stderr)
    exit(1)
}

print("\n全部 Token 用量准确化与防跳数单测通过：\(passed) 项门禁 + 全部运行时断言 0 失败")
if failed > 0 { exit(1) }
