import Foundation
import LunaCore

// MARK: - Mac / iPad 横向全景画布 · Git 地铁轨道图载荷构建器（正式版主干道 + 平行施工支路 + 弧线/虚线并回 + 红灯断线置顶）

private enum MetroXYMetrics {
    static let rootX: Double = 36
    static let projectX: Double = 300
    static let mainlineAnchorX: Double = 600
    static let branchCardX: Double = 600
    static let mergeStationX: Double = 940
    static let leafX: Double = 940
    static let rootHeight: Double = 104
    static let projectHeight: Double = 128
    static let mainlineHeight: Double = 112
    static let taskHeight: Double = 118
    static let releasedSummaryHeight: Double = 86
    static let leafHeight: Double = 54
    static let rowGapY: Double = 22
    static let leafGapY: Double = 12
    static let projectGapY: Double = 46
}

private struct MetroProjectBand {
    let branch: LunaMindmapBranch
    let isExpanded: Bool
    let activeTasks: [LunaMindmapTaskNode]
    let releasedTasks: [LunaMindmapTaskNode]
    let showReleasedDetails: Bool
    let hasMergeStation: Bool
    let height: Double
}

extension LunaTaskMindmapBuilder {
    /// 为研发项目总览构建「横向地铁轨道图」XYFlow 载荷
    static func buildMetroXYFlowPayload(
        tree: LunaMindmapTree,
        collapsedBranchIds: Set<String>,
        expandedFeatureIds: Set<String>,
        isDark: Bool,
        showMiniMap: Bool
    ) -> LunaMindmapGraphPayload {
        let bands = tree.branches.map {
            computeMetroBand(branch: $0, collapsedBranchIds: collapsedBranchIds, expandedFeatureIds: expandedFeatureIds)
        }
        let totalHeight = max(
            MetroXYMetrics.rootHeight,
            bands.reduce(0.0) { $0 + $1.height }
                + Double(max(0, bands.count - 1)) * MetroXYMetrics.projectGapY
        )

        var nodes: [[String: Any]] = [makeMetroRootNode(tree: tree, totalHeight: totalHeight)]
        var edges: [[String: Any]] = []
        var cursorY = 40.0

        for band in bands {
            appendMetroProjectBand(
                band,
                bandTopY: cursorY,
                expandedFeatureIds: expandedFeatureIds,
                isDark: isDark,
                nodes: &nodes,
                edges: &edges
            )
            cursorY += band.height + MetroXYMetrics.projectGapY
        }

        let payload: [String: Any] = [
            "nodes": nodes,
            "edges": edges,
            "theme": isDark ? "dark" : "light",
            "showMiniMap": showMiniMap,
            "mode": "metro",
        ]
        return LunaMindmapGraphPayload(payload: payload, nodeCount: nodes.count, edgeCount: edges.count)
    }

    private static func computeMetroBand(
        branch: LunaMindmapBranch,
        collapsedBranchIds: Set<String>,
        expandedFeatureIds: Set<String>
    ) -> MetroProjectBand {
        let isExpanded = !collapsedBranchIds.contains(branch.id)
        let sorted = LunaGitMetroPresentation.sortedByMetroPriority(branch.tasks)
        let activeTasks = sorted.filter { LunaGitMetroPresentation.lane(for: $0) != .released }
        let releasedTasks = sorted.filter { LunaGitMetroPresentation.lane(for: $0) == .released }
        let showReleased = expandedFeatureIds.contains("metro-released-\(branch.id)")
        let hasMergeStation = activeTasks.contains {
            let lane = LunaGitMetroPresentation.lane(for: $0)
            return lane == .conflict || lane == .readyToMerge || lane == .mergedUnreleased
        } || (branch.mainline?.unreleasedSummaryText != nil)

        guard isExpanded else {
            return MetroProjectBand(
                branch: branch, isExpanded: false, activeTasks: [], releasedTasks: releasedTasks,
                showReleasedDetails: false, hasMergeStation: false, height: MetroXYMetrics.projectHeight
            )
        }

        var rowsHeight = MetroXYMetrics.mainlineHeight
        for task in activeTasks {
            rowsHeight += MetroXYMetrics.rowGapY + metroTaskRowHeight(
                task: task,
                expandedFeatureIds: expandedFeatureIds
            )
        }
        if !releasedTasks.isEmpty {
            rowsHeight += MetroXYMetrics.rowGapY + MetroXYMetrics.releasedSummaryHeight
            if showReleased {
                rowsHeight += Double(min(releasedTasks.count, 6)) *
                    (MetroXYMetrics.leafHeight + MetroXYMetrics.leafGapY)
            }
        }
        return MetroProjectBand(
            branch: branch, isExpanded: true, activeTasks: activeTasks, releasedTasks: releasedTasks,
            showReleasedDetails: showReleased, hasMergeStation: hasMergeStation,
            height: max(MetroXYMetrics.projectHeight, rowsHeight)
        )
    }

