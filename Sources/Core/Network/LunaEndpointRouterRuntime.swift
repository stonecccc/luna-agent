import Foundation
import Network
import Observation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(MetricKit)
import MetricKit
#endif

// MARK: - 4. LunaEndpointRouter（双通道竞速兑换 + NWPathMonitor 无感切流 + Mac 本机自动探测）

public struct LunaRedeemedPairResult: Sendable {
    public let endpointURL: String
    public let endpointKind: LunaEndpointKind
    public let token: String
    public let envId: String?
    public let serverId: String?
    public let hostName: String?

    public init(
        endpointURL: String,
        endpointKind: LunaEndpointKind,
        token: String,
        envId: String?,
        serverId: String? = nil,
        hostName: String?
    ) {
        self.endpointURL = endpointURL
        self.endpointKind = endpointKind
        self.token = token
        self.envId = envId
        self.serverId = serverId
        self.hostName = hostName
    }
}

public struct LunaLocalPairingTicket: Equatable, Sendable {
    public let pairingId: String
    public let pairCode: String
    public let sixDigitCode: String
    public let expiresAt: Date
    public let qrURL: String
    public let envId: String?
    public let hostName: String
    public let endpoints: [LunaEndpointCandidate]
    public let e2eeFingerprint: String
}

@MainActor
@Observable
public final class LunaEndpointRouter {
    public static let shared = LunaEndpointRouter()

    public private(set) var activeEndpointKind: LunaEndpointKind? = nil
    public private(set) var isOnWiFi: Bool = false
    public private(set) var isOnWiredEthernet: Bool = false
    public private(set) var isOnCellularOnly: Bool = false
    public private(set) var hasNetworkPath: Bool = true
    public private(set) var noNetworkSince: Date? = nil
    public private(set) var isNoNetworkGraceExpired: Bool = false
    public private(set) var activeNetworkHint: String? = nil
    /// 内部静默探路标记（绝不触发顶部切道横幅）
    public private(set) var isProbingRoutes: Bool = false
    /// 仅当前已断连且正在真实切道恢复时为 true，用于 UI 温和提示
    public private(set) var isActivelyRecoveringRoute: Bool = false
    /// 兼容既有对外只读属性：仅真实断连恢复切道时为 true，后台静默择优全程 false
    public var isSwitchingRoute: Bool { isActivelyRecoveringRoute }
    public private(set) var discoveredBonjourEndpoints: [LunaPairEndpointSpec] = []
    /// 最近一次 IPv6 直连探测结果与冷却截止时间（供主会话红黄绿指示灯弹窗大白话诊断）
    public private(set) var lastIPv6ProbeStatus: LunaIPv6ProbeStatus = .untested
    public private(set) var ipv6CooldownUntil: Date? = nil
    public private(set) var isPathIPv6Supported: Bool = true
    public private(set) var isVPNActive: Bool = false

    /// 当前配置中是否存在 IPv6 直连候选
    public var hasIPv6Candidate: Bool {
        let api = AppConfigStore.shared.config.api
        return seededBaselineSpecs(api: api).contains { $0.kind == .ipv6Direct }
    }

    /// IPv6 熔断冷却剩余秒数（0 表示未在冷却中）
    public var ipv6CooldownRemainingSeconds: Int {
        guard let until = ipv6CooldownUntil, until > Date() else { return 0 }
        return max(1, Int(ceil(until.timeIntervalSinceNow)))
    }

    /// 生成供主会话指示灯弹窗使用的 1 行大白话 IPv6 诊断状态
    public func ipv6DiagnosticPresentation(isOnline: Bool, activeLatencyMs: Int?) -> LunaIPv6DiagnosticPresentation {
        LunaIPv6DiagnosticPresentation.evaluate(
            LunaIPv6DiagnosticInput(
                hasIPv6Candidate: hasIPv6Candidate,
                isActiveOnIPv6: resolvedActiveEndpointKind == .ipv6Direct,
                isOnline: isOnline,
                activeLatencyMs: activeLatencyMs,
                cooldownRemainingSeconds: ipv6CooldownRemainingSeconds,
                pathSupportsIPv6: isPathIPv6Supported,
                isVPNActive: isVPNActive,
                lastProbeStatus: lastIPv6ProbeStatus
            )
        )
    }

    /// 当前网络签名（供 IPv6 熔断冷却与回前台冷却绕过判断使用）
    public var currentNetworkSignature: String {
        LunaNetworkPathClassifier.networkSignature(
            isSatisfied: hasNetworkPath,
            isOnWiFi: isOnWiFi,
            isOnCellularOnly: isOnCellularOnly,
            supportsIPv6: pathSupportsIPv6,
            vpnSignature: pathVPNInterfaceSignature,
            proxySignature: pathProxySignature
        )
    }

    private var shouldSkipLANForCurrentNetwork: Bool {
        isOnCellularOnly || (isVPNActive && !isOnWiFi)
    }

    /// 判断当前是否处于「5G 蜂窝网络但仍绑着局域网地址」的不兼容状态
    public var isCellularStuckOnLocalEndpoint: Bool {
        guard isOnCellularOnly && hasNetworkPath else { return false }
        let currentURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        guard !currentURL.isEmpty else { return false }
        return LunaPairPayloadParser.inferEndpointKind(from: currentURL).isLocalNetwork
    }

    /// 当前生效通道类型（优先以当前真实请求的 baseURL 为真值推断，杜绝路由切换外源更新导致 UI 与真实通道脱节；Mac 本机回环归为 .lan）
    public var resolvedActiveEndpointKind: LunaEndpointKind {
        let currentURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        if !currentURL.isEmpty {
            let inferred = LunaPairPayloadParser.resolveDisplayEndpointKind(from: currentURL)
            if let inferredKind = LunaEndpointKind(rawValue: inferred.rawValue) {
                return inferredKind
            }
        }
        return activeEndpointKind ?? .publicEndpoint
    }

    /// 零黑话通道状态徽章文案（家里极速直连 / 外出直连中 / 安全云端通道）
    public var activeChannelBadgeText: String {
        resolvedActiveEndpointKind.channelBadgeText
    }

    public var activeChannelSymbolName: String {
        resolvedActiveEndpointKind.channelSymbolName
    }

    public private(set) var lastIPv6RawErrorCode: String? = nil
    public private(set) var lastIPv6RawErrorDetail: String? = nil
    /// 最近一次在 Mac 主控机签发连接密钥/二维码失败时的中文大白话说明（用于 UI 直接呈现原因与退路）
    public private(set) var lastPairingMintFailureHint: String? = nil
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.lunaagent.endpoint-router.nwpath", qos: .utility)
    @ObservationIgnored private let bonjourQueue = DispatchQueue(label: "com.lunaagent.endpoint-router.bonjour", qos: .utility)
    @ObservationIgnored private var monitorStarted = false
    @ObservationIgnored private var hasReceivedInitialPath = false
    @ObservationIgnored private var bonjourBrowsers: [NWBrowser] = []
    @ObservationIgnored private var bonjourEndpointsByServiceType: [String: [LunaPairEndpointSpec]] = [:]
    @ObservationIgnored private var bonjourStarted = false
    @ObservationIgnored private var bonjourTimeoutTask: Task<Void, Never>? = nil
    @ObservationIgnored private var networkDebounceTask: Task<Void, Never>? = nil
    @ObservationIgnored private var directUpgradeTask: Task<Void, Never>? = nil
    @ObservationIgnored private var directUpgradeTaskToken: UInt64 = 0
    @ObservationIgnored private var cellularIPv6FollowUpTask: Task<Void, Never>? = nil
    @ObservationIgnored private var pendingRouteEvaluationAfterStream = false
    @ObservationIgnored private var pendingForcedReevaluationReason: String? = nil
    @ObservationIgnored private var pendingForcedReevaluationIsForce: Bool = false
    @ObservationIgnored private var routeStateGeneration: UInt64 = 0
    @ObservationIgnored private var isAppActive: Bool = true
    @ObservationIgnored private var lastRouteEvaluationAt: Date = .distantPast
    @ObservationIgnored private var serverPingPath: String = "/api/luna/ping"
    @ObservationIgnored private var pathSupportsIPv6: Bool = true
    @ObservationIgnored private var pathVPNInterfaceSignature: String = ""
    @ObservationIgnored private var pathProxySignature: String = ""
    @ObservationIgnored private var pathTransitionFingerprint: String = ""
    @ObservationIgnored private var lastRelayCapabilityRefreshAt: Date = .distantPast
    @ObservationIgnored private var ipv6CircuitBreaker = LunaNetworkPathClassifier.makeStandardIPv6CircuitBreaker()
    @ObservationIgnored private var lastBetterCandidateURL: String? = nil
    @ObservationIgnored private var consecutiveBetterCandidateCount: Int = 0
    @ObservationIgnored private var noNetworkGraceTimerTask: Task<Void, Never>? = nil
    @ObservationIgnored private let networkChangeDebounceNs: UInt64 = 1_500_000_000
    @ObservationIgnored private let bonjourDiscoveryWindowNs: UInt64 = 2_500_000_000
    @ObservationIgnored private var probeSession: URLSession { LunaNetworkTransport.shared.probeSession }

    private init() {
        syncTLSPinsFromConfig()
    }

    /// 同步本地已持久化的直连自签证书指纹到 TLS 强校验绑定表（含单机主节点与全部 Mesh 多节点，relay 域名绝不入表）
    public func syncTLSPinsFromConfig() {
        let cfg = AppConfigStore.shared.config
        let specs = seededBaselineSpecs(api: cfg.api) + Self.meshDirectPinSpecs(from: cfg)
        LunaDirectTLSPinningStore.shared.replacePins(from: specs)
    }

