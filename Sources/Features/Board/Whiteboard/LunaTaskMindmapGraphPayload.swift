import Foundation
import LunaCore

private enum MindmapXYLayoutMetrics {
    static let rootX: Double = 40
    static let branchX: Double = 320
    static let taskX: Double = 620
    static let leafX: Double = 950
    static let rootHeight: Double = 104
    static let branchHeight: Double = 68
    static let taskHeight: Double = 108
    static let leafHeight: Double = 54
    static let leafGapY: Double = 14
    static let taskGapY: Double = 22
    static let branchGapY: Double = 36
}

private struct MindmapTaskLayout {
    let task: LunaMindmapTaskNode
    let showLeaves: Bool
    let height: Double
}

private struct MindmapBranchLayout {
    let branch: LunaMindmapBranch
    let isExpanded: Bool
    let taskLayouts: [MindmapTaskLayout]
    let height: Double
}

extension LunaTaskMindmapBuilder {
    // MARK: - 横向 xyflow 思维导图载荷（左根 → 右项目/时间枝干 → 任务/功能节点 → 分支/叶子下钻）

    public static func buildXYFlowPayload(
        tree: LunaMindmapTree,
        collapsedBranchIds: Set<String>,
        expandedFeatureIds: Set<String> = [],
        isDark: Bool,
        showMiniMap: Bool
    ) -> LunaMindmapGraphPayload {
        let branchLayouts = computeBranchLayouts(
            branches: tree.branches,
            collapsedBranchIds: collapsedBranchIds,
            expandedFeatureIds: expandedFeatureIds
        )
        let totalHeight = max(
            MindmapXYLayoutMetrics.rootHeight,
            branchLayouts.reduce(0.0) { $0 + $1.height }
                + Double(max(0, branchLayouts.count - 1)) * MindmapXYLayoutMetrics.branchGapY
        )

        var nodes: [[String: Any]] = [makeRootXYNode(tree: tree, totalHeight: totalHeight)]
        var edges: [[String: Any]] = []
        var cursorY = 40.0

        for bl in branchLayouts {
            appendBranchSubtree(
                bl,
                cursorY: cursorY,
                expandedFeatureIds: expandedFeatureIds,
                isDark: isDark,
                nodes: &nodes,
                edges: &edges
            )
            cursorY += bl.height + MindmapXYLayoutMetrics.branchGapY
        }

        let payload: [String: Any] = [
            "nodes": nodes,
            "edges": edges,
            "theme": isDark ? "dark" : "light",
            "showMiniMap": showMiniMap,
            "mode": "mindmap",
        ]
        return LunaMindmapGraphPayload(payload: payload, nodeCount: nodes.count, edgeCount: edges.count)
    }

    private static func computeBranchLayouts(
        branches: [LunaMindmapBranch],
        collapsedBranchIds: Set<String>,
        expandedFeatureIds: Set<String>
    ) -> [MindmapBranchLayout] {
        branches.map { branch in
            let isExpanded = !collapsedBranchIds.contains(branch.id)
            let effectiveBranchHeight = branch.mainline != nil ? 124.0 : MindmapXYLayoutMetrics.branchHeight
            guard isExpanded, !branch.tasks.isEmpty else {
                return MindmapBranchLayout(
                    branch: branch,
                    isExpanded: false,
                    taskLayouts: [],
                    height: effectiveBranchHeight
                )
            }
            let tLayouts = branch.tasks.map { computeTaskLayout($0, expandedFeatureIds: expandedFeatureIds) }
            let tasksTotalH = tLayouts.reduce(0.0) { $0 + $1.height }
                + Double(max(0, tLayouts.count - 1)) * MindmapXYLayoutMetrics.taskGapY
            return MindmapBranchLayout(
                branch: branch,
                isExpanded: true,
                taskLayouts: tLayouts,
                height: max(effectiveBranchHeight, tasksTotalH)
            )
        }
    }

    private static func computeTaskLayout(
        _ task: LunaMindmapTaskNode,
        expandedFeatureIds: Set<String>
    ) -> MindmapTaskLayout {
        let showGitBranches = task.isProjectFeatureNode && !task.gitBranches.isEmpty && expandedFeatureIds
            .contains(task.id)
        let showLeaves = showGitBranches || (!task.isProjectFeatureNode && task.leaves.count >= 2)
        let visibleCount = showGitBranches ? min(task.gitBranches.count, 8) :
            (showLeaves ? min(task.leaves.count, 4) : 0)
        let leavesTotalH = visibleCount > 0
            ? Double(visibleCount) * MindmapXYLayoutMetrics.leafHeight
            + Double(max(0, visibleCount - 1)) * MindmapXYLayoutMetrics.leafGapY
            : 0
        let baseTaskH = task
            .isProjectFeatureNode ? max(MindmapXYLayoutMetrics.taskHeight, 122.0) : MindmapXYLayoutMetrics.taskHeight
        return MindmapTaskLayout(task: task, showLeaves: showLeaves, height: max(baseTaskH, leavesTotalH))
    }

