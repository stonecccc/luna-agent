import Foundation
import Network

// MARK: - 1. 统一网络路径分类与默认策略常量（三端共享唯一真源）

public enum LunaNetworkPathClassifier {
    /// 中国大陆 IPv6 默认熔断参数：连续 3 次失败后阶梯退避 30s -> 120s -> 300s，切网宽限 3 秒。
    public static let standardIPv6FailureThreshold: Int = 3
    public static let standardIPv6CooldownSteps: [TimeInterval] = [30, 120, 300]
    public static let standardIPv6GracePeriodSeconds: TimeInterval = 3.0
    /// Wi-Fi 切蜂窝后 1.8 秒自动补探 IPv6（覆盖运营商 IPv6 晚 1–2 秒就绪场景）。
    public static let cellularIPv6FollowUpDelayMs: Int = 1800
    /// 降级到云端中转后触发能力刷新钩子的最小节流间隔。
    public static let degradedCapabilityRefreshThrottleSeconds: TimeInterval = 60.0

    public static func makeStandardIPv6CircuitBreaker() -> LunaIPv6CircuitBreaker {
        LunaIPv6CircuitBreaker(
            failureThreshold: standardIPv6FailureThreshold,
            cooldownSteps: standardIPv6CooldownSteps,
            gracePeriodSeconds: standardIPv6GracePeriodSeconds
        )
    }

    public static func vpnInterfaceSignature(from path: NWPath) -> String {
        path.availableInterfaces
            .filter { iface in
                iface.type == .other
                    || iface.name.hasPrefix("utun")
                    || iface.name.hasPrefix("ipsec")
                    || iface.name.hasPrefix("ppp")
            }
            .map(\.name)
            .sorted()
            .joined(separator: ",")
    }

