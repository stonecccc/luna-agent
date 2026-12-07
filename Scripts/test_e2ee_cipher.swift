#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Security/LunaE2EECipher.swift 的核心逻辑，
// 验证 X25519 + HKDF-SHA256 + AES-256-GCM + Ephemeral ECDH 前向保密、防篡改、防重放、防反射与跨端确定性向量。
// 运行方式：swift Scripts/test_e2ee_cipher.swift [--emit-vectors]

let emitVectors = CommandLine.arguments.contains("--emit-vectors")
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Core/Security/LunaE2EECipher.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_LUNA_E2EE_CIPHER_CORE"
let endMarker = "// END_LUNA_E2EE_CIPHER_CORE"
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

\(coreCode)

let emitVectors = \(emitVectors ? "true" : "false")
var passed = 0
var failed = 0

func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        if !emitVectors { print("✅ PASS [\\(name)]") }
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)] \\(detail)\\n", stderr)
        failed += 1
    }
}

func expectThrows(_ name: String, expected: LunaE2EEError, _ block: () throws -> Void) {
    do {
        try block()
        fputs("❌ FAIL [\\(name)] expected error \\(expected), but succeeded\\n", stderr)
        failed += 1
    } catch let err as LunaE2EEError {
        if err == expected {
            if !emitVectors { print("✅ PASS [\\(name)]") }
            passed += 1
        } else {
            fputs("❌ FAIL [\\(name)] expected \\(expected), got \\(err)\\n", stderr)
            failed += 1
        }
    } catch {
        fputs("❌ FAIL [\\(name)] unexpected error \\(error)\\n", stderr)
        failed += 1
    }
}

func hexToData(_ hex: String) -> Data {
    var bytes: [UInt8] = []
    var idx = hex.startIndex
    while idx < hex.endIndex {
        let next = hex.index(idx, offsetBy: 2)
        bytes.append(UInt8(hex[idx..<next], radix: 16)!)
        idx = next
    }
    return Data(bytes)
}

func dataToHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

// 1. Raw 32 字节编解码与非法密钥校验
let samplePriv = Curve25519.KeyAgreement.PrivateKey()
let samplePubB64 = LunaE2EEKeyCodec.encodeRawBase64(samplePriv.publicKey.rawRepresentation)
let decodedPub = try! LunaE2EEKeyCodec.publicKey(fromRawBase64: samplePubB64)
expect("Raw 32B 公钥 Base64 往返一致", decodedPub.rawRepresentation == samplePriv.publicKey.rawRepresentation)
expect("安全指纹格式为 4 组 4 位大写 HEX", LunaE2EEKeyCodec.fingerprint(forRawPublicKey: decodedPub.rawRepresentation).count == 19)
expectThrows("拒绝空 Base64 公钥", expected: .invalidBase64Key) {
    _ = try LunaE2EEKeyCodec.publicKey(fromRawBase64: "   ")
}
expectThrows("拒绝非 32 字节公钥", expected: .invalidKeyLength(expected: 32, actual: 16)) {
    _ = try LunaE2EEKeyCodec.publicKey(fromRawBase64: Data(repeating: 0xAB, count: 16).base64EncodedString())
}

// 2. 房间号生成与校验
let genRoom = LunaE2EEKeyCodec.generateRoomID()
expect("生成合法 64 位小写 hex 房间号", LunaE2EEKeyCodec.isValidRoomID(genRoom))
expect("拒绝含大写字符的非法房间号", !LunaE2EEKeyCodec.isValidRoomID(genRoom.uppercased()))
expect("拒绝短房间号", !LunaE2EEKeyCodec.isValidRoomID("abcd"))

// 3. 静态 X25519 + HKDF-SHA256 + AES-256-GCM 双向加解密
let macStatic = Curve25519.KeyAgreement.PrivateKey()
let phoneStatic = Curve25519.KeyAgreement.PrivateKey()
let room = LunaE2EEKeyCodec.generateRoomID()