    private static func makeRootXYNode(tree: LunaMindmapTree, totalHeight: Double) -> [String: Any] {
        let rootY = 40.0 + (totalHeight - MindmapXYLayoutMetrics.rootHeight) / 2.0
        return [
            "id": "mm-root",
            "type": "mindmapRoot",
            "position": ["x": MindmapXYLayoutMetrics.rootX, "y": rootY],
            "data": [
                "title": tree.rootTitle,
                "summary": tree.rootSummary,
                "totalCount": tree.totalTaskCount,
                "blockedCount": tree.blockedCount,
                "branchKey": "root",
            ],
        ]
    }

    private static func appendBranchSubtree(
        _ bl: MindmapBranchLayout,
        cursorY: Double,
        expandedFeatureIds: Set<String>,
        isDark: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let branch = bl.branch
        let branchId = "mm-\(branch.id)"
        let effectiveBranchHeight = branch.mainline != nil ? 124.0 : MindmapXYLayoutMetrics.branchHeight
        let branchY = cursorY + (bl.height - effectiveBranchHeight) / 2.0
        nodes.append(makeBranchXYNode(branch: branch, branchId: branchId, branchY: branchY, isExpanded: bl.isExpanded))
        edges.append([
            "id": "e-mm-root-\(branchId)",
            "source": "mm-root",
            "target": branchId,
            "type": "default",
            "animated": branch.pendingDecisionCount > 0,
            "data": ["branchKey": branch.id],
            "style": [
                "stroke": branch.kind.toneHex,
                "strokeWidth": branch.pendingDecisionCount > 0 ? 2.6 : 2.0,
            ],
        ])

        guard bl.isExpanded else { return }
        var taskCursorY = cursorY
        for tl in bl.taskLayouts {
            appendTaskSubtree(
                tl,
                branch: branch,
                branchId: branchId,
                taskCursorY: taskCursorY,
                expandedFeatureIds: expandedFeatureIds,
                isDark: isDark,
                nodes: &nodes,
                edges: &edges
            )
            taskCursorY += tl.height + MindmapXYLayoutMetrics.taskGapY
        }
    }

