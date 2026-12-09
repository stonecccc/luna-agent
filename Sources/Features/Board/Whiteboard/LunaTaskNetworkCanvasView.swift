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

    // 核心状态（方案 B：时间切片 + 只看卡点 + 分组维度 + 默认折叠已完成）
    @State private var timeWindow: LunaMindmapTimeWindow = .today
    @State private var groupingMode: LunaMindmapGroupingMode = .byStatus
    @State private var onlyBlocked: Bool = false
    @State private var collapsedBranchIds: Set<String> = ["branch-completed"]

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

    // 详情抽屉目标：iPhone 弹底部 Sheet，Mac/iPad 宽屏右侧内嵌抽屉
    @State private var selectedNodeDrawer: SelectedNodeDrawerTarget? = nil

    private struct SelectedNodeDrawerTarget: Identifiable {
        let id: String
        let taskNode: LunaMindmapTaskNode?
        let item: LunaMausUnifiedBoardItem?
        let group: LunaBoardCollabGroup?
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

    private var collabContexts: [String: LunaTaskNetworkCollabContext] {
        var map: [String: LunaTaskNetworkCollabContext] = [:]
        for group in collabGroups {
            if let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: group.id) {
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
            requestedWindow: timeWindow,
            groupingMode: groupingMode,
            onlyBlocked: onlyBlocked
        )
    }

    private var mindmapGraphPayload: LunaMindmapGraphPayload {
        LunaTaskMindmapBuilder.buildXYFlowPayload(
            tree: mindmapTree,
            collapsedBranchIds: collapsedBranchIds,
            isDark: colorScheme == .dark,
            showMiniMap: showMiniMap
        )
    }

    private var payloadJSON: String {
        guard let data = try? JSONSerialization.data(withJSONObject: mindmapGraphPayload.payload),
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
                            payloadJSON: payloadJSON,
                            fitRequestToken: fitRequestToken,
                            reloadToken: reloadToken,
                            onReady: {
                                webViewReady = true
                                canvasWatchdogTask?.cancel()
                                canvasWatchdogTask = nil
                            },
                            onToggleBranch: { branchId in
                                toggleBranch(branchId)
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

                        // 画布左下/左上极简提示条（如自动回退时间窗或分组维度快切）
                        VStack(alignment: .leading, spacing: 6) {
                            if let notice = tree.autoFallbackNotice {
                                Text(notice)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.55), lineWidth: 0.5))
                            }
                        }
                        .padding(.leading, 14)
                        .padding(.top, 60)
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
            if !isCompactPhoneLayout, let target = selectedNodeDrawer, let taskNode = target.taskNode {
                Divider()
                LunaMindmapSideDetailDrawer(
                    task: taskNode,
                    artifacts: target.artifacts,
                    onClose: {
                        withAnimation(LunaMotion.snappy) {
                            selectedNodeDrawer = nil
                        }
                    },
                    onJumpToConversation: {
                        jumpDirectlyToConversation(item: target.item, group: target.group)
                    },
                    onOpenFullDetail: {
                        if let item = target.item {
                            onOpenTaskDetail(item)
                        } else if let group = target.group {
                            onOpenCollabGroup?(group)
                        }
                    },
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
        .onDisappear {
            canvasWatchdogTask?.cancel()
            canvasWatchdogTask = nil
        }
        #if os(iOS)
        .sheet(item: Binding(
            get: { isCompactPhoneLayout ? selectedNodeDrawer : nil },
            set: { if $0 == nil { selectedNodeDrawer = nil } }
        )) { target in
            LunaTaskNetworkNodeDrawerSheet(
                item: target.item,
                group: target.group,
                artifacts: target.artifacts,
                isInterrupted: target.isInterrupted,
                onOpenFullDetail: {
                    selectedNodeDrawer = nil
                    if let item = target.item {
                        onOpenTaskDetail(item)
                    } else if let group = target.group {
                        onOpenCollabGroup?(group)
                    }
                },
                onJumpToConversation: {
                    selectedNodeDrawer = nil
                    jumpDirectlyToConversation(item: target.item, group: target.group)
                },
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

    /// 顶部时间范围分段胶囊（今天 | 近 3 天 | 本周）
    private func threeStateFilterCapsule(tree: LunaMindmapTree) -> some View {
        HStack(spacing: 2) {
            ForEach(LunaMindmapTimeWindow.allCases) { window in
                let isSelected = timeWindow == window
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        timeWindow = window
                    }
                    fitRequestToken &+= 1
                } label: {
                    Text(window.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.white : LunaColors.primaryText)
                        .padding(.horizontal, 12)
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
    }

    private func rightUtilityControls(tree: LunaMindmapTree) -> some View {
        HStack(spacing: 6) {
            // 主控 2：只看卡点（一键聚焦红/黄问题）
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    onlyBlocked.toggle()
                }
                fitRequestToken &+= 1
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(onlyBlocked ? Color.white : (tree.blockedCount > 0 ? LunaColors.danger : LunaColors.secondaryText))
                        .frame(width: 6, height: 6)
                    Text("只看卡点")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if tree.blockedCount > 0 {
                        Text("\(tree.blockedCount)")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .opacity(onlyBlocked ? 0.92 : 0.78)
                    }
                }
                .foregroundStyle(onlyBlocked ? Color.white : LunaColors.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    onlyBlocked
                        ? AnyShapeStyle(LunaColors.danger)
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
            .accessibilityLabel(onlyBlocked ? "关闭只看卡点" : "开启只看卡点")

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
                        groupingMode = groupingMode.toggled
                    }
                    fitRequestToken &+= 1
                } label: {
                    Label(
                        groupingMode == .byStatus ? "切换为「按项目看脉络」" : "切换为「按状态看卡点」",
                        systemImage: groupingMode == .byStatus ? "folder" : "line.3.horizontal.decrease.circle"
                    )
                }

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

    private func toggleBranch(_ branchId: String) {
        guard !branchId.isEmpty else { return }
        LunaHaptics.selection()
        withAnimation(LunaMotion.snappy) {
            if collapsedBranchIds.contains(branchId) {
                collapsedBranchIds.remove(branchId)
            } else {
                collapsedBranchIds.insert(branchId)
            }
        }
        fitRequestToken &+= 1
    }

    private func handleSelectTaskNode(itemId: String, groupId: String, tree: LunaMindmapTree) {
        LunaHaptics.selection()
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
        let matchedItem = boardItems.first(where: { $0.id == task.itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == task.groupId })
        openDrawer(taskNode: task, item: matchedItem, group: matchedGroup)
    }

    private func handlePrimaryActionForTask(_ task: LunaMindmapTaskNode) {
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
        let matchedItem = boardItems.first(where: { $0.id == itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == groupId })
            ?? collabGroups.first(where: { grp in grp.members.contains(where: { $0.item.id == itemId }) })
        jumpDirectlyToConversation(item: matchedItem, group: matchedGroup)
    }

    private func openDrawer(taskNode: LunaMindmapTaskNode?, item: LunaMausUnifiedBoardItem?, group: LunaBoardCollabGroup?) {
        let artifacts: [LunaCollabArtifactItem] = {
            guard let gid = group?.id,
                  let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: gid) else { return [] }
            let tid = item?.threadId ?? ""
            let botName = item?.bot?.name.lowercased() ?? ""
            let scoped = snap.artifacts.filter { art in
                if !tid.isEmpty, art.threadId == tid { return true }
                if !botName.isEmpty, art.botName?.lowercased() == botName { return true }
                return false
            }
            return scoped.isEmpty ? Array(snap.artifacts.prefix(6)) : scoped
        }()
        let isInterrupted = taskNode?.isInterrupted
            ?? group?.members.first(where: { $0.item.id == item?.id })?.isInterrupted
            ?? false
        withAnimation(LunaMotion.snappy) {
            selectedNodeDrawer = SelectedNodeDrawerTarget(
                id: "node-\(item?.id ?? group?.id ?? UUID().uuidString)",
                taskNode: taskNode,
                item: item,
                group: group,
                artifacts: artifacts,
                isInterrupted: isInterrupted
            )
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
            Image(systemName: onlyBlocked ? "checkmark.seal.fill" : "calendar.badge.clock")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(onlyBlocked ? LunaColors.success : LunaColors.tertiaryText)
            Text(onlyBlocked ? "暂时没有卡住或等你拍板的任务" : "\(timeWindow.title)暂时还没派任务")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(onlyBlocked ? "所有任务都在顺利推进中，点下方可查看全部工作进展。" : "可以切到「近 3 天」或「本周」回顾近期进展。")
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
            } else if timeWindow == .today {
                Button("看最近 3 天") {
                    withAnimation(LunaMotion.snappy) {
                        timeWindow = .last3Days
                    }
                }
                .buttonStyle(.borderedProminent)
            } else if timeWindow == .last3Days {
                Button("看本周任务") {
                    withAnimation(LunaMotion.snappy) {
                        timeWindow = .thisWeek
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
            collapsedBranchIds: $collapsedBranchIds,
            groupingMode: $groupingMode,
            onlyBlocked: $onlyBlocked,
            timeWindow: $timeWindow,
            fallbackReasonBanner: webViewFailed ? (fallbackNoticeText ?? "全景图加载慢了，已切到简洁树视图") : nil,
            onRetryCanvas: webViewFailed ? { retryPanoramicCanvas() } : nil,
            onSelectTask: { task in
                handleSelectMindmapTask(task)
            },
            onPrimaryAction: { task in
                handlePrimaryActionForTask(task)
            },
            onRefresh: onRefresh,
            topContentInset: isCompactPhoneLayout ? 104 : 68
        )
    }
}

// MARK: - 原生节点详情抽屉（iPhone 底部 Sheet，一眼看成果 + 一键直达会话）

private struct LunaTaskNetworkNodeDrawerSheet: View {
    let item: LunaMausUnifiedBoardItem?
    let group: LunaBoardCollabGroup?
    let artifacts: [LunaCollabArtifactItem]
    let isInterrupted: Bool
    let onOpenFullDetail: () -> Void
    let onJumpToConversation: () -> Void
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
                            let botName = item?.bot?.name ?? group?.members.first?.botName ?? "协同助手"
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
                                Text(status.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(statusColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(statusColor.opacity(0.14), in: Capsule())
                        }

                        Text(item?.title ?? group?.title ?? "任务详情")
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

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("产出成果")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            Text(artifacts.isEmpty ? "进入详情查看完整记录" : "\(artifacts.count) 份")
                                .font(.system(size: 12.5))
                                .foregroundStyle(LunaColors.secondaryText)
                        }

                        if artifacts.isEmpty {
                            Text("点击下方「查看完整详情与成果」可展开完整计划、步骤与附件。")
                                .font(.system(size: 13))
                                .foregroundStyle(LunaColors.secondaryText)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(artifacts.prefix(5)) { art in
                                Button {
                                    onOpenFullDetail()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: art.isImageLike ? "photo" : "doc.text")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(LunaColors.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(art.resolvedTitle)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(LunaColors.primaryText)
                                                .lineLimit(1)
                                            Text(art.sourceLabel)
                                                .font(.system(size: 12))
                                                .foregroundStyle(LunaColors.secondaryText)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12))
                                            .foregroundStyle(LunaColors.tertiaryText)
                                    }
                                    .padding(10)
                                    .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(spacing: 10) {
                        Button {
                            onJumpToConversation()
                        } label: {
                            Label("直达对应会话", systemImage: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            onOpenFullDetail()
                        } label: {
                            Label("查看完整详情与成果", systemImage: "doc.text.magnifyingglass")
                                .font(.system(size: 14.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)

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
}

// MARK: - 离线 WKWebView 桥接（复用 luna-xyflow-canvas.html，零外网依赖）

private final class LunaTaskNetworkWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onReady: () -> Void
    var onToggleBranch: (String) -> Void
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
        onSelectTaskNode: @escaping (String, String) -> Void,
        onOpenTaskConversation: @escaping (String, String) -> Void,
        onSelectTaskGroup: @escaping (String) -> Void,
        onLoadFailed: @escaping () -> Void
    ) {
        self.onReady = onReady
        self.onToggleBranch = onToggleBranch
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
    let onSelectTaskNode: (String, String) -> Void
    let onOpenTaskConversation: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onReady: onReady,
            onToggleBranch: onToggleBranch,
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
    let onSelectTaskNode: (String, String) -> Void
    let onOpenTaskConversation: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onReady: onReady,
            onToggleBranch: onToggleBranch,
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
