import Foundation
#if canImport(Darwin)
import Darwin
#endif

// MARK: - 双端实时联调通道纯核心模型、SSE 指令解析与 DNS/错误诊断（开源默认关闭，零聊天内容）

public struct LunaClientDiagnosticProbe: Codable, Hashable, Sendable {
    public var route: String
    public var target: String
    public var ok: Bool
    public var latencyMs: Int?
    public var dnsMs: Int?
    public var statusCode: Int?
    public var resolvedIp: String?
    public var errorCode: String?
    public var error: String?

    public init(
        route: String,
        target: String,
        ok: Bool,
        latencyMs: Int? = nil,
        dnsMs: Int? = nil,
        statusCode: Int? = nil,
        resolvedIp: String? = nil,
        errorCode: String? = nil,
        error: String? = nil
    ) {
        self.route = route
        self.target = target
        self.ok = ok
        self.latencyMs = latencyMs
        self.dnsMs = dnsMs
        self.statusCode = statusCode
        self.resolvedIp = resolvedIp
        self.errorCode = errorCode
        self.error = error
    }
}

public struct LunaClientDiagnosticsReport: Codable, Hashable, Sendable {
    public var deviceId: String
    public var platform: String
    public var appBuild: String
    public var networkType: String
    public var vpnActive: Bool
    public var activeRoute: String
    public var latencyMs: Int?
    public var ipv6Resolved: String?
    public var ipv6Error: String?
    public var commandId: String?
    public var timestamp: String
    public var probes: [LunaClientDiagnosticProbe]

    public init(
        deviceId: String,
        platform: String,
        appBuild: String,
        networkType: String,
        vpnActive: Bool,
        activeRoute: String,
        latencyMs: Int? = nil,
        ipv6Resolved: String? = nil,
        ipv6Error: String? = nil,
        commandId: String? = nil,
        timestamp: String = LunaClientDiagnosticsTimestamp.isoNow(),
        probes: [LunaClientDiagnosticProbe] = []
    ) {
        self.deviceId = deviceId
        self.platform = platform
        self.appBuild = appBuild
        self.networkType = networkType
        self.vpnActive = vpnActive
        self.activeRoute = activeRoute
        self.latencyMs = latencyMs
        self.ipv6Resolved = ipv6Resolved
        self.ipv6Error = ipv6Error
        self.commandId = commandId
        self.timestamp = timestamp
        self.probes = probes
    }
}

public struct LunaClientDiagnosticCommand: Codable, Hashable, Sendable {
    public var commandId: String
    public var action: String
    public var createdAt: String?

    public init(commandId: String, action: String, createdAt: String? = nil) {
        self.commandId = commandId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.action = action.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case commandId, id, action, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .commandId))
            ?? (try? c.decodeIfPresent(String.self, forKey: .id))
            ?? ""
        self.commandId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.action = (try? c.decodeIfPresent(String.self, forKey: .action))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(commandId, forKey: .commandId)
        try c.encode(action, forKey: .action)
        if let createdAt { try c.encode(createdAt, forKey: .createdAt) }
    }
}

public enum LunaClientDiagnosticsTimestamp {
    public static func isoNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}

/// 增量解析 SSE 文本行，提取 `event: command` 远程联调指令。
public struct LunaClientDiagnosticsSSEParser: Sendable {
    private var currentEvent: String = ""
    private var dataLines: [String] = []

    public init() {}

    public mutating func feedLine(_ rawLine: String) -> LunaClientDiagnosticCommand? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty {
            return flushEvent()
        }
        if line.hasPrefix(":") {
            return nil
        }
        if line.hasPrefix("event:") {
            // `URLSession.AsyncBytes.lines` 会跳过空行，收到新 event: 时先清空未消费的旧事件数据缓存。
            dataLines.removeAll(keepingCapacity: true)
            currentEvent = String(line.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            return nil
        }
        if line.hasPrefix("data:") {
            var payload = String(line.dropFirst(5))
            if payload.hasPrefix(" ") { payload.removeFirst() }
            guard currentEvent.lowercased() == "command" else {
                dataLines.removeAll(keepingCapacity: true)
                return nil
            }
            dataLines.append(payload)
            // 直接尝试解码单行或多行已完整到达的 command 载荷，兼容 AsyncBytes.lines 跳过空行的行为。
            if let cmd = decodeCurrentDataLines() {
                currentEvent = ""
                dataLines.removeAll(keepingCapacity: true)
                return cmd
            }
            return nil
        }
        return nil
    }

    public mutating func flushEvent() -> LunaClientDiagnosticCommand? {
        defer {
            currentEvent = ""
            dataLines.removeAll(keepingCapacity: true)
        }
        guard !dataLines.isEmpty else { return nil }
        guard currentEvent.lowercased() == "command" else { return nil }
        return decodeCurrentDataLines()
    }

    private func decodeCurrentDataLines() -> LunaClientDiagnosticCommand? {
        let joined = dataLines.joined(separator: "\n")
        guard let data = joined.data(using: .utf8),
              let cmd = try? JSONDecoder().decode(LunaClientDiagnosticCommand.self, from: data),
              !cmd.action.isEmpty else {
            return nil
        }
        return cmd
    }
}

public struct LunaDNSResolutionResult: Hashable, Sendable {
    public let resolvedIp: String?
    public let dnsMs: Int
    public let errorCode: String?
    public let error: String?

    public init(resolvedIp: String?, dnsMs: Int, errorCode: String? = nil, error: String? = nil) {
        self.resolvedIp = resolvedIp
        self.dnsMs = dnsMs
        self.errorCode = errorCode
        self.error = error
    }
}

