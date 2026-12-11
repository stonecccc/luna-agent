import Foundation
import LunaConnectKit

// MARK: - 多设备机器人团队聚合模型（iOS / iPadOS / macOS 共用，零个人数据硬编码）

/// 单个跨设备可控机器人条目（以 `nodeId::botId` 保证全局唯一，支持跨设备直接点击切换对话）。
public struct LunaMeshNodeBotItem: Identifiable, Hashable, Sendable {
    public var id: String { "\(nodeId)::\(bot.id)" }
    public let nodeId: String
    public let nodeDisplayName: String
    public let nodePlatform: String
    public let isPrimaryNode: Bool
    public let isCurrentActiveNode: Bool
    public let isNodeOnline: Bool
    public let isAuthError: Bool
    public let routeBadgeText: String
    public let routeSymbolName: String
    public let latencyMs: Int?
    public let bot: LunaMausBot

    public init(
        nodeId: String,
        nodeDisplayName: String,
        nodePlatform: String,
        isPrimaryNode: Bool,
        isCurrentActiveNode: Bool,
        isNodeOnline: Bool,
        isAuthError: Bool,
        routeBadgeText: String,
        routeSymbolName: String,
        latencyMs: Int?,
        bot: LunaMausBot
    ) {
        self.nodeId = nodeId
        self.nodeDisplayName = nodeDisplayName
        self.nodePlatform = nodePlatform
        self.isPrimaryNode = isPrimaryNode
        self.isCurrentActiveNode = isCurrentActiveNode
        self.isNodeOnline = isNodeOnline
        self.isAuthError = isAuthError
        self.routeBadgeText = routeBadgeText
        self.routeSymbolName = routeSymbolName
        self.latencyMs = latencyMs
        self.bot = bot
    }
}

/// 按设备分组的机器人团队视图模型。
public struct LunaMeshNodeBotGroup: Identifiable, Equatable, Sendable {
    public var id: String { nodeId }
    public let nodeId: String
    public let displayName: String
    public let platform: String
    public let isPrimary: Bool
    public let isCurrentActive: Bool
    public let isOnline: Bool
    public let isRefreshing: Bool
    public let isAuthError: Bool
    public let routeBadgeText: String
    public let routeSymbolName: String
    public let latencyMs: Int?
    public let lastError: String?
    public let items: [LunaMeshNodeBotItem]

    public var deviceSymbolName: String {
        Self.inferDeviceSymbol(platform: platform, displayName: displayName)
    }

    public var statusSummaryText: String {
        if isRefreshing, !isOnline { return "正在连接…" }
        if isAuthError { return "需重新配对" }
        if !isOnline { return "暂时离线" }
        if isCurrentActive {
            if let ms = latencyMs { return "当前直连 · \(ms)ms" }
            return "当前直连"
        }
        if let ms = latencyMs { return "在线 · \(ms)ms" }
        return "在线 · \(routeBadgeText)"
    }

    public static func inferDeviceSymbol(platform: String, displayName: String) -> String {
        let lower = "\(platform) \(displayName)".lowercased()
        if lower.contains("book") || lower.contains("laptop") || lower.contains("笔记本") {
            return "laptopcomputer"
        }
        if lower.contains("mini") || lower.contains("studio") || lower.contains("mac") || lower.contains("imac") {
            return "desktopcomputer"
        }
        if lower.contains("linux") || lower.contains("server") || lower.contains("ubuntu")
            || lower.contains("vps") || lower.contains("nas") || lower.contains("服务器")
        {
            return "server.rack"
        }
        return "desktopcomputer"
    }
}

/// 全设备机器人团队聚合快照（汇总计数不受筛选条件影响，确保顶部设备胶囊与角标准确）。
public struct LunaMeshBotTeamSnapshot: Equatable, Sendable {
    public let allGroups: [LunaMeshNodeBotGroup]
    public let filteredGroups: [LunaMeshNodeBotGroup]
    public let totalNodeCount: Int
    public let onlineNodeCount: Int
    public let totalBotCount: Int
    public let workingBotCount: Int

    public var isMultiNode: Bool { totalNodeCount > 1 }

    public var allItems: [LunaMeshNodeBotItem] {
        allGroups.flatMap(\.items)
    }

    public var filteredItems: [LunaMeshNodeBotItem] {
        filteredGroups.flatMap(\.items)
    }
}

// MARK: - 纯函数聚合器（支持全量无 UI 单元测试）