let macStaticCipher = try! LunaE2EECipher(role: .mac, roomID: room, myPrivateKey: macStatic, peerPublicKey: phoneStatic.publicKey)
let phoneStaticCipher = try! LunaE2EECipher(role: .phone, roomID: room, myPrivateKey: phoneStatic, peerPublicKey: macStatic.publicKey)

let msg1 = Data(#"{"type":"prompt","text":"你好 Luna E2EE 🔒"}"#.utf8)
let frame1 = try! macStaticCipher.seal(msg1)
expect("帧长度等于 1 + 12 + 明文长度 + 16", frame1.count == 29 + msg1.count)
expect("帧首字节版本为 0x01", frame1.first == 0x01)
let opened1 = try! phoneStaticCipher.open(frame1)
expect("Mac -> Phone 静态模式解密还原一致", opened1 == msg1)

let emptyPayload = Data()
let emptyFrame = try! phoneStaticCipher.seal(emptyPayload)
expect("空明文帧长为 29 字节", emptyFrame.count == 29)
expect("Phone -> Mac 空明文解密一致", (try! macStaticCipher.open(emptyFrame)) == emptyPayload)

let largePayload = Data((0..<65536).map { UInt8($0 & 0xFF) })
let largeFrame = try! macStaticCipher.seal(largePayload)
expect("64KB 大消息加密解密一致", (try! phoneStaticCipher.open(largeFrame)) == largePayload)

// 4. 防篡改校验（版本、方向、序号、密文、Tag）
var tamperedVersion = frame1; tamperedVersion[0] = 0x02
expectThrows("篡改版本字节拒绝", expected: .unsupportedVersion(0x02)) {
    _ = try phoneStaticCipher.open(tamperedVersion)
}

var tamperedDir = frame1; tamperedDir[4] ^= 0x01
expectThrows("篡改方向字节拒绝", expected: .wrongDirection(expected: 0x00000001, actual: 0x00000000)) {
    _ = try phoneStaticCipher.open(tamperedDir)
}

let frame3 = try! macStaticCipher.seal(Data("third".utf8))
var tamperedSeq = frame3; tamperedSeq[12] ^= 0x04 // 改动 seq，保持大于 lastReceivedSeq 但 AAD/Nonce 失效
expectThrows("篡改序号字节触发 GCM 认证失败", expected: .authenticationFailed) {
    _ = try phoneStaticCipher.open(tamperedSeq)
}

var tamperedCiphertext = frame3; tamperedCiphertext[15] ^= 0xFF
expectThrows("篡改密文触发 GCM 认证失败", expected: .authenticationFailed) {
    _ = try phoneStaticCipher.open(tamperedCiphertext)
}

var tamperedTag = frame3; tamperedTag[tamperedTag.count - 1] ^= 0x01
expectThrows("篡改 Tag 触发 GCM 认证失败", expected: .authenticationFailed) {
    _ = try phoneStaticCipher.open(tamperedTag)
}

expect("伪造大序号认证失败不污染防重放水位，合法 frame3 仍可正常解密", (try! phoneStaticCipher.open(frame3)) == Data("third".utf8))

// 5. 防重放与防反射攻击
expectThrows("重放已接收 frame3 被拦截", expected: .replayedSequence(received: 3, lastAccepted: 3)) {
    _ = try phoneStaticCipher.open(frame3)
}
expectThrows("重放旧序号 frame1 被拦截", expected: .replayedSequence(received: 1, lastAccepted: 3)) {
    _ = try phoneStaticCipher.open(frame1)
}
expectThrows("Mac 拒绝自己发出的反射帧", expected: .wrongDirection(expected: 0x00000002, actual: 0x00000001)) {
    _ = try macStaticCipher.open(frame3)
}

// 6. 跨房间隔离
let otherRoom = LunaE2EEKeyCodec.generateRoomID()
let otherRoomPhoneCipher = try! LunaE2EECipher(role: .phone, roomID: otherRoom, myPrivateKey: phoneStatic, peerPublicKey: macStatic.publicKey)
let frame4 = try! macStaticCipher.seal(Data("cross-room-secret".utf8))
expectThrows("不同房间号解密直接失败", expected: .authenticationFailed) {
    _ = try otherRoomPhoneCipher.open(frame4)
}

// 7. Ephemeral ECDH 前向保密握手与防 MITM
let macHandshake1 = try! LunaE2EEHandshake(role: .mac, roomID: room, myStaticPrivateKey: macStatic, peerStaticPublicKey: phoneStatic.publicKey)
let phoneHandshake1 = try! LunaE2EEHandshake(role: .phone, roomID: room, myStaticPrivateKey: phoneStatic, peerStaticPublicKey: macStatic.publicKey)

let macHello1 = try! macHandshake1.makeHelloFrame()
let phoneHello1 = try! phoneHandshake1.makeHelloFrame()
expect("握手 Hello 帧严格为 98 字节且类型 0x10", macHello1.count == 98 && macHello1.first == 0x10 && phoneHello1.count == 98)

// MITM 攻击测试
var mitmStatic = phoneHello1; mitmStatic[5] ^= 0x01
expectThrows("MITM 替换对端静态公钥被钉扎拦截", expected: .handshakeStaticKeyMismatch) {
    _ = try macHandshake1.acceptPeerHelloFrame(mitmStatic)
}
var mitmEph = phoneHello1; mitmEph[40] ^= 0x01
expectThrows("MITM 篡改对端临时公钥触发 HMAC 验签失败", expected: .handshakeAuthFailed) {
    _ = try macHandshake1.acceptPeerHelloFrame(mitmEph)
}
var mitmRole = phoneHello1; mitmRole[1] = LunaE2EERole.mac.rawValue
expectThrows("伪造同角色握手帧被拦截", expected: .handshakeRoleMismatch) {
    _ = try macHandshake1.acceptPeerHelloFrame(mitmRole)
}

let macPFS1 = try! macHandshake1.acceptPeerHelloFrame(phoneHello1)
let phonePFS1 = try! phoneHandshake1.acceptPeerHelloFrame(macHello1)
expect("握手后启用前向保密标记", macPFS1.isForwardSecret && phonePFS1.isForwardSecret)

let pfsPlain = Data("前向保密测试消息".utf8)
let pfsFrame1 = try! macPFS1.seal(pfsPlain)
expect("PFS 会话 Mac -> Phone 加解密成功", (try! phonePFS1.open(pfsFrame1)) == pfsPlain)

let pfsReply = Data("Phone PFS ACK".utf8)
let pfsFrame2 = try! phonePFS1.seal(pfsReply)
expect("PFS 会话 Phone -> Mac 加解密成功", (try! macPFS1.open(pfsFrame2)) == pfsReply)

// 二次重连握手产生完全不同的会话密钥（前向保密验证）
let macHandshake2 = try! LunaE2EEHandshake(role: .mac, roomID: room, myStaticPrivateKey: macStatic, peerStaticPublicKey: phoneStatic.publicKey)
let phoneHandshake2 = try! LunaE2EEHandshake(role: .phone, roomID: room, myStaticPrivateKey: phoneStatic, peerStaticPublicKey: macStatic.publicKey)
let macHello2 = try! macHandshake2.makeHelloFrame()
let phoneHello2 = try! phoneHandshake2.makeHelloFrame()
let macPFS2 = try! macHandshake2.acceptPeerHelloFrame(phoneHello2)
let phonePFS2 = try! phoneHandshake2.acceptPeerHelloFrame(macHello2)
let pfsSession2Frame1 = try! macPFS2.seal(pfsPlain)
let pfsSession2Frame2 = try! macPFS2.seal(pfsPlain)
expectThrows("旧会话无法解密新会话的 PFS 密文帧（即使序号更高）", expected: .authenticationFailed) {
    _ = try phonePFS1.open(pfsSession2Frame2)
}
expect("新会话正常解密自身 PFS 密文帧", (try! phonePFS2.open(pfsSession2Frame1)) == pfsPlain && (try! phonePFS2.open(pfsSession2Frame2)) == pfsPlain)

// 8. 确定性跨端互通向量（Swift CryptoKit <-> Node.js node:crypto）
let vecRoom = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
let vecMacStaticPriv = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hexToData("101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f"))
let vecPhoneStaticPriv = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hexToData("303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f"))
let vecMacEphPriv = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hexToData("505152535455565758595a5b5c5d5e5f606162636465666768696a6b6c6d6e6f"))
let vecPhoneEphPriv = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hexToData("707172737475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f"))

