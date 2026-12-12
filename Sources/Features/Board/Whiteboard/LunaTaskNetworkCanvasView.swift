import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 方案 B：融合自适应思维导图任务看板（iPhone 原生缩进树 + Mac/iPad 横向 xyflow 导图 + 右侧原生抽屉）

struct LunaTaskNetworkCanvasView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    let boardItems: [LunaMausUnifiedBoardItem]
    let collabGroups: [LunaBoardCollabGroup]
    let onOpenTaskDetail: (LunaMausUnifiedBoardItem) -> Void
    var onOpenCollabGroup: ((LunaBoardCollabGroup) -> Void)? = nil
    let onResumeGroup: (LunaBoardCollabGroup) -> Void
    var onRefresh: (() async -> Void)? = nil
    let onSwitchToFreeformSticky: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(LunaStore.self) private var appStore
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    // 核心状态（老板视角：默认按项目 / 一键切按时间 + 只看等我拍板 + 活跃展开/已完成折叠）
    @State private var groupingMode: LunaMindmapGroupingMode = .byProject
    @State private var onlyBlocked: Bool = false
    @State private var branchExpandOverrides: [String: Bool] = [:]

    // iPhone 竖屏默认原生树，可主动切全景导图；Mac/iPad 默认横向导图，异常 1 秒自动降级原生树
    @State private var preferPanoramicCanvasOnCompact: Bool = false
    @State private var preferNativeTreeOnWide: Bool = false

    @State private var showMiniMap: Bool = {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }()
    @State private var fitRequestToken: Int = 0
    @State private var reloadToken: Int = 0
    @State private var webViewFailed: Bool = false
    @State private var webViewReady: Bool = false
    @State private var fallbackNoticeText: String? = nil
    @State private var canvasWatchdogTask: Task<Void, Never>? = nil
    @State private var isManualRefreshing: Bool = false

    // 团队协同黑板与三级项目总览实时缓存（401/403 鉴权失败即清空禁走缓存；旧接口 404 时静默降级）
    @State private var liveCollabContexts: [String: LunaTaskNetworkCollabContext] = [:]
    @State private var liveBlackboards: [LunaCollabBlackboardDTO] = []
    @State private var liveBlackboardDetails: [String: LunaCollabBlackboardDTO] = [:]
    @State private var liveProjectsOverview: LunaProjectsOverviewResponse? = nil
    @State private var projectsOverviewLastFetchedAt: Date? = nil
    @State private var expandedFeatureNodeIds: Set<String> = []
    @State private var blackboardsLastFetchedAt: Date? = nil
    @State private var blackboardFetchedAt: [String: Date] = [:]
    @State private var loadingBlackboardGroupIds: Set<String> = []
    @State private var blackboardPrefetchTask: Task<Void, Never>? = nil
    @State private var openingArtifactId: String? = nil
    @State private var artifactErrorMessage: String? = nil
    @State private var lastFailedPreview: (artifact: LunaCollabArtifactItem, group: LunaBoardCollabGroup?)? = nil
    @State private var blackboardAuthRejected: Bool = false

    // 详情抽屉目标：iPhone 弹底部 Sheet，Mac/iPad 宽屏右侧内嵌抽屉
    @State private var selectedNodeDrawer: SelectedNodeDrawerTarget? = nil

    private struct SelectedNodeDrawerTarget: Identifiable {
        let id: String
        let taskNode: LunaMindmapTaskNode?
        let item: LunaMausUnifiedBoardItem?
        let group: LunaBoardCollabGroup?
        let blackboardTaskId: String?
        let artifacts: [LunaCollabArtifactItem]
        let isInterrupted: Bool
    }

    private var isCompactPhoneLayout: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    private var shouldRenderPanoramicCanvas: Bool {
        if webViewFailed { return false }
        if isCompactPhoneLayout {
            return preferPanoramicCanvasOnCompact
        } else {
            return !preferNativeTreeOnWide
        }
    }

    private var collabGroupsSignature: String {
        collabGroups.prefix(LunaUIConfigStore.shared.current.board.collabGroupsLimit).map(\.id).joined(separator: ",")
    }

    private var collabContexts: [String: LunaTaskNetworkCollabContext] {
        // 401/403 鉴权失败严禁降级展示旧缓存数据
        if blackboardAuthRejected { return [:] }
        var map: [String: LunaTaskNetworkCollabContext] = [:]
        for group in collabGroups {
            if let live = liveCollabContexts[group.id] {
                map[group.id] = live
            } else if let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: group.id) {
                map[group.id] = LunaTaskNetworkCollabContext(
                    flowStages: [],
                    handoffs: [],
                    artifacts: snap.artifacts
                )
            }
        }
        return map
    }

    private var mindmapTree: LunaMindmapTree {
        LunaTaskMindmapBuilder.buildTree(
            boardItems: boardItems,
            collabGroups: collabGroups,
            collabContexts: collabContexts,
            blackboards: blackboardAuthRejected ? [] : liveBlackboards,
            projectsOverview: blackboardAuthRejected ? nil : liveProjectsOverview,
            groupingMode: groupingMode,
            onlyBlocked: onlyBlocked
        )
    }

    private func effectiveCollapsedBranchIds(for tree: LunaMindmapTree) -> Set<String> {
        var collapsed = Set<String>()
        for branch in tree.branches {
            let expanded = onlyBlocked
                ? true
                : (branchExpandOverrides[branch.id] ?? branch.defaultExpanded)
            if !expanded {
                collapsed.insert(branch.id)
            }
        }
        return collapsed
    }

    private func mindmapGraphPayload(for tree: LunaMindmapTree) -> LunaMindmapGraphPayload {
        LunaTaskMindmapBuilder.buildXYFlowPayload(
            tree: tree,
            collapsedBranchIds: effectiveCollapsedBranchIds(for: tree),
            expandedFeatureIds: expandedFeatureNodeIds,
            isDark: colorScheme == .dark,
            showMiniMap: showMiniMap
        )
    }

    private func payloadJSON(for tree: LunaMindmapTree) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: mindmapGraphPayload(for: tree).payload),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"nodes\":[],\"edges\":[]}"
        }
        return str
    }

    var body: some View {
        let tree = mindmapTree
        HStack(spacing: 0) {
            ZStack(alignment: .top) {
                if !shouldRenderPanoramicCanvas {
                    nativeFallbackListView(tree: tree)
                } else if tree.branches.isEmpty {
                    emptyFilterStateView(tree: tree)
                } else {
                    ZStack(alignment: .topLeading) {
                        LunaTaskNetworkWebViewRepresentable(
                            payloadJSON: payloadJSON(for: tree),
                            fitRequestToken: fitRequestToken,
                            reloadToken: reloadToken,
                            onReady: {
                                webViewReady = true
                                canvasWatchdogTask?.cancel()
                                canvasWatchdogTask = nil
                            },
                            onToggleBranch: { branchId in
                                toggleBranch(branchId, in: tree)
                            },
                            onToggleFeatureBranches: { nodeId in
                                toggleFeatureBranches(nodeId)
                            },
                            onSelectTaskNode: { itemId, groupId in
                                handleSelectTaskNode(itemId: itemId, groupId: groupId, tree: tree)
                            },
                            onOpenTaskConversation: { itemId, groupId in
                                handleDoubleTapOpenConversation(itemId: itemId, groupId: groupId)
                            },
                            onSelectTaskGroup: { groupId in
                                handleSelectTaskGroup(groupId: groupId, tree: tree)
                            },
                            onLoadFailed: {
                                triggerCanvasFallback(reason: "全景图加载慢了，已切到简洁树视图")
                            }
                        )
                        .ignoresSafeArea(edges: .bottom)
                    }
                    .onAppear {
                        startCanvasWatchdogIfNeeded()
                    }
                    .onChange(of: reloadToken) { _, _ in
                        startCanvasWatchdogIfNeeded()
                    }
                }

                // 顶部极简原生控制条（严格主控 ≤ 3：时间范围分段 + 只看卡点 + 一键居中/更多）
                topNativeControlBar(tree: tree)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Mac / iPad 宽屏右侧原生详情抽屉（单击节点查看，不丢全局思维导图视野）
            if !isCompactPhoneLayout, let target = selectedNodeDrawer,
               let taskNode = resolvedDrawerTaskNode(for: target, tree: tree) {
                let liveArtifacts = resolvedDrawerArtifacts(for: target)
                let loadingKey = target.blackboardTaskId ?? target.group?.id ?? ""
                let isLoadingBB = !loadingKey.isEmpty && loadingBlackboardGroupIds.contains(loadingKey)
                let hasConversation = (target.item != nil || target.group != nil)
                Divider()
                LunaMindmapSideDetailDrawer(
                    task: taskNode,
                    artifacts: liveArtifacts,
                    isLoadingBlackboard: isLoadingBB,
                    openingArtifactId: openingArtifactId,
                    artifactErrorMessage: artifactErrorMessage,
                    onPreviewArtifact: { art in
                        Task { await previewBlackboardArtifact(art, group: target.group) }
                    },
                    onRetryPreviewArtifact: lastFailedPreview.map { failed in
                        {
                            Task { await previewBlackboardArtifact(failed.artifact, group: failed.group) }
                        }
                    },
                    onClose: {
                        withAnimation(LunaMotion.snappy) {
                            selectedNodeDrawer = nil
                        }
                    },
                    onJumpToConversation: hasConversation ? {
                        jumpDirectlyToConversation(item: target.item, group: target.group)
                    } : nil,
                    onOpenFullDetail: hasConversation ? {
                        if let item = target.item {
                            onOpenTaskDetail(item)
                        } else if let group = target.group {
                            onOpenCollabGroup?(group)
                        }
                    } : nil,
                    onResumeGroup: target.group.map { grp in
                        {
                            onResumeGroup(grp)
                        }
                    }
                )
                .frame(width: 340)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .background(Color.lunaDynamic(light: 0xF8F8FA, dark: 0x0B0B0D))
        .onAppear {
            startBlackboardPrefetch(force: false)
        }
        .onChange(of: collabGroupsSignature) { _, _ in
            startBlackboardPrefetch(force: false)
        }
        .onDisappear {
            canvasWatchdogTask?.cancel()
            canvasWatchdogTask = nil
            blackboardPrefetchTask?.cancel()
            blackboardPrefetchTask = nil
        }
        #if os(iOS)
        .sheet(item: Binding(
            get: { isCompactPhoneLayout ? selectedNodeDrawer : nil },
            set: { if $0 == nil { selectedNodeDrawer = nil } }
        )) { target in
            let liveTask = resolvedDrawerTaskNode(for: target, tree: mindmapTree)
            let liveArtifacts = resolvedDrawerArtifacts(for: target)
            let loadingKey = target.blackboardTaskId ?? target.group?.id ?? ""
            let isLoadingBB = !loadingKey.isEmpty && loadingBlackboardGroupIds.contains(loadingKey)
            let hasConversation = (target.item != nil || target.group != nil)
            LunaTaskNetworkNodeDrawerSheet(
                item: target.item,
                group: target.group,
                taskNode: liveTask,
                artifacts: liveArtifacts,
                isInterrupted: target.isInterrupted,
                isLoadingBlackboard: isLoadingBB,
                openingArtifactId: openingArtifactId,
                artifactErrorMessage: artifactErrorMessage,
                onPreviewArtifact: { art in
                    Task { await previewBlackboardArtifact(art, group: target.group) }
                },
                onRetryPreviewArtifact: lastFailedPreview.map { failed in
                    {
                        Task { await previewBlackboardArtifact(failed.artifact, group: failed.group) }
                    }
                },
                onOpenFullDetail: hasConversation ? {
                    selectedNodeDrawer = nil
                    if let item = target.item {
                        onOpenTaskDetail(item)
                    } else if let group = target.group {
                        onOpenCollabGroup?(group)
                    }
                } : nil,
                onJumpToConversation: hasConversation ? {
                    selectedNodeDrawer = nil
                    jumpDirectlyToConversation(item: target.item, group: target.group)
                } : nil,
                onResumeGroup: target.group.map { grp in
                    {
                        selectedNodeDrawer = nil
                        onResumeGroup(grp)
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #endif
    }

    // MARK: - 顶栏（严格 ≤ 3 主控件，遵循 apple-pm-ux v2）

    @ViewBuilder
    private func topNativeControlBar(tree: LunaMindmapTree) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                LunaBoardModeSegmentedSwitch(mode: $displayMode)
                Spacer(minLength: 8)
                threeStateFilterCapsule(tree: tree)
                Spacer(minLength: 8)
                rightUtilityControls(tree: tree)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    LunaBoardModeSegmentedSwitch(mode: $displayMode)
                    Spacer(minLength: 4)
                    rightUtilityControls(tree: tree)
                }
                threeStateFilterCapsule(tree: tree)
            }
        }
    }

    /// 顶部双视角极简分段器（按项目 | 按时间）
    private func threeStateFilterCapsule(tree: LunaMindmapTree) -> some View {
        HStack(spacing: 2) {
            ForEach(LunaMindmapGroupingMode.allCases) { mode in
                let isSelected = groupingMode == mode
                Button {
                    guard groupingMode != mode else { return }
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        groupingMode = mode
                        branchExpandOverrides.removeAll()
                    }
                    fitRequestToken &+= 1
                } label: {
                    Text(mode.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.white : LunaColors.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? LunaColors.accent : Color.clear,
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
        .accessibilityLabel("切换分组视角，当前为\(groupingMode.title)")
    }

    private func rightUtilityControls(tree: LunaMindmapTree) -> some View {
        HStack(spacing: 6) {
            // 主控 2：只看等我拍板（开启后跨项目/时间只显示等你拍板或受阻节点）
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    onlyBlocked.toggle()
                }
                fitRequestToken &+= 1
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(onlyBlocked ? Color.white : (tree.blockedCount > 0 ? LunaColors.warning : LunaColors.secondaryText))
                        .frame(width: 6, height: 6)
                    Text("只看等我拍板")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if tree.blockedCount > 0 {
                        Text("\(tree.blockedCount)")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .opacity(onlyBlocked ? 0.92 : 0.85)
                    }
                }
                .foregroundStyle(onlyBlocked ? Color.white : LunaColors.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    onlyBlocked
                        ? AnyShapeStyle(LunaColors.warning)
                        : AnyShapeStyle(.regularMaterial),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        onlyBlocked ? Color.clear : LunaColors.separator.opacity(0.6),
                        lineWidth: 0.6
                    )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(onlyBlocked ? "关闭只看等我拍板" : "开启只看等我拍板")

            // 主控 3：Mac/画布态为一键居中（Cmd+0），否则收进 ··· 菜单保持首屏主控 ≤ 3
            if shouldRenderPanoramicCanvas {
                Button {
                    LunaHaptics.selection()
                    fitRequestToken &+= 1
                } label: {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .frame(width: 34, height: 34)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help("一键居中 (⌘0)")
                .accessibilityLabel("一键居中")
            }

            // 低频操作折叠进 ··· 菜单
            Menu {
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        if isCompactPhoneLayout {
                            preferPanoramicCanvasOnCompact.toggle()
                        } else {
                            preferNativeTreeOnWide.toggle()
                        }
                        if shouldRenderPanoramicCanvas {
                            webViewFailed = false
                            fallbackNoticeText = nil
                        }
                    }
                } label: {
                    Label(
                        shouldRenderPanoramicCanvas ? "切到简洁树视图" : "切换全景导图",
                        systemImage: shouldRenderPanoramicCanvas ? "list.bullet.indent" : "point.3.connected.trianglepath.dotted"
                    )
                }

                if shouldRenderPanoramicCanvas {
                    Toggle("显示小地图", isOn: $showMiniMap)
                }

                Divider()

                if let onRefresh {
                    Button {
                        guard !isManualRefreshing else { return }
                        isManualRefreshing = true
                        Task {
                            await onRefresh()
                            await MainActor.run {
                                isManualRefreshing = false
                                blackboardAuthRejected = false
                                startBlackboardPrefetch(force: true)
                                fitRequestToken &+= 1
                            }
                        }
                    } label: {
                        Label("刷新工作总览", systemImage: "arrow.clockwise")
                    }
                }

                Button {
                    onSwitchToFreeformSticky()
                } label: {
                    Label("切到自由便签白板", systemImage: "note.text")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
            .accessibilityLabel("更多总览选项")
        }
    }

    // MARK: - 1 秒看门狗自动降级（防白屏）

    private func startCanvasWatchdogIfNeeded() {
        canvasWatchdogTask?.cancel()
        webViewReady = false
        canvasWatchdogTask = Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if !webViewReady && shouldRenderPanoramicCanvas {
                    triggerCanvasFallback(reason: "全景图加载慢了，已切到简洁树视图")
                }
            }
        }
    }

    private func triggerCanvasFallback(reason: String) {
        canvasWatchdogTask?.cancel()
        canvasWatchdogTask = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            fallbackNoticeText = reason
            webViewFailed = true
        }
    }

    private func retryPanoramicCanvas() {
        withAnimation(.easeInOut(duration: 0.2)) {
            fallbackNoticeText = nil
            webViewFailed = false
            if isCompactPhoneLayout {
                preferPanoramicCanvasOnCompact = true
            } else {
                preferNativeTreeOnWide = false
            }
            reloadToken &+= 1
        }
    }

    // MARK: - 分支折叠与节点点击处理

    private func toggleBranch(_ branchId: String, in tree: LunaMindmapTree) {
        guard !branchId.isEmpty else { return }
        LunaHaptics.selection()
        let defaultExp = tree.branches.first(where: { $0.id == branchId })?.defaultExpanded ?? true
        let currentlyExpanded = branchExpandOverrides[branchId] ?? defaultExp
        withAnimation(LunaMotion.snappy) {
            branchExpandOverrides[branchId] = !currentlyExpanded
        }
        fitRequestToken &+= 1
    }

    private func toggleFeatureBranches(_ nodeId: String) {
        guard !nodeId.isEmpty else { return }
        LunaHaptics.selection()
        withAnimation(LunaMotion.snappy) {
            if expandedFeatureNodeIds.contains(nodeId) {
                expandedFeatureNodeIds.remove(nodeId)
            } else {
                expandedFeatureNodeIds.insert(nodeId)
            }
        }
    }

    private func handleSelectTaskNode(itemId: String, groupId: String, tree: LunaMindmapTree) {
        LunaHaptics.selection()
        if itemId.hasPrefix("mainline:") { toggleFeatureBranches(String(itemId.dropFirst(9))); return }
        if itemId.hasPrefix("feature:") {
            let matchedTaskNode = tree.branches.flatMap(\.tasks).first(where: { $0.itemId == itemId })
            if let matchedTaskNode, !matchedTaskNode.gitBranches.isEmpty { toggleFeatureBranches(matchedTaskNode.id) }
            openDrawer(taskNode: matchedTaskNode, item: nil, group: nil, blackboardTaskId: matchedTaskNode?.blackboardTaskId)
            return
        }
        if itemId.hasPrefix("bb:") {
            let bbId = String(itemId.dropFirst(3))
            let matchedTaskNode = tree.branches.flatMap(\.tasks).first(where: { $0.blackboardTaskId == bbId || $0.itemId == itemId })
            if let matchedTaskNode, matchedTaskNode.isProjectFeatureNode, !matchedTaskNode.gitBranches.isEmpty {
                toggleFeatureBranches(matchedTaskNode.id)
            }
            openDrawer(taskNode: matchedTaskNode, item: nil, group: nil, blackboardTaskId: bbId)
            return
        }
        let matchedItem = boardItems.first(where: { $0.id == itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == groupId })
            ?? collabGroups.first(where: { grp in grp.members.contains(where: { $0.item.id == itemId }) })
        let matchedTaskNode = tree.branches
            .flatMap(\.tasks)
            .first(where: {
                (!groupId.isEmpty && $0.groupId == groupId) || (!itemId.isEmpty && $0.itemId == itemId)
            })
        openDrawer(taskNode: matchedTaskNode, item: matchedItem, group: matchedGroup)
    }

    private func handleSelectTaskGroup(groupId: String, tree: LunaMindmapTree) {
        LunaHaptics.selection()
        guard let group = collabGroups.first(where: { $0.id == groupId }) else { return }
        let matchedTaskNode = tree.branches.flatMap(\.tasks).first(where: { $0.groupId == groupId })
        openDrawer(taskNode: matchedTaskNode, item: group.members.first?.item, group: group)
    }

    private func handleSelectMindmapTask(_ task: LunaMindmapTaskNode) {
        if task.isProjectFeatureNode {
            openDrawer(taskNode: task, item: nil, group: nil, blackboardTaskId: task.blackboardTaskId)
            return
        }
        if let bbId = task.blackboardTaskId, !bbId.isEmpty {
            openDrawer(taskNode: task, item: nil, group: nil, blackboardTaskId: bbId)
            return
        }
        let matchedItem = boardItems.first(where: { $0.id == task.itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == task.groupId })
        openDrawer(taskNode: task, item: matchedItem, group: matchedGroup)
    }

    private func handlePrimaryActionForTask(_ task: LunaMindmapTaskNode) {
        if let bbId = task.blackboardTaskId, !bbId.isEmpty {
            openDrawer(taskNode: task, item: nil, group: nil, blackboardTaskId: bbId)
            return
        }
        let matchedItem = boardItems.first(where: { $0.id == task.itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == task.groupId })
        if task.isInterrupted, let grp = matchedGroup {
            onResumeGroup(grp)
            return
        }
        jumpDirectlyToConversation(item: matchedItem, group: matchedGroup)
    }

    private func handleDoubleTapOpenConversation(itemId: String, groupId: String) {
        LunaHaptics.selection()
        if itemId.hasPrefix("bb:") {
            let bbId = String(itemId.dropFirst(3))
            let matchedTaskNode = mindmapTree.branches.flatMap(\.tasks).first(where: { $0.blackboardTaskId == bbId || $0.itemId == itemId })
            openDrawer(taskNode: matchedTaskNode, item: nil, group: nil, blackboardTaskId: bbId)
            return
        }
        let matchedItem = boardItems.first(where: { $0.id == itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == groupId })
            ?? collabGroups.first(where: { grp in grp.members.contains(where: { $0.item.id == itemId }) })
        jumpDirectlyToConversation(item: matchedItem, group: matchedGroup)
    }

    private func openDrawer(
        taskNode: LunaMindmapTaskNode?,
        item: LunaMausUnifiedBoardItem?,
        group: LunaBoardCollabGroup?,
        blackboardTaskId: String? = nil
    ) {
        artifactErrorMessage = nil
        lastFailedPreview = nil
        let effectiveBBId = blackboardTaskId ?? taskNode?.blackboardTaskId
        let artifacts = resolvedArtifacts(for: group, item: item, blackboardTaskId: effectiveBBId)
        let isInterrupted = taskNode?.isInterrupted
            ?? group?.members.first(where: { $0.item.id == item?.id })?.isInterrupted
            ?? false
        withAnimation(LunaMotion.snappy) {
            selectedNodeDrawer = SelectedNodeDrawerTarget(
                id: "node-\(effectiveBBId ?? item?.id ?? group?.id ?? UUID().uuidString)",
                taskNode: taskNode,
                item: item,
                group: group,
                blackboardTaskId: effectiveBBId,
                artifacts: artifacts,
                isInterrupted: isInterrupted
            )
        }
        if let bbId = effectiveBBId, !bbId.isEmpty {
            Task {
                await fetchBlackboardDetail(taskId: bbId)
            }
        } else if let group {
            Task {
                await fetchBlackboard(for: group, force: false)
            }
        }
    }

    private func resolvedDrawerTaskNode(for target: SelectedNodeDrawerTarget, tree: LunaMindmapTree) -> LunaMindmapTaskNode? {
        if let nodeId = target.taskNode?.id, !nodeId.isEmpty,
           let liveNode = tree.branches.flatMap(\.tasks).first(where: { $0.id == nodeId }) {
            return liveNode
        }
        if let bbId = target.blackboardTaskId, !bbId.isEmpty,
           let liveNode = tree.branches.flatMap(\.tasks).first(where: { $0.blackboardTaskId == bbId }) {
            return liveNode
        }
        if let gid = target.group?.id, !gid.isEmpty,
           let liveNode = tree.branches.flatMap(\.tasks).first(where: { $0.groupId == gid }) {
            return liveNode
        }
        if let iid = target.item?.id, !iid.isEmpty,
           let liveNode = tree.branches.flatMap(\.tasks).first(where: { $0.itemId == iid }) {
            return liveNode
        }
        return target.taskNode
    }

    private func resolvedDrawerArtifacts(for target: SelectedNodeDrawerTarget) -> [LunaCollabArtifactItem] {
        let live = resolvedArtifacts(for: target.group, item: target.item, blackboardTaskId: target.blackboardTaskId)
        return live.isEmpty ? target.artifacts : live
    }

    private func resolvedArtifacts(
        for group: LunaBoardCollabGroup?,
        item: LunaMausUnifiedBoardItem?,
        blackboardTaskId: String? = nil
    ) -> [LunaCollabArtifactItem] {
        guard !blackboardAuthRejected else { return [] }
        if let bbId = blackboardTaskId, !bbId.isEmpty {
            if let detail = liveBlackboardDetails[bbId] {
                return Array(detail.toArtifactItems().prefix(LunaUIConfigStore.shared.current.board.canvasArtifactsLimit))
            }
            if let bb = liveBlackboards.first(where: { $0.resolvedTaskId == bbId }) {
                return Array(bb.toArtifactItems().prefix(LunaUIConfigStore.shared.current.board.canvasArtifactsLimit))
            }
            return []
        }
        guard let gid = group?.id else { return [] }
        let sourceArtifacts: [LunaCollabArtifactItem]
        if let live = liveCollabContexts[gid] {
            sourceArtifacts = live.artifacts
        } else if let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: gid) {
            sourceArtifacts = snap.artifacts
        } else {
            return []
        }
        if sourceArtifacts.isEmpty { return [] }
        let tid = item?.threadId ?? ""
        let botName = item?.bot?.name.lowercased() ?? ""
        // 优先返回整个协同黑板的文档，若单点到某成员且有专属文档则置前
        let scoped = sourceArtifacts.filter { art in
            if !tid.isEmpty, art.threadId == tid { return true }
            if !botName.isEmpty, art.botName?.lowercased() == botName { return true }
            return false
        }
        if scoped.isEmpty { return Array(sourceArtifacts.prefix(LunaUIConfigStore.shared.current.board.scopedArtifactsLimit)) }
        let scopedIds = Set(scoped.map(\.id))
        let rest = sourceArtifacts.filter { !scopedIds.contains($0.id) }
        return Array((scoped + rest).prefix(LunaUIConfigStore.shared.current.board.scopedArtifactsLimit))
    }

    // MARK: - 协同黑板实时拉取与原生 Markdown 一键预览

    private func startBlackboardPrefetch(force: Bool) {
        blackboardPrefetchTask?.cancel()
        let groupsToLoad = Array(collabGroups.prefix(LunaUIConfigStore.shared.current.board.collabGroupsLimit))
        blackboardPrefetchTask = Task {
            // 0. 拉取三级项目总览（GET /api/projects/overview，旧后端 404 或未配置时静默降级）
            await fetchProjectsOverview(force: force)
            if Task.isCancelled { return }
            let rejectedAfterOverview = await MainActor.run { blackboardAuthRejected }
            if rejectedAfterOverview { return }
            // 1. 拉取全局团队协同黑板列表（GET /api/collab/blackboards，旧后端 404 时静默隐藏）
            await fetchGlobalBlackboards(force: force)
            if Task.isCancelled { return }
            let rejected = await MainActor.run { blackboardAuthRejected }
            if rejected { return }
            // 2. 补充拉取活跃协同任务组的进度与产物
            for group in groupsToLoad {
                if Task.isCancelled { return }
                let stillRejected = await MainActor.run { blackboardAuthRejected }
                if stillRejected { return }
                await fetchBlackboard(for: group, force: force)
            }
        }
    }

    @MainActor
    private func fetchProjectsOverview(force: Bool) async {
        guard !blackboardAuthRejected else { return }
        if !force, let last = projectsOverviewLastFetchedAt, Date().timeIntervalSince(last) < 15 {
            return
        }
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else { return }

        let path = force ? "/api/projects/overview?refresh=1" : "/api/projects/overview"
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: maus.resolvedToken,
                path: path,
                method: "GET",
                timeout: 12
            )
            guard !Task.isCancelled else { return }
            if http.statusCode == 401 || http.statusCode == 403 {
                blackboardAuthRejected = true
                liveProjectsOverview = nil
                liveCollabContexts.removeAll()
                liveBlackboards.removeAll()
                liveBlackboardDetails.removeAll()
                blackboardFetchedAt.removeAll()
                return
            }
            guard (200...299).contains(http.statusCode) else {
                // 纯原版 OpenMausBot 返回 404 或无此接口时无感降级回现有按任务分组视图
                liveProjectsOverview = nil
                projectsOverviewLastFetchedAt = Date()
                return
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaProjectsOverviewResponse.self, from: data)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded, decoded.hasConfiguredProjects {
                liveProjectsOverview = decoded
            } else {
                liveProjectsOverview = nil
            }
            projectsOverviewLastFetchedAt = Date()
        } catch {
            LunaLog.ui.debug("whiteboard projectsOverview fetch ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private func fetchGlobalBlackboards(force: Bool) async {
        guard !blackboardAuthRejected else { return }
        if !force, let last = blackboardsLastFetchedAt, Date().timeIntervalSince(last) < 25 {
            return
        }
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else { return }

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: maus.resolvedToken,
                path: "/api/collab/blackboards?limit=20&onlyStructured=0",
                method: "GET",
                timeout: 12
            )
            guard !Task.isCancelled else { return }
            if http.statusCode == 401 || http.statusCode == 403 {
                blackboardAuthRejected = true
                liveProjectsOverview = nil
                liveCollabContexts.removeAll()
                liveBlackboards.removeAll()
                liveBlackboardDetails.removeAll()
                blackboardFetchedAt.removeAll()
                return
            }
            guard (200...299).contains(http.statusCode) else {
                // 旧版后端无此接口时静默隐藏，100% 向后兼容
                blackboardsLastFetchedAt = Date()
                return
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaCollabBlackboardsListResponse.self, from: data)
            }.value
            guard !Task.isCancelled, let decoded, decoded.ok != false else { return }
            liveBlackboards = decoded.blackboards ?? []
            blackboardsLastFetchedAt = Date()
        } catch {
            LunaLog.ui.debug("whiteboard blackboards fetch ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private func fetchBlackboardDetail(taskId: String) async {
        guard !blackboardAuthRejected, !taskId.isEmpty else { return }
        guard !loadingBlackboardGroupIds.contains(taskId) else { return }
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else { return }

        loadingBlackboardGroupIds.insert(taskId)
        defer { loadingBlackboardGroupIds.remove(taskId) }

        let encodedId = taskId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? taskId
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: maus.resolvedToken,
                path: "/api/collab/blackboards/\(encodedId)",
                method: "GET",
                timeout: 12
            )
            guard !Task.isCancelled else { return }
            if http.statusCode == 401 || http.statusCode == 403 {
                blackboardAuthRejected = true
                liveCollabContexts.removeAll()
                liveBlackboards.removeAll()
                liveBlackboardDetails.removeAll()
                return
            }
            guard (200...299).contains(http.statusCode) else { return }
            let decoded = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaCollabBlackboardDetailResponse.self, from: data)
            }.value
            guard !Task.isCancelled, let bb = decoded?.blackboard else { return }
            liveBlackboardDetails[taskId] = bb
            if let idx = liveBlackboards.firstIndex(where: { $0.resolvedTaskId == taskId }) {
                liveBlackboards[idx] = bb
            }
        } catch {
            LunaLog.ui.debug("whiteboard blackboard detail fetch ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private func fetchBlackboard(for group: LunaBoardCollabGroup, force: Bool) async {
        guard !blackboardAuthRejected else { return }
        if !force, let last = blackboardFetchedAt[group.id], Date().timeIntervalSince(last) < 30 {
            return
        }
        guard !loadingBlackboardGroupIds.contains(group.id) else { return }
        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else { return }

        loadingBlackboardGroupIds.insert(group.id)
        defer { loadingBlackboardGroupIds.remove(group.id) }

        let encodedGroup = group.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? group.id
        var queryItems: [String] = ["mode=digest", "limit=12", "perThreadLimit=6"]
        let tids = Array(Set(group.items.compactMap(\.threadId).filter { !$0.isEmpty })).prefix(LunaUIConfigStore.shared.current.board.groupThreadsLimit)
        if !tids.isEmpty {
            queryItems.append("threadIds=\(tids.joined(separator: ","))")
        }
        if let encodedTitle = group.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), !encodedTitle.isEmpty {
            queryItems.append("title=\(encodedTitle)")
        }
        let path = "/api/collab-groups/\(encodedGroup)/feed?\(queryItems.joined(separator: "&"))"

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: maus.resolvedToken,
                path: path,
                method: "GET",
                timeout: 12
            )
            guard !Task.isCancelled else { return }
            if http.statusCode == 401 || http.statusCode == 403 {
                blackboardAuthRejected = true
                liveCollabContexts.removeAll()
                blackboardFetchedAt.removeAll()
                return
            }
            guard (200...299).contains(http.statusCode) else {
                // 旧版后端 404/501 或暂不可用时静默跳过，100% 向后兼容
                blackboardFetchedAt[group.id] = Date()
                return
            }
            let feed = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaCollabFeedResponse.self, from: data)
            }.value
            guard !Task.isCancelled, let feed, feed.ok != false else { return }

            let dir = feed.artifacts?.collabDir?.trimmingCharacters(in: .whitespacesAndNewlines)
            let artifacts = feed.artifacts?.items ?? []
            let members = feed.members ?? []
            let summaryText = (feed.summary?.statusText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? feed.summary?.statusText
                : feed.summary?.mergedProgressText
            let blockerReason = members.first(where: { ($0.interruptionReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) })?.interruptionReason

            let ctx = LunaTaskNetworkCollabContext(
                flowStages: feed.flowStages ?? [],
                handoffs: feed.handoffs ?? [],
                artifacts: artifacts,
                collabDir: (dir?.isEmpty == false) ? dir : nil,
                summaryText: summaryText,
                blockerReason: blockerReason,
                members: members
            )
            liveCollabContexts[group.id] = ctx
            blackboardFetchedAt[group.id] = Date()
        } catch {
            LunaLog.ui.debug("whiteboard collabContext fetch ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private func previewBlackboardArtifact(_ item: LunaCollabArtifactItem, group: LunaBoardCollabGroup?) async {
        guard openingArtifactId == nil else { return }
        openingArtifactId = item.id
        artifactErrorMessage = nil
        lastFailedPreview = nil
        defer { openingArtifactId = nil }

        let maus = LunaMausBotStore.shared
        let baseURL = maus.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)

        // 0. 全局协同黑板产物只读预览（GET /api/collab/blackboards/:taskId/file?path=...）
        if (item.source ?? "").lowercased() == "blackboard_file" || (item.contentUrl ?? "").contains("/api/collab/blackboards/") {
            guard let path = item.contentUrl, path.hasPrefix("/") else {
                artifactErrorMessage = "这份文件暂时不支持直接预览。"
                return
            }
            do {
                let (data, http) = try await APIClient.shared.send(
                    baseURL: baseURL,
                    token: maus.resolvedToken,
                    path: path,
                    method: "GET",
                    timeout: 18
                )
                if http.statusCode == 401 || http.statusCode == 403 {
                    blackboardAuthRejected = true
                    liveCollabContexts.removeAll()
                    liveBlackboards.removeAll()
                    liveBlackboardDetails.removeAll()
                    artifactErrorMessage = "登录状态已失效，请重新连接后再打开这份报告。"
                    return
                }
                if http.statusCode == 413 {
                    artifactErrorMessage = "这份报告体积太大，暂时无法直接预览。"
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    lastFailedPreview = (item, group)
                    artifactErrorMessage = "这份报告暂时没加载出来，点右边重试一下。"
                    return
                }
                let decoded = await Task.detached(priority: .userInitiated) {
                    try? APIClient.decoder.decode(LunaCollabBlackboardFileContentResponse.self, from: data)
                }.value
                if let rawContent = decoded?.content, !rawContent.isEmpty {
                    let finalContent = decoded?.truncated == true
                        ? rawContent + "\n\n---\n> 注：文档较长，此处仅展示前段内容。"
                        : rawContent
                    let title = (decoded?.name?.replacingOccurrences(of: ".md", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? decoded!.name!.replacingOccurrences(of: ".md", with: "")
                        : item.resolvedTitle
                    LunaMarkdownReaderPresenter.shared.openInlineMarkdown(finalContent, title: title)
                    return
                }
                artifactErrorMessage = "这份报告里暂时还没有正文内容。"
                return
            } catch {
                lastFailedPreview = (item, group)
                artifactErrorMessage = "网络有点慢，报告没加载出来，点右边重试一下。"
                return
            }
        }

        // 1. 黑板 Markdown / 文本报告：调用只读正文接口并在原生 Markdown 阅读器打开
        if (item.source ?? "").lowercased() == "blackboard" || (item.contentUrl ?? "").contains("/api/collab-groups/") {
            let groupId = group?.id ?? ""
            let knownDir = group.flatMap { liveCollabContexts[$0.id]?.collabDir }
            let path: String
            if let rawUrl = item.contentUrl, rawUrl.hasPrefix("/") {
                path = rawUrl
            } else {
                let groupSeg = (knownDir ?? groupId).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? groupId
                let fileSeg = item.resolvedFileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.resolvedFileName
                var qs: [String] = []
                if let dir = knownDir, !dir.isEmpty,
                   let enc = dir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    qs.append("collabDir=\(enc)")
                }
                if let title = group?.title, !title.isEmpty,
                   let encTitle = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    qs.append("title=\(encTitle)")
                }
                path = "/api/collab-groups/\(groupSeg)/artifacts/\(fileSeg)" + (qs.isEmpty ? "" : "?\(qs.joined(separator: "&"))")
            }

            do {
                let (data, http) = try await APIClient.shared.send(
                    baseURL: baseURL,
                    token: maus.resolvedToken,
                    path: path,
                    method: "GET",
                    timeout: 18
                )
                if http.statusCode == 401 || http.statusCode == 403 {
                    blackboardAuthRejected = true
                    liveCollabContexts.removeAll()
                    artifactErrorMessage = "登录状态已失效，请重新连接后再打开这份报告。"
                    return
                }
                if http.statusCode == 413 {
                    artifactErrorMessage = "这份报告体积太大，暂时无法直接预览，可点下方进入完整详情查看。"
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    lastFailedPreview = (item, group)
                    artifactErrorMessage = "这份报告暂时没加载出来，点右边重试一下。"
                    return
                }
                let detail = await Task.detached(priority: .userInitiated) {
                    try? APIClient.decoder.decode(LunaCollabArtifactDetailEnvelope.self, from: data)
                }.value
                if let content = detail?.artifact?.content, !content.isEmpty {
                    let docTitle = detail?.artifact?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    LunaMarkdownReaderPresenter.shared.openInlineMarkdown(
                        content,
                        title: (docTitle?.isEmpty == false ? docTitle! : item.resolvedTitle)
                    )
                    return
                }
                artifactErrorMessage = "这份报告里暂时还没有正文内容。"
                return
            } catch {
                lastFailedPreview = (item, group)
                artifactErrorMessage = "网络有点慢，报告没加载出来，点右边重试一下。"
                return
            }
        }

        // 2. 外部链接或图片附件：走原生阅读器或内置浏览器
        if let raw = item.contentUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let fullURL: URL? = raw.hasPrefix("/")
                ? URL(string: APIClient.trimBaseURL(baseURL) + raw)
                : URL(string: raw)
            if let fullURL {
                if item.isMarkdownLike || LunaMarkdownDocumentDetector.isMarkdownURL(fullURL) {
                    LunaMarkdownReaderPresenter.shared.openRemoteURL(fullURL, title: item.resolvedTitle)
                    return
                }
                #if os(iOS)
                if LunaInAppBrowserPresenter.shared.openRawWebURL(fullURL) {
                    return
                }
                #elseif os(macOS)
                if NSWorkspace.shared.open(fullURL) {
                    return
                }
                #endif
            }
        }

        if let group {
            onOpenCollabGroup?(group)
        }
    }

    private func jumpDirectlyToConversation(item: LunaMausUnifiedBoardItem?, group: LunaBoardCollabGroup?) {
        if let item, let botId = item.bot?.id, !botId.isEmpty {
            #if os(macOS)
            AppRouter.shared.openMacBotSession(botId: botId, threadId: item.threadId, store: appStore)
            #else
            AppRouter.shared.openTaskRoute(
                botId: botId,
                threadId: item.threadId,
                isPrimary: botId == LunaMausBotStore.shared.primaryBot?.id,
                store: appStore
            )
            AppRouter.shared.selectedTab = .inbox
            appStore.selectedTab = .inbox
            #endif
            return
        }
        if let group {
            onOpenCollabGroup?(group)
        }
    }

    // MARK: - 空筛选态 & 原生树状导图（iPhone 默认 + Mac/iPad 降级兜底）

    private func emptyFilterStateView(tree: LunaMindmapTree) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: onlyBlocked ? "checkmark.seal.fill" : "point.3.connected.trianglepath.dotted")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(onlyBlocked ? LunaColors.success : LunaColors.tertiaryText)
            Text(onlyBlocked ? "暂时没有等你拍板或受阻的任务" : "暂时还没派任务")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(onlyBlocked ? "所有任务都在顺利推进中，点下方可查看全部工作进展。" : "在对话中交代任务后，这里会自动按项目或时间整理成导图。")
                .font(.system(size: 13.5))
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if onlyBlocked {
                Button("查看全部任务") {
                    withAnimation(LunaMotion.snappy) {
                        onlyBlocked = false
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func nativeFallbackListView(tree: LunaMindmapTree) -> some View {
        LunaMindmapTreeView(
            tree: tree,
            collapsedBranchIds: effectiveCollapsedBranchIds(for: tree),
            onToggleBranch: { branchId in
                toggleBranch(branchId, in: tree)
            },
            expandedFeatureIds: expandedFeatureNodeIds,
            onToggleFeatureBranches: { nodeId in
                toggleFeatureBranches(nodeId)
            },
            groupingMode: $groupingMode,
            onlyBlocked: $onlyBlocked,
            fallbackReasonBanner: webViewFailed ? (fallbackNoticeText ?? "全景图加载慢了，已切到简洁树视图") : nil,
            onRetryCanvas: webViewFailed ? { retryPanoramicCanvas() } : nil,
            onSelectTask: { task in
                handleSelectMindmapTask(task)
            },
            onPrimaryAction: { task in
                handlePrimaryActionForTask(task)
            },
            onRefresh: {
                if let onRefresh {
                    await onRefresh()
                }
                await MainActor.run {
                    blackboardAuthRejected = false
                    startBlackboardPrefetch(force: true)
                }
            },
            topContentInset: isCompactPhoneLayout ? 104 : 68
        )
    }
}

// MARK: - 原生节点详情抽屉（iPhone 底部 Sheet，一眼看成果 + 一键直达会话）

private struct LunaTaskNetworkNodeDrawerSheet: View {
    let item: LunaMausUnifiedBoardItem?
    let group: LunaBoardCollabGroup?
    let taskNode: LunaMindmapTaskNode?
    let artifacts: [LunaCollabArtifactItem]
    let isInterrupted: Bool
    var isLoadingBlackboard: Bool = false
    var openingArtifactId: String? = nil
    var artifactErrorMessage: String? = nil
    var onPreviewArtifact: ((LunaCollabArtifactItem) -> Void)? = nil
    var onRetryPreviewArtifact: (() -> Void)? = nil
    var onOpenFullDetail: (() -> Void)? = nil
    var onJumpToConversation: (() -> Void)? = nil
    let onResumeGroup: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    private var status: LunaTaskNetworkNodeStatus {
        if let item {
            return LunaTaskNetworkGraphBuilder.classifyStatus(item: item, isInterrupted: isInterrupted)
        }
        return isInterrupted ? .interrupted : .working
    }

    private var statusColor: Color {
        switch status {
        case .decision: return LunaColors.warning
        case .interrupted: return LunaColors.danger
        case .working: return LunaColors.accent
        case .done: return LunaColors.success
        case .todo: return LunaColors.secondaryText
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            let botName = item?.bot?.name ?? group?.members.first?.botName ?? taskNode?.botName ?? "协同助手"
                            Text(LunaTaskNetworkGraphBuilder.botInitial(for: botName))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(LunaColors.accent, in: Circle())
                            Text(botName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(statusColor)
                                    .frame(width: 7, height: 7)
                                Text(taskNode?.gitStatusLabel ?? taskNode?.statusLabel ?? status.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(statusColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(statusColor.opacity(0.14), in: Capsule())
                        }

                        Text(item?.title ?? group?.title ?? taskNode?.title ?? "任务详情")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(LunaColors.primaryText)

                        if let subtitle = item?.subtitle.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
                            Text(LunaTaskMindmapBuilder.sanitizePlainLanguage(subtitle, fallback: subtitle, maxLength: 120))
                                .font(.system(size: 14))
                                .foregroundStyle(LunaColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let group {
                        HStack(spacing: 12) {
                            Label("协同线：\(group.title)", systemImage: "person.2.wave.2")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Text("\(group.completedCount)/\(group.totalCount) 完成")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(LunaColors.accent)
                        }
                        .padding(12)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // Level 3：分支与交付状态（iPhone 底部 Sheet 下钻展开每条 Git 分支合入与发版进展）
                    if let gitBranches = taskNode?.gitBranches, !gitBranches.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Text("分支与交付状态")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                let mergedCount = gitBranches.filter(\.isMergedToMain).count
                                Text("\(mergedCount)/\(gitBranches.count) 已合主干")
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(LunaColors.secondaryText)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(gitBranches) { branch in
                                    let bColor = sheetHexColor(branch.mergeStateToneHex)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(bColor)
                                                .frame(width: 7, height: 7)
                                            Text(branch.resolvedDisplayTitle)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(LunaColors.primaryText)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            if branch.missingDescription {
                                                Text("缺描述")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(LunaColors.tertiaryText.opacity(0.12), in: Capsule())
                                            }
                                            Spacer(minLength: 4)
                                            Text(branch.plainStatusLabel)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(bColor)
                                                .padding(.horizontal, 7.5)
                                                .padding(.vertical, 2.5)
                                                .background(bColor.opacity(0.14), in: Capsule())
                                        }

                                        HStack(spacing: 6) {
                                            if !branch.repoLabel.isEmpty {
                                                Text(branch.repoLabel)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                            }
                                            if let wt = branch.worktreePlainLabel {
                                                Text("· \(wt)")
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(LunaColors.accent)
                                            }
                                            if let owner = branch.ownerBotName, !owner.isEmpty {
                                                Text("· \(owner)")
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                            }
                                        }

                                        if !branch.lastCommitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            Text(LunaTaskMindmapBuilder.sanitizePlainLanguage(branch.lastCommitSummary, fallback: branch.lastCommitSummary, maxLength: 80))
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(LunaColors.secondaryText)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        .padding(12)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // 团队协同黑板（有黑板数据时展示进度、专员分工与报告一键预览；无数据时静默隐藏）
                    let hasBlackboardContent = (taskNode?.hasBlackboard == true) || !artifacts.isEmpty || isLoadingBlackboard
                    if hasBlackboardContent {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.and.text.magnifyingglass")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Text("团队协同黑板")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                if isLoadingBlackboard {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if !artifacts.isEmpty {
                                    Text("\(artifacts.count) 份报告")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                            }

                            if let bbSummary = taskNode?.blackboardSummary, !bbSummary.isEmpty {
                                Text(bbSummary)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if let members = taskNode?.blackboardMembers, !members.isEmpty {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text("专员分工")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    ForEach(members.prefix(LunaUIConfigStore.shared.current.board.membersLimit)) { member in
                                        HStack(alignment: .top, spacing: 8) {
                                            Text(member.botInitial)
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(.white)
                                                .frame(width: 22, height: 22)
                                                .background(memberColor(member.status), in: Circle())
                                                .padding(.top, 1)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(member.botName)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(LunaColors.primaryText)
                                                    Text(member.statusLabel)
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(memberColor(member.status))
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 1.5)
                                                        .background(memberColor(member.status).opacity(0.13), in: Capsule())
                                                }
                                                Text(member.summary)
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .lineLimit(2)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                }
                            }

                            if let err = artifactErrorMessage, !err.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(LunaColors.warning)
                                    Text(err)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    if let onRetryPreviewArtifact {
                                        Button("重试") {
                                            onRetryPreviewArtifact()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                                .padding(10)
                                .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            if !artifacts.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("黑板报告与交付物")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    ForEach(artifacts.prefix(LunaUIConfigStore.shared.current.board.artifactsLimit)) { art in
                                        let isOpening = openingArtifactId == art.id
                                        Button {
                                            if let onPreviewArtifact {
                                                onPreviewArtifact(art)
                                            } else {
                                                onOpenFullDetail?()
                                            }
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: art.isImageLike ? "photo" : "doc.text.fill")
                                                    .font(.system(size: 14, weight: .medium))
                                                    .foregroundStyle(LunaColors.accent)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(art.resolvedTitle)
                                                        .font(.system(size: 13.5, weight: .semibold))
                                                        .foregroundStyle(LunaColors.primaryText)
                                                        .lineLimit(1)
                                                    HStack(spacing: 4) {
                                                        if let bot = art.botName, !bot.isEmpty {
                                                            Text(bot)
                                                            Text("·")
                                                        }
                                                        Text(art.sourceLabel)
                                                    }
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .lineLimit(1)
                                                }
                                                Spacer()
                                                if isOpening {
                                                    ProgressView()
                                                        .controlSize(.small)
                                                } else {
                                                    Text("预览")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(LunaColors.accent)
                                                    Image(systemName: "chevron.right")
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(LunaColors.tertiaryText)
                                                }
                                            }
                                            .padding(10)
                                            .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(openingArtifactId != nil)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if onJumpToConversation != nil || onOpenFullDetail != nil || (isInterrupted && onResumeGroup != nil) {
                        VStack(spacing: 10) {
                            if let onJumpToConversation {
                                Button {
                                    onJumpToConversation()
                                } label: {
                                    Label("直达对应会话", systemImage: "bubble.left.and.bubble.right.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                }
                                .buttonStyle(.borderedProminent)
                            }

                            if let onOpenFullDetail {
                                Button {
                                    onOpenFullDetail()
                                } label: {
                                    Label("查看完整详情与成果", systemImage: "doc.text.magnifyingglass")
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(.bordered)
                            }

                            if isInterrupted, let onResumeGroup {
                                Button {
                                    onResumeGroup()
                                } label: {
                                    Label("一键续跑中断任务", systemImage: "play.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                }
                                .buttonStyle(.bordered)
                                .tint(LunaColors.warning)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("节点详情")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func memberColor(_ status: LunaMindmapNodeStatus) -> Color {
        switch status {
        case .interrupted: return LunaColors.danger
        case .decision: return LunaColors.warning
        case .working: return LunaColors.accent
        case .issue: return LunaColors.warning
        case .todo: return LunaColors.secondaryText
        case .done: return LunaColors.success
        }
    }

    private func sheetHexColor(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return LunaColors.accent }
        return Color(
            red: Double((val >> 16) & 0xFF) / 255.0,
            green: Double((val >> 8) & 0xFF) / 255.0,
            blue: Double(val & 0xFF) / 255.0
        )
    }
}

// MARK: - 离线 WKWebView 桥接（复用 luna-xyflow-canvas.html，零外网依赖）

private final class LunaTaskNetworkWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onReady: () -> Void
    var onToggleBranch: (String) -> Void
    var onToggleFeatureBranches: (String) -> Void
    var onSelectTaskNode: (String, String) -> Void
    var onOpenTaskConversation: (String, String) -> Void
    var onSelectTaskGroup: (String) -> Void
    var onLoadFailed: () -> Void
    var latestPayloadJSON: String = "{}"
    var lastFitToken: Int = 0
    var lastReloadToken: Int = 0
    var isReady = false
    weak var webView: WKWebView?

    init(
        onReady: @escaping () -> Void,
        onToggleBranch: @escaping (String) -> Void,
        onToggleFeatureBranches: @escaping (String) -> Void,
        onSelectTaskNode: @escaping (String, String) -> Void,
        onOpenTaskConversation: @escaping (String, String) -> Void,
        onSelectTaskGroup: @escaping (String) -> Void,
        onLoadFailed: @escaping () -> Void
    ) {
        self.onReady = onReady
        self.onToggleBranch = onToggleBranch
        self.onToggleFeatureBranches = onToggleFeatureBranches
        self.onSelectTaskNode = onSelectTaskNode
        self.onOpenTaskConversation = onOpenTaskConversation
        self.onSelectTaskGroup = onSelectTaskGroup
        self.onLoadFailed = onLoadFailed
    }

    func pushGraphIfReady() {
        guard isReady, let webView else { return }
        let js = "window.lunaUpdateGraph && window.lunaUpdateGraph(\(latestPayloadJSON));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func triggerFitViewIfReady() {
        guard isReady, let webView else { return }
        webView.evaluateJavaScript("window.lunaFitView && window.lunaFitView();", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            pushGraphIfReady()
            Task { @MainActor in self.onReady() }
        case "toggleMindmapBranch":
            let branchId = (dict["branchId"] as? String) ?? ""
            Task { @MainActor in self.onToggleBranch(branchId) }
        case "toggleFeatureBranches":
            let nodeId = (dict["nodeId"] as? String) ?? ""
            Task { @MainActor in self.onToggleFeatureBranches(nodeId) }
        case "selectTaskNode":
            let itemId = (dict["itemId"] as? String) ?? ""
            let groupId = (dict["groupId"] as? String) ?? ""
            Task { @MainActor in self.onSelectTaskNode(itemId, groupId) }
        case "openTaskConversation":
            let itemId = (dict["itemId"] as? String) ?? ""
            let groupId = (dict["groupId"] as? String) ?? ""
            Task { @MainActor in self.onOpenTaskConversation(itemId, groupId) }
        case "selectTaskGroup":
            let groupId = (dict["groupId"] as? String) ?? ""
            Task { @MainActor in self.onSelectTaskGroup(groupId) }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.onLoadFailed() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.onLoadFailed() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in self.onLoadFailed() }
    }
}

private final class LunaTaskCanvasWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

private func loadOfflineTaskNetworkHTML(into webView: WKWebView, onMissing: @escaping () -> Void) {
    if let url = Bundle.main.url(forResource: "luna-xyflow-canvas", withExtension: "html") {
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    } else {
        onMissing()
    }
}

#if os(iOS)
private struct LunaTaskNetworkWebViewRepresentable: UIViewRepresentable {
    let payloadJSON: String
    let fitRequestToken: Int
    let reloadToken: Int
    let onReady: () -> Void
    let onToggleBranch: (String) -> Void
    let onToggleFeatureBranches: (String) -> Void
    let onSelectTaskNode: (String, String) -> Void
    let onOpenTaskConversation: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onReady: onReady,
            onToggleBranch: onToggleBranch,
            onToggleFeatureBranches: onToggleFeatureBranches,
            onSelectTaskNode: onSelectTaskNode,
            onOpenTaskConversation: onOpenTaskConversation,
            onSelectTaskGroup: onSelectTaskGroup,
            onLoadFailed: onLoadFailed
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(LunaTaskCanvasWeakHandler(target: context.coordinator), name: "lunaTaskCanvas")
        cfg.userContentController = ucc
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.latestPayloadJSON = payloadJSON
        context.coordinator.lastFitToken = fitRequestToken
        context.coordinator.lastReloadToken = reloadToken
        loadOfflineTaskNetworkHTML(into: webView, onMissing: onLoadFailed)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onReady = onReady
        context.coordinator.onToggleBranch = onToggleBranch
        context.coordinator.onToggleFeatureBranches = onToggleFeatureBranches
        context.coordinator.onSelectTaskNode = onSelectTaskNode
        context.coordinator.onOpenTaskConversation = onOpenTaskConversation
        context.coordinator.onSelectTaskGroup = onSelectTaskGroup
        context.coordinator.onLoadFailed = onLoadFailed
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.isReady = false
            loadOfflineTaskNetworkHTML(into: webView, onMissing: onLoadFailed)
        }
        if context.coordinator.latestPayloadJSON != payloadJSON {
            context.coordinator.latestPayloadJSON = payloadJSON
            context.coordinator.pushGraphIfReady()
        }
        if context.coordinator.lastFitToken != fitRequestToken {
            context.coordinator.lastFitToken = fitRequestToken
            context.coordinator.triggerFitViewIfReady()
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: LunaTaskNetworkWebCoordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "lunaTaskCanvas")
    }
}
#elseif os(macOS)
private struct LunaTaskNetworkWebViewRepresentable: NSViewRepresentable {
    let payloadJSON: String
    let fitRequestToken: Int
    let reloadToken: Int
    let onReady: () -> Void
    let onToggleBranch: (String) -> Void
    let onToggleFeatureBranches: (String) -> Void
    let onSelectTaskNode: (String, String) -> Void
    let onOpenTaskConversation: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onReady: onReady,
            onToggleBranch: onToggleBranch,
            onToggleFeatureBranches: onToggleFeatureBranches,
            onSelectTaskNode: onSelectTaskNode,
            onOpenTaskConversation: onOpenTaskConversation,
            onSelectTaskGroup: onSelectTaskGroup,
            onLoadFailed: onLoadFailed
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(LunaTaskCanvasWeakHandler(target: context.coordinator), name: "lunaTaskCanvas")
        cfg.userContentController = ucc
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.latestPayloadJSON = payloadJSON
        context.coordinator.lastFitToken = fitRequestToken
        context.coordinator.lastReloadToken = reloadToken
        loadOfflineTaskNetworkHTML(into: webView, onMissing: onLoadFailed)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onReady = onReady
        context.coordinator.onToggleBranch = onToggleBranch
        context.coordinator.onToggleFeatureBranches = onToggleFeatureBranches
        context.coordinator.onSelectTaskNode = onSelectTaskNode
        context.coordinator.onOpenTaskConversation = onOpenTaskConversation
        context.coordinator.onSelectTaskGroup = onSelectTaskGroup
        context.coordinator.onLoadFailed = onLoadFailed
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.isReady = false
            loadOfflineTaskNetworkHTML(into: webView, onMissing: onLoadFailed)
        }
        if context.coordinator.latestPayloadJSON != payloadJSON {
            context.coordinator.latestPayloadJSON = payloadJSON
            context.coordinator.pushGraphIfReady()
        }
        if context.coordinator.lastFitToken != fitRequestToken {
            context.coordinator.lastFitToken = fitRequestToken
            context.coordinator.triggerFitViewIfReady()
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: LunaTaskNetworkWebCoordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "lunaTaskCanvas")
    }
}
#endif
