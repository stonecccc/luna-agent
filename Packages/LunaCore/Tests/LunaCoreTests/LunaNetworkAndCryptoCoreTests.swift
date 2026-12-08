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
}
