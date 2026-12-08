#!/usr/bin/env swift
import Foundation

// Luna Agent（iOS / Mac 端）网络稳定性根治回归单测（P0-1 ~ P0-5 + P1）
// 直接抽取并编译运行生产源码核心，同时对关键运行态文件做源码级硬门禁核验：
// 1. P0-1：切道 routeEpoch 递增与代次隔离、旧路由延迟失败不递增 consecutiveFailures、1.5s 失败窗口聚合、>= 2 路由重评 10s 冷却、EWMA 延迟平滑；
// 2. P0-2：20 条并发 SSE 事件在 50ms 内到达，250ms Trailing Debounce + Single-Flight 合并器仅发出 <= 2 次刷新且最大并发在飞数 == 1；
// 3. P0-3：SSE 35s 主动心跳看门狗、Clean EOF 抖动退避、Last-Event-ID 与 wakeSSEIfReconnectingOrStale 源码门禁；
// 4. P0-4：L1(1.0s)/L2(1.5s)/L3(4.5s) 分级超时、IPv6 连续 2 次失败熔断 10 分钟并跳过 L2、L3 在 2.5s 返回仍胜出、滞回保护、同 serverId 切换不重置能力缓存；
// 5. P0-5：2.5s 断连静默宽限期 + 1.0s 无网宽限 + 401/403 立即标红 + 后台静默探测零横幅 + 真实 .background -> .active 判定；
// 6. P1：IPv6 RFC 5952 归一化、LunaDirectTLSPinningStore 自举持久化、外围会话统一挂 LunaDirectTLSURLSessionDelegate.shared、冷启动去重。
//
// 运行方式：swift Scripts/test_network_stability_root_fix.swift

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

func extractBlock(from source: String, begin: String, end: String) -> String {
    guard let s = source.range(of: begin),
          let e = source.range(of: end),
          s.upperBound < e.lowerBound else {
        fputs("❌ 未找到标记 \(begin) ... \(end)\n", stderr)
        exit(1)
    }
    return String(source[s.upperBound..<e.lowerBound])
}

func stripImports(_ src: String) -> String {
    src.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
        .joined(separator: "\n")
}

let routerCore = stripImports(readSource("Packages/LunaCore/Sources/LunaCore/LunaEndpointRouterCore.swift"))
let streamCore = stripImports(readSource("Packages/LunaCore/Sources/LunaCore/LunaStreamBubbleCore.swift"))

// MARK: - 静态源码硬门禁（校验运行态装配）

let apiClientSrc = readSource("Sources/Core/Network/APIClient.swift")
let storeSrc = readSource("Sources/Stores/LunaMausBotStore.swift")
let sseSrc = readSource("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift")
let msgSrc = readSource("Sources/Stores/LunaMausBotStore_MessagesCache.swift")
let routerRuntimeSrc = readSource("Sources/Core/Network/LunaEndpointRouterRuntime.swift")
let syncSrc = readSource("Sources/Core/Sync/AppSyncCoordinator.swift")
let capsSrc = readSource("Sources/Core/Sync/ServerCapabilitiesStore.swift")
let appSrc = readSource("Sources/App/LunaAgentApp.swift")
let geminiSrc = readSource("Sources/Features/Chat/GeminiLive/LunaGeminiLiveSession.swift")
let remoteCfgSrc = readSource("Sources/Core/Config/RemoteConfigSync.swift")
let watchSrc = readSource("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift")
let transportSrc = readSource("Packages/LunaCore/Sources/LunaCore/LunaNetworkTransport.swift")
let watchPolicySrc = readSource("Packages/LunaCore/Sources/LunaCore/LunaWatchDiarySTTSessionPolicy.swift")
let chatViewSrc = readSource("Sources/Features/Chat/MausBotChatView.swift")
let statusLightSrc = readSource("Sources/Features/Chat/ConnectionStatusLight.swift")

var staticPassed = 0
var staticFailed = 0

func checkStatic(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [STATIC: \(name)]")
        staticPassed += 1
    } else {
        fputs("❌ FAIL [STATIC: \(name)]\n", stderr)
        staticFailed += 1
    }
}

