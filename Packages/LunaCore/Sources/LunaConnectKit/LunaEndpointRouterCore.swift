import Foundation
import CryptoKit
import Security


// MARK: - 1. 11 大高频异常人话退路词典（零 HTTP 状态码、零英文技术词）

public enum LunaErrorRecoveryAction: String, Hashable, Sendable {
    case retry
    case openMacGuide
    case openRemoteGuide
    case openAppSettings
    case openNetworkSettings
    case retryRemoteOnly
    case pickFromAlbum
    case openAdvancedConnect
    case rescanQR
    case confirmMacPermission
    case restartLocalService
    case reconnectNow
}

public struct LunaUserFacingError: Error, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case connectionTimeout
        case differentNetwork
        case localNetworkDenied
        case cameraDenied
        case unrecognizedQR
        case expiredQR
        case authExpired
        case noInternet
        case macPermissionBlocked
        case portConflict
        case midChatDisconnected
    }

    public var id: String { kind.rawValue }
    public let kind: Kind
    public let title: String
    public let detail: String
    public let primaryButtonTitle: String
    public let primaryAction: LunaErrorRecoveryAction
    public let secondaryButtonTitle: String
    public let secondaryAction: LunaErrorRecoveryAction

    public init(
        kind: Kind,
        title: String,
        detail: String,
        primaryButtonTitle: String,
        primaryAction: LunaErrorRecoveryAction,
        secondaryButtonTitle: String,
        secondaryAction: LunaErrorRecoveryAction
    ) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.primaryButtonTitle = primaryButtonTitle
        self.primaryAction = primaryAction
        self.secondaryButtonTitle = secondaryButtonTitle
        self.secondaryAction = secondaryAction
    }
}

public enum LunaErrorCatalog {
    public static func error(for kind: LunaUserFacingError.Kind) -> LunaUserFacingError {
        switch kind {
        case .connectionTimeout:
            return LunaUserFacingError(
                kind: .connectionTimeout,
                title: "暂时联系不上你的电脑",
                detail: "请确认电脑已开机，且 Luna 电脑端正在运行。",
                primaryButtonTitle: "再试一次",
                primaryAction: .retry,
                secondaryButtonTitle: "看怎么打开电脑端",
                secondaryAction: .openMacGuide
            )
        case .differentNetwork:
            return LunaUserFacingError(
                kind: .differentNetwork,
                title: "手机和电脑不在同一个网络",
                detail: "请把手机连上和电脑一样的 Wi-Fi，或在电脑端开启「外出远程连接」。",
                primaryButtonTitle: "已连好同 Wi-Fi，再试一次",
                primaryAction: .retry,
                secondaryButtonTitle: "教我开启外出连接",
                secondaryAction: .openRemoteGuide
            )
        case .localNetworkDenied:
            return LunaUserFacingError(
                kind: .localNetworkDenied,
                title: "需要允许访问本地网络",
                detail: "这样手机才能和同一 Wi-Fi 下的电脑直接连接，速度最快。",
                primaryButtonTitle: "去系统设置打开",
                primaryAction: .openAppSettings,
                secondaryButtonTitle: "改用远程连接重试",
                secondaryAction: .retryRemoteOnly
            )
        case .cameraDenied:
            return LunaUserFacingError(
                kind: .cameraDenied,
                title: "需要相机权限才能扫码",
                detail: "仅用于扫描电脑上的连接二维码，不会保存画面。",
                primaryButtonTitle: "去系统设置打开相机",
                primaryAction: .openAppSettings,
                secondaryButtonTitle: "从相册选二维码",
                secondaryAction: .pickFromAlbum
            )
        case .unrecognizedQR:
            return LunaUserFacingError(
                kind: .unrecognizedQR,
                title: "这不是 Luna 的连接二维码",
                detail: "请对准电脑屏幕上 Luna 显示的专属二维码重新扫描。",
                primaryButtonTitle: "重新扫码",
                primaryAction: .rescanQR,
                secondaryButtonTitle: "从相册选二维码",
                secondaryAction: .pickFromAlbum
            )
        case .expiredQR:
            return LunaUserFacingError(
                kind: .expiredQR,
                title: "这个二维码已经过期了",
                detail: "为了保护隐私，二维码会自动更新。请在电脑上点「刷新二维码」后再扫。",
                primaryButtonTitle: "重新扫码",
                primaryAction: .rescanQR,
                secondaryButtonTitle: "高级连接",
                secondaryAction: .openAdvancedConnect
            )
        case .authExpired:
            return LunaUserFacingError(
                kind: .authExpired,
                title: "连接口令已经失效",
                detail: "电脑端更新过连接信息，扫一下电脑的新二维码就能立刻恢复，聊天记录不会丢。",
                primaryButtonTitle: "扫码重新直连",
                primaryAction: .rescanQR,
                secondaryButtonTitle: "高级连接更新口令",
                secondaryAction: .openAdvancedConnect
            )
        case .noInternet:
            return LunaUserFacingError(
                kind: .noInternet,
                title: "手机现在没有连上网",
                detail: "请检查 Wi-Fi 或移动网络是否已打开，连上网后会自动恢复。",
                primaryButtonTitle: "再试一次",
                primaryAction: .retry,
                secondaryButtonTitle: "去系统设置检查网络",
                secondaryAction: .openNetworkSettings
            )
        case .macPermissionBlocked:
            return LunaUserFacingError(
                kind: .macPermissionBlocked,
                title: "电脑还需要点一下「允许」",
                detail: "刚弹出的系统窗口请点「允许」，这样手机才能安全直连这台电脑。",
                primaryButtonTitle: "我点好允许了，继续",
                primaryAction: .confirmMacPermission,
                secondaryButtonTitle: "重新弹出授权提示",
                secondaryAction: .retry
            )
        case .portConflict:
            return LunaUserFacingError(
                kind: .portConflict,
                title: "正在自动换一条空闲通道",
                detail: "无需任何操作，系统已自动避开冲突，几秒内就好。",
                primaryButtonTitle: "一键重启助手服务",
                primaryAction: .restartLocalService,
                secondaryButtonTitle: "查看帮助",
                secondaryAction: .openMacGuide
            )
        case .midChatDisconnected:
            return LunaUserFacingError(
                kind: .midChatDisconnected,
                title: "刚刚和电脑断了一下线",
                detail: "正在后台自动帮你接回来，消息不会丢。",
                primaryButtonTitle: "立即重连",
                primaryAction: .reconnectNow,
                secondaryButtonTitle: "再试一次",
                secondaryAction: .retry
            )
        }
    }

    public static func map(
        statusCode: Int? = nil,
        urlErrorCode: URLError.Code? = nil,
        posixErrorCode: Int? = nil,
        isMidChat: Bool = false,
        hasOnlyLocalEndpoints: Bool = false,
        isOnCellularOnly: Bool = false,
        isLocalNetworkPermissionSuspected: Bool = false,
        isPairCodeExpired: Bool = false
    ) -> LunaUserFacingError {
        if isPairCodeExpired { return error(for: .expiredQR) }
        if isLocalNetworkPermissionSuspected { return error(for: .localNetworkDenied) }
        if let posix = posixErrorCode, posix == 65 /* EHOSTUNREACH */ || posix == 1 /* EPERM */ {
            if hasOnlyLocalEndpoints && !isOnCellularOnly { return error(for: .localNetworkDenied) }
        }
        if let code = statusCode {
            if code == 401 || code == 403 { return error(for: .authExpired) }
            if code == 410 { return error(for: .expiredQR) }
            if code >= 500 { return error(for: isMidChat ? .midChatDisconnected : .connectionTimeout) }
        }
        if let urlCode = urlErrorCode {
            switch urlCode {
            case .notConnectedToInternet, .dataNotAllowed:
                return error(for: .noInternet)
            case .networkConnectionLost:
                return error(for: isMidChat ? .midChatDisconnected : .noInternet)
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                if hasOnlyLocalEndpoints { return error(for: isOnCellularOnly ? .differentNetwork : .differentNetwork) }
                return error(for: isMidChat ? .midChatDisconnected : .connectionTimeout)
            case .timedOut:
                if hasOnlyLocalEndpoints && isOnCellularOnly { return error(for: .differentNetwork) }
                return error(for: isMidChat ? .midChatDisconnected : .connectionTimeout)
            default:
                break
            }
        }
        if hasOnlyLocalEndpoints && isOnCellularOnly {
            return error(for: .differentNetwork)
        }
        return error(for: isMidChat ? .midChatDisconnected : .connectionTimeout)
    }

    public static func map(
        error rawError: Error,
        isMidChat: Bool = false,
        hasOnlyLocalEndpoints: Bool = false,
        isOnCellularOnly: Bool = false
    ) -> LunaUserFacingError {
        let nsErr = rawError as NSError
        let isLocalDenied = (nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == 1 || nsErr.code == 50 || nsErr.code == 65))
            || nsErr.localizedDescription.lowercased().contains("local network")
        if let urlErr = rawError as? URLError {
            let underlyingPosix = (urlErr.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
                $0.domain == NSPOSIXErrorDomain ? $0.code : nil
            }
            return map(
                urlErrorCode: urlErr.code,
                posixErrorCode: underlyingPosix,
                isMidChat: isMidChat,
                hasOnlyLocalEndpoints: hasOnlyLocalEndpoints,
                isOnCellularOnly: isOnCellularOnly,
                isLocalNetworkPermissionSuspected: isLocalDenied
            )
        }
        return map(
            posixErrorCode: nsErr.domain == NSPOSIXErrorDomain ? nsErr.code : nil,
            isMidChat: isMidChat,
            hasOnlyLocalEndpoints: hasOnlyLocalEndpoints,
            isOnCellularOnly: isOnCellularOnly,
            isLocalNetworkPermissionSuspected: isLocalDenied
        )
    }
}

// MARK: - 2. 四格式扫码直连解析器（v3 > openmausbot://pair > v2 > v1）

public enum LunaPairCodeFormat: String, Equatable, Sendable {
    case lunaPairV3 = "luna-pair-v3"
    case openMausBotNative = "openmausbot-pair"
    case lunaUnifiedV2 = "luna-unified-v2"
    case lunaMulticaV1 = "luna-multica-v1"
}

public struct LunaPairEndpointSpec: Equatable, Hashable, Sendable {
    public let kind: LunaPairEndpointKind
    public let url: String
    public let priority: Int
    public let certFingerprint: String?

    public init(kind: LunaPairEndpointKind, url: String, priority: Int? = nil, certFingerprint: String? = nil) {
        self.kind = kind
        self.url = url
        self.priority = priority ?? kind.defaultPriority
        let trimmed = certFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.certFingerprint = (trimmed?.isEmpty == false) ? trimmed : nil
    }
}

public enum LunaPairEndpointKind: String, CaseIterable, Hashable, Sendable {
    case lan = "lan"
    case bonjour = "bonjour"
    case ipv6Direct = "ipv6_direct"
    case tailnet = "tailnet"
    case tunnel = "tunnel"
    case publicEndpoint = "public"

    public var isLocalNetwork: Bool { self == .lan || self == .bonjour }
    public var isDirectChannel: Bool { self == .lan || self == .bonjour || self == .ipv6Direct }

    /// 三级竞速分层：1 = 家内局域网/Bonjour，2 = 室外公网 IPv6 直连，3 = 云端中转托底
    public var raceTier: Int {
        switch self {
        case .lan, .bonjour: return 1
        case .ipv6Direct: return 2
        case .tailnet, .tunnel, .publicEndpoint: return 3
        }
    }

    public var defaultPriority: Int {
        switch self {
        case .lan: return 10
        case .bonjour: return 20
        case .ipv6Direct: return 25
        case .tailnet: return 30
        case .tunnel: return 40
        case .publicEndpoint: return 50
        }
    }

    /// 零黑话通道状态徽章文案（遵循 apple-pm-ux v2，严禁暴露 IP、端口或技术黑话）
    public var channelBadgeText: String {
        switch self {
        case .lan, .bonjour: return "家里极速直连"
        case .ipv6Direct: return "外出直连中"
        case .tailnet, .tunnel, .publicEndpoint: return "安全云端通道"
        }
    }

    public var channelSymbolName: String {
        switch self {
        case .lan, .bonjour: return "house.fill"
        case .ipv6Direct: return "bolt.fill"
        case .tailnet, .tunnel, .publicEndpoint: return "cloud.fill"
        }
    }

    public static func parseRawKind(_ raw: String?) -> LunaPairEndpointKind? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else { return nil }
        if let exact = LunaPairEndpointKind(rawValue: normalized) {
            return exact
        }
        switch normalized {
        case "lan_direct", "lan-direct", "landirect":
            return .lan
        case "ipv6-direct", "ipv6direct", "ipv6":
            return .ipv6Direct
        case "relay":
            return .publicEndpoint
        default:
            return nil
        }
    }
}

