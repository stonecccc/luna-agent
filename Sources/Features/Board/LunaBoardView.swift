import SwiftUI

struct LunaBoardView: View {
    @Environment(\.lunaLayoutClass) private var layoutClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LunaStore.self) private var appStore
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    private var maus = LunaMausBotStore.shared
    @State private var router = AppRouter.shared

    @State private var displayMode: LunaBoardDisplayMode = .list
    @State private var lastAutoRefreshAt: Date = .distantPast
    @State private var whiteboardDetailItem: LunaMausUnifiedBoardItem? = nil
    @State private var whiteboardCollabGroup: LunaBoardCollabGroup? = nil
    @State private var selectedBotId = ""; @State private var selectedColumnFilter: LunaMausBoardColumn? = nil
    @State private var includePrimaryBot = false; @State private var showCreateCard = false
    @State private var createDefaultColumn: LunaMausBoardColumn = .todo; @State private var showSettings = false
    @State private var createInitialTitle: String = ""
    @State private var createInitialDescription: String = ""
    @State private var createDefaultDispatchNow: Bool = true
    @State private var activeTaskDetail: LunaMausUnifiedBoardItem?
    @State private var activeCollabGroup: LunaBoardCollabGroup?
    @State private var expandedCollabGroupIds: Set<String> = []
    @State private var dismissedInterruptedSignature: String? = nil
    @State private var resumeFeedbackBanner: (text: String, isError: Bool)? = nil
    @State private var resumeFeedbackTask: Task<Void, Never>? = nil
    @State private var pendingCancelQueueTask: LunaTaskQueueItem? = nil
    @State private var queueFeedbackBanner: QueueFeedbackBanner? = nil
    @State private var queueFeedbackTask: Task<Void, Never>? = nil
    @State private var revealedSwipeQueueId: String? = nil

    private struct QueueFeedbackBanner {
        let text: String
        let isError: Bool
        let retryAction: (() -> Void)?
    }

    private var baseItems: [LunaMausUnifiedBoardItem] { maus.boardItems(includePrimaryBot: includePrimaryBot) }
    private var filterableBots: [LunaMausBot] { includePrimaryBot ? maus.bots : maus.subBots }

    private enum BoardColumnEntry: Identifiable {
        case collabGroup(LunaBoardCollabGroup)
        case singleItem(LunaMausUnifiedBoardItem)

        var id: String {
            switch self {
            case .collabGroup(let group): return "group:\(group.id)"
            case .singleItem(let item): return "item:\(item.id)"
            }
        }

        var updatedAtMs: Double {
            switch self {
            case .collabGroup(let group): return group.updatedAtMs
            case .singleItem(let item): return item.updatedAtMs
            }
        }
    }

    private struct BoardSnapshotResult {
        let allCollabGroups: [LunaBoardCollabGroup]
        let entriesByColumn: [LunaMausBoardColumn: [BoardColumnEntry]]
    }

    private final class BoardSnapshotCache {
        var lastKey: Int = 0
        var lastResult = BoardSnapshotResult(allCollabGroups: [], entriesByColumn: [:])
        var hasValue = false
    }

    @State private var boardSnapshotCache = BoardSnapshotCache()

    private func buildColumnBuckets(
        from split: (groups: [LunaBoardCollabGroup], standaloneItems: [LunaMausUnifiedBoardItem])
    ) -> [LunaMausBoardColumn: [BoardColumnEntry]] {
        var buckets: [LunaMausBoardColumn: [BoardColumnEntry]] = [:]
        for group in split.groups {
            buckets[group.resolvedColumn, default: []].append(.collabGroup(group))
        }
        for item in split.standaloneItems {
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

    private func resolveBoardSnapshot(
        allItems: [LunaMausUnifiedBoardItem],
        selectedBotId: String,
        now: Date = Date()
    ) -> BoardSnapshotResult {
        let minuteBucket = Int(now.timeIntervalSince1970 / 60)
        var hasher = Hasher()
        hasher.combine(minuteBucket)
        hasher.combine(selectedBotId)
        hasher.combine(allItems.count)
        for item in allItems {
            hasher.combine(item.id)
            hasher.combine(item.column.rawValue)
            hasher.combine(item.updatedAtMs)
            hasher.combine(item.title)
            hasher.combine(item.subtitle)
            hasher.combine(item.isWorking)
            hasher.combine(item.needsAttention)
            hasher.combine(item.priority)
            hasher.combine(item.bot?.id)
            let tid = item.threadId ?? ""
            hasher.combine(tid)
            if let bid = item.bot?.id, let liveBot = maus.bots.first(where: { $0.id == bid }) {
                hasher.combine(liveBot.name)
                hasher.combine(liveBot.isWorking)
                hasher.combine(liveBot.activeThreadId)
                if !tid.isEmpty, let task = liveBot.tasks?.first(where: { $0.threadId == tid }) {
                    hasher.combine(task)
                    hasher.combine(task.isTaskWorking)
                }
            }
            if !tid.isEmpty, let job = maus.jobByThread[tid] {
                hasher.combine(job)
            }
            hasher.combine(maus.boardItemInterruptionReason(item, now: now))
        }
        let key = hasher.finalize()
        if boardSnapshotCache.hasValue && boardSnapshotCache.lastKey == key {
            return boardSnapshotCache.lastResult
        }

        let allSplit = maus.buildCollabGroups(from: allItems, now: now)
        let entriesByColumn: [LunaMausBoardColumn: [BoardColumnEntry]]
        if selectedBotId.isEmpty {
            entriesByColumn = buildColumnBuckets(from: allSplit)
        } else {
            let scopedItems = allItems.filter { $0.bot?.id == selectedBotId }
            let scopedSplit = maus.buildCollabGroups(from: scopedItems, now: now)
            entriesByColumn = buildColumnBuckets(from: scopedSplit)
        }
        let result = BoardSnapshotResult(
            allCollabGroups: allSplit.groups,
            entriesByColumn: entriesByColumn
        )
        boardSnapshotCache.lastKey = key
        boardSnapshotCache.lastResult = result
        boardSnapshotCache.hasValue = true
        return result
    }

    var body: some View {
        let allItems = baseItems
        let botScopedItems = selectedBotId.isEmpty ? allItems : allItems.filter { $0.bot?.id == selectedBotId }
        let snapshot = resolveBoardSnapshot(allItems: allItems, selectedBotId: selectedBotId)
        let allCollabGroups = snapshot.allCollabGroups
        let entriesByColumn = snapshot.entriesByColumn

        Group {
            if displayMode == .videoStudio {
                NavigationStack {
                    LunaBoardVideoStudioHostView(displayMode: $displayMode)
                        .lunaHideNavigationBar()
                }
            } else if displayMode == .webStudio {
                NavigationStack {
                    LunaWebStudioView(displayMode: $displayMode)
                        .lunaHideNavigationBar()
                }
            } else if displayMode == .appleAppStudio {
                NavigationStack {
                    LunaAppleAppStudioView(displayMode: $displayMode)
                        .lunaHideNavigationBar()
                }
            } else if displayMode == .whiteboard {
                NavigationStack {
                    LunaWhiteboardView(
                        displayMode: $displayMode,
                        includePrimaryBot: includePrimaryBot,
                        boardItems: allItems,
                        collabGroups: allCollabGroups,
                        onOpenTaskDetail: { item in
                            if layoutClass.isRegular {
                                whiteboardDetailItem = item
                            } else {
                                activeCollabGroup = nil
                                activeTaskDetail = item
                            }
                        },
                        onOpenCollabGroup: { group in
                            guard group.isMultiBotCollab else {
                                if let first = group.items.first {
                                    if layoutClass.isRegular {
                                        whiteboardDetailItem = first
                                    } else {
                                        activeCollabGroup = nil
                                        activeTaskDetail = first
                                    }
                                }
                                return
                            }
                            if layoutClass.isRegular {
                                whiteboardCollabGroup = group
                            } else {
                                activeTaskDetail = nil
                                activeCollabGroup = group
                            }
                        },
                        onResumeGroup: { group in
                            triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
                        },
                        onRefresh: {
                            await refreshAll(includeWhiteboard: true, force: true)
                        }
                    )
                    .lunaHideNavigationBar()
                    .navigationDestination(item: $activeTaskDetail) { LunaMausBoardTaskDetailView(item: $0) }
                    .navigationDestination(item: $activeCollabGroup) { LunaCollabGroupChatView(group: $0) }
                }
            } else if layoutClass.isRegular && maus.isConfigured {
                #if os(macOS)
                HSplitView {
                    NavigationStack {
                        boardListScroll(botScopedItems: botScopedItems, entriesByColumn: entriesByColumn, isSplitMaster: true)
                    }
                    .frame(minWidth: 340, idealWidth: 400, maxWidth: 520)

                    NavigationStack {
                        if let group = activeCollabGroup {
                            LunaCollabGroupChatView(group: group).id(group.id)
                        } else if let detail = activeTaskDetail ?? botScopedItems.first {
                            LunaMausBoardTaskDetailView(item: detail).id(detail.id)
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "rectangle.3.group").font(.largeTitle.weight(.light)).foregroundStyle(LunaColors.tertiaryText)
                                Text("从左侧选择任务查看详情").font(LunaTypography.cardBody).foregroundStyle(LunaColors.secondaryText)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(LunaColors.background)
                        }
                    }
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
                #else
                HStack(spacing: 0) {
                    NavigationStack { boardListScroll(botScopedItems: botScopedItems, entriesByColumn: entriesByColumn, isSplitMaster: true).lunaHideNavigationBar() }
                        .frame(minWidth: 340, idealWidth: 400, maxWidth: 460)
                    Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                    NavigationStack {
                        if let group = activeCollabGroup {
                            LunaCollabGroupChatView(group: group).id(group.id)
                        } else if let detail = activeTaskDetail ?? botScopedItems.first {
                            LunaMausBoardTaskDetailView(item: detail).id(detail.id)
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "rectangle.3.group").font(.largeTitle.weight(.light)).foregroundStyle(LunaColors.tertiaryText)
                                Text("从左侧选择任务查看详情").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(LunaColors.background)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                #endif
            } else {
                NavigationStack {
                    boardListScroll(botScopedItems: botScopedItems, entriesByColumn: entriesByColumn, isSplitMaster: false)
                        .lunaHideNavigationBar()
                        .navigationDestination(item: $activeTaskDetail) { LunaMausBoardTaskDetailView(item: $0) }
                        .navigationDestination(item: $activeCollabGroup) { LunaCollabGroupChatView(group: $0) }
                }
            }
        }
        .onChange(of: router.boardNavigationNonce) { _, _ in consumePendingRoute() }
        .onAppear(perform: consumePendingRoute)
        .sheet(item: $whiteboardDetailItem) { item in
            NavigationStack {
                LunaMausBoardTaskDetailView(item: item)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { whiteboardDetailItem = nil }
                        }
                    }
            }
            .frame(minWidth: 520, minHeight: 540)
        }
        .sheet(item: $whiteboardCollabGroup) { group in
            NavigationStack {
                LunaCollabGroupChatView(group: group)
            }
            .frame(minWidth: 540, minHeight: 580)
        }
        .sheet(isPresented: $showCreateCard, onDismiss: {
            createInitialTitle = ""
            createInitialDescription = ""
            createDefaultDispatchNow = true
        }) {
            LunaMausCreateBoardCardSheet(
                defaultColumn: createDefaultColumn,
                defaultBotId: LunaStudioBotMatcher.defaultBoardTaskBotId(
                    selectedBotId: selectedBotId,
                    primaryBot: maus.primaryBot,
                    bots: maus.bots
                ),
                initialTitle: createInitialTitle,
                initialDescription: createInitialDescription,
                defaultDispatchNow: createDefaultDispatchNow
            )
        }
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Text("任务看板")
                        .font(LunaTypography.pageTitle)
                        .foregroundStyle(LunaColors.primaryText)
                    LunaBoardModeSegmentedSwitch(mode: $displayMode)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    createDefaultColumn = selectedColumnFilter ?? .todo
                    showCreateCard = true
                } label: {
                    Label("新建任务", systemImage: "plus")
                }
                .help("新建看板任务 (⌘N)")
                LunaNotificationBellButton(bindGlobalPopover: AppRouter.shared.selectedTab == .board)
            }
        }
        #else
        .sheet(isPresented: $showSettings) { LunaSettingsView() }
        #endif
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
        .task { maus.reloadConfigFromPersistence(); if maus.isConfigured { await refreshAll(includeWhiteboard: displayMode == .whiteboard, force: true) } }
        .onChange(of: appStore.selectedTab) { _, next in
            guard next == .board, maus.isConfigured else { return }
            Task { await refreshAll(includeWhiteboard: displayMode == .whiteboard, force: false) }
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
    }

    private func consumePendingRoute() {
        if let pending = router.pendingBoardItem { activeTaskDetail = pending; router.pendingBoardItem = nil }
        if router.pendingBoardFilterNeedsAttention {
            router.pendingBoardFilterNeedsAttention = false
            selectedColumnFilter = .inReview
        }
        if router.pendingOpenBoardCreateSheet {
            router.pendingOpenBoardCreateSheet = false
            createDefaultColumn = router.pendingBoardCreateDefaultColumn
            createInitialTitle = router.pendingBoardCreateTitle
            createInitialDescription = router.pendingBoardCreateDescription
            createDefaultDispatchNow = false
            router.pendingBoardCreateTitle = ""
            router.pendingBoardCreateDescription = ""
            showCreateCard = true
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

    private func boardListScroll(botScopedItems: [LunaMausUnifiedBoardItem], entriesByColumn: [LunaMausBoardColumn: [BoardColumnEntry]], isSplitMaster: Bool) -> some View {
        let totalVisibleCount = LunaMausBoardColumn.allCases.reduce(0) { $0 + (entriesByColumn[$1]?.count ?? 0) }
        let visibleQueued = maus.visibleQueuedTasks(selectedBotId: selectedBotId)
        let interruptedItems = botScopedItems.filter { maus.boardItemInterruptionReason($0) != nil }
        let interruptedSignature = interruptedItems.map(\.id).sorted().joined(separator: "|")

        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                headerBar(totalCount: totalVisibleCount, queuedCount: visibleQueued.count)
                if !maus.isConfigured {
                    unconfiguredBanner.lunaReadableWidth(560)
                } else {
                    if let feedback = resumeFeedbackBanner {
                        LunaNoticeBanner(title: feedback.isError ? "续跑提示" : "已开始续跑", message: feedback.text, tone: feedback.isError ? .warning : .success)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let qFeedback = queueFeedbackBanner {
                        queueFeedbackBannerView(qFeedback)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if !interruptedItems.isEmpty, dismissedInterruptedSignature != interruptedSignature {
                        interruptedRecoveryBanner(items: interruptedItems, signature: interruptedSignature)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    columnSummaryStrip(entriesByColumn: entriesByColumn, isSplitMaster: isSplitMaster)
                    botFilterStrip
                    if !visibleQueued.isEmpty {
                        queuedTasksSection(items: visibleQueued)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    ForEach(selectedColumnFilter.map { [$0] } ?? LunaMausBoardColumn.allCases) { col in
                        let entries = entriesByColumn[col] ?? []
                        columnSection(
                            col,
                            entries: entries,
                            isSplitMaster: isSplitMaster
                        )
                    }
                }
            }.padding(16)
        }
        .background(LunaColors.background).refreshable { await refreshAll(includeWhiteboard: false, force: true) }
    }

    private func showQueueFeedback(text: String, isError: Bool, retryAction: (() -> Void)? = nil) {
        queueFeedbackTask?.cancel()
        withAnimation(LunaMotion.snappy) {
            queueFeedbackBanner = QueueFeedbackBanner(text: text, isError: isError, retryAction: retryAction)
        }
        queueFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(isError ? 7.0 : 4.0))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) {
                    queueFeedbackBanner = nil
                }
            }
        }
    }

    private func performUpdateQueuePriority(_ task: LunaTaskQueueItem, to priority: LunaMausBoardPriority) {
        LunaHaptics.selection()
        revealedSwipeQueueId = nil
        Task {
            let res = await maus.performUpdateQueuePriorityAction(task, to: priority)
            showQueueFeedback(
                text: res.message,
                isError: !res.ok,
                retryAction: (!res.ok && res.retryable) ? { performUpdateQueuePriority(task, to: priority) } : nil
            )
        }
    }

    private func performCancelQueueTask(_ task: LunaTaskQueueItem) {
        LunaHaptics.selection()
        revealedSwipeQueueId = nil
        Task {
            let res = await maus.performCancelQueueTaskAction(task)
            showQueueFeedback(
                text: res.message,
                isError: !res.ok,
                retryAction: (!res.ok && res.retryable) ? { performCancelQueueTask(task) } : nil
            )
        }
    }

    private func queueFeedbackBannerView(_ feedback: QueueFeedbackBanner) -> some View {
        let tint = feedback.isError ? LunaColors.warning : LunaColors.success
        return HStack(spacing: 10) {
            Image(systemName: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            Text(feedback.text)
                .font(.caption.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if feedback.isError, let retry = feedback.retryAction {
                Button("重试") {
                    queueFeedbackBanner = nil
                    retry()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(tint, in: Capsule())
                .buttonStyle(.plain)
            }
            Button {
                withAnimation(.easeOut(duration: 0.2)) { queueFeedbackBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.30), lineWidth: 0.8))
    }

    private func queuedTasksSection(items: [LunaTaskQueueItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                    .foregroundStyle(LunaColors.warning)
                Text("排队中")
                    .font(.headline)
                    .foregroundStyle(LunaColors.primaryText)
                Text("\(items.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(LunaColors.warning)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(LunaColors.warning.opacity(0.14), in: Capsule())
                Spacer()
                Text("按优先级自动接力")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
            }

            LazyVStack(spacing: 8) {
                ForEach(items) { task in
                    let bot = maus.bots.first(where: { $0.id == task.targetBotId })
                    let isMutating = maus.mutatingQueueTaskIds.contains(task.id)
                    let reason = task.waitingReasonText(botIsWorking: bot?.isWorking == true, locks: maus.taskQueueLocks)
                    LunaQueueSwipeToCancelCard(
                        isRevealed: Binding(
                            get: { revealedSwipeQueueId == task.id },
                            set: { next in revealedSwipeQueueId = next ? task.id : (revealedSwipeQueueId == task.id ? nil : revealedSwipeQueueId) }
                        ),
                        isDisabled: isMutating,
                        onRequestCancel: {
                            revealedSwipeQueueId = nil
                            pendingCancelQueueTask = task
                        }
                    ) {
                        LunaBoardQueuedTaskCard(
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
            }
        }
    }

    private func triggerResume(items: [LunaMausUnifiedBoardItem], groupId: String? = nil, groupTitle: String? = nil) {
        LunaHaptics.selection()
        Task {
            let res = await maus.performResumeInterruptedAction(items: items, groupId: groupId, groupTitle: groupTitle)
            resumeFeedbackTask?.cancel()
            withAnimation(LunaMotion.snappy) {
                resumeFeedbackBanner = (text: res.message, isError: !res.ok)
            }
            resumeFeedbackTask = Task {
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.25)) {
                        resumeFeedbackBanner = nil
                    }
                }
            }
        }
    }

    private func interruptedRecoveryBanner(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
        let isBusy = maus.isResumingInterruptedTasks
        let distinctBots = Set(items.compactMap { $0.bot?.name }).count
        let subtitle = distinctBots > 1
            ? "刚才服务重启导致 \(distinctBots) 位专员停在中途，点一下即可全组从断点继续。"
            : "刚才服务重启导致任务停在中途，点一下即可从断点继续推进。"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(LunaColors.warning)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("检测到 \(items.count) 项任务意外中断")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(LunaMotion.snappy) {
                        dismissedInterruptedSignature = signature
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(6)
                        .background(LunaColors.tertiaryBackground.opacity(0.85), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("暂时收起中断提醒")
            }

            HStack(spacing: 10) {
                Button {
                    triggerResume(items: items)
                } label: {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "play.fill").font(.caption.weight(.bold))
                        }
                        Text(isBusy ? "正在全组续跑…" : "一键全组续跑（\(items.count) 项）")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(LunaColors.warning, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                .disabled(isBusy)
            }
        }
        .padding(13)
        .background(LunaColors.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(LunaColors.warning.opacity(0.35), lineWidth: 0.9))
    }

    private func refreshActiveBoardJobs() async {
        var seen = Set<String>()
        let uniqueIds = baseItems.filter { $0.isWorking || $0.column == .inProgress || $0.column == .inReview }.compactMap(\.threadId).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(16)
        guard !uniqueIds.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in for tid in uniqueIds { group.addTask { await maus.loadJob(threadId: tid) } } }
    }

    private func headerBar(totalCount: Int, queuedCount: Int = 0) -> some View {
        let queueSuffix = queuedCount > 0 ? " · \(queuedCount) 项排队中" : ""
        return VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            HStack(spacing: 8) {
                Text("\(maus.primaryBot?.name ?? "主助手") 的团队工作进度 · 共 \(totalCount) 项\(queueSuffix)")
                    .font(LunaTypography.meta)
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
            }
            #else
            HStack(spacing: 10) {
                LunaBrandMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("任务看板").font(.title2.bold()).foregroundStyle(LunaColors.primaryText)
                    Text("\(maus.primaryBot?.name ?? "主助手") 的团队工作进度 · 共 \(totalCount) 项\(queueSuffix)").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                }
                Spacer()
                Button { createDefaultColumn = selectedColumnFilter ?? .todo; showCreateCard = true } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(LunaGradients.accent, in: Circle()).overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)).shadow(color: LunaColors.accent.opacity(0.32), radius: 6, y: 2)
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.93)).accessibilityLabel("新建看板任务")
                Button { showSettings = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.body.weight(.medium)).foregroundStyle(LunaColors.primaryText).frame(width: 34, height: 34)
                        .background(LunaColors.tertiaryBackground, in: Circle()).overlay(Circle().strokeBorder(LunaColors.separator.opacity(0.55), lineWidth: 0.5))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.93)).accessibilityLabel("设置")
            }

            HStack {
                LunaBoardModeSegmentedSwitch(mode: $displayMode)
                Spacer()
            }
            #endif
        }
    }

    private func columnSummaryStrip(entriesByColumn: [LunaMausBoardColumn: [BoardColumnEntry]], isSplitMaster: Bool) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: (!isSplitMaster && layoutClass.isRegular) ? 4 : 2)
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(LunaMausBoardColumn.allCases) { col in
                let sel = selectedColumnFilter == col
                Button { selectedColumnFilter = sel ? nil : col } label: {
                    HStack {
                        Image(systemName: col.systemImage).foregroundStyle(sel ? .white : col.tint)
                        Text(col.label).font(.subheadline.weight(.semibold)).foregroundStyle(sel ? .white : LunaColors.primaryText); Spacer()
                        Text("\(entriesByColumn[col]?.count ?? 0)").font(.headline.weight(.bold).monospacedDigit()).foregroundStyle(sel ? .white : col.tint)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(sel ? col.tint : LunaColors.secondaryBackground)
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(sel ? Color.white.opacity(0.26) : LunaColors.rimTop, lineWidth: 0.5))
                        .shadow(color: sel ? col.tint.opacity(0.32) : .clear, radius: 8, y: 3))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.97))
            }
        }
    }

    private var botFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部助手", selected: selectedBotId.isEmpty) { selectedBotId = "" }
                ForEach(filterableBots) { bot in
                    chip(title: bot.isWorking ? "\(bot.name) · 执行中" : bot.name, selected: selectedBotId == bot.id) { selectedBotId = (selectedBotId == bot.id) ? "" : bot.id }
                }
                if let primary = maus.primaryBot {
                    chip(title: includePrimaryBot ? "隐藏 \(primary.name)" : "含 \(primary.name)", selected: includePrimaryBot) {
                        includePrimaryBot.toggle(); if !includePrimaryBot && selectedBotId == primary.id { selectedBotId = "" }
                    }
                }
            }
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(LunaMotion.snappy) { action() } } label: {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(selected ? .white : LunaColors.primaryText).padding(.horizontal, 12).padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(LunaGradients.accent) : AnyShapeStyle(LunaColors.tertiaryBackground.opacity(0.92)), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.white.opacity(0.24) : LunaColors.separator.opacity(0.55), lineWidth: 0.5))
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.96))
    }

    private func columnSection(_ column: LunaMausBoardColumn, entries: [BoardColumnEntry], isSplitMaster: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: column.systemImage).foregroundStyle(column.tint)
                Text(column.label).font(.headline).foregroundStyle(LunaColors.primaryText)
                Text("\(entries.count)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                Spacer()
                Button { createDefaultColumn = column; showCreateCard = true } label: { Image(systemName: "plus.circle").font(.subheadline).foregroundStyle(LunaColors.accent) }.buttonStyle(.plain)
            }
            if entries.isEmpty {
                Text("暂无\(column.label)项").font(.caption).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(LunaColors.secondaryBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(entries) { entry in
                        switch entry {
                        case .collabGroup(let group):
                            LunaBoardCollabGroupCard(
                                group: group,
                                isExpanded: expandedCollabGroupIds.contains(group.id),
                                isSelectedInSplit: isSplitMaster && activeCollabGroup?.id == group.id,
                                isResuming: maus.resumingCollabGroupIds.contains(group.id) || maus.isResumingInterruptedTasks,
                                selectedItemId: isSplitMaster ? activeTaskDetail?.id : nil,
                                onOpenGroupChat: {
                                    LunaHaptics.light()
                                    guard group.isMultiBotCollab else {
                                        activeCollabGroup = nil
                                        activeTaskDetail = group.items.first
                                        return
                                    }
                                    activeTaskDetail = nil
                                    activeCollabGroup = group
                                },
                                onToggleExpand: {
                                    LunaHaptics.light()
                                    withAnimation(LunaMotion.snappy) {
                                        if expandedCollabGroupIds.contains(group.id) {
                                            expandedCollabGroupIds.remove(group.id)
                                        } else {
                                            expandedCollabGroupIds.insert(group.id)
                                        }
                                    }
                                },
                                onSelectItem: {
                                    activeCollabGroup = nil
                                    activeTaskDetail = $0
                                },
                                onResumeGroup: {
                                    triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
                                },
                                onSendToWhiteboard: {
                                    LunaWhiteboardStore.shared.addCollabGroup(group)
                                    withAnimation(LunaMotion.snappy) { displayMode = .whiteboard }
                                }
                            )
                        case .singleItem(let item):
                            LunaBoardTaskCard(
                                item: item,
                                isSelectedInSplit: isSplitMaster && activeTaskDetail?.id == item.id && activeCollabGroup == nil,
                                onSendToWhiteboard: {
                                    LunaWhiteboardStore.shared.addTaskCard(item)
                                    withAnimation(LunaMotion.snappy) { displayMode = .whiteboard }
                                },
                                onOpen: {
                                    activeCollabGroup = nil
                                    activeTaskDetail = item
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private var unconfiguredBanner: some View {
        LunaUnpairedHeroCard(
            title: "扫码直连电脑，查看任务进度",
            subtitle: "连上后，所有助手正在干的活都会实时同步在这里。",
            showAdvancedEntry: false,
            onPrimaryScan: { LunaOnboardingState.shared.reopen() }
        )
    }
}