    private static func metroTaskRowHeight(task: LunaMindmapTaskNode, expandedFeatureIds: Set<String>) -> Double {
        guard task.gitBranches.count > 1, expandedFeatureIds.contains(task.id) else { return MetroXYMetrics.taskHeight }
        let count = min(task.gitBranches.count, 6)
        let leavesH = Double(count) * MetroXYMetrics.leafHeight + Double(max(0, count - 1)) * MetroXYMetrics.leafGapY
        return max(MetroXYMetrics.taskHeight, leavesH)
    }

    private static func makeMetroRootNode(tree: LunaMindmapTree, totalHeight: Double) -> [String: Any] {
        let rootY = 40.0 + (totalHeight - MetroXYMetrics.rootHeight) / 2.0
        return [
            "id": "mm-root",
            "type": "mindmapRoot",
            "position": ["x": MetroXYMetrics.rootX, "y": rootY],
            "data": [
                "title": tree.rootTitle, "summary": tree.rootSummary,
                "totalCount": tree.totalTaskCount, "blockedCount": tree.blockedCount, "branchKey": "root",
            ],
        ]
    }

    private static func appendMetroProjectBand(
        _ band: MetroProjectBand,
        bandTopY: Double,
        expandedFeatureIds: Set<String>,
        isDark: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let branch = band.branch
        let projectNodeId = "mm-\(branch.id)"
        let mlPres = LunaGitMetroPresentation.mainlinePresentation(for: branch.mainline)

        nodes.append(makeMetroProjectNode(
            branch: branch,
            nodeId: projectNodeId,
            y: bandTopY,
            isExpanded: band.isExpanded,
            mlPres: mlPres
        ))
        edges.append(makeMetroEdge(
            id: "e-mm-root-\(projectNodeId)", source: "mm-root", target: projectNodeId,
            branchKey: branch.id, stroke: branch.kind.toneHex,
            width: branch.pendingDecisionCount > 0 ? 2.6 : 2.0, animated: branch.pendingDecisionCount > 0
        ))
        guard band.isExpanded else { return }

        let mergeTargetId = appendMetroMainlineSpine(
            band: band, projectNodeId: projectNodeId, y: bandTopY, mlPres: mlPres, nodes: &nodes, edges: &edges
        )

        var rowY = bandTopY + MetroXYMetrics.mainlineHeight + MetroXYMetrics.rowGapY
        for task in band.activeTasks {
            let rowH = metroTaskRowHeight(task: task, expandedFeatureIds: expandedFeatureIds)
            appendMetroBranchTask(
                task: task, branch: branch, sourceMainlineId: projectNodeId, mergeStationId: mergeTargetId,
                rowY: rowY, rowHeight: rowH, expandedFeatureIds: expandedFeatureIds, isDark: isDark,
                nodes: &nodes, edges: &edges
            )
            rowY += rowH + MetroXYMetrics.rowGapY
        }
        if !band.releasedTasks.isEmpty {
            appendMetroReleasedMilestone(
                branch: branch, sourceId: projectNodeId, releasedTasks: band.releasedTasks,
                showDetails: band.showReleasedDetails, rowY: rowY, nodes: &nodes, edges: &edges
            )
        }
    }

