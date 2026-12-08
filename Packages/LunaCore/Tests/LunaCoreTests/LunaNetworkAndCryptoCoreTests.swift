import CryptoKit
import Foundation
import Testing
@testable import LunaCore

@Suite("DeploymentMode, E2EE & EndpointRouter Core")
struct LunaNetworkAndCryptoCoreTests {
    @Test("部署模式推断与官方中转站识别")
    func deploymentModeInference() {
        #expect(LunaDeploymentMode.isOfficialRelayURL("https://llmrelay.ai"))
        #expect(LunaDeploymentMode.isOfficialRelayURL("https://llmrelay.ai/v1"))
        #expect(!LunaDeploymentMode.isOfficialRelayURL("https://selfhosted.example.com"))
        #expect(LunaDeploymentMode.inferred(fromRelayBaseURL: "") == .officialRelay)
        #expect(LunaDeploymentMode.inferred(fromRelayBaseURL: "https://llmrelay.ai") == .officialRelay)
        #expect(LunaDeploymentMode.inferred(fromRelayBaseURL: "https://my-relay.example.com") == .privateDeployment)
    }

    @Test("E2EE 密钥编解码、房间号校验与加解密防篡改闭环")
    func e2eeCipherRoundTripAndTamperRejection() throws {
        let macPriv = Curve25519.KeyAgreement.PrivateKey()
        let phonePriv = Curve25519.KeyAgreement.PrivateKey()
        let roomID = LunaE2EEKeyCodec.generateRoomID()

        #expect(LunaE2EEKeyCodec.isValidRoomID(roomID))
        #expect(!LunaE2EEKeyCodec.isValidRoomID("bad room!"))

        let macCipher = try LunaE2EECipher(
            role: .mac,
            roomID: roomID,
            myPrivateKey: macPriv,
            peerPublicKey: phonePriv.publicKey
        )
        let phoneCipher = try LunaE2EECipher(
            role: .phone,
            roomID: roomID,
            myPrivateKey: phonePriv,
            peerPublicKey: macPriv.publicKey
        )

        let plaintext = Data("你好，这是一条端到端加密消息".utf8)
        let sealed = try macCipher.seal(plaintext)
        #expect(sealed.count >= LunaE2EEConstants.minDataFrameLength)

        let opened = try phoneCipher.open(sealed)
        #expect(opened == plaintext)

        // 篡改密文最后一个字节必须被拒
        var tampered = sealed
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: Error.self) {
            _ = try phoneCipher.open(tampered)
        }

