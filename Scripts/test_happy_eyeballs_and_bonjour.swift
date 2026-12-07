#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Network/LunaEndpointRouter.swift 的核心逻辑，
// 全面验收 Phase 1+2：
// 1. .ipv6Direct 端点类型解析、优先级(25)、强制 https:// 门禁与兼容别名；
// 2. 真 Happy Eyeballs 毫秒级早停竞速（5G 跳过 LAN 零拖累 / Wi-Fi 250ms 领跑早停 / group.cancelAll() 取消慢探针 / 断网回退 / envId 防冒充）；
// 3. Bonjour / mDNS 主动发现解析与防冒充 envId 校验、禁止回环与 Token 泄露；
// 4. 能力端点合并与去重排序；
// 5. 零黑话状态徽章文案核验（家里极速直连 / 外出直连中 / 安全云端通道）。
// 运行方式：swift Scripts/test_happy_eyeballs_and_bonjour.swift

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

actor ProbeCounter {
    private(set) var startedURLs: [String] = []
    private(set) var cancelledURLs: [String] = []

    func recordStart(_ url: String) {
        startedURLs.append(url)
    }

    func recordCancel(_ url: String) {
        cancelledURLs.append(url)
    }
}

@main
struct HappyEyeballsAndBonjourTests {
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
        // MARK: 1. .ipv6Direct 端点类型、优先级与 HTTPS 门禁
        expect("ipv6Direct priority is 25", LunaPairEndpointKind.ipv6Direct.defaultPriority == 25)
        expect("ipv6Direct is between bonjour(20) and tailnet(30)",
               LunaPairEndpointKind.bonjour.defaultPriority < LunaPairEndpointKind.ipv6Direct.defaultPriority
               && LunaPairEndpointKind.ipv6Direct.defaultPriority < LunaPairEndpointKind.tailnet.defaultPriority)
        expect("ipv6Direct is not localNetwork", !LunaPairEndpointKind.ipv6Direct.isLocalNetwork)
        expect("ipv6Direct is directChannel", LunaPairEndpointKind.ipv6Direct.isDirectChannel)
        expect("ipv6Direct raceTier is 2", LunaPairEndpointKind.ipv6Direct.raceTier == 2)
        expect("ipv6Direct parses alias ipv6-direct", LunaPairEndpointKind.parseRawKind("ipv6-direct") == .ipv6Direct)
        expect("ipv6Direct parses alias ipv6", LunaPairEndpointKind.parseRawKind("ipv6") == .ipv6Direct)

        let inferredV6Domain = LunaPairPayloadParser.inferEndpointKind(from: "https://v6.agent.example.com:18443")
        expect("infers v6.* domain as ipv6Direct", inferredV6Domain == .ipv6Direct)

        let inferredV6Literal = LunaPairPayloadParser.inferEndpointKind(from: "https://[2001:db8::10]:18443")
        expect("infers IPv6 literal as ipv6Direct", inferredV6Literal == .ipv6Direct)

        let insecureV6 = LunaPairPayloadParser.sanitizeEndpoint(url: "http://v6.agent.example.com:18443", explicitKind: "ipv6_direct")
        expect("ipv6Direct rejects plain http://", insecureV6.spec == nil)

        let secureV6 = LunaPairPayloadParser.sanitizeEndpoint(url: "https://v6.agent.example.com:18443", explicitKind: "ipv6_direct")
        expect("ipv6Direct accepts https:// with priority 25",
               secureV6.spec?.kind == .ipv6Direct && secureV6.spec?.priority == 25)

