import Foundation

// MARK: - 全局任务网络画布 · 过滤模式与状态语义

public enum LunaTaskNetworkFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case inProgress
    case needsDecision

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .inProgress: return "进行中"
        case .needsDecision: return "等你拍板"
        }
    }
}

public enum LunaTaskNetworkNodeStatus: String, Sendable {
    case decision
    case interrupted
    case working
    case todo
    case done

    public var label: String {
        switch self {
        case .decision: return "等你拍板"
        case .interrupted: return "已中断"
        case .working: return "进行中"
        case .todo: return "待办"
        case .done: return "已完成"
        }
    }

    public var defaultStageColumn: Int {
        switch self {
        case .todo: return 0
        case .working: return 1
        case .decision, .interrupted: return 2
        case .done: return 3
        }
    }

    public var stageLabel: String {
        switch self {
        case .todo: return "规划 / 待办"
        case .working: return "执行中"
        case .decision: return "等你拍板"
        case .interrupted: return "中断待续跑"
        case .done: return "已交付"
        }
    }
}

public struct LunaTaskNetworkCollabContext: Sendable {
    public var flowStages: [LunaCollabFlowStageDTO]
    public var handoffs: [LunaCollabHandoffDTO]
    public var artifacts: [LunaCollabArtifactItem]
    public var collabDir: String?
    public var projectName: String?
    public var summaryText: String?
    public var blockerReason: String?
    public var members: [LunaCollabMemberDTO]

    public var hasBlackboard: Bool {
        if let dir = collabDir?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
            return true
        }
        if !artifacts.isEmpty {
            return true
        }
        if let summary = summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return true
        }
        return false
    }

    public init(
        flowStages: [LunaCollabFlowStageDTO] = [],
        handoffs: [LunaCollabHandoffDTO] = [],
        artifacts: [LunaCollabArtifactItem] = [],
        collabDir: String? = nil,
        projectName: String? = nil,
        summaryText: String? = nil,
        blockerReason: String? = nil,
        members: [LunaCollabMemberDTO] = []
    ) {
        self.flowStages = flowStages
        self.handoffs = handoffs
        self.artifacts = artifacts
        self.collabDir = collabDir
        self.projectName = projectName
        self.summaryText = summaryText
        self.blockerReason = blockerReason
        self.members = members
    }
}

public struct LunaTaskNetworkCounts: Equatable, Sendable {
    public var total: Int
    public var inProgress: Int
    public var needsDecision: Int
    public var visibleNodeCount: Int
    public var visibleGroupCount: Int

    public static let empty = LunaTaskNetworkCounts(
        total: 0,
        inProgress: 0,
        needsDecision: 0,
        visibleNodeCount: 0,
        visibleGroupCount: 0
    )
}

public struct LunaTaskNetworkGraphOutput {
    public let payload: [String: Any]
    public let counts: LunaTaskNetworkCounts
    public let visibleItemIds: Set<String>
    public let visibleGroupIds: Set<String>
}

// MARK: - 全局任务网络 DAG 拓扑布局与载荷构建器（纯逻辑，零隐私，可单测）

public enum LunaTaskNetworkGraphBuilder {
    private static let nodeWidth: Double = 248
    private static let nodeHeight: Double = 136
    private static let columnGap: Double = 78
    private static let rowGap: Double = 30
    private static let laneHeaderHeight: Double = 64
    private static let lanePaddingX: Double = 24
    private static let lanePaddingBottom: Double = 24
    private static let laneGapY: Double = 44

    private static let avatarPalette: [String] = [
        "#007AFF", "#5856D6", "#AF52DE", "#FF9500", "#34C759", "#00A3A3", "#FF2D55"
    ]

    public static func classifyStatus(
        item: LunaMausUnifiedBoardItem,
        isInterrupted: Bool = false
    ) -> LunaTaskNetworkNodeStatus {
        if isInterrupted { return .interrupted }
        if item.needsAttention { return .decision }
        if item.isWorking || item.column == .inProgress { return .working }
        if item.column == .done { return .done }
        return .todo
    }

