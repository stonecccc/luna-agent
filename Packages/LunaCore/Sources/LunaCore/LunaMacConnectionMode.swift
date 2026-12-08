import Foundation

/// Mac 端首次引导页面的展示模式（区分本机主控机亮码 vs 远端客户端粘贴连接密钥）
public enum LunaMacOnboardingMode: Equatable, Sendable {
    /// 正在 1.5s 内静默探测本机是否运行主控助手
    case probing
    /// 本机正在运行主控助手且已签发一次性配对二维码
    case localHostReady
    /// 本机未运行主控助手（如 MacBook 客户端）：首屏主推「粘贴连接密钥连上已有主控电脑」
    case remoteClient
}

/// Mac 端当前与主控电脑的连接关系（用于设置页区分本机主控与远端客户端）
public enum LunaMacHostRelation: Equatable, Sendable {
    case unpaired
    case localHost
    case remoteClient
}

/// 改连本机助手时的配置重置快照（从远端主控电脑切回本机时，彻底清空异机凭据、端点与直连身份）
public struct LunaLocalHostSwitchState<Endpoint: Equatable & Sendable>: Equatable, Sendable {
    public var mausBotURL: String
    public var mausBotToken: String
    public var mausBotEndpoints: [Endpoint]
    public var directConnectServerId: String
    public var directConnectCertFingerprint: String
    public var serverEnvironmentId: String

    public init(
        mausBotURL: String,
        mausBotToken: String,
        mausBotEndpoints: [Endpoint],
        directConnectServerId: String,
        directConnectCertFingerprint: String,
        serverEnvironmentId: String
    ) {
        self.mausBotURL = mausBotURL
        self.mausBotToken = mausBotToken
        self.mausBotEndpoints = mausBotEndpoints
        self.directConnectServerId = directConnectServerId
        self.directConnectCertFingerprint = directConnectCertFingerprint
        self.serverEnvironmentId = serverEnvironmentId
    }
}

public enum LunaMacConnectionModeResolver {
    /// 判定 Mac 端首次引导页在探测结束后应展示的模式。
    /// 未检测到本机主控助手或未签发出本地票据时，一律进入 `.remoteClient` 而非错误态。
    public static func resolveOnboardingMode(
        localServerFound: Bool,
        hasMintedTicket: Bool
    ) -> LunaMacOnboardingMode {
        if localServerFound && hasMintedTicket {
            return .localHostReady
        }
        return .remoteClient
    }

    /// 根据当前配置地址及本机探测到的环境 ID 判定 Mac 端是未连接、本机主控机还是远端客户端。
    /// 若本机运行着与当前配置 `serverEnvironmentId` 一致的主控服务，即便 `baseURL` 已被路由切流到 LAN/IPv6/Relay 非回环地址，仍判定为 `.localHost`。
    public static func resolveHostRelation(
        baseURL: String,
        isConfigured: Bool,
        serverEnvironmentId: String = "",
        localServerEnvId: String? = nil
    ) -> LunaMacHostRelation {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured, !trimmed.isEmpty else {
            return .unpaired
        }
        let parsedHost = URL(string: trimmed)?.host ?? URL(string: "http://\(trimmed)")?.host
        if let host = parsedHost, !host.isEmpty, LunaPairPayloadParser.isLoopbackHost(host) {
            return .localHost
        }
        let currentEnv = serverEnvironmentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let localEnv = (localServerEnvId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentEnv.isEmpty, !localEnv.isEmpty, currentEnv == localEnv {
            return .localHost
        }
        return .remoteClient
    }

    /// 判断引导页后台静默探测本机主控服务是否应继续轮询（用户正在粘贴连接远端主控机或已成功时暂停）。
    public static func shouldPollLocalHost(
        mode: LunaMacOnboardingMode,
        isConnectingRemoteKey: Bool,
        isPairedSuccess: Bool
    ) -> Bool {
        mode == .remoteClient && !isConnectingRemoteKey && !isPairedSuccess
    }

    /// 从远端主控电脑切回本机助手时，清空原远端 Token、端点列表、直连服务器身份、证书指纹及残留环境 ID，仅写入本机地址与本机环境 ID。
    public static func resetRemoteConfigForLocalHost<Endpoint: Equatable & Sendable>(
        localBaseURL: String,
        localEnvId: String?,
        previous _: LunaLocalHostSwitchState<Endpoint>? = nil
    ) -> LunaLocalHostSwitchState<Endpoint> {
        let cleanURL = localBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEnvId = (localEnvId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return LunaLocalHostSwitchState<Endpoint>(
            mausBotURL: cleanURL,
            mausBotToken: "",
            mausBotEndpoints: [],
            directConnectServerId: "",
            directConnectCertFingerprint: "",
            serverEnvironmentId: cleanEnvId
        )
    }
}
