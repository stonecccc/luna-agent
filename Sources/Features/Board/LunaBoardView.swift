import SwiftUI

struct LunaBoardView: View {
    @Environment(\.lunaLayoutClass) private var layoutClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LunaStore.self) private var appStore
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
                hasher.combine(job.state)
                hasher.combine(job.isAwaitingUserConfirmation)
                hasher.combine(job.reason)
                hasher.combine(job.counts?.failed)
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
                defaultBotId: selectedBotId.isEmpty ? (maus.subBots.first?.id ?? "") : selectedBotId,
                initialTitle: createInitialTitle,
                initialDescription: createInitialDescription,
                defaultDispatchNow: createDefaultDispatchNow
            )
        }
        .sheet(isPresented: $showSettings) { LunaSettingsView() }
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
            let res = await maus.updateQueueTaskPriority(id: task.id, to: priority)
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
            let res = await maus.cancelQueueTask(id: task.id)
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
            let res = await maus.resumeInterruptedItems(items, groupId: groupId, groupTitle: groupTitle)
            resumeFeedbackTask?.cancel()
            withAnimation(LunaMotion.snappy) {
                resumeFeedbackBanner = (text: res.message, isError: res.succeeded == 0)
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
            HStack(spacing: 10) {
                LunaBrandMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("子 Bot 看板").font(.title2.bold()).foregroundStyle(LunaColors.primaryText)
                    Text("\(maus.primaryBot?.name ?? "主 Bot") 派出的子 Bot 工作进度 · 共 \(totalCount) 项\(queueSuffix)").font(.caption2).foregroundStyle(LunaColors.secondaryText)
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
                chip(title: "全部子 Bot", selected: selectedBotId.isEmpty) { selectedBotId = "" }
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

private struct LunaBoardTaskCard: View {
    let item: LunaMausUnifiedBoardItem; var isSelectedInSplit = false; var onSendToWhiteboard: (() -> Void)? = nil; let onOpen: () -> Void
    private var maus = LunaMausBotStore.shared

    private var liveBot: LunaMausBot? { item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b } }
    private var resolvedThreadId: String? { (item.threadId?.isEmpty == false) ? item.threadId : liveBot?.activeThreadId }
    private var matchedTask: LunaMausTask? { resolvedThreadId.flatMap { tid in liveBot?.tasks?.first(where: { $0.threadId == tid }) } }
    private var job: LunaMausJobSnapshot? { resolvedThreadId.flatMap { maus.jobByThread[$0] } }
    private var boardSummary: LunaMausBoardSummary? { resolvedThreadId.flatMap { maus.boardSummaryByThread[$0] } }
    private var messages: [LunaMausMessage] { resolvedThreadId.flatMap { maus.messagesByThread[$0] } ?? [] }
    private var isLiveWorking: Bool { (resolvedThreadId.map { !$0.isEmpty && maus.isTaskThreadWorking(matchedTask, threadId: $0, in: liveBot) } ?? false) || item.isWorking }
    private var snapshot: LunaChatProgressSnapshot { LunaChatProgressSnapshot.build(botName: liveBot?.name ?? "子助手", isBusy: isLiveWorking, job: job, summary: boardSummary, task: matchedTask, column: item.column, messages: messages, startedAt: nil) }
    private var isAlertState: Bool { snapshot.state == .failed || snapshot.state == .stuck || snapshot.state == .blocked }

    private var footerHintText: String {
        switch snapshot.state {
        case .working: return "正在处理中 · 点击查看进展"; case .waitingDelegate: return "等待协同反馈 · 点击查看进展"; case .waitingReview: return "待验收 · 点击查看结果"
        case .failed: return "执行失败 · 点击查看原因"; case .stuck: return "任务卡住 · 点击查看原因"; case .blocked: return "等待确认 · 点击回复继续"
        case .queued: return "排队中 · 点击查看详情"; case .completed: return "已完成 · 点击查看结果"; case .idle, .paused: return "点击查看会话与进展"
        }
    }

    private var displayFocusText: String {
        let d = snapshot.focusDetailText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty && d != snapshot.state.detailSubtitle { return d }
        let sub = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return sub.isEmpty ? d : sub
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button(action: onOpen) {
                    HStack(spacing: 7) {
                        if let bot = liveBot { LunaMausBotAvatar(bot: bot, size: 24); Text(bot.name).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1) }
                        else { Image(systemName: "checklist").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).frame(width: 24, height: 24).background(LunaColors.accent.opacity(0.12), in: Circle()); Text("未指派").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                        Spacer(minLength: 4); LunaSessionActivityPill(state: snapshot.state)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Menu {
                    if let onSendToWhiteboard {
                        Button { onSendToWhiteboard() } label: { Label("放到白板", systemImage: "rectangle.on.rectangle.angled") }
                        Divider()
                    }
                    Section("移动到列") {
                        ForEach(LunaMausBoardColumn.allCases) { targetCol in
                            if targetCol != item.column { Button { Task { await maus.moveBoardItem(item, to: targetCol) } } label: { Label("移到「\(targetCol.label)」", systemImage: targetCol.systemImage) } }
                        }
                    }
                    if let cardId = item.customCardId { Divider(); Button(role: .destructive) { Task { await maus.deleteBoardCard(id: cardId) } } label: { Label("删除卡片", systemImage: "trash") } }
                    else if let tid = item.threadId, !tid.isEmpty { Divider(); Button(role: .destructive) { maus.hideBoardThread(tid) } label: { Label("从看板移除", systemImage: "eye.slash") } }
                } label: { Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(LunaColors.secondaryText).padding(2) }
            }

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(2).multilineTextAlignment(.leading)
                    if isAlertState {
                        let tint = snapshot.state.color
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: snapshot.state.stoppedIcon).font(.caption.weight(.semibold)).foregroundStyle(tint)
                            Text(displayFocusText).font(.caption.weight(.medium)).foregroundStyle(tint).lineLimit(2).multilineTextAlignment(.leading)
                        }.padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else if snapshot.totalSteps > 0 {
                        let tint = (snapshot.doneSteps == snapshot.totalSteps) ? LunaColors.success : snapshot.state.color
                        HStack(spacing: 6) {
                            Text("\(snapshot.doneSteps)/\(snapshot.totalSteps) 完成 · \(snapshot.percentInt)%").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(tint.opacity(0.11), in: Capsule()).fixedSize(horizontal: true, vertical: false)
                            Text(displayFocusText).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 0)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(snapshot.currentPhaseLabel).font(.caption2.weight(.semibold)).foregroundStyle(snapshot.state.color)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(snapshot.state.color.opacity(0.11), in: Capsule()).fixedSize(horizontal: true, vertical: false)
                            Text(displayFocusText).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 0)
                            if snapshot.state.isWorking, let startedAt = snapshot.startedAt {
                                TimelineView(.periodic(from: startedAt, by: 1.0)) { ctx in
                                    let e = max(0, Int(ctx.date.timeIntervalSince(startedAt)))
                                    Text(e < 60 ? "\(e)秒" : "\(e / 60)分\(String(format: "%02d", e % 60))秒").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(snapshot.state.color)
                                }
                            }
                        }
                    }
                    LunaSessionProgressBar(progress: snapshot.progressRatio, state: snapshot.state)
                    HStack(spacing: 6) {
                        Text(item.priority.label).font(.caption2.weight(.semibold)).foregroundStyle(item.priority.tint).padding(.horizontal, 6).padding(.vertical, 2).background(item.priority.tint.opacity(0.12), in: Capsule())
                        if snapshot.toolCallCount > 0 {
                            HStack(spacing: 2) { Image(systemName: "wrench.and.screwdriver").font(.caption2.weight(.semibold)); Text("\(snapshot.toolCallCount)").font(.caption2.weight(.medium).monospacedDigit()) }.foregroundStyle(LunaColors.secondaryText)
                        }
                        Text(footerHintText).font(.caption2).foregroundStyle(isAlertState ? snapshot.state.color : LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 4)
                        Text("进入 ›").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(13).lunaCardSurface(cornerRadius: 15, accentTint: isSelectedInSplit ? LunaColors.accent : (isAlertState || snapshot.state.isWorking ? snapshot.state.color : nil))
        .contextMenu {
            if let onSendToWhiteboard {
                Button { onSendToWhiteboard() } label: { Label("放到白板", systemImage: "rectangle.on.rectangle.angled") }
            }
        }
    }
}

