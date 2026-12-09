#if os(macOS)
import SwiftUI

// MARK: - Luna Agent Mac 原生「任务看板」工作区（四列原生泳道 / 紧凑清单 + 水平排队条 + 右侧结构化详情面板）

struct MacBoardWorkspaceView: View {
    @Environment(LunaStore.self) private var appStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var maus = LunaMausBotStore.shared
    private var videoProjectStore = LunaVideoProjectStore.shared
    @Bindable private var router = AppRouter.shared

    private enum LayoutStyle: String {
        case kanban
        case compactList
    }

    private enum DetailTarget: Equatable {
        case item(LunaMausUnifiedBoardItem)
        case group(LunaBoardCollabGroup)

        var entryId: String {
            switch self {
            case .item(let i): return "item:\(i.id)"
            case .group(let g): return "group:\(g.id)"
            }
        }
    }

    private struct ActionFeedbackBanner {
        let text: String
        let isError: Bool
        let retryAction: (() -> Void)?
    }

    @State private var displayMode: LunaBoardDisplayMode = .list
    @State private var layoutStyle: LayoutStyle = .kanban
    @State private var selectedBotId: String = ""
    @State private var includePrimaryBot: Bool = false
    @State private var selectedColumnFilter: LunaMausBoardColumn? = nil
    @State private var searchText: String = ""
    @FocusState private var isSearchFocused: Bool

    @State private var isQueueExpanded: Bool = true
    @State private var expandedGroupIds: Set<String> = []
    @State private var dismissedInterruptedSignature: String? = nil

    // 右侧结构化详情抽屉状态与钻取栈
    @State private var detailTarget: DetailTarget? = nil
    @State private var detailBackStack: [(title: String, target: DetailTarget)] = []
    @State private var isDetailPresented: Bool = false

    // 弹窗与反馈态
    @State private var showCreateCard = false
    @State private var showCreateVideoProject = false
    @State private var createInitialTitle = ""
    @State private var createInitialDescription = ""
    @State private var createDefaultColumn: LunaMausBoardColumn = .todo
    @State private var createDefaultDispatchNow = true
    @State private var pendingCancelQueueTask: LunaTaskQueueItem? = nil
    @State private var feedbackBanner: ActionFeedbackBanner? = nil
    @State private var feedbackBannerTask: Task<Void, Never>? = nil
    @State private var lastAutoRefreshAt: Date = .distantPast

    // MARK: - 同源数据派生

    private var baseItems: [LunaMausUnifiedBoardItem] {
        maus.boardItems(includePrimaryBot: includePrimaryBot)
    }

    private var filterableBots: [LunaMausBot] {
        includePrimaryBot ? maus.bots : maus.subBots
    }

    private var searchFilteredItems: [LunaMausUnifiedBoardItem] {
        var list = baseItems
        if !selectedBotId.isEmpty {
            list = list.filter { $0.bot?.id == selectedBotId }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { item in
                item.title.lowercased().contains(q)
                    || item.subtitle.lowercased().contains(q)
                    || (item.bot?.name.lowercased().contains(q) ?? false)
            }
        }
        return list
    }

    private var splitData: (groups: [LunaBoardCollabGroup], standaloneItems: [LunaMausUnifiedBoardItem]) {
        maus.buildCollabGroups(from: searchFilteredItems)
    }

    private var entriesByColumn: [LunaMausBoardColumn: [MacBoardColumnEntry]] {
        var buckets: [LunaMausBoardColumn: [MacBoardColumnEntry]] = [:]
        for g in splitData.groups {
            buckets[g.resolvedColumn, default: []].append(.collabGroup(g))
        }
        for item in splitData.standaloneItems {
            buckets[item.column, default: []].append(.singleItem(item))
        }
        for col in LunaMausBoardColumn.allCases {
            if let list = buckets[col] {
                buckets[col] = list.sorted { a, b in
                    if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
                    return a.id < b.id
                }
            }
        }
        return buckets
    }

    private var queuedTasks: [LunaTaskQueueItem] {
        let base = maus.visibleQueuedTasks(selectedBotId: selectedBotId)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { task in
            let botName = maus.bots.first(where: { $0.id == task.targetBotId })?.name.lowercased() ?? ""
            return task.title.lowercased().contains(q) || botName.contains(q)
        }
    }

    private var interruptedItems: [LunaMausUnifiedBoardItem] {
        searchFilteredItems.filter { maus.boardItemInterruptionReason($0) != nil }
    }

