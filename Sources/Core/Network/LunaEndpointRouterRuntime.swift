import Foundation
import Network
import Observation
#if canImport(Darwin)
import Darwin
#endif

// MARK: - 4. LunaEndpointRouter（双通道竞速兑换 + NWPathMonitor 无感切流 + Mac 本机自动探测）

public struct LunaRedeemedPairResult: Sendable {
    public let endpointURL: String
    public let endpointKind: LunaEndpointKind
    public let token: String
    public let envId: String?
    public let hostName: String?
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
    public private(set) var isOnCellularOnly: Bool = false
    public private(set) var hasNetworkPath: Bool = true
    public private(set) var activeNetworkHint: String? = nil
    public private(set) var isSwitchingRoute: Bool = false
    public private(set) var discoveredBonjourEndpoints: [LunaPairEndpointSpec] = []

    /// 当前生效通道类型（若尚未触发竞速，按当前已连 baseURL 推断；Mac 连本机回环归为 .lan，供零黑话状态徽章即时展示）
    public var resolvedActiveEndpointKind: LunaEndpointKind {
        if let active = activeEndpointKind { return active }
        let currentURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
        if !currentURL.isEmpty {
            let inferred = LunaPairPayloadParser.resolveDisplayEndpointKind(from: currentURL)
            return LunaEndpointKind(rawValue: inferred.rawValue) ?? .publicEndpoint
        }
        return .publicEndpoint
    }

    /// 零黑话通道状态徽章文案（家里极速直连 / 外出直连中 / 安全云端通道）
    public var activeChannelBadgeText: String {
        resolvedActiveEndpointKind.channelBadgeText
    }

