import Foundation
import LunaCore

// MARK: - Mac / iPad 横向全景画布 · 「左右分治、空间时间解耦」抽屉与 Tag 折叠胶囊载荷构建器

enum DrawerSplitXYMetrics {
    /// 左半边（空间收纳 · main 大衣柜）坐标列
    static let layerLeafX: Double = -340
    static let drawerCardX: Double = -40
    /// 中轴：项目总控锚点
    static let projectCenterX: Double = 300
    /// 右半边（时间演进 · Tag 折叠胶囊 + 活跃施工支线）坐标列
    static let timelineSpineX: Double = 620
    static let timelineLeafX: Double = 960
    static let drawerHeight: Double = 94
    static let layerLeafHeight: Double = 52
    static let milestoneHeight: Double = 96
    static let rowGapY: Double = 20
    static let leafGapY: Double = 10
}

extension LunaTaskMindmapBuilder {
    /// 计算左半边 main 大衣柜（所有业务抽屉 + 展开的三层隔板）所需总高度
    static func computeLeftCabinetHeight(
        snapshot: LunaGitWorkspaceSplitSnapshot,
        expandedFeatureIds: Set<String>
    ) -> Double {
        guard !snapshot.drawerModules.isEmpty else { return DrawerSplitXYMetrics.drawerHeight }
        var total = 0.0
        for (idx, module) in snapshot.drawerModules.enumerated() {
            if idx > 0 { total += DrawerSplitXYMetrics.rowGapY }
            total += drawerModuleRowHeight(module: module, expandedFeatureIds: expandedFeatureIds)
        }
        return total
    }

    static func drawerModuleRowHeight(
        module: LunaMainDrawerModule,
        expandedFeatureIds: Set<String>
    ) -> Double {
        guard expandedFeatureIds.contains(module.id) else { return DrawerSplitXYMetrics.drawerHeight }
        let nonEmptyLayers = LunaMainDrawerLayer.allCases.filter { !module.items(in: $0).isEmpty }
        let count = max(1, nonEmptyLayers.count)
        let leavesH = Double(count) * DrawerSplitXYMetrics.layerLeafHeight
            + Double(max(0, count - 1)) * DrawerSplitXYMetrics.leafGapY
        return max(DrawerSplitXYMetrics.drawerHeight, leavesH)
    }

    /// 在项目节点左侧挂出「空间收纳 · main 大衣柜」业务模块抽屉（点击抽屉展开三层隔板）
    static func appendLeftMainCabinet(
        snapshot: LunaGitWorkspaceSplitSnapshot,
        branch: LunaMindmapBranch,
        projectNodeId: String,
        bandTopY: Double,
        expandedFeatureIds: Set<String>,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        var rowY = bandTopY
        for module in snapshot.drawerModules {
            let isExpanded = expandedFeatureIds.contains(module.id)
            let rowH = drawerModuleRowHeight(module: module, expandedFeatureIds: expandedFeatureIds)
            let drawerNodeId = "mm-drawer-\(module.id)"

            nodes.append(makeDrawerModuleNode(
                module: module,
                branch: branch,
                nodeId: drawerNodeId,
                y: rowY,
                isExpanded: isExpanded
            ))
            edges.append([
                "id": "e-cabinet-\(drawerNodeId)-\(projectNodeId)",
                "source": drawerNodeId,
                "target": projectNodeId,
                "type": "smoothstep",
                "animated": module.newlyMergedCount > 0,
                "data": ["branchKey": branch.id, "metroRole": "main_drawer"],
                "style": [
                    "stroke": module.newlyMergedCount > 0 ? "#34C759" : module.toneHex,
                    "strokeWidth": module.newlyMergedCount > 0 ? 2.4 : 1.8,
                ],
            ])

            if isExpanded {
                appendDrawerLayerLeaves(
                    module: module,
                    drawerNodeId: drawerNodeId,
                    branch: branch,
                    rowY: rowY,
                    rowHeight: rowH,
                    nodes: &nodes,
                    edges: &edges
                )
            }
            rowY += rowH + DrawerSplitXYMetrics.rowGapY
        }
    }

