import Darwin; import Foundation; import LunaConnectKit
import Network
import Observation

// MARK: - iCloud 私有库多节点注册表 + 动态 IPv6 自动同步协调器（0 注册 · 0 服务器成本 · 100% Apple ID 隐私隔离）

public struct LunaICloudMeshNodeRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String { nodeId }
    public var nodeId: String
    public var displayName: String
    public var platform: String
    public var serverEnvironmentId: String
    public var certFingerprint: String
    public var endpoints: [LunaMeshNodeEndpoint]
    public var relayNodePath: String?
    public var updatedAt: TimeInterval
    public var isPrimary: Bool
    public var isController: Bool?
    public var isControlled: Bool?
    public var onlineBotCount: Int?

    public init(
        nodeId: String,
        displayName: String,
        platform: String,
        serverEnvironmentId: String = "",
        certFingerprint: String = "",
        endpoints: [LunaMeshNodeEndpoint] = [],
        relayNodePath: String? = nil,
        updatedAt: TimeInterval = Date().timeIntervalSince1970,
        isPrimary: Bool = false,
        isController: Bool? = nil,
        isControlled: Bool? = nil,
        onlineBotCount: Int? = nil
    ) {
        self.nodeId = nodeId
        self.displayName = displayName
        self.platform = platform
        self.serverEnvironmentId = serverEnvironmentId
        self.certFingerprint = certFingerprint
        self.endpoints = endpoints
        self.relayNodePath = relayNodePath
        self.updatedAt = updatedAt
        self.isPrimary = isPrimary
        self.isController = isController
        self.isControlled = isControlled
        self.onlineBotCount = onlineBotCount
    }

    enum CodingKeys: String, CodingKey {
        case nodeId, displayName, platform, serverEnvironmentId, certFingerprint, endpoints, relayNodePath, updatedAt, isPrimary
        case isController, isControlled, onlineBotCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.nodeId = (try? c.decodeIfPresent(String.self, forKey: .nodeId)) ?? ""
        self.displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? "我的主机"
        self.platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? "macos"
        self.serverEnvironmentId = (try? c.decodeIfPresent(String.self, forKey: .serverEnvironmentId)) ?? ""
        self.certFingerprint = (try? c.decodeIfPresent(String.self, forKey: .certFingerprint)) ?? ""
        self.endpoints = (try? c.decodeIfPresent([LunaMeshNodeEndpoint].self, forKey: .endpoints)) ?? []
        self.relayNodePath = try? c.decodeIfPresent(String.self, forKey: .relayNodePath)
        self.updatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt)) ?? 0
        self.isPrimary = (try? c.decodeIfPresent(Bool.self, forKey: .isPrimary)) ?? false
        self.isController = try? c.decodeIfPresent(Bool.self, forKey: .isController)
        self.isControlled = try? c.decodeIfPresent(Bool.self, forKey: .isControlled)
        self.onlineBotCount = try? c.decodeIfPresent(Int.self, forKey: .onlineBotCount)
    }

    public var dynamicIPv6Endpoints: [LunaMeshNodeEndpoint] {
        endpoints.filter { $0.kindRaw.contains("ipv6") }
    }

    public var lanEndpoints: [LunaMeshNodeEndpoint] {
        endpoints.filter { $0.kindRaw == "lan" || $0.kindRaw == "lan_direct" || $0.kindRaw == "bonjour" }
    }
}

public struct LunaICloudMeshEnvelope: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var updatedAt: TimeInterval
    public var nodes: [LunaICloudMeshNodeRecord]

    public init(schemaVersion: Int = 1, updatedAt: TimeInterval = Date().timeIntervalSince1970, nodes: [LunaICloudMeshNodeRecord] = []) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.nodes = nodes
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, nodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        self.updatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt)) ?? 0
        self.nodes = (try? c.decodeIfPresent([LunaICloudMeshNodeRecord].self, forKey: .nodes)) ?? []
    }
}

// MARK: - 纯逻辑 IPv4 / 全局单播动态 IPv6 地址采集与校验（跨端可单测）

public enum LunaLocalNetworkAddressCollector {
    public struct CollectedAddresses: Equatable, Sendable {
        public let lanIPv4: [String]
        public let globalIPv6: [String]
    }

    /// 过滤出合法全局单播 IPv6（2000::/3），排除链路本地 fe80::、ULA fc00::/fd00::、回环 ::1 与多播 ff00::
    public static func isGlobalUnicastIPv6(_ raw: String) -> Bool {
        let cleaned = raw.split(separator: "%").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard cleaned.contains(":"), cleaned != "::1", !cleaned.hasPrefix("::") else { return false }
        var addr = in6_addr()
        guard inet_pton(AF_INET6, cleaned, &addr) == 1 else { return false }
        let firstByte = withUnsafeBytes(of: &addr) { $0[0] }
        // 全局单播 2000::/3 => 高 3 位为 001 (0x20...0x3F)
        return (firstByte & 0xE0) == 0x20
    }

