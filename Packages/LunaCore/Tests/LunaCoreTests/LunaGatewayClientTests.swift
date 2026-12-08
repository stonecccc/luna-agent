import Foundation
import Testing
@testable import LunaConnectKit

private final class GatewayMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _recordedURLs: [String] = []

    static func reset() {
        lock.lock()
        _recordedURLs.removeAll()
        lock.unlock()
    }

    static var recordedURLs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedURLs
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let urlStr = request.url?.absoluteString {
            Self.lock.lock()
            Self._recordedURLs.append(urlStr)
            Self.lock.unlock()
        }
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

@Suite("LunaGatewayClient 统一三端连接底座测试", .serialized)
struct LunaGatewayClientTests {
    private let sampleFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [GatewayMockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    @Test("Info.plist 零隐私解析：忽略空值与未替换占位符，仅自签端点保留 SPKI 指纹")
    func defaultsInfoDictionaryParsing() {
        let unresolved: [String: Any] = [
            "FamilyDirectLANURL": "$(FAMILY_DIRECT_LAN_URL)",
            "FamilyDirectIPv6URL": "",
            "FamilyDirectRelayURL": "   ",
            "FamilyDirectCertFingerprint": "$(FAMILY_DIRECT_CERT_FINGERPRINT)",
            "FamilyDirectServerID": "$(FAMILY_DIRECT_SERVER_ID)",
            "FamilyDirectPassphrase": "$(FAMILY_DIRECT_PASSPHRASE)"
        ]
        let empty = LunaDirectEndpointDefaults.from(infoDictionary: unresolved)
        #expect(!empty.isConfigured)
        #expect(empty.expectedServerId == nil)
        #expect(empty.defaultPassphrase == nil)

        let full: [String: Any] = [
            "FamilyDirectLANURL": "https://lan.example.test:46619/",
            "FamilyDirectIPv6URL": "https://v6.example.test:46619/",
            "FamilyDirectIPv6LiteralURL": "https://[2001:db8::1]:46619",
            "FamilyDirectRelayURL": "https://relay.example.test/",
            "FamilyDirectCertFingerprint": sampleFP.uppercased(),
            "FamilyDirectServerID": "srv-home-1",
            "FamilyDirectPassphrase": "secret-token"
        ]
        let parsed = LunaDirectEndpointDefaults.from(infoDictionary: full)
        #expect(parsed.isConfigured)
        #expect(parsed.endpoints.count == 4)
        #expect(parsed.endpoints[0].tier == .lan)
        #expect(parsed.endpoints[0].certFingerprint == sampleFP)
        #expect(parsed.endpoints[1].tier == .ipv6Domain)
        #expect(parsed.endpoints[1].certFingerprint == nil)
        #expect(parsed.endpoints[2].tier == .ipv6Literal)
        #expect(parsed.endpoints[2].certFingerprint == sampleFP)
        #expect(parsed.endpoints[3].tier == .relay)
        #expect(parsed.endpoints[3].certFingerprint == nil)
        #expect(parsed.expectedServerId == "srv-home-1")
        #expect(parsed.defaultPassphrase == "secret-token")
    }

    @Test("三级竞速优先选中已校验 serverId 的 LAN 直连，拒绝冒充 serverId")
    func happyEyeballsPrefersAuthorizedLAN() async throws {
        GatewayMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.example.test:46619")!, certFingerprint: sampleFP)
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, ipv6, relay], expectedServerId: "srv-expected")

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            let host = url.host ?? ""
            let serverId = (host == "lan.example.test") ? "srv-spoofed" : "srv-expected"
            let body = Data("{\"ok\":true,\"serverId\":\"\(serverId)\"}".utf8)
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, body)
        }

        let client = LunaGatewayClient(defaults: defaults, session: makeMockSession())
        let winner = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(winner?.tier == .ipv6Domain)
        #expect(await client.currentTier == .ipv6Domain)
    }

    @Test("IPv6 阶梯熔断 30s→120s→300s、3 秒切网宽限保护与 VPN/supportsIPv6 秒复位")
    func ipv6SteppedCircuitBreakerGraceAndVPNReset() async throws {
        GatewayMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                throw URLError(.cannotConnectToHost)
            }
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, body)
        }

        let client = LunaGatewayClient(defaults: defaults, session: makeMockSession(), cellularFollowUpDelayMs: 0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 先建立初始蜂窝网络状态
        await client.handleNetworkPathUpdateForTesting(isSatisfied: true, isOnWiFi: false, isOnCellularOnly: true, supportsIPv6: true, vpnSignature: "", now: t0)

        // 连续 3 次 IPv6 探测失败 -> 触发第 1 阶 30s 熔断
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(10))
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(11))
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(12))

        let snapOpen = await client.circuitBreakerSnapshot(now: t0.addingTimeInterval(13))
        #expect(snapOpen.isOpen)
        #expect(snapOpen.tripCount == 1)

        // 熔断期内（t0 + 20s）应直接跳过 IPv6，只探测 Relay
        GatewayMockURLProtocol.reset()
        let duringCooldown = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(20))
        #expect(duringCooldown?.tier == .relay)
        #expect(!GatewayMockURLProtocol.recordedURLs.contains(where: { $0.contains("v6.example.test") }))

        // VPN 网卡变化 -> 秒复位熔断器并开启 3 秒切网宽限期
        let tVPN = t0.addingTimeInterval(22)
        await client.handleNetworkPathUpdateForTesting(isSatisfied: true, isOnWiFi: false, isOnCellularOnly: true, supportsIPv6: true, vpnSignature: "utun4", now: tVPN)
        let snapAfterVPN = await client.circuitBreakerSnapshot(now: tVPN.addingTimeInterval(0.5))
        #expect(!snapAfterVPN.isOpen)
        #expect(snapAfterVPN.tripCount == 0)
        #expect(snapAfterVPN.isInGracePeriod)

        // 宽限期内（3 秒内）失败不累计 IPv6 熔断计数
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: tVPN.addingTimeInterval(1.0))
        let snapInGrace = await client.circuitBreakerSnapshot(now: tVPN.addingTimeInterval(1.5))
        #expect(snapInGrace.consecutiveFailures == 0)
    }

    @Test("业务请求 502 自动无感切换下一级，401 立即抛出 unauthorized")
    func performRequestFailoverAndUnauthorized() async throws {
        GatewayMockURLProtocol.reset()
        let lan = LunaDirectRouteEndpoint(tier: .lan, baseURL: URL(string: "https://lan.example.test:46619")!, certFingerprint: sampleFP)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [lan, relay], expectedServerId: "srv-1")

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/luna/ping" {
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            if url.host == "lan.example.test" {
                return (HTTPURLResponse(url: url, statusCode: 502, httpVersion: nil, headerFields: nil)!, Data())
            }
            if url.path == "/api/unauth" {
                return (HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true}".utf8))
        }

        let client = LunaGatewayClient(defaults: defaults, session: makeMockSession())
        let (_, resp, tier) = try await client.performRequest(path: "/api/chat", method: "POST", bearerToken: "tok", jsonBody: Data("{}".utf8))
        #expect(resp.statusCode == 200)
        #expect(tier == .relay)

        do {
            _ = try await client.performRequest(path: "/api/unauth", method: "GET", bearerToken: "bad")
            Issue.record("Expected unauthorized error")
        } catch let err as LunaGatewayError {
            #expect(err == .unauthorized)
        }
    }

    @Test("熔断后关 VPN（含代理/网关指纹变化）或回前台立即复位熔断并切回 IPv6 直连")
    func ipv6ResetOnVPNCloseProxyFingerprintChangeAndForeground() async throws {
        GatewayMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class IPv6Switch: @unchecked Sendable {
            private let lock = NSLock()
            private var _reachable = false
            var reachable: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _reachable }
                set { lock.lock(); _reachable = newValue; lock.unlock() }
            }
        }
        let ipv6Switch = IPv6Switch()

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                if !ipv6Switch.reachable {
                    throw URLError(.cannotConnectToHost)
                }
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0
        )
        let t0 = Date(timeIntervalSince1970: 1_700_100_000)

        // 1. 初始在 5G + HTTP 代理开启态，连续 3 次 IPv6 失败触发熔断并落在中转
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            vpnSignature: "",
            pathFingerprint: "satisfied|if=pdp_ip0:cell|v6=1|gw=10.0.0.1|vpn=|proxy=HTTPEnable=1;HTTPPort=7890",
            now: t0
        )
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(10))
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(11))
        let onRelay = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(12))
        #expect(onRelay?.tier == .relay)
        #expect(await client.circuitBreakerSnapshot(now: t0.addingTimeInterval(13)).isOpen == true)

        // 2. 仅关闭系统代理/网关变化（vpnSignature 仍为空）且 IPv6 已恢复 -> 立即复位熔断并切回 IPv6 直连
        ipv6Switch.reachable = true
        let tCloseProxy = t0.addingTimeInterval(15)
        await client.handleNetworkPathUpdateForTesting(
            isSatisfied: true,
            isOnWiFi: false,
            isOnCellularOnly: true,
            supportsIPv6: true,
            vpnSignature: "",
            pathFingerprint: "satisfied|if=pdp_ip0:cell|v6=1|gw=fe80::1|vpn=|proxy=",
            now: tCloseProxy
        )
        let snapAfterCloseProxy = await client.circuitBreakerSnapshot(now: tCloseProxy.addingTimeInterval(0.2))
        #expect(snapAfterCloseProxy.isOpen == false)
        #expect(snapAfterCloseProxy.tripCount == 0)
        #expect(await client.currentTier == nil)

        let recoveredByPathChange = try await client.resolveBestEndpoint(forceRefresh: false, now: tCloseProxy.addingTimeInterval(0.5))
        #expect(recoveredByPathChange?.tier == .ipv6Domain)
        #expect(await client.currentTier == .ipv6Domain)

        // 3. 再次模拟熔断落中转后，通过回前台 notifyAppDidBecomeActive 立刻复位并后台无缝切回 IPv6
        ipv6Switch.reachable = false
        let tTripAgain = tCloseProxy.addingTimeInterval(10)
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: tTripAgain)
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: tTripAgain.addingTimeInterval(1))
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: tTripAgain.addingTimeInterval(2))
        #expect(await client.currentTier == .relay)
        #expect(await client.circuitBreakerSnapshot(now: tTripAgain.addingTimeInterval(3)).isOpen == true)

        ipv6Switch.reachable = true
        await client.notifyAppDidBecomeActive(triggerProbe: true)
        #expect(await client.circuitBreakerSnapshot(now: tTripAgain.addingTimeInterval(4)).isOpen == false)

        // 等待后台重探完成并自动切回 IPv6 直连
        var reachedIPv6 = false
        for _ in 0..<25 {
            if await client.currentTier == .ipv6Domain {
                reachedIPv6 = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(reachedIPv6 == true)
    }

    @Test("中转期间 IPv6 恢复后后台定期轻探自动无缝回切直连，不因持续中转业务请求死粘")
    func relayPeriodicBackgroundProbeAutoRecoversToIPv6() async throws {
        GatewayMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class IPv6State: @unchecked Sendable {
            private let lock = NSLock()
            private var _reachable = false
            private var _selectedTiers: [LunaDirectRouteTier] = []
            var reachable: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _reachable }
                set { lock.lock(); _reachable = newValue; lock.unlock() }
            }
            func recordSelection(_ tier: LunaDirectRouteTier) {
                lock.lock()
                _selectedTiers.append(tier)
                lock.unlock()
            }
            var selectedTiers: [LunaDirectRouteTier] {
                lock.lock()
                defer { lock.unlock() }
                return _selectedTiers
            }
        }
        let state = IPv6State()

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                if !state.reachable {
                    throw URLError(.cannotConnectToHost)
                }
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0.06,
            onRouteSelected: { tier in
                state.recordSelection(tier)
            }
        )

        // 1. 初始 IPv6 不可达，落到公网中转并正常完成一笔业务请求
        let (_, resp1, tier1) = try await client.performRequest(path: "/api/bots", method: "GET", bearerToken: "tok")
        #expect(resp1.statusCode == 200)
        #expect(tier1 == .relay)
        #expect(await client.currentTier == .relay)

        // 2. IPv6 恢复畅通后，不手动重连，等待后台周期轻探自动无缝切回 IPv6 直连
        state.reachable = true
        var autoRecovered = false
        for _ in 0..<30 {
            if await client.currentTier == .ipv6Domain {
                autoRecovered = true
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(autoRecovered == true)
        #expect(state.selectedTiers.last == .ipv6Domain)

        // 3. 后续业务请求自动直接走 IPv6 直连，不再粘在中转上
        let (_, resp2, tier2) = try await client.performRequest(path: "/api/bots", method: "GET", bearerToken: "tok")
        #expect(resp2.statusCode == 200)
        #expect(tier2 == .ipv6Domain)
    }

    @Test("invalidateActiveRoute 导致周期任务自然退出后，再落回中转仍自动重启周期轻探且不洗白熔断退避")
    func invalidateActiveRouteNaturalExitAllowsRestartingPeriodicRecovery() async throws {
        GatewayMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class IPv6Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var _reachable = false
            var reachable: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _reachable }
                set { lock.lock(); _reachable = newValue; lock.unlock() }
            }
        }
        let flag = IPv6Flag()

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                if !flag.reachable {
                    throw URLError(.cannotConnectToHost)
                }
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0.04
        )
        let t0 = Date(timeIntervalSince1970: 1_700_200_000)

        // 1. 连续 3 次 IPv6 失败落到中转并触发熔断，同时启动周期轻探
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0)
        _ = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(1))
        let onRelay1 = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(2))
        #expect(onRelay1?.tier == .relay)
        #expect(await client.hasActiveRelayDirectRecoveryTask == true)
        #expect(await client.circuitBreakerSnapshot(now: t0.addingTimeInterval(3)).isOpen == true)

        // 无 IPv6 环境下 probeDirectRecoveryNow 失败不得洗白已触发的阶梯退避
        let failedProbe = await client.probeDirectRecoveryNow(now: t0.addingTimeInterval(4))
        #expect(failedProbe == nil)
        #expect(await client.circuitBreakerSnapshot(now: t0.addingTimeInterval(5)).isOpen == true)

        // 2. 使当前活跃路由失效，等待旧周期任务在下一拍发现 !stillRelay 自然退出并清空句柄
        await client.invalidateActiveRoute()
        var clearedAfterNaturalExit = false
        for _ in 0..<25 {
            if await client.hasActiveRelayDirectRecoveryTask == false {
                clearedAfterNaturalExit = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(clearedAfterNaturalExit == true)

        // 3. 再次落回中转后，周期轻探任务必须重新启动，且 IPv6 恢复后能自动回切直连
        let onRelay2 = try await client.resolveBestEndpoint(forceRefresh: true, now: t0.addingTimeInterval(6))
        #expect(onRelay2?.tier == .relay)
        #expect(await client.hasActiveRelayDirectRecoveryTask == true)

        flag.reachable = true
        var autoRecovered = false
        for _ in 0..<30 {
            if await client.currentTier == .ipv6Domain {
                autoRecovered = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(autoRecovered == true)
        #expect(await client.hasActiveRelayDirectRecoveryTask == false)
    }

    @Test("周期任务快速取消重建时旧任务退出不擦除新任务句柄，新周期仍正常回切 IPv6")
    func rapidCancelAndRecreatePeriodicRecoveryDoesNotClearNewTaskHandle() async throws {
        GatewayMockURLProtocol.reset()
        let ipv6 = LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: URL(string: "https://v6.example.test:46619")!)
        let relay = LunaDirectRouteEndpoint(tier: .relay, baseURL: URL(string: "https://relay.example.test")!)
        let defaults = LunaDirectEndpointDefaults(endpoints: [ipv6, relay], expectedServerId: "srv-1")

        final class IPv6Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var _reachable = false
            var reachable: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _reachable }
                set { lock.lock(); _reachable = newValue; lock.unlock() }
            }
        }
        let flag = IPv6Flag()

        GatewayMockURLProtocol.handler = { req in
            let url = req.url!
            if url.host == "v6.example.test" {
                if !flag.reachable {
                    throw URLError(.cannotConnectToHost)
                }
                let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }
            let body = Data("{\"ok\":true,\"serverId\":\"srv-1\"}".utf8)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }

        let client = LunaGatewayClient(
            defaults: defaults,
            session: makeMockSession(),
            cellularFollowUpDelayMs: 0,
            directRecoveryProbeIntervalSeconds: 0.05
        )

        // 1. 首次落到中转，启动第 1 个周期任务
        let first = try await client.resolveBestEndpoint(forceRefresh: true)
        #expect(first?.tier == .relay)
        #expect(await client.hasActiveRelayDirectRecoveryTask == true)

        // 2. 连续快速前后台切换（取消旧任务并立刻重建新任务），验证旧任务退出收尾不会擦除新任务句柄
        for _ in 0..<3 {
            await client.notifyAppDidEnterBackground()
            await client.notifyAppDidBecomeActive(triggerProbe: false)
            let onRelay = try await client.resolveBestEndpoint(forceRefresh: true)
            #expect(onRelay?.tier == .relay)
            #expect(await client.hasActiveRelayDirectRecoveryTask == true)
        }

        // 让出调度确保所有已取消旧任务的清理路径全部跑完，新任务句柄仍必须存活
        try await Task.sleep(for: .milliseconds(20))
        #expect(await client.hasActiveRelayDirectRecoveryTask == true)

        // 3. IPv6 恢复后，当前存活的新周期任务应自动切回 IPv6 直连
        flag.reachable = true
        var autoRecovered = false
        for _ in 0..<30 {
            if await client.currentTier == .ipv6Domain {
                autoRecovered = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(autoRecovered == true)
    }

    @Test("统一熔断复位原因表覆盖切网、回前台与中转态周期恢复")
    func ipv6ResetReasonPolicyCoversTransitionsAndIdleRecovery() {
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "network-path-change") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "idle-direct-upgrade") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "app-became-active") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "回前台同步") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "cellular-ipv6-followup") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "force-direct-retest") == true)
        #expect(LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: "initial-network-path") == false)
    }
}
