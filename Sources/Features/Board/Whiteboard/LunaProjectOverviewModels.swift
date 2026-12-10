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
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured)
        generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt)
        generatedAtMs = try c.decodeIfPresent(Double.self, forKey: .generatedAtMs)
        cached = try c.decodeIfPresent(Bool.self, forKey: .cached)
        summary = try c.decodeIfPresent(LunaProjectsOverviewSummary.self, forKey: .summary)
        projects = try c.decodeIfPresent([LunaProjectOverviewItem].self, forKey: .projects)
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
        totalProjects = try c.decodeIfPresent(Int.self, forKey: .totalProjects) ?? 0
        totalFeatures = try c.decodeIfPresent(Int.self, forKey: .totalFeatures) ?? 0
        activeFeatures = try c.decodeIfPresent(Int.self, forKey: .activeFeatures) ?? 0
        blockedCount = try c.decodeIfPresent(Int.self, forKey: .blockedCount) ?? 0
        waitingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .waitingDecisionCount) ?? 0
        unmergedBranchCount = try c.decodeIfPresent(Int.self, forKey: .unmergedBranchCount) ?? 0
        activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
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
        resource = try c.decodeIfPresent(String.self, forKey: .resource) ?? ""
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        label = try c.decodeIfPresent(String.self, forKey: .label)
    }
}

public struct LunaMainlineMergedSummary: Codable, Identifiable, Hashable, Sendable {
    public let sha: String?
    public let summary: String
    public let rawSubject: String?
    public let updatedAtMs: Double?
    public let isInLatestRelease: Bool
    public let releaseBuild: String?

    public var id: String {
        if let sha, !sha.isEmpty { return sha }
        return "\(summary)::\(Int(updatedAtMs ?? 0))"
    }

    public init(
        sha: String? = nil,
        summary: String = "",
        rawSubject: String? = nil,
        updatedAtMs: Double? = nil,
        isInLatestRelease: Bool = false,
        releaseBuild: String? = nil
    ) {
        self.sha = sha
        self.summary = summary
        self.rawSubject = rawSubject
        self.updatedAtMs = updatedAtMs
        self.isInLatestRelease = isInLatestRelease
        self.releaseBuild = releaseBuild
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sha = try c.decodeIfPresent(String.self, forKey: .sha)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        rawSubject = try c.decodeIfPresent(String.self, forKey: .rawSubject)
        updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
        isInLatestRelease = try c.decodeIfPresent(Bool.self, forKey: .isInLatestRelease) ?? false
        releaseBuild = try c.decodeIfPresent(String.self, forKey: .releaseBuild)
    }
}

public struct LunaMainlineReleaseMilestone: Codable, Identifiable, Hashable, Sendable {
    public let build: String
    public let sha: String?
    public let releasedAtMs: Double?
    public let commitCount: Int?
    public let summary: String?

    public var id: String { build.isEmpty ? (sha ?? UUID().uuidString) : build }

