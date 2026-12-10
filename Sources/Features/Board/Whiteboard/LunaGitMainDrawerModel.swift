import Foundation

// MARK: - 「左右分治、空间时间解耦」白板数据模型与纯 Swift 推导引擎（iOS / Mac / iPad 共享唯一真值，零隐私）

/// 左侧 main 大衣柜抽屉内部的三层隔板分类（大白话 + 专业术语并存）
public enum LunaMainDrawerLayer: String, CaseIterable, Identifiable, Hashable, Sendable {
    case ui // 界面层（UI）
    case logic // 逻辑层（Logic）
    case data // 数据层（Data）

    public var id: String { rawValue }

    public var bilingualTitle: String {
        switch self {
        case .ui: "界面层（UI）"
        case .logic: "逻辑层（Logic）"
        case .data: "数据层（Data）"
        }
    }

    public var shortLabel: String {
        switch self {
        case .ui: "界面"
        case .logic: "逻辑"
        case .data: "数据"
        }
    }

    public var symbolName: String {
        switch self {
        case .ui: "rectangle.on.rectangle"
        case .logic: "cpu"
        case .data: "externaldrive.connected.to.line.below"
        }
    }

    public var toneHex: String {
        switch self {
        case .ui: "#007AFF"
        case .logic: "#AF52DE"
        case .data: "#0F766E"
        }
    }
}

/// 业务模块抽屉预设分类（避免几百个功能平铺，自动按业务域收敛为 2–5 个紧凑大抽屉）
public enum LunaMainDrawerCategory: String, CaseIterable, Hashable, Sendable {
    case interaction // 对话与交互
    case workspace // 白板与协作
    case dataSync // 数据与同步
    case coreInfra // 基础与发版

    public var bilingualTitle: String {
        switch self {
        case .interaction: "对话与交互（Interaction）"
        case .workspace: "白板与协作（Workspace）"
        case .dataSync: "数据与网络（Data & Sync）"
        case .coreInfra: "基础与发版（Core & Ops）"
        }
    }

    public var shortTitle: String {
        switch self {
        case .interaction: "对话与交互"
        case .workspace: "白板与协作"
        case .dataSync: "数据与网络"
        case .coreInfra: "基础与发版"
        }
    }

    public var symbolName: String {
        switch self {
        case .interaction: "bubble.left.and.text.bubble.right.fill"
        case .workspace: "rectangle.3.group.fill"
        case .dataSync: "icloud.and.arrow.up.fill"
        case .coreInfra: "shippingbox.fill"
        }
    }

    public var toneHex: String {
        switch self {
        case .interaction: "#007AFF"
        case .workspace: "#5856D6"
        case .dataSync: "#0F766E"
        case .coreInfra: "#34C759"
        }
    }

    public var sortRank: Int {
        switch self {
        case .workspace: 0
        case .interaction: 1
        case .dataSync: 2
        case .coreInfra: 3
        }
    }
}

/// 抽屉内单条已收纳功能/提交记录
public struct LunaMainDrawerItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let layer: LunaMainDrawerLayer
    /// 是否为刚并入 main 尚未正式发版的增量项（用于左柜 +1 联动提示）
    public let isNewlyMerged: Bool
    /// 对应 Build 或 Tag 标记
    public let releaseTag: String?
    /// 关联的原始任务节点（用于点开详情抽屉）
    public let sourceTask: LunaMindmapTaskNode?
}

/// 单个业务模块抽屉（左半边：管空间 · main 大衣柜）
public struct LunaMainDrawerModule: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: LunaMainDrawerCategory
    public let bilingualTitle: String
    public let shortTitle: String
    public let symbolName: String
    public let toneHex: String
    /// 该模块抽屉下已并入 main 的功能总数
    public let totalCount: Int
    /// 刚从右侧支线并入 main 的新增计数（展示 +N 角标）
    public let newlyMergedCount: Int
    /// 按三层隔板归类后的条目（界面层 / 逻辑层 / 数据层）
    public let itemsByLayer: [LunaMainDrawerLayer: [LunaMainDrawerItem]]

    public func items(in layer: LunaMainDrawerLayer) -> [LunaMainDrawerItem] {
        itemsByLayer[layer] ?? []
    }

    /// 计数大白话徽章，如「12 项」「12 项 (+1 刚入柜)」
    public var countBadgeText: String {
        if newlyMergedCount > 0 {
            return "\(totalCount) 项 (+\(newlyMergedCount))"
        }
        return "\(totalCount) 项"
    }
}

