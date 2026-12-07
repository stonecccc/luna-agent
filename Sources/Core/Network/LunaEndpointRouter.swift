import Foundation
import Network
import Observation
#if canImport(Darwin)
import Darwin
#endif

// BEGIN_LUNA_PAIR_V3_CORE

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

    public init(kind: LunaPairEndpointKind, url: String, priority: Int? = nil) {
        self.kind = kind
        self.url = url
        self.priority = priority ?? kind.defaultPriority
    }
}

public enum LunaPairEndpointKind: String, CaseIterable, Hashable, Sendable {
    case lan = "lan"
    case bonjour = "bonjour"
    case tailnet = "tailnet"
    case tunnel = "tunnel"
    case publicEndpoint = "public"

    public var isLocalNetwork: Bool { self == .lan || self == .bonjour }
    public var defaultPriority: Int {
        switch self {
        case .lan: return 10
        case .bonjour: return 20
        case .tailnet: return 30
        case .tunnel: return 40
        case .publicEndpoint: return 50
        }
    }
}

public struct LunaParsedPairPayload: Equatable, Sendable {
    public let format: LunaPairCodeFormat
    public let pairCode: String?
    public let legacyToken: String?
    public let expiresAtEpochSeconds: TimeInterval?
    public let envId: String?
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

    public static func inferEndpointKind(from urlString: String, explicitKind: String? = nil) -> LunaPairEndpointKind {
        if let exp = explicitKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           let parsed = LunaPairEndpointKind(rawValue: exp) {
            return parsed
        }
        guard let host = URL(string: urlString)?.host?.lowercased() else { return .publicEndpoint }
        if host.hasSuffix(".local") { return .bonjour }
        if isLocalNetworkHost(host) { return .lan }
        if host.hasSuffix(".ts.net") || host.contains("tailscale") { return .tailnet }
        if host.hasSuffix(".openmausbot.app") || host.contains("trycloudflare.com") { return .tunnel }
        return .publicEndpoint
    }

