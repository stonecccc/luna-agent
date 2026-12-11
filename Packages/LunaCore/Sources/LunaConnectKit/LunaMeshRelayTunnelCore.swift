import Foundation
import Security

/// 公网中转隧道配置与探测回退策略（零个人数据，支持默认官方 llmrelay.ai 与私有化覆盖）
public enum LunaMeshRelayConfig: Sendable {
    public static let officialRelayBaseURL = "https://llmrelay.ai"
    public static let tunnelPath = "/luna-mesh/tunnel"
    public static let nodeRoutePrefix = "/n/"
    /// 转发到本地回环服务时强制注入的代理来源头，确保 OpenMausBot 始终执行远程 Bearer 鉴权
    public static let forwardedClientIP = "203.0.113.10"

    /// 解析当前部署模式下的公网中转根地址（官方默认 llmrelay.ai；私有化自动剥离 /v1 尾缀）。
    public static func resolveRelayBaseURL(
        deploymentModeRaw: String,
        customRelayBaseURL: String
    ) -> String? {
        let mode = deploymentModeRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleaned = normalizedRelayOrigin(customRelayBaseURL)
        if mode == "private_deployment" || mode == "private" {
            return cleaned.isEmpty ? nil : cleaned
        }
        return cleaned.isEmpty ? officialRelayBaseURL : cleaned
    }

    public static func normalizedRelayOrigin(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if !s.contains("://") {
            s = "https://\(s)"
        }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/v1") {
            s = String(s.dropLast(3))
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            return ""
        }
        return s
    }

    public static func tunnelWebSocketURL(from relayBaseURL: String) -> URL? {
        let base = normalizedRelayOrigin(relayBaseURL)
        guard !base.isEmpty, var comps = URLComponents(string: base) else { return nil }
        switch comps.scheme?.lowercased() {
        case "https": comps.scheme = "wss"
        case "http": comps.scheme = "ws"
        default: return nil
        }
        comps.path = tunnelPath
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    public static func publicNodeBaseURL(relayBaseURL: String, nodeId: String) -> String? {
        let base = normalizedRelayOrigin(relayBaseURL)
        let cleanId = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, LunaMeshRelayIdentity.isValidNodeId(cleanId) else { return nil }
        return "\(base)\(nodeRoutePrefix)\(cleanId)"
    }

    /// 当 `/api/luna/ping` 未返回 `{ok:true}` JSON 时，决定是否允许回退探测 `/.well-known/openmausbot/environment`：
    /// - 原版 OpenMausBot 通过代理/公网中转访问 `/api/luna/ping` 会返回 `403`（`serverError.auth.proxyPair`）、`401` 或 `404`；
    /// - 部分前端反代会返回 `200` HTML；以上均允许回退 `.well-known` 核验真实身份；
    /// - 仅限流 `429` 或服务端故障 `5xx` 直接判不可达。
    public static func shouldFallbackToEnvironmentAfterPingStatus(_ statusCode: Int) -> Bool {
        if statusCode == 429 || (500...599).contains(statusCode) {
            return false
        }
        return statusCode == 200 || statusCode == 401 || statusCode == 403 || statusCode == 404 || statusCode == 405
    }
}

/// 宿主节点公网中转身份生成与格式校验（对齐 Relay/src/mesh-relay-agent.mjs 的 NODE_ID_RE 与密钥长度要求）
public enum LunaMeshRelayIdentity: Sendable {
    private static let allowedCharset = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")

    public static func isValidNodeId(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 64 else { return false }
        return trimmed.unicodeScalars.allSatisfy { allowedCharset.contains($0) }
    }

    public static func isValidTunnelSecret(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 24 && trimmed.count <= 256
    }

    public static func generateNodeId() -> String {
        let raw = randomBase64URL(byteCount: 12)
        return "ln_\(raw)"
    }

    public static func generateTunnelSecret() -> String {
        randomBase64URL(byteCount: 32)
    }