public enum LunaMeshBotTeamAggregator {
    public static func buildSnapshot(
        nodes: [LunaMeshNodeProfile],
        nodeStates: [String: LunaMeshNodeRuntimeState],
        activeNodeId: String,
        liveActiveBots: [LunaMausBot],
        liveActiveConnected: Bool,
        liveActiveAuthExpired: Bool = false,
        fallbackHostName: String = "",
        searchQuery: String = "",
        selectedNodeIdFilter: String? = nil
    ) -> LunaMeshBotTeamSnapshot {
        let rawEnabledNodes = nodes.filter(\.isEnabled)
        let dedupResult = LunaMeshNodeDeduplicator.deduplicateAndMerge(rawEnabledNodes, activeNodeId: activeNodeId)
        let enabledNodes = dedupResult.nodes
        let rawGroups: [LunaMeshNodeBotGroup]

        if enabledNodes.isEmpty {
            rawGroups = buildFallbackLocalGroups(
                liveActiveBots: liveActiveBots,
                liveActiveConnected: liveActiveConnected,
                liveActiveAuthExpired: liveActiveAuthExpired,
                fallbackHostName: fallbackHostName
            )
        } else {
            let effectiveActiveId = dedupResult.remappedActiveNodeId ?? activeNodeId
            let resolvedActiveId: String = {
                if !effectiveActiveId.isEmpty, enabledNodes.contains(where: { $0.nodeId == effectiveActiveId }) {
                    return effectiveActiveId
                }
                return enabledNodes.first(where: \.isPrimary)?.nodeId ?? enabledNodes[0].nodeId
            }()

            // 若有旧重复 nodeId 已被折叠到规范 nodeId，合并查找可用运行态（优先规范 nodeId，其次在线态）
            var aliasIdsByCanonical: [String: [String]] = [:]
            for (droppedId, canonicalId) in dedupResult.mergedNodeIdMap {
                aliasIdsByCanonical[canonicalId, default: []].append(droppedId)
            }

            rawGroups = enabledNodes.map { node in
                let runtime: LunaMeshNodeRuntimeState? = {
                    if let direct = nodeStates[node.nodeId], direct.isOnline || !direct.bots.isEmpty || direct.isAuthError {
                        return direct
                    }
                    let aliases = aliasIdsByCanonical[node.nodeId] ?? []
                    if let onlineAlias = aliases.compactMap({ nodeStates[$0] }).first(where: { $0.isOnline || !$0.bots.isEmpty }) {
                        return onlineAlias
                    }
                    return nodeStates[node.nodeId]
                }()
                return buildGroup(
                    node: node,
                    runtime: runtime,
                    isCurrentActive: node.nodeId == resolvedActiveId,
                    liveActiveBots: liveActiveBots,
                    liveActiveConnected: liveActiveConnected,
                    liveActiveAuthExpired: liveActiveAuthExpired
                )
            }
            .sorted(by: compareGroups)
        }

        let totalNodeCount = rawGroups.count
        let onlineNodeCount = rawGroups.filter(\.isOnline).count
        let totalBotCount = rawGroups.reduce(0) { $0 + $1.items.count }
        let workingBotCount = rawGroups.reduce(0) { partial, group in
            partial + group.items.filter { $0.isNodeOnline && $0.bot.isWorking }.count
        }

        let filteredGroups = applyFilters(
            to: rawGroups,
            searchQuery: searchQuery,
            selectedNodeIdFilter: selectedNodeIdFilter
        )

        return LunaMeshBotTeamSnapshot(
            allGroups: rawGroups,
            filteredGroups: filteredGroups,
            totalNodeCount: totalNodeCount,
            onlineNodeCount: onlineNodeCount,
            totalBotCount: totalBotCount,
            workingBotCount: workingBotCount
        )
    }

    private static func buildGroup(
        node: LunaMeshNodeProfile,
        runtime: LunaMeshNodeRuntimeState?,
        isCurrentActive: Bool,
        liveActiveBots: [LunaMausBot],
        liveActiveConnected: Bool,
        liveActiveAuthExpired: Bool
    ) -> LunaMeshNodeBotGroup {
        let isAuthError = (runtime?.isAuthError ?? false) || (isCurrentActive && liveActiveAuthExpired)
        let isRefreshing = runtime?.isRefreshing ?? false

        let isOnline: Bool
        let resolvedBots: [LunaMausBot]
        if isAuthError {
            // 401/403 鉴权失败严禁展示旧缓存机器人
            isOnline = false
            resolvedBots = []
        } else if isCurrentActive {
            isOnline = liveActiveConnected || (runtime?.isOnline ?? false)
            if !liveActiveBots.isEmpty {
                resolvedBots = liveActiveBots
            } else {
                resolvedBots = LunaBotRemovalPolicy.visibleBots(from: runtime?.bots ?? [])
            }
        } else {
            isOnline = runtime?.isOnline ?? false
            resolvedBots = LunaBotRemovalPolicy.visibleBots(from: runtime?.bots ?? [])
        }

        let cleanName = node.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = cleanName.isEmpty ? "远程设备" : cleanName
        let routeBadge = isOnline ? (runtime?.routeBadgeText ?? "直连") : "离线"
        let routeSymbol = isOnline ? (runtime?.routeSymbolName ?? "bolt.fill") : "wifi.slash"
        let sortedBots = sortBots(resolvedBots)

        let items = sortedBots.map { bot in
            LunaMeshNodeBotItem(
                nodeId: node.nodeId, nodeDisplayName: displayName, nodePlatform: node.platform,
                isPrimaryNode: node.isPrimary, isCurrentActiveNode: isCurrentActive,
                isNodeOnline: isOnline, isAuthError: isAuthError,
                routeBadgeText: routeBadge, routeSymbolName: routeSymbol,
                latencyMs: isOnline ? runtime?.latencyMs : nil, bot: bot
            )
        }
        return LunaMeshNodeBotGroup(
            nodeId: node.nodeId, displayName: displayName, platform: node.platform,
            isPrimary: node.isPrimary, isCurrentActive: isCurrentActive,
            isOnline: isOnline, isRefreshing: isRefreshing, isAuthError: isAuthError,
            routeBadgeText: routeBadge, routeSymbolName: routeSymbol,
            latencyMs: isOnline ? runtime?.latencyMs : nil,
            lastError: isOnline ? nil : runtime?.lastError, items: items
        )
    }