    /// 过滤 RFC1918 私有局域网 IPv4
    public static func isPrivateLANIPv4(_ raw: String) -> Bool {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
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

    /// 枚举当前设备全部有效局域网 IPv4 与全局单播动态 IPv6
    public static func collectCurrentAddresses() -> CollectedAddresses {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return CollectedAddresses(lanIPv4: [], globalIPv6: [])
        }
        defer { freeifaddrs(ifaddrPtr) }

        var ipv4List: [String] = []
        var ipv6List: [String] = []
        var seen4: Set<String> = []
        var seen6: Set<String> = []

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && isRunning && !isLoopback, let sa = current.pointee.ifa_addr {
                let family = sa.pointee.sa_family
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if family == UInt8(AF_INET) {
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuffer)
                        if isPrivateLANIPv4(ip), seen4.insert(ip).inserted {
                            ipv4List.append(ip)
                        }
                    }
                } else if family == UInt8(AF_INET6) {
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let raw = String(cString: hostBuffer)
                        let ip = raw.split(separator: "%").first.map(String.init) ?? raw
                        if isGlobalUnicastIPv6(ip), seen6.insert(ip).inserted {
                            ipv6List.append(ip)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return CollectedAddresses(lanIPv4: ipv4List, globalIPv6: ipv6List)
    }

    /// 合并动态采集的局域网 IPv4 / 全局单播 IPv6 到既有节点端点列表中（保留原有公网/中继端点，刷新最新动态地址）
    public static func mergeDynamicEndpoints(
        existing: [LunaMeshNodeEndpoint],
        lanIPv4: [String],
        globalIPv6: [String],
        scheme: String,
        port: Int?,
        certFingerprint: String?
    ) -> [LunaMeshNodeEndpoint] {
        let portSuffix: String = {
            guard let port, port > 0, port != 80, port != 443 else { return "" }
            return ":\(port)"
        }()
        let cleanScheme = (scheme == "http" || scheme == "https") ? scheme : "https"
        let ipv6Scheme = "https"

        var result: [LunaMeshNodeEndpoint] = []
        var seen: Set<String> = []

        for ip in lanIPv4.prefix(2) {
            let url = "\(cleanScheme)://\(ip)\(portSuffix)"
            if seen.insert(url.lowercased()).inserted {
                result.append(LunaMeshNodeEndpoint(kindRaw: "lan", url: url, priority: 10, certFingerprint: certFingerprint))
            }
        }
        for ip6 in globalIPv6.prefix(2) {
            let url = "\(ipv6Scheme)://[\(ip6)]\(portSuffix)"
            if seen.insert(url.lowercased()).inserted {
                result.append(LunaMeshNodeEndpoint(kindRaw: "ipv6_direct", url: url, priority: 20, certFingerprint: certFingerprint))
            }
        }
        for ep in existing {
            let low = ep.url.lowercased()
            if ep.kindRaw == "ipv6_direct" && !globalIPv6.isEmpty { continue }
            if seen.insert(low).inserted {
                result.append(ep)
            }
        }
        return result.sorted { $0.priority < $1.priority }
    }
}

// MARK: - iCloud 隐形多节点与动态 IPv6 同步服务

@MainActor
@Observable
public final class LunaICloudMeshCoordinator {
    public static let shared = LunaICloudMeshCoordinator()
    public static let kvStoreMeshKey = "luna.icloud.mesh.nodes.v1"

    public private(set) var syncedNodes: [LunaICloudMeshNodeRecord] = []
    public private(set) var activeNodeId: String? = nil {
        didSet { ChatLocalCache.shared.setActiveNodeScope(activeNodeId) }
    }
    public private(set) var probedOnlineByNodeId: [String: Bool] = [:]
    public private(set) var probedBotCountByNodeId: [String: Int] = [:]
    @ObservationIgnored private var isProbingNodes = false
    public private(set) var lastMeshSyncedAt: Date? = nil
    public private(set) var detectedGlobalIPv6: String? = nil
    public private(set) var statusNote: String = ""

    @ObservationIgnored private var didStart = false
    @ObservationIgnored private var pathMonitor: NWPathMonitor? = nil
    @ObservationIgnored private var ipv6DebounceTask: Task<Void, Never>? = nil
    @ObservationIgnored private weak var boundStore: LunaStore? = nil

    private init() {
        self.activeNodeId = AppConfigStore.shared.config.mesh.activeNodeId
    }

    func bindStore(_ store: LunaStore?) {
        if let store { boundStore = store }
    }