public struct LunaParsedPairPayload: Equatable, Sendable {
    public let format: LunaPairCodeFormat
    public let pairCode: String?
    public let legacyToken: String?
    public let expiresAtEpochSeconds: TimeInterval?
    public let envId: String?
    public let serverId: String?
    public let directConnectCertFingerprint: String?
    public let hostName: String?
    public let endpoints: [LunaPairEndpointSpec]
    public let e2eePubKey: String?
    public let e2eeRoomId: String?
    public let e2eeRelayURL: String?
    public let relayBaseURL: String?
    public let relayAPIKey: String?
    public let relayAPIFormat: String?
    public let remoteConfigURL: String?
    public let remoteConfigToken: String?
    public let announcementURL: String?
    public let knowledgeDirs: [String]
    public let projectDirs: [String]
    public let filteredLoopbackOnly: Bool

    public init(
        format: LunaPairCodeFormat,
        pairCode: String?,
        legacyToken: String?,
        expiresAtEpochSeconds: TimeInterval?,
        envId: String?,
        serverId: String? = nil,
        directConnectCertFingerprint: String? = nil,
        hostName: String?,
        endpoints: [LunaPairEndpointSpec],
        e2eePubKey: String?,
        e2eeRoomId: String?,
        e2eeRelayURL: String?,
        relayBaseURL: String?,
        relayAPIKey: String?,
        relayAPIFormat: String?,
        remoteConfigURL: String?,
        remoteConfigToken: String?,
        announcementURL: String?,
        knowledgeDirs: [String],
        projectDirs: [String],
        filteredLoopbackOnly: Bool
    ) {
        self.format = format
        self.pairCode = pairCode
        self.legacyToken = legacyToken
        self.expiresAtEpochSeconds = expiresAtEpochSeconds
        self.envId = envId
        self.serverId = serverId
        self.directConnectCertFingerprint = directConnectCertFingerprint
        self.hostName = hostName
        self.endpoints = endpoints
        self.e2eePubKey = e2eePubKey
        self.e2eeRoomId = e2eeRoomId
        self.e2eeRelayURL = e2eeRelayURL
        self.relayBaseURL = relayBaseURL
        self.relayAPIKey = relayAPIKey
        self.relayAPIFormat = relayAPIFormat
        self.remoteConfigURL = remoteConfigURL
        self.remoteConfigToken = remoteConfigToken
        self.announcementURL = announcementURL
        self.knowledgeDirs = knowledgeDirs
        self.projectDirs = projectDirs
        self.filteredLoopbackOnly = filteredLoopbackOnly
    }

    public var requiresOneTimeRedemption: Bool {
        if let code = pairCode, !code.isEmpty { return true }
        return false
    }

    public func isExpired(now: Date = Date()) -> Bool {
        guard let exp = expiresAtEpochSeconds, exp > 0 else { return false }
        return now.timeIntervalSince1970 > exp
    }
}

