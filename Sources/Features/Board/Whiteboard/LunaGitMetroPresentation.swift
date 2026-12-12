import Foundation

// MARK: - Git 地铁轨道图 · 大白话与专业术语并存展示模型（iOS 原生轨道树 & Mac/iPad 横向画布共享唯一真值）

/// 地铁轨道图中单条功能/支路的语义车道分类（按紧急度排序）
public enum LunaGitMetroLaneKind: String, CaseIterable, Hashable, Sendable {
    case conflict // 0: 改重了·需拍板（Conflict）—— 永远置顶、红灯断线
    case readyToMerge // 1: 做好待并入（Ready）—— 琥珀虚线并回主线
    case developing // 2: 正在施工（In Progress）—— 蓝色平行支路
    case mergedUnreleased // 3: 已并入·待发版（Merged）—— 青绿汇入主线
    case released // 4: 已上线（Released）—— 默认折叠收口进历史胶囊

    public var sortRank: Int {
        switch self {
        case .conflict: 0
        case .readyToMerge: 1
        case .developing: 2
        case .mergedUnreleased: 3
        case .released: 4
        }
    }

    /// 苹果原生语义色十六进制（自动适配浅/暗黑对比度）
    public var toneHex: String {
        switch self {
        case .conflict: "#FF3B30"
        case .readyToMerge: "#D97706"
        case .developing: "#007AFF"
        case .mergedUnreleased: "#0F766E"
        case .released: "#34C759"
        }
    }

    /// 轨道分组大白话 + 专业术语并存标题
    public var sectionBilingualTitle: String {
        switch self {
        case .conflict: "改重了 · 需拍板（Conflict）"
        case .readyToMerge: "做好待并入（Ready）"
        case .developing: "正在施工（In Progress）"
        case .mergedUnreleased: "已并入 · 待发版（Merged）"
        case .released: "近期已上线（Released）"
        }
    }

    /// SF Symbol 图标名
    public var symbolName: String {
        switch self {
        case .conflict: "exclamationmark.triangle.fill"
        case .readyToMerge: "arrow.triangle.merge"
        case .developing: "hammer.fill"
        case .mergedUnreleased: "shippingbox.fill"
        case .released: "checkmark.circle.fill"
        }
    }

    /// 轨道连线样式标识（供 iOS 轨道绘制与 Mac/iPad XYFlow 共用）
    public var trackStyle: String {
        switch self {
        case .conflict: "conflict_break"
        case .readyToMerge: "converge_dashed"
        case .developing: "parallel_branch"
        case .mergedUnreleased: "merged_arc"
        case .released: "released_collapsed"
        }
    }
}

/// 地铁轨道图卡片的大白话 + 专业术语双语展示快照（每卡正面严格 ≤ 3 项核心信息）
public struct LunaGitMetroCardBadge: Hashable, Sendable {
    public let lane: LunaGitMetroLaneKind
    /// 大白话 + 专业术语主状态标签，如「改重了·需拍板（Conflict）」「正在施工（feat/xxx）」
    public let bilingualStatusLabel: String
    /// 对应 Git 分支技术名（用于副标或括号对照，无分支时为空）
    public let gitBranchRef: String?
    /// 落后主线时的轻提醒标签：「底板偏旧（Behind）」；不直接暴露 ↑↓ 数字
    public let behindNoticeLabel: String?
    /// 仅在需要介入（冲突/待并入）时显示的唯一语境动作按钮文案
    public let primaryActionLabel: String?
    /// 语义色
    public let toneHex: String
}

/// 地铁轨道图主干道（main）双语展示快照
public struct LunaGitMetroMainlinePresentation: Hashable, Sendable {
    /// 如「正式版主线（main）」
    public let bilingualTitle: String
    /// 如「当前正式版（Stable）」「已并入·待发版（Merged）」「主线撞车·需拍板（Conflict）」
    public let bilingualStatusLabel: String
    /// Build 徽章，如「Build 2026121005」
    public let buildBadge: String?
    /// 未发版计数摘要
    public let unreleasedText: String?
    /// 语义色
    public let toneHex: String
    /// 是否存在冲突
    public let hasConflict: Bool
}

public enum LunaGitMetroPresentation {
    // MARK: - 主线（main）双语文案

