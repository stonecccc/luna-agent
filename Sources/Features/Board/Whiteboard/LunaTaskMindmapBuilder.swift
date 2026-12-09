import Foundation

// MARK: - 老板视角思维导图任务白板 · 数据模型与纯 Swift 构建器（按项目 / 按时间 + 只看等我拍板，零隐私，可单测）

public enum LunaMindmapGroupingMode: String, CaseIterable, Identifiable, Sendable {
    case byProject
    case byTime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .byProject: return "按项目"
        case .byTime: return "按时间"
        }
    }

    public var shortToggleTitle: String { title }

    public var overviewTitle: String {
        switch self {
        case .byProject: return "项目总览"
        case .byTime: return "时间总览"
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
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .thisWeek: return "本周"
        case .earlier: return "更早"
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
            return true
        case .completed:
            return false
        }
    }

    public var toneHex: String {
        switch self {
        case .blocked: return "#FF9500"
        case .project: return "#007AFF"
        case .timeBucket: return "#5856D6"
        case .completed: return "#34C759"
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
        case .interrupted: return "受阻"
        case .working: return "进行中"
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

    /// 需要用户拍板或受阻卡住的节点（「只看等我拍板」开关筛选依据）
    public var isBlockedGroup: Bool {
        self == .decision || self == .interrupted
    }

    /// 语义色点/徽章颜色：橙点=等你拍板、蓝点=进行中、绿勾=已完成、红点=受阻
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
        self.projectNote = projectNote
    }

    public var count: Int { tasks.count }
    public var isAllCompleted: Bool { !tasks.isEmpty && completedCount == tasks.count }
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

// MARK: - 构建器核心实现

public enum LunaTaskMindmapBuilder {
    /// 未标明项目来源的默认归类枝干（零硬编码个人项目名）
    public static let defaultProjectBucketTitle: String = "日常与零散"

    /// 静默超时判定阈值（分钟）：非已完成任务超过 30 分钟无推进判为有风险
    public static let silentTimeoutThresholdMinutes: Int = 30

    private static let issueKeywords: [String] = [
        "风险", "未验证", "超时", "延期", "失败", "警告", "异常", "重试", "需观察", "部分完成", "待排查", "未通过"
    ]

    private static let genericWorkspaceDirNames: Set<String> = [
        "", "/", "~", ".", "..",
        "tmp", "var", "etc", "usr", "opt", "home", "users", "root",
        "desktop", "documents", "downloads", "workspace", "workspaces",
        "default", "shared", "dev", "projects", "repos", "code"
    ]

    private static let technicalTagPrefixes: [String] = [
        "thread:", "tool:", "id:", "err:", "code:", "api:", "bot:", "step ", "step:", "http"
    ]

    // MARK: - 通用项目归类规则（零硬编码个人项目名）

    /// 优先级：1) 标题 `[项目短名]` / `【项目短名】` 前缀 → 2) 协同黑板 `project` 字段 → 3) 关联工作区目录名 → 4) 「日常与零散」
    public static func extractProjectName(
        title: String,
        blackboardProject: String? = nil,
        workspacePath: String? = nil
    ) -> String {
        // 1. 读取标题前缀 [项目短名] 或 【项目短名】
        if let bracketName = extractBracketPrefix(from: title) {
            return bracketName
        }

        // 2. 读取协同黑板 project 字段
        if let bbProj = normalizeProjectCandidate(blackboardProject) {
            return bbProj
        }

        // 3. 读取关联工作区目录名（排除系统通用目录名与 UUID 哈希目录）
        if let wsName = extractWorkspaceName(from: workspacePath) {
            return wsName
        }

        // 4. 兜底归入「日常与零散」
        return defaultProjectBucketTitle
    }

    private static func extractBracketPrefix(from rawTitle: String) -> String? {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pairs: [(Character, Character)] = [("[", "]"), ("【", "】")]
        for (open, close) in pairs {
            guard trimmed.first == open else { continue }
            let afterOpen = trimmed.index(after: trimmed.startIndex)
            guard let closeIdx = trimmed[afterOpen...].firstIndex(of: close) else { continue }
            let inner = String(trimmed[afterOpen..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let valid = normalizeProjectCandidate(inner) {
                return valid
            }
        }
        return nil
    }

    private static func extractWorkspaceName(from rawPath: String?) -> String? {
        guard let raw = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        guard !cleaned.isEmpty else { return nil }
        let lastComponent = (cleaned as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lastComponent.isEmpty else { return nil }
        if genericWorkspaceDirNames.contains(lastComponent.lowercased()) {
            return nil
        }
        if isUUIDOrHashLike(lastComponent) {
            return nil
        }
        return normalizeProjectCandidate(lastComponent)
    }

    private static func normalizeProjectCandidate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let lower = cleaned.lowercased()
        if technicalTagPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return nil
        }
        if isUUIDOrHashLike(cleaned) {
            return nil
        }
        // 排除纯数字或纯符号
        let meaningful = cleaned.unicodeScalars.contains { CharacterSet.letters.contains($0) || (0x4E00...0x9FFF).contains($0.value) }
        guard meaningful else { return nil }
        if cleaned.count > 18 {
            return String(cleaned.prefix(18))
        }
        return cleaned
    }

    private static func isUUIDOrHashLike(_ value: String) -> Bool {
        let lower = value.lowercased()
        let hexAndDash = CharacterSet(charactersIn: "0123456789abcdef-")
        if lower.count >= 16, lower.unicodeScalars.allSatisfy({ hexAndDash.contains($0) }) {
            return true
        }
        return false
    }

    // MARK: - 按时间分组规则（今天 / 昨天 / 本周 / 更早）

    public static func classifyTimeBucket(
        updatedAtMs: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LunaMindmapTimeBucket {
        guard updatedAtMs > 0 else { return .earlier }
        let date = Date(timeIntervalSince1970: updatedAtMs / 1000.0)
        let startOfToday = calendar.startOfDay(for: now)
        if date >= startOfToday {
            return .today
        }
        if let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday),
           date >= startOfYesterday {
            return .yesterday
        }
        if let startOfWeekWindow = calendar.date(byAdding: .day, value: -6, to: startOfToday),
           date >= startOfWeekWindow {
            return .thisWeek
        }
        return .earlier
    }

    // MARK: - 去技术黑话大白话清洗器

    public static func sanitizePlainLanguage(_ raw: String, fallback: String, maxLength: Int = 28) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }

        text = text.replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "\r", with: " ")

        let replacements: [(String, String)] = [
            ("pending_approval", "等你拍板"),
            ("awaiting_confirmation", "等你确认"),
            ("interrupted", "任务受阻待续"),
            ("blocked", "已受阻"),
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

        if let regex = try? NSRegularExpression(pattern: "\\[(?:thread|tool|id|err|code|api)[^\\]]*\\]", options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }

        if let pathRegex = try? NSRegularExpression(pattern: "(?:/[A-Za-z0-9._-]+){2,}", options: []) {
            let range = NSRange(text.startIndex..., in: text)
            text = pathRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "相关文件")
        }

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

    // MARK: - 节点语义状态判定（状态落在节点色点/徽章，不再当一级主干）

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

    // MARK: - 构建老板视角业务维导图树（默认按项目，一键切按时间 + 只看等我拍板）

    public static func buildTree(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        collabContexts: [String: LunaTaskNetworkCollabContext] = [:],
        blackboards: [LunaCollabBlackboardDTO] = [],
        projectsOverview: LunaProjectsOverviewResponse? = nil,
        groupingMode: LunaMindmapGroupingMode = .byProject,
        onlyBlocked: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LunaMindmapTree {
        // 0. 当后端已配置三级项目总览且处于「按项目」视角时，构建「App 项目 → 功能 → 多 Git 分支」三级树
        if groupingMode == .byProject,
           let overview = projectsOverview,
           overview.hasConfiguredProjects {
            return buildProjectOverviewTree(
                overview: overview,
                blackboards: blackboards,
                onlyBlocked: onlyBlocked,
                now: now,
                calendar: calendar
            )
        }

        // 1. 归一化协同任务组、独立任务与独立协同黑板为统一任务节点列表
        var groupedItemIds = Set<String>()
        var allTasks: [LunaMindmapTaskNode] = []
        var representedCollabDirs = Set<String>()

        for group in collabGroups {
            for m in group.members {
                groupedItemIds.insert(m.item.id)
            }
            let context = collabContexts[group.id] ?? LunaTaskNetworkCollabContext()
            if let dir = context.collabDir?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
                representedCollabDirs.insert(dir.lowercased())
            }
            let taskNode = buildTaskNode(from: group, context: context, now: now, calendar: calendar)
            allTasks.append(taskNode)
        }

        for item in boardItems where !groupedItemIds.contains(item.id) {
            let taskNode = buildTaskNode(from: item, now: now, calendar: calendar)
            allTasks.append(taskNode)
        }

        // 融合全局协同黑板（去重：避免与已拉取黑板目录的协同组重复出现）
        let blackboardNodes = buildBlackboardTaskNodes(
            from: blackboards,
            representedDirs: representedCollabDirs,
            now: now,
            calendar: calendar
        )
        allTasks.append(contentsOf: blackboardNodes)

        // 统一节点内排序：等你拍板 / 受阻优先 → 进行中 → 待开始 → 有风险 → 已完成，同级按最新活跃倒序
        allTasks.sort { a, b in
            let pa = sortPriority(for: a.status)
            let pb = sortPriority(for: b.status)
            if pa != pb { return pa < pb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }

        // 2. 全量状态统计（用于顶栏「只看等我拍板」徽标与根节点总览）
        let totalCount = allTasks.count
        let blockedCount = allTasks.filter { $0.status.isBlockedGroup }.count
        let inProgressCount = allTasks.filter { $0.status == .working || $0.status == .todo }.count
        let issuesCount = allTasks.filter { $0.status == .issue }.count
        let completedCount = allTasks.filter { $0.status == .done }.count

        // 3. 「只看等我拍板」过滤：仅保留需要用户拍板或受阻卡住的节点
        let visibleTasks: [LunaMindmapTaskNode] = onlyBlocked
            ? allTasks.filter { $0.status.isBlockedGroup }
            : allTasks

        // 4. 按老板视角业务维度构造一级枝干（按项目 / 按时间）
        let branches: [LunaMindmapBranch]
        switch groupingMode {
        case .byProject:
            branches = buildProjectBranches(from: visibleTasks, onlyBlocked: onlyBlocked)
        case .byTime:
            branches = buildTimeBranches(from: visibleTasks, onlyBlocked: onlyBlocked)
        }

        // 5. 生成根节点一句大白话总览
        let rootTitle = onlyBlocked ? "等你拍板与受阻" : groupingMode.overviewTitle
        let rootSummary: String = {
            if totalCount == 0 {
                return "暂时还没派任务"
            }
            if onlyBlocked {
                return blockedCount == 0
                    ? "当前没有需要拍板或受阻的任务"
                    : "\(blockedCount) 项需要你拍板或处理"
            }
            var parts: [String] = ["共 \(totalCount) 项"]
            if blockedCount > 0 {
                parts.append("\(blockedCount) 项等你拍板")
            }
            if inProgressCount > 0 {
                parts.append("\(inProgressCount) 项进行中")
            }
            if completedCount > 0 {
                parts.append("已完成 \(completedCount)")
            }
            return parts.joined(separator: " · ")
        }()

        return LunaMindmapTree(
            groupingMode: groupingMode,
            onlyBlocked: onlyBlocked,
            rootTitle: rootTitle,
            rootSummary: rootSummary,
            totalTaskCount: totalCount,
            visibleTaskCount: visibleTasks.count,
            blockedCount: blockedCount,
            inProgressCount: inProgressCount,
            issuesCount: issuesCount,
            completedCount: completedCount,
            branches: branches
        )
    }

    private static func buildProjectBranches(
        from tasks: [LunaMindmapTaskNode],
        onlyBlocked: Bool
    ) -> [LunaMindmapBranch] {
        guard !tasks.isEmpty else { return [] }
        let grouped = Dictionary(grouping: tasks, by: \.projectName)

        let sortedKeys = grouped.keys.sorted { lhs, rhs in
            let lt = grouped[lhs] ?? []
            let rt = grouped[rhs] ?? []
            let lPending = lt.filter { $0.status.isBlockedGroup }.count
            let rPending = rt.filter { $0.status.isBlockedGroup }.count
            if lPending != rPending { return lPending > rPending }

            let lAllDone = !lt.isEmpty && lt.allSatisfy { $0.status == .done }
            let rAllDone = !rt.isEmpty && rt.allSatisfy { $0.status == .done }
            if lAllDone != rAllDone { return !lAllDone }

            // 同级活跃度下，具名项目排在「日常与零散」前面
            let lIsDefault = (lhs == defaultProjectBucketTitle)
            let rIsDefault = (rhs == defaultProjectBucketTitle)
            if lIsDefault != rIsDefault { return !lIsDefault }

            let lLatest = lt.map(\.updatedAtMs).max() ?? 0
            let rLatest = rt.map(\.updatedAtMs).max() ?? 0
            if lLatest != rLatest { return lLatest > rLatest }
            return lhs < rhs
        }

        return sortedKeys.map { projectName in
            let list = grouped[projectName] ?? []
            let doneCount = list.filter { $0.status == .done }.count
            let pendingCount = list.filter { $0.status.isBlockedGroup }.count
            let activeCount = list.count - doneCount - pendingCount
            let allDone = !list.isEmpty && doneCount == list.count

            let subtitle: String = {
                if onlyBlocked {
                    return "\(pendingCount) 项等你拍板或受阻"
                }
                if pendingCount > 0 {
                    return "进度 \(doneCount)/\(list.count) · \(pendingCount) 项待拍板"
                }
                if allDone {
                    return "全部完成 · \(doneCount)/\(list.count)"
                }
                return "进度 \(doneCount)/\(list.count) · \(max(activeCount, 0)) 项进行中"
            }()

            let kind: LunaMindmapBranchKind = pendingCount > 0 ? .blocked : (allDone ? .completed : .project)
            return LunaMindmapBranch(
                id: "proj-\(projectName)",
                kind: kind,
                title: projectName,
                subtitle: subtitle,
                completedCount: doneCount,
                pendingDecisionCount: pendingCount,
                activeCount: activeCount,
                defaultExpanded: onlyBlocked ? true : !allDone,
                tasks: list
            )
        }
    }

    private static func buildTimeBranches(
        from tasks: [LunaMindmapTaskNode],
        onlyBlocked: Bool
    ) -> [LunaMindmapBranch] {
        guard !tasks.isEmpty else { return [] }
        let grouped = Dictionary(grouping: tasks, by: \.timeBucket)

        var branches: [LunaMindmapBranch] = []
        for bucket in LunaMindmapTimeBucket.allCases {
            guard let list = grouped[bucket], !list.isEmpty else { continue }
            let doneCount = list.filter { $0.status == .done }.count
            let pendingCount = list.filter { $0.status.isBlockedGroup }.count
            let activeCount = list.count - doneCount - pendingCount
            let allDone = doneCount == list.count

            let subtitle: String = {
                if onlyBlocked {
                    return "\(pendingCount) 项等你拍板或受阻"
                }
                if pendingCount > 0 {
                    return "进度 \(doneCount)/\(list.count) · \(pendingCount) 项待拍板"
                }
                if allDone {
                    return "全部完成 · \(doneCount)/\(list.count)"
                }
                return "进度 \(doneCount)/\(list.count) · \(max(activeCount, 0)) 项进行中"
            }()

            let kind: LunaMindmapBranchKind = pendingCount > 0 ? .blocked : (allDone ? .completed : .timeBucket)
            branches.append(LunaMindmapBranch(
                id: "time-\(bucket.rawValue)",
                kind: kind,
                title: bucket.title,
                subtitle: subtitle,
                completedCount: doneCount,
                pendingDecisionCount: pendingCount,
                activeCount: activeCount,
                defaultExpanded: onlyBlocked ? true : !allDone,
                tasks: list
            ))
        }
        return branches
    }

    // MARK: - 三级「App 项目 → 功能 → 多 Git 状态」树构建器（后端未配置或 404 时无感降级）

    /// 将功能节点状态与多分支汇总格式化为老板可读大白话 Git/发版状态胶囊（零技术黑话）
    public static func formatFeatureGitCapsule(feature: LunaFeatureOverviewItem) -> (label: String, toneHex: String) {
        let bs = feature.branchSummary
        let conflictCount = max(bs.conflict, feature.gitBranches.filter { $0.hasConflict || $0.mergeState == "conflict" }.count)
        if conflictCount > 0 {
            return (conflictCount > 1 ? "\(conflictCount) 条分支有合并冲突" : "有合并冲突", "#FF3B30")
        }

        switch feature.status {
        case "blocked":
            return ("受阻待处理", "#FF3B30")
        case "waiting_decision":
            return ("等你拍板", "#FF9500")
        case "released":
            if let build = feature.releaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
                return ("已上 Build \(build)", "#34C759")
            }
            if !feature.statusLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (feature.statusLabel, "#34C759")
            }
            return ("已上线", "#34C759")
        case "merged_unreleased":
            if bs.total > 1 {
                return ("\(bs.mergedUnreleased)/\(bs.total) 已合主干 · 待发版", "#D97706")
            }
            return ("已合主干 · 待发版", "#D97706")
        case "ready_to_merge":
            let count = max(bs.readyToMerge, bs.total)
            return (count > 1 ? "\(count) 个分支待合主干" : "待合入主干", "#8B5CF6")
        default:
            let devCount = max(bs.developing, feature.gitBranches.filter { $0.mergeState == "developing" }.count)
            if devCount > 0 {
                return ("\(devCount) 个分支开发中", "#007AFF")
            }
            let trimmed = feature.statusLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return (trimmed, "#007AFF")
            }
            return ("开发中", "#007AFF")
        }
    }

    private static func mapFeatureStatus(_ feature: LunaFeatureOverviewItem) -> LunaMindmapNodeStatus {
        if feature.branchSummary.conflict > 0 || feature.gitBranches.contains(where: { $0.hasConflict || $0.mergeState == "conflict" }) {
            return .interrupted
        }
        switch feature.status {
        case "blocked": return .interrupted
        case "waiting_decision": return .decision
        case "released": return .done
        case "developing", "ready_to_merge", "merged_unreleased": return .working
        default: return .working
        }
    }

    private static func buildProjectOverviewTree(
        overview: LunaProjectsOverviewResponse,
        blackboards: [LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTree {
        let projects = overview.projects ?? []
        let bbLookup: [String: LunaCollabBlackboardDTO] = Dictionary(
            uniqueKeysWithValues: blackboards.compactMap { bb in
                let tid = bb.resolvedTaskId
                return tid.isEmpty ? nil : (tid, bb)
            }
        )

        let allBranches = buildProjectOverviewBranches(
            projects: projects,
            bbLookup: bbLookup,
            onlyBlocked: false,
            now: now,
            calendar: calendar
        )
        let allFeatures = allBranches.flatMap(\.tasks)
        let totalCount = allFeatures.count
        let blockedCount = allFeatures.filter { $0.status.isBlockedGroup }.count
        let inProgressCount = allFeatures.filter { $0.status == .working || $0.status == .todo }.count
        let issuesCount = allFeatures.filter { $0.status == .issue }.count
        let completedCount = allFeatures.filter { $0.status == .done }.count

        let visibleBranches = onlyBlocked
            ? buildProjectOverviewBranches(
                projects: projects,
                bbLookup: bbLookup,
                onlyBlocked: true,
                now: now,
                calendar: calendar
            )
            : allBranches
        let visibleCount = visibleBranches.reduce(0) { $0 + $1.tasks.count }

        let unmergedBranches = overview.summary?.unmergedBranchCount
            ?? projects.reduce(0) { $0 + $1.rollup.unmergedBranchCount }
        let activeWorktrees = overview.summary?.activeWorktreeCount
            ?? projects.reduce(0) { $0 + $1.activeWorktreeCount }

        let rootTitle = onlyBlocked ? "等你拍板与受阻" : "项目总览"
        let rootSummary: String = {
            if projects.isEmpty {
                return "暂未配置研发项目"
            }
            if onlyBlocked {
                return blockedCount == 0
                    ? "当前没有需要拍板或有冲突的功能"
                    : "\(blockedCount) 个功能需要你拍板或处理"
            }
            var parts: [String] = ["\(projects.count) 个项目"]
            if blockedCount > 0 {
                parts.append("\(blockedCount) 项待拍板")
            }
            if inProgressCount > 0 {
                parts.append("\(inProgressCount) 个活跃功能")
            }
            if unmergedBranches > 0 {
                parts.append("\(unmergedBranches) 条分支未合入")
            } else if completedCount > 0 {
                parts.append("已完成 \(completedCount)")
            }
            return parts.joined(separator: " · ")
        }()

        return LunaMindmapTree(
            groupingMode: .byProject,
            onlyBlocked: onlyBlocked,
            rootTitle: rootTitle,
            rootSummary: rootSummary,
            totalTaskCount: totalCount,
            visibleTaskCount: visibleCount,
            blockedCount: blockedCount,
            inProgressCount: inProgressCount,
            issuesCount: issuesCount,
            completedCount: completedCount,
            branches: visibleBranches,
            isProjectOverviewActive: true,
            unmergedBranchCount: unmergedBranches,
            activeWorktreeCount: activeWorktrees
        )
    }

    private static func buildProjectOverviewBranches(
        projects: [LunaProjectOverviewItem],
        bbLookup: [String: LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> [LunaMindmapBranch] {
        var result: [LunaMindmapBranch] = []
        for project in projects {
            var featureNodes: [LunaMindmapTaskNode] = []
            for feature in project.features {
                let node = buildFeatureTaskNode(
                    feature: feature,
                    project: project,
                    bbLookup: bbLookup,
                    now: now,
                    calendar: calendar
                )
                if onlyBlocked && !node.status.isBlockedGroup {
                    continue
                }
                featureNodes.append(node)
            }
            if onlyBlocked && featureNodes.isEmpty {
                continue
            }

            let doneCount = featureNodes.filter { $0.status == .done }.count
            let pendingCount = featureNodes.filter { $0.status.isBlockedGroup }.count
            let activeCount = featureNodes.count - doneCount - pendingCount
            let allDone = !featureNodes.isEmpty && doneCount == featureNodes.count

            let lockLabel = project.activeLocks.first?.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle: String = {
                if let lockLabel, !lockLabel.isEmpty {
                    return lockLabel
                }
                if onlyBlocked {
                    return "\(pendingCount) 个功能等你拍板或处理"
                }
                var parts: [String] = []
                if let build = project.latestReleaseBuild, !build.isEmpty {
                    parts.append("Build \(build)")
                }
                if pendingCount > 0 {
                    parts.append("\(pendingCount) 待拍板")
                } else if activeCount > 0 {
                    parts.append("\(activeCount) 活跃功能")
                } else if allDone {
                    parts.append("全部已上线")
                }
                if project.rollup.unmergedBranchCount > 0 {
                    parts.append("\(project.rollup.unmergedBranchCount) 分支未合")
                }
                if parts.isEmpty {
                    return project.statusLabel.isEmpty ? "暂无活跃功能" : project.statusLabel
                }
                return parts.joined(separator: " · ")
            }()

            let kind: LunaMindmapBranchKind = {
                if pendingCount > 0 || project.status == "blocked" || project.status == "waiting_decision" {
                    return .blocked
                }
                if allDone || (featureNodes.isEmpty && project.status == "released") {
                    return .completed
                }
                return .project
            }()

            let defaultExpanded = onlyBlocked ? true : !allDone
            let resolvedBuild = project.latestReleaseBuild ?? project.mainline?.latestReleaseBuild
            result.append(LunaMindmapBranch(
                id: "proj-ov-\(project.id)",
                kind: kind,
                title: project.displayName,
                subtitle: subtitle,
                completedCount: doneCount,
                pendingDecisionCount: pendingCount,
                activeCount: max(activeCount, 0),
                defaultExpanded: defaultExpanded,
                tasks: featureNodes,
                projectIcon: project.icon,
                latestReleaseBuild: resolvedBuild,
                projectStatusLabel: (lockLabel?.isEmpty == false ? lockLabel : (project.statusLabel.isEmpty ? nil : project.statusLabel)),
                activeWorktreeCount: project.activeWorktreeCount,
                unmergedBranchCount: project.rollup.unmergedBranchCount,
                repoCount: project.repos.count,
                isProjectOverviewBranch: true,
                mainline: project.mainline,
                projectNote: project.note
            ))
        }
        return result
    }

    private static func buildFeatureTaskNode(
        feature: LunaFeatureOverviewItem,
        project: LunaProjectOverviewItem,
        bbLookup: [String: LunaCollabBlackboardDTO],
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        let status = mapFeatureStatus(feature)
        let capsule = formatFeatureGitCapsule(feature: feature)
        let primaryBBId = feature.blackboardTaskIds.first ?? feature.blackboards.first?.taskId
        let matchedBB = primaryBBId.flatMap { bbLookup[$0] }

        let ownerName: String = {
            if let bbOwner = feature.blackboards.first?.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !bbOwner.isEmpty {
                return bbOwner
            }
            if let branchOwner = feature.gitBranches.compactMap(\.ownerBotName).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                return branchOwner
            }
            if let matchedOwner = matchedBB?.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !matchedOwner.isEmpty {
                return matchedOwner
            }
            return "研发推进"
        }()

        let plainSummary: String = {
            if let goal = feature.blackboards.first?.goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
                return sanitizePlainLanguage(goal, fallback: capsule.label, maxLength: 48)
            }
            if let latestCommit = feature.gitBranches.first?.lastCommitSummary.trimmingCharacters(in: .whitespacesAndNewlines), !latestCommit.isEmpty {
                return sanitizePlainLanguage(latestCommit, fallback: capsule.label, maxLength: 48)
            }
            let total = feature.gitBranches.count
            if total > 0 {
                return "关联 \(total) 条分支 · 点击展开查看合入与发版进展"
            }
            return capsule.label
        }()

        let bbMembers: [LunaMindmapBlackboardMember] = (matchedBB?.steps ?? []).enumerated().map { idx, step in
            let name = step.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? step.owner! : "专员"
            let st: LunaMindmapNodeStatus = {
                switch (step.status ?? "").lowercased() {
                case "done", "completed": return .done
                case "blocked", "failed": return .interrupted
                case "waiting_decision", "pending_approval": return .decision
                case "running", "in_progress": return .working
                default: return .todo
                }
            }()
            let summary = sanitizePlainLanguage(step.summary ?? step.title ?? st.label, fallback: st.label, maxLength: 44)
            return LunaMindmapBlackboardMember(
                id: "f-bbm-\(feature.id)-\(idx)",
                botName: name,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: name),
                status: st,
                statusLabel: st.label,
                summary: summary,
                isOrchestrator: false
            )
        }

        let updatedMs = feature.updatedAtMs
            ?? feature.gitBranches.compactMap(\.updatedAtMs).max()
            ?? project.latestReleaseAtMs
            ?? 0

        let bbDocCount = matchedBB?.toArtifactItems().count ?? 0
        let hasBB = (primaryBBId?.isEmpty == false) || !feature.blackboards.isEmpty

        let itemId: String = {
            if let primaryBBId, !primaryBBId.isEmpty {
                return "bb:\(primaryBBId)"
            }
            return "feature:\(feature.id)"
        }()

        let cleanTitle = sanitizePlainLanguage(feature.title, fallback: feature.title, maxLength: 32)
        let actionLabel = feature.gitBranches.isEmpty ? status.actionLabel : "看 \(feature.gitBranches.count) 条分支"

        return LunaMindmapTaskNode(
            id: "feat-\(feature.id)",
            itemId: itemId,
            groupId: "",
            threadId: "",
            botId: "",
            title: cleanTitle,
            projectName: project.displayName,
            timeBucket: classifyTimeBucket(updatedAtMs: updatedMs, now: now, calendar: calendar),
            botName: ownerName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: ownerName),
            status: status,
            statusLabel: status.label,
            plainSummary: plainSummary,
            durationText: nil,
            actionLabel: actionLabel,
            artifactCount: bbDocCount,
            hasBlackboard: hasBB,
            blackboardTaskId: primaryBBId,
            blackboardDocCount: bbDocCount,
            blackboardSummary: feature.blackboards.first?.goal,
            blackboardMembers: bbMembers,
            isMultiBotCollab: bbMembers.count >= 2,
            specialistCount: max(1, bbMembers.count),
            isInterrupted: status == .interrupted,
            updatedAtMs: updatedMs,
            leaves: [],
            gitStatusLabel: capsule.label,
            gitStatusToneHex: capsule.toneHex,
            gitReleaseBuild: feature.releaseBuild,
            gitBranches: feature.gitBranches,
            isProjectFeatureNode: true,
            featureDefaultCollapsed: feature.defaultCollapsed,
            missingDescription: feature.missingDescription
        )
    }

    // MARK: - 横向 xyflow 思维导图载荷（左根 → 右项目/时间枝干 → 任务/功能节点 → 分支/叶子下钻）

    public static func buildXYFlowPayload(
        tree: LunaMindmapTree,
        collapsedBranchIds: Set<String>,
        expandedFeatureIds: Set<String> = [],
        isDark: Bool,
        showMiniMap: Bool
    ) -> LunaMindmapGraphPayload {
        var nodes: [[String: Any]] = []
        var edges: [[String: Any]] = []

        let rootX: Double = 40
        let branchX: Double = 320
        let taskX: Double = 620
        let leafX: Double = 950

        let rootHeight: Double = 104
        let branchHeight: Double = 68
        let taskHeight: Double = 108
        let leafHeight: Double = 54

        let leafGapY: Double = 14
        let taskGapY: Double = 22
        let branchGapY: Double = 36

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
            let effectiveBranchHeight = branch.mainline != nil ? 124.0 : branchHeight
            if !isExpanded || branch.tasks.isEmpty {
                branchLayouts.append(BranchLayout(branch: branch, isExpanded: false, taskLayouts: [], height: effectiveBranchHeight))
                continue
            }
            var tLayouts: [TaskLayout] = []
            for task in branch.tasks {
                let showGitBranches = task.isProjectFeatureNode && !task.gitBranches.isEmpty && expandedFeatureIds.contains(task.id)
                let showLeaves = showGitBranches || (!task.isProjectFeatureNode && task.leaves.count >= 2)
                let visibleLeavesCount = showGitBranches
                    ? min(task.gitBranches.count, 8)
                    : (showLeaves ? min(task.leaves.count, 4) : 0)
                let leavesTotalH = visibleLeavesCount > 0
                    ? Double(visibleLeavesCount) * leafHeight + Double(max(0, visibleLeavesCount - 1)) * leafGapY
                    : 0
                let baseTaskH = task.isProjectFeatureNode ? max(taskHeight, 122.0) : taskHeight
                let h = max(baseTaskH, leavesTotalH)
                tLayouts.append(TaskLayout(task: task, showLeaves: showLeaves, height: h))
            }
            let tasksTotalH = tLayouts.reduce(0.0) { $0 + $1.height } + Double(max(0, tLayouts.count - 1)) * taskGapY
            let bHeight = max(effectiveBranchHeight, tasksTotalH)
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

        // 2. 一级业务枝干（项目 / 时间） + 任务节点（带语义状态色点） + 叶子节点
        var cursorY: Double = 40.0
        for bl in branchLayouts {
            let branch = bl.branch
            let branchId = "mm-\(branch.id)"
            let effectiveBranchHeight = branch.mainline != nil ? 124.0 : branchHeight
            let branchY = cursorY + (bl.height - effectiveBranchHeight) / 2.0
            let branchColor = branch.kind.toneHex

            let ml = branch.mainline
            let mlSummary: String = {
                guard let raw = ml?.plainLatestSummary else { return "" }
                return sanitizePlainLanguage(raw, fallback: raw, maxLength: 36)
            }()
            let mlUpdatedText = ml?.relativeUpdatedText() ?? ""
            let mlUnreleasedText = ml?.unreleasedSummaryText ?? ""
            let mlUnreleasedCount = (ml?.mergedUnreleasedFeatureCount ?? 0) > 0
                ? (ml?.mergedUnreleasedFeatureCount ?? 0)
                : (ml?.unreleasedCommitCount ?? 0)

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
                    "progressText": branch.progressText,
                    "completedCount": branch.completedCount,
                    "pendingDecisionCount": branch.pendingDecisionCount,
                    "count": branch.count,
                    "expanded": bl.isExpanded,
                    "toneHex": branchColor,
                    "latestReleaseBuild": branch.latestReleaseBuild ?? "",
                    "projectStatusLabel": branch.projectStatusLabel ?? "",
                    "unmergedBranchCount": branch.unmergedBranchCount,
                    "activeWorktreeCount": branch.activeWorktreeCount,
                    "repoCount": branch.repoCount,
                    "isProjectOverviewBranch": branch.isProjectOverviewBranch,
                    "hasMainline": ml != nil,
                    "mainlineBranchName": ml?.branchName ?? "",
                    "mainlineBuild": ml?.latestReleaseBuild ?? "",
                    "mainlineSummary": mlSummary,
                    "mainlineUpdatedText": mlUpdatedText,
                    "mainlineStatusLabel": ml?.plainStatusLabel ?? "",
                    "mainlineStatusToneHex": ml?.statusToneHex ?? "#34C759",
                    "mainlineUnreleasedCount": mlUnreleasedCount,
                    "mainlineUnreleasedText": mlUnreleasedText
                ]
            ])

            edges.append([
                "id": "e-\(rootId)-\(branchId)",
                "source": rootId,
                "target": branchId,
                "type": "default",
                "animated": branch.pendingDecisionCount > 0,
                "data": ["branchKey": branch.id],
                "style": [
                    "stroke": branchColor,
                    "strokeWidth": branch.pendingDecisionCount > 0 ? 2.6 : 2.0
                ]
            ])

            if bl.isExpanded {
                var taskCursorY = cursorY
                for tl in bl.taskLayouts {
                    let task = tl.task
                    let taskNodeId = "mm-task-\(task.id)"
                    let taskY = taskCursorY + (tl.height - taskHeight) / 2.0

                    let isFeatureExpanded = task.isProjectFeatureNode && expandedFeatureIds.contains(task.id)
                    nodes.append([
                        "id": taskNodeId,
                        "type": "mindmapTask",
                        "position": ["x": taskX, "y": taskY],
                        "data": [
                            "nodeId": task.id,
                            "itemId": task.itemId,
                            "groupId": task.groupId,
                            "threadId": task.threadId,
                            "botId": task.botId,
                            "branchKey": branch.id,
                            "title": task.title,
                            "projectName": task.projectName,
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
                            "accentHex": task.gitStatusToneHex ?? task.status.accentHex,
                            "gitStatusLabel": task.gitStatusLabel ?? "",
                            "gitStatusToneHex": task.gitStatusToneHex ?? "",
                            "gitBranchCount": task.gitBranches.count,
                            "branchesExpanded": isFeatureExpanded,
                            "isProjectFeatureNode": task.isProjectFeatureNode,
                            "missingDescription": task.missingDescription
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
                        if task.isProjectFeatureNode && !task.gitBranches.isEmpty {
                            let visibleBranches = Array(task.gitBranches.prefix(8))
                            let leavesTotalH = Double(visibleBranches.count) * leafHeight + Double(max(0, visibleBranches.count - 1)) * leafGapY
                            var leafCursorY = taskCursorY + max(0, (tl.height - leavesTotalH) / 2.0)

                            for gb in visibleBranches {
                                let leafNodeId = "mm-git-\(task.id)-\(gb.id)"
                                let prefixRepo = gb.repoLabel.isEmpty ? "" : "[\(gb.repoLabel)] "
                                let wtSuffix = gb.worktreeActive ? " · 活跃副本" : ""
                                let branchTitle = sanitizePlainLanguage(gb.resolvedDisplayTitle, fallback: gb.resolvedDisplayTitle, maxLength: 32)
                                let displayText = "\(prefixRepo)\(branchTitle) · \(gb.plainStatusLabel)\(wtSuffix)"
                                nodes.append([
                                    "id": leafNodeId,
                                    "type": "mindmapLeaf",
                                    "position": ["x": leafX, "y": leafCursorY],
                                    "data": [
                                        "nodeId": task.id,
                                        "itemId": task.itemId,
                                        "groupId": task.groupId,
                                        "branchKey": branch.id,
                                        "botName": gb.ownerBotName ?? "",
                                        "botInitial": LunaTaskNetworkGraphBuilder.botInitial(for: gb.ownerBotName ?? "支"),
                                        "avatarColor": gb.mergeStateToneHex,
                                        "text": displayText,
                                        "status": gb.mergeState,
                                        "durationText": "",
                                        "accentHex": gb.mergeStateToneHex,
                                        "missingDescription": gb.missingDescription
                                    ]
                                ])

                                edges.append([
                                    "id": "e-\(taskNodeId)-\(leafNodeId)",
                                    "source": taskNodeId,
                                    "target": leafNodeId,
                                    "type": "default",
                                    "animated": gb.mergeState == "developing" || gb.hasConflict,
                                    "data": ["branchKey": branch.id],
                                    "style": [
                                        "stroke": gb.mergeStateToneHex,
                                        "strokeWidth": gb.hasConflict ? 2.0 : 1.4
                                    ]
                                ])

                                leafCursorY += leafHeight + leafGapY
                            }
                        } else {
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
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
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
            case .interrupted: return "任务受阻暂停，点此一键续跑"
            case .working: return "\(group.distinctSpecialistCount) 位专员正在协作推进"
            case .issue: return "长时间无更新，建议查看"
            case .todo: return "已排入队列等待启动"
            case .done: return "已完成 \(group.completedCount)/\(group.totalCount) 项任务"
            }
        }()

        let plainSummary = sanitizePlainLanguage(rawReason, fallback: fallbackSummary)

        let latestMs = max(
            group.updatedAtMs,
            group.members.map(\.item.updatedAtMs).max() ?? 0
        )

        let durationText: String? = {
            guard overallStatus.isBlockedGroup || overallStatus == .issue else { return nil }
            let silentMin = leadMember?.silentMinutes ?? 0
            let prefix = overallStatus == .decision ? "已等" : (overallStatus == .interrupted ? "已受阻" : "已静默")
            return formatDurationText(silentMinutes: silentMin, updatedAtMs: leadItem?.updatedAtMs ?? latestMs, now: now, prefix: prefix)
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
                ? formatDurationText(silentMinutes: member.silentMinutes, updatedAtMs: member.item.updatedAtMs, now: now, prefix: st == .decision ? "已等" : "已受阻")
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

        let workspacePath = leadItem?.bot?.cwd ?? group.members.compactMap { $0.item.bot?.cwd }.first(where: { !$0.isEmpty })
        let projectName = extractProjectName(
            title: group.title,
            blackboardProject: context.projectName,
            workspacePath: workspacePath
        )
        let timeBucket = classifyTimeBucket(updatedAtMs: latestMs, now: now, calendar: calendar)

        let leadBotName = leadMember?.botName ?? "协同助手"
        return LunaMindmapTaskNode(
            id: "grp-\(group.id)",
            itemId: leadItem?.id ?? "",
            groupId: group.id,
            threadId: leadItem?.threadId ?? "",
            botId: leadItem?.bot?.id ?? "",
            title: sanitizePlainLanguage(group.title, fallback: "协同任务", maxLength: 32),
            projectName: projectName,
            timeBucket: timeBucket,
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
            updatedAtMs: latestMs,
            leaves: leaves
        )
    }

    private static func buildTaskNode(
        from item: LunaMausUnifiedBoardItem,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        let elapsedMin = item.updatedAtMs > 0
            ? max(0, Int((now.timeIntervalSince1970 - item.updatedAtMs / 1000.0) / 60.0))
            : 0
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
            case .interrupted: return "任务受阻，点击查看处理"
            case .working: return "正在后台稳步推进"
            case .issue: return "较长时间未更新，建议看一眼"
            case .todo: return "已排入待办队列"
            case .done: return "已完成并交付"
            }
        }()

        let plainSummary = sanitizePlainLanguage(item.subtitle, fallback: fallbackSummary)
        let durationText: String? = {
            guard status.isBlockedGroup || status == .issue else { return nil }
            let prefix = status == .decision ? "已等" : (status == .interrupted ? "已受阻" : "已静默")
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

        let projectName = extractProjectName(
            title: item.title,
            blackboardProject: nil,
            workspacePath: item.bot?.cwd
        )
        let timeBucket = classifyTimeBucket(updatedAtMs: item.updatedAtMs, now: now, calendar: calendar)

        return LunaMindmapTaskNode(
            id: "item-\(item.id)",
            itemId: item.id,
            groupId: "",
            threadId: item.threadId ?? "",
            botId: item.bot?.id ?? "",
            title: sanitizePlainLanguage(item.title, fallback: "未命名任务", maxLength: 32),
            projectName: projectName,
            timeBucket: timeBucket,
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
        representedDirs: Set<String>,
        now: Date,
        calendar: Calendar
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
            if let dir = bb.dirName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dir.isEmpty,
               representedDirs.contains(dir.lowercased()) {
                continue
            }

            let st = mapStatus(bb.status)
            let updatedMs = bb.updatedAtMs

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
                return formatDurationText(silentMinutes: 0, updatedAtMs: updatedMs, now: now, prefix: st == .decision ? "已等" : "已受阻")
            }()

            let projectName = extractProjectName(
                title: bb.resolvedTitle,
                blackboardProject: bb.project,
                workspacePath: nil
            )
            let timeBucket = classifyTimeBucket(updatedAtMs: updatedMs, now: now, calendar: calendar)

            nodes.append(LunaMindmapTaskNode(
                id: "bb-\(tid)",
                itemId: "bb:\(tid)",
                groupId: "",
                threadId: "",
                botId: "",
                title: sanitizePlainLanguage(bb.resolvedTitle, fallback: "协同黑板", maxLength: 32),
                projectName: projectName,
                timeBucket: timeBucket,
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
        return Array(nodes.prefix(12))
    }
}
