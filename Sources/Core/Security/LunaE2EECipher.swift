import CryptoKit
import Foundation

// BEGIN_LUNA_E2EE_CIPHER_CORE

/// 端到端加密通信角色（与 Relay 协议 `role: "mac" | "phone"` 严格一致）。
public enum LunaE2EERole: UInt8, Codable, Hashable, Sendable {
    case mac = 0x01
    case phone = 0x02

    public var wireName: String {
        switch self {
        case .mac: return "mac"
        case .phone: return "phone"
        }
    }

    public var opposite: LunaE2EERole {
        self == .mac ? .phone : .mac
    }

    public var sendDirection: LunaE2EEDirection {
        self == .mac ? .macToPhone : .phoneToMac
    }

    public var receiveDirection: LunaE2EEDirection {
        self == .mac ? .phoneToMac : .macToPhone
    }
}

/// 帧方向标识（Nonce 前 4 字节大端序，彻底消除双端 Nonce 冲突并防反射攻击）。
public enum LunaE2EEDirection: UInt32, Sendable {
    case macToPhone = 0x00000001
    case phoneToMac = 0x00000002

    public var bigEndianBytes: Data {
        var value = rawValue.bigEndian
        return Data(bytes: &value, count: 4)
    }
}

/// E2EE 加密、握手与校验错误类型。
public enum LunaE2EEError: Error, LocalizedError, Equatable, Sendable {
    case invalidKeyLength(expected: Int, actual: Int)
    case invalidBase64Key
    case invalidRoomID
    case invalidFrameLength(actual: Int)
    case unsupportedVersion(UInt8)
    case invalidHandshakeFrame
    case handshakeRoleMismatch
    case handshakeStaticKeyMismatch
    case handshakeAuthFailed
    case wrongDirection(expected: UInt32, actual: UInt32)
    case replayedSequence(received: UInt64, lastAccepted: UInt64)
    case sequenceOverflow
    case authenticationFailed
    case sessionNotReady

    public var errorDescription: String? {
        switch self {
        case .invalidKeyLength(let expected, let actual):
            return "安全密钥长度不正确（期望 \(expected) 字节，实际 \(actual) 字节）"
        case .invalidBase64Key:
            return "安全密钥格式无法识别"
        case .invalidRoomID:
            return "配对房间号格式无效"
        case .invalidFrameLength:
            return "收到不完整的加密数据包"
        case .unsupportedVersion(let v):
            return "不支持的加密协议版本（v\(v)）"
        case .invalidHandshakeFrame:
            return "安全握手数据包格式无效"
        case .handshakeRoleMismatch:
            return "对端角色与当前配对不匹配"
        case .handshakeStaticKeyMismatch:
            return "对端身份指纹与已配对设备不一致，已拦截连接"
        case .handshakeAuthFailed:
            return "安全握手验签失败，连接已被拒绝"
        case .wrongDirection:
            return "数据包方向异常，已丢弃"
        case .replayedSequence:
            return "检测到重复或过期数据包，已自动拦截"
        case .sequenceOverflow:
            return "当前会话消息数已达上限，需要重新握手"
        case .authenticationFailed:
            return "数据完整性校验失败，内容可能已被篡改"
        case .sessionNotReady:
            return "端到端加密会话尚未完成握手"
        }
    }
}

/// 协议常量（Swift CryptoKit 与 Node.js node:crypto 逐字节对齐）。
public enum LunaE2EEConstants {
    /// 加密数据帧版本字节：`[1B 0x01][12B Nonce][Ciphertext][16B GCM Tag]`
    public static let dataFrameVersion: UInt8 = 0x01
    /// Ephemeral ECDH 前向保密握手帧类型字节：`[1B 0x10][1B role][32B staticPub][32B ephPub][32B HMAC]`
    public static let handshakeFrameType: UInt8 = 0x10

    public static let keyByteCount = 32
    public static let nonceByteCount = 12
    public static let tagByteCount = 16
    public static let minDataFrameLength = 1 + nonceByteCount + tagByteCount // 29 bytes
    public static let handshakeFrameLength = 1 + 1 + 32 + 32 + 32 // 98 bytes

    public static let staticMacToPhoneInfo = Data("luna-e2ee-v1:mac-to-phone".utf8)
    public static let staticPhoneToMacInfo = Data("luna-e2ee-v1:phone-to-mac".utf8)
    public static let handshakeAuthInfo = Data("luna-e2ee-v1:handshake-auth".utf8)
    public static let pfsMacToPhoneInfo = Data("luna-e2ee-v1:pfs:mac-to-phone".utf8)
    public static let pfsPhoneToMacInfo = Data("luna-e2ee-v1:pfs:phone-to-mac".utf8)
}

