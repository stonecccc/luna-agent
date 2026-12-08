import Foundation
import Network
#if canImport(CFNetwork)
import CFNetwork
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - 1. 统一网络路径分类与默认策略常量（三端共享唯一真源）

public enum LunaNetworkPathClassifier {
    /// 中国大陆 IPv6 默认熔断参数：连续 3 次失败后阶梯退避 30s -> 120s -> 300s，切网宽限 3 秒。
    public static let standardIPv6FailureThreshold: Int = 3
    public static let standardIPv6CooldownSteps: [TimeInterval] = [30, 120, 300]
    public static let standardIPv6GracePeriodSeconds: TimeInterval = 3.0
    /// Wi-Fi 切蜂窝后 1.8 秒自动补探 IPv6（覆盖运营商 IPv6 晚 1–2 秒就绪场景）。
    public static let cellularIPv6FollowUpDelayMs: Int = 1800
    /// 普通网络路径抖动的默认尾部防抖时长（毫秒）。
    public static let defaultPathUpdateDebounceMs: Int = 900
    /// 降级到云端中转后触发能力刷新钩子的最小节流间隔。
    public static let degradedCapabilityRefreshThrottleSeconds: TimeInterval = 60.0
    /// 当前路由落在云端中转时，活跃期间后台轻量探测 IPv6/直连恢复的默认间隔（秒）。
    public static let relayDirectRecoveryProbeIntervalSeconds: TimeInterval = 60.0

    public static func makeStandardIPv6CircuitBreaker() -> LunaIPv6CircuitBreaker {
        LunaIPv6CircuitBreaker(
            failureThreshold: standardIPv6FailureThreshold,
            cooldownSteps: standardIPv6CooldownSteps,
            gracePeriodSeconds: standardIPv6GracePeriodSeconds
        )
    }

    /// 统一判定触发路由重评的原因是否应立即复位 IPv6 熔断器（含切网、开关 VPN、回前台、中转态周期恢复与手动重连）。
    public static func shouldResetIPv6CircuitBreaker(forReason reason: String) -> Bool {
        switch reason {
        case "manualReconnect",
             "手动重连同步",
             "force-direct-retest",
             "banner-retry",
             "foreground",
             "回前台同步",
             "app-became-active",
             "network-path-change",
             "vpn-state-change",
             "cellular-ipv6-followup",
             "idle-direct-upgrade",
             "relay-ipv6-recovery",
             "ipv6-capabilities-refreshed",
             "post-stream-upgrade":
            return true
        default:
            return false
        }
    }

    public struct ClassifiedNetworkPath: Equatable, Sendable {
        public let isSatisfied: Bool
        public let isOnWiredEthernet: Bool
        public let isOnWiFi: Bool
        public let isOnCellularOnly: Bool
        public let supportsIPv6: Bool
        public let vpnSignature: String
        public let proxySignature: String
        public let isVPNOrProxyActive: Bool
        public let fingerprint: String

        public init(
            isSatisfied: Bool,
            isOnWiredEthernet: Bool,
            isOnWiFi: Bool,
            isOnCellularOnly: Bool,
            supportsIPv6: Bool,
            vpnSignature: String,
            proxySignature: String,
            isVPNOrProxyActive: Bool,
            fingerprint: String
        ) {
            self.isSatisfied = isSatisfied
            self.isOnWiredEthernet = isOnWiredEthernet
            self.isOnWiFi = isOnWiFi
            self.isOnCellularOnly = isOnCellularOnly
            self.supportsIPv6 = supportsIPv6
            self.vpnSignature = vpnSignature
            self.proxySignature = proxySignature
            self.isVPNOrProxyActive = isVPNOrProxyActive
            self.fingerprint = fingerprint
        }
    }

    /// 统一解析物理网络形态：仅在系统默认路由未报告任何物理接口（例如全局 VPN 接管默认路由导致
    /// `usesInterfaceType(.wiredEthernet/.wifi/.cellular)` 均为 false）时，才回看 `availableInterfaces`；
    /// 避免 Wi-Fi Assist（默认路由已切蜂窝、但 `availableInterfaces` 仍含 `.wifi`）误判为仍在 Wi-Fi。
    public static func classifyNetworkFlags(
        usesWired: Bool,
        usesWiFi: Bool,
        usesCellular: Bool,
        availableHasWired: Bool,
        availableHasWiFi: Bool,
        availableHasCellular: Bool
    ) -> (isOnWiredEthernet: Bool, isOnWiFi: Bool, isOnCellularOnly: Bool) {
        let usesAnyPhysical = usesWired || usesWiFi || usesCellular
        let effectiveWired = usesAnyPhysical ? usesWired : availableHasWired
        let effectiveWiFi = (usesAnyPhysical ? usesWiFi : availableHasWiFi) || effectiveWired
        let effectiveCellular = usesAnyPhysical ? usesCellular : availableHasCellular
        let cellularOnly = effectiveCellular && !effectiveWiFi
        return (effectiveWired, effectiveWiFi, cellularOnly)
    }

    /// 统一解析 `NWPath`：当全局 VPN (`utun` / `.other`) 接管默认路由时，
    /// `path.usesInterfaceType(.wifi/.cellular)` 可能均为 false，此时回看 `availableInterfaces` 准确识别底层网络形态。
    public static func classifyPath(
        from path: NWPath,
        proxySignature: String = systemProxySignature()
    ) -> ClassifiedNetworkPath {
        let satisfied = (path.status == .satisfied)
        let flags = classifyNetworkFlags(
            usesWired: path.usesInterfaceType(.wiredEthernet),
            usesWiFi: path.usesInterfaceType(.wifi),
            usesCellular: path.usesInterfaceType(.cellular),
            availableHasWired: path.availableInterfaces.contains { $0.type == .wiredEthernet },
            availableHasWiFi: path.availableInterfaces.contains { $0.type == .wifi },
            availableHasCellular: path.availableInterfaces.contains { $0.type == .cellular }
        )
        let vpnSig = vpnInterfaceSignature(from: path)
        let vpnOrProxy = isVPNOrProxyActive(vpnSignature: vpnSig, proxySignature: proxySignature)
        let fp = pathTransitionFingerprint(from: path, proxySignature: proxySignature)
        return ClassifiedNetworkPath(
            isSatisfied: satisfied,
            isOnWiredEthernet: flags.isOnWiredEthernet,
            isOnWiFi: flags.isOnWiFi,
            isOnCellularOnly: flags.isOnCellularOnly,
            supportsIPv6: path.supportsIPv6,
            vpnSignature: vpnSig,
            proxySignature: proxySignature,
            isVPNOrProxyActive: vpnOrProxy,
            fingerprint: fp
        )
    }

    /// 仅当默认路由实际走隧道接口（`usesInterfaceType(.other) == true`）时才视为 VPN 隧道激活；
    /// 非全局内网隧道（如 Tailscale 未开 Exit Node 时仅在 `availableInterfaces` 出现 `utun*`，但 `usesInterfaceType(.other) == false`）
    /// 不应触发全局 VPN 降级，仅保留在 `pathTransitionFingerprint` 用于感知接口变化。
    public static func vpnInterfaceSignature(
        usesOtherInterface: Bool,
        availableInterfaceNamesAndTypes: [(name: String, isOther: Bool)]
    ) -> String {
        guard usesOtherInterface else { return "" }
        let matched = availableInterfaceNamesAndTypes
            .filter { iface in
                iface.isOther
                    || iface.name.hasPrefix("utun")
                    || iface.name.hasPrefix("ipsec")
                    || iface.name.hasPrefix("ppp")
            }
            .map(\.name)
            .sorted()
        return matched.isEmpty ? "other" : matched.joined(separator: ",")
    }

    public static func vpnInterfaceSignature(from path: NWPath) -> String {
        vpnInterfaceSignature(
            usesOtherInterface: path.usesInterfaceType(.other),
            availableInterfaceNamesAndTypes: path.availableInterfaces.map { ($0.name, $0.type == .other) }
        )
    }

    private static func isProxyFlagEnabled(_ value: Any?) -> Bool {
        if let num = value as? NSNumber {
            return num.intValue == 1
        }
        if let intVal = value as? Int {
            return intVal == 1
        }
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let str = value as? String {
            return str.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        }
        return false
    }

    /// 从 `CFNetworkCopySystemProxySettings` 字典提取系统代理特征（供生产与单元测试共用）。
    /// 对 `__SCOPED__` 中的隧道接口子字典，仅在其内部 HTTP/HTTPS/SOCKS/PAC 代理开关明确为 1 时才计入 `scoped=`，
    /// 避免无代理的常驻内网 `utun`（如 Tailscale）被误判为代理启用。
    public static func systemProxySignature(from rawDict: [String: Any]) -> String {
        var parts: [String] = []
        let scalarKeys = [
            "HTTPEnable", "HTTPProxy", "HTTPPort",
            "HTTPSEnable", "HTTPSProxy", "HTTPSPort",
            "SOCKSEnable", "SOCKSProxy", "SOCKSPort",
            "ProxyAutoConfigEnable", "ProxyAutoConfigURLString"
        ]
        for key in scalarKeys {
            if let val = rawDict[key] {
                parts.append("\(key)=\(val)")
            }
        }
        let scopedEnableKeys = ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable"]
        if let scoped = rawDict["__SCOPED__"] as? [String: Any] {
            let activeScopedKeys = scoped.keys
                .filter { key in
                    guard key.hasPrefix("utun")
                        || key.hasPrefix("ipsec")
                        || key.hasPrefix("ppp")
                        || key.hasPrefix("tap")
                        || key.hasPrefix("tun") else {
                        return false
                    }
                    guard let subDict = scoped[key] as? [String: Any] else { return false }
                    return scopedEnableKeys.contains { isProxyFlagEnabled(subDict[$0]) }
                }
                .sorted()
            if !activeScopedKeys.isEmpty {
                parts.append("scoped=\(activeScopedKeys.joined(separator: ","))")
            }
        }
        return parts.joined(separator: ";")
    }

