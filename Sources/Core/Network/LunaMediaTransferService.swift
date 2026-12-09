import CryptoKit
import Foundation

// MARK: - 1. 媒体传输进度与结果模型

public struct LunaMediaUploadProgress: Sendable, Equatable {
    public let sentBytes, totalBytes: Int64; public let isResumed: Bool
    public var fraction: Double { totalBytes > 0 ? min(max(Double(sentBytes) / Double(totalBytes), 0), 1) : 0 }
    public var percentInt: Int { Int((fraction * 100.0).rounded()) }
}

public struct LunaMediaDownloadProgress: Sendable, Equatable {
    public let receivedBytes, totalBytes: Int64; public let isResumed: Bool
    public var fraction: Double { totalBytes > 0 ? min(max(Double(receivedBytes) / Double(totalBytes), 0), 1) : 0 }
    public var percentInt: Int { Int((fraction * 100.0).rounded()) }
}

public struct LunaUploadedAttachment: Sendable, Hashable {
    public let id, url, thumbUrl: String?
    public let kind, path, name, mime: String
    public let size: Int; public let usedTus: Bool

    public func toMessagePayloadDictionary() -> [String: Any] {
        var dict: [String: Any] = ["kind": kind, "path": path, "name": name, "mime": mime, "size": size]
        if let id, !id.isEmpty { dict["id"] = id }
        if let url, !url.isEmpty { dict["url"] = url }
        if let thumbUrl, !thumbUrl.isEmpty { dict["thumbUrl"] = thumbUrl }
        return dict
    }
}

// MARK: - 2. tus 1.0.0 分片断点续传上传器

