import Foundation

// MARK: - 三级研发白板契约模型（GET /api/projects/overview · schemaVersion: 1，零隐私，100% 向前/向后兼容）

public struct LunaProjectsOverviewResponse: Codable, Sendable {
    public let ok: Bool?
    public let schemaVersion: Int?
    public let configured: Bool?
    public let generatedAt: String?
    public let generatedAtMs: Double?
    public let cached: Bool?
    public let summary: LunaProjectsOverviewSummary?
    public let projects: [LunaProjectOverviewItem]?

    public init(
        ok: Bool? = true,
        schemaVersion: Int? = 1,
        configured: Bool? = false,
        generatedAt: String? = nil,
        generatedAtMs: Double? = nil,
        cached: Bool? = nil,
        summary: LunaProjectsOverviewSummary? = nil,
        projects: [LunaProjectOverviewItem]? = nil
    ) {
        self.ok = ok
        self.schemaVersion = schemaVersion
        self.configured = configured
        self.generatedAt = generatedAt
        self.generatedAtMs = generatedAtMs
        self.cached = cached
        self.summary = summary
        self.projects = projects
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        self.configured = try c.decodeIfPresent(Bool.self, forKey: .configured)
        self.generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt)
        self.generatedAtMs = try c.decodeIfPresent(Double.self, forKey: .generatedAtMs)
        self.cached = try c.decodeIfPresent(Bool.self, forKey: .cached)
        self.summary = try c.decodeIfPresent(LunaProjectsOverviewSummary.self, forKey: .summary)
        self.projects = try c.decodeIfPresent([LunaProjectOverviewItem].self, forKey: .projects)
    }

    /// 后端已配置 projects.json 且存在至少 1 个项目时，启用三级「App 项目 → 功能 → 多 Git 状态」视图；
    /// 否则客户端无感降级回现有按任务分组视图。
    public var hasConfiguredProjects: Bool {
        guard ok != false, configured == true else { return false }
        return !(projects ?? []).isEmpty
    }
}

public struct LunaProjectsOverviewSummary: Codable, Hashable, Sendable {
    public let totalProjects: Int
    public let totalFeatures: Int
    public let activeFeatures: Int
    public let blockedCount: Int
    public let waitingDecisionCount: Int
    public let unmergedBranchCount: Int
    public let activeWorktreeCount: Int

    public init(
        totalProjects: Int = 0,
        totalFeatures: Int = 0,
        activeFeatures: Int = 0,
        blockedCount: Int = 0,
        waitingDecisionCount: Int = 0,
        unmergedBranchCount: Int = 0,
        activeWorktreeCount: Int = 0
    ) {
        self.totalProjects = totalProjects
        self.totalFeatures = totalFeatures
        self.activeFeatures = activeFeatures
        self.blockedCount = blockedCount
        self.waitingDecisionCount = waitingDecisionCount
        self.unmergedBranchCount = unmergedBranchCount
        self.activeWorktreeCount = activeWorktreeCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.totalProjects = try c.decodeIfPresent(Int.self, forKey: .totalProjects) ?? 0
        self.totalFeatures = try c.decodeIfPresent(Int.self, forKey: .totalFeatures) ?? 0
        self.activeFeatures = try c.decodeIfPresent(Int.self, forKey: .activeFeatures) ?? 0
        self.blockedCount = try c.decodeIfPresent(Int.self, forKey: .blockedCount) ?? 0
        self.waitingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .waitingDecisionCount) ?? 0
        self.unmergedBranchCount = try c.decodeIfPresent(Int.self, forKey: .unmergedBranchCount) ?? 0
        self.activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
    }
}

public struct LunaProjectActiveLock: Codable, Identifiable, Hashable, Sendable {
    public let resource: String
    public let owner: String?
    public let reason: String?
    public let expiresAt: String?
    public let label: String?

    public var id: String { "\(resource)::\(owner ?? "")" }