/// 右半边时间轴上的单个折叠日常提交项
public struct LunaTimelineCommitEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let summary: String
    public let shortSha: String?
    public let isReleased: Bool
    public let sourceTask: LunaMindmapTaskNode?
}

/// 右半边时间轴上的里程碑 Tag 小旗子 + 折叠胶囊
public struct LunaTimelineTagMilestone: Identifiable, Hashable, Sendable {
    public let id: String
    /// 如「里程碑小旗 · Build 2026121006（Tag）」或「待发版里程碑（Next Release）」
    public let bilingualTagTitle: String
    /// 简短 Tag 名，如「Build 2026121006」
    public let tagLabel: String
    /// 是否为待发版里程碑（刚合入尚未打正式版）
    public let isPendingRelease: Bool
    /// 折叠胶囊标题，如「日常小提交（Commits）· 5 笔」
    public let capsuleTitle: String
    /// 收纳在折叠胶囊里的明细提交/已上线功能
    public let commits: [LunaTimelineCommitEntry]
    public let toneHex: String
}

/// 单个项目的「左右分治、空间时间解耦」完整快照
public struct LunaGitWorkspaceSplitSnapshot: Hashable, Sendable {
    public let branchId: String
    /// 左半边：main 大衣柜模块抽屉清单
    public let drawerModules: [LunaMainDrawerModule]
    /// 左半边：大衣柜收纳总功能/提交数
    public let drawerTotalCount: Int
    /// 左半边：刚从右侧合并进来的增量数（触发 +N 联动提示）
    public let newlyMergedCount: Int
    /// 右半边：里程碑 Tag 小旗子 + 折叠胶囊清单
    public let tagMilestones: [LunaTimelineTagMilestone]
    /// 右半边：真正在研的临时施工支线（仅含 conflict / readyToMerge / developing；已合并支线自动擦除）
    public let activeBranches: [LunaMindmapTaskNode]
    /// 右半边：已并入主线并自动擦除的支线数量
    public let cleanedMergedBranchCount: Int

    public var hasConflict: Bool {
        activeBranches.contains { LunaGitMetroPresentation.lane(for: $0) == .conflict }
    }
}

// MARK: - 确定性推导引擎（从现有 LunaMindmapBranch 实时生成左右分治快照）

public enum LunaGitMainDrawerBuilder {
    public static func buildSnapshot(for branch: LunaMindmapBranch) -> LunaGitWorkspaceSplitSnapshot {
        let sorted = LunaGitMetroPresentation.sortedByMetroPriority(branch.tasks)
        let activeBranches = sorted.filter { isLiveConstructionBranch($0) }
        let mergedTasks = sorted.filter { !isLiveConstructionBranch($0) }

        let drawerItems = collectMainlineDrawerItems(branch: branch, mergedTasks: mergedTasks)
        let drawerModules = groupIntoModules(branchId: branch.id, items: drawerItems)
        let newlyMergedCount = drawerItems.filter(\.isNewlyMerged).count
        let milestones = buildTagMilestones(branch: branch, mergedTasks: mergedTasks)

        return LunaGitWorkspaceSplitSnapshot(
            branchId: branch.id,
            drawerModules: drawerModules,
            drawerTotalCount: drawerItems.count,
            newlyMergedCount: newlyMergedCount,
            tagMilestones: milestones,
            activeBranches: activeBranches,
            cleanedMergedBranchCount: mergedTasks.count
        )
    }

    /// 仅未合并进 main 的支线留在右侧施工区；已并入（mergedUnreleased / released）即刻从右侧擦除
    public static func isLiveConstructionBranch(_ task: LunaMindmapTaskNode) -> Bool {
        let lane = LunaGitMetroPresentation.lane(for: task)
        switch lane {
        case .conflict, .readyToMerge, .developing:
            return true
        case .mergedUnreleased, .released:
            return false
        }
    }

