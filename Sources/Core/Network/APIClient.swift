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
            if code >= 500 { return "刚刚和电脑断了一下线，正在帮你重新接回来。" }
            return fallback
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

        var errorDescription: String? {
            switch self {
            case .invalidURL(let s): return "无效请求地址：\(s)"
            case .httpStatus(let code, let detail): return detail.isEmpty ? "HTTP \(code)" : "HTTP \(code)：\(detail)"
            case .invalidResponse: return "服务端返回无效响应"
            }
        }
    }

    private final class MemoryCacheEntry: NSObject {
        let etag: String
        let data: Data
        init(etag: String, data: Data) { self.etag = etag; self.data = data }
    }

    private let session: URLSession
    private let sseSession: URLSession
    private var inFlightGET: [String: Task<CachedResponse, Error>] = [:]
    private var knownKeys: Set<String> = []
    private let memoryCache: NSCache<NSString, MemoryCacheEntry> = {
        let c = NSCache<NSString, MemoryCacheEntry>()
        c.countLimit = 48
        c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()
    private let cacheDirectoryURL: URL

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 45
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        self.session = URLSession(configuration: cfg)

        let sseCfg = URLSessionConfiguration.default
        sseCfg.timeoutIntervalForRequest = 50
        sseCfg.timeoutIntervalForResource = 3600
        sseCfg.waitsForConnectivity = false
        sseCfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.sseSession = URLSession(configuration: sseCfg)

        let fm = FileManager.default
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSup.appendingPathComponent("LunaAgent/HTTPCache", isDirectory: true)
        self.cacheDirectoryURL = dir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    nonisolated static func trimBaseURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    nonisolated static func makeBearerRequest(
        url: URL, method: String = "GET", token: String = "", timeout: TimeInterval = 18,
        headers: [String: String] = [:], body: Data? = nil
    ) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanToken.isEmpty { req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        return req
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
        timeout: TimeInterval = 18, coalesce: Bool = true, useETagCache: Bool = true
    ) async throws -> CachedResponse {
        let trimmedBase = Self.trimBaseURL(baseURL)
        let key = "\(trimmedBase)|\(path)"
        if coalesce, let existing = inFlightGET[key] { return try await existing.value }

        var req = try makeRequest(baseURL: trimmedBase, token: token, path: path, method: "GET", timeout: timeout)
        let cachedEntry = useETagCache ? loadCachedEntry(forKey: key) : nil
        if let etag = cachedEntry?.etag, !etag.isEmpty { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        let session = self.session
        let task = Task<CachedResponse, Error> {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
            if http.statusCode == 304, let cached = cachedEntry {
                return CachedResponse(data: cached.data, notModified: true, etag: cached.etag)
            }
            guard (200...299).contains(http.statusCode) else {
                throw ClientError.httpStatus(http.statusCode, String(data: data.prefix(240), encoding: .utf8) ?? "")
            }
            let etag = http.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)
            return CachedResponse(data: data, notModified: false, etag: (etag?.isEmpty == false ? etag : nil))
        }

        if coalesce { inFlightGET[key] = task }
        defer { if coalesce { inFlightGET.removeValue(forKey: key) } }
        let result = try await task.value
        if useETagCache, !result.notModified, let etag = result.etag, !etag.isEmpty {
            storeCachedEntry(etag: etag, data: result.data, forKey: key)
        }
        return result
    }

    func getData(baseURL: String, token: String, path: String, timeout: TimeInterval = 18, coalesce: Bool = true) async throws -> Data {
        try await getDataWithCache(baseURL: baseURL, token: token, path: path, timeout: timeout, coalesce: coalesce, useETagCache: true).data
    }

    func getDecoded<T: Decodable & Sendable>(
        _ type: T.Type, baseURL: String, token: String, path: String, timeout: TimeInterval = 18, coalesce: Bool = true
    ) async throws -> T {
        let data = try await getData(baseURL: baseURL, token: token, path: path, timeout: timeout, coalesce: coalesce)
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

    func openSSEStream(baseURL: String, token: String, path: String = "/api/events") async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var req = try makeRequest(baseURL: baseURL, token: token, path: path, method: "GET", timeout: 50)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, resp) = try await sseSession.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
        return (bytes, http)
    }

    private func invalidateRelatedCache(forMutationPath path: String) {
        if path.hasPrefix("/api/board") { invalidateCache(matchingPathSubstring: "/api/board") }
        else if path.hasPrefix("/api/bots") {
            invalidateCache(matchingPathSubstring: "/api/bots")
            invalidateCache(matchingPathSubstring: "/api/threads")
        } else if path.hasPrefix("/api/instances") || path.hasPrefix("/api/config") {
            invalidateCache(matchingPathSubstring: "/api/instances")
            invalidateCache(matchingPathSubstring: "/api/config")
        } else if path.hasPrefix("/api/v1/posts") { invalidateCache(matchingPathSubstring: "/api/v1/posts") }
        else if path.hasPrefix("/api/triggers") { invalidateCache(matchingPathSubstring: "/api/triggers") }
        else if path.hasPrefix("/api/notifications") { invalidateCache(matchingPathSubstring: "/api/notifications") }
    }

    private func diskCacheURLs(forKey key: String) -> (etag: URL, body: URL) {
        let stem = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return (cacheDirectoryURL.appendingPathComponent("\(stem).etag"), cacheDirectoryURL.appendingPathComponent("\(stem).bin"))
    }

    private func loadCachedEntry(forKey key: String) -> (etag: String, data: Data)? {
        if let mem = memoryCache.object(forKey: key as NSString) { return (mem.etag, mem.data) }
        let (etagURL, bodyURL) = diskCacheURLs(forKey: key)
        guard let etag = try? String(contentsOf: etagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !etag.isEmpty, let body = try? Data(contentsOf: bodyURL), !body.isEmpty else { return nil }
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