/// 公钥工具：Raw 32 字节编解码与可视化安全指纹。
public enum LunaE2EEKeyCodec {
    public static func encodeRawBase64(_ rawBytes: Data) -> String {
        rawBytes.base64EncodedString()
    }

    public static func decodeRaw32Base64(_ base64: String) throws -> Data {
        let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = Data(base64Encoded: trimmed) else {
            throw LunaE2EEError.invalidBase64Key
        }
        guard data.count == LunaE2EEConstants.keyByteCount else {
            throw LunaE2EEError.invalidKeyLength(expected: LunaE2EEConstants.keyByteCount, actual: data.count)
        }
        return data
    }

    public static func publicKey(fromRawBase64 base64: String) throws -> Curve25519.KeyAgreement.PublicKey {
        let raw = try decodeRaw32Base64(base64)
        return try Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
    }

    public static func privateKey(fromRawBase64 base64: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        let raw = try decodeRaw32Base64(base64)
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
    }

    /// 供用户肉眼核对的 16 位十六进制短指纹（例如 `A1B2-C3D4-E5F6-0708`）。
    public static func fingerprint(forRawPublicKey rawPublicKey: Data) -> String {
        let digest = SHA256.hash(data: rawPublicKey)
        let bytes = Array(digest.prefix(8))
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { idx in
            let start = hex.index(hex.startIndex, offsetBy: idx)
            let end = hex.index(start, offsetBy: min(4, hex.count - idx))
            return String(hex[start..<end])
        }.joined(separator: "-")
    }

    /// 生成符合 Relay 协议要求的 64 字符小写十六进制房间号（256-bit 熵）。
    public static func generateRoomID() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { raw in
            raw.map { String(format: "%02x", $0) }.joined()
        }
    }

    public static func isValidRoomID(_ roomID: String) -> Bool {
        guard roomID.count == 64 else { return false }
        return roomID.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 102)
        }
    }
}

/// 单向/双向派生出的 AES-256 会话密钥对。
public struct LunaE2EESessionKeys: Sendable {
    public let macToPhone: SymmetricKey
    public let phoneToMac: SymmetricKey
    public let isForwardSecret: Bool

    public init(macToPhone: SymmetricKey, phoneToMac: SymmetricKey, isForwardSecret: Bool) {
        self.macToPhone = macToPhone
        self.phoneToMac = phoneToMac
        self.isForwardSecret = isForwardSecret
    }

    public func sendKey(for role: LunaE2EERole) -> SymmetricKey {
        role == .mac ? macToPhone : phoneToMac
    }

    public func receiveKey(for role: LunaE2EERole) -> SymmetricKey {
        role == .mac ? phoneToMac : macToPhone
    }