    /// 根据功能标题与分支名自动判定归属三层隔板（界面层 UI / 逻辑层 Logic / 数据层 Data）
    public static func classifyLayer(title: String, branchHint: String? = nil) -> LunaMainDrawerLayer {
        let corpus = "\(title) \(branchHint ?? "")".lowercased()
        if containsAny(corpus, keywords: [
            "界面", "视图", "白板", "画布", "轨道", "抽屉", "卡片", "样式", "按钮", "弹窗",
            "暗黑", "浅色", "字体", "图标", "布局", "闪烁", "顶栏", "侧栏", "滚动", "动画",
            "ui", "ux", "view", "canvas", "layout", "theme", "dark", "icon", "sheet", "header",
        ]) {
            return .ui
        }
        if containsAny(corpus, keywords: [
            "数据", "同步", "缓存", "存储", "数据库", "网络", "直连", "接口", "协议", "模型",
            "加密", "密钥", "隐私", "离线", "健康", "icloud", "cloudkit", "keychain", "sqlite",
            "sync", "cache", "store", "network", "api", "model", "data", "payload", "relay",
        ]) {
            return .data
        }
        return .logic
    }

    /// 根据功能标题与分支名自动归类到对应业务大抽屉
    public static func classifyCategory(title: String, branchHint: String? = nil) -> LunaMainDrawerCategory {
        let corpus = "\(title) \(branchHint ?? "")".lowercased()
        if containsAny(corpus, keywords: [
            "白板", "看板", "画布", "轨道", "分支", "主线", "抽屉", "协同", "黑板",
            "board", "whiteboard", "mindmap", "metro", "canvas", "collab",
        ]) {
            return .workspace
        }
        if containsAny(corpus, keywords: [
            "对话", "聊天", "语音", "输入", "粘贴", "附件", "流式", "回复", "通知", "会话", "卡片",
            "chat", "voice", "stt", "composer", "stream", "message", "thread", "widget", "markdown",
        ]) {
            return .interaction
        }
        if containsAny(corpus, keywords: [
            "同步", "网络", "数据", "缓存", "直连", "健康", "加密", "中转", "存储", "数据库",
            "sync", "network", "icloud", "health", "relay", "data", "e2ee", "store", "cache",
        ]) {
            return .dataSync
        }
        return .coreInfra
    }

    // MARK: - 内部组装：左半边大衣柜

    private static func collectMainlineDrawerItems(
        branch: LunaMindmapBranch,
        mergedTasks: [LunaMindmapTaskNode]
    ) -> [LunaMainDrawerItem] {
        var items: [LunaMainDrawerItem] = []
        var seenTitles = Set<String>()

        for task in mergedTasks {
            let lane = LunaGitMetroPresentation.lane(for: task)
            let isNewlyMerged = (lane == .mergedUnreleased)
            let branchHint = task.gitBranches.first?.branchName
            let layer = classifyLayer(title: task.title, branchHint: branchHint)
            let normalized = normalizeTitleKey(task.title)
            seenTitles.insert(normalized)
            items.append(LunaMainDrawerItem(
                id: "task-\(task.id)",
                title: task.title,
                layer: layer,
                isNewlyMerged: isNewlyMerged,
                releaseTag: task.gitReleaseBuild.map { "Build \($0)" },
                sourceTask: task
            ))
        }

        let defaultBuild = branch.mainline?.latestReleaseBuild ?? branch.latestReleaseBuild
        let recentCommits = collectAllRecentCommits(for: branch)
        for commit in recentCommits {
            let cleanTitle = commit.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }
            let key = normalizeTitleKey(cleanTitle)
            if seenTitles.contains(key) { continue }
            seenTitles.insert(key)
            let layer = classifyLayer(title: cleanTitle, branchHint: commit.rawSubject)
            let commitBuild = nonEmpty(commit.releaseBuild)
            let isReleased = commit.isInLatestRelease || commitBuild != nil
            let releaseTag = commitBuild.map { "Build \($0)" }
                ?? (commit.isInLatestRelease ? nonEmpty(defaultBuild).map { "Build \($0)" } : nil)
            items.append(LunaMainDrawerItem(
                id: "commit-\(commit.id)",
                title: cleanTitle,
                layer: layer,
                isNewlyMerged: !isReleased,
                releaseTag: releaseTag,
                sourceTask: nil
            ))
        }