    private static func appendMetroMainlineSpine(
        band: MetroProjectBand,
        projectNodeId: String,
        y: Double,
        mlPres: LunaGitMetroMainlinePresentation,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) -> String {
        let branch = band.branch
        let mainlineNodeId = "mm-task-\(branch.mainlineNodeId)"
        nodes.append(makeMetroMainlineAnchorNode(branch: branch, nodeId: mainlineNodeId, y: y, presentation: mlPres))
        edges.append(makeMetroEdge(
            id: "e-spine-\(projectNodeId)-\(mainlineNodeId)", source: projectNodeId, target: mainlineNodeId,
            branchKey: branch.id, stroke: mlPres.toneHex, width: 3.5, animated: false, type: "straight"
        ))
        guard band.hasMergeStation else { return mainlineNodeId }
        let mergeStationId = "mm-metro-merge-\(branch.id)"
        nodes.append(makeMetroMergeStationNode(
            branch: branch, nodeId: mergeStationId, y: y, presentation: mlPres, activeTasks: band.activeTasks
        ))
        edges.append(makeMetroEdge(
            id: "e-spine-\(mainlineNodeId)-\(mergeStationId)", source: mainlineNodeId, target: mergeStationId,
            branchKey: branch.id, stroke: mlPres.toneHex, width: 3.5, animated: false, type: "straight"
        ))
        return mergeStationId
    }

    private static func makeMetroEdge(
        id: String,
        source: String,
        target: String,
        branchKey: String,
        stroke: String,
        width: Double,
        animated: Bool,
        type: String = "smoothstep",
        dash: String? = nil
    ) -> [String: Any] {
        var style: [String: Any] = ["stroke": stroke, "strokeWidth": width]
        if let dash { style["strokeDasharray"] = dash }
        return [
            "id": id, "source": source, "target": target, "type": type, "animated": animated,
            "data": ["branchKey": branchKey], "style": style,
        ]
    }

    private static func makeMetroProjectNode(
        branch: LunaMindmapBranch,
        nodeId: String,
        y: Double,
        isExpanded: Bool,
        mlPres: LunaGitMetroMainlinePresentation
    ) -> [String: Any] {
        let ml = branch.mainline
        let mlSummary = ml?.plainLatestSummary.map { sanitizePlainLanguage($0, fallback: $0, maxLength: 34) } ?? ""
        let mlUnreleased = (ml?.mergedUnreleasedFeatureCount ?? 0) > 0
            ? (ml?.mergedUnreleasedFeatureCount ?? 0) : (ml?.unreleasedCommitCount ?? 0)
        return [
            "id": nodeId, "type": "mindmapBranch", "position": ["x": MetroXYMetrics.projectX, "y": y],
            "data": [
                "branchId": branch.id, "branchKey": branch.id, "kind": branch.kind.rawValue,
                "title": branch.title, "subtitle": branch.subtitle, "progressText": branch.progressText,
                "completedCount": branch.completedCount, "pendingDecisionCount": branch.pendingDecisionCount,
                "count": branch.count, "expanded": isExpanded, "toneHex": branch.kind.toneHex,
                "latestReleaseBuild": branch.latestReleaseBuild ?? "",
                "projectStatusLabel": branch.projectStatusLabel ?? "",
                "unmergedBranchCount": branch.unmergedBranchCount, "activeWorktreeCount": branch.activeWorktreeCount,
                "repoCount": branch.repoCount, "isProjectOverviewBranch": true, "hasMainline": ml != nil,
                "mainlineBranchName": ml?.branchName ?? "main", "mainlineBilingualTitle": mlPres.bilingualTitle,
                "mainlineBuild": ml?.latestReleaseBuild ?? "", "mainlineSummary": mlSummary,
                "mainlineUpdatedText": ml?.relativeUpdatedText() ?? "",
                "mainlineStatusLabel": mlPres.bilingualStatusLabel,
                "mainlineStatusToneHex": mlPres.toneHex, "mainlineUnreleasedCount": mlUnreleased,
                "mainlineUnreleasedText": ml?.unreleasedSummaryText ?? "",
            ],
        ]
    }