    public init(
        build: String = "",
        sha: String? = nil,
        releasedAtMs: Double? = nil,
        commitCount: Int? = nil,
        summary: String? = nil
    ) {
        self.build = build; self.sha = sha; self.releasedAtMs = releasedAtMs; self.commitCount = commitCount; self
            .summary = summary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        build = try c.decodeIfPresent(String.self, forKey: .build) ?? ""
        sha = try c.decodeIfPresent(String.self, forKey: .sha)
        releasedAtMs = try c.decodeIfPresent(Double.self, forKey: .releasedAtMs)
        commitCount = try c.decodeIfPresent(Int.self, forKey: .commitCount)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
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
    public let releaseMilestones: [LunaMainlineReleaseMilestone]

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
        recentMergedSummaries: [LunaMainlineMergedSummary] = [],
        releaseMilestones: [LunaMainlineReleaseMilestone] = []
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
        self.releaseMilestones = releaseMilestones
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawBranch = try c.decodeIfPresent(String.self, forKey: .branchName)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        branchName = (rawBranch?.isEmpty == false) ? rawBranch! : "main"
        repoId = try c.decodeIfPresent(String.self, forKey: .repoId)
        repoLabel = try c.decodeIfPresent(String.self, forKey: .repoLabel)
        latestSha = try c.decodeIfPresent(String.self, forKey: .latestSha)
        latestCommitSummary = try c.decodeIfPresent(String.self, forKey: .latestCommitSummary)
        latestCommitRaw = try c.decodeIfPresent(String.self, forKey: .latestCommitRaw)
        updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
        latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        unreleasedCommitCount = try c.decodeIfPresent(Int.self, forKey: .unreleasedCommitCount) ?? 0
        mergedUnreleasedFeatureCount = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleasedFeatureCount) ?? 0
        hasUncommittedChanges = try c.decodeIfPresent(Bool.self, forKey: .hasUncommittedChanges) ?? false
        hasConflict = try c.decodeIfPresent(Bool.self, forKey: .hasConflict) ?? false
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "stable"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        recentMergedSummaries = try c
            .decodeIfPresent([LunaMainlineMergedSummary].self, forKey: .recentMergedSummaries) ?? []
        releaseMilestones = (try? c.decodeIfPresent([LunaMainlineReleaseMilestone].self, forKey: .releaseMilestones)) ??
            []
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
        repoId = try c.decodeIfPresent(String.self, forKey: .repoId) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        defaultBranch = try c.decodeIfPresent(String.self, forKey: .defaultBranch) ?? "main"
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
        latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
        branchCount = try c.decodeIfPresent(Int.self, forKey: .branchCount) ?? 0
        mainline = try c.decodeIfPresent(LunaProjectMainline.self, forKey: .mainline)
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
        totalFeatures = try c.decodeIfPresent(Int.self, forKey: .totalFeatures) ?? 0
        activeFeatures = try c.decodeIfPresent(Int.self, forKey: .activeFeatures) ?? 0
        blockedCount = try c.decodeIfPresent(Int.self, forKey: .blockedCount) ?? 0
        waitingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .waitingDecisionCount) ?? 0
        developingBranchCount = try c.decodeIfPresent(Int.self, forKey: .developingBranchCount) ?? 0
        unmergedBranchCount = try c.decodeIfPresent(Int.self, forKey: .unmergedBranchCount) ?? 0
        mergedUnreleasedCount = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleasedCount) ?? 0
        releasedFeatureCount = try c.decodeIfPresent(Int.self, forKey: .releasedFeatureCount) ?? 0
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
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? id
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "active"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        latestReleaseBuild = try c.decodeIfPresent(String.self, forKey: .latestReleaseBuild)
        latestReleaseAtMs = try c.decodeIfPresent(Double.self, forKey: .latestReleaseAtMs)
        mainline = try c.decodeIfPresent(LunaProjectMainline.self, forKey: .mainline)
        activeWorktreeCount = try c.decodeIfPresent(Int.self, forKey: .activeWorktreeCount) ?? 0
        activeLocks = try c.decodeIfPresent([LunaProjectActiveLock].self, forKey: .activeLocks) ?? []
        repos = try c.decodeIfPresent([LunaProjectRepoSummary].self, forKey: .repos) ?? []
        rollup = try c.decodeIfPresent(LunaProjectRollup.self, forKey: .rollup) ?? LunaProjectRollup()
        features = try c.decodeIfPresent([LunaFeatureOverviewItem].self, forKey: .features) ?? []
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
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        conflict = try c.decodeIfPresent(Int.self, forKey: .conflict) ?? 0
        developing = try c.decodeIfPresent(Int.self, forKey: .developing) ?? 0
        readyToMerge = try c.decodeIfPresent(Int.self, forKey: .readyToMerge) ?? 0
        mergedUnreleased = try c.decodeIfPresent(Int.self, forKey: .mergedUnreleased) ?? 0
        released = try c.decodeIfPresent(Int.self, forKey: .released) ?? 0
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
        taskId = try c.decodeIfPresent(String.self, forKey: .taskId) ?? ""
        goal = try c.decodeIfPresent(String.self, forKey: .goal)
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel)
        detailUrl = try c.decodeIfPresent(String.self, forKey: .detailUrl)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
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
        repoId = try c.decodeIfPresent(String.self, forKey: .repoId) ?? ""
        repoLabel = try c.decodeIfPresent(String.self, forKey: .repoLabel) ?? ""
        branchName = try c.decodeIfPresent(String.self, forKey: .branchName) ?? ""
        branchDescription = try c.decodeIfPresent(String.self, forKey: .branchDescription)
        displayTitle = try c.decodeIfPresent(String.self, forKey: .displayTitle)
        titleSource = try c.decodeIfPresent(String.self, forKey: .titleSource)
        missingDescription = try c.decodeIfPresent(Bool.self, forKey: .missingDescription) ?? false
        worktreeActive = try c.decodeIfPresent(Bool.self, forKey: .worktreeActive) ?? false
        hasUncommittedChanges = try c.decodeIfPresent(Bool.self, forKey: .hasUncommittedChanges) ?? false
        hasConflict = try c.decodeIfPresent(Bool.self, forKey: .hasConflict) ?? false
        aheadCount = try c.decodeIfPresent(Int.self, forKey: .aheadCount) ?? 0
        behindCount = try c.decodeIfPresent(Int.self, forKey: .behindCount) ?? 0
        isMergedToMain = try c.decodeIfPresent(Bool.self, forKey: .isMergedToMain) ?? false
        isInLatestRelease = try c.decodeIfPresent(Bool.self, forKey: .isInLatestRelease) ?? false
        releaseBuild = try c.decodeIfPresent(String.self, forKey: .releaseBuild)
        mergeState = try c.decodeIfPresent(String.self, forKey: .mergeState) ?? "developing"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        ownerBotName = try c.decodeIfPresent(String.self, forKey: .ownerBotName)
        lastCommitSummary = try c.decodeIfPresent(String.self, forKey: .lastCommitSummary) ?? ""
        updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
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
        if worktreeActive, hasUncommittedChanges {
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
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "未命名功能"
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
        missingDescription = try c.decodeIfPresent(Bool.self, forKey: .missingDescription) ?? false
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "developing"
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel) ?? ""
        defaultCollapsed = try c.decodeIfPresent(Bool.self, forKey: .defaultCollapsed) ?? (status == "released")
        releaseBuild = try c.decodeIfPresent(String.self, forKey: .releaseBuild)
        branchSummary = try c
            .decodeIfPresent(LunaFeatureBranchSummary.self, forKey: .branchSummary) ?? LunaFeatureBranchSummary()
        blackboardTaskIds = try c.decodeIfPresent([String].self, forKey: .blackboardTaskIds) ?? []
        blackboards = try c.decodeIfPresent([LunaFeatureBlackboardRef].self, forKey: .blackboards) ?? []
        gitBranches = try c.decodeIfPresent([LunaGitBranchStatus].self, forKey: .gitBranches) ?? []
        updatedAtMs = try c.decodeIfPresent(Double.self, forKey: .updatedAtMs)
    }
}