    private static func makeBranchXYNode(
        branch: LunaMindmapBranch,
        branchId: String,
        branchY: Double,
        isExpanded: Bool
    ) -> [String: Any] {
        let ml = branch.mainline
        let mlSummary = ml?.plainLatestSummary.map { sanitizePlainLanguage($0, fallback: $0, maxLength: 36) } ?? ""
        let mlUnreleasedCount = (ml?.mergedUnreleasedFeatureCount ?? 0) > 0
            ? (ml?.mergedUnreleasedFeatureCount ?? 0)
            : (ml?.unreleasedCommitCount ?? 0)
        return [
            "id": branchId,
            "type": "mindmapBranch",
            "position": ["x": MindmapXYLayoutMetrics.branchX, "y": branchY],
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
                "expanded": isExpanded,
                "toneHex": branch.kind.toneHex,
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
                "mainlineUpdatedText": ml?.relativeUpdatedText() ?? "",
                "mainlineStatusLabel": ml?.plainStatusLabel ?? "",
                "mainlineStatusToneHex": ml?.statusToneHex ?? "#34C759",
                "mainlineUnreleasedCount": mlUnreleasedCount,
                "mainlineUnreleasedText": ml?.unreleasedSummaryText ?? "",
            ],
        ]
    }

    private static func appendTaskSubtree(
        _ tl: MindmapTaskLayout,
        branch: LunaMindmapBranch,
        branchId: String,
        taskCursorY: Double,
        expandedFeatureIds: Set<String>,
        isDark: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let task = tl.task
        let taskNodeId = "mm-task-\(task.id)"
        let taskY = taskCursorY + (tl.height - MindmapXYLayoutMetrics.taskHeight) / 2.0
        let isFeatureExpanded = task.isProjectFeatureNode && expandedFeatureIds.contains(task.id)
        nodes.append(makeTaskXYNode(
            task: task,
            taskNodeId: taskNodeId,
            taskY: taskY,
            branchId: branch.id,
            isFeatureExpanded: isFeatureExpanded
        ))
        edges.append([
            "id": "e-\(branchId)-\(taskNodeId)",
            "source": branchId,
            "target": taskNodeId,
            "type": "default",
            "animated": task.status == .working || task.status.isBlockedGroup,
            "data": ["branchKey": branch.id],
            "style": [
                "stroke": task.status.accentHex,
                "strokeWidth": task.status.isBlockedGroup ? 2.2 : 1.6,
            ],
        ])
        guard tl.showLeaves else { return }
        if task.isProjectFeatureNode, !task.gitBranches.isEmpty {
            appendGitBranchLeaves(
                task: task,
                taskNodeId: taskNodeId,
                branchId: branch.id,
                taskCursorY: taskCursorY,
                layoutHeight: tl.height,
                nodes: &nodes,
                edges: &edges
            )
        } else {
            appendStandardLeaves(
                task: task,
                taskNodeId: taskNodeId,
                branchId: branch.id,
                taskCursorY: taskCursorY,
                layoutHeight: tl.height,
                isDark: isDark,
                nodes: &nodes,
                edges: &edges
            )
        }
    }

    private static func makeTaskXYNode(
        task: LunaMindmapTaskNode,
        taskNodeId: String,
        taskY: Double,
        branchId: String,
        isFeatureExpanded: Bool
    ) -> [String: Any] {
        [
            "id": taskNodeId,
            "type": "mindmapTask",
            "position": ["x": MindmapXYLayoutMetrics.taskX, "y": taskY],
            "data": [
                "nodeId": task.id,
                "itemId": task.itemId,
                "groupId": task.groupId,
                "threadId": task.threadId,
                "botId": task.botId,
                "branchKey": branchId,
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
                "missingDescription": task.missingDescription,
            ],
        ]
    }

    private static func appendGitBranchLeaves(
        task: LunaMindmapTaskNode,
        taskNodeId: String,
        branchId: String,
        taskCursorY: Double,
        layoutHeight: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let visibleBranches = Array(task.gitBranches.prefix(8))
        let leavesTotalH = Double(visibleBranches.count) * MindmapXYLayoutMetrics.leafHeight
            + Double(max(0, visibleBranches.count - 1)) * MindmapXYLayoutMetrics.leafGapY
        var leafCursorY = taskCursorY + max(0, (layoutHeight - leavesTotalH) / 2.0)

        for gb in visibleBranches {
            let leafNodeId = "mm-git-\(task.id)-\(gb.id)"
            let prefixRepo = gb.repoLabel.isEmpty ? "" : "[\(gb.repoLabel)] "
            let wtSuffix = gb.worktreeActive ? " · 活跃副本" : ""
            let branchTitle = sanitizePlainLanguage(
                gb.resolvedDisplayTitle,
                fallback: gb.resolvedDisplayTitle,
                maxLength: 32
            )
            let displayText = "\(prefixRepo)\(branchTitle) · \(gb.plainStatusLabel)\(wtSuffix)"
            nodes.append([
                "id": leafNodeId,
                "type": "mindmapLeaf",
                "position": ["x": MindmapXYLayoutMetrics.leafX, "y": leafCursorY],
                "data": [
                    "nodeId": task.id,
                    "itemId": task.itemId,
                    "groupId": task.groupId,
                    "branchKey": branchId,
                    "botName": gb.ownerBotName ?? "",
                    "botInitial": LunaTaskNetworkGraphBuilder.botInitial(for: gb.ownerBotName ?? "支"),
                    "avatarColor": gb.mergeStateToneHex,
                    "text": displayText,
                    "status": gb.mergeState,
                    "durationText": "",
                    "accentHex": gb.mergeStateToneHex,
                    "missingDescription": gb.missingDescription,
                ],
            ])
            edges.append([
                "id": "e-\(taskNodeId)-\(leafNodeId)",
                "source": taskNodeId,
                "target": leafNodeId,
                "type": "default",
                "animated": gb.mergeState == "developing" || gb.hasConflict,
                "data": ["branchKey": branchId],
                "style": ["stroke": gb.mergeStateToneHex, "strokeWidth": gb.hasConflict ? 2.0 : 1.4],
            ])
            leafCursorY += MindmapXYLayoutMetrics.leafHeight + MindmapXYLayoutMetrics.leafGapY
        }
    }

    private static func appendStandardLeaves(
        task: LunaMindmapTaskNode,
        taskNodeId: String,
        branchId: String,
        taskCursorY: Double,
        layoutHeight: Double,
        isDark: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let visibleLeaves = Array(task.leaves.prefix(4))
        let leavesTotalH = Double(visibleLeaves.count) * MindmapXYLayoutMetrics.leafHeight
            + Double(max(0, visibleLeaves.count - 1)) * MindmapXYLayoutMetrics.leafGapY
        var leafCursorY = taskCursorY + max(0, (layoutHeight - leavesTotalH) / 2.0)

        for leaf in visibleLeaves {
            let leafNodeId = "mm-leaf-\(leaf.id)"
            nodes.append([
                "id": leafNodeId,
                "type": "mindmapLeaf",
                "position": ["x": MindmapXYLayoutMetrics.leafX, "y": leafCursorY],
                "data": [
                    "itemId": leaf.itemId,
                    "groupId": leaf.groupId,
                    "branchKey": branchId,
                    "botName": leaf.botName,
                    "botInitial": leaf.botInitial,
                    "avatarColor": leaf.avatarColorHex,
                    "text": leaf.text,
                    "status": leaf.status.rawValue,
                    "durationText": leaf.durationText ?? "",
                    "accentHex": leaf.status.accentHex,
                ],
            ])
            edges.append([
                "id": "e-\(taskNodeId)-\(leafNodeId)",
                "source": taskNodeId,
                "target": leafNodeId,
                "type": "default",
                "animated": leaf.status == .working || leaf.status.isBlockedGroup,
                "data": ["branchKey": branchId],
                "style": ["stroke": isDark ? "#52525B" : "#C7C7CC", "strokeWidth": 1.3],
            ])
            leafCursorY += MindmapXYLayoutMetrics.leafHeight + MindmapXYLayoutMetrics.leafGapY
        }
    }
}