    public init(
        resource: String = "",
        owner: String? = nil,
        reason: String? = nil,
        expiresAt: String? = nil,
        label: String? = nil
    ) {
        self.resource = resource
        self.owner = owner
        self.reason = reason
        self.expiresAt = expiresAt
        self.label = label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.resource = try c.decodeIfPresent(String.self, forKey: .resource) ?? ""
        self.owner = try c.decodeIfPresent(String.self, forKey: .owner)
        self.reason = try c.decodeIfPresent(String.self, forKey: .reason)
        self.expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        self.label = try c.decodeIfPresent(String.self, forKey: .label)
    }
}

public struct LunaMainlineMergedSummary: Codable, Identifiable, Hashable, Sendable {
    public let sha: String?
    public let summary: String
    public let rawSubject: String?
    public let updatedAtMs: Double?
    public let isInLatestRelease: Bool

    public var id: String {
        if let sha, !sha.isEmpty { return sha }
        return "\(summary)::\(Int(updatedAtMs ?? 0))"
    }

    public init(
        sha: String? = nil,
        summary: String = "",
        rawSubject: String? = nil,
        updatedAtMs: Double? = nil,
        isInLatestRelease: Bool = false
    ) {
        self.sha = sha
        self.summary = summary
        self.rawSubject = rawSubject
        self.updatedAtMs = updatedAtMs
        self.isInLatestRelease = isInLatestRelease
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sha = try c.decodeIfPresent(String.self, forKey: .sha)
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.rawSubject = try c.decodeIfPresent(String.self, forKey: .rawSubject)
        self.updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
        self.isInLatestRelease = try c.decodeIfPresent(Bool.self, forKey: .isInLatestRelease) ?? false
    }
}

public struct LunaProjectMainline: Codable, Hashable, Sendable {
    public let branchName: String
    public let repoId: String?
    public let repoLabel: String?
    public let latestSha: String?
    public let latestCommitSummary: String?
    public let latestCommitRaw: String?
    public let updatedAtMs: Double?
    public let latestReleaseBuild: String?
    public let latestReleaseAtMs: Double?
    public let unreleasedCommitCount: Int
    public let mergedUnreleasedFeatureCount: Int
    public let hasUncommittedChanges: Bool
    public let hasConflict: Bool
    public let status: String
    public let statusLabel: String
    public let recentMergedSummaries: [LunaMainlineMergedSummary]