    public var isICloudReady: Bool {
        FileManager.default.ubiquityIdentityToken != nil && LunaICloudSyncService.shared.isSyncEnabled
    }

    public func startIfNeeded() {
        guard !didStart else { return }
        didStart = true

        pullFromICloud()
        registerCurrentNodeIfConfigured(publishToCloud: true)
        autoBootstrapFromICloudIfUnconfigured()

        #if os(macOS)
        startNetworkPathMonitor()
        #endif
    }

    /// Mac 端监听网络/IPv6 变化：变化后 1.5 秒防抖自动刷新局域网与全局动态 IPv6 并写入 iCloud 私有库
    #if os(macOS)
    private func startNetworkPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                self?.scheduleDynamicAddressPublish()
            }
        }
        monitor.start(queue: DispatchQueue(label: "ai.luna.agent.mesh.netmonitor", qos: .utility))
        pathMonitor = monitor
        scheduleDynamicAddressPublish()
    }

    public func scheduleDynamicAddressPublish() {
        ipv6DebounceTask?.cancel()
        ipv6DebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.registerCurrentNodeIfConfigured(publishToCloud: true)
        }
    }
    #endif

    /// 将当前已配对或本机运行的节点登记进多节点列表（并同步到 iCloud 私有库 + iCloud 钥匙串）
    public func registerCurrentNodeIfConfigured(publishToCloud: Bool = true) {
        let configStore = AppConfigStore.shared
        let maus = LunaMausBotStore.shared
        let api = configStore.config.api
        let rawBase = APIClient.trimBaseURL(maus.baseURL.isEmpty ? configStore.mausBotURL : maus.baseURL)
        guard !rawBase.isEmpty else { return }

        let parsedURL = URL(string: rawBase)
        let nodeId: String = {
            if !api.serverEnvironmentId.isEmpty || !api.directConnectServerId.isEmpty {
                return Self.stableNodeId(
                    serverEnvironmentId: api.serverEnvironmentId,
                    directConnectServerId: api.directConnectServerId,
                    primaryURL: rawBase
                )
            }
            if let existing = configStore.config.mesh.activeNodeId, !existing.isEmpty { return existing }
            return Self.stableNodeId(serverEnvironmentId: "", directConnectServerId: "", primaryURL: rawBase)
        }()

        let isLoopback = LunaAPIConfig.isLoopbackURL(rawBase)
        let existingName = (syncedNodes.first(where: { $0.nodeId == nodeId })?.displayName) ?? configStore.config.mesh.nodes.first(where: { $0.nodeId == nodeId })?.displayName
        #if os(macOS)
        let localClientHost = Host.current().localizedName
        #else
        let localClientHost: String? = nil
        #endif
        let defaultDisplayName = LunaMeshNodeIdentityPolicy.resolveNodeDisplayNameForRegistration(isLoopback: isLoopback, serverReportedName: nil, existingDisplayName: existingName, localClientHostName: localClientHost, remoteHostFromURL: parsedURL?.host)
        let platform = isLoopback ? "macos" : ((syncedNodes.first(where: { $0.nodeId == nodeId })?.platform) ?? "server")

        var endpoints: [LunaMeshNodeEndpoint] = api.mausBotEndpoints.compactMap { ep in
            let clean = APIClient.trimBaseURL(ep.url)
            guard !clean.isEmpty, !LunaAPIConfig.isLoopbackURL(clean) else { return nil }
            return LunaMeshNodeEndpoint(
                kindRaw: ep.kind.rawValue,
                url: clean,
                priority: ep.priority,
                certFingerprint: ep.certFingerprint ?? (api.directConnectCertFingerprint.isEmpty ? nil : api.directConnectCertFingerprint)
            )
        }
        if !LunaAPIConfig.isLoopbackURL(rawBase), !endpoints.contains(where: { $0.url.caseInsensitiveCompare(rawBase) == .orderedSame }) {
            endpoints.append(LunaMeshNodeEndpoint(kindRaw: "public", url: rawBase, priority: 40, certFingerprint: api.directConnectCertFingerprint.isEmpty ? nil : api.directConnectCertFingerprint))
        }

        #if os(macOS)
        // Mac 端自动采集最新局域网 IPv4 + 全局单播动态 IPv6，写回用户自己的 iCloud 私有库
        let collected = LunaLocalNetworkAddressCollector.collectCurrentAddresses()
        detectedGlobalIPv6 = collected.globalIPv6.first
        let isLocalHost = isLoopback
        if isLocalHost && (!collected.lanIPv4.isEmpty || !collected.globalIPv6.isEmpty) {
            endpoints = LunaLocalNetworkAddressCollector.mergeDynamicEndpoints(
                existing: endpoints,
                lanIPv4: collected.lanIPv4,
                globalIPv6: collected.globalIPv6,
                scheme: parsedURL?.scheme ?? "https",
                port: parsedURL?.port,
                certFingerprint: api.directConnectCertFingerprint.isEmpty ? nil : api.directConnectCertFingerprint
            )
        }
        #endif

        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            LunaKeychain.saveNodeToken(token, nodeId: nodeId)
        }

        let record = LunaICloudMeshNodeRecord(
            nodeId: nodeId,
            displayName: defaultDisplayName,
            platform: platform,
            serverEnvironmentId: api.serverEnvironmentId,
            certFingerprint: api.directConnectCertFingerprint,
            endpoints: endpoints,
            relayNodePath: nil,
            updatedAt: Date().timeIntervalSince1970,
            isPrimary: true,
            isController: platform == "macos",
            isControlled: true,
            onlineBotCount: maus.isConnected ? maus.bots.count : nil
        )

        upsertNodeLocally(record)
        activeNodeId = nodeId
        if publishToCloud {
            pushToICloud()
        }
    }

    /// 任意扫码配对入口（Luna Agent 节点码 / OpenMausBot 配对码 / 粘贴密钥）成功后统一入账到当前 Apple ID 的 iCloud 私有库 + iCloud 钥匙串
    /// 确保同 Apple ID 下所有 Mac / iPhone / iPad 自动同步可见并可一键直连，无需逐台重复扫码。
    @discardableResult
    public func registerPairedNode(
        displayName rawName: String?,
        serverEnvironmentId: String,
        directConnectServerId: String,
        certFingerprint: String,
        endpoints rawEndpoints: [LunaEndpointCandidate],
        primaryURL: String,
        token: String,
        e2eePublicKey: String? = nil
    ) -> LunaICloudMeshNodeRecord? {
        let cleanPrimary = APIClient.trimBaseURL(primaryURL)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrimary.isEmpty else { return nil }

        let nodeId = Self.stableNodeId(
            serverEnvironmentId: serverEnvironmentId,
            directConnectServerId: directConnectServerId,
            primaryURL: cleanPrimary
        )

        let cleanName: String = {
            let trimmed = rawName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
            if let host = URL(string: cleanPrimary)?.host, !host.isEmpty { return host }
            return "已配对主机"
        }()

        let inferredPlatform: String = {
            let low = cleanName.lowercased()
            if low.contains("mac") || low.contains("imac") || low.contains("studio") {
                return "macos"
            }
            return "server"
        }()

        var meshEndpoints: [LunaMeshNodeEndpoint] = rawEndpoints.compactMap { ep in
            let clean = APIClient.trimBaseURL(ep.url)
            guard !clean.isEmpty, !LunaAPIConfig.isLoopbackURL(clean) else { return nil }
            return LunaMeshNodeEndpoint(
                kindRaw: ep.kind.rawValue,
                url: clean,
                priority: ep.priority,
                certFingerprint: ep.certFingerprint ?? (certFingerprint.isEmpty ? nil : certFingerprint)
            )
        }
        if !LunaAPIConfig.isLoopbackURL(cleanPrimary),
           !meshEndpoints.contains(where: { $0.url.caseInsensitiveCompare(cleanPrimary) == .orderedSame }) {
            let inferredKind = LunaPairPayloadParser.inferEndpointKind(from: cleanPrimary).rawValue
            meshEndpoints.append(
                LunaMeshNodeEndpoint(
                    kindRaw: inferredKind,
                    url: cleanPrimary,
                    priority: 40,
                    certFingerprint: certFingerprint.isEmpty ? nil : certFingerprint
                )
            )
        }

        if !cleanToken.isEmpty {
            LunaKeychain.saveNodeToken(cleanToken, nodeId: nodeId)
        }
        if let pub = e2eePublicKey?.trimmingCharacters(in: .whitespacesAndNewlines), !pub.isEmpty {
            LunaKeychain.saveNodeE2EEPeerPublicKey(pub, nodeId: nodeId)
        }

        // 先拉取一次云端最新列表，避免覆盖同 Apple ID 下其他设备刚登记的主机
        pullFromICloud()

        let record = LunaICloudMeshNodeRecord(
            nodeId: nodeId,
            displayName: cleanName,
            platform: inferredPlatform,
            serverEnvironmentId: serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines),
            certFingerprint: certFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            endpoints: meshEndpoints.sorted { $0.priority < $1.priority },
            relayNodePath: nil,
            updatedAt: Date().timeIntervalSince1970,
            isPrimary: syncedNodes.isEmpty,
            isController: inferredPlatform == "macos",
            isControlled: true,
            onlineBotCount: LunaMausBotStore.shared.isConnected ? LunaMausBotStore.shared.bots.count : nil
        )

        upsertNodeLocally(record)
        activeNodeId = nodeId
        pushToICloud()
        statusNote = isICloudReady
            ? "已将「\(cleanName)」加入你的 Apple 账号体系，其他苹果设备将自动同步"
            : "已在本机登记「\(cleanName)」"
        return record
    }

    public static func stableNodeId(serverEnvironmentId: String, directConnectServerId: String, primaryURL: String) -> String {
        let env = serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !env.isEmpty { return env }
        let srv = directConnectServerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !srv.isEmpty { return srv }
        let normalized = APIClient.trimBaseURL(primaryURL).lowercased()
        // 稳定 FNV-1a 64-bit 哈希，确保跨设备、跨重启生成完全一致的 nodeId
        var hash: UInt64 = 14695981039346656037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "node-%016llx", hash)
    }

    /// 空白新设备（同 Apple ID 下尚未配对的 iPhone / iPad / Mac）自动从 iCloud 私有库 + iCloud 钥匙串完成静默入网直连
    public func autoBootstrapFromICloudIfUnconfigured() {
        guard !LunaMausBotStore.shared.isConfigured else { return }
        guard !syncedNodes.isEmpty else { return }

        // 挑选第一个在 iCloud 钥匙串中已同步到密钥且有有效端点的节点
        for node in syncedNodes {
            let token = LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: false) ?? ""
            let sortedEndpoints = node.endpoints.sorted { $0.priority < $1.priority }
            guard !token.isEmpty, let primaryURL = sortedEndpoints.first?.url, !primaryURL.isEmpty else { continue }

            let candidates: [LunaEndpointCandidate] = sortedEndpoints.map { ep in
                let kind = LunaEndpointKind(rawValue: ep.kindRaw) ?? (ep.kindRaw.contains("ipv6") ? .ipv6Direct : (ep.kindRaw.contains("lan") ? .lan : .publicEndpoint))
                return LunaEndpointCandidate(kind: kind, url: ep.url, priority: ep.priority, certFingerprint: ep.certFingerprint)
            }

            var cfg = AppConfigStore.shared.config
            cfg.api.mausBotURL = primaryURL
            cfg.api.mausBotEndpoints = candidates
            cfg.api.serverEnvironmentId = node.serverEnvironmentId
            cfg.api.directConnectCertFingerprint = node.certFingerprint
            cfg.mesh.activeNodeId = node.nodeId
            AppConfigStore.shared.config = cfg
            _ = AppConfigStore.shared.save(message: "已通过 Apple 账号自动连上「\(node.displayName)」")

            LunaKeychain.saveMausBotToken(token)
            if let pub = LunaKeychain.loadNodeE2EEPeerPublicKey(nodeId: node.nodeId, fallbackToLegacy: false), !pub.isEmpty {
                _ = try? LunaE2EEIdentityStore.shared.pinPeer(publicKeyBase64: pub, roomID: nil, relayWSURL: nil)
            }
            activeNodeId = node.nodeId
            LunaEndpointRouter.shared.syncTLSPinsFromConfig()
            LunaEndpointRouter.shared.startMonitoringIfNeeded()
            LunaMausBotStore.shared.reloadConfigFromPersistence()
            LunaOnboardingState.shared.markCompleted()

            if let store = boundStore {
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
            }
            statusNote = "已通过你的 Apple 账号自动连接「\(node.displayName)」"
            return
        }
    }

    /// 从 iCloud 私有库拉取全部同 Apple ID 下的主机节点与最新动态 IPv6 地址，自动喂入三级竞速直连
    public func pullFromICloud() {
        guard isICloudReady else { return }
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        guard let data = kv.data(forKey: Self.kvStoreMeshKey),
              let envelope = try? JSONDecoder().decode(LunaICloudMeshEnvelope.self, from: data) else {
            return
        }

        var mergedById = Dictionary(uniqueKeysWithValues: syncedNodes.map { ($0.nodeId, $0) })
        for remote in envelope.nodes where !remote.nodeId.isEmpty {
            if let local = mergedById[remote.nodeId] {
                if remote.updatedAt >= local.updatedAt {
                    mergedById[remote.nodeId] = remote
                }
            } else {
                mergedById[remote.nodeId] = remote
            }
        }
        let rawMerged = Array(mergedById.values)
        let dedupProfiles = LunaMeshNodeDeduplicator.deduplicateAndMerge(
            rawMerged.map { LunaMeshNodeProfile(nodeId: $0.nodeId, displayName: $0.displayName, platform: $0.platform, isLocalHost: false, isPrimary: $0.isPrimary, serverEnvironmentId: $0.serverEnvironmentId, certFingerprint: $0.certFingerprint, endpoints: $0.endpoints, relayNodePath: $0.relayNodePath, lastSeenAt: Date(timeIntervalSince1970: $0.updatedAt), isEnabled: true) },
            activeNodeId: activeNodeId
        )
        let sorted = dedupProfiles.nodes.map { p in
            LunaICloudMeshNodeRecord(nodeId: p.nodeId, displayName: p.displayName, platform: p.platform, serverEnvironmentId: p.serverEnvironmentId, certFingerprint: p.certFingerprint, endpoints: p.endpoints, relayNodePath: p.relayNodePath, updatedAt: p.lastSeenAt?.timeIntervalSince1970 ?? Date().timeIntervalSince1970, isPrimary: p.isPrimary, isController: p.platform == "macos", isControlled: true, onlineBotCount: mergedById[p.nodeId]?.onlineBotCount)
        }.sorted { lhs, rhs in
            if lhs.nodeId == activeNodeId { return true }
            if rhs.nodeId == activeNodeId { return false }
            return lhs.updatedAt > rhs.updatedAt
        }
        if let remapped = dedupProfiles.remappedActiveNodeId, !remapped.isEmpty { activeNodeId = remapped }
        syncedNodes = sorted
        lastMeshSyncedAt = Date()
        selfHealNodeCredentialsFromActiveSession()
        syncNodesIntoAppConfig(sorted)
        if !dedupProfiles.mergedNodeIdMap.isEmpty { pushToICloud() }
        statusNote = sorted.isEmpty ? "当前还没有发现其他主机" : "已通过 Apple 账号自动同步 \(sorted.count) 台主机"
    }

    /// 自愈机制：当本机当前已连上某个主机且持有有效访问口令时，自动按 nodeId / serverEnvironmentId / 主机域名匹配已同步节点，
    /// 将有效口令回写到本机与 iCloud Data Protection 钥匙串，彻底避免 MacBook 同步到节点列表却缺少口令而误报「连接失效」。
    public func selfHealNodeCredentialsFromActiveSession() {
        let maus = LunaMausBotStore.shared
        let liveToken = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !liveToken.isEmpty else { return }

        let activeEnv = AppConfigStore.shared.config.api.serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeHost = URL(string: APIClient.trimBaseURL(maus.baseURL))?.host?.lowercased() ?? ""

        for node in syncedNodes {
            let existing = LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: false) ?? ""
            if !existing.isEmpty { continue }

            let matchesEnv = !activeEnv.isEmpty && !node.serverEnvironmentId.isEmpty && node.serverEnvironmentId == activeEnv
            let matchesActiveId = (activeNodeId == node.nodeId)
            let matchesHost = !activeHost.isEmpty && node.endpoints.contains { ep in
                URL(string: ep.url)?.host?.lowercased() == activeHost
            }
            if matchesEnv || matchesActiveId || matchesHost {
                LunaKeychain.saveNodeToken(liveToken, nodeId: node.nodeId)
            }
        }
    }

    /// 按可达链路优先级选出最佳探活与连接端点（优先非局域网不可达地址回退，不因单条内网地址不通把在线主机误判为失效）
    public static func orderedEndpointsForReachability(_ endpoints: [LunaMeshNodeEndpoint]) -> [LunaMeshNodeEndpoint] {
        let valid = endpoints.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !LunaAPIConfig.isLoopbackURL($0.url) }
        return valid.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            let lhsIsHttps = lhs.url.lowercased().hasPrefix("https://") ? 0 : 1
            let rhsIsHttps = rhs.url.lowercased().hasPrefix("https://") ? 0 : 1
            return lhsIsHttps < rhsIsHttps
        }
    }

    /// 对目标节点的全部候选地址（局域网 / IPv6 / Tailscale / 公网 HTTPS）并行探活 `/api/health`，返回最快可达地址
    public func probeBestReachableURL(for node: LunaICloudMeshNodeRecord, token: String) async -> String? {
        let candidates = Self.orderedEndpointsForReachability(node.endpoints)
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 { return candidates[0].url }

        return await withTaskGroup(of: (Int, String)?.self) { group in
            for (idx, ep) in candidates.prefix(5).enumerated() {
                group.addTask {
                    let cleanBase = APIClient.trimBaseURL(ep.url)
                    guard !cleanBase.isEmpty else { return nil }
                    do {
                        let (_, http) = try await APIClient.shared.send(
                            baseURL: cleanBase,
                            token: token,
                            path: "/api/health",
                            method: "GET",
                            jsonBody: nil,
                            timeout: 3.5
                        )
                        if (200..<300).contains(http.statusCode) {
                            return (idx, cleanBase)
                        }
                    } catch {
                        return nil
                    }
                    return nil
                }
            }
            var best: (Int, String)? = nil
            for await hit in group {
                if let hit {
                    if best == nil || hit.0 < best!.0 {
                        best = hit
                    }
                }
            }
            return best?.1
        }
    }

    public func pushToICloud() {
        guard isICloudReady else { return }
        let envelope = LunaICloudMeshEnvelope(
            schemaVersion: 1,
            updatedAt: Date().timeIntervalSince1970,
            nodes: Array(syncedNodes.prefix(12))
        )
        guard let data = try? JSONEncoder().encode(envelope), data.count <= 32 * 1024 else { return }
        let kv = NSUbiquitousKeyValueStore.default
        kv.set(data, forKey: Self.kvStoreMeshKey)
        kv.synchronize()
        lastMeshSyncedAt = Date()
    }

    /// 一键切换到目标主机节点（自动从本机/iCloud 钥匙串取密钥并支持同账号自愈，并行探活最优可达地址后切通）
    func switchToNode(_ node: LunaICloudMeshNodeRecord, store: LunaStore) async -> (ok: Bool, message: String) {
        selfHealNodeCredentialsFromActiveSession()
        var token = LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: node.isPrimary) ?? ""
        if token.isEmpty {
            // 尝试强制刷新一次 iCloud 私有库并再读同步钥匙串
            pullFromICloud()
            token = LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: node.isPrimary) ?? ""
        }
        guard !token.isEmpty else {
            return (false, "这台主机的访问口令还没同步到本机钥匙串，请稍等几秒点重试，或在设置里扫一下该主机二维码立刻恢复。")
        }

        let sortedEndpoints = Self.orderedEndpointsForReachability(node.endpoints)
        guard let fallbackURL = sortedEndpoints.first?.url, !fallbackURL.isEmpty else {
            return (false, "这台主机还没有可用的连接地址，请先在主机端打开 Luna Agent。")
        }

        let primaryURL = await probeBestReachableURL(for: node, token: token) ?? fallbackURL

        let candidates: [LunaEndpointCandidate] = sortedEndpoints.map { ep in
            let kind = LunaEndpointKind(rawValue: ep.kindRaw) ?? (ep.kindRaw.contains("ipv6") ? .ipv6Direct : (ep.kindRaw.contains("lan") ? .lan : .publicEndpoint))
            return LunaEndpointCandidate(kind: kind, url: ep.url, priority: ep.priority, certFingerprint: ep.certFingerprint)
        }

        var cfg = AppConfigStore.shared.config
        cfg.api.mausBotURL = primaryURL
        cfg.api.mausBotEndpoints = candidates
        cfg.api.serverEnvironmentId = node.serverEnvironmentId
        cfg.api.directConnectCertFingerprint = node.certFingerprint
        cfg.mesh.activeNodeId = node.nodeId
        AppConfigStore.shared.config = cfg
        _ = AppConfigStore.shared.save(message: "已切换到主机「\(node.displayName)」")

        LunaKeychain.saveMausBotToken(token)
        LunaKeychain.saveNodeToken(token, nodeId: node.nodeId)
        activeNodeId = node.nodeId

        LunaEndpointRouter.shared.syncTLSPinsFromConfig()
        LunaMausBotStore.shared.reloadConfigFromPersistence()
        await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
        return (true, "已切换到「\(node.displayName)」")
    }

    public func removeNode(_ nodeId: String) {
        syncedNodes.removeAll { $0.nodeId == nodeId }
        LunaKeychain.revokeNodeCredentials(nodeId: nodeId)
        syncNodesIntoAppConfig(syncedNodes)
        pushToICloud()
    }

    private func upsertNodeLocally(_ record: LunaICloudMeshNodeRecord) {
        let incomingProfile = LunaMeshNodeProfile(nodeId: record.nodeId, displayName: record.displayName, platform: record.platform, isLocalHost: false, isPrimary: record.isPrimary, serverEnvironmentId: record.serverEnvironmentId, certFingerprint: record.certFingerprint, endpoints: record.endpoints, relayNodePath: record.relayNodePath, lastSeenAt: Date(timeIntervalSince1970: record.updatedAt), isEnabled: true)
        if let idx = syncedNodes.firstIndex(where: { r in
            let existing = LunaMeshNodeProfile(nodeId: r.nodeId, displayName: r.displayName, platform: r.platform, isLocalHost: false, isPrimary: r.isPrimary, serverEnvironmentId: r.serverEnvironmentId, certFingerprint: r.certFingerprint, endpoints: r.endpoints, relayNodePath: r.relayNodePath, lastSeenAt: Date(timeIntervalSince1970: r.updatedAt), isEnabled: true)
            return LunaMeshNodeDeduplicator.representsSamePhysicalHost(existing, incomingProfile)
        }) {
            syncedNodes[idx] = record
        } else {
            syncedNodes.insert(record, at: 0)
        }
        syncNodesIntoAppConfig(syncedNodes)
    }

    /// 将最新多节点与动态 IPv6 地址安全合并回 AppConfigStore（严禁覆写删除其他途径接入的远程节点，并按真实主机身份去重）
    private func syncNodesIntoAppConfig(_ records: [LunaICloudMeshNodeRecord]) {
        var cfg = AppConfigStore.shared.config
        for rec in records {
            cfg.mesh.upsertNode(LunaMeshNodeProfile(nodeId: rec.nodeId, displayName: rec.displayName, platform: rec.platform, isLocalHost: false, isPrimary: rec.isPrimary, serverEnvironmentId: rec.serverEnvironmentId, certFingerprint: rec.certFingerprint, endpoints: rec.endpoints, relayNodePath: rec.relayNodePath, lastSeenAt: Date(timeIntervalSince1970: rec.updatedAt), isEnabled: true))
        }
        cfg.mesh.normalize()
        if cfg.mesh.activeNodeId == nil { cfg.mesh.activeNodeId = cfg.mesh.primaryNode?.nodeId ?? records.first?.nodeId }
        // 若当前活跃节点在 iCloud 收到最新动态 IPv6 / LAN 端点，静默合并进三级竞速端点池
        if let activeId = cfg.mesh.activeNodeId,
           let activeRec = records.first(where: { $0.nodeId == activeId }),
           !activeRec.endpoints.isEmpty {
            var existingByURL = Set(cfg.api.mausBotEndpoints.map { $0.url.lowercased() })
            var updatedEndpoints = cfg.api.mausBotEndpoints
            for ep in activeRec.endpoints {
                guard !LunaAPIConfig.isLoopbackURL(ep.url) else { continue }
                if existingByURL.insert(ep.url.lowercased()).inserted {
                    let kind = LunaEndpointKind(rawValue: ep.kindRaw) ?? (ep.kindRaw.contains("ipv6") ? .ipv6Direct : (ep.kindRaw.contains("lan") ? .lan : .publicEndpoint))
                    updatedEndpoints.append(LunaEndpointCandidate(kind: kind, url: ep.url, priority: ep.priority, certFingerprint: ep.certFingerprint))
                }
            }
            cfg.api.mausBotEndpoints = updatedEndpoints.sorted { $0.priority < $1.priority }
        }
        AppConfigStore.shared.config = cfg
        _ = AppConfigStore.shared.save(message: "")
    }

    /// 并发轻量探活全部已配对主机（单节点 2 秒硬超时），消灭非当前节点的「假在线」硬编码
    public func probeAllNodesHealth() async {
        guard !isProbingNodes else { return }
        let nodes = syncedNodes
        guard !nodes.isEmpty else { return }
        isProbingNodes = true
        defer { isProbingNodes = false }

        let activeId = activeNodeId
        let activeConnected = LunaMausBotStore.shared.isConnected
        let activeBotCount = LunaMausBotStore.shared.bots.count

        struct ProbeSpec: Sendable {
            let nodeId: String
            let endpoints: [String]
            let token: String
        }

        var specs: [ProbeSpec] = []
        for node in nodes {
            if node.nodeId == activeId {
                probedOnlineByNodeId[node.nodeId] = activeConnected
                if activeConnected { probedBotCountByNodeId[node.nodeId] = activeBotCount }
                continue
            }
            let urls = node.endpoints.sorted { $0.priority < $1.priority }.map(\.url).filter { !$0.isEmpty }
            let token = LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: false) ?? ""
            specs.append(ProbeSpec(nodeId: node.nodeId, endpoints: urls, token: token))
        }

        await withTaskGroup(of: (String, Bool, Int?).self) { group in
            for spec in specs {
                group.addTask {
                    guard !spec.endpoints.isEmpty, !spec.token.isEmpty else {
                        return (spec.nodeId, false, nil)
                    }
                    for url in spec.endpoints.prefix(2) {
                        if let res = try? await APIClient.shared.getDataWithCache(
                            baseURL: url,
                            token: spec.token,
                            path: "/api/bots?messages=0&compact=1",
                            timeout: 2.0,
                            coalesce: false,
                            useETagCache: false
                        ) {
                            if let json = try? JSONSerialization.jsonObject(with: res.data) as? [String: Any],
                               let arr = json["bots"] as? [Any] {
                                return (spec.nodeId, true, arr.count)
                            }
                            if let arr = try? JSONSerialization.jsonObject(with: res.data) as? [Any] {
                                return (spec.nodeId, true, arr.count)
                            }
                            return (spec.nodeId, true, nil)
                        }
                    }
                    return (spec.nodeId, false, nil)
                }
            }
            for await (nodeId, online, botCount) in group {
                probedOnlineByNodeId[nodeId] = online
                if let botCount { probedBotCountByNodeId[nodeId] = botCount }
            }
        }
    }
}
