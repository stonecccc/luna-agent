import Foundation

// MARK: - 老板视角思维导图任务白板 · 数据模型与纯 Swift 构建器（按项目 / 按时间 + 只看等我拍板，零隐私，可单测）

public enum LunaMindmapGroupingMode: String, CaseIterable, Identifiable, Sendable {
    case byProject
    case byTime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .byProject: "按项目"
        case .byTime: "按时间"
        }
    }

    public var shortToggleTitle: String { title }

    public var overviewTitle: String {
        switch self {
        case .byProject: "项目总览"
        case .byTime: "时间总览"
        }
    }

    public var toggled: LunaMindmapGroupingMode {
        self == .byProject ? .byTime : .byProject
    }
}

public enum LunaMindmapTimeBucket: String, CaseIterable, Identifiable, Sendable {
    case today
    case yesterday
    case thisWeek
    case earlier

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: "今天"
        case .yesterday: "昨天"
        case .thisWeek: "本周"
        case .earlier: "更早"
        }
    }
}

public enum LunaMindmapBranchKind: String, CaseIterable, Identifiable, Sendable {
    case blocked
    case project
    case timeBucket
    case completed

    public var id: String { rawValue }

    public var defaultExpanded: Bool {
        switch self {
        case .blocked, .project, .timeBucket:
            true
        case .completed:
            false
        }
    }

    public var toneHex: String {
        switch self {
        case .blocked: "#FF9500"
        case .project: "#007AFF"
        case .timeBucket: "#5856D6"
        case .completed: "#34C759"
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
        case .decision: "等你拍板"
        case .interrupted: "受阻"
        case .working: "进行中"
        case .issue: "有风险"
        case .todo: "待开始"
        case .done: "已完成"
        }
    }

    public var actionLabel: String {
        switch self {
        case .decision: "去拍板"
        case .interrupted: "一键续跑"
        case .working: "看进展"
        case .issue: "查看详情"
        case .todo: "去推进"
        case .done: "看成果"
        }
    }

    /// 需要用户拍板或受阻卡住的节点（「只看等我拍板」开关筛选依据）
    public var isBlockedGroup: Bool {
        self == .decision || self == .interrupted
    }