    private static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: max(8, byteCount))
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for idx in bytes.indices {
                bytes[idx] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum LunaMeshRelayServerFrame: Equatable, Sendable {
    case registered(nodeId: String)
    case pong
    case reqStart(rid: String, method: String, path: String, headers: [String: String])
    case reqBody(rid: String, data: Data)
    case reqEnd(rid: String)
    case reqAbort(rid: String)
}

/// 与 `Relay/src/mesh-relay.mjs` 字节级对齐的隧道帧编解码器
public enum LunaMeshRelayWireCodec: Sendable {
    public static let maxChunkBytes = 128 * 1024

    private static let hopByHopHeaders: Set<String> = [
        "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
        "te", "trailer", "transfer-encoding", "upgrade", "host",
        "x-forwarded-for", "x-forwarded-host", "x-forwarded-proto", "x-real-ip",
        "cf-connecting-ip", "cf-ipcountry", "cf-ray", "cf-visitor",
    ]

    public static func sanitizeHeaders(_ raw: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in raw {
            let lower = k.lowercased()
            if hopByHopHeaders.contains(lower) { continue }
            out[lower] = v
        }
        return out
    }

    /// 构造转发给本机 OpenMausBot 的请求头：剥离逐跳头并强制写入代理头，杜绝绕过回环鉴权。
    public static func buildUpstreamHeaders(incoming: [String: String], targetHost: String) -> [String: String] {
        var headers = sanitizeHeaders(incoming)
        if !targetHost.isEmpty {
            headers["host"] = targetHost
        }
        headers["x-forwarded-for"] = LunaMeshRelayConfig.forwardedClientIP
        headers["x-forwarded-proto"] = "https"
        headers["x-luna-relay-forwarded"] = "1"
        return headers
    }

    public static func encodeRegisterFrame(nodeId: String, tunnelSecret: String) -> String? {
        guard LunaMeshRelayIdentity.isValidNodeId(nodeId),
              LunaMeshRelayIdentity.isValidTunnelSecret(tunnelSecret) else { return nil }
        return encodeJSON(["type": "register", "nodeId": nodeId, "tunnelSecret": tunnelSecret])
    }

    public static func encodePingFrame() -> String {
        #"{"type":"ping"}"#
    }

    public static func encodeResponseHead(rid: String, status: Int, headers: [String: String]) -> String? {
        encodeJSON(["type": "res_head", "rid": rid, "status": status, "headers": sanitizeHeaders(headers)])
    }

    public static func encodeResponseChunks(rid: String, data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        var frames: [String] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + maxChunkBytes, data.count)
            let slice = data.subdata(in: offset..<end)
            if let frame = encodeJSON(["type": "res_chunk", "rid": rid, "b64": slice.base64EncodedString()]) {
                frames.append(frame)
            }
            offset = end
        }
        return frames
    }

    public static func encodeResponseEnd(rid: String) -> String? {
        encodeJSON(["type": "res_end", "rid": rid])
    }

    public static func encodeResponseError(rid: String, error: String) -> String? {
        encodeJSON(["type": "res_error", "rid": rid, "error": error])
    }

    public static func decodeServerFrame(text: String) -> LunaMeshRelayServerFrame? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "registered":
            let nodeId = (obj["nodeId"] as? String) ?? ""
            return .registered(nodeId: nodeId)
        case "pong":
            return .pong
        case "req_start":
            guard let rid = obj["rid"] as? String, !rid.isEmpty else { return nil }
            let method = (obj["method"] as? String) ?? "GET"
            let rawPath = (obj["path"] as? String) ?? "/"
            let path = rawPath.hasPrefix("/") ? rawPath : "/\(rawPath)"
            var headers: [String: String] = [:]
            if let rawHeaders = obj["headers"] as? [String: Any] {
                for (k, v) in rawHeaders {
                    headers[k.lowercased()] = "\(v)"
                }
            }
            return .reqStart(rid: rid, method: method, path: path, headers: headers)
        case "req_body":
            guard let rid = obj["rid"] as? String, !rid.isEmpty else { return nil }
            let b64 = (obj["b64"] as? String) ?? ""
            let chunk = b64.isEmpty ? Data() : (Data(base64Encoded: b64) ?? Data())
            return .reqBody(rid: rid, data: chunk)
        case "req_end":
            guard let rid = obj["rid"] as? String, !rid.isEmpty else { return nil }
            return .reqEnd(rid: rid)
        case "req_abort":
            guard let rid = obj["rid"] as? String, !rid.isEmpty else { return nil }
            return .reqAbort(rid: rid)
        default:
            return nil
        }
    }

    private static func encodeJSON(_ obj: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// 宿主侧原生公网中转出站隧道客户端（将公网 `https://<relay>/n/<nodeId>/*` 透明流式转发至本机 `127.0.0.1:8799`）
public actor LunaMeshRelayTunnelClient {
    private struct PendingRequest {
        let method: String
        let path: String
        let headers: [String: String]
        var body: Data
    }

    private let wsSession: URLSession
    private let upstreamSession: URLSession
    private var desiredTargetBaseURL: String = ""
    private var desiredRelayBaseURL: String = ""
    private var desiredNodeId: String = ""
    private var desiredTunnelSecret: String = ""
    private var isStopped: Bool = true
    private var isRegistered: Bool = false
    private var activePublicNodeURL: String? = nil
    private var generation: UInt64 = 0
    private var runnerTask: Task<Void, Never>? = nil
    private var activeWS: URLSessionWebSocketTask? = nil
    private var pendingRequests: [String: PendingRequest] = [:]
    private var inFlightTasks: [String: Task<Void, Never>] = [:]
    private var connectWaiters: [UUID: CheckedContinuation<String?, Never>] = [:]

    public init() {
        let wsCfg = URLSessionConfiguration.ephemeral
        wsCfg.waitsForConnectivity = false
        wsCfg.httpShouldSetCookies = false
        wsCfg.httpCookieStorage = nil
        wsCfg.urlCache = nil
        self.wsSession = URLSession(configuration: wsCfg)

        let upCfg = URLSessionConfiguration.ephemeral
        upCfg.waitsForConnectivity = false
        upCfg.httpShouldSetCookies = false
        upCfg.httpCookieStorage = nil
        upCfg.urlCache = nil
        upCfg.timeoutIntervalForRequest = 300
        upCfg.timeoutIntervalForResource = 3600
        self.upstreamSession = URLSession(configuration: upCfg)
    }

    public func currentPublicNodeURL() -> String? {
        isRegistered ? activePublicNodeURL : nil
    }

    /// 确保已连上公网中转并完成 `register -> registered` 握手，返回可供扫码的公网中转地址（如 `https://llmrelay.ai/n/<nodeId>`）。
    public func ensureConnected(
        targetBaseURL: String,
        relayBaseURL: String,
        nodeId: String,
        tunnelSecret: String,
        timeoutSeconds: TimeInterval = 4.5
    ) async -> String? {
        let cleanTarget = targetBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanRelay = LunaMeshRelayConfig.normalizedRelayOrigin(relayBaseURL)
        guard !cleanTarget.isEmpty,
              let expectedPublicURL = LunaMeshRelayConfig.publicNodeBaseURL(relayBaseURL: cleanRelay, nodeId: nodeId),
              LunaMeshRelayConfig.tunnelWebSocketURL(from: cleanRelay) != nil,
              LunaMeshRelayIdentity.isValidTunnelSecret(tunnelSecret) else {
            return nil
        }

        let sameConfig = !isStopped
            && desiredTargetBaseURL == cleanTarget
            && desiredRelayBaseURL == cleanRelay
            && desiredNodeId == nodeId
            && desiredTunnelSecret == tunnelSecret
        if sameConfig, isRegistered, let current = activePublicNodeURL {
            return current
        }

        if !sameConfig || runnerTask == nil {
            restartRunner(
                targetBaseURL: cleanTarget,
                relayBaseURL: cleanRelay,
                nodeId: nodeId,
                tunnelSecret: tunnelSecret,
                publicNodeURL: expectedPublicURL
            )
        }

        let waiterId = UUID()
        let timeoutNs = UInt64(max(0.5, timeoutSeconds) * 1_000_000_000)
        return await withCheckedContinuation { continuation in
            if self.isRegistered, let current = self.activePublicNodeURL {
                continuation.resume(returning: current)
                return
            }
            self.connectWaiters[waiterId] = continuation
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNs)
                await self?.resolveWaiter(id: waiterId, result: nil)
            }
        }
    }

    public func stop() {
        isStopped = true
        isRegistered = false
        generation &+= 1
        runnerTask?.cancel()
        runnerTask = nil
        activeWS?.cancel(with: .normalClosure, reason: nil)
        activeWS = nil
        cancelAllInFlight()
        resumeAllWaiters(result: nil)
    }

    private func restartRunner(
        targetBaseURL: String,
        relayBaseURL: String,
        nodeId: String,
        tunnelSecret: String,
        publicNodeURL: String
    ) {
        generation &+= 1
        let myGen = generation
        runnerTask?.cancel()
        activeWS?.cancel(with: .goingAway, reason: nil)
        activeWS = nil
        cancelAllInFlight()

        isStopped = false
        isRegistered = false
        desiredTargetBaseURL = targetBaseURL
        desiredRelayBaseURL = relayBaseURL
        desiredNodeId = nodeId
        desiredTunnelSecret = tunnelSecret
        activePublicNodeURL = publicNodeURL

        runnerTask = Task { [weak self] in
            await self?.runConnectionLoop(generation: myGen)
        }
    }

    private func runConnectionLoop(generation myGen: UInt64) async {
        var backoffMs: Double = 1500
        while !Task.isCancelled && !isStopped && generation == myGen {
            guard let wsURL = LunaMeshRelayConfig.tunnelWebSocketURL(from: desiredRelayBaseURL),
                  let registerFrame = LunaMeshRelayWireCodec.encodeRegisterFrame(
                      nodeId: desiredNodeId,
                      tunnelSecret: desiredTunnelSecret
                  ) else {
                break
            }

            let sock = wsSession.webSocketTask(with: wsURL)
            activeWS = sock
            isRegistered = false
            sock.resume()

            var heartbeatTask: Task<Void, Never>? = nil
            do {
                try await sock.send(.string(registerFrame))
                heartbeatTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                        guard !Task.isCancelled else { break }
                        await self?.sendPing(on: sock, generation: myGen)
                    }
                }
                while !Task.isCancelled && !isStopped && generation == myGen {
                    let message = try await sock.receive()
                    switch message {
                    case .string(let text):
                        if let frame = LunaMeshRelayWireCodec.decodeServerFrame(text: text) {
                            await handleFrame(frame, socket: sock, generation: myGen)
                            if case .registered = frame {
                                backoffMs = 1500
                            }
                        }
                    case .data:
                        break
                    @unknown default:
                        break
                    }
                }
            } catch {
                // 连接关闭或网络抖动，进入退避重连
                heartbeatTask?.cancel()
            }

            heartbeatTask?.cancel()
            if activeWS === sock {
                activeWS = nil
            }
            isRegistered = false
            cancelAllInFlight()
            sock.cancel(with: .goingAway, reason: nil)

            guard !Task.isCancelled && !isStopped && generation == myGen else { break }
            let sleepNs = UInt64(backoffMs * 1_000_000)
            try? await Task.sleep(nanoseconds: sleepNs)
            backoffMs = min(30_000, backoffMs * 1.8)
        }
    }

    private func sendPing(on socket: URLSessionWebSocketTask, generation myGen: UInt64) async {
        guard !isStopped, generation == myGen, activeWS === socket else { return }
        _ = try? await socket.send(.string(LunaMeshRelayWireCodec.encodePingFrame()))
    }

    private func handleFrame(
        _ frame: LunaMeshRelayServerFrame,
        socket: URLSessionWebSocketTask,
        generation myGen: UInt64
    ) async {
        guard generation == myGen, activeWS === socket else { return }
        switch frame {
        case .registered:
            isRegistered = true
            resumeAllWaiters(result: activePublicNodeURL)
        case .pong:
            break
        case .reqStart(let rid, let method, let path, let headers):
            pendingRequests[rid] = PendingRequest(method: method, path: path, headers: headers, body: Data())
        case .reqBody(let rid, let data):
            guard var pending = pendingRequests[rid] else { return }
            if pending.body.count + data.count <= 16 * 1024 * 1024 {
                pending.body.append(data)
                pendingRequests[rid] = pending
            }
        case .reqEnd(let rid):
            guard let pending = pendingRequests.removeValue(forKey: rid) else { return }
            let targetBase = desiredTargetBaseURL
            let upstream = upstreamSession
            let task = Task { [weak self] in
                await Self.executeUpstreamForward(
                    rid: rid,
                    pending: pending,
                    targetBaseURL: targetBase,
                    upstreamSession: upstream,
                    socket: socket
                )
                await self?.finishInFlight(rid: rid)
            }
            inFlightTasks[rid] = task
        case .reqAbort(let rid):
            pendingRequests.removeValue(forKey: rid)
            inFlightTasks.removeValue(forKey: rid)?.cancel()
        }
    }

    private func finishInFlight(rid: String) {
        inFlightTasks.removeValue(forKey: rid)
    }

    private func cancelAllInFlight() {
        pendingRequests.removeAll()
        for (_, task) in inFlightTasks {
            task.cancel()
        }
        inFlightTasks.removeAll()
    }

    private func resolveWaiter(id: UUID, result: String?) {
        guard let cont = connectWaiters.removeValue(forKey: id) else { return }
        cont.resume(returning: result)
    }

    private func resumeAllWaiters(result: String?) {
        let all = connectWaiters
        connectWaiters.removeAll()
        for (_, cont) in all {
            cont.resume(returning: result)
        }
    }

    private static func executeUpstreamForward(
        rid: String,
        pending: PendingRequest,
        targetBaseURL: String,
        upstreamSession: URLSession,
        socket: URLSessionWebSocketTask
    ) async {
        guard let fullURL = URL(string: targetBaseURL + pending.path) else {
            if let errFrame = LunaMeshRelayWireCodec.encodeResponseError(rid: rid, error: "invalid_upstream_url") {
                _ = try? await socket.send(.string(errFrame))
            }
            return
        }
        let targetHost: String = {
            guard let h = fullURL.host else { return "" }
            if let p = fullURL.port { return "\(h):\(p)" }
            return h
        }()
        var req = URLRequest(url: fullURL)
        req.httpMethod = pending.method
        req.httpShouldHandleCookies = false
        let upstreamHeaders = LunaMeshRelayWireCodec.buildUpstreamHeaders(
            incoming: pending.headers,
            targetHost: targetHost
        )
        for (k, v) in upstreamHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !pending.body.isEmpty {
            req.httpBody = pending.body
        }

        do {
            let (asyncBytes, response) = try await upstreamSession.bytes(for: req)
            guard !Task.isCancelled else { return }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 502
            var respHeaders: [String: String] = [:]
            if let raw = http?.allHeaderFields {
                for (k, v) in raw {
                    respHeaders["\(k)".lowercased()] = "\(v)"
                }
            }
            if let headFrame = LunaMeshRelayWireCodec.encodeResponseHead(rid: rid, status: status, headers: respHeaders) {
                try await socket.send(.string(headFrame))
            }

            let isSSE = (respHeaders["content-type"] ?? "").lowercased().contains("text/event-stream")
            let flushThreshold = isSSE ? 1024 : 32 * 1024
            var buffer = Data()
            buffer.reserveCapacity(flushThreshold)
            for try await byte in asyncBytes {
                if Task.isCancelled { return }
                buffer.append(byte)
                if (isSSE && byte == UInt8(ascii: "\n")) || buffer.count >= flushThreshold {
                    for frame in LunaMeshRelayWireCodec.encodeResponseChunks(rid: rid, data: buffer) {
                        try await socket.send(.string(frame))
                    }
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty && !Task.isCancelled {
                for frame in LunaMeshRelayWireCodec.encodeResponseChunks(rid: rid, data: buffer) {
                    try await socket.send(.string(frame))
                }
            }
            if !Task.isCancelled, let endFrame = LunaMeshRelayWireCodec.encodeResponseEnd(rid: rid) {
                try await socket.send(.string(endFrame))
            }
        } catch {
            if !Task.isCancelled, let errFrame = LunaMeshRelayWireCodec.encodeResponseError(rid: rid, error: error.localizedDescription) {
                _ = try? await socket.send(.string(errFrame))
            }
        }
    }
}