    private static func makeMetroMainlineAnchorNode(
        branch: LunaMindmapBranch,
        nodeId: String,
        y: Double,
        presentation: LunaGitMetroMainlinePresentation
    ) -> [String: Any] {
        let primary = branch.mainline ?? branch.mainlineRepos.first?.mainline
        let summary = primary?.plainLatestSummary.map {
            sanitizePlainLanguage($0, fallback: $0, maxLength: 42)
        } ?? "正式版稳定底稿，支路改动不会直接污染主线"
        let title = presentation.buildBadge.map { "\(presentation.bilingualTitle) · \($0)" } ?? presentation
            .bilingualTitle
        let repoLabel = branch.mainlineRepos.count > 1 ? "\(branch.mainlineRepos.count) 个仓库主干" : "主干道（Mainline）"
        return [
            "id": nodeId, "type": "mindmapTask", "position": ["x": MetroXYMetrics.mainlineAnchorX, "y": y],
            "data": [
                "nodeId": branch.mainlineNodeId, "itemId": "mainline:\(branch.mainlineNodeId)",
                "groupId": "", "threadId": "", "botId": "", "branchKey": branch.id,
                "title": title, "projectName": branch.title, "botName": repoLabel, "botInitial": "主",
                "avatarColor": presentation.toneHex, "status": presentation.hasConflict ? "interrupted" : "done",
                "statusLabel": presentation.bilingualStatusLabel, "summary": summary,
                "durationText": primary?.relativeUpdatedText() ?? "", "actionLabel": "正式版主干",
                "artifactCount": 0, "hasBlackboard": false, "specialistCount": 1, "isMultiBotCollab": false,
                "accentHex": presentation.toneHex, "gitStatusLabel": presentation.bilingualStatusLabel,
                "gitStatusToneHex": presentation.toneHex, "gitBranchCount": 0, "branchesExpanded": false,
                "isProjectFeatureNode": true, "isMetroMainline": true, "missingDescription": false,
            ],
        ]
    }

    private static func makeMetroMergeStationNode(
        branch: LunaMindmapBranch,
        nodeId: String,
        y: Double,
        presentation: LunaGitMetroMainlinePresentation,
        activeTasks: [LunaMindmapTaskNode]
    ) -> [String: Any] {
        let conflictCount = activeTasks.filter { LunaGitMetroPresentation.lane(for: $0) == .conflict }.count
        let readyCount = activeTasks.filter { LunaGitMetroPresentation.lane(for: $0) == .readyToMerge }.count
        let mergedCount = activeTasks.filter { LunaGitMetroPresentation.lane(for: $0) == .mergedUnreleased }.count

        let title: String
        let statusLabel: String
        let toneHex: String
        if conflictCount > 0 {
            title = "并道检查口（Merge Gate）"
            statusLabel = "\(conflictCount) 处撞车待拍板（Conflict）"
            toneHex = LunaGitMetroLaneKind.conflict.toneHex
        } else if mergedCount > 0 || presentation.unreleasedText != nil {
            title = "已并入 · 待发版（Next Release）"
            statusLabel = presentation.unreleasedText.map { "\($0)（Merged）" } ?? "已并入待发版（Merged）"
            toneHex = LunaGitMetroLaneKind.mergedUnreleased.toneHex
        } else {
            title = "等待并入主线（Merge Queue）"
            statusLabel = readyCount > 0 ? "\(readyCount) 项做好待并入（Ready）" : "主线畅通（Clear）"
            toneHex = LunaGitMetroLaneKind.readyToMerge.toneHex
        }

        return [
            "id": nodeId, "type": "mindmapLeaf", "position": ["x": MetroXYMetrics.mergeStationX, "y": y + 22],
            "data": [
                "nodeId": branch.mainlineNodeId, "itemId": "mainline:\(branch.mainlineNodeId)",
                "groupId": "", "branchKey": branch.id, "text": "\(title) · \(statusLabel)",
                "status": conflictCount > 0 ? "interrupted" : "working",
                "accentHex": toneHex, "isMetroStation": true, "missingDescription": false,
            ],
        ]
    }

    private static func appendMetroBranchTask(
        task: LunaMindmapTaskNode,
        branch: LunaMindmapBranch,
        sourceMainlineId: String,
        mergeStationId: String,
        rowY: Double,
        rowHeight: Double,
        expandedFeatureIds: Set<String>,
        isDark: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let badge = LunaGitMetroPresentation.cardBadge(for: task)
        let taskNodeId = "mm-task-\(task.id)"
        let isExpanded = task.gitBranches.count > 1 && expandedFeatureIds.contains(task.id)

        nodes.append(makeMetroBranchTaskNode(
            task: task, badge: badge, taskNodeId: taskNodeId, branchId: branch.id, rowY: rowY, isExpanded: isExpanded
        ))
        edges.append(makeMetroEdge(
            id: "e-fork-\(sourceMainlineId)-\(taskNodeId)", source: sourceMainlineId, target: taskNodeId,
            branchKey: branch.id, stroke: badge.toneHex, width: badge.lane == .conflict ? 2.5 : 2.0,
            animated: badge.lane == .developing || badge.lane == .conflict,
            dash: badge.lane == .conflict ? "6 4" : nil
        ))
        if let mergeEdge = makeMetroMergeEdge(
            badge: badge, taskNodeId: taskNodeId, mergeStationId: mergeStationId, branchId: branch.id, isDark: isDark
        ) {
            edges.append(mergeEdge)
        }
        if isExpanded {
            appendMetroExpandedBranchLeaves(
                task: task, taskNodeId: taskNodeId, branchId: branch.id,
                rowY: rowY, rowHeight: rowHeight, nodes: &nodes, edges: &edges
            )
        }
    }

