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
    public private(set) var isOnWiFi: Bool = true
    public private(set) var isOnCellularOnly: Bool = false
    public private(set) var hasNetworkPath: Bool = true
    public private(set) var activeNetworkHint: String? = nil
    public private(set) var isSwitchingRoute: Bool = false

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.lunaagent.endpoint-router.nwpath", qos: .utility)
    private var monitorStarted = false
    private var lastRouteEvaluationAt: Date = .distantPast
    private let probeSession: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.6
        cfg.timeoutIntervalForResource = 2.5
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        self.probeSession = URLSession(configuration: cfg)
    }

    public func startMonitoringIfNeeded() {
        guard !monitorStarted else { return }
        monitorStarted = true
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            let cellular = path.usesInterfaceType(.cellular) && !wifi
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = (self.hasNetworkPath != satisfied || self.isOnWiFi != wifi || self.isOnCellularOnly != cellular)
                self.hasNetworkPath = satisfied
                self.isOnWiFi = wifi
                self.isOnCellularOnly = cellular
                if changed {
                    await self.evaluateBestEndpointIfNeeded(reason: "network-path-change")
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    public func stopMonitoring() {
        guard monitorStarted else { return }
        monitor.cancel()
        monitorStarted = false
    }

    /// 并发探针竞速（总预算 ≤ 1.2s，600ms 内 LAN 胜出优先直连）
    public func raceEndpoints(
        _ candidates: [LunaPairEndpointSpec],
        expectedEnvId: String? = nil,
        timeoutSeconds: TimeInterval = 1.2
    ) async -> LunaEndpointProbeOutcome? {
        guard !candidates.isEmpty else { return nil }
        let session = self.probeSession
        let outcomes: [LunaEndpointProbeOutcome] = await withTaskGroup(of: LunaEndpointProbeOutcome.self) { group in
            for cand in candidates {
                group.addTask {
                    await Self.probeEnvironment(endpoint: cand, session: session, timeoutSeconds: timeoutSeconds)
                }
            }
            var collected: [LunaEndpointProbeOutcome] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }
        return LunaEndpointRaceSelector.selectWinner(from: outcomes, expectedEnvId: expectedEnvId)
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

    /// Wi-Fi ↔ 5G 切流或断连自愈：共享同一把 Keychain Bearer Token 无感切换端点
    public func evaluateBestEndpointIfNeeded(reason: String, force: Bool = false) async {
        if !force, Date().timeIntervalSince(lastRouteEvaluationAt) < 2.0 { return }
        let api = AppConfigStore.shared.config.api
        guard !api.mausBotEndpoints.isEmpty else { return }

        let hasOnlyLocal = api.mausBotEndpoints.allSatisfy { $0.kind.isLocalNetwork }
        if !hasNetworkPath {
            activeNetworkHint = "手机现在没有连上网，连上网后会自动恢复。"
            return
        }
        if hasOnlyLocal && isOnCellularOnly {
            activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复；如需外出随时用，请在电脑端开启「外出访问」。"
            return
        }

        guard api.mausBotEndpoints.count > 1 || force else {
            activeNetworkHint = nil
            return
        }
        guard !isSwitchingRoute else { return }
        isSwitchingRoute = true
        lastRouteEvaluationAt = Date()
        defer { isSwitchingRoute = false }

        let specs = api.mausBotEndpoints.compactMap { cand -> LunaPairEndpointSpec? in
            guard let kind = LunaPairEndpointKind(rawValue: cand.kind.rawValue) else { return nil }
            return LunaPairEndpointSpec(kind: kind, url: cand.url, priority: cand.priority)
        }
        let expectedEnv = api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let winner = await raceEndpoints(specs, expectedEnvId: expectedEnv.isEmpty ? nil : expectedEnv, timeoutSeconds: 1.2) {
            if !expectedEnv.isEmpty {
                let actualEnv = winner.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !actualEnv.isEmpty, actualEnv == expectedEnv else {
                    if hasOnlyLocal {
                        activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复。"
                    }
                    return
                }
            }
            let cleanURL = APIClient.trimBaseURL(winner.endpoint.url)
            activeEndpointKind = LunaEndpointKind(rawValue: winner.endpoint.kind.rawValue)
            activeNetworkHint = nil
            if !cleanURL.isEmpty, cleanURL != APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL) {
                AppConfigStore.shared.updateAPI({ $0.mausBotURL = cleanURL }, message: "已自动切换到最优连接通道")
                LunaMausBotStore.shared.applyConfig(baseURL: cleanURL, token: nil)
            }
        } else if hasOnlyLocal {
            activeNetworkHint = "当前不在家里的 Wi-Fi，连回后会自动恢复。"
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
