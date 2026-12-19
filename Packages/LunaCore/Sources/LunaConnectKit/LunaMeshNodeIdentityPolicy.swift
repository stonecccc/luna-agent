import Foundation

/// 服务端 `/api/capabilities` 返回的节点身份信息（零隐私硬编码）
public struct LunaCapabilitiesNodeIdentity: Equatable, Sendable {
    public let nodeName: String?
    public let platform: String?

    public init(nodeName: String?, platform: String?) {
        self.nodeName = nodeName
        self.platform = platform
    }
}

/// 多节点设备命名、服务端权威名自愈与 `@设备名` 标签格式化策略（纯函数，双端共用）
public enum LunaMeshNodeIdentityPolicy: Sendable {
    private static let genericPlaceholderNames: Set<String> = [
        "默认环境", "我的电脑", "我的主机", "我的 mac", "我的 mac 主机",
        "我的主控主机", "远程主机", "远程服务器", "远程节点", "已配对主机",
        "my mac", "localhost", "127.0.0.1", "::1",
    ]

    public static func isPlaceholderOrLoopbackName(_ raw: String?) -> Bool {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return true }
        return genericPlaceholderNames.contains(trimmed.lowercased())
    }

    /// 注册/同步当前连接节点时决定权威 `displayName`：
    /// - 优先使用服务端真实上报名称；
    /// - 远程连接（`!isLoopback`）严禁使用客户端本机名（例如 MacBook Pro 的 `mbp`），
    ///   防止把客户端主机名误写成远端服务器（如 Mac mini）的节点名并污染 iCloud；
    /// - 仅当连接本机回环（`isLoopback == true`）且尚无有效名称时，才允许使用本机主机名。
    public static func resolveNodeDisplayNameForRegistration(
        isLoopback: Bool,
        serverReportedName: String?,
        existingDisplayName: String?,
        localClientHostName: String?,
        remoteHostFromURL: String?
    ) -> String {
        if let server = cleanedNonPlaceholder(serverReportedName) {
            return server
        }
        if let existing = cleanedNonPlaceholder(existingDisplayName) {
            if isLoopback {
                return existing
            }
            let localTrimmed = localClientHostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if localTrimmed.isEmpty || existing.caseInsensitiveCompare(localTrimmed) != .orderedSame {
                return existing
            }
        }
        if isLoopback, let local = cleanedNonPlaceholder(localClientHostName) {
            return local
        }
        if let urlHost = cleanedNonPlaceholder(remoteHostFromURL) {
            return urlHost
        }
        return isLoopback ? "本机主机" : "远程主机"
    }

    /// 探测 `/api/capabilities` 返回服务端真实 `nodeName` 时，自动纠偏本地错标/占位名。
    public static func reconciledDisplayNameFromCapabilities(
        currentDisplayName: String,
        capabilitiesNodeName: String?
    ) -> String? {
        guard let authoritative = cleanedNonPlaceholder(capabilitiesNodeName) else {
            return nil
        }
        let current = currentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current != authoritative else { return nil }
        return authoritative
    }

    /// 兼容提取 `/api/capabilities` 中的节点名称与平台字段。
    public static func extractCapabilitiesIdentity(from obj: [String: Any]) -> LunaCapabilitiesNodeIdentity {
        let dc = obj["directConnect"] as? [String: Any]
        let nameCandidates: [Any?] = [
            obj["nodeName"], obj["hostName"], obj["hostname"], obj["serverName"],
            dc?["nodeName"], dc?["hostName"], dc?["hostname"], dc?["serverName"],
        ]
        let rawName = nameCandidates.compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !isPlaceholderOrLoopbackName($0) })

        let platformCandidates: [Any?] = [
            obj["platform"], obj["os"], dc?["platform"], dc?["os"],
        ]
        let rawPlatform = platformCandidates.compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .first(where: { !$0.isEmpty })
        let normalizedPlatform: String? = rawPlatform.map { p in
            if p.contains("darwin") || p.contains("mac") { return "macos" }
            if p.contains("win") { return "windows" }
            if p.contains("linux") || p.contains("ubuntu") || p.contains("debian") { return "linux" }
            return p
        }
        return LunaCapabilitiesNodeIdentity(nodeName: rawName, platform: normalizedPlatform)
    }

    /// 统一格式化机器人卡片上的 `@设备名` 标签（避免重复 `@@`）。
    public static func formattedDeviceTag(_ rawDeviceName: String) -> String {
        let trimmed = rawDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasPrefix("@") ? trimmed : "@\(trimmed)"
    }

    private static func cleanedNonPlaceholder(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, !isPlaceholderOrLoopbackName(trimmed) else { return nil }
        return trimmed
    }
}