    /// 提取当前系统代理/VPN Scoped 代理特征（覆盖仅修改 HTTP/SOCKS/PAC 代理而不增删 utun 网卡的代理客户端）。
    public static func systemProxySignature() -> String {
        #if canImport(CFNetwork)
        guard let rawDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return ""
        }
        return systemProxySignature(from: rawDict)
        #else
        return ""
        #endif
    }

    /// 判断系统代理特征是否启用了 HTTP/HTTPS/SOCKS/PAC 代理或 scoped VPN 接口。
    public static func isSystemProxyEnabled(proxySignature: String) -> Bool {
        let trimmed = proxySignature.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let markers = [
            "HTTPEnable=1",
            "HTTPSEnable=1",
            "SOCKSEnable=1",
            "ProxyAutoConfigEnable=1",
            "scoped="
        ]
        return markers.contains { trimmed.contains($0) }
    }

    /// 综合判断当前是否开启了 VPN 网卡或系统代理（避免纯 HTTP/SOCKS 代理漏判）。
    public static func isVPNOrProxyActive(
        vpnSignature: String,
        proxySignature: String = systemProxySignature()
    ) -> Bool {
        !vpnSignature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || isSystemProxyEnabled(proxySignature: proxySignature)
    }

    /// 综合网络路径指纹（含状态、可用接口、IPv6 支持、默认网关、VPN 网卡与系统代理），用于精准感知关 VPN / 切网变化。
    public static func pathTransitionFingerprint(
        from path: NWPath,
        proxySignature: String = systemProxySignature()
    ) -> String {
        let statusTag: String
        switch path.status {
        case .satisfied: statusTag = "satisfied"
        case .unsatisfied: statusTag = "unsatisfied"
        case .requiresConnection: statusTag = "requiresConnection"
        @unknown default: statusTag = "unknown"
        }
        let ifaces = path.availableInterfaces
            .map { "\($0.name):\(interfaceTypeLabel($0.type))" }
            .sorted()
            .joined(separator: ",")
        let gateways = path.gateways
            .map { "\($0)" }
            .sorted()
            .joined(separator: ",")
        let vpnSig = vpnInterfaceSignature(from: path)
        return "\(statusTag)|if=\(ifaces)|v6=\(path.supportsIPv6 ? 1 : 0)|gw=\(gateways)|vpn=\(vpnSig)|proxy=\(proxySignature)"
    }

    private static func interfaceTypeLabel(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: return "wifi"
        case .cellular: return "cell"
        case .wiredEthernet: return "wired"
        case .loopback: return "lo"
        case .other: return "other"
        @unknown default: return "unk"
        }
    }

    public static func networkSignature(
        isSatisfied: Bool,
        isOnWiFi: Bool,
        isOnCellularOnly: Bool,
        supportsIPv6: Bool,
        vpnSignature: String,
        proxySignature: String = ""
    ) -> String {
        let link: String
        if !isSatisfied {
            link = "offline"
        } else if isOnWiFi {
            link = "wifi"
        } else if isOnCellularOnly {
            link = "cellular"
        } else {
            link = "other"
        }
        let trimmedProxy = proxySignature.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedProxy.isEmpty {
            return "\(link)|v6=\(supportsIPv6 ? 1 : 0)|vpn=\(vpnSignature)"
        }
        return "\(link)|v6=\(supportsIPv6 ? 1 : 0)|vpn=\(vpnSignature)|proxy=\(trimmedProxy)"
    }
}

// MARK: - 2. 零隐私端点模型与编译期 Info.plist 配置读取器

/// 三级竞速直连的端点等级（局域网直连 -> IPv6 直连 -> 云端中转兜底）。
public enum LunaDirectRouteTier: String, Codable, CaseIterable, Sendable, Equatable {
    case lan = "lan_direct"
    case ipv6Domain = "ipv6_domain"
    case ipv6Literal = "ipv6_literal"
    case relay = "relay"

    public var priority: Int {
        switch self {
        case .lan: return 10
        case .ipv6Domain: return 20
        case .ipv6Literal: return 25
        case .relay: return 40
        }
    }

    public var displayName: String {
        switch self {
        case .lan: return "局域网直连"
        case .ipv6Domain, .ipv6Literal: return "IPv6 直连"
        case .relay: return "云端中转"
        }
    }

    public var pairEndpointKind: LunaPairEndpointKind {
        switch self {
        case .lan: return .lan
        case .ipv6Domain, .ipv6Literal: return .ipv6Direct
        case .relay: return .tunnel
        }
    }
}

/// 单个候选直连端点定义（仅自签直连端点保留 SPKI 指纹，正规域名强制 nil）。
public struct LunaDirectRouteEndpoint: Equatable, Hashable, Sendable {
    public let tier: LunaDirectRouteTier
    public let baseURL: URL
    public let certFingerprint: String?

    public init(tier: LunaDirectRouteTier, baseURL: URL, certFingerprint: String? = nil) {
        self.tier = tier
        self.baseURL = baseURL
        if tier == .lan || tier == .ipv6Literal {
            self.certFingerprint = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(certFingerprint)
        } else {
            self.certFingerprint = nil
        }
    }

    public func toPairEndpointSpec() -> LunaPairEndpointSpec {
        LunaPairEndpointSpec(
            kind: tier.pairEndpointKind,
            url: baseURL.absoluteString,
            priority: tier.priority,
            certFingerprint: certFingerprint
        )
    }
}

/// 从 App Bundle（编译期注入）读取的默认三级直连配置。
/// 共享包源码零硬编码任何个人域名、IP 或密钥；未注入、仍为 `$(...)` 占位符或不满足安全边界（如公网明文 `http://`）的条目一律拒收。
public struct LunaDirectEndpointDefaults: Equatable, Sendable {
    public let endpoints: [LunaDirectRouteEndpoint]
    public let expectedServerId: String?
    public let defaultPassphrase: String?

    public init(
        endpoints: [LunaDirectRouteEndpoint] = [],
        expectedServerId: String? = nil,
        defaultPassphrase: String? = nil
    ) {
        self.endpoints = endpoints
            .filter { LunaSecureURLPolicy.isAllowedEndpointURL($0.baseURL, tier: $0.tier) }
            .sorted { $0.tier.priority < $1.tier.priority }
        let trimmedServerId = expectedServerId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expectedServerId = (trimmedServerId?.isEmpty == false) ? trimmedServerId : nil
        let trimmedPass = defaultPassphrase?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultPassphrase = (trimmedPass?.isEmpty == false) ? trimmedPass : nil
    }

    public var isConfigured: Bool {
        !endpoints.isEmpty
    }

    public var hasDefaultPassphrase: Bool {
        defaultPassphrase != nil
    }

    public static var current: LunaDirectEndpointDefaults {
        from(infoDictionary: Bundle.main.infoDictionary)
    }

    public static func from(
        infoDictionary: [String: Any]?,
        prefix: String = "FamilyDirect"
    ) -> LunaDirectEndpointDefaults {
        guard let info = infoDictionary else {
            return LunaDirectEndpointDefaults()
        }
        let fingerprint = normalizedPlistString(info["\(prefix)CertFingerprint"])
        let serverId = normalizedPlistString(info["\(prefix)ServerID"])
        let passphrase = normalizedPlistString(info["\(prefix)Passphrase"])

        var list: [LunaDirectRouteEndpoint] = []
        if let lan = normalizedURL(info["\(prefix)LANURL"], tier: .lan) {
            list.append(LunaDirectRouteEndpoint(tier: .lan, baseURL: lan, certFingerprint: fingerprint))
        }
        if let ipv6Domain = normalizedURL(info["\(prefix)IPv6URL"], tier: .ipv6Domain) {
            list.append(LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: ipv6Domain, certFingerprint: nil))
        }
        if let ipv6Literal = normalizedURL(info["\(prefix)IPv6LiteralURL"], tier: .ipv6Literal) {
            list.append(LunaDirectRouteEndpoint(tier: .ipv6Literal, baseURL: ipv6Literal, certFingerprint: fingerprint))
        }
        if let relay = normalizedURL(info["\(prefix)RelayURL"], tier: .relay) {
            list.append(LunaDirectRouteEndpoint(tier: .relay, baseURL: relay, certFingerprint: nil))
        }
        return LunaDirectEndpointDefaults(
            endpoints: list,
            expectedServerId: serverId,
            defaultPassphrase: passphrase
        )
    }

    private static func normalizedPlistString(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("$(") {
            return nil
        }
        return trimmed
    }

    private static func normalizedURL(_ value: Any?, tier: LunaDirectRouteTier) -> URL? {
        guard var raw = normalizedPlistString(value) else { return nil }
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        guard let url = URL(string: raw),
              LunaSecureURLPolicy.isAllowedEndpointURL(url, tier: tier) else {
            return nil
        }
        return url
    }
}

// MARK: - 3. 统一网关请求策略、探测结果、诊断快照与结构化错误

/// 网关请求性能画像：
/// - `standardRPC`：短交互请求（`waitsForConnectivity = false`，15s 请求 / 45s 资源上限）
/// - `longAI`：长耗时 AI 生成 / 深度推演（`waitsForConnectivity = false`，120s 请求 / 300s 资源上限，不触发 45s 截杀）
public enum LunaGatewayRequestProfile: String, Sendable, Equatable {
    case standardRPC
    case longAI
}

/// 跨线路 Failover 重试语义（防非幂等写请求重放）：
/// - `automatic`：`GET`/`HEAD`/`OPTIONS` 走 `.safeIdempotentRead`；`POST`/`PUT`/`PATCH`/`DELETE` 走 `.safePreConnectOnly`
/// - `safePreConnectOnly`：仅前置连接失败（DNS / 建连拒绝 / TLS / 网关 502 / 503）切下一路；`timedOut` / `networkConnectionLost` / `500` / `504` / `429` 绝不跨路重放
/// - `safeIdempotentRead`：允许超时 / 502 / 503 / 504（及启用 `retryOn429Or500` 时的 429 / 500）跨路重试
/// - `idempotent(key:)`：自动注入 `Idempotency-Key` 请求头并允许跨路重试
/// - `never`：绝不跨路重试
public enum LunaRequestRetryPolicy: Equatable, Sendable {
    case automatic
    case safePreConnectOnly
    case safeIdempotentRead
    case idempotent(key: String)
    case never

    func resolvedMode(forMethod method: String) -> LunaRequestRetryPolicy {
        guard self == .automatic else { return self }
        switch method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "GET", "HEAD", "OPTIONS":
            return .safeIdempotentRead
        default:
            return .safePreConnectOnly
        }
    }

    var idempotencyKey: String? {
        if case .idempotent(let key) = self {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }
}

public enum LunaGatewayProbeOutcome: Equatable, Sendable {
    case reachable
    case unreachable
    case offline
}

public enum LunaGatewayError: Error, Equatable, Sendable {
    case offline
    case notConfigured
    case unauthorized
    case serviceBusy(statusCode: Int?)
    case timedOut
    case tlsFailed
    case networkUnreachable

    public var rootCausePriority: Int {
        switch self {
        case .offline: return 100
        case .unauthorized: return 95
        case .notConfigured: return 90
        case .serviceBusy: return 70
        case .tlsFailed: return 60
        case .timedOut: return 50
        case .networkUnreachable: return 20
        }
    }

    public static func mapTransportError(_ error: Error) throws -> LunaGatewayError {
        if error is CancellationError {
            throw CancellationError()
        }
        if let gwErr = error as? LunaGatewayError {
            return gwErr
        }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .cancelled:
                throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            case .timedOut:
                return .timedOut
            case .secureConnectionFailed,
                 .serverCertificateHasBadDate,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid,
                 .clientCertificateRejected,
                 .clientCertificateRequired:
                return .tlsFailed
            default:
                return .networkUnreachable
            }
        }
        return .networkUnreachable
    }

    /// 判断底层传输错误是否确认为「请求尚未被后端处理的前置错误」（用于非幂等写安全切路）。
    public static func isPreConnectTransportError(_ error: Error) -> Bool {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .cannotFindHost,
                 .cannotConnectToHost,
                 .dnsLookupFailed,
                 .secureConnectionFailed,
                 .serverCertificateHasBadDate,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid,
                 .clientCertificateRejected,
                 .clientCertificateRequired:
                return true
            default:
                return false
            }
        }
        if let gwErr = error as? LunaGatewayError {
            return gwErr == .tlsFailed
        }
        return false
    }
}

public struct LunaGatewayCircuitSnapshot: Codable, Equatable, Sendable {
    public let consecutiveFailures: Int
    public let tripCount: Int
    public let isOpen: Bool
    public let isInGracePeriod: Bool
    public let networkSignature: String
}