    public init(
        branchName: String = "main",
        repoId: String? = nil,
        repoLabel: String? = nil,
        latestSha: String? = nil,
        latestCommitSummary: String? = nil,
        latestCommitRaw: String? = nil,
        updatedAtMs: Double? = nil,
        latestReleaseBuild: String? = nil,
        latestReleaseAtMs: Double? = nil,
        unreleasedCommitCount: Int = 0,
        mergedUnreleasedFeatureCount: Int = 0,
        hasUncommittedChanges: Bool = false,
        hasConflict: Bool = false,
        status: String = "stable",
        statusLabel: String = "",
        recentMergedSummaries: [LunaMainlineMergedSummary] = []
    ) {
        self.branchName = branchName
        self.repoId = repoId
        self.repoLabel = repoLabel
        self.latestSha = latestSha
        self.latestCommitSummary = latestCommitSummary
        self.latestCommitRaw = latestCommitRaw
        self.updatedAtMs = updatedAtMs
        self.latestReleaseBuild = latestReleaseBuild
        self.latestReleaseAtMs = latestReleaseAtMs
        self.unreleasedCommitCount = unreleasedCommitCount
        self.mergedUnreleasedFeatureCount = mergedUnreleasedFeatureCount
        self.hasUncommittedChanges = hasUncommittedChanges
        self.hasConflict = hasConflict
        self.status = status
        self.statusLabel = statusLabel
        self.recentMergedSummaries = recentMergedSummaries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawBranch = try c.decodeIfPresent(String.self, forKey: .branchName)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.branchName = (rawBranch?.isEmpty == false) ? rawBranch! : "main"
        self.repoId = try c.decodeIfPresent(String.self, forKey: .repoId)
        self.repoLabel = try c.decodeIfPresent(String.self, forKey: .repoLabel)
        self.latestSha = try c.decodeIfPresent(String.self, forKey: .latestSha)
        self.latestCommitSummary = try c.decodeIfPresent(String.self, forKey: .latestCommitSummary)
        self.latestCommitRaw = try c.decodeIfPresent(String.self, forKey: .latestCommitRaw)
        self.updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
        self.latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        self.latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        self.unreleasedCommitCount = try c.decodeIfPresent(Int.self, forKey: .unreleasedCommitCount) ?? 0
        self.mergedUnreleasedFeatureCount = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleasedFeatureCount) ?? 0
        self.hasUncommittedChanges = try c.decodeIfPresent(Bool.self, forKey: .hasUncommittedChanges) ?? false
        self.hasConflict = try c.decodeIfPresent(Bool.self, forKey: .hasConflict) ?? false
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "stable"
        self.statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        self.recentMergedSummaries = try c.decodeIfPresent([LunaMainlineMergedSummary].self, forKey: .recentMergedSummaries) ?? []
    }

    /// 老板可读主线基座状态标签
    public var plainStatusLabel: String {
        if hasConflict || status == "conflict" {
            return "主线有冲突待处理"
        }
        let trimmed = statusLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if mergedUnreleasedFeatureCount > 0 {
            return "有 \(mergedUnreleasedFeatureCount) 项已合待发版"
        }
        if unreleasedCommitCount > 0 {
            return "有 \(unreleasedCommitCount) 笔新合入 · 待发版"
        }
        if let build = latestReleaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
            return "已发版 · Build \(build)"
        }
        return "主线稳定"
    }

    /// 主线状态语义色（红=冲突、琥珀=有未发版合入、绿=已发版/稳定）
    public var statusToneHex: String {
        if hasConflict || status == "conflict" { return "#FF3B30" }
        if status == "ready_to_release" || mergedUnreleasedFeatureCount > 0 || unreleasedCommitCount > 0 {
            return "#D97706"
        }
        return "#34C759"
    }

    /// 最近合入中文摘要（优先 latestCommitSummary，回退 recentMergedSummaries 首项）
    public var plainLatestSummary: String? {
        if let summary = latestCommitSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        if let first = recentMergedSummaries.first?.summary.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty {
            return first
        }
        return nil
    }

    /// 未发版合入简短标签
    public var unreleasedSummaryText: String? {
        if mergedUnreleasedFeatureCount > 0 {
            return "\(mergedUnreleasedFeatureCount) 项待发版"
        }
        if unreleasedCommitCount > 0 {
            return "\(unreleasedCommitCount) 笔待发版"
        }
        return nil
    }

    /// 相对更新时间（大白话）
    public func relativeUpdatedText(now: Date = Date()) -> String? {
        guard let ms = updatedAtMs, ms > 0 else { return nil }
        let deltaSec = max(0, now.timeIntervalSince1970 - ms / 1000.0)
        let mins = Int(deltaSec / 60.0)
        if mins < 1 { return "刚刚更新" }
        if mins < 60 { return "\(mins) 分钟前" }
        let hours = mins / 60
        if hours < 24 { return "\(hours) 小时前" }
        let days = hours / 24
        return "\(days) 天前"
    }
}

public struct LunaProjectRepoSummary: Codable, Identifiable, Hashable, Sendable {
    public let repoId: String
    public let label: String
    public let defaultBranch: String
    public let available: Bool
    public let latestReleaseBuild: String?
    public let latestReleaseAtMs: Double?
    public let activeWorktreeCount: Int
    public let branchCount: Int
    public let mainline: LunaProjectMainline?

    public var id: String { repoId }

