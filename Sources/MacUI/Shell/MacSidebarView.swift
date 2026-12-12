#if os(macOS)
    import SwiftUI

    // MARK: - 单一焦点侧边栏路由（彻底消灭「智能助理」与「当前助手」双蓝条冲突）

    enum MacSidebarDestination: Hashable {
        case bot(String)
        case board
        case workbench
    }

    /// 侧边栏三态状态灯（参考 Codex：等你拍板橙点 > 干活中转圈 > 刚干完未读蓝点 > 空闲）
    enum MacSidebarStatusLight: Equatable {
        case awaitingApproval
        case working
        case unread
        case idle

        static func resolve(
            isAwaitingApproval: Bool,
            isWorking: Bool,
            hasUnread: Bool
        ) -> MacSidebarStatusLight {
            if isAwaitingApproval { return .awaitingApproval }
            if isWorking { return .working }
            if hasUnread { return .unread }
            return .idle
        }
    }

    /// 侧边栏多话题排序（置顶优先，其余按最近活跃时间倒序）
    enum MacSidebarThreadOrder {
        static let pinnedStorageKey = "luna.mac.pinnedThreadIds"

        static func sortActiveTasks(_ tasks: [LunaMausTask], pinnedIds: Set<String>) -> [LunaMausTask] {
            tasks
                .filter { !$0.isArchivedOrClosed }
                .sorted { lhs, rhs in
                    let lp = pinnedIds.contains(lhs.threadId)
                    let rp = pinnedIds.contains(rhs.threadId)
                    if lp != rp { return lp }
                    let lt = lhs.updatedAt ?? lhs.createdAt ?? 0
                    let rt = rhs.updatedAt ?? rhs.createdAt ?? 0
                    if lt != rt { return lt > rt }
                    return lhs.threadId < rhs.threadId
                }
        }
    }

    // MARK: - 纯原生通透侧边栏（List(selection:) + .listStyle(.sidebar)，零手绘选中条，零发光绿点）

    struct MacSidebarView: View {
        @Binding var selection: MacSidebarDestination?
        let onCreateBot: () -> Void
        let onQuickSwitchModel: (LunaMausBot) -> Void
        let onEditBot: (LunaMausBot) -> Void
        let onCreateNewThread: (LunaMausBot) -> Void
        var onSelectBotThread: ((LunaMausBot, String) -> Void)?
        var onSelectRemoteBot: ((String, LunaMausBot) -> Void)?

        @Environment(\.openSettings) private var openSettings
        @Environment(LunaStore.self) private var store
        private var maus = LunaMausBotStore.shared
        private var mesh = LunaICloudMeshCoordinator.shared
        private var meshStore = LunaMeshStore.shared
        private var router = AppRouter.shared

        @State private var showAllBots = false
        @State private var showConnectionPopover = false
        @State private var expandedBotIds: Set<String> = []
        @State private var pinnedThreadIds: Set<String> = Set(
            UserDefaults.standard.stringArray(forKey: MacSidebarThreadOrder.pinnedStorageKey) ?? []
        )

        private var primaryBotId: String? { maus.primaryBot?.id }

        private var boardBadgeCount: Int {
            let items = maus.boardItems(includePrimaryBot: false)
            return items
                .filter { $0.isWorking || $0.needsAttention || $0.column == .inProgress || $0.column == .inReview }
                .count
        }

        private var sortedBots: [LunaMausBot] {
            let primaryId = primaryBotId
            return maus.visibleBots.sorted { lhs, rhs in
                let lPrimary = lhs.id == primaryId
                let rPrimary = rhs.id == primaryId
                if lPrimary != rPrimary { return lPrimary }
                let lNeeds = botAwaitingApproval(lhs)
                let rNeeds = botAwaitingApproval(rhs)
                if lNeeds != rNeeds { return lNeeds }
                if lhs.isWorking != rhs.isWorking { return lhs.isWorking }
                return false
            }
        }

        private func hasActivePendingWidget(threadId: String) -> Bool {
            let raw = maus.pendingWidgets(for: threadId)
            guard !raw.isEmpty else { return false }
            return !LunaLatestRoundInteractionResolver.activePendingWidgets(
                in: raw,
                receiptStore: LunaWidgetLocalReceiptStore.shared
            ).isEmpty
        }

        private func taskAwaitingApproval(_ task: LunaMausTask) -> Bool {
            if task.isArchivedOrClosed { return false }
            return task.isAwaitingUserConfirmation || hasActivePendingWidget(threadId: task.threadId)
        }

        private func botAwaitingApproval(_ bot: LunaMausBot) -> Bool {
            let act = (bot.activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if LunaMausTask.awaitingUserStates.contains(act) { return true }
            let activeTasks = (bot.tasks ?? []).filter { !$0.isArchivedOrClosed }
            if activeTasks.contains(where: { taskAwaitingApproval($0) }) { return true }
            return hasActivePendingWidget(threadId: bot.activeThreadId)
        }

        private func activeTasks(for bot: LunaMausBot) -> [LunaMausTask] {
            MacSidebarThreadOrder.sortActiveTasks(bot.tasks ?? [], pinnedIds: pinnedThreadIds)
        }

        private func togglePinnedThread(_ threadId: String) {
            if pinnedThreadIds.contains(threadId) {
                pinnedThreadIds.remove(threadId)
            } else {
                pinnedThreadIds.insert(threadId)
            }
            UserDefaults.standard.set(Array(pinnedThreadIds), forKey: MacSidebarThreadOrder.pinnedStorageKey)
        }

        private var trafficLightState: LunaNetworkTrafficLightPresentation {
            LunaNetworkTrafficLightEvaluator.currentPresentation(maus: maus)
        }

        private var statusText: String {
            if !maus.isConfigured { return "未连接电脑" }
            let state = trafficLightState
            if state.tone == .red { return "已断开连接" }
            if state.tone == .yellow {
                if maus.isServerBusy { return "电脑忙" }
                if maus.isReconnecting { return "正在重连…" }
                return state.routeTitle
            }
            let relation = LunaMacConnectionModeResolver.resolveHostRelation(
                baseURL: maus.baseURL,
                isConfigured: maus.isConfigured,
                serverEnvironmentId: AppConfigStore.shared.config.api.serverEnvironmentId,
                localServerEnvId: nil
            )
            return relation == .remoteClient ? "远端在线" : "已连本机"
        }

        var body: some View {
            let allBots = sortedBots
            let visibleBots = (showAllBots || allBots.count <= 8) ? allBots : Array(allBots.prefix(8))
            let teamSnapshot = meshStore.botTeamSnapshot()
            let activeDeviceName = teamSnapshot.allGroups.first(where: \.isCurrentActive)?.displayName
            let remoteGroups = teamSnapshot.allGroups.filter { !$0.isCurrentActive }

            List(selection: $selection) {
                if mesh.syncedNodes.count > 1 {
                    Section("当前主机") {
                        Menu {
                            ForEach(mesh.syncedNodes) { node in
                                Button {
                                    Task { _ = await mesh.switchToNode(node, store: store) }
                                } label: {
                                    HStack {
                                        Text(node.displayName)
                                        if node.nodeId == mesh.activeNodeId {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("管理全部主机节点…") {
                                AppRouter.shared.pendingMacSettingsSection = "mesh"
                                openSettings()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "desktopcomputer.and.macbook")
                                    .font(.system(size: MacIconSize.control, weight: .medium))
                                    .foregroundStyle(Color.accentColor)
                                Text(
                                    mesh.syncedNodes.first(where: { $0.nodeId == mesh.activeNodeId })?
                                        .displayName ?? "切换主机"
                                )
                                .font(MacTypography.sidebarRowSelected)
                                .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .padding(.vertical, 3)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                    }
                }

                Section("全局") {
                    Label("工坊与任务", systemImage: "rectangle.3.group.fill")
                        .font(MacTypography.sidebarRow)
                        .padding(.vertical, 2)
                        .badge(boardBadgeCount)
                        .tag(MacSidebarDestination.board)

                    Label("工作台", systemImage: "square.grid.2x2")
                        .font(MacTypography.sidebarRow)
                        .padding(.vertical, 2)
                        .tag(MacSidebarDestination.workbench)
                }

                if !allBots.isEmpty {
                    Section {
                        ForEach(visibleBots) { bot in
                            let tasks = activeTasks(for: bot)
                            let hasMultipleTopics = tasks.count >= 2
                            let isExpanded = hasMultipleTopics && expandedBotIds.contains(bot.id)

                            botRow(bot, topicCount: tasks.count, isExpanded: isExpanded)
                                .tag(MacSidebarDestination.bot(bot.id))

                            if isExpanded {
                                ForEach(tasks) { task in
                                    subThreadRow(task, bot: bot)
                                }
                            }
                        }

                        if allBots.count > 8 {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    showAllBots.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(showAllBots ? "收起部分助手" : "展开其余 \(allBots.count - 8) 位")
                                        .font(MacTypography.metadata)
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                    Spacer()
                                    Image(systemName: showAllBots ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack(spacing: 4) {
                            Text(
                                teamSnapshot
                                    .isMultiNode && activeDeviceName != nil ? "助手 · \(activeDeviceName!)" : "助手"
                            )
                            .font(MacTypography.sidebarSection)
                            .lineLimit(1)
                            Spacer()
                            Button(action: onCreateBot) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                                    .macNativeHover(cornerRadius: 6)
                            }
                            .buttonStyle(.plain)
                            .help("新建助手 (⇧⌘N)")
                            .accessibilityLabel("新建助手")
                        }
                    }
                } else {
                    Section("助手") {
                        Label("Luna 助理", systemImage: "bubble.left.and.bubble.right")
                            .font(MacTypography.sidebarRow)
                            .padding(.vertical, 2)
                            .tag(MacSidebarDestination.bot(""))
                    }
                }

                if !remoteGroups.isEmpty {
                    MacSidebarRemoteDeviceSections(
                        groups: remoteGroups,
                        onSelectRemoteBot: onSelectRemoteBot
                    )
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomStatusBar
            }
        }

        @ViewBuilder
        private func botRow(_ bot: LunaMausBot, topicCount: Int, isExpanded: Bool) -> some View {
            let isPrimary = (bot.id == primaryBotId)
            let hasUnread = (bot.tasks ?? []).contains { $0.unread == true && !$0.isArchivedOrClosed }
            let light = MacSidebarStatusLight.resolve(
                isAwaitingApproval: botAwaitingApproval(bot),
                isWorking: bot.isWorking,
                hasUnread: hasUnread
            )

            HStack(spacing: 8) {
                MacCleanBotAvatar(bot: bot, size: 24)

                Text(bot.name)
                    .font(MacTypography.sidebarRow)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if topicCount >= 2 {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            if expandedBotIds.contains(bot.id) {
                                expandedBotIds.remove(bot.id)
                            } else {
                                expandedBotIds.insert(bot.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text("\(topicCount)")
                                .font(MacTypography.badge)
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                        .macNativeHover(cornerRadius: 5)
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "收起子话题" : "展开 \(topicCount) 个活跃话题")
                }

                statusLightView(light, isPrimary: isPrimary)
            }
            .padding(.vertical, 3)
            .help(bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)")
            .contextMenu { botRowContextMenu(bot, topicCount: topicCount, isExpanded: isExpanded) }
        }

        @ViewBuilder
        private func botRowContextMenu(_ bot: LunaMausBot, topicCount: Int, isExpanded: Bool) -> some View {
            Button { onQuickSwitchModel(bot) } label: { Label("快速切换模型", systemImage: "cpu") }
            Button { onEditBot(bot) } label: { Label("编辑助手", systemImage: "pencil") }
            Button { onCreateNewThread(bot) } label: { Label("新建独立话题", systemImage: "square.and.pencil") }
            if topicCount >= 2 {
                Divider()
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if expandedBotIds.contains(bot.id) { expandedBotIds.remove(bot.id) }
                        else { expandedBotIds.insert(bot.id) }
                    }
                } label: {
                    Label(
                        isExpanded ? "收起活跃话题" : "展开活跃话题（\(topicCount)）",
                        systemImage: isExpanded ? "chevron.up" : "chevron.down"
                    )
                }
            }
        }

        @ViewBuilder
        private func subThreadRow(_ task: LunaMausTask, bot: LunaMausBot) -> some View {
            let isPinned = pinnedThreadIds.contains(task.threadId)
            let isCurrentThread = (selection == .bot(bot.id))
                && (router.lastRememberedMacThread(for: bot.id) == task.threadId)
            let light = MacSidebarStatusLight.resolve(
                isAwaitingApproval: taskAwaitingApproval(task),
                isWorking: task.isTaskWorking,
                hasUnread: task.unread == true
            )

            Button {
                onSelectBotThread?(bot, task.threadId)
            } label: {
                HStack(spacing: 6) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }

                    Text(task.displayTitle)
                        .font(MacTypography.metadata)
                        .foregroundStyle(isCurrentThread ? MacNativeColors.label : MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    statusLightView(light, isPrimary: false)
                }
                .padding(.leading, 26)
                .padding(.trailing, 4)
                .padding(.vertical, 3)
                .background(
                    isCurrentThread ? Color.primary.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
                .macNativeHover(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .help(task.displayTitle)
            .contextMenu { subThreadContextMenu(task, bot: bot, isPinned: isPinned) }
        }

        @ViewBuilder
        private func subThreadContextMenu(_ task: LunaMausTask, bot: LunaMausBot, isPinned: Bool) -> some View {
            Button { togglePinnedThread(task.threadId) } label: {
                Label(isPinned ? "取消置顶" : "置顶话题", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Divider()
            Button(role: .destructive) {
                Task {
                    let res = await maus.closeThread(botId: bot.id, threadId: task.threadId)
                    if res.ok {
                        pinnedThreadIds.remove(task.threadId)
                        UserDefaults.standard.set(
                            Array(pinnedThreadIds),
                            forKey: MacSidebarThreadOrder.pinnedStorageKey
                        )
                    }
                    store.actionNotice = res.message
                }
            } label: {
                Label("归档此话题", systemImage: "archivebox")
            }
        }

        @ViewBuilder
        private func statusLightView(_ light: MacSidebarStatusLight, isPrimary: Bool) -> some View {
            switch light {
            case .awaitingApproval:
                Circle()
                    .fill(MacNativeColors.systemOrange)
                    .frame(width: 7, height: 7)
                    .help("有事项等你拍板")
                    .accessibilityLabel("等你拍板")
            case .working:
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .help("正在处理中")
                    .accessibilityLabel("正在处理中")
            case .unread:
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .help("有新回复未读")
                    .accessibilityLabel("有新回复未读")
            case .idle:
                if isPrimary {
                    Image(systemName: "star.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
            }
        }

        private var bottomStatusBar: some View {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.45))
                    .frame(height: 0.5)
                    .padding(.horizontal, 12)

                HStack(spacing: 6) {
                    Button {
                        showConnectionPopover.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            LunaTrafficLightOrb(
                                tone: trafficLightState.tone,
                                shouldPulse: trafficLightState.shouldPulse,
                                size: .mini
                            )
                            Text(statusText)
                                .font(MacTypography.metadataMedium)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                        .macNativeHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("查看当前连接线路")
                    .popover(isPresented: $showConnectionPopover, arrowEdge: .top) {
                        MacConnectionStatusPopover(isPresented: $showConnectionPopover)
                    }

                    Spacer(minLength: 4)

                    Button(action: onCreateBot) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: MacIconSize.sidebar, weight: .regular))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                            .macNativeHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("新建助手 (⇧⌘N)")
                    .accessibilityLabel("新建助手")

                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: MacIconSize.sidebar, weight: .regular))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                            .macNativeHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("打开设置 (⌘,)")
                    .accessibilityLabel("打开设置")
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
            }
        }
    }
#endif