    public static func mainlinePresentation(for mainline: LunaProjectMainline?) -> LunaGitMetroMainlinePresentation {
        let rawBranch = mainline?.branchName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let branchName = rawBranch.isEmpty ? "main" : rawBranch
        let bilingualTitle = "正式版主线（\(branchName)）"

        guard let mainline else {
            return LunaGitMetroMainlinePresentation(
                bilingualTitle: bilingualTitle,
                bilingualStatusLabel: "当前正式版（Stable）",
                buildBadge: nil,
                unreleasedText: nil,
                toneHex: "#34C759",
                hasConflict: false
            )
        }

        let build = mainline.latestReleaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines)
        let buildBadge = (build?.isEmpty == false) ? "Build \(build!)" : nil
        let unreleased = mainline.unreleasedSummaryText

        let statusLabel = if mainline.hasConflict || mainline.status == "conflict" {
            "主线撞车·需拍板（Conflict）"
        } else if mainline.mergedUnreleasedFeatureCount > 0 {
            "已并入·待发版（\(mainline.mergedUnreleasedFeatureCount)项 · Merged）"
        } else if mainline.unreleasedCommitCount > 0 {
            "已并入·待发版（Merged）"
        } else if let buildBadge {
            "当前正式版（\(buildBadge)）"
        } else {
            "当前正式版（Stable）"
        }