    /// 静态长期 X25519 密钥派生（极简模式 / 兼容模式）。
    public static func deriveStatic(
        myPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Curve25519.KeyAgreement.PublicKey,
        roomID: String
    ) throws -> LunaE2EESessionKeys {
        guard !roomID.isEmpty else { throw LunaE2EEError.invalidRoomID }
        let sharedSecret = try myPrivateKey.sharedSecretFromKeyAgreement(with: peerPublicKey)
        let salt = Data(roomID.utf8)
        let m2p = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: LunaE2EEConstants.staticMacToPhoneInfo,
            outputByteCount: LunaE2EEConstants.keyByteCount
        )
        let p2m = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: LunaE2EEConstants.staticPhoneToMacInfo,
            outputByteCount: LunaE2EEConstants.keyByteCount
        )
        return LunaE2EESessionKeys(macToPhone: m2p, phoneToMac: p2m, isForwardSecret: false)
    }

    /// 派生用于握手帧防 MITM 认证的 MAC 密钥。
    public static func deriveHandshakeAuthKey(
        myStaticPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerStaticPublicKey: Curve25519.KeyAgreement.PublicKey,
        roomID: String
    ) throws -> SymmetricKey {
        guard !roomID.isEmpty else { throw LunaE2EEError.invalidRoomID }
        let sharedSecret = try myStaticPrivateKey.sharedSecretFromKeyAgreement(with: peerStaticPublicKey)
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(roomID.utf8),
            sharedInfo: LunaE2EEConstants.handshakeAuthInfo,
            outputByteCount: LunaE2EEConstants.keyByteCount
        )
    }

    /// Ephemeral ECDH 前向保密会话密钥派生（Static DH + Ephemeral DH 双重混合 + 完整 Transcript Salt）。
    public static func deriveForwardSecret(
        role: LunaE2EERole,
        myStaticPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerStaticPublicKey: Curve25519.KeyAgreement.PublicKey,
        myEphemeralPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerEphemeralPublicKey: Curve25519.KeyAgreement.PublicKey,
        roomID: String
    ) throws -> LunaE2EESessionKeys {
        guard !roomID.isEmpty else { throw LunaE2EEError.invalidRoomID }
        let staticShared = try myStaticPrivateKey.sharedSecretFromKeyAgreement(with: peerStaticPublicKey)
        let ephemeralShared = try myEphemeralPrivateKey.sharedSecretFromKeyAgreement(with: peerEphemeralPublicKey)

        var combinedIKM = Data()
        combinedIKM.reserveCapacity(64)
        staticShared.withUnsafeBytes { combinedIKM.append(contentsOf: $0) }
        ephemeralShared.withUnsafeBytes { combinedIKM.append(contentsOf: $0) }

        let macStaticPub = role == .mac ? myStaticPrivateKey.publicKey.rawRepresentation : peerStaticPublicKey.rawRepresentation
        let phoneStaticPub = role == .phone ? myStaticPrivateKey.publicKey.rawRepresentation : peerStaticPublicKey.rawRepresentation
        let macEphPub = role == .mac ? myEphemeralPrivateKey.publicKey.rawRepresentation : peerEphemeralPublicKey.rawRepresentation
        let phoneEphPub = role == .phone ? myEphemeralPrivateKey.publicKey.rawRepresentation : peerEphemeralPublicKey.rawRepresentation

        var transcript = Data()
        transcript.append(contentsOf: roomID.utf8)
        transcript.append(macStaticPub)
        transcript.append(phoneStaticPub)
        transcript.append(macEphPub)
        transcript.append(phoneEphPub)
        let transcriptSalt = Data(SHA256.hash(data: transcript))

        let ikmKey = SymmetricKey(data: combinedIKM)
        let m2p = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikmKey,
            salt: transcriptSalt,
            info: LunaE2EEConstants.pfsMacToPhoneInfo,
            outputByteCount: LunaE2EEConstants.keyByteCount
        )
        let p2m = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikmKey,
            salt: transcriptSalt,
            info: LunaE2EEConstants.pfsPhoneToMacInfo,
            outputByteCount: LunaE2EEConstants.keyByteCount
        )
        return LunaE2EESessionKeys(macToPhone: m2p, phoneToMac: p2m, isForwardSecret: true)
    }
}

/// 认证前向保密握手器：每次连接收到 `peer` 后交换一次性临时 X25519 公钥并做 HMAC 防 MITM 验签。
public final class LunaE2EEHandshake {
    public let role: LunaE2EERole
    public let roomID: String
    private let myStaticPrivateKey: Curve25519.KeyAgreement.PrivateKey // gitleaks:allow
    private let peerStaticPublicKey: Curve25519.KeyAgreement.PublicKey
    private let myEphemeralPrivateKey: Curve25519.KeyAgreement.PrivateKey // gitleaks:allow

    public var myEphemeralPublicKeyRaw: Data {
        myEphemeralPrivateKey.publicKey.rawRepresentation
    }

    public init(
        role: LunaE2EERole,
        roomID: String,
        myStaticPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerStaticPublicKey: Curve25519.KeyAgreement.PublicKey,
        ephemeralPrivateKey: Curve25519.KeyAgreement.PrivateKey = Curve25519.KeyAgreement.PrivateKey() // gitleaks:allow
    ) throws {
        guard !roomID.isEmpty else { throw LunaE2EEError.invalidRoomID }
        self.role = role
        self.roomID = roomID
        self.myStaticPrivateKey = myStaticPrivateKey
        self.peerStaticPublicKey = peerStaticPublicKey
        self.myEphemeralPrivateKey = ephemeralPrivateKey
    }

    /// 构造 98 字节握手 Hello 帧：`[0x10][role 1B][myStaticPub 32B][myEphPub 32B][HMAC-SHA256 32B]`。
    public func makeHelloFrame() throws -> Data {
        let authKey = try LunaE2EESessionKeys.deriveHandshakeAuthKey(
            myStaticPrivateKey: myStaticPrivateKey,
            peerStaticPublicKey: peerStaticPublicKey,
            roomID: roomID
        )
        var header = Data()
        header.reserveCapacity(1 + 1 + 32 + 32)
        header.append(LunaE2EEConstants.handshakeFrameType)
        header.append(role.rawValue)
        header.append(myStaticPrivateKey.publicKey.rawRepresentation)
        header.append(myEphemeralPrivateKey.publicKey.rawRepresentation)

        var macInput = header
        macInput.append(contentsOf: roomID.utf8)
        let tag = Data(HMAC<SHA256>.authenticationCode(for: macInput, using: authKey))

        var frame = header
        frame.append(tag)
        return frame
    }