        return items
    }

    private static func groupIntoModules(
        branchId: String,
        items: [LunaMainDrawerItem]
    ) -> [LunaMainDrawerModule] {
        var buckets: [LunaMainDrawerCategory: [LunaMainDrawerItem]] = [:]
        for item in items {
            let hint = item.sourceTask?.gitBranches.first?.branchName
            let cat = classifyCategory(title: item.title, branchHint: hint)
            buckets[cat, default: []].append(item)
        }

        return LunaMainDrawerCategory.allCases
            .sorted { $0.sortRank < $1.sortRank }
            .compactMap { cat in
                guard let catItems = buckets[cat], !catItems.isEmpty else { return nil }
                var byLayer: [LunaMainDrawerLayer: [LunaMainDrawerItem]] = [:]
                for item in catItems {
                    byLayer[item.layer, default: []].append(item)
                }
                return LunaMainDrawerModule(
                    id: "drawer-\(branchId)-\(cat.rawValue)",
                    category: cat,
                    bilingualTitle: cat.bilingualTitle,
                    shortTitle: cat.shortTitle,
                    symbolName: cat.symbolName,
                    toneHex: cat.toneHex,
                    totalCount: catItems.count,
                    newlyMergedCount: catItems.filter(\.isNewlyMerged).count,
                    itemsByLayer: byLayer
                )
            }
    }

    // MARK: - 内部组装：右半边里程碑 Tag 小旗子 + 折叠胶囊

    private static func buildTagMilestones(
        branch: LunaMindmapBranch,
        mergedTasks: [LunaMindmapTaskNode]
    ) -> [LunaTimelineTagMilestone] {
        var milestones: [LunaTimelineTagMilestone] = []
        let recentCommits = collectAllRecentCommits(for: branch)

        let pendingEntries = buildPendingEntries(mergedTasks: mergedTasks, recentCommits: recentCommits)
        if !pendingEntries.isEmpty {
            milestones.append(LunaTimelineTagMilestone(
                id: "tag-\(branch.id)-pending",
                bilingualTagTitle: "待发版里程碑（Next Release）",
                tagLabel: "待发版",
                isPendingRelease: true,
                capsuleTitle: "刚并入主线（Merged）· \(pendingEntries.count) 项",
                commits: pendingEntries,
                toneHex: LunaGitMetroLaneKind.mergedUnreleased.toneHex
            ))
        }

        let releasedGroups = buildReleasedGroups(branch: branch, mergedTasks: mergedTasks, recentCommits: recentCommits)
        milestones.append(contentsOf: releasedGroups)

        return milestones
    }

    private static func buildPendingEntries(
        mergedTasks: [LunaMindmapTaskNode],
        recentCommits: [LunaMainlineMergedSummary]
    ) -> [LunaTimelineCommitEntry] {
        var entries: [LunaTimelineCommitEntry] = []
        var seen = Set<String>()
        for task in mergedTasks where LunaGitMetroPresentation.lane(for: task) == .mergedUnreleased {
            let key = normalizeTitleKey(task.title)
            seen.insert(key)
            entries.append(LunaTimelineCommitEntry(
                id: "pend-task-\(task.id)",
                summary: task.title,
                shortSha: nil,
                isReleased: false,
                sourceTask: task
            ))
        }
        for commit in recentCommits where !commit.isInLatestRelease && nonEmpty(commit.releaseBuild) == nil {
            let text = commit.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !seen.contains(normalizeTitleKey(text)) else { continue }
            seen.insert(normalizeTitleKey(text))
            entries.append(LunaTimelineCommitEntry(
                id: "pend-commit-\(commit.id)",
                summary: text,
                shortSha: commit.sha.map { String($0.prefix(7)) },
                isReleased: false,
                sourceTask: nil
            ))
        }
        return entries
    }

    private static func buildReleasedGroups(
        branch: LunaMindmapBranch,
        mergedTasks: [LunaMindmapTaskNode],
        recentCommits: [LunaMainlineMergedSummary]
    ) -> [LunaTimelineTagMilestone] {
        let defaultBuild = branch.mainline?.latestReleaseBuild ?? branch.latestReleaseBuild
        let fallbackTag = nonEmpty(defaultBuild).map { "Build \($0)" } ?? "当前正式版"
        var grouped: [String: [LunaTimelineCommitEntry]] = [:]
        var order: [String] = []
        var seen = Set<String>()

        appendReleasedTasks(
            mergedTasks,
            fallbackTag: fallbackTag,
            grouped: &grouped,
            order: &order,
            seen: &seen
        )
        appendReleasedCommits(
            recentCommits,
            fallbackTag: fallbackTag,
            grouped: &grouped,
            order: &order,
            seen: &seen
        )
        for milestone in collectAllReleaseMilestones(for: branch) {
            guard let build = nonEmpty(milestone.build) else { continue }
            let tag = "Build \(build)"
            if grouped[tag] == nil {
                order.append(tag)
                grouped[tag] = []
            }
        }

        return sortedReleaseTags(order).map { tag in
            let entries = grouped[tag] ?? []
            return LunaTimelineTagMilestone(
                id: "tag-\(branch.id)-\(tag)",
                bilingualTagTitle: "里程碑小旗 · \(tag)（Tag）",
                tagLabel: tag,
                isPendingRelease: false,
                capsuleTitle: "日常小提交（Commits）· \(entries.count) 笔",
                commits: entries,
                toneHex: LunaGitMetroLaneKind.released.toneHex
            )
        }
    }

    private static func appendReleasedTasks(
        _ mergedTasks: [LunaMindmapTaskNode],
        fallbackTag: String,
        grouped: inout [String: [LunaTimelineCommitEntry]],
        order: inout [String],
        seen: inout Set<String>
    ) {
        for task in mergedTasks where LunaGitMetroPresentation.lane(for: task) == .released {
            let tag = nonEmpty(task.gitReleaseBuild).map { "Build \($0)" } ?? fallbackTag
            seen.insert(normalizeTitleKey(task.title))
            if grouped[tag] == nil { order.append(tag) }
            grouped[tag, default: []].append(LunaTimelineCommitEntry(
                id: "rel-task-\(task.id)",
                summary: task.title,
                shortSha: nil,
                isReleased: true,
                sourceTask: task
            ))
        }
    }

    private static func appendReleasedCommits(
        _ recentCommits: [LunaMainlineMergedSummary],
        fallbackTag: String,
        grouped: inout [String: [LunaTimelineCommitEntry]],
        order: inout [String],
        seen: inout Set<String>
    ) {
        for commit in recentCommits where commit.isInLatestRelease || nonEmpty(commit.releaseBuild) != nil {
            let text = commit.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !seen.contains(normalizeTitleKey(text)) else { continue }
            seen.insert(normalizeTitleKey(text))
            let tag = nonEmpty(commit.releaseBuild).map { "Build \($0)" } ?? fallbackTag
            if grouped[tag] == nil { order.append(tag) }
            grouped[tag, default: []].append(LunaTimelineCommitEntry(
                id: "rel-commit-\(commit.id)",
                summary: text,
                shortSha: commit.sha.map { String($0.prefix(7)) },
                isReleased: true,
                sourceTask: nil
            ))
        }
    }

    private static func collectAllReleaseMilestones(for branch: LunaMindmapBranch) -> [LunaMainlineReleaseMilestone] {
        if branch.mainlineRepos.count > 1 {
            return branch.mainlineRepos.flatMap { $0.mainline?.releaseMilestones ?? [] }
        }
        return branch.mainline?.releaseMilestones ?? []
    }

    private static func sortedReleaseTags(_ tags: [String]) -> [String] {
        let indexed = Array(tags.enumerated())
        return indexed.sorted { lhs, rhs in
            let leftBuild = extractBuildNumber(from: lhs.element)
            let rightBuild = extractBuildNumber(from: rhs.element)
            if let leftBuild, let rightBuild, leftBuild != rightBuild {
                return leftBuild > rightBuild
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func extractBuildNumber(from tag: String) -> String? {
        guard tag.hasPrefix("Build ") else { return nil }
        let value = String(tag.dropFirst("Build ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func collectAllRecentCommits(for branch: LunaMindmapBranch) -> [LunaMainlineMergedSummary] {
        if branch.mainlineRepos.count > 1 {
            return branch.mainlineRepos.flatMap { $0.mainline?.recentMergedSummaries ?? [] }
        }
        return branch.mainline?.recentMergedSummaries ?? []
    }

    private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }

    private static func normalizeTitleKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