    private static func makeMetroBranchTaskNode(
        task: LunaMindmapTaskNode,
        badge: LunaGitMetroCardBadge,
        taskNodeId: String,
        branchId: String,
        rowY: Double,
        isExpanded: Bool
    ) -> [String: Any] {
        [
            "id": taskNodeId, "type": "mindmapTask", "position": ["x": MetroXYMetrics.branchCardX, "y": rowY],
            "data": [
                "nodeId": task.id, "itemId": task.itemId, "groupId": task.groupId,
                "threadId": task.threadId, "botId": task.botId, "branchKey": branchId,
                "title": task.title, "projectName": task.projectName, "botName": task.botName,
                "botInitial": task.botInitial, "avatarColor": badge.toneHex, "status": task.status.rawValue,
                "statusLabel": badge.bilingualStatusLabel, "summary": task.plainSummary,
                "durationText": task.durationText ?? "", "actionLabel": badge.primaryActionLabel ?? "看详情",
                "artifactCount": task.artifactCount, "hasBlackboard": task.hasBlackboard,
                "blackboardTaskId": task.blackboardTaskId ?? "", "blackboardDocCount": task.blackboardDocCount,
                "specialistCount": task.specialistCount, "isMultiBotCollab": task.isMultiBotCollab,
                "accentHex": badge.toneHex, "gitStatusLabel": badge.bilingualStatusLabel,
                "gitStatusToneHex": badge.toneHex, "gitBranchRef": badge.gitBranchRef ?? "",
                "behindNotice": badge.behindNoticeLabel ?? "", "metroLane": badge.lane.rawValue,
                "isMetroConflict": badge.lane == .conflict, "gitBranchCount": task.gitBranches.count,
                "branchesExpanded": isExpanded, "isProjectFeatureNode": true,
                "missingDescription": task.missingDescription,
            ],
        ]
    }

    private static func makeMetroMergeEdge(
        badge: LunaGitMetroCardBadge,
        taskNodeId: String,
        mergeStationId: String,
        branchId: String,
        isDark: Bool
    ) -> [String: Any]? {
        let edgeLabel: String
        let dash: String?
        switch badge.lane {
        case .conflict:
            edgeLabel = "✕ 并道撞车（Conflict）"
            dash = "5 5"
        case .readyToMerge:
            edgeLabel = "→ 准备并入（Merge）"
            dash = "6 4"
        case .mergedUnreleased:
            edgeLabel = "✓ 已并入（Merged）"
            dash = nil
        default:
            return nil
        }
        var style: [String: Any] = ["stroke": badge.toneHex, "strokeWidth": badge.lane == .conflict ? 2.5 : 2.0]
        if let dash { style["strokeDasharray"] = dash }
        return [
            "id": "e-merge-\(taskNodeId)-\(mergeStationId)", "source": taskNodeId, "target": mergeStationId,
            "type": "smoothstep", "animated": badge.lane == .readyToMerge, "label": edgeLabel,
            "labelStyle": ["fill": badge.toneHex, "fontSize": 10, "fontWeight": 700],
            "labelBgStyle": ["fill": isDark ? "#1C1F26" : "#FFFFFF", "fillOpacity": 0.92],
            "labelBgPadding": [6, 3], "labelBgBorderRadius": 6,
            "data": ["branchKey": branchId, "metroRole": badge.lane.trackStyle], "style": style,
        ]
    }