        return LunaGitMetroMainlinePresentation(
            bilingualTitle: bilingualTitle,
            bilingualStatusLabel: statusLabel,
            buildBadge: buildBadge,
            unreleasedText: unreleased,
            toneHex: mainline.statusToneHex,
            hasConflict: mainline.hasConflict || mainline.status == "conflict"
        )
    }

    // MARK: - 单条 Git 分支双语状态与轨道分类

    public static func lane(for branch: LunaGitBranchStatus) -> LunaGitMetroLaneKind {
        if branch.hasConflict || branch.mergeState == "conflict" {
            return .conflict
        }
        switch branch.mergeState {
        case "ready_to_merge":
            return .readyToMerge
        case "merged_unreleased":
            return .mergedUnreleased
        case "released":
            return .released
        default:
            if branch.isInLatestRelease { return .released }
            if branch.isMergedToMain { return .mergedUnreleased }
            return .developing
        }
    }

    public static func bilingualStatusLabel(for branch: LunaGitBranchStatus) -> String {
        let kind = lane(for: branch)
        let shortRef = compactBranchRef(branch.branchName)
        switch kind {
        case .conflict:
            return "改重了·需拍板（Conflict）"
        case .readyToMerge:
            return "做好待并入（Ready）"
        case .developing:
            if let shortRef {
                return "正在施工（\(shortRef)）"
            }
            return "正在施工（In Progress）"
        case .mergedUnreleased:
            return "已并入·待发版（Merged）"
        case .released:
            if let build = branch.releaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
                return "已上线 Build \(build)（Released）"
            }
            return "已上线（Released）"
        }
    }

    public static func behindNotice(for branch: LunaGitBranchStatus) -> String? {
        guard branch.behindCount > 0, !branch.isMergedToMain, !branch.isInLatestRelease else {
            return nil
        }
        return "底板偏旧（Behind）"
    }

    // MARK: - 功能/任务节点轨道分类与双语卡片徽章

    public static func lane(for task: LunaMindmapTaskNode) -> LunaGitMetroLaneKind {
        if task.status == .interrupted { return .conflict }
        if let branchLane = laneFromBranches(task.gitBranches) { return branchLane }
        if task.status == .decision { return .readyToMerge }
        if let labelLane = laneFromStatusLabel(task.gitStatusLabel) { return labelLane }
        return task.status == .done ? .released : .developing
    }

    private static func laneFromBranches(_ branches: [LunaGitBranchStatus]) -> LunaGitMetroLaneKind? {
        guard !branches.isEmpty else { return nil }
        return branches.map { lane(for: $0) }.min { $0.sortRank < $1.sortRank }
    }

    private static func laneFromStatusLabel(_ raw: String?) -> LunaGitMetroLaneKind? {
        guard let label = raw else { return nil }
        if label.contains("冲突") || label.contains("改重") { return .conflict }
        if label.contains("待合") || label.contains("待并入") { return .readyToMerge }
        if label.contains("待发版") { return .mergedUnreleased }
        if label.contains("已上") || label.contains("已发") { return .released }
        return nil
    }

    public static func cardBadge(for task: LunaMindmapTaskNode) -> LunaGitMetroCardBadge {
        let kind = lane(for: task)
        let primaryBranch = preferredBranch(in: task.gitBranches)
        let shortRef = primaryBranch.flatMap { compactBranchRef($0.branchName) }
        let behind = task.gitBranches.first(where: { behindNotice(for: $0) != nil }).flatMap { behindNotice(for: $0) }

        let label: String
        let action: String?
        switch kind {
        case .conflict:
            let count = task.gitBranches.filter { $0.hasConflict || $0.mergeState == "conflict" }.count
            label = count > 1 ? "\(count) 处改重·需拍板（Conflict）" : "改重了·需拍板（Conflict）"
            action = "去拍板（Resolve）"
        case .readyToMerge:
            label = "做好待并入（Ready）"
            action = "查看并入（Merge）"
        case .developing:
            if let shortRef {
                label = "正在施工（\(shortRef)）"
            } else {
                label = "正在施工（In Progress）"
            }
            action = nil
        case .mergedUnreleased:
            label = "已并入·待发版（Merged）"
            action = nil
        case .released:
            if let build = task.gitReleaseBuild?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
                label = "已上线 Build \(build)（Released）"
            } else {
                label = "已上线（Released）"
            }
            action = nil
        }

        return LunaGitMetroCardBadge(
            lane: kind,
            bilingualStatusLabel: label,
            gitBranchRef: shortRef,
            behindNoticeLabel: behind,
            primaryActionLabel: action,
            toneHex: kind.toneHex
        )
    }

    /// 按地铁轨道紧急度对项目下的功能节点排序（冲突永远置顶 → 待并入 → 施工中 → 已并入待发版 → 已上线）
    public static func sortedByMetroPriority(_ tasks: [LunaMindmapTaskNode]) -> [LunaMindmapTaskNode] {
        tasks.sorted { a, b in
            let la = lane(for: a).sortRank
            let lb = lane(for: b).sortRank
            if la != lb { return la < lb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }
    }

    /// 将任务按轨道分组（保持 冲突 → 待并入 → 正在施工 → 已并入待发版 → 已上线 顺序，空组自动省略）
    public static func groupedSections(
        from tasks: [LunaMindmapTaskNode]
    ) -> [(lane: LunaGitMetroLaneKind, tasks: [LunaMindmapTaskNode])] {
        let sorted = sortedByMetroPriority(tasks)
        var buckets: [LunaGitMetroLaneKind: [LunaMindmapTaskNode]] = [:]
        for task in sorted {
            let kind = lane(for: task)
            buckets[kind, default: []].append(task)
        }
        return LunaGitMetroLaneKind.allCases.compactMap { kind in
            guard let items = buckets[kind], !items.isEmpty else { return nil }
            return (lane: kind, tasks: items)
        }
    }

    /// 冲突退路大白话说明（兼顾专业术语）
    public static func conflictFallbackGuidance(for task: LunaMindmapTaskNode)
        -> (whatHappened: String, howToResolve: String)
    {
        let conflictBranches = task.gitBranches.filter { $0.hasConflict || $0.mergeState == "conflict" }
        let refText = conflictBranches.first.flatMap { compactBranchRef($0.branchName) }
        let whatHappened = if let refText {
            "支路 \(refText) 和正式版主线（main）改到了同一处（Merge Conflict），系统已自动暂停合并，不会覆盖任何改动。"
        } else {
            "这条支路和正式版主线（main）改到了同一处（Merge Conflict），系统已暂停合并，你的所有改动都很安全。"
        }
        let howToResolve = "点下方「去拍板」交给总管比对选择保留正式版或新改版；也可以先放一放，原有代码改动都不会丢失。"
        return (whatHappened, howToResolve)
    }

    // MARK: - 内部辅助

    private static func preferredBranch(in branches: [LunaGitBranchStatus]) -> LunaGitBranchStatus? {
        branches.min { lane(for: $0).sortRank < lane(for: $1).sortRank }
    }

    public static func compactBranchRef(_ rawName: String) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count <= 26 { return trimmed }
        return String(trimmed.prefix(24)) + "…"
    }
}