        // MARK: 2. 零黑话状态徽章文案核验
        let forbiddenBadgeTerms = ["IP", "IPv6", "LAN", "Bonjour", "mDNS", "HTTP", "HTTPS", "TCP", "UDP", "NAT", "Relay", "FRP", "Port", "端口", "127.0.0.1"]
        expect("lan badge copy", LunaPairEndpointKind.lan.channelBadgeText == "家里极速直连")
        expect("bonjour badge copy", LunaPairEndpointKind.bonjour.channelBadgeText == "家里极速直连")
        expect("ipv6Direct badge copy", LunaPairEndpointKind.ipv6Direct.channelBadgeText == "外出直连中")
        expect("tailnet badge copy", LunaPairEndpointKind.tailnet.channelBadgeText == "安全云端通道")
        expect("tunnel badge copy", LunaPairEndpointKind.tunnel.channelBadgeText == "安全云端通道")
        expect("public badge copy", LunaPairEndpointKind.publicEndpoint.channelBadgeText == "安全云端通道")
        for kind in LunaPairEndpointKind.allCases {
            for term in forbiddenBadgeTerms {
                expect("badge [\\(kind.rawValue)] zero jargon '\\(term)'",
                       !kind.channelBadgeText.localizedCaseInsensitiveContains(term))
            }
        }

        let lanEp = LunaPairEndpointSpec(kind: .lan, url: "http://10.0.1.25:8799", priority: 10)
        let bonjourEp = LunaPairEndpointSpec(kind: .bonjour, url: "http://studio-mac.local:8799", priority: 20)
        let ipv6Ep = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.agent.example.com:18443", priority: 25)
        let relayEp = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://agent.example.com", priority: 50)

        // MARK: 3. Happy Eyeballs 场景 A：5G 蜂窝网络跳过 LAN，IPv6 35ms 秒胜并取消慢中转
        do {
            let counter = ProbeCounter()
            let start = Date()
            let winner = await LunaHappyEyeballsRacer.race(
                candidates: [lanEp, bonjourEp, ipv6Ep, relayEp],
                expectedEnvId: "env-home-01",
                isOnCellularOnly: true,
                leadWindowMs: 250,
                timeoutSeconds: 1.2
            ) { ep, _ in
                await counter.recordStart(ep.url)
                do {
                    switch ep.kind {
                    case .ipv6Direct:
                        try await Task.sleep(nanoseconds: 35_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 35, returnedEnvId: "env-home-01")
                    case .publicEndpoint:
                        try await Task.sleep(nanoseconds: 900_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 900, returnedEnvId: "env-home-01")
                    default:
                        try await Task.sleep(nanoseconds: 1_200_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1200)
                    }
                } catch {
                    await counter.recordCancel(ep.url)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1)
                }
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            let started = await counter.startedURLs
            let cancelled = await counter.cancelledURLs
            expect("5G skips LAN and Bonjour completely", !started.contains(lanEp.url) && !started.contains(bonjourEp.url), "started=\\(started)")
            expect("5G picks ipv6Direct winner", winner?.endpoint.kind == .ipv6Direct)
            expect("5G early-stops well under 300ms (no 1.2s LAN stall)", elapsedMs < 300, "elapsedMs=\\(elapsedMs)")
            expect("5G cancels slow relay probe on early stop", cancelled.contains(relayEp.url), "cancelled=\\(cancelled)")
        }