    public var activeChannelSymbolName: String {
        resolvedActiveEndpointKind.channelSymbolName
    }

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
    @ObservationIgnored private var pendingRouteEvaluationAfterStream = false
    @ObservationIgnored private var lastRouteEvaluationAt: Date = .distantPast
    @ObservationIgnored private var serverPingPath: String = "/api/luna/ping"
    @ObservationIgnored private let networkChangeDebounceNs: UInt64 = 1_500_000_000
    @ObservationIgnored private let bonjourDiscoveryWindowNs: UInt64 = 2_500_000_000
    @ObservationIgnored private let probeSession: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.6
        cfg.timeoutIntervalForResource = 2.5
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        self.probeSession = URLSession(configuration: cfg, delegate: LunaDirectTLSURLSessionDelegate.shared, delegateQueue: nil)
        syncTLSPinsFromConfig()
    }

    /// 同步本地已持久化的直连自签证书指纹到 TLS 强校验绑定表（relay 域名绝不入表）
    public func syncTLSPinsFromConfig() {
        let api = AppConfigStore.shared.config.api
        let specs = seededBaselineSpecs(api: api)
        LunaDirectTLSPinningStore.shared.replacePins(from: specs)
    }

    public func startMonitoringIfNeeded() {
        guard !monitorStarted else { return }
        monitorStarted = true
        syncTLSPinsFromConfig()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            let cellular = path.usesInterfaceType(.cellular) && !wifi
            Task { @MainActor [weak self] in
                guard let self else { return }
                let firstPath = !self.hasReceivedInitialPath
                self.hasReceivedInitialPath = true
                let changed = firstPath || (self.hasNetworkPath != satisfied || self.isOnWiFi != wifi || self.isOnCellularOnly != cellular)
                self.hasNetworkPath = satisfied
                self.isOnWiFi = wifi
                self.isOnCellularOnly = cellular
                if wifi && satisfied {
                    self.startBonjourDiscoveryIfNeeded()
                } else {
                    self.stopBonjourDiscovery()
                }
                if changed {
                    if firstPath {
                        await self.evaluateBestEndpointIfNeeded(reason: "initial-network-path")
                    } else {
                        self.scheduleDebouncedNetworkEvaluation(reason: "network-path-change")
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
            await self.evaluateBestEndpointIfNeeded(reason: reason)
        }
    }

    public func stopMonitoring() {
        stopBonjourDiscovery()
        networkDebounceTask?.cancel()
        networkDebounceTask = nil
        directUpgradeTask?.cancel()
        directUpgradeTask = nil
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
            let fp: String? = k.isDirectChannel ? (cand.certFingerprint ?? fallbackFP) : nil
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
            if k.isDirectChannel {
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
            Task { @MainActor [weak self] in
                await self?.evaluateBestEndpointIfNeeded(reason: reason)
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

    /// 三级阶梯竞速（T+0ms LAN 纯 IP → T+200ms IPv6 → T+500ms Relay，5G 自动跳过 LAN，胜出立即 cancelAll）
    public func raceEndpoints(
        _ candidates: [LunaPairEndpointSpec],
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        timeoutSeconds: TimeInterval = 1.6
    ) async -> LunaEndpointProbeOutcome? {
        guard !candidates.isEmpty else { return nil }
        for cand in candidates where cand.kind.isDirectChannel {
            if let fp = cand.certFingerprint {
                LunaDirectTLSPinningStore.shared.registerPin(urlString: cand.url, fingerprint: fp)
            }
        }
        let session = self.probeSession
        let pingPath = self.serverPingPath
        return await LunaHappyEyeballsRacer.raceStaggered(
            candidates: candidates,
            expectedEnvId: expectedEnvId,
            expectedServerId: expectedServerId,
            isOnCellularOnly: self.isOnCellularOnly,
            tier1DelayMs: LunaHappyEyeballsRacer.defaultTier1DelayMs,
            tier2DelayMs: LunaHappyEyeballsRacer.defaultTier2DelayMs,
            tier3DelayMs: LunaHappyEyeballsRacer.defaultTier3DelayMs,
            timeoutSeconds: timeoutSeconds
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
                    // 403 / 429 等明确拦截状态直接判定不可达，绝不回退
                    if http.statusCode == 403 || http.statusCode == 429 {
                        return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
                    }
                    // 仅当旧服务端返回 404 未实现 /api/luna/ping 时回退 .well-known
                    if http.statusCode != 404 {
                        return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
                    }
                }
            } catch {
                // TLS 指纹校验失败 / 超时 / 拒连：直接返回不可达，绝不降级
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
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
                    hostName = (obj["name"] as? String) ?? (obj["host"] as? String)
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
            return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return LunaEndpointProbeOutcome(endpoint: endpoint, reachable: false, latencyMs: ms)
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
        guard let winner = await raceEndpoints(
            payload.endpoints,
            expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
            timeoutSeconds: 1.2
        ) else {
            return .failure(LunaErrorCatalog.map(hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
        }
        if !expectedEnv.isEmpty {
            let actualEnv = winner.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !actualEnv.isEmpty, actualEnv == expectedEnv else {
                return .failure(LunaErrorCatalog.map(hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
            }
        }

        let base = APIClient.trimBaseURL(winner.endpoint.url)
        guard let pairURL = URL(string: base + "/api/auth/pair") else {
            return .failure(LunaErrorCatalog.error(for: .unrecognizedQR))
        }
        do {
            let bodyData = try JSONSerialization.data(withJSONObject: ["code": pairCode, "label": deviceLabel])
            var req = URLRequest(url: pairURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 1.8)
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
            let redeemedEnvId = (envDict?["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if !expectedEnv.isEmpty, let redeemedEnvId, !redeemedEnvId.isEmpty, redeemedEnvId != expectedEnv {
                return .failure(LunaErrorCatalog.error(for: .expiredQR))
            }
            let envId = (redeemedEnvId?.isEmpty == false ? redeemedEnvId : nil) ?? winner.returnedEnvId ?? payload.envId
            let hostName = (envDict?["name"] as? String) ?? winner.hostName ?? payload.hostName
            let resolvedKind = LunaEndpointKind(rawValue: winner.endpoint.kind.rawValue) ?? .publicEndpoint
            activeEndpointKind = resolvedKind
            activeNetworkHint = nil
            return .success(LunaRedeemedPairResult(
                endpointURL: base,
                endpointKind: resolvedKind,
                token: token,
                envId: envId,
                hostName: hostName
            ))
        } catch {
            return .failure(LunaErrorCatalog.map(error: error, hasOnlyLocalEndpoints: hasOnlyLocal, isOnCellularOnly: isOnCellularOnly))
        }
    }

    /// 判断当前是否正在进行流式对话输出（用于流式期间不打断升级保护）
    public func isStreamingConversationActive() -> Bool {
        let maus = LunaMausBotStore.shared
        if !maus.trackedActiveTasks.isEmpty { return true }
        return maus.threadStates.values.contains { $0.activeStreamBubble.isActive }
    }

    /// 流式对话结束后调用：若期间延后过自动升级切流，此时在空闲期无感触发
    public func flushDeferredRouteEvaluationIfIdle() {
        guard pendingRouteEvaluationAfterStream, !isStreamingConversationActive() else { return }
        pendingRouteEvaluationAfterStream = false
        Task { @MainActor [weak self] in
            await self?.evaluateBestEndpointIfNeeded(reason: "post-stream-upgrade", force: true)
        }
    }

    /// Wi-Fi ↔ 5G 切流或断连自愈：共享同一把 Keychain Bearer Token 无感切换端点
    public func evaluateBestEndpointIfNeeded(reason: String, force: Bool = false) async {
        if !force, Date().timeIntervalSince(lastRouteEvaluationAt) < 2.0 { return }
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

        // 流式对话中不打断保护：当前连接正常且正在流式输出时，非断连/非强制切流延后到本轮结束后再无感升级
        let isDisconnectRecovery = reason.contains("error") || reason == "manualReconnect"
        if !force && !isDisconnectRecovery && LunaMausBotStore.shared.isConnected && isStreamingConversationActive() {
            pendingRouteEvaluationAfterStream = true
            return
        }

        guard allSpecs.count > 1 || force else {
            activeNetworkHint = nil
            if let only = allSpecs.first {
                activeEndpointKind = LunaEndpointKind(rawValue: only.kind.rawValue)
            }
            return
        }
        guard !isSwitchingRoute else { return }
        isSwitchingRoute = true
        lastRouteEvaluationAt = Date()
        defer { isSwitchingRoute = false }

        let expectedEnv = api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedSrv = api.directConnectServerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let winner = await raceEndpoints(
            allSpecs,
            expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv,
            expectedServerId: expectedSrv.isEmpty ? nil : expectedSrv,
            timeoutSeconds: 1.6
        ) {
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
            activeEndpointKind = resolvedKind
            activeNetworkHint = nil
            // 再次检查：若竞速期间刚刚开始流式输出且当前连接依然存活，则不打断当前流式，延后切换
            if !force && !isDisconnectRecovery && LunaMausBotStore.shared.isConnected && isStreamingConversationActive(),
               cleanURL != APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL) {
                pendingRouteEvaluationAfterStream = true
                return
            }
            pendingRouteEvaluationAfterStream = false
            if !cleanURL.isEmpty, cleanURL != APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL) {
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
                Task { await APIClient.shared.resetAllBackoff() }
            }
            scheduleDirectUpgradeCheckIfNeeded(currentKind: resolvedKind, allSpecs: allSpecs)
        } else if hasOnlyLocal {
            activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复。"
        }
    }

    /// 瞬时抖动落到云端托底时，5 分钟后在空闲期异步轻探直连通道（不打断正在生成的对话流）
    private func scheduleDirectUpgradeCheckIfNeeded(
        currentKind: LunaEndpointKind?,
        allSpecs: [LunaPairEndpointSpec]
    ) {
        directUpgradeTask?.cancel()
        directUpgradeTask = nil
        guard let kind = currentKind, !kind.isDirectChannel else { return }
        let hasDirectCandidate = allSpecs.contains { spec in
            spec.kind.isDirectChannel && !(isOnCellularOnly && spec.kind.isLocalNetwork)
        }
        guard hasDirectCandidate else { return }
        directUpgradeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard let self, !Task.isCancelled else { return }
            // 正在流式输出时不打断，标记待流式结束后升级
            guard !self.isStreamingConversationActive() else {
                self.pendingRouteEvaluationAfterStream = true
                return
            }
            await self.evaluateBestEndpointIfNeeded(reason: "idle-direct-upgrade", force: true)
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
                    envId = (obj["id"] as? String) ?? (obj["envId"] as? String)
                    hostName = (obj["name"] as? String) ?? (obj["host"] as? String)
                }
                return (base, envId, hostName)
            }
        }
        return nil
    }

    /// 枚举本机活跃非回环局域网 IPv4 + `.local` + 已配置远程 HTTPS 端点（严禁返回 127.0.0.1）
    public func detectReachableMacEndpoints(port: Int = 8799, overrideRemoteURL: String? = nil) -> [LunaEndpointCandidate] {
        var out: [LunaEndpointCandidate] = []
        var seen: Set<String> = []

        func appendCandidate(kind: LunaEndpointKind, rawURL: String, priority: Int? = nil) {
            let clean = APIClient.trimBaseURL(rawURL)
            guard LunaAPIConfig.isAllowedEndpointURL(clean, kind: kind),
                  seen.insert(clean.lowercased()).inserted else { return }
            out.append(LunaEndpointCandidate(kind: kind, url: clean, priority: priority ?? kind.defaultPriority))
        }

        // 1. 通过 getifaddrs 获取活跃 Wi-Fi / 以太网 IPv4 地址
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
                            if LunaAPIConfig.isLocalNetworkHost(ip) {
                                appendCandidate(kind: .lan, rawURL: "http://\(ip):\(port)", priority: 10)
                            }
                        }
                    }
                }
                cursor = ptr.pointee.ifa_next
            }
        }

        // 2. Bonjour .local 兜底
        #if os(macOS)
        let localHost = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !localHost.isEmpty {
            let bonjourHost = localHost.lowercased().hasSuffix(".local") ? localHost : "\(localHost).local"
            appendCandidate(kind: .bonjour, rawURL: "http://\(bonjourHost):\(port)", priority: 20)
        }
        #endif

        // 3. 合并已配置的远程 HTTPS 通道（Tailscale / Tunnel / Public）
        let remotePool = [overrideRemoteURL, AppConfigStore.shared.mausBotURL, LunaMausBotStore.shared.baseURL]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !LunaAPIConfig.isLoopbackURL($0) }
        for raw in remotePool {
            let clean = LunaAPIConfig.normalizedHTTPURL(raw)
            let inferred = LunaPairPayloadParser.inferEndpointKind(from: clean)
            let kind = LunaEndpointKind(rawValue: inferred.rawValue) ?? .publicEndpoint
            appendCandidate(kind: kind, rawURL: clean)
        }
        for existing in AppConfigStore.shared.config.api.mausBotEndpoints {
            appendCandidate(kind: existing.kind, rawURL: existing.url, priority: existing.priority)
        }

        return out.sorted { $0.priority < $1.priority }
    }

    /// 电脑端调用本机 `/api/auth/pairing` 铸造 5 分钟一次性 v3 配对二维码（零长期主 Token 上码）
    public func mintLocalV3PairingTicket(
        localBaseURL: String = "http://127.0.0.1:8799",
        overrideRemoteURL: String? = nil,
        includeExtra: Bool = true
    ) async -> LunaLocalPairingTicket? {
        let base = APIClient.trimBaseURL(localBaseURL)
        guard let pairingURL = URL(string: base + "/api/auth/pairing") else { return nil }
        let port = URL(string: base)?.port ?? 8799
        let endpoints = detectReachableMacEndpoints(port: port, overrideRemoteURL: overrideRemoteURL)
        guard !endpoints.isEmpty else { return nil }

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

            var envId: String? = AppConfigStore.shared.config.api.serverEnvironmentId.isEmpty ? nil : AppConfigStore.shared.config.api.serverEnvironmentId
            var hostName = "My Mac"
            #if os(macOS)
            if let localized = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines), !localized.isEmpty {
                hostName = localized
            }
            #endif
            if let envURL = URL(string: base + "/.well-known/openmausbot/environment"),
               let (envData, envResp) = try? await probeSession.data(from: envURL),
               let envHttp = envResp as? HTTPURLResponse, (200...299).contains(envHttp.statusCode),
               let envObj = try? JSONSerialization.jsonObject(with: envData) as? [String: Any] {
                if let id = (envObj["id"] as? String) ?? (envObj["envId"] as? String), !id.isEmpty { envId = id }
                if let name = (envObj["name"] as? String), !name.isEmpty { hostName = name }
            }

            let e2ee = LunaE2EEIdentityStore.shared
            let cfg = AppConfigStore.shared
            let specs = endpoints.compactMap { ep -> LunaPairEndpointSpec? in
                guard let k = LunaPairEndpointKind(rawValue: ep.kind.rawValue) else { return nil }
                return LunaPairEndpointSpec(kind: k, url: ep.url, priority: ep.priority)
            }
            guard let qrURL = LunaPairPayloadParser.buildV3PairURL(
                pairCode: credential,
                expiresAtEpochSeconds: expiresAt.timeIntervalSince1970,
                envId: envId,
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

    /// 轮询检查某个一次性 pairingId 是否已被手机端兑换成功
    public func checkLocalPairingRedeemed(localBaseURL: String = "http://127.0.0.1:8799", pairingId: String) async -> Bool {
        let base = APIClient.trimBaseURL(localBaseURL)
        guard let url = URL(string: base + "/api/auth/pairing/\(pairingId)") else { return false }
        let req = APIClient.makeBearerRequest(url: url, method: "GET", token: LunaMausBotStore.shared.resolvedToken, timeout: 1.5)
        guard let (data, resp) = try? await probeSession.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        if (200...299).contains(http.statusCode),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let status = (obj["status"] as? String)?.lowercased(),
               ["redeemed", "paired", "used", "completed", "consumed"].contains(status) {
                return true
            }
            if (obj["redeemed"] as? Bool) == true || (obj["used"] as? Bool) == true || obj["redeemedAt"] != nil {
                return true
            }
        }
        return false
    }
}
