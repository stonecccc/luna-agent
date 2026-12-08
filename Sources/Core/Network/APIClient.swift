import CryptoKit
import Foundation

/// Per-call JSON codecs (JSONDecoder/JSONEncoder are not thread-safe across concurrent Task.detached calls).
public enum LunaJSON {
    public static var decoder: JSONDecoder { JSONDecoder() }
    public static var encoder: JSONEncoder { JSONEncoder() }
    public static var prettyEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }
    public static var compactSortedEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }
}

/// Unified HTTP/SSE API client running off the main thread with ETag/304 cache & in-flight GET coalescing.
actor APIClient {
    static let shared = APIClient()
    nonisolated static var decoder: JSONDecoder { LunaJSON.decoder }

    /// Translate raw network/HTTP errors into plain-Chinese user-facing messages (zero HTTP codes or English jargon).
    nonisolated static func friendlyErrorMessage(_ error: Error, fallback: String = "暂时联系不上你的电脑，请确认电脑端正在运行后重试。") -> String {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "手机现在没有连上网，请检查 Wi-Fi 或移动网络后再试。"
            case .timedOut:
                return "暂时联系不上你的电脑，请确认电脑已开机且 Luna 电脑端正在运行。"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "暂时联系不上你的电脑，请确认手机和电脑在同一个网络后重试。"
            case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed:
                return "当前网络通道暂时不可用，请切换到同一 Wi-Fi 或安全远程通道重试。"
            case .cancelled:
                return "已取消本次连接。"
            default:
                break
            }
        }
        if case let ClientError.httpStatus(code, _) = error {
            if code == 401 || code == 403 { return "连接口令已经失效，扫一下电脑的新二维码就能立刻恢复。" }
            if code == 404 { return "电脑端需要更新一下，请升级后再试。" }
            if code == 429 { return "请求太频繁了，稍等几秒再试。" }
            if code >= 500 { return "刚刚和电脑断了一下线，正在帮你重新接回来。" }
            return fallback
        }
        if case ClientError.rateLimitedBackoff = error {
            return "电脑端刚刚有点忙，正在自动稍候重试。"
        }
        if case ClientError.invalidURL = error {
            return "连接地址填写有误，请核对后再试。"
        }
        return fallback
    }

    struct CachedResponse: Sendable {
        let data: Data
        let notModified: Bool
        let etag: String?
    }

    enum ClientError: LocalizedError {
        case invalidURL(String)
        case httpStatus(Int, String)
        case invalidResponse
        case rateLimitedBackoff(TimeInterval)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let s): return "无效请求地址：\(s)"
            case .httpStatus(let code, let detail): return detail.isEmpty ? "HTTP \(code)" : "HTTP \(code)：\(detail)"
            case .invalidResponse: return "服务端返回无效响应"
            case .rateLimitedBackoff: return "电脑端刚刚有点忙，请稍候重试"
            }
        }
    }

    private final class MemoryCacheEntry: NSObject {
        let etag: String
        let data: Data
        let storedAt: Date
        init(etag: String, data: Data, storedAt: Date = Date()) {
            self.etag = etag
            self.data = data
            self.storedAt = storedAt
        }
    }

    private var session: URLSession { LunaNetworkTransport.shared.apiSession }
    private var sseSession: URLSession { LunaNetworkTransport.shared.sseSession }
    private var inFlightGET: [String: Task<CachedResponse, Error>] = [:]
    private var backoffGate = LunaRequestBackoffGate(baseDelaySeconds: 1.0, maxDelaySeconds: 30.0)
    private var knownKeys: Set<String> = []
    private let memoryCache: NSCache<NSString, MemoryCacheEntry> = {
        let c = NSCache<NSString, MemoryCacheEntry>()
        c.countLimit = 48
        c.totalCostLimit = 12 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "network.apiMemoryCache", cache: c)
        return c
    }()
    private let cacheDirectoryURL: URL

    init() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = caches.appendingPathComponent("LunaAgent/HTTPCache", isDirectory: true)
        self.cacheDirectoryURL = dir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        Self.markExcludedFromBackup(dir)
        // 一次性清理旧 Application Support 下的可重建 HTTP 缓存，避免继续占用 iCloud 整机备份
        if let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let legacyDir = appSup.appendingPathComponent("LunaAgent/HTTPCache", isDirectory: true)
            if fm.fileExists(atPath: legacyDir.path) {
                try? fm.removeItem(at: legacyDir)
            }
        }
    }

    private nonisolated static func markExcludedFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    /// 切道/切网时彻底清空旧 HTTP/2 连接池与在飞 GET 请求，避免陈旧 half-open 套接字拖垮新路由
    func resetConnectionsForRouteSwitch() {
        for task in inFlightGET.values {
            task.cancel()
        }
        inFlightGET.removeAll()
        backoffGate.resetAll()
        LunaNetworkTransport.shared.resetAllSessionsForRouteSwitch()
        Task {
            await LunaTusUploader.shared.resetConnectionsForRouteSwitch()
            await LunaMediaCacheService.shared.resetConnectionsForRouteSwitch()
        }
    }

    /// 切网或手动重连时重置所有路径的退避冷却状态
    func resetAllBackoff() {
        backoffGate.resetAll()
    }

    nonisolated static func trimBaseURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// 判断目标 URL 是否允许携带 Bearer 凭据（HTTPS/WSS 或本机/局域网/Tailscale 私有网段）。
    nonisolated static func isSecureBearerDestination(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https" || scheme == "wss" { return true }
        guard (scheme == "http" || scheme == "ws"), let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        if parts[0] == 100 && (64...127).contains(parts[1]) { return true }
        return false
    }

    nonisolated static func makeBearerRequest(
        url: URL, method: String = "GET", token: String = "", timeout: TimeInterval = 18,
        headers: [String: String] = [:], body: Data? = nil
    ) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanToken.isEmpty && isSecureBearerDestination(url) {
            req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        return req
    }

    /// 严格同源 + 安全协议校验后的 Bearer 请求构造器，杜绝向第三方域名或非安全明文外网泄露网关 Token。
    nonisolated static func makeSameOriginBearerRequest(
        url: URL, gatewayBaseURL: String, method: String = "GET", token: String = "",
        timeout: TimeInterval = 18, headers: [String: String] = [:], body: Data? = nil
    ) -> URLRequest {
        let shouldAttachToken = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && LunaMediaCacheService.isSameOrigin(url: url, gatewayBaseURL: gatewayBaseURL)
            && isSecureBearerDestination(url)
        return makeBearerRequest(
            url: url,
            method: method,
            token: shouldAttachToken ? token : "",
            timeout: timeout,
            headers: headers,
            body: body
        )
    }

    /// 供外围模块复用的统一连接池数据请求入口，收口 URLSession.shared 旁路。
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    /// 收到系统内存告警时释放纯内存 HTTP 缓存（保留磁盘 ETag 缓存）。
    func purgeMemoryCache() {
        memoryCache.removeAllObjects()
    }

    func makeRequest(
        baseURL: String, token: String, path: String, method: String = "GET",
        jsonBody: Any? = nil, extraHeaders: [String: String] = [:], timeout: TimeInterval = 18
    ) throws -> URLRequest {
        let full = Self.trimBaseURL(baseURL) + path
        guard let url = URL(string: full) else { throw ClientError.invalidURL(full) }
        var headers = ["Accept": "application/json"]
        for (k, v) in extraHeaders { headers[k] = v }
        var body: Data?
        if let jsonBody {
            headers["Content-Type"] = "application/json"
            body = try JSONSerialization.data(withJSONObject: jsonBody)
        }
        return Self.makeBearerRequest(url: url, method: method, token: token, timeout: timeout, headers: headers, body: body)
    }

    func getDataWithCache(
        baseURL: String, token: String, path: String,
        timeout: TimeInterval = 18, coalesce: Bool = true, useETagCache: Bool = true,
        freshTTL: TimeInterval = 0
    ) async throws -> CachedResponse {
        let trimmedBase = Self.trimBaseURL(baseURL)
        let key = "\(trimmedBase)|\(path)"
        let backoffKey = LunaRequestBackoffGate.normalizedKey(baseURL: trimmedBase, path: path)
        if freshTTL > 0, let mem = memoryCache.object(forKey: key as NSString),
           Date().timeIntervalSince(mem.storedAt) < freshTTL {
            return CachedResponse(data: mem.data, notModified: true, etag: mem.etag.isEmpty ? nil : mem.etag)
        }
        if coalesce, let existing = inFlightGET[key] { return try await existing.value }

        // P1-5 防重试风暴门控：服务端 429/5xx 退避冷却期内，静默轮询优先回退本地缓存或快速短路
        if coalesce, let remain = backoffGate.remainingCooldownSeconds(forKey: backoffKey) {
            if useETagCache, let cached = await loadCachedEntry(forKey: key) {
                return CachedResponse(data: cached.data, notModified: true, etag: cached.etag.isEmpty ? nil : cached.etag)
            }
            throw ClientError.rateLimitedBackoff(remain)
        }

        var req = try makeRequest(baseURL: trimmedBase, token: token, path: path, method: "GET", timeout: timeout)
        let cachedEntry = useETagCache ? await loadCachedEntry(forKey: key) : nil
        if let etag = cachedEntry?.etag, !etag.isEmpty { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        let session = self.session
        let task = Task<(response: CachedResponse, retryAfter: String?, statusCode: Int?), Error> {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
            if http.statusCode == 304, let cached = cachedEntry {
                return (CachedResponse(data: cached.data, notModified: true, etag: cached.etag), nil, 304)
            }
            guard (200...299).contains(http.statusCode) else {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
                if LunaRequestBackoffGate.shouldBackoff(statusCode: http.statusCode) {
                    throw BackoffTriggerError(statusCode: http.statusCode, detail: String(data: data.prefix(240), encoding: .utf8) ?? "", retryAfter: retryAfter)
                }
                throw ClientError.httpStatus(http.statusCode, String(data: data.prefix(240), encoding: .utf8) ?? "")
            }
            let etag = http.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (CachedResponse(data: data, notModified: false, etag: (etag?.isEmpty == false ? etag : nil)), nil, http.statusCode)
        }

        let publicTask = Task<CachedResponse, Error> { [weak self] in
            do {
                let response = try await task.value.response
                await self?.recordBackoffSuccess(forKey: backoffKey)
                return response
            } catch let trigger as BackoffTriggerError {
                let jitter = Double.random(in: -0.15...0.15)
                await self?.recordBackoffFailure(forKey: backoffKey, retryAfterHeader: trigger.retryAfter, jitterRatio: jitter)
                throw ClientError.httpStatus(trigger.statusCode, trigger.detail)
            } catch {
                if let urlErr = error as? URLError, urlErr.code != .cancelled {
                    let jitter = Double.random(in: -0.15...0.15)
                    await self?.recordBackoffFailure(forKey: backoffKey, retryAfterHeader: nil, jitterRatio: jitter)
                }
                throw error
            }
        }

        if coalesce { inFlightGET[key] = publicTask }
        defer { if coalesce { inFlightGET.removeValue(forKey: key) } }
        let result = try await publicTask.value
        if result.notModified, let cached = cachedEntry {
            memoryCache.setObject(MemoryCacheEntry(etag: cached.etag, data: cached.data), forKey: key as NSString, cost: cached.data.count)
        } else if useETagCache {
            if let etag = result.etag, !etag.isEmpty {
                storeCachedEntry(etag: etag, data: result.data, forKey: key)
            } else if freshTTL > 0 {
                knownKeys.insert(key)
                memoryCache.setObject(MemoryCacheEntry(etag: "", data: result.data), forKey: key as NSString, cost: result.data.count)
            }
        }
        return result
    }

    private func recordBackoffSuccess(forKey key: String) {
        backoffGate.recordSuccess(forKey: key)
    }

    private func recordBackoffFailure(forKey key: String, retryAfterHeader: String?, jitterRatio: Double) {
        backoffGate.recordFailure(forKey: key, retryAfterHeader: retryAfterHeader, jitterRatio: jitterRatio)
    }

    private struct BackoffTriggerError: Error {
        let statusCode: Int
        let detail: String
        let retryAfter: String?
    }

    func getData(
        baseURL: String, token: String, path: String,
        timeout: TimeInterval = 18, coalesce: Bool = true, freshTTL: TimeInterval = 0
    ) async throws -> Data {
        try await getDataWithCache(baseURL: baseURL, token: token, path: path, timeout: timeout, coalesce: coalesce, useETagCache: true, freshTTL: freshTTL).data
    }

    func getDecoded<T: Decodable & Sendable>(
        _ type: T.Type, baseURL: String, token: String, path: String,
        timeout: TimeInterval = 18, coalesce: Bool = true, freshTTL: TimeInterval = 0
    ) async throws -> T {
        let data = try await getData(baseURL: baseURL, token: token, path: path, timeout: timeout, coalesce: coalesce, freshTTL: freshTTL)
        return try Self.decoder.decode(T.self, from: data)
    }

    func send(
        baseURL: String, token: String, path: String, method: String = "POST",
        jsonBody: Any? = nil, extraHeaders: [String: String] = [:], timeout: TimeInterval = 25
    ) async throws -> (Data, HTTPURLResponse) {
        let req = try makeRequest(baseURL: baseURL, token: token, path: path, method: method, jsonBody: jsonBody, extraHeaders: extraHeaders, timeout: timeout)
        return try await executeMutation(req, path: path, method: method)
    }

    func sendRawJSON(
        baseURL: String, token: String, path: String, method: String = "POST", bodyData: Data, timeout: TimeInterval = 30
    ) async throws -> (Data, HTTPURLResponse) {
        var req = try makeRequest(baseURL: baseURL, token: token, path: path, method: method, jsonBody: nil, timeout: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData
        return try await executeMutation(req, path: path, method: method)
    }

    private func executeMutation(_ req: URLRequest, path: String, method: String) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
        if (200...299).contains(http.statusCode), method != "GET" { invalidateRelatedCache(forMutationPath: path) }
        return (data, http)
    }

    func invalidateCache(matchingPathSubstring substring: String) {
        guard !substring.isEmpty else { return }
        for key in knownKeys where key.contains(substring) {
            memoryCache.removeObject(forKey: key as NSString)
            knownKeys.remove(key)
            let (etagURL, bodyURL) = diskCacheURLs(forKey: key)
            try? FileManager.default.removeItem(at: etagURL)
            try? FileManager.default.removeItem(at: bodyURL)
        }
    }

    func clearAllETagCache() {
        memoryCache.removeAllObjects()
        knownKeys.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectoryURL)
        try? FileManager.default.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
    }

    func openSSEStream(
        baseURL: String,
        token: String,
        path: String = "/api/events",
        lastEventId: String? = nil
    ) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var req = try makeRequest(baseURL: baseURL, token: token, path: path, method: "GET", timeout: 50)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let cleanId = lastEventId?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanId.isEmpty {
            req.setValue(cleanId, forHTTPHeaderField: "Last-Event-ID")
        }
        let (bytes, resp) = try await sseSession.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
        return (bytes, http)
    }

    private func invalidateRelatedCache(forMutationPath path: String) {
        if path.hasPrefix("/api/board") {
            invalidateCache(matchingPathSubstring: "/api/board")
        } else if path.hasPrefix("/api/queue") {
            invalidateCache(matchingPathSubstring: "/api/queue")
            invalidateCache(matchingPathSubstring: "/api/board")
        } else if path.hasPrefix("/api/whiteboard") {
            invalidateCache(matchingPathSubstring: "/api/whiteboard")
        } else if path.hasPrefix("/api/collab-groups") {
            invalidateCache(matchingPathSubstring: "/api/collab-groups")
            invalidateCache(matchingPathSubstring: "/api/board")
        } else if path.hasPrefix("/api/personal-assistant") {
            invalidateCache(matchingPathSubstring: "/api/personal-assistant")
        } else if path.hasPrefix("/api/system/model-tiers") {
            invalidateCache(matchingPathSubstring: "/api/system/model-tiers")
            invalidateCache(matchingPathSubstring: "/api/config")
            invalidateCache(matchingPathSubstring: "/api/instances")
        } else if path.hasPrefix("/api/vw") {
            invalidateCache(matchingPathSubstring: "/api/vw")
        } else if path.hasPrefix("/api/bots") {
            invalidateCache(matchingPathSubstring: "/api/bots")
            invalidateCache(matchingPathSubstring: "/api/threads")
        } else if path.hasPrefix("/api/instances") || path.hasPrefix("/api/config") {
            invalidateCache(matchingPathSubstring: "/api/instances")
            invalidateCache(matchingPathSubstring: "/api/config")
        } else if path.hasPrefix("/api/v1/posts") {
            invalidateCache(matchingPathSubstring: "/api/v1/posts")
        } else if path.hasPrefix("/api/triggers") {
            invalidateCache(matchingPathSubstring: "/api/triggers")
        } else if path.hasPrefix("/api/notifications") {
            invalidateCache(matchingPathSubstring: "/api/notifications")
        }
    }

    private func diskCacheURLs(forKey key: String) -> (etag: URL, body: URL) {
        let stem = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return (cacheDirectoryURL.appendingPathComponent("\(stem).etag"), cacheDirectoryURL.appendingPathComponent("\(stem).bin"))
    }

    private func loadCachedEntry(forKey key: String) async -> (etag: String, data: Data)? {
        if let mem = memoryCache.object(forKey: key as NSString) { return (mem.etag, mem.data) }
        let (etagURL, bodyURL) = diskCacheURLs(forKey: key)
        let loaded: (String, Data)? = await Task.detached(priority: .utility) {
            guard let etag = try? String(contentsOf: etagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                  !etag.isEmpty,
                  let body = try? Data(contentsOf: bodyURL),
                  !body.isEmpty else { return nil }
            return (etag, body)
        }.value
        guard let (etag, body) = loaded else { return nil }
        knownKeys.insert(key)
        memoryCache.setObject(MemoryCacheEntry(etag: etag, data: body), forKey: key as NSString, cost: body.count)
        return (etag, body)
    }

    private func storeCachedEntry(etag: String, data: Data, forKey key: String) {
        knownKeys.insert(key)
        memoryCache.setObject(MemoryCacheEntry(etag: etag, data: data), forKey: key as NSString, cost: data.count)
        let (etagURL, bodyURL) = diskCacheURLs(forKey: key)
        let dir = cacheDirectoryURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: bodyURL, options: .atomic)
            try? Data(etag.utf8).write(to: etagURL, options: .atomic)
        }
    }
}
