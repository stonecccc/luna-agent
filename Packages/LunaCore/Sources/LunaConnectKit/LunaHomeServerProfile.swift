import Foundation

/// 家庭服务器连接 Profile（零硬编码个人隐私，支持单行 Info.plist 注入或自定义多节点配置）。
/// 典型接入（≤ 10 行）：
/// ```swift
/// let profile = HomeServerProfile.infoPlist(id: "ziwei", prefix: "FamilyDirect")
/// let gateway = LunaGatewayClient(profile: profile)
/// ```
public struct HomeServerProfile: Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let endpoints: [LunaDirectRouteEndpoint]
    public let expectedServerId: String?
    public let defaultPassphrase: String?
    public let pingPath: String

    public init(
        id: String,
        displayName: String? = nil,
        endpoints: [LunaDirectRouteEndpoint],
        expectedServerId: String? = nil,
        defaultPassphrase: String? = nil,
        pingPath: String = "/api/luna/ping"
    ) {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = trimmedId.isEmpty ? "default" : trimmedId
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = (trimmedName?.isEmpty == false) ? trimmedName! : self.id
        self.endpoints = endpoints
            .filter { LunaSecureURLPolicy.isAllowedEndpointURL($0.baseURL, tier: $0.tier) }
            .sorted { $0.tier.priority < $1.tier.priority }
        let trimmedSrv = expectedServerId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expectedServerId = (trimmedSrv?.isEmpty == false) ? trimmedSrv : nil
        let trimmedPass = defaultPassphrase?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultPassphrase = (trimmedPass?.isEmpty == false) ? trimmedPass : nil
        let cleanPing = pingPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pingPath = cleanPing.isEmpty ? "/api/luna/ping" : cleanPing
    }

    public var isConfigured: Bool {
        !endpoints.isEmpty
    }

    public func toEndpointDefaults() -> LunaDirectEndpointDefaults {
        LunaDirectEndpointDefaults(
            endpoints: endpoints,
            expectedServerId: expectedServerId,
            defaultPassphrase: defaultPassphrase
        )
    }

    /// 从 App Bundle（或指定字典）读取 `<prefix>LANURL` / `<prefix>IPv6URL` / `<prefix>IPv6LiteralURL` / `<prefix>RelayURL` 等注入项。
    public static func infoPlist(
        id: String = "default",
        displayName: String? = nil,
        prefix: String = "FamilyDirect",
        bundle: Bundle = .main,
        pingPath: String = "/api/luna/ping"
    ) -> HomeServerProfile {
        infoPlist(
            id: id,
            displayName: displayName,
            prefix: prefix,
            infoDictionary: bundle.infoDictionary,
            pingPath: pingPath
        )
    }

    public static func infoPlist(
        id: String = "default",
        displayName: String? = nil,
        prefix: String = "FamilyDirect",
        infoDictionary: [String: Any]?,
        pingPath: String = "/api/luna/ping"
    ) -> HomeServerProfile {
        let defaults = LunaDirectEndpointDefaults.from(infoDictionary: infoDictionary, prefix: prefix)
        return HomeServerProfile(
            id: id,
            displayName: displayName,
            endpoints: defaults.endpoints,
            expectedServerId: defaults.expectedServerId,
            defaultPassphrase: defaults.defaultPassphrase,
            pingPath: pingPath
        )
    }

    /// 自定义构造单节点家庭服务器 Profile。
    public static func custom(
        id: String,
        displayName: String? = nil,
        endpoints: [LunaDirectRouteEndpoint],
        expectedServerId: String? = nil,
        defaultPassphrase: String? = nil,
        pingPath: String = "/api/luna/ping"
    ) -> HomeServerProfile {
        HomeServerProfile(
            id: id,
            displayName: displayName,
            endpoints: endpoints,
            expectedServerId: expectedServerId,
            defaultPassphrase: defaultPassphrase,
            pingPath: pingPath
        )
    }
}

/// 多家庭服务器 Profile 注册表（支持主家庭服务器 / 备用节点 / Mac 主机并行管理与切换）。
public struct HomeServerProfileRegistry: Equatable, Sendable {
    public private(set) var profiles: [HomeServerProfile]
    public private(set) var activeProfileId: String?

    public init(profiles: [HomeServerProfile] = [], activeProfileId: String? = nil) {
        self.profiles = profiles
        if let activeProfileId, profiles.contains(where: { $0.id == activeProfileId }) {
            self.activeProfileId = activeProfileId
        } else {
            self.activeProfileId = profiles.first?.id
        }
    }

    public var activeProfile: HomeServerProfile? {
        guard let activeProfileId else { return profiles.first }
        return profiles.first(where: { $0.id == activeProfileId }) ?? profiles.first
    }

    public mutating func upsert(_ profile: HomeServerProfile, makeActive: Bool = false) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        if makeActive || activeProfileId == nil {
            activeProfileId = profile.id
        }
    }

    @discardableResult
    public mutating func select(profileId: String) -> HomeServerProfile? {
        guard let matched = profiles.first(where: { $0.id == profileId }) else { return nil }
        activeProfileId = matched.id
        return matched
    }

    public mutating func remove(profileId: String) {
        profiles.removeAll { $0.id == profileId }
        if activeProfileId == profileId {
            activeProfileId = profiles.first?.id
        }
    }
}