    private var hasActiveFilters: Bool {
        !selectedBotId.isEmpty
            || selectedColumnFilter != nil
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var toolbarProgressSubtitle: String {
        let inProgress = entriesByColumn[.inProgress]?.count ?? 0
        let inReview = entriesByColumn[.inReview]?.count ?? 0
        let total = LunaMausBoardColumn.allCases.reduce(0) { $0 + (entriesByColumn[$1]?.count ?? 0) }
        var parts: [String] = []
        if inProgress > 0 { parts.append("进行中 \(inProgress)") }
        if inReview > 0 { parts.append("待确认 \(inReview)") }
        if parts.isEmpty {
            return total > 0 ? "共 \(total) 项" : "暂无任务"
        }
        return parts.joined(separator: " · ")
    }

    private var selectedBotName: String? {
        guard !selectedBotId.isEmpty else { return nil }
        return maus.bots.first(where: { $0.id == selectedBotId })?.name
    }

    private var activeDetailEntryId: String? {
        guard isDetailPresented else { return nil }
        return detailTarget?.entryId
    }

    private var drawerAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88)
    }

    // MARK: - Body

    var body: some View {
        Group {
            if !maus.isConfigured {
                unconfiguredBoardCanvas
            } else {
                switch displayMode {
                case .list:
                    kanbanMainWorkspace
                case .whiteboard:
                    whiteboardWorkspace
                case .videoStudio:
                    MacVideoStudioWorkspaceView(
                        displayMode: $displayMode,
                        showCreateProjectSheet: $showCreateVideoProject
                    )
                case .appleAppStudio:
                    LunaAppleAppStudioView(displayMode: $displayMode, hideTopModeSwitch: true)
                case .webStudio:
                    LunaWebStudioView(displayMode: $displayMode, hideTopModeSwitch: true)
                }
            }
        }
        .toolbar { boardToolbar }
        .onExitCommand {
            if isDetailPresented && layoutStyle == .kanban {
                closeDetailPanel()
            } else if !searchText.isEmpty {
                searchText = ""
            }
        }
        .task {
            maus.reloadConfigFromPersistence()
            if maus.isConfigured {
                await refreshAll(includeWhiteboard: displayMode == .whiteboard, force: true)
            }
        }
        .onAppear {
            consumePendingBoardRoute()
        }
        .onChange(of: router.boardNavigationNonce) { _, _ in
            consumePendingBoardRoute()
        }
        .onChange(of: router.macBoardSearchFocusNonce) { _, _ in
            displayMode = .list
            isSearchFocused = true
        }
        .onChange(of: router.macBoardRefreshNonce) { _, _ in
            Task { await refreshAll(includeWhiteboard: displayMode == .whiteboard, force: true) }
        }
        .onChange(of: router.macBoardToggleDetailNonce) { _, _ in
            toggleDetailPanel()
        }
        .onChange(of: router.macBoardLayoutToggleNonce) { _, _ in
            toggleLayoutStyle()
        }
        .onChange(of: router.macBoardDisplayModeNonce) { _, _ in
            if let mode = router.pendingMacBoardDisplayMode {
                router.pendingMacBoardDisplayMode = nil
                displayMode = mode
            }
        }
        .onChange(of: displayMode) { _, next in
            guard maus.isConfigured else { return }
            if next == .whiteboard {
                Task { await refreshAll(includeWhiteboard: true, force: false) }
            } else if next == .videoStudio {
                Task { await LunaVideoProjectStore.shared.refresh(force: true) }
            }
        }
        .onChange(of: scenePhase) { _, next in
            guard next == .active, appStore.selectedTab == .board, maus.isConfigured else { return }
            if displayMode == .videoStudio {
                Task { await LunaVideoProjectStore.shared.refresh(force: false) }
            } else {
                Task { await refreshAll(includeWhiteboard: displayMode == .whiteboard, force: false) }
            }
        }
        .sheet(isPresented: $showCreateCard, onDismiss: {
            createInitialTitle = ""
            createInitialDescription = ""
            createDefaultDispatchNow = true
        }) {
            LunaMausCreateBoardCardSheet(
                defaultColumn: createDefaultColumn,
                defaultBotId: selectedBotId.isEmpty ? (maus.subBots.first?.id ?? "") : selectedBotId,
                initialTitle: createInitialTitle,
                initialDescription: createInitialDescription,
                defaultDispatchNow: createDefaultDispatchNow
            )
            .frame(minWidth: 460, minHeight: 380)
        }
        .confirmationDialog(
            "取消这项排队任务？",
            isPresented: Binding(
                get: { pendingCancelQueueTask != nil },
                set: { if !$0 { pendingCancelQueueTask = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingCancelQueueTask
        ) { task in
            Button("确认取消排队", role: .destructive) {
                pendingCancelQueueTask = nil
                performCancelQueueTask(task)
            }
            Button("先留着", role: .cancel) {
                pendingCancelQueueTask = nil
            }
        } message: { task in
            Text("取消后「\(task.title)」将不再自动安排给助手，之后随时可以重新发任务。")
        }
    }

    // MARK: - 1. 原生 Unified Toolbar（52pt，右侧主操作严格 ≤3 个）

    @ToolbarContentBuilder
    private var boardToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                Text(displayMode.label)
                    .font(MacTypography.toolbarTitle)
                    .foregroundStyle(MacNativeColors.label)

                if maus.isConfigured && displayMode.unifiedGroup == .whiteboardAndTasks {
                    Text(toolbarProgressSubtitle)
                        .font(MacTypography.metadataMedium.monospacedDigit())
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                }
            }
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 8) {
                LunaBoardModeSegmentedSwitch(mode: $displayMode, showWhiteboardSubToggle: false)

                if displayMode.unifiedGroup == .whiteboardAndTasks {
                    Picker("布局", selection: Binding(
                        get: {
                            if displayMode == .whiteboard { return "whiteboard" }
                            return layoutStyle == .kanban ? "kanban" : "compact"
                        },
                        set: { next in
                            withAnimation(drawerAnimation) {
                                if next == "whiteboard" {
                                    displayMode = .whiteboard
                                } else {
                                    displayMode = .list
                                    layoutStyle = (next == "kanban") ? .kanban : .compactList
                                }
                            }
                        }
                    )) {
                        Text("看板").tag("kanban")
                        Text("清单").tag("compact")
                        Text("白板").tag("whiteboard")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 176)
                }
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if displayMode == .videoStudio {
                Button {
                    showCreateVideoProject = true
                } label: {
                    Label("新建视频项目", systemImage: "plus")
                }
                .help("新建视频项目 (⌘N)")
                .accessibilityLabel("新建视频项目")
            } else {
                Button {
                    openCreateCard(column: selectedColumnFilter ?? .todo)
                } label: {
                    Image(systemName: "plus")
                }
                .help("新建任务 (⌘N)")
                .accessibilityLabel("新建任务")
            }

            MacNetworkAlertToolbarButton()
            MacNativeBellToolbarButton()
        }
    }

    // MARK: - 2. 看板主工作区（筛选条 + 横幅 + 水平排队条 + 四列/清单画布 + 右侧结构化详情抽屉）

    private var kanbanMainWorkspace: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                filterAndStatsBar

                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.55))
                    .frame(height: 0.5)

                if let banner = feedbackBanner {
                    actionFeedbackBannerView(banner)
                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.45))
                        .frame(height: 0.5)
                }

                let interrupted = interruptedItems
                let sig = interrupted.map(\.id).sorted().joined(separator: "|")
                if !interrupted.isEmpty && dismissedInterruptedSignature != sig {
                    interruptedRecoveryBanner(items: interrupted, signature: sig)
                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.45))
                        .frame(height: 0.5)
                }

                if !queuedTasks.isEmpty {
                    queuedTasksStrip(items: queuedTasks)
                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.5))
                        .frame(height: 0.5)
                }

                switch layoutStyle {
                case .kanban:
                    fourColumnKanbanCanvas
                case .compactList:
                    compactListWorkspace
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacNativeColors.windowBackground)

            if layoutStyle == .kanban && isDetailPresented && detailTarget != nil {
                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.6))
                    .frame(width: 0.5)

                structuredDetailDrawer
                    .frame(minWidth: 440, idealWidth: 490, maxWidth: 540)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: - 3. 二级筛选与统计条（38pt）

    private var filterAndStatsBar: some View {
        HStack(spacing: 6) {
            // 四列状态统计与单列筛选按钮
            ForEach(LunaMausBoardColumn.allCases) { col in
                columnStatFilterButton(col, count: entriesByColumn[col]?.count ?? 0)
            }

            Spacer(minLength: 8)

            // [⊞ | ☰] 视图模式切换
            HStack(spacing: 2) {
                layoutToggleButton(style: .kanban, icon: "rectangle.split.3x1", label: "四列看板")
                layoutToggleButton(style: .compactList, icon: "list.bullet", label: "紧凑清单")
            }
            .padding(2)
            .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .help("切换四列看板 / 紧凑清单 (⌥⌘L)")

            // 助手筛选 + 包含主助手开关
            Menu {
                Button {
                    selectedBotId = ""
                } label: {
                    Label("全部助手", systemImage: selectedBotId.isEmpty ? "checkmark" : "person.2")
                }

                Divider()

                ForEach(filterableBots) { bot in
                    Button {
                        selectedBotId = (selectedBotId == bot.id) ? "" : bot.id
                    } label: {
                        let label = bot.isWorking ? "\(bot.name) · 执行中" : bot.name
                        Label(label, systemImage: selectedBotId == bot.id ? "checkmark" : (bot.isWorking ? "bolt.fill" : "person"))
                    }
                }

                if let primary = maus.primaryBot {
                    Divider()
                    Button {
                        includePrimaryBot.toggle()
                        if !includePrimaryBot && selectedBotId == primary.id {
                            selectedBotId = ""
                        }
                    } label: {
                        Label("包含 \(primary.name)", systemImage: includePrimaryBot ? "checkmark.square.fill" : "square")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedBotName ?? "全部助手")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selectedBotId.isEmpty ? MacNativeColors.secondaryLabel : Color.accentColor)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .macNativeHover(cornerRadius: 6)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("按助手筛选任务")

            // 紧凑搜索框（⌘F 聚焦）
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)

                TextField("搜索任务或助手", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isSearchFocused)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 185, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(MacNativeColors.controlSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSearchFocused ? Color.accentColor.opacity(0.65) : MacNativeColors.separator.opacity(0.55),
                        lineWidth: isSearchFocused ? 1 : 0.5
                    )
            )
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(MacNativeColors.windowBackground)
    }

    private func columnStatFilterButton(_ col: LunaMausBoardColumn, count: Int) -> some View {
        let isSelected = selectedColumnFilter == col
        let tint = MacBoardFormatters.columnTint(for: col)

        return Button {
            selectedColumnFilter = isSelected ? nil : col
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6.5, height: 6.5)
                Text(col.label)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                Text("\(count)")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.accentColor : MacNativeColors.tertiaryLabel)
            }
            .foregroundStyle(isSelected ? Color.accentColor : MacNativeColors.label)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
            .macNativeHover(cornerRadius: 6)
        }
        .buttonStyle(.plain)
        .help(isSelected ? "点击恢复显示全部四列" : "仅查看「\(col.label)」列")
    }

    private func layoutToggleButton(style: LayoutStyle, icon: String, label: String) -> some View {
        let isSelected = layoutStyle == style
        return Button {
            switchLayoutStyle(to: style)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isSelected ? MacNativeColors.label : MacNativeColors.secondaryLabel)
                .frame(width: 24, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? MacNativeColors.controlSurface : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 4. 中断恢复横幅 & 操作反馈横幅

    private func interruptedRecoveryBanner(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
        let isBusy = maus.isResumingInterruptedTasks
        let distinctBots = Set(items.compactMap { $0.bot?.name }).count
        let subtitle = distinctBots > 1
            ? "刚才服务重启导致 \(distinctBots) 位助手停在中途，点一下即可全组从断点继续。"
            : "刚才服务重启导致任务停在中途，点一下即可从断点继续推进。"

        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(MacNativeColors.systemOrange)

            HStack(spacing: 6) {
                Text("检测到 \(items.count) 项任务意外中断")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                triggerResume(items: items)
            } label: {
                HStack(spacing: 5) {
                    if isBusy {
                        ProgressView().controlSize(.small).scaleEffect(0.75)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                    }
                    Text(isBusy ? "正在续跑…" : "一键全组续跑（\(items.count) 项）")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(MacNativeColors.systemOrange)
            .controlSize(.small)
            .disabled(isBusy)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    dismissedInterruptedSignature = signature
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .macNativeHover(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .help("暂时收起中断提醒")
            .accessibilityLabel("暂时收起中断提醒")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(MacNativeColors.systemOrange.opacity(0.10))
    }

    private func actionFeedbackBannerView(_ banner: ActionFeedbackBanner) -> some View {
        let tint = banner.isError ? MacNativeColors.systemOrange : MacNativeColors.systemGreen
        return HStack(spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)

            Text(banner.text)
                .font(.system(size: 12))
                .foregroundStyle(MacNativeColors.label)
                .lineLimit(1)

            Spacer(minLength: 6)

            if banner.isError, let retry = banner.retryAction {
                Button("重试") {
                    feedbackBanner = nil
                    retry()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) { feedbackBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(tint.opacity(0.09))
    }

    // MARK: - 5. 可折叠水平排队条（泳道正上方）

    private func queuedTasksStrip(items: [LunaTaskQueueItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.systemOrange)

                Text("排队中")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)

                Text("\(items.count)")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(MacNativeColors.systemOrange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(MacNativeColors.systemOrange.opacity(0.12), in: Capsule())

                Text("· 按优先级自动接力")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)

                Spacer()

                Button {
                    withAnimation(.easeOut(duration: 0.18)) { isQueueExpanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(isQueueExpanded ? "收起" : "展开")
                            .font(.system(size: 12.5, weight: .medium))
                        Image(systemName: isQueueExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .macNativeHover(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isQueueExpanded ? "收起排队列表" : "展开排队列表")
            }
            .padding(.horizontal, 14)
            .frame(height: 32)

            if isQueueExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { task in
                            let bot = maus.bots.first(where: { $0.id == task.targetBotId })
                            let isMutating = maus.mutatingQueueTaskIds.contains(task.id)
                            let reason = task.waitingReasonText(botIsWorking: bot?.isWorking == true, locks: maus.taskQueueLocks)
                            MacBoardQueuedTaskCard(
                                task: task,
                                bot: bot,
                                waitingReason: reason,
                                isMutating: isMutating,
                                onPinToTop: { performUpdateQueuePriority(task, to: .urgent) },
                                onChangePriority: { performUpdateQueuePriority(task, to: $0) },
                                onRequestCancel: { pendingCancelQueueTask = task }
                            )
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }
        }
        .background(MacNativeColors.windowBackground)
    }

    // MARK: - 6. 四列原生泳道画布（响应式等宽 / 横向滚动）

    private var fourColumnKanbanCanvas: some View {
        let totalVisible = LunaMausBoardColumn.allCases.reduce(0) { $0 + (entriesByColumn[$1]?.count ?? 0) }
        let displayedColumns: [LunaMausBoardColumn] = selectedColumnFilter.map { [$0] } ?? LunaMausBoardColumn.allCases

        return Group {
            if totalVisible == 0 && queuedTasks.isEmpty {
                emptyBoardStateView
            } else {
                GeometryReader { geo in
                    let fitEqualWidth = displayedColumns.count == 1 || geo.size.width >= 960
                    if fitEqualWidth {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(displayedColumns) { col in
                                columnView(for: col)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .padding(14)
                    } else {
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(displayedColumns) { col in
                                    columnView(for: col)
                                        .frame(width: 276)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
        }
    }

    private func columnView(for col: LunaMausBoardColumn) -> some View {
        MacBoardColumnView(
            column: col,
            entries: entriesByColumn[col] ?? [],
            selectedEntryId: activeDetailEntryId,
            expandedGroupIds: expandedGroupIds,
            resumingGroupIds: maus.resumingCollabGroupIds,
            isResumingGlobal: maus.isResumingInterruptedTasks,
            interruptionReasonProvider: { maus.boardItemInterruptionReason($0) },
            onCreateInColumn: { openCreateCard(column: col) },
            onSelectItem: { openDetail(.item($0)) },
            onSelectGroup: { group in
                if group.isMultiBotCollab {
                    openDetail(.group(group))
                } else if let first = group.items.first {
                    openDetail(.item(first))
                }
            },
            onToggleExpandGroup: { toggleGroupExpand($0) },
            onResumeGroup: { group in
                triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
            },
            onOpenItemInChat: { openItemInStandardChat($0) },
            onMoveItemToColumn: { item, target in
                moveItem(item, to: target)
            },
            onSendItemToWhiteboard: { item in
                LunaWhiteboardStore.shared.addTaskCard(item)
                displayMode = .whiteboard
            },
            onSendGroupToWhiteboard: { group in
                LunaWhiteboardStore.shared.addCollabGroup(group)
                displayMode = .whiteboard
            },
            onDeleteOrHideItem: { deleteOrHideItem($0) },
            onDropTaskId: { taskId in
                handleDropTask(id: taskId, to: col)
            }
        )
    }

    // MARK: - 7. 紧凑清单模式（左 350pt 原生分组列表 + 右常驻结构化详情）

    private var compactListWorkspace: some View {
        let displayedColumns: [LunaMausBoardColumn] = selectedColumnFilter.map { [$0] } ?? [.inProgress, .inReview, .todo, .done]
        let nonEmptyBuckets: [(column: LunaMausBoardColumn, entries: [MacBoardColumnEntry])] = displayedColumns.compactMap { col in
            guard let list = entriesByColumn[col], !list.isEmpty else { return nil }
            return (col, list)
        }

        return HStack(spacing: 0) {
            Group {
                if nonEmptyBuckets.isEmpty {
                    emptyBoardStateView
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(nonEmptyBuckets, id: \.column) { bucket in
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(MacBoardFormatters.columnTint(for: bucket.column))
                                            .frame(width: 6.5, height: 6.5)
                                        Text(bucket.column.label)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                        Text("\(bucket.entries.count)")
                                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)

                                    ForEach(bucket.entries) { entry in
                                        switch entry {
                                        case .collabGroup(let group):
                                            MacBoardCollabGroupCard(
                                                group: group,
                                                isExpanded: expandedGroupIds.contains(group.id),
                                                isSelected: detailTarget?.entryId == entry.id,
                                                isResuming: maus.resumingCollabGroupIds.contains(group.id) || maus.isResumingInterruptedTasks,
                                                selectedItemId: currentSelectedItemId,
                                                onOpenGroup: {
                                                    if group.isMultiBotCollab {
                                                        openDetail(.group(group))
                                                    } else if let first = group.items.first {
                                                        openDetail(.item(first))
                                                    }
                                                },
                                                onToggleExpand: { toggleGroupExpand(group.id) },
                                                onSelectMemberItem: { openDetail(.item($0)) },
                                                onResumeGroup: {
                                                    triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
                                                },
                                                onSendToWhiteboard: {
                                                    LunaWhiteboardStore.shared.addCollabGroup(group)
                                                    displayMode = .whiteboard
                                                }
                                            )
                                        case .singleItem(let item):
                                            MacBoardTaskCard(
                                                item: item,
                                                isSelected: detailTarget?.entryId == entry.id,
                                                interruptionReason: maus.boardItemInterruptionReason(item),
                                                onOpen: { openDetail(.item(item)) },
                                                onOpenInChat: item.bot != nil ? { openItemInStandardChat(item) } : nil,
                                                onMoveToColumn: { moveItem(item, to: $0) },
                                                onSendToWhiteboard: {
                                                    LunaWhiteboardStore.shared.addTaskCard(item)
                                                    displayMode = .whiteboard
                                                },
                                                onDeleteOrHide: { deleteOrHideItem(item) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .frame(width: 350)
            .background(MacNativeColors.windowBackground)

            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.6))
                .frame(width: 0.5)

            structuredDetailDrawer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var currentSelectedItemId: String? {
        if case .item(let i) = detailTarget { return i.id }
        return nil
    }

    // MARK: - 8. 右侧结构化任务详情 / 协同态势沙盘

    @ViewBuilder
    private var structuredDetailDrawer: some View {
        if let target = detailTarget {
            switch target {
            case .item(let item):
                let latestItem = baseItems.first(where: { $0.id == item.id }) ?? item
                let backEntry = detailBackStack.last
                MacBoardTaskDetailPanel(
                    item: latestItem,
                    backBreadcrumbTitle: backEntry?.title,
                    onBackBreadcrumb: backEntry != nil ? { popDetailBackStack() } : nil,
                    onClose: { closeDetailPanel() },
                    onOpenInStandardChat: { bot, tid in
                        router.openMacBotSession(botId: bot.id, threadId: tid, store: appStore)
                    },
                    onSendToWhiteboard: { targetItem in
                        LunaWhiteboardStore.shared.addTaskCard(targetItem)
                        displayMode = .whiteboard
                    },
                    onDeleteOrHide: { targetItem in
                        deleteOrHideItem(targetItem)
                    },
                    onDrilldownItem: { subItem in
                        pushDetail(target: .item(subItem), previousTitle: "返回上级任务")
                    }
                )
                .id(latestItem.id)

            case .group(let group):
                let latestGroup = splitData.groups.first(where: { $0.id == group.id }) ?? group
                LunaCollabMissionView(
                    group: latestGroup,
                    isEmbeddedInMacInspector: true,
                    onCloseInspector: { closeDetailPanel() },
                    onOpenMemberTask: { memberItem in
                        pushDetail(target: .item(memberItem), previousTitle: "返回协同组")
                    }
                )
                .id(latestGroup.id)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                Text("在左侧选择一项任务查看计划、进展与成果")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacNativeColors.canvasBackground)
        }
    }

    // MARK: - 9. 白板工作区（支持右侧抽屉直开详情）

    private var whiteboardWorkspace: some View {
        HStack(spacing: 0) {
            LunaWhiteboardView(
                displayMode: $displayMode,
                includePrimaryBot: includePrimaryBot,
                boardItems: baseItems,
                collabGroups: maus.buildCollabGroups(from: baseItems).groups,
                onOpenTaskDetail: { item in
                    openDetail(.item(item))
                },
                onOpenCollabGroup: { group in
                    if group.isMultiBotCollab {
                        openDetail(.group(group))
                    } else if let first = group.items.first {
                        openDetail(.item(first))
                    }
                },
                onResumeGroup: { group in
                    triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
                },
                onRefresh: {
                    await refreshAll(includeWhiteboard: true, force: true)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isDetailPresented && detailTarget != nil {
                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.6))
                    .frame(width: 0.5)

                structuredDetailDrawer
                    .frame(minWidth: 440, idealWidth: 490, maxWidth: 540)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: - 10. 空态与未连接态

    private var emptyBoardStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: hasActiveFilters ? "line.3.horizontal.decrease.circle" : "rectangle.3.group")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(MacNativeColors.tertiaryLabel)

            Text(hasActiveFilters ? "当前筛选条件下没有任务" : "还没有任务，点右上角 + 新建第一项")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(MacNativeColors.secondaryLabel)

            if hasActiveFilters {
                Button("清除筛选") {
                    selectedBotId = ""
                    selectedColumnFilter = nil
                    searchText = ""
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("新建任务") {
                    openCreateCard(column: .todo)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var unconfiguredBoardCanvas: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.3.group.fill")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(MacNativeColors.tertiaryLabel)

            Text("连接电脑后即可查看团队任务看板")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MacNativeColors.label)

            Text("连上后，所有助手正在推进的工作、排队任务和协作进展都会实时同步在这里。")
                .font(.system(size: 13))
                .foregroundStyle(MacNativeColors.secondaryLabel)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            Button("显示本机配对码") {
                router.showMacPairQRSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacNativeColors.windowBackground)
    }

    // MARK: - 动作与数据同步

    private func openDetail(_ target: DetailTarget) {
        detailBackStack.removeAll()
        detailTarget = target
        withAnimation(drawerAnimation) {
            isDetailPresented = true
        }
    }

    private func pushDetail(target: DetailTarget, previousTitle: String) {
        if let current = detailTarget {
            detailBackStack.append((title: previousTitle, target: current))
        }
        detailTarget = target
        withAnimation(drawerAnimation) {
            isDetailPresented = true
        }
    }

    private func popDetailBackStack() {
        guard let last = detailBackStack.popLast() else { return }
        detailTarget = last.target
    }

    private func closeDetailPanel() {
        withAnimation(drawerAnimation) {
            isDetailPresented = false
        }
        if layoutStyle == .kanban {
            detailBackStack.removeAll()
        }
    }

    private func toggleDetailPanel() {
        if isDetailPresented {
            closeDetailPanel()
        } else {
            if detailTarget == nil, let first = firstAvailableEntryTarget() {
                detailTarget = first
            }
            if detailTarget != nil {
                withAnimation(drawerAnimation) {
                    isDetailPresented = true
                }
            }
        }
    }

    private func toggleLayoutStyle() {
        switchLayoutStyle(to: layoutStyle == .kanban ? .compactList : .kanban)
    }

    private func switchLayoutStyle(to next: LayoutStyle) {
        layoutStyle = next
        if next == .compactList {
            if detailTarget == nil, let first = firstAvailableEntryTarget() {
                detailTarget = first
            }
            isDetailPresented = true
        }
    }

    private func firstAvailableEntryTarget() -> DetailTarget? {
        for col in [LunaMausBoardColumn.inProgress, .inReview, .todo, .done] {
            if let first = entriesByColumn[col]?.first {
                switch first {
                case .collabGroup(let g):
                    return g.isMultiBotCollab ? .group(g) : g.items.first.map { .item($0) }
                case .singleItem(let i):
                    return .item(i)
                }
            }
        }
        return nil
    }

    private func openCreateCard(column: LunaMausBoardColumn) {
        createInitialTitle = ""
        createInitialDescription = ""
        createDefaultColumn = column
        createDefaultDispatchNow = true
        showCreateCard = true
    }

    private func openItemInStandardChat(_ item: LunaMausUnifiedBoardItem) {
        guard let bot = item.bot else { return }
        router.openMacBotSession(botId: bot.id, threadId: item.threadId, store: appStore)
    }

    private func toggleGroupExpand(_ groupId: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            if expandedGroupIds.contains(groupId) {
                expandedGroupIds.remove(groupId)
            } else {
                expandedGroupIds.insert(groupId)
            }
        }
    }

    private func moveItem(_ item: LunaMausUnifiedBoardItem, to target: LunaMausBoardColumn) {
        guard item.column != target else { return }
        Task {
            await maus.moveBoardItem(item, to: target)
            showFeedback("已将「\(item.title)」移到「\(target.label)」", isError: false)
        }
    }

    private func handleDropTask(id taskId: String, to targetColumn: LunaMausBoardColumn) -> Bool {
        guard let item = baseItems.first(where: { $0.id == taskId }) else { return false }
        guard item.column != targetColumn else { return false }
        moveItem(item, to: targetColumn)
        return true
    }

    private func deleteOrHideItem(_ item: LunaMausUnifiedBoardItem) {
        if case .item(let active) = detailTarget, active.id == item.id {
            closeDetailPanel()
            detailTarget = nil
        }
        if let cardId = item.customCardId {
            Task {
                await maus.deleteBoardCard(id: cardId)
                showFeedback("已删除任务卡片「\(item.title)」", isError: false)
            }
        } else if let tid = item.threadId, !tid.isEmpty {
            maus.hideBoardThread(tid)
            showFeedback("已从看板移除「\(item.title)」", isError: false)
        }
    }

    private func triggerResume(items: [LunaMausUnifiedBoardItem], groupId: String? = nil, groupTitle: String? = nil) {
        Task {
            let res = await maus.resumeInterruptedItems(items, groupId: groupId, groupTitle: groupTitle)
            let isErr = res.succeeded == 0
            showFeedback(
                res.message,
                isError: isErr,
                retryAction: isErr ? { triggerResume(items: items, groupId: groupId, groupTitle: groupTitle) } : nil
            )
        }
    }

    private func performUpdateQueuePriority(_ task: LunaTaskQueueItem, to priority: LunaMausBoardPriority) {
        Task {
            let res = await maus.updateQueueTaskPriority(id: task.id, to: priority)
            showFeedback(
                res.message,
                isError: !res.ok,
                retryAction: (!res.ok && res.retryable) ? { performUpdateQueuePriority(task, to: priority) } : nil
            )
        }
    }

    private func performCancelQueueTask(_ task: LunaTaskQueueItem) {
        Task {
            let res = await maus.cancelQueueTask(id: task.id)
            showFeedback(
                res.message,
                isError: !res.ok,
                retryAction: (!res.ok && res.retryable) ? { performCancelQueueTask(task) } : nil
            )
        }
    }

    private func consumePendingBoardRoute() {
        if router.pendingOpenBoardCreateSheet {
            router.pendingOpenBoardCreateSheet = false
            createInitialTitle = router.pendingBoardCreateTitle
            createInitialDescription = router.pendingBoardCreateDescription
            createDefaultColumn = router.pendingBoardCreateDefaultColumn
            createDefaultDispatchNow = false
            router.pendingBoardCreateTitle = ""
            router.pendingBoardCreateDescription = ""
            showCreateCard = true
        }
        if router.pendingBoardFilterNeedsAttention {
            router.pendingBoardFilterNeedsAttention = false
            displayMode = .list
            selectedColumnFilter = .inReview
        }
        if let item = router.pendingBoardItem {
            router.pendingBoardItem = nil
            displayMode = .list
            openDetail(.item(item))
        }
    }

    private func refreshAll(includeWhiteboard: Bool = false, force: Bool = false) async {
        let now = Date()
        if !force, now.timeIntervalSince(lastAutoRefreshAt) < 2.0 {
            return
        }
        lastAutoRefreshAt = now
        async let b: Void = maus.refreshBots()
        async let bd: Void = maus.refreshBoard()
        async let tq: Void = maus.refreshTaskQueue(force: force)
        if includeWhiteboard {
            async let wb: Void = LunaWhiteboardStore.shared.pullFromServerIfPossible()
            _ = await (b, bd, tq, wb)
        } else {
            _ = await (b, bd, tq)
        }
        await refreshActiveBoardJobs()
    }

    private func refreshActiveBoardJobs() async {
        var seen = Set<String>()
        let uniqueIds = baseItems
            .filter { $0.isWorking || $0.column == .inProgress || $0.column == .inReview }
            .compactMap(\.threadId)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(16)
        guard !uniqueIds.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for tid in uniqueIds {
                group.addTask { await maus.loadJob(threadId: tid) }
            }
        }
    }

    private func showFeedback(_ text: String, isError: Bool, retryAction: (() -> Void)? = nil) {
        feedbackBannerTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            feedbackBanner = ActionFeedbackBanner(text: text, isError: isError, retryAction: retryAction)
        }
        feedbackBannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(isError ? 6.5 : 3.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                feedbackBanner = nil
            }
        }
    }
}
#endif