    public init(
        repoId: String = "",
        label: String = "",
        defaultBranch: String = "main",
        available: Bool = true,
        latestReleaseBuild: String? = nil,
        latestReleaseAtMs: Double? = nil,
        activeWorktreeCount: Int = 0,
        branchCount: Int = 0,
        mainline: LunaProjectMainline? = nil
    ) {
        self.repoId = repoId
        self.label = label
        self.defaultBranch = defaultBranch
        self.available = available
        self.latestReleaseBuild = latestReleaseBuild
        self.latestReleaseAtMs = latestReleaseAtMs
        self.activeWorktreeCount = activeWorktreeCount
        self.branchCount = branchCount
        self.mainline = mainline
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.repoId = try c.decodeIfPresent(String.self, forKey: .repoId) ?? ""
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.defaultBranch = try c.decodeIfPresent(String.self, forKey: .defaultBranch) ?? "main"
        self.available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
        self.latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        self.latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        self.activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
        self.branchCount = try c.decodeIfPresent(Int.self, forKey: .branchCount) ?? 0
        self.mainline = try c.decodeIfPresent(LunaProjectMainline.self, forKey: .mainline)
    }
}

public struct LunaProjectRollup: Codable, Hashable, Sendable {
    public let totalFeatures: Int
    public let activeFeatures: Int
    public let blockedCount: Int
    public let waitingDecisionCount: Int
    public let developingBranchCount: Int
    public let unmergedBranchCount: Int
    public let mergedUnreleasedCount: Int
    public let releasedFeatureCount: Int

    public init(
        totalFeatures: Int = 0,
        activeFeatures: Int = 0,
        blockedCount: Int = 0,
        waitingDecisionCount: Int = 0,
        developingBranchCount: Int = 0,
        unmergedBranchCount: Int = 0,
        mergedUnreleasedCount: Int = 0,
        releasedFeatureCount: Int = 0
    ) {
        self.totalFeatures = totalFeatures
        self.activeFeatures = activeFeatures
        self.blockedCount = blockedCount
        self.waitingDecisionCount = waitingDecisionCount
        self.developingBranchCount = developingBranchCount
        self.unmergedBranchCount = unmergedBranchCount
        self.mergedUnreleasedCount = mergedUnreleasedCount
        self.releasedFeatureCount = releasedFeatureCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.totalFeatures = try c.decodeIfPresent(Int.self, forKey: .totalFeatures) ?? 0
        self.activeFeatures = try c.decodeIfPresent(Int.self, forKey: .activeFeatures) ?? 0
        self.blockedCount = try c.decodeIfPresent(Int.self, forKey: .blockedCount) ?? 0
        self.waitingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .waitingDecisionCount) ?? 0
        self.developingBranchCount = try c.decodeIfPresent(Int.self, forKey: .developingBranchCount) ?? 0
        self.unmergedBranchCount = try c.decodeIfPresent(Int.self, forKey: .unmergedBranchCount) ?? 0
        self.mergedUnreleasedCount = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleasedCount) ?? 0
        self.releasedFeatureCount = try c.decodeIfPresent(Int.self, forKey: .releasedFeatureCount) ?? 0
    }
}

public struct LunaProjectOverviewItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let icon: String?
    public let pinned: Bool
    public let note: String?
    public let status: String
    public let statusLabel: String
    public let latestReleaseBuild: String?
    public let latestReleaseAtMs: Double?
    public let mainline: LunaProjectMainline?
    public let activeWorktreeCount: Int
    public let activeLocks: [LunaProjectActiveLock]
    public let repos: [LunaProjectRepoSummary]
    public let rollup: LunaProjectRollup
    public let features: [LunaFeatureOverviewItem]

    public init(
        id: String,
        displayName: String,
        icon: String? = nil,
        pinned: Bool = false,
        note: String? = nil,
        status: String = "active",
        statusLabel: String = "",
        latestReleaseBuild: String? = nil,
        latestReleaseAtMs: Double? = nil,
        mainline: LunaProjectMainline? = nil,
        activeWorktreeCount: Int = 0,
        activeLocks: [LunaProjectActiveLock] = [],
        repos: [LunaProjectRepoSummary] = [],
        rollup: LunaProjectRollup = LunaProjectRollup(),
        features: [LunaFeatureOverviewItem] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.icon = icon
        self.pinned = pinned
        self.note = note
        self.status = status
        self.statusLabel = statusLabel
        self.latestReleaseBuild = latestReleaseBuild
        self.latestReleaseAtMs = latestReleaseAtMs
        self.mainline = mainline
        self.activeWorktreeCount = activeWorktreeCount
        self.activeLocks = activeLocks
        self.repos = repos
        self.rollup = rollup
        self.features = features
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? self.id
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon)
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "active"
        self.statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        self.latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        self.latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        self.mainline = try c.decodeIfPresent(LunaProjectMainline.self, forKey: .mainline)
        self.activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
        self.activeLocks = try c.decodeIfPresent([LunaProjectActiveLock].self, forKey: .activeLocks) ?? []
        self.repos = try c.decodeIfPresent([LunaProjectRepoSummary].self, forKey: .repos) ?? []
        self.rollup = try c.decodeIfPresent(LunaProjectRollup.self, forKey: .rollup) ?? LunaProjectRollup()
        self.features = try c.decodeIfPresent([LunaFeatureOverviewItem].self, forKey: .features) ?? []
    }
}

