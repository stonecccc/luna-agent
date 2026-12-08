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
}
