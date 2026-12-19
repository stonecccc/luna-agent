import Foundation
import LunaCore

extension LunaTaskMindmapBuilder {
    // MARK: - 三级「App 项目 → 功能 → 多 Git 状态」树构建器（后端未配置或 404 时无感降级）

    /// 将功能节点状态与多分支汇总格式化为「大白话 + 专业术语并存」Git/发版状态胶囊
    public static func formatFeatureGitCapsule(feature: LunaFeatureOverviewItem) -> (label: String, toneHex: String) {
        let bs = feature.branchSummary
        let conflictCount = max(
            bs.conflict,
            feature.gitBranches.filter { $0.hasConflict || $0.mergeState == "conflict" }.count
        )
        if conflictCount > 0 {
            let text = conflictCount > 1
                ? "\(conflictCount) 处改重·需拍板（Conflict）"
                : "改重了·需拍板（Conflict）"
            return (text, LunaGitMetroLaneKind.conflict.toneHex)
        }
        switch feature.status {
        case "blocked":
            return ("受阻待处理（Blocked）", LunaGitMetroLaneKind.conflict.toneHex)
        case "waiting_decision":
            return ("等你拍板（Decision）", "#FF9500")
        case "released":
            return formatReleasedFeatureCapsule(feature)
        case "merged_unreleased":
            let text = bs.total > 1
                ? "\(bs.mergedUnreleased)/\(bs.total) 已并入·待发版（Merged）"
                : "已并入·待发版（Merged）"
            return (text, LunaGitMetroLaneKind.mergedUnreleased.toneHex)
        case "ready_to_merge":
            let count = max(bs.readyToMerge, bs.total)
            let text = count > 1 ? "\(count) 条做好待并入（Ready）" : "做好待并入（Ready）"
            return (text, LunaGitMetroLaneKind.readyToMerge.toneHex)
        default:
            return formatDevelopingFeatureCapsule(feature)
        }
    }