/// 单路探测零隐私脱敏状态快照。
public struct LunaGatewayProbeStatusSnapshot: Codable, Equatable, Sendable {
    public let tier: LunaDirectRouteTier
    public let redactedTarget: String
    public let reachable: Bool
    public let latencyMs: Int?
    public let errorCode: String?
    public let timestamp: Date
}

/// 切路环形日志事件（全脱敏，最多保留最近 20 条）。
public struct LunaGatewayRouteEvent: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let action: String
    public let tier: LunaDirectRouteTier?
    public let detail: String
}

/// `LunaGatewayClient` 统一零隐私脱敏诊断快照。
public struct LunaGatewayDiagnosticsSnapshot: Codable, Equatable, Sendable {
    public let nodeId: String?
    public let activeTier: LunaDirectRouteTier?
    public let activeRedactedTarget: String?
    public let activeLatencyMs: Int?
    public let isNetworkSatisfied: Bool
    public let isOnWiFi: Bool
    public let isOnCellularOnly: Bool
    public let pathSupportsIPv6: Bool
    public let isVPNOrProxyActive: Bool
    public let ipv6CircuitRemainingSeconds: TimeInterval
    public let ipv6Circuit: LunaGatewayCircuitSnapshot
    public let activeStreamCount: Int
    public let lastProbes: [LunaGatewayProbeStatusSnapshot]
    public let recentEvents: [LunaGatewayRouteEvent]
}

// MARK: - 4. 三端统一网关连接引擎（Single-Flight + 软排空 + 防抖 + 自动前后台 + 5G快切 + 非幂等保护 + 脱敏诊断）