public enum LunaPairPayloadParser {
    public static func isLoopbackHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return low == "127.0.0.1" || low == "localhost" || low == "::1" || low == "[::1]"
    }

    public static func isLocalNetworkHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.hasSuffix(".local") { return true }
        let parts = low.split(separator: ".")
        guard parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else { return false }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        return false
    }

    public static func isIPv6LiteralHost(_ host: String) -> Bool {
        let low = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        guard low.contains(":"), low != "::1" else { return false }
        // 链路本地地址 fe80:: 不作为公网 IPv6 直连
        if low.hasPrefix("fe80:") { return false }
        return true
    }

    public static func isIPv6LiteralEndpoint(_ urlString: String) -> Bool {
        guard let host = URL(string: urlString)?.host else { return false }
        return isIPv6LiteralHost(host)
    }

    /// 判断直连端点是否使用自签证书并需要 SPKI 公钥指纹强校验：
    /// - 仅局域网 IP / `.local` 与裸 IPv6 字面量（如 `https://192.168.x.x:port`、`https://[2408:...]:port`）使用自签证书；
    /// - 正规域名（含 `v6.xxx` / `ipv6.xxx` 等使用公共 CA 证书的 IPv6 直连域名，以及公网中转域名）一律走系统公共 CA，严禁绑定自签 SPKI 指纹。
    public static func requiresDirectTLSPinning(urlString: String, kind: LunaPairEndpointKind) -> Bool {
        guard kind.isDirectChannel,
              let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        return isLocalNetworkHost(host) || isIPv6LiteralHost(host)
    }

    public static func inferEndpointKind(from urlString: String, explicitKind: String? = nil) -> LunaPairEndpointKind {
        if let parsed = LunaPairEndpointKind.parseRawKind(explicitKind) {
            return parsed
        }
        guard let host = URL(string: urlString)?.host?.lowercased() else { return .publicEndpoint }
        if host.hasSuffix(".local") { return .bonjour }
        if isLocalNetworkHost(host) { return .lan }
        if isIPv6LiteralHost(host) || host.hasPrefix("v6.") || host.hasPrefix("ipv6.") { return .ipv6Direct }
        if host.hasSuffix(".ts.net") || host.contains("tailscale") { return .tailnet }
        if host.hasSuffix(".openmausbot.app") || host.contains("trycloudflare.com") { return .tunnel }
        return .publicEndpoint
    }

    /// 供零黑话通道状态徽章展示的归类：Mac 连本机回环（127.0.0.1 / localhost / ::1）归为 `.lan`（显示「家里极速直连」）
    public static func resolveDisplayEndpointKind(from urlString: String) -> LunaPairEndpointKind {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .publicEndpoint }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        if let host = URL(string: normalized)?.host, isLoopbackHost(host) {
            return .lan
        }
        return inferEndpointKind(from: normalized)
    }

    /// 校验扫码直连端点：严禁回环地址入码；公网/远程通道强制 https://；仅私网 IP 与 .local 允许 http://
    public static func sanitizeEndpoint(
        url rawURL: String,
        explicitKind: String? = nil,
        priority: Int? = nil,
        certFingerprint: String? = nil
    ) -> (spec: LunaPairEndpointSpec?, wasLoopback: Bool) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return (nil, false) }
        let normalized: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            normalized = trimmed
        } else if let host = URL(string: "http://\(trimmed)")?.host, isLoopbackHost(host) || isLocalNetworkHost(host) {
            normalized = "http://\(trimmed)"
        } else {
            normalized = "https://\(trimmed)"
        }
        guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            return (nil, false)
        }
        if isLoopbackHost(host) { return (nil, true) }
        let kind = inferEndpointKind(from: normalized, explicitKind: explicitKind)
        if kind.isLocalNetwork {
            guard (scheme == "http" || scheme == "https"), isLocalNetworkHost(host) else { return (nil, false) }
        } else {
            guard scheme == "https" else { return (nil, false) }
        }
        let safeFP: String? = requiresDirectTLSPinning(urlString: normalized, kind: kind) ? certFingerprint : nil
        return (LunaPairEndpointSpec(kind: kind, url: normalized, priority: priority ?? kind.defaultPriority, certFingerprint: safeFP), false)
    }

    public static func decodeBase64URL(_ raw: String) -> Data? {
        var std = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while std.count % 4 != 0 { std.append("=") }
        return Data(base64Encoded: std)
    }

    public static func encodeBase64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 生成 `luna-agent://pair?v=3&d=<base64url>` 紧凑扫码直连链接（严禁包含 127.0.0.1 / 长期主 Token）
    public static func buildV3PairURL(
        pairCode: String,
        expiresAtEpochSeconds: TimeInterval,
        envId: String?,
        serverId: String? = nil,
        directConnectCertFingerprint: String? = nil,
        hostName: String?,
        endpoints: [LunaPairEndpointSpec],
        e2eePubKey: String? = nil,
        e2eeRoomId: String? = nil,
        relayBaseURL: String? = nil,
        remoteConfigURL: String? = nil,
        knowledgeDirs: [String] = [],
        projectDirs: [String] = []
    ) -> String? {
        let cleanCode = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else { return nil }
        let sharedDirectFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(directConnectCertFingerprint)
            ?? endpoints.compactMap { ep -> String? in
                guard ep.kind.isDirectChannel else { return nil }
                return LunaSPKIFingerprintVerifier.normalizedValidFingerprint(ep.certFingerprint)
            }.first
        var seen: Set<String> = []
        let validEndpoints: [[String: Any]] = endpoints.compactMap { ep in
            let validEPFP = ep.kind.isDirectChannel
                ? (LunaSPKIFingerprintVerifier.normalizedValidFingerprint(ep.certFingerprint) ?? sharedDirectFP)
                : nil
            let res = sanitizeEndpoint(
                url: ep.url,
                explicitKind: ep.kind.rawValue,
                priority: ep.priority,
                certFingerprint: validEPFP
            )
            guard let spec = res.spec, seen.insert(spec.url.lowercased()).inserted else { return nil }
            var item: [String: Any] = ["kind": spec.kind.rawValue, "url": spec.url, "p": spec.priority]
            // 仅当端点携带与顶层共享指纹不同的独立直连指纹时才写端点级 fp，避免二维码过密
            if spec.kind.isDirectChannel,
               spec.url.lowercased().hasPrefix("https://"),
               let fp = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(spec.certFingerprint),
               fp != sharedDirectFP {
                item["fp"] = fp
            }
            return item
        }
        guard !validEndpoints.isEmpty else { return nil }

        var payload: [String: Any] = [
            "v": 3,
            "type": "luna-direct-pair",
            "pairCode": cleanCode,
            "exp": Int(expiresAtEpochSeconds),
            "endpoints": validEndpoints
        ]
        if let envId = envId?.trimmingCharacters(in: .whitespacesAndNewlines), !envId.isEmpty { payload["envId"] = envId }
        if let srvId = serverId?.trimmingCharacters(in: .whitespacesAndNewlines), !srvId.isEmpty { payload["serverId"] = srvId }
        if let sharedDirectFP { payload["certFp"] = sharedDirectFP }
        if let host = hostName?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty { payload["host"] = host }
        if let pub = e2eePubKey?.trimmingCharacters(in: .whitespacesAndNewlines), !pub.isEmpty {
            var e2ee: [String: Any] = ["ver": 1, "pub": pub]
            if let room = e2eeRoomId?.trimmingCharacters(in: .whitespacesAndNewlines), !room.isEmpty { e2ee["room"] = room }
            payload["e2ee"] = e2ee
        }
        var extra: [String: Any] = [:]
        if let r = relayBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty { extra["relayBaseURL"] = r }
        if let rc = remoteConfigURL?.trimmingCharacters(in: .whitespacesAndNewlines), !rc.isEmpty { extra["remoteConfigURL"] = rc }
        if !knowledgeDirs.isEmpty { extra["knowledgeDirs"] = knowledgeDirs }
        if !projectDirs.isEmpty { extra["projectDirs"] = projectDirs }
        if !extra.isEmpty { payload["extra"] = extra }

        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return "luna-agent://pair?v=3&d=\(encodeBase64URL(data))"
    }

    public static let connectionKeyV3Prefix = "LUNA-KEY-3."
    public static let connectionKeyV2Prefix = "LUNA-KEY-2."

    /// 将配对二维码内容编码为适合微信/飞书/短信复制粘贴的紧凑连接密钥（不含 URL 特殊符号，避免折断）
    /// 默认仅放行 5 分钟一次性 v3 票据（`LUNA-KEY-3.`），禁止静默把包含永久凭据的 v2 静态载荷编码进剪贴板。
    /// 若调用方明确需要向后兼容旧版 v2 编码，须显式传 `allowLegacyV2: true`。
    public static func makeConnectionKey(from rawPairString: String, allowLegacyV2: Bool = false) -> String? {
        let trimmed = rawPairString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let comps = URLComponents(string: trimmed),
           comps.scheme?.lowercased() == "luna-agent",
           (comps.host?.lowercased() == "pair" || comps.path.lowercased().contains("pair")),
           let dVal = comps.queryItems?.first(where: { $0.name == "d" || $0.name == "data" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !dVal.isEmpty,
           parseV3(trimmed) != nil {
            return "\(connectionKeyV3Prefix)\(dVal)"
        }
        guard allowLegacyV2, parse(raw: trimmed) != nil, let data = trimmed.data(using: .utf8) else { return nil }
        return "\(connectionKeyV2Prefix)\(encodeBase64URL(data))"
    }

    private static func extractEmbeddedToken(in text: String, prefix: String) -> String? {
        guard let range = text.range(of: prefix, options: [.caseInsensitive]) else { return nil }
        let tail = text[range.upperBound...]
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_=")
        var result = ""
        for scalar in tail.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                break
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func extractEmbeddedPairURL(in text: String) -> String? {
        for scheme in ["luna-agent://pair", "openmausbot://pair"] {
            if let range = text.range(of: scheme, options: [.caseInsensitive]) {
                let tail = text[range.lowerBound...]
                let token = tail.prefix { ch in
                    !ch.isWhitespace && ch != "\"" && ch != "'" && ch != "`" && ch != "）" && ch != ")" && ch != ">"
                }
                if !token.isEmpty { return String(token) }
            }
        }
        return nil
    }

    /// 统一多格式解析：LUNA-KEY 连接密钥 > v3 > openmausbot://pair > v2 > v1
    public static func parse(raw: String) -> LunaParsedPairPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 0. 优先识别电脑端复制的 LUNA-KEY-3.<b64> / LUNA-KEY-2.<b64> 连接密钥（容忍前后附带文字）
        if let v3Body = extractEmbeddedToken(in: trimmed, prefix: connectionKeyV3Prefix) {
            if let parsed = parseV3("luna-agent://pair?v=3&d=\(v3Body)") {
                return parsed
            }
        }
        if let v2Body = extractEmbeddedToken(in: trimmed, prefix: connectionKeyV2Prefix),
           let decodedData = decodeBase64URL(v2Body),
           let decodedText = String(data: decodedData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !decodedText.isEmpty {
            if let v3 = parseV3(decodedText) { return v3 }
            if let omb = parseOpenMausBotURL(decodedText) { return omb }
            if let v2 = parseLegacyJSONOrURL(decodedText) { return v2 }
        }

        // 1. 优先解析 luna-agent://pair?v=3&d=... 或直接 JSON v3
        if let v3 = parseV3(trimmed) { return v3 }
        // 2. 上游官方 openmausbot://pair?...
        if let omb = parseOpenMausBotURL(trimmed) { return omb }
        // 3. 旧版 luna-unified-pair v2 JSON 或 ?data=<base64url>
        if let v2 = parseLegacyJSONOrURL(trimmed) { return v2 }
        // 4. 兜底：若粘贴了一整段带说明文字的配对链接，提取其中链接重试
        if let embeddedURL = extractEmbeddedPairURL(in: trimmed), embeddedURL != trimmed {
            if let v3 = parseV3(embeddedURL) { return v3 }
            if let omb = parseOpenMausBotURL(embeddedURL) { return omb }
            if let v2 = parseLegacyJSONOrURL(embeddedURL) { return v2 }
        }
        return nil
    }

    private static func firstString(in obj: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = (obj[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    private static func parseEpoch(_ raw: Any?) -> TimeInterval? {
        if let n = raw as? TimeInterval { return n > 10_000_000_000 ? n / 1000.0 : n }
        if let n = raw as? Int { return n > 10_000_000_000 ? TimeInterval(n) / 1000.0 : TimeInterval(n) }
        if let s = raw as? String {
            if let d = TimeInterval(s) { return d > 10_000_000_000 ? d / 1000.0 : d }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let dt = iso.date(from: s) { return dt.timeIntervalSince1970 }
            iso.formatOptions = [.withInternetDateTime]
            if let dt = iso.date(from: s) { return dt.timeIntervalSince1970 }
        }
        return nil
    }

    private static func parseV3(_ trimmed: String) -> LunaParsedPairPayload? {
        var jsonObj: [String: Any]?
        if let comps = URLComponents(string: trimmed),
           comps.scheme?.lowercased() == "luna-agent",
           (comps.host?.lowercased() == "pair" || comps.path.lowercased().contains("pair")),
           let dVal = comps.queryItems?.first(where: { $0.name == "d" || $0.name == "data" })?.value,
           let data = decodeBase64URL(dVal),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            jsonObj = obj
        } else if let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  ((obj["v"] as? Int) == 3 || (obj["type"] as? String) == "luna-direct-pair") {
            jsonObj = obj
        }

        guard let obj = jsonObj else { return nil }
        let pairCode = firstString(in: obj, keys: ["pairCode", "code", "credential", "token"])
        let exp = parseEpoch(obj["exp"] ?? obj["expiresAt"])
        let envId = firstString(in: obj, keys: ["envId", "environmentId"])
        let serverId = firstString(in: obj, keys: ["serverId", "directConnectServerId"])
        let topLevelCertFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(
            firstString(in: obj, keys: ["certFp", "certFingerprint", "directConnectCertFingerprint"])
        )
        let hostName = firstString(in: obj, keys: ["host", "hostName", "name"])

        var specs: [LunaPairEndpointSpec] = []
        var seen: Set<String> = []
        var sawLoopback = false
        if let arr = obj["endpoints"] as? [[String: Any]] {
            for item in arr {
                guard let u = firstString(in: item, keys: ["url", "address"]) else { continue }
                let k = firstString(in: item, keys: ["kind", "type"])
                let p = (item["p"] as? Int) ?? (item["priority"] as? Int)
                let itemFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(
                    firstString(in: item, keys: ["fp", "certFp", "certFingerprint"])
                )
                let effectiveFP = itemFP ?? topLevelCertFP
                let res = sanitizeEndpoint(url: u, explicitKind: k, priority: p, certFingerprint: effectiveFP)
                if res.wasLoopback { sawLoopback = true }
                if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted { specs.append(spec) }
            }
        } else if let strArr = obj["endpoints"] as? [String] {
            for u in strArr {
                let res = sanitizeEndpoint(url: u, certFingerprint: topLevelCertFP)
                if res.wasLoopback { sawLoopback = true }
                if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted { specs.append(spec) }
            }
        }
        specs.sort { $0.priority < $1.priority }

        let e2eeDict = obj["e2ee"] as? [String: Any]
        let extraDict = obj["extra"] as? [String: Any]
        let kDirs = (extraDict?["knowledgeDirs"] as? [String]) ?? (obj["knowledgeDirs"] as? [String]) ?? []
        let pDirs = (extraDict?["projectDirs"] as? [String]) ?? (obj["projectDirs"] as? [String]) ?? []

        guard pairCode != nil || !specs.isEmpty || sawLoopback else { return nil }
        return LunaParsedPairPayload(
            format: .lunaPairV3,
            pairCode: pairCode,
            legacyToken: nil,
            expiresAtEpochSeconds: exp,
            envId: envId,
            serverId: serverId,
            directConnectCertFingerprint: topLevelCertFP ?? specs.first(where: { $0.kind.isDirectChannel && $0.certFingerprint != nil })?.certFingerprint,
            hostName: hostName,
            endpoints: specs,
            e2eePubKey: e2eeDict.flatMap { firstString(in: $0, keys: ["pub", "publicKey"]) } ?? firstString(in: obj, keys: ["e2eeMacPubKey", "mac_pub_key"]),
            e2eeRoomId: e2eeDict.flatMap { firstString(in: $0, keys: ["room", "roomId"]) } ?? firstString(in: obj, keys: ["e2eeRoomId", "roomId"]),
            e2eeRelayURL: e2eeDict.flatMap { firstString(in: $0, keys: ["relay", "relayURL"]) } ?? firstString(in: obj, keys: ["e2eeRelayURL"]),
            relayBaseURL: extraDict.flatMap { firstString(in: $0, keys: ["relayBaseURL"]) },
            relayAPIKey: extraDict.flatMap { firstString(in: $0, keys: ["relayAPIKey"]) },
            relayAPIFormat: extraDict.flatMap { firstString(in: $0, keys: ["relayAPIFormat"]) },
            remoteConfigURL: extraDict.flatMap { firstString(in: $0, keys: ["remoteConfigURL"]) },
            remoteConfigToken: extraDict.flatMap { firstString(in: $0, keys: ["remoteConfigToken"]) },
            announcementURL: extraDict.flatMap { firstString(in: $0, keys: ["announcementURL"]) },
            knowledgeDirs: kDirs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            projectDirs: pDirs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            filteredLoopbackOnly: specs.isEmpty && sawLoopback
        )
    }

    private static func parseOpenMausBotURL(_ trimmed: String) -> LunaParsedPairPayload? {
        guard let comps = URLComponents(string: trimmed),
              comps.scheme?.lowercased() == "openmausbot",
              (comps.host?.lowercased() == "pair" || comps.path.lowercased().contains("pair")) else { return nil }
        let items = comps.queryItems ?? []
        func q(_ names: [String]) -> String? {
            for n in names {
                if let v = items.first(where: { $0.name.lowercased() == n.lowercased() })?.value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                    return v
                }
            }
            return nil
        }
        let code = q(["token", "code", "credential", "pairCode"])
        let envId = q(["envId", "environmentId", "id"])
        let hostName = q(["host", "name", "label"])
        let exp = parseEpoch(q(["exp", "expiresAt"]))

        var rawURLs: [String] = []
        if let addr = q(["address", "url", "baseURL", "server"]) { rawURLs.append(addr) }
        if let eps = q(["endpoints"]) {
            if let data = eps.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [String] {
                rawURLs.append(contentsOf: arr)
            } else {
                rawURLs.append(contentsOf: eps.split(separator: ",").map(String.init))
            }
        }
        for item in items where item.name.lowercased() == "endpoint" {
            if let v = item.value, !v.isEmpty { rawURLs.append(v) }
        }

        var specs: [LunaPairEndpointSpec] = []
        var seen: Set<String> = []
        var sawLoopback = false
        for raw in rawURLs {
            let res = sanitizeEndpoint(url: raw)
            if res.wasLoopback { sawLoopback = true }
            if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted { specs.append(spec) }
        }
        specs.sort { $0.priority < $1.priority }
        guard code != nil || !specs.isEmpty || sawLoopback else { return nil }

        let isOneTime = code?.hasPrefix("omb_pair_") == true || (code?.count ?? 0) <= 12
        return LunaParsedPairPayload(
            format: .openMausBotNative,
            pairCode: isOneTime ? code : code,
            legacyToken: nil,
            expiresAtEpochSeconds: exp,
            envId: envId,
            hostName: hostName,
            endpoints: specs,
            e2eePubKey: nil, e2eeRoomId: nil, e2eeRelayURL: nil,
            relayBaseURL: nil, relayAPIKey: nil, relayAPIFormat: nil,
            remoteConfigURL: nil, remoteConfigToken: nil, announcementURL: nil,
            knowledgeDirs: [], projectDirs: [],
            filteredLoopbackOnly: specs.isEmpty && sawLoopback
        )
    }

    private static func parseLegacyJSONOrURL(_ trimmed: String) -> LunaParsedPairPayload? {
        var jsonObj: [String: Any]?
        if let d = trimmed.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            jsonObj = o
        } else if let comps = URLComponents(string: trimmed),
                  let b64 = comps.queryItems?.first(where: { $0.name == "data" })?.value,
                  let d = decodeBase64URL(b64),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            jsonObj = o
        }

        if let obj = jsonObj {
            let typeStr = (obj["type"] as? String)?.lowercased() ?? ""
            let isV1 = typeStr.contains("multica") || obj["ws"] != nil || (obj["v"] as? Int) == 1
            let mURL = firstString(in: obj, keys: ["mausBotURL", "baseURL", "baseUrl", "serverURL", "server", "url"])
            let mTok = firstString(in: obj, keys: ["mausBotToken", "token", "bearerToken", "apiKey"])
            let serverId = firstString(in: obj, keys: ["serverId", "directConnectServerId"])
            let topLevelCertFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(
                firstString(in: obj, keys: ["certFp", "certFingerprint", "directConnectCertFingerprint"])
            )
            var specs: [LunaPairEndpointSpec] = []
            var seen: Set<String> = []
            var sawLoopback = false
            if let arr = obj["endpoints"] as? [[String: Any]] {
                for item in arr {
                    guard let u = firstString(in: item, keys: ["url", "address"]) else { continue }
                    let k = firstString(in: item, keys: ["kind", "type"])
                    let p = (item["p"] as? Int) ?? (item["priority"] as? Int)
                    let itemFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(
                        firstString(in: item, keys: ["fp", "certFp", "certFingerprint"])
                    )
                    let res = sanitizeEndpoint(url: u, explicitKind: k, priority: p, certFingerprint: itemFP ?? topLevelCertFP)
                    if res.wasLoopback { sawLoopback = true }
                    if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted { specs.append(spec) }
                }
            }
            if let rawURL = mURL, !rawURL.isEmpty {
                let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let res = sanitizeEndpoint(url: cleanURL, certFingerprint: topLevelCertFP)
                if res.wasLoopback {
                    sawLoopback = true
                } else if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted {
                    specs.append(spec)
                } else if specs.isEmpty {
                    let kind = inferEndpointKind(from: cleanURL)
                    let fp: String? = requiresDirectTLSPinning(urlString: cleanURL, kind: kind) ? topLevelCertFP : nil
                    specs.append(LunaPairEndpointSpec(kind: kind, url: cleanURL, priority: kind.defaultPriority, certFingerprint: fp))
                }
            }
            guard !specs.isEmpty || sawLoopback else { return nil }
            specs.sort { $0.priority < $1.priority }
            var kDirs = (obj["knowledgeDirs"] as? [String]) ?? []
            if let vr = firstString(in: obj, keys: ["vaultRoot"]), !kDirs.contains(vr) { kDirs.insert(vr, at: 0) }
            let pDirs = (obj["projectDirs"] as? [String]) ?? []
            return LunaParsedPairPayload(
                format: isV1 ? .lunaMulticaV1 : .lunaUnifiedV2,
                pairCode: nil,
                legacyToken: mTok,
                expiresAtEpochSeconds: nil,
                envId: firstString(in: obj, keys: ["envId", "environmentId"]),
                serverId: serverId,
                directConnectCertFingerprint: topLevelCertFP ?? specs.first(where: { $0.kind.isDirectChannel && $0.certFingerprint != nil })?.certFingerprint,
                hostName: firstString(in: obj, keys: ["host", "name"]),
                endpoints: specs,
                e2eePubKey: firstString(in: obj, keys: ["e2eeMacPubKey", "mac_pub_key", "e2eePeerPubKey"]),
                e2eeRoomId: firstString(in: obj, keys: ["e2eeRoomId", "room_id", "roomId"]),
                e2eeRelayURL: firstString(in: obj, keys: ["e2eeRelayURL", "relay_url", "relayWebSocketURL"]),
                relayBaseURL: firstString(in: obj, keys: ["relayBaseURL"]),
                relayAPIKey: firstString(in: obj, keys: ["relayAPIKey"]),
                relayAPIFormat: firstString(in: obj, keys: ["relayAPIFormat"]),
                remoteConfigURL: firstString(in: obj, keys: ["remoteConfigURL", "groupBoardURL"]),
                remoteConfigToken: firstString(in: obj, keys: ["remoteConfigToken", "groupBoardToken"]),
                announcementURL: firstString(in: obj, keys: ["announcementURL"]),
                knowledgeDirs: kDirs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
                projectDirs: pDirs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
                filteredLoopbackOnly: specs.isEmpty && sawLoopback
            )
        }

        // 兜底旧 luna://pair?server=...&token=...
        if let comps = URLComponents(string: trimmed),
           let items = comps.queryItems,
           let s = items.first(where: { $0.name == "server" || $0.name == "url" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty {
            let tok = items.first(where: { $0.name == "token" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind = inferEndpointKind(from: s)
            return LunaParsedPairPayload(
                format: .lunaMulticaV1,
                pairCode: nil,
                legacyToken: tok,
                expiresAtEpochSeconds: nil,
                envId: nil,
                hostName: items.first(where: { $0.name == "host" || $0.name == "name" })?.value,
                endpoints: [LunaPairEndpointSpec(kind: kind, url: s, priority: kind.defaultPriority)],
                e2eePubKey: nil, e2eeRoomId: nil, e2eeRelayURL: nil,
                relayBaseURL: nil, relayAPIKey: nil, relayAPIFormat: nil,
                remoteConfigURL: nil, remoteConfigToken: nil, announcementURL: nil,
                knowledgeDirs: [], projectDirs: [],
                filteredLoopbackOnly: false
            )
        }
        return nil
    }
}

// MARK: - 2.5 ECDSA P-256 SPKI SHA-256 公钥指纹强校验与绑定表（防公共 Wi-Fi / 旁路由冒充）

public enum LunaSPKIFingerprintVerifier {
    /// ECDSA P-256 (prime256v1) SubjectPublicKeyInfo ASN.1 DER 固定 26 字节头部
    public static let ecP256SPKIHeader: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86,
        0x48, 0xCE, 0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A,
        0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03,
        0x42, 0x00
    ]

    /// 规范化主机名（去除空白、IPv6 方括号并小写；IPv6 字面量按 RFC 5952 压缩前导零）
    public static func normalizeHost(_ host: String) -> String {
        var trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        if let pct = trimmed.firstIndex(of: "%") {
            trimmed = String(trimmed[..<pct])
        }
        guard trimmed.contains(":") else { return trimmed }
        var addr = in6_addr()
        let parseResult = trimmed.withCString { cstr in
            inet_pton(AF_INET6, cstr, &addr)
        }
        guard parseResult == 1 else { return trimmed }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else {
            return trimmed
        }
        let utf8Bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: utf8Bytes, as: UTF8.self).lowercased()
    }

    /// 校验指纹字符串格式：`sha256:<64位小写hex>`
    public static func normalizedValidFingerprint(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              trimmed.hasPrefix("sha256:") else { return nil }
        let hexPart = trimmed.dropFirst(7)
        guard hexPart.count == 64 else { return nil }
        for ch in hexPart.utf8 {
            let isDigit = (ch >= 48 && ch <= 57)
            let isLowerHex = (ch >= 97 && ch <= 102)
            if !isDigit && !isLowerHex { return nil }
        }
        return trimmed
    }

    /// 常量时间比对两条规范化后的 SHA-256 指纹，防止时间侧信道
    public static func constantTimeFingerprintEquals(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let a = normalizedValidFingerprint(lhs),
              let b = normalizedValidFingerprint(rhs) else { return false }
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= (aBytes[i] ^ bBytes[i])
        }
        return diff == 0
    }

    /// ECDSA P-384 SubjectPublicKeyInfo ASN.1 DER 固定前缀（23 字节）
    private static let ecP384SPKIHeader: [UInt8] = [
        0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2a, 0x86,
        0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x05, 0x2b,
        0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00
    ]

    /// RSA AlgorithmIdentifier (rsaEncryption + NULL) ASN.1 DER（15 字节）
    private static let rsaAlgorithmIdentifier: [UInt8] = [
        0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
        0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00
    ]

    private static func derLengthBytes(_ length: Int) -> [UInt8] {
        if length < 0x80 {
            return [UInt8(length)]
        }
        var bytes: [UInt8] = []
        var remaining = length
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0xff), at: 0)
            remaining >>= 8
        }
        bytes.insert(UInt8(0x80 | bytes.count), at: 0)
        return bytes
    }

    /// 从 65 字节未压缩 ECDSA P-256 公钥（0x04 || X || Y）计算 `sha256:<64位小写hex>`
    public static func computeECP256SPKIFingerprint(rawPublicKeyData: Data) -> String? {
        guard rawPublicKeyData.count == 65, rawPublicKeyData.first == 0x04 else { return nil }
        var spki = Data(capacity: ecP256SPKIHeader.count + rawPublicKeyData.count)
        spki.append(contentsOf: ecP256SPKIHeader)
        spki.append(rawPublicKeyData)
        let digest = SHA256.hash(data: spki)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "sha256:\(hex)"
    }

    /// 从 97 字节未压缩 ECDSA P-384 公钥（0x04 || X || Y）计算 `sha256:<64位小写hex>`
    public static func computeECP384SPKIFingerprint(rawPublicKeyData: Data) -> String? {
        guard rawPublicKeyData.count == 97, rawPublicKeyData.first == 0x04 else { return nil }
        var spki = Data(capacity: ecP384SPKIHeader.count + rawPublicKeyData.count)
        spki.append(contentsOf: ecP384SPKIHeader)
        spki.append(rawPublicKeyData)
        let digest = SHA256.hash(data: spki)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "sha256:\(hex)"
    }

    /// 从 PKCS#1 RSAPublicKey DER 计算标准 SubjectPublicKeyInfo SHA-256 指纹（支持 RSA-2048/3072/4096）
    public static func computeRSASPKIFingerprint(pkcs1PublicKeyData: Data) -> String? {
        guard !pkcs1PublicKeyData.isEmpty, pkcs1PublicKeyData.first == 0x30 else { return nil }
        // BIT STRING: 0x03 || len(1 + pkcs1.count) || 0x00 || pkcs1
        var bitString = Data()
        bitString.append(0x03)
        bitString.append(contentsOf: derLengthBytes(1 + pkcs1PublicKeyData.count))
        bitString.append(0x00)
        bitString.append(pkcs1PublicKeyData)

        let bodyLen = rsaAlgorithmIdentifier.count + bitString.count
        var spki = Data(capacity: 4 + bodyLen)
        spki.append(0x30)
        spki.append(contentsOf: derLengthBytes(bodyLen))
        spki.append(contentsOf: rsaAlgorithmIdentifier)
        spki.append(bitString)
        let digest = SHA256.hash(data: spki)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "sha256:\(hex)"
    }

    /// 从 SecTrust 提取叶证书公钥并计算 SPKI SHA-256 指纹（支持 ECDSA P-256 / ECDSA P-384 / RSA-2048+）
    public static func extractLeafSPKIFingerprint(from serverTrust: SecTrust) -> String? {
        guard let certChain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let leafCert = certChain.first,
              let pubKey = SecCertificateCopyKey(leafCert) else {
            return nil
        }
        var error: Unmanaged<CFError>?
        guard let rawKeyData = SecKeyCopyExternalRepresentation(pubKey, &error) as Data? else {
            return nil
        }
        if let attrs = SecKeyCopyAttributes(pubKey) as? [CFString: Any],
           let keyType = attrs[kSecAttrKeyType] as? String {
            let keyBits = attrs[kSecAttrKeySizeInBits] as? Int
            if keyType == (kSecAttrKeyTypeECSECPrimeRandom as String) {
                if keyBits == 384 || rawKeyData.count == 97 {
                    return computeECP384SPKIFingerprint(rawPublicKeyData: rawKeyData)
                }
                if keyBits == 256 || rawKeyData.count == 65 {
                    return computeECP256SPKIFingerprint(rawPublicKeyData: rawKeyData)
                }
                return nil
            }
            if keyType == (kSecAttrKeyTypeRSA as String) {
                return computeRSASPKIFingerprint(pkcs1PublicKeyData: rawKeyData)
            }
            return nil
        }
        return computeECP256SPKIFingerprint(rawPublicKeyData: rawKeyData)
            ?? computeECP384SPKIFingerprint(rawPublicKeyData: rawKeyData)
            ?? computeRSASPKIFingerprint(pkcs1PublicKeyData: rawKeyData)
    }

    /// 兼容旧名：提取叶证书 SPKI SHA-256 指纹（优先 ECDSA P-256，现已兼容 P-384 与 RSA）
    public static func extractLeafECP256SPKIFingerprint(from serverTrust: SecTrust) -> String? {
        extractLeafSPKIFingerprint(from: serverTrust)
    }
}

