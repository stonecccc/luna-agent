import Foundation

// MARK: - 方案 B：融合自适应思维导图任务看板 · 数据模型与纯 Swift 构建器（零隐私，可单测）

public enum LunaMindmapTimeWindow: String, CaseIterable, Identifiable, Sendable {
    case today
    case last3Days
    case thisWeek

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "今天"
        case .last3Days: return "近 3 天"
        case .thisWeek: return "本周"
        }
    }

    public var overviewPrefix: String {
        switch self {
        case .today: return "今天工作总览"
        case .last3Days: return "近 3 天工作总览"
        case .thisWeek: return "本周工作总览"
        }
    }

    public func cutoffMs(from now: Date, calendar: Calendar = .current) -> Double {
        switch self {
        case .today:
            return calendar.startOfDay(for: now).timeIntervalSince1970 * 1000.0
        case .last3Days:
            return now.addingTimeInterval(-3 * 24 * 3600).timeIntervalSince1970 * 1000.0
        case .thisWeek:
            return now.addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970 * 1000.0
        }
    }
}

public enum LunaMindmapGroupingMode: String, CaseIterable, Identifiable, Sendable {
    case byStatus
    case byProject

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .byStatus: return "按状态看卡点"
        case .byProject: return "按项目看脉络"
        }
    }

    public var shortToggleTitle: String {
        switch self {
        case .byStatus: return "按状态"
        case .byProject: return "按项目"
        }
    }

    public var toggled: LunaMindmapGroupingMode {
        self == .byStatus ? .byProject : .byStatus
    }
}

public enum LunaMindmapBranchKind: String, CaseIterable, Identifiable, Sendable {
    case blocked
    case inProgress
    case blackboard
    case issues
    case completed
    case project

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blocked: return "卡住了 / 等你拍板"
        case .inProgress: return "正在推进"
        case .blackboard: return "团队协同黑板"
        case .issues: return "遗留问题 / 静默超时"
        case .completed: return "已完成战果"
        case .project: return "项目脉络"
        }
    }

    public var defaultExpanded: Bool {
        switch self {
        case .blocked, .inProgress, .blackboard, .project:
            return true
        case .issues:
            return true
        case .completed:
            return false
        }
    }

    public var toneHex: String {
        switch self {
        case .blocked: return "#FF3B30"
        case .inProgress: return "#007AFF"
        case .blackboard: return "#5856D6"
        case .issues: return "#D97706"
        case .completed: return "#34C759"
        case .project: return "#007AFF"
        }
    }
}

public enum LunaMindmapNodeStatus: String, Sendable {
    case decision
    case interrupted
    case working
    case issue
    case todo
    case done

    public var label: String {
        switch self {
        case .decision: return "等你拍板"
        case .interrupted: return "卡住了"
        case .working: return "推进中"
        case .issue: return "有风险"
        case .todo: return "待开始"
        case .done: return "已完成"
        }
    }

    public var actionLabel: String {
        switch self {
        case .decision: return "去拍板"
        case .interrupted: return "一键续跑"
        case .working: return "看进展"
        case .issue: return "查看详情"
        case .todo: return "去推进"
        case .done: return "看成果"
        }
    }

    public var isBlockedGroup: Bool {
        self == .decision || self == .interrupted
    }

    public var accentHex: String {
        switch self {
        case .decision: return "#FF9500"
        case .interrupted: return "#FF3B30"
        case .working: return "#007AFF"
        case .issue: return "#D97706"
        case .todo: return "#8E8E93"
        case .done: return "#34C759"
        }
    }
}

public struct LunaMindmapLeafNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let itemId: String
    public let groupId: String
    public let botName: String
    public let botInitial: String
    public let avatarColorHex: String
    public let text: String
    public let status: LunaMindmapNodeStatus
    public let durationText: String?
    public let isInterrupted: Bool
}

public struct LunaMindmapBlackboardMember: Identifiable, Hashable, Sendable {
    public let id: String
    public let botName: String
    public let botInitial: String
    public let status: LunaMindmapNodeStatus
    public let statusLabel: String
    public let summary: String
    public let isOrchestrator: Bool
}

public struct LunaMindmapTaskNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let itemId: String
    public let groupId: String
    public let threadId: String
    public let botId: String
    public let title: String
    public let botName: String
    public let botInitial: String
    public let avatarColorHex: String
    public let status: LunaMindmapNodeStatus
    public let statusLabel: String
    public let plainSummary: String
    public let durationText: String?
    public let actionLabel: String
    public let artifactCount: Int
    public let hasBlackboard: Bool
    public let blackboardTaskId: String?
    public let blackboardDocCount: Int
    public let blackboardSummary: String?
    public let blackboardMembers: [LunaMindmapBlackboardMember]
    public let isMultiBotCollab: Bool
    public let specialistCount: Int
    public let isInterrupted: Bool
    public let updatedAtMs: Double
    public let leaves: [LunaMindmapLeafNode]
}

public struct LunaMindmapBranch: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: LunaMindmapBranchKind
    public let title: String
    public let subtitle: String
    public let defaultExpanded: Bool
    public let tasks: [LunaMindmapTaskNode]

    public var count: Int { tasks.count }
}

public struct LunaMindmapTree: Sendable {
    public let requestedWindow: LunaMindmapTimeWindow
    public let effectiveWindow: LunaMindmapTimeWindow
    public let didAutoFallbackWindow: Bool
    public let autoFallbackNotice: String?
    public let groupingMode: LunaMindmapGroupingMode
    public let rootTitle: String
    public let rootSummary: String
    public let totalTaskCount: Int
    public let blockedCount: Int
    public let inProgressCount: Int
    public let issuesCount: Int
    public let completedCount: Int
    public let branches: [LunaMindmapBranch]

