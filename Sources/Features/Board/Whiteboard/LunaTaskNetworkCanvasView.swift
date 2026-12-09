import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 全局任务网络画布（Phase 1：离线 React Flow DAG + 3 态聚焦滤镜 + 原生详情抽屉）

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

    @State private var activeFilter: LunaTaskNetworkFilter = .all
    @State private var hideCompleted: Bool = false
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
    @State private var isManualRefreshing: Bool = false

    @State private var selectedNodeDrawer: SelectedNodeDrawerTarget? = nil

    private struct SelectedNodeDrawerTarget: Identifiable {
        let id: String
        let item: LunaMausUnifiedBoardItem?
        let group: LunaBoardCollabGroup?
        let artifacts: [LunaCollabArtifactItem]
        let isInterrupted: Bool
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

    private var graphOutput: LunaTaskNetworkGraphOutput {
        LunaTaskNetworkGraphBuilder.build(
            boardItems: boardItems,
            collabGroups: collabGroups,
            collabContexts: collabContexts,
            filter: activeFilter,
            hideCompleted: hideCompleted,
            isDark: colorScheme == .dark,
            showMiniMap: showMiniMap
        )
    }

    private var payloadJSON: String {
        guard let data = try? JSONSerialization.data(withJSONObject: graphOutput.payload),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"nodes\":[],\"edges\":[]}"
        }
        return str
    }

    var body: some View {
        let output = graphOutput
        ZStack(alignment: .top) {
            // 1. 离线 React Flow 任务网络画布（异常时 1 秒自动降级原生任务线列表，绝不白屏）
            if webViewFailed {
                nativeFallbackListView(counts: output.counts)
            } else if output.counts.visibleNodeCount == 0 {
                emptyFilterStateView(counts: output.counts)
            } else {
                LunaTaskNetworkWebViewRepresentable(
                    payloadJSON: payloadJSON,
                    fitRequestToken: fitRequestToken,
                    reloadToken: reloadToken,
                    onSelectTaskNode: { itemId, groupId in
                        handleSelectTaskNode(itemId: itemId, groupId: groupId)
                    },
                    onSelectTaskGroup: { groupId in
                        handleSelectTaskGroup(groupId: groupId)
                    },
                    onLoadFailed: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            webViewFailed = true
                        }
                    }
                )
                .ignoresSafeArea(edges: .bottom)
            }

            // 2. 顶部极简原生控制条（严格 ≤ 3 个主控件：工坊切换 / 3 态聚焦滤镜 / 全景居中+更多）
            topNativeControlBar(counts: output.counts)
                .padding(.horizontal, 14)
                .padding(.top, 10)
        }
        .background(Color.lunaDynamic(light: 0xF8F8FA, dark: 0x0B0B0D))
        .sheet(item: $selectedNodeDrawer) { target in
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
            #if os(iOS)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            #else
            .frame(minWidth: 440, minHeight: 380)
            #endif
        }
    }

    // MARK: - 顶栏（严格 ≤ 3 主控件，遵循 apple-pm-ux v2）

    @ViewBuilder
    private func topNativeControlBar(counts: LunaTaskNetworkCounts) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                LunaBoardModeSegmentedSwitch(mode: $displayMode)
                Spacer(minLength: 8)
                threeStateFilterCapsule(counts: counts)
                Spacer(minLength: 8)
                rightUtilityControls
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    LunaBoardModeSegmentedSwitch(mode: $displayMode)
                    Spacer(minLength: 4)
                    rightUtilityControls
                }
                threeStateFilterCapsule(counts: counts)
            }
        }
    }

    private func threeStateFilterCapsule(counts: LunaTaskNetworkCounts) -> some View {
        HStack(spacing: 2) {
            ForEach(LunaTaskNetworkFilter.allCases) { filter in
                let isSelected = activeFilter == filter
                let badgeCount: Int = {
                    switch filter {
                    case .all: return counts.total
                    case .inProgress: return counts.inProgress
                    case .needsDecision: return counts.needsDecision
                    }
                }()
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        activeFilter = filter
                    }
                    fitRequestToken &+= 1
                } label: {
                    HStack(spacing: 4) {
                        if filter == .needsDecision && counts.needsDecision > 0 {
                            Circle()
                                .fill(isSelected ? Color.white : LunaColors.warning)
                                .frame(width: 6, height: 6)
                        }
                        Text(filter.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if badgeCount > 0 {
                            Text("\(badgeCount)")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .opacity(isSelected ? 0.92 : 0.7)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.white : LunaColors.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        isSelected
                            ? (filter == .needsDecision ? LunaColors.warning : LunaColors.accent)
                            : Color.clear,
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

    private var rightUtilityControls: some View {
        HStack(spacing: 6) {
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
            .help("全景居中")
            .accessibilityLabel("一键全景居中")

            Menu {
                Toggle("隐藏已完成任务", isOn: $hideCompleted)
                Toggle("显示小地图", isOn: $showMiniMap)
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
                        Label("刷新任务网络", systemImage: "arrow.clockwise")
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
            .accessibilityLabel("更多画布选项")
        }
    }

    // MARK: - 节点点击处理

    private func handleSelectTaskNode(itemId: String, groupId: String) {
        LunaHaptics.selection()
        let matchedItem = boardItems.first(where: { $0.id == itemId })
        let matchedGroup = collabGroups.first(where: { $0.id == groupId })
            ?? collabGroups.first(where: { grp in grp.members.contains(where: { $0.item.id == itemId }) })
        let artifacts: [LunaCollabArtifactItem] = {
            guard let gid = matchedGroup?.id,
                  let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: gid) else { return [] }
            let tid = matchedItem?.threadId ?? ""
            let botName = matchedItem?.bot?.name.lowercased() ?? ""
            let scoped = snap.artifacts.filter { art in
                if !tid.isEmpty, art.threadId == tid { return true }
                if !botName.isEmpty, art.botName?.lowercased() == botName { return true }
                return false
            }
            return scoped.isEmpty ? Array(snap.artifacts.prefix(6)) : scoped
        }()
        let isInterrupted = matchedGroup?.members.first(where: { $0.item.id == itemId })?.isInterrupted ?? false
        selectedNodeDrawer = SelectedNodeDrawerTarget(
            id: "node-\(itemId)-\(Date().timeIntervalSince1970)",
            item: matchedItem,
            group: matchedGroup,
            artifacts: artifacts,
            isInterrupted: isInterrupted
        )
    }

    private func handleSelectTaskGroup(groupId: String) {
        LunaHaptics.selection()
        guard let group = collabGroups.first(where: { $0.id == groupId }) else { return }
        let artifacts = ChatLocalCache.shared.loadCollabGroupSync(groupKey: group.id)?.artifacts ?? []
        selectedNodeDrawer = SelectedNodeDrawerTarget(
            id: "group-\(group.id)-\(Date().timeIntervalSince1970)",
            item: group.members.first?.item,
            group: group,
            artifacts: artifacts,
            isInterrupted: group.interruptedCount > 0
        )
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

    // MARK: - 空筛选态 & 异常降级原生列表（防白屏兜底）

    private func emptyFilterStateView(counts: LunaTaskNetworkCounts) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: activeFilter == .needsDecision ? "checkmark.seal.fill" : "point.3.connected.trianglepath.dotted")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(activeFilter == .needsDecision ? LunaColors.success : LunaColors.tertiaryText)
            Text(activeFilter == .needsDecision ? "暂时没有等你拍板的任务" : "当前筛选下没有任务节点")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(activeFilter == .needsDecision ? "所有任务都在顺利推进中，可以切回「全部」查看全局网络。" : "试试切回「全部」或开启已完成任务。")
                .font(.system(size: 13.5))
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if activeFilter != .all || hideCompleted {
                Button("查看全部任务") {
                    activeFilter = .all
                    hideCompleted = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func nativeFallbackListView(counts: LunaTaskNetworkCounts) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(LunaColors.accent)
                    Text("已自动切换为原生任务线视图，点击可查看详情与成果")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Button("重新加载画布") {
                        webViewFailed = false
                        reloadToken &+= 1
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(12)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                ForEach(boardItems) { item in
                    let st = LunaTaskNetworkGraphBuilder.classifyStatus(item: item)
                    if LunaTaskNetworkGraphBuilder.matchesFilter(status: st, filter: activeFilter, hideCompleted: hideCompleted) {
                        Button {
                            handleSelectTaskNode(itemId: item.id, groupId: "")
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(st == .decision ? LunaColors.warning : (st == .working ? LunaColors.accent : LunaColors.success))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .lineLimit(1)
                                    Text("\(item.bot?.name ?? "助手") · \(st.label)")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .padding(12)
                            .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 74)
            .padding(.bottom, 24)
        }
    }
}

// MARK: - 原生节点详情抽屉（一眼看成果 + 一键直达会话）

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
                    // 头部：负责 Bot + 状态标签 + 标题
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
                            Text(subtitle)
                                .font(.system(size: 14))
                                .foregroundStyle(LunaColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 协作进度（如属于多 Bot 协作组）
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

                    // 干了什么成果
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

                    // 底部核心操作（严格 ≤ 2 主按钮 + 可选续跑）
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
            .navigationTitle("任务节点")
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
    var onSelectTaskNode: (String, String) -> Void
    var onSelectTaskGroup: (String) -> Void
    var onLoadFailed: () -> Void
    var latestPayloadJSON: String = "{}"
    var lastFitToken: Int = 0
    var lastReloadToken: Int = 0
    var isReady = false
    weak var webView: WKWebView?

    init(
        onSelectTaskNode: @escaping (String, String) -> Void,
        onSelectTaskGroup: @escaping (String) -> Void,
        onLoadFailed: @escaping () -> Void
    ) {
        self.onSelectTaskNode = onSelectTaskNode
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
        case "selectTaskNode":
            let itemId = (dict["itemId"] as? String) ?? ""
            let groupId = (dict["groupId"] as? String) ?? ""
            Task { @MainActor in self.onSelectTaskNode(itemId, groupId) }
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
    let onSelectTaskNode: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onSelectTaskNode: onSelectTaskNode,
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
        context.coordinator.onSelectTaskNode = onSelectTaskNode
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
    let onSelectTaskNode: (String, String) -> Void
    let onSelectTaskGroup: (String) -> Void
    let onLoadFailed: () -> Void

    func makeCoordinator() -> LunaTaskNetworkWebCoordinator {
        LunaTaskNetworkWebCoordinator(
            onSelectTaskNode: onSelectTaskNode,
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
        context.coordinator.onSelectTaskNode = onSelectTaskNode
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