    public func startMonitoringIfNeeded() {
        guard !monitorStarted else { return }
        monitorStarted = true
        syncTLSPinsFromConfig(); restoreMacRelayTunnelOnLaunchIfNeeded()
        monitor.pathUpdateHandler = { [weak self] path in
            let classified = LunaNetworkPathClassifier.classifyPath(from: path)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let firstPath = !self.hasReceivedInitialPath
                let prevSatisfied = self.hasNetworkPath
                let prevWiFi = self.isOnWiFi
                let prevCellular = self.isOnCellularOnly
                let prevSupportsIPv6 = self.pathSupportsIPv6
                let prevVPNSig = self.pathVPNInterfaceSignature
                let prevProxySig = self.pathProxySignature
                let prevVPNActive = self.isVPNActive
                let prevPathFingerprint = self.pathTransitionFingerprint
                self.hasReceivedInitialPath = true
                let vpnChanged = !firstPath && (
                    prevVPNActive != classified.isVPNOrProxyActive
                    || prevVPNSig != classified.vpnSignature
                    || prevProxySig != classified.proxySignature
                )
                let changed = firstPath
                    || prevSatisfied != classified.isSatisfied
                    || prevWiFi != classified.isOnWiFi
                    || prevCellular != classified.isOnCellularOnly
                    || prevSupportsIPv6 != classified.supportsIPv6
                    || vpnChanged
                    || (!prevPathFingerprint.isEmpty && prevPathFingerprint != classified.fingerprint)
                self.hasNetworkPath = classified.isSatisfied
                self.isOnWiredEthernet = classified.isOnWiredEthernet
                self.isOnWiFi = classified.isOnWiFi
                self.isOnCellularOnly = classified.isOnCellularOnly
                self.pathSupportsIPv6 = classified.supportsIPv6
                self.isPathIPv6Supported = classified.supportsIPv6
                self.pathVPNInterfaceSignature = classified.vpnSignature
                self.pathProxySignature = classified.proxySignature
                self.pathTransitionFingerprint = classified.fingerprint
                self.isVPNActive = classified.isVPNOrProxyActive
                if !classified.isSatisfied {
                    if self.noNetworkSince == nil {
                        self.noNetworkSince = Date()
                        self.isNoNetworkGraceExpired = false
                        self.noNetworkGraceTimerTask?.cancel()
                        self.noNetworkGraceTimerTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .milliseconds(1000))
                            guard let self, !Task.isCancelled, !self.hasNetworkPath else { return }
                            self.isNoNetworkGraceExpired = true
                        }
                    }
                } else {
                    self.noNetworkGraceTimerTask?.cancel()
                    self.noNetworkGraceTimerTask = nil
                    self.noNetworkSince = nil
                    self.isNoNetworkGraceExpired = false
                }
                if classified.isOnWiFi && classified.isSatisfied {
                    self.startBonjourDiscoveryIfNeeded()
                } else {
                    self.stopBonjourDiscovery()
                }
                if changed {
                    if !firstPath {
                        self.routeStateGeneration &+= 1
                        self.ipv6CircuitBreaker.markNetworkTransition(networkSignature: self.currentNetworkSignature)
                        self.ipv6CooldownUntil = self.ipv6CircuitBreaker.openUntil
                        self.lastIPv6ProbeStatus = .untested
                        self.lastBetterCandidateURL = nil
                        self.consecutiveBetterCandidateCount = 0
                        // 切网或 VPN 变化后立即刷新探活连接池，避免探测复用旧网卡/旧 utun 半开套接字
                        LunaNetworkTransport.shared.refreshProbeSession()
                    }
                    if firstPath {
                        await self.evaluateBestEndpointIfNeeded(reason: "initial-network-path")
                    } else if vpnChanged && classified.isSatisfied {
                        // VPN 开启或关闭：取消防抖，立即丢弃旧 TCP/SSE 连接池并零延迟重探（确保开 VPN 后秒切公网中转）
                        self.networkDebounceTask?.cancel()
                        self.networkDebounceTask = nil
                        if classified.isVPNOrProxyActive && self.resolvedActiveEndpointKind.isDirectChannel {
                            await APIClient.shared.resetConnectionsForRouteSwitch()
                        }
                        await self.evaluateBestEndpointIfNeeded(reason: "vpn-state-change", force: true, bypassThrottle: true)
                    } else if classified.isSatisfied && classified.isOnCellularOnly && self.isCellularStuckOnLocalEndpoint {
                        // 5G 切网且当前仍绑局域网地址：零等待立刻快切中转，不干等 1.5s 防抖；并安排 1.8s 后补探 IPv6 直连
                        await self.evaluateBestEndpointIfNeeded(reason: "cellular-fast-switch", force: true)
                        self.scheduleCellularIPv6FollowUpProbeIfNeeded()
                    } else {
                        if !prevSatisfied && classified.isSatisfied {
                            LunaMausBotStore.shared.wakeSSEIfReconnectingOrStale()
                        }
                        self.scheduleDebouncedNetworkEvaluation(reason: "network-path-change")
                        if classified.isSatisfied && classified.isOnCellularOnly {
                            self.scheduleCellularIPv6FollowUpProbeIfNeeded()
                        }
                    }
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    /// 切网 1.5s 防抖，合并 Wi-Fi ↔ 5G 切换瞬间的多次 path 抖动事件，防止重复探测风暴
    private func scheduleDebouncedNetworkEvaluation(reason: String) {
        networkDebounceTask?.cancel()
        let delayNs = networkChangeDebounceNs
        networkDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled else { return }
            await self.evaluateBestEndpointIfNeeded(reason: reason, force: true)
        }
    }

    /// App 回到前台或从控制中心恢复活跃（`.inactive -> .active`）时调用：
    /// 立刻核对最新系统网络与代理指纹（补齐后台/控制中心开关 VPN 未触发 NWPathMonitor 的盲区），
    /// 若 VPN 状态变化，串行完成连接池重置与旧 SSE 停止，再返回 `vpnChanged` 供上层协调器按 `"vpn-state-change"` 接管重连；
    /// 若是从控制中心恢复活跃（`fromBackground == false`），由路由器直接串行触发重新竞速。
    @discardableResult
    public func handleAppBecameActive(fromBackground: Bool) async -> Bool {
        isAppActive = true
        var networkChanged = false
        var vpnChanged = false
        if monitorStarted {
            let classified = LunaNetworkPathClassifier.classifyPath(from: monitor.currentPath)
            vpnChanged = hasReceivedInitialPath && (
                isVPNActive != classified.isVPNOrProxyActive
                || pathVPNInterfaceSignature != classified.vpnSignature
                || pathProxySignature != classified.proxySignature
            )
            networkChanged = hasReceivedInitialPath && (
                hasNetworkPath != classified.isSatisfied
                || isOnWiFi != classified.isOnWiFi
                || isOnCellularOnly != classified.isOnCellularOnly
                || pathSupportsIPv6 != classified.supportsIPv6
                || vpnChanged
                || (!pathTransitionFingerprint.isEmpty && pathTransitionFingerprint != classified.fingerprint)
            )
            hasReceivedInitialPath = true
            hasNetworkPath = classified.isSatisfied
            isOnWiredEthernet = classified.isOnWiredEthernet
            isOnWiFi = classified.isOnWiFi
            isOnCellularOnly = classified.isOnCellularOnly
            pathSupportsIPv6 = classified.supportsIPv6
            isPathIPv6Supported = classified.supportsIPv6
            pathVPNInterfaceSignature = classified.vpnSignature
            pathProxySignature = classified.proxySignature
            pathTransitionFingerprint = classified.fingerprint
            isVPNActive = classified.isVPNOrProxyActive
        }

        if networkChanged || vpnChanged {
            routeStateGeneration &+= 1
        }

        let isOnRelay = !resolvedActiveEndpointKind.isDirectChannel
        if networkChanged || fromBackground || (isOnRelay && hasIPv6Candidate) {
            ipv6CircuitBreaker.reset()
            ipv6CooldownUntil = nil
            if networkChanged {
                lastIPv6ProbeStatus = .untested
                lastBetterCandidateURL = nil
                consecutiveBetterCandidateCount = 0
                LunaNetworkTransport.shared.refreshProbeSession()
            }
            if vpnChanged && hasNetworkPath {
                // 串行等待连接池复位与旧 SSE 停止，彻底杜绝与 AppSyncCoordinator.syncAll 并发竞态及半开死 SSE 残留
                await APIClient.shared.resetConnectionsForRouteSwitch()
                LunaMausBotStore.shared.stopEventStream()
            }
            if !fromBackground && hasNetworkPath {
                // `.inactive -> .active`（如拉控制中心开关 VPN）不走 AppSyncCoordinator.foreground，由路由器直接串行重评；
                // 未检测到网络路径变化时仅跳过 2 秒节流，保留流式防打断与滞回门控。
                let reason = vpnChanged ? "vpn-state-change" : (networkChanged ? "network-path-change" : "app-became-active")
                let shouldForce = networkChanged || vpnChanged
                await evaluateBestEndpointIfNeeded(reason: reason, force: shouldForce, bypassThrottle: true)
            }
        }
        // 确保中转态回到前台后恢复周期轻探
        if isOnRelay {
            let api = AppConfigStore.shared.config.api
            let allSpecs = LunaEndpointListMerger.merge(
                existing: seededBaselineSpecs(api: api),
                discovered: discoveredBonjourEndpoints
            )
            scheduleDirectUpgradeCheckIfNeeded(currentKind: resolvedActiveEndpointKind, allSpecs: allSpecs)
        }
        return vpnChanged
    }

    /// App 进入后台时暂停中转态后台周期轻探省电
    public func handleAppEnteredBackground() {
        isAppActive = false
        cancelDirectUpgradeTask()
    }