        // MARK: 4. Happy Eyeballs 场景 B：5G 下 IPv6 被墙/挂死，中转 80ms 返回后在 250ms 领跑窗到期立刻胜出并取消 IPv6
        do {
            let counter = ProbeCounter()
            let start = Date()
            let winner = await LunaHappyEyeballsRacer.race(
                candidates: [lanEp, ipv6Ep, relayEp],
                expectedEnvId: "env-home-01",
                isOnCellularOnly: true,
                leadWindowMs: 180,
                timeoutSeconds: 1.2
            ) { ep, _ in
                await counter.recordStart(ep.url)
                do {
                    if ep.kind == .publicEndpoint {
                        try await Task.sleep(nanoseconds: 50_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 50, returnedEnvId: "env-home-01")
                    }
                    try await Task.sleep(nanoseconds: 1_200_000_000)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1200)
                } catch {
                    await counter.recordCancel(ep.url)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1)
                }
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            let cancelled = await counter.cancelledURLs
            expect("5G falls back to relay when ipv6 hangs", winner?.endpoint.kind == .publicEndpoint)
            expect("5G fallback completes right after lead window (<450ms)", elapsedMs >= 160 && elapsedMs < 450, "elapsedMs=\\(elapsedMs)")
            expect("5G fallback cancels hanging ipv6 probe", cancelled.contains(ipv6Ep.url), "cancelled=\\(cancelled)")
        }

        // MARK: 5. Happy Eyeballs 场景 C：家里 Wi-Fi 下 LAN 15ms 返回立刻早停，取消 IPv6 和中转
        do {
            let counter = ProbeCounter()
            let start = Date()
            let winner = await LunaHappyEyeballsRacer.race(
                candidates: [lanEp, ipv6Ep, relayEp],
                expectedEnvId: "env-home-01",
                isOnCellularOnly: false,
                leadWindowMs: 250,
                timeoutSeconds: 1.2
            ) { ep, _ in
                await counter.recordStart(ep.url)
                do {
                    if ep.kind == .lan {
                        try await Task.sleep(nanoseconds: 15_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 15, returnedEnvId: "env-home-01")
                    }
                    try await Task.sleep(nanoseconds: 800_000_000)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 800, returnedEnvId: "env-home-01")
                } catch {
                    await counter.recordCancel(ep.url)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1)
                }
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            let cancelled = await counter.cancelledURLs
            expect("Home Wi-Fi picks LAN immediately", winner?.endpoint.kind == .lan)
            expect("Home Wi-Fi early-stops under 150ms", elapsedMs < 150, "elapsedMs=\\(elapsedMs)")
            expect("Home Wi-Fi cancels ipv6 and relay probes", cancelled.contains(ipv6Ep.url) && cancelled.contains(relayEp.url), "cancelled=\\(cancelled)")
        }

        // MARK: 6. Happy Eyeballs 场景 D：咖啡馆 Wi-Fi 公共网同 IP 冒充主机（envId 不匹配）被拒，IPv6 立刻胜出
        do {
            let start = Date()
            let winner = await LunaHappyEyeballsRacer.race(
                candidates: [lanEp, ipv6Ep, relayEp],
                expectedEnvId: "env-home-01",
                isOnCellularOnly: false,
                leadWindowMs: 250,
                timeoutSeconds: 1.2
            ) { ep, _ in
                do {
                    switch ep.kind {
                    case .lan:
                        try await Task.sleep(nanoseconds: 10_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 10, returnedEnvId: "attacker-env-999")
                    case .ipv6Direct:
                        try await Task.sleep(nanoseconds: 40_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 40, returnedEnvId: "env-home-01")
                    default:
                        try await Task.sleep(nanoseconds: 500_000_000)
                        return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 500, returnedEnvId: "env-home-01")
                    }
                } catch {
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 1)
                }
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            expect("Spoofed LAN rejected, ipv6Direct wins", winner?.endpoint.kind == .ipv6Direct)
            expect("After spoofed LAN rejected, ipv6 wins without waiting 250ms", elapsedMs < 180, "elapsedMs=\\(elapsedMs)")
        }

        // MARK: 7. 断网全失败回退为 nil
        do {
            let winner = await LunaHappyEyeballsRacer.race(
                candidates: [lanEp, ipv6Ep, relayEp],
                expectedEnvId: "env-home-01",
                isOnCellularOnly: false,
                leadWindowMs: 100,
                timeoutSeconds: 0.5
            ) { ep, _ in
                LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 10)
            }
            expect("All unreachable returns nil cleanly", winner == nil)
        }

        // MARK: 8. Bonjour / mDNS 发现解析与防冒充 envId 校验
        let goodBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Office-Mac",
            txtRecord: ["envId": "env-home-01", "port": "18443", "scheme": "http"],
            resolvedHost: "10.0.2.88",
            resolvedPort: 18443,
            expectedEnvId: "env-home-01"
        )
        expect("Bonjour valid LAN service parsed",
               goodBonjour?.endpoint.kind == .lan && goodBonjour?.endpoint.url == "http://10.0.2.88:18443")

        let dotLocalBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Studio Mac",
            txtRecord: ["envId": "env-home-01", "port": "8799"],
            resolvedHost: nil,
            resolvedPort: nil,
            expectedEnvId: "env-home-01"
        )
        expect("Bonjour .local fallback parsed",
               dotLocalBonjour?.endpoint.kind == .bonjour && dotLocalBonjour?.endpoint.url == "http://Studio-Mac.local:8799")

        let spoofedBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Evil-Mac",
            txtRecord: ["envId": "env-attacker", "port": "8799"],
            resolvedHost: "10.0.2.99",
            resolvedPort: 8799,
            expectedEnvId: "env-home-01"
        )
        expect("Bonjour rejects mismatched TXT envId immediately", spoofedBonjour == nil)

        let loopbackBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Loopback-Mac",
            txtRecord: ["envId": "env-home-01", "port": "8799"],
            resolvedHost: "127.0.0.1",
            resolvedPort: 8799,
            expectedEnvId: "env-home-01"
        )
        expect("Bonjour rejects 127.0.0.1 loopback", loopbackBonjour == nil)

        // P0 负向单测：无 serverEnvironmentId 锚点（nil / 空串 / 空白）一律拒收 Bonjour 广播，防止公共 Wi-Fi 冒充窃取 Token
        let nilEnvBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Public-Cafe-Mac",
            txtRecord: ["envId": "env-attacker", "port": "8799"],
            resolvedHost: "10.0.2.88",
            resolvedPort: 8799,
            expectedEnvId: nil
        )
        expect("P0: Bonjour rejects all broadcasts when expectedEnvId is nil", nilEnvBonjour == nil)

        let emptyEnvBonjour = LunaBonjourServiceParser.parse(
            serviceName: "Public-Cafe-Mac",
            txtRecord: ["port": "8799"],
            resolvedHost: "10.0.2.88",
            resolvedPort: 8799,
            expectedEnvId: "   "
        )
        expect("P0: Bonjour rejects all broadcasts when expectedEnvId is blank", emptyEnvBonjour == nil)

        // MARK: 9. 动态端点合并（capabilities / Bonjour 去重、过滤非法地址、按优先级排序）
        let merged = LunaEndpointListMerger.merge(
            existing: [relayEp],
            discovered: [
                LunaPairEndpointSpec(kind: .lan, url: "http://127.0.0.1:8799"),
                LunaPairEndpointSpec(kind: .ipv6Direct, url: "http://v6.agent.example.com:18443"),
                ipv6Ep,
                bonjourEp,
                lanEp,
                relayEp
            ]
        )
        expect("Merger deduplicates, filters loopback & insecure ipv6, sorts by priority",
               merged.map(\\.kind) == [.lan, .bonjour, .ipv6Direct, .publicEndpoint],
               "got \\(merged.map(\\.kind))")

        // MARK: 10. P1-1 老用户单端点升级回退单测（原 mausBotURL 种子化保留，离开家切 5G 可回退原远程托底）
        let legacyRemoteURL = "https://legacy-remote.example.com"
        let seededLegacy = LunaEndpointListMerger.seededSpecs(
            existing: [],
            baselineURLs: [legacyRemoteURL, "http://127.0.0.1:8799", "http://localhost:8799"]
        )
        expect("P1-1: Legacy single remote mausBotURL is seeded and loopbacks are filtered",
               seededLegacy.count == 1 && seededLegacy.first?.url == legacyRemoteURL && seededLegacy.first?.kind == .publicEndpoint,
               "got \\(seededLegacy)")

        let mergedAfterLanDiscovery = LunaEndpointListMerger.merge(
            existing: seededLegacy,
            discovered: [lanEp]
        )
        expect("P1-1: After discovering LAN, legacy remote fallback is still preserved",
               mergedAfterLanDiscovery.map(\\.url) == [lanEp.url, legacyRemoteURL],
               "got \\(mergedAfterLanDiscovery.map(\\.url))")

        do {
            // 模拟老用户离开家切到 5G：LAN 被跳过，仍能通过种子化保留的原远程通道成功回退
            let fallbackWinner = await LunaHappyEyeballsRacer.race(
                candidates: mergedAfterLanDiscovery,
                expectedEnvId: "env-home-01",
                isOnCellularOnly: true,
                leadWindowMs: 150,
                timeoutSeconds: 0.8
            ) { ep, _ in
                LunaEndpointProbeOutcome(
                    endpoint: ep,
                    reachable: ep.url == legacyRemoteURL,
                    latencyMs: 60,
                    returnedEnvId: "env-home-01"
                )
            }
            expect("P1-1: On 5G, upgraded legacy user falls back to preserved remote mausBotURL",
                   fallbackWinner?.endpoint.url == legacyRemoteURL && fallbackWinner?.endpoint.kind == .publicEndpoint)
        }

        // MARK: 11. P2 Mac 连本机回环状态徽章归类为 .lan（「家里极速直连」）
        expect("P2: 127.0.0.1 display kind resolves to .lan",
               LunaPairPayloadParser.resolveDisplayEndpointKind(from: "http://127.0.0.1:8799") == .lan)
        expect("P2: localhost display kind resolves to .lan",
               LunaPairPayloadParser.resolveDisplayEndpointKind(from: "http://localhost:8799") == .lan)
        expect("P2: ::1 display kind resolves to .lan",
               LunaPairPayloadParser.resolveDisplayEndpointKind(from: "http://[::1]:8799") == .lan)
        expect("P2: 127.0.0.1 badge copy is 家里极速直连",
               LunaPairPayloadParser.resolveDisplayEndpointKind(from: "http://127.0.0.1:8799").channelBadgeText == "家里极速直连")
        expect("P2: sanitizeEndpoint still rejects 127.0.0.1 for pairing",
               LunaPairPayloadParser.sanitizeEndpoint(url: "http://127.0.0.1:8799").wasLoopback)

        // MARK: 12. 契约新 kind 别名解析（lan_direct / relay）
        expect("Contract: lan_direct parses to .lan", LunaPairEndpointKind.parseRawKind("lan_direct") == .lan)
        expect("Contract: relay parses to .publicEndpoint", LunaPairEndpointKind.parseRawKind("relay") == .publicEndpoint)

        // MARK: 13. ECDSA P-256 SPKI SHA-256 指纹强校验（与 CryptoKit derRepresentation 逐字节核验）
        let ephemeralKey = P256.Signing.PrivateKey()
        let rawX963 = ephemeralKey.publicKey.x963Representation
        let expectedDerDigest = SHA256.hash(data: ephemeralKey.publicKey.derRepresentation).map { String(format: "%02x", $0) }.joined()
        let expectedFP = "sha256:\\(expectedDerDigest)"
        let computedFP = LunaSPKIFingerprintVerifier.computeECP256SPKIFingerprint(rawPublicKeyData: rawX963)
        expect("SPKI: EC P-256 26-byte header matches CryptoKit derRepresentation SHA-256 byte-for-byte",
               computedFP == expectedFP, "computed=\\(computedFP ?? "nil") expected=\\(expectedFP)")
        expect("SPKI: constantTimeFingerprintEquals accepts matching uppercase/lowercase",
               LunaSPKIFingerprintVerifier.constantTimeFingerprintEquals(computedFP, expectedFP.uppercased()))
        expect("SPKI: constantTimeFingerprintEquals rejects tampered fingerprint",
               !LunaSPKIFingerprintVerifier.constantTimeFingerprintEquals(computedFP, "sha256:" + String(repeating: "a", count: 64)))
        expect("SPKI: rejects invalid key length",
               LunaSPKIFingerprintVerifier.computeECP256SPKIFingerprint(rawPublicKeyData: Data([0x04, 0x01, 0x02])) == nil)

        // 指纹绑定表：直连端点入表（含 IPv6 字面量去方括号），relay 域名绝不入表
        let pinStore = LunaDirectTLSPinningStore()
        let directLanSpec = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.1.25:45123", priority: 10, certFingerprint: expectedFP)
        let directV6Spec = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::42]:45123", priority: 20, certFingerprint: expectedFP)
        let relayWithFakeFP = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40, certFingerprint: expectedFP)
        pinStore.replacePins(from: [directLanSpec, directV6Spec, relayWithFakeFP])
        expect("PinStore: LAN direct host:port hits expected fingerprint",
               pinStore.expectedFingerprint(host: "10.0.1.25", port: 45123) == expectedFP)
        expect("PinStore: IPv6 direct literal normalizes brackets and hits expected fingerprint",
               pinStore.expectedFingerprint(host: "[2001:db8::42]", port: 45123) == expectedFP
               && pinStore.expectedFingerprint(host: "2001:db8::42", port: 45123) == expectedFP)
        expect("PinStore: relay domain NEVER enters pinning store (must use public CA)",
               pinStore.expectedFingerprint(host: "relay.example.com", port: 443) == nil)

        // MARK: 14. 三级阶梯竞速（T+0ms LAN -> T+200ms IPv6 -> T+500ms Relay）
        let srvLan = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.1.25:45123", priority: 10, certFingerprint: expectedFP)
        let srvV6 = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::42]:45123", priority: 20, certFingerprint: expectedFP)
        let srvRelay = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40)

        // 14A: Wi-Fi 下 LAN 20ms 胜出 -> IPv6(200ms) 和 Relay(500ms) 零发起
        do {
            let counter = ProbeCounter()
            let winner = await LunaHappyEyeballsRacer.raceStaggered(
                candidates: [srvLan, srvV6, srvRelay],
                expectedServerId: "luna-1234567890abcdef",
                isOnCellularOnly: false,
                tier1DelayMs: 0,
                tier2DelayMs: 200,
                tier3DelayMs: 500,
                timeoutSeconds: 1.0
            ) { ep, _ in
                await counter.recordStart(ep.url)
                if ep.kind == .lan {
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 20, returnedServerId: "luna-1234567890abcdef")
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 400, returnedServerId: "luna-1234567890abcdef")
            }
            let started = await counter.startedURLs
            expect("Staggered 14A: LAN wins quickly", winner?.endpoint.url == srvLan.url)
            expect("Staggered 14A: IPv6 and Relay never started when LAN wins <200ms",
                   started == [srvLan.url], "started=\\(started)")
        }

        // 14B: Wi-Fi 下 LAN 15ms 快速失败（拒绝连接）-> 提前唤醒 IPv6，不干等 600ms 阶梯定时器，Relay 零发起
        do {
            let counter = ProbeCounter()
            let start = Date()
            let winner = await LunaHappyEyeballsRacer.raceStaggered(
                candidates: [srvLan, srvV6, srvRelay],
                expectedServerId: "luna-1234567890abcdef",
                isOnCellularOnly: false,
                tier1DelayMs: 0,
                tier2DelayMs: 600,
                tier3DelayMs: 1200,
                timeoutSeconds: 1.5
            ) { ep, _ in
                await counter.recordStart(ep.url)
                if ep.kind == .lan {
                    try? await Task.sleep(nanoseconds: 15_000_000)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 15)
                }
                if ep.kind == .ipv6Direct {
                    try? await Task.sleep(nanoseconds: 25_000_000)
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 25, returnedServerId: "luna-1234567890abcdef")
                }
                return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 50, returnedServerId: "luna-1234567890abcdef")
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            let started = await counter.startedURLs
            expect("Staggered 14B: IPv6 wakes early after LAN fast-fail", winner?.endpoint.url == srvV6.url && elapsedMs < 450, "elapsed=\\(elapsedMs)")
            expect("Staggered 14B: Relay never started", !started.contains(srvRelay.url), "started=\\(started)")
        }

        // 14C: 冒充主机返回错误 serverId 被拒，自动降级合法 Relay
        do {
            let winner = await LunaHappyEyeballsRacer.raceStaggered(
                candidates: [srvLan, srvV6, srvRelay],
                expectedServerId: "luna-1234567890abcdef",
                isOnCellularOnly: false,
                tier1DelayMs: 0,
                tier2DelayMs: 120,
                tier3DelayMs: 240,
                timeoutSeconds: 1.0
            ) { ep, _ in
                if ep.kind == .lan {
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 5, returnedServerId: "luna-evil-attacker")
                }
                if ep.kind == .ipv6Direct {
                    return LunaEndpointProbeOutcome(endpoint: ep, reachable: false, latencyMs: 10)
                }
                return LunaEndpointProbeOutcome(endpoint: ep, reachable: true, latencyMs: 30, returnedServerId: "luna-1234567890abcdef")
            }
            expect("Staggered 14C: spoofed serverId rejected and legitimate Relay wins",
                   winner?.endpoint.url == srvRelay.url)
        }

        // MARK: 15. 动态跟随随机高位端口 & 关闭 IPv6 清理旧端点
        do {
            let oldLan = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.1.25:33111", priority: 10, certFingerprint: expectedFP)
            let oldV6 = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::42]:33111", priority: 20, certFingerprint: expectedFP)
            let newLan = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.1.25:48927", priority: 10, certFingerprint: expectedFP)
            let updated = LunaEndpointListMerger.mergeAuthoritativeServerEndpoints(
                existing: [oldLan, oldV6, srvRelay],
                serverEndpoints: [newLan, srvRelay],
                ipv6DirectEnabled: false
            )
            expect("DynamicPort: old LAN port replaced and disabled IPv6 pruned while relay preserved",
                   updated.map(\\.url) == [newLan.url, srvRelay.url], "got \\(updated.map(\\.url))")
        }

        // MARK: 16. P1-5 客户端防重试风暴退避门控单测
        do {
            var gate = LunaRequestBackoffGate(baseDelaySeconds: 1.0, maxDelaySeconds: 30.0)
            let key = LunaRequestBackoffGate.normalizedKey(baseURL: "https://relay.example.com/", path: "/api/bots")
            let t0 = Date(timeIntervalSince1970: 1_700_000_000)
            let d1 = gate.recordFailure(forKey: key, jitterRatio: 0, now: t0)
            let d2 = gate.recordFailure(forKey: key, jitterRatio: 0, now: t0)
            let d3 = gate.recordFailure(forKey: key, jitterRatio: 0, now: t0)
            expect("P1-5: exponential backoff 1s -> 2s -> 4s", d1 == 1.0 && d2 == 2.0 && d3 == 4.0, "got \\(d1),\\(d2),\\(d3)")
            expect("P1-5: cooldown active within window", gate.remainingCooldownSeconds(forKey: key, now: t0.addingTimeInterval(1.0)) != nil)
            let dRetryAfter = gate.recordFailure(forKey: key, retryAfterHeader: "12", jitterRatio: 0, now: t0)
            expect("P1-5: Retry-After header takes precedence", dRetryAfter == 12.0, "got \\(dRetryAfter)")
            gate.recordSuccess(forKey: key)
            expect("P1-5: recordSuccess clears cooldown immediately", gate.remainingCooldownSeconds(forKey: key, now: t0) == nil)
        }

        // MARK: 17. P0-1 回归单测：expectedEnvId != nil && expectedServerId == nil 时，/api/luna/ping 未带 envId 必须回退补齐 .well-known
        do {
            let pingOnlyServerId = LunaEndpointProbeOutcome(
                endpoint: srvLan,
                reachable: true,
                latencyMs: 12,
                returnedEnvId: nil,
                returnedServerId: "luna-1234567890abcdef",
                hostName: nil
            )
            // 未补查前，isOutcomeAuthorized 必须拒收（防止无 envId 放行）
            expect("P0-1: ping without envId is NOT authorized alone when expectedEnvId != nil && expectedServerId == nil",
                   !LunaHappyEyeballsRacer.isOutcomeAuthorized(pingOnlyServerId, expectedEnvId: "env-home-01", expectedServerId: nil))
            // 触发回退补查判定
            expect("P0-1: needsEnvironmentFallback triggers when expectedEnvId != nil && expectedServerId == nil && ping lacks envId",
                   LunaHappyEyeballsRacer.needsEnvironmentFallback(pingOutcome: pingOnlyServerId, expectedEnvId: "env-home-01", expectedServerId: nil))
            // 当已有 expectedServerId 且 ping 已返回 serverId 时，无需多余回退
            expect("P0-1: needsEnvironmentFallback skips redundant request when expectedServerId is present and returned",
                   !LunaHappyEyeballsRacer.needsEnvironmentFallback(pingOutcome: pingOnlyServerId, expectedEnvId: "env-home-01", expectedServerId: "luna-1234567890abcdef"))

            // 模拟回退 /.well-known/openmausbot/environment 补齐 envId 后合并
            let envFallbackOK = LunaEndpointProbeOutcome(
                endpoint: srvLan,
                reachable: true,
                latencyMs: 18,
                returnedEnvId: "env-home-01",
                returnedServerId: nil,
                hostName: "Studio-Mac"
            )
            let mergedOK = LunaHappyEyeballsRacer.mergePingAndEnvironmentOutcome(ping: pingOnlyServerId, environment: envFallbackOK)
            expect("P0-1: merged outcome keeps ping latency & serverId and fills envId & hostName",
                   mergedOK.reachable && mergedOK.latencyMs == 12 && mergedOK.returnedEnvId == "env-home-01" && mergedOK.returnedServerId == "luna-1234567890abcdef" && mergedOK.hostName == "Studio-Mac")
            expect("P0-1: merged outcome passes isOutcomeAuthorized when expectedEnvId != nil && expectedServerId == nil",
                   LunaHappyEyeballsRacer.isOutcomeAuthorized(mergedOK, expectedEnvId: "env-home-01", expectedServerId: nil))

            // 负向用例：若 .well-known 返回冒充 envId，合并后仍被严格拒收
            let envFallbackSpoofed = LunaEndpointProbeOutcome(
                endpoint: srvLan,
                reachable: true,
                latencyMs: 18,
                returnedEnvId: "env-evil-999",
                returnedServerId: nil,
                hostName: "Evil-Mac"
            )
            let mergedSpoofed = LunaHappyEyeballsRacer.mergePingAndEnvironmentOutcome(ping: pingOnlyServerId, environment: envFallbackSpoofed)
            expect("P0-1: merged outcome with spoofed envId is still strictly rejected",
                   !LunaHappyEyeballsRacer.isOutcomeAuthorized(mergedSpoofed, expectedEnvId: "env-home-01", expectedServerId: nil))

            // 端到端 raceStaggered 模拟：expectedEnvId != nil && expectedServerId == nil，ping 无 envId -> 自动补查 .well-known 胜出
            let fallbackWinner = await LunaHappyEyeballsRacer.raceStaggered(
                candidates: [srvLan, srvRelay],
                expectedEnvId: "env-home-01",
                expectedServerId: nil,
                isOnCellularOnly: false,
                tier1DelayMs: 0,
                tier2DelayMs: 150,
                tier3DelayMs: 300,
                timeoutSeconds: 1.0
            ) { ep, _ in
                let ping = LunaEndpointProbeOutcome(
                    endpoint: ep,
                    reachable: true,
                    latencyMs: ep.kind == .lan ? 10 : 40,
                    returnedEnvId: nil,
                    returnedServerId: "luna-1234567890abcdef"
                )
                if LunaHappyEyeballsRacer.needsEnvironmentFallback(pingOutcome: ping, expectedEnvId: "env-home-01", expectedServerId: nil) {
                    let env = LunaEndpointProbeOutcome(
                        endpoint: ep,
                        reachable: true,
                        latencyMs: 15,
                        returnedEnvId: "env-home-01",
                        hostName: "Studio-Mac"
                    )
                    return LunaHappyEyeballsRacer.mergePingAndEnvironmentOutcome(ping: ping, environment: env)
                }
                return ping
            }
            expect("P0-1: raceStaggered succeeds for QR pairing / legacy first-switch when expectedEnvId != nil && expectedServerId == nil",
                   fallbackWinner?.endpoint.url == srvLan.url && fallbackWinner?.returnedEnvId == "env-home-01")
        }

        print("\\nSummary: \\(passed) passed, \\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna_he_test_\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let srcFile = tmpDir.appendingPathComponent("main.swift")
let binFile = tmpDir.appendingPathComponent("runner")
try harnessCode.write(to: srcFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/env")
compile.arguments = ["swiftc", "-parse-as-library", srcFile.path, "-o", binFile.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binFile
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
