import Foundation
import Testing
@testable import LunaConnectKit

private final class UltimateMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _recordedRequests: [URLRequest] = []

    static func reset() {
        lock.lock()
        _recordedRequests.removeAll()
        lock.unlock()
    }

    static var recordedRequests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRequests
    }

    static var recordedURLs: [String] {
        recordedRequests.compactMap { $0.url?.absoluteString }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._recordedRequests.append(request)
        Self.lock.unlock()

        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("LunaConnectKit 终极标准 9 类回归测试", .serialized)
struct LunaConnectKitUltimateStandardTests {
    private let sampleFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    private let sampleLANHost = "lan.home.local"
    private let sampleLANURL = "https://lan.home.local:46619"

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [UltimateMockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    // 1. 长请求超时真值测试（P0-2）
    @Test("1. 长请求超时真值：longAI 池支持 300s 资源上限且 waitsForConnectivity=false，不被 45s 截杀")
    func longAIProfileBreaks45sCeilingAndFailsFast() async {
        let client = LunaGatewayClient(
            defaults: LunaDirectEndpointDefaults(),
            nodeId: "test-long-ai-\(UUID().uuidString)",
            startNetworkMonitor: false,
            observeAppLifecycle: false
        )
        let rpcCfg = await client.sessionConfiguration(for: .standardRPC)
        let longAICfg = await client.sessionConfiguration(for: .longAI)
        let sseCfg = LunaNetworkTransport.shared.sseSession.configuration

        #expect(rpcCfg.waitsForConnectivity == false)
        #expect(rpcCfg.timeoutIntervalForRequest == 15)
        #expect(rpcCfg.timeoutIntervalForResource == 45)

        #expect(longAICfg.waitsForConnectivity == false)
        #expect(longAICfg.timeoutIntervalForRequest == 120)
        #expect(longAICfg.timeoutIntervalForResource == 300)

        #expect(sseCfg.waitsForConnectivity == false)
        #expect(sseCfg.timeoutIntervalForRequest == 65)
        #expect(sseCfg.timeoutIntervalForResource == 3600)
    }

    // 2. 5G 蜂窝 Failover 跳过 LAN 与熔断 IPv6 测试（P0-4）
    @Test("2. 5G 蜂窝 Failover 严格跳过不可达 LAN 与已熔断 IPv6，直接切 Relay")
    func cellularFailoverSkipsLANAndTrippedIPv6() async throws {
        UltimateMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let ipv6Lit = LunaDirectRouteEndpoint(tier: .ipv6Literal, baseURL: URL(string: "https://[2001:db8::1]:46619")!, certFingerprint: sampleFP)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, ipv6, ipv6Lit, relay], expectedServerId: "srv-1")

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/luna/ping" {
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            if url.host == "v6.example.test" || url.host?.contains("2001:db8") == true {
                return (HTTPURLResponse(url: url, statusCode: 502, httpVersion: nil, headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true}".utf8))
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true
        )

        let (_, resp, tier) = try await client.performRequest(path: "/api/test", method: "GET", bearerToken: "tok")
        #expect(resp.statusCode == 200)
        #expect(tier == .relay)
        #expect(!UltimateMockURLProtocol.recordedURLs.contains(where: { $0.contains("lan.home.local") }))

        // 验证当 IPv6 不支持时，orderedFailoverEndpoints 仅剩 relay（跳过 LAN 和两个 IPv6）
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: false
        )
        let filtered = await client.orderedFailoverEndpoints(preferred: lan, candidates: defaults.endpoints)
        #expect(filtered.map(\.tier) == [.relay])
    }

    // 3. 并发 resolveBestEndpoint Single-Flight 合流测试（P0-7）
    @Test("3. 并发 5 路选路 Single-Flight 合流：底层仅探测 1 轮，失败时 IPv6 熔断计数仅 +1")
    func concurrentResolveSingleFlightDeduplicatesProbesAndCircuitBreaker() async throws {
        UltimateMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var _v6 = 0
            func incV6() { lock.lock(); _v6 += 1; lock.unlock() }
            var v6Count: Int { lock.lock(); defer { lock.unlock() }; return _v6 }
        }
        let counter = Counter()

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                counter.incV6()
                Thread.sleep(forTimeInterval: 0.08)
                throw URLError(.cannotConnectToHost)
            }
            Thread.sleep(forTimeInterval: 0.05)
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )
        let t0 = Date(timeIntervalSince1970: 1_700_500_000)
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            now: t0
        )

        let results = try await withThrowingTaskGroup(of: LunaDirectRouteTier?.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(10))?.tier
                }
            }
            var out: [LunaDirectRouteTier?] = []
            for try await item in group {
                out.append(item)
            }
            return out
        }

        #expect(results.count == 5)
        #expect(results.allSatisfy { $0 == .relay })
        #expect(counter.v6Count == 1)

        let snap = await client.circuitBreakerSnapshot(now: t0.addingTimeInterval(11))
        #expect(snap.consecutiveFailures == 1)
        #expect(snap.isOpen == false)
    }

    // 4. 回家回切 LAN（IPv6 -> LAN）与离家失效（LAN -> 5G）测试（P0-6）
    @Test("4. 回家回前台从 IPv6 自动升 LAN，离家切 5G 回前台立即作废 LAN")
    func foregroundHomeUpgradeToLANAndAwayInvalidatesLAN() async throws {
        UltimateMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, ipv6, relay], expectedServerId: "srv-1")

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        // 场景 A：在外 5G 连上 IPv6
        await client.handleNetworkPathUpdateForTesting(isSatisfied: true, isOnWiFi: false, isOnCellularOnly: true, supportsIPv6: true)
        let onV6 = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(onV6?.tier == .ipv6Domain)
        #expect(await client.currentTier == .ipv6Domain)

        // 锁屏回家连上 Wi-Fi，回到前台 -> 应后台静默探 LAN 并自动升级为 .lan
        await client.notifyAppDidBecomeActiveForTesting(
            triggerProbe: true,
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true
        )
        var upgradedToLAN = false
        for _ in 0..<30 {
            if await client.currentTier == .lan {
                upgradedToLAN = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(upgradedToLAN == true)

        // 场景 B：在家连 .lan，锁屏出门切 5G 回前台 -> 立即作废 .lan 并强重置
        await client.notifyAppDidBecomeActiveForTesting(
            triggerProbe: false,
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true
        )
        #expect(await client.currentTier == nil)
        #expect(await client.lastTransportResetMode == .forceCancel)
    }

    // 5. 流式防打断 + 温和排空 + NWPath 防抖测试（P0-3）
    @Test("5. 活跃流式期间正向升级/路径抖动走 gracefulDrain 不腰斩，且普通抖动防抖合并")
    func activeStreamUsesGracefulDrainAndPathUpdatesDebounce() async throws {
        UltimateMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, relay], expectedServerId: "srv-1")

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            observeAppLifecycle: false,
            pathUpdateDebounceMs: 60,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        // 建立初始 5G 状态并落在 relay
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: false,
            vpnSignature: "",
            pathFingerprint: "cell-1",
            triggerReprobe: false
        )
        let onRelay = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(onRelay?.tier == .relay)

        // 模拟正在接收 SSE 流式解盘
        await client.beginActiveStream()
        // 连续 3 次路径抖动（走进家门连上 Wi-Fi）
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            vpnSignature: "utun1",
            pathFingerprint: "wifi-jitter-1",
            triggerReprobe: true
        )
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            vpnSignature: "",
            pathFingerprint: "wifi-stable-2",
            triggerReprobe: true
        )

        // 等待防抖生效并完成后台静默 LAN 升级
        var upgraded = false
        for _ in 0..<30 {
            if await client.currentTier == .lan {
                upgraded = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(upgraded == true)
        #expect(await client.lastTransportResetMode == .gracefulDrain)
        await client.endActiveStream()
    }

    // 6. 非幂等写保护测试（P0-5）
    @Test("6. 非幂等 POST 遇超时/500/504 绝不跨路重放；仅前置失败/502 或显式 idempotent(key:) 允许切路")
    func nonIdempotentWriteProtectionPreventsDuplicateReplay() async throws {
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, relay], expectedServerId: "srv-1")

        // 6a. POST 遇 timedOut -> 绝不重放到 relay
        UltimateMockURLProtocol.reset()
        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/luna/ping" {
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8))
            }
            if url.host == "lan.home.local" {
                throw URLError(.timedOut)
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true}".utf8))
        }
        let client1 = LunaGatewayClient(defaults: defaults, session: makeMockSession(), observeAppLifecycle: false)
        do {
            _ = try await client1.performRequest(path: "/api/order", method: "POST", bearerToken: "tok", jsonBody: Data("{}".utf8))
            Issue.record("Expected timedOut error without replay")
        } catch let err as LunaGatewayError {
            #expect(err == .timedOut)
        }
        let postCalls1 = UltimateMockURLProtocol.recordedRequests.filter { $0.url?.path == "/api/order" }
        #expect(postCalls1.count == 1)

        // 6b. POST 遇 504 -> 绝不重放到 relay
        UltimateMockURLProtocol.reset()
        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/luna/ping" {
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8))
            }
            if url.host == "lan.home.local" {
                return (HTTPURLResponse(url: url, statusCode: 504, httpVersion: nil, headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true}".utf8))
        }
        let client2 = LunaGatewayClient(defaults: defaults, session: makeMockSession(), observeAppLifecycle: false)
        do {
            _ = try await client2.performRequest(path: "/api/notes", method: "POST", bearerToken: "tok", jsonBody: Data("{}".utf8), retryOn429Or500: true)
            Issue.record("Expected 504 serviceBusy without replay")
        } catch let err as LunaGatewayError {
            #expect(err == .serviceBusy(statusCode: 504))
        }
        let postCalls2 = UltimateMockURLProtocol.recordedRequests.filter { $0.url?.path == "/api/notes" }
        #expect(postCalls2.count == 1)

        // 6c. POST 显式带 .idempotent(key:) 遇 504 -> 注入 Idempotency-Key 并允许跨路切换
        UltimateMockURLProtocol.reset()
        let (_, respIdem, tierIdem) = try await client2.performRequest(
            path: "/api/notes",
            method: "POST",
            bearerToken: "tok",
            jsonBody: Data("{}".utf8),
            retryPolicy: .idempotent(key: "idem-key-001"),
            retryOn429Or500: true
        )
        #expect(respIdem.statusCode == 200)
        #expect(tierIdem == .relay)
        let idemCalls = UltimateMockURLProtocol.recordedRequests.filter { $0.url?.path == "/api/notes" }
        #expect(idemCalls.count == 2)
        #expect(idemCalls.allSatisfy { $0.value(forHTTPHeaderField: "Idempotency-Key") == "idem-key-001" })
    }

    // 7. 安全鉴权与重定向守卫测试（P0-1）
    @Test("7. 拒收公网明文 http://，且跨源/降级/自签钉扎重定向绝不泄漏 Authorization")
    func secureURLPolicyAndRedirectGuard() {
        let info: [String: Any] = [
            "FamilyDirectLANURL": "http://lan.home.local:46619",
            "FamilyDirectIPv6URL": "http://v6.example.test:46619",
            "FamilyDirectIPv6LiteralURL": "http://[2001:db8::1]:46619",
            "FamilyDirectRelayURL": "http://relay.example.test"
        ]
        let parsed = LunaDirectEndpointDefaults.from(infoDictionary: info)
        // 仅 RFC1918 私网 LAN 允许 http://，公网 IPv6 与 Relay 的明文 http:// 全部拒收
        #expect(parsed.endpoints.count == 1)
        #expect(parsed.endpoints.first?.tier == .lan)

        // 公网明文 http:// 绝不允许构造带 Bearer Token 的请求
        let insecureReq = LunaSecureRequestBuilder.makeBearerRequest(
            url: URL(string: "http://relay.example.test/api/test")!,
            method: "GET",
            tier: .relay,
            bearerToken: "secret-tok",
            timeout: 15
        )
        #expect(insecureReq == nil)

        // 重定向守卫验证
        let pinStore = LunaDirectTLSPinningStore(userDefaults: nil)
        pinStore.registerPin(urlString: "https://lan.home.local:46619", fingerprint: sampleFP)

        var authedRedirect = URLRequest(url: URL(string: "https://other.example.test/hijack")!)
        authedRedirect.setValue("Bearer secret-tok", forHTTPHeaderField: "Authorization")
        authedRedirect.setValue("sid=abc", forHTTPHeaderField: "Cookie")

        // 7a. 自签钉扎直连端点默认禁止任何重定向
        let pinnedDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://lan.home.local:46619/api/test"),
            newRequest: authedRedirect,
            pinStore: pinStore
        )
        #expect(pinnedDecision == nil)

        // 7b. HTTPS -> HTTP 协议降级一律拒绝
        let downgradeReq = URLRequest(url: URL(string: "http://relay.example.test/api/test")!)
        let downgradeDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://relay.example.test/api/test"),
            newRequest: downgradeReq,
            pinStore: pinStore
        )
        #expect(downgradeDecision == nil)

        // 7c. HTTPS -> HTTPS 跨源重定向强制剥离 Authorization 与 Cookie
        let crossOriginDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://relay.example.test/api/test"),
            newRequest: authedRedirect,
            pinStore: pinStore
        )
        #expect(crossOriginDecision != nil)
        #expect(crossOriginDecision?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(crossOriginDecision?.value(forHTTPHeaderField: "Cookie") == nil)

        // 7d. 严格同源 HTTPS 重定向保留 Authorization
        var sameOriginReq = URLRequest(url: URL(string: "https://relay.example.test/api/v2/test")!)
        sameOriginReq.setValue("Bearer secret-tok", forHTTPHeaderField: "Authorization")
        let sameOriginDecision = LunaDirectTLSURLSessionDelegate.resolveRedirectDecision(
            originalURL: URL(string: "https://relay.example.test/api/test"),
            newRequest: sameOriginReq,
            pinStore: pinStore
        )
        #expect(sameOriginDecision?.value(forHTTPHeaderField: "Authorization") == "Bearer secret-tok")
    }

    // 8. 同主机多端口 SPKI 精确隔离测试（P1-3）
    @Test("8. 同主机多端口 SPKI 精确隔离：46619 钉扎绝不误伤 8443 其他服务")
    func spkiPinningIsolatesSameHostDifferentPorts() {
        let store = LunaDirectTLSPinningStore(userDefaults: nil)
        store.registerPin(urlString: "https://lan.home.local:46619", fingerprint: sampleFP)

        #expect(store.expectedFingerprint(host: "lan.home.local", port: 46619) == sampleFP)
        #expect(store.expectedFingerprint(host: "lan.home.local", port: 8443) == nil)
        #expect(store.expectedFingerprint(host: "lan.home.local", port: 443) == nil)
    }

    // 9. 在家 LAN 保护窗 + 中转绝对截止窗测试（P1-1）
    @Test("9. 在家 LAN 保护窗防 IPv6 抢跑，且中转早返回总等待窗相对 T0 封顶 ≤1.0s")
    func lanProtectionWindowPreventsIPv6StealAndRelayDeadlineCapsWait() async {
        let lanSpec = LunaPairEndpointSpec(kind: .lan, url: "https://lan.home.local:46619", priority: 10)
        let v6Spec = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.test:46619", priority: 20)
        let relaySpec = LunaPairEndpointSpec(kind: .tunnel, url: "https://relay.example.test", priority: 40)

        // 9a. LAN 耗时 260ms，IPv6 在 T+200ms 启动后 20ms 返回（T+220ms）-> 在 220ms LAN 保护窗内 LAN 胜出
        let winnerLAN = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [lanSpec, v6Spec, relaySpec],
            tier1DelayMs: 0,
            tier2DelayMs: 200,
            tier3DelayMs: 500,
            lanProtectionWindowMs: 220,
            probe: { spec, _ in
                switch spec.kind {
                case .lan:
                    try? await Task.sleep(for: .milliseconds(260))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 260)
                case .ipv6Direct:
                    try? await Task.sleep(for: .milliseconds(20))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 20)
                default:
                    try? await Task.sleep(for: .milliseconds(100))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 100)
                }
            }
        )
        #expect(winnerLAN?.endpoint.kind == .lan)

        // 9b. 直连全部黑洞、中转在 T+120ms 返回，deadline=300ms -> 总耗时约 300ms 而非 1500ms+
        let tStart = Date()
        let winnerRelay = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [v6Spec, relaySpec],
            isOnCellularOnly: true,
            tier1DelayMs: 0,
            tier2DelayMs: 0,
            tier3DelayMs: 100,
            directPreferenceDeadlineMs: 300,
            probe: { spec, _ in
                if spec.kind == .ipv6Direct {
                    try? await Task.sleep(for: .milliseconds(2000))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 2000)
                }
                try? await Task.sleep(for: .milliseconds(20))
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 20)
            }
        )
        let elapsedMs = Int(Date().timeIntervalSince(tStart) * 1000)
        #expect(winnerRelay?.endpoint.kind == .tunnel)
        #expect(elapsedMs < 700)
    }

    // 10. 补充验证：全失败不写 180s 缓存 + HomeServerProfile 极简注入 + 脱敏诊断快照（P1-2 / P1-4 / P1-5）
    @Test("10. 全探测失败不伪写 180s 缓存，且 HomeServerProfile 与脱敏诊断快照零隐私")
    func allFailedDoesNotCache180sAndDiagnosticsRedactsSecrets() async throws {
        UltimateMockURLProtocol.reset()
        let info: [String: Any] = [
            "FamilyDirectLANURL": "https://lan.home.local:46619",
            "FamilyDirectIPv6LiteralURL": "https://[2408:8207:1234::5678]:46619",
            "FamilyDirectRelayURL": "https://relay.example.test",
            "FamilyDirectCertFingerprint": sampleFP,
            "FamilyDirectServerID": "srv-home-main"
        ]
        let profile = HomeServerProfile.infoPlist(id: "ziwei", displayName: "家庭主节点", infoDictionary: info)
        #expect(profile.isConfigured)
        #expect(profile.endpoints.count == 3)

        var registry = HomeServerProfileRegistry(profiles: [profile])
        #expect(registry.activeProfile?.id == "ziwei")
        let backup = HomeServerProfile.custom(
            id: "backup",
            endpoints: [LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://backup.example.test")!)]
        )
        registry.upsert(backup, makeActive: true)
        #expect(registry.activeProfile?.id == "backup")

        UltimateMockURLProtocol.handler = { _ in
            throw URLError(.cannotConnectToHost)
        }

        let client = LunaGatewayClient(
            profile: profile,
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            vpnSignature: "",
            proxySignature: "HTTPEnable=1;HTTPPort=7890"
        )

        let fallback = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(fallback?.tier == .relay)
        #expect(await client.hasVerifiedRouteTimestamp == false)

        let diag = await client.diagnosticsSnapshot()
        #expect(diag.isVPNOrProxyActive == true)
        #expect(diag.activeRedactedTarget?.contains("relay.example.test") == false)
        for probe in diag.lastProbes {
            #expect(!probe.redactedTarget.contains("2408:8207:1234::5678"))
            #expect(!probe.redactedTarget.contains("lan.home.local"))
            #expect(!probe.redactedTarget.contains("relay.example.test"))
        }
    }
}