    /// Wi-Fi 切蜂窝后 1.8 秒自动补一次 IPv6 探测（覆盖蜂窝 IPv6 晚 1–2 秒就绪场景，通则平滑切上直连）
    private func scheduleCellularIPv6FollowUpProbeIfNeeded() {
        cellularIPv6FollowUpTask?.cancel()
        cellularIPv6FollowUpTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(LunaNetworkPathClassifier.cellularIPv6FollowUpDelayMs))
            guard let self, !Task.isCancelled else { return }
            guard self.hasNetworkPath && self.isOnCellularOnly else { return }
            guard self.activeEndpointKind != .ipv6Direct else { return }
            guard !self.isStreamingConversationActive() else {
                self.pendingRouteEvaluationAfterStream = true
                return
            }
            self.ipv6CircuitBreaker.reset()
            self.ipv6CooldownUntil = nil
            await self.evaluateBestEndpointIfNeeded(reason: "cellular-ipv6-followup", force: true)
        }
    }

    public func stopMonitoring() {
        stopBonjourDiscovery()
        networkDebounceTask?.cancel()
        networkDebounceTask = nil
        cancelDirectUpgradeTask()
        cellularIPv6FollowUpTask?.cancel()
        cellularIPv6FollowUpTask = nil
        hasReceivedInitialPath = false
        guard monitorStarted else { return }
        monitor.cancel()
        monitorStarted = false
    }

    // MARK: - 4.1 Bonjour / mDNS 局域网主动发现（仅已配对电脑 + 有 serverEnvironmentId 锚点 + 真实 Wi-Fi 启动，零提前弹窗 + 防冒充）

    public func startBonjourDiscoveryIfNeeded() {
        guard !bonjourStarted else { return }
        guard hasReceivedInitialPath && isOnWiFi && !isOnCellularOnly && hasNetworkPath else { return }
        // 仅在已配对电脑（绝不用 api.isConfigured，避免仅填 relay/remoteConfig 误触发）且具备 serverEnvironmentId 锚点时才启动 Bonjour
        let api = AppConfigStore.shared.config.api
        let hasPairedComputer = !api.mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || LunaMausBotStore.shared.isConfigured
        let expectedEnv = api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasPairedComputer, !expectedEnv.isEmpty else { return }
        bonjourStarted = true

        for serviceType in LunaBonjourServiceParser.serviceTypes {
            let params = NWParameters()
            params.includePeerToPeer = true
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: params)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                var parsedItems: [(serviceName: String, txt: [String: String])] = []
                for result in results {
                    if case .service(let name, _, _, _) = result.endpoint {
                        var txtDict: [String: String] = [:]
                        if case .bonjour(let txtRecord) = result.metadata {
                            txtDict = txtRecord.dictionary
                        }
                        parsedItems.append((serviceName: name, txt: txtDict))
                    }
                }
                Task { @MainActor [weak self] in
                    await self?.handleBonjourResults(parsedItems, forServiceType: serviceType)
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state {
                    browser.cancel()
                }
            }
            browser.start(queue: bonjourQueue)
            bonjourBrowsers.append(browser)
        }

        // NWBrowser 仅作 2.5s 非阻塞辅助发现窗口，到期后自动收口停止后台常驻监听
        bonjourTimeoutTask?.cancel()
        let windowNs = bonjourDiscoveryWindowNs
        bonjourTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: windowNs)
            guard let self, !Task.isCancelled else { return }
            for browser in self.bonjourBrowsers {
                browser.cancel()
            }
            self.bonjourBrowsers.removeAll()
            self.bonjourStarted = false
        }
    }

    public func stopBonjourDiscovery() {
        bonjourTimeoutTask?.cancel()
        bonjourTimeoutTask = nil
        guard bonjourStarted || !bonjourBrowsers.isEmpty || !bonjourEndpointsByServiceType.isEmpty else { return }
        for browser in bonjourBrowsers {
            browser.cancel()
        }
        bonjourBrowsers.removeAll()
        bonjourEndpointsByServiceType.removeAll()
        discoveredBonjourEndpoints = []
        bonjourStarted = false
    }

    private func handleBonjourResults(
        _ items: [(serviceName: String, txt: [String: String])],
        forServiceType serviceType: String
    ) async {
        guard hasReceivedInitialPath && isOnWiFi && !isOnCellularOnly else { return }
        let expectedEnv = AppConfigStore.shared.config.api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        // 硬门禁：无 serverEnvironmentId 锚点一律拒收 Bonjour 广播，防止公共 Wi-Fi 冒充窃取 Token
        guard !expectedEnv.isEmpty else { return }
        var verifiedSpecs: [LunaPairEndpointSpec] = []
        var seen: Set<String> = []

        for item in items {
            guard let parsed = LunaBonjourServiceParser.parse(
                serviceName: item.serviceName,
                txtRecord: item.txt,
                resolvedHost: nil,
                resolvedPort: nil,
                expectedEnvId: expectedEnv
            ) else { continue }
            guard seen.insert(parsed.endpoint.url.lowercased()).inserted else { continue }

            // 防冒充硬门禁：必须实际探针校验 /.well-known/openmausbot/environment 且 envId 严格一致
            let outcome = await Self.probeEnvironment(endpoint: parsed.endpoint, session: probeSession, timeoutSeconds: 0.8)
            guard LunaHappyEyeballsRacer.isOutcomeAuthorized(outcome, expectedEnvId: expectedEnv) else {
                continue
            }
            verifiedSpecs.append(parsed.endpoint)
        }

        bonjourEndpointsByServiceType[serviceType] = verifiedSpecs
        let combinedSpecs = LunaEndpointListMerger.merge(
            existing: [],
            discovered: bonjourEndpointsByServiceType.values.flatMap { $0 }
        )
        let prevURLs = Set(discoveredBonjourEndpoints.map { $0.url.lowercased() })
        let nextURLs = Set(combinedSpecs.map { $0.url.lowercased() })
        discoveredBonjourEndpoints = combinedSpecs
        guard !combinedSpecs.isEmpty, nextURLs != prevURLs else { return }

        // 将已通过 envId 校验的 Bonjour 端点合入候选列表并触发静默择优
        let discoveredCandidates = combinedSpecs.compactMap { spec -> LunaEndpointCandidate? in
            guard let k = LunaEndpointKind(rawValue: spec.kind.rawValue) else { return nil }
            return LunaEndpointCandidate(kind: k, url: spec.url, priority: spec.priority)
        }
        mergeCapabilitiesEndpoints(discoveredCandidates, triggerEvaluation: true, reason: "bonjour-discovered")
    }

    /// 构造基线端点列表：将已保存的 mausBotEndpoints 与老用户当前非空且非回环的 mausBotURL / store.baseURL 种子化合并，确保原远程托底通道永不丢失
    private func seededBaselineSpecs(api: LunaAPIConfig) -> [LunaPairEndpointSpec] {
        let fallbackFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(api.directConnectCertFingerprint)
        let persistedSpecs: [LunaPairEndpointSpec] = api.mausBotEndpoints.compactMap { cand in
            guard let k = LunaPairEndpointKind(rawValue: cand.kind.rawValue) else { return nil }
            let fp: String? = LunaPairPayloadParser.requiresDirectTLSPinning(urlString: cand.url, kind: k)
                ? (cand.certFingerprint ?? fallbackFP)
                : nil
            return LunaPairEndpointSpec(kind: k, url: cand.url, priority: cand.priority, certFingerprint: fp)
        }
        let baselineURLs = [api.mausBotURL, LunaMausBotStore.shared.baseURL]
            .map { APIClient.trimBaseURL($0) }
            .filter { !$0.isEmpty && !LunaAPIConfig.isLoopbackURL($0) }
        return LunaEndpointListMerger.seededSpecs(existing: persistedSpecs, baselineURLs: baselineURLs)
    }

    /// 接收服务端 `/api/capabilities` 或 `/api/system/direct-connect` 下发的三级直连权威配置（动态跟随随机高位端口与证书指纹）
    public func applyServerDirectConnectCapabilities(
        directConnect: LunaDirectConnectCapability?,
        endpoints incoming: [LunaEndpointCandidate],
        triggerEvaluation: Bool = true,
        reason: String = "capabilities-direct-connect"
    ) {
        if let pingPath = directConnect?.pingPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           pingPath.hasPrefix("/") {
            serverPingPath = pingPath
        }
        let api = AppConfigStore.shared.config.api
        let nextServerId = directConnect?.serverId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nextCertFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(directConnect?.certFingerprint) ?? ""

        let existingSpecs = seededBaselineSpecs(api: api)
        let incomingSpecs: [LunaPairEndpointSpec] = incoming.compactMap { cand in
            guard let k = LunaPairEndpointKind(rawValue: cand.kind.rawValue) else { return nil }
            let resolvedFP: String?
            if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: cand.url, kind: k) {
                resolvedFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(cand.certFingerprint)
                    ?? (nextCertFP.isEmpty ? nil : nextCertFP)
            } else {
                resolvedFP = nil
            }
            return LunaPairEndpointSpec(kind: k, url: cand.url, priority: cand.priority, certFingerprint: resolvedFP)
        }

        let mergedSpecs: [LunaPairEndpointSpec]
        if incomingSpecs.isEmpty {
            mergedSpecs = existingSpecs
        } else {
            mergedSpecs = LunaEndpointListMerger.mergeAuthoritativeServerEndpoints(
                existing: existingSpecs,
                serverEndpoints: incomingSpecs,
                ipv6DirectEnabled: directConnect?.ipv6DirectEnabled
            )
        }
        let mergedCandidates: [LunaEndpointCandidate] = mergedSpecs.compactMap { spec in
            guard let k = LunaEndpointKind(rawValue: spec.kind.rawValue) else { return nil }
            return LunaEndpointCandidate(kind: k, url: spec.url, priority: spec.priority, certFingerprint: spec.certFingerprint)
        }

        // 先刷新内存 TLS 指纹强校验表（确保后续探测与业务请求立刻认新端口与指纹）
        LunaDirectTLSPinningStore.shared.replacePins(from: mergedSpecs)
        let oldIPv6URLs = Set(api.mausBotEndpoints.filter { $0.kind == .ipv6Direct }.map { APIClient.trimBaseURL($0.url).lowercased() })
        let newIPv6URLs = Set(mergedCandidates.filter { $0.kind == .ipv6Direct }.map { APIClient.trimBaseURL($0.url).lowercased() })
        let ipv6EndpointsChanged = (oldIPv6URLs != newIPv6URLs)
        if ipv6EndpointsChanged {
            ipv6CircuitBreaker.reset()
            ipv6CooldownUntil = nil
            lastIPv6ProbeStatus = .untested
        }

        let endpointsChanged = (mergedCandidates != api.mausBotEndpoints)
        let serverIdChanged = !nextServerId.isEmpty && (nextServerId != api.directConnectServerId)
        let fpChanged = !nextCertFP.isEmpty && (nextCertFP != api.directConnectCertFingerprint)
        if endpointsChanged || serverIdChanged || fpChanged {
            AppConfigStore.shared.updateAPI({ cfg in
                if !mergedCandidates.isEmpty {
                    cfg.mausBotEndpoints = mergedCandidates
                }
                if !nextServerId.isEmpty {
                    cfg.directConnectServerId = nextServerId
                }
                if !nextCertFP.isEmpty {
                    cfg.directConnectCertFingerprint = nextCertFP
                }
            }, message: "已更新直连候选通道")
        }

        if triggerEvaluation && (endpointsChanged || serverIdChanged || fpChanged) {
            let evalReason = ipv6EndpointsChanged ? "ipv6-capabilities-refreshed" : reason
            Task { @MainActor [weak self] in
                await self?.evaluateBestEndpointIfNeeded(reason: evalReason, force: ipv6EndpointsChanged)
            }
        }
    }

    /// 合并 `/api/capabilities` 或 Bonjour 动态发现的候选端点（100% 兼容老用户配置，零覆盖 Keychain）
    public func mergeCapabilitiesEndpoints(
        _ incoming: [LunaEndpointCandidate],
        triggerEvaluation: Bool = true,
        reason: String = "capabilities-endpoints"
    ) {
        guard !incoming.isEmpty else { return }
        let api = AppConfigStore.shared.config.api
        let existingSpecs = seededBaselineSpecs(api: api)
        let incomingSpecs: [LunaPairEndpointSpec] = incoming.compactMap { cand in
            guard let k = LunaPairEndpointKind(rawValue: cand.kind.rawValue) else { return nil }
            return LunaPairEndpointSpec(kind: k, url: cand.url, priority: cand.priority, certFingerprint: cand.certFingerprint)
        }
        let mergedSpecs = LunaEndpointListMerger.merge(existing: existingSpecs, discovered: incomingSpecs)
        let mergedCandidates: [LunaEndpointCandidate] = mergedSpecs.compactMap { spec in
            guard let k = LunaEndpointKind(rawValue: spec.kind.rawValue) else { return nil }
            return LunaEndpointCandidate(kind: k, url: spec.url, priority: spec.priority, certFingerprint: spec.certFingerprint)
        }
        LunaDirectTLSPinningStore.shared.replacePins(from: mergedSpecs)
        guard mergedCandidates != api.mausBotEndpoints else { return }
        AppConfigStore.shared.updateAPI({ $0.mausBotEndpoints = mergedCandidates }, message: "已更新直连候选通道")
        if triggerEvaluation {
            Task { @MainActor [weak self] in
                await self?.evaluateBestEndpointIfNeeded(reason: reason)
            }
        }
    }

    /// 三级阶梯竞速（T+0ms LAN 纯 IP 1.0s → T+200ms IPv6 1.5s → T+500ms Relay 4.5s，5G 自动跳过 LAN，IPv6 熔断跳过 L2）
    public func raceEndpoints(
        _ candidates: [LunaPairEndpointSpec],
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        timeoutSeconds: TimeInterval? = nil,
        bypassIPv6CircuitBreaker: Bool = false
    ) async -> LunaEndpointProbeOutcome? {
        guard !candidates.isEmpty else { return nil }
        for cand in candidates where LunaPairPayloadParser.requiresDirectTLSPinning(urlString: cand.url, kind: cand.kind) {
            if let fp = cand.certFingerprint {
                LunaDirectTLSPinningStore.shared.registerPin(urlString: cand.url, fingerprint: fp)
            }
        }
        let netSig = currentNetworkSignature
        let skipIPv6 = bypassIPv6CircuitBreaker ? false : ipv6CircuitBreaker.isOpen(networkSignature: netSig)
        let session = self.probeSession
        let pingPath = self.serverPingPath
        return await LunaHappyEyeballsRacer.raceStaggered(
            candidates: candidates,
            expectedEnvId: expectedEnvId,
            expectedServerId: expectedServerId,
            isOnCellularOnly: self.shouldSkipLANForCurrentNetwork,
            skipIPv6Direct: skipIPv6,
            isVPNOrProxyActive: self.isVPNActive,
            tier1DelayMs: LunaHappyEyeballsRacer.defaultTier1DelayMs,
            tier2DelayMs: LunaHappyEyeballsRacer.defaultTier2DelayMs,
            tier3DelayMs: LunaHappyEyeballsRacer.defaultTier3DelayMs,
            timeoutSeconds: timeoutSeconds,
            onProbeCompleted: { [weak self] outcome in
                guard outcome.endpoint.kind == .ipv6Direct else { return }
                let ok = LunaHappyEyeballsRacer.isOutcomeAuthorized(
                    outcome,
                    expectedEnvId: expectedEnvId,
                    expectedServerId: expectedServerId
                )
                let wasCancelled = Task.isCancelled
                let failureReason: LunaIPv6FailureReason = {
                    if outcome.reachable { return .serverMismatch }
                    if outcome.latencyMs >= 1300 { return .timeout }
                    return .blockedOrUnreachable
                }()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard !wasCancelled else { return }
                    guard self.currentNetworkSignature == netSig else { return }
                    self.ipv6CircuitBreaker.applyProbeOutcome(
                        succeeded: ok,
                        probeNetworkSignature: netSig,
                        currentNetworkSignature: self.currentNetworkSignature
                    )
                    self.ipv6CooldownUntil = self.ipv6CircuitBreaker.openUntil
                    if ok {
                        self.lastIPv6ProbeStatus = .ok(latencyMs: outcome.latencyMs)
                        self.lastIPv6RawErrorCode = nil
                        self.lastIPv6RawErrorDetail = nil
                    } else {
                        self.lastIPv6ProbeStatus = .failed(reason: failureReason)
                        self.lastIPv6RawErrorCode = outcome.errorCode
                        self.lastIPv6RawErrorDetail = outcome.errorDetail
                    }
                }
            }
        ) { cand, timeout in
            await Self.probeEndpoint(
                endpoint: cand,
                pingPath: pingPath,
                expectedEnvId: expectedEnvId,
                expectedServerId: expectedServerId,
                session: session,
                timeoutSeconds: timeout
            )
        }
    }

    /// 零凭据链路探测：优先调用无 Token 的 `GET /api/luna/ping`（先经 TLS SPKI 指纹强校验，再核验 serverId），
    /// 若旧服务端未实现返回 404，或调用方需要校验 `expectedEnvId` 且 `ping` 未带 `envId` 时平滑回退 `/.well-known/openmausbot/environment` 补齐 `envId`。
    private nonisolated static func probeEndpoint(
        endpoint: LunaPairEndpointSpec,
        pingPath: String,
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        session: URLSession,
        timeoutSeconds: TimeInterval
    ) async -> LunaEndpointProbeOutcome {
        let base = APIClient.trimBaseURL(endpoint.url)
        let normalizedPingPath = pingPath.hasPrefix("/") ? pingPath : "/api/luna/ping"
        let start = Date()

        if let pingURL = URL(string: base + normalizedPingPath) {
            var req = URLRequest(url: pingURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeoutSeconds)
            req.httpMethod = "GET"
            req.httpShouldHandleCookies = false
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            // 严禁在链路探测阶段携带任何 Authorization 或 Cookie 凭据
            do {
                let (data, resp) = try await session.data(for: req)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                if let http = resp as? HTTPURLResponse {
                    if (200...299).contains(http.statusCode),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       (obj["ok"] as? Bool) == true {
                        let srvId = (obj["serverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let envId = (obj["envId"] as? String) ?? (obj["id"] as? String)
                        let hostName = (obj["name"] as? String) ?? (obj["host"] as? String)
                        let pingOutcome = LunaEndpointProbeOutcome(
                            endpoint: endpoint,
                            reachable: true,
                            latencyMs: ms,
                            returnedEnvId: envId,
                            returnedServerId: srvId,
                            hostName: hostName
                        )
                        if LunaHappyEyeballsRacer.needsEnvironmentFallback(
                            pingOutcome: pingOutcome,
                            expectedEnvId: expectedEnvId,
                            expectedServerId: expectedServerId
                        ) {
                            let elapsed = Date().timeIntervalSince(start)
                            let remainingTimeout = max(0.5, timeoutSeconds - elapsed)
                            let envOutcome = await probeEnvironment(
                                endpoint: endpoint,
                                session: session,
                                timeoutSeconds: remainingTimeout
                            )
                            return LunaHappyEyeballsRacer.mergePingAndEnvironmentOutcome(
                                ping: pingOutcome,
                                environment: envOutcome
                            )
                        }
                        return pingOutcome
                    }
                    // 原版 OpenMausBot 经代理/中转访问 /api/luna/ping 会返回 403/401/404，统一按策略回退 .well-known
                    if !LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(http.statusCode) {
                        return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms, errorCode: "HTTP_\(http.statusCode)", errorDetail: "HTTP status \(http.statusCode)")
                    }
                }
            } catch {
                // TLS 指纹校验失败 / 超时 / 拒连：直接返回不可达并透传真实底层错误码，绝不降级
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let classified = LunaClientDiagnosticsErrorClassifier.classify(error: error)
                return LunaEndpointProbeOutcome(
                    endpoint: endpoint,
                    reachable: false,
                    latencyMs: ms,
                    errorCode: classified.code,
                    errorDetail: classified.message
                )
            }
        }

        return await probeEnvironment(endpoint: endpoint, session: session, timeoutSeconds: max(0.5, timeoutSeconds - 0.2))
    }

    private nonisolated static func probeEnvironment(
        endpoint: LunaPairEndpointSpec,
        session: URLSession,
        timeoutSeconds: TimeInterval
    ) async -> LunaEndpointProbeOutcome {
        let base = APIClient.trimBaseURL(endpoint.url)
        guard let envURL = URL(string: base + "/.well-known/openmausbot/environment") else {
            return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: Int(timeoutSeconds * 1000))
        }
        let start = Date()
        var req = URLRequest(url: envURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            guard let http = resp as? HTTPURLResponse else {
                return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
            }
            if (200...299).contains(http.statusCode) {
                var envId: String?
                var hostName: String?
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    envId = (obj["id"] as? String) ?? (obj["envId"] as? String) ?? (obj["environmentId"] as? String)
                    hostName = (obj["name"] as? String) ?? (obj["label"] as? String) ?? (obj["host"] as? String)
                }
                return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: true, latencyMs: ms, returnedEnvId: envId, hostName: hostName)
            }
            // 若旧版未实现 .well-known，退回探测 /api/health
            if http.statusCode == 404, let healthURL = URL(string: base + "/api/health") {
                var hReq = URLRequest(url: healthURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: max(0.5, timeoutSeconds - 0.3))
                hReq.httpMethod = "GET"
                hReq.httpShouldHandleCookies = false
                if let (_, hResp) = try? await session.data(for: hReq), let hHttp = hResp as? HTTPURLResponse, (200...404).contains(hHttp.statusCode) {
                    let hMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: true, latencyMs: hMs)
                }
            }
            return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms, errorCode: "HTTP_\(http.statusCode)", errorDetail: "HTTP status \(http.statusCode)")
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            let classified = LunaClientDiagnosticsErrorClassifier.classify(error: error)
            return LunaEndpointProbeOutcome(
                endpoint: endpoint,
                reachable: false,
                latencyMs: ms,
                errorCode: classified.code,
                errorDetail: classified.message
            )
        }
    }

    /// 扫码后并发竞速 + 调用 `POST /api/auth/pair` 用 5 分钟一次性码兑换单设备长期 Bearer Token
    public func raceAndRedeem(
        payload: LunaParsedPairPayload,
        deviceLabel: String = "iPhone · Luna Agent"
    ) async -> Result<LunaRedeemedPairResult, LunaUserFacingError> {
        guard hasNetworkPath else { return .failure(LunaErrorCatalog.error(for: .noInternet)) }
        if payload.isExpired() { return .failure(LunaErrorCatalog.error(for: .expiredQR)) }
        if payload.filteredLoopbackOnly || payload.endpoints.isEmpty {
            return .failure(LunaErrorCatalog.error(for: .differentNetwork))
        }
        guard let pairCode = payload.pairCode, !pairCode.isEmpty else {
            return .failure(LunaErrorCatalog.error(for: .unrecognizedQR))
        }

        let hasOnlyLocal = payload.endpoints.allSatisfy { $0.kind.isLocalNetwork }
        if hasOnlyLocal && isOnCellularOnly {
            return .failure(LunaErrorCatalog.error(for: .differentNetwork))
        }

        let expectedEnv = payload.envId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expectedSrv = payload.serverId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackDirectFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(payload.directConnectCertFingerprint)
        let raceSpecs: [LunaPairEndpointSpec] = payload.endpoints.map { ep in
            if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: ep.url, kind: ep.kind),
               ep.certFingerprint == nil,
               let fallbackDirectFP {
                return LunaPairEndpointSpec(kind: ep.kind, url: ep.url, priority: ep.priority, certFingerprint: fallbackDirectFP)
            }
            return ep
        }
        // 使用分级超时（L1 LAN 1.0s / L2 IPv6 1.5s / L3 公网中转 4.5s）并绕过历史 IPv6 熔断，杜绝 1.2s 硬超时误杀公网中转与首次握手
        guard let winner = await raceEndpoints(
            raceSpecs,
            expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
            expectedServerId: expectedSrv.isEmpty ? nil : expectedSrv,
            timeoutSeconds: nil,
            bypassIPv6CircuitBreaker: true
        ) else {
            return .failure(LunaErrorCatalog.map(hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
        }
        guard LunaHappyEyeballsRacer.isOutcomeAuthorized(
            winner,
            expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
            expectedServerId: expectedSrv.isEmpty ? nil : expectedSrv
        ) else {
            return .failure(LunaErrorCatalog.map(hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
        }

        if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: winner.endpoint.url, kind: winner.endpoint.kind),
           let fp = winner.endpoint.certFingerprint ?? fallbackDirectFP {
            LunaDirectTLSPinningStore.shared.registerPin(urlString: winner.endpoint.url, fingerprint: fp)
        }

        let base = APIClient.trimBaseURL(winner.endpoint.url)
        guard let pairURL = URL(string: base + "/api/auth/pair") else {
            return .failure(LunaErrorCatalog.error(for: .unrecognizedQR))
        }
        do {
            let bodyData = try JSONSerialization.data(withJSONObject: ["code": pairCode, "label": deviceLabel])
            var req = URLRequest(url: pairURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5.0)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.httpBody = bodyData

            let (data, resp) = try await probeSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return .failure(LunaErrorCatalog.error(for: .connectionTimeout))
            }
            if http.statusCode == 400 || http.statusCode == 404 || http.statusCode == 410 {
                return .failure(LunaErrorCatalog.error(for: .expiredQR))
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return .failure(LunaErrorCatalog.error(for: .expiredQR))
            }
            guard (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = (obj["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !token.isEmpty else {
                return .failure(LunaErrorCatalog.map(statusCode: http.statusCode))
            }

            let envDict = obj["environment"] as? [String: Any]
            let redeemedEnvId = ((envDict?["id"] as? String) ?? (envDict?["environmentId"] as? String) ?? (envDict?["envId"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
            if !expectedEnv.isEmpty, let redeemedEnvId, !redeemedEnvId.isEmpty, redeemedEnvId != expectedEnv {
                return .failure(LunaErrorCatalog.error(for: .expiredQR))
            }
            let envId = (redeemedEnvId?.isEmpty == false ? redeemedEnvId : nil) ?? winner.returnedEnvId ?? payload.envId
            let serverId = winner.returnedServerId ?? payload.serverId
            let hostName = (envDict?["name"] as? String) ?? (envDict?["label"] as? String) ?? winner.hostName ?? payload.hostName
            let resolvedKind = LunaEndpointKind(rawValue: winner.endpoint.kind.rawValue) ?? .publicEndpoint
            activeEndpointKind = resolvedKind
            activeNetworkHint = nil
            return .success(LunaRedeemedPairResult(
                endpointURL: base,
                endpointKind: resolvedKind,
                token: token,
                envId: envId,
                serverId: serverId,
                hostName: hostName
            ))
        } catch {
            return .failure(LunaErrorCatalog.map(error: error, hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
        }
    }

    /// 判断当前前台可见会话是否正在流式吐字（严禁检查全团队 trackedActiveTasks，避免后台子 Bot 干活把手机永久拦死在公网中转）
    public func isStreamingConversationActive() -> Bool {
        let maus = LunaMausBotStore.shared
        guard let activeTid = maus.activeThreadIdForSSE, !activeTid.isEmpty else { return false }
        return maus.threadStates[activeTid]?.activeStreamBubble.isActive == true
    }

    /// 流式对话结束后调用：若期间延后过自动升级切流，此时在空闲期无感触发
    public func flushDeferredRouteEvaluationIfIdle() {
        guard pendingRouteEvaluationAfterStream, !isStreamingConversationActive() else { return }
        pendingRouteEvaluationAfterStream = false
        Task { @MainActor [weak self] in
            await self?.evaluateBestEndpointIfNeeded(reason: "post-stream-upgrade", force: true)
        }
    }

    /// 5G 蜂窝下当前为 LAN 时的零等待快切中转方法（立刻恢复可用，后台异步探 IPv6）
    @discardableResult
    public func fastSwitchToRelayIfCellularOnLAN() -> Bool {
        guard isCellularStuckOnLocalEndpoint else { return false }
        let api = AppConfigStore.shared.config.api
        let persistedSpecs = seededBaselineSpecs(api: api)
        let allSpecs = LunaEndpointListMerger.merge(existing: persistedSpecs, discovered: discoveredBonjourEndpoints)
        guard let relaySpec = allSpecs.first(where: { !$0.kind.isDirectChannel }) else { return false }
        let cleanURL = APIClient.trimBaseURL(relaySpec.url)
        guard !cleanURL.isEmpty, cleanURL != APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL) else { return false }
        applySwitchedEndpoint(cleanURL: cleanURL, resolvedKind: LunaEndpointKind(rawValue: relaySpec.kind.rawValue), allSpecs: allSpecs)
        return true
    }

    private func applySwitchedEndpoint(
        cleanURL: String,
        resolvedKind: LunaEndpointKind?,
        allSpecs: [LunaPairEndpointSpec]
    ) {
        activeEndpointKind = resolvedKind
        activeNetworkHint = nil
        let persistedCandidates: [LunaEndpointCandidate] = allSpecs.compactMap { spec in
            guard let k = LunaEndpointKind(rawValue: spec.kind.rawValue) else { return nil }
            return LunaEndpointCandidate(kind: k, url: spec.url, priority: spec.priority, certFingerprint: spec.certFingerprint)
        }
        AppConfigStore.shared.updateAPI({
            if !persistedCandidates.isEmpty {
                $0.mausBotEndpoints = persistedCandidates
            }
            $0.mausBotURL = cleanURL
        }, message: "已自动切换到最优连接通道")
        LunaMausBotStore.shared.applyConfig(baseURL: cleanURL, token: nil)
        LunaClientDiagnosticsBridge.shared.startStreamIfNeeded()
        LunaClientDiagnosticsBridge.shared.schedulePassiveReportIfEnabled(reason: "route-switch")

        // 降级到中转通道时，若本地存在 IPv6 直连候选，静默刷新一次 /api/capabilities 拉取最新裸 IPv6 地址；
        // 由 ServerCapabilitiesStore.applyResult -> applyServerDirectConnectCapabilities 统一合并对比并触发单次复位重评，避免重复探测。
        if let kind = resolvedKind, !kind.isDirectChannel,
           allSpecs.contains(where: { $0.kind == .ipv6Direct }),
           Date().timeIntervalSince(lastRelayCapabilityRefreshAt) >= 15 {
            lastRelayCapabilityRefreshAt = Date()
            Task { @MainActor in
                await ServerCapabilitiesStore.shared.refreshIfNeeded(force: true)
            }
        }
    }

    /// Wi-Fi ↔ 5G 切流或断连自愈：共享同一把 Keychain Bearer Token 无感切换端点
    /// - Parameters:
    ///   - force: 强切开关（跳过节流、流式防打断与滞回门控，仅用于手动重连/强制重测/真实切网等明确场景）
    ///   - bypassThrottle: 仅跳过 2 秒节流窗口，仍完整保留流式防打断保护与滞回门控
    public func evaluateBestEndpointIfNeeded(
        reason: String,
        force: Bool = false,
        bypassThrottle: Bool = false
    ) async {
        if !force && !bypassThrottle, Date().timeIntervalSince(lastRouteEvaluationAt) < 2.0 { return }
        let api = AppConfigStore.shared.config.api
        let persistedSpecs = seededBaselineSpecs(api: api)
        let allSpecs = LunaEndpointListMerger.merge(existing: persistedSpecs, discovered: discoveredBonjourEndpoints)
        guard !allSpecs.isEmpty else { return }
        LunaDirectTLSPinningStore.shared.replacePins(from: allSpecs)
        if hasReceivedInitialPath && isOnWiFi && hasNetworkPath {
            startBonjourDiscoveryIfNeeded()
        }

        let hasOnlyLocal = allSpecs.allSatisfy { $0.kind.isLocalNetwork }
        if !hasNetworkPath {
            activeNetworkHint = "手机现在没有连上网，连上网后会自动恢复。"
            return
        }
        if hasOnlyLocal && isOnCellularOnly {
            activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复；如需外出随时用，请在电脑端开启「外出访问」。"
            return
        }

        // 手动重连、强制重测直连、横幅重试、回前台、网络路径变化或中转态周期恢复时，解除历史 IPv6 熔断并允许重新竞速
        let shouldResetIPv6Breaker = LunaNetworkPathClassifier.shouldResetIPv6CircuitBreaker(forReason: reason)
        if shouldResetIPv6Breaker {
            ipv6CircuitBreaker.reset()
            ipv6CooldownUntil = nil
        }

        // 5G 秒切快路径：当前仍是局域网地址时，零等待先切到已知 Relay 恢复可用，再静默探 IPv6
        let didFastSwitchToRelay = fastSwitchToRelayIfCellularOnLAN()

        // 流式对话中不打断保护：当前连接正常且正在流式输出时，非断连/非强制切流延后到本轮结束后再无感升级
        let isDisconnectRecovery = reason.contains("error")
            || reason == "manualReconnect"
            || reason == "banner-retry"
            || reason == AppSyncTrigger.manualReconnect.rawValue
            || didFastSwitchToRelay
        if !force && !isDisconnectRecovery && LunaMausBotStore.shared.isConnected && isStreamingConversationActive() {
            pendingRouteEvaluationAfterStream = true
            return
        }

        guard allSpecs.count > 1 || force else {
            activeNetworkHint = nil
            if let only = allSpecs.first {
                activeEndpointKind = LunaEndpointKind(rawValue: only.kind.rawValue)
            }
            LunaMausBotStore.shared.wakeSSEIfReconnectingOrStale()
            return
        }
        guard !isProbingRoutes else {
            // 若高优先级事件（切网 / 关 VPN / 回前台 / 强制重测）恰好撞上旧探测在途，排队在当前探测结束后补跑，绝不静默丢弃
            if force || shouldResetIPv6Breaker {
                pendingForcedReevaluationReason = reason
                pendingForcedReevaluationIsForce = pendingForcedReevaluationIsForce || force
            }
            return
        }
        isProbingRoutes = true
        // P0-5：仅当前已断连或断连恢复时才展示切道提示，后台静默择优全程零横幅打扰
        let shouldSurfaceRecovering = !LunaMausBotStore.shared.isConnected || isDisconnectRecovery
        if shouldSurfaceRecovering && !LunaMausBotStore.shared.isWithinDisconnectGracePeriod {
            isActivelyRecoveringRoute = true
        }
        lastRouteEvaluationAt = Date()
        defer {
            isProbingRoutes = false
            isActivelyRecoveringRoute = false
            if let queuedReason = pendingForcedReevaluationReason {
                let queuedForce = pendingForcedReevaluationIsForce
                pendingForcedReevaluationReason = nil
                pendingForcedReevaluationIsForce = false
                Task { @MainActor [weak self] in
                    await self?.evaluateBestEndpointIfNeeded(
                        reason: queuedReason,
                        force: queuedForce,
                        bypassThrottle: true
                    )
                }
            }
        }

        let expectedEnv = api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedSrv = api.directConnectServerId.trimmingCharacters(in: .whitespacesAndNewlines)
        // 若刚通过 5G 秒切落到 Relay，且无未熔断的 IPv6 候选，无需重复探测
        if didFastSwitchToRelay {
            let hasAvailableIPv6 = allSpecs.contains { $0.kind == .ipv6Direct }
                && !ipv6CircuitBreaker.isOpen(networkSignature: currentNetworkSignature)
            if !hasAvailableIPv6 {
                scheduleDirectUpgradeCheckIfNeeded(currentKind: activeEndpointKind, allSpecs: allSpecs)
                return
            }
        }

        if reason == "vpn-state-change" || reason == "network-path-change" {
            LunaNetworkTransport.shared.refreshProbeSession()
        }

        let startGeneration = routeStateGeneration
        if let winner = await raceEndpoints(
            allSpecs,
            expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
            expectedServerId: expectedSrv.isEmpty ? nil : expectedSrv,
            timeoutSeconds: nil,
            bypassIPv6CircuitBreaker: shouldResetIPv6Breaker
        ) {
            // 代数防写回：竞速期间若网络或 VPN 状态再次变化，丢弃过期探针结果，交由 defer 补跑最新一代探测
            guard startGeneration == routeStateGeneration else { return }
            guard LunaHappyEyeballsRacer.isOutcomeAuthorized(
                winner,
                expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
                expectedServerId: expectedSrv.isEmpty ? nil : expectedSrv
            ) else {
                if hasOnlyLocal {
                    activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复。"
                }
                return
            }
            let cleanURL = APIClient.trimBaseURL(winner.endpoint.url)
            let resolvedKind = LunaEndpointKind(rawValue: winner.endpoint.kind.rawValue)
            let currentBase = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
            activeNetworkHint = nil

            if cleanURL == currentBase {
                activeEndpointKind = resolvedKind
                lastBetterCandidateURL = nil
                consecutiveBetterCandidateCount = 0
                pendingRouteEvaluationAfterStream = false
                // P0-3：即使最优端点与当前一致，网络恢复/切网/VPN切换/回前台时也立刻重置连接池并唤醒 SSE
                if reason == "vpn-state-change" || reason == "network-path-change" || reason == AppSyncTrigger.foreground.rawValue || isDisconnectRecovery {
                    if reason == "vpn-state-change" || reason == "network-path-change" {
                        await APIClient.shared.resetConnectionsForRouteSwitch()
                    }
                    if reason == "vpn-state-change" {
                        LunaMausBotStore.shared.stopEventStream()
                        LunaMausBotStore.shared.startEventStreamIfNeeded(forceRestartIfStale: true)
                    } else {
                        LunaMausBotStore.shared.wakeSSEIfReconnectingOrStale()
                    }
                }
                scheduleDirectUpgradeCheckIfNeeded(currentKind: resolvedKind, allSpecs: allSpecs)
                return
            }

            // 再次检查：若竞速期间刚刚开始流式输出且当前连接依然存活，则不打断当前流式，延后切换
            if !force && !isDisconnectRecovery && LunaMausBotStore.shared.isConnected && isStreamingConversationActive() {
                pendingRouteEvaluationAfterStream = true
                return
            }

            // P0-4 滞回保护：当前通道健康且非断连恢复时，IPv6 ↔ Relay 需连续 2 次显著更优才切换
            let currentPairKind = activeEndpointKind.flatMap { LunaPairEndpointKind(rawValue: $0.rawValue) }
                ?? LunaPairPayloadParser.inferEndpointKind(from: currentBase)
            let isCurrentHealthy = LunaMausBotStore.shared.isSSEConnected && LunaMausBotStore.shared.isConnected
            if !force && !isDisconnectRecovery && isCurrentHealthy {
                if lastBetterCandidateURL == cleanURL {
                    consecutiveBetterCandidateCount += 1
                } else {
                    lastBetterCandidateURL = cleanURL
                    consecutiveBetterCandidateCount = 1
                }
                let allowSwitch = LunaRouteHysteresisPolicy.shouldSwitchRoute(
                    currentKind: currentPairKind,
                    currentLatencyMs: LunaMausBotStore.shared.lastLatencyMs,
                    isCurrentHealthy: true,
                    candidateKind: winner.endpoint.kind,
                    candidateLatencyMs: winner.latencyMs,
                    consecutiveBetterCount: consecutiveBetterCandidateCount
                )
                if !allowSwitch {
                    scheduleDirectUpgradeCheckIfNeeded(currentKind: activeEndpointKind, allSpecs: allSpecs)
                    return
                }
            }

            pendingRouteEvaluationAfterStream = false
            lastBetterCandidateURL = nil
            consecutiveBetterCandidateCount = 0
            if !cleanURL.isEmpty {
                applySwitchedEndpoint(cleanURL: cleanURL, resolvedKind: resolvedKind, allSpecs: allSpecs)
            }
            scheduleDirectUpgradeCheckIfNeeded(currentKind: resolvedKind, allSpecs: allSpecs)
        } else {
            // P0-4 兜底：5G 绑 LAN 或开启 VPN 仍绑直连（LAN / IPv6）时，若全部探针超时且存在 Relay 候选，强制回落 Relay，绝不死锁旧直连
            let shouldForceRelayFallback = isCellularStuckOnLocalEndpoint
                || (isVPNActive && resolvedActiveEndpointKind.isDirectChannel)
            if shouldForceRelayFallback,
               let fallbackRelay = allSpecs.first(where: { !$0.kind.isDirectChannel }) {
                let fallbackURL = APIClient.trimBaseURL(fallbackRelay.url)
                if !fallbackURL.isEmpty {
                    let fallbackKind = LunaEndpointKind(rawValue: fallbackRelay.kind.rawValue)
                    applySwitchedEndpoint(
                        cleanURL: fallbackURL,
                        resolvedKind: fallbackKind,
                        allSpecs: allSpecs
                    )
                    scheduleDirectUpgradeCheckIfNeeded(currentKind: fallbackKind, allSpecs: allSpecs)
                    return
                }
            }
            scheduleDirectUpgradeCheckIfNeeded(currentKind: resolvedActiveEndpointKind, allSpecs: allSpecs)
            if hasOnlyLocal {
                activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复。"
            }
        }
    }

    /// 一键强制重测直连：立即清除 IPv6 熔断冷却与历史探测态，强制执行直连优先竞速
    public func forceRetestDirectConnection() async {
        ipv6CircuitBreaker.reset()
        ipv6CooldownUntil = nil
        lastIPv6ProbeStatus = .untested
        lastBetterCandidateURL = nil
        consecutiveBetterCandidateCount = 0
        await evaluateBestEndpointIfNeeded(reason: "force-direct-retest", force: true)
    }

    private func cancelDirectUpgradeTask() {
        directUpgradeTaskToken &+= 1
        directUpgradeTask?.cancel()
        directUpgradeTask = nil
    }

    /// 中转态活跃期间每 60 秒静默探活直连（LAN / IPv6），一旦恢复且延迟更优立刻无感切回直连，不打断正在生成的对话流
    private func scheduleDirectUpgradeCheckIfNeeded(
        currentKind: LunaEndpointKind?,
        allSpecs: [LunaPairEndpointSpec]
    ) {
        let effectiveKind = currentKind ?? resolvedActiveEndpointKind
        guard isAppActive, !effectiveKind.isDirectChannel else {
            cancelDirectUpgradeTask()
            return
        }
        let hasDirectCandidate = allSpecs.contains { spec in
            spec.kind.isDirectChannel && !(isOnCellularOnly && spec.kind.isLocalNetwork)
        }
        guard hasDirectCandidate else {
            cancelDirectUpgradeTask()
            return
        }
        guard directUpgradeTask == nil else { return }
        let probeInterval = LunaNetworkPathClassifier.relayDirectRecoveryProbeIntervalSeconds
        directUpgradeTaskToken &+= 1
        let token = directUpgradeTaskToken
        directUpgradeTask = Task { @MainActor [weak self] in
            defer {
                if self?.directUpgradeTaskToken == token {
                    self?.directUpgradeTask = nil
                }
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(probeInterval))
                guard let self, !Task.isCancelled, self.isAppActive else { return }
                guard self.hasNetworkPath else { continue }
                // 若已经切回直连则自动收口退出
                if self.resolvedActiveEndpointKind.isDirectChannel {
                    return
                }
                // 正在流式输出时不打断，标记待流式结束后升级并等待下一轮
                if self.isStreamingConversationActive() {
                    self.pendingRouteEvaluationAfterStream = true
                    continue
                }
                await self.evaluateBestEndpointIfNeeded(
                    reason: "idle-direct-upgrade",
                    force: false,
                    bypassThrottle: true
                )
                if self.resolvedActiveEndpointKind.isDirectChannel {
                    return
                }
            }
        }
    }

    // MARK: - 5. Mac 端本机 1.5s 自动探测 + 动态签发 v3 一次性配对码 + 轮询配对成功

    /// 1.5 秒内探测本机回环 OpenMausBot（优先 :8799，备选 :3010）
    public func discoverLocalMacServer(timeoutSeconds: TimeInterval = 1.5) async -> (baseURL: String, envId: String?, hostName: String?)? {
        let candidates = ["http://127.0.0.1:8799", "http://127.0.0.1:3010"]
        let session = self.probeSession
        for base in candidates {
            guard let url = URL(string: base + "/api/bots?messages=0&compact=1") else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeoutSeconds)
            req.httpMethod = "GET"
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                var envId: String?
                var hostName: String?
                if let envURL = URL(string: base + "/.well-known/openmausbot/environment"),
                   let (envData, envResp) = try? await session.data(from: envURL),
                   let envHttp = envResp as? HTTPURLResponse,
                   (200...299).contains(envHttp.statusCode),
                   let obj = try? JSONSerialization.jsonObject(with: envData) as? [String: Any] {
                    envId = (obj["id"] as? String) ?? (obj["envId"] as? String) ?? (obj["environmentId"] as? String)
                    hostName = (obj["name"] as? String) ?? (obj["label"] as? String) ?? (obj["host"] as? String)
                }
                return (base, envId, hostName)
            }
        }
        return nil
    }

    /// 当主控机以回环地址（如 `127.0.0.1:8799`）运行时，主动探测本机伴生网关的 `/api/capabilities`，
    /// 以补齐权威三路直连端点（LAN HTTPS / IPv6 HTTPS / 公网中转）与自签证书指纹。
    @discardableResult
    public func probeLocalCompanionCapabilities(
        localBaseURL: String,
        timeoutSeconds: TimeInterval = 1.0
    ) async -> Bool {
        let probeURLs = LunaMacPairingEndpointResolver.localCompanionCapabilityProbeURLs(for: localBaseURL)
        guard !probeURLs.isEmpty else { return false }
        let token = LunaMausBotStore.shared.resolvedToken
        let session = self.probeSession
        for urlString in probeURLs {
            guard let url = URL(string: urlString) else { continue }
            let req = APIClient.makeBearerRequest(
                url: url,
                method: "GET",
                token: token,
                timeout: timeoutSeconds,
                headers: ["Accept": "application/json"]
            )
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let payload = try? APIClient.decoder.decode(LunaServerCapabilitiesPayload.self, from: data) else {
                continue
            }
            let incomingEndpoints = payload.endpoints ?? []
            if !incomingEndpoints.isEmpty || payload.directConnect != nil {
                applyServerDirectConnectCapabilities(
                    directConnect: payload.directConnect,
                    endpoints: incomingEndpoints,
                    triggerEvaluation: false,
                    reason: "local-companion-probe"
                )
                return true
            }
        }
        return false
    }

    /// 分别收集「权威/显式配置的对外端点」与「启发式猜测的本机明文 HTTP 局域网端点」（严禁返回 127.0.0.1）
    private func collectAuthoritativeAndGuessedMacEndpoints(
        port: Int = 8799,
        localScheme: String = "http",
        overrideRemoteURL: String? = nil
    ) -> (authoritative: [LunaEndpointCandidate], guessedLocalHTTP: [LunaEndpointCandidate]) {
        var authoritative: [LunaEndpointCandidate] = []
        var guessedLocalHTTP: [LunaEndpointCandidate] = []
        var seen: Set<String> = []
        let api = AppConfigStore.shared.config.api
        let fallbackDirectFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(api.directConnectCertFingerprint)

        func makeCandidate(kind: LunaEndpointKind, rawURL: String, priority: Int? = nil, certFingerprint: String? = nil) -> LunaEndpointCandidate? {
            let clean = APIClient.trimBaseURL(rawURL)
            guard LunaAPIConfig.isAllowedEndpointURL(clean, kind: kind),
                  seen.insert(clean.lowercased()).inserted else { return nil }
            let resolvedFP: String?
            let pairKind = LunaPairEndpointKind(rawValue: kind.rawValue) ?? .publicEndpoint
            if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: clean, kind: pairKind) {
                resolvedFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(certFingerprint) ?? fallbackDirectFP
            } else {
                resolvedFP = nil
            }
            return LunaEndpointCandidate(kind: kind, url: clean, priority: priority ?? kind.defaultPriority, certFingerprint: resolvedFP)
        }

        // 1. 优先合入服务端权威下发的三级端点（含 Caddy 高位端口 LAN/IPv6 自签 HTTPS 指纹与公网中转 HTTPS）
        for existing in api.mausBotEndpoints {
            if let cand = makeCandidate(
                kind: existing.kind,
                rawURL: existing.url,
                priority: existing.priority,
                certFingerprint: existing.certFingerprint
            ) {
                authoritative.append(cand)
            }
        }

        // 2. 合并已配置的远程/自定义 HTTPS 通道（Tailscale / Tunnel / Public / 直连 HTTPS）
        let remotePool = [overrideRemoteURL, AppConfigStore.shared.mausBotURL, LunaMausBotStore.shared.baseURL]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !LunaAPIConfig.isLoopbackURL($0) }
        for raw in remotePool {
            let clean = LunaAPIConfig.normalizedHTTPURL(raw)
            let inferred = LunaPairPayloadParser.inferEndpointKind(from: clean)
            let kind = LunaEndpointKind(rawValue: inferred.rawValue) ?? .publicEndpoint
            let fp = LunaPairPayloadParser.requiresDirectTLSPinning(urlString: clean, kind: inferred) ? fallbackDirectFP : nil
            if let cand = makeCandidate(kind: kind, rawURL: clean, certFingerprint: fp) {
                authoritative.append(cand)
            }
        }

        // 3. 仅当本机入口为 HTTP 协议时，才枚举活跃 Wi-Fi / 以太网 IPv4 与 Bonjour .local（后续须经可达性校验才允许入码）
        if localScheme.lowercased() == "http" {
            let hasHTTPSLanDirect = authoritative.contains { $0.kind == .lan && $0.url.lowercased().hasPrefix("https://") }
            let lanPriority = hasHTTPSLanDirect ? 18 : 10
            let bonjourPriority = hasHTTPSLanDirect ? 22 : 20

            var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
            if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
                defer { freeifaddrs(ifaddrPtr) }
                var cursor: UnsafeMutablePointer<ifaddrs>? = first
                while let ptr = cursor {
                    let flags = Int32(ptr.pointee.ifa_flags)
                    let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
                    if isUp, let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                        let iface = String(cString: ptr.pointee.ifa_name)
                        if iface.hasPrefix("en") {
                            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                                let ip = String(cString: hostBuf)
                                if LunaAPIConfig.isLocalNetworkHost(ip),
                                   let cand = makeCandidate(kind: .lan, rawURL: "http://\(ip):\(port)", priority: lanPriority) {
                                    guessedLocalHTTP.append(cand)
                                }
                            }
                        }
                    }
                    cursor = ptr.pointee.ifa_next
                }
            }

            #if os(macOS)
            let localHost = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !localHost.isEmpty {
                let bonjourHost = localHost.lowercased().hasSuffix(".local") ? localHost : "\(localHost).local"
                if let cand = makeCandidate(kind: .bonjour, rawURL: "http://\(bonjourHost):\(port)", priority: bonjourPriority) {
                    guessedLocalHTTP.append(cand)
                }
            }
            #endif
        }

        return (
            authoritative.sorted { $0.priority < $1.priority },
            guessedLocalHTTP.sorted { $0.priority < $1.priority }
        )
    }

    /// 并发极速校验启发式猜测的本机明文 HTTP 局域网端点是否真实监听可达，剔除仅绑定 127.0.0.1 导致的拒连死地址
    private func probeReachableGuessedLocalHTTPURLs(
        _ candidates: [LunaEndpointCandidate],
        timeoutSeconds: TimeInterval = 0.8
    ) async -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        let session = self.probeSession
        return await withTaskGroup(of: String?.self, returning: Set<String>.self) { group in
            for cand in candidates {
                let cleanBase = APIClient.trimBaseURL(cand.url)
                group.addTask {
                    guard let envURL = URL(string: cleanBase + "/.well-known/openmausbot/environment") else {
                        return nil
                    }
                    var req = URLRequest(url: envURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeoutSeconds)
                    req.httpMethod = "GET"
                    req.httpShouldHandleCookies = false
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    if let (_, resp) = try? await session.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode) {
                        return cleanBase
                    }
                    return nil
                }
            }
            var reachable: Set<String> = []
            for await hit in group {
                if let hit {
                    reachable.insert(hit)
                }
            }
            return reachable
        }
    }

    /// 枚举本机活跃非回环局域网 IPv4 + `.local` + 已配置远程 HTTPS / 直连自签证书端点（严禁返回 127.0.0.1，完整保留直连 certFingerprint）
    public func detectReachableMacEndpoints(
        port: Int = 8799,
        localScheme: String = "http",
        overrideRemoteURL: String? = nil
    ) -> [LunaEndpointCandidate] {
        let split = collectAuthoritativeAndGuessedMacEndpoints(
            port: port,
            localScheme: localScheme,
            overrideRemoteURL: overrideRemoteURL
        )
        return (split.authoritative + split.guessedLocalHTTP).sorted { $0.priority < $1.priority }
    }

    /// 电脑端调用本机 `/api/auth/pairing` 铸造 5 分钟一次性 v3 配对二维码（零长期主 Token 上码，完整携带三级端点与直连自签指纹）
    public func mintLocalV3PairingTicket(
        localBaseURL: String = "http://127.0.0.1:8799",
        overrideRemoteURL: String? = nil,
        includeExtra: Bool = true
    ) async -> LunaLocalPairingTicket? {
        lastPairingMintFailureHint = nil
        let base = APIClient.trimBaseURL(localBaseURL)
        // 若尚未拉取到服务端权威三路端点（如刚启动 Mac 端、刚切回本机或本机仅连 127.0.0.1:8799），先静默补拉 capabilities 与本机伴生网关
        if AppConfigStore.shared.config.api.mausBotEndpoints.isEmpty {
            if LunaMausBotStore.shared.isConfigured {
                await ServerCapabilitiesStore.shared.refreshIfNeeded(force: false)
            }
            if AppConfigStore.shared.config.api.mausBotEndpoints.isEmpty {
                await probeLocalCompanionCapabilities(localBaseURL: base, timeoutSeconds: 1.0)
            }
        }
        guard let pairingURL = URL(string: base + "/api/auth/pairing") else { return nil }
        let parsedBase = URL(string: base)
        let localScheme = parsedBase?.scheme?.lowercased() ?? "http"
        let port = parsedBase?.port ?? (localScheme == "https" ? 443 : 8799)

        let split = collectAuthoritativeAndGuessedMacEndpoints(
            port: port,
            localScheme: localScheme,
            overrideRemoteURL: overrideRemoteURL
        )
        let reachableGuessedURLs = await probeReachableGuessedLocalHTTPURLs(split.guessedLocalHTTP, timeoutSeconds: 0.8)
        let apiCfg = AppConfigStore.shared.config.api
        let directCertFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(apiCfg.directConnectCertFingerprint)

        var authSpecs: [LunaPairEndpointSpec] = split.authoritative.compactMap { ep in
            guard let k = LunaPairEndpointKind(rawValue: ep.kind.rawValue) else { return nil }
            let fp = LunaPairPayloadParser.requiresDirectTLSPinning(urlString: ep.url, kind: k)
                ? (ep.certFingerprint ?? directCertFP)
                : nil
            return LunaPairEndpointSpec(kind: k, url: ep.url, priority: ep.priority, certFingerprint: fp)
        }
        if let relaySpec = await ensurePublicRelayTunnelEndpointIfNeeded(localBaseURL: base, existingAuthoritative: split.authoritative) {
            authSpecs.append(relaySpec)
        }
        let guessedSpecs: [LunaPairEndpointSpec] = split.guessedLocalHTTP.compactMap { ep in
            guard let k = LunaPairEndpointKind(rawValue: ep.kind.rawValue) else { return nil }
            return LunaPairEndpointSpec(kind: k, url: ep.url, priority: ep.priority, certFingerprint: nil)
        }
        let specs = LunaMacPairingEndpointResolver.resolvePublishableEndpoints(
            authoritative: authSpecs,
            guessedLocalHTTP: guessedSpecs,
            reachableGuessedURLs: reachableGuessedURLs
        )
        guard !specs.isEmpty else {
            lastPairingMintFailureHint = "这台电脑目前只允许本机访问，未检测到可供其他设备连接的局域网或远程入口。请展开「高级连接」填入访问地址，或先开启直连网关后再试。"
            return nil
        }
        let endpoints: [LunaEndpointCandidate] = specs.compactMap { spec in
            guard let kind = LunaEndpointKind(rawValue: spec.kind.rawValue) else { return nil }
            return LunaEndpointCandidate(kind: kind, url: spec.url, priority: spec.priority, certFingerprint: spec.certFingerprint)
        }

        let token = LunaMausBotStore.shared.resolvedToken
        var req = APIClient.makeBearerRequest(url: pairingURL, method: "POST", token: token, timeout: 3.0, headers: ["Content-Type": "application/json", "Accept": "application/json"])
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "label": "Luna Agent Mobile",
            "scopes": ["admin", "client"],
            "ttlMs": 300_000
        ])

        do {
            let (data, resp) = try await probeSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let pairingId = (obj["id"] as? String) ?? UUID().uuidString
            let credential = ((obj["credential"] as? String) ?? (obj["code"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sixDigit = ((obj["code"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !credential.isEmpty else { return nil }

            let expiresAt: Date
            if let expStr = obj["expiresAt"] as? String {
                expiresAt = LunaFormatters.parseISO(expStr) ?? Date().addingTimeInterval(300)
            } else if let expMs = obj["expiresAt"] as? Double {
                expiresAt = Date(timeIntervalSince1970: expMs > 10_000_000_000 ? expMs / 1000.0 : expMs)
            } else {
                expiresAt = Date().addingTimeInterval(300)
            }

            var envId: String? = apiCfg.serverEnvironmentId.isEmpty ? nil : apiCfg.serverEnvironmentId
            let serverId: String? = apiCfg.directConnectServerId.isEmpty ? nil : apiCfg.directConnectServerId
            var hostName = URL(string: base)?.host ?? "远程主机"
            #if os(macOS)
            if LunaAPIConfig.isLoopbackURL(base), let localized = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines), !localized.isEmpty {
                hostName = localized
            }
            #endif
            if let envURL = URL(string: base + "/.well-known/openmausbot/environment"),
               let (envData, envResp) = try? await probeSession.data(from: envURL),
               let envHttp = envResp as? HTTPURLResponse, (200...299).contains(envHttp.statusCode),
               let envObj = try? JSONSerialization.jsonObject(with: envData) as? [String: Any] {
                if let id = (envObj["id"] as? String) ?? (envObj["envId"] as? String) ?? (envObj["environmentId"] as? String), !id.isEmpty { envId = id }
                if let name = (envObj["name"] as? String) ?? (envObj["label"] as? String), !name.isEmpty { hostName = name }
            }

            let e2ee = LunaE2EEIdentityStore.shared
            let cfg = AppConfigStore.shared
            guard let qrURL = LunaPairPayloadParser.buildV3PairURL(
                pairCode: credential,
                expiresAtEpochSeconds: expiresAt.timeIntervalSince1970,
                envId: envId,
                serverId: serverId,
                directConnectCertFingerprint: directCertFP,
                hostName: hostName,
                endpoints: specs,
                e2eePubKey: e2ee.localPublicKeyBase64,
                e2eeRoomId: e2ee.loadOrCreateRelayRoomID(),
                relayBaseURL: includeExtra ? cfg.relayBaseURL : nil,
                remoteConfigURL: includeExtra ? cfg.remoteConfigURL : nil,
                knowledgeDirs: includeExtra ? cfg.knowledgeDirs : [],
                projectDirs: includeExtra ? cfg.projectDirs : []
            ) else { return nil }

            return LunaLocalPairingTicket(
                pairingId: pairingId,
                pairCode: credential,
                sixDigitCode: sixDigit,
                expiresAt: expiresAt,
                qrURL: qrURL,
                envId: envId,
                hostName: hostName,
                endpoints: endpoints,
                e2eeFingerprint: e2ee.localFingerprint
            )
        } catch {
            return nil
        }
    }

    /// 返回当前已合并的 LAN / IPv6 / Relay 候选端点（供双端实时联调通道 `probe_all` 并发探测使用）
    public func currentDiagnosticSpecs() -> [LunaPairEndpointSpec] {
        let api = AppConfigStore.shared.config.api
        let persistedSpecs = seededBaselineSpecs(api: api)
        var merged = LunaEndpointListMerger.merge(existing: persistedSpecs, discovered: discoveredBonjourEndpoints)
        let currentBase = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        if !currentBase.isEmpty && !merged.contains(where: { APIClient.trimBaseURL($0.url).caseInsensitiveCompare(currentBase) == .orderedSame }) {
            let inferred = LunaPairPayloadParser.inferEndpointKind(from: currentBase)
            merged.append(LunaPairEndpointSpec(kind: inferred, url: currentBase, priority: inferred.defaultPriority))
        }
        return merged
    }

    /// 轮询检查某个一次性 pairingId 是否已被手机端兑换成功
    /// 优先查 `/api/auth/pairing/:id`，若原版 OpenMausBot 返回 404 则回退查 `GET /api/auth/pairing` 列表确认该 pairingId 已被核销。
    public func checkLocalPairingRedeemed(localBaseURL: String = "http://127.0.0.1:8799", pairingId: String) async -> Bool {
        let base = APIClient.trimBaseURL(localBaseURL)
        let token = LunaMausBotStore.shared.resolvedToken
        if let url = URL(string: base + "/api/auth/pairing/\(pairingId)") {
            let req = APIClient.makeBearerRequest(url: url, method: "GET", token: token, timeout: 1.5)
            if let (data, resp) = try? await probeSession.data(for: req),
               let http = resp as? HTTPURLResponse {
                if (200...299).contains(http.statusCode),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let status = (obj["status"] as? String)?.lowercased(),
                       ["redeemed", "paired", "used", "completed", "consumed"].contains(status) {
                        return true
                    }
                    if (obj["redeemed"] as? Bool) == true || (obj["used"] as? Bool) == true || obj["redeemedAt"] != nil {
                        return true
                    }
                    return false
                }
                // 非 404（如网络故障/401/5xx）不误判为已配对
                if http.statusCode != 404 {
                    return false
                }
            }
        }
        guard let listURL = URL(string: base + "/api/auth/pairing") else { return false }
        let listReq = APIClient.makeBearerRequest(url: listURL, method: "GET", token: token, timeout: 1.5)
        guard let (listData, listResp) = try? await probeSession.data(for: listReq),
              let listHttp = listResp as? HTTPURLResponse,
              (200...299).contains(listHttp.statusCode),
              let listObj = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
              let pairings = listObj["pairings"] as? [[String: Any]] else {
            return false
        }
        return !pairings.contains { ($0["id"] as? String) == pairingId }
    }
}

// MARK: - 6. 双端实时联调通道（网络诊断快照上报 + 远程 `probe_all` 指令接收；开源默认关闭，绝不传任何聊天内容）

@MainActor
@Observable
public final class LunaClientDiagnosticsBridge {
    public static let shared = LunaClientDiagnosticsBridge()

    private static let enabledKey = "luna.remoteDiagnostics.enabled.v1"
    private static let deviceIdKey = "luna.remoteDiagnostics.deviceId.v1"

    public var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                startStreamIfNeeded()
                schedulePassiveReportIfEnabled(reason: "enabled", immediate: true)
            } else {
                stopStream()
            }
        }
    }

    public private(set) var isStreamConnected: Bool = false
    public private(set) var lastReportAt: Date? = nil
    public private(set) var lastCommandSummary: String? = nil

    public let deviceId: String

    @ObservationIgnored private var streamTask: Task<Void, Never>? = nil
    @ObservationIgnored private var passiveReportTask: Task<Void, Never>? = nil
    @ObservationIgnored private var lastPassiveReportAt: Date = .distantPast
    @ObservationIgnored private var lastFullProbeReportAt: Date = .distantPast
    @ObservationIgnored private var streamGeneration: UInt64 = 0
    #if canImport(MetricKit)
    @ObservationIgnored private var metricKitSubscriber: LunaMetricKitCrashSubscriber? = nil
    #endif

    private init() {
        let defaults = UserDefaults.standard
        // 开源默认关闭，仅用户主动在「设置 → 高级」开启后才工作
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        if let existing = defaults.string(forKey: Self.deviceIdKey), !existing.isEmpty {
            self.deviceId = existing
        } else {
            let fresh = UUID().uuidString.lowercased()
            defaults.set(fresh, forKey: Self.deviceIdKey)
            self.deviceId = fresh
        }
    }

    public var currentPlatform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    public var currentAppBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "0"
    }

    public var currentNetworkType: String {
        let router = LunaEndpointRouter.shared
        guard router.hasNetworkPath else { return "unknown" }
        if router.isOnWiredEthernet { return "wired" }
        if router.isOnWiFi { return "wifi" }
        if router.isOnCellularOnly { return "cellular" }
        return "unknown"
    }

    public func startIfEnabled() {
        startCrashSubscriberIfNeeded()
        guard isEnabled else { return }
        startStreamIfNeeded()
        schedulePassiveReportIfEnabled(reason: "cold-start")
    }

    public func startCrashSubscriberIfNeeded() {
        #if canImport(MetricKit)
        guard metricKitSubscriber == nil else { return }
        let subscriber = LunaMetricKitCrashSubscriber { [weak self] crashPayloads in
            Task { @MainActor [weak self] in
                await self?.uploadCrashPayloads(crashPayloads)
            }
        }
        MXMetricManager.shared.add(subscriber)
        metricKitSubscriber = subscriber
        #endif
    }

    private func uploadCrashPayloads(_ diagnosticJSONs: [Data]) async {
        guard !diagnosticJSONs.isEmpty else { return }
        let store = LunaMausBotStore.shared
        guard store.isConfigured else { return }
        let baseURL = store.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let token = store.resolvedToken
        guard !baseURL.isEmpty,
              let crashURL = URL(string: baseURL + "/api/client-diagnostics/crash"),
              APIClient.isSecureBearerDestination(crashURL) else { return }

        let envelope: [String: Any] = [
            "deviceId": deviceId,
            "platform": currentPlatform,
            "appBuild": currentAppBuild,
            "timestamp": LunaClientDiagnosticsTimestamp.isoNow(),
            "payloadCount": diagnosticJSONs.count,
            "payloads": diagnosticJSONs.compactMap { try? JSONSerialization.jsonObject(with: $0) }
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        let req = APIClient.makeBearerRequest(
            url: crashURL,
            method: "POST",
            token: token,
            timeout: 8.0,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body
        )
        _ = try? await APIClient.shared.data(for: req)
    }

    public func resumeIfEnabled() {
        guard isEnabled else { return }
        startStreamIfNeeded(forceRestart: true)
        schedulePassiveReportIfEnabled(reason: "foreground")
    }

    public func stopStreamForBackground() {
        stopStream()
    }

    public func schedulePassiveReportIfEnabled(reason: String, immediate: Bool = false) {
        guard isEnabled else { return }
        guard LunaMausBotStore.shared.isConfigured else { return }
        let now = Date()
        if !immediate && now.timeIntervalSince(lastPassiveReportAt) < 5.0 { return }
        passiveReportTask?.cancel()
        passiveReportTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(800))
            }
            guard let self, !Task.isCancelled, self.isEnabled else { return }
            let reportNow = Date()
            self.lastPassiveReportAt = reportNow
            let isIPv6Failed: Bool = {
                if case .failed = LunaEndpointRouter.shared.lastIPv6ProbeStatus { return true }
                return false
            }()
            let runFullProbes = LunaClientDiagnosticsErrorClassifier.shouldRunPassiveFullProbes(
                reason: reason,
                isIPv6Failed: isIPv6Failed,
                lastFullProbeAt: self.lastFullProbeReportAt,
                now: reportNow
            )
            await self.sendDiagnosticReport(commandId: nil, runFullProbes: runFullProbes)
        }
    }

    private func stopStream() {
        streamGeneration &+= 1
        streamTask?.cancel()
        streamTask = nil
        passiveReportTask?.cancel()
        passiveReportTask = nil
        isStreamConnected = false
    }

    public func startStreamIfNeeded(forceRestart: Bool = false) {
        guard isEnabled else { return }
        guard LunaMausBotStore.shared.isConfigured else { return }
        if streamTask != nil {
            if forceRestart { stopStream() } else { return }
        }
        streamGeneration &+= 1
        let myGen = streamGeneration
        let devId = self.deviceId

        streamTask = Task.detached(priority: .utility) { [weak self] in
            var backoffSec: Double = 2.0
            while !Task.isCancelled {
                let creds: (enabled: Bool, baseURL: String, token: String)? = await MainActor.run { [weak self] in
                    guard let self, self.isEnabled, self.streamGeneration == myGen else { return nil }
                    let maus = LunaMausBotStore.shared
                    guard maus.isConfigured else { return (true, "", "") }
                    return (true, maus.baseURL, maus.resolvedToken)
                }
                guard let creds, creds.enabled else { break }
                let cleanBase = APIClient.trimBaseURL(creds.baseURL)
                guard !cleanBase.isEmpty else {
                    try? await Task.sleep(for: .seconds(5))
                    continue
                }
                let encodedId = devId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? devId
                let path = "/api/client-diagnostics/commands/stream?deviceId=\(encodedId)"
                do {
                    let (bytes, http) = try await APIClient.shared.openSSEStream(
                        baseURL: cleanBase,
                        token: creds.token,
                        path: path
                    )
                    guard !Task.isCancelled else { break }
                    guard (200...299).contains(http.statusCode) else {
                        await MainActor.run { [weak self] in
                            if self?.streamGeneration == myGen { self?.isStreamConnected = false }
                        }
                        try? await Task.sleep(for: .seconds(backoffSec))
                        backoffSec = min(backoffSec * 1.8, 30.0)
                        continue
                    }

                    backoffSec = 2.0
                    await MainActor.run { [weak self] in
                        if self?.streamGeneration == myGen { self?.isStreamConnected = true }
                    }

                    var parser = LunaClientDiagnosticsSSEParser()
                    for try await line in bytes.lines {
                        guard !Task.isCancelled else { break }
                        if let cmd = parser.feedLine(line) {
                            await self?.handleRemoteCommand(cmd)
                        }
                    }
                    if let tailCmd = parser.flushEvent() {
                        await self?.handleRemoteCommand(tailCmd)
                    }
                } catch {
                    LunaLog.network.debug("remoteCommand reconnect ignored error: \(error.localizedDescription, privacy: .public)")
                }

                await MainActor.run { [weak self] in
                    if self?.streamGeneration == myGen { self?.isStreamConnected = false }
                }
                guard !Task.isCancelled else { break }
                try? await Task.sleep(for: .seconds(backoffSec))
                backoffSec = min(backoffSec * 1.8, 30.0)
            }
        }
    }

    private func handleRemoteCommand(_ command: LunaClientDiagnosticCommand) async {
        let action = command.action.lowercased()
        guard action == "probe_all" else { return }
        let stillEnabled = await MainActor.run { self.isEnabled }
        guard stillEnabled else { return }
        await MainActor.run {
            self.lastCommandSummary = "收到三路自测指令，正在探测…"
        }
        await sendDiagnosticReport(commandId: command.commandId.isEmpty ? nil : command.commandId, runFullProbes: true)
    }

    /// 执行网络诊断上报（`runFullProbes == true` 时并发探测 LAN / IPv6 / Relay 并记录 DNS IP、耗时与精确错误码）
    public func sendDiagnosticReport(commandId: String?, runFullProbes: Bool) async {
        let snapshot: (enabled: Bool, baseURL: String, token: String, specs: [LunaPairEndpointSpec], activeRoute: String, latencyMs: Int?, vpnActive: Bool, networkType: String, lastIPv6Status: LunaIPv6ProbeStatus, lastIPv6RawErrorCode: String?, lastIPv6RawErrorDetail: String?) = await MainActor.run {
            let maus = LunaMausBotStore.shared
            let router = LunaEndpointRouter.shared
            return (
                self.isEnabled,
                APIClient.trimBaseURL(maus.baseURL),
                maus.resolvedToken,
                router.currentDiagnosticSpecs(),
                LunaClientDiagnosticsErrorClassifier.routeLabel(for: router.resolvedActiveEndpointKind.rawValue),
                maus.lastLatencyMs,
                router.isVPNActive,
                self.currentNetworkType,
                router.lastIPv6ProbeStatus,
                router.lastIPv6RawErrorCode,
                router.lastIPv6RawErrorDetail
            )
        }
        guard snapshot.enabled, !snapshot.baseURL.isEmpty else { return }

        let probes: [LunaClientDiagnosticProbe]
        if runFullProbes {
            await MainActor.run { self.lastFullProbeReportAt = Date() }
            probes = await Self.probeAllCandidates(specs: snapshot.specs)
        } else {
            probes = []
        }

        let ipv6Probe = probes.first(where: { $0.route == "ipv6_direct" })
        let ipv6Resolved = ipv6Probe?.resolvedIp
        let fallbackReasonRaw: String? = {
            switch snapshot.lastIPv6Status {
            case .ok, .untested: return nil
            case .failed(let reason): return reason.rawValue
            }
        }()
        let ipv6Error = LunaClientDiagnosticsErrorClassifier.formatIPv6DiagnosticError(
            probe: ipv6Probe,
            fallbackReasonRaw: fallbackReasonRaw,
            rawErrorCode: snapshot.lastIPv6RawErrorCode,
            rawErrorDetail: snapshot.lastIPv6RawErrorDetail
        )

        let report = LunaClientDiagnosticsReport(
            deviceId: deviceId,
            platform: currentPlatform,
            appBuild: currentAppBuild,
            networkType: snapshot.networkType,
            vpnActive: snapshot.vpnActive,
            activeRoute: snapshot.activeRoute,
            latencyMs: snapshot.latencyMs,
            ipv6Resolved: ipv6Resolved,
            ipv6Error: ipv6Error,
            commandId: commandId,
            timestamp: LunaClientDiagnosticsTimestamp.isoNow(),
            probes: probes
        )

        guard let reportURL = URL(string: snapshot.baseURL + "/api/client-diagnostics/report"),
              APIClient.isSecureBearerDestination(reportURL),
              let body = try? JSONEncoder().encode(report) else { return }

        let req = APIClient.makeBearerRequest(
            url: reportURL,
            method: "POST",
            token: snapshot.token,
            timeout: 8.0,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body
        )
        if let (_, resp) = try? await APIClient.shared.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            await MainActor.run {
                self.lastReportAt = Date()
                if runFullProbes {
                    let okCount = probes.filter(\.ok).count
                    self.lastCommandSummary = "已完成三路自测（\(okCount)/\(probes.count) 通道可用）并回传"
                }
            }
        }
    }

    private nonisolated static func probeAllCandidates(
        specs: [LunaPairEndpointSpec]
    ) async -> [LunaClientDiagnosticProbe] {
        guard !specs.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, LunaClientDiagnosticProbe).self) { group in
            for (idx, spec) in specs.enumerated() {
                group.addTask {
                    let probe = await probeSingleCandidate(spec: spec)
                    return (idx, probe)
                }
            }
            var collected: [(Int, LunaClientDiagnosticProbe)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private nonisolated static func probeSingleCandidate(
        spec: LunaPairEndpointSpec
    ) async -> LunaClientDiagnosticProbe {
        let route = LunaClientDiagnosticsErrorClassifier.routeLabel(for: spec.kind.rawValue)
        let cleanBase = APIClient.trimBaseURL(spec.url)
        guard let baseURL = URL(string: cleanBase), let host = baseURL.host else {
            return LunaClientDiagnosticProbe(
                route: route,
                target: cleanBase,
                ok: false,
                errorCode: "INVALID_URL",
                error: "invalid endpoint url"
            )
        }

        let preferIPv6 = (route == "ipv6_direct")
        let dns = await Task.detached(priority: .utility) {
            LunaClientDiagnosticsDNSResolver.resolveBlocking(host: host, preferIPv6: preferIPv6)
        }.value

        guard let pingURL = URL(string: cleanBase + "/api/luna/ping") else {
            return LunaClientDiagnosticProbe(
                route: route,
                target: cleanBase,
                ok: false,
                dnsMs: dns.dnsMs,
                resolvedIp: dns.resolvedIp,
                errorCode: "INVALID_PING_URL",
                error: "invalid ping url"
            )
        }

        let session = LunaNetworkTransport.shared.probeSession
        let start = Date()
        var req = URLRequest(url: pingURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (_, resp) = try await session.data(for: req)
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            if let http = resp as? HTTPURLResponse {
                let ok = (200...299).contains(http.statusCode)
                return LunaClientDiagnosticProbe(
                    route: route,
                    target: cleanBase,
                    ok: ok,
                    latencyMs: latencyMs,
                    dnsMs: dns.dnsMs,
                    statusCode: http.statusCode,
                    resolvedIp: dns.resolvedIp,
                    errorCode: ok ? nil : "HTTP_\(http.statusCode)",
                    error: ok ? nil : "HTTP status \(http.statusCode)"
                )
            }
            return LunaClientDiagnosticProbe(
                route: route,
                target: cleanBase,
                ok: false,
                latencyMs: latencyMs,
                dnsMs: dns.dnsMs,
                resolvedIp: dns.resolvedIp,
                errorCode: "INVALID_RESPONSE",
                error: "non-HTTP response"
            )
        } catch {
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            let classified = LunaClientDiagnosticsErrorClassifier.classify(error: error)
            return LunaClientDiagnosticProbe(
                route: route,
                target: cleanBase,
                ok: false,
                latencyMs: latencyMs,
                dnsMs: dns.dnsMs,
                resolvedIp: dns.resolvedIp,
                errorCode: dns.errorCode ?? classified.code,
                error: dns.error ?? classified.message
            )
        }
    }
}

#if canImport(MetricKit)
/// 苹果官方 MetricKit 崩溃与卡顿诊断订阅器：仅提取 crashDiagnostics 与 hangDiagnostics 堆栈，不含任何用户聊天内容。
private final class LunaMetricKitCrashSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private let onDiagnosticPayloads: @Sendable ([Data]) -> Void

    init(onDiagnosticPayloads: @escaping @Sendable ([Data]) -> Void) {
        self.onDiagnosticPayloads = onDiagnosticPayloads
        super.init()
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var collected: [Data] = []
        for payload in payloads {
            let hasCrash = !(payload.crashDiagnostics?.isEmpty ?? true)
            let hasHang = !(payload.hangDiagnostics?.isEmpty ?? true)
            guard hasCrash || hasHang else { continue }
            collected.append(payload.jsonRepresentation())
        }
        if !collected.isEmpty {
            onDiagnosticPayloads(collected)
        }
    }
}
#endif