// MARK: - 协同任务组聚合总卡（P0-1 + P0-2）

private struct LunaBoardCollabGroupCard: View {
    let group: LunaBoardCollabGroup
    let isExpanded: Bool
    var isSelectedInSplit: Bool = false
    let isResuming: Bool
    let selectedItemId: String?
    let onOpenGroupChat: () -> Void
    let onToggleExpand: () -> Void
    let onSelectItem: (LunaMausUnifiedBoardItem) -> Void
    let onResumeGroup: () -> Void
    var onSendToWhiteboard: (() -> Void)? = nil

    private var maus = LunaMausBotStore.shared

    var body: some View {
        let tone = group.overallTone
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button(action: onOpenGroupChat) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Image(systemName: tone.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tone.color)
                                .frame(width: 26, height: 26)
                                .background(tone.color.opacity(0.12), in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                HStack(spacing: 5) {
                                    Text("\(group.distinctSpecialistCount) 人协作")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(LunaColors.accent.opacity(0.10), in: Capsule())
                                    Text(group.summaryLine)
                                        .font(.caption2)
                                        .foregroundStyle(tone == .interrupted ? tone.color : LunaColors.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }

                            Spacer(minLength: 4)

                            Text("\(group.completedCount)/\(group.totalCount)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(tone.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(tone.color.opacity(0.11), in: Capsule())
                        }

                        LunaSessionProgressBar(progress: group.progressRatio, state: group.progressState)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(group.members) { member in
                                    memberStatusChip(member)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(LunaColors.tertiaryBackground.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起专员子任务" : "展开查看专员子任务")
            }

            HStack(spacing: 8) {
                if !group.interruptedItems.isEmpty {
                    Button(action: onResumeGroup) {
                        HStack(spacing: 5) {
                            if isResuming {
                                ProgressView().controlSize(.mini).tint(.white)
                            } else {
                                Image(systemName: "play.fill").font(.caption2.weight(.bold))
                            }
                            Text(isResuming ? "续跑中…" : "一键续跑（\(group.interruptedItems.count)）")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(LunaColors.warning, in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    .disabled(isResuming)
                }

                Spacer(minLength: 4)

                if let onSendToWhiteboard {
                    Button(action: onSendToWhiteboard) {
                        Label("放到白板", systemImage: "rectangle.on.rectangle.angled")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onOpenGroupChat) {
                    Text("查看进展 ›")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                Divider().opacity(0.55)
                VStack(spacing: 7) {
                    ForEach(group.members) { member in
                        memberDetailRow(member)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(13)
        .lunaCardSurface(
            cornerRadius: 16,
            accentTint: isSelectedInSplit ? LunaColors.accent : ((tone == .interrupted || tone == .working || tone == .attention) ? tone.color : nil)
        )
    }

    private func memberStatusChip(_ member: LunaBoardCollabMemberStatus) -> some View {
        let dotColor: Color = member.isInterrupted ? LunaColors.danger : member.state.color
        let shortStatus: String = {
            if member.isInterrupted { return "已中断" }
            if member.isStalled { return "较慢" }
            switch member.state {
            case .completed: return "完成"
            case .working, .waitingDelegate: return "推进中"
            case .blocked, .waitingReview: return "待确认"
            case .queued: return "排队"
            case .failed, .stuck: return "异常"
            case .idle, .paused: return "待命"
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 6, height: 6)
            Text(member.botName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Text(shortStatus)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(dotColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(dotColor.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(dotColor.opacity(0.22), lineWidth: 0.6))
    }

    private func memberDetailRow(_ member: LunaBoardCollabMemberStatus) -> some View {
        let isSelected = selectedItemId == member.item.id
        let liveBot = member.item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
        return Button { onSelectItem(member.item) } label: {
            HStack(spacing: 9) {
                if let bot = liveBot {
                    LunaMausBotAvatar(bot: bot, size: 26)
                } else {
                    Image(systemName: "person.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .frame(width: 26, height: 26)
                        .background(LunaColors.accent.opacity(0.12), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(member.botName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        if member.isInterrupted {
                            Text("中断")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LunaColors.danger)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(LunaColors.danger.opacity(0.12), in: Capsule())
                        } else if member.isStalled {
                            Text("\(member.silentMinutes)分钟无更新")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.warning)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(LunaColors.warning.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(member.cleanTaskTitle)
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                    if let reason = member.interruptionReason {
                        Text(reason)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.danger)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                LunaSessionActivityPill(state: member.state)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? LunaColors.accent.opacity(0.10) : LunaColors.tertiaryBackground.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(member.isInterrupted ? LunaColors.danger.opacity(0.32) : (isSelected ? LunaColors.accent.opacity(0.45) : LunaColors.separator.opacity(0.35)), lineWidth: 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 排队中任务卡片与左滑取消容器

private struct LunaQueueSwipeToCancelCard<Content: View>: View {
    private enum SwipeAxis {
        case undecided
        case horizontal
        case vertical
    }

    @Binding var isRevealed: Bool
    let isDisabled: Bool
    let onRequestCancel: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragOffsetX: CGFloat = 0
    @State private var swipeAxis: SwipeAxis = .undecided
    private let actionWidth: CGFloat = 88

    private var effectiveOffsetX: CGFloat {
        let base: CGFloat = isRevealed ? -actionWidth : 0
        let raw = base + dragOffsetX
        return min(0, max(-actionWidth - 18, raw))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if effectiveOffsetX < -4 {
                Button(role: .destructive) {
                    withAnimation(LunaMotion.snappy) { isRevealed = false }
                    onRequestCancel()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("取消排队")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: actionWidth - 6)
                    .frame(maxHeight: .infinity)
                    .background(LunaColors.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .padding(.vertical, 2)
                .accessibilityLabel("取消这项排队任务")
            }

            content()
                .offset(x: effectiveOffsetX)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { value in
                            guard !isDisabled else { return }
                            let tx = value.translation.width
                            let ty = value.translation.height
                            if swipeAxis == .undecided {
                                if abs(tx) > abs(ty) * 1.15 && abs(tx) >= 8 {
                                    swipeAxis = .horizontal
                                } else if abs(ty) >= 8 {
                                    swipeAxis = .vertical
                                } else {
                                    return
                                }
                            }
                            guard swipeAxis == .horizontal else { return }
                            dragOffsetX = tx
                        }
                        .onEnded { value in
                            let wasHorizontal = (swipeAxis == .horizontal)
                            swipeAxis = .undecided
                            guard !isDisabled, wasHorizontal else {
                                dragOffsetX = 0
                                return
                            }
                            let tx = value.translation.width
                            let ty = value.translation.height
                            withAnimation(LunaMotion.snappy) {
                                if abs(tx) > abs(ty) * 1.15 {
                                    if tx < -36 {
                                        isRevealed = true
                                    } else if tx > 24 {
                                        isRevealed = false
                                    }
                                }
                                dragOffsetX = 0
                            }
                        }
                )
        }
        .clipped()
    }
}

private struct LunaBoardQueuedTaskCard: View {
    let task: LunaTaskQueueItem
    let bot: LunaMausBot?
    let waitingReason: String
    let isMutating: Bool
    let onPinToTop: () -> Void
    let onChangePriority: (LunaMausBoardPriority) -> Void
    let onRequestCancel: () -> Void

    var body: some View {
        let priority = task.resolvedPriority
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                if let bot {
                    LunaMausBotAvatar(bot: bot, size: 22)
                    Text(bot.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle.badge.clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.warning)
                        .frame(width: 22, height: 22)
                        .background(LunaColors.warning.opacity(0.12), in: Circle())
                    Text("待分配助手")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Text(priority.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(priority.tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(priority.tint.opacity(0.12), in: Capsule())

                Spacer(minLength: 4)

                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                            .font(.caption2.weight(.semibold))
                        Text(task.waitingDurationText(now: ctx.date))
                            .font(.caption2.weight(.medium).monospacedDigit())
                    }
                    .foregroundStyle(LunaColors.secondaryText)
                }
            }

            Text(task.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                Image(systemName: "hourglass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.warning)
                Text(waitingReason)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                if priority != .urgent {
                    Button(action: onPinToTop) {
                        HStack(spacing: 4) {
                            if isMutating {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.caption2.weight(.bold))
                            }
                            Text("置顶")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    .disabled(isMutating)
                }

                Menu {
                    ForEach(LunaMausBoardPriority.allCases) { option in
                        Button {
                            onChangePriority(option)
                        } label: {
                            if option == priority {
                                Label("\(option.label)（当前）", systemImage: "checkmark")
                            } else {
                                Text("设为「\(option.label)」")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2.weight(.semibold))
                        Text("调优先级")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(LunaColors.tertiaryBackground.opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.45), lineWidth: 0.5))
                }
                .disabled(isMutating)

                Spacer(minLength: 4)

                Button(role: .destructive, action: onRequestCancel) {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                        Text("取消排队")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(LunaColors.danger)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(LunaColors.danger.opacity(0.10), in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                .disabled(isMutating)
            }
        }
        .padding(13)
        .lunaCardSurface(cornerRadius: 15, accentTint: priority == .urgent ? LunaColors.danger : LunaColors.warning)
        .contextMenu {
            if priority != .urgent {
                Button { onPinToTop() } label: { Label("置顶为紧急", systemImage: "arrow.up.to.line") }
            }
            Menu("调整优先级") {
                ForEach(LunaMausBoardPriority.allCases) { option in
                    Button { onChangePriority(option) } label: { Text(option.label) }
                }
            }
            Divider()
            Button(role: .destructive) { onRequestCancel() } label: { Label("取消排队", systemImage: "trash") }
        }
    }
}

// MARK: - 看板内嵌视频工坊宿主（与列表 | 白板三项并列切换）

private struct LunaBoardVideoStudioHostView: View {
    @Binding var displayMode: LunaBoardDisplayMode

    private var maus = LunaMausBotStore.shared
    private var videoProjectStore = LunaVideoProjectStore.shared
    private var modeStore = LunaVideoStudioModeStore.shared
    @State private var creativeParams = LunaVideoCreativeParams()

    private var resolvedTarget: (bot: LunaMausBot?, threadId: String) {
        let projectThreadId = videoProjectStore.activeProject?.threadId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !projectThreadId.isEmpty {
            for bot in maus.bots {
                if bot.activeThreadId == projectThreadId {
                    return (bot, projectThreadId)
                }
                if (bot.tasks ?? []).contains(where: { $0.threadId == projectThreadId }) {
                    return (bot, projectThreadId)
                }
            }
        }
        for bot in maus.bots {
            let meta = "\(bot.name) \(bot.title ?? "") \(bot.description ?? "")".lowercased()
            if meta.contains("视频") || meta.contains("video") {
                let tid = !projectThreadId.isEmpty ? projectThreadId : bot.activeThreadId
                return (bot, tid)
            }
        }
        let fallbackBot = maus.primaryBot ?? maus.bots.first
        let fallbackThreadId = !projectThreadId.isEmpty ? projectThreadId : (fallbackBot?.activeThreadId ?? "")
        return (fallbackBot, fallbackThreadId)
    }

    private var executionModeBinding: Binding<LunaVideoExecutionMode> {
        let botId = resolvedTarget.bot?.id ?? "video-studio-default"
        return Binding(
            get: { modeStore.executionMode(for: botId) },
            set: { modeStore.setExecutionMode($0, for: botId) }
        )
    }

    var body: some View {
        let target = resolvedTarget
        let displayName = target.bot?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? target.bot!.name
            : "视频助手"
        let isBusy = target.bot?.isBusy == true

        LunaVideoStudioCanvasView(
            bot: target.bot,
            threadId: target.threadId,
            botDisplayName: displayName,
            isBusy: isBusy,
            executionMode: executionModeBinding,
            creativeParams: $creativeParams,
            boardDisplayMode: $displayMode,
            onBackToChat: {
                withAnimation(LunaMotion.snappy) {
                    displayMode = .list
                }
            },
            onSendCommand: { text, images, ctx in
                guard let targetBot = target.bot else { return false }
                let tid = target.threadId.isEmpty ? targetBot.activeThreadId : target.threadId
                return await maus.sendMessage(
                    to: targetBot,
                    threadId: tid,
                    text: text,
                    images: images,
                    clientContext: ctx
                )
            }
        )
    }
}
