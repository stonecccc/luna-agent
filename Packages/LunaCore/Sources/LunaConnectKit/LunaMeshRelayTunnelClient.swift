import Foundation

/// 禁止 `upstreamSession` 自动跟随 3xx 重定向，防止本机 SSRF 跳转并原样透传 3xx 响应给客户端。
private final class LunaRelayNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// 宿主侧原生公网中转出站隧道客户端（将公网 `https://<relay>/n/<nodeId>/*` 透明流式转发至本机 `127.0.0.1:8799`）
public actor LunaMeshRelayTunnelClient {
    private static let maxPendingRequests = 64
    private static let maxRequestBodyBytes = 16 * 1024 * 1024

    private struct PendingRequest {
        let method: String
        let path: String
        let headers: [String: String]
        var body: Data
    }

    private let wsSession: URLSession
    private let upstreamSession: URLSession
    private let noRedirectDelegate: LunaRelayNoRedirectDelegate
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
        let delegate = LunaRelayNoRedirectDelegate()
        self.noRedirectDelegate = delegate
        self.upstreamSession = URLSession(configuration: upCfg, delegate: delegate, delegateQueue: nil)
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
        resumeAllWaiters(result: nil)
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
            if pendingRequests.count + inFlightTasks.count >= Self.maxPendingRequests {
                if let errFrame = LunaMeshRelayWireCodec.encodeResponseError(rid: rid, error: "node_busy") {
                    _ = try? await socket.send(.string(errFrame))
                }
                return
            }
            pendingRequests[rid] = PendingRequest(method: method, path: path, headers: headers, body: Data())
        case .reqBody(let rid, let data):
            guard var pending = pendingRequests[rid] else { return }
            if pending.body.count + data.count > Self.maxRequestBodyBytes {
                pendingRequests.removeValue(forKey: rid)
                if let errFrame = LunaMeshRelayWireCodec.encodeResponseError(rid: rid, error: "payload_too_large") {
                    _ = try? await socket.send(.string(errFrame))
                }
                return
            }
            pending.body.append(data)
            pendingRequests[rid] = pending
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
        guard let fullURL = LunaMeshRelayWireCodec.validatedUpstreamURL(targetBaseURL: targetBaseURL, path: pending.path) else {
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
            if !Task.isCancelled, let errFrame = LunaMeshRelayWireCodec.encodeResponseError(rid: rid, error: "upstream_request_failed") {
                _ = try? await socket.send(.string(errFrame))
            }
        }
    }
}
