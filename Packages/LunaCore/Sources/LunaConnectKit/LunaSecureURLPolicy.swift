import Foundation

// MARK: - 统一安全 URL 边界、Bearer 鉴权构造器与零隐私诊断脱敏

public enum LunaSecureURLPolicy {
    /// 判断主机名是否为本机回环地址（127.0.0.1 / localhost / ::1）。
    public static func isLoopbackHost(_ host: String) -> Bool {
        let low = stripIPv6Brackets(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        return low == "127.0.0.1" || low == "localhost" || low == "::1" || low == "0:0:0:0:0:0:0:1"
    }

    /// 判断主机名是否为局域网私有 IPv4（RFC1918）或 mDNS `.local`。
    public static func isPrivateLANHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".local") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4,
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else {
            return false
        }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        return false
    }

    /// 判断主机名是否为 Tailscale 加密专网地址（CGNAT 专网段或 `.ts.net`）。
    public static func isTailscaleHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".ts.net") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4,
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else {
            return false
        }
        return a == 100 && (64...127).contains(b)
    }

    /// 校验候选端点 URL 是否满足对应层级的传输安全边界：
    /// - 拒绝本机回环地址与空主机；
    /// - `.relay` / `.ipv6Domain` / `.ipv6Literal` 强制 `https://`，严禁公网明文 `http://`；
    /// - `.lan` 允许 `https://`，仅 RFC1918 私有网段或 `.local` 显式允许 `http://`。
    public static func isAllowedEndpointURL(_ url: URL, tier: LunaDirectRouteTier) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        if isLoopbackHost(host) {
            return false
        }
        switch tier {
        case .lan:
            if scheme == "https" {
                return true
            }
            if scheme == "http" {
                return isPrivateLANHost(host) || isTailscaleHost(host)
            }
            return false
        case .ipv6Domain, .ipv6Literal, .relay:
            return scheme == "https"
        }
    }

    /// 校验目标 URL 是否允许附带 `Authorization: Bearer` 凭据。
    public static func isSecureBearerDestination(_ url: URL, tier: LunaDirectRouteTier? = nil) -> Bool {
        if let tier {
            return isAllowedEndpointURL(url, tier: tier)
        }
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty,
              !isLoopbackHost(host) else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" {
            return isPrivateLANHost(host) || isTailscaleHost(host)
        }
        return false
    }

    /// 计算 URL 的有效端口（缺省 http=80, https=443）。
    public static func effectivePort(for url: URL) -> Int? {
        if let port = url.port {
            return port
        }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    /// 判断两个 URL 是否严格同源（scheme + lowercase host + effective port 完全一致）。
    public static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let ls = lhs.scheme?.lowercased(),
              let rs = rhs.scheme?.lowercased(),
              ls == rs,
              let lh = lhs.host?.lowercased(),
              let rh = rhs.host?.lowercased(),
              stripIPv6Brackets(lh) == stripIPv6Brackets(rh) else {
            return false
        }
        return effectivePort(for: lhs) == effectivePort(for: rhs)
    }

    /// 判断重定向是否属于 HTTPS -> HTTP 协议降级。
    public static func isHTTPSDowngrade(from original: URL, to redirected: URL) -> Bool {
        original.scheme?.lowercased() == "https" && redirected.scheme?.lowercased() == "http"
    }

    private static func stripIPv6Brackets(_ host: String) -> String {
        if host.hasPrefix("[") && host.hasSuffix("]") {
            return String(host.dropFirst().dropLast())
        }
        return host
    }
}

/// 经安全审计的统一 Bearer 请求构造器（防止向非安全目标写入 Authorization 头）。
public enum LunaSecureRequestBuilder {
    public static func makeBearerRequest(
        url: URL,
        method: String,
        tier: LunaDirectRouteTier? = nil,
        bearerToken: String?,
        jsonBody: Data? = nil,
        accept: String? = nil,
        timeout: TimeInterval,
        idempotencyKey: String? = nil
    ) -> URLRequest? {
        let trimmedToken = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasToken = (trimmedToken?.isEmpty == false)
        if hasToken && !LunaSecureURLPolicy.isSecureBearerDestination(url, tier: tier) {
            return nil
        }
        if let tier, !LunaSecureURLPolicy.isAllowedEndpointURL(url, tier: tier) {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let accept, !accept.isEmpty {
            request.setValue(accept, forHTTPHeaderField: "Accept")
        }
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = jsonBody
        }
        if let token = trimmedToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let key = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        }
        return request
    }
}

/// 零隐私脱敏工具：用于本地日志与诊断快照，绝不输出完整家庭公网 IPv6、私密域名或凭据。
public enum LunaDiagnosticRedactor {
    public static func redactHostOrURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let url = URL(string: trimmed), let scheme = url.scheme, let host = url.host {
            let redactedHost = redactHost(host)
            let portPart = url.port.map { ":\($0)" } ?? ""
            return "\(scheme)://\(redactedHost)\(portPart)"
        }
        return redactHost(trimmed)
    }

    public static func redactHost(_ rawHost: String) -> String {
        let cleaned = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        let stripped = (cleaned.hasPrefix("[") && cleaned.hasSuffix("]"))
            ? String(cleaned.dropFirst().dropLast())
            : cleaned

        // IPv6 字面量：仅保留首段前缀与脱敏占位
        if stripped.contains(":") {
            let prefix = stripped.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? "v6"
            return "[\(prefix):xxxx::xxxx]"
        }

        // IPv4 地址：保留前两段掩码后两段
        let ipv4Parts = stripped.split(separator: ".")
        if ipv4Parts.count == 4, ipv4Parts.allSatisfy({ Int($0) != nil }) {
            return "\(ipv4Parts[0]).\(ipv4Parts[1]).x.x"
        }

        // 域名：按标签首尾脱敏，不暴露完整私密域名
        let labels = stripped.split(separator: ".")
        if labels.count >= 2 {
            let masked = labels.map { label -> String in
                let s = String(label)
                if s.count <= 2 { return "**" }
                return "\(s.prefix(2))***"
            }
            return masked.joined(separator: ".")
        }

        if stripped.count <= 2 { return "***" }
        return "\(stripped.prefix(2))***"
    }
}