    private static func appendMetroExpandedBranchLeaves(
        task: LunaMindmapTaskNode,
        taskNodeId: String,
        branchId: String,
        rowY: Double,
        rowHeight: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let visible = Array(task.gitBranches.prefix(6))
        let totalH = Double(visible.count) * MetroXYMetrics.leafHeight
            + Double(max(0, visible.count - 1)) * MetroXYMetrics.leafGapY
        var leafY = rowY + max(0, (rowHeight - totalH) / 2.0)

        for gb in visible {
            let gbLane = LunaGitMetroPresentation.lane(for: gb)
            let leafId = "mm-git-\(task.id)-\(gb.id)"
            let text = "\(gb.resolvedDisplayTitle) · \(LunaGitMetroPresentation.bilingualStatusLabel(for: gb))"
            nodes.append([
                "id": leafId, "type": "mindmapLeaf", "position": ["x": MetroXYMetrics.leafX, "y": leafY],
                "data": [
                    "nodeId": task.id, "itemId": task.itemId, "groupId": task.groupId,
                    "branchKey": branchId, "text": text, "status": gb.mergeState,
                    "accentHex": gbLane.toneHex, "missingDescription": gb.missingDescription,
                ],
            ])
            edges.append(makeMetroEdge(
                id: "e-\(taskNodeId)-\(leafId)", source: taskNodeId, target: leafId,
                branchKey: branchId, stroke: gbLane.toneHex, width: 1.5, animated: gbLane == .conflict
            ))
            leafY += MetroXYMetrics.leafHeight + MetroXYMetrics.leafGapY
        }
    }

    private static func appendMetroReleasedMilestone(
        branch: LunaMindmapBranch,
        sourceId: String,
        releasedTasks: [LunaMindmapTaskNode],
        showDetails: Bool,
        rowY: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let toggleId = "metro-released-\(branch.id)"
        let milestoneNodeId = "mm-task-\(toggleId)"
        let toneHex = LunaGitMetroLaneKind.released.toneHex
        nodes.append([
            "id": milestoneNodeId, "type": "mindmapTask", "position": ["x": MetroXYMetrics.branchCardX, "y": rowY],
            "data": [
                "nodeId": toggleId, "itemId": "mainline:\(branch.mainlineNodeId)", "groupId": "",
                "threadId": "", "botId": "", "branchKey": branch.id,
                "title": "近期已上线（Released）· \(releasedTasks.count) 项", "projectName": branch.title,
                "botName": "主线里程碑", "botInitial": "✓", "avatarColor": toneHex, "status": "done",
                "statusLabel": "已并入主线（Released）", "summary": "已安全合回正式版并收口，点按展开查看战果",
                "durationText": "", "actionLabel": showDetails ? "收起历史" : "点开看战果", "accentHex": toneHex,
                "gitStatusLabel": "已上线 · \(releasedTasks.count) 项（Released）", "gitStatusToneHex": toneHex,
                "gitBranchCount": releasedTasks.count, "branchesExpanded": showDetails,
                "isProjectFeatureNode": true, "missingDescription": false,
            ],
        ])
        edges.append([
            "id": "e-released-\(sourceId)-\(milestoneNodeId)", "source": sourceId, "target": milestoneNodeId,
            "type": "smoothstep", "animated": false, "data": ["branchKey": branch.id],
            "style": ["stroke": toneHex, "strokeWidth": 1.6, "opacity": 0.72],
        ])
        guard showDetails else { return }
        appendMetroReleasedLeaves(
            milestoneNodeId: milestoneNodeId, branchId: branch.id, releasedTasks: releasedTasks,
            toneHex: toneHex, startY: rowY, nodes: &nodes, edges: &edges
        )
    }

    private static func appendMetroReleasedLeaves(
        milestoneNodeId: String,
        branchId: String,
        releasedTasks: [LunaMindmapTaskNode],
        toneHex: String,
        startY: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        var leafY = startY
        for item in releasedTasks.prefix(6) {
            let leafId = "mm-rel-leaf-\(item.id)"
            let badge = LunaGitMetroPresentation.cardBadge(for: item)
            nodes.append([
                "id": leafId, "type": "mindmapLeaf", "position": ["x": MetroXYMetrics.leafX, "y": leafY],
                "data": [
                    "nodeId": item.id, "itemId": item.itemId, "groupId": item.groupId,
                    "branchKey": branchId, "text": "\(item.title) · \(badge.bilingualStatusLabel)",
                    "status": "done", "accentHex": toneHex, "missingDescription": item.missingDescription,
                ],
            ])
            edges.append([
                "id": "e-\(milestoneNodeId)-\(leafId)", "source": milestoneNodeId, "target": leafId,
                "type": "smoothstep", "animated": false, "data": ["branchKey": branchId],
                "style": ["stroke": toneHex, "strokeWidth": 1.3, "opacity": 0.65],
            ])
            leafY += MetroXYMetrics.leafHeight + MetroXYMetrics.leafGapY
        }
    }
}