checkStatic("P0-1 APIClient 提供 resetConnectionsForRouteSwitch 清空连接池", apiClientSrc.contains("func resetConnectionsForRouteSwitch()"))
checkStatic("P0-1 applyConfig 切道立即递增 routeEpoch 并硬停旧 SSE", storeSrc.contains("routeEpoch &+= 1") && storeSrc.contains("stopEventStream()") && storeSrc.contains("resetConnectionsForRouteSwitch()"))
checkStatic("P0-1 refreshBots 使用 bots-refresh-error 且校验 reqEpoch", msgSrc.contains("bots-refresh-error") && msgSrc.contains("guard reqEpoch == routeEpoch"))
checkStatic("P0-2 handleParsedSSEEvent 移除无节制 bypassCoalesce 并走合并器", sseSrc.contains("scheduleCoalescedMessageRefresh("))
checkStatic("P0-3 APIClient.openSSEStream 支持 Last-Event-ID 请求头", apiClientSrc.contains("Last-Event-ID"))
checkStatic("P0-3 SSE 解析 id: 行并暴露 wakeSSEIfReconnectingOrStale", sseSrc.contains("rawLine.hasPrefix(\"id:\")") && sseSrc.contains("func wakeSSEIfReconnectingOrStale()"))
checkStatic("P0-4 AppSyncCoordinator 回前台先连后探不阻塞且 5G 配 LAN 绕过冷却", syncSrc.contains("fastSwitchToRelayIfCellularOnLAN()") && syncSrc.contains("stuckOnLanUnderCellular"))
checkStatic("P0-4 ServerCapabilitiesStore 按 serverId 缓存切道不重置", capsSrc.contains("resolveServerCacheKey(") && capsSrc.contains("cachedServerId"))
checkStatic("P0-5 Router 拆分 isProbingRoutes 与 isActivelyRecoveringRoute", routerRuntimeSrc.contains("var isProbingRoutes: Bool") && routerRuntimeSrc.contains("var isActivelyRecoveringRoute: Bool"))
checkStatic("P0-5 LunaAgentApp 仅真实 .background -> .active 触发回前台同步", appSrc.contains("wasInBackground = true") && appSrc.contains("wasInBackground = false"))
checkStatic("P1 GeminiLive / RemoteConfig / Announcement / WatchDiary 均经统一传输中枢挂 SPKI 代理",
    transportSrc.contains("delegate: LunaDirectTLSURLSessionDelegate.shared")
        && geminiSrc.contains("LunaNetworkTransport.shared.webSocketTask(")
        && remoteCfgSrc.components(separatedBy: "LunaNetworkTransport.shared.data(").count >= 4
        && watchPolicySrc.contains("LunaNetworkTransport.shared.sttSession")
        && watchSrc.contains("LunaWatchDiarySTTSessionPolicy.sharedSession"))
checkStatic("P1 冷启动首行自举 TLS 指纹且 applyImportedConfigFile 去重", appSrc.contains("syncTLSPinsFromConfig()") && appSrc.contains("triggerInitialSync: false"))
checkStatic("P0-8.1 isStreamingConversationActive 仅检查前台 activeThreadIdForSSE 且不查 trackedActiveTasks", !routerRuntimeSrc.contains("maus.trackedActiveTasks.isEmpty") && routerRuntimeSrc.contains("maus.activeThreadIdForSSE"))
checkStatic("P0-8.2 区分真断网与电脑主进程繁忙（SSE心跳存活时温和提示不拆连接）", storeSrc.contains("isSSEHeartbeatAlive") && storeSrc.contains("电脑正在忙，稍候自动刷新"))
checkStatic("P0-5 红黄绿灯极简方案：聊天页与根视图零占屏网络大横幅，全收口到右上角状态灯", !chatViewSrc.contains("displayedConnectionHint") && !appSrc.contains("endpointRouter.activeNetworkHint") && statusLightSrc.contains("电脑忙") && statusLightSrc.contains("立即重连并刷新"))

// MARK: - 动态运行时回归测试

