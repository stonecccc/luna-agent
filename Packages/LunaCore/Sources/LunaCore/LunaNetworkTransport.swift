import Foundation

/// 全 App 唯一网络连接池与切网重置中枢（「一件事只走一条线」）。
/// 所有 HTTP / SSE / Media / Upload / WebSocket / STT / Probe / Ephemeral 会话均在此统一创建、
/// 统一挂接 `LunaDirectTLSURLSessionDelegate.shared`。
/// Wi-Fi / 5G 切换或路由切换时仅重置 `api`、`sse`、`media`、`upload` 4 个受网关路由影响的连接池；
/// `webSocket`（Gemini Live / E2EE 中转）、`stt`（手表语音转写）、`ephemeral`（Vaultwarden / 临时请求）、`probe`（路由测速）不参与切网重置，避免误掐断进行中的长连接或外部请求。
public final class LunaNetworkTransport: @unchecked Sendable {
    public static let shared = LunaNetworkTransport()

    public enum PoolKind: String, CaseIterable, Sendable {
        case api
        case sse
        case media
        case upload
        case webSocket
        case stt
        case probe
        case ephemeral
    }

    /// 切网 / 切路由时会原子重建的连接池（严格限定为原本即会重置的 4 个池）。
    public static let routeSwitchResetPools: Set<PoolKind> = [.api, .sse, .media, .upload]

    private let lock = NSLock()
    private var _routeGeneration: UInt64 = 0
    private var _apiSession: URLSession
    private var _sseSession: URLSession
    private var _mediaSession: URLSession
    private var _uploadSession: URLSession
    private var _webSocketSession: URLSession
    private var _sttSession: URLSession
    private var _probeSession: URLSession
    private var _ephemeralSession: URLSession
    private var resetHooks: [String: @Sendable () -> Void] = [:]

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

    /// 切网 / 切路由时原子替换并废弃 `api`、`sse`、`media`、`upload` 4 个受路由影响的旧连接池，
    /// 彻底消灭半开 HTTP/2 与陈旧套接字；`webSocket`、`stt`、`ephemeral`、`probe` 保持不受影响。
    @discardableResult
    public func resetAllSessionsForRouteSwitch() -> UInt64 {
        lock.lock()
        let oldSessions: [URLSession] = [
            _apiSession,
            _sseSession,
            _mediaSession,
            _uploadSession
        ]
        _apiSession = Self.makeSession(.api)
        _sseSession = Self.makeSession(.sse)
        _mediaSession = Self.makeSession(.media)
        _uploadSession = Self.makeSession(.upload)
        _routeGeneration &+= 1
        let gen = _routeGeneration
        let hooks = Array(resetHooks.values)
        lock.unlock()

        for old in oldSessions {
            old.invalidateAndCancel()
        }
        for hook in hooks {
            hook()
        }
        return gen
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

    private static func makeSession(_ kind: PoolKind) -> URLSession {
        let cfg: URLSessionConfiguration
        switch kind {
        case .api:
            cfg = .default
            cfg.timeoutIntervalForRequest = 18
            cfg.timeoutIntervalForResource = 45
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
        case .sse:
            cfg = .default
            cfg.timeoutIntervalForRequest = 50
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
            cfg.timeoutIntervalForRequest = 5.0
            cfg.timeoutIntervalForResource = 6.0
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
            delegate: LunaDirectTLSURLSessionDelegate.shared,
            delegateQueue: nil
        )
    }
}
