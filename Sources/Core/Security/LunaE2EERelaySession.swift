import CryptoKit
import Foundation

/// E2EE 端到端加密身份与配对钉扎存储（Keychain 持久化，100% 向后兼容旧直连配置）。
public final class LunaE2EEIdentityStore: @unchecked Sendable {
    public static let shared = LunaE2EEIdentityStore()

    public struct PinningStatus: Equatable, Sendable {
        public let localPublicKeyBase64: String
        public let localFingerprint: String
        public let peerPublicKeyBase64: String?
        public let peerFingerprint: String?
        public let roomID: String?
        public let relayWSURL: String?

        public var isPeerPinned: Bool {
            guard let peer = peerPublicKeyBase64, !peer.isEmpty else { return false }
            return true
        }

        public var isRelayE2EEReady: Bool {
            isPeerPinned
                && (roomID.map { LunaE2EEKeyCodec.isValidRoomID($0) } ?? false)
                && !(relayWSURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }

    private let lock = NSLock()
    private var cachedLocalPrivateKey: Curve25519.KeyAgreement.PrivateKey?

    public init() {}

    /// 读取或懒生成本机长期 X25519 私钥，永久安全存放在 LunaKeychain。
    public func loadOrCreateLocalPrivateKey() -> Curve25519.KeyAgreement.PrivateKey {
        lock.lock()
        if let cached = cachedLocalPrivateKey {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let storedB64 = LunaKeychain.loadE2EELocalPrivateKeyBase64(),
           let parsed = try? LunaE2EEKeyCodec.privateKey(fromRawBase64: storedB64) {
            lock.lock()
            cachedLocalPrivateKey = parsed
            lock.unlock()
            return parsed
        }

        let fresh = Curve25519.KeyAgreement.PrivateKey()
        LunaKeychain.saveE2EELocalPrivateKeyBase64(LunaE2EEKeyCodec.encodeRawBase64(fresh.rawRepresentation))
        lock.lock()
        cachedLocalPrivateKey = fresh
        lock.unlock()
        return fresh
    }

    public var localPublicKeyBase64: String {
        LunaE2EEKeyCodec.encodeRawBase64(loadOrCreateLocalPrivateKey().publicKey.rawRepresentation)
    }

    public var localFingerprint: String {
        LunaE2EEKeyCodec.fingerprint(forRawPublicKey: loadOrCreateLocalPrivateKey().publicKey.rawRepresentation)
    }

    /// 读取或为当前 Mac 端生成配对房间号（64 位小写 hex）。
    public func loadOrCreateRelayRoomID() -> String {
        if let existing = LunaKeychain.loadE2EERelayRoomID(), LunaE2EEKeyCodec.isValidRoomID(existing) {
            return existing
        }
        let fresh = LunaE2EEKeyCodec.generateRoomID()
        LunaKeychain.saveE2EERelayRoomID(fresh)
        return fresh
    }

    /// 扫码或配对成功后，将对端长期 X25519 公钥（及可选房间号、Relay 地址）钉死到 Keychain。
    /// 返回是否成功钉扎以及对端安全指纹。
    @discardableResult
    public func pinPeer(
        publicKeyBase64: String,
        roomID: String? = nil,
        relayWSURL: String? = nil
    ) throws -> String {
        let peerPub = try LunaE2EEKeyCodec.publicKey(fromRawBase64: publicKeyBase64)
        let canonicalB64 = LunaE2EEKeyCodec.encodeRawBase64(peerPub.rawRepresentation)
        _ = loadOrCreateLocalPrivateKey()
        LunaKeychain.saveE2EEPeerPublicKeyBase64(canonicalB64)

        if let room = roomID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           LunaE2EEKeyCodec.isValidRoomID(room) {
            LunaKeychain.saveE2EERelayRoomID(room)
        }
        if let ws = relayWSURL?.trimmingCharacters(in: .whitespacesAndNewlines), !ws.isEmpty {
            LunaKeychain.saveE2EERelayWSURL(ws)
        }
        return LunaE2EEKeyCodec.fingerprint(forRawPublicKey: peerPub.rawRepresentation)
    }

    public func pinnedPeerPublicKey() -> Curve25519.KeyAgreement.PublicKey? {
        guard let b64 = LunaKeychain.loadE2EEPeerPublicKeyBase64() else { return nil }
        return try? LunaE2EEKeyCodec.publicKey(fromRawBase64: b64)
    }

    public func currentStatus() -> PinningStatus {
        let localPub = loadOrCreateLocalPrivateKey().publicKey.rawRepresentation
        let peerB64 = LunaKeychain.loadE2EEPeerPublicKeyBase64()
        let peerFP = peerB64.flatMap { try? LunaE2EEKeyCodec.decodeRaw32Base64($0) }.map { LunaE2EEKeyCodec.fingerprint(forRawPublicKey: $0) }
        return PinningStatus(
            localPublicKeyBase64: LunaE2EEKeyCodec.encodeRawBase64(localPub),
            localFingerprint: LunaE2EEKeyCodec.fingerprint(forRawPublicKey: localPub),
            peerPublicKeyBase64: peerB64,
            peerFingerprint: peerFP,
            roomID: LunaKeychain.loadE2EERelayRoomID(),
            relayWSURL: LunaKeychain.loadE2EERelayWSURL()
        )
    }
}

/// Relay 端到端加密连接状态。
public enum LunaE2EERelayState: Equatable, Sendable {
    case legacyDirect           // 未配置 E2EE Relay，平滑走旧直连通道
    case disconnected
    case connecting
    case waitingForPeer
    case handshaking
    case encrypted(forwardSecret: Bool)
    case failed(String)
}

/// 基于现有纯盲转发 Relay 通道的端到端加密会话管理器。
/// 每次收到 `{"type":"peer"}` 自动执行 Ephemeral ECDH 握手实现前向保密；支持静态密钥向后兼容。
public actor LunaE2EERelaySession {
    public let role: LunaE2EERole
    private let identityStore: LunaE2EEIdentityStore
    private let allowStaticFallback: Bool

    public private(set) var state: LunaE2EERelayState = .legacyDirect
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private var activeRoomID: String?
    private var activeHandshake: LunaE2EEHandshake?
    private var activeCipher: LunaE2EECipher?
    private var staticFallbackCipher: LunaE2EECipher?

    private var onPlaintext: (@Sendable (Data) async -> Void)?
    private var onStateChange: (@Sendable (LunaE2EERelayState) async -> Void)?

    public init(
        role: LunaE2EERole,
        identityStore: LunaE2EEIdentityStore = .shared,
        allowStaticFallback: Bool = true
    ) {
        self.role = role
        self.identityStore = identityStore
        self.allowStaticFallback = allowStaticFallback
    }

    public func setHandlers(
        onPlaintext: (@Sendable (Data) async -> Void)? = nil,
        onStateChange: (@Sendable (LunaE2EERelayState) async -> Void)? = nil
    ) {
        self.onPlaintext = onPlaintext
        self.onStateChange = onStateChange
    }

    /// 尝试接入 E2EE Relay；若当前未配置 Relay 或未钉扎对端公钥，则静默保持 `.legacyDirect`，不破坏老连接。
    public func connectIfConfigured(
        relayWSURL overrideURL: String? = nil,
        roomID overrideRoomID: String? = nil
    ) async {
        let status = identityStore.currentStatus()
        let rawWS = (overrideURL ?? status.relayWSURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let room = (overrideRoomID ?? status.roomID ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !rawWS.isEmpty,
              let url = URL(string: rawWS),
              LunaE2EEKeyCodec.isValidRoomID(room),
              let peerPub = identityStore.pinnedPeerPublicKey() else {
            await updateState(.legacyDirect)
            return
        }

        disconnect()
        activeRoomID = room
        await updateState(.connecting)

        let localPriv = identityStore.loadOrCreateLocalPrivateKey()
        if allowStaticFallback {
            staticFallbackCipher = try? LunaE2EECipher(
                role: role,
                roomID: room,
                myPrivateKey: localPriv,
                peerPublicKey: peerPub
            )
        }

        let task = LunaNetworkTransport.shared.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()

        do {
            let joinPayload = #"{"type":"join","room":"\#(room)","role":"\#(role.wireName)"}"#
            try await task.send(.string(joinPayload))
            await updateState(.waitingForPeer)
            startReceiveLoop(task: task, roomID: room, localPriv: localPriv, peerPub: peerPub)
        } catch {
            await updateState(.failed("无法加入安全中继房间"))
            disconnect()
        }
    }

    public func disconnect() {
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        activeHandshake = nil
        activeCipher = nil
        staticFallbackCipher = nil
    }

    /// 加密并发送业务明文帧（Relay 仅见密文二进制帧）。
    public func sendEncrypted(_ plaintext: Data) async throws {
        guard let task = webSocketTask else { throw LunaE2EEError.sessionNotReady }
        guard let cipher = activeCipher ?? (allowStaticFallback ? staticFallbackCipher : nil) else {
            throw LunaE2EEError.sessionNotReady
        }
        let frame = try cipher.seal(plaintext)
        try await task.send(.data(frame))
    }

    private func startReceiveLoop(
        task: URLSessionWebSocketTask,
        roomID: String,
        localPriv: Curve25519.KeyAgreement.PrivateKey,
        peerPub: Curve25519.KeyAgreement.PublicKey
    ) {
        receiveLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    switch message {
                    case .string(let text):
                        await self.handleControlText(text, task: task, roomID: roomID, localPriv: localPriv, peerPub: peerPub)
                    case .data(let binary):
                        await self.handleBinaryFrame(binary)
                    @unknown default:
                        break
                    }
                } catch {
                    if let self, !Task.isCancelled {
                        await self.updateState(.disconnected)
                    }
                    return
                }
            }
        }
    }

    private func handleControlText(
        _ text: String,
        task: URLSessionWebSocketTask,
        roomID: String,
        localPriv: Curve25519.KeyAgreement.PrivateKey,
        peerPub: Curve25519.KeyAgreement.PublicKey
    ) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "ready":
            await updateState(.waitingForPeer)
        case "peer":
            // 对端上线：立即生成一次性 Ephemeral 密钥对并发送认证握手帧，实现前向保密
            do {
                let handshake = try LunaE2EEHandshake(
                    role: role,
                    roomID: roomID,
                    myStaticPrivateKey: localPriv,
                    peerStaticPublicKey: peerPub
                )
                activeHandshake = handshake
                activeCipher = nil
                await updateState(.handshaking)
                let hello = try handshake.makeHelloFrame()
                try await task.send(.data(hello))
            } catch {
                await updateState(.failed(APIClient.friendlyErrorMessage(error, fallback: "端到端加密连接中断，请稍后重试。")))
            }
        case "left":
            // 对端离线：立即销毁本次会话临时密钥，防止重用
            activeHandshake = nil
            activeCipher = nil
            await updateState(.waitingForPeer)
        default:
            break
        }
    }

    private func handleBinaryFrame(_ frame: Data) async {
        guard let first = frame.first else { return }

        if first == LunaE2EEConstants.handshakeFrameType {
            guard let handshake = activeHandshake else { return }
            do {
                let cipher = try handshake.acceptPeerHelloFrame(frame)
                activeCipher = cipher
                activeHandshake = nil
                await updateState(.encrypted(forwardSecret: true))
            } catch {
                activeCipher = nil
                await updateState(.failed(APIClient.friendlyErrorMessage(error, fallback: "端到端加密连接中断，请稍后重试。")))
            }
            return
        }

        if first == LunaE2EEConstants.dataFrameVersion {
            if let cipher = activeCipher {
                if let plaintext = try? cipher.open(frame) {
                    await onPlaintext?(plaintext)
                }
            } else if allowStaticFallback, let fallback = staticFallbackCipher {
                if let plaintext = try? fallback.open(frame) {
                    if state != .encrypted(forwardSecret: false) {
                        await updateState(.encrypted(forwardSecret: false))
                    }
                    await onPlaintext?(plaintext)
                }
            }
        }
    }

    private func updateState(_ next: LunaE2EERelayState) async {
        state = next
        await onStateChange?(next)
    }
}