    private static func makeDrawerModuleNode(
        module: LunaMainDrawerModule,
        branch: LunaMindmapBranch,
        nodeId: String,
        y: Double,
        isExpanded: Bool
    ) -> [String: Any] {
        let layerSummary = LunaMainDrawerLayer.allCases
            .compactMap { layer -> String? in
                let count = module.items(in: layer).count
                return count > 0 ? "\(layer.shortLabel)\(count)" : nil
            }
            .joined(separator: " · ")

        let statusText = module.newlyMergedCount > 0
            ? "\(module.totalCount) 项 · +\(module.newlyMergedCount) 刚入柜"
            : "已收纳 \(module.totalCount) 项（main）"

        return [
            "id": nodeId,
            "type": "mindmapTask",
            "position": ["x": DrawerSplitXYMetrics.drawerCardX, "y": y],
            "data": [
                "nodeId": module.id,
                "itemId": "mainline:\(branch.mainlineNodeId)",
                "groupId": "",
                "threadId": "",
                "botId": "",
                "branchKey": branch.id,
                "title": module.bilingualTitle,
                "projectName": "main 大衣柜（空间收纳）",
                "botName": layerSummary.isEmpty ? "三层隔板" : layerSummary,
                "botInitial": "柜",
                "avatarColor": module.toneHex,
                "status": "done",
                "statusLabel": statusText,
                "summary": "点按拉开查看界面层 / 逻辑层 / 数据层三层隔板",
                "durationText": "",
                "actionLabel": isExpanded ? "合上抽屉" : "拉开三层",
                "artifactCount": 0,
                "hasBlackboard": false,
                "specialistCount": 1,
                "isMultiBotCollab": false,
                "accentHex": module.toneHex,
                "gitStatusLabel": statusText,
                "gitStatusToneHex": module.newlyMergedCount > 0 ? "#34C759" : module.toneHex,
                "gitBranchCount": module.totalCount,
                "branchesExpanded": isExpanded,
                "isProjectFeatureNode": true,
                "isDrawerModule": true,
                "drawerCountBadge": module.countBadgeText,
                "missingDescription": false,
            ],
        ]
    }

    private static func appendDrawerLayerLeaves(
        module: LunaMainDrawerModule,
        drawerNodeId: String,
        branch: LunaMindmapBranch,
        rowY: Double,
        rowHeight: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        let activeLayers = LunaMainDrawerLayer.allCases.filter { !module.items(in: $0).isEmpty }
        let totalH = Double(activeLayers.count) * DrawerSplitXYMetrics.layerLeafHeight
            + Double(max(0, activeLayers.count - 1)) * DrawerSplitXYMetrics.leafGapY
        var leafY = rowY + max(0, (rowHeight - totalH) / 2.0)

        for layer in activeLayers {
            let items = module.items(in: layer)
            let previewNames = items.prefix(2).map(\.title).joined(separator: "、")
            let suffix = items.count > 2 ? " 等\(items.count)项" : ""
            let leafId = "mm-layer-\(module.id)-\(layer.rawValue)"

            nodes.append([
                "id": leafId,
                "type": "mindmapLeaf",
                "position": ["x": DrawerSplitXYMetrics.layerLeafX, "y": leafY],
                "data": [
                    "nodeId": module.id,
                    "itemId": items.first?.sourceTask?.itemId ?? "mainline:\(branch.mainlineNodeId)",
                    "groupId": items.first?.sourceTask?.groupId ?? "",
                    "branchKey": branch.id,
                    "text": "\(layer.bilingualTitle)：\(previewNames)\(suffix)",
                    "status": "done",
                    "accentHex": layer.toneHex,
                    "isDrawerLayer": true,
                    "missingDescription": false,
                ],
            ])
            edges.append([
                "id": "e-layer-\(leafId)-\(drawerNodeId)",
                "source": leafId,
                "target": drawerNodeId,
                "type": "smoothstep",
                "animated": false,
                "data": ["branchKey": branch.id, "metroRole": "drawer_layer"],
                "style": ["stroke": layer.toneHex, "strokeWidth": 1.5],
            ])
            leafY += DrawerSplitXYMetrics.layerLeafHeight + DrawerSplitXYMetrics.leafGapY
        }
    }

    /// 在右侧时间演进区挂出里程碑 Tag 小旗子 + 默认折叠的日常提交胶囊
    static func appendRightTimelineTagMilestones(
        snapshot: LunaGitWorkspaceSplitSnapshot,
        branch: LunaMindmapBranch,
        sourceId: String,
        startY: Double,
        expandedFeatureIds: Set<String>,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) -> Double {
        var rowY = startY
        for milestone in snapshot.tagMilestones.prefix(3) {
            let isExpanded = expandedFeatureIds.contains(milestone.id)
            let nodeId = "mm-tag-\(milestone.id)"
            nodes.append(makeTimelineTagMilestoneNode(
                milestone: milestone,
                snapshot: snapshot,
                branch: branch,
                nodeId: nodeId,
                y: rowY,
                isExpanded: isExpanded
            ))
            edges.append([
                "id": "e-tag-\(sourceId)-\(nodeId)",
                "source": sourceId,
                "target": nodeId,
                "type": "smoothstep",
                "animated": false,
                "data": ["branchKey": branch.id, "metroRole": "tag_milestone"],
                "style": ["stroke": milestone.toneHex, "strokeWidth": 1.8, "opacity": 0.8],
            ])
            rowY += advanceMilestoneRow(
                milestone: milestone,
                nodeId: nodeId,
                branch: branch,
                rowY: rowY,
                isExpanded: isExpanded,
                nodes: &nodes,
                edges: &edges
            )
        }
        return rowY
    }