public struct LunaFeatureBranchSummary: Codable, Hashable, Sendable {
    public let total: Int
    public let conflict: Int
    public let developing: Int
    public let readyToMerge: Int
    public let mergedUnreleased: Int
    public let released: Int

    public init(
        total: Int = 0,
        conflict: Int = 0,
        developing: Int = 0,
        readyToMerge: Int = 0,
        mergedUnreleased: Int = 0,
        released: Int = 0
    ) {
        self.total = total
        self.conflict = conflict
        self.developing = developing
        self.readyToMerge = readyToMerge
        self.mergedUnreleased = mergedUnreleased
        self.released = released
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        self.conflict = try c.decodeIfPresent(Int.self, forKey: .conflict) ?? 0
        self.developing = try c.decodeIfPresent(Int.self, forKey: .developing) ?? 0
        self.readyToMerge = try c.decodeIfPresent(Int.self, forKey: .readyToMerge) ?? 0
        self.mergedUnreleased = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleased) ?? 0
        self.released = try c.decodeIfPresent(Int.self, forKey: .released) ?? 0
    }
}

public struct LunaFeatureBlackboardRef: Codable, Identifiable, Hashable, Sendable {
    public let taskId: String
    public let goal: String?
    public let owner: String?
    public let status: String?
    public let statusLabel: String?
    public let detailUrl: String?
    public let updatedAt: String?

    public var id: String { taskId }