    public static func matchesFilter(
        status: LunaTaskNetworkNodeStatus,
        filter: LunaTaskNetworkFilter,
        hideCompleted: Bool
    ) -> Bool {
        if hideCompleted && status == .done && filter != .needsDecision {
            return false
        }
        switch filter {
        case .all:
            return true
        case .inProgress:
            return status == .working || status == .todo
        case .needsDecision:
            return status == .decision || status == .interrupted
        }
    }

    public static func avatarColorHex(for seed: String) -> String {
        var hash: UInt64 = 5381
        for b in seed.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(b)
        }
        return avatarPalette[Int(hash % UInt64(avatarPalette.count))]
    }

    public static func botInitial(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "助" }
        return String(first)
    }

    public static func build(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        collabContexts: [String: LunaTaskNetworkCollabContext] = [:],
        filter: LunaTaskNetworkFilter = .all,
        hideCompleted: Bool = false,
        isDark: Bool = false,
        showMiniMap: Bool = true
    ) -> LunaTaskNetworkGraphOutput {
        // 1. 统计全量三态计数（供顶栏滤镜角标实时展示）
        let interruptedIds: Set<String> = Set(
            collabGroups.flatMap { group in
                group.members.filter(\.isInterrupted).map(\.item.id)
            }
        )
        var totalCount = 0
        var inProgressCount = 0
        var needsDecisionCount = 0
        for item in boardItems {
            totalCount += 1
            let st = classifyStatus(item: item, isInterrupted: interruptedIds.contains(item.id))
            if st == .working || st == .todo { inProgressCount += 1 }
            if st == .decision || st == .interrupted { needsDecisionCount += 1 }
        }

        var nodes: [[String: Any]] = []
        var edges: [[String: Any]] = []
        var visibleItemIds = Set<String>()
        var visibleGroupIds = Set<String>()
        var groupedItemIds = Set<String>()

        var cursorY: Double = 36

        // 2. 渲染多 Bot 协同任务组（每组一个横向泳道大框 + 内部自动 DAG 拓扑）
        let sortedGroups = collabGroups.sorted { a, b in
            let aUrgent = (a.attentionCount + a.interruptedCount) > 0 ? 1 : 0
            let bUrgent = (b.attentionCount + b.interruptedCount) > 0 ? 1 : 0
            if aUrgent != bUrgent { return aUrgent > bUrgent }
            if a.workingCount != b.workingCount { return a.workingCount > b.workingCount }
            return a.updatedAtMs > b.updatedAtMs
        }

        for group in sortedGroups {
            for member in group.members {
                groupedItemIds.insert(member.item.id)
            }
            let context = collabContexts[group.id] ?? LunaTaskNetworkCollabContext()
            let visibleMembers = group.members.filter { member in
                let st = classifyStatus(item: member.item, isInterrupted: member.isInterrupted)
                return matchesFilter(status: st, filter: filter, hideCompleted: hideCompleted)
            }
            guard !visibleMembers.isEmpty else { continue }
            visibleGroupIds.insert(group.id)

            // 计算拓扑列序：优先服务端 flowStages -> 其次 handoffs Kahn 分层 -> 兜底按状态阶段列
            let columnByItemId = computeTopologicalColumns(
                members: visibleMembers,
                flowStages: context.flowStages,
                handoffs: context.handoffs
            )
            let groupedByCol = Dictionary(grouping: visibleMembers) { columnByItemId[$0.item.id] ?? 0 }
            let sortedCols = groupedByCol.keys.sorted()

            let maxRows = sortedCols.map { groupedByCol[$0]?.count ?? 1 }.max() ?? 1
            let colCount = max(1, sortedCols.count)
            let laneWidth = lanePaddingX * 2 + Double(colCount) * nodeWidth + Double(max(0, colCount - 1)) * columnGap
            let laneHeight = laneHeaderHeight + Double(maxRows) * nodeHeight + Double(max(0, maxRows - 1)) * rowGap + lanePaddingBottom

            let groupNodeId = "tg-\(group.id)"
            let decisionCount = group.attentionCount + group.interruptedCount
            nodes.append([
                "id": groupNodeId,
                "type": "taskGroup",
                "position": ["x": 36.0, "y": cursorY],
                "style": ["width": laneWidth, "height": laneHeight],
                "zIndex": -1,
                "selectable": false,
                "data": [
                    "groupId": group.id,
                    "title": group.title,
                    "totalCount": group.totalCount,
                    "completedCount": group.completedCount,
                    "workingCount": group.workingCount,
                    "decisionCount": decisionCount,
                    "needsDecision": decisionCount > 0
                ]
            ])

            var nodeIdByItemId: [String: String] = [:]
            var nodeIdByBotName: [String: String] = [:]
            var statusByNodeId: [String: LunaTaskNetworkNodeStatus] = [:]

            for (colIdx, colKey) in sortedCols.enumerated() {
                let colMembers = (groupedByCol[colKey] ?? []).sorted { a, b in
                    if a.item.updatedAtMs != b.item.updatedAtMs { return a.item.updatedAtMs > b.item.updatedAtMs }
                    return a.id < b.id
                }
                let x = 36.0 + lanePaddingX + Double(colIdx) * (nodeWidth + columnGap)
                let colTotalHeight = Double(colMembers.count) * nodeHeight + Double(max(0, colMembers.count - 1)) * rowGap
                let contentAreaHeight = laneHeight - laneHeaderHeight - lanePaddingBottom
                let startY = cursorY + laneHeaderHeight + max(0, (contentAreaHeight - colTotalHeight) / 2.0)

                for (rowIdx, member) in colMembers.enumerated() {
                    let y = startY + Double(rowIdx) * (nodeHeight + rowGap)
                    let item = member.item
                    let status = classifyStatus(item: item, isInterrupted: member.isInterrupted)
                    let nodeId = "tn-\(item.id)"
                    visibleItemIds.insert(item.id)
                    nodeIdByItemId[item.id] = nodeId
                    nodeIdByBotName[member.botName.lowercased()] = nodeId
                    statusByNodeId[nodeId] = status

                    let artifactCount = countArtifacts(
                        in: context.artifacts,
                        threadId: item.threadId,
                        botName: member.botName
                    )
                    let stageName = stageLabelFor(
                        threadId: item.threadId,
                        flowStages: context.flowStages,
                        fallback: status.stageLabel
                    )
                    let summary = cleanSummary(item.subtitle, fallback: member.interruptionReason ?? status.stageLabel)

                    nodes.append([
                        "id": nodeId,
                        "type": "taskNode",
                        "position": ["x": x, "y": y],
                        "zIndex": 2,
                        "data": [
                            "itemId": item.id,
                            "groupId": group.id,
                            "threadId": item.threadId ?? "",
                            "botId": item.bot?.id ?? "",
                            "botName": member.botName,
                            "botInitial": botInitial(for: member.botName),
                            "avatarColor": avatarColorHex(for: member.botName),
                            "title": member.cleanTaskTitle.isEmpty ? item.title : member.cleanTaskTitle,
                            "summary": summary,
                            "status": status.rawValue,
                            "statusLabel": status.label,
                            "stageLabel": stageName,
                            "artifactCount": artifactCount
                        ]
                    ])
                }
            }

            // 显式交接边优先
            var addedEdgeKeys = Set<String>()
            for (hIdx, handoff) in context.handoffs.enumerated() {
                let fromKey = (handoff.fromBotName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let toKey = (handoff.toBotName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !fromKey.isEmpty, !toKey.isEmpty, fromKey != toKey,
                      let sourceId = nodeIdByBotName[fromKey],
                      let targetId = nodeIdByBotName[toKey] else { continue }
                let pairKey = "\(sourceId)->\(targetId)"
                guard addedEdgeKeys.insert(pairKey).inserted else { continue }
                let targetStatus = statusByNodeId[targetId] ?? .todo
                let isFlowing = (targetStatus == .working || targetStatus == .decision)
                var edge: [String: Any] = [
                    "id": "e-ho-\(group.id)-\(hIdx)",
                    "source": sourceId,
                    "target": targetId,
                    "type": "smoothstep",
                    "animated": isFlowing,
                    "style": [
                        "stroke": isFlowing ? "#007AFF" : (isDark ? "#636366" : "#8E8E93"),
                        "strokeWidth": isFlowing ? 2.2 : 1.5
                    ]
                ]
                let labelText = (handoff.artifactTitle ?? handoff.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !labelText.isEmpty {
                    edge["label"] = String(labelText.prefix(18))
                }
                edges.append(edge)
            }

            // 无显式交接边时，自动按相邻拓扑列生成推进连线
            if addedEdgeKeys.isEmpty && sortedCols.count >= 2 {
                for idx in 0..<(sortedCols.count - 1) {
                    let leftMembers = groupedByCol[sortedCols[idx]] ?? []
                    let rightMembers = groupedByCol[sortedCols[idx + 1]] ?? []
                    guard let anchorLeft = leftMembers.first, let sourceId = nodeIdByItemId[anchorLeft.item.id] else { continue }
                    for targetMember in rightMembers {
                        guard let targetId = nodeIdByItemId[targetMember.item.id], sourceId != targetId else { continue }
                        let pairKey = "\(sourceId)->\(targetId)"
                        guard addedEdgeKeys.insert(pairKey).inserted else { continue }
                        let targetStatus = statusByNodeId[targetId] ?? .todo
                        let isFlowing = (targetStatus == .working || targetStatus == .decision)
                        edges.append([
                            "id": "e-stage-\(group.id)-\(sourceId)-\(targetId)",
                            "source": sourceId,
                            "target": targetId,
                            "type": "smoothstep",
                            "animated": isFlowing,
                            "style": [
                                "stroke": isFlowing ? "#007AFF" : (isDark ? "#52525B" : "#AEAEB2"),
                                "strokeWidth": isFlowing ? 2.0 : 1.4
                            ]
                        ])
                    }
                }
            }

            cursorY += laneHeight + laneGapY
        }

        // 3. 渲染独立单人任务（按状态阶段列自动成网，确保“打开即有网、绝不空荡”）
        let standaloneItems = boardItems.filter { item in
            guard !groupedItemIds.contains(item.id) else { return false }
            let st = classifyStatus(item: item, isInterrupted: interruptedIds.contains(item.id))
            return matchesFilter(status: st, filter: filter, hideCompleted: hideCompleted)
        }

        if !standaloneItems.isEmpty {
            let byStage = Dictionary(grouping: standaloneItems) { item -> Int in
                classifyStatus(item: item, isInterrupted: interruptedIds.contains(item.id)).defaultStageColumn
            }
            let sortedCols = byStage.keys.sorted()
            let maxRows = sortedCols.map { byStage[$0]?.count ?? 1 }.max() ?? 1
            let colCount = max(1, sortedCols.count)
            let laneWidth = lanePaddingX * 2 + Double(colCount) * nodeWidth + Double(max(0, colCount - 1)) * columnGap
            let laneHeight = laneHeaderHeight + Double(maxRows) * nodeHeight + Double(max(0, maxRows - 1)) * rowGap + lanePaddingBottom

            let doneInStandalone = standaloneItems.filter { $0.column == .done }.count
            let workingInStandalone = standaloneItems.filter {
                classifyStatus(item: $0, isInterrupted: interruptedIds.contains($0.id)) == .working
            }.count
            let decisionInStandalone = standaloneItems.filter {
                let st = classifyStatus(item: $0, isInterrupted: interruptedIds.contains($0.id))
                return st == .decision || st == .interrupted
            }.count

            nodes.append([
                "id": "tg-standalone",
                "type": "taskGroup",
                "position": ["x": 36.0, "y": cursorY],
                "style": ["width": laneWidth, "height": laneHeight],
                "zIndex": -1,
                "selectable": false,
                "data": [
                    "groupId": "",
                    "title": "独立任务线",
                    "totalCount": standaloneItems.count,
                    "completedCount": doneInStandalone,
                    "workingCount": workingInStandalone,
                    "decisionCount": decisionInStandalone,
                    "needsDecision": decisionInStandalone > 0
                ]
            ])

            var stageAnchorNodeIds: [Int: [String]] = [:]
            var statusByNodeId: [String: LunaTaskNetworkNodeStatus] = [:]

            for (colIdx, colKey) in sortedCols.enumerated() {
                let colItems = (byStage[colKey] ?? []).sorted { a, b in
                    if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
                    return a.id < b.id
                }
                let x = 36.0 + lanePaddingX + Double(colIdx) * (nodeWidth + columnGap)
                let colTotalHeight = Double(colItems.count) * nodeHeight + Double(max(0, colItems.count - 1)) * rowGap
                let contentAreaHeight = laneHeight - laneHeaderHeight - lanePaddingBottom
                let startY = cursorY + laneHeaderHeight + max(0, (contentAreaHeight - colTotalHeight) / 2.0)

                for (rowIdx, item) in colItems.enumerated() {
                    let y = startY + Double(rowIdx) * (nodeHeight + rowGap)
                    let status = classifyStatus(item: item, isInterrupted: interruptedIds.contains(item.id))
                    let nodeId = "tn-\(item.id)"
                    let botName = item.bot?.name ?? "助手"
                    visibleItemIds.insert(item.id)
                    stageAnchorNodeIds[colKey, default: []].append(nodeId)
                    statusByNodeId[nodeId] = status

                    nodes.append([
                        "id": nodeId,
                        "type": "taskNode",
                        "position": ["x": x, "y": y],
                        "zIndex": 2,
                        "data": [
                            "itemId": item.id,
                            "groupId": "",
                            "threadId": item.threadId ?? "",
                            "botId": item.bot?.id ?? "",
                            "botName": botName,
                            "botInitial": botInitial(for: botName),
                            "avatarColor": avatarColorHex(for: botName),
                            "title": item.title,
                            "summary": cleanSummary(item.subtitle, fallback: status.stageLabel),
                            "status": status.rawValue,
                            "statusLabel": status.label,
                            "stageLabel": status.stageLabel,
                            "artifactCount": 0
                        ]
                    ])
                }
            }

            if sortedCols.count >= 2 {
                for idx in 0..<(sortedCols.count - 1) {
                    guard let sourceId = stageAnchorNodeIds[sortedCols[idx]]?.first,
                          let targets = stageAnchorNodeIds[sortedCols[idx + 1]] else { continue }
                    for targetId in targets.prefix(3) where sourceId != targetId {
                        let targetStatus = statusByNodeId[targetId] ?? .todo
                        let isFlowing = (targetStatus == .working || targetStatus == .decision)
                        edges.append([
                            "id": "e-standalone-\(sourceId)-\(targetId)",
                            "source": sourceId,
                            "target": targetId,
                            "type": "smoothstep",
                            "animated": isFlowing,
                            "style": [
                                "stroke": isFlowing ? "#007AFF" : (isDark ? "#52525B" : "#C7C7CC"),
                                "strokeWidth": 1.4,
                                "strokeDasharray": isFlowing ? "" : "5 4"
                            ]
                        ])
                    }
                }
            }
        }

        let payload: [String: Any] = [
            "nodes": nodes,
            "edges": edges,
            "theme": isDark ? "dark" : "light",
            "showMiniMap": showMiniMap
        ]

        let counts = LunaTaskNetworkCounts(
            total: totalCount,
            inProgress: inProgressCount,
            needsDecision: needsDecisionCount,
            visibleNodeCount: visibleItemIds.count,
            visibleGroupCount: visibleGroupIds.count
        )

        return LunaTaskNetworkGraphOutput(
            payload: payload,
            counts: counts,
            visibleItemIds: visibleItemIds,
            visibleGroupIds: visibleGroupIds
        )
    }

    // MARK: - 拓扑列计算（FlowStages 优先 → Handoffs Kahn 拓扑分层 → 状态列兜底）

    private static func computeTopologicalColumns(
        members: [LunaBoardCollabMemberStatus],
        flowStages: [LunaCollabFlowStageDTO],
        handoffs: [LunaCollabHandoffDTO]
    ) -> [String: Int] {
        var result: [String: Int] = [:]

        // 1. 显式 flowStages 映射
        if !flowStages.isEmpty {
            var stageByThread: [String: Int] = [:]
            for (idx, stage) in flowStages.enumerated() {
                let rank = stage.stageIndex ?? idx
                for tid in stage.memberThreadIds ?? [] where !tid.isEmpty {
                    stageByThread[tid] = rank
                }
            }
            if !stageByThread.isEmpty {
                for m in members {
                    if let tid = m.item.threadId, let rank = stageByThread[tid] {
                        result[m.item.id] = rank
                    } else {
                        result[m.item.id] = classifyStatus(item: m.item, isInterrupted: m.isInterrupted).defaultStageColumn
                    }
                }
                return result
            }
        }

        // 2. 根据 handoffs 执行 Kahn 拓扑分层
        if !handoffs.isEmpty {
            let memberByBot = Dictionary(
                members.map { ($0.botName.lowercased(), $0.item.id) },
                uniquingKeysWith: { first, _ in first }
            )
            var adj: [String: [String]] = [:]
            var inDegree: [String: Int] = Dictionary(uniqueKeysWithValues: members.map { ($0.item.id, 0) })
            var hasValidEdge = false

            for h in handoffs {
                let fromKey = (h.fromBotName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let toKey = (h.toBotName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let u = memberByBot[fromKey], let v = memberByBot[toKey], u != v else { continue }
                if !(adj[u] ?? []).contains(v) {
                    adj[u, default: []].append(v)
                    inDegree[v, default: 0] += 1
                    hasValidEdge = true
                }
            }

            if hasValidEdge {
                var queue = members.map(\.item.id).filter { (inDegree[$0] ?? 0) == 0 }
                var rank: [String: Int] = [:]
                for id in queue { rank[id] = 0 }
                var head = 0
                while head < queue.count {
                    let u = queue[head]
                    head += 1
                    let nextRank = (rank[u] ?? 0) + 1
                    for v in adj[u] ?? [] {
                        rank[v] = max(rank[v] ?? 0, nextRank)
                        inDegree[v] = (inDegree[v] ?? 1) - 1
                        if inDegree[v] == 0 {
                            queue.append(v)
                        }
                    }
                }
                for m in members {
                    result[m.item.id] = rank[m.item.id] ?? classifyStatus(item: m.item, isInterrupted: m.isInterrupted).defaultStageColumn
                }
                return result
            }
        }

        // 3. 兜底按状态列排布
        for m in members {
            result[m.item.id] = classifyStatus(item: m.item, isInterrupted: m.isInterrupted).defaultStageColumn
        }
        return result
    }

    private static func countArtifacts(
        in artifacts: [LunaCollabArtifactItem],
        threadId: String?,
        botName: String
    ) -> Int {
        guard !artifacts.isEmpty else { return 0 }
        let tid = (threadId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerBot = botName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return artifacts.filter { art in
            if !tid.isEmpty, let artTid = art.threadId, artTid == tid { return true }
            if !lowerBot.isEmpty, let artBot = art.botName?.lowercased(), artBot == lowerBot { return true }
            return false
        }.count
    }

    private static func stageLabelFor(
        threadId: String?,
        flowStages: [LunaCollabFlowStageDTO],
        fallback: String
    ) -> String {
        guard let tid = threadId, !tid.isEmpty else { return fallback }
        if let stage = flowStages.first(where: { ($0.memberThreadIds ?? []).contains(tid) }),
           let label = stage.label?.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty {
            return label
        }
        return fallback
    }

    private static func cleanSummary(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return fallback }
        return String(trimmed.prefix(64))
    }
}