        // 发送方不能用自己的接收通道解自己发出的帧（方向隔离）
        #expect(throws: Error.self) {
            _ = try macCipher.open(sealed)
        }
    }

    @Test("E2EE 临时 ECDH 握手实现前向保密会话协商")
    func e2eeEphemeralHandshake() throws {
        let macPriv = Curve25519.KeyAgreement.PrivateKey()
        let phonePriv = Curve25519.KeyAgreement.PrivateKey()
        let roomID = "e2ee-pfs-room"

        let macHS = try LunaE2EEHandshake(role: .mac, roomID: roomID, myStaticPrivateKey: macPriv, peerStaticPublicKey: phonePriv.publicKey)
        let phoneHS = try LunaE2EEHandshake(role: .phone, roomID: roomID, myStaticPrivateKey: phonePriv, peerStaticPublicKey: macPriv.publicKey)

        let macFrame = try macHS.makeHelloFrame()
        let phoneFrame = try phoneHS.makeHelloFrame()
        #expect(macFrame.count == LunaE2EEConstants.handshakeFrameLength)
        #expect(phoneFrame.count == LunaE2EEConstants.handshakeFrameLength)

        let macSession = try macHS.acceptPeerHelloFrame(phoneFrame)
        let phoneSession = try phoneHS.acceptPeerHelloFrame(macFrame)

        let msg = Data("forward-secret-payload".utf8)
        let sealed = try phoneSession.seal(msg)
        let opened = try macSession.open(sealed)
        #expect(opened == msg)
    }

    @Test("TLS 指纹校验规范化与 Relay 域名绝不入钉扎表")
    func tlsPinningNormalization() {
        let validFP = "SHA256:" + String(repeating: "a", count: 64)
        #expect(LunaSPKIFingerprintVerifier.normalizedValidFingerprint(validFP) == "sha256:" + String(repeating: "a", count: 64))
        #expect(LunaSPKIFingerprintVerifier.normalizedValidFingerprint("md5:1234") == nil)
        #expect(LunaSPKIFingerprintVerifier.normalizedValidFingerprint("sha256:short") == nil)

        let normalizedIPv6 = LunaSPKIFingerprintVerifier.normalizeHost("2001:0db8:0000:0000:0000:0000:0000:0001")
        #expect(normalizedIPv6 == "2001:db8::1")
    }

    @Test("人话错误目录映射禁止透出底层技术错误码")
    func errorCatalogMapsToFriendlyChinese() {
        let timeoutErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: nil)
        let mapped = LunaErrorCatalog.map(error: timeoutErr, isMidChat: true)
        #expect(!mapped.title.isEmpty)
        #expect(!mapped.detail.contains("NSURLErrorDomain"))
        #expect(!mapped.detail.contains("-1001"))
    }

    @Test("请求退避门控指数退避与重置")
    func requestBackoffGate() {
        var gate = LunaRequestBackoffGate(baseDelaySeconds: 1.0, maxDelaySeconds: 16.0)
        let key = LunaRequestBackoffGate.normalizedKey(baseURL: "https://example.com/", path: "/api/bots?foo=1")
        let t0 = Date(timeIntervalSince1970: 1_000)

        #expect(gate.remainingCooldownSeconds(forKey: key, now: t0) == nil)
        let delay = gate.recordFailure(forKey: key, now: t0)
        #expect(delay >= 1.0)
        #expect((gate.remainingCooldownSeconds(forKey: key, now: t0.addingTimeInterval(0.5)) ?? 0) > 0)
        #expect(gate.remainingCooldownSeconds(forKey: key, now: t0.addingTimeInterval(delay + 0.1)) == nil)

        gate.resetAll()
        #expect(gate.remainingCooldownSeconds(forKey: key, now: t0) == nil)
    }

    @Test("IPv6 熔断器失败 3 次触发 30s→120s→300s 阶梯退避并在成功或切网时自动清零")
    func ipv6CircuitBreakerTripsAndResetsOnNetworkSwitch() {
        var breaker = LunaIPv6CircuitBreaker()
        #expect(breaker.failureThreshold == 3)
        #expect(breaker.cooldownSteps == [30, 120, 300])
        #expect(breaker.gracePeriodSeconds == 3.0)
        let t0 = Date(timeIntervalSince1970: 2_000)

        // 第 1 阶梯：失败 3 次 -> 冷却 30s
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t0)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t0.addingTimeInterval(1))
        #expect(breaker.openUntil == nil)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t0.addingTimeInterval(2))
        #expect(breaker.tripCount == 1)
        #expect(breaker.currentCooldownSeconds == 30)
        #expect(breaker.isOpen(networkSignature: "wifi|v6=1|vpn=", now: t0.addingTimeInterval(25)) == true)
        #expect(breaker.isOpen(networkSignature: "wifi|v6=1|vpn=", now: t0.addingTimeInterval(33)) == false)

        // 第 2 阶梯：再失败 3 次 -> 冷却 120s
        let t1 = t0.addingTimeInterval(40)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t1)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t1.addingTimeInterval(1))
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t1.addingTimeInterval(2))
        #expect(breaker.tripCount == 2)
        #expect(breaker.currentCooldownSeconds == 120)
        #expect(breaker.isOpen(networkSignature: "wifi|v6=1|vpn=", now: t1.addingTimeInterval(100)) == true)
        #expect(breaker.isOpen(networkSignature: "wifi|v6=1|vpn=", now: t1.addingTimeInterval(123)) == false)

        // 第 3 阶梯：再失败 3 次 -> 冷却 300s
        let t2 = t1.addingTimeInterval(130)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t2)
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t2.addingTimeInterval(1))
        breaker.recordFailure(networkSignature: "wifi|v6=1|vpn=", now: t2.addingTimeInterval(2))
        #expect(breaker.tripCount == 3)
        #expect(breaker.currentCooldownSeconds == 300)

        // 成功后完全清零
        breaker.recordSuccess(networkSignature: "wifi|v6=1|vpn=")
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.tripCount == 0)
        #expect(breaker.openUntil == nil)
    }

    @Test("Wi-Fi 切 5G 或开关 VPN 代理时宽限期内绝不误触发熔断且秒级清零历史熔断")
    func ipv6CircuitBreakerGracePeriodProtectsCellularSwitch() {
        var breaker = LunaIPv6CircuitBreaker(failureThreshold: 3, cooldownSteps: [30, 120, 300], gracePeriodSeconds: 3.0)
        let t0 = Date(timeIntervalSince1970: 3_000)

        // 代理开启时先触发熔断
        breaker.recordFailure(networkSignature: "cellular|v6=0|vpn=utun3", now: t0)
        breaker.recordFailure(networkSignature: "cellular|v6=0|vpn=utun3", now: t0.addingTimeInterval(1))
        breaker.recordFailure(networkSignature: "cellular|v6=0|vpn=utun3", now: t0.addingTimeInterval(2))
        #expect(breaker.isOpen(networkSignature: "cellular|v6=0|vpn=utun3", now: t0.addingTimeInterval(5)) == true)

        // 关闭代理 / supportsIPv6 变为 1：签名变化即秒级清空历史熔断，且开启 3 秒宽限期
        let switchAt = t0.addingTimeInterval(8)
        breaker.markNetworkTransition(networkSignature: "cellular|v6=1|vpn=", now: switchAt)
        #expect(breaker.isOpen(networkSignature: "cellular|v6=1|vpn=", now: switchAt) == false)
        #expect(breaker.tripCount == 0)
        #expect(breaker.isInGracePeriod(now: switchAt.addingTimeInterval(1.5)) == true)

        // 切网后 3 秒宽限期内连续失败 3 次均不计入熔断
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: switchAt.addingTimeInterval(0.5))
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: switchAt.addingTimeInterval(1.2))
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: switchAt.addingTimeInterval(2.5))
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.isOpen(networkSignature: "cellular|v6=1|vpn=", now: switchAt.addingTimeInterval(2.8)) == false)

        // 宽限期结束后（>=3s）连续失败 3 次才进入首阶梯 30 秒短冷却
        let afterGrace = switchAt.addingTimeInterval(3.5)
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: afterGrace)
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: afterGrace.addingTimeInterval(1.0))
        #expect(breaker.isOpen(networkSignature: "cellular|v6=1|vpn=", now: afterGrace.addingTimeInterval(1.5)) == false)
        breaker.recordFailure(networkSignature: "cellular|v6=1|vpn=", now: afterGrace.addingTimeInterval(2.0))
        #expect(breaker.isOpen(networkSignature: "cellular|v6=1|vpn=", now: afterGrace.addingTimeInterval(10.0)) == true)
        #expect(breaker.isOpen(networkSignature: "cellular|v6=1|vpn=", now: afterGrace.addingTimeInterval(33.0)) == false)
    }

    @Test("IPv6 熔断器触发后立即清零失败计数、冷却期早退防阶梯击穿且拦截旧网络在途回调")
    func ipv6CircuitBreakerPreventsBackoffBreachAndRejectsStaleNetworkCallback() {
        var breaker = LunaIPv6CircuitBreaker(failureThreshold: 3, cooldownSteps: [30, 120, 300], gracePeriodSeconds: 3.0)
        let sigA = "wifi|v6=1|vpn="
        let sigB = "cellular|v6=1|vpn="
        let t0 = Date(timeIntervalSince1970: 5_000)

        // 连续 3 次失败触发第 1 阶梯熔断，触发瞬间 consecutiveFailures 必须清零
        breaker.recordFailure(networkSignature: sigA, now: t0)
        breaker.recordFailure(networkSignature: sigA, now: t0.addingTimeInterval(1))
        breaker.recordFailure(networkSignature: sigA, now: t0.addingTimeInterval(2))
        #expect(breaker.tripCount == 1)
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.currentCooldownSeconds == 30)

        // 冷却未到期时的并发在途失败必须直接早退，绝不击穿阶梯退避跳到 120s/300s
        breaker.recordFailure(networkSignature: sigA, now: t0.addingTimeInterval(5))
        breaker.recordFailure(networkSignature: sigA, now: t0.addingTimeInterval(6))
        breaker.recordFailure(networkSignature: sigA, now: t0.addingTimeInterval(7))
        #expect(breaker.tripCount == 1)
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.currentCooldownSeconds == 30)

        // 冷却已过期（未先调 isOpen），直接收到 1 次失败必须清空旧 openUntil 并从 1 重新计数，不会 1 次就跳第 2 阶梯
        let afterCooldown = t0.addingTimeInterval(35)
        breaker.recordFailure(networkSignature: sigA, now: afterCooldown)
        #expect(breaker.tripCount == 1)
        #expect(breaker.consecutiveFailures == 1)
        #expect(breaker.openUntil == nil)

        // 必须凑满 3 次新失败才进入第 2 阶梯（120s）
        breaker.recordFailure(networkSignature: sigA, now: afterCooldown.addingTimeInterval(1))
        #expect(breaker.tripCount == 1)
        breaker.recordFailure(networkSignature: sigA, now: afterCooldown.addingTimeInterval(2))
        #expect(breaker.tripCount == 2)
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.currentCooldownSeconds == 120)

        // 切网到 sigB 后，旧网络 sigA 的在途回调（成功或失败）必须被拦截，绝不污染 sigB 状态
        let switchAt = afterCooldown.addingTimeInterval(10)
        breaker.markNetworkTransition(networkSignature: sigB, now: switchAt)
        let staleFailureApplied = breaker.applyProbeOutcome(
            succeeded: false,
            probeNetworkSignature: sigA,
            currentNetworkSignature: sigB,
            now: switchAt.addingTimeInterval(5)
        )
        #expect(staleFailureApplied == false)
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.tripCount == 0)
        #expect(breaker.isOpen(networkSignature: sigB, now: switchAt.addingTimeInterval(5)) == false)

        // 当前网络 sigB 的合法回调才会被应用
        let freshFailureApplied = breaker.applyProbeOutcome(
            succeeded: false,
            probeNetworkSignature: sigB,
            currentNetworkSignature: sigB,
            now: switchAt.addingTimeInterval(5)
        )
        #expect(freshFailureApplied == true)
        #expect(breaker.consecutiveFailures == 1)
    }

    @Test("连接密钥（配对口令）编解码往返、混杂聊天文本提取与旧格式向后兼容")
    func connectionKeyEncodeAndParseRoundTrip() {
        let lanEndpoint = LunaPairEndpointSpec(kind: .bonjour, url: "http://luna-studio.local:8799", priority: 10)
        let relayEndpoint = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 50)
        let exp = Date().timeIntervalSince1970 + 300

        let qrURL = LunaPairPayloadParser.buildV3PairURL(
            pairCode: "PAIR-998877",
            expiresAtEpochSeconds: exp,
            envId: "env-mac-studio",
            hostName: "Studio",
            endpoints: [lanEndpoint, relayEndpoint],
            e2eePubKey: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
            e2eeRoomId: "room-001"
        )
        #expect(qrURL != nil)

        // 1. 生成紧凑 LUNA-KEY-3 连接密钥，不含 URL 特殊符号，防止聊天折断
        let key = LunaPairPayloadParser.makeConnectionKey(from: qrURL!)
        #expect(key != nil)
        #expect(key!.hasPrefix(LunaPairPayloadParser.connectionKeyV3Prefix))
        #expect(!key!.contains("://"))
        #expect(!key!.contains("?"))
        #expect(!key!.contains("&"))

        // 2. 直接粘贴连接密钥可完整还原全部字段
        let parsedDirect = LunaPairPayloadParser.parse(raw: key!)
        #expect(parsedDirect != nil)
        #expect(parsedDirect?.format == .lunaPairV3)
        #expect(parsedDirect?.pairCode == "PAIR-998877")
        #expect(parsedDirect?.envId == "env-mac-studio")
        #expect(parsedDirect?.endpoints.count == 2)
        #expect(parsedDirect?.endpoints.first?.kind == .bonjour)

        // 3. 混杂中文说明文字与换行时仍可精准提取并解析
        let messyText = "这是我的电脑连接密钥，复制到手机设置里粘贴：\n  \(key!)  \n5分钟内有效"
        let parsedMessy = LunaPairPayloadParser.parse(raw: messyText)
        #expect(parsedMessy != nil)
        #expect(parsedMessy?.pairCode == "PAIR-998877")
        #expect(parsedMessy?.endpoints.count == 2)

        // 4. 混杂文字包裹原 luna-agent://pair 链接也可兜底解析
        let messyURLText = "请打开：\(qrURL!) 完成配对"
        let parsedMessyURL = LunaPairPayloadParser.parse(raw: messyURLText)
        #expect(parsedMessyURL != nil)
        #expect(parsedMessyURL?.pairCode == "PAIR-998877")

        // 5. 默认严禁静默降级把含永久凭据的 v2 JSON 编码为连接密钥；仅显式 allowLegacyV2 时编码，解析侧 100% 向后兼容 LUNA-KEY-2 与原始 v2 JSON
        let v2JSON = #"{"v":2,"type":"luna-unified-pair","mausBotURL":"https://demo.example.com","mausBotToken":"tok-abc","relayAPIKey":"sk-secret"}"#
        #expect(LunaPairPayloadParser.makeConnectionKey(from: v2JSON) == nil)
        let v2Key = LunaPairPayloadParser.makeConnectionKey(from: v2JSON, allowLegacyV2: true)
        #expect(v2Key != nil)
        #expect(v2Key!.hasPrefix(LunaPairPayloadParser.connectionKeyV2Prefix))
        let parsedV2 = LunaPairPayloadParser.parse(raw: v2Key!)
        #expect(parsedV2 != nil)
        #expect(parsedV2?.legacyToken == "tok-abc")
        #expect(parsedV2?.endpoints.first?.url == "https://demo.example.com")
        let parsedV2Raw = LunaPairPayloadParser.parse(raw: v2JSON)
        #expect(parsedV2Raw != nil)
        #expect(parsedV2Raw?.legacyToken == "tok-abc")

        // 6. 非法随机文本返回 nil
        #expect(LunaPairPayloadParser.parse(raw: "LUNA-KEY-3.!!!invalid!!!") == nil)
        #expect(LunaPairPayloadParser.makeConnectionKey(from: "not-a-valid-pair-payload") == nil)
    }

    @Test("远程联调被动上报 60s 节流首探与 IPv6 底层 URLError / TLS_ERROR 透传")
    func passiveDiagnosticsFullProbeThrottleAndIPv6RawErrorRetention() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)

        // 1. 开启联调首次上报应跑全量探测；60s 内再次触发必须节流跳过
        #expect(LunaClientDiagnosticsErrorClassifier.shouldRunPassiveFullProbes(
            reason: "enabled",
            isIPv6Failed: false,
            lastFullProbeAt: .distantPast,
            now: t0
        ) == true)
        #expect(LunaClientDiagnosticsErrorClassifier.shouldRunPassiveFullProbes(
            reason: "route-switch",
            isIPv6Failed: true,
            lastFullProbeAt: t0,
            now: t0.addingTimeInterval(30)
        ) == false)
        // 超过 60s 后，IPv6 失败态的路由切换上报自动触发一次全量探测
        #expect(LunaClientDiagnosticsErrorClassifier.shouldRunPassiveFullProbes(
            reason: "route-switch",
            isIPv6Failed: true,
            lastFullProbeAt: t0,
            now: t0.addingTimeInterval(61)
        ) == true)
        // 正常态的普通 route-switch 不触发额外全量探测
        #expect(LunaClientDiagnosticsErrorClassifier.shouldRunPassiveFullProbes(
            reason: "route-switch",
            isIPv6Failed: false,
            lastFullProbeAt: t0,
            now: t0.addingTimeInterval(120)
        ) == false)

        // 2. 分类器必须输出带精确数字码的 URLError_-1004 / URLError_-1009 / TLS_ERROR
        let connErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: "Could not connect to the server."])
        let offlineErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: "The Internet connection appears to be offline."])
        let tlsErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted, userInfo: [NSLocalizedDescriptionKey: "Certificate untrusted"])

        #expect(LunaClientDiagnosticsErrorClassifier.classify(error: connErr).code == "URLError_-1004")
        #expect(LunaClientDiagnosticsErrorClassifier.classify(error: offlineErr).code == "URLError_-1009")
        #expect(LunaClientDiagnosticsErrorClassifier.classify(error: tlsErr).code.hasPrefix("TLS_ERROR"))

        // 3. IPv6 诊断格式化不得吞掉底层真实错误码
        let formattedFallback = LunaClientDiagnosticsErrorClassifier.formatIPv6DiagnosticError(
            probe: nil,
            fallbackReasonRaw: "blocked_or_unreachable",
            rawErrorCode: "URLError_-1004",
            rawErrorDetail: "Could not connect to the server."
        )
        #expect(formattedFallback?.contains("URLError_-1004") == true)
        #expect(formattedFallback?.contains("blocked_or_unreachable") == true)

        let failedProbe = LunaClientDiagnosticProbe(
            route: "ipv6_direct",
            target: "https://v6.example.com:8799",
            ok: false,
            latencyMs: 180,
            errorCode: "TLS_ERROR(URLError_-1202)",
            error: "Certificate untrusted"
        )
        let formattedProbe = LunaClientDiagnosticsErrorClassifier.formatIPv6DiagnosticError(
            probe: failedProbe,
            fallbackReasonRaw: "blocked_or_unreachable",
            rawErrorCode: nil,
            rawErrorDetail: nil
        )
        #expect(formattedProbe?.contains("TLS_ERROR(URLError_-1202)") == true)
    }

    @Test("Mac 端首次引导与设置页模式判定：非主控机不报本机错误，准确区分本机与远端主控")
    func macOnboardingAndHostRelationResolution() {
        // 1. 首次引导模式：仅本机发现服务且签发成功时亮码，其余一律进入远端客户端模式
        #expect(LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: true, hasMintedTicket: true) == .localHostReady)
        #expect(LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: false, hasMintedTicket: false) == .remoteClient)
        #expect(LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: true, hasMintedTicket: false) == .remoteClient)
        #expect(LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: false, hasMintedTicket: true) == .remoteClient)

        // 2. 设置页主控关系判定：准确区分未配对、本机回环、非回环切流同 envId（仍为本机）、远端不同 envId
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "", isConfigured: false) == .unpaired)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "http://127.0.0.1:8799", isConfigured: false) == .unpaired)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "http://127.0.0.1:8799", isConfigured: true) == .localHost)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "http://localhost:8799", isConfigured: true) == .localHost)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "http://[::1]:8799", isConfigured: true) == .localHost)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "http://198.51.100.20:8799", isConfigured: true) == .remoteClient)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(baseURL: "https://host.example.com", isConfigured: true) == .remoteClient)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: "http://198.51.100.20:8799",
            isConfigured: true,
            serverEnvironmentId: "env-host-alpha",
            localServerEnvId: "env-host-alpha"
        ) == .localHost)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: "https://relay.example.com",
            isConfigured: true,
            serverEnvironmentId: "env-host-alpha",
            localServerEnvId: "env-host-alpha"
        ) == .localHost)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: "http://198.51.100.20:8799",
            isConfigured: true,
            serverEnvironmentId: "env-host-alpha",
            localServerEnvId: "env-host-beta"
        ) == .remoteClient)
        #expect(LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: "https://relay.example.com",
            isConfigured: true,
            serverEnvironmentId: "env-host-alpha",
            localServerEnvId: nil
        ) == .remoteClient)

        // 3. 粘贴连接远端密钥或已成功时，必须暂停本机静默轮询防止干扰
        #expect(LunaMacConnectionModeResolver.shouldPollLocalHost(mode: .remoteClient, isConnectingRemoteKey: false, isPairedSuccess: false) == true)
        #expect(LunaMacConnectionModeResolver.shouldPollLocalHost(mode: .remoteClient, isConnectingRemoteKey: true, isPairedSuccess: false) == false)
        #expect(LunaMacConnectionModeResolver.shouldPollLocalHost(mode: .remoteClient, isConnectingRemoteKey: false, isPairedSuccess: true) == false)
        #expect(LunaMacConnectionModeResolver.shouldPollLocalHost(mode: .localHostReady, isConnectingRemoteKey: false, isPairedSuccess: false) == false)
    }

    @Test("改连本机助手：彻底清空旧远端 Token、端点列表、直连身份、证书指纹与残留 envId")
    func switchToLocalHostResetsRemoteCredentialsAndIdentity() {
        let previousRemote = LunaLocalHostSwitchState<String>(
            mausBotURL: "https://remote-host.example.com:8799",
            mausBotToken: "remote-secret-token-sample",
            mausBotEndpoints: ["https://remote-host.example.com:8799", "http://198.51.100.20:8799"],
            directConnectServerId: "srv-remote-01",
            directConnectCertFingerprint: "aa11bb22cc33dd44ee55ff6600112233445566778899aabbccddeeff00112233",
            serverEnvironmentId: "env-remote-alpha"
        )

        // 1. 本机返回明确 envId 时：所有旧远端字段清零，写入本机地址与新 envId
        let switchedWithEnv = LunaMacConnectionModeResolver.resetRemoteConfigForLocalHost(
            localBaseURL: " http://127.0.0.1:8799 ",
            localEnvId: " env-local-beta ",
            previous: previousRemote
        )
        #expect(switchedWithEnv.mausBotURL == "http://127.0.0.1:8799")
        #expect(switchedWithEnv.mausBotToken.isEmpty)
        #expect(switchedWithEnv.mausBotEndpoints.isEmpty)
        #expect(switchedWithEnv.directConnectServerId.isEmpty)
        #expect(switchedWithEnv.directConnectCertFingerprint.isEmpty)
        #expect(switchedWithEnv.serverEnvironmentId == "env-local-beta")

        // 2. 本机无 envId（nil 或纯空白）时：旧远端 serverEnvironmentId 必须同步清零，绝不残留异机身份
        let switchedWithoutEnv = LunaMacConnectionModeResolver.resetRemoteConfigForLocalHost(
            localBaseURL: "http://127.0.0.1:8799",
            localEnvId: nil,
            previous: previousRemote
        )
        #expect(switchedWithoutEnv.mausBotURL == "http://127.0.0.1:8799")
        #expect(switchedWithoutEnv.mausBotToken.isEmpty)
        #expect(switchedWithoutEnv.mausBotEndpoints.isEmpty)
        #expect(switchedWithoutEnv.directConnectServerId.isEmpty)
        #expect(switchedWithoutEnv.directConnectCertFingerprint.isEmpty)
        #expect(switchedWithoutEnv.serverEnvironmentId.isEmpty)

        let switchedBlankEnv = LunaMacConnectionModeResolver.resetRemoteConfigForLocalHost(
            localBaseURL: "http://127.0.0.1:8799",
            localEnvId: "   ",
            previous: previousRemote
        )
        #expect(switchedBlankEnv.serverEnvironmentId.isEmpty)
    }

    @Test("v3 配对二维码与连接密钥完整保留直连自签证书指纹、serverId 且中转不绑指纹")
    func v3PairURLPreservesDirectCertFingerprintAndServerId() {
        let sharedFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let customIPv6FP = "sha256:fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
        let lanSpec = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.10:46619", priority: 10, certFingerprint: sharedFP)
        let ipv6Spec = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::10]:46619", priority: 25, certFingerprint: customIPv6FP)
        let relaySpec = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 50, certFingerprint: sharedFP)
        let exp = Date().timeIntervalSince1970 + 300

        let qrURL = LunaPairPayloadParser.buildV3PairURL(
            pairCode: "omb_pair_demo_123456",
            expiresAtEpochSeconds: exp,
            envId: "env-host-01",
            serverId: "luna-demo-srv-01",
            directConnectCertFingerprint: sharedFP,
            hostName: "Studio",
            endpoints: [lanSpec, ipv6Spec, relaySpec]
        )
        #expect(qrURL != nil)

        let parsed = LunaPairPayloadParser.parse(raw: qrURL!)
        #expect(parsed != nil)
        #expect(parsed?.format == .lunaPairV3)
        #expect(parsed?.envId == "env-host-01")
        #expect(parsed?.serverId == "luna-demo-srv-01")
        #expect(parsed?.directConnectCertFingerprint == sharedFP)
        #expect(parsed?.endpoints.count == 3)

        let parsedLAN = parsed?.endpoints.first(where: { $0.kind == .lan })
        let parsedIPv6 = parsed?.endpoints.first(where: { $0.kind == .ipv6Direct })
        let parsedRelay = parsed?.endpoints.first(where: { $0.kind == .publicEndpoint })
        #expect(parsedLAN?.url == "https://10.0.0.10:46619")
        #expect(parsedLAN?.certFingerprint == sharedFP)
        #expect(parsedIPv6?.certFingerprint == customIPv6FP)
        // 公网中转走公共 CA，绝不绑定自签直连指纹
        #expect(parsedRelay?.certFingerprint == nil)

        // LUNA-KEY-3 连接密钥往返同样完整保留指纹与 serverId
        let key = LunaPairPayloadParser.makeConnectionKey(from: qrURL!)
        #expect(key != nil)
        let parsedKey = LunaPairPayloadParser.parse(raw: key!)
        #expect(parsedKey?.serverId == "luna-demo-srv-01")
        #expect(parsedKey?.directConnectCertFingerprint == sharedFP)
        #expect(parsedKey?.endpoints.first(where: { $0.kind == .lan })?.certFingerprint == sharedFP)
    }

    @Test("v2 静态配对码支持多通道端点、直连证书指纹与 serverId 解析")
    func v2LegacyJSONSupportsMultiEndpointsAndCertFingerprint() {
        let fp = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let v2JSON = """
        {
          "v": 2,
          "type": "luna-unified-pair",
          "mausBotURL": "https://10.0.0.10:46619",
          "mausBotToken": "tok-legacy-demo",
          "envId": "env-v2-01",
          "serverId": "luna-v2-srv",
          "certFp": "\(fp)",
          "endpoints": [
            {"kind": "lan", "url": "https://10.0.0.10:46619", "p": 10},
            {"kind": "public", "url": "https://relay.example.com", "p": 50}
          ]
        }
        """
        let parsed = LunaPairPayloadParser.parse(raw: v2JSON)
        #expect(parsed != nil)
        #expect(parsed?.format == .lunaUnifiedV2)
        #expect(parsed?.serverId == "luna-v2-srv")
        #expect(parsed?.directConnectCertFingerprint == fp)
        #expect(parsed?.endpoints.count == 2)
        #expect(parsed?.endpoints.first(where: { $0.kind == .lan })?.certFingerprint == fp)
        #expect(parsed?.endpoints.first(where: { $0.kind == .publicEndpoint })?.certFingerprint == nil)
    }

    @Test("Mac 主控机仅监听 127.0.0.1:8799 时剔除不可达猜测 LAN 地址，绝不签发死密钥")
    func macPairingResolverRejectsUnreachableGuessedLocalHTTPWhenNoAuthoritativeEndpoints() {
        let guessed: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .lan, url: "http://10.0.0.85:8799", priority: 10),
            LunaPairEndpointSpec(kind: .bonjour, url: "http://Mac-mini.local:8799", priority: 20)
        ]
        // 8799 仅监听 127.0.0.1，局域网探测全部拒连 → reachableGuessedURLs 为空
        let resolved = LunaMacPairingEndpointResolver.resolvePublishableEndpoints(
            authoritative: [],
            guessedLocalHTTP: guessed,
            reachableGuessedURLs: []
        )
        #expect(resolved.isEmpty)

        // 若本机确实开启了 0.0.0.0:8799 且探测确认可达，则正常放行该可达地址
        let resolvedWithReachable = LunaMacPairingEndpointResolver.resolvePublishableEndpoints(
            authoritative: [],
            guessedLocalHTTP: guessed,
            reachableGuessedURLs: ["http://10.0.0.85:8799/"]
        )
        #expect(resolvedWithReachable.count == 1)
        #expect(resolvedWithReachable.first?.url == "http://10.0.0.85:8799")
    }

    @Test("Mac 主控机生成密钥 → 另一台 Mac 粘贴解析：保留伴生网关三路权威端点、剔除死 8799 且仅对自签直连绑 SPKI 指纹")
    func macToMacConnectionKeyRoundTripFiltersDeadLocalPortAndPreservesThreeTierEndpoints() {
        let certFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let authoritative: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.85:46619", priority: 10, certFingerprint: certFP),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.demo.example.com:46619", priority: 25, certFingerprint: certFP),
            LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 50, certFingerprint: certFP)
        ]
        let guessedDeadHTTP: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .lan, url: "http://10.0.0.85:8799", priority: 18),
            LunaPairEndpointSpec(kind: .bonjour, url: "http://Mac-mini.local:8799", priority: 22)
        ]

        // 1. 过滤掉拒连的明文 :8799，保留伴生网关权威三路端点
        let publishable = LunaMacPairingEndpointResolver.resolvePublishableEndpoints(
            authoritative: authoritative,
            guessedLocalHTTP: guessedDeadHTTP,
            reachableGuessedURLs: []
        )
        #expect(publishable.count == 3)
        #expect(!publishable.contains(where: { $0.url.contains(":8799") }))

        // 2. Mac mini 端签发 v3 二维码并编码为 LUNA-KEY-3 连接密钥
        let qrURL = LunaPairPayloadParser.buildV3PairURL(
            pairCode: "omb_pair_mac_to_mac_001",
            expiresAtEpochSeconds: Date().timeIntervalSince1970 + 300,
            envId: "env-mac-mini-01",
            serverId: "luna-srv-demo-01",
            directConnectCertFingerprint: certFP,
            hostName: "Host Mac",
            endpoints: publishable
        )
        #expect(qrURL != nil)
        let connectionKey = LunaPairPayloadParser.makeConnectionKey(from: qrURL!)
        #expect(connectionKey?.hasPrefix("LUNA-KEY-3.") == true)

        // 3. MacBook 端粘贴连接密钥解析并核验三路端点与 SPKI 指纹边界
        let parsedOnMacBook = LunaPairPayloadParser.parse(raw: "复制的连接密钥：\n\(connectionKey!)\n")
        #expect(parsedOnMacBook != nil)
        #expect(parsedOnMacBook?.pairCode == "omb_pair_mac_to_mac_001")
        #expect(parsedOnMacBook?.envId == "env-mac-mini-01")
        #expect(parsedOnMacBook?.serverId == "luna-srv-demo-01")
        #expect(parsedOnMacBook?.endpoints.count == 3)
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .lan })?.url == "https://10.0.0.85:46619")
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .lan })?.certFingerprint == certFP)
        // 正规 IPv6 域名（v6.demo.example.com）与公网中转走公共 CA，不绑自签指纹
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .ipv6Direct })?.url == "https://v6.demo.example.com:46619")
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .ipv6Direct })?.certFingerprint == nil)
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .publicEndpoint })?.url == "https://relay.example.com")
        #expect(parsedOnMacBook?.endpoints.first(where: { $0.kind == .publicEndpoint })?.certFingerprint == nil)
    }

    @Test("本机伴生网关探测 URL 仅对回环主控地址生效且跳过当前端口")
    func localCompanionCapabilityProbeURLsOnlyApplyToLoopback() {
        #expect(
            LunaMacPairingEndpointResolver.localCompanionCapabilityProbeURLs(for: "http://127.0.0.1:8799")
                == ["http://127.0.0.1:3010/api/capabilities", "http://127.0.0.1:3009/api/capabilities"]
        )
        #expect(
            LunaMacPairingEndpointResolver.localCompanionCapabilityProbeURLs(for: "http://127.0.0.1:3010")
                == ["http://127.0.0.1:3009/api/capabilities"]
        )
        #expect(
            LunaMacPairingEndpointResolver.localCompanionCapabilityProbeURLs(for: "https://relay.example.com").isEmpty
        )
    }

    @Test("首次配对三级竞速：LAN/IPv6 不可达时按分级超时自动回退公网中转并核验 serverId")
    func staggeredRaceFallsBackToRelayWhenDirectFailsAndRespectsTierTimeouts() async {
        let lan = LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.10:46619", priority: 10)
        let ipv6 = LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::10]:46619", priority: 25)
        let relay = LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 50)

        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [lan, ipv6, relay],
            expectedEnvId: "env-host-01",
            expectedServerId: "luna-demo-srv-01",
            isOnCellularOnly: false,
            skipIPv6Direct: false,
            tier1DelayMs: 0,
            tier2DelayMs: 20,
            tier3DelayMs: 40,
            timeoutSeconds: nil
        ) { spec, timeout in
            switch spec.kind {
            case .lan:
                #expect(timeout == LunaHappyEyeballsRacer.tier1TimeoutSeconds)
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 15, errorCode: "ECONNREFUSED")
            case .ipv6Direct:
                #expect(timeout == LunaHappyEyeballsRacer.tier2TimeoutSeconds)
                return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 25, errorCode: "TIMED_OUT")
            default:
                // 确认 L3 公网中转拿到完整的 4.5s 分级超时而非 1.2s 硬截断
                #expect(timeout == LunaHappyEyeballsRacer.tier3TimeoutSeconds)
                return LunaEndpointProbeOutcome(
                    endpoint: spec,
                    reachable: true,
                    latencyMs: 180,
                    returnedEnvId: nil,
                    returnedServerId: "luna-demo-srv-01",
                    hostName: "Studio"
                )
            }
        }

        #expect(winner != nil)
        #expect(winner?.endpoint.kind == .publicEndpoint)
        #expect(winner?.returnedServerId == "luna-demo-srv-01")
    }

    @Test("正规 IPv6 域名严禁绑定自签 SPKI 指纹，仅局域网与裸 IPv6 字面量入钉扎表")
    func ipv6DomainNeverPinsSelfSignedFingerprint() {
        let validFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

        #expect(LunaPairPayloadParser.requiresDirectTLSPinning(urlString: "https://10.0.0.10:46619", kind: .lan) == true)
        #expect(LunaPairPayloadParser.requiresDirectTLSPinning(urlString: "https://[2001:db8::1]:46619", kind: .ipv6Direct) == true)
        #expect(LunaPairPayloadParser.requiresDirectTLSPinning(urlString: "https://v6.example.com:46619", kind: .ipv6Direct) == false)
        #expect(LunaPairPayloadParser.requiresDirectTLSPinning(urlString: "https://relay.example.com", kind: .publicEndpoint) == false)

        let sanitizedDomain = LunaPairPayloadParser.sanitizeEndpoint(
            url: "https://v6.example.com:46619",
            explicitKind: "ipv6_direct",
            certFingerprint: validFP
        )
        #expect(sanitizedDomain.spec?.kind == .ipv6Direct)
        #expect(sanitizedDomain.spec?.certFingerprint == nil)

        let sanitizedLiteral = LunaPairPayloadParser.sanitizeEndpoint(
            url: "https://[2001:db8::1]:46619",
            explicitKind: "ipv6_direct",
            certFingerprint: validFP
        )
        #expect(sanitizedLiteral.spec?.certFingerprint == validFP)

        let pinStore = LunaDirectTLSPinningStore(userDefaults: nil)
        pinStore.replacePins(from: [
            LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.10:46619", certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::1]:46619", certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.com:46619", certFingerprint: validFP)
        ])
        pinStore.registerPin(urlString: "https://v6.example.com:46619", fingerprint: validFP)

        #expect(pinStore.expectedFingerprint(host: "10.0.0.10", port: 46619) == validFP)
        #expect(pinStore.expectedFingerprint(host: "2001:db8::1", port: 46619) == validFP)
        #expect(pinStore.expectedFingerprint(host: "v6.example.com", port: 46619) == nil)
    }

    @Test("服务端仅下发裸 IPv6 时只替换旧裸 IPv6，不误删正规 IPv6 域名端点；关开关时一并清理")
    func authoritativeServerMergePreservesIPv6DomainWhenServerOnlySendsLiteral() {
        let validFP = "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let existing: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.10:40001", priority: 10, certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.com:46619", priority: 20, certFingerprint: nil),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::old]:40001", priority: 25, certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40)
        ]

        // 1. 服务端仅下发新裸 IPv6 + 新 LAN：淘汰旧裸 IPv6 与旧 LAN，完好保留正规 IPv6 域名与 Relay
        let serverLiteralOnly: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .lan, url: "https://10.0.0.10:46619", priority: 10, certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://[2001:db8::new]:46619", priority: 20, certFingerprint: validFP),
            LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40)
        ]
        let merged1 = LunaEndpointListMerger.mergeAuthoritativeServerEndpoints(
            existing: existing,
            serverEndpoints: serverLiteralOnly,
            ipv6DirectEnabled: true
        )
        let urls1 = Set(merged1.map(\.url))
        #expect(urls1.contains("https://v6.example.com:46619"))
        #expect(urls1.contains("https://[2001:db8::new]:46619"))
        #expect(!urls1.contains("https://[2001:db8::old]:40001"))
        #expect(urls1.contains("https://10.0.0.10:46619"))
        #expect(!urls1.contains("https://10.0.0.10:40001"))
        #expect(urls1.contains("https://relay.example.com"))

        // 2. 服务端下发新 IPv6 域名时替换旧 IPv6 域名
        let serverDomainOnly: [LunaPairEndpointSpec] = [
            LunaPairEndpointSpec(kind: .ipv6Direct, url: "https://v6.example.com:51234", priority: 20, certFingerprint: nil),
            LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40)
        ]
        let merged2 = LunaEndpointListMerger.mergeAuthoritativeServerEndpoints(
            existing: merged1,
            serverEndpoints: serverDomainOnly,
            ipv6DirectEnabled: true
        )
        let urls2 = Set(merged2.map(\.url))
        #expect(urls2.contains("https://v6.example.com:51234"))
        #expect(!urls2.contains("https://v6.example.com:46619"))
        #expect(urls2.contains("https://[2001:db8::new]:46619"))

        // 3. 服务端关闭 ipv6DirectEnabled=false：两类 IPv6 端点一并清理，保留 Relay
        let mergedDisabled = LunaEndpointListMerger.mergeAuthoritativeServerEndpoints(
            existing: merged2,
            serverEndpoints: [LunaPairEndpointSpec(kind: .publicEndpoint, url: "https://relay.example.com", priority: 40)],
            ipv6DirectEnabled: false
        )
        #expect(!mergedDisabled.contains(where: { $0.kind == .ipv6Direct }))
        #expect(mergedDisabled.contains(where: { $0.url == "https://relay.example.com" }))
    }
}