    private static func buildFallbackLocalGroups(
        liveActiveBots: [LunaMausBot],
        liveActiveConnected: Bool,
        liveActiveAuthExpired: Bool,
        fallbackHostName: String
    ) -> [LunaMeshNodeBotGroup] {
        guard !liveActiveBots.isEmpty || liveActiveConnected || liveActiveAuthExpired else { return [] }
        let hostName = fallbackHostName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = hostName.isEmpty ? "当前设备" : hostName
        let isOnline = liveActiveConnected && !liveActiveAuthExpired
        let routeBadge = isOnline ? "直连" : "离线"
        let routeSymbol = isOnline ? "bolt.fill" : "wifi.slash"
        let resolvedBots = liveActiveAuthExpired ? [] : sortBots(liveActiveBots)
        let items = resolvedBots.map { bot in
            LunaMeshNodeBotItem(
                nodeId: "local-active", nodeDisplayName: displayName, nodePlatform: "macos",
                isPrimaryNode: true, isCurrentActiveNode: true,
                isNodeOnline: isOnline, isAuthError: liveActiveAuthExpired,
                routeBadgeText: routeBadge, routeSymbolName: routeSymbol,
                latencyMs: nil, bot: bot
            )
        }
        return [
            LunaMeshNodeBotGroup(
                nodeId: "local-active", displayName: displayName, platform: "macos",
                isPrimary: true, isCurrentActive: true, isOnline: isOnline,
                isRefreshing: false, isAuthError: liveActiveAuthExpired, routeBadgeText: routeBadge,
                routeSymbolName: routeSymbol, latencyMs: nil,
                lastError: liveActiveAuthExpired ? "登录凭证已失效，请重新配对" : (isOnline ? nil : "设备暂时离线"),
                items: items
            ),
        ]
    }

    private static func sortBots(_ bots: [LunaMausBot]) -> [LunaMausBot] {
        bots.sorted { lhs, rhs in
            let lChief = lhs.chiefOfStaff == true
            let rChief = rhs.chiefOfStaff == true
            if lChief != rChief { return lChief }
            if lhs.isWorking != rhs.isWorking { return lhs.isWorking }
            return false
        }
    }

    private static func compareGroups(_ lhs: LunaMeshNodeBotGroup, _ rhs: LunaMeshNodeBotGroup) -> Bool {
        if lhs.isCurrentActive != rhs.isCurrentActive { return lhs.isCurrentActive }
        if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
        if lhs.isOnline != rhs.isOnline { return lhs.isOnline }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
    }

    private static func applyFilters(
        to groups: [LunaMeshNodeBotGroup],
        searchQuery: String,
        selectedNodeIdFilter: String?
    ) -> [LunaMeshNodeBotGroup] {
        let nodeScoped: [LunaMeshNodeBotGroup] = if let filterId = selectedNodeIdFilter, !filterId.isEmpty {
            groups.filter { $0.nodeId == filterId }
        } else {
            groups
        }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return nodeScoped }

        return nodeScoped.compactMap { group in
            let deviceMatches = group.displayName.lowercased().contains(query)
                || group.platform.lowercased().contains(query)
            if deviceMatches {
                return group
            }
            let matchedItems = group.items.filter { item in
                item.bot.name.lowercased().contains(query)
                    || item.bot.roleSummary.lowercased().contains(query)
                    || item.bot.modelDisplayText.lowercased().contains(query)
            }
            guard !matchedItems.isEmpty else { return nil }
            return LunaMeshNodeBotGroup(
                nodeId: group.nodeId,
                displayName: group.displayName,
                platform: group.platform,
                isPrimary: group.isPrimary,
                isCurrentActive: group.isCurrentActive,
                isOnline: group.isOnline,
                isRefreshing: group.isRefreshing,
                isAuthError: group.isAuthError,
                routeBadgeText: group.routeBadgeText,
                routeSymbolName: group.routeSymbolName,
                latencyMs: group.latencyMs,
                lastError: group.lastError,
                items: matchedItems
            )
        }
    }
}