    public var isEmpty: Bool { totalTaskCount == 0 }
}

public struct LunaMindmapGraphPayload {
    public let payload: [String: Any]
    public let nodeCount: Int
    public let edgeCount: Int
}

// MARK: - 构建器核心实现

public enum LunaTaskMindmapBuilder {
    /// 静默超时判定阈值（分钟）：非已完成任务超过 30 分钟无推进归入「遗留问题 / 静默超时」
    public static let silentTimeoutThresholdMinutes: Int = 30

    private static let issueKeywords: [String] = [
        "风险", "未验证", "超时", "延期", "失败", "警告", "异常", "重试", "需观察", "部分完成", "待排查", "未通过"
    ]

    // MARK: - 去技术黑话大白话清洗器

    public static func sanitizePlainLanguage(_ raw: String, fallback: String, maxLength: Int = 28) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }

        // 剥离常见换行与多余空白
        text = text.replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "\r", with: " ")

        // 替换常见技术状态词与工程词为大白话
        let replacements: [(String, String)] = [
            ("pending_approval", "等你拍板"),
            ("awaiting_confirmation", "等你确认"),
            ("interrupted", "任务暂停待续"),
            ("blocked", "被卡住了"),
            ("timeout", "等待超时"),
            ("timed out", "等待超时"),
            ("HTTP 500", "服务暂时开小差"),
            ("HTTP 502", "服务暂时连不上"),
            ("HTTP 503", "服务正忙"),
            ("HTTP 504", "响应超时"),
            ("HTTP 401", "登录已过期"),
            ("HTTP 403", "暂无访问权限"),
            ("HTTP 404", "找不到内容"),
            ("WebView Error", "画布加载慢了"),
            ("threadId", "对应会话"),
            ("assignmentId", "任务单"),
            ("payload", "数据"),
            ("JSON", "数据")
        ]
        for (tech, plain) in replacements {
            text = text.replacingOccurrences(of: tech, with: plain, options: .caseInsensitive)
        }

        // 剥离方括号技术标签如 [thread:xxx] / [tool:xxx] / [step 1]
        if let regex = try? NSRegularExpression(pattern: "\\[(?:thread|tool|id|err|code|api)[^\\]]*\\]", options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }

        // 剥离绝对文件路径片段
        if let pathRegex = try? NSRegularExpression(pattern: "(?:/[A-Za-z0-9._-]+){2,}", options: []) {
            let range = NSRange(text.startIndex..., in: text)
            text = pathRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "相关文件")
        }

        // 压缩连续空格
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }

        if text.count > maxLength {
            let idx = text.index(text.startIndex, offsetBy: maxLength)
            return String(text[..<idx]) + "…"
        }
        return text
    }

    /// 格式化卡点/静默滞留时长（大白话）
    public static func formatDurationText(
        silentMinutes: Int,
        updatedAtMs: Double,
        now: Date,
        prefix: String
    ) -> String? {
        let elapsedMin: Int
        if silentMinutes > 0 {
            elapsedMin = silentMinutes
        } else if updatedAtMs > 0 {
            let deltaSec = max(0, now.timeIntervalSince1970 - updatedAtMs / 1000.0)
            elapsedMin = Int(deltaSec / 60.0)
        } else {
            return nil
        }

        if elapsedMin < 1 {
            return "\(prefix)刚刚"
        } else if elapsedMin < 60 {
            return "\(prefix) \(elapsedMin) 分钟"
        } else if elapsedMin < 24 * 60 {
            let hours = elapsedMin / 60
            return "\(prefix) \(hours) 小时"
        } else {
            let days = elapsedMin / (24 * 60)
            return "\(prefix) \(days) 天"
        }
    }

    // MARK: - 状态与遗留问题判定

    public static func classifyNodeStatus(
        item: LunaMausUnifiedBoardItem,
        isInterrupted: Bool,
        isStalled: Bool,
        silentMinutes: Int,
        interruptionReason: String?
    ) -> LunaMindmapNodeStatus {
        if isInterrupted { return .interrupted }
        if item.needsAttention || item.column == .inReview { return .decision }

        let combinedText = "\(item.subtitle) \(interruptionReason ?? "")"
        let hasIssueKeyword = issueKeywords.contains { combinedText.localizedCaseInsensitiveContains($0) }

        if item.column == .done {
            return hasIssueKeyword ? .issue : .done
        }
        if isStalled || silentMinutes >= silentTimeoutThresholdMinutes || hasIssueKeyword {
            return .issue
        }
        if item.isWorking || item.column == .inProgress {
            return .working
        }
        return .todo
    }

    public static func branchKind(for status: LunaMindmapNodeStatus) -> LunaMindmapBranchKind {
        switch status {
        case .decision, .interrupted:
            return .blocked
        case .working, .todo:
            return .inProgress
        case .issue:
            return .issues
        case .done:
            return .completed
        }
    }

    // MARK: - 构建 4 层语义树

    public static func buildTree(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        collabContexts: [String: LunaTaskNetworkCollabContext] = [:],
        blackboards: [LunaCollabBlackboardDTO] = [],
        requestedWindow: LunaMindmapTimeWindow = .today,
        groupingMode: LunaMindmapGroupingMode = .byStatus,
        onlyBlocked: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LunaMindmapTree {
        // 1. 解析有效时间窗口（若「今天」无任务则自动平滑回退到「近 3 天」或「本周」，永不无故空屏）
        let (effectiveWindow, didFallback, fallbackNotice) = resolveEffectiveWindow(
            requested: requestedWindow,
            boardItems: boardItems,
            collabGroups: collabGroups,
            now: now,
            calendar: calendar
        )
        let cutoffMs = effectiveWindow.cutoffMs(from: now, calendar: calendar)

        // 2. 将多 Bot 协同组与独立单人任务归一化为统一任务节点列表
        var groupedItemIds = Set<String>()
        var allTasks: [LunaMindmapTaskNode] = []

        for group in collabGroups {
            let groupLatestMs = max(
                group.updatedAtMs,
                group.members.map(\.item.updatedAtMs).max() ?? 0
            )
            // 记录所有成员 ID，防止被重复当成独立单人任务
            for m in group.members {
                groupedItemIds.insert(m.item.id)
            }

            // 如果整组在时间窗内活跃，或有正在进行/卡住的成员（卡点永不因时间窗被静默漏掉）
            let hasActiveOrBlockedMember = group.members.contains { m in
                m.isInterrupted || m.item.needsAttention || m.item.isWorking || m.item.column == .inReview
            }
            guard groupLatestMs >= cutoffMs || hasActiveOrBlockedMember else { continue }

            let context = collabContexts[group.id] ?? LunaTaskNetworkCollabContext()
            let taskNode = buildTaskNode(from: group, context: context, now: now)
            allTasks.append(taskNode)
        }

        for item in boardItems where !groupedItemIds.contains(item.id) {
            let isUrgent = item.needsAttention || item.isWorking || item.column == .inReview
            guard item.updatedAtMs >= cutoffMs || isUrgent else { continue }
            let taskNode = buildTaskNode(from: item, now: now)
            allTasks.append(taskNode)
        }

        // 统一排序：卡点优先 → 推进中 → 遗留问题 → 已完成，同级按最新活跃时间倒序
        allTasks.sort { a, b in
            let pa = sortPriority(for: a.status)
            let pb = sortPriority(for: b.status)
            if pa != pb { return pa < pb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }

        // 3. 统计 4 态总数（用于根节点与顶部「只看卡点」徽标）
        let blockedTasks = allTasks.filter { branchKind(for: $0.status) == .blocked }
        let inProgressTasks = allTasks.filter { branchKind(for: $0.status) == .inProgress }
        let issueTasks = allTasks.filter { branchKind(for: $0.status) == .issues }
        let completedTasks = allTasks.filter { branchKind(for: $0.status) == .completed }

        let totalCount = allTasks.count
        let blockedCount = blockedTasks.count
        let inProgressCount = inProgressTasks.count
        let issuesCount = issueTasks.count
        let completedCount = completedTasks.count

        // 3.5 构建团队协同黑板节点（无数据时静默隐藏，100% 向后兼容）
        let blackboardNodes: [LunaMindmapTaskNode] = buildBlackboardTaskNodes(
            from: blackboards,
            cutoffMs: cutoffMs,
            onlyBlocked: onlyBlocked,
            now: now
        )

        // 4. 构造分支（按状态看卡点 vs 按项目看脉络）
        var branches: [LunaMindmapBranch] = []
        if onlyBlocked {
            if !blockedTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-blocked",
                    kind: .blocked,
                    title: LunaMindmapBranchKind.blocked.title,
                    subtitle: "\(blockedTasks.count) 处需你拍板或处理",
                    defaultExpanded: true,
                    tasks: blockedTasks
                ))
            }
            if !blackboardNodes.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-blackboards",
                    kind: .blackboard,
                    title: LunaMindmapBranchKind.blackboard.title,
                    subtitle: "\(blackboardNodes.count) 处黑板卡点待处理",
                    defaultExpanded: true,
                    tasks: blackboardNodes
                ))
            }
            if !issueTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-issues",
                    kind: .issues,
                    title: LunaMindmapBranchKind.issues.title,
                    subtitle: "\(issueTasks.count) 项待观察",
                    defaultExpanded: true,
                    tasks: issueTasks
                ))
            }
        } else if groupingMode == .byStatus {
            if !blockedTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-blocked",
                    kind: .blocked,
                    title: LunaMindmapBranchKind.blocked.title,
                    subtitle: "\(blockedTasks.count) 处需你处理",
                    defaultExpanded: true,
                    tasks: blockedTasks
                ))
            }
            if !inProgressTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-inProgress",
                    kind: .inProgress,
                    title: LunaMindmapBranchKind.inProgress.title,
                    subtitle: "\(inProgressTasks.count) 项推进中",
                    defaultExpanded: true,
                    tasks: inProgressTasks
                ))
            }
            if !blackboardNodes.isEmpty {
                let bbBlocked = blackboardNodes.filter { $0.status.isBlockedGroup }.count
                let bbSubtitle = bbBlocked > 0
                    ? "\(bbBlocked) 项卡住 · 共 \(blackboardNodes.count) 个协作项目"
                    : "\(blackboardNodes.count) 个协作项目黑板"
                branches.append(LunaMindmapBranch(
                    id: "branch-blackboards",
                    kind: .blackboard,
                    title: LunaMindmapBranchKind.blackboard.title,
                    subtitle: bbSubtitle,
                    defaultExpanded: true,
                    tasks: blackboardNodes
                ))
            }
            if !issueTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-issues",
                    kind: .issues,
                    title: LunaMindmapBranchKind.issues.title,
                    subtitle: "\(issueTasks.count) 项需观察",
                    defaultExpanded: true,
                    tasks: issueTasks
                ))
            }
            if !completedTasks.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-completed",
                    kind: .completed,
                    title: LunaMindmapBranchKind.completed.title,
                    subtitle: "点开看今日成果",
                    defaultExpanded: false,
                    tasks: completedTasks
                ))
            }
        } else {
            if !blackboardNodes.isEmpty {
                branches.append(LunaMindmapBranch(
                    id: "branch-blackboards",
                    kind: .blackboard,
                    title: LunaMindmapBranchKind.blackboard.title,
                    subtitle: "\(blackboardNodes.count) 个协作项目黑板",
                    defaultExpanded: true,
                    tasks: blackboardNodes
                ))
            }
            // 按项目/专员脉络分组
            let grouped = Dictionary(grouping: allTasks) { task -> String in
                if task.isMultiBotCollab {
                    return task.title
                }
                let trimmedBot = task.botName.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmedBot.isEmpty ? "日常任务" : "\(trimmedBot)负责"
            }
            let sortedKeys = grouped.keys.sorted { lhs, rhs in
                let lt = grouped[lhs] ?? []
                let rt = grouped[rhs] ?? []
                let lBlocked = lt.filter { $0.status.isBlockedGroup }.count
                let rBlocked = rt.filter { $0.status.isBlockedGroup }.count
                if lBlocked != rBlocked { return lBlocked > rBlocked }
                let lTime = lt.map(\.updatedAtMs).max() ?? 0
                let rTime = rt.map(\.updatedAtMs).max() ?? 0
                if lTime != rTime { return lTime > rTime }
                return lhs < rhs
            }
            for (idx, key) in sortedKeys.enumerated() {
                let tasks = grouped[key] ?? []
                let bCount = tasks.filter { $0.status.isBlockedGroup }.count
                let dCount = tasks.filter { $0.status == .done }.count
                let allDone = dCount == tasks.count && !tasks.isEmpty
                let sub: String = {
                    if bCount > 0 { return "\(bCount) 处卡住 · 共 \(tasks.count) 项" }
                    if allDone { return "全部完成（\(dCount) 项）" }
                    return "\(tasks.count) 项进展中"
                }()
                branches.append(LunaMindmapBranch(
                    id: "branch-proj-\(idx)",
                    kind: bCount > 0 ? .blocked : (allDone ? .completed : .project),
                    title: key,
                    subtitle: sub,
                    defaultExpanded: !allDone || bCount > 0,
                    tasks: tasks
                ))
            }
        }

        // 5. 生成根节点一句大白话总览
        let rootSummary: String = {
            if totalCount == 0 {
                return "暂时还没派任务"
            }
            var parts: [String] = ["共 \(totalCount) 件事"]
            if blockedCount > 0 {
                parts.append("\(blockedCount) 处需你处理")
            } else if inProgressCount > 0 {
                parts.append("\(inProgressCount) 项推进中")
            } else if completedCount > 0 {
                parts.append("全部顺利完成")
            }
            return parts.joined(separator: " · ")
        }()

        return LunaMindmapTree(
            requestedWindow: requestedWindow,
            effectiveWindow: effectiveWindow,
            didAutoFallbackWindow: didFallback,
            autoFallbackNotice: fallbackNotice,
            groupingMode: groupingMode,
            rootTitle: effectiveWindow.overviewPrefix,
            rootSummary: rootSummary,
            totalTaskCount: totalCount,
            blockedCount: blockedCount,
            inProgressCount: inProgressCount,
            issuesCount: issuesCount,
            completedCount: completedCount,
            branches: branches
        )
    }

    // MARK: - 横向 xyflow 思维导图载荷（左根 → 右分支 → 任务线 → 叶子卡点，支持折叠与悬停聚焦）

    public static func buildXYFlowPayload(
        tree: LunaMindmapTree,
        collapsedBranchIds: Set<String>,
        isDark: Bool,
        showMiniMap: Bool
    ) -> LunaMindmapGraphPayload {
        var nodes: [[String: Any]] = []
        var edges: [[String: Any]] = []

        let rootX: Double = 40
        let branchX: Double = 320
        let taskX: Double = 610
        let leafX: Double = 940

        let rootHeight: Double = 104
        let branchHeight: Double = 58
        let taskHeight: Double = 108
        let leafHeight: Double = 54

        let leafGapY: Double = 14
        let taskGapY: Double = 22
        let branchGapY: Double = 36

        // 预先计算每棵子树（任务 -> 叶子、分支 -> 任务）的高度，实现自底向上对称排版
        struct TaskLayout {
            let task: LunaMindmapTaskNode
            let showLeaves: Bool
            let height: Double
        }

        struct BranchLayout {
            let branch: LunaMindmapBranch
            let isExpanded: Bool
            let taskLayouts: [TaskLayout]
            let height: Double
        }

        var branchLayouts: [BranchLayout] = []
        for branch in tree.branches {
            let isExpanded = !collapsedBranchIds.contains(branch.id)
            if !isExpanded || branch.tasks.isEmpty {
                branchLayouts.append(BranchLayout(branch: branch, isExpanded: false, taskLayouts: [], height: branchHeight))
                continue
            }
            var tLayouts: [TaskLayout] = []
            for task in branch.tasks {
                // 多专员协作或卡点有子叶子时，在右侧展开叶子节点（最多展示 4 条防爆屏）
                let showLeaves = task.leaves.count >= 2
                let visibleLeavesCount = showLeaves ? min(task.leaves.count, 4) : 0
                let leavesTotalH = visibleLeavesCount > 0
                    ? Double(visibleLeavesCount) * leafHeight + Double(max(0, visibleLeavesCount - 1)) * leafGapY
                    : 0
                let h = max(taskHeight, leavesTotalH)
                tLayouts.append(TaskLayout(task: task, showLeaves: showLeaves, height: h))
            }
            let tasksTotalH = tLayouts.reduce(0.0) { $0 + $1.height } + Double(max(0, tLayouts.count - 1)) * taskGapY
            let bHeight = max(branchHeight, tasksTotalH)
            branchLayouts.append(BranchLayout(branch: branch, isExpanded: true, taskLayouts: tLayouts, height: bHeight))
        }

        let totalHeight = max(
            rootHeight,
            branchLayouts.reduce(0.0) { $0 + $1.height } + Double(max(0, branchLayouts.count - 1)) * branchGapY
        )

        // 1. 根节点（左侧居中）
        let rootId = "mm-root"
        let rootY = 40.0 + (totalHeight - rootHeight) / 2.0
        nodes.append([
            "id": rootId,
            "type": "mindmapRoot",
            "position": ["x": rootX, "y": rootY],
            "data": [
                "title": tree.rootTitle,
                "summary": tree.rootSummary,
                "totalCount": tree.totalTaskCount,
                "blockedCount": tree.blockedCount,
                "branchKey": "root"
            ]
        ])

        // 2. 分支节点 + 任务节点 + 叶子节点
        var cursorY: Double = 40.0
        for bl in branchLayouts {
            let branch = bl.branch
            let branchId = "mm-\(branch.id)"
            let branchY = cursorY + (bl.height - branchHeight) / 2.0
            let branchColor = branch.kind.toneHex

            nodes.append([
                "id": branchId,
                "type": "mindmapBranch",
                "position": ["x": branchX, "y": branchY],
                "data": [
                    "branchId": branch.id,
                    "branchKey": branch.id,
                    "kind": branch.kind.rawValue,
                    "title": branch.title,
                    "subtitle": branch.subtitle,
                    "count": branch.count,
                    "expanded": bl.isExpanded,
                    "toneHex": branchColor
                ]
            ])

            edges.append([
                "id": "e-\(rootId)-\(branchId)",
                "source": rootId,
                "target": branchId,
                "type": "default",
                "animated": branch.kind == .blocked || branch.kind == .inProgress,
                "data": ["branchKey": branch.id],
                "style": [
                    "stroke": branchColor,
                    "strokeWidth": branch.kind == .blocked ? 2.6 : 2.0
                ]
            ])

            if bl.isExpanded {
                var taskCursorY = cursorY
                for tl in bl.taskLayouts {
                    let task = tl.task
                    let taskNodeId = "mm-task-\(task.id)"
                    let taskY = taskCursorY + (tl.height - taskHeight) / 2.0

                    nodes.append([
                        "id": taskNodeId,
                        "type": "mindmapTask",
                        "position": ["x": taskX, "y": taskY],
                        "data": [
                            "itemId": task.itemId,
                            "groupId": task.groupId,
                            "threadId": task.threadId,
                            "botId": task.botId,
                            "branchKey": branch.id,
                            "title": task.title,
                            "botName": task.botName,
                            "botInitial": task.botInitial,
                            "avatarColor": task.avatarColorHex,
                            "status": task.status.rawValue,
                            "statusLabel": task.statusLabel,
                            "summary": task.plainSummary,
                            "durationText": task.durationText ?? "",
                            "actionLabel": task.actionLabel,
                            "artifactCount": task.artifactCount,
                            "hasBlackboard": task.hasBlackboard,
                            "blackboardTaskId": task.blackboardTaskId ?? "",
                            "blackboardDocCount": task.blackboardDocCount,
                            "blackboardSummary": task.blackboardSummary ?? "",
                            "specialistCount": task.specialistCount,
                            "isMultiBotCollab": task.isMultiBotCollab,
                            "accentHex": task.status.accentHex
                        ]
                    ])

                    edges.append([
                        "id": "e-\(branchId)-\(taskNodeId)",
                        "source": branchId,
                        "target": taskNodeId,
                        "type": "default",
                        "animated": task.status == .working || task.status.isBlockedGroup,
                        "data": ["branchKey": branch.id],
                        "style": [
                            "stroke": task.status.accentHex,
                            "strokeWidth": task.status.isBlockedGroup ? 2.2 : 1.6
                        ]
                    ])

                    if tl.showLeaves {
                        let visibleLeaves = Array(task.leaves.prefix(4))
                        let leavesTotalH = Double(visibleLeaves.count) * leafHeight + Double(max(0, visibleLeaves.count - 1)) * leafGapY
                        var leafCursorY = taskCursorY + max(0, (tl.height - leavesTotalH) / 2.0)

                        for leaf in visibleLeaves {
                            let leafNodeId = "mm-leaf-\(leaf.id)"
                            nodes.append([
                                "id": leafNodeId,
                                "type": "mindmapLeaf",
                                "position": ["x": leafX, "y": leafCursorY],
                                "data": [
                                    "itemId": leaf.itemId,
                                    "groupId": leaf.groupId,
                                    "branchKey": branch.id,
                                    "botName": leaf.botName,
                                    "botInitial": leaf.botInitial,
                                    "avatarColor": leaf.avatarColorHex,
                                    "text": leaf.text,
                                    "status": leaf.status.rawValue,
                                    "durationText": leaf.durationText ?? "",
                                    "accentHex": leaf.status.accentHex
                                ]
                            ])

                            edges.append([
                                "id": "e-\(taskNodeId)-\(leafNodeId)",
                                "source": taskNodeId,
                                "target": leafNodeId,
                                "type": "default",
                                "animated": leaf.status == .working || leaf.status.isBlockedGroup,
                                "data": ["branchKey": branch.id],
                                "style": [
                                    "stroke": isDark ? "#52525B" : "#C7C7CC",
                                    "strokeWidth": 1.3
                                ]
                            ])

                            leafCursorY += leafHeight + leafGapY
                        }
                    }

                    taskCursorY += tl.height + taskGapY
                }
            }

            cursorY += bl.height + branchGapY
        }

        let payload: [String: Any] = [
            "nodes": nodes,
            "edges": edges,
            "theme": isDark ? "dark" : "light",
            "showMiniMap": showMiniMap,
            "mode": "mindmap"
        ]

        return LunaMindmapGraphPayload(
            payload: payload,
            nodeCount: nodes.count,
            edgeCount: edges.count
        )
    }

    // MARK: - 内部辅助方法

    private static func resolveEffectiveWindow(
        requested: LunaMindmapTimeWindow,
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        now: Date,
        calendar: Calendar
    ) -> (LunaMindmapTimeWindow, Bool, String?) {
        func hasAny(in window: LunaMindmapTimeWindow) -> Bool {
            let cutoff = window.cutoffMs(from: now, calendar: calendar)
            if boardItems.contains(where: { $0.updatedAtMs >= cutoff || $0.needsAttention || $0.isWorking || $0.column == .inReview }) {
                return true
            }
            if collabGroups.contains(where: { $0.updatedAtMs >= cutoff || $0.attentionCount > 0 || $0.interruptedCount > 0 || $0.workingCount > 0 }) {
                return true
            }
            return false
        }

        if hasAny(in: requested) {
            return (requested, false, nil)
        }
        if requested == .today {
            if hasAny(in: .last3Days) {
                return (.last3Days, true, "今天暂无任务，已自动展示近 3 天进展")
            }
            if hasAny(in: .thisWeek) {
                return (.thisWeek, true, "近 3 天暂无任务，已自动展示本周进展")
            }
        }
        return (requested, false, nil)
    }

    private static func sortPriority(for status: LunaMindmapNodeStatus) -> Int {
        switch status {
        case .interrupted: return 0
        case .decision: return 1
        case .working: return 2
        case .todo: return 3
        case .issue: return 4
        case .done: return 5
        }
    }

    private static func buildTaskNode(
        from group: LunaBoardCollabGroup,
        context: LunaTaskNetworkCollabContext,
        now: Date
    ) -> LunaMindmapTaskNode {
        // 挑出最需要老板关注的代表成员
        let leadMember = group.members.sorted { a, b in
            let sa = sortPriority(for: classifyNodeStatus(item: a.item, isInterrupted: a.isInterrupted, isStalled: a.isStalled, silentMinutes: a.silentMinutes, interruptionReason: a.interruptionReason))
            let sb = sortPriority(for: classifyNodeStatus(item: b.item, isInterrupted: b.isInterrupted, isStalled: b.isStalled, silentMinutes: b.silentMinutes, interruptionReason: b.interruptionReason))
            if sa != sb { return sa < sb }
            return a.item.updatedAtMs > b.item.updatedAtMs
        }.first

        let leadItem = leadMember?.item
        let overallStatus: LunaMindmapNodeStatus = {
            if group.interruptedCount > 0 { return .interrupted }
            if group.attentionCount > 0 { return .decision }
            if group.workingCount > 0 { return .working }
            if group.stalledCount > 0 { return .issue }
            if let lm = leadMember {
                return classifyNodeStatus(
                    item: lm.item,
                    isInterrupted: lm.isInterrupted,
                    isStalled: lm.isStalled,
                    silentMinutes: lm.silentMinutes,
                    interruptionReason: lm.interruptionReason
                )
            }
            return group.completedCount == group.totalCount && group.totalCount > 0 ? .done : .todo
        }()

        let rawReason: String = {
            if let blocker = context.blockerReason?.trimmingCharacters(in: .whitespacesAndNewlines), !blocker.isEmpty {
                return blocker
            }
            if let reason = leadMember?.interruptionReason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                return reason
            }
            if let bbSummary = context.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !bbSummary.isEmpty {
                return bbSummary
            }
            if let sub = leadItem?.subtitle.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
                return sub
            }
            return group.summaryLine
        }()

        let fallbackSummary: String = {
            switch overallStatus {
            case .decision: return "等你确认下一步方案"
            case .interrupted: return "任务意外暂停，点此一键续跑"
            case .working: return "\(group.distinctSpecialistCount) 位专员正在协作推进"
            case .issue: return "长时间无更新，建议查看"
            case .todo: return "已排入队列等待启动"
            case .done: return "已完成 \(group.completedCount)/\(group.totalCount) 项任务"
            }
        }()

        let plainSummary = sanitizePlainLanguage(rawReason, fallback: fallbackSummary)

        let durationText: String? = {
            guard overallStatus.isBlockedGroup || overallStatus == .issue else { return nil }
            let silentMin = leadMember?.silentMinutes ?? 0
            let prefix = overallStatus == .decision ? "已等" : (overallStatus == .interrupted ? "已卡" : "已静默")
            return formatDurationText(silentMinutes: silentMin, updatedAtMs: leadItem?.updatedAtMs ?? group.updatedAtMs, now: now, prefix: prefix)
        }()

        let leaves: [LunaMindmapLeafNode] = group.members.map { member in
            let st = classifyNodeStatus(
                item: member.item,
                isInterrupted: member.isInterrupted,
                isStalled: member.isStalled,
                silentMinutes: member.silentMinutes,
                interruptionReason: member.interruptionReason
            )
            let rawLeaf = (member.interruptionReason?.isEmpty == false ? member.interruptionReason! : member.item.subtitle)
            let leafText = sanitizePlainLanguage(rawLeaf, fallback: st.label, maxLength: 24)
            let leafDur = (st.isBlockedGroup || st == .issue)
                ? formatDurationText(silentMinutes: member.silentMinutes, updatedAtMs: member.item.updatedAtMs, now: now, prefix: st == .decision ? "已等" : "已卡")
                : nil
            return LunaMindmapLeafNode(
                id: "leaf-\(member.item.id)",
                itemId: member.item.id,
                groupId: group.id,
                botName: member.botName,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: member.botName),
                avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: member.botName),
                text: "\(member.botName)：\(leafText)",
                status: st,
                durationText: leafDur,
                isInterrupted: member.isInterrupted
            )
        }

        let blackboardSummary: String? = {
            guard context.hasBlackboard else { return nil }
            let candidate = (context.blockerReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? context.blockerReason!
                : (context.summaryText ?? "")
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return sanitizePlainLanguage(trimmed, fallback: fallbackSummary, maxLength: 64)
        }()

        let blackboardMembers: [LunaMindmapBlackboardMember] = {
            if !context.members.isEmpty {
                return context.members.enumerated().map { idx, m in
                    let name = (m.shortName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? m.shortName! : (m.botName ?? "专员"))
                    let stateRaw = (m.state ?? "").lowercased()
                    let mappedStatus: LunaMindmapNodeStatus = {
                        if m.isInterrupted == true || stateRaw == "interrupted" { return .interrupted }
                        if m.hasPendingAction == true || stateRaw == "blocked" { return .decision }
                        if stateRaw == "working" { return .working }
                        if stateRaw == "done" { return .done }
                        return .todo
                    }()
                    let label = (m.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? sanitizePlainLanguage(m.statusLabel!, fallback: mappedStatus.label, maxLength: 10)
                        : mappedStatus.label
                    let rawAct = (m.interruptionReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? m.interruptionReason!
                        : (m.activitySummary ?? m.taskTitle ?? "")
                    let cleanAct = sanitizePlainLanguage(rawAct, fallback: label, maxLength: 42)
                    return LunaMindmapBlackboardMember(
                        id: m.threadId ?? m.botId ?? "bb-m-\(idx)-\(name)",
                        botName: name,
                        botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: name),
                        status: mappedStatus,
                        statusLabel: label,
                        summary: cleanAct,
                        isOrchestrator: m.isOrchestrator == true
                    )
                }
            }
            return leaves.map { leaf in
                LunaMindmapBlackboardMember(
                    id: leaf.id,
                    botName: leaf.botName,
                    botInitial: leaf.botInitial,
                    status: leaf.status,
                    statusLabel: leaf.status.label,
                    summary: leaf.text,
                    isOrchestrator: false
                )
            }
        }()

        let leadBotName = leadMember?.botName ?? "协同助手"
        return LunaMindmapTaskNode(
            id: "grp-\(group.id)",
            itemId: leadItem?.id ?? "",
            groupId: group.id,
            threadId: leadItem?.threadId ?? "",
            botId: leadItem?.bot?.id ?? "",
            title: sanitizePlainLanguage(group.title, fallback: "协同任务", maxLength: 32),
            botName: leadBotName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: leadBotName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: leadBotName),
            status: overallStatus,
            statusLabel: overallStatus.label,
            plainSummary: plainSummary,
            durationText: durationText,
            actionLabel: overallStatus.actionLabel,
            artifactCount: context.artifacts.count,
            hasBlackboard: context.hasBlackboard,
            blackboardTaskId: nil,
            blackboardDocCount: context.artifacts.count,
            blackboardSummary: blackboardSummary,
            blackboardMembers: blackboardMembers,
            isMultiBotCollab: group.isMultiBotCollab,
            specialistCount: group.distinctSpecialistCount,
            isInterrupted: group.interruptedCount > 0,
            updatedAtMs: group.updatedAtMs,
            leaves: leaves
        )
    }

    private static func buildTaskNode(
        from item: LunaMausUnifiedBoardItem,
        now: Date
    ) -> LunaMindmapTaskNode {
        let elapsedMin = item.updatedAtMs > 0
            ? max(0, Int((now.timeIntervalSince1970 - item.updatedAtMs / 1000.0) / 60.0))
            : 0
        // 单人任务仅在「进行中但非活跃工作」且超过阈值时判为静默超时
        let effectiveSilent = (item.column == .inProgress && !item.isWorking && !item.needsAttention) ? elapsedMin : 0
        let status = classifyNodeStatus(
            item: item,
            isInterrupted: false,
            isStalled: false,
            silentMinutes: effectiveSilent,
            interruptionReason: nil
        )

        let fallbackSummary: String = {
            switch status {
            case .decision: return "等你确认后继续"
            case .interrupted: return "任务暂停，点击查看处理"
            case .working: return "正在后台稳步推进"
            case .issue: return "较长时间未更新，建议看一眼"
            case .todo: return "已排入待办队列"
            case .done: return "已完成并交付"
            }
        }()

        let plainSummary = sanitizePlainLanguage(item.subtitle, fallback: fallbackSummary)
        let durationText: String? = {
            guard status.isBlockedGroup || status == .issue else { return nil }
            let prefix = status == .decision ? "已等" : (status == .interrupted ? "已卡" : "已静默")
            return formatDurationText(silentMinutes: effectiveSilent, updatedAtMs: item.updatedAtMs, now: now, prefix: prefix)
        }()

        let botName = item.bot?.name ?? "助手"
        let singleLeaf = LunaMindmapLeafNode(
            id: "leaf-\(item.id)",
            itemId: item.id,
            groupId: "",
            botName: botName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: botName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: botName),
            text: plainSummary,
            status: status,
            durationText: durationText,
            isInterrupted: false
        )

        return LunaMindmapTaskNode(
            id: "item-\(item.id)",
            itemId: item.id,
            groupId: "",
            threadId: item.threadId ?? "",
            botId: item.bot?.id ?? "",
            title: sanitizePlainLanguage(item.title, fallback: "未命名任务", maxLength: 32),
            botName: botName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: botName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: botName),
            status: status,
            statusLabel: status.label,
            plainSummary: plainSummary,
            durationText: durationText,
            actionLabel: status.actionLabel,
            artifactCount: 0,
            hasBlackboard: false,
            blackboardTaskId: nil,
            blackboardDocCount: 0,
            blackboardSummary: nil,
            blackboardMembers: [],
            isMultiBotCollab: false,
            specialistCount: 1,
            isInterrupted: false,
            updatedAtMs: item.updatedAtMs,
            leaves: [singleLeaf]
        )
    }

    private static func buildBlackboardTaskNodes(
        from blackboards: [LunaCollabBlackboardDTO],
        cutoffMs: Double,
        onlyBlocked: Bool,
        now: Date
    ) -> [LunaMindmapTaskNode] {
        guard !blackboards.isEmpty else { return [] }

        func mapStatus(_ raw: String?) -> LunaMindmapNodeStatus {
            switch (raw ?? "").lowercased() {
            case "waiting_decision", "needs_decision", "pending_approval":
                return .decision
            case "blocked", "interrupted":
                return .interrupted
            case "running", "in_progress", "working":
                return .working
            case "done", "completed":
                return .done
            default:
                return .todo
            }
        }

        var nodes: [LunaMindmapTaskNode] = []
        for bb in blackboards {
            let tid = bb.resolvedTaskId
            guard !tid.isEmpty else { continue }
            let st = mapStatus(bb.status)
            let isUrgent = st.isBlockedGroup || st == .working
            if onlyBlocked && !st.isBlockedGroup { continue }
            // 结构化黑板或活跃黑板优先展示；历史非结构化黑板按时间窗收敛
            let updatedMs = bb.updatedAtMs
            if !isUrgent && bb.hasStateJson != true && updatedMs > 0 && updatedMs < cutoffMs {
                continue
            }

            let steps = bb.steps ?? []
            let totalSteps = bb.resolvedTotalSteps
            let doneSteps = bb.resolvedDoneSteps
            let firstBlocker = bb.activeBlockers?.first
            let rawSummary: String = {
                if let b = firstBlocker?.blocker?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty {
                    let who = firstBlocker?.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return who.isEmpty ? b : "\(who)：\(b)"
                }
                if totalSteps > 0 {
                    return "已完成 \(doneSteps)/\(totalSteps) 步"
                }
                if bb.resolvedFileCount > 0 {
                    return "已沉淀 \(bb.resolvedFileCount) 份协作报告"
                }
                return bb.statusLabel ?? st.label
            }()

            let plainSummary = sanitizePlainLanguage(rawSummary, fallback: st.label, maxLength: 36)
            let bbSummary = sanitizePlainLanguage(rawSummary, fallback: st.label, maxLength: 72)

            let members: [LunaMindmapBlackboardMember] = steps.enumerated().map { idx, step in
                let ownerName = (step.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? step.owner!
                    : "专员"
                let stepStatus = mapStatus(step.status)
                let label = (step.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? sanitizePlainLanguage(step.statusLabel!, fallback: stepStatus.label, maxLength: 10)
                    : stepStatus.label
                let detailRaw = (step.blocker?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? step.blocker!
                    : ((step.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? step.summary!
                        : (step.title ?? label))
                return LunaMindmapBlackboardMember(
                    id: "bb-\(tid)-step-\(idx)-\(step.resolvedId)",
                    botName: ownerName,
                    botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
                    status: stepStatus,
                    statusLabel: label,
                    summary: sanitizePlainLanguage(detailRaw, fallback: label, maxLength: 42),
                    isOrchestrator: false
                )
            }

            let leaves: [LunaMindmapLeafNode] = members.map { m in
                LunaMindmapLeafNode(
                    id: "leaf-\(m.id)",
                    itemId: "bb:\(tid)",
                    groupId: "",
                    botName: m.botName,
                    botInitial: m.botInitial,
                    avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: m.botName),
                    text: "\(m.botName)：\(m.summary)",
                    status: m.status,
                    durationText: nil,
                    isInterrupted: m.status == .interrupted
                )
            }

            let ownerName = (bb.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? bb.owner! : "总控"
            let distinctSpecialists = max(1, Set(members.map(\.botName)).count)
            let durationText: String? = {
                guard st.isBlockedGroup, updatedMs > 0 else { return nil }
                return formatDurationText(silentMinutes: 0, updatedAtMs: updatedMs, now: now, prefix: st == .decision ? "已等" : "已卡")
            }()

            nodes.append(LunaMindmapTaskNode(
                id: "bb-\(tid)",
                itemId: "bb:\(tid)",
                groupId: "",
                threadId: "",
                botId: "",
                title: sanitizePlainLanguage(bb.resolvedTitle, fallback: "协同黑板", maxLength: 32),
                botName: ownerName,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
                avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: ownerName),
                status: st,
                statusLabel: (bb.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? sanitizePlainLanguage(bb.statusLabel!, fallback: st.label, maxLength: 10)
                    : st.label,
                plainSummary: plainSummary,
                durationText: durationText,
                actionLabel: "看黑板",
                artifactCount: bb.resolvedFileCount,
                hasBlackboard: true,
                blackboardTaskId: tid,
                blackboardDocCount: bb.resolvedFileCount,
                blackboardSummary: bbSummary,
                blackboardMembers: members,
                isMultiBotCollab: distinctSpecialists >= 2,
                specialistCount: distinctSpecialists,
                isInterrupted: st == .interrupted,
                updatedAtMs: updatedMs,
                leaves: leaves
            ))
        }

        nodes.sort { a, b in
            let pa = sortPriority(for: a.status)
            let pb = sortPriority(for: b.status)
            if pa != pb { return pa < pb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }
        return Array(nodes.prefix(8))
    }
}
