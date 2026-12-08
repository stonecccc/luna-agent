import Foundation

/// 连接池切网重置模式：
/// - `gracefulDrain`：原子切换新会话供后续请求使用，旧会话调用 `finishTasksAndInvalidate()` 软排空在途 SSE / AI 长请求，零打断；
/// - `forceCancel`：硬断网或死链路切换时立即 `invalidateAndCancel()` 止损。
public enum LunaSessionResetMode: String, Sendable, Equatable {
    case gracefulDrain
    case forceCancel
}

/// 全 App 唯一网络连接池与切网重置中枢（「一件事只走一条线」）。
/// 所有 HTTP / GatewayRPC / GatewayLongAI / SSE / Media / Upload / WebSocket / STT / Probe / Ephemeral 会话均在此统一创建、
/// 统一挂接 `LunaDirectTLSURLSessionDelegate.shared`。
/// Wi-Fi / 5G 切换或路由切换时重置受网关路由影响的连接池（含 `probe` 防止复用旧 `utun` 半开连接）；
/// `webSocket`（Gemini Live / E2EE 中转）、`stt`（手表语音转写）、`ephemeral`（Vaultwarden / 临时请求）不参与切网重置，避免误掐断进行中的长连接或外部请求。
public final class LunaNetworkTransport: @unchecked Sendable {
    public static let shared = LunaNetworkTransport()

    public enum PoolKind: String, CaseIterable, Sendable {
        case api
        case gatewayRPC
        case gatewayLongAI
        case sse
        case media
        case upload
        case webSocket
        case stt
        case probe
        case ephemeral
    }

    /// 切网 / 切路由时会原子重建的连接池（含网关专用池与探活池）。
    public static let routeSwitchResetPools: Set<PoolKind> = [
        .api, .gatewayRPC, .gatewayLongAI, .sse, .media, .upload, .probe
    ]

    private let lock = NSLock()
    private var _routeGeneration: UInt64 = 0
    private var _apiSession: URLSession
    private var _gatewayRPCSession: URLSession
    private var _gatewayLongAISession: URLSession
    private var _sseSession: URLSession
    private var _mediaSession: URLSession
    private var _uploadSession: URLSession
    private var _webSocketSession: URLSession
    private var _sttSession: URLSession
    private var _probeSession: URLSession
    private var _ephemeralSession: URLSession
    private var resetHooks: [String: @Sendable () -> Void] = [:]
    private var nodePools: [String: LunaNodeTransportPool] = [:]