    public init(
        taskId: String = "",
        goal: String? = nil,
        owner: String? = nil,
        status: String? = nil,
        statusLabel: String? = nil,
        detailUrl: String? = nil,
        updatedAt: String? = nil
    ) {
        self.taskId = taskId
        self.goal = goal
        self.owner = owner
        self.status = status
        self.statusLabel = statusLabel
        self.detailUrl = detailUrl
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.taskId = try c.decodeIfPresent(String.self, forKey: .taskId) ?? ""
        self.goal = try c.decodeIfPresent(String.self, forKey: .goal)
        self.owner = try c.decodeIfPresent(String.self, forKey: .owner)
        self.status = try c.decodeIfPresent(String.self, forKey: .status)
        self.statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel)
        self.detailUrl = try c.decodeIfPresent(String.self, forKey: .detailUrl)
        self.updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct LunaGitBranchStatus: Codable, Identifiable, Hashable, Sendable {
    public let repoId: String
    public let repoLabel: String
    public let branchName: String
    public let branchDescription: String?
    public let displayTitle: String?
    public let titleSource: String?
    public let missingDescription: Bool
    public let worktreeActive: Bool
    public let hasUncommittedChanges: Bool
    public let hasConflict: Bool
    public let aheadCount: Int
    public let behindCount: Int
    public let isMergedToMain: Bool
    public let isInLatestRelease: Bool
    public let releaseBuild: String?
    public let mergeState: String
    public let statusLabel: String
    public let ownerBotName: String?
    public let lastCommitSummary: String
    public let updatedAtMs: Double?

    public var id: String { "\(repoId)::\(branchName)" }

    public init(
        repoId: String = "",
        repoLabel: String = "",
        branchName: String = "",
        branchDescription: String? = nil,
        displayTitle: String? = nil,
        titleSource: String? = nil,
        missingDescription: Bool = false,
        worktreeActive: Bool = false,
        hasUncommittedChanges: Bool = false,
        hasConflict: Bool = false,
        aheadCount: Int = 0,
        behindCount: Int = 0,
        isMergedToMain: Bool = false,
        isInLatestRelease: Bool = false,
        releaseBuild: String? = nil,
        mergeState: String = "developing",
        statusLabel: String = "",
        ownerBotName: String? = nil,
        lastCommitSummary: String = "",
        updatedAtMs: Double? = nil
    ) {
        self.repoId = repoId
        self.repoLabel = repoLabel
        self.branchName = branchName
        self.branchDescription = branchDescription
        self.displayTitle = displayTitle
        self.titleSource = titleSource
        self.missingDescription = missingDescription
        self.worktreeActive = worktreeActive
        self.hasUncommittedChanges = hasUncommittedChanges
        self.hasConflict = hasConflict
        self.aheadCount = aheadCount
        self.behindCount = behindCount
        self.isMergedToMain = isMergedToMain
        self.isInLatestRelease = isInLatestRelease
        self.releaseBuild = releaseBuild
        self.mergeState = mergeState
        self.statusLabel = statusLabel
        self.ownerBotName = ownerBotName
        self.lastCommitSummary = lastCommitSummary
        self.updatedAtMs = updatedAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.repoId = try c.decodeIfPresent(String.self, forKey: .repoId) ?? ""
        self.repoLabel = try c.decodeIfPresent(String.self, forKey: .repoLabel) ?? ""
        self.branchName = try c.decodeIfPresent(String.self, forKey: .branchName) ?? ""
        self.branchDescription = try c.decodeIfPresent(String.self, forKey: .branchDescription)
        self.displayTitle = try c.decodeIfPresent(String.self, forKey: .displayTitle)
        self.titleSource = try c.decodeIfPresent(String.self, forKey: .titleSource)
        self.missingDescription = try c.decodeIfPresent(Bool.self, forKey: .missingDescription) ?? false
        self.worktreeActive = try c.decodeIfPresent(Bool.self, forKey: .worktreeActive) ?? false
        self.hasUncommittedChanges = try c.decodeIfPresent(Bool.self, forKey: .hasUncommittedChanges) ?? false
        self.hasConflict = try c.decodeIfPresent(Bool.self, forKey: .hasConflict) ?? false
        self.aheadCount = try c.decodeIfPresent(Int.self, forKey: .aheadCount) ?? 0
        self.behindCount = try c.decodeIfPresent(Int.self, forKey: .behindCount) ?? 0
        self.isMergedToMain = try c.decodeIfPresent(Bool.self, forKey: .isMergedToMain) ?? false
        self.isInLatestRelease = try c.decodeIfPresent(Bool.self, forKey: .isInLatestRelease) ?? false
        self.releaseBuild = try c.decodeIfPresent(String.self, forKey: .releaseBuild)
        self.mergeState = try c.decodeIfPresent(String.self, forKey: .mergeState) ?? "developing"
        self.statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        self.ownerBotName = try c.decodeIfPresent(String.self, forKey: .ownerBotName)
        self.lastCommitSummary = try c.decodeIfPresent(String.self, forKey: .lastCommitSummary) ?? ""
        self.updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
    }

    /// 优先展示后端解析的中文标题（Git 分支中文描述 / 黑板标题 / 提交摘要），旧后端无此字段时平滑回退分支名
    public var resolvedDisplayTitle: String {
        if let title = displayTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let desc = branchDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            return desc
        }
        let raw = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "未命名分支" : raw
    }

