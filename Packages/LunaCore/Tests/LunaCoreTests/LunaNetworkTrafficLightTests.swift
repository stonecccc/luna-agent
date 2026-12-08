import Testing
@testable import LunaConnectKit

@Suite("Main Chat Network Traffic Light Indicator")
struct LunaNetworkTrafficLightTests {
    @Test("LAN direct connected renders green without pulse")
    func lanDirectIsGreen() {
        let p = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                isConnected: true,
                isSSEConnected: true,
                routeKind: .lanDirect,
                lastLatencyMs: 12
            )
        )
        #expect(p.tone == .green)
        #expect(p.routeKind == .lanDirect)
        #expect(p.routeTitle == "局域网直连")
        #expect(p.latencyText == "12 毫秒")
        #expect(p.shouldPulse == false)
    }

    @Test("IPv6 direct connected renders green without pulse")
    func ipv6DirectIsGreen() {
        let p = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                isConnected: true,
                isSSEConnected: true,
                routeKind: .ipv6Direct,
                lastLatencyMs: 38
            )
        )
        #expect(p.tone == .green)
        #expect(p.routeKind == .ipv6Direct)
        #expect(p.routeTitle == "IPv6 直连")
        #expect(p.latencyText == "38 毫秒")
        #expect(p.shouldPulse == false)
    }

    @Test("Public relay connected renders yellow with pulse")
    func publicRelayIsYellow() {
        let p = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                isConnected: true,
                isSSEConnected: true,
                routeKind: .publicRelay,
                lastLatencyMs: 95
            )
        )
        #expect(p.tone == .yellow)
        #expect(p.routeKind == .publicRelay)
        #expect(p.routeTitle == "公网中转")
        #expect(p.latencyText == "95 毫秒")
        #expect(p.shouldPulse == true)
    }

    @Test("Route probing or network switching renders yellow with pulse even if previously direct")
    func routeProbingIsYellow() {
        let p = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                isConnected: true,
                isSSEConnected: true,
                isProbingOrSwitchingRoute: true,
                routeKind: .lanDirect,
                lastLatencyMs: 25
            )
        )
        #expect(p.tone == .yellow)
        #expect(p.shouldPulse == true)
        #expect(p.statusSummary.contains("切换网络"))
    }

    @Test("Disconnected or unconfigured renders red with 未连接 and -- latency")
    func disconnectedAndUnconfiguredAreRed() {
        let unconfigured = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: false,
                isConnected: false,
                isSSEConnected: false,
                hasActiveSSETask: false,
                routeKind: .disconnected
            )
        )
        #expect(unconfigured.tone == .red)
        #expect(unconfigured.routeTitle == "未连接")
        #expect(unconfigured.latencyText == "--")
        #expect(unconfigured.shouldPulse == false)

        let dropped = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                isConnected: false,
                isSSEConnected: false,
                consecutiveFailures: 3,
                hasActiveSSETask: false,
                routeKind: .publicRelay,
                lastLatencyMs: 120
            )
        )
        #expect(dropped.tone == .red)
        #expect(dropped.routeKind == .disconnected)
        #expect(dropped.routeTitle == "未连接")
        #expect(dropped.latencyText == "--")
    }

    @Test("No network path after grace period renders red")
    func offlineAfterGraceIsRed() {
        let p = LunaNetworkTrafficLightPresentation.evaluate(
            .init(
                isConfigured: true,
                hasNetworkPath: false,
                isNoNetworkGraceExpired: true,
                isConnected: true,
                isSSEConnected: true,
                routeKind: .lanDirect,
                lastLatencyMs: 18
            )
        )
        #expect(p.tone == .red)
        #expect(p.routeTitle == "未连接")
        #expect(p.latencyText == "--")
    }

    @Test("raceStaggered prefers IPv6 direct (< 1500ms) even when public relay responds faster")
    func raceStaggeredPrefersIPv6OverFasterRelay() async {
        let ipv6 = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.test:46619")
        let relay = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.test")

        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [ipv6, relay],
            expectedServerId: "srv-1",
            isOnCellularOnly: true,
            tier1DelayMs: 0,
            tier2DelayMs: 0,
            tier3DelayMs: 20
        ) { cand, _ in
            if cand.kind == .publicEndpoint {
                try? await Task.sleep(for: .milliseconds(30))
                return LunaEndpointProbeOutcome(endpoint: cand, reachable: true, latencyMs: 30, returnedServerId: "srv-1")
            } else {
                try? await Task.sleep(for: .milliseconds(220))
                return LunaEndpointProbeOutcome(endpoint: cand, reachable: true, latencyMs: 220, returnedServerId: "srv-1")
            }
        }

        #expect(winner?.endpoint.kind == .ipv6Direct)
    }

    @Test("raceStaggered returns relay immediately once all direct probes fail")
    func raceStaggeredFallsBackImmediatelyWhenIPv6Fails() async {
        let ipv6 = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.test:46619")
        let relay = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.test")

        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [ipv6, relay],
            expectedServerId: "srv-1",
            isOnCellularOnly: true,
            tier1DelayMs: 0,
            tier2DelayMs: 0,
            tier3DelayMs: 10
        ) { cand, _ in
            if cand.kind == .publicEndpoint {
                try? await Task.sleep(for: .milliseconds(20))
                return LunaEndpointProbeOutcome(endpoint: cand, reachable: true, latencyMs: 20, returnedServerId: "srv-1")
            } else {
                try? await Task.sleep(for: .milliseconds(60))
                return LunaEndpointProbeOutcome(endpoint: cand, reachable: false, latencyMs: 60)
            }
        }

        #expect(winner?.endpoint.kind == .publicEndpoint)
    }

    @Test("Hysteresis immediately upgrades relay to IPv6 direct (< 1500ms) and blocks direct-to-relay downgrade")
    func hysteresisPrefersDirectUpgrade() {
        let shouldUpgrade = LunaRouteHysteresisPolicy.shouldSwitchRoute(
            currentKind: .publicEndpoint,
            currentLatencyMs: 180,
            isCurrentHealthy: true,
            candidateKind: .ipv6Direct,
            candidateLatencyMs: 420,
            consecutiveBetterCount: 1
        )
        #expect(shouldUpgrade == true)

        let shouldDowngrade = LunaRouteHysteresisPolicy.shouldSwitchRoute(
            currentKind: .ipv6Direct,
            currentLatencyMs: 420,
            isCurrentHealthy: true,
            candidateKind: .publicEndpoint,
            candidateLatencyMs: 120,
            consecutiveBetterCount: 3
        )
        #expect(shouldDowngrade == false)
    }

    @Test("IPv6 diagnostic plain-language formatter covers normal, proxy-blocked, timeout and cooldown")
    func ipv6DiagnosticFormatting() {
        let ok = LunaIPv6DiagnosticPresentation.evaluate(
            .init(hasIPv6Candidate: true, isActiveOnIPv6: true, isOnline: true, activeLatencyMs: 165)
        )
        #expect(ok.tone == .green)
        #expect(ok.summaryText == "IPv6 正常（165 毫秒）")

        let cooldown = LunaIPv6DiagnosticPresentation.evaluate(
            .init(hasIPv6Candidate: true, cooldownRemainingSeconds: 24)
        )
        #expect(cooldown.tone == .yellow)
        #expect(cooldown.summaryText == "IPv6 冷却剩余 24 秒")

        let proxyBlocked = LunaIPv6DiagnosticPresentation.evaluate(
            .init(hasIPv6Candidate: true, isVPNActive: true, lastProbeStatus: .failed(reason: .blockedOrUnreachable))
        )
        #expect(proxyBlocked.tone == .yellow)
        #expect(proxyBlocked.summaryText == "IPv6 被代理拦住或超时")

        let timeout = LunaIPv6DiagnosticPresentation.evaluate(
            .init(hasIPv6Candidate: true, isVPNActive: false, lastProbeStatus: .failed(reason: .timeout))
        )
        #expect(timeout.tone == .yellow)
        #expect(timeout.summaryText == "IPv6 连接超时")
    }
}