/// 线程安全的直连自签证书指纹绑定表（严格按 `(host, port)` 精确隔离，仅绑定带 certFingerprint 的直连端点；relay 正规域名绝不入表）
/// 启动即从磁盘轻量快照同步自举预载，彻底消除冷启动首包 -1202 竞态
public final class LunaDirectTLSPinningStore: @unchecked Sendable {
    public static let shared = LunaDirectTLSPinningStore(userDefaults: .standard)
    private static let persistedSnapshotKey = "luna.tls.pinnedDirectSnapshot.v1"

    private struct PersistedSnapshot: Codable {
        let hostPort: [String: String]
        let host: [String: String]?
    }

    private let lock = NSLock()
    private let userDefaults: UserDefaults?
    private let storageKey: String
    private var pinsByHostPort: [String: String] = [:]

    public init(userDefaults: UserDefaults? = nil, storageKey: String = "luna.tls.pinnedDirectSnapshot.v1") {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        if let ud = userDefaults,
           let data = ud.data(forKey: storageKey),
           let snap = try? JSONDecoder().decode(PersistedSnapshot.self, from: data) {
            self.pinsByHostPort = snap.hostPort
        }
    }

    /// 根据最新直连端点列表全量刷新指纹绑定表并持久化轻量快照
    public func replacePins(from specs: [LunaPairEndpointSpec]) {
        var nextHostPort: [String: String] = [:]
        for spec in specs {
            guard LunaPairPayloadParser.requiresDirectTLSPinning(urlString: spec.url, kind: spec.kind),
                  let validFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(spec.certFingerprint),
                  let url = URL(string: spec.url),
                  url.scheme?.lowercased() == "https",
                  let rawHost = url.host, !rawHost.isEmpty else {
                continue
            }
            let normHost = LunaSPKIFingerprintVerifier.normalizeHost(rawHost)
            let port = url.port ?? 443
            nextHostPort["\(normHost):\(port)"] = validFP
        }
        lock.lock()
        pinsByHostPort = nextHostPort
        let snap = PersistedSnapshot(hostPort: nextHostPort, host: nil)
        lock.unlock()
        persistSnapshot(snap)
    }

    /// 增量注册单条直连端点指纹（仅允许局域网 IP / `.local` / 裸 IPv6 字面量，严禁误绑正规域名；严格按 host:port 隔离）
    public func registerPin(urlString: String, fingerprint: String?) {
        guard let validFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(fingerprint),
              let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              let rawHost = url.host, !rawHost.isEmpty,
              LunaPairPayloadParser.isLocalNetworkHost(rawHost) || LunaPairPayloadParser.isIPv6LiteralHost(rawHost) else {
            return
        }
        let normHost = LunaSPKIFingerprintVerifier.normalizeHost(rawHost)
        let port = url.port ?? 443
        lock.lock()
        pinsByHostPort["\(normHost):\(port)"] = validFP
        let snap = PersistedSnapshot(hostPort: pinsByHostPort, host: nil)
        lock.unlock()
        persistSnapshot(snap)
    }