    /// 校验对端 Hello 帧并派生具备前向保密的 `LunaE2EECipher`。
    public func acceptPeerHelloFrame(_ frame: Data) throws -> LunaE2EECipher {
        guard frame.count == LunaE2EEConstants.handshakeFrameLength,
              frame.first == LunaE2EEConstants.handshakeFrameType else {
            throw LunaE2EEError.invalidHandshakeFrame
        }
        let peerRoleRaw = frame[frame.startIndex + 1]
        guard peerRoleRaw == role.opposite.rawValue else {
            throw LunaE2EEError.handshakeRoleMismatch
        }
        let peerStaticStart = frame.startIndex + 2
        let peerEphStart = peerStaticStart + 32
        let tagStart = peerEphStart + 32

        let announcedStaticPub = Data(frame[peerStaticStart..<peerEphStart])
        let peerEphPubRaw = Data(frame[peerEphStart..<tagStart])
        let receivedTag = Data(frame[tagStart..<frame.endIndex])

        // 严格核对对端静态公钥与配对时钉死（Pinned）的公钥逐字节一致
        guard constantTimeEqual(announcedStaticPub, peerStaticPublicKey.rawRepresentation) else {
            throw LunaE2EEError.handshakeStaticKeyMismatch
        }

        let authKey = try LunaE2EESessionKeys.deriveHandshakeAuthKey(
            myStaticPrivateKey: myStaticPrivateKey,
            peerStaticPublicKey: peerStaticPublicKey,
            roomID: roomID
        )
        var macInput = Data(frame[frame.startIndex..<tagStart])
        macInput.append(contentsOf: roomID.utf8)
        guard HMAC<SHA256>.isValidAuthenticationCode(receivedTag, authenticating: macInput, using: authKey) else {
            throw LunaE2EEError.handshakeAuthFailed
        }

        let peerEphPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerEphPubRaw)
        let sessionKeys = try LunaE2EESessionKeys.deriveForwardSecret(
            role: role,
            myStaticPrivateKey: myStaticPrivateKey,
            peerStaticPublicKey: peerStaticPublicKey,
            myEphemeralPrivateKey: myEphemeralPrivateKey,
            peerEphemeralPublicKey: peerEphPub,
            roomID: roomID
        )
        return try LunaE2EECipher(role: role, roomID: roomID, sessionKeys: sessionKeys)
    }

    private func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) { diff |= (a ^ b) }
        return diff == 0
    }
}

/// 核心端到端加密信封（AES-256-GCM + 单调递增 Nonce 防重放 + AAD 绑定房间与序号）。
/// 帧格式：`[1B version=0x01][4B direction BE][8B seq BE][ciphertext N B][16B GCM tag]`
public final class LunaE2EECipher: @unchecked Sendable {
    public let role: LunaE2EERole
    public let roomID: String
    public let isForwardSecret: Bool

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private let roomIDData: Data
    private let lock = NSLock()

    private var nextSendSeq: UInt64 = 1
    private var lastReceivedSeq: UInt64 = 0

    public init(role: LunaE2EERole, roomID: String, sessionKeys: LunaE2EESessionKeys) throws {
        guard !roomID.isEmpty else { throw LunaE2EEError.invalidRoomID }
        self.role = role
        self.roomID = roomID
        self.isForwardSecret = sessionKeys.isForwardSecret
        self.sendKey = sessionKeys.sendKey(for: role)
        self.receiveKey = sessionKeys.receiveKey(for: role)
        self.roomIDData = Data(roomID.utf8)
    }

    /// 便捷静态模式初始化（直接使用双端长期密钥）。
    public convenience init(
        role: LunaE2EERole,
        roomID: String,
        myPrivateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Curve25519.KeyAgreement.PublicKey
    ) throws {
        let keys = try LunaE2EESessionKeys.deriveStatic(
            myPrivateKey: myPrivateKey,
            peerPublicKey: peerPublicKey,
            roomID: roomID
        )
        try self.init(role: role, roomID: roomID, sessionKeys: keys)
    }