    private static func makeTimelineTagMilestoneNode(
        milestone: LunaTimelineTagMilestone,
        snapshot: LunaGitWorkspaceSplitSnapshot,
        branch: LunaMindmapBranch,
        nodeId: String,
        y: Double,
        isExpanded: Bool
    ) -> [String: Any] {
        let cleanedHint = snapshot.cleanedMergedBranchCount > 0 && milestone.isPendingRelease
            ? "已合入左柜并擦除旧支线（Merged & Cleaned）"
            : "点按展开折叠胶囊查看日常小提交"
        return [
            "id": nodeId,
            "type": "mindmapTask",
            "position": ["x": DrawerSplitXYMetrics.timelineSpineX, "y": y],
            "data": [
                "nodeId": milestone.id,
                "itemId": "mainline:\(branch.mainlineNodeId)",
                "groupId": "",
                "threadId": "",
                "botId": "",
                "branchKey": branch.id,
                "title": milestone.bilingualTagTitle,
                "projectName": branch.title,
                "botName": milestone.capsuleTitle,
                "botInitial": milestone.isPendingRelease ? "合" : "旗",
                "avatarColor": milestone.toneHex,
                "status": "done",
                "statusLabel": milestone.capsuleTitle,
                "summary": cleanedHint,
                "durationText": "",
                "actionLabel": isExpanded ? "收起胶囊" : "点开胶囊",
                "artifactCount": 0,
                "hasBlackboard": false,
                "specialistCount": 1,
                "isMultiBotCollab": false,
                "accentHex": milestone.toneHex,
                "gitStatusLabel": milestone.capsuleTitle,
                "gitStatusToneHex": milestone.toneHex,
                "gitBranchCount": milestone.commits.count,
                "branchesExpanded": isExpanded,
                "isProjectFeatureNode": true,
                "isTagMilestone": true,
                "missingDescription": false,
            ],
        ]
    }

    private static func advanceMilestoneRow(
        milestone: LunaTimelineTagMilestone,
        nodeId: String,
        branch: LunaMindmapBranch,
        rowY: Double,
        isExpanded: Bool,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) -> Double {
        guard isExpanded else {
            return DrawerSplitXYMetrics.milestoneHeight + DrawerSplitXYMetrics.rowGapY
        }
        appendTimelineCapsuleLeaves(
            milestone: milestone,
            milestoneNodeId: nodeId,
            branch: branch,
            startY: rowY,
            nodes: &nodes,
            edges: &edges
        )
        let leavesH = Double(min(milestone.commits.count, 6))
            * (DrawerSplitXYMetrics.layerLeafHeight + DrawerSplitXYMetrics.leafGapY)
        return max(DrawerSplitXYMetrics.milestoneHeight, leavesH) + DrawerSplitXYMetrics.rowGapY
    }

    private static func appendTimelineCapsuleLeaves(
        milestone: LunaTimelineTagMilestone,
        milestoneNodeId: String,
        branch: LunaMindmapBranch,
        startY: Double,
        nodes: inout [[String: Any]],
        edges: inout [[String: Any]]
    ) {
        var leafY = startY
        for entry in milestone.commits.prefix(6) {
            let leafId = "mm-cap-\(milestone.id)-\(entry.id)"
            let shaSuffix = entry.shortSha.map { " (\($0))" } ?? ""
            nodes.append([
                "id": leafId,
                "type": "mindmapLeaf",
                "position": ["x": DrawerSplitXYMetrics.timelineLeafX, "y": leafY],
                "data": [
                    "nodeId": entry.sourceTask?.id ?? milestone.id,
                    "itemId": entry.sourceTask?.itemId ?? "mainline:\(branch.mainlineNodeId)",
                    "groupId": entry.sourceTask?.groupId ?? "",
                    "branchKey": branch.id,
                    "text": "\(entry.summary)\(shaSuffix)",
                    "status": "done",
                    "accentHex": milestone.toneHex,
                    "isCommitCapsule": true,
                    "missingDescription": false,
                ],
            ])
            edges.append([
                "id": "e-cap-\(milestoneNodeId)-\(leafId)",
                "source": milestoneNodeId,
                "target": leafId,
                "type": "smoothstep",
                "animated": false,
                "data": ["branchKey": branch.id, "metroRole": "commit_capsule"],
                "style": ["stroke": milestone.toneHex, "strokeWidth": 1.4, "opacity": 0.72],
            ])
            leafY += DrawerSplitXYMetrics.layerLeafHeight + DrawerSplitXYMetrics.leafGapY
        }
    }
}
