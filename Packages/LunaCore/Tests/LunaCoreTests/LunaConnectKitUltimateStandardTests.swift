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
        #expect(LunaDirectRouteTier.lan.displayName == "局域网直连")
        #expect(LunaDirectRouteTier.ipv6Domain.displayName == "IPv6 直连")
        #expect(LunaDirectRouteTier.ipv6Literal.displayName == "IPv6 直连")
    }

    // 11. 多设备并发隔离单测（P0-1 + P1-1）
    @Test("11. 多设备并发隔离：同私网 IP 不同 SPKI 互不串台、并发三路竞速与 IPv6 熔断隔离、独占池 deinit 自动清理")
    func multiDeviceConcurrentIsolationForTLSRouteGenerationAndCircuitBreaker() async throws {
        UltimateMockURLProtocol.reset()
        let sharedPrivateLAN = URL(string: "https://10.20.30.40:46619")!
        let fpA = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let fpB = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        // 11a. 默认不传 nodeId 自动分配独占隔离池，且同私网 host:port 的 SPKI 指纹在各自节点池完全隔离
        let defaultsA = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .lan, baseURL: sharedPrivateLAN, certFingerprint: fpA),
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay-a.example.test")!)
            ],
            expectedServerId: "srv-home"
        )
        let defaultsB = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .lan, baseURL: sharedPrivateLAN, certFingerprint: fpB),
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay-b.example.test")!)
            ],
            expectedServerId: "srv-office"
        )

        var ephemeralPoolId: String?
        do {
            let clientA = LunaGatewayClient(
                defaults: defaultsA,
                startNetworkMonitor: false,
                observeAppLifecycle: false
            )
            let clientB = LunaGatewayClient(
                defaults: defaultsB,
                nodeId: "office-node-\(UUID().uuidString)",
                startNetworkMonitor: false,
                observeAppLifecycle: false
            )
            let idA = await clientA.nodeId
            let idB = await clientB.nodeId
            ephemeralPoolId = idA
            defer {
                if let idB {
                    LunaNetworkTransport.shared.removeNodePool(nodeId: idB)
                }
            }

            #expect(idA != nil)
            #expect(idA?.hasPrefix("exclusive-") == true)
            #expect(idA != idB)
            #expect(LunaNetworkTransport.shared.hasNodePool(for: idA!) == true)

            let storeA = await clientA.transportPinStore
            let storeB = await clientB.transportPinStore
            #expect(storeA.expectedFingerprint(host: "10.20.30.40", port: 46619) == fpA)
            #expect(storeB.expectedFingerprint(host: "10.20.30.40", port: 46619) == fpB)
            #expect(LunaDirectTLSPinningStore.shared.expectedFingerprint(host: "10.20.30.40", port: 46619) == nil)

            // 节点 A 替换端点清空自身 SPKI 钉扎，绝不误清节点 B
            await clientA.updateEndpoints(
                LunaDirectEndpointDefaults(
                    endpoints: [LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay-a.example.test")!)],
                    expectedServerId: "srv-home"
                )
            )
            #expect(storeA.expectedFingerprint(host: "10.20.30.40", port: 46619) == nil)
            #expect(storeB.expectedFingerprint(host: "10.20.30.40", port: 46619) == fpB)

            // 节点 B 切网递增自身连接池代数，绝不改变节点 A 的连接池代数
            let genABefore = await clientA.activeTransportRouteGeneration
            let genBBefore = await clientB.activeTransportRouteGeneration
            await clientB.handleNetworkPathUpdateForTesting(
                isSatisfied: true,
                isOnWiFi: true,
                isOnCellularOnly: false,
                supportsIPv6: true,
                pathFingerprint: "wifi-1"
            )
            await clientB.handleNetworkPathUpdateForTesting(
                isSatisfied: true,
                isOnWiFi: false,
                isOnCellularOnly: true,
                supportsIPv6: true,
                pathFingerprint: "cell-2"
            )
            let genAAfter = await clientA.activeTransportRouteGeneration
            let genBAfter = await clientB.activeTransportRouteGeneration
            #expect(genAAfter == genABefore)
            #expect(genBAfter == genBBefore + 1)
        }
        // clientA 离开作用域触发 deinit，独占池应被自动清理
        #expect(ephemeralPoolId != nil)
        #expect(LunaNetworkTransport.shared.hasNodePool(for: ephemeralPoolId!) == false)

        // 11b. 双节点同时三路并发竞速：节点 A IPv6 连续失败触发熔断，绝不影响节点 B 正常走 IPv6 直连
        let raceDefaultsA = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan-a.home.local:46619")!, certFingerprint: fpA),
                LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6-node-a.example.test:46619")!),
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay-node-a.example.test")!)
            ],
            expectedServerId: "srv-a"
        )
        let raceDefaultsB = LunaDirectEndpointDefaults(
            endpoints: [
                LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan-b.office.local:46619")!, certFingerprint: fpB),
                LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6-node-b.example.test:46619")!),
                LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay-node-b.example.test")!)
            ],
            expectedServerId: "srv-b"
        )

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            let host = url.host ?? ""
            if host == "lan-a.home.local" || host == "lan-b.office.local" || host == "v6-node-a.example.test" {
                throw URLError(.cannotConnectToHost)
            }
            if host == "relay-node-a.example.test" {
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{\"ok\":true,\"serverId\":\"srv-a\"}".utf8)
                )
            }
            if host == "v6-node-b.example.test" || host == "relay-node-b.example.test" {
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("{\"ok\":true,\"serverId\":\"srv-b\"}".utf8)
                )
            }
            throw URLError(.cannotFindHost)
        }

        let raceClientA = LunaGatewayClient(
            defaults: raceDefaultsA,
            nodeId: "race-node-a",
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )
        let raceClientB = LunaGatewayClient(
            defaults: raceDefaultsB,
            nodeId: "race-node-b",
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        let baseTime = Date(timeIntervalSince1970: 1_700_600_000)
        await raceClientA.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            pathFingerprint: "cell-a",
            now: baseTime
        )
        await raceClientB.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            pathFingerprint: "cell-b",
            now: baseTime
        )

        // 并发跑 3 轮：节点 A 的 IPv6 连续 3 次失败后熔断，节点 B 每次都稳定走 IPv6 直连
        for round in 1...3 {
            let probeTime = baseTime.addingTimeInterval(Double(round) * 10.0)
            async let tierA = raceClientA.resolveBestEndpoint(forceRefresh: true, now: probeTime)?.tier
            async let tierB = raceClientB.resolveBestEndpoint(forceRefresh: true, now: probeTime)?.tier
            let (resA, resB) = try await (tierA, tierB)
            #expect(resA == .relay)
            #expect(resB == .ipv6Domain)
        }

        let diagA = await raceClientA.diagnosticsSnapshot(now: baseTime.addingTimeInterval(35))
        let diagB = await raceClientB.diagnosticsSnapshot(now: baseTime.addingTimeInterval(35))
        #expect(diagA.ipv6Circuit.isOpen == true)
        #expect(diagA.ipv6CircuitRemainingSeconds > 0)
        #expect(diagB.ipv6Circuit.isOpen == false)
        #expect(diagB.ipv6Circuit.consecutiveFailures == 0)
        #expect(diagB.ipv6CircuitRemainingSeconds == 0)
    }

    // 12. 换 Wi-Fi 回前台作废旧 .lan 路由 + 过时代际写回竞态防线（P1-2 + P1-3）
    @Test("12. 家 Wi-Fi 锁屏到公司 Wi-Fi 回前台立即作废旧 .lan，且切网期间过时探测结果绝不写回")
    func switchingWiFiInBackgroundInvalidatesStaleLANAndBlocksStaleWriteBack() async throws {
        UltimateMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, ipv6, relay], expectedServerId: "srv-1")

        final class NetworkPhase: @unchecked Sendable {
            private let lock = NSLock()
            private var _lanReachable = true
            private var _lanDelaySeconds: TimeInterval = 0
            func set(lanReachable: Bool, lanDelaySeconds: TimeInterval = 0) {
                lock.lock()
                _lanReachable = lanReachable
                _lanDelaySeconds = lanDelaySeconds
                lock.unlock()
            }
            var snapshot: (lanReachable: Bool, lanDelaySeconds: TimeInterval) {
                lock.lock()
                defer { lock.unlock() }
                return (_lanReachable, _lanDelaySeconds)
            }
        }
        let phase = NetworkPhase()

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            let state = phase.snapshot
            if url.host == "lan.home.local" {
                if state.lanDelaySeconds > 0 {
                    Thread.sleep(forTimeInterval: state.lanDelaySeconds)
                }
                if !state.lanReachable {
                    throw URLError(.cannotConnectToHost)
                }
            }
            return (
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            )
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            nodeId: "wifi-switch-test",
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        // 12a. 在家 Wi-Fi 选通 .lan
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            pathFingerprint: "wifi-home-ssid"
        )
        let homeSelected = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(homeSelected?.tier == .lan)

        // 锁屏到公司连上公司 Wi-Fi（仍为 Wi-Fi，但路径指纹改变）后回前台
        phase.set(lanReachable: false)
        await client.notifyAppDidBecomeActiveForTesting(
            triggerProbe: false,
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            pathFingerprint: "wifi-office-ssid"
        )
        #expect(await client.currentTier == nil)
        #expect(await client.lastTransportResetMode == .forceCancel)
        let diagAfterSwitch = await client.diagnosticsSnapshot()
        #expect(diagAfterSwitch.recentEvents.contains(where: { $0.action == "foreground_lan_invalidated_on_network_change" }))

        // 公司 Wi-Fi 下重新选路应无缝切到 IPv6 直连
        let officeSelected = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(officeSelected?.tier == .ipv6Domain)

        // 12b. 过时代际写回竞态防线：发起慢速 probeLANUpgradeNow 期间切网到 5G 蜂窝，旧 .lan 探通结果绝不能写回 activeEndpoint
        phase.set(lanReachable: true, lanDelaySeconds: 0.15)
        let upgradeTask = Task {
            await client.probeLANUpgradeNow()
        }
        try? await Task.sleep(for: .milliseconds(30))
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            pathFingerprint: "cell-after-upgrade-start"
        )
        _ = await upgradeTask.value
        #expect(await client.currentTier != .lan)
    }

    // 13. 手机开启 VPN（utun / 系统代理）零等待快切、强杀旧直连连接池并降级公网中转
    @Test("13. 手机开 VPN 零防抖硬重置旧直连连接池，直连黑洞时自动降级公网中转")
    func enablingVPNFastResetsStaleDirectRouteAndFallsBackToRelay() async throws {
        UltimateMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.home.local:46619")!, certFingerprint: sampleFP)
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, ipv6, relay], expectedServerId: "srv-1")

        final class VPNNetworkMock: @unchecked Sendable {
            private let lock = NSLock()
            private var _directBlocked = false
            private var _allBlocked = false
            func set(directBlocked: Bool, allBlocked: Bool = false) {
                lock.lock()
                _directBlocked = directBlocked
                _allBlocked = allBlocked
                lock.unlock()
            }
            var snapshot: (directBlocked: Bool, allBlocked: Bool) {
                lock.lock()
                defer { lock.unlock() }
                return (_directBlocked, _allBlocked)
            }
        }
        let mock = VPNNetworkMock()

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            let st = mock.snapshot
            if st.allBlocked {
                throw URLError(.timedOut)
            }
            if st.directBlocked && (url.host == "lan.home.local" || url.host == "v6.example.test") {
                throw URLError(.cannotConnectToHost)
            }
            return (
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            )
        }

        // 故意配置 900ms 防抖，验证 VPN 开启必须走零等待快路径而非干等 900ms
        let client = LunaGatewayClient(
            defaults: defaults,
            nodeId: "vpn-fast-fallback-test",
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            pathUpdateDebounceMs: 900,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        // 先在家 Wi-Fi 选通 LAN
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            vpnSignature: "",
            proxySignature: "",
            pathFingerprint: "wifi-no-vpn",
            triggerReprobe: false
        )
        let initial = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(initial?.tier == .lan)

        // 模拟在 Wi-Fi 下开启 VPN（utun3 接管路由，LAN/IPv6 被 VPN 黑洞）
        mock.set(directBlocked: true)
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: true,
            isOnCellularOnly: false,
            supportsIPv6: true,
            vpnSignature: "utun3",
            proxySignature: "HTTPEnable=1;scoped=utun3",
            pathFingerprint: "wifi-with-vpn",
            triggerReprobe: false
        )
        // 零等待快路径：立刻作废旧 .lan 并采用 .forceCancel 丢弃旧 TCP 连接池
        #expect(await client.currentTier == nil)
        #expect(await client.lastTransportResetMode == .forceCancel)

        let afterVPN = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(afterVPN?.tier == .relay)
        let diag = await client.diagnosticsSnapshot()
        #expect(diag.isVPNOrProxyActive == true)
        #expect(diag.activeTier == .relay)

        // 模拟在外部网络开 VPN 且 VPN 隐藏底层接口（isOnWiFi=false, isOnCellularOnly=false, vpn=utun4）+ 全探针瞬时超时
        mock.set(directBlocked: true, allBlocked: true)
        await client.receiveNetworkPathEvent(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: false,
            supportsIPv6: false,
            vpnSignature: "utun4",
            proxySignature: "",
            pathFingerprint: "other-vpn-only",
            triggerReprobe: false
        )
        let failoverList = await client.orderedFailoverEndpoints(preferred: nil, candidates: defaults.endpoints)
        #expect(!failoverList.contains(where: { $0.tier == .lan }))
        #expect(failoverList.contains(where: { $0.tier == .relay }))

        let allFailedFallback = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(allFailedFallback?.tier == .relay)
        #expect(await client.hasVerifiedRouteTimestamp == false)
    }

    // 14. VPN 态下三级竞速：Relay 零延迟并发起跑 + 7.5s 超时 + 550ms 快速胜出；若 VPN 绕过局域网仍保持 LAN 秒连
    @Test("14. VPN 态 raceStaggered 立即并发拉起公网中转并在黑洞直连下快速降级，绕过局域网时仍优先 LAN")
    func vpnRaceStaggeredStartsRelayImmediatelyAndPreservesLANWhenBypassed() async {
        let lanSpec = LunaPairEndpointSpec(kind: .lan, url: "https://lan.home.local:46619", priority: 10)
        let ipv6Spec = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.test:46619", priority: 20)
        let relaySpec = LunaPairEndpointSpec(kind: .tunnel, url: "https://relay.example.test", priority: 40)

        final class TimeoutRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var _relayTimeout: TimeInterval?
            private var _relayStartedOffsetMs: Int?
            func recordRelay(timeout: TimeInterval, offsetMs: Int) {
                lock.lock()
                _relayTimeout = timeout
                _relayStartedOffsetMs = offsetMs
                lock.unlock()
            }
            var snapshot: (timeout: TimeInterval?, offsetMs: Int?) {
                lock.lock()
                defer { lock.unlock() }
                return (_relayTimeout, _relayStartedOffsetMs)
            }
        }

        // 14a. VPN 态下 LAN 与 IPv6 黑洞卡住（1.2s），Relay 80ms 返回 -> Relay 零延迟启动并拿到 7.5s 超时，在 ~550ms 窗内胜出
        let recorder = TimeoutRecorder()
        let start = Date()
        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [lanSpec, ipv6Spec, relaySpec],
            isOnCellularOnly: false,
            skipIPv6Direct: false,
            isVPNOrProxyActive: true,
            probe: { spec, timeout in
                if spec.kind.raceTier >= 3 {
                    let offsetMs = Int(Date().timeIntervalSince(start) * 1000)
                    recorder.recordRelay(timeout: timeout, offsetMs: offsetMs)
                    try? await Task.sleep(for: .milliseconds(60))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 60)
                }
                // 模拟 VPN 黑洞直连慢超时
                try? await Task.sleep(for: .milliseconds(1200))
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 1200)
            }
        )
        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        let recorded = recorder.snapshot
        #expect(winner?.endpoint.url == relaySpec.url)
        #expect(recorded.timeout == LunaHappyEyeballsRacer.tier3VPNTimeoutSeconds)
        #expect((recorded.offsetMs ?? 999) < 200)
        #expect(elapsedMs < 950)

        // 14b. 若用户 VPN 开启了「绕过局域网」，LAN 30ms 秒通 -> 依然优先选 LAN，不破坏家内秒连体验
        let lanWinner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [lanSpec, ipv6Spec, relaySpec],
            isOnCellularOnly: false,
            skipIPv6Direct: false,
            isVPNOrProxyActive: true,
            probe: { spec, _ in
                if spec.kind == .lan {
                    try? await Task.sleep(for: .milliseconds(30))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 30)
                }
                try? await Task.sleep(for: .milliseconds(120))
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: true, latencyMs: 120)
            }
        )
        #expect(lanWinner?.endpoint.url == lanSpec.url)
    }

    // 15. 切后台/控制中心开启 VPN 后回到前台：立刻 .forceCancel 重置连接池并作废旧 IPv6 直连切中转
    @Test("15. 后台开启 VPN 回前台立即强杀旧连接池、作废旧 IPv6 路由并切到公网中转")
    func foregroundResumeAfterEnablingVPNInvalidatesStaleIPv6AndSwitchesToRelay() async throws {
        UltimateMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class IPv6Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var _ipv6Reachable = true
            func set(_ v: Bool) {
                lock.lock()
                _ipv6Reachable = v
                lock.unlock()
            }
            var isReachable: Bool {
                lock.lock()
                defer { lock.unlock() }
                return _ipv6Reachable
            }
        }
        let flag = IPv6Flag()

        UltimateMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" && !flag.isReachable {
                throw URLError(.cannotConnectToHost)
            }
            return (
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            )
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            nodeId: "foreground-vpn-test",
            session: makeMockSession(),
            startNetworkMonitor: false,
            observeAppLifecycle: false,
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )

        // 先在 5G 选通 IPv6 直连
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            vpnSignature: "",
            proxySignature: "",
            pathFingerprint: "5g-no-vpn"
        )
        let first = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(first?.tier == .ipv6Domain)

        // 用户切去 VPN App 打开 VPN 再切回 Luna Agent，IPv6 被 VPN 阻断
        flag.set(false)
        await client.notifyAppDidBecomeActiveForTesting(
            triggerProbe: false,
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            vpnSignature: "utun5",
            proxySignature: "SOCKSEnable=1",
            pathFingerprint: "5g-with-vpn"
        )
        #expect(await client.currentTier == nil)
        #expect(await client.lastTransportResetMode == .forceCancel)

        let next = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(next?.tier == .relay)
    }

    // 16. 无代理常驻 utun（如 Tailscale 非 Exit Node）绝不误判 VPN；Wi-Fi Assist 绝不误判仍在 Wi-Fi
    @Test("16. 无代理 utun 不误判为 VPN、scoped 代理正确识别、Wi-Fi Assist 不误判 Wi-Fi")
    func nonProxyUtunAndWifiAssistClassificationAccuracy() {
        // 16a. Tailscale 非全局 Exit Node：usesInterfaceType(.other) == false，但 availableInterfaces 含 utun4
        let tailscaleVpnSig = LunaNetworkPathClassifier.vpnInterfaceSignature(
            usesOtherInterface: false,
            availableInterfaceNamesAndTypes: [
                (name: "en0", isOther: false),
                (name: "utun4", isOther: true)
            ]
        )
        #expect(tailscaleVpnSig.isEmpty)

        // __SCOPED__ 含 utun8 但内部代理开关全为 0 -> 不视为代理启用
        let tailscaleProxyDict: [String: Any] = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "SOCKSEnable": 0,
            "ProxyAutoConfigEnable": 0,
            "__SCOPED__": [
                "utun8": [
                    "HTTPEnable": 0,
                    "HTTPSEnable": 0,
                    "SOCKSEnable": 0,
                    "ProxyAutoConfigEnable": 0
                ]
            ]
        ]
        let tailscaleProxySig = LunaNetworkPathClassifier.systemProxySignature(from: tailscaleProxyDict)
        #expect(!tailscaleProxySig.contains("scoped="))
        #expect(LunaNetworkPathClassifier.isSystemProxyEnabled(proxySignature: tailscaleProxySig) == false)
        #expect(
            LunaNetworkPathClassifier.isVPNOrProxyActive(
                vpnSignature: tailscaleVpnSig,
                proxySignature: tailscaleProxySig
            ) == false
        )

        // 16b. 真实全局 VPN（默认路由走 .other）或 __SCOPED__["utun3"] 开了 HTTP 代理 -> 准确识别为 VPN/代理激活
        let globalVpnSig = LunaNetworkPathClassifier.vpnInterfaceSignature(
            usesOtherInterface: true,
            availableInterfaceNamesAndTypes: [
                (name: "en0", isOther: false),
                (name: "utun3", isOther: true)
            ]
        )
        #expect(globalVpnSig == "utun3")
        #expect(
            LunaNetworkPathClassifier.isVPNOrProxyActive(
                vpnSignature: globalVpnSig,
                proxySignature: ""
            ) == true
        )

        let scopedProxyDict: [String: Any] = [
            "HTTPEnable": 0,
            "__SCOPED__": [
                "utun3": [
                    "HTTPEnable": 1,
                    "HTTPProxy": "127.0.0.1",
                    "HTTPPort": 7890
                ],
                "utun8": [
                    "HTTPEnable": 0
                ]
            ]
        ]
        let scopedProxySig = LunaNetworkPathClassifier.systemProxySignature(from: scopedProxyDict)
        #expect(scopedProxySig.contains("scoped=utun3"))
        #expect(!scopedProxySig.contains("utun8"))
        #expect(LunaNetworkPathClassifier.isSystemProxyEnabled(proxySignature: scopedProxySig) == true)
        #expect(
            LunaNetworkPathClassifier.isVPNOrProxyActive(
                vpnSignature: "",
                proxySignature: scopedProxySig
            ) == true
        )

        // 16c. Wi-Fi Assist：系统切走蜂窝（usesCellular == true, usesWiFi == false），但 availableInterfaces 仍含 wifi
        let wifiAssist = LunaNetworkPathClassifier.classifyNetworkFlags(
            usesWired: false,
            usesWiFi: false,
            usesCellular: true,
            availableHasWired: false,
            availableHasWiFi: true,
            availableHasCellular: true
        )
        #expect(wifiAssist.isOnWiFi == false)
        #expect(wifiAssist.isOnCellularOnly == true)

        // 16d. 全局 VPN 接管默认路由隐藏所有物理接口类型：回看 availableInterfaces 准确识别底层 Wi-Fi
        let globalVpnOverWiFi = LunaNetworkPathClassifier.classifyNetworkFlags(
            usesWired: false,
            usesWiFi: false,
            usesCellular: false,
            availableHasWired: false,
            availableHasWiFi: true,
            availableHasCellular: false
        )
        #expect(globalVpnOverWiFi.isOnWiFi == true)
        #expect(globalVpnOverWiFi.isOnCellularOnly == false)
    }
}
