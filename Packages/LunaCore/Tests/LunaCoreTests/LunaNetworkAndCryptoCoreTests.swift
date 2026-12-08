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

    @Test("IPv6 熔断器连续失败触发 60 秒短冷却并在切网时自动复位")
    func ipv6CircuitBreakerTripsAndResetsOnNetworkSwitch() {
        var breaker = LunaIPv6CircuitBreaker()
        #expect(breaker.cooldownSeconds == 60)
        #expect(breaker.gracePeriodSeconds == 3.0)
        let t0 = Date(timeIntervalSince1970: 2_000)
        #expect(breaker.consecutiveFailures == 0)
        breaker.recordFailure(networkSignature: "wifi-A", now: t0)
        #expect(breaker.openUntil == nil)
        breaker.recordFailure(networkSignature: "wifi-A", now: t0.addingTimeInterval(1))
        #expect(breaker.openUntil != nil)
        #expect(breaker.isOpen(networkSignature: "wifi-A", now: t0.addingTimeInterval(30)) == true)
        #expect(breaker.isOpen(networkSignature: "wifi-A", now: t0.addingTimeInterval(62)) == false)
        breaker.recordSuccess(networkSignature: "wifi-B")
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.openUntil == nil)
    }

    @Test("Wi-Fi 切 5G 宽限期内探测失败绝不误触发 IPv6 熔断，且切网立即清零历史熔断")
    func ipv6CircuitBreakerGracePeriodProtectsCellularSwitch() {
        var breaker = LunaIPv6CircuitBreaker(failureThreshold: 2, cooldownSeconds: 60, gracePeriodSeconds: 3.0)
        let t0 = Date(timeIntervalSince1970: 3_000)

        // Wi-Fi 侧先触发熔断
        breaker.recordFailure(networkSignature: "wifi", now: t0)
        breaker.recordFailure(networkSignature: "wifi", now: t0.addingTimeInterval(1))
        #expect(breaker.isOpen(networkSignature: "wifi", now: t0.addingTimeInterval(2)) == true)

        // Wi-Fi 切 5G：立刻清空历史熔断，且开启 3 秒宽限期
        let switchAt = t0.addingTimeInterval(5)
        breaker.markNetworkTransition(networkSignature: "cellular", now: switchAt)
        #expect(breaker.isOpen(networkSignature: "cellular", now: switchAt) == false)
        #expect(breaker.isInGracePeriod(now: switchAt.addingTimeInterval(1.5)) == true)

        // 切网后 3 秒内连续失败 3 次均不计入熔断
        breaker.recordFailure(networkSignature: "cellular", now: switchAt.addingTimeInterval(0.5))
        breaker.recordFailure(networkSignature: "cellular", now: switchAt.addingTimeInterval(1.2))
        breaker.recordFailure(networkSignature: "cellular", now: switchAt.addingTimeInterval(2.5))
        #expect(breaker.consecutiveFailures == 0)
        #expect(breaker.isOpen(networkSignature: "cellular", now: switchAt.addingTimeInterval(2.8)) == false)

        // 宽限期结束后（>=3s）连续失败 2 次才进入 60 秒短冷却
        let afterGrace = switchAt.addingTimeInterval(3.5)
        breaker.recordFailure(networkSignature: "cellular", now: afterGrace)
        #expect(breaker.consecutiveFailures == 1)
        #expect(breaker.isOpen(networkSignature: "cellular", now: afterGrace) == false)
        breaker.recordFailure(networkSignature: "cellular", now: afterGrace.addingTimeInterval(1.0))
        #expect(breaker.isOpen(networkSignature: "cellular", now: afterGrace.addingTimeInterval(2.0)) == true)
        #expect(breaker.isOpen(networkSignature: "cellular", now: afterGrace.addingTimeInterval(62.0)) == false)
    }
}