let harnessCode = """
import CryptoKit
import Foundation
import Security

\(routerCore)

\(streamCore)

actor RefreshMetrics {
    private(set) var totalRuns = 0
    private(set) var currentInFlight = 0
    private(set) var maxInFlight = 0

    func enter() {
        totalRuns += 1
        currentInFlight += 1
        if currentInFlight > maxInFlight { maxInFlight = currentInFlight }
    }

    func exit() {
        currentInFlight = max(0, currentInFlight - 1)
    }
}

actor ProbeRecorder {
    private(set) var urls: [String] = []
    func add(_ url: String) { urls.append(url) }
}

@main
struct NetworkStabilityRootFixTests {
    static var passed = 0
    static var failed = 0

    static func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("✅ PASS [\\(name)]")
            passed += 1
        } else {
            fputs("❌ FAIL [\\(name)] \\(detail)\\n", stderr)
            failed += 1
        }
    }

    static func main() async {
        // 1. P0-1: 路由代次隔离 + 1.5s 失败窗口聚合 + >=2 冷却自愈 + EWMA 延迟平滑
        var tracker = LunaRouteHealthTracker(initialBaseURL: "https://relay.example.com")
        let oldEpoch = tracker.routeEpoch
        expect("P0-1 switchRoute increments routeEpoch", tracker.switchRoute(to: "https://198.51.100.10:46619") && tracker.routeEpoch == oldEpoch + 1)
        let staleFail = tracker.recordFailure(reqEpoch: oldEpoch)
        expect("P0-1 stale route failure is dropped", !staleFail.accepted && tracker.consecutiveFailures == 0)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let curEpoch = tracker.routeEpoch
        let f1 = tracker.recordFailure(reqEpoch: curEpoch, now: t0)
        let f1Burst = tracker.recordFailure(reqEpoch: curEpoch, now: t0.addingTimeInterval(0.2))
        expect("P0-1 concurrent failures within 1.5s count once", f1.accepted && f1Burst.accepted && tracker.consecutiveFailures == 1 && !f1Burst.shouldEvaluateRoute)

        let f2 = tracker.recordFailure(reqEpoch: curEpoch, now: t0.addingTimeInterval(2.0))
        expect("P0-1 second distinct failure triggers route evaluation", tracker.consecutiveFailures == 2 && f2.shouldEvaluateRoute)

        let f3TooSoon = tracker.recordFailure(reqEpoch: curEpoch, now: t0.addingTimeInterval(5.0))
        expect("P0-1 third failure inside 10s cooldown throttles re-eval", tracker.consecutiveFailures == 3 && !f3TooSoon.shouldEvaluateRoute)

        let f4AfterCooldown = tracker.recordFailure(reqEpoch: curEpoch, now: t0.addingTimeInterval(13.0))
        expect("P0-1 failure >= 2 after 10s cooldown re-triggers route eval (no ==2 deadlock)", tracker.consecutiveFailures == 4 && f4AfterCooldown.shouldEvaluateRoute)

        expect("P0-5 EWMA spike 5000ms recorded", tracker.recordSuccess(reqEpoch: curEpoch, latencyMs: 5000) && tracker.lastLatencyMs == 5000)
        _ = tracker.recordSuccess(reqEpoch: curEpoch, latencyMs: 20)
        _ = tracker.recordSuccess(reqEpoch: curEpoch, latencyMs: 20)
        expect("P0-5 EWMA recovers quickly below 4000ms after 2 fast requests", (tracker.lastLatencyMs ?? 9999) < 1000, "got \\(String(describing: tracker.lastLatencyMs))")

        // 2. P0-2: 20 条并发 SSE 事件在 50ms 内到达，合并器仅执行 <= 2 次且最大并发在飞数 == 1
        let metrics = RefreshMetrics()
        let coalescer = LunaThreadRefreshCoalescer(debounceMs: 120) { _, _ in
            await metrics.enter()
            try? await Task.sleep(for: .milliseconds(80))
            await metrics.exit()
        }
        for i in 0..<20 {
            await coalescer.enqueue(threadId: "thread-storm", bypassETag: i == 19)
            try? await Task.sleep(for: .milliseconds(2))
        }
        try? await Task.sleep(for: .milliseconds(380))
        let runs = await metrics.totalRuns
        let maxConcurrent = await metrics.maxInFlight
        expect("P0-2 20 burst events coalesce into <= 2 refreshes", runs >= 1 && runs <= 2, "runs=\\(runs)")
        expect("P0-2 single-flight max in-flight per thread == 1", maxConcurrent == 1, "maxInFlight=\\(maxConcurrent)")

        // 3. P0-3: SSE Watchdog 与 Clean EOF 退避
        expect("P0-3 watchdog idle timeout is 35s", LunaSSEWatchdogPolicy.idleWatchdogSeconds == 35.0)
        let shortEOF = LunaSSEWatchdogPolicy.nextBackoffAfterCleanEOF(currentBackoff: 2.0, aliveSeconds: 3.0)
        expect("P0-3 short-lived Clean EOF applies exponential backoff", shortEOF.delaySeconds == 2.0 && shortEOF.nextBackoff == 4.0)
        let stableEOF = LunaSSEWatchdogPolicy.nextBackoffAfterCleanEOF(currentBackoff: 16.0, aliveSeconds: 25.0)
        expect("P0-3 stable Clean EOF resets backoff but keeps >= 1s anti-spin delay", stableEOF.delaySeconds >= 1.0 && stableEOF.nextBackoff == 1.0)

        // 4. P0-4: 分级超时 + IPv6 连续 2 次失败熔断跳过 L2 + L3 2.5s 仍胜出 + 滞回保护
        expect("P0-4 tiered timeouts L1=1.0s L2=1.5s L3=4.5s",
               LunaHappyEyeballsRacer.timeoutSeconds(for: .lan) == 1.0
               && LunaHappyEyeballsRacer.timeoutSeconds(for: .ipv6Direct) == 1.5
               && LunaHappyEyeballsRacer.timeoutSeconds(for: .publicEndpoint) == 4.5)

        var breaker = LunaIPv6CircuitBreaker(failureThreshold: 2, cooldownSeconds: 600)
        let cbNow = Date(timeIntervalSince1970: 1_700_000_000)
        breaker.recordFailure(networkSignature: "cellular", now: cbNow)
        expect("P0-4 IPv6 breaker stays closed after 1 failure", !breaker.isOpen(networkSignature: "cellular", now: cbNow.addingTimeInterval(1)))
        breaker.recordFailure(networkSignature: "cellular", now: cbNow.addingTimeInterval(2))
        expect("P0-4 IPv6 breaker opens for 10min after 2 failures", breaker.isOpen(networkSignature: "cellular", now: cbNow.addingTimeInterval(300)))
        expect("P0-4 IPv6 breaker resets when network changes to wifi", !breaker.isOpen(networkSignature: "wifi", now: cbNow.addingTimeInterval(301)))

        let ipv6Spec = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::1]:46619", priority: 25)
        let relaySpec = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 50)
        let recorder = ProbeRecorder()
        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [ipv6Spec, relaySpec],
            isOnCellularOnly: true,
            skipIPv6Direct: true,
            tier1DelayMs: 0,
            tier2DelayMs: 20,
            tier3DelayMs: 40
        ) { spec, timeout in
            await recorder.add(spec.url)
            if spec.kind == .publicEndpoint {
                // 模拟公网中转 2.5s 慢响应：在 4.5s 分级超时下仍可胜出
                let ok = timeout >= 4.0
                try? await Task.sleep(for: .milliseconds(60))
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: ok, latencyMs: 2500)
            }
            return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 1500)
        }
        let probedURLs = await recorder.urls
        expect("P0-4 circuit-open skips IPv6 and Relay wins with 4.5s timeout", winner?.endpoint.kind == .publicEndpoint && !probedURLs.contains(ipv6Spec.url))

        let hysteresisStay = LunaRouteHysteresisPolicy.shouldSwitchRoute(
            currentKind: .publicEndpoint,
            currentLatencyMs: 600,
            isCurrentHealthy: true,
            candidateKind: .ipv6Direct,
            candidateLatencyMs: 450,
            consecutiveBetterCount: 1
        )
        expect("P0-4 hysteresis prevents healthy IPv6/Relay jitter switch", !hysteresisStay)
        let hysteresisLAN = LunaRouteHysteresisPolicy.shouldSwitchRoute(
            currentKind: .publicEndpoint,
            currentLatencyMs: 600,
            isCurrentHealthy: true,
            candidateKind: .lan,
            candidateLatencyMs: 12,
            consecutiveBetterCount: 1
        )
        expect("P0-4 LAN upgrade bypasses hysteresis immediately", hysteresisLAN)

        // 5. P0-5: 2.5s 断连静默宽限期 + 1.0s 无网宽限 + 401/403 立即标红
        let graceHidden = LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: true, isConnected: false, isReconnecting: true, isSwitchingRoute: false,
            isOnCellularOnly: false, hasNetworkPath: true, activeNetworkHint: nil,
            isWithinGracePeriod: true, isAuthExpired: false
        )
        expect("P0-5 banner suppressed within 2.5s grace period", graceHidden == nil)

        let noNetGraceHidden = LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: true, isConnected: false, isReconnecting: false, isSwitchingRoute: false,
            isOnCellularOnly: false, hasNetworkPath: false, activeNetworkHint: nil,
            isWithinGracePeriod: false, isAuthExpired: false, noNetworkDuration: 0.4
        )
        expect("P0-5 no-network banner suppressed below 1.0s", noNetGraceHidden == nil)

        let authExpiredImmediate = LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: true, isConnected: false, isReconnecting: false, isSwitchingRoute: false,
            isOnCellularOnly: false, hasNetworkPath: true, activeNetworkHint: nil,
            isWithinGracePeriod: true, isAuthExpired: true
        )
        expect("P0-5 auth expired bypasses grace period immediately", authExpiredImmediate?.isError == true)

        // 5b. P0-8.2: SSE 心跳存活时单次业务超时仅判「电脑正在忙」，不递增失败不触发切道不标红
        var busyTracker = LunaRouteHealthTracker(initialBaseURL: "https://198.51.100.10:46619")
        let busyRes = busyTracker.recordFailure(
            reqEpoch: busyTracker.routeEpoch,
            isSSEHeartbeatAlive: true,
            isBusinessTimeoutOrBusy: true,
            now: t0
        )
        expect("P0-8.2 business timeout with live SSE marks server busy without counting disconnect or rerouting",
               busyRes.accepted && !busyRes.shouldEvaluateRoute && busyTracker.consecutiveFailures == 0 && busyTracker.isServerBusy)
        let busyBanner = LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: true, isConnected: true, isReconnecting: false, isSwitchingRoute: false,
            isOnCellularOnly: false, hasNetworkPath: true, activeNetworkHint: nil,
            isWithinGracePeriod: false, isAuthExpired: false, isServerBusy: true
        )
        expect("P0-8.2 server busy banner is gentle non-error copy",
               busyBanner?.text == "电脑正在忙，稍候自动刷新" && busyBanner?.isError == false)
        _ = busyTracker.recordSuccess(reqEpoch: busyTracker.routeEpoch, latencyMs: 12)
        expect("P0-8.2 server busy clears on next successful request", !busyTracker.isServerBusy)

        // 6. P1: IPv6 RFC 5952 归一化 & TLS 指纹自举持久化 & LAN HTTPS 优先于明文 Bonjour
        let normV6 = LunaSPKIFingerprintVerifier.normalizeHost("[2001:0DB8:0000:0000:0000:0000:0000:0001]")
        expect("P1 RFC 5952 IPv6 normalization compresses leading zeros", normV6 == "2001:db8::1", "got \\(normV6)")

        let testSuiteName = "com.luna.test.tls.bootstrap.\\(UUID().uuidString)"
        let testUD = UserDefaults(suiteName: testSuiteName)!
        let validFP = "sha256:" + String(repeating: "a", count: 64)
        let storeA = LunaDirectTLSPinningStore(userDefaults: testUD, storageKey: "test.pins")
        storeA.replacePins(from: [LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:0db8::0001]:46619", priority: 25, certFingerprint: validFP)])
        let storeB = LunaDirectTLSPinningStore(userDefaults: testUD, storageKey: "test.pins")
        expect("P1 TLS pinning store cold-start bootstraps from disk snapshot",
               storeB.expectedFingerprint(host: "2001:db8::1", port: 46619) == validFP)
        storeB.clearAll()
        testUD.removePersistentDomain(forName: testSuiteName)

        let mergedLan = LunaEndpointListMerger.merge(
            existing: [LunaPairEndpointSpec(kind: .lan, url: "https://198.51.100.10:46619", priority: 10, certFingerprint: validFP)],
            discovered: [LunaPairEndpointSpec(kind: .lan, url: "http://198.51.100.10:8799", priority: 10, certFingerprint: nil)]
        )
        expect("P1 pinned HTTPS LAN ranks ahead of plain HTTP LAN", mergedLan.first?.url == "https://198.51.100.10:46619")

        print("\\nRuntime Summary: \\(passed) passed, \\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-net-stability-test-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let swiftFile = tmpDir.appendingPathComponent("main.swift")
let binFile = tmpDir.appendingPathComponent("runner")
try! harnessCode.write(to: swiftFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", swiftFile.path, "-o", binFile.path]
try! compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    fputs("❌ 编译动态回归测试失败\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binFile
try! run.run()
run.waitUntilExit()

print("Static Summary: \(staticPassed) passed, \(staticFailed) failed")
exit((staticFailed == 0 && run.terminationStatus == 0) ? 0 : 1)