    /// 老板可读大白话分支交付状态标签
    public var plainStatusLabel: String {
        if hasConflict || mergeState == "conflict" {
            return "有合并冲突"
        }
        let trimmed = statusLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        switch mergeState {
        case "released":
            if let build = releaseBuild, !build.isEmpty {
                return "已上 Build \(build)"
            }
            return "已上线"
        case "merged_unreleased":
            return "已合主干 · 待发版"
        case "ready_to_merge":
            return "待合入主干"
        default:
            return "开发中"
        }
    }

    /// 语义色（红=冲突、蓝=开发中、紫=待合入、琥珀=已合待发版、绿=已上线）
    public var mergeStateToneHex: String {
        if hasConflict || mergeState == "conflict" { return "#FF3B30" }
        switch mergeState {
        case "released": return "#34C759"
        case "merged_unreleased": return "#D97706"
        case "ready_to_merge": return "#8B5CF6"
        default: return "#007AFF"
        }
    }

    /// 独立工作副本大白话状态（无技术黑话）
    public var worktreePlainLabel: String? {
        if worktreeActive && hasUncommittedChanges {
            return "独立副本开发中 · 有未提交改动"
        }
        if worktreeActive {
            return "独立副本开发中"
        }
        if hasUncommittedChanges {
            return "有未提交改动"
        }
        return nil
    }
}

public struct LunaFeatureOverviewItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let projectId: String
    public let title: String
    public let scope: String?
    public let pinned: Bool
    public let note: String?
    public let missingDescription: Bool
    public let status: String
    public let statusLabel: String
    public let defaultCollapsed: Bool
    public let releaseBuild: String?
    public let branchSummary: LunaFeatureBranchSummary
    public let blackboardTaskIds: [String]
    public let blackboards: [LunaFeatureBlackboardRef]
    public let gitBranches: [LunaGitBranchStatus]
    public let updatedAtMs: Double?

    public init(
        id: String,
        projectId: String,
        title: String,
        scope: String? = nil,
        pinned: Bool = false,
        note: String? = nil,
        missingDescription: Bool = false,
        status: String = "developing",
        statusLabel: String = "",
        defaultCollapsed: Bool = false,
        releaseBuild: String? = nil,
        branchSummary: LunaFeatureBranchSummary = LunaFeatureBranchSummary(),
        blackboardTaskIds: [String] = [],
        blackboards: [LunaFeatureBlackboardRef] = [],
        gitBranches: [LunaGitBranchStatus] = [],
        updatedAtMs: Double? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.title = title
        self.scope = scope
        self.pinned = pinned
        self.note = note
        self.missingDescription = missingDescription
        self.status = status
        self.statusLabel = statusLabel
        self.defaultCollapsed = defaultCollapsed
        self.releaseBuild = releaseBuild
        self.branchSummary = branchSummary
        self.blackboardTaskIds = blackboardTaskIds
        self.blackboards = blackboards
        self.gitBranches = gitBranches
        self.updatedAtMs = updatedAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.projectId = try c.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "未命名功能"
        self.scope = try c.decodeIfPresent(String.self, forKey: .scope)
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.missingDescription = try c.decodeIfPresent(Bool.self, forKey: .missingDescription) ?? false
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "developing"
        self.statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        self.defaultCollapsed = try c.decodeIfPresent(Bool.self, forKey: .defaultCollapsed) ?? (self.status == "released")
        self.releaseBuild = try c.decodeIfPresent(String.self, forKey: .releaseBuild)
        self.branchSummary = try c.decodeIfPresent(LunaFeatureBranchSummary.self, forKey: .branchSummary) ?? LunaFeatureBranchSummary()
        self.blackboardTaskIds = try c.decodeIfPresent([String].self, forKey: .blackboardTaskIds) ?? []
        self.blackboards = try c.decodeIfPresent([LunaFeatureBlackboardRef].self, forKey: .blackboards) ?? []
        self.gitBranches = try c.decodeIfPresent([LunaGitBranchStatus].self, forKey: .gitBranches) ?? []
        self.updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
    }
}