    public var routeGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _routeGeneration
    }

    public var apiSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _apiSession
    }

    public var gatewayRPCSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _gatewayRPCSession
    }

    public var gatewayLongAISession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _gatewayLongAISession
    }

    public var sseSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _sseSession
    }

    public var mediaSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _mediaSession
    }

    public var uploadSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _uploadSession
    }

    public var webSocketSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _webSocketSession
    }

    public var sttSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _sttSession
    }

    public var probeSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _probeSession
    }

    public var ephemeralSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _ephemeralSession
    }

    private init() {
        _apiSession = Self.makeSession(.api)
        _gatewayRPCSession = Self.makeSession(.gatewayRPC)
        _gatewayLongAISession = Self.makeSession(.gatewayLongAI)
        _sseSession = Self.makeSession(.sse)
        _mediaSession = Self.makeSession(.media)
        _uploadSession = Self.makeSession(.upload)
        _webSocketSession = Self.makeSession(.webSocket)
        _sttSession = Self.makeSession(.stt)
        _probeSession = Self.makeSession(.probe)
        _ephemeralSession = Self.makeSession(.ephemeral)
    }

    public func registerRouteSwitchHook(id: String, hook: @escaping @Sendable () -> Void) {
        lock.lock()
        resetHooks[id] = hook
        lock.unlock()
    }

    /// 切网 / 切路由时原子替换受路由影响的旧连接池（含 `probeSession` 刷新），
    /// 支持 `.gracefulDrain`（软排空在途 SSE / AI 流零打断）与 `.forceCancel`（硬断网立即止损）。
    @discardableResult
    public func resetAllSessionsForRouteSwitch(mode: LunaSessionResetMode = .forceCancel) -> UInt64 {
        lock.lock()
        let oldBusinessSessions: [URLSession] = [
            _apiSession,
            _gatewayRPCSession,
            _gatewayLongAISession,
            _sseSession,
            _mediaSession,
            _uploadSession
        ]
        let oldProbeSession = _probeSession
        _apiSession = Self.makeSession(.api)
        _gatewayRPCSession = Self.makeSession(.gatewayRPC)
        _gatewayLongAISession = Self.makeSession(.gatewayLongAI)
        _sseSession = Self.makeSession(.sse)
        _mediaSession = Self.makeSession(.media)
        _uploadSession = Self.makeSession(.upload)
        _probeSession = Self.makeSession(.probe)
        _routeGeneration &+= 1
        let gen = _routeGeneration
        let hooks = Array(resetHooks.values)
        lock.unlock()

        for old in oldBusinessSessions {
            switch mode {
            case .gracefulDrain:
                old.finishTasksAndInvalidate()
            case .forceCancel:
                old.invalidateAndCancel()
            }
        }
        oldProbeSession.finishTasksAndInvalidate()
        for hook in hooks {
            hook()
        }
        return gen
    }

    /// 仅刷新探测连接池（切网/VPN 变化时防止复用旧 `utun` 半开套接字）。
    public func refreshProbeSession() {
        lock.lock()
        let oldProbe = _probeSession
        _probeSession = Self.makeSession(.probe)
        lock.unlock()
        oldProbe.finishTasksAndInvalidate()
    }

    // MARK: - 多节点 Mesh 隔离连接池（节点 B 切网绝不误杀节点 A 的活跃流式 SSE）

    public func nodePool(for nodeId: String) -> LunaNodeTransportPool {
        let key = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedKey = key.isEmpty ? "default" : key
        lock.lock()
        defer { lock.unlock() }
        if let existing = nodePools[normalizedKey] {
            return existing
        }
        let created = LunaNodeTransportPool(nodeId: normalizedKey)
        nodePools[normalizedKey] = created
        return created
    }

    @discardableResult
    public func resetNodePoolForRouteSwitch(
        nodeId: String,
        mode: LunaSessionResetMode = .forceCancel
    ) -> UInt64 {
        let pool = nodePool(for: nodeId)
        return pool.resetSessionsForRouteSwitch(mode: mode)
    }

    public func removeNodePool(nodeId: String) {
        let key = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        lock.lock()
        let removed = nodePools.removeValue(forKey: key)
        lock.unlock()
        removed?.invalidateAll()
    }

    internal func hasNodePool(for nodeId: String) -> Bool {
        let key = nodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return nodePools[key] != nil
    }

    // MARK: - 统一便捷请求入口

    public func data(
        for request: URLRequest,
        pool: PoolKind = .api,
        resourceTimeout: TimeInterval? = nil
    ) async throws -> (Data, URLResponse) {
        let activeSession = session(for: pool)
        guard let timeout = resourceTimeout, timeout > 0 else {
            return try await activeSession.data(for: request)
        }
        let clampedTimeout = min(timeout, 86_400)
        return try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
            group.addTask {
                try await activeSession.data(for: request)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw URLError(.timedOut)
            }
            return first
        }
    }

    public func download(for request: URLRequest, pool: PoolKind = .media) async throws -> (URL, URLResponse) {
        try await session(for: pool).download(for: request)
    }

    public func webSocketTask(with url: URL) -> URLSessionWebSocketTask {
        webSocketSession.webSocketTask(with: url)
    }

    public func webSocketTask(with request: URLRequest) -> URLSessionWebSocketTask {
        webSocketSession.webSocketTask(with: request)
    }

    public func session(for pool: PoolKind) -> URLSession {
        switch pool {
        case .api: return apiSession
        case .gatewayRPC: return gatewayRPCSession
        case .gatewayLongAI: return gatewayLongAISession
        case .sse: return sseSession
        case .media: return mediaSession
        case .upload: return uploadSession
        case .webSocket: return webSocketSession
        case .stt: return sttSession
        case .probe: return probeSession
        case .ephemeral: return ephemeralSession
        }
    }

    // MARK: - 统一会话配置工厂

    static func makeSession(
        _ kind: PoolKind,
        delegate: URLSessionDelegate = LunaDirectTLSURLSessionDelegate.shared
    ) -> URLSession {
        let cfg: URLSessionConfiguration
        switch kind {
        case .api:
            cfg = .default
            cfg.timeoutIntervalForRequest = 18
            cfg.timeoutIntervalForResource = 45
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.waitsForConnectivity = true
            cfg.urlCache = nil
        case .gatewayRPC:
            cfg = .default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 45
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .gatewayLongAI:
            cfg = .default
            cfg.timeoutIntervalForRequest = 120
            cfg.timeoutIntervalForResource = 300
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .sse:
            cfg = .default
            cfg.timeoutIntervalForRequest = 65
            cfg.timeoutIntervalForResource = 3600
            cfg.waitsForConnectivity = false
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        case .media:
            cfg = .default
            cfg.timeoutIntervalForRequest = 45
            cfg.timeoutIntervalForResource = 600
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .upload:
            cfg = .default
            cfg.timeoutIntervalForRequest = 60
            cfg.timeoutIntervalForResource = 600
            cfg.httpMaximumConnectionsPerHost = 4
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .webSocket:
            cfg = .default
            cfg.timeoutIntervalForRequest = 30
            cfg.timeoutIntervalForResource = 3600
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .stt:
            cfg = .default
            cfg.timeoutIntervalForRequest = 120
            cfg.timeoutIntervalForResource = 150
            cfg.waitsForConnectivity = false
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            cfg.urlCache = nil
        case .probe:
            cfg = .ephemeral
            cfg.timeoutIntervalForRequest = 8.0
            cfg.timeoutIntervalForResource = 10.0
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
        case .ephemeral:
            cfg = .ephemeral
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 15
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
        }
        return URLSession(
            configuration: cfg,
            delegate: delegate,
            delegateQueue: nil
        )
    }
}