let vecStaticMac = try! LunaE2EECipher(role: .mac, roomID: vecRoom, myPrivateKey: vecMacStaticPriv, peerPublicKey: vecPhoneStaticPriv.publicKey)
let vecStaticPhone = try! LunaE2EECipher(role: .phone, roomID: vecRoom, myPrivateKey: vecPhoneStaticPriv, peerPublicKey: vecMacStaticPriv.publicKey)
let vecPlaintext = Data(#"{"hello":"luna-e2ee-v1","seq":1}"#.utf8)
let vecStaticM2PFrame = try! vecStaticMac.seal(vecPlaintext)
let vecStaticP2MFrame = try! vecStaticPhone.seal(Data("ack-from-phone".utf8))

let vecMacHS = try! LunaE2EEHandshake(role: .mac, roomID: vecRoom, myStaticPrivateKey: vecMacStaticPriv, peerStaticPublicKey: vecPhoneStaticPriv.publicKey, ephemeralPrivateKey: vecMacEphPriv)
let vecPhoneHS = try! LunaE2EEHandshake(role: .phone, roomID: vecRoom, myStaticPrivateKey: vecPhoneStaticPriv, peerStaticPublicKey: vecMacStaticPriv.publicKey, ephemeralPrivateKey: vecPhoneEphPriv)
let vecMacHello = try! vecMacHS.makeHelloFrame()
let vecPhoneHello = try! vecPhoneHS.makeHelloFrame()
let vecPFSMac = try! vecMacHS.acceptPeerHelloFrame(vecPhoneHello)
let vecPFSPhone = try! vecPhoneHS.acceptPeerHelloFrame(vecMacHello)
let vecPFSM2PFrame = try! vecPFSMac.seal(vecPlaintext)
let vecPFSP2MFrame = try! vecPFSPhone.seal(Data("pfs-ack-from-phone".utf8))

expect("确定性向量静态双端互解", (try! vecStaticPhone.open(vecStaticM2PFrame)) == vecPlaintext)
expect("确定性向量 PFS 双端互解", (try! vecPFSPhone.open(vecPFSM2PFrame)) == vecPlaintext)

if emitVectors {
    let out: [String: String] = [
        "room": vecRoom,
        "macStaticPubHex": dataToHex(vecMacStaticPriv.publicKey.rawRepresentation),
        "phoneStaticPubHex": dataToHex(vecPhoneStaticPriv.publicKey.rawRepresentation),
        "macEphPubHex": dataToHex(vecMacEphPriv.publicKey.rawRepresentation),
        "phoneEphPubHex": dataToHex(vecPhoneEphPriv.publicKey.rawRepresentation),
        "macHelloHex": dataToHex(vecMacHello),
        "phoneHelloHex": dataToHex(vecPhoneHello),
        "staticM2PFrameHex": dataToHex(vecStaticM2PFrame),
        "staticP2MFrameHex": dataToHex(vecStaticP2MFrame),
        "pfsM2PFrameHex": dataToHex(vecPFSM2PFrame),
        "pfsP2MFrameHex": dataToHex(vecPFSP2MFrame)
    ]
    let json = try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    print(String(data: json, encoding: .utf8)!)
} else {
    print("\\nRESULT: \\(passed) passed, \\(failed) failed")
}
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna_e2ee_test_\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let harnessFile = tmpDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessFile, atomically: true, encoding: .utf8)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
proc.arguments = [harnessFile.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
