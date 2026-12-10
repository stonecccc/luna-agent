import Foundation
import LunaCore

// MARK: - Mac / iPad 横向全景画布 · Git 地铁轨道图载荷构建器（正式版主干道 + 平行施工支路 + 弧线/虚线并回 + 红灯断线置顶）

private enum MetroXYMetrics {
    static let rootX: Double = 300
    static let rootY: Double = -110
    static let projectX: Double = 300
    static let mainlineAnchorX: Double = 620
    static let branchCardX: Double = 620
    static let mergeStationX: Double = 960
    static let leafX: Double = 960
    static let rootHeight: Double = 104
    static let projectHeight: Double = 128
    static let mainlineHeight: Double = 112
    static let taskHeight: Double = 118
    static let leafHeight: Double = 54
    static let rowGapY: Double = 22
    static let leafGapY: Double = 12
    static let projectGapY: Double = 52
}

private struct MetroProjectBand {
    let branch: LunaMindmapBranch
    let snapshot: LunaGitWorkspaceSplitSnapshot
    let isExpanded: Bool
    let activeTasks: [LunaMindmapTaskNode]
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
        let snapshot = LunaGitMainDrawerBuilder.buildSnapshot(for: branch)
        let activeTasks = snapshot.activeBranches
        let hasMergeStation = activeTasks.contains {
            let lane = LunaGitMetroPresentation.lane(for: $0)
            return lane == .conflict || lane == .readyToMerge
        } || (branch.mainline?.unreleasedSummaryText != nil) || snapshot.cleanedMergedBranchCount > 0

        guard isExpanded else {
            return MetroProjectBand(
                branch: branch, snapshot: snapshot, isExpanded: false,
                activeTasks: [], hasMergeStation: false, height: MetroXYMetrics.projectHeight
            )
        }

        let leftHeight = computeLeftCabinetHeight(snapshot: snapshot, expandedFeatureIds: expandedFeatureIds)
        var rightHeight = MetroXYMetrics.mainlineHeight
        for task in activeTasks {
            rightHeight += MetroXYMetrics.rowGapY + metroTaskRowHeight(
                task: task,
                expandedFeatureIds: expandedFeatureIds
            )
        }
        for milestone in snapshot.tagMilestones.prefix(3) {
            let isOpen = expandedFeatureIds.contains(milestone.id)
            let capH = isOpen
                ? max(
                    DrawerSplitXYMetrics.milestoneHeight,
                    Double(min(milestone.commits.count, 6))
                        * (DrawerSplitXYMetrics.layerLeafHeight + DrawerSplitXYMetrics.leafGapY)
                )
                : DrawerSplitXYMetrics.milestoneHeight
            rightHeight += DrawerSplitXYMetrics.rowGapY + capH
        }
        return MetroProjectBand(
            branch: branch, snapshot: snapshot, isExpanded: true, activeTasks: activeTasks,
            hasMergeStation: hasMergeStation,
            height: max(MetroXYMetrics.projectHeight, max(leftHeight, rightHeight))
        )
    }

    private static func metroTaskRowHeight(task: LunaMindmapTaskNode, expandedFeatureIds: Set<String>) -> Double {
        guard task.gitBranches.count > 1, expandedFeatureIds.contains(task.id) else { return MetroXYMetrics.taskHeight }
        let count = min(task.gitBranches.count, 6)
        let leavesH = Double(count) * MetroXYMetrics.leafHeight + Double(max(0, count - 1)) * MetroXYMetrics.leafGapY
        return max(MetroXYMetrics.taskHeight, leavesH)
    }

    private static func makeMetroRootNode(tree: LunaMindmapTree, totalHeight _: Double) -> [String: Any] {
        [
            "id": "mm-root",
            "type": "mindmapRoot",
            "position": ["x": MetroXYMetrics.rootX, "y": MetroXYMetrics.rootY],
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

        // 左半边：空间收纳 · main 大衣柜（业务抽屉 + 三层隔板）
        appendLeftMainCabinet(
            snapshot: band.snapshot,
            branch: branch,
            projectNodeId: projectNodeId,
            bandTopY: bandTopY,
            expandedFeatureIds: expandedFeatureIds,
            nodes: &nodes,
            edges: &edges
        )

        // 右半边：时间演进 · main 主干道 + 仅活跃临时施工支线 + Tag 折叠胶囊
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
        _ = appendRightTimelineTagMilestones(
            snapshot: band.snapshot,
            branch: branch,
            sourceId: projectNodeId,
            startY: rowY,
            expandedFeatureIds: expandedFeatureIds,
            nodes: &nodes,
            edges: &edges
        )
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
            branch: branch, nodeId: mergeStationId, y: y, presentation: mlPres,
            activeTasks: band.activeTasks, cleanedCount: band.snapshot.cleanedMergedBranchCount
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
        activeTasks: [LunaMindmapTaskNode],
        cleanedCount: Int
    ) -> [String: Any] {
        let conflictCount = activeTasks.filter { LunaGitMetroPresentation.lane(for: $0) == .conflict }.count
        let readyCount = activeTasks.filter { LunaGitMetroPresentation.lane(for: $0) == .readyToMerge }.count

        let title: String
        let statusLabel: String
        let toneHex: String
        if conflictCount > 0 {
            title = "并道检查口（Merge Gate）"
            statusLabel = "\(conflictCount) 处撞车待拍板（Conflict）"
            toneHex = LunaGitMetroLaneKind.conflict.toneHex
        } else if cleanedCount > 0 || presentation.unreleasedText != nil {
            title = "已入左柜 · 支线已擦（Merged & Cleaned）"
            statusLabel = cleanedCount > 0 ? "已收纳并擦除 \(cleanedCount) 条支线" : (presentation.unreleasedText ?? "已并入待发版")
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
}