/// 单节点专属网络连接池（独立持有路由敏感会话、探活会话、专属 TLS SPKI 钉扎表与 Delegate，切网或下线时与其他节点完全隔离）。
public final class LunaNodeTransportPool: @unchecked Sendable {
    public let nodeId: String
    public let pinStore: LunaDirectTLSPinningStore
    public let tlsDelegate: LunaDirectTLSURLSessionDelegate
    private let lock = NSLock()
    private var _routeGeneration: UInt64 = 0
    private var _lastResetMode: LunaSessionResetMode?
    private var _apiSession: URLSession
    private var _gatewayRPCSession: URLSession
    private var _gatewayLongAISession: URLSession
    private var _sseSession: URLSession
    private var _mediaSession: URLSession
    private var _uploadSession: URLSession
    private var _probeSession: URLSession

    init(nodeId: String) {
        self.nodeId = nodeId
        let store = LunaDirectTLSPinningStore(userDefaults: nil)
        let delegate = LunaDirectTLSURLSessionDelegate(pinStore: store)
        self.pinStore = store
        self.tlsDelegate = delegate
        self._apiSession = LunaNetworkTransport.makeSession(.api, delegate: delegate)
        self._gatewayRPCSession = LunaNetworkTransport.makeSession(.gatewayRPC, delegate: delegate)
        self._gatewayLongAISession = LunaNetworkTransport.makeSession(.gatewayLongAI, delegate: delegate)
        self._sseSession = LunaNetworkTransport.makeSession(.sse, delegate: delegate)
        self._mediaSession = LunaNetworkTransport.makeSession(.media, delegate: delegate)
        self._uploadSession = LunaNetworkTransport.makeSession(.upload, delegate: delegate)
        self._probeSession = LunaNetworkTransport.makeSession(.probe, delegate: delegate)
    }

    public var routeGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _routeGeneration
    }

    public var lastResetMode: LunaSessionResetMode? {
        lock.lock()
        defer { lock.unlock() }
        return _lastResetMode
    }

    public var apiSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _apiSession
    }

    public var gatewayRPCSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _gatewayRPCSession
    }

    public var gatewayLongAISession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _gatewayLongAISession
    }

    public var sseSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _sseSession
    }

    public var mediaSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _mediaSession
    }

    public var uploadSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _uploadSession
    }

    public var probeSession: URLSession {
        lock.lock()
        defer { lock.unlock() }
        return _probeSession
    }

    /// 仅原子替换并处理本节点的路由敏感连接池与探活池，绝不干扰其他节点或全局共享池。
    @discardableResult
    public func resetSessionsForRouteSwitch(mode: LunaSessionResetMode = .forceCancel) -> UInt64 {
        lock.lock()
        let oldBusiness = [
            _apiSession,
            _gatewayRPCSession,
            _gatewayLongAISession,
            _sseSession,
            _mediaSession,
            _uploadSession
        ]
        let oldProbe = _probeSession
        _apiSession = LunaNetworkTransport.makeSession(.api, delegate: tlsDelegate)
        _gatewayRPCSession = LunaNetworkTransport.makeSession(.gatewayRPC, delegate: tlsDelegate)
        _gatewayLongAISession = LunaNetworkTransport.makeSession(.gatewayLongAI, delegate: tlsDelegate)
        _sseSession = LunaNetworkTransport.makeSession(.sse, delegate: tlsDelegate)
        _mediaSession = LunaNetworkTransport.makeSession(.media, delegate: tlsDelegate)
        _uploadSession = LunaNetworkTransport.makeSession(.upload, delegate: tlsDelegate)
        _probeSession = LunaNetworkTransport.makeSession(.probe, delegate: tlsDelegate)
        _routeGeneration &+= 1
        _lastResetMode = mode
        let gen = _routeGeneration
        lock.unlock()

        for old in oldBusiness {
            switch mode {
            case .gracefulDrain:
                old.finishTasksAndInvalidate()
            case .forceCancel:
                old.invalidateAndCancel()
            }
        }
        oldProbe.finishTasksAndInvalidate()
        return gen
    }

    func invalidateAll() {
        lock.lock()
        let oldSessions = [
            _apiSession,
            _gatewayRPCSession,
            _gatewayLongAISession,
            _sseSession,
            _mediaSession,
            _uploadSession,
            _probeSession
        ]
        lock.unlock()
        for old in oldSessions {
            old.invalidateAndCancel()
        }
        pinStore.clearAll()
    }
}