    public static func networkSignature(
        isSatisfied: Bool,
        isOnWiFi: Bool,
        isOnCellularOnly: Bool,
        supportsIPv6: Bool,
        vpnSignature: String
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
        return "\(link)|v6=\(supportsIPv6 ? 1 : 0)|vpn=\(vpnSignature)"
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
        case .lan: return "家里局域网直连"
        case .ipv6Domain, .ipv6Literal: return "家庭直连"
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
/// 共享包源码零硬编码任何个人域名、IP 或密钥；未注入或仍为 `$(...)` 占位符时返回空配置。
public struct LunaDirectEndpointDefaults: Equatable, Sendable {
    public let endpoints: [LunaDirectRouteEndpoint]
    public let expectedServerId: String?
    public let defaultPassphrase: String?

    public init(
        endpoints: [LunaDirectRouteEndpoint] = [],
        expectedServerId: String? = nil,
        defaultPassphrase: String? = nil
    ) {
        self.endpoints = endpoints.sorted { $0.tier.priority < $1.tier.priority }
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

    public static func from(infoDictionary: [String: Any]?) -> LunaDirectEndpointDefaults {
        guard let info = infoDictionary else {
            return LunaDirectEndpointDefaults()
        }
        let fingerprint = normalizedPlistString(info["FamilyDirectCertFingerprint"])
        let serverId = normalizedPlistString(info["FamilyDirectServerID"])
        let passphrase = normalizedPlistString(info["FamilyDirectPassphrase"])

        var list: [LunaDirectRouteEndpoint] = []
        if let lan = normalizedURL(info["FamilyDirectLANURL"]) {
            list.append(LunaDirectRouteEndpoint(tier: .lan, baseURL: lan, certFingerprint: fingerprint))
        }
        if let ipv6Domain = normalizedURL(info["FamilyDirectIPv6URL"]) {
            list.append(LunaDirectRouteEndpoint(tier: .ipv6Domain, baseURL: ipv6Domain, certFingerprint: nil))
        }
        if let ipv6Literal = normalizedURL(info["FamilyDirectIPv6LiteralURL"]) {
            list.append(LunaDirectRouteEndpoint(tier: .ipv6Literal, baseURL: ipv6Literal, certFingerprint: fingerprint))
        }
        if let relay = normalizedURL(info["FamilyDirectRelayURL"]) {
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

    private static func normalizedURL(_ value: Any?) -> URL? {
        guard var raw = normalizedPlistString(value) else { return nil }
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }
}

// MARK: - 3. 统一网关探测结果与结构化错误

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
}

public struct LunaGatewayCircuitSnapshot: Equatable, Sendable {
    public let consecutiveFailures: Int
    public let tripCount: Int
    public let isOpen: Bool
    public let isInGracePeriod: Bool
    public let networkSignature: String
}

// MARK: - 4. 三端统一网关连接引擎（Happy Eyeballs + IPv6 阶梯退避 + 3s 切网宽限 + 1.8s 补探 + VPN 秒复位 + 统一连接池）

public actor LunaGatewayClient {
    public private(set) var defaults: LunaDirectEndpointDefaults
    public let nodeId: String?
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

    private var activeEndpoint: LunaDirectRouteEndpoint?
    private var lastVerifiedAt: Date?
    private var cacheTTL: TimeInterval = 180

    private var hasReceivedInitialPath: Bool = false
    private var isNetworkSatisfied: Bool = true
    private var isOnWiFi: Bool = true
    private var isOnCellularOnly: Bool = false
    private var pathSupportsIPv6: Bool = true
    private var pathVPNInterfaceSignature: String = ""

    private var ipv6CircuitBreaker: LunaIPv6CircuitBreaker = LunaNetworkPathClassifier.makeStandardIPv6CircuitBreaker()
    private var requestBackoffGate = LunaRequestBackoffGate(baseDelaySeconds: 1.0, maxDelaySeconds: 30.0)
    private var cellularIPv6FollowUpTask: Task<Void, Never>?
    private var lastDegradedRefreshAt: Date = .distantPast

    public init(
        defaults: LunaDirectEndpointDefaults = .current,
        nodeId: String? = nil,
        pingPath: String = "/api/luna/ping",
        session: URLSession? = nil,
        pingSession: URLSession? = nil,
        startNetworkMonitor: Bool = false,
        monitorQueueLabel: String = "com.lunaconnectkit.gateway.nwpath",
        cellularFollowUpDelayMs: Int = LunaNetworkPathClassifier.cellularIPv6FollowUpDelayMs,
        onDegradedToRelay: (@Sendable () async -> Void)? = nil,
        onRouteSelected: (@Sendable (LunaDirectRouteTier) -> Void)? = nil,
        onRouteFailover: (@Sendable (LunaDirectRouteTier, String) -> Void)? = nil
    ) {
        self.defaults = defaults
        let trimmedNodeId = nodeId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.nodeId = (trimmedNodeId?.isEmpty == false) ? trimmedNodeId : nil
        self.pingPath = pingPath
        self.customSession = session
        self.customPingSession = pingSession ?? session
        self.usesSharedTransport = (session == nil)
        self.cellularFollowUpDelayMs = max(0, cellularFollowUpDelayMs)
        self.onDegradedToRelay = onDegradedToRelay
        self.onRouteSelected = onRouteSelected
        self.onRouteFailover = onRouteFailover

        if usesSharedTransport && !defaults.endpoints.isEmpty {
            for ep in defaults.endpoints where ep.certFingerprint != nil {
                LunaDirectTLSPinningStore.shared.registerPin(
                    urlString: ep.baseURL.absoluteString,
                    fingerprint: ep.certFingerprint
                )
            }
        }

        if startNetworkMonitor && defaults.isConfigured {
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: monitorQueueLabel, qos: .utility)
            self.pathMonitor = monitor
            self.monitorQueue = queue
            monitor.pathUpdateHandler = { [weak self] path in
                let satisfied = (path.status == .satisfied)
                let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                let cellular = path.usesInterfaceType(.cellular) && !wifi
                let supportsIPv6 = path.supportsIPv6
                let vpnSig = LunaNetworkPathClassifier.vpnInterfaceSignature(from: path)
                Task {
                    await self?.handleNetworkPathUpdate(
                        isSatisfied: satisfied,
                        isOnWiFi: wifi,
                        isOnCellularOnly: cellular,
                        supportsIPv6: supportsIPv6,
                        vpnSignature: vpnSig,
                        now: Date()
                    )
                }
            }
            monitor.start(queue: queue)
        } else {
            self.pathMonitor = nil
            self.monitorQueue = nil
        }
    }

    deinit {
        pathMonitor?.cancel()
        cellularIPv6FollowUpTask?.cancel()
    }

    private var activeAPISession: URLSession {
        if let customSession { return customSession }
        if let nodeId { return LunaNetworkTransport.shared.nodePool(for: nodeId).apiSession }
        return LunaNetworkTransport.shared.apiSession
    }

    private var activeSSESession: URLSession {
        if let customSession { return customSession }
        if let nodeId { return LunaNetworkTransport.shared.nodePool(for: nodeId).sseSession }
        return LunaNetworkTransport.shared.sseSession
    }

    /// 供多节点并发验证与诊断读取当前节点的连接池代数（隔离节点互不影响）。
    public var activeTransportRouteGeneration: UInt64 {
        if let nodeId {
            return LunaNetworkTransport.shared.nodePool(for: nodeId).routeGeneration
        }
        return LunaNetworkTransport.shared.routeGeneration
    }

    /// 动态热更新节点候选端点与 SPKI 证书指纹（IPv6 重拨 / Bonjour 发现 / Mesh 目录同步时秒级生效）。
    public func updateEndpoints(_ nextDefaults: LunaDirectEndpointDefaults) {
        self.defaults = nextDefaults
        if usesSharedTransport && !nextDefaults.endpoints.isEmpty {
            for ep in nextDefaults.endpoints where ep.certFingerprint != nil {
                LunaDirectTLSPinningStore.shared.registerPin(
                    urlString: ep.baseURL.absoluteString,
                    fingerprint: ep.certFingerprint
                )
            }
        }
        ipv6CircuitBreaker.reset()
        requestBackoffGate.resetAll()
        invalidateActiveRoute()
    }

    /// 增量合入局域网 Bonjour 发现的最新直连端点并立即刷新钉扎。
    public func mergeBonjourEndpoint(_ endpoint: LunaDirectRouteEndpoint) {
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

    private var activeProbeSession: URLSession {
        customPingSession ?? LunaNetworkTransport.shared.probeSession
    }

    public var currentTier: LunaDirectRouteTier? {
        activeEndpoint?.tier
    }

    public var currentNetworkSignature: String {
        LunaNetworkPathClassifier.networkSignature(
            isSatisfied: isNetworkSatisfied,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            supportsIPv6: pathSupportsIPv6,
            vpnSignature: pathVPNInterfaceSignature
        )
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

    public func invalidateActiveRoute() {
        activeEndpoint = nil
        lastVerifiedAt = nil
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
        now: Date = Date()
    ) {
        handleNetworkPathUpdate(
            isSatisfied: isSatisfied,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            supportsIPv6: supportsIPv6,
            vpnSignature: vpnSignature,
            now: now
        )
    }

    private func handleNetworkPathUpdate(
        isSatisfied: Bool,
        isOnWiFi: Bool,
        isOnCellularOnly: Bool,
        supportsIPv6: Bool,
        vpnSignature: String,
        now: Date
    ) {
        let firstPath = !hasReceivedInitialPath
        let prevSatisfied = self.isNetworkSatisfied
        let prevWiFi = self.isOnWiFi
        let prevCellular = self.isOnCellularOnly
        let prevSupportsIPv6 = self.pathSupportsIPv6
        let prevVPNSig = self.pathVPNInterfaceSignature

        hasReceivedInitialPath = true
        self.isNetworkSatisfied = isSatisfied
        self.isOnWiFi = isOnWiFi
        self.isOnCellularOnly = isOnCellularOnly
        self.pathSupportsIPv6 = supportsIPv6
        self.pathVPNInterfaceSignature = vpnSignature

        let changed = firstPath
            || prevSatisfied != isSatisfied
            || prevWiFi != isOnWiFi
            || prevCellular != isOnCellularOnly
            || prevSupportsIPv6 != supportsIPv6
            || prevVPNSig != vpnSignature

        guard changed else { return }

        let sig = currentNetworkSignature
        if !firstPath {
            ipv6CircuitBreaker.markNetworkTransition(networkSignature: sig, now: now)
            requestBackoffGate.resetAll()
            invalidateActiveRoute()
            if usesSharedTransport {
                if let nodeId {
                    LunaNetworkTransport.shared.resetNodePoolForRouteSwitch(nodeId: nodeId)
                } else {
                    LunaNetworkTransport.shared.resetAllSessionsForRouteSwitch()
                }
            }
            if isSatisfied && isOnCellularOnly && hasIPv6Candidate {
                scheduleCellularIPv6FollowUpProbe()
            } else {
                cellularIPv6FollowUpTask?.cancel()
                cellularIPv6FollowUpTask = nil
            }
        }
    }

    /// 回到前台时复位熔断器并允许重新探测更优直连链路。
    public func notifyAppDidBecomeActive() {
        ipv6CircuitBreaker.reset()
        requestBackoffGate.resetAll()
        if activeEndpoint?.tier == .relay {
            invalidateActiveRoute()
        }
    }

    private var hasIPv6Candidate: Bool {
        defaults.endpoints.contains { $0.tier == .ipv6Domain || $0.tier == .ipv6Literal }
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

    /// 创建挂载统一 SPKI 自签证书强校验代理的 URLSession（供 WebSocket / 实时语音复用）。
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
            delegate: LunaDirectTLSURLSessionDelegate.shared,
            delegateQueue: nil
        )
    }

    /// 三级阶梯竞速选路（Happy Eyeballs: LAN T+0ms -> IPv6 T+200ms -> Relay T+500ms），
    /// 自动跳过蜂窝下的局域网、熔断冷却期内的 IPv6，并结合 `expectedServerId` 防冒充。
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

        let probeSig = currentNetworkSignature
        let skipIPv6 = !pathSupportsIPv6 || ipv6CircuitBreaker.isOpen(networkSignature: probeSig, now: now)

        if candidates.count == 1 {
            let only = candidates[0]
            let outcome = await probeEndpoint(only, timeout: nil)
            switch outcome {
            case .offline:
                throw LunaGatewayError.offline
            case .reachable:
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
                onRouteSelected?(only.tier)
                return only
            case .unreachable:
                if only.tier == .ipv6Domain || only.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: false,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature,
                        now: now
                    )
                }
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

        final class IPv6OutcomeCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var results: [Bool] = []
            func append(_ ok: Bool) {
                lock.lock()
                results.append(ok)
                lock.unlock()
            }
            func snapshot() -> [Bool] {
                lock.lock()
                defer { lock.unlock() }
                return results
            }
        }

        let offlineFlag = OfflineFlag()
        let ipv6Collector = IPv6OutcomeCollector()
        let probeSession = activeProbeSession
        let expectedServerId = defaults.expectedServerId
        let path = pingPath

        let winnerOutcome = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: specs,
            expectedEnvId: nil,
            expectedServerId: expectedServerId,
            isOnCellularOnly: isOnCellularOnly,
            skipIPv6Direct: skipIPv6,
            onProbeCompleted: { outcome in
                if outcome.endpoint.kind == .ipv6Direct {
                    ipv6Collector.append(outcome.reachable)
                }
            },
            probe: { spec, timeout in
                guard let url = Self.endpointURL(baseURL: URL(string: spec.url)!, path: path) else {
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: 9999)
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
                        return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency)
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
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency)
                } catch {
                    let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return LunaEndpointProbeOutcome(endpoint: spec, reachable: false, latencyMs: latency)
                }
            }
        )

        try Task.checkCancellation()

        // 仅当网络签名未变化时将 IPv6 探测结果回写熔断器（同轮任一 IPv6 成功即记成功，否则记一次失败）
        let ipv6Results = ipv6Collector.snapshot()
        if !ipv6Results.isEmpty {
            let anyIPv6Succeeded = ipv6Results.contains(true)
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

        if let winnerOutcome,
           let matched = endpointByURL[winnerOutcome.endpoint.url.lowercased()] {
            activeEndpoint = matched
            lastVerifiedAt = now
            onRouteSelected?(matched.tier)
            if matched.tier == .relay {
                await triggerDegradedCapabilityRefreshIfNeeded(now: now)
            }
            return matched
        }

        // 全部探测失败时回落最后一个端点（通常为云端中转兜底）
        if let fallback = candidates.last {
            if fallback.tier == .relay {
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
        guard let url = Self.endpointURL(baseURL: endpoint.baseURL, path: pingPath) else {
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

    /// 执行普通 HTTP/JSON 业务请求：优先走最优链路，遇到 502/503/504 或网络中断无感切换下一级重试；
    /// 401/403 立即返回或抛出 `.unauthorized`（可通过 `throwOnUnauthorized` 控制）。
    public func performRequest(
        path: String,
        method: String,
        bearerToken: String?,
        jsonBody: Data? = nil,
        timeout: TimeInterval = 65,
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

        let preferred = try await resolveBestEndpoint()
        let ordered = orderedFailoverEndpoints(preferred: preferred, candidates: candidates)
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
            guard let url = Self.endpointURL(baseURL: endpoint.baseURL, path: path) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = timeout
            if let jsonBody {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = jsonBody
            }
            if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            let backoffKey = LunaRequestBackoffGate.normalizedKey(baseURL: endpoint.baseURL.absoluteString, path: path)
            do {
                let (data, response) = try await activeAPISession.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    recordError(.networkUnreachable)
                    continue
                }
                if (502...504).contains(http.statusCode) {
                    requestBackoffGate.recordFailure(forKey: backoffKey, retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"))
                    invalidateActiveRoute()
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if idx < ordered.count - 1 {
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    if !throwOnUnauthorized {
                        return (data, http, endpoint.tier)
                    }
                    throw bestError ?? .serviceBusy(statusCode: http.statusCode)
                }
                if retryOn429Or500 && (http.statusCode == 429 || http.statusCode == 500) {
                    requestBackoffGate.recordFailure(forKey: backoffKey, retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"))
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if idx < ordered.count - 1 {
                        invalidateActiveRoute()
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    throw bestError ?? .serviceBusy(statusCode: http.statusCode)
                }
                if throwOnUnauthorized && (http.statusCode == 401 || http.statusCode == 403) {
                    throw LunaGatewayError.unauthorized
                }
                requestBackoffGate.recordSuccess(forKey: backoffKey)
                if endpoint.tier == .ipv6Domain || endpoint.tier == .ipv6Literal {
                    ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: true,
                        probeNetworkSignature: probeSig,
                        currentNetworkSignature: currentNetworkSignature
                    )
                }
                activeEndpoint = endpoint
                lastVerifiedAt = Date()
                return (data, http, endpoint.tier)
            } catch is CancellationError {
                throw CancellationError()
            } catch let gwErr as LunaGatewayError {
                if gwErr == .offline || gwErr == .unauthorized {
                    throw gwErr
                }
                invalidateActiveRoute()
                recordError(gwErr)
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
                invalidateActiveRoute()
                recordError(mapped)
                if idx < ordered.count - 1 {
                    onRouteFailover?(endpoint.tier, "transport_error")
                }
            }
        }

        throw bestError ?? .networkUnreachable
    }

    /// 执行 SSE 流式请求（优先走统一 `sseSession` 连接池，失败无感切下一级重试）。
    public func performStreamRequest(
        path: String,
        method: String,
        bearerToken: String?,
        jsonBody: Data? = nil,
        timeout: TimeInterval = 65,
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

        let preferred = try await resolveBestEndpoint()
        let ordered = orderedFailoverEndpoints(preferred: preferred, candidates: candidates)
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
            guard let url = Self.endpointURL(baseURL: endpoint.baseURL, path: path) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = timeout
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            if let jsonBody {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = jsonBody
            }
            if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            do {
                let (bytes, response) = try await activeSSESession.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    recordError(.networkUnreachable)
                    continue
                }
                if (502...504).contains(http.statusCode) {
                    invalidateActiveRoute()
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if idx < ordered.count - 1 {
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    throw bestError ?? .serviceBusy(statusCode: http.statusCode)
                }
                if retryOn429Or500 && (http.statusCode == 429 || http.statusCode == 500) {
                    recordError(.serviceBusy(statusCode: http.statusCode))
                    if idx < ordered.count - 1 {
                        invalidateActiveRoute()
                        onRouteFailover?(endpoint.tier, "http_\(http.statusCode)")
                        continue
                    }
                    throw bestError ?? .serviceBusy(statusCode: http.statusCode)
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
                activeEndpoint = endpoint
                lastVerifiedAt = Date()
                return (bytes, http, endpoint.tier)
            } catch is CancellationError {
                throw CancellationError()
            } catch let gwErr as LunaGatewayError {
                if gwErr == .offline || gwErr == .unauthorized {
                    throw gwErr
                }
                invalidateActiveRoute()
                recordError(gwErr)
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
                invalidateActiveRoute()
                recordError(mapped)
                if idx < ordered.count - 1 {
                    onRouteFailover?(endpoint.tier, "transport_error")
                }
            }
        }

        throw bestError ?? .networkUnreachable
    }

    private func orderedFailoverEndpoints(
        preferred: LunaDirectRouteEndpoint?,
        candidates: [LunaDirectRouteEndpoint]
    ) -> [LunaDirectRouteEndpoint] {
        var ordered: [LunaDirectRouteEndpoint] = []
        if let preferred {
            ordered.append(preferred)
        }
        for ep in candidates where ep != preferred {
            ordered.append(ep)
        }
        return ordered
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