    private static func formatReleasedFeatureCapsule(_ feature: LunaFeatureOverviewItem)
        -> (label: String, toneHex: String)
    {
        if let build = feature.releaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
            return ("已上线 Build \(build)（Released）", LunaGitMetroLaneKind.released.toneHex)
        }
        if !feature.statusLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("\(feature.statusLabel)（Released）", LunaGitMetroLaneKind.released.toneHex)
        }
        return ("已上线（Released）", LunaGitMetroLaneKind.released.toneHex)
    }

    private static func formatDevelopingFeatureCapsule(_ feature: LunaFeatureOverviewItem)
        -> (label: String, toneHex: String)
    {
        if let activeBranch = feature.gitBranches.first(where: { $0.mergeState == "developing" }) ?? feature.gitBranches
            .first,
           let shortRef = LunaGitMetroPresentation.compactBranchRef(activeBranch.branchName)
        {
            return ("正在施工（\(shortRef)）", LunaGitMetroLaneKind.developing.toneHex)
        }
        let devCount = max(
            feature.branchSummary.developing,
            feature.gitBranches.filter { $0.mergeState == "developing" }.count
        )
        if devCount > 0 {
            return ("\(devCount) 条正在施工（In Progress）", LunaGitMetroLaneKind.developing.toneHex)
        }
        let trimmed = feature.statusLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            trimmed.isEmpty ? "正在施工（In Progress）" : "\(trimmed)（In Progress）",
            LunaGitMetroLaneKind.developing.toneHex
        )
    }

    static func mapFeatureStatus(_ feature: LunaFeatureOverviewItem) -> LunaMindmapNodeStatus {
        if feature.branchSummary.conflict > 0 || feature.gitBranches
            .contains(where: { $0.hasConflict || $0.mergeState == "conflict" })
        {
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

    static func buildProjectOverviewTree(
        overview: LunaProjectsOverviewResponse,
        blackboards: [LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTree {
        let projects = overview.projects ?? []
        let bbLookup = Dictionary(
            uniqueKeysWithValues: blackboards.compactMap { bb -> (
                String,
                LunaCollabBlackboardDTO
            )? in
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
        let visibleBranches = onlyBlocked
            ? buildProjectOverviewBranches(
                projects: projects,
                bbLookup: bbLookup,
                onlyBlocked: true,
                now: now,
                calendar: calendar
            )
            : allBranches
        return assembleProjectOverviewTree(
            overview: overview,
            projects: projects,
            allFeatures: allBranches.flatMap(\.tasks),
            visibleBranches: visibleBranches,
            onlyBlocked: onlyBlocked
        )
    }

    private static func assembleProjectOverviewTree(
        overview: LunaProjectsOverviewResponse,
        projects: [LunaProjectOverviewItem],
        allFeatures: [LunaMindmapTaskNode],
        visibleBranches: [LunaMindmapBranch],
        onlyBlocked: Bool
    ) -> LunaMindmapTree {
        let blockedCount = allFeatures.filter(\.status.isBlockedGroup).count
        let inProgressCount = allFeatures.filter { $0.status == .working || $0.status == .todo }.count
        let completedCount = allFeatures.filter { $0.status == .done }.count
        let unmergedBranches = overview.summary?.unmergedBranchCount ?? projects
            .reduce(0) { $0 + $1.rollup.unmergedBranchCount }
        let activeWorktrees = overview.summary?.activeWorktreeCount ?? projects
            .reduce(0) { $0 + $1.activeWorktreeCount }

        return LunaMindmapTree(
            groupingMode: .byProject,
            onlyBlocked: onlyBlocked,
            rootTitle: onlyBlocked ? "等你拍板与受阻" : "项目总览",
            rootSummary: makeProjectOverviewSummary(
                projectCount: projects.count,
                blockedCount: blockedCount,
                inProgressCount: inProgressCount,
                completedCount: completedCount,
                unmergedBranches: unmergedBranches,
                onlyBlocked: onlyBlocked
            ),
            totalTaskCount: allFeatures.count,
            visibleTaskCount: visibleBranches.reduce(0) { $0 + $1.tasks.count },
            blockedCount: blockedCount,
            inProgressCount: inProgressCount,
            issuesCount: allFeatures.filter { $0.status == .issue }.count,
            completedCount: completedCount,
            branches: visibleBranches,
            isProjectOverviewActive: true,
            unmergedBranchCount: unmergedBranches,
            activeWorktreeCount: activeWorktrees
        )
    }

    private static func makeProjectOverviewSummary(
        projectCount: Int,
        blockedCount: Int,
        inProgressCount: Int,
        completedCount: Int,
        unmergedBranches: Int,
        onlyBlocked: Bool
    ) -> String {
        if projectCount == 0 { return "暂未配置研发项目" }
        if onlyBlocked {
            return blockedCount == 0 ? "当前没有需要拍板或有冲突的功能" : "\(blockedCount) 个功能需要你拍板或处理"
        }
        var parts = ["\(projectCount) 个项目"]
        if blockedCount > 0 { parts.append("\(blockedCount) 项待拍板") }
        if inProgressCount > 0 { parts.append("\(inProgressCount) 个活跃功能") }
        if unmergedBranches > 0 {
            parts.append("\(unmergedBranches) 条分支未合入")
        } else if completedCount > 0 {
            parts.append("已完成 \(completedCount)")
        }
        return parts.joined(separator: " · ")
    }

    static func buildProjectOverviewBranches(
        projects: [LunaProjectOverviewItem],
        bbLookup: [String: LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> [LunaMindmapBranch] {
        projects.compactMap { project in
            buildSingleProjectOverviewBranch(
                project: project,
                bbLookup: bbLookup,
                onlyBlocked: onlyBlocked,
                now: now,
                calendar: calendar
            )
        }
    }

    private static func buildProjectBranchFeatureNodes(
        project: LunaProjectOverviewItem,
        bbLookup: [String: LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> [LunaMindmapTaskNode] {
        let nodes = project.features.compactMap { feature -> LunaMindmapTaskNode? in
            let node = buildFeatureTaskNode(
                feature: feature,
                project: project,
                bbLookup: bbLookup,
                now: now,
                calendar: calendar
            )
            return (onlyBlocked && !node.status.isBlockedGroup) ? nil : node
        }
        return LunaGitMetroPresentation.sortedByMetroPriority(nodes)
    }

    private static func buildSingleProjectOverviewBranch(
        project: LunaProjectOverviewItem,
        bbLookup: [String: LunaCollabBlackboardDTO],
        onlyBlocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapBranch? {
        let featureNodes = buildProjectBranchFeatureNodes(
            project: project,
            bbLookup: bbLookup,
            onlyBlocked: onlyBlocked,
            now: now,
            calendar: calendar
        )
        if onlyBlocked, featureNodes.isEmpty { return nil }

        let doneCount = featureNodes.filter { $0.status == .done }.count
        let pendingCount = featureNodes.filter(\.status.isBlockedGroup).count
        let activeCount = featureNodes.count - doneCount - pendingCount
        let allDone = !featureNodes.isEmpty && doneCount == featureNodes.count
        let lockLabel = project.activeLocks.first?.label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = makeProjectBranchSubtitle(
            project: project, lockLabel: lockLabel, onlyBlocked: onlyBlocked,
            pendingCount: pendingCount, activeCount: activeCount, allDone: allDone
        )
        let kind = resolveProjectBranchKind(
            project: project,
            featureNodes: featureNodes,
            pendingCount: pendingCount,
            allDone: allDone
        )

        return LunaMindmapBranch(
            id: "proj-ov-\(project.id)",
            kind: kind,
            title: project.displayName,
            subtitle: subtitle,
            completedCount: doneCount,
            pendingDecisionCount: pendingCount,
            activeCount: max(activeCount, 0),
            defaultExpanded: onlyBlocked ? true : !allDone,
            tasks: featureNodes,
            projectIcon: project.icon,
            latestReleaseBuild: project.latestReleaseBuild ?? project.mainline?.latestReleaseBuild,
            projectStatusLabel: (lockLabel?
                .isEmpty == false ? lockLabel : (project.statusLabel.isEmpty ? nil : project.statusLabel)),
            activeWorktreeCount: project.activeWorktreeCount,
            unmergedBranchCount: project.rollup.unmergedBranchCount,
            repoCount: project.repos.count,
            isProjectOverviewBranch: true,
            mainline: project.mainline,
            repos: project.repos,
            projectNote: project.note
        )
    }

    private static func resolveProjectBranchKind(
        project: LunaProjectOverviewItem,
        featureNodes: [LunaMindmapTaskNode],
        pendingCount: Int,
        allDone: Bool
    ) -> LunaMindmapBranchKind {
        if pendingCount > 0 || project.status == "blocked" || project.status == "waiting_decision" { return .blocked }
        if allDone || (featureNodes.isEmpty && project.status == "released") { return .completed }
        return .project
    }

    private static func makeProjectBranchSubtitle(
        project: LunaProjectOverviewItem,
        lockLabel: String?,
        onlyBlocked: Bool,
        pendingCount: Int,
        activeCount: Int,
        allDone: Bool
    ) -> String {
        if let lockLabel, !lockLabel.isEmpty { return lockLabel }
        if onlyBlocked { return "\(pendingCount) 个功能等你拍板或处理" }
        var parts: [String] = []
        if let build = project.latestReleaseBuild, !build.isEmpty { parts.append("Build \(build)") }
        if pendingCount > 0 {
            parts.append("\(pendingCount) 待拍板")
        } else if activeCount > 0 {
            parts.append("\(activeCount) 活跃功能")
        } else if allDone {
            parts.append("全部已上线")
        }
        if project.rollup.unmergedBranchCount > 0 { parts.append("\(project.rollup.unmergedBranchCount) 分支未合") }
        if parts.isEmpty { return project.statusLabel.isEmpty ? "暂无活跃功能" : project.statusLabel }
        return parts.joined(separator: " · ")
    }

    static func buildFeatureTaskNode(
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
        let ownerName = resolveFeatureOwnerName(feature: feature, matchedBB: matchedBB)
        let plainSummary = resolveFeaturePlainSummary(feature: feature, capsuleLabel: capsule.label)
        let bbMembers = buildFeatureBlackboardMembers(featureId: feature.id, matchedBB: matchedBB)
        let updatedMs = feature.updatedAtMs ?? feature.gitBranches.compactMap(\.updatedAtMs).max() ?? project
            .latestReleaseAtMs ?? 0
        let bbDocCount = matchedBB?.toArtifactItems().count ?? 0
        let itemId = (primaryBBId?.isEmpty == false) ? "bb:\(primaryBBId!)" : "feature:\(feature.id)"

        return LunaMindmapTaskNode(
            id: "feat-\(feature.id)",
            itemId: itemId,
            groupId: "",
            threadId: "",
            botId: "",
            title: sanitizePlainLanguage(feature.title, fallback: feature.title, maxLength: 32),
            projectName: project.displayName,
            timeBucket: classifyTimeBucket(updatedAtMs: updatedMs, now: now, calendar: calendar),
            botName: ownerName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: ownerName),
            status: status,
            statusLabel: status.label,
            plainSummary: plainSummary,
            durationText: nil,
            actionLabel: feature.gitBranches.isEmpty ? status.actionLabel : "看 \(feature.gitBranches.count) 条分支",
            artifactCount: bbDocCount,
            hasBlackboard: (primaryBBId?.isEmpty == false) || !feature.blackboards.isEmpty,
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

    private static func resolveFeatureOwnerName(
        feature: LunaFeatureOverviewItem,
        matchedBB: LunaCollabBlackboardDTO?
    ) -> String {
        if let bbOwner = feature.blackboards.first?.owner?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bbOwner.isEmpty
        {
            return bbOwner
        }
        if let branchOwner = feature.gitBranches.compactMap(\.ownerBotName)
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        {
            return branchOwner
        }
        if let matchedOwner = matchedBB?.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !matchedOwner.isEmpty {
            return matchedOwner
        }
        return "研发推进"
    }

    private static func resolveFeaturePlainSummary(
        feature: LunaFeatureOverviewItem,
        capsuleLabel: String
    ) -> String {
        if let goal = feature.blackboards.first?.goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
            return sanitizePlainLanguage(goal, fallback: capsuleLabel, maxLength: 48)
        }
        if let latestCommit = feature.gitBranches.first?.lastCommitSummary
            .trimmingCharacters(in: .whitespacesAndNewlines), !latestCommit.isEmpty
        {
            return sanitizePlainLanguage(latestCommit, fallback: capsuleLabel, maxLength: 48)
        }
        if !feature.gitBranches.isEmpty {
            return "关联 \(feature.gitBranches.count) 条分支 · 点击展开查看合入与发版进展"
        }
        return capsuleLabel
    }

    private static func buildFeatureBlackboardMembers(
        featureId: String,
        matchedBB: LunaCollabBlackboardDTO?
    ) -> [LunaMindmapBlackboardMember] {
        (matchedBB?.steps ?? []).enumerated().map { idx, step in
            let name = step.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? step.owner! : "专员"
            let st = mapBlackboardStepStatus(step.status)
            let summary = sanitizePlainLanguage(
                step.summary ?? step.title ?? st.label,
                fallback: st.label,
                maxLength: 44
            )
            return LunaMindmapBlackboardMember(
                id: "f-bbm-\(featureId)-\(idx)",
                botName: name,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: name),
                status: st,
                statusLabel: st.label,
                summary: summary,
                isOrchestrator: false
            )
        }
    }

    private static func mapBlackboardStepStatus(_ raw: String?) -> LunaMindmapNodeStatus {
        switch (raw ?? "").lowercased() {
        case "done", "completed": .done
        case "blocked", "failed": .interrupted
        case "waiting_decision", "pending_approval": .decision
        case "running", "in_progress": .working
        default: .todo
        }
    }
}