public actor LunaGatewayClient {
    public private(set) var defaults: LunaDirectEndpointDefaults
    public let nodeId: String?
    private let transportPoolId: String
    private let ownsExclusiveTransportPool: Bool
    public let pingPath: String
    private let customSession: URLSession?
    private let customPingSession: URLSession?
    private let usesSharedTransport: Bool
    private let pathMonitor: NWPathMonitor?
    private let monitorQueue: DispatchQueue?
    private let onDegradedToRelay: (@Sendable () async -> Void)?
    private let onRouteSelected: (@Sendable (LunaDirectRouteTier) -> Void)?
    private let onRouteFailover: (@Sendable (LunaDirectRouteTier, String) -> Void)?
    private let cellularFollowUpDelayMs: Int
    private let pathUpdateDebounceMs: Int
    private let directRecoveryProbeIntervalSeconds: TimeInterval

    private var activeEndpoint: LunaDirectRouteEndpoint?
    private var lastVerifiedAt: Date?
    private var lastActiveLatencyMs: Int?
    private var cacheTTL: TimeInterval = 180

    private var hasReceivedInitialPath: Bool = false
    private var isAppActive: Bool = true
    private var isNetworkSatisfied: Bool = true
    private var isOnWiFi: Bool = true
    private var isOnCellularOnly: Bool = false
    private var pathSupportsIPv6: Bool = true
    private var pathVPNInterfaceSignature: String = ""
    private var pathProxySignature: String = ""
    private var pathTransitionFingerprint: String = ""

    private var ipv6CircuitBreaker: LunaIPv6CircuitBreaker = LunaNetworkPathClassifier.makeStandardIPv6CircuitBreaker()
    private var routeStateGeneration: UInt64 = 0
    private var inFlightResolveTask: Task<LunaDirectRouteEndpoint?, Error>?
    private var inFlightResolveGeneration: UInt64 = 0

    private var activeStreamCount: Int = 0
    private var lastSessionResetMode: LunaSessionResetMode?
    private var pendingPathDebounceTask: Task<Void, Never>?
    private var cellularIPv6FollowUpTask: Task<Void, Never>?
    private var relayDirectRecoveryTask: Task<Void, Never>?
    private var relayDirectRecoveryToken: UInt64 = 0
    private var backgroundReprobeTask: Task<Void, Never>?
    private var lastDegradedRefreshAt: Date = .distantPast

    private var lastProbeByTier: [LunaDirectRouteTier: LunaGatewayProbeStatusSnapshot] = [:]
    private var recentEvents: [LunaGatewayRouteEvent] = []
    private static let maxRecentEvents: Int = 20

    nonisolated(unsafe) private var lifecycleObserverTokens: [NSObjectProtocol] = []

    /// 极简 Profile 初始化器（供星垣、布丁学习伴侣及未来新 App ≤10 行接入）。
    public init(
        profile: HomeServerProfile,
        session: URLSession? = nil,
        pingSession: URLSession? = nil,
        startNetworkMonitor: Bool = true,
        observeAppLifecycle: Bool = true,
        pathUpdateDebounceMs: Int = LunaNetworkPathClassifier.defaultPathUpdateDebounceMs,
        cellularFollowUpDelayMs: Int = LunaNetworkPathClassifier.cellularIPv6FollowUpDelayMs,
        directRecoveryProbeIntervalSeconds: TimeInterval = LunaNetworkPathClassifier.relayDirectRecoveryProbeIntervalSeconds,
        onDegradedToRelay: (@Sendable () async -> Void)? = nil,
        onRouteSelected: (@Sendable (LunaDirectRouteTier) -> Void)? = nil,
        onRouteFailover: (@Sendable (LunaDirectRouteTier, String) -> Void)? = nil
    ) {
        self.init(
            defaults: profile.toEndpointDefaults(),
            nodeId: profile.id,
            pingPath: profile.pingPath,
            session: session,
            pingSession: pingSession,
            startNetworkMonitor: startNetworkMonitor,
            observeAppLifecycle: observeAppLifecycle,
            pathUpdateDebounceMs: pathUpdateDebounceMs,
            cellularFollowUpDelayMs: cellularFollowUpDelayMs,
            directRecoveryProbeIntervalSeconds: directRecoveryProbeIntervalSeconds,
            onDegradedToRelay: onDegradedToRelay,
            onRouteSelected: onRouteSelected,
            onRouteFailover: onRouteFailover
        )
    }

    public init(
        defaults: LunaDirectEndpointDefaults = .current,
        nodeId: String? = nil,
        pingPath: String = "/api/luna/ping",
        session: URLSession? = nil,
        pingSession: URLSession? = nil,
        startNetworkMonitor: Bool = false,
        observeAppLifecycle: Bool = true,
        monitorQueueLabel: String = "com.lunaconnectkit.gateway.nwpath",
        pathUpdateDebounceMs: Int = LunaNetworkPathClassifier.defaultPathUpdateDebounceMs,
        cellularFollowUpDelayMs: Int = LunaNetworkPathClassifier.cellularIPv6FollowUpDelayMs,
        directRecoveryProbeIntervalSeconds: TimeInterval = LunaNetworkPathClassifier.relayDirectRecoveryProbeIntervalSeconds,
        onDegradedToRelay: (@Sendable () async -> Void)? = nil,
        onRouteSelected: (@Sendable (LunaDirectRouteTier) -> Void)? = nil,
        onRouteFailover: (@Sendable (LunaDirectRouteTier, String) -> Void)? = nil
    ) {
        self.defaults = defaults
        let trimmedNodeId = nodeId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed = trimmedNodeId, !trimmed.isEmpty {
            self.nodeId = trimmed
            self.transportPoolId = trimmed
            self.ownsExclusiveTransportPool = false
        } else {
            let exclusiveId = "exclusive-\(UUID().uuidString)"
            self.nodeId = exclusiveId
            self.transportPoolId = exclusiveId
            self.ownsExclusiveTransportPool = true
        }
        self.pingPath = pingPath
        self.customSession = session
        self.customPingSession = pingSession ?? session
        self.usesSharedTransport = (session == nil)
        self.pathUpdateDebounceMs = max(0, pathUpdateDebounceMs)
        self.cellularFollowUpDelayMs = max(0, cellularFollowUpDelayMs)
        self.directRecoveryProbeIntervalSeconds = max(0, directRecoveryProbeIntervalSeconds)
        self.onDegradedToRelay = onDegradedToRelay
        self.onRouteSelected = onRouteSelected
        self.onRouteFailover = onRouteFailover

        if usesSharedTransport {
            let pool = LunaNetworkTransport.shared.nodePool(for: self.transportPoolId)
            pool.pinStore.replacePins(from: defaults.endpoints.map { $0.toPairEndpointSpec() })
        }

        if startNetworkMonitor && defaults.isConfigured {
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: monitorQueueLabel, qos: .utility)
            self.pathMonitor = monitor
            self.monitorQueue = queue
            monitor.pathUpdateHandler = { [weak self] path in
                let classified = LunaNetworkPathClassifier.classifyPath(from: path)
                Task {
                    await self?.receiveNetworkPathEvent(
                        isSatisfied: classified.isSatisfied,
                        isOnWiFi: classified.isOnWiFi,
                        isOnCellularOnly: classified.isOnCellularOnly,
                        supportsIPv6: classified.supportsIPv6,
                        vpnSignature: classified.vpnSignature,
                        proxySignature: classified.proxySignature,
                        pathFingerprint: classified.fingerprint,
                        triggerReprobe: true,
                        now: Date()
                    )
                }
            }
            monitor.start(queue: queue)
        } else {
            self.pathMonitor = nil
            self.monitorQueue = nil
        }

        if observeAppLifecycle {
            var tokens: [NSObjectProtocol] = []
            #if canImport(UIKit)
            let becameActive = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.notifyAppDidBecomeActive(triggerProbe: true) }
            }
            let enteredBg = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.notifyAppDidEnterBackground() }
            }
            tokens.append(becameActive)
            tokens.append(enteredBg)
            #elseif canImport(AppKit)
            let becameActive = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.notifyAppDidBecomeActive(triggerProbe: true) }
            }
            let willSleep = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.notifyAppDidEnterBackground() }
            }
            tokens.append(becameActive)
            tokens.append(willSleep)
            #endif
            self.lifecycleObserverTokens = tokens
        }
    }

    deinit {
        pathMonitor?.cancel()
        pendingPathDebounceTask?.cancel()
        cellularIPv6FollowUpTask?.cancel()
        relayDirectRecoveryTask?.cancel()
        backgroundReprobeTask?.cancel()
        inFlightResolveTask?.cancel()
        for token in lifecycleObserverTokens {
            NotificationCenter.default.removeObserver(token)
            #if canImport(AppKit)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            #endif
        }
        if ownsExclusiveTransportPool && usesSharedTransport {
            LunaNetworkTransport.shared.removeNodePool(nodeId: transportPoolId)
        }
    }

    private func activeSession(for profile: LunaGatewayRequestProfile) -> URLSession {
        if let customSession { return customSession }
        let pool = LunaNetworkTransport.shared.nodePool(for: transportPoolId)
        return profile == .longAI ? pool.gatewayLongAISession : pool.gatewayRPCSession
    }

    private var activeSSESession: URLSession {
        if let customSession { return customSession }
        return LunaNetworkTransport.shared.nodePool(for: transportPoolId).sseSession
    }

    private var activeProbeSession: URLSession {
        if let customPingSession { return customPingSession }
        return LunaNetworkTransport.shared.nodePool(for: transportPoolId).probeSession
    }

    /// 返回指定请求画像实际使用的底层 `URLSessionConfiguration`（供单测与诊断核验超时天花板与 `waitsForConnectivity`）。
    public func sessionConfiguration(for profile: LunaGatewayRequestProfile) -> URLSessionConfiguration {
        activeSession(for: profile).configuration
    }

    /// 供多节点并发验证与诊断读取当前节点的连接池代数（隔离节点互不影响）。
    public var activeTransportRouteGeneration: UInt64 {
        LunaNetworkTransport.shared.nodePool(for: transportPoolId).routeGeneration
    }

    /// 返回当前节点独占的 TLS SPKI 指纹表（用于多设备隔离验证与诊断，绝不污染全局 `.shared`）。
    public var transportPinStore: LunaDirectTLSPinningStore {
        LunaNetworkTransport.shared.nodePool(for: transportPoolId).pinStore
    }

    /// 最近一次连接池切网重置采用的模式（供测试与诊断核验软排空 vs 硬取消）。
    public var lastTransportResetMode: LunaSessionResetMode? {
        lastSessionResetMode
    }

    /// 注册一条活跃流式会话（保护在途 SSE / AI 流在正向升级或轻抖切网时不被 `invalidateAndCancel` 腰斩）。
    public func beginActiveStream() {
        activeStreamCount += 1
    }

    /// 结束一条活跃流式会话。
    public func endActiveStream() {
        activeStreamCount = max(0, activeStreamCount - 1)
    }

    /// 动态热更新节点候选端点与 SPKI 证书指纹（IPv6 重拨 / Bonjour 发现 / Mesh 目录同步时秒级生效）。
    public func updateEndpoints(_ nextDefaults: LunaDirectEndpointDefaults) {
        self.defaults = nextDefaults
        if usesSharedTransport {
            let pool = LunaNetworkTransport.shared.nodePool(for: transportPoolId)
            pool.pinStore.replacePins(from: nextDefaults.endpoints.map { $0.toPairEndpointSpec() })
        }
        ipv6CircuitBreaker.reset()
        invalidateActiveRoute()
        appendEvent(action: "update_endpoints", tier: nil, detail: "count=\(nextDefaults.endpoints.count)")
    }

    /// 增量合入局域网 Bonjour 发现的最新直连端点并立即刷新钉扎。
    public func mergeBonjourEndpoint(_ endpoint: LunaDirectRouteEndpoint) {
        guard LunaSecureURLPolicy.isAllowedEndpointURL(endpoint.baseURL, tier: endpoint.tier) else { return }
        var next = defaults.endpoints.filter {
            $0.baseURL.absoluteString.caseInsensitiveCompare(endpoint.baseURL.absoluteString) != .orderedSame
        }
        next.append(endpoint)
        updateEndpoints(
            LunaDirectEndpointDefaults(
                endpoints: next,
                expectedServerId: defaults.expectedServerId,
                defaultPassphrase: defaults.defaultPassphrase
            )
        )
    }

    public var currentTier: LunaDirectRouteTier? {
        activeEndpoint?.tier
    }

    /// 供同模块单测验证中转周期轻探任务句柄是否存活。
    internal var hasActiveRelayDirectRecoveryTask: Bool {
        relayDirectRecoveryTask != nil
    }

    /// 供同模块单测验证全失败兜底时未伪写 180s 验证缓存。
    internal var hasVerifiedRouteTimestamp: Bool {
        lastVerifiedAt != nil
    }

    public var currentNetworkSignature: String {
        LunaNetworkPathClassifier.networkSignature(
            isSatisfied: isNetworkSatisfied,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            supportsIPv6: pathSupportsIPv6,
            vpnSignature: pathVPNInterfaceSignature,
            proxySignature: pathProxySignature
        )
    }

    private var isVPNOrProxyActive: Bool {
        LunaNetworkPathClassifier.isVPNOrProxyActive(
            vpnSignature: pathVPNInterfaceSignature,
            proxySignature: pathProxySignature
        )
    }

    private var shouldSkipLAN: Bool {
        isOnCellularOnly || (isVPNOrProxyActive && !isOnWiFi)
    }

    public func circuitBreakerSnapshot(now: Date = Date()) -> LunaGatewayCircuitSnapshot {
        let sig = currentNetworkSignature
        let open = ipv6CircuitBreaker.isOpen(networkSignature: sig, now: now)
        return LunaGatewayCircuitSnapshot(
            consecutiveFailures: ipv6CircuitBreaker.consecutiveFailures,
            tripCount: ipv6CircuitBreaker.tripCount,
            isOpen: open,
            isInGracePeriod: ipv6CircuitBreaker.isInGracePeriod(now: now),
            networkSignature: sig
        )
    }

    /// 导出统一零隐私脱敏诊断快照（严禁输出完整家庭公网 IPv6、私密域名或任何凭据）。
    public func diagnosticsSnapshot(now: Date = Date()) -> LunaGatewayDiagnosticsSnapshot {
        let cbSnap = circuitBreakerSnapshot(now: now)
        let remaining: TimeInterval
        if cbSnap.isOpen, let openUntil = ipv6CircuitBreaker.openUntil {
            remaining = max(0, openUntil.timeIntervalSince(now))
        } else {
            remaining = 0
        }
        let sortedProbes = lastProbeByTier.values.sorted { $0.tier.priority < $1.tier.priority }
        let activeRedacted = activeEndpoint.map { LunaDiagnosticRedactor.redactHostOrURL($0.baseURL.absoluteString) }
        return LunaGatewayDiagnosticsSnapshot(
            nodeId: nodeId,
            activeTier: activeEndpoint?.tier,
            activeRedactedTarget: activeRedacted,
            activeLatencyMs: lastActiveLatencyMs,
            isNetworkSatisfied: isNetworkSatisfied,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            pathSupportsIPv6: pathSupportsIPv6,
            isVPNOrProxyActive: LunaNetworkPathClassifier.isVPNOrProxyActive(
                vpnSignature: pathVPNInterfaceSignature,
                proxySignature: pathProxySignature
            ),
            ipv6CircuitRemainingSeconds: remaining,
            ipv6Circuit: cbSnap,
            activeStreamCount: activeStreamCount,
            lastProbes: sortedProbes,
            recentEvents: recentEvents
        )
    }

    public func invalidateActiveRoute() {
        routeStateGeneration &+= 1
        inFlightResolveTask?.cancel()
        inFlightResolveTask = nil
        activeEndpoint = nil
        lastVerifiedAt = nil
        lastActiveLatencyMs = nil
    }

    public func setNetworkSatisfiedForTesting(_ isSatisfied: Bool) {
        self.isNetworkSatisfied = isSatisfied
    }

    public func handleNetworkPathUpdateForTesting(
        isSatisfied: Bool,
        isOnWiFi: Bool = false,
        isOnCellularOnly: Bool = true,
        supportsIPv6: Bool = true,
        vpnSignature: String = "",
        proxySignature: String = "",
        pathFingerprint: String? = nil,
        triggerReprobe: Bool = false,
        now: Date = Date()
    ) {
        handleNetworkPathUpdate(
            isSatisfied: isSatisfied,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            supportsIPv6: supportsIPv6,
            vpnSignature: vpnSignature,
            proxySignature: proxySignature,
            pathFingerprint: pathFingerprint,
            triggerReprobe: triggerReprobe,
            now: now
        )
    }

    /// 接收原始 `NWPathMonitor` 事件：关键断网/死链路/无网恢复零延迟快通，普通抖动经尾部防抖合并。
    public func receiveNetworkPathEvent(
        isSatisfied: Bool,
        isOnWiFi: Bool,
        isOnCellularOnly: Bool,
        supportsIPv6: Bool,
        vpnSignature: String,
        proxySignature: String = "",
        pathFingerprint: String?,
        triggerReprobe: Bool = true,
        now: Date = Date()
    ) {
        let prevVPNActive = isVPNOrProxyActive
        let nextVPNActive = LunaNetworkPathClassifier.isVPNOrProxyActive(
            vpnSignature: vpnSignature,
            proxySignature: proxySignature
        )
        let vpnChanged = prevVPNActive != nextVPNActive
            || pathVPNInterfaceSignature != vpnSignature
            || pathProxySignature != proxySignature
        let isCriticalFastPath = !hasReceivedInitialPath
            || (!isNetworkSatisfied && isSatisfied)
            || (isNetworkSatisfied && !isSatisfied)
            || (isOnCellularOnly && activeEndpoint?.tier == .lan)
            || vpnChanged

        if isCriticalFastPath || pathUpdateDebounceMs == 0 {
            pendingPathDebounceTask?.cancel()
            pendingPathDebounceTask = nil
            handleNetworkPathUpdate(
                isSatisfied: isSatisfied,
                isOnWiFi: isOnWiFi,
                isOnCellularOnly: isOnCellularOnly,
                supportsIPv6: supportsIPv6,
                vpnSignature: vpnSignature,
                proxySignature: proxySignature,
                pathFingerprint: pathFingerprint,
                triggerReprobe: triggerReprobe,
                now: now
            )
            return
        }

        pendingPathDebounceTask?.cancel()
        let delayMs = pathUpdateDebounceMs
        pendingPathDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            await self.handleNetworkPathUpdate(
                isSatisfied: isSatisfied,
                isOnWiFi: isOnWiFi,
                isOnCellularOnly: isOnCellularOnly,
                supportsIPv6: supportsIPv6,
                vpnSignature: vpnSignature,
                proxySignature: proxySignature,
                pathFingerprint: pathFingerprint,
                triggerReprobe: triggerReprobe,
                now: Date()
            )
        }
    }

    private func handleNetworkPathUpdate(
        isSatisfied: Bool,
        isOnWiFi: Bool,
        isOnCellularOnly: Bool,
        supportsIPv6: Bool,
        vpnSignature: String,
        proxySignature: String,
        pathFingerprint: String?,
        triggerReprobe: Bool,
        now: Date
    ) {
        let firstPath = !hasReceivedInitialPath
        let prevSatisfied = self.isNetworkSatisfied
        let prevWiFi = self.isOnWiFi
        let prevCellular = self.isOnCellularOnly
        let prevSupportsIPv6 = self.pathSupportsIPv6
        let prevVPNSig = self.pathVPNInterfaceSignature
        let prevProxySig = self.pathProxySignature
        let prevFingerprint = self.pathTransitionFingerprint
        let prevActiveTier = self.activeEndpoint?.tier

        hasReceivedInitialPath = true
        self.isNetworkSatisfied = isSatisfied
        self.isOnWiFi = isOnWiFi
        self.isOnCellularOnly = isOnCellularOnly
        self.pathSupportsIPv6 = supportsIPv6
        self.pathVPNInterfaceSignature = vpnSignature
        self.pathProxySignature = proxySignature
        if let pathFingerprint {
            self.pathTransitionFingerprint = pathFingerprint
        }

        let fingerprintChanged = (pathFingerprint != nil && !prevFingerprint.isEmpty && prevFingerprint != pathFingerprint)
        let changed = firstPath
            || prevSatisfied != isSatisfied
            || prevWiFi != isOnWiFi
            || prevCellular != isOnCellularOnly
            || prevSupportsIPv6 != supportsIPv6
            || prevVPNSig != vpnSignature
            || prevProxySig != proxySignature
            || fingerprintChanged

        guard changed else { return }

        let sig = currentNetworkSignature
        if firstPath {
            // 首条真实路径到达时，若冷启默认假设（Wi-Fi）与实际蜂窝冲突且已选到 `.lan`，立即作废并重探
            if isOnCellularOnly && prevActiveTier == .lan {
                invalidateActiveRoute()
                if isSatisfied && triggerReprobe {
                    scheduleBackgroundReprobe()
                }
            }
            return
        }

        ipv6CircuitBreaker.markNetworkTransition(networkSignature: sig, now: now)
        cancelRelayDirectRecoveryTask()

        let prevVPNActive = LunaNetworkPathClassifier.isVPNOrProxyActive(
            vpnSignature: prevVPNSig,
            proxySignature: prevProxySig
        )
        let nextVPNActive = LunaNetworkPathClassifier.isVPNOrProxyActive(
            vpnSignature: vpnSignature,
            proxySignature: proxySignature
        )
        let vpnChanged = prevVPNActive != nextVPNActive
            || prevVPNSig != vpnSignature
            || prevProxySig != proxySignature

        let isDeadLANOnCellular = isOnCellularOnly && prevActiveTier == .lan
        let isDeadDirectOnVPN = nextVPNActive && (prevActiveTier == .lan || prevActiveTier == .ipv6Domain || prevActiveTier == .ipv6Literal)
        let isPositiveUpgradeToWiFi = isSatisfied && isOnWiFi && !isOnCellularOnly && !nextVPNActive && prevActiveTier != .lan
        let resetMode: LunaSessionResetMode
        if (!isSatisfied && activeStreamCount == 0)
            || isDeadLANOnCellular
            || (vpnChanged && (activeStreamCount == 0 || isDeadDirectOnVPN)) {
            resetMode = .forceCancel
        } else {
            // 正向升级、温和切网或存在活跃 SSE/AI 流时一律软排空，绝不腰斩在途流
            resetMode = .gracefulDrain
        }
        lastSessionResetMode = resetMode

        if usesSharedTransport {
            LunaNetworkTransport.shared.resetNodePoolForRouteSwitch(nodeId: transportPoolId, mode: resetMode)
        }

        appendEvent(
            action: "path_change",
            tier: prevActiveTier,
            detail: "sig=\(sig)|mode=\(resetMode.rawValue)|streams=\(activeStreamCount)"
        )

        if activeStreamCount > 0 && isPositiveUpgradeToWiFi && prevActiveTier != nil {
            // 正在接收在途流式响应时走进家门连上 Wi-Fi：保留在途旧流自然播完，后台静默探 LAN 供后续新请求无缝切换
            if triggerReprobe && hasLANCandidate {
                scheduleBackgroundLANUpgradeProbe()
            }
            return
        }

        invalidateActiveRoute()
        if isSatisfied && triggerReprobe {
            scheduleBackgroundReprobe()
        }
        if isSatisfied && isOnCellularOnly && hasIPv6Candidate {
            scheduleCellularIPv6FollowUpProbe()
        } else {
            cellularIPv6FollowUpTask?.cancel()
            cellularIPv6FollowUpTask = nil
        }
    }

    /// 回到前台时比对最新系统网络路径、复位熔断器并双向回切：
    /// - 在外用 IPv6 或 Relay 回家连上 Wi-Fi：自动后台静默探 LAN 并无缝升级局域网直连（绝不永久粘滞 IPv6）；
    /// - 在家连 LAN 锁屏出门切 5G：立即作废 `.lan` 并重探可用外网通道。
    public func notifyAppDidBecomeActive(triggerProbe: Bool = true) {
        if let monitor = pathMonitor {
            let classified = LunaNetworkPathClassifier.classifyPath(from: monitor.currentPath)
            applyAppDidBecomeActive(
                triggerProbe: triggerProbe,
                observedPath: (
                    classified.isSatisfied,
                    classified.isOnWiFi,
                    classified.isOnCellularOnly,
                    classified.supportsIPv6,
                    classified.vpnSignature,
                    classified.proxySignature,
                    classified.fingerprint
                )
            )
        } else {
            applyAppDidBecomeActive(triggerProbe: triggerProbe, observedPath: nil)
        }
    }

    /// 供单测模拟挂起期间系统切网（例如后台切到家里 Wi-Fi 或后台切到 5G 蜂窝）后回到前台的完整行为。
    public func notifyAppDidBecomeActiveForTesting(
        triggerProbe: Bool = true,
        isSatisfied: Bool? = nil,
        isOnWiFi: Bool? = nil,
        isOnCellularOnly: Bool? = nil,
        supportsIPv6: Bool? = nil,
        vpnSignature: String? = nil,
        proxySignature: String? = nil,
        pathFingerprint: String? = nil
    ) {
        if isSatisfied != nil || isOnWiFi != nil || isOnCellularOnly != nil
            || supportsIPv6 != nil || vpnSignature != nil || proxySignature != nil || pathFingerprint != nil {
            let sat = isSatisfied ?? self.isNetworkSatisfied
            let wifi = isOnWiFi ?? self.isOnWiFi
            let cell = isOnCellularOnly ?? self.isOnCellularOnly
            let v6 = supportsIPv6 ?? self.pathSupportsIPv6
            let vpn = vpnSignature ?? self.pathVPNInterfaceSignature
            let proxy = proxySignature ?? self.pathProxySignature
            let fp = pathFingerprint ?? "\(sat)|\(wifi)|\(cell)|\(v6)|\(vpn)|\(proxy)"
            applyAppDidBecomeActive(
                triggerProbe: triggerProbe,
                observedPath: (sat, wifi, cell, v6, vpn, proxy, fp)
            )
        } else {
            applyAppDidBecomeActive(triggerProbe: triggerProbe, observedPath: nil)
        }
    }

    private func applyAppDidBecomeActive(
        triggerProbe: Bool,
        observedPath: (
            satisfied: Bool,
            wifi: Bool,
            cellular: Bool,
            supportsIPv6: Bool,
            vpnSig: String,
            proxySig: String,
            fingerprint: String
        )?
    ) {
        isAppActive = true
        var networkChanged = false
        var vpnChanged = false
        let prevActiveTier = activeEndpoint?.tier
        let prevVPNActive = isVPNOrProxyActive

        if let obs = observedPath {
            let fingerprintChanged = !pathTransitionFingerprint.isEmpty && pathTransitionFingerprint != obs.fingerprint
            let nextVPNActive = LunaNetworkPathClassifier.isVPNOrProxyActive(
                vpnSignature: obs.vpnSig,
                proxySignature: obs.proxySig
            )
            vpnChanged = (prevVPNActive != nextVPNActive)
                || (pathVPNInterfaceSignature != obs.vpnSig)
                || (pathProxySignature != obs.proxySig)
            networkChanged = (isNetworkSatisfied != obs.satisfied)
                || (isOnWiFi != obs.wifi)
                || (isOnCellularOnly != obs.cellular)
                || (pathSupportsIPv6 != obs.supportsIPv6)
                || vpnChanged
                || fingerprintChanged
            hasReceivedInitialPath = true
            isNetworkSatisfied = obs.satisfied
            isOnWiFi = obs.wifi
            isOnCellularOnly = obs.cellular
            pathSupportsIPv6 = obs.supportsIPv6
            pathVPNInterfaceSignature = obs.vpnSig
            pathProxySignature = obs.proxySig
            pathTransitionFingerprint = obs.fingerprint
        }

        ipv6CircuitBreaker.reset()

        // 场景 B：在家连 LAN，挂起期间出门切到 5G -> 立刻作废 `.lan` 并硬切连接池
        if isOnCellularOnly && prevActiveTier == .lan {
            lastSessionResetMode = .forceCancel
            if usesSharedTransport {
                LunaNetworkTransport.shared.resetNodePoolForRouteSwitch(nodeId: transportPoolId, mode: .forceCancel)
            }
            invalidateActiveRoute()
            appendEvent(action: "foreground_lan_invalidated_on_cellular", tier: .lan, detail: "sig=\(currentNetworkSignature)")
            if triggerProbe && isNetworkSatisfied {
                scheduleBackgroundReprobe()
            }
            return
        }

        if networkChanged {
            let isStaleLANOnNetworkChange = (prevActiveTier == .lan)
            let isDeadDirectOnVPN = isVPNOrProxyActive && (prevActiveTier == .lan || prevActiveTier == .ipv6Domain || prevActiveTier == .ipv6Literal)
            let mode: LunaSessionResetMode = (
                (!isNetworkSatisfied && activeStreamCount == 0)
                || isStaleLANOnNetworkChange
                || (vpnChanged && (activeStreamCount == 0 || isDeadDirectOnVPN))
            ) ? .forceCancel : .gracefulDrain
            lastSessionResetMode = mode
            if usesSharedTransport {
                LunaNetworkTransport.shared.resetNodePoolForRouteSwitch(nodeId: transportPoolId, mode: mode)
            }
            if isStaleLANOnNetworkChange || vpnChanged {
                invalidateActiveRoute()
                let actionName = vpnChanged ? "foreground_vpn_changed" : "foreground_lan_invalidated_on_network_change"
                appendEvent(action: actionName, tier: prevActiveTier, detail: "mode=\(mode.rawValue)|sig=\(currentNetworkSignature)")
                if triggerProbe && isNetworkSatisfied {
                    scheduleBackgroundReprobe()
                }
                return
            }
            appendEvent(action: "foreground_network_changed", tier: prevActiveTier, detail: "mode=\(mode.rawValue)")
        }

        // 场景 A：当前在 Relay，回前台立刻作废并重探直连
        if activeEndpoint?.tier == .relay {
            invalidateActiveRoute()
            if triggerProbe && isNetworkSatisfied && hasDirectCandidateForCurrentNetwork {
                scheduleBackgroundReprobe()
            }
            return
        }

        // 场景 A 增强：回家连上 Wi-Fi 时当前停在 IPv6（ipv6Domain / ipv6Literal）-> 后台静默探 LAN 并无感升级，绝不永久粘滞 IPv6
        if isOnWiFi && !isOnCellularOnly,
           let curTier = activeEndpoint?.tier,
           curTier != .lan,
           hasLANCandidate {
            if triggerProbe && isNetworkSatisfied {
                scheduleBackgroundLANUpgradeProbe()
            }
            return
        }

        if triggerProbe && activeEndpoint == nil && isNetworkSatisfied && hasDirectCandidateForCurrentNetwork {
            scheduleBackgroundReprobe()
        }
    }

    /// 进入后台时暂停中转态后台周期轻探，避免无谓耗电。
    public func notifyAppDidEnterBackground() {
        isAppActive = false
        cancelRelayDirectRecoveryTask()
        backgroundReprobeTask?.cancel()
        backgroundReprobeTask = nil
    }

    private var hasLANCandidate: Bool {
        defaults.endpoints.contains { $0.tier == .lan }
    }

    private var hasIPv6Candidate: Bool {
        defaults.endpoints.contains { $0.tier == .ipv6Domain || $0.tier == .ipv6Literal }
    }

    private var hasDirectCandidateForCurrentNetwork: Bool {
        defaults.endpoints.contains { ep in
            switch ep.tier {
            case .lan:
                return !isOnCellularOnly
            case .ipv6Domain, .ipv6Literal:
                return true
            case .relay:
                return false
            }
        }
    }

    private func scheduleBackgroundReprobe() {
        backgroundReprobeTask?.cancel()
        backgroundReprobeTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            _ = try? await self.resolveBestEndpoint(forceRefresh: true)
        }
    }

    private func scheduleBackgroundLANUpgradeProbe() {
        backgroundReprobeTask?.cancel()
        backgroundReprobeTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            _ = await self.probeLANUpgradeNow()
        }
    }

    /// 回家连上 Wi-Fi 时静默轻探局域网直连（仅探 `.lan` 端点），探通即无缝升级为 `.lan`（软排空不杀在途流）。
    @discardableResult
    public func probeLANUpgradeNow(now: Date = Date()) async -> LunaDirectRouteEndpoint? {
        guard isNetworkSatisfied, isOnWiFi, !isOnCellularOnly else { return nil }
        if activeEndpoint?.tier == .lan { return activeEndpoint }
        let startGen = routeStateGeneration
        let lanCandidates = defaults.endpoints.filter { $0.tier == .lan }
        guard !lanCandidates.isEmpty else { return nil }

        for lan in lanCandidates {
            let start = Date()
            let outcome = await probeEndpoint(lan, timeout: LunaHappyEyeballsRacer.tier1TimeoutSeconds)
            let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
            recordProbeStatus(
                tier: lan.tier,
                url: lan.baseURL,
                reachable: outcome == .reachable,
                latencyMs: latency,
                errorCode: outcome == .reachable ? nil : "lan_upgrade_unreachable",
                now: now
            )
            if outcome == .reachable {
                guard startGen == routeStateGeneration,
                      isNetworkSatisfied,
                      isOnWiFi,
                      !isOnCellularOnly else {
                    return activeEndpoint
                }
                activeEndpoint = lan
                lastVerifiedAt = now
                lastActiveLatencyMs = latency
                cancelRelayDirectRecoveryTask()
                if usesSharedTransport {
                    lastSessionResetMode = .gracefulDrain
                    LunaNetworkTransport.shared.resetNodePoolForRouteSwitch(nodeId: transportPoolId, mode: .gracefulDrain)
                }
                appendEvent(action: "lan_upgrade_success", tier: .lan, detail: "latencyMs=\(latency)")
                onRouteSelected?(.lan)
                return lan
            }
        }
        return nil
    }

    private func cancelRelayDirectRecoveryTask() {
        relayDirectRecoveryToken &+= 1
        relayDirectRecoveryTask?.cancel()
        relayDirectRecoveryTask = nil
    }

    private func clearRelayDirectRecoveryTaskIfMatching(token: UInt64) {
        if relayDirectRecoveryToken == token {
            relayDirectRecoveryTask = nil
        }
    }

    /// 中转态活跃期间定期（默认 60 秒）后台轻量探测直连/IPv6 健康口，一旦恢复且延迟更优，自动无缝切回直连。
    private func scheduleRelayDirectRecoveryIfNeeded() {
        guard isAppActive,
              directRecoveryProbeIntervalSeconds > 0,
              activeEndpoint?.tier == .relay,
              hasDirectCandidateForCurrentNetwork else {
            cancelRelayDirectRecoveryTask()
            return
        }
        guard relayDirectRecoveryTask == nil else { return }
        let interval = directRecoveryProbeIntervalSeconds
        relayDirectRecoveryToken &+= 1
        let token = relayDirectRecoveryToken
        relayDirectRecoveryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { break }
                let switched = await self.probeDirectRecoveryNow()
                if switched != nil {
                    break
                }
                let stillRelay = await self.isCurrentlyOnRelay()
                if !stillRelay {
                    break
                }
            }
            await self?.clearRelayDirectRecoveryTaskIfMatching(token: token)
        }
    }

    private func isCurrentlyOnRelay() -> Bool {
        activeEndpoint?.tier == .relay
    }

    /// 轻量后台探测直连/IPv6 健康口（零凭据 `GET /api/luna/ping`），仅探直连候选；
    /// 一旦探通且延迟优于阈值（< 1500ms 且不明显劣于当前中转），立即无缝切回直连并停止中转周期探测。
    @discardableResult
    public func probeDirectRecoveryNow(now: Date = Date()) async -> LunaDirectRouteEndpoint? {
        guard isNetworkSatisfied else { return nil }
        if let cur = activeEndpoint, cur.tier != .relay {
            return cur
        }
        let startGen = routeStateGeneration
        let directCandidates = defaults.endpoints.filter { ep in
            switch ep.tier {
            case .lan:
                return !isOnCellularOnly
            case .ipv6Domain, .ipv6Literal:
                return true
            case .relay:
                return false
            }
        }
        guard !directCandidates.isEmpty else { return nil }

        let probeSig = currentNetworkSignature
        let specs = directCandidates.map { $0.toPairEndpointSpec() }
        let endpointByURL: [String: LunaDirectRouteEndpoint] = Dictionary(
            uniqueKeysWithValues: directCandidates.map { ($0.baseURL.absoluteString.lowercased(), $0) }
        )
        let probeSession = activeProbeSession
        let expectedServerId = defaults.expectedServerId
        let path = pingPath

        let winnerOutcome = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: specs,
            expectedEnvId: nil,
            expectedServerId: expectedServerId,
            isOnCellularOnly: isOnCellularOnly,
            skipIPv6Direct: false,
            probe: { spec, timeout in
                guard let base = URL(string: spec.url),
                      let url = Self.endpointURL(baseURL: base, path: path) else {
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 9999, errorCode: "invalid_url")
                }
                let start = Date()
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = timeout
                req.cachePolicy = .reloadIgnoringLocalCacheData
                do {
                    let (data, response) = try await probeSession.data(for: req)
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    guard let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          (json["ok"] as? Bool) == true else {
                        let code = (response as? HTTPURLResponse).map { "http_\($0.statusCode)" } ?? "bad_response"
                        return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: code)
                    }
                    return LunaEndpointProbeOutcome(
                        endpoint: spec,
                        reachable: true,
                        latencyMs: latency,
                        returnedEnvId: json["envId"] as? String,
                        returnedServerId: json["serverId"] as? String,
                        hostName: json["hostName"] as? String
                    )
                } catch let urlErr as URLError {
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: "url_\(urlErr.code.rawValue)")
                } catch {
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: "probe_error")
                }
            }
        )

        guard let winnerOutcome,
              let matched = endpointByURL[winnerOutcome.endpoint.url.lowercased()] else {
            return nil
        }

        let allowSwitch = LunaRouteHysteresisPolicy.shouldSwitchRoute(
            currentKind: activeEndpoint?.tier.pairEndpointKind,
            currentLatencyMs: lastActiveLatencyMs,
            isCurrentHealthy: activeEndpoint != nil,
            candidateKind: matched.tier.pairEndpointKind,
            candidateLatencyMs: winnerOutcome.latencyMs,
            consecutiveBetterCount: 2
        )
        guard allowSwitch else { return nil }

        guard startGen == routeStateGeneration else {
            return activeEndpoint
        }

        if matched.tier == .ipv6Domain || matched.tier == .ipv6Literal {
            ipv6CircuitBreaker.applyProbeOutcome(
                succeeded: true,
                probeNetworkSignature: probeSig,
                currentNetworkSignature: currentNetworkSignature,
                now: now
            )
        }
        activeEndpoint = matched
        lastVerifiedAt = now
        lastActiveLatencyMs = winnerOutcome.latencyMs
        cancelRelayDirectRecoveryTask()
        appendEvent(action: "direct_recovery_switched", tier: matched.tier, detail: "latencyMs=\(winnerOutcome.latencyMs)")
        onRouteSelected?(matched.tier)
        return matched
    }

    /// Wi-Fi 切蜂窝后 1.8 秒自动补探 IPv6 直连（覆盖运营商 IPv6 晚 1–2 秒就绪场景）。
    private func scheduleCellularIPv6FollowUpProbe() {
        cellularIPv6FollowUpTask?.cancel()
        let delayMs = cellularFollowUpDelayMs
        guard delayMs > 0 else { return }
        cellularIPv6FollowUpTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            await self.runCellularIPv6FollowUpProbe()
        }
    }

    private func runCellularIPv6FollowUpProbe() async {
        guard isNetworkSatisfied && isOnCellularOnly else { return }
        if activeEndpoint?.tier == .ipv6Domain || activeEndpoint?.tier == .ipv6Literal {
            return
        }
        ipv6CircuitBreaker.reset()
        _ = try? await resolveBestEndpoint(forceRefresh: true)
    }

    /// 创建挂载统一 SPKI 自签证书强校验 + 重定向安全守卫代理的 URLSession（供 WebSocket / 实时语音复用）。
    public nonisolated func makeDirectTLSURLSession(
        timeoutIntervalForRequest: TimeInterval = 30,
        timeoutIntervalForResource: TimeInterval = 3600
    ) -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = timeoutIntervalForRequest
        cfg.timeoutIntervalForResource = timeoutIntervalForResource
        return URLSession(
            configuration: cfg,
            delegate: LunaNetworkTransport.shared.nodePool(for: transportPoolId).tlsDelegate,
            delegateQueue: nil
        )
    }

    /// 三级阶梯竞速选路（Happy Eyeballs + Single-Flight 并发合流）：
    /// - 并发请求共享同代在途竞速任务，杜绝并发风暴与重复扣减 IPv6 熔断器；
    /// - 自动跳过蜂窝下的局域网、熔断冷却期内的 IPv6，并结合 `expectedServerId` 防冒充；
    /// - 全探测失败回落兜底端点时绝不伪写 180s `lastVerifiedAt`。
    public func resolveBestEndpoint(
        forceRefresh: Bool = false,
        now: Date = Date()
    ) async throws -> LunaDirectRouteEndpoint? {
        if !isNetworkSatisfied {
            throw LunaGatewayError.offline
        }
        try Task.checkCancellation()

        let candidates = defaults.endpoints
        guard !candidates.isEmpty else { return nil }

        if !forceRefresh,
           let cached = activeEndpoint,
           let ts = lastVerifiedAt,
           now.timeIntervalSince(ts) < cacheTTL {
            return cached
        }

        // Single-Flight 合流：同代在途竞速任务直接复用，避免并发多组探测击穿熔断器
        if let existingTask = inFlightResolveTask, inFlightResolveGeneration == routeStateGeneration {
            return try await existingTask.value
        }

        let generation = routeStateGeneration
        let task = Task<LunaDirectRouteEndpoint?, Error> { [weak self] in
            guard let self else { return nil }
            return try await self.performResolveBestEndpoint(candidates: candidates, now: now)
        }
        inFlightResolveTask = task
        inFlightResolveGeneration = generation

        do {
            let result = try await task.value
            clearInFlightResolveIfMatching(generation: generation)
            return result
        } catch {
            clearInFlightResolveIfMatching(generation: generation)
            throw error
        }
    }

    private func clearInFlightResolveIfMatching(generation: UInt64) {
        if inFlightResolveGeneration == generation {
            inFlightResolveTask = nil
        }
    }

    private func performResolveBestEndpoint(
        candidates: [LunaDirectRouteEndpoint],
        now: Date
    ) async throws -> LunaDirectRouteEndpoint? {
        let startGen = routeStateGeneration
        let probeSig = currentNetworkSignature
        let skipIPv6 = !pathSupportsIPv6 || ipv6CircuitBreaker.isOpen(networkSignature: probeSig, now: now)

        if candidates.count == 1 {
            let only = candidates[0]
            let start = Date()
            let outcome = await probeEndpoint(only, timeout: nil)
            let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
            recordProbeStatus(
                tier: only.tier,
                url: only.baseURL,
                reachable: outcome == .reachable,
                latencyMs: latency,
                errorCode: outcome == .reachable ? nil : (outcome == .offline ? "offline" : "unreachable"),
                now: now
            )
            switch outcome {
            case .offline:
                throw LunaGatewayError.offline
            case .reachable:
                guard startGen == routeStateGeneration else {
                    return activeEndpoint
                }
                if only.tier == .ipv6Domain || only.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: true,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature,
                        now: now
                    )
                }
                activeEndpoint = only
                lastVerifiedAt = now
                lastActiveLatencyMs = latency
                onRouteSelected?(only.tier)
                return only
            case .unreachable:
                guard startGen == routeStateGeneration else {
                    return activeEndpoint
                }
                if only.tier == .ipv6Domain || only.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: false,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature,
                        now: now
                    )
                }
                activeEndpoint = only
                lastVerifiedAt = nil
                lastActiveLatencyMs = nil
                return only
            }
        }

        let specs = candidates.map { $0.toPairEndpointSpec() }
        let endpointByURL: [String: LunaDirectRouteEndpoint] = Dictionary(
            uniqueKeysWithValues: candidates.map { ($0.baseURL.absoluteString.lowercased(), $0) }
        )

        final class OfflineFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func mark() {
                lock.lock()
                value = true
                lock.unlock()
            }
            var isOffline: Bool {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        final class ProbeCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var ipv6Results: [Bool] = []
            private var outcomes: [LunaEndpointProbeOutcome] = []
            func append(_ outcome: LunaEndpointProbeOutcome) {
                lock.lock()
                outcomes.append(outcome)
                if outcome.endpoint.kind == .ipv6Direct {
                    ipv6Results.append(outcome.reachable)
                }
                lock.unlock()
            }
            func snapshot() -> (ipv6Results: [Bool], outcomes: [LunaEndpointProbeOutcome]) {
                lock.lock()
                defer { lock.unlock() }
                return (ipv6Results, outcomes)
            }
        }

        let offlineFlag = OfflineFlag()
        let collector = ProbeCollector()
        let probeSession = activeProbeSession
        let expectedServerId = defaults.expectedServerId
        let path = pingPath

        let winnerOutcome = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: specs,
            expectedEnvId: nil,
            expectedServerId: expectedServerId,
            isOnCellularOnly: shouldSkipLAN,
            skipIPv6Direct: skipIPv6,
            isVPNOrProxyActive: isVPNOrProxyActive,
            onProbeCompleted: { outcome in
                collector.append(outcome)
            },
            probe: { spec, timeout in
                guard let base = URL(string: spec.url),
                      let url = Self.endpointURL(baseURL: base, path: path) else {
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 9999, errorCode: "invalid_url")
                }
                let start = Date()
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = timeout
                req.cachePolicy = .reloadIgnoringLocalCacheData
                do {
                    let (data, response) = try await probeSession.data(for: req)
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    guard let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          (json["ok"] as? Bool) == true else {
                        let code = (response as? HTTPURLResponse).map { "http_\($0.statusCode)" } ?? "bad_response"
                        return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: code)
                    }
                    let returnedServerId = json["serverId"] as? String
                    let returnedEnvId = json["envId"] as? String
                    let hostName = json["hostName"] as? String
                    return LunaEndpointProbeOutcome(
                        endpoint: spec,
                        reachable: true,
                        latencyMs: latency,
                        returnedEnvId: returnedEnvId,
                        returnedServerId: returnedServerId,
                        hostName: hostName
                    )
                } catch let urlErr as URLError {
                    switch urlErr.code {
                    case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                        offlineFlag.mark()
                    default:
                        break
                    }
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    let code: String
                    switch urlErr.code {
                    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
                        code = "TLS_ERROR_\(urlErr.code.rawValue)"
                    default:
                        code = "URLError_\(urlErr.code.rawValue)"
                    }
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: code)
                } catch {
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency, errorCode: "probe_error")
                }
            }
        )

        try Task.checkCancellation()

        let collected = collector.snapshot()
        for outcome in collected.outcomes {
            if let ep = endpointByURL[outcome.endpoint.url.lowercased()] {
                recordProbeStatus(
                    tier: ep.tier,
                    url: ep.baseURL,
                    reachable: outcome.reachable,
                    latencyMs: outcome.latencyMs,
                    errorCode: outcome.errorCode,
                    now: now
                )
            }
        }

        // 仅当网络签名未变化时将 IPv6 探测结果回写熔断器（同轮任一 IPv6 成功即记成功，否则记一次失败）
        if !collected.ipv6Results.isEmpty {
            let anyIPv6Succeeded = collected.ipv6Results.contains(true)
            ipv6CircuitBreaker.applyProbeOutcome(
                succeeded: anyIPv6Succeeded,
                probeNetworkSignature: probeSig,
                currentNetworkSignature: currentNetworkSignature,
                now: now
            )
        }

        if offlineFlag.isOffline && winnerOutcome == nil {
            throw LunaGatewayError.offline
        }

        guard startGen == routeStateGeneration else {
            return activeEndpoint
        }

        if let winnerOutcome,
           let matched = endpointByURL[winnerOutcome.endpoint.url.lowercased()] {
            activeEndpoint = matched
            lastVerifiedAt = now
            lastActiveLatencyMs = winnerOutcome.latencyMs
            appendEvent(action: "route_selected", tier: matched.tier, detail: "latencyMs=\(winnerOutcome.latencyMs)")
            onRouteSelected?(matched.tier)
            if matched.tier == .relay {
                scheduleRelayDirectRecoveryIfNeeded()
                await triggerDegradedCapabilityRefreshIfNeeded(now: now)
            } else {
                cancelRelayDirectRecoveryTask()
            }
            return matched
        }

        // 全部探测失败时回落最后一个可用端点（VPN 态优先云端中转兜底），绝不伪装成已验证 180s
        let fallbackCandidates: [LunaDirectRouteEndpoint]
        if isVPNOrProxyActive, let relayOnly = candidates.last(where: { $0.tier == .relay }) {
            fallbackCandidates = [relayOnly]
        } else if shouldSkipLAN {
            fallbackCandidates = candidates.filter { $0.tier != .lan }
        } else {
            fallbackCandidates = candidates
        }
        if let fallback = fallbackCandidates.last ?? candidates.last {
            activeEndpoint = fallback
            lastVerifiedAt = nil
            lastActiveLatencyMs = nil
            appendEvent(action: "route_fallback_unverified", tier: fallback.tier, detail: "all_probes_failed")
            if fallback.tier == .relay {
                scheduleRelayDirectRecoveryIfNeeded()
                await triggerDegradedCapabilityRefreshIfNeeded(now: now)
            }
            return fallback
        }
        return nil
    }

    private func triggerDegradedCapabilityRefreshIfNeeded(now: Date) async {
        guard let hook = onDegradedToRelay else { return }
        guard now.timeIntervalSince(lastDegradedRefreshAt) >= LunaNetworkPathClassifier.degradedCapabilityRefreshThrottleSeconds else {
            return
        }
        lastDegradedRefreshAt = now
        await hook()
    }

    /// 探测单个端点的 `/api/luna/ping`（严格不携带 Authorization 头，核验 `ok == true` 与 `serverId`）。
    public func probeEndpoint(
        _ endpoint: LunaDirectRouteEndpoint,
        timeout: TimeInterval? = nil
    ) async -> LunaGatewayProbeOutcome {
        guard LunaSecureURLPolicy.isAllowedEndpointURL(endpoint.baseURL, tier: endpoint.tier),
              let url = Self.endpointURL(baseURL: endpoint.baseURL, path: pingPath) else {
            return .unreachable
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = LunaHappyEyeballsRacer.timeoutSeconds(
            for: endpoint.tier.pairEndpointKind,
            override: timeout
        )
        req.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await activeProbeSession.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (json["ok"] as? Bool) == true else {
                return .unreachable
            }
            if let expected = defaults.expectedServerId {
                guard let actual = json["serverId"] as? String,
                      actual == expected else {
                    return .unreachable
                }
            }
            return .reachable
        } catch let urlErr as URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            default:
                return .unreachable
            }
        } catch {
            return .unreachable
        }
    }

    /// 执行普通 HTTP/JSON 业务请求：
    /// - 自动按 `profile` 或 `timeout > 45` 选用 `.gatewayLongAI`（300s 资源上限、`waitsForConnectivity = false`），彻底解除 45s 截杀；
    /// - 通过 `LunaSecureRequestBuilder` 强校验安全目标，绝不向公网明文 `http://` 附带 Bearer Token；
    /// - 严格遵循 `LunaRequestRetryPolicy`：非幂等 `POST/PUT/DELETE` 仅在前置连接失败或网关 502/503 切路，超时/500/504 绝不盲目重放。
    public func performRequest(
        path: String,
        method: String,
        bearerToken: String?,
        jsonBody: Data? = nil,
        timeout: TimeInterval = 65,
        profile: LunaGatewayRequestProfile? = nil,
        retryPolicy: LunaRequestRetryPolicy = .automatic,
        throwOnUnauthorized: Bool = true,
        retryOn429Or500: Bool = false
    ) async throws -> (Data, HTTPURLResponse, LunaDirectRouteTier) {
        if !isNetworkSatisfied {
            throw LunaGatewayError.offline
        }
        try Task.checkCancellation()

        let candidates = defaults.endpoints
        guard !candidates.isEmpty else {
            throw LunaGatewayError.notConfigured
        }

        let resolvedProfile: LunaGatewayRequestProfile = profile ?? (timeout > 45 ? .longAI : .standardRPC)
        let resolvedRetry = retryPolicy.resolvedMode(forMethod: method)
        let idempotencyKey = retryPolicy.idempotencyKey
        let session = activeSession(for: resolvedProfile)

        let preferred = try await resolveBestEndpoint()
        let ordered = orderedFailoverEndpoints(preferred: preferred, candidates: candidates, now: Date())
        let probeSig = currentNetworkSignature
        var bestError: LunaGatewayError?

        func recordError(_ err: LunaGatewayError) {
            if let cur = bestError {
                if err.rootCausePriority > cur.rootCausePriority {
                    bestError = err
                }
            } else {
                bestError = err
            }
        }

        for (idx, endpoint) in ordered.enumerated() {
            try Task.checkCancellation()
            guard let url = Self.endpointURL(baseURL: endpoint.baseURL, path: path),
                  let request = LunaSecureRequestBuilder.makeBearerRequest(
                      url: url,
                      method: method,
                      tier: endpoint.tier,
                      bearerToken: bearerToken,
                      jsonBody: jsonBody,
                      timeout: timeout,
                      idempotencyKey: idempotencyKey
                  ) else {
                recordError(.tlsFailed)
                continue
            }

            let hasNext = idx < ordered.count - 1
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    recordError(.networkUnreachable)
                    if !hasNext || !canFailoverOnPreConnect(resolvedRetry) { break }
                    continue
                }

                // 502 / 503：网关前置不可达，允许安全切路；504：上游超时，非幂等写禁止盲目重放
                if http.statusCode == 502 || http.statusCode == 503 {
                    invalidateActiveRoute()
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverOnPreConnect(resolvedRetry) {
                        appendEvent(action: "failover", tier: endpoint.tier, detail: "http_\(http.statusCode)")
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    if !throwOnUnauthorized {
                        return (data, http, endpoint.tier)
                    }
                    break
                }

                if http.statusCode == 504 {
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverAfterDispatch(resolvedRetry) {
                        invalidateActiveRoute()
                        appendEvent(action: "failover", tier: endpoint.tier, detail: "http_504")
                        onRouteFailover?(endpoint.tier, "http_504")
                        continue
                    }
                    if !throwOnUnauthorized {
                        return (data, http, endpoint.tier)
                    }
                    break
                }

                if retryOn429Or500 && (http.statusCode == 429 || http.statusCode == 500) {
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverAfterDispatch(resolvedRetry) {
                        invalidateActiveRoute()
                        appendEvent(action: "failover", tier: endpoint.tier, detail: "http_\(http.statusCode)")
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    if !throwOnUnauthorized {
                        return (data, http, endpoint.tier)
                    }
                    break
                }

                if throwOnUnauthorized && (http.statusCode == 401 || http.statusCode == 403) {
                    throw LunaGatewayError.unauthorized
                }

                if endpoint.tier == .ipv6Domain || endpoint.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: true,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature
                    )
                }
                let switchedEndpoint = (activeEndpoint != endpoint)
                activeEndpoint = endpoint
                if endpoint.tier == .relay {
                    if switchedEndpoint || lastVerifiedAt == nil {
                        lastVerifiedAt = Date()
                    }
                    scheduleRelayDirectRecoveryIfNeeded()
                } else {
                    lastVerifiedAt = Date()
                    cancelRelayDirectRecoveryTask()
                }
                return (data, http, endpoint.tier)
            } catch is CancellationError {
                throw CancellationError()
            } catch let gwErr as LunaGatewayError {
                if gwErr == .offline || gwErr == .unauthorized {
                    throw gwErr
                }
                invalidateActiveRoute()
                recordError(gwErr)
                if !hasNext || !canFailoverOnPreConnect(resolvedRetry) {
                    break
                }
            } catch {
                let mapped = try LunaGatewayError.mapTransportError(error)
                if mapped == .offline {
                    throw LunaGatewayError.offline
                }
                if endpoint.tier == .ipv6Domain || endpoint.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: false,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature
                    )
                }
                let isPreConnect = LunaGatewayError.isPreConnectTransportError(error)
                let allowFailover = isPreConnect
                    ? canFailoverOnPreConnect(resolvedRetry)
                    : canFailoverAfterDispatch(resolvedRetry)

                if isPreConnect || allowFailover {
                    invalidateActiveRoute()
                }
                recordError(mapped)
                if hasNext && allowFailover {
                    appendEvent(action: "failover", tier: endpoint.tier, detail: isPreConnect ? "pre_connect_error" : "transport_error")
                    onRouteFailover?(endpoint.tier, "transport_error")
                    continue
                }
                break
            }
        }

        throw bestError ?? .networkUnreachable
    }

    /// 执行 SSE 流式请求（走统一 `sseSession` 连接池，遵循安全鉴权与非幂等写保护，建连期间纳入流式保护计数）。
    public func performStreamRequest(
        path: String,
        method: String,
        bearerToken: String?,
        jsonBody: Data? = nil,
        timeout: TimeInterval = 65,
        retryPolicy: LunaRequestRetryPolicy = .automatic,
        retryOn429Or500: Bool = true
    ) async throws -> (URLSession.AsyncBytes, HTTPURLResponse, LunaDirectRouteTier) {
        if !isNetworkSatisfied {
            throw LunaGatewayError.offline
        }
        try Task.checkCancellation()

        let candidates = defaults.endpoints
        guard !candidates.isEmpty else {
            throw LunaGatewayError.notConfigured
        }

        beginActiveStream()
        defer { endActiveStream() }

        let resolvedRetry = retryPolicy.resolvedMode(forMethod: method)
        let idempotencyKey = retryPolicy.idempotencyKey

        let preferred = try await resolveBestEndpoint()
        let ordered = orderedFailoverEndpoints(preferred: preferred, candidates: candidates, now: Date())
        let probeSig = currentNetworkSignature
        var bestError: LunaGatewayError?

        func recordError(_ err: LunaGatewayError) {
            if let cur = bestError {
                if err.rootCausePriority > cur.rootCausePriority {
                    bestError = err
                }
            } else {
                bestError = err
            }
        }

        for (idx, endpoint) in ordered.enumerated() {
            try Task.checkCancellation()
            guard let url = Self.endpointURL(baseURL: endpoint.baseURL, path: path),
                  let request = LunaSecureRequestBuilder.makeBearerRequest(
                      url: url,
                      method: method,
                      tier: endpoint.tier,
                      bearerToken: bearerToken,
                      jsonBody: jsonBody,
                      accept: "text/event-stream",
                      timeout: timeout,
                      idempotencyKey: idempotencyKey
                  ) else {
                recordError(.tlsFailed)
                continue
            }

            let hasNext = idx < ordered.count - 1
            do {
                let (bytes, response) = try await activeSSESession.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    recordError(.networkUnreachable)
                    if !hasNext || !canFailoverOnPreConnect(resolvedRetry) { break }
                    continue
                }
                if http.statusCode == 502 || http.statusCode == 503 {
                    invalidateActiveRoute()
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverOnPreConnect(resolvedRetry) {
                        appendEvent(action: "stream_failover", tier: endpoint.tier, detail: "http_\(http.statusCode)")
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    break
                }
                if http.statusCode == 504 {
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverAfterDispatch(resolvedRetry) {
                        invalidateActiveRoute()
                        appendEvent(action: "stream_failover", tier: endpoint.tier, detail: "http_504")
                        onRouteFailover?(endpoint.tier, "http_504")
                        continue
                    }
                    break
                }
                if retryOn429Or500 && (http.statusCode == 429 || http.statusCode == 500) {
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if hasNext && canFailoverAfterDispatch(resolvedRetry) {
                        invalidateActiveRoute()
                        appendEvent(action: "stream_failover", tier: endpoint.tier, detail: "http_\(http.statusCode)")
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    break
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw LunaGatewayError.unauthorized
                }
                if endpoint.tier == .ipv6Domain || endpoint.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: true,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature
                    )
                }
                let switchedEndpoint = (activeEndpoint != endpoint)
                activeEndpoint = endpoint
                if endpoint.tier == .relay {
                    if switchedEndpoint || lastVerifiedAt == nil {
                        lastVerifiedAt = Date()
                    }
                    scheduleRelayDirectRecoveryIfNeeded()
                } else {
                    lastVerifiedAt = Date()
                    cancelRelayDirectRecoveryTask()
                }
                return (bytes, http, endpoint.tier)
            } catch is CancellationError {
                throw CancellationError()
            } catch let gwErr as LunaGatewayError {
                if gwErr == .offline || gwErr == .unauthorized {
                    throw gwErr
                }
                invalidateActiveRoute()
                recordError(gwErr)
                if !hasNext || !canFailoverOnPreConnect(resolvedRetry) {
                    break
                }
            } catch {
                let mapped = try LunaGatewayError.mapTransportError(error)
                if mapped == .offline {
                    throw LunaGatewayError.offline
                }
                if endpoint.tier == .ipv6Domain || endpoint.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: false,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature
                    )
                }
                let isPreConnect = LunaGatewayError.isPreConnectTransportError(error)
                let allowFailover = isPreConnect
                    ? canFailoverOnPreConnect(resolvedRetry)
                    : canFailoverAfterDispatch(resolvedRetry)

                if isPreConnect || allowFailover {
                    invalidateActiveRoute()
                }
                recordError(mapped)
                if hasNext && allowFailover {
                    appendEvent(action: "stream_failover", tier: endpoint.tier, detail: isPreConnect ? "pre_connect_error" : "transport_error")
                    onRouteFailover?(endpoint.tier, "transport_error")
                    continue
                }
                break
            }
        }

        throw bestError ?? .networkUnreachable
    }

    private func canFailoverOnPreConnect(_ resolved: LunaRequestRetryPolicy) -> Bool {
        switch resolved {
        case .never:
            return false
        case .safePreConnectOnly, .safeIdempotentRead, .idempotent, .automatic:
            return true
        }
    }

    private func canFailoverAfterDispatch(_ resolved: LunaRequestRetryPolicy) -> Bool {
        switch resolved {
        case .safeIdempotentRead, .idempotent:
            return true
        case .safePreConnectOnly, .never, .automatic:
            return false
        }
    }

    /// 构造与当前网络态和 IPv6 熔断器同源收敛的 Failover 列表：
    /// - 5G 蜂窝下严禁包含 `.lan`；
    /// - `!pathSupportsIPv6` 或 IPv6 熔断开启时跳过 `.ipv6Domain` / `.ipv6Literal`（除非为唯一可用兜底）。
    internal func orderedFailoverEndpoints(
        preferred: LunaDirectRouteEndpoint?,
        candidates: [LunaDirectRouteEndpoint],
        now: Date = Date()
    ) -> [LunaDirectRouteEndpoint] {
        let skipLAN = shouldSkipLAN
        let skipIPv6 = !pathSupportsIPv6 || ipv6CircuitBreaker.isOpen(networkSignature: currentNetworkSignature, now: now)

        func isEligible(_ ep: LunaDirectRouteEndpoint) -> Bool {
            if skipLAN && ep.tier == .lan {
                return false
            }
            if skipIPv6 && (ep.tier == .ipv6Domain || ep.tier == .ipv6Literal) {
                return false
            }
            return true
        }

        var ordered: [LunaDirectRouteEndpoint] = []
        if let preferred, isEligible(preferred) {
            ordered.append(preferred)
        }
        for ep in candidates where ep != preferred && isEligible(ep) {
            ordered.append(ep)
        }

        // 若全部被过滤（例如仅配置了 IPv6 且正好熔断），保底保留非 LAN 候选（蜂窝/非 Wi-Fi VPN 下仍严禁 LAN）
        if ordered.isEmpty {
            let nonLAN = skipLAN ? candidates.filter { $0.tier != .lan } : candidates
            if let preferred, nonLAN.contains(preferred) {
                ordered.append(preferred)
            }
            for ep in nonLAN where !ordered.contains(ep) {
                ordered.append(ep)
            }
        }
        return ordered
    }

    private func recordProbeStatus(
        tier: LunaDirectRouteTier,
        url: URL,
        reachable: Bool,
        latencyMs: Int?,
        errorCode: String?,
        now: Date
    ) {
        lastProbeByTier[tier] = LunaGatewayProbeStatusSnapshot(
            tier: tier,
            redactedTarget: LunaDiagnosticRedactor.redactHostOrURL(url.absoluteString),
            reachable: reachable,
            latencyMs: latencyMs,
            errorCode: errorCode,
            timestamp: now
        )
    }

    private func appendEvent(action: String, tier: LunaDirectRouteTier?, detail: String) {
        recentEvents.append(
            LunaGatewayRouteEvent(
                timestamp: Date(),
                action: action,
                tier: tier,
                detail: detail
            )
        )
        if recentEvents.count > Self.maxRecentEvents {
            recentEvents.removeFirst(recentEvents.count - Self.maxRecentEvents)
        }
    }

    public static func endpointURL(baseURL: URL, path: String) -> URL? {
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        var baseString = baseURL.absoluteString
        while baseString.hasSuffix("/") {
            baseString.removeLast()
        }
        if baseString.hasSuffix(cleanPath) {
            return URL(string: baseString)
        }
        return URL(string: "\(baseString)\(cleanPath)")
    }
}