public actor LunaTusUploader {
    public static let shared = LunaTusUploader()

    public enum TusError: LocalizedError, Sendable {
        case unsupportedByGateway, invalidGatewayURL, invalidServerResponse
        case serverRejected(statusCode: Int, message: String)
        case interrupted(sentBytes: Int64, totalBytes: Int64, underlyingMessage: String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedByGateway: return "当前网关暂不支持断点续传，正在改用兼容模式上传。"
            case .invalidGatewayURL: return "服务地址无效，请检查连接设置。"
            case .invalidServerResponse: return "服务端返回格式异常，请稍后重试。"
            case .serverRejected(_, let msg): let c = msg.trimmingCharacters(in: .whitespacesAndNewlines); return c.isEmpty ? "上传未通过，请重试。" : c
            case .interrupted(let sent, let total, _):
                return (sent > 0 && total > 0) ? "网络中断，已上传 \(Int((Double(sent) / Double(total) * 100.0).rounded()))%，恢复网络后点「继续上传」可从断点接着传。" : "网络不稳定，上传中断，请点「重试」继续。"
            }
        }
    }

    private struct SavedTusSession: Codable, Sendable { let uploadURL: String; let totalBytes: Int64; var lastOffset: Int64; let updatedAt: TimeInterval }
    private enum PatchResult { case advanced(newOffset: Int64, headers: [AnyHashable: Any]), conflict(serverOffset: Int64?) }

    private static let tusVersion = "1.0.0"
    private static let sessionStorageKey = "luna.media.tus.sessions.v1"
    private static let sessionTTLSeconds: TimeInterval = 24 * 3600
    private static let encoder = JSONEncoder()

    private var sessions: [String: SavedTusSession] = [:]
    private var loadedFromDefaults = false
    private var session: URLSession { LunaNetworkTransport.shared.uploadSession }

    /// 切网/切道时同步重建上传连接池，避免旧 half-open HTTP/2 连接拖死图片与视频上传
    public func resetConnectionsForRouteSwitch() {
        // 统一由 LunaNetworkTransport.shared.resetAllSessionsForRouteSwitch() 原子重建 uploadSession
    }

    /// 将 tus POST 返回的 Location 安全规范化为当前网关同源 URL（兼容反代/隧道返回 http://127.0.0.1 或 http:// 协议头）
    public nonisolated static func resolveSameOriginTusLocation(rawLocation: String, gatewayBaseURL: String) -> String? {
        let rawLoc = rawLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBase = APIClient.trimBaseURL(gatewayBaseURL)
        guard !rawLoc.isEmpty, !trimmedBase.isEmpty else { return nil }
        if !rawLoc.hasPrefix("http://") && !rawLoc.hasPrefix("https://") {
            let candidate = trimmedBase + (rawLoc.hasPrefix("/") ? rawLoc : "/\(rawLoc)")
            guard let u = URL(string: candidate),
                  LunaMediaCacheService.isSameOrigin(url: u, gatewayBaseURL: trimmedBase) else { return nil }
            return candidate
        }
        guard let locURL = URL(string: rawLoc) else { return nil }
        if LunaMediaCacheService.isSameOrigin(url: locURL, gatewayBaseURL: trimmedBase) {
            return rawLoc
        }
        // 反代场景（如 Nginx/Cloudflare Tunnel/本机环回）常把 Location 写成 http://127.0.0.1:port/api/media/tus/<id>
        // 仅当路径明确为 /api/media/tus/ 时，才安全重写到当前网关同源地址，绝不向第三方域名外泄 Token
        guard let comps = URLComponents(url: locURL, resolvingAgainstBaseURL: false),
              comps.path.hasPrefix("/api/media/tus/") else {
            return nil
        }
        var rewritten = trimmedBase + comps.path
        if let q = comps.percentEncodedQuery, !q.isEmpty {
            rewritten += "?\(q)"
        }
        guard let finalURL = URL(string: rewritten),
              LunaMediaCacheService.isSameOrigin(url: finalURL, gatewayBaseURL: trimmedBase) else {
            return nil
        }
        return rewritten
    }

    /// 使用 600 秒长超时上传连接池执行兼容直传，避免被 APIClient 45 秒资源超时掐断大视频与慢网图片
    public func uploadLegacyBinary(
        baseURL: String,
        token: String,
        pathAndQuery: String,
        data bodyData: Data,
        contentType: String,
        fallbackName: String,
        kind: String,
        timeout: TimeInterval
    ) async throws -> LunaUploadedAttachment {
        let base = APIClient.trimBaseURL(baseURL)
        guard !base.isEmpty, let url = URL(string: base + pathAndQuery) else {
            throw APIClient.ClientError.invalidURL(pathAndQuery)
        }
        let req = APIClient.makeBearerRequest(
            url: url,
            method: "POST",
            token: token,
            timeout: timeout,
            headers: ["Content-Type": contentType],
            body: bodyData
        )
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIClient.ClientError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            throw APIClient.ClientError.httpStatus(http.statusCode, String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        let parsed = await Task.detached(priority: .userInitiated) { () -> (String, String, String?, String?, String?)? in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = json["path"] as? String, !path.isEmpty else { return nil }
            let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                path,
                (name?.isEmpty == false ? name! : fallbackName),
                json["id"] as? String,
                json["url"] as? String,
                (json["thumbUrl"] as? String) ?? (json["thumb_url"] as? String)
            )
        }.value
        guard let p = parsed else { throw APIClient.ClientError.invalidResponse }
        return LunaUploadedAttachment(
            id: p.2,
            url: p.3,
            thumbUrl: p.4,
            kind: kind,
            path: p.0,
            name: p.1,
            mime: contentType,
            size: bodyData.count,
            usedTus: false
        )
    }

    private func loadSessionsIfNeeded() {
        guard !loadedFromDefaults else { return }
        loadedFromDefaults = true
        guard let data = UserDefaults.standard.data(forKey: Self.sessionStorageKey),
              let decoded = try? APIClient.decoder.decode([String: SavedTusSession].self, from: data) else { return }
        let now = Date().timeIntervalSince1970
        sessions = decoded.filter { now - $0.value.updatedAt < Self.sessionTTLSeconds }
    }

    private func persistSessions() {
        let now = Date().timeIntervalSince1970
        sessions = sessions.filter { now - $0.value.updatedAt < Self.sessionTTLSeconds }
        if let data = try? Self.encoder.encode(sessions) { UserDefaults.standard.set(data, forKey: Self.sessionStorageKey) }
    }

    public static func fingerprint(baseURL: String, filename: String, mimeType: String, data: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("\(baseURL)|\(filename)|\(mimeType)|\(data.count)|".utf8))
        let n = 65_536
        if data.count <= n * 2 { hasher.update(data: data) }
        else { hasher.update(data: data.prefix(n)); let mid = data.count / 2 - n / 2; hasher.update(data: data[mid..<(mid + n)]); hasher.update(data: data.suffix(n)) }
        return String(hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    public func clearSession(for key: String) { loadSessionsIfNeeded(); if sessions.removeValue(forKey: key) != nil { persistSessions() } }

    private func saveProgress(key: String, uploadURL: String, totalBytes: Int64, offset: Int64, isResumed: Bool, onProgress: (@Sendable (LunaMediaUploadProgress) -> Void)?) {
        sessions[key] = SavedTusSession(uploadURL: uploadURL, totalBytes: totalBytes, lastOffset: offset, updatedAt: Date().timeIntervalSince1970)
        persistSessions()
        onProgress?(LunaMediaUploadProgress(sentBytes: offset, totalBytes: totalBytes, isResumed: isResumed))
    }

    public func upload(baseURL: String, token: String, data: Data, filename: String, mimeType: String, kind: String, resumeKey explicitKey: String? = nil, onProgress: (@Sendable (LunaMediaUploadProgress) -> Void)? = nil) async throws -> LunaUploadedAttachment {
        loadSessionsIfNeeded()
        let trimmedBase = APIClient.trimBaseURL(baseURL)
        guard !trimmedBase.isEmpty else { throw TusError.invalidGatewayURL }
        let totalBytes = Int64(data.count)
        let sessionKey = explicitKey ?? Self.fingerprint(baseURL: trimmedBase, filename: filename, mimeType: mimeType, data: data)
        var uploadURLString: String?; var currentOffset: Int64 = 0; var isResumed = false

        if let saved = sessions[sessionKey], saved.totalBytes == totalBytes {
            if let head = try? await headOffset(uploadURLString: saved.uploadURL, token: token) {
                uploadURLString = saved.uploadURL; currentOffset = min(max(0, head.offset), totalBytes); isResumed = currentOffset > 0
                saveProgress(key: sessionKey, uploadURL: saved.uploadURL, totalBytes: totalBytes, offset: currentOffset, isResumed: isResumed, onProgress: onProgress)
            } else { sessions.removeValue(forKey: sessionKey); persistSessions() }
        }
        if uploadURLString == nil {
            let created = try await createUpload(trimmedBase: trimmedBase, token: token, totalBytes: totalBytes, filename: filename, mimeType: mimeType, kind: kind)
            uploadURLString = created.uploadURL; currentOffset = created.offset
            saveProgress(key: sessionKey, uploadURL: created.uploadURL, totalBytes: totalBytes, offset: currentOffset, isResumed: false, onProgress: onProgress)
        }
        guard let activeURL = uploadURLString else { throw TusError.invalidServerResponse }

        let chunkSize = totalBytes > 20 * 1024 * 1024 ? 4 * 1024 * 1024 : 2 * 1024 * 1024
        var lastHeaders: [AnyHashable: Any] = [:]; var conflictRetries = 0

        while currentOffset < totalBytes {
            try Task.checkCancellation()
            let endOffset = min(currentOffset + Int64(chunkSize), totalBytes)
            let chunk = Data(data[Int(currentOffset)..<Int(endOffset)])
            var succeeded = false; var lastErr: Error?

            for attempt in 0..<3 {
                try Task.checkCancellation()
                do {
                    switch try await patchChunk(uploadURLString: activeURL, token: token, offset: currentOffset, chunk: chunk) {
                    case .advanced(let newOffset, let headers):
                        currentOffset = max(currentOffset, min(newOffset, totalBytes)); lastHeaders = headers; conflictRetries = 0
                        saveProgress(key: sessionKey, uploadURL: activeURL, totalBytes: totalBytes, offset: currentOffset, isResumed: isResumed, onProgress: onProgress)
                        succeeded = true
                    case .conflict(let serverOffset):
                        conflictRetries += 1
                        if conflictRetries > 5 { throw TusError.interrupted(sentBytes: currentOffset, totalBytes: totalBytes, underlyingMessage: "分片偏移校验多次冲突") }
                        if let serverOffset { currentOffset = min(max(0, serverOffset), totalBytes) }
                        else if let head = try await headOffset(uploadURLString: activeURL, token: token) { currentOffset = min(max(0, head.offset), totalBytes) }
                        isResumed = currentOffset > 0
                        saveProgress(key: sessionKey, uploadURL: activeURL, totalBytes: totalBytes, offset: currentOffset, isResumed: isResumed, onProgress: onProgress)
                        succeeded = true
                    }
                    if succeeded { break }
                } catch is CancellationError { throw CancellationError() } catch {
                    lastErr = error
                    if attempt < 2 {
                        try? await Task.sleep(for: attempt == 0 ? .milliseconds(800) : .seconds(2))
                        if let head = try? await headOffset(uploadURLString: activeURL, token: token) {
                            let synced = min(max(0, head.offset), totalBytes)
                            if synced != currentOffset {
                                currentOffset = synced; isResumed = currentOffset > 0
                                saveProgress(key: sessionKey, uploadURL: activeURL, totalBytes: totalBytes, offset: currentOffset, isResumed: isResumed, onProgress: onProgress)
                                succeeded = true; break
                            }
                        }
                    }
                }
            }
            if !succeeded { throw TusError.interrupted(sentBytes: currentOffset, totalBytes: totalBytes, underlyingMessage: lastErr?.localizedDescription ?? "网络中断") }
        }

        let headerAtt = parseAttachmentFromHeaders(lastHeaders, fallbackName: filename, fallbackMime: mimeType, fallbackKind: kind, fallbackSize: data.count)
        let att: LunaUploadedAttachment?
        if let headerAtt {
            att = headerAtt
        } else {
            att = try await fetchCompletedAttachmentMetadata(uploadURLString: activeURL, token: token, fallbackName: filename, fallbackMime: mimeType, fallbackKind: kind, fallbackSize: data.count)
        }
        guard let finalAtt = att else { throw TusError.invalidServerResponse }
        sessions.removeValue(forKey: sessionKey); persistSessions()
        onProgress?(LunaMediaUploadProgress(sentBytes: totalBytes, totalBytes: totalBytes, isResumed: isResumed))
        return finalAtt
    }

    private func makeTusRequest(_ urlStr: String, method: String, token: String, timeout: TimeInterval, headers: [String: String] = [:], body: Data? = nil) throws -> URLRequest {
        guard let url = URL(string: urlStr) else { throw TusError.invalidGatewayURL }
        var h = headers; h["Tus-Resumable"] = Self.tusVersion
        return APIClient.makeBearerRequest(url: url, method: method, token: token, timeout: timeout, headers: h, body: body)
    }

    private func createUpload(trimmedBase: String, token: String, totalBytes: Int64, filename: String, mimeType: String, kind: String) async throws -> (uploadURL: String, offset: Int64) {
        let meta = ["filename \(Data(filename.utf8).base64EncodedString())", "filetype \(Data((mimeType.isEmpty ? "application/octet-stream" : mimeType).utf8).base64EncodedString())", "kind \(Data((kind.isEmpty ? "auto" : kind).utf8).base64EncodedString())"].joined(separator: ",")
        let (respData, resp) = try await session.data(for: try makeTusRequest("\(trimmedBase)/api/media/tus", method: "POST", token: token, timeout: 30, headers: ["Upload-Length": "\(totalBytes)", "Upload-Metadata": meta]))
        guard let http = resp as? HTTPURLResponse else { throw TusError.invalidServerResponse }
        if [404, 405, 501].contains(http.statusCode) { throw TusError.unsupportedByGateway }
        guard (200...299).contains(http.statusCode) else { throw TusError.serverRejected(statusCode: http.statusCode, message: String(data: respData.prefix(200), encoding: .utf8) ?? "") }
        guard let rawLoc = http.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines), !rawLoc.isEmpty else { throw TusError.invalidServerResponse }
        guard let resolved = Self.resolveSameOriginTusLocation(rawLocation: rawLoc, gatewayBaseURL: trimmedBase) else {
            throw TusError.invalidServerResponse
        }
        return (resolved, max(0, Int64(http.value(forHTTPHeaderField: "Upload-Offset") ?? "0") ?? 0))
    }

    private func headOffset(uploadURLString: String, token: String) async throws -> (offset: Int64, length: Int64?)? {
        guard let req = try? makeTusRequest(uploadURLString, method: "HEAD", token: token, timeout: 20) else { return nil }
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, ![404, 410].contains(http.statusCode), (200...299).contains(http.statusCode),
              let offset = http.value(forHTTPHeaderField: "Upload-Offset").flatMap(Int64.init) else { return nil }
        return (max(0, offset), http.value(forHTTPHeaderField: "Upload-Length").flatMap(Int64.init))
    }

    private func patchChunk(uploadURLString: String, token: String, offset: Int64, chunk: Data) async throws -> PatchResult {
        let (respData, resp) = try await session.data(for: try makeTusRequest(uploadURLString, method: "PATCH", token: token, timeout: 60, headers: ["Content-Type": "application/offset+octet-stream", "Upload-Offset": "\(offset)"], body: chunk))
        guard let http = resp as? HTTPURLResponse else { throw TusError.invalidServerResponse }
        if http.statusCode == 409 { return .conflict(serverOffset: http.value(forHTTPHeaderField: "Upload-Offset").flatMap(Int64.init)) }
        guard (200...299).contains(http.statusCode) else { throw TusError.serverRejected(statusCode: http.statusCode, message: String(data: respData.prefix(200), encoding: .utf8) ?? "") }
        return .advanced(newOffset: http.value(forHTTPHeaderField: "Upload-Offset").flatMap(Int64.init) ?? (offset + Int64(chunk.count)), headers: http.allHeaderFields)
    }

    private func headerValue(_ headers: [AnyHashable: Any], name: String) -> String? {
        let lower = name.lowercased()
        for (k, v) in headers where String(describing: k).lowercased() == lower {
            let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines); return s.isEmpty ? nil : s
        }
        return nil
    }

    private func parseAttachmentFromHeaders(_ headers: [AnyHashable: Any], fallbackName: String, fallbackMime: String, fallbackKind: String, fallbackSize: Int) -> LunaUploadedAttachment? {
        guard let path = headerValue(headers, name: "X-Attachment-Path"), !path.isEmpty else { return nil }
        let rawName = headerValue(headers, name: "X-Attachment-Name"); let decoded = rawName?.removingPercentEncoding ?? rawName ?? fallbackName
        let mime = headerValue(headers, name: "X-Attachment-Mime") ?? fallbackMime
        return LunaUploadedAttachment(id: headerValue(headers, name: "X-Attachment-Id"), url: headerValue(headers, name: "X-Attachment-Url"), thumbUrl: headerValue(headers, name: "X-Attachment-Thumb-Url"), kind: headerValue(headers, name: "X-Attachment-Kind") ?? fallbackKind, path: path, name: decoded.isEmpty ? fallbackName : decoded, mime: mime.isEmpty ? fallbackMime : mime, size: headerValue(headers, name: "X-Attachment-Size").flatMap(Int.init) ?? fallbackSize, usedTus: true)
    }

    private func fetchCompletedAttachmentMetadata(uploadURLString: String, token: String, fallbackName: String, fallbackMime: String, fallbackKind: String, fallbackSize: Int) async throws -> LunaUploadedAttachment? {
        guard let req = try? makeTusRequest(uploadURLString, method: "GET", token: token, timeout: 20) else { return nil }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let obj = (root["attachment"] as? [String: Any]) ?? root
        guard let path = obj["path"] as? String, !path.isEmpty else { return nil }
        let name = (obj["name"] as? String) ?? fallbackName; let mime = (obj["mime"] as? String) ?? (obj["mimeType"] as? String) ?? fallbackMime
        return LunaUploadedAttachment(id: obj["id"] as? String, url: obj["url"] as? String, thumbUrl: (obj["thumbUrl"] as? String) ?? (obj["thumb_url"] as? String), kind: (obj["kind"] as? String) ?? fallbackKind, path: path, name: name.isEmpty ? fallbackName : name, mime: mime.isEmpty ? fallbackMime : mime, size: (obj["size"] as? Int) ?? fallbackSize, usedTus: true)
    }
}