    /// 语义色点/徽章颜色：橙点=等你拍板、蓝点=进行中、绿勾=已完成、红点=受阻
    public var accentHex: String {
        switch self {
        case .decision: "#FF9500"
        case .interrupted: "#FF3B30"
        case .working: "#007AFF"
        case .issue: "#D97706"
        case .todo: "#8E8E93"
        case .done: "#34C759"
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
    public let projectName: String
    public let timeBucket: LunaMindmapTimeBucket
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
    // 三级研发白板扩展字段（默认空值，100% 兼容原有任务节点）
    public let gitStatusLabel: String?
    public let gitStatusToneHex: String?
    public let gitReleaseBuild: String?
    public let gitBranches: [LunaGitBranchStatus]
    public let isProjectFeatureNode: Bool
    public let featureDefaultCollapsed: Bool
    public let missingDescription: Bool

    public init(
        id: String,
        itemId: String,
        groupId: String,
        threadId: String,
        botId: String,
        title: String,
        projectName: String,
        timeBucket: LunaMindmapTimeBucket,
        botName: String,
        botInitial: String,
        avatarColorHex: String,
        status: LunaMindmapNodeStatus,
        statusLabel: String,
        plainSummary: String,
        durationText: String?,
        actionLabel: String,
        artifactCount: Int,
        hasBlackboard: Bool,
        blackboardTaskId: String?,
        blackboardDocCount: Int,
        blackboardSummary: String?,
        blackboardMembers: [LunaMindmapBlackboardMember],
        isMultiBotCollab: Bool,
        specialistCount: Int,
        isInterrupted: Bool,
        updatedAtMs: Double,
        leaves: [LunaMindmapLeafNode],
        gitStatusLabel: String? = nil,
        gitStatusToneHex: String? = nil,
        gitReleaseBuild: String? = nil,
        gitBranches: [LunaGitBranchStatus] = [],
        isProjectFeatureNode: Bool = false,
        featureDefaultCollapsed: Bool = false,
        missingDescription: Bool = false
    ) {
        self.id = id
        self.itemId = itemId
        self.groupId = groupId
        self.threadId = threadId
        self.botId = botId
        self.title = title
        self.projectName = projectName
        self.timeBucket = timeBucket
        self.botName = botName
        self.botInitial = botInitial
        self.avatarColorHex = avatarColorHex
        self.status = status
        self.statusLabel = statusLabel
        self.plainSummary = plainSummary
        self.durationText = durationText
        self.actionLabel = actionLabel
        self.artifactCount = artifactCount
        self.hasBlackboard = hasBlackboard
        self.blackboardTaskId = blackboardTaskId
        self.blackboardDocCount = blackboardDocCount
        self.blackboardSummary = blackboardSummary
        self.blackboardMembers = blackboardMembers
        self.isMultiBotCollab = isMultiBotCollab
        self.specialistCount = specialistCount
        self.isInterrupted = isInterrupted
        self.updatedAtMs = updatedAtMs
        self.leaves = leaves
        self.gitStatusLabel = gitStatusLabel
        self.gitStatusToneHex = gitStatusToneHex
        self.gitReleaseBuild = gitReleaseBuild
        self.gitBranches = gitBranches
        self.isProjectFeatureNode = isProjectFeatureNode
        self.featureDefaultCollapsed = featureDefaultCollapsed
        self.missingDescription = missingDescription
    }
}

public struct LunaMindmapBranch: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: LunaMindmapBranchKind
    public let title: String
    public let subtitle: String
    public let completedCount: Int
    public let pendingDecisionCount: Int
    public let activeCount: Int
    public let defaultExpanded: Bool
    public let tasks: [LunaMindmapTaskNode]
    // Level 1 App 项目元数据（纯 OpenMausBot 降级时为空）
    public let projectIcon: String?
    public let latestReleaseBuild: String?
    public let projectStatusLabel: String?
    public let activeWorktreeCount: Int
    public let unmergedBranchCount: Int
    public let repoCount: Int
    public let isProjectOverviewBranch: Bool
    public let mainline: LunaProjectMainline?
    public let repos: [LunaProjectRepoSummary]
    public let projectNote: String?

    public init(
        id: String,
        kind: LunaMindmapBranchKind,
        title: String,
        subtitle: String,
        completedCount: Int,
        pendingDecisionCount: Int,
        activeCount: Int,
        defaultExpanded: Bool,
        tasks: [LunaMindmapTaskNode],
        projectIcon: String? = nil,
        latestReleaseBuild: String? = nil,
        projectStatusLabel: String? = nil,
        activeWorktreeCount: Int = 0,
        unmergedBranchCount: Int = 0,
        repoCount: Int = 0,
        isProjectOverviewBranch: Bool = false,
        mainline: LunaProjectMainline? = nil,
        repos: [LunaProjectRepoSummary] = [],
        projectNote: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.completedCount = completedCount
        self.pendingDecisionCount = pendingDecisionCount
        self.activeCount = activeCount
        self.defaultExpanded = defaultExpanded
        self.tasks = tasks
        self.projectIcon = projectIcon
        self.latestReleaseBuild = latestReleaseBuild
        self.projectStatusLabel = projectStatusLabel
        self.activeWorktreeCount = activeWorktreeCount
        self.unmergedBranchCount = unmergedBranchCount
        self.repoCount = repoCount
        self.isProjectOverviewBranch = isProjectOverviewBranch
        self.mainline = mainline
        self.repos = repos
        self.projectNote = projectNote
    }

    public var count: Int { tasks.count }
    public var isAllCompleted: Bool { !tasks.isEmpty && completedCount == tasks.count }
    public var mainlineNodeId: String { "mainline-\(id)" }
    public var mainlineRepos: [LunaProjectRepoSummary] {
        let availableWithMainline = repos.filter { $0.available && $0.mainline != nil }
        if !availableWithMainline.isEmpty {
            return availableWithMainline
        }
        if let mainline {
            return [
                LunaProjectRepoSummary(
                    repoId: mainline.repoId ?? id,
                    label: mainline.repoLabel ?? title,
                    defaultBranch: mainline.branchName,
                    available: true,
                    latestReleaseBuild: mainline.latestReleaseBuild,
                    latestReleaseAtMs: mainline.latestReleaseAtMs,
                    activeWorktreeCount: activeWorktreeCount,
                    branchCount: tasks.count,
                    mainline: mainline
                ),
            ]
        }
        return []
    }

    public var hasMainlineTreeNode: Bool {
        mainline != nil || !mainlineRepos.isEmpty
    }

    public var progressText: String {
        if isProjectOverviewBranch {
            if activeCount > 0 {
                return "\(activeCount) 活跃"
            }
            return "\(completedCount)/\(tasks.count)"
        }
        return "\(completedCount)/\(tasks.count)"
    }
}

public struct LunaMindmapTree: Sendable {
    public let groupingMode: LunaMindmapGroupingMode
    public let onlyBlocked: Bool
    public let rootTitle: String
    public let rootSummary: String
    public let totalTaskCount: Int
    public let visibleTaskCount: Int
    public let blockedCount: Int
    public let inProgressCount: Int
    public let issuesCount: Int
    public let completedCount: Int
    public let branches: [LunaMindmapBranch]
    public let isProjectOverviewActive: Bool
    public let unmergedBranchCount: Int
    public let activeWorktreeCount: Int

    public init(
        groupingMode: LunaMindmapGroupingMode,
        onlyBlocked: Bool,
        rootTitle: String,
        rootSummary: String,
        totalTaskCount: Int,
        visibleTaskCount: Int,
        blockedCount: Int,
        inProgressCount: Int,
        issuesCount: Int,
        completedCount: Int,
        branches: [LunaMindmapBranch],
        isProjectOverviewActive: Bool = false,
        unmergedBranchCount: Int = 0,
        activeWorktreeCount: Int = 0
    ) {
        self.groupingMode = groupingMode
        self.onlyBlocked = onlyBlocked
        self.rootTitle = rootTitle
        self.rootSummary = rootSummary
        self.totalTaskCount = totalTaskCount
        self.visibleTaskCount = visibleTaskCount
        self.blockedCount = blockedCount
        self.inProgressCount = inProgressCount
        self.issuesCount = issuesCount
        self.completedCount = completedCount
        self.branches = branches
        self.isProjectOverviewActive = isProjectOverviewActive
        self.unmergedBranchCount = unmergedBranchCount
        self.activeWorktreeCount = activeWorktreeCount
    }

    public var isEmpty: Bool { totalTaskCount == 0 && branches.isEmpty }
}

public struct LunaMindmapGraphPayload {
    public let payload: [String: Any]
    public let nodeCount: Int
    public let edgeCount: Int
}