    public var currentSendSequence: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return nextSendSeq - 1
    }

    public var highestReceivedSequence: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return lastReceivedSeq
    }

    /// 将明文封包为二进制密文帧：`[1B version][12B Nonce][Ciphertext][16B Tag]`。
    public func seal(_ plaintext: Data) throws -> Data {
        lock.lock()
        guard nextSendSeq < UInt64.max else {
            lock.unlock()
            throw LunaE2EEError.sequenceOverflow
        }
        let seq = nextSendSeq
        nextSendSeq += 1
        lock.unlock()

        return try sealWithExplicitSequence(plaintext, sequence: seq)
    }

    /// 确定性封包（供跨端测试向量复用，内部自动调用）。
    internal func sealWithExplicitSequence(_ plaintext: Data, sequence seq: UInt64) throws -> Data {
        guard seq > 0 else { throw LunaE2EEError.replayedSequence(received: 0, lastAccepted: 0) }
        let nonceBytes = Self.makeNonceBytes(direction: role.sendDirection, sequence: seq)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let aad = Self.makeAAD(version: LunaE2EEConstants.dataFrameVersion, roomIDData: roomIDData, sequence: seq)

        let sealed = try AES.GCM.seal(plaintext, using: sendKey, nonce: nonce, authenticating: aad)
        var frame = Data()
        frame.reserveCapacity(1 + LunaE2EEConstants.nonceByteCount + sealed.ciphertext.count + LunaE2EEConstants.tagByteCount)
        frame.append(LunaE2EEConstants.dataFrameVersion)
        frame.append(nonceBytes)
        frame.append(sealed.ciphertext)
        frame.append(sealed.tag)
        return frame
    }

    /// 解包并严格验签 + 防篡改 + 防方向反射 + 防重放。
    public func open(_ frame: Data) throws -> Data {
        guard frame.count >= LunaE2EEConstants.minDataFrameLength else {
            throw LunaE2EEError.invalidFrameLength(actual: frame.count)
        }
        let version = frame[frame.startIndex]
        guard version == LunaE2EEConstants.dataFrameVersion else {
            throw LunaE2EEError.unsupportedVersion(version)
        }

        let nonceStart = frame.startIndex + 1
        let nonceEnd = nonceStart + LunaE2EEConstants.nonceByteCount
        let tagStart = frame.endIndex - LunaE2EEConstants.tagByteCount

        let nonceBytes = Data(frame[nonceStart..<nonceEnd])
        let ciphertext = Data(frame[nonceEnd..<tagStart])
        let tag = Data(frame[tagStart..<frame.endIndex])

        let directionRaw = Self.readUInt32BigEndian(nonceBytes, offset: 0)
        let expectedDir = role.receiveDirection.rawValue
        guard directionRaw == expectedDir else {
            throw LunaE2EEError.wrongDirection(expected: expectedDir, actual: directionRaw)
        }

        let seq = Self.readUInt64BigEndian(nonceBytes, offset: 4)
        lock.lock()
        let currentLast = lastReceivedSeq
        lock.unlock()
        guard seq > 0 && seq > currentLast else {
            throw LunaE2EEError.replayedSequence(received: seq, lastAccepted: currentLast)
        }

        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let aad = Self.makeAAD(version: version, roomIDData: roomIDData, sequence: seq)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)

        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(box, using: receiveKey, authenticating: aad)
        } catch {
            throw LunaE2EEError.authenticationFailed
        }

        // 仅在 AES-GCM 认证通过后推进防重放水位，防止伪造大序号包 DoS 锁死会话
        lock.lock()
        if seq > lastReceivedSeq {
            lastReceivedSeq = seq
        }
        lock.unlock()
        return plaintext
    }

    public static func makeNonceBytes(direction: LunaE2EEDirection, sequence: UInt64) -> Data {
        var data = Data()
        data.reserveCapacity(LunaE2EEConstants.nonceByteCount)
        data.append(direction.bigEndianBytes)
        var seqBE = sequence.bigEndian
        data.append(Data(bytes: &seqBE, count: 8))
        return data
    }

    public static func makeAAD(version: UInt8, roomIDData: Data, sequence: UInt64) -> Data {
        var aad = Data()
        aad.reserveCapacity(1 + roomIDData.count + 8)
        aad.append(version)
        aad.append(roomIDData)
        var seqBE = sequence.bigEndian
        aad.append(Data(bytes: &seqBE, count: 8))
        return aad
    }

    private static func readUInt32BigEndian(_ data: Data, offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
            | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8)
            | UInt32(data[base + 3])
    }

    private static func readUInt64BigEndian(_ data: Data, offset: Int) -> UInt64 {
        let base = data.startIndex + offset
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(data[base + i])
        }
        return value
    }
}

// END_LUNA_E2EE_CIPHER_CORE