public enum LunaClientDiagnosticsDNSResolver {
    public static func isIPLiteral(_ host: String) -> Bool {
        let clean = stripBrackets(host)
        var v4 = in_addr()
        if inet_pton(AF_INET, clean, &v4) == 1 { return true }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, clean, &v6) == 1 { return true }
        return false
    }

    public static func stripBrackets(_ host: String) -> String {
        var s = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("[") && s.hasSuffix("]") {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }

    /// 同步 DNS 解析（须在后台线程调用），返回解析 IP、DNS 耗时与精确错误码。
    public static func resolveBlocking(host rawHost: String, preferIPv6: Bool = false) -> LunaDNSResolutionResult {
        let clean = stripBrackets(rawHost)
        guard !clean.isEmpty else {
            return LunaDNSResolutionResult(resolvedIp: nil, dnsMs: 0, errorCode: "DNS_EMPTY_HOST", error: "empty host")
        }
        if isIPLiteral(clean) {
            return LunaDNSResolutionResult(resolvedIp: clean, dnsMs: 0)
        }

        let start = Date()
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = preferIPv6 ? AF_INET6 : AF_UNSPEC
        var resPtr: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(clean, nil, &hints, &resPtr)
        let elapsedMs = max(0, Int(Date().timeIntervalSince(start) * 1000))

        guard status == 0, let first = resPtr else {
            let errText = String(cString: gai_strerror(status))
            return LunaDNSResolutionResult(
                resolvedIp: nil,
                dnsMs: elapsedMs,
                errorCode: "EAI_\(status)",
                error: errText
            )
        }
        defer { freeaddrinfo(resPtr) }

        var firstV6: String?
        var firstAny: String?
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let ptr = cursor {
            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ptr.pointee.ai_addr, ptr.pointee.ai_addrlen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ipBytes = hostBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                let ip = String(decoding: ipBytes, as: UTF8.self)
                if firstAny == nil { firstAny = ip }
                if ptr.pointee.ai_family == AF_INET6, firstV6 == nil { firstV6 = ip }
            }
            cursor = ptr.pointee.ai_next
        }

        let chosen = preferIPv6 ? (firstV6 ?? firstAny) : (firstAny ?? firstV6)
        if let chosen {
            return LunaDNSResolutionResult(resolvedIp: chosen, dnsMs: elapsedMs)
        }
        return LunaDNSResolutionResult(resolvedIp: nil, dnsMs: elapsedMs, errorCode: "DNS_NO_RECORD", error: "no address resolved")
    }
}

public enum LunaClientDiagnosticsErrorClassifier {
    public static let passiveFullProbeThrottleSeconds: TimeInterval = 60.0

    public static func classify(error: Error) -> (code: String, message: String) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorSecureConnectionFailed,
                 NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorClientCertificateRejected,
                 NSURLErrorClientCertificateRequired:
                return ("TLS_ERROR(URLError_\(ns.code))", ns.localizedDescription)
            default:
                return ("URLError_\(ns.code)", ns.localizedDescription)
            }
        }
        return ("\(ns.domain)_\(ns.code)", ns.localizedDescription)
    }

    /// 决定被动上报是否应执行一次全量三路探测（开启联调 / IPv6 失败态 / 冷启回前台首探，带 60s 节流防高频打满）
    public static func shouldRunPassiveFullProbes(
        reason: String,
        isIPv6Failed: Bool,
        lastFullProbeAt: Date,
        now: Date = Date(),
        throttleSeconds: TimeInterval = passiveFullProbeThrottleSeconds
    ) -> Bool {
        guard now.timeIntervalSince(lastFullProbeAt) >= throttleSeconds else {
            return false
        }
        if isIPv6Failed { return true }
        switch reason.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "enabled", "cold-start", "foreground":
            return true
        default:
            return false
        }
    }

    /// 组装诊断上报的 `ipv6Error`：始终保留底层真实 `URLError_-xxxx` / `TLS_ERROR` / `HTTP_xxx`，不再被单一折叠原因吞掉
    public static func formatIPv6DiagnosticError(
        probe: LunaClientDiagnosticProbe?,
        fallbackReasonRaw: String?,
        rawErrorCode: String?,
        rawErrorDetail: String?
    ) -> String? {
        if let probe {
            if probe.ok { return nil }
            let code = probe.errorCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let msg = probe.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !code.isEmpty && !msg.isEmpty && !msg.contains(code) {
                return "\(code): \(msg)"
            }
            if !code.isEmpty { return code }
            if !msg.isEmpty { return msg }
            return "UNKNOWN_PROBE_FAILURE"
        }

        let cleanReason = fallbackReasonRaw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanCode = rawErrorCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanDetail = rawErrorDetail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !cleanCode.isEmpty {
            let reasonPrefix = cleanReason.isEmpty ? "" : "\(cleanReason) | "
            if !cleanDetail.isEmpty && !cleanDetail.contains(cleanCode) {
                return "\(reasonPrefix)\(cleanCode): \(cleanDetail)"
            }
            return "\(reasonPrefix)\(cleanCode)"
        }
        return cleanReason.isEmpty ? nil : cleanReason
    }

    public static func routeLabel(for kindRaw: String) -> String {
        switch kindRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "lan", "bonjour", "lan_direct":
            return "lan"
        case "ipv6_direct", "ipv6_literal", "ipv6":
            return "ipv6_direct"
        default:
            return "relay"
        }
    }
}
