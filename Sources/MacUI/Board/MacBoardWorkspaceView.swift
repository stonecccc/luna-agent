#if os(macOS)
import SwiftUI

// MARK: - Things 3 / Linear 级任务看板（左原生清单 + 右直出详情 + 顶栏系统原生分段器）

struct MacBoardWorkspaceView: View {
    @Environment(LunaStore.self) private var appStore
    private var maus = LunaMausBotStore.shared
    @Bindable private var router = AppRouter.shared

    @State private var displayMode: LunaBoardDisplayMode = .list
    @State private var selectedBotId: String = ""
    @State private var selectedStatusFilter: StatusFilter = .all
    @State private var selectedEntryId: String? = nil
    @State private var showCreateCard = false
    @State private var createInitialTitle = ""
    @State private var createInitialDescription = ""
    @State private var createDefaultColumn: LunaMausBoardColumn = .todo
    @State private var whiteboardDetailItem: LunaMausUnifiedBoardItem? = nil
    @State private var whiteboardCollabGroup: LunaBoardCollabGroup? = nil
    @State private var expandedGroupIds: Set<String> = []
    @State private var actionBanner: (text: String, isError: Bool)? = nil
    @State private var actionBannerTask: Task<Void, Never>? = nil

    private enum StatusFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case inProgress = "进行中"
        case needsAttention = "待确认"
        var id: String { rawValue }
    }

    private enum BoardEntry: Identifiable {
        case collabGroup(LunaBoardCollabGroup)
        case singleItem(LunaMausUnifiedBoardItem)

        var id: String {
            switch self {
            case .collabGroup(let g): return "group:\(g.id)"
            case .singleItem(let i): return "item:\(i.id)"
            }
        }

        var updatedAtMs: Double {
            switch self {
            case .collabGroup(let g): return g.updatedAtMs
            case .singleItem(let i): return i.updatedAtMs
            }
        }
    }

    private var allItems: [LunaMausUnifiedBoardItem] {
        maus.boardItems(includePrimaryBot: false)
    }

    private var scopedItems: [LunaMausUnifiedBoardItem] {
        var list = allItems
        if !selectedBotId.isEmpty {
            list = list.filter { $0.bot?.id == selectedBotId }
        }
        switch selectedStatusFilter {
        case .all:
            break
        case .inProgress:
            list = list.filter { $0.column == .inProgress || $0.isWorking }
        case .needsAttention:
            list = list.filter { $0.needsAttention || $0.column == .inReview }
        }
        return list
    }

    private var splitData: (groups: [LunaBoardCollabGroup], standaloneItems: [LunaMausUnifiedBoardItem]) {
        maus.buildCollabGroups(from: scopedItems)
    }

    private var queuedTasks: [LunaTaskQueueItem] {
        maus.visibleQueuedTasks(selectedBotId: selectedBotId)
    }

    private var entriesByColumn: [(column: LunaMausBoardColumn, entries: [BoardEntry])] {
        var buckets: [LunaMausBoardColumn: [BoardEntry]] = [:]
        for g in splitData.groups {
            buckets[g.resolvedColumn, default: []].append(.collabGroup(g))
        }
        for item in splitData.standaloneItems {
            buckets[item.column, default: []].append(.singleItem(item))
        }
        let orderedCols: [LunaMausBoardColumn] = [.inProgress, .inReview, .todo, .done]
        return orderedCols.compactMap { col in
            guard let list = buckets[col], !list.isEmpty else { return nil }
            let sorted = list.sorted { a, b in
                if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
                return a.id < b.id
            }
            return (col, sorted)
        }
    }

    private var resolvedSelectedItem: LunaMausUnifiedBoardItem? {
        guard let id = selectedEntryId else { return nil }
        if id.hasPrefix("item:") {
            let raw = String(id.dropFirst(5))
            return allItems.first(where: { $0.id == raw })
        }
        return nil
    }

    private var resolvedSelectedGroup: LunaBoardCollabGroup? {
        guard let id = selectedEntryId, id.hasPrefix("group:") else { return nil }
        let raw = String(id.dropFirst(6))
        return splitData.groups.first(where: { $0.id == raw })
    }

    var body: some View {
        Group {
            switch displayMode {
            case .list:
                listSplitWorkspace
            case .whiteboard:
                LunaWhiteboardView(
                    displayMode: $displayMode,
                    includePrimaryBot: false,
                    boardItems: allItems,
                    collabGroups: maus.buildCollabGroups(from: allItems).groups,
                    onOpenTaskDetail: { whiteboardDetailItem = $0 },
                    onOpenCollabGroup: { group in
                        if group.isMultiBotCollab {
                            whiteboardCollabGroup = group
                        } else if let first = group.items.first {
                            whiteboardDetailItem = first
                        }
                    },
                    onResumeGroup: { group in
                        Task {
                            let res = await maus.resumeInterruptedItems(group.interruptedItems)
                            showBanner(res.message, isError: res.failed > 0)
                        }
                    },
                    onRefresh: {
                        await maus.refreshBoard()
                    }
                )
            case .videoStudio:
                LunaBoardVideoStudioHostView(displayMode: $displayMode)
            }
        }
        .toolbar { boardToolbar }
        .task {
            await maus.refreshBoard()
            await maus.refreshTaskQueue(force: false)
            if selectedEntryId == nil, let first = entriesByColumn.first?.entries.first {
                selectedEntryId = first.id
            }
        }
        .onChange(of: router.boardNavigationNonce) { _, _ in
            if router.pendingOpenBoardCreateSheet {
                router.pendingOpenBoardCreateSheet = false
                createInitialTitle = router.pendingBoardCreateTitle
                createInitialDescription = router.pendingBoardCreateDescription
                createDefaultColumn = router.pendingBoardCreateDefaultColumn
                router.pendingBoardCreateTitle = ""
                router.pendingBoardCreateDescription = ""
                showCreateCard = true
            }
            if router.pendingBoardFilterNeedsAttention {
                router.pendingBoardFilterNeedsAttention = false
                selectedStatusFilter = .needsAttention
            }
            if let item = router.pendingBoardItem {
                router.pendingBoardItem = nil
                displayMode = .list
                selectedEntryId = "item:\(item.id)"
            }
        }
        .sheet(isPresented: $showCreateCard) {
            LunaMausCreateBoardCardSheet(
                defaultColumn: createDefaultColumn,
                defaultBotId: selectedBotId,
                initialTitle: createInitialTitle,
                initialDescription: createInitialDescription,
                defaultDispatchNow: true
            )
            .frame(minWidth: 460, minHeight: 380)
        }
        .sheet(item: $whiteboardDetailItem) { item in
            NavigationStack {
                LunaMausBoardTaskDetailView(item: item)
            }
            .frame(minWidth: 680, minHeight: 560)
        }
        .sheet(item: $whiteboardCollabGroup) { group in
            NavigationStack {
                LunaCollabGroupChatView(group: group)
            }
            .frame(minWidth: 720, minHeight: 600)
        }
    }

    // MARK: - 顶栏：系统原生 Picker(.segmented)（零手绘蓝胶囊）

    @ToolbarContentBuilder
    private var boardToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Text("任务看板")
                .font(MacTypography.toolbarTitle)
                .foregroundStyle(MacNativeColors.label)
        }

        ToolbarItem(placement: .principal) {
            Picker("显示模式", selection: $displayMode) {
                Text("列表").tag(LunaBoardDisplayMode.list)
                Text("白板").tag(LunaBoardDisplayMode.whiteboard)
                Text("视频工坊").tag(LunaBoardDisplayMode.videoStudio)
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                createInitialTitle = ""
                createInitialDescription = ""
                createDefaultColumn = .todo
                showCreateCard = true
            } label: {
                Image(systemName: "plus")
            }
            .help("新建任务 (⌘N)")
            .accessibilityLabel("新建任务")

            MacNetworkAlertToolbarButton()
            MacNativeBellToolbarButton()
        }
    }

    // MARK: - 左清单 + 右详情双栏（零 4 格彩块、零 5 层胶囊、零左滑手势）

    private var listSplitWorkspace: some View {
        HStack(spacing: 0) {
            leftTaskListColumn
                .frame(minWidth: 310, idealWidth: 340, maxWidth: 380)
                .background(MacNativeColors.windowBackground)

            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.6))
                .frame(width: 0.5)

            rightDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MacNativeColors.canvasBackground)
        }
    }

    private var leftTaskListColumn: some View {
        let inProgressCount = allItems.filter { $0.column == .inProgress || $0.isWorking }.count
        let attentionCount = allItems.filter { $0.needsAttention || $0.column == .inReview }.count

        return VStack(spacing: 0) {
            // 38pt 极简筛选条
            HStack(spacing: 6) {
                filterTabButton(.all, count: allItems.count)
                filterTabButton(.inProgress, count: inProgressCount)
                filterTabButton(.needsAttention, count: attentionCount)

                Spacer(minLength: 4)

                Menu {
                    Button {
                        selectedBotId = ""
                    } label: {
                        Label("全部助手", systemImage: selectedBotId.isEmpty ? "checkmark" : "person.2")
                    }
                    Divider()
                    ForEach(maus.subBots) { bot in
                        Button {
                            selectedBotId = bot.id
                        } label: {
                            Label(bot.name, systemImage: selectedBotId == bot.id ? "checkmark" : "person")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(selectedBotName ?? "助手")
                            .font(.system(size: 12))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .macNativeHover(cornerRadius: 6)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 38)

            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.55))
                .frame(height: 0.5)

            if let actionBanner {
                HStack(spacing: 6) {
                    Image(systemName: actionBanner.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(actionBanner.isError ? MacNativeColors.systemRed : MacNativeColors.systemGreen)
                    Text(actionBanner.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MacNativeColors.label)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(MacNativeColors.controlSurface)
                Rectangle().fill(MacNativeColors.separator.opacity(0.45)).frame(height: 0.5)
            }

            if entriesByColumn.isEmpty && queuedTasks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checklist")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                    Text("当前没有任务")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                    Button("新建任务") {
                        showCreateCard = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedEntryId) {
                    if !queuedTasks.isEmpty && selectedStatusFilter != .needsAttention {
                        Section {
                            ForEach(queuedTasks) { q in
                                queuedTaskRow(q)
                            }
                        } header: {
                            sectionHeader("排队中", count: queuedTasks.count)
                        }
                    }

                    ForEach(entriesByColumn, id: \.column) { bucket in
                        Section {
                            ForEach(bucket.entries) { entry in
                                switch entry {
                                case .singleItem(let item):
                                    taskRow(item)
                                        .tag(entry.id)
                                case .collabGroup(let group):
                                    collabGroupRow(group, tagId: entry.id)
                                }
                            }
                        } header: {
                            sectionHeader(bucket.column.label, count: bucket.entries.count)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func filterTabButton(_ filter: StatusFilter, count: Int) -> some View {
        let isSelected = selectedStatusFilter == filter
        return Button {
            selectedStatusFilter = filter
        } label: {
            HStack(spacing: 4) {
                Text(filter.rawValue)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.accentColor : MacNativeColors.tertiaryLabel)
                }
            }
            .foregroundStyle(isSelected ? Color.accentColor : MacNativeColors.secondaryLabel)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                isSelected ? Color.accentColor.opacity(0.11) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(MacTypography.sidebarSection)
                .foregroundStyle(MacNativeColors.secondaryLabel)
            Text("\(count)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(MacNativeColors.tertiaryLabel)
        }
    }

    private func taskRow(_ item: LunaMausUnifiedBoardItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                statusSymbol(for: item)
                    .frame(width: 14, height: 14)

                Text(item.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(relativeTimeString(ms: item.updatedAtMs))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
            }

            HStack(spacing: 5) {
                MacCleanBotAvatar(bot: item.bot, fallbackName: item.subtitle, size: 14)
                Text(item.bot?.name ?? item.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)
                if !item.subtitle.isEmpty && item.subtitle != item.bot?.name {
                    Text("· \(item.subtitle)")
                        .font(.system(size: 12))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 21)
        }
        .padding(.vertical, 4)
    }

    private func collabGroupRow(_ group: LunaBoardCollabGroup, tagId: String) -> some View {
        let isExpanded = Binding(
            get: { expandedGroupIds.contains(group.id) },
            set: { expanded in
                if expanded { expandedGroupIds.insert(group.id) }
                else { expandedGroupIds.remove(group.id) }
            }
        )
        return DisclosureGroup(isExpanded: isExpanded) {
            ForEach(group.items) { child in
                taskRow(child)
                    .tag("item:\(child.id)")
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)
                    Text(group.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(group.items.count) 人")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
                Text("\(group.resolvedColumn.label) · \(group.items.count) 项协作")
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)
                    .padding(.leading, 20)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onTapGesture {
                selectedEntryId = tagId
            }
        }
        .tag(tagId)
    }

    private func queuedTaskRow(_ item: LunaTaskQueueItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "clock")
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                    .frame(width: 14)
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("排队")
                    .font(.system(size: 11))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
            }
            HStack(spacing: 5) {
                let targetName = maus.bots.first(where: { $0.id == item.targetBotId })?.name ?? "等待空闲助手"
                Text(targetName)
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(1)
            }
            .padding(.leading, 21)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(role: .destructive) {
                Task {
                    let res = await maus.cancelQueueTask(id: item.id)
                    showBanner(res.message, isError: !res.ok)
                }
            } label: {
                Label("取消排队", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func statusSymbol(for item: LunaMausUnifiedBoardItem) -> some View {
        if item.isWorking {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.72)
        } else if item.needsAttention {
            Circle()
                .fill(MacNativeColors.systemOrange)
                .frame(width: 8, height: 8)
        } else if item.column == .done {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(MacNativeColors.systemGreen)
        } else {
            Circle()
                .strokeBorder(MacNativeColors.tertiaryLabel, lineWidth: 1.3)
                .frame(width: 10, height: 10)
        }
    }

    // MARK: - 右侧直出详情（零重复双导航栏）

    @ViewBuilder
    private var rightDetailPane: some View {
        if let group = resolvedSelectedGroup {
            LunaCollabGroupChatView(group: group)
                .id(group.id)
        } else if let item = resolvedSelectedItem {
            if let bot = item.bot {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        statusSymbol(for: item)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(MacNativeColors.label)
                                .lineLimit(1)
                            Text("\(bot.name) · \(item.column.label)")
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 48)

                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.55))
                        .frame(height: 0.5)

                    MacChatCanvasView(
                        bot: bot,
                        threadId: item.threadId,
                        showsToolbar: false,
                        onOpenBoardTask: { target in
                            selectedEntryId = "item:\(target.id)"
                        }
                    )
                    .id("\(bot.id)|\(item.threadId ?? "")")
                }
            } else {
                LunaMausBoardTaskDetailView(item: item)
                    .id(item.id)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "sidebar.squares.left")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                Text("在左侧选择一项任务查看进展")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var selectedBotName: String? {
        guard !selectedBotId.isEmpty else { return nil }
        return maus.bots.first(where: { $0.id == selectedBotId })?.name
    }

    private func relativeTimeString(ms: Double) -> String {
        guard ms > 0 else { return "" }
        let seconds = ms > 10_000_000_000 ? ms / 1000.0 : ms
        let diff = max(0, Int(Date().timeIntervalSince1970 - seconds))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60) 分钟前" }
        if diff < 86400 { return "\(diff / 3600) 小时前" }
        return "\(diff / 86400) 天前"
    }

    private func showBanner(_ text: String, isError: Bool) {
        actionBannerTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            actionBanner = (text, isError)
        }
        actionBannerTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2400))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                actionBanner = nil
            }
        }
    }
}
#endif