    /// 查询某 `(host, port)` 是否绑定了自签直连指纹（严格精确匹配 host:port，绝不跨端口误伤同主机其他服务）
    public func expectedFingerprint(host: String, port: Int) -> String? {
        let normHost = LunaSPKIFingerprintVerifier.normalizeHost(host)
        guard !normHost.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return pinsByHostPort["\(normHost):\(port)"]
    }

    public func clearAll() {
        lock.lock()
        pinsByHostPort.removeAll()
        lock.unlock()
        userDefaults?.removeObject(forKey: storageKey)
    }

    private func persistSnapshot(_ snap: PersistedSnapshot) {
        guard let ud = userDefaults else { return }
        if snap.hostPort.isEmpty {
            ud.removeObject(forKey: storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(snap) {
            ud.set(data, forKey: storageKey)
        }
    }
}

/// 统一 TLS 公钥指纹校验 + 重定向安全守卫 URLSessionDelegate：
/// - 命中已绑定自签直连端点（lan_direct / ipv6_direct）：强校验 SPKI SHA-256 指纹（EC P-256 / P-384 / RSA），不匹配立即 `.cancelAuthenticationChallenge`；
/// - 未命中（如 relay 域名）：调用 `.performDefaultHandling` 走系统默认公共 CA 校验；
/// - 重定向守卫：自签 SPKI 端点默认禁止重定向；HTTPS→HTTP 降级一律拒绝；跨源重定向强制剥离 `Authorization` / `Cookie` / `Proxy-Authorization` 头。
public final class LunaDirectTLSURLSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    public static let shared = LunaDirectTLSURLSessionDelegate(pinStore: .shared)

    private let pinStore: LunaDirectTLSPinningStore

    public init(pinStore: LunaDirectTLSPinningStore = .shared) {
        self.pinStore = pinStore
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let decision = Self.resolveRedirectDecision(
            originalURL: task.originalRequest?.url ?? response.url,
            newRequest: request,
            pinStore: pinStore
        )
        completionHandler(decision)
    }

    /// 重定向同源与防降级守卫纯函数：
    /// 1. 原端点命中自签 SPKI 钉扎 -> 默认拒绝重定向（返回 `nil`）；
    /// 2. 发生 HTTPS -> HTTP 协议降级 -> 拒绝重定向（返回 `nil`）；
    /// 3. 发生跨源（scheme / host / port 任一变化）-> 剥离 `Authorization`、`Cookie`、`Proxy-Authorization` 后再放行；
    /// 4. 严格同源 -> 原样放行。
    public static func resolveRedirectDecision(
        originalURL: URL?,
        newRequest: URLRequest,
        pinStore: LunaDirectTLSPinningStore = .shared
    ) -> URLRequest? {
        guard let originalURL, let nextURL = newRequest.url else {
            return nil
        }
        if let origHost = originalURL.host,
           let origPort = LunaSecureURLPolicy.effectivePort(for: originalURL),
           pinStore.expectedFingerprint(host: origHost, port: origPort) != nil {
            return nil
        }
        if LunaSecureURLPolicy.isHTTPSDowngrade(from: originalURL, to: nextURL) {
            return nil
        }
        if LunaSecureURLPolicy.isSameOrigin(originalURL, nextURL) {
            return newRequest
        }
        var sanitized = newRequest
        sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        sanitized.setValue(nil, forHTTPHeaderField: "Cookie")
        sanitized.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
        return sanitized
    }

    private func handleChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let host = challenge.protectionSpace.host
        let port = challenge.protectionSpace.port
        guard let expectedFP = pinStore.expectedFingerprint(host: host, port: port) else {
            // relay 等正规 HTTPS 域名必须走系统默认公共 CA 校验
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard let actualFP = LunaSPKIFingerprintVerifier.extractLeafSPKIFingerprint(from: serverTrust),
              LunaSPKIFingerprintVerifier.constantTimeFingerprintEquals(actualFP, expectedFP) else {
            // 指纹不匹配或证书异常：立即拒绝，绝不降级、绝不发送 Token
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }
}

// MARK: - 3. 双通道竞速选路纯函数（LAN 优先 + envId / serverId 防连错主机）

public struct LunaEndpointProbeOutcome: Equatable, Sendable {
    public let endpoint: LunaPairEndpointSpec
    public let reachable: Bool
    public let latencyMs: Int
    public let returnedEnvId: String?
    public let returnedServerId: String?
    public let hostName: String?
    public let errorCode: String?
    public let errorDetail: String?

    public init(
        endpoint: LunaPairEndpointSpec,
        reachable: Bool,
        latencyMs: Int,
        returnedEnvId: String? = nil,
        returnedServerId: String? = nil,
        hostName: String? = nil,
        errorCode: String? = nil,
        errorDetail: String? = nil
    ) {
        self.endpoint = endpoint
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.returnedEnvId = returnedEnvId
        self.returnedServerId = returnedServerId
        self.hostName = hostName
        self.errorCode = errorCode
        self.errorDetail = errorDetail
    }
}

public enum LunaEndpointRaceSelector {
    public static let lanPreferenceWindowMs = 600

    /// 从并发探针结果中选出最优通道：
    /// 1. 若提供 expectedServerId，端点必须返回完全一致的非空 serverId（防公共 Wi-Fi 冒充）；
    /// 2. 否则若提供 expectedEnvId，端点必须返回完全一致的非空 envId；
    /// 3. 在 600ms 内可达的局域网通道（lan / bonjour）绝对优先；
    /// 4. 否则选优先级最高且延迟最短的 HTTPS 通道（ipv6_direct > tailnet > tunnel > public），其次回退任意可达本地通道。
    public static func selectWinner(
        from outcomes: [LunaEndpointProbeOutcome],
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        lanWindowMs: Int = lanPreferenceWindowMs
    ) -> LunaEndpointProbeOutcome? {
        let expectedSrv = expectedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expectedEnv = expectedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valid = outcomes.filter { outcome in
            guard outcome.reachable else { return false }
            if !expectedSrv.isEmpty {
                let actualSrv = outcome.returnedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !actualSrv.isEmpty {
                    guard actualSrv == expectedSrv else { return false }
                } else if !expectedEnv.isEmpty {
                    // 兼容旧版服务端未返回 serverId 但返回了 envId 的情况
                    let actualEnv = outcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard !actualEnv.isEmpty, actualEnv == expectedEnv else { return false }
                } else {
                    return false
                }
            } else if !expectedEnv.isEmpty {
                let actualEnv = outcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !actualEnv.isEmpty, actualEnv == expectedEnv else { return false }
            }
            return true
        }
        guard !valid.isEmpty else { return nil }

        let fastLocal = valid
            .filter { $0.endpoint.kind.isLocalNetwork && $0.latencyMs <= lanWindowMs }
            .sorted { ($0.endpoint.priority, $0.latencyMs) < ($1.endpoint.priority, $1.latencyMs) }
        if let winner = fastLocal.first { return winner }

        let remote = valid
            .filter { !$0.endpoint.kind.isLocalNetwork }
            .sorted { ($0.endpoint.priority, $0.latencyMs) < ($1.endpoint.priority, $1.latencyMs) }
        if let winner = remote.first { return winner }

        return valid.sorted { ($0.endpoint.priority, $0.latencyMs) < ($1.endpoint.priority, $1.latencyMs) }.first
    }
}

// MARK: - 3.1 真 Happy Eyeballs 三级阶梯竞速引擎（T+0ms LAN → T+200ms IPv6 → T+500ms Relay + 早停取消）

public enum LunaHappyEyeballsRacer {
    public static let defaultLeadWindowMs: Int = 250
    /// 在家 LAN 保护窗：当 IPv6 先返回但 LAN 仍在途时，最多再给 LAN 220ms 机会，避免路由器 IPv6 回环抢跑赢过局域网直连
    public static let defaultLANProtectionWindowMs: Int = 220
    /// 直连（局域网 / IPv6）相对竞速起点的总优先等待上限（≤ 1.0s）：中转先返回时不再额外干等完整 1.5s，兼顾直连优先与黑洞秒落中转
    public static let directPreferenceWindowMs: Int = 1000
    /// VPN / 系统代理开启时直连优先等待上限（550ms）：中转探通后快速落到公网中转，避免被 VPN 黑洞直连拖死
    public static let vpnDirectPreferenceWindowMs: Int = 550
    public static let defaultTier1DelayMs: Int = 0
    public static let defaultTier2DelayMs: Int = 200
    public static let defaultTier3DelayMs: Int = 500
    /// P0-4 分级探测超时：L1 LAN 1.0s / L2 IPv6 1.5s / L3 公网中转 4.5s（VPN 代理态下放宽至 7.5s 覆盖代理握手延迟）
    public static let tier1TimeoutSeconds: TimeInterval = 1.0
    public static let tier2TimeoutSeconds: TimeInterval = 1.5
    public static let tier3TimeoutSeconds: TimeInterval = 4.5
    public static let tier3VPNTimeoutSeconds: TimeInterval = 7.5

    public static func timeoutSeconds(
        for kind: LunaPairEndpointKind,
        override: TimeInterval? = nil,
        isVPNOrProxyActive: Bool = false
    ) -> TimeInterval {
        if let override { return override }
        switch kind.raceTier {
        case 1: return tier1TimeoutSeconds
        case 2: return tier2TimeoutSeconds
        default: return isVPNOrProxyActive ? tier3VPNTimeoutSeconds : tier3TimeoutSeconds
        }
    }

    private enum RaceEvent: Sendable {
        case probe(LunaEndpointProbeOutcome)
        case leadWindowElapsed
        case lanProtectionElapsed
        case wakeTier(Int)
    }

    /// 过滤并规范化当前网络环境下的候选端点：
    /// - 蜂窝 5G（isOnCellularOnly == true）时直接跳过 lan/bonjour，杜绝干等局域网超时；
    /// - IPv6 处于熔断冷却期（skipIPv6Direct == true）时直接跳过 ipv6_direct，避免反复撞黑洞；
    /// - 去重并按 (priority, url) 升序排列。
    public static func filteredCandidates(
        _ candidates: [LunaPairEndpointSpec],
        isOnCellularOnly: Bool,
        skipIPv6Direct: Bool = false
    ) -> [LunaPairEndpointSpec] {
        var seen: Set<String> = []
        return candidates
            .filter { cand in
                if isOnCellularOnly && cand.kind.isLocalNetwork { return false }
                if skipIPv6Direct && cand.kind == .ipv6Direct { return false }
                let key = cand.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !key.isEmpty, seen.insert(key).inserted else { return false }
                return true
            }
            .sorted { ($0.priority, $0.url) < ($1.priority, $1.url) }
    }

    public static func isOutcomeAuthorized(
        _ outcome: LunaEndpointProbeOutcome,
        expectedEnvId: String?,
        expectedServerId: String? = nil
    ) -> Bool {
        guard outcome.reachable else { return false }
        let expectedSrv = expectedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expectedEnv = expectedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !expectedSrv.isEmpty {
            let actualSrv = outcome.returnedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !actualSrv.isEmpty {
                return actualSrv == expectedSrv
            }
            if !expectedEnv.isEmpty {
                let actualEnv = outcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return !actualEnv.isEmpty && actualEnv == expectedEnv
            }
            return false
        }
        if !expectedEnv.isEmpty {
            let actual = outcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !actual.isEmpty, actual == expectedEnv else { return false }
        }
        return true
    }

    /// 判断 `/api/luna/ping` 返回 200 后是否仍需回退探测 `/.well-known/openmausbot/environment` 补齐 `envId`：
    /// 当调用方要求核验 `expectedEnvId` 且 `ping` 未带 `envId`，同时未要求 `expectedServerId`（或 `ping` 也未带 `serverId`）时触发。
    public static func needsEnvironmentFallback(
        pingOutcome: LunaEndpointProbeOutcome,
        expectedEnvId: String?,
        expectedServerId: String?
    ) -> Bool {
        guard pingOutcome.reachable else { return false }
        let expectedEnv = expectedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !expectedEnv.isEmpty else { return false }
        let actualEnv = pingOutcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard actualEnv.isEmpty else { return false }
        let expectedSrv = expectedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if expectedSrv.isEmpty { return true }
        let actualSrv = pingOutcome.returnedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return actualSrv.isEmpty
    }

    /// 合并 `/api/luna/ping` 与回退 `/.well-known/openmausbot/environment` 的探测结果，保留 ping 测得的延迟与 serverId，并补齐 envId/hostName。
    public static func mergePingAndEnvironmentOutcome(
        ping: LunaEndpointProbeOutcome,
        environment: LunaEndpointProbeOutcome
    ) -> LunaEndpointProbeOutcome {
        guard environment.reachable else { return ping }
        let pingEnv = ping.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envEnv = environment.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mergedEnvId: String? = !pingEnv.isEmpty ? pingEnv : (!envEnv.isEmpty ? envEnv : nil)

        let pingSrv = ping.returnedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envSrv = environment.returnedServerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mergedSrvId: String? = !pingSrv.isEmpty ? pingSrv : (!envSrv.isEmpty ? envSrv : nil)

        let pingHost = ping.hostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envHost = environment.hostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mergedHost: String? = !pingHost.isEmpty ? pingHost : (!envHost.isEmpty ? envHost : nil)

        return LunaEndpointProbeOutcome(
            endpoint: ping.endpoint,
            reachable: true,
            latencyMs: max(1, ping.latencyMs),
            returnedEnvId: mergedEnvId,
            returnedServerId: mergedSrvId,
            hostName: mergedHost
        )
    }

    /// 计算各层阶梯延迟（毫秒）：
    /// - 存在 Tier 1（Wi-Fi）：Tier 1 = 0ms，Tier 2 = 200ms，Tier 3 = 500ms；
    /// - 无 Tier 1（如 5G 跳过 LAN）且存在 Tier 2：Tier 2 立即在 0ms 发起，Tier 3 在 300ms（tier3 - tier2）发起；
    /// - 仅有 Tier 3：Tier 3 立即在 0ms 发起。
    public static func resolvedStaggerDelays(
        hasTier1: Bool,
        hasTier2: Bool,
        tier1DelayMs: Int = defaultTier1DelayMs,
        tier2DelayMs: Int = defaultTier2DelayMs,
        tier3DelayMs: Int = defaultTier3DelayMs
    ) -> (tier1: Int, tier2: Int, tier3: Int) {
        if hasTier1 {
            return (max(0, tier1DelayMs), max(0, tier2DelayMs), max(0, tier3DelayMs))
        }
        if hasTier2 {
            let shiftedTier3 = max(0, tier3DelayMs - tier2DelayMs)
            return (0, 0, shiftedTier3)
        }
        return (0, 0, 0)
    }

    /// 经典并发领跑窗竞速（兼容既有测试与扫码场景）
    public static func race(
        candidates: [LunaPairEndpointSpec],
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        isOnCellularOnly: Bool = false,
        leadWindowMs: Int = defaultLeadWindowMs,
        timeoutSeconds: TimeInterval = 1.2,
        probe: @escaping @Sendable (LunaPairEndpointSpec, TimeInterval) async -> LunaEndpointProbeOutcome
    ) async -> LunaEndpointProbeOutcome? {
        let active = filteredCandidates(candidates, isOnCellularOnly: isOnCellularOnly)
        guard !active.isEmpty else { return nil }

        let initialPendingTier1 = active.filter { $0.kind.raceTier == 1 }.count
        let initialPendingTier2 = active.filter { $0.kind.raceTier == 2 }.count
        let initialPendingTier3 = active.filter { $0.kind.raceTier >= 3 }.count
        let needsLeadWindow = leadWindowMs > 0 && (
            (initialPendingTier1 > 0 && (initialPendingTier2 > 0 || initialPendingTier3 > 0))
            || (initialPendingTier2 > 0 && initialPendingTier3 > 0)
        )

        return await withTaskGroup(of: RaceEvent.self, returning: LunaEndpointProbeOutcome?.self) { group in
            for cand in active {
                group.addTask {
                    let result = await probe(cand, timeoutSeconds)
                    return .probe(result)
                }
            }
            if needsLeadWindow {
                let delayNs = UInt64(max(1, leadWindowMs)) * 1_000_000
                group.addTask {
                    try? await Task.sleep(nanoseconds: delayNs)
                    return .leadWindowElapsed
                }
            }

            var pendingTier1 = initialPendingTier1
            var pendingTier2 = initialPendingTier2
            var remainingProbes = active.count
            var leadExpired = !needsLeadWindow
            var validOutcomes: [LunaEndpointProbeOutcome] = []

            func pickBestValid() -> LunaEndpointProbeOutcome? {
                LunaEndpointRaceSelector.selectWinner(
                    from: validOutcomes,
                    expectedEnvId: expectedEnvId,
                    expectedServerId: expectedServerId,
                    lanWindowMs: max(LunaEndpointRaceSelector.lanPreferenceWindowMs, Int(timeoutSeconds * 1000))
                )
            }

            while let event = await group.next() {
                switch event {
                case .leadWindowElapsed:
                    leadExpired = true
                    if let winner = pickBestValid() {
                        group.cancelAll()
                        return winner
                    }

                case .wakeTier, .lanProtectionElapsed:
                    break

                case .probe(let outcome):
                    remainingProbes -= 1
                    switch outcome.endpoint.kind.raceTier {
                    case 1: pendingTier1 = max(0, pendingTier1 - 1)
                    case 2: pendingTier2 = max(0, pendingTier2 - 1)
                    default: break
                    }

                    if isOutcomeAuthorized(outcome, expectedEnvId: expectedEnvId, expectedServerId: expectedServerId) {
                        validOutcomes.append(outcome)
                        let tier = outcome.endpoint.kind.raceTier
                        let canWinImmediately: Bool
                        switch tier {
                        case 1:
                            canWinImmediately = true
                        case 2:
                            canWinImmediately = (pendingTier1 == 0) || leadExpired
                        default:
                            canWinImmediately = (pendingTier1 == 0 && pendingTier2 == 0) || leadExpired
                        }
                        if canWinImmediately, let winner = pickBestValid() {
                            group.cancelAll()
                            return winner
                        }
                    } else if !validOutcomes.isEmpty {
                        let bestSoFar = pickBestValid()
                        if let best = bestSoFar {
                            let bestTier = best.endpoint.kind.raceTier
                            let higherStillPending = (bestTier >= 2 && pendingTier1 > 0) || (bestTier >= 3 && pendingTier2 > 0)
                            if !higherStillPending || leadExpired {
                                group.cancelAll()
                                return best
                            }
                        }
                    }

                    if remainingProbes <= 0 {
                        group.cancelAll()
                        return pickBestValid()
                    }
                }
            }
            return pickBestValid()
        }
    }

    /// 三级阶梯竞速（T+0ms LAN 纯 IP → T+200ms IPv6 → T+500ms Relay）：
    /// - 分级超时：L1 1.0s / L2 1.5s / L3 4.5s（VPN 代理态下 L3 零延迟并发起跑、超时放宽至 7.5s、直连等待窗收敛至 550ms）；
    /// - 支持 IPv6 熔断跳过（skipIPv6Direct）；
    /// - 任一层有效胜出立即 `group.cancelAll()`，未启动的低层级零流量、零握手；
    /// - 任一高层级全部快速失败（如拒绝连接/指纹不匹配）时，立即提前唤醒下一层级，不干等定时器。
    public static func raceStaggered(
        candidates: [LunaPairEndpointSpec],
        expectedEnvId: String? = nil,
        expectedServerId: String? = nil,
        isOnCellularOnly: Bool = false,
        skipIPv6Direct: Bool = false,
        isVPNOrProxyActive: Bool = false,
        tier1DelayMs: Int = defaultTier1DelayMs,
        tier2DelayMs: Int = defaultTier2DelayMs,
        tier3DelayMs: Int = defaultTier3DelayMs,
        lanProtectionWindowMs: Int = defaultLANProtectionWindowMs,
        directPreferenceDeadlineMs: Int = directPreferenceWindowMs,
        timeoutSeconds: TimeInterval? = nil,
        onProbeCompleted: (@Sendable (LunaEndpointProbeOutcome) -> Void)? = nil,
        probe: @escaping @Sendable (LunaPairEndpointSpec, TimeInterval) async -> LunaEndpointProbeOutcome
    ) async -> LunaEndpointProbeOutcome? {
        let active = filteredCandidates(candidates, isOnCellularOnly: isOnCellularOnly, skipIPv6Direct: skipIPv6Direct)
        guard !active.isEmpty else { return nil }

        let tier1Specs = active.filter { $0.kind.raceTier == 1 }
        let tier2Specs = active.filter { $0.kind.raceTier == 2 }
        let tier3Specs = active.filter { $0.kind.raceTier >= 3 }
        let effectiveTier3DelayMs = isVPNOrProxyActive ? 0 : tier3DelayMs
        let effectiveDirectDeadlineMs = isVPNOrProxyActive
            ? min(directPreferenceDeadlineMs, vpnDirectPreferenceWindowMs)
            : directPreferenceDeadlineMs
        let delays = resolvedStaggerDelays(
            hasTier1: !tier1Specs.isEmpty,
            hasTier2: !tier2Specs.isEmpty,
            tier1DelayMs: tier1DelayMs,
            tier2DelayMs: tier2DelayMs,
            tier3DelayMs: effectiveTier3DelayMs
        )
        let raceStart = Date()

        return await withTaskGroup(of: RaceEvent.self, returning: LunaEndpointProbeOutcome?.self) { group in
            var startedTier2 = false
            var startedTier3 = false
            var pendingTier1 = tier1Specs.count
            var pendingTier2 = tier2Specs.count
            var remainingTotal = active.count
            var pendingIPv6Fallback: LunaEndpointProbeOutcome? = nil
            var pendingRelayFallback: LunaEndpointProbeOutcome? = nil
            var lanProtectionTimerStarted = false
            var directPreferenceTimerStarted = false

            func launchTier(_ specs: [LunaPairEndpointSpec]) {
                for cand in specs {
                    let candTimeout = Self.timeoutSeconds(
                        for: cand.kind,
                        override: timeoutSeconds,
                        isVPNOrProxyActive: isVPNOrProxyActive
                    )
                    group.addTask {
                        let outcome = await probe(cand, candTimeout)
                        return .probe(outcome)
                    }
                }
            }

            // T+0ms 启动首层
            if !tier1Specs.isEmpty {
                launchTier(tier1Specs)
            }
            if !tier2Specs.isEmpty {
                if delays.tier2 == 0 {
                    startedTier2 = true
                    launchTier(tier2Specs)
                } else {
                    let ns = UInt64(delays.tier2) * 1_000_000
                    group.addTask {
                        try? await Task.sleep(nanoseconds: ns)
                        return .wakeTier(2)
                    }
                }
            } else {
                startedTier2 = true
            }

            if !tier3Specs.isEmpty {
                if delays.tier3 == 0 {
                    startedTier3 = true
                    launchTier(tier3Specs)
                } else {
                    let ns = UInt64(delays.tier3) * 1_000_000
                    group.addTask {
                        try? await Task.sleep(nanoseconds: ns)
                        return .wakeTier(3)
                    }
                }
            } else {
                startedTier3 = true
            }

            while let event = await group.next() {
                switch event {
                case .lanProtectionElapsed:
                    if let ipv6Fallback = pendingIPv6Fallback {
                        group.cancelAll()
                        return ipv6Fallback
                    }

                case .leadWindowElapsed:
                    if let ipv6Fallback = pendingIPv6Fallback {
                        group.cancelAll()
                        return ipv6Fallback
                    }
                    if let fallback = pendingRelayFallback {
                        group.cancelAll()
                        return fallback
                    }

                case .wakeTier(let tier):
                    if tier == 2, !startedTier2, !tier2Specs.isEmpty {
                        startedTier2 = true
                        launchTier(tier2Specs)
                    } else if tier == 3, !startedTier3, !tier3Specs.isEmpty {
                        startedTier3 = true
                        launchTier(tier3Specs)
                    }

                case .probe(let outcome):
                    onProbeCompleted?(outcome)
                    remainingTotal -= 1
                    switch outcome.endpoint.kind.raceTier {
                    case 1: pendingTier1 = max(0, pendingTier1 - 1)
                    case 2: pendingTier2 = max(0, pendingTier2 - 1)
                    default: break
                    }

                    if isOutcomeAuthorized(outcome, expectedEnvId: expectedEnvId, expectedServerId: expectedServerId) {
                        if outcome.endpoint.kind.raceTier == 1 {
                            // Tier 1（局域网 LAN）一旦连通立刻胜出，取消其余探测
                            group.cancelAll()
                            return outcome
                        }
                        if outcome.endpoint.kind.raceTier == 2 {
                            // Tier 2（IPv6 直连）：若无 LAN 在途则立刻胜出；若 LAN 仍在途则保留 220ms LAN 保护窗防抢跑
                            if pendingIPv6Fallback == nil || outcome.latencyMs < (pendingIPv6Fallback?.latencyMs ?? Int.max) {
                                pendingIPv6Fallback = outcome
                            }
                            if pendingTier1 == 0 || lanProtectionWindowMs <= 0 {
                                group.cancelAll()
                                return pendingIPv6Fallback
                            }
                            if !lanProtectionTimerStarted {
                                lanProtectionTimerStarted = true
                                let waitMs = max(1, lanProtectionWindowMs)
                                group.addTask {
                                    try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
                                    return .lanProtectionElapsed
                                }
                            }
                            continue
                        }
                        // 公网中转先返回时：若仍有直连（LAN / IPv6）在途，仅等待至相对竞速起点 T0 的总截止窗（≤ 1.0s）
                        if pendingRelayFallback == nil || outcome.latencyMs < (pendingRelayFallback?.latencyMs ?? Int.max) {
                            pendingRelayFallback = outcome
                        }
                        let hasDirectPending = pendingTier1 > 0 || pendingTier2 > 0
                        if !hasDirectPending {
                            group.cancelAll()
                            return pendingIPv6Fallback ?? pendingRelayFallback
                        }
                        if !startedTier2 && pendingTier1 == 0 && !tier2Specs.isEmpty {
                            startedTier2 = true
                            launchTier(tier2Specs)
                        }
                        if !directPreferenceTimerStarted {
                            directPreferenceTimerStarted = true
                            let elapsedMs = Int(Date().timeIntervalSince(raceStart) * 1000)
                            let remainingWaitMs = max(0, effectiveDirectDeadlineMs - elapsedMs)
                            if remainingWaitMs == 0 {
                                group.cancelAll()
                                return pendingIPv6Fallback ?? pendingRelayFallback
                            }
                            group.addTask {
                                try? await Task.sleep(nanoseconds: UInt64(remainingWaitMs) * 1_000_000)
                                return .leadWindowElapsed
                            }
                        }
                        continue
                    }

                    // LAN 全部结束时，若已有已连通的 IPv6 直连兜底则立即返回（零干等保护窗）
                    if let ipv6Fallback = pendingIPv6Fallback, pendingTier1 == 0 {
                        group.cancelAll()
                        return ipv6Fallback
                    }

                    // 直连全部结束且无一可用时，若有已连通的中转兜底则立即返回（零干等）
                    if let fallback = pendingRelayFallback, pendingTier1 == 0, pendingTier2 == 0 {
                        group.cancelAll()
                        return fallback
                    }

                    // 高层级全部失败后，立即提前唤醒下一层级（不干等阶梯定时器）
                    if pendingTier1 == 0 && !startedTier2 && !tier2Specs.isEmpty {
                        startedTier2 = true
                        launchTier(tier2Specs)
                    } else if pendingTier1 == 0 && pendingTier2 == 0 && !startedTier3 && !tier3Specs.isEmpty {
                        startedTier3 = true
                        launchTier(tier3Specs)
                    }

                    if remainingTotal <= 0 {
                        group.cancelAll()
                        return pendingIPv6Fallback ?? pendingRelayFallback
                    }
                }
            }
            return pendingIPv6Fallback ?? pendingRelayFallback
        }
    }
}

// MARK: - 3.1b P0-4 IPv6 单路熔断冷却 + 粘滞滞回策略纯函数

public struct LunaIPv6CircuitBreaker: Sendable {
    public let failureThreshold: Int
    public let cooldownSteps: [TimeInterval]
    public var cooldownSeconds: TimeInterval { cooldownSteps.first ?? 30 }
    public let gracePeriodSeconds: TimeInterval
    private var lastNetworkSignature: String = ""
    public private(set) var consecutiveFailures: Int = 0
    public private(set) var tripCount: Int = 0
    public private(set) var openUntil: Date? = nil
    public private(set) var graceUntil: Date? = nil

    public init(
        failureThreshold: Int = 3,
        cooldownSteps: [TimeInterval] = [30, 120, 300],
        gracePeriodSeconds: TimeInterval = 3.0
    ) {
        self.failureThreshold = max(1, failureThreshold)
        let normalized = cooldownSteps.map { max(10, $0) }
        self.cooldownSteps = normalized.isEmpty ? [30, 120, 300] : normalized
        self.gracePeriodSeconds = max(0, gracePeriodSeconds)
    }

    public init(
        failureThreshold: Int = 3,
        cooldownSeconds: TimeInterval,
        gracePeriodSeconds: TimeInterval = 3.0
    ) {
        self.init(
            failureThreshold: failureThreshold,
            cooldownSteps: [max(10, cooldownSeconds)],
            gracePeriodSeconds: gracePeriodSeconds
        )
    }

    /// 当前阶梯对应的冷却时长（30s -> 120s -> 300s）
    public var currentCooldownSeconds: TimeInterval {
        guard tripCount > 0 else { return cooldownSteps.first ?? 30 }
        let idx = min(tripCount - 1, cooldownSteps.count - 1)
        return cooldownSteps[idx]
    }

    /// 网络接口 / supportsIPv6 / VPN 代理切换时调用：立即清空历史熔断与退避阶梯并开启切网宽限期（默认 3 秒），
    /// 避免 Wi-Fi 切 5G 瞬间蜂窝 IPv6 晚 1–2 秒就绪被误判为不可用。
    public mutating func markNetworkTransition(networkSignature: String, now: Date = Date()) {
        reset()
        lastNetworkSignature = networkSignature
        if gracePeriodSeconds > 0 {
            graceUntil = now.addingTimeInterval(gracePeriodSeconds)
        }
    }

    public func isInGracePeriod(now: Date = Date()) -> Bool {
        guard let until = graceUntil else { return false }
        return now < until
    }

    public mutating func isOpen(networkSignature: String, now: Date = Date()) -> Bool {
        if !lastNetworkSignature.isEmpty && lastNetworkSignature != networkSignature {
            markNetworkTransition(networkSignature: networkSignature, now: now)
            return false
        }
        lastNetworkSignature = networkSignature
        guard let until = openUntil else { return false }
        if now >= until {
            openUntil = nil
            consecutiveFailures = 0
            return false
        }
        return true
    }

    public mutating func recordFailure(networkSignature: String, now: Date = Date()) {
        if !lastNetworkSignature.isEmpty && lastNetworkSignature != networkSignature {
            markNetworkTransition(networkSignature: networkSignature, now: now)
        }
        lastNetworkSignature = networkSignature
        if isInGracePeriod(now: now) {
            return
        }
        if let until = openUntil {
            if now < until {
                // 冷却期内直接早退，防止并发失败击穿阶梯退避或累加残余失败次数
                return
            }
            // 冷却已过期，先清空上次熔断态与残余失败计数
            openUntil = nil
            consecutiveFailures = 0
        }
        consecutiveFailures += 1
        if consecutiveFailures >= failureThreshold {
            tripCount += 1
            let idx = min(tripCount - 1, cooldownSteps.count - 1)
            openUntil = now.addingTimeInterval(cooldownSteps[idx])
            consecutiveFailures = 0
        }
    }

    /// 仅当探测发起时的网络签名与当前网络签名一致时才应用结果，防止切网后旧网络在途回调污染新网络状态
    @discardableResult
    public mutating func applyProbeOutcome(
        succeeded: Bool,
        probeNetworkSignature: String,
        currentNetworkSignature: String,
        now: Date = Date()
    ) -> Bool {
        guard probeNetworkSignature == currentNetworkSignature else { return false }
        if succeeded {
            recordSuccess(networkSignature: probeNetworkSignature)
        } else {
            recordFailure(networkSignature: probeNetworkSignature, now: now)
        }
        return true
    }

    public mutating func recordSuccess(networkSignature: String) {
        lastNetworkSignature = networkSignature
        consecutiveFailures = 0
        tripCount = 0
        openUntil = nil
        graceUntil = nil
    }

    public func remainingCooldownSeconds(now: Date = Date()) -> Int {
        guard let until = openUntil, until > now else { return 0 }
        return max(1, Int(ceil(until.timeIntervalSince(now))))
    }

    public mutating func reset() {
        consecutiveFailures = 0
        tripCount = 0
        openUntil = nil
        graceUntil = nil
    }
}

public enum LunaRouteHysteresisPolicy {
    /// 当前通道健康（SSE 在线且延迟 < 1500ms）时，避免同层/相邻层抖动切流：
    /// - 局域网（LAN/Bonjour）或 IPv6 直连胜出（且延迟 < 1500ms）时，立即从公网中转切回直连，杜绝粘在中转；
    /// - 当前已在直连且健康时，不降级到公网中转；
    /// - 否则需连续 2 次探测延迟降低 >= 40% 且绝对差 >= 150ms 才允许切换。
    public static func shouldSwitchRoute(
        currentKind: LunaPairEndpointKind?,
        currentLatencyMs: Int?,
        isCurrentHealthy: Bool,
        candidateKind: LunaPairEndpointKind,
        candidateLatencyMs: Int,
        consecutiveBetterCount: Int
    ) -> Bool {
        guard isCurrentHealthy, let curKind = currentKind else { return true }
        if candidateKind.isLocalNetwork && !curKind.isLocalNetwork {
            return true
        }
        if candidateKind.isDirectChannel && !curKind.isDirectChannel && candidateLatencyMs < 1500 {
            return true
        }
        if curKind.isLocalNetwork && !candidateKind.isLocalNetwork {
            // 当前局域网健康时不降级到远程
            return false
        }
        if curKind.isDirectChannel && !candidateKind.isDirectChannel {
            // 当前 IPv6/局域网直连健康时不降级到公网中转
            return false
        }
        guard let curMs = currentLatencyMs, curMs < 1500 else { return true }
        let improvement = curMs - candidateLatencyMs
        let ratio = Double(improvement) / Double(max(1, curMs))
        return consecutiveBetterCount >= 2 && ratio >= 0.40 && improvement >= 150
    }
}

public enum LunaConnectionGracePolicy {
    public static let disconnectGraceSeconds: TimeInterval = 2.5
    public static let noNetworkGraceSeconds: TimeInterval = 1.0
    public static let minimumBannerDisplaySeconds: TimeInterval = 1.0

    public static func isWithinDisconnectGrace(
        disconnectedFor seconds: TimeInterval,
        isAuthExpired: Bool
    ) -> Bool {
        guard !isAuthExpired else { return false }
        return seconds < disconnectGraceSeconds
    }

    public static func shouldShowNoNetworkBanner(offlineFor seconds: TimeInterval) -> Bool {
        seconds >= noNetworkGraceSeconds
    }
}

// MARK: - 3.2 Bonjour / mDNS 服务解析与候选合并纯函数（零硬编码、防冒充校验）

public struct LunaBonjourDiscoveredService: Equatable, Hashable, Sendable {
    public let serviceName: String
    public let envId: String?
    public let endpoint: LunaPairEndpointSpec

    public init(serviceName: String, envId: String?, endpoint: LunaPairEndpointSpec) {
        self.serviceName = serviceName
        self.envId = envId
        self.endpoint = endpoint
    }
}

public enum LunaBonjourServiceParser {
    public static let serviceTypes: [String] = ["_luna-agent._tcp", "_openmausbot._tcp"]

    /// 解析 Bonjour 服务记录为安全局域网候选端点：
    /// - 必须提供非空 expectedEnvId 锚点（缺失或为空一律拒收，防止公共 Wi-Fi 冒充主机窃取 Token）；
    /// - 若 TXT 中自带 envId 但与 expectedEnvId 不匹配，直接丢弃；
    /// - 严禁解析或采信 TXT 中的任何口令/token 字段；
    /// - 仅允许合法局域网地址或 `.local` 主机名，严禁 127.0.0.1 / localhost。
    public static func parse(
        serviceName: String,
        txtRecord: [String: String],
        resolvedHost: String?,
        resolvedPort: Int?,
        expectedEnvId: String? = nil
    ) -> LunaBonjourDiscoveredService? {
        let expected = expectedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !expected.isEmpty else { return nil }

        let normalizedTXT: [String: String] = Dictionary(
            txtRecord.map { ($0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            uniquingKeysWith: { first, _ in first }
        )

        let txtEnvId = normalizedTXT["envid"] ?? normalizedTXT["env_id"] ?? normalizedTXT["id"]
        if let advertisedEnv = txtEnvId, !advertisedEnv.isEmpty, advertisedEnv != expected {
            return nil
        }

        let rawHost = (resolvedHost?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? normalizedTXT["host"]
            ?? sanitizeBonjourHostFallback(serviceName: serviceName)
        guard let host = rawHost?.trimmingCharacters(in: CharacterSet(charactersIn: ". ")),
              !host.isEmpty,
              !LunaPairPayloadParser.isLoopbackHost(host) else {
            return nil
        }

        let txtPort = normalizedTXT["port"].flatMap(Int.init)
        let port = resolvedPort ?? txtPort ?? 8799
        guard (1...65535).contains(port) else { return nil }

        let rawScheme = (normalizedTXT["scheme"] ?? "http").lowercased()
        let scheme = (rawScheme == "https") ? "https" : "http"
        let isDefaultPort = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let urlString = isDefaultPort ? "\(scheme)://\(hostPart)" : "\(scheme)://\(hostPart):\(port)"

        let preferredKind: LunaPairEndpointKind = host.lowercased().hasSuffix(".local") ? .bonjour : .lan
        let sanitized = LunaPairPayloadParser.sanitizeEndpoint(
            url: urlString,
            explicitKind: preferredKind.rawValue,
            priority: preferredKind.defaultPriority
        )
        guard let spec = sanitized.spec, spec.kind.isLocalNetwork else { return nil }
        return LunaBonjourDiscoveredService(
            serviceName: serviceName,
            envId: txtEnvId?.isEmpty == false ? txtEnvId : nil,
            endpoint: spec
        )
    }

    private static func sanitizeBonjourHostFallback(serviceName: String) -> String? {
        let trimmed = serviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasSuffix(".local") { return trimmed }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let cleaned = trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let label = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !label.isEmpty else { return nil }
        return "\(label).local"
    }
}

public enum LunaEndpointListMerger {
    /// 将老用户当前非空且非回环的单地址（如 api.mausBotURL / store.baseURL）按 inferEndpointKind 种子化合并进基线端点，
    /// 防止切流覆盖 mausBotURL 后永久丢失原有远程托底通道。
    public static func seededSpecs(
        existing: [LunaPairEndpointSpec],
        baselineURLs: [String]
    ) -> [LunaPairEndpointSpec] {
        var seeds: [LunaPairEndpointSpec] = []
        for raw in baselineURLs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let res = LunaPairPayloadParser.sanitizeEndpoint(url: trimmed)
            guard !res.wasLoopback, let spec = res.spec else { continue }
            seeds.append(spec)
        }
        return merge(existing: existing, discovered: seeds)
    }

    /// 合并已有端点与动态发现/能力下发端点：过滤回环与非法协议、按 URL 去重、保留最新指纹、按优先级排序
    public static func merge(
        existing: [LunaPairEndpointSpec],
        discovered: [LunaPairEndpointSpec]
    ) -> [LunaPairEndpointSpec] {
        var byURL: [String: LunaPairEndpointSpec] = [:]
        for item in existing + discovered {
            let res = LunaPairPayloadParser.sanitizeEndpoint(
                url: item.url,
                explicitKind: item.kind.rawValue,
                priority: item.priority,
                certFingerprint: item.certFingerprint
            )
            guard let spec = res.spec else { continue }
            let key = spec.url.lowercased()
            if let prev = byURL[key] {
                let bestPriority = min(spec.priority, prev.priority)
                let bestFP = spec.certFingerprint ?? prev.certFingerprint
                byURL[key] = LunaPairEndpointSpec(
                    kind: spec.priority <= prev.priority ? spec.kind : prev.kind,
                    url: spec.url,
                    priority: bestPriority,
                    certFingerprint: bestFP
                )
            } else {
                byURL[key] = spec
            }
        }
        let mergedList = Array(byURL.values)
        let hasPinnedHTTPSLan = mergedList.contains {
            $0.kind == .lan && $0.url.lowercased().hasPrefix("https://") && ($0.certFingerprint?.isEmpty == false)
        }
        let adjusted: [LunaPairEndpointSpec] = mergedList.map { spec in
            if hasPinnedHTTPSLan,
               spec.kind.isLocalNetwork,
               spec.url.lowercased().hasPrefix("http://"),
               spec.certFingerprint == nil {
                return LunaPairEndpointSpec(
                    kind: spec.kind,
                    url: spec.url,
                    priority: max(spec.priority, 22),
                    certFingerprint: nil
                )
            }
            return spec
        }
        return adjusted.sorted { ($0.priority, $0.url) < ($1.priority, $1.url) }
    }

    /// 服务端权威下发 `/api/capabilities` 或 `/api/system/direct-connect` 端点时的动态更新合并：
    /// - 若服务端下发了直连元数据（端口轮换或关闭 IPv6），替换掉旧的直连端点（lan / ipv6Direct），彻底跟随最新随机高位端口；
    /// - 严禁丢失既有非直连托底通道（relay / tailnet / tunnel / public）。
    public static func mergeAuthoritativeServerEndpoints(
        existing: [LunaPairEndpointSpec],
        serverEndpoints: [LunaPairEndpointSpec],
        ipv6DirectEnabled: Bool? = nil
    ) -> [LunaPairEndpointSpec] {
        let sanitizedServer = merge(existing: [], discovered: serverEndpoints)
        guard !sanitizedServer.isEmpty else { return existing }
        let serverHasDirectLan = sanitizedServer.contains { $0.kind == .lan }
        let serverHasIPv6Literal = sanitizedServer.contains {
            $0.kind == .ipv6Direct && LunaPairPayloadParser.isIPv6LiteralEndpoint($0.url)
        }
        let serverHasIPv6Domain = sanitizedServer.contains {
            $0.kind == .ipv6Direct && !LunaPairPayloadParser.isIPv6LiteralEndpoint($0.url)
        }

        let keptExisting = existing.filter { item in
            if item.kind == .lan && serverHasDirectLan { return false }
            if item.kind == .ipv6Direct {
                if ipv6DirectEnabled == false { return false }
                let isLiteral = LunaPairPayloadParser.isIPv6LiteralEndpoint(item.url)
                if isLiteral && serverHasIPv6Literal { return false }
                if !isLiteral && serverHasIPv6Domain { return false }
            }
            return true
        }
        return merge(existing: keptExisting, discovered: sanitizedServer)
    }
}

// MARK: - 3.6 P1-5 客户端防重试风暴与指数退避门控（轮询收敛 + Retry-After + 同路径冷却 + 容量封顶）

public struct LunaPathBackoffState: Equatable, Sendable {
    public var consecutiveFailures: Int
    public var nextAllowedAt: Date

    public init(consecutiveFailures: Int = 0, nextAllowedAt: Date = .distantPast) {
        self.consecutiveFailures = consecutiveFailures
        self.nextAllowedAt = nextAllowedAt
    }
}

public struct LunaRequestBackoffGate: Sendable {
    public let baseDelaySeconds: TimeInterval
    public let maxDelaySeconds: TimeInterval
    public let maxKeys: Int
    private var statesByKey: [String: LunaPathBackoffState] = [:]

    public init(baseDelaySeconds: TimeInterval = 1.0, maxDelaySeconds: TimeInterval = 30.0, maxKeys: Int = 128) {
        self.baseDelaySeconds = max(0.2, baseDelaySeconds)
        self.maxDelaySeconds = max(baseDelaySeconds, maxDelaySeconds)
        self.maxKeys = max(16, maxKeys)
    }

    /// 归一化路径键（去除查询串噪声或保留核心路径，统一小写）
    public static func normalizedKey(baseURL: String, path: String) -> String {
        let b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(b)|\(p)"
    }

    /// 解析 HTTP `Retry-After` 头（支持纯秒数或 HTTP-date，钳制在 1...60 秒）
    public static func parseRetryAfterSeconds(_ raw: String?, maxSeconds: TimeInterval = 60.0) -> TimeInterval? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        if let secs = TimeInterval(trimmed), secs > 0 {
            return min(max(1.0, secs), maxSeconds)
        }
        return nil
    }

    /// 判断某类 HTTP 状态码是否属于服务端繁忙/限流/过载，需要触发退避冷却
    public static func shouldBackoff(statusCode: Int) -> Bool {
        statusCode == 429 || statusCode == 502 || statusCode == 503 || statusCode == 504 || statusCode >= 500
    }

    /// 计算第 N 次连续失败的退避时长（指数退避 + 可选 Retry-After 优先 + 确定性/随机抖动）
    public func computeDelaySeconds(
        failureCount: Int,
        retryAfterHeader: String? = nil,
        jitterRatio: Double = 0.0
    ) -> TimeInterval {
        if let serverRetry = Self.parseRetryAfterSeconds(retryAfterHeader, maxSeconds: max(maxDelaySeconds, 60.0)) {
            return serverRetry
        }
        let exp = min(max(0, failureCount - 1), 6)
        let raw = min(maxDelaySeconds, baseDelaySeconds * pow(2.0, Double(exp)))
        let clampedJitter = max(-0.15, min(0.15, jitterRatio))
        return max(0.5, raw * (1.0 + clampedJitter))
    }

    /// 查询该路径当前是否处于退避冷却期内；返回剩余冷却秒数（nil 表示允许发请求）
    public func remainingCooldownSeconds(forKey key: String, now: Date = Date()) -> TimeInterval? {
        guard let st = statesByKey[key] else { return nil }
        let remain = st.nextAllowedAt.timeIntervalSince(now)
        return remain > 0 ? remain : nil
    }

    /// 记录一次可退避失败（429 / 5xx / 传输层故障），更新指数退避窗口并返回本次冷却时长
    @discardableResult
    public mutating func recordFailure(
        forKey key: String,
        retryAfterHeader: String? = nil,
        jitterRatio: Double = 0.0,
        now: Date = Date()
    ) -> TimeInterval {
        var st = statesByKey[key] ?? LunaPathBackoffState()
        st.consecutiveFailures += 1
        let delay = computeDelaySeconds(
            failureCount: st.consecutiveFailures,
            retryAfterHeader: retryAfterHeader,
            jitterRatio: jitterRatio
        )
        st.nextAllowedAt = now.addingTimeInterval(delay)
        statesByKey[key] = st
        if statesByKey.count > maxKeys {
            let expiredKeys = statesByKey.filter { $0.value.nextAllowedAt <= now }.map(\.key)
            for k in expiredKeys {
                statesByKey.removeValue(forKey: k)
            }
            if statesByKey.count > maxKeys,
               let oldest = statesByKey.min(by: { $0.value.nextAllowedAt < $1.value.nextAllowedAt })?.key {
                statesByKey.removeValue(forKey: oldest)
            }
        }
        return delay
    }

    /// 请求成功（2xx/304）后立即清零该路径退避状态
    public mutating func recordSuccess(forKey key: String) {
        statesByKey.removeValue(forKey: key)
    }

    /// 清空全部路径退避状态（例如手动重连或切网成功）
    public mutating func resetAll() {
        statesByKey.removeAll()
    }
}

// MARK: - Mac 主控机签发连接密钥时的本机伴生网关发现与端点可达性过滤纯函数核心

public enum LunaMacPairingEndpointResolver {
    /// 当主控机以回环地址（如 `http://127.0.0.1:8799`）运行时，返回应探测的本机伴生网关 `/api/capabilities` 地址列表。
    /// 若当前已连非回环远程地址，则不越界探测本机其他端口。
    public static func localCompanionCapabilityProbeURLs(
        for localBaseURL: String,
        companionPorts: [Int] = [3010, 3009]
    ) -> [String] {
        let trimmed = localBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = URL(string: trimmed),
              let host = parsed.host,
              LunaPairPayloadParser.isLoopbackHost(host) else {
            return []
        }
        let currentPort = parsed.port
        var out: [String] = []
        var seen: Set<String> = []
        for port in companionPorts where port > 0 && port != currentPort {
            let url = "http://127.0.0.1:\(port)/api/capabilities"
            if seen.insert(url).inserted {
                out.append(url)
            }
        }
        return out
    }

    /// 过滤并合并可写入二维码 / `LUNA-KEY-3` 连接密钥的对外端点：
    /// - 权威端点（伴生网关下发的三路端点、已配置的远程/中转地址、`overrideRemoteURL`）直接保留（仍过滤回环并规范化）；
    /// - 启发式猜测的本机明文局域网 HTTP 端点（如 `http://<lan-ip>:8799`、`http://<host>.local:8799`）**必须经过真实探测确认可达**才允许入码，
    ///   防止 OpenMausBot 默认仅监听 `127.0.0.1:8799` 时将拒绝连接的死地址打进密钥，导致另一台 Mac / 手机 / iPad 粘贴后 100% 连不上。
    public static func resolvePublishableEndpoints(
        authoritative: [LunaPairEndpointSpec],
        guessedLocalHTTP: [LunaPairEndpointSpec],
        reachableGuessedURLs: Set<String>
    ) -> [LunaPairEndpointSpec] {
        let normalizedReachable = Set(
            reachableGuessedURLs.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    .lowercased()
            }
        )
        var out: [LunaPairEndpointSpec] = []
        var seen: Set<String> = []

        func appendIfValid(_ spec: LunaPairEndpointSpec) {
            let res = LunaPairPayloadParser.sanitizeEndpoint(
                url: spec.url,
                explicitKind: spec.kind.rawValue,
                priority: spec.priority,
                certFingerprint: spec.certFingerprint
            )
            guard let clean = res.spec, seen.insert(clean.url.lowercased()).inserted else { return }
            out.append(clean)
        }

        for spec in authoritative {
            appendIfValid(spec)
        }

        for spec in guessedLocalHTTP {
            let key = spec.url
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
            guard normalizedReachable.contains(key) else { continue }
            appendIfValid(spec)
        }

        return out.sorted {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.url < $1.url
        }
    }
}


