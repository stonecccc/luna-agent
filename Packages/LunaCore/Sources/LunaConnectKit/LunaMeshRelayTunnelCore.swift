import Foundation
import Security

/// 公网中转隧道配置与探测回退策略（零个人数据，支持默认官方 CN2 GIA relay.llmrelay.ai、旧版 llmrelay.ai 兼容与私有化覆盖）
public enum LunaMeshRelayConfig: Sendable {
    public static let officialRelayBaseURL = "https://relay.llmrelay.ai"
    public static let officialFallbackRelayBaseURL = "https://llmrelay.ai"
    public static let tunnelPath = "/luna-mesh/tunnel"
    public static let nodeRoutePrefix = "/n/"
    /// 转发到本地回环服务时强制注入的代理来源头，确保 OpenMausBot 始终执行远程 Bearer 鉴权
    public static let forwardedClientIP = "203.0.113.10"

    /// 判断是否为官方公开中转域名（兼容新版 CN2 GIA `relay.llmrelay.ai` 与旧版二维码 `llmrelay.ai`）。
    public static func isOfficialMeshRelayURL(_ raw: String) -> Bool {
        let cleaned = normalizedRelayOrigin(raw)
        guard let host = URL(string: cleaned)?.host?.lowercased() else { return false }
        return host == "relay.llmrelay.ai" || host == "llmrelay.ai"
    }

    /// 返回按优先级排序的公网中转根地址候选列表：
    /// - 官方模式默认优先 `https://relay.llmrelay.ai`（CN2 GIA 0 丢包），并保留 `https://llmrelay.ai` 作为兜底；
    /// - 私有化部署模式严格走用户自定义地址（自动剥离 `/v1` 尾缀），绝不回落官方中转。
    public static func resolveRelayBaseURLCandidates(
        deploymentModeRaw: String,
        customRelayBaseURL: String
    ) -> [String] {
        let mode = deploymentModeRaw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        let cleaned = normalizedRelayOrigin(customRelayBaseURL)
        if mode == "private_deployment" || mode == "private" {
            return cleaned.isEmpty ? [] : [cleaned]
        }
        if cleaned.isEmpty || isOfficialMeshRelayURL(cleaned) {
            return [officialRelayBaseURL, officialFallbackRelayBaseURL]
        }
        return [cleaned]
    }

    /// 解析当前部署模式下的首选公网中转根地址（官方默认 `https://relay.llmrelay.ai`；私有化自动剥离 /v1 尾缀）。
    public static func resolveRelayBaseURL(
        deploymentModeRaw: String,
        customRelayBaseURL: String
    ) -> String? {
        resolveRelayBaseURLCandidates(
            deploymentModeRaw: deploymentModeRaw,
            customRelayBaseURL: customRelayBaseURL
        ).first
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
        "te", "trailer", "transfer-encoding", "upgrade", "host", "forwarded",
        "x-forwarded-for", "x-forwarded-host", "x-forwarded-proto", "x-real-ip",
        "cf-connecting-ip", "cf-ipcountry", "cf-ray", "cf-visitor",
    ]

    /// 响应头额外剥离字段：`URLSession.bytes(for:)` 会透明解压响应体，必须剥离 `content-encoding` 与 `content-length`
    /// 防止手机端收到明文 JSON 却带 `content-encoding: gzip` 触发 `-1016` 解码失败。
    private static let responseStripHeaders: Set<String> = [
        "content-encoding", "content-length",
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

    public static func sanitizeResponseHeaders(_ raw: [String: String]) -> [String: String] {
        var out = sanitizeHeaders(raw)
        for key in responseStripHeaders {
            out.removeValue(forKey: key)
        }
        return out
    }

    /// 构造转发给本机 OpenMausBot 的请求头：剥离逐跳/代理头、强制 `accept-encoding: identity` 并注入代理来源头，杜绝绕过回环鉴权。
    public static func buildUpstreamHeaders(incoming: [String: String], targetHost: String) -> [String: String] {
        var headers = sanitizeHeaders(incoming)
        if !targetHost.isEmpty {
            headers["host"] = targetHost
        }
        headers["accept-encoding"] = "identity"
        headers["x-forwarded-for"] = LunaMeshRelayConfig.forwardedClientIP
        headers["x-forwarded-proto"] = "https"
        headers["x-luna-relay-forwarded"] = "1"
        return headers
    }

    /// 严格校验拼接后的上游 URL 与 `targetBaseURL` 的 `scheme` / `host` / 有效端口完全一致，彻底阻断路径注入（如 `//evil.com`、`@evil.com`）引发的本机 SSRF。
    public static func validatedUpstreamURL(targetBaseURL: String, path: String) -> URL? {
        guard let base = URL(string: targetBaseURL),
              let baseScheme = base.scheme?.lowercased(),
              let baseHost = base.host?.lowercased(),
              !baseHost.isEmpty else {
            return nil
        }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        guard !cleanPath.hasPrefix("//"),
              let full = URL(string: targetBaseURL + cleanPath),
              let fullScheme = full.scheme?.lowercased(),
              let fullHost = full.host?.lowercased(),
              fullScheme == baseScheme,
              fullHost == baseHost,
              effectivePort(for: full) == effectivePort(for: base) else {
            return nil
        }
        return full
    }

    private static func effectivePort(for url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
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
        encodeJSON(["type": "res_head", "rid": rid, "status": status, "headers": sanitizeResponseHeaders(headers)])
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