// MARK: - 3. 缩略图持久化磁盘缓存（ETag/304）+ HTTP Range 206 断点下载服务

public actor LunaMediaCacheService {
    public static let shared = LunaMediaCacheService()
    private static let encoder = JSONEncoder()

    private struct CacheMeta: Codable, Sendable { var etag, contentType: String?; var totalBytes: Int64?; var updatedAt: TimeInterval; var lastRevalidatedAt: TimeInterval? }

    private var session: URLSession { LunaNetworkTransport.shared.mediaSession }

    /// 切网/切道时同步取消在飞媒体任务（连接池由 LunaNetworkTransport 统一重建）
    public func resetConnectionsForRouteSwitch() {
        for task in inFlightDownloads.values { task.cancel() }
        inFlightDownloads.removeAll()
        for task in inFlightThumbTasks.values { task.cancel() }
        inFlightThumbTasks.removeAll()
        revalidatingKeys.removeAll()
    }
    private let revalidateCooldown: TimeInterval = 600
    private var revalidatingKeys = Set<String>()
    private var inFlightDownloads: [String: Task<(localURL: URL, totalBytes: Int64), Error>] = [:]
    private var inFlightDownloadProgressListeners: [String: [UUID: @Sendable (LunaMediaDownloadProgress) -> Void]] = [:]
    private var inFlightThumbTasks: [String: Task<(data: Data, localURL: URL), Error>] = [:]

    /// 后台异步迁移旧版 Application Support/LunaAgent/AttachmentCache 到 Caches 目录（保留离线附件，绝不阻塞主线程）
    private nonisolated static let legacyAttachmentCacheCleanupOnce: Void = {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
            let legacy = appSup.appendingPathComponent("LunaAgent/AttachmentCache", isDirectory: true)
            guard fm.fileExists(atPath: legacy.path) else { return }
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
            let targetRoot = caches.appendingPathComponent("LunaAgent/AttachmentCache", isDirectory: true)
            try? fm.createDirectory(at: targetRoot, withIntermediateDirectories: true)
            if let subDirs = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for item in subDirs {
                    let dst = targetRoot.appendingPathComponent(item.lastPathComponent)
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    if isDir {
                        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
                        if let files = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                            for file in files {
                                let dstFile = dst.appendingPathComponent(file.lastPathComponent)
                                if !fm.fileExists(atPath: dstFile.path) {
                                    try? fm.moveItem(at: file, to: dstFile)
                                }
                            }
                        }
                    } else if !fm.fileExists(atPath: dst.path) {
                        try? fm.moveItem(at: item, to: dst)
                    }
                }
            }
            try? fm.removeItem(at: legacy)
        }
    }()

    private nonisolated static func ensureDir(_ sub: String) -> URL {
        _ = legacyAttachmentCacheCleanupOnce
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let root = caches.appendingPathComponent("LunaAgent/AttachmentCache", isDirectory: true)
        let url = root.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var mutableRoot = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableRoot.setResourceValues(values)
        return url
    }

    private nonisolated static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "3gp"]

    public nonisolated static func isVideoAttachment(filename: String, urlOrPath: String) -> Bool {
        let nameExt = ((filename as NSString).pathExtension).lowercased()
        if videoExtensions.contains(nameExt) { return true }
        let clean = urlOrPath.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? urlOrPath
        let urlExt = ((clean as NSString).pathExtension).lowercased()
        return videoExtensions.contains(urlExt)
    }

    public nonisolated static func stableHash(_ text: String) -> String { String(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20)) }

    public nonisolated static func sanitizedFilename(_ raw: String, fallbackURLOrPath: String? = nil) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        func validExtension(from pathLike: String) -> String {
            let stripped = pathLike.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? pathLike
            let decoded = stripped.removingPercentEncoding ?? stripped
            let ext = (decoded as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !ext.isEmpty, ext.count <= 10, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                return ""
            }
            return ext
        }

        let rawExt = validExtension(from: cleaned)
        let fallbackExt = fallbackURLOrPath.map(validExtension(from:)) ?? ""
        let resolvedExt = !rawExt.isEmpty ? rawExt : fallbackExt

        if cleaned.isEmpty {
            return resolvedExt.isEmpty ? "media.bin" : "media.\(resolvedExt)"
        }

        if resolvedExt.isEmpty {
            return String(cleaned.prefix(80))
        }

        let stem: String
        if !rawExt.isEmpty {
            stem = (cleaned as NSString).deletingPathExtension
        } else {
            stem = cleaned
        }
        let maxStemLen = max(16, 80 - resolvedExt.count - 1)
        let safeStem = stem.isEmpty ? "media" : String(stem.prefix(maxStemLen))
        return "\(safeStem).\(resolvedExt)"
    }

    public nonisolated static func originalCacheURL(urlOrPath: String, filename: String) -> URL {
        ensureDir("originals").appendingPathComponent("\(stableHash(urlOrPath))_\(sanitizedFilename(filename, fallbackURLOrPath: urlOrPath))")
    }

    /// 兼容含中文、空格或特殊字符的附件路径与查询参数，避免 URL(string:) 返回 nil
    public nonisolated static func safeURL(from rawString: String) -> URL? {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = URL(string: trimmed) { return direct }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let u = URL(string: encoded) {
            return u
        }
        return nil
    }
    public nonisolated static func partialDownloadURL(for originalURL: URL) -> URL { originalURL.appendingPathExtension("part") }
    public nonisolated static func thumbnailCacheURL(urlOrPath: String, width: Int = 480) -> URL { ensureDir("thumbs").appendingPathComponent("\(stableHash("\(urlOrPath)|w=\(width)")).thumb") }
    private nonisolated static func metaURL(for fileURL: URL) -> URL { fileURL.appendingPathExtension("meta.json") }

    /// 严格同源校验（scheme + host + 归一化端口），防止前缀欺骗或第三方媒体 URL 泄露 Bearer Token
    public nonisolated static func isSameOrigin(url: URL, gatewayBaseURL: String) -> Bool {
        let trimmedBase = APIClient.trimBaseURL(gatewayBaseURL)
        guard !trimmedBase.isEmpty, let base = URL(string: trimmedBase) else { return false }
        guard let uScheme = url.scheme?.lowercased(), let bScheme = base.scheme?.lowercased(), uScheme == bScheme else { return false }
        guard let uHost = url.host?.lowercased(), let bHost = base.host?.lowercased(), !uHost.isEmpty, uHost == bHost else { return false }
        func normalizedPort(_ target: URL, scheme: String) -> Int? {
            if let p = target.port { return p }
            if scheme == "https" { return 443 }
            if scheme == "http" { return 80 }
            return nil
        }
        return normalizedPort(url, scheme: uScheme) == normalizedPort(base, scheme: bScheme)
    }

    public nonisolated static func resolveURLString(urlOrPath: String, thumbUrl: String? = nil, baseURL: String, preferThumbnail: Bool, width: Int = 480) -> (urlString: String, isGatewayURL: Bool, isThumbnailQuery: Bool) {
        let base = APIClient.trimBaseURL(baseURL)
        let explicit = thumbUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let raw = (preferThumbnail && !explicit.isEmpty) ? explicit : urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAbs = raw.hasPrefix("http://") || raw.hasPrefix("https://")
        let full = isAbs ? raw : base + (raw.hasPrefix("/") ? raw : "/\(raw)")
        let isGW: Bool = {
            guard isAbs else { return true }
            guard let targetURL = safeURL(from: full) else { return false }
            return isSameOrigin(url: targetURL, gatewayBaseURL: base)
        }()
        let normalizedFull = safeURL(from: full)?.absoluteString ?? full
        guard preferThumbnail, isGW, var comps = URLComponents(string: normalizedFull) else { return (normalizedFull, isGW, false) }
        let low = comps.path.lowercased()
        guard low.contains("/api/attachments/") || low.contains("/file") else { return (normalizedFull, isGW, false) }
        var items = comps.queryItems ?? []
        for (k, v) in [("thumb", "1"), ("w", "\(width)"), ("format", "jpeg")] where !items.contains(where: { $0.name == k }) { items.append(URLQueryItem(name: k, value: v)) }
        comps.queryItems = items
        return (comps.url?.absoluteString ?? normalizedFull, true, true)
    }

    public func fetchThumbnailData(urlOrPath: String, thumbUrl: String?, filename: String, baseURL: String, token: String, width: Int = 480, forceRefresh: Bool = false) async throws -> (data: Data, localURL: URL) {
        let thumbURL = Self.thumbnailCacheURL(urlOrPath: urlOrPath, width: width)
        let metaFile = Self.metaURL(for: thumbURL)
        if !forceRefresh, let cached = try? Data(contentsOf: thumbURL), !cached.isEmpty {
            scheduleBackgroundETagRevalidationIfNeeded(urlOrPath: urlOrPath, thumbUrl: thumbUrl, baseURL: baseURL, token: token, width: width, thumbFileURL: thumbURL, metaFileURL: metaFile)
            return (cached, thumbURL)
        }
        if !Self.isVideoAttachment(filename: filename, urlOrPath: urlOrPath) {
            let origURL = Self.originalCacheURL(urlOrPath: urlOrPath, filename: filename)
            if !forceRefresh, let orig = try? Data(contentsOf: origURL), !orig.isEmpty { return (orig, origURL) }
        }

        let inFlightKey = "\(urlOrPath)|w=\(width)"
        if !forceRefresh, let existing = inFlightThumbTasks[inFlightKey] {
            return try await existing.value
        }

        let task = Task<(data: Data, localURL: URL), Error> {
            try await self.performThumbnailNetworkFetch(
                urlOrPath: urlOrPath,
                thumbUrl: thumbUrl,
                filename: filename,
                baseURL: baseURL,
                token: token,
                width: width,
                thumbURL: thumbURL,
                metaFile: metaFile,
                forceRefresh: forceRefresh
            )
        }
        inFlightThumbTasks[inFlightKey] = task
        defer { inFlightThumbTasks.removeValue(forKey: inFlightKey) }
        return try await task.value
    }

    private func performThumbnailNetworkFetch(urlOrPath: String, thumbUrl: String?, filename: String, baseURL: String, token: String, width: Int, thumbURL: URL, metaFile: URL, forceRefresh: Bool = false) async throws -> (data: Data, localURL: URL) {
        let resolved = Self.resolveURLString(urlOrPath: urlOrPath, thumbUrl: thumbUrl, baseURL: baseURL, preferThumbnail: true, width: width)
        guard let url = Self.safeURL(from: resolved.urlString) else { throw APIClient.ClientError.invalidURL(resolved.urlString) }
        let existingMeta = readMeta(at: metaFile)
        var headers: [String: String] = [:]
        if !forceRefresh, let etag = existingMeta?.etag, !etag.isEmpty, FileManager.default.fileExists(atPath: thumbURL.path) { headers["If-None-Match"] = etag }
        do {
            var request = APIClient.makeBearerRequest(url: url, method: "GET", token: resolved.isGatewayURL ? token : "", timeout: 30, headers: headers)
            if forceRefresh {
                request.cachePolicy = .reloadIgnoringLocalCacheData
            }
            let (data, resp) = try await session.data(for: request)
            guard let http = resp as? HTTPURLResponse else { throw APIClient.ClientError.invalidResponse }
            let now = Date().timeIntervalSince1970
            if http.statusCode == 304, let cached = try? Data(contentsOf: thumbURL), !cached.isEmpty {
                var next = existingMeta ?? CacheMeta(etag: nil, contentType: nil, totalBytes: Int64(cached.count), updatedAt: now, lastRevalidatedAt: nil)
                next.lastRevalidatedAt = now; writeMeta(next, to: metaFile); return (cached, thumbURL)
            }
            if (200...299).contains(http.statusCode), !data.isEmpty {
                if Self.isUnexpectedHTMLResponse(contentType: http.value(forHTTPHeaderField: "Content-Type"), filename: filename, url: url) {
                    throw APIClient.ClientError.httpStatus(401, "unexpected html response")
                }
                try? data.write(to: thumbURL, options: .atomic)
                writeMeta(CacheMeta(etag: http.value(forHTTPHeaderField: "ETag"), contentType: http.value(forHTTPHeaderField: "Content-Type"), totalBytes: Int64(data.count), updatedAt: now, lastRevalidatedAt: now), to: metaFile)
                return (data, thumbURL)
            }
            if resolved.isThumbnailQuery && [400, 404, 415, 501].contains(http.statusCode)
                && !Self.isVideoAttachment(filename: filename, urlOrPath: urlOrPath) {
                let fb = try await fetchOriginalWithRangeResume(urlOrPath: urlOrPath, filename: filename, baseURL: baseURL, token: token, onProgress: nil)
                return (try Data(contentsOf: fb.localURL), fb.localURL)
            }
            throw APIClient.ClientError.httpStatus(http.statusCode, String(data: data.prefix(160), encoding: .utf8) ?? "")
        } catch {
            // 401/403 鉴权失败严禁降级展示旧缓存
            if LunaAttachmentErrorFormatter.isAuthFailure(error) {
                throw error
            }
            if let cached = try? Data(contentsOf: thumbURL), !cached.isEmpty { return (cached, thumbURL) }
            throw error
        }
    }

    public func fetchOriginalWithRangeResume(urlOrPath: String, filename: String, baseURL: String, token: String, forceRedownload: Bool = false, onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)? = nil) async throws -> (localURL: URL, totalBytes: Int64) {
        let finalURL = Self.originalCacheURL(urlOrPath: urlOrPath, filename: filename)
        let partURL = Self.partialDownloadURL(for: finalURL)
        if !forceRedownload, let size = fileSize(at: finalURL), size > 0 {
            onProgress?(LunaMediaDownloadProgress(receivedBytes: size, totalBytes: size, isResumed: false)); return (finalURL, size)
        }
        if forceRedownload { try? FileManager.default.removeItem(at: finalURL); try? FileManager.default.removeItem(at: partURL) }
        let resolved = Self.resolveURLString(urlOrPath: urlOrPath, thumbUrl: nil, baseURL: baseURL, preferThumbnail: false)
        guard let url = Self.safeURL(from: resolved.urlString) else { throw APIClient.ClientError.invalidURL(resolved.urlString) }
        let downloadKey = finalURL.path
        let listenerId = UUID()
        if let onProgress {
            var listeners = inFlightDownloadProgressListeners[downloadKey] ?? [:]
            listeners[listenerId] = onProgress
            inFlightDownloadProgressListeners[downloadKey] = listeners
        }
        defer {
            if var listeners = inFlightDownloadProgressListeners[downloadKey] {
                listeners.removeValue(forKey: listenerId)
                if listeners.isEmpty {
                    inFlightDownloadProgressListeners.removeValue(forKey: downloadKey)
                } else {
                    inFlightDownloadProgressListeners[downloadKey] = listeners
                }
            }
        }
        if let existingTask = inFlightDownloads[downloadKey] {
            return try await existingTask.value
        }
        let preferDirectBulkDownload = Self.shouldUseDirectBulkDownload(filename: filename, urlOrPath: urlOrPath, partURL: partURL)
        let broadcastProgress: @Sendable (LunaMediaDownloadProgress) -> Void = { progress in
            Task { [weak self] in
                await self?.emitDownloadProgress(progress, for: downloadKey)
            }
        }
        let task = Task<(localURL: URL, totalBytes: Int64), Error> {
            if preferDirectBulkDownload {
                return try await self.performDirectBulkDownload(
                    url: url, filename: filename, isGatewayURL: resolved.isGatewayURL, token: token,
                    finalURL: finalURL, metaFileURL: Self.metaURL(for: finalURL),
                    onProgress: broadcastProgress
                )
            }
            return try await self.performRangeDownload(
                url: url, filename: filename, isGatewayURL: resolved.isGatewayURL, token: token,
                finalURL: finalURL, partURL: partURL, metaFileURL: Self.metaURL(for: finalURL),
                allowRetryOn416: true, onProgress: broadcastProgress
            )
        }
        inFlightDownloads[downloadKey] = task
        defer { inFlightDownloads.removeValue(forKey: downloadKey) }
        return try await task.value
    }

    private func emitDownloadProgress(_ progress: LunaMediaDownloadProgress, for downloadKey: String) {
        guard let listeners = inFlightDownloadProgressListeners[downloadKey], !listeners.isEmpty else { return }
        for handler in listeners.values {
            handler(progress)
        }
    }

    private static let directBulkDownloadExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn"
    ]

    /// 无 .part 断点文件且为 Markdown 文档附件时直接走整块 data(for:) 拉取，避免几十 MB 的 .log/.json/.csv 整块入内存。
    static func shouldUseDirectBulkDownload(filename: String, urlOrPath: String, partURL: URL) -> Bool {
        if FileManager.default.fileExists(atPath: partURL.path) { return false }
        let nameExt = ((filename as NSString).pathExtension).lowercased()
        if directBulkDownloadExtensions.contains(nameExt) { return true }
        let clean = urlOrPath.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? urlOrPath
        let urlExt = ((clean as NSString).pathExtension).lowercased()
        return directBulkDownloadExtensions.contains(urlExt)
    }

    private static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]

    /// 当目标文件不是 HTML，但服务端返回了 text/html（例如登录页或反代错误页）时拦截，避免污染本地附件缓存。
    public nonisolated static func isUnexpectedHTMLResponse(contentType: String?, filename: String, url: URL) -> Bool {
        guard let ct = contentType?.lowercased(), ct.contains("text/html") else { return false }
        let nameExt = ((filename as NSString).pathExtension).lowercased()
        if htmlExtensions.contains(nameExt) { return false }
        let urlExt = url.pathExtension.lowercased()
        if htmlExtensions.contains(urlExt) { return false }
        return !nameExt.isEmpty || !urlExt.isEmpty
    }

    private func performDirectBulkDownload(
        url: URL,
        filename: String,
        isGatewayURL: Bool,
        token: String,
        finalURL: URL,
        metaFileURL: URL,
        onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)?
    ) async throws -> (localURL: URL, totalBytes: Int64) {
        onProgress?(LunaMediaDownloadProgress(receivedBytes: 0, totalBytes: 0, isResumed: false))
        let req = APIClient.makeBearerRequest(url: url, method: "GET", token: isGatewayURL ? token : "", timeout: 60)
        let (data, resp) = try await session.data(for: req)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw APIClient.ClientError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            throw APIClient.ClientError.httpStatus(http.statusCode, String(data: data.prefix(160), encoding: .utf8) ?? "")
        }
        if Self.isUnexpectedHTMLResponse(contentType: http.value(forHTTPHeaderField: "Content-Type"), filename: filename, url: url) {
            throw APIClient.ClientError.httpStatus(401, "unexpected html response")
        }
        if data.isEmpty && http.expectedContentLength > 0 {
            throw URLError(.networkConnectionLost)
        }
        try data.write(to: finalURL, options: .atomic)
        let total = Int64(data.count)
        let now = Date().timeIntervalSince1970
        writeMeta(CacheMeta(etag: http.value(forHTTPHeaderField: "ETag"), contentType: http.value(forHTTPHeaderField: "Content-Type"), totalBytes: total, updatedAt: now, lastRevalidatedAt: now), to: metaFileURL)
        onProgress?(LunaMediaDownloadProgress(receivedBytes: total, totalBytes: total, isResumed: false))
        return (finalURL, total)
    }

    private func fileSize(at url: URL) -> Int64? {
        guard FileManager.default.fileExists(atPath: url.path), let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    private func performRangeDownload(
        url: URL,
        filename: String,
        isGatewayURL: Bool,
        token: String,
        finalURL: URL,
        partURL: URL,
        metaFileURL: URL,
        allowRetryOn416: Bool,
        onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)?
    ) async throws -> (localURL: URL, totalBytes: Int64) {
        let existingBytes = max(0, fileSize(at: partURL) ?? 0)
        let req = APIClient.makeBearerRequest(
            url: url,
            method: "GET",
            token: isGatewayURL ? token : "",
            timeout: 180,
            headers: existingBytes > 0 ? ["Range": "bytes=\(existingBytes)-"] : [:]
        )

        let outcome: LunaRangeChunkStreamDelegate.Outcome
        do {
            outcome = try await streamChunkDownload(
                request: req,
                filename: filename,
                partURL: partURL,
                existingBytes: existingBytes,
                onProgress: onProgress
            )
        } catch LunaRangeChunkStreamDelegate.StreamError.rangeNotSatisfiable where allowRetryOn416 {
            try? FileManager.default.removeItem(at: partURL)
            return try await performRangeDownload(
                url: url,
                filename: filename,
                isGatewayURL: isGatewayURL,
                token: token,
                finalURL: finalURL,
                partURL: partURL,
                metaFileURL: metaFileURL,
                allowRetryOn416: false,
                onProgress: onProgress
            )
        }

        if FileManager.default.fileExists(atPath: finalURL.path) { try? FileManager.default.removeItem(at: finalURL) }
        try FileManager.default.moveItem(at: partURL, to: finalURL)
        let now = Date().timeIntervalSince1970
        writeMeta(
            CacheMeta(
                etag: outcome.etag,
                contentType: outcome.contentType,
                totalBytes: outcome.receivedBytes,
                updatedAt: now,
                lastRevalidatedAt: now
            ),
            to: metaFileURL
        )
        onProgress?(LunaMediaDownloadProgress(
            receivedBytes: outcome.receivedBytes,
            totalBytes: max(outcome.expectedTotal, outcome.receivedBytes),
            isResumed: outcome.isResumed
        ))
        return (finalURL, outcome.receivedBytes)
    }

    /// 基于 URLSessionDataDelegate 的内核大块直写流式下载：
    /// 彻底规避逐字节 AsyncBytes 调度开销（33MB 视频从 3500 万次迭代降至数百次块写入），
    /// 同时完整保留 HTTP Range 206 断点续传、TLS SPKI 钉扎与截断/HTML 脏缓存防护。
    private func streamChunkDownload(
        request: URLRequest,
        filename: String,
        partURL: URL,
        existingBytes: Int64,
        onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)?
    ) async throws -> LunaRangeChunkStreamDelegate.Outcome {
        let task = session.dataTask(with: request)
        let delegate = LunaRangeChunkStreamDelegate(
            filename: filename,
            requestURL: request.url,
            partURL: partURL,
            initialExistingBytes: existingBytes,
            onProgress: onProgress
        )
        task.delegate = delegate

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.attach(continuation: continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    public func seedThumbnailCache(urlOrPath: String, data: Data, width: Int = 480) {
        guard !urlOrPath.isEmpty, !data.isEmpty else { return }
        try? data.write(to: Self.thumbnailCacheURL(urlOrPath: urlOrPath, width: width), options: .atomic)
    }

    /// 清理本地媒体缩略图与原图磁盘缓存（不影响用户配置、Keychain 或聊天记录）
    public func clearAllMediaCache() {
        for sub in ["thumbs", "originals"] {
            let dir = Self.ensureDir(sub)
            try? FileManager.default.removeItem(at: dir)
            _ = Self.ensureDir(sub)
        }
        LunaLog.cache.info("cleared local media cache directories")
    }

    private func scheduleBackgroundETagRevalidationIfNeeded(urlOrPath: String, thumbUrl: String?, baseURL: String, token: String, width: Int, thumbFileURL: URL, metaFileURL: URL) {
        guard let meta = readMeta(at: metaFileURL), let etag = meta.etag, !etag.isEmpty else { return }
        if let last = meta.lastRevalidatedAt, Date().timeIntervalSince1970 - last < revalidateCooldown { return }
        let key = thumbFileURL.lastPathComponent
        guard revalidatingKeys.insert(key).inserted else { return }
        Task.detached(priority: .utility) { [weak self] in
            await self?.performBackgroundRevalidate(key: key, urlOrPath: urlOrPath, thumbUrl: thumbUrl, baseURL: baseURL, token: token, width: width, etag: etag, thumbFileURL: thumbFileURL, metaFileURL: metaFileURL)
        }
    }

    private func performBackgroundRevalidate(key: String, urlOrPath: String, thumbUrl: String?, baseURL: String, token: String, width: Int, etag: String, thumbFileURL: URL, metaFileURL: URL) async {
        defer { revalidatingKeys.remove(key) }
        let resolved = Self.resolveURLString(urlOrPath: urlOrPath, thumbUrl: thumbUrl, baseURL: baseURL, preferThumbnail: true, width: width)
        guard let url = Self.safeURL(from: resolved.urlString),
              let (data, resp) = try? await session.data(for: APIClient.makeBearerRequest(url: url, method: "GET", token: resolved.isGatewayURL ? token : "", timeout: 15, headers: ["If-None-Match": etag])),
              let http = resp as? HTTPURLResponse else { return }
        let now = Date().timeIntervalSince1970
        if http.statusCode == 304 {
            var updated = readMeta(at: metaFileURL) ?? CacheMeta(etag: etag, contentType: nil, totalBytes: nil, updatedAt: now, lastRevalidatedAt: now)
            updated.lastRevalidatedAt = now; writeMeta(updated, to: metaFileURL)
        } else if (200...299).contains(http.statusCode), !data.isEmpty {
            try? data.write(to: thumbFileURL, options: .atomic)
            writeMeta(CacheMeta(etag: http.value(forHTTPHeaderField: "ETag") ?? etag, contentType: http.value(forHTTPHeaderField: "Content-Type"), totalBytes: Int64(data.count), updatedAt: now, lastRevalidatedAt: now), to: metaFileURL)
        }
    }

    private func readMeta(at url: URL) -> CacheMeta? { (try? Data(contentsOf: url)).flatMap { try? APIClient.decoder.decode(CacheMeta.self, from: $0) } }
    private func writeMeta(_ meta: CacheMeta, to url: URL) { if let data = try? Self.encoder.encode(meta) { try? data.write(to: url, options: .atomic) } }
}

// MARK: - 4. 内核大块流式 Range 下载代理（零逐字节调度 + 截断/HTML 脏缓存防护）

final class LunaRangeChunkStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Outcome: Sendable {
        let receivedBytes: Int64
        let expectedTotal: Int64
        let isResumed: Bool
        let etag: String?
        let contentType: String?
    }

    enum StreamError: Error {
        case rangeNotSatisfiable
        case truncated(received: Int64, expected: Int64)
    }

    private let filename: String
    private let requestURL: URL?
    private let partURL: URL
    private let initialExistingBytes: Int64
    private let onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)?

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Outcome, Error>?
    private var fileHandle: FileHandle?
    private var receivedBytes: Int64 = 0
    private var lastReportedBytes: Int64 = 0
    private var expectedTotal: Int64 = 0
    private var isResumed = false
    private var etag: String?
    private var contentType: String?
    private var pendingError: Error?
    private var pendingResult: Result<Outcome, Error>?
    private var finished = false

    init(
        filename: String,
        requestURL: URL?,
        partURL: URL,
        initialExistingBytes: Int64,
        onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)?
    ) {
        self.filename = filename
        self.requestURL = requestURL
        self.partURL = partURL
        self.initialExistingBytes = initialExistingBytes
        self.onProgress = onProgress
        super.init()
    }

    deinit {
        lock.lock()
        closeHandleLocked()
        lock.unlock()
    }

    func attach(continuation: CheckedContinuation<Outcome, Error>) {
        lock.lock()
        if finished, let result = pendingResult {
            pendingResult = nil
            lock.unlock()
            switch result {
            case .success(let outcome):
                continuation.resume(returning: outcome)
            case .failure(let err):
                continuation.resume(throwing: err)
            }
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    private func closeHandleLocked() {
        if let fh = fileHandle {
            try? fh.synchronize()
            try? fh.close()
            fileHandle = nil
        }
    }

    private func completeOnce(result: Result<Outcome, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        closeHandleLocked()
        let cont = continuation
        continuation = nil
        if cont == nil {
            pendingResult = result
        }
        lock.unlock()
        guard let cont else { return }
        switch result {
        case .success(let outcome):
            cont.resume(returning: outcome)
        case .failure(let err):
            cont.resume(throwing: err)
        }
    }

    // 将 TLS SPKI 钉扎与防跨源重定向完整转发给全局直连安全代理
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        LunaDirectTLSURLSessionDelegate.shared.urlSession(
            session,
            task: task,
            didReceive: challenge,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        LunaDirectTLSURLSessionDelegate.shared.urlSession(
            session,
            task: task,
            willPerformHTTPRedirection: response,
            newRequest: request,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            lock.lock(); pendingError = APIClient.ClientError.invalidResponse; lock.unlock()
            completionHandler(.cancel)
            return
        }
        if http.statusCode == 416 {
            lock.lock(); pendingError = StreamError.rangeNotSatisfiable; lock.unlock()
            completionHandler(.cancel)
            return
        }
        guard http.statusCode == 206 || (200...299).contains(http.statusCode) else {
            lock.lock(); pendingError = APIClient.ClientError.httpStatus(http.statusCode, ""); lock.unlock()
            completionHandler(.cancel)
            return
        }
        let respCT = http.value(forHTTPHeaderField: "Content-Type")
        if let targetURL = http.url ?? requestURL,
           LunaMediaCacheService.isUnexpectedHTMLResponse(contentType: respCT, filename: filename, url: targetURL) {
            lock.lock(); pendingError = APIClient.ClientError.httpStatus(401, "unexpected html response"); lock.unlock()
            completionHandler(.cancel)
            return
        }

        let partial = http.statusCode == 206 && initialExistingBytes > 0
        var baseOffset = partial ? initialExistingBytes : 0
        if !partial || !FileManager.default.fileExists(atPath: partURL.path) {
            baseOffset = 0
            try? FileManager.default.removeItem(at: partURL)
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
        }

        let total: Int64 = {
            if partial, let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = cr.lastIndex(of: "/"),
               let parsed = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces)),
               parsed > 0 {
                return parsed
            }
            return http.expectedContentLength > 0 ? baseOffset + http.expectedContentLength : 0
        }()

        do {
            let fh = try FileHandle(forWritingTo: partURL)
            if partial { try fh.seekToEnd() }
            lock.lock()
            self.fileHandle = fh
            self.receivedBytes = baseOffset
            self.lastReportedBytes = baseOffset
            self.expectedTotal = total
            self.isResumed = partial
            self.etag = http.value(forHTTPHeaderField: "ETag")
            self.contentType = respCT
            lock.unlock()
            if baseOffset > 0 {
                onProgress?(LunaMediaDownloadProgress(receivedBytes: baseOffset, totalBytes: total, isResumed: partial))
            }
            completionHandler(.allow)
        } catch {
            lock.lock(); pendingError = error; lock.unlock()
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        var progressToEmit: LunaMediaDownloadProgress?
        lock.lock()
        guard !finished, let fh = fileHandle else {
            lock.unlock()
            return
        }
        do {
            try fh.write(contentsOf: data)
            receivedBytes += Int64(data.count)
            if receivedBytes - lastReportedBytes >= 131_072 {
                lastReportedBytes = receivedBytes
                progressToEmit = LunaMediaDownloadProgress(
                    receivedBytes: receivedBytes,
                    totalBytes: expectedTotal,
                    isResumed: isResumed
                )
            }
            lock.unlock()
        } catch {
            pendingError = error
            lock.unlock()
            dataTask.cancel()
            return
        }
        if let progressToEmit {
            onProgress?(progressToEmit)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let presetErr = pendingError
        let finalReceived = receivedBytes
        let finalExpected = expectedTotal
        let resumed = isResumed
        let finalEtag = etag
        let finalCT = contentType
        lock.unlock()

        if let presetErr {
            completeOnce(result: .failure(presetErr))
            return
        }
        if let error {
            completeOnce(result: .failure(error))
            return
        }
        if finalReceived <= 0 {
            completeOnce(result: .failure(StreamError.truncated(received: 0, expected: finalExpected)))
            return
        }
        if finalExpected > 0 && finalReceived < finalExpected {
            completeOnce(result: .failure(StreamError.truncated(received: finalReceived, expected: finalExpected)))
            return
        }
        completeOnce(result: .success(Outcome(
            receivedBytes: finalReceived,
            expectedTotal: finalExpected,
            isResumed: resumed,
            etag: finalEtag,
            contentType: finalCT
        )))
    }
}

// MARK: - 5. 附件下载统一大白话错误提示（严格区分 401/403 鉴权失效、404 与网络中断）

public enum LunaAttachmentErrorFormatter {
    public static func isAuthFailure(_ error: Error) -> Bool {
        if case let APIClient.ClientError.httpStatus(code, _) = error {
            return code == 401 || code == 403
        }
        return false
    }

    public static func userFacingMessage(for error: Error, isVideo: Bool) -> String {
        if case let APIClient.ClientError.httpStatus(code, _) = error {
            switch code {
            case 401, 403:
                return "登录状态已失效，请重新配对或登录后再打开"
            case 404:
                return isVideo
                    ? "视频文件暂时无法获取，可能还在同步或已被清理，请稍后重试"
                    : "文件暂时无法获取，可能还在同步或已被清理，请稍后重试"
            case 502, 503, 504:
                return "服务暂时繁忙，请稍后重试"
            default:
                return isVideo
                    ? "视频暂时无法下载，请稍后重试"
                    : "文件暂时无法下载，请稍后重试"
            }
        }
        if case LunaRangeChunkStreamDelegate.StreamError.truncated = error {
            return isVideo
                ? "视频传输未完整，已保留进度，点重新下载继续"
                : "文件传输未完整，已保留进度，请点击重试"
        }
        return isVideo
            ? "视频下载中断，已保留进度，点重新下载继续"
            : "网络中断，请点击重试"
    }
}