    /// 校验扫码直连端点：严禁回环地址入码；公网/远程通道强制 https://；仅私网 IP 与 .local 允许 http://
    public static func sanitizeEndpoint(url rawURL: String, explicitKind: String? = nil, priority: Int? = nil) -> (spec: LunaPairEndpointSpec?, wasLoopback: Bool) {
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
        return (LunaPairEndpointSpec(kind: kind, url: normalized, priority: priority ?? kind.defaultPriority), false)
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
        var seen: Set<String> = []
        let validEndpoints: [[String: Any]] = endpoints.compactMap { ep in
            let res = sanitizeEndpoint(url: ep.url, explicitKind: ep.kind.rawValue, priority: ep.priority)
            guard let spec = res.spec, seen.insert(spec.url.lowercased()).inserted else { return nil }
            return ["kind": spec.kind.rawValue, "url": spec.url, "p": spec.priority]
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

    /// 统一四格式解析：v3 > openmausbot://pair > v2 > v1
    public static func parse(raw: String) -> LunaParsedPairPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. 优先解析 luna-agent://pair?v=3&d=... 或直接 JSON v3
        if let v3 = parseV3(trimmed) { return v3 }
        // 2. 上游官方 openmausbot://pair?...
        if let omb = parseOpenMausBotURL(trimmed) { return omb }
        // 3. 旧版 luna-unified-pair v2 JSON 或 ?data=<base64url>
        if let v2 = parseLegacyJSONOrURL(trimmed) { return v2 }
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
        let hostName = firstString(in: obj, keys: ["host", "hostName", "name"])

        var specs: [LunaPairEndpointSpec] = []
        var seen: Set<String> = []
        var sawLoopback = false
        if let arr = obj["endpoints"] as? [[String: Any]] {
            for item in arr {
                guard let u = firstString(in: item, keys: ["url", "address"]) else { continue }
                let k = firstString(in: item, keys: ["kind", "type"])
                let p = (item["p"] as? Int) ?? (item["priority"] as? Int)
                let res = sanitizeEndpoint(url: u, explicitKind: k, priority: p)
                if res.wasLoopback { sawLoopback = true }
                if let spec = res.spec, seen.insert(spec.url.lowercased()).inserted { specs.append(spec) }
            }
        } else if let strArr = obj["endpoints"] as? [String] {
            for u in strArr {
                let res = sanitizeEndpoint(url: u)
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
            guard let rawURL = mURL, !rawURL.isEmpty else { return nil }
            let cleanURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let kind = inferEndpointKind(from: cleanURL)
            let spec = LunaPairEndpointSpec(kind: kind, url: cleanURL, priority: kind.defaultPriority)
            var kDirs = (obj["knowledgeDirs"] as? [String]) ?? []
            if let vr = firstString(in: obj, keys: ["vaultRoot"]), !kDirs.contains(vr) { kDirs.insert(vr, at: 0) }
            let pDirs = (obj["projectDirs"] as? [String]) ?? []
            return LunaParsedPairPayload(
                format: isV1 ? .lunaMulticaV1 : .lunaUnifiedV2,
                pairCode: nil,
                legacyToken: mTok,
                expiresAtEpochSeconds: nil,
                envId: firstString(in: obj, keys: ["envId"]),
                hostName: firstString(in: obj, keys: ["host", "name"]),
                endpoints: [spec],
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
                filteredLoopbackOnly: false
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

// MARK: - 3. 双通道竞速选路纯函数（LAN 600ms 优先 + envId 防连错主机）

public struct LunaEndpointProbeOutcome: Equatable, Sendable {
    public let endpoint: LunaPairEndpointSpec
    public let reachable: Bool
    public let latencyMs: Int
    public let returnedEnvId: String?
    public let hostName: String?

    public init(endpoint: LunaPairEndpointSpec, reachable: Bool, latencyMs: Int, returnedEnvId: String? = nil, hostName: String? = nil) {
        self.endpoint = endpoint
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.returnedEnvId = returnedEnvId
        self.hostName = hostName
    }
}

public enum LunaEndpointRaceSelector {
    public static let lanPreferenceWindowMs = 600

    /// 从并发探针结果中选出最优通道：
    /// 1. 若提供 expectedEnvId，端点必须返回完全一致的非空 envId（缺失、空值或不匹配一律剔除，防止公共 Wi-Fi 同网段冒充主机窃取长期口令）；
    /// 2. 在 600ms 内可达的局域网通道（lan / bonjour）绝对优先；
    /// 3. 否则选优先级最高且延迟最短的 HTTPS 通道（tailnet > tunnel > public），其次回退任意可达本地通道。
    public static func selectWinner(
        from outcomes: [LunaEndpointProbeOutcome],
        expectedEnvId: String? = nil,
        lanWindowMs: Int = lanPreferenceWindowMs
    ) -> LunaEndpointProbeOutcome? {
        let expected = expectedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valid = outcomes.filter { outcome in
            guard outcome.reachable else { return false }
            if !expected.isEmpty {
                let actual = outcome.returnedEnvId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !actual.isEmpty, actual == expected else { return false }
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

// MARK: - 3.5 新用户首次对话开场卡、未配模型拦截与休眠/5G 断连横幅纯函数

public struct LunaStarterPromptItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let title: String
    public let subtitle: String
    public let prompt: String

    public init(id: String, icon: String, title: String, subtitle: String, prompt: String) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.prompt = prompt
    }
}

public enum LunaNewUserChatGuidance {
    public static let defaultStarterPrompts: [LunaStarterPromptItem] = [
        LunaStarterPromptItem(
            id: "plan-today",
            icon: "calendar.badge.clock",
            title: "帮我规划今天的工作",
            subtitle: "按轻重缓急排个清单",
            prompt: "帮我规划今天的工作，按轻重缓急给我一份清晰待办清单。"
        ),
        LunaStarterPromptItem(
            id: "summarize-text",
            icon: "doc.text.magnifyingglass",
            title: "总结一段文字",
            subtitle: "提炼 3 条核心要点",
            prompt: "我等下发一段文字给你，帮我用大白话提炼成 3 条核心要点。"
        ),
        LunaStarterPromptItem(
            id: "check-mac-status",
            icon: "desktopcomputer",
            title: "看看电脑当前状态",
            subtitle: "确认助手和服务都正常",
            prompt: "帮我看看电脑当前状态，确认各项服务是不是都在正常运行。"
        ),
        LunaStarterPromptItem(
            id: "draft-reply",
            icon: "envelope.badge",
            title: "写一封礼貌的回复",
            subtitle: "快速起草简洁得体文案",
            prompt: "帮我起草一封礼貌简洁的工作回复，先问我需要交代哪几个要点。"
        )
    ]

    /// 判断发送消息报错是否属于「电脑端尚未配置/激活 AI 模型」
    public static func isUnconfiguredModelError(_ rawError: String) -> Bool {
        let low = rawError.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !low.isEmpty else { return false }
        let needles = [
            "no model", "model not configured", "no provider", "provider not configured",
            "no engine", "no available instance", "no instance", "missing api key",
            "api key required", "invalid_api_key", "not signed in", "no credentials",
            "unconfigured model", "未配置模型", "没有可用模型", "尚未配置模型",
            "无可用引擎", "未登录模型账号", "请先配置模型"
        ]
        return needles.contains { low.contains($0) }
    }

    public static func noModelFriendlyGuide() -> (title: String, detail: String, primaryTitle: String) {
        (
            title: "电脑端还没激活 AI 模型",
            detail: "只需选一个已登录的 AI 账号或填好接口，就能马上开始对话。",
            primaryTitle: "去一键激活模型"
        )
    }

    /// 电脑休眠 / 5G 切流 / 断连顶部大白话状态条文案
    public static func connectionBannerCopy(
        isConfigured: Bool,
        isConnected: Bool,
        isReconnecting: Bool,
        isSwitchingRoute: Bool,
        isOnCellularOnly: Bool,
        hasNetworkPath: Bool,
        activeNetworkHint: String?
    ) -> (text: String, isError: Bool)? {
        guard isConfigured else { return nil }
        if !hasNetworkPath {
            return ("手机现在没有连上网，连上网后会自动恢复", true)
        }
        if isSwitchingRoute {
            return ("正在切换远程通道，请稍候…", false)
        }
        if let hint = activeNetworkHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return (hint, false)
        }
        if isReconnecting {
            return ("电脑可能休眠了，或正在切换远程通道…", false)
        }
        if !isConnected {
            if isOnCellularOnly {
                return ("电脑可能休眠了，或正在切换远程通道…", true)
            }
            return ("电脑可能休眠了，或暂时断开了连接", true)
        }
        return nil
    }
}

// END_LUNA_PAIR_V3_CORE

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
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                expiresAt = iso.date(from: expStr) ?? Date().addingTimeInterval(300)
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
