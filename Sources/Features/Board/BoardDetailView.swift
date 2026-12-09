import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct LunaMausBoardTaskDetailView: View {
    let item: LunaMausUnifiedBoardItem
    private var maus = LunaMausBotStore.shared
    private var router = AppRouter.shared
    private var receiptStore = LunaWidgetLocalReceiptStore.shared
    @State private var handoffToken = UUID()

    @State private var currentColumn: LunaMausBoardColumn
    @State private var isInstructionsExpanded = false
    @State private var isThinkingSectionExpanded: Bool
    @State private var hasUserToggledThinking = false
    @State private var isShowingAllThinkingHistory = false
    @State private var isShowingAllPlanSteps = false
    @State private var isPlanRevisionsExpanded = true
    @State private var isDeliverableDetailExpanded = false
    @State private var isDeliverableRevisionsExpanded = true
    @State private var expandedThinkingIds: Set<String> = []
    @State private var expandedHistoricalRoundIds: Set<String> = []
    @State private var copiedDeliverable = false
    @State private var sendErrorNotice: String? = nil
    @State private var contextToast: LunaContextActionFeedback? = nil
    @State private var contextToastDismissTask: Task<Void, Never>? = nil
    @State private var scrollRequestToken = 0
    @State private var focusState: LunaChatScrollFocusState = .followingBottom
    @State private var isUserScrolling = false
    @State private var lastDistanceFromBottom: CGFloat = 0
    @State private var hasNewProgressBelow = false
    @State private var programmaticScrollUntil: Date = .distantPast
    @State private var drilldownSubItem: LunaMausUnifiedBoardItem?
    @State private var workingStartedAt: Date? = nil
    @State private var showQuickModelPicker = false
    @State private var showModelEditor = false
    @State private var pendingQuote: LunaChatQuoteDraft? = nil
    @State private var quoteSelectionTarget: LunaQuoteSelectionTarget? = nil
    @State private var composerFocusRequestToken = 0
    @State private var flashedWidgetId: String? = nil
    @State private var widgetHighlightTask: Task<Void, Never>? = nil
    @State private var derivedSnapshot: LunaBoardDetailDerivedSnapshot

    init(item: LunaMausUnifiedBoardItem) {
        self.item = item
        self._currentColumn = State(initialValue: item.column)
        self._isThinkingSectionExpanded = State(initialValue: true)
        self._derivedSnapshot = State(initialValue: .placeholder(isWorking: item.isWorking, column: item.column, title: item.title))
    }

    private var bot: LunaMausBot? { item.bot.map { b in maus.bots.first { $0.id == b.id } ?? b } }
    private var threadId: String? { (item.threadId?.isEmpty == false ? item.threadId : nil) ?? bot?.activeThreadId }
    private var threadState: LunaMausThreadState? { threadId.flatMap { $0.isEmpty ? nil : maus.threadState(for: $0) } }
    private var messages: [LunaMausMessage] { threadState?.messages ?? [] }
    private var visibleMessages: [LunaMausMessage] { threadState?.chatDisplayMessages ?? threadState?.visibleWorkMessages ?? [] }
    private var boardSummary: LunaMausBoardSummary? { threadState?.boardSummary }
    private var job: LunaMausJobSnapshot? { threadState?.job }
    private var customCard: LunaMausBoardCard? {
        if case .customCard(let c) = item.source {
            return maus.boardCards.first { $0.id == c.id } ?? c
        }
        return nil
    }
    private var matchedTask: LunaMausTask? { threadId.flatMap { tid in bot?.tasks?.first { $0.threadId == tid } } }
    private var activeHandoffPayload: LunaHandoffPayload? {
        guard router.selectedTab == .board || router.selectedTab == .inbox else { return nil }
        return LunaHandoffPayload.task(botId: bot?.id, threadId: threadId, itemId: item.id)
    }

    private var followUpMessages: [LunaMausMessage] { derivedSnapshot.followUpMessages }
    private var taskInstructions: (userInstruction: String?, delegatedInstruction: String?) { derivedSnapshot.taskInstructions }

    private var isWorking: Bool {
        if let tid = threadId, !tid.isEmpty {
            return maus.isTaskThreadWorking(matchedTask, threadId: tid, in: bot)
        }
        return false
    }

    private var contextDisplayState: LunaContextDisplayState { LunaContextDisplayState.resolve(task: matchedTask, messages: messages) }
    private var progressSnapshot: LunaChatProgressSnapshot { derivedSnapshot.progressSnapshot }
    private var planSteps: [LunaBoardPlanStep] { derivedSnapshot.planSteps }
    private var thinkingOverview: LunaBoardThinkingOverview { derivedSnapshot.thinkingOverview }
    private var deliverableText: String? { derivedSnapshot.deliverableText }
    private var parentMainTarget: LunaBotJumpTarget? { LunaBotLinkResolver.resolveParentMainTarget(currentBot: bot, currentThreadId: threadId, task: matchedTask, card: customCard, in: maus) }

    private var latestRoundWidgetMessages: [LunaMausMessage] {
        let ids = Set(derivedSnapshot.latestRoundWidgetIds)
        guard !ids.isEmpty else { return [] }
        return messages.filter { ids.contains($0.id) }
    }

    private var activePendingWidgetIdSet: Set<String> {
        derivedSnapshot.activePendingWidgetIdSet
    }

    /// 快照重算键：囊括线程消息、任务/卡片摘要、回执/忽略状态、阻塞态与工作计时等全部派生输入，避免命中旧快照
    private var snapshotComputeKey: String {
        let tid = threadId ?? item.id
        let rev = threadState?.revision ?? 0
        let msgCount = messages.count
        let lastMsgId = messages.last?.id ?? ""
        let digestCount = maus.digestsByTurnId.count
        let jobAwait = job?.isAwaitingUserConfirmation == true ? 1 : 0
        let jobState = job?.state ?? ""
        let jobInterrupted = job?.isInterrupted == true ? 1 : 0
        let taskAwait = matchedTask?.isAwaitingUserConfirmation == true ? 1 : 0
        let archived = matchedTask?.isArchivedOrClosed == true ? 1 : 0
        let blockedInput = (jobAwait == 1 || taskAwait == 1) ? 1 : 0
        let latch = threadState?.fallbackConfirmLatch
        let latchSig = "\(latch?.latchedMessageId ?? "")|\(latch?.dismissedMessageIds.count ?? 0)"
        let receiptSig = "\(receiptStore.mutationVersion)|\(receiptStore.receipts.count)|\(receiptStore.dismissedIds.count)"
        let taskSig = matchedTask.map { "\(Int($0.updatedAt ?? 0))|\($0.hashValue)" } ?? "nil"
        let cardSig = customCard.map { "\($0.id)|\(Int($0.updatedAt ?? 0))|\($0.hashValue)" } ?? "nil"
        let startedSec = workingStartedAt.map { Int($0.timeIntervalSince1970) } ?? 0
        let botNameSig = bot?.name ?? ""
        return "\(tid)#r\(rev)#m\(msgCount)#l\(lastMsgId)#d\(digestCount)#w\(isWorking ? 1 : 0)#c\(currentColumn.rawValue)#ja\(jobAwait)#js\(jobState)#ji\(jobInterrupted)#ta\(taskAwait)#ar\(archived)#bl\(blockedInput)#fc\(latchSig)#rc\(receiptSig)#tk\(taskSig)#cd\(cardSig)#st\(startedSec)#bn\(botNameSig)"
    }

    private func recomputeDerivedSnapshot(forKey key: String) async {
        if let cached = LunaBoardDetailSnapshotCache.shared.snapshot(forKey: key) {
            derivedSnapshot = cached
            threadState?.syncFallbackConfirmLatch(cached.fallbackConfirmResolution.nextLatch)
            return
        }
        let tid = threadId ?? item.id
        let existingLedger = maus.sessionLedger(for: tid)
        let msgs = messages
        let visMsgs = visibleMessages
        let summary = boardSummary
        let card = customCard
        let task = matchedTask
        let currentJob = job
        let digests = maus.digestsByTurnId
        let botName = bot?.name ?? "助手"
        let fallbackTitle = item.title
        let column = currentColumn
        let busy = isWorking
        let startedAt = workingStartedAt
        let latch = threadState?.fallbackConfirmLatch ?? .init()
        // 主线程仅提取少量 widget 的本地回执/忽略布尔状态（O(widget数)），所有全量消息扫描全部交给后台线程一次性完成
        let widgetLocalStates = LunaLatestRoundInteractionResolver.extractWidgetLocalStates(
            from: msgs,
            receiptStore: receiptStore
        )

        let computed = await Task.detached(priority: .userInitiated) {
            LunaBoardDetailDerivedSnapshot.compute(
                threadId: tid,
                existingLedger: existingLedger,
                messages: msgs,
                visibleMessages: visMsgs,
                boardSummary: summary,
                card: card,
                task: task,
                job: currentJob,
                digests: digests,
                botName: botName,
                fallbackTitle: fallbackTitle,
                column: column,
                isWorking: busy,
                startedAt: startedAt,
                widgetLocalStates: widgetLocalStates,
                fallbackConfirmLatch: latch
            )
        }.value

        guard !Task.isCancelled else { return }
        if !computed.sessionLedger.rounds.isEmpty, let liveTid = threadId, !liveTid.isEmpty {
            maus.setThreadSessionLedger(computed.sessionLedger, for: liveTid)
        }
        LunaBoardDetailSnapshotCache.shared.store(computed, forKey: key)
        derivedSnapshot = computed
        threadState?.syncFallbackConfirmLatch(computed.fallbackConfirmResolution.nextLatch)
    }

    private func sendQuickConfirmReply(_ text: String, dismissing messageId: String) {
        threadState?.dismissFallbackConfirm(messageId: messageId)
        guard let targetBot = bot else { return }
        sendErrorNotice = nil
        scrollRequestToken += 1
        let tid = threadId
        Task {
            let ok = await maus.sendMessage(to: targetBot, threadId: tid, text: text)
            if !ok {
                let err = maus.lastError ?? "发送失败，请检查网络连接"
                sendErrorNotice = err
            }
        }
    }

    private var relatedSubBotItems: [LunaMausUnifiedBoardItem] {
        guard let tid = threadId else { return [] }
        return maus.boardItems(includePrimaryBot: false).filter { c in
            guard c.id != item.id else { return false }
            if case .customCard(let card) = c.source, card.parentThreadId == tid { return true }
            return c.threadId.flatMap { ct in c.bot?.tasks?.first { $0.threadId == ct }?.parentThreadId } == tid
        }
    }

    private func handleJump(to target: LunaBotJumpTarget) {
        if target.isPrimaryReturn || maus.isPrimaryBot(target.bot) { AppRouter.shared.openPrimarySession(threadId: target.threadId) }
        else { drilldownSubItem = target.boardItem ?? LunaBotLinkResolver.boardItem(for: target.bot, threadId: target.threadId, in: maus) }
    }

    private var detailScrollArea: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollViewReader { proxy in
                ScrollView {
                    detailScrollContent
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .lunaReadableWidth(960)
                }
                .background(LunaColors.background)
                .modifier(
                    BoardDetailScrollFocusModifier(
                        focusState: $focusState,
                        isUserScrolling: $isUserScrolling,
                        lastDistanceFromBottom: $lastDistanceFromBottom,
                        programmaticScrollUntil: programmaticScrollUntil,
                        onReattachedToBottom: {
                            hasNewProgressBelow = false
                        }
                    )
                )
                .refreshable { await refreshAll(forceBotsRefresh: true) }
                .onChange(of: followUpMessages.count) { oldCount, newCount in
                    guard newCount > oldCount, newCount > 0 else { return }
                    if LunaChatCollectionAnchorPolicy.shouldAutoFollowOnTailEvent(
                        focusState: focusState,
                        isUserInteracting: isUserScrolling
                    ) {
                        programmaticScrollUntil = Date().addingTimeInterval(0.32)
                        scrollToBottom(proxy)
                    } else {
                        hasNewProgressBelow = true
                    }
                }
                .onChange(of: scrollRequestToken) { _, _ in
                    focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserSendOrJumpBottom()
                    hasNewProgressBelow = false
                    programmaticScrollUntil = Date().addingTimeInterval(0.35)
                    scrollToBottom(proxy)
                }
                .onChange(of: isWorking) { _, busy in
                    workingStartedAt = busy ? (workingStartedAt ?? Date()) : nil
                    if busy && !hasUserToggledThinking { withAnimation(LunaMotion.snappy) { isThinkingSectionExpanded = true } }
                    if busy {
                        if LunaChatCollectionAnchorPolicy.shouldAutoFollowOnTailEvent(
                            focusState: focusState,
                            isUserInteracting: isUserScrolling
                        ) {
                            programmaticScrollUntil = Date().addingTimeInterval(0.32)
                            scrollToBottom(proxy)
                        } else {
                            hasNewProgressBelow = true
                        }
                    }
                }
                .onAppear {
                    if isWorking && workingStartedAt == nil { workingStartedAt = Date() }
                    consumePendingWidgetHighlightIfNeeded(proxy: proxy)
                }
                .onChange(of: router.widgetHighlightNonce) { _, _ in
                    consumePendingWidgetHighlightIfNeeded(proxy: proxy)
                }
                .onChange(of: latestRoundWidgetMessages.count) { _, _ in
                    consumePendingWidgetHighlightIfNeeded(proxy: proxy)
                }
            }

            if focusState != .followingBottom && (!followUpMessages.isEmpty || isWorking) {
                LunaChatScrollToBottomButton(
                    hasUnreadBelow: hasNewProgressBelow,
                    unreadCount: 0,
                    isStreamingOrWorking: isWorking,
                    customLabel: hasNewProgressBelow ? "新进展" : nil
                ) {
                    scrollRequestToken &+= 1
                }
                .padding(.trailing, 16)
                .padding(.bottom, 14)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
    }

    private func consumePendingWidgetHighlightIfNeeded(proxy: ScrollViewProxy) {
        if let targetBotId = router.pendingHighlightWidgetBotId, !targetBotId.isEmpty,
           let myBotId = item.bot?.id, myBotId != targetBotId {
            return
        }
        let targetTid = router.pendingHighlightWidgetThreadId
        let targetMsgId = router.pendingHighlightWidgetMessageId
        guard targetTid != nil || targetMsgId != nil else { return }
        if let targetTid, !targetTid.isEmpty, let myTid = threadId, myTid != targetTid { return }
        widgetHighlightTask?.cancel()
        widgetHighlightTask = Task { @MainActor in
            var attempts = 0
            while latestRoundWidgetMessages.isEmpty && attempts < 18 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                attempts += 1
            }
            let resolvedId: String? = {
                if let targetMsgId, !targetMsgId.isEmpty,
                   latestRoundWidgetMessages.contains(where: { $0.id == targetMsgId }) {
                    return targetMsgId
                }
                return latestRoundWidgetMessages.last(where: { activePendingWidgetIdSet.contains($0.id) })?.id
                    ?? latestRoundWidgetMessages.last?.id
            }()
            if let widgetId = resolvedId {
                focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnLocateAnchor()
                programmaticScrollUntil = Date().addingTimeInterval(0.35)
                let anchorId = LunaInlineWidgetLayout.widgetAnchorId(for: widgetId)
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(anchorId, anchor: .center)
                }
                withAnimation(.easeInOut(duration: 0.2)) { flashedWidgetId = widgetId }
                router.clearPendingWidgetHighlight()
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    if flashedWidgetId == widgetId { flashedWidgetId = nil }
                }
            } else {
                router.clearPendingWidgetHighlight()
            }
        }
    }

    private func detailComposerBar(for targetBot: LunaMausBot) -> some View {
        VStack(spacing: 0) {
            Divider()
            LunaChatComposerBar(
                placeholder: "给 \(targetBot.name) 发追问或补充指令…",
                isBusy: isWorking,
                isSending: threadState?.isSending == true,
                focusRequestToken: composerFocusRequestToken,
                pendingQuote: $pendingQuote,
                onInterrupt: { Task { await maus.interrupt(bot: targetBot, threadId: threadId) } },
                onSend: { text, imagesToSend, filesToSend in
                    threadState?.fallbackConfirmLatch.clearLatchOnUserSend()
                    sendErrorNotice = nil
                    scrollRequestToken += 1
                    let ok = await maus.sendMessage(to: targetBot, threadId: threadId, text: text, images: imagesToSend, files: filesToSend)
                    if !ok {
                        if let tid = threadId, maus.threadState(for: tid).pendingUploadBatch != nil { return nil }
                        let err = maus.lastError ?? "发送失败，请检查网络连接"
                        sendErrorNotice = err
                        return err
                    }
                    return nil
                }
            )
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .background(LunaColors.background)
        .layoutPriority(10)
        .zIndex(20)
    }

    var body: some View {
        VStack(spacing: 0) {
            LunaChatProgressBanner(snapshot: progressSnapshot)
            Divider()
            ZStack(alignment: .top) {
                detailScrollArea

                if let toast = contextToast {
                    LunaContextToastPill(feedback: toast) { withAnimation(.easeOut(duration: 0.18)) { contextToast = nil } }
                        .padding(.top, 10).padding(.horizontal, 16).transition(.move(edge: .top).combined(with: .opacity)).zIndex(10)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .layoutPriority(0)

            if let targetBot = bot {
                detailComposerBar(for: targetBot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LunaColors.background).lunaHideRootTabBar()
        .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $drilldownSubItem) { LunaMausBoardTaskDetailView(item: $0) }
        .sheet(isPresented: $showQuickModelPicker) {
            if let targetBot = bot {
                LunaQuickModelPickerSheet(
                    bot: targetBot,
                    threadId: threadId,
                    onModelChanged: { msg in showContextToast(.init(message: msg, isError: false)) },
                    onOpenFullEditor: { showModelEditor = true }
                )
            }
        }
        .sheet(isPresented: $showModelEditor) {
            if let targetBot = bot {
                LunaMausBotModelEditorSheet(bot: targetBot) { msg in
                    showContextToast(.init(message: msg, isError: false))
                }
            }
        }
        .sheet(item: $quoteSelectionTarget) { target in
            LunaChatQuotePickerSheet(
                target: target,
                onSelectQuote: { draft in
                    withAnimation(LunaMotion.snappy) { pendingQuote = draft }
                },
                onCopiedSelection: { notice in
                    showContextToast(.init(message: notice, isError: false))
                }
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                LunaNetworkTrafficLightButton(style: .toolbarItem)
                Button { Task { await refreshAll(forceBotsRefresh: true) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新任务与会话")
            }
        }
        .task(id: snapshotComputeKey) {
            await recomputeDerivedSnapshot(forKey: snapshotComputeKey)
        }
        .task(id: threadId ?? item.id) {
            if let tid = threadId, !tid.isEmpty {
                maus.setActiveThreadForLiveUpdates(tid)
                // 若内存已有缓存消息，先让出 NavigationStack push 转场动画黄金帧窗口，再后台静默拉取最新数据
                if !messages.isEmpty {
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                }
            }
            await refreshAll(forceBotsRefresh: false)
        }
        .onAppear {
            router.pushActiveTaskDetail(handoffToken)
        }
        .onDisappear {
            router.popActiveTaskDetail(handoffToken)
            contextToastDismissTask?.cancel()
            if let tid = threadId, !tid.isEmpty { maus.clearActiveThreadForLiveUpdates(ifMatching: tid) }
        }
        .userActivity(LunaHandoffActivityType.task, element: activeHandoffPayload) { payload, activity in
            LunaHandoffCodec.configure(activity, with: payload)
        }
        .onChange(of: isWorking) { _, busy in if !busy { triggerAutoCompactIfNeeded() } }
        .onChange(of: matchedTask?.usage?.context?.tokens ?? 0) { _, t in if t > 0 && !isWorking { triggerAutoCompactIfNeeded() } }
        .onChange(of: threadState?.autoCompactNoticeToken ?? 0) { _, _ in
            if let notice = threadState?.autoCompactNotice, !notice.isEmpty { LunaHaptics.success(); showContextToast(.init(message: notice, isError: false)) }
        }
    }

    private func triggerAutoCompactIfNeeded() {
        guard !isWorking, let bot, let tid = threadId, !tid.isEmpty else { return }
        let targetTask = matchedTask
        Task { _ = await maus.evaluateAutoCompactIfNeeded(botId: bot.id, threadId: tid, task: targetTask, isBusy: false) }
    }

    private func showContextToast(_ feedback: LunaContextActionFeedback) {
        contextToastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { contextToast = feedback }
        contextToastDismissTask = Task {
            try? await Task.sleep(for: .seconds(feedback.isError ? 5.0 : 4.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { contextToast = nil }
        }
    }

    private func refreshAll(forceBotsRefresh: Bool = false) async {
        guard let tid = threadId, !tid.isEmpty else { await maus.refreshBots(); return }
        let shouldRefreshBots = forceBotsRefresh || maus.bots.isEmpty || Date().timeIntervalSince(maus.lastBotsRefreshAt) > 15
        if shouldRefreshBots {
            async let b: Void = maus.refreshBots()
            async let m: Void = maus.loadMessages(threadId: tid, limit: 200, bypassCoalesce: forceBotsRefresh)
            async let j: Void = maus.loadJob(threadId: tid)
            _ = await (b, m, j)
        } else {
            async let m: Void = maus.loadMessages(threadId: tid, limit: 200, bypassCoalesce: forceBotsRefresh)
            async let j: Void = maus.loadJob(threadId: tid)
            _ = await (m, j)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(isWorking ? "board-chat-working" : "board-chat-bottom", anchor: .bottom) }
    }

    private var detailScrollContent: some View {
        let latestWidgets = latestRoundWidgetMessages
        let latestWidgetIds = Set(latestWidgets.map(\.id))
        let activeFallbackId = derivedSnapshot.fallbackConfirmResolution.activeMessageId
        let followUpRows = derivedSnapshot.followUpRows
        let fallbackRenderedInFollowUps = activeFallbackId != nil && followUpRows.contains(where: { $0.message.id == activeFallbackId })
        let subBotItems = relatedSubBotItems

        return LazyVStack(alignment: .leading, spacing: 14) {
            compactTaskHeader
            if taskInstructions.userInstruction != nil || taskInstructions.delegatedInstruction != nil {
                instructionQuotesCard
            }
            if !latestWidgets.isEmpty, let targetBot = bot {
                latestRoundWidgetsSection(widgets: latestWidgets, targetBot: targetBot)
            }
            unifiedTriSectionPanel
            if let fallbackId = activeFallbackId, !fallbackRenderedInFollowUps, bot != nil {
                fallbackQuickConfirmSection(messageId: fallbackId)
            }
            if !subBotItems.isEmpty {
                relatedSubBotsStrip(items: subBotItems)
            }
            if let err = sendErrorNotice, !err.isEmpty {
                LunaNoticeBanner(title: "发送未成功", message: err, tone: .danger)
            }
            followUpContentSection(
                followUpRows: followUpRows,
                latestWidgetIds: latestWidgetIds,
                activeFallbackId: activeFallbackId
            )
            if threadState?.isExpectingImagePreview == true || threadState?.isExpectingWidgetCard == true || threadState?.pendingMarkdownDocTitle != nil {
                LunaPendingMediaWidgetPlaceholderBar(
                    expectingImage: threadState?.isExpectingImagePreview == true,
                    expectingWidget: threadState?.isExpectingWidgetCard == true,
                    pendingMarkdownDocTitle: threadState?.pendingMarkdownDocTitle
                )
                .id("board-pending-media-widget-placeholder")
            }
            if isWorking {
                LunaChatWorkingMonitorCard(botName: bot?.name ?? "助手", snapshot: progressSnapshot)
                    .id("board-chat-working")
            }
            if let pendingBatch = threadState?.pendingUploadBatch, let targetBot = bot {
                LunaPendingUploadBubbleView(
                    batch: pendingBatch,
                    onRetry: { let tid = threadId; Task { _ = await maus.retryPendingUpload(to: targetBot, threadId: tid) } },
                    onCancel: { if let tid = threadId { maus.cancelPendingUpload(threadId: tid) } }
                ).id("board-pending-upload-\(pendingBatch.id)")
            }
            Color.clear.frame(height: 8).id("board-chat-bottom")
        }
        #if os(macOS)
        .lunaReadableWidth(840)
        #endif
    }

    @ViewBuilder
    private func followUpContentSection(
        followUpRows: [LunaInlineWidgetRow],
        latestWidgetIds: Set<String>,
        activeFallbackId: String?
    ) -> some View {
        if !followUpRows.isEmpty {
            followUpConversationHeader
            ForEach(followUpRows) { row in
                let skipStandalone = row.message.isWidget && latestWidgetIds.contains(row.message.id)
                let remainingWidgets = row.attachedWidgets.filter { !latestWidgetIds.contains($0.id) }
                if !skipStandalone {
                    chatBubbleRow(
                        row.message,
                        attachedWidgets: remainingWidgets,
                        attachedMediaMessages: row.attachedMediaMessages,
                        showFallbackConfirmBar: activeFallbackId == row.message.id
                    ).id(row.message.id)
                }
            }
        } else if messages.isEmpty && threadState?.isLoading == true {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在同步任务内容…").font(.caption).foregroundStyle(LunaColors.secondaryText)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 16)
        }
    }

    // MARK: - 1. 顶部元信息胶囊条 + 运行态横幅

    private func metaCapsule<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, 10).padding(.vertical, 5.5)
            .background(LunaColors.surfaceSecondary, in: Capsule()).overlay(Capsule().strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
    }

    private var compactTaskHeader: some View {
        let resolvedTid = threadId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let accentBar = isWorking ? LunaColors.accent : (currentColumn == .done ? LunaColors.success : LunaColors.secondaryText)
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if let bot {
                        Button { LunaHaptics.selection(); showQuickModelPicker = true } label: {
                            metaCapsule {
                                HStack(spacing: 5) {
                                    Circle().fill(LunaColors.accent).frame(width: 5, height: 5)
                                    Text("模型: \(bot.modelDisplayText)").font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                }
                            }
                        }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).accessibilityLabel("切换当前模型 \(bot.modelDisplayText)")
                    }
                    if let bot, !resolvedTid.isEmpty {
                        metaCapsule {
                            HStack(spacing: 5) {
                                if contextDisplayState.usageFraction > 0 && !(threadState?.isCompactingContext ?? false) {
                                    ZStack {
                                        Circle().stroke(LunaColors.separator, lineWidth: 1.8)
                                        Circle().trim(from: 0, to: contextDisplayState.usageFraction)
                                            .stroke(contextDisplayState.isFreshlyCompacted ? LunaColors.success : LunaColors.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                            .rotationEffect(.degrees(-90)).animation(.easeInOut(duration: 0.3), value: contextDisplayState.usageFraction)
                                    }.frame(width: 11, height: 11)
                                }
                                LunaContextActionMenu(botId: bot.id, threadId: resolvedTid, summaryText: contextDisplayState.summaryText, usageFraction: contextDisplayState.usageFraction,
                                                      isExternalRunning: threadState?.isCompactingContext ?? false, isFreshlyCompacted: contextDisplayState.isFreshlyCompacted) { showContextToast($0) }
                            }
                        }
                    }
                    if let bot { SessionGitToolbarButton(botId: bot.id, threadId: resolvedTid.isEmpty ? nil : resolvedTid, showLeadingSeparator: false) }
                    if !resolvedTid.isEmpty { LunaSessionIdCopyChip(threadId: resolvedTid, usesCardInnerFill: false) { showContextToast($0) } }
                    if let bot, !resolvedTid.isEmpty, contextDisplayState.shouldSuggestFreshTopic { LunaChatFreshTopicPill(botId: bot.id, threadId: resolvedTid) { showContextToast($0) } }
                    if let parentTarget = parentMainTarget { LunaBotJumpChip(target: parentTarget) { handleJump(to: parentTarget) } }
                }
            }

            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(accentBar).frame(width: 2.5).padding(.vertical, 10)
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(accentBar).frame(width: 6, height: 6)
                            Text(isWorking ? "实时阶段 · \(progressSnapshot.currentPhaseLabel)" : (bot?.name ?? "任务状态"))
                                .font(.system(.caption, design: .monospaced).weight(.semibold)).foregroundStyle(isWorking ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
                            if let delegator = matchedTask?.delegatedByName, !delegator.isEmpty {
                                Text("· 来自 \(delegator)").font(.caption).foregroundStyle(LunaColors.tertiaryText).lineLimit(1)
                            }
                        }
                        Text(isWorking && !progressSnapshot.focusDetailText.isEmpty ? progressSnapshot.focusDetailText : item.title)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Menu {
                        ForEach(LunaMausBoardColumn.allCases) { col in
                            Button { currentColumn = col; Task { await maus.moveBoardItem(item, to: col) } } label: {
                                Label(col.label, systemImage: col == currentColumn ? "checkmark" : "arrow.right")
                            }
                        }
                    } label: { LunaSessionActivityPill(state: progressSnapshot.state) }
                }.padding(.horizontal, 14).padding(.vertical, 13)
            }.lunaCardSurface(cornerRadius: 20)
        }
    }

    // MARK: - 1.5 任务指令引用卡片

    private func instructionQuoteBlock(_ title: String, _ text: String, titleColor: Color, bodyColor: Color, barColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(titleColor)
            Text(LunaBoardInlineTextRenderer.attributedString(for: text))
                .font(.caption)
                .foregroundStyle(bodyColor)
                .tint(LunaColors.accent)
                .lineLimit(isInstructionsExpanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.leading, 8).overlay(alignment: .leading) { Capsule().fill(barColor).frame(width: 2.5) }
    }

    private var instructionQuotesCard: some View {
        let userText = taskInstructions.userInstruction, delegatedText = taskInstructions.delegatedInstruction
        let delegator = matchedTask?.delegatedByName?.isEmpty == false ? matchedTask!.delegatedByName! : "主助手"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "quote.opening").font(.caption.weight(.bold)).foregroundStyle(LunaColors.accent)
                Text("任务原文").font(.caption.weight(.bold)).foregroundStyle(LunaColors.primaryText); Spacer()
                if (userText?.count ?? 0) > 90 || (delegatedText?.count ?? 0) > 90 {
                    Button(isInstructionsExpanded ? "收起" : "展开全文") { withAnimation(.easeInOut(duration: 0.18)) { isInstructionsExpanded.toggle() } }
                        .font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }
            }
            if let userText, !userText.isEmpty { instructionQuoteBlock("老板原指令", userText, titleColor: LunaColors.accent, bodyColor: LunaColors.primaryText, barColor: LunaColors.accent.opacity(0.65)) }
            if let delegatedText, !delegatedText.isEmpty { instructionQuoteBlock("\(delegator) 派发指令", delegatedText, titleColor: LunaColors.secondaryText, bodyColor: LunaColors.secondaryText, barColor: LunaColors.separator) }
        }
        .padding(12).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.separator.opacity(0.55), lineWidth: 0.75))
    }

    // MARK: - 1.8 最新轮次交互卡片与兜底快捷确认区

    private func latestRoundWidgetsSection(widgets: [LunaMausMessage], targetBot: LunaMausBot) -> some View {
        let hasPending = !activePendingWidgetIdSet.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            if hasPending {
                HStack(spacing: 6) {
                    Image(systemName: "hand.tap.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LunaColors.warning)
                    Text("待你确认")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    Text("点选即可回复")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(.horizontal, 2)
            }
            ForEach(widgets) { widgetMsg in
                LunaWidgetCardView(
                    message: widgetMsg,
                    bot: targetBot,
                    threadId: threadId ?? targetBot.activeThreadId,
                    isHighlighted: activePendingWidgetIdSet.contains(widgetMsg.id) || flashedWidgetId == widgetMsg.id
                )
                .id(LunaInlineWidgetLayout.widgetAnchorId(for: widgetMsg.id))
            }
        }
    }

    private func fallbackQuickConfirmSection(messageId: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.accent)
                Text("快捷回复")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
            }
            LunaQuickConfirmFallbackBar(
                isDisabled: threadState?.isSending == true,
                sourceText: deliverableText ?? "",
                onApproveContinue: {
                    sendQuickConfirmReply("没问题，继续", dismissing: messageId)
                },
                onDefer: {
                    sendQuickConfirmReply("暂缓", dismissing: messageId)
                },
                onFocusSupplement: {
                    threadState?.dismissFallbackConfirm(messageId: messageId)
                    composerFocusRequestToken &+= 1
                },
                onSendCustomReply: { reply in
                    sendQuickConfirmReply(reply, dismissing: messageId)
                }
            )
        }
        .padding(.horizontal, 2)
    }

    // MARK: - 2. 三段式卡片（01 计划 / 02 思考与追踪 / 03 交付成果）

    private func sectionHeader<Trailing: View>(_ idx: String, _ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Text(idx).font(.system(.footnote, design: .monospaced).weight(.semibold)).foregroundStyle(LunaColors.accent)
            Text(title).font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer(); trailing()
        }
    }

    /// 交付成果中的 attach_file 图片与文件附件（直接读取后台预计算快照）
    private var deliverableMediaAttachments: (images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
        derivedSnapshot.deliverableMedia
    }

    private var unifiedTriSectionPanel: some View {
        let trackedSteps = derivedSnapshot.trackedPlanSteps
        let activeSteps = trackedSteps.filter { !$0.isRemoved }
        let doneCount = activeSteps.filter(\.isDone).count
        let totalRounds = derivedSnapshot.sessionLedger.rounds.count
        let planRevisions = derivedSnapshot.planRevisions
        let previousDeliverables = derivedSnapshot.deliverableRevisions
        let visibleTrackedSteps = (isShowingAllPlanSteps || trackedSteps.count <= 8) ? trackedSteps : Array(trackedSteps.prefix(8))
        let hiddenPlanCount = max(trackedSteps.count - visibleTrackedSteps.count, 0)
        let isPreparing = !derivedSnapshot.isReady && (!messages.isEmpty || threadState?.isLoading == true)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader("01", "计划") {
                    if !activeSteps.isEmpty {
                        let roundPrefix = totalRounds > 1 ? "第 \(totalRounds) 轮 · " : ""
                        Text("\(roundPrefix)\(doneCount) / \(activeSteps.count) 完成")
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                if trackedSteps.isEmpty {
                    Text(isPreparing ? "正在整理任务计划…" : "等待拆解步骤")
                        .font(.footnote)
                        .foregroundStyle(LunaColors.secondaryText)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visibleTrackedSteps.enumerated()), id: \.element.id) { idx, step in
                            let isCurrent = isWorking && !step.isRemoved && !step.isDone && idx == doneCount
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: step.isRemoved ? "minus.circle" : (step.isDone ? "checkmark.circle.fill" : (isCurrent ? "circle.dashed" : "circle")))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(step.isRemoved ? LunaColors.tertiaryText : (step.isDone ? LunaColors.success : (isCurrent ? LunaColors.accent : LunaColors.tertiaryText)))
                                    .padding(.top, 1)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(LunaBoardInlineTextRenderer.formattedPlanStepText(index: idx + 1, title: step.title))
                                            .font(.subheadline.weight(step.isDone || step.isRemoved ? .regular : .medium))
                                            .foregroundStyle(step.isRemoved ? LunaColors.tertiaryText : (step.isDone ? LunaColors.secondaryText : LunaColors.primaryText))
                                            .strikethrough(step.isRemoved, color: LunaColors.tertiaryText)
                                            .tint(LunaColors.accent)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let kind = step.changeKind, kind != .statusChanged {
                                            planChangeBadge(kind)
                                        }
                                    }
                                    ForEach(Array(step.fullPreviousTitles.enumerated()), id: \.offset) { _, prev in
                                        Text("原：\(LunaBoardInlineTextRenderer.plainText(for: prev))")
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.tertiaryText)
                                            .strikethrough(true, color: LunaColors.tertiaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }.padding(.vertical, 9)
                            if idx < visibleTrackedSteps.count - 1 { Rectangle().fill(LunaColors.separator).frame(height: 0.5) }
                        }
                    }

                    if hiddenPlanCount > 0 || (isShowingAllPlanSteps && trackedSteps.count > 8) {
                        Button {
                            LunaHaptics.selection()
                            withAnimation(LunaMotion.snappy) { isShowingAllPlanSteps.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Text(hiddenPlanCount > 0 ? "展开全部 \(trackedSteps.count) 项计划（还有 \(hiddenPlanCount) 项）" : "收起较后计划")
                                    .font(.caption.weight(.semibold))
                                Image(systemName: hiddenPlanCount > 0 ? "chevron.down" : "chevron.up")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(LunaColors.accent)
                            .padding(.top, 2)
                        }.buttonStyle(.plain)
                    }

                    if !planRevisions.isEmpty {
                        Button {
                            LunaHaptics.selection()
                            withAnimation(LunaMotion.snappy) { isPlanRevisionsExpanded.toggle() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "clock.arrow.circlepath").font(.caption2.weight(.semibold))
                                Text(isPlanRevisionsExpanded ? "计划变更过程（\(planRevisions.count) 处）" : "展开计划变更过程（\(planRevisions.count) 处）")
                                    .font(.caption.weight(.semibold))
                                Image(systemName: isPlanRevisionsExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(LunaColors.secondaryText)
                            .padding(.top, 4)
                        }.buttonStyle(.plain)

                        if isPlanRevisionsExpanded {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(planRevisions) { rev in
                                    HStack(alignment: .top, spacing: 6) {
                                        planChangeBadge(rev.kind)
                                        Text(rev.summary)
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                        }
                    }
                }
            }.padding(16).lunaCardSurface(cornerRadius: 22)

            thinkingSectionCard

            VStack(alignment: .leading, spacing: 10) {
                sectionHeader("03", "交付成果") {
                    if let res = deliverableText, !res.isEmpty {
                        LunaCopyActionButton(
                            "复制成果",
                            copiedTitle: "已复制",
                            icon: "checkmark.seal.fill",
                            tint: LunaColors.success,
                            background: LunaColors.success.opacity(0.14),
                            strokeColor: LunaColors.success.opacity(0.30),
                            font: .system(size: 11, weight: .semibold),
                            payload: { LunaRichMessageView.simplifyLocalFileLinks(res) }
                        )
                    }
                }
                let media = deliverableMediaAttachments
                if !media.images.isEmpty {
                    LunaChatBubbleImagesView(images: media.images)
                        .padding(.top, 2)
                }
                if !media.files.isEmpty {
                    LunaChatBubbleFilesView(files: media.files)
                        .padding(.top, 2)
                }
                if let s = derivedSnapshot.structuredDeliverable {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5).fill(LunaColors.success).frame(width: 2.5)
                        Text(s.headline).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 2)
                    if !s.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(s.highlights.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(LunaColors.accent).frame(width: 5, height: 5).padding(.top, 6)
                                    Text(point).font(.subheadline).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(.top, 2)
                    }
                    if s.hasExpandableDetails {
                        Button { withAnimation(LunaMotion.snappy) { isDeliverableDetailExpanded.toggle() } } label: {
                            HStack(spacing: 4) {
                                Text(isDeliverableDetailExpanded ? "收起完整细节" : "查看完整细节").font(.caption.weight(.semibold))
                                Image(systemName: isDeliverableDetailExpanded ? "chevron.up" : "chevron.right").font(.caption2.weight(.semibold))
                            }.foregroundStyle(LunaColors.accent).padding(.vertical, 4)
                        }.buttonStyle(.plain)
                        if isDeliverableDetailExpanded {
                            LunaMarkdownView(text: s.fullCleanedMarkdown, isUser: false, isStreaming: false).equatable()
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                        }
                    }
                } else if media.images.isEmpty && media.files.isEmpty {
                    Text(isPreparing ? "正在整理交付成果…" : (isWorking ? "正在产出最终成果…" : "尚未产出结果摘要"))
                        .font(.footnote)
                        .foregroundStyle(LunaColors.secondaryText)
                }

                if !previousDeliverables.isEmpty {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(LunaMotion.snappy) { isDeliverableRevisionsExpanded.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "clock.arrow.circlepath").font(.caption2.weight(.semibold))
                            Text(isDeliverableRevisionsExpanded ? "收起之前版本" : "已修订 · 查看之前版本（\(previousDeliverables.count) 版）")
                                .font(.caption.weight(.semibold))
                            Image(systemName: isDeliverableRevisionsExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(.top, 4)
                    }.buttonStyle(.plain)

                    if isDeliverableRevisionsExpanded {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(previousDeliverables.reversed()) { rev in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(rev.versionNumber) 版")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                    Text(LunaBoardInlineTextRenderer.plainText(for: rev.content))
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                            }
                        }
                    }
                }
            }.padding(16).lunaCardSurface(cornerRadius: 22)

            if !derivedSnapshot.historicalRounds.isEmpty {
                historicalRoundsSection(rounds: derivedSnapshot.historicalRounds)
            }
        }
    }

    private func planChangeBadge(_ kind: LunaBoardPlanChangeKind) -> some View {
        let tint: Color = {
            switch kind {
            case .added: return LunaColors.success
            case .modified: return LunaColors.warning
            case .statusChanged: return LunaColors.accent
            case .removed: return LunaColors.tertiaryText
            }
        }()
        return Text(kind.badgeText)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func historicalRoundsSection(rounds: [LunaBoardTaskRoundRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                Text("历史任务记录")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text("保留 \(rounds.count) 轮")
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(rounds) { round in
                    let isExpanded = expandedHistoricalRoundIds.contains(round.id)
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            LunaHaptics.selection()
                            withAnimation(LunaMotion.snappy) {
                                if isExpanded { expandedHistoricalRoundIds.remove(round.id) }
                                else { expandedHistoricalRoundIds.insert(round.id) }
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 8) {
                                Text("第 \(round.roundNumber) 轮")
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(LunaColors.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(LunaColors.accent.opacity(0.12), in: Capsule())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(round.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .lineLimit(isExpanded ? nil : 1)
                                    let activePlans = round.activePlanSteps.count
                                    let thinkSteps = round.totalThinkingSteps
                                    Text("计划 \(round.donePlanCount)/\(activePlans) · 思考 \(thinkSteps) 步" + (round.planRevisions.isEmpty ? "" : " · \(round.planRevisions.count) 处改动"))
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 10) {
                                if let instr = round.userInstruction, !instr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("原文").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                                        Text(LunaBoardInlineTextRenderer.plainText(for: instr))
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.primaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                if !round.planSteps.isEmpty {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("计划").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                                        ForEach(Array(round.planSteps.enumerated()), id: \.element.id) { idx, step in
                                            HStack(alignment: .top, spacing: 6) {
                                                Image(systemName: step.isRemoved ? "minus.circle" : (step.isDone ? "checkmark.circle.fill" : "circle"))
                                                    .font(.caption)
                                                    .foregroundStyle(step.isRemoved ? LunaColors.tertiaryText : (step.isDone ? LunaColors.success : LunaColors.tertiaryText))
                                                    .padding(.top, 2)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 5) {
                                                        Text("\(idx + 1). \(LunaBoardInlineTextRenderer.plainText(for: step.title))")
                                                            .font(.caption)
                                                            .foregroundStyle(step.isRemoved ? LunaColors.tertiaryText : LunaColors.primaryText)
                                                            .strikethrough(step.isRemoved, color: LunaColors.tertiaryText)
                                                            .fixedSize(horizontal: false, vertical: true)
                                                        if let kind = step.changeKind, kind != .statusChanged {
                                                            planChangeBadge(kind)
                                                        }
                                                    }
                                                    ForEach(Array(step.fullPreviousTitles.enumerated()), id: \.offset) { _, prev in
                                                        Text("原：\(LunaBoardInlineTextRenderer.plainText(for: prev))")
                                                            .font(.caption2)
                                                            .foregroundStyle(LunaColors.tertiaryText)
                                                            .strikethrough(true, color: LunaColors.tertiaryText)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                if !round.planRevisions.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("计划变更过程（\(round.planRevisions.count) 处）")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(LunaColors.secondaryText)
                                        ForEach(round.planRevisions) { rev in
                                            HStack(alignment: .top, spacing: 6) {
                                                planChangeBadge(rev.kind)
                                                Text(rev.summary)
                                                    .font(.caption2)
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                }

                                if !round.thinkingEntries.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("思考与追踪（\(round.thinkingEntries.count) 条）")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(LunaColors.secondaryText)
                                        ForEach(round.thinkingEntries) { entry in
                                            HStack(alignment: .top, spacing: 6) {
                                                Image(systemName: entry.isFailed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(entry.isFailed ? LunaColors.danger : LunaColors.success)
                                                    .padding(.top, 2)
                                                Text(entry.title)
                                                    .font(.caption)
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                }

                                if let deliv = round.deliverableText, !deliv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("交付成果").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                                            Spacer()
                                            LunaCopyActionButton(
                                                "复制",
                                                copiedTitle: "已复制",
                                                icon: "doc.on.doc",
                                                tint: LunaColors.success,
                                                background: LunaColors.success.opacity(0.12),
                                                strokeColor: LunaColors.success.opacity(0.25),
                                                font: .system(size: 10.5, weight: .semibold),
                                                payload: { LunaRichMessageView.simplifyLocalFileLinks(deliv) }
                                            )
                                        }
                                        Text(LunaBoardInlineTextRenderer.plainText(for: deliv))
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.primaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(12)
                    .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                }
            }
        }
        .padding(16)
        .lunaCardSurface(cornerRadius: 22)
    }

    private var thinkingSectionCard: some View {
        let overview = thinkingOverview, entries = overview.entries, summary = overview.collapsedSummaryText
        let limit = isWorking ? 3 : 10
        let visible = (isShowingAllThinkingHistory || entries.count <= limit) ? entries : Array(entries.suffix(limit))
        let hidden = max(entries.count - visible.count, 0)

        return VStack(alignment: .leading, spacing: isThinkingSectionExpanded ? 10 : 0) {
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    hasUserToggledThinking = true; isThinkingSectionExpanded.toggle()
                    if !isThinkingSectionExpanded { isShowingAllThinkingHistory = false }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("02").font(.system(.footnote, design: .monospaced).weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text("思考与追踪").font((isThinkingSectionExpanded ? Font.headline : Font.subheadline).weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 8)
                    if isWorking {
                        HStack(spacing: 5) {
                            Circle().fill(LunaColors.accent).frame(width: 6, height: 6)
                            Text(summary.isEmpty ? "进行中" : "进行中 · \(summary)").font(.caption.weight(.medium)).foregroundStyle(LunaColors.accent).lineLimit(1)
                        }
                    } else {
                        Text(summary.isEmpty ? "暂无记录" : summary).font(.caption.weight(summary.isEmpty ? .regular : .medium))
                            .foregroundStyle(summary.isEmpty ? LunaColors.tertiaryText : LunaColors.secondaryText).lineLimit(1)
                    }
                    Image(systemName: isThinkingSectionExpanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(isThinkingSectionExpanded ? "收起思考与追踪" : "展开思考与追踪")

            if isThinkingSectionExpanded {
                if entries.isEmpty {
                    Text(isWorking ? "正在整理思路并准备下一步…" : "本次任务未记录详细步骤").font(.footnote).foregroundStyle(LunaColors.secondaryText).padding(.top, 2)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { idx, entry in
                            thinkingEntryRow(entry, isLatestActive: isWorking && idx == visible.count - 1)
                            if idx < visible.count - 1 { Rectangle().fill(LunaColors.separator.opacity(0.7)).frame(height: 0.5).padding(.leading, 22) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))

                    if hidden > 0 || (isShowingAllThinkingHistory && entries.count > limit) {
                        Button { LunaHaptics.selection(); withAnimation(LunaMotion.snappy) { isShowingAllThinkingHistory = hidden > 0 } } label: {
                            HStack(spacing: 4) {
                                Text(hidden > 0 ? "查看全部 \(entries.count) 条记录（还有 \(hidden) 条）" : (isWorking ? "仅看最新 3 条" : "收起较早记录")).font(.caption.weight(.semibold))
                                Image(systemName: hidden > 0 ? "chevron.down" : "chevron.up").font(.caption2.weight(.semibold))
                            }.foregroundStyle(hidden > 0 ? LunaColors.accent : LunaColors.secondaryText).padding(.top, 2)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, isThinkingSectionExpanded ? 16 : 12).lunaCardSurface(cornerRadius: isThinkingSectionExpanded ? 22 : 16)
    }

    @ViewBuilder
    private func thinkingEntryRow(_ entry: LunaBoardThinkingEntry, isLatestActive: Bool) -> some View {
        let expanded = expandedThinkingIds.contains(entry.id), canExpand = entry.hasExpandableContent
        VStack(alignment: .leading, spacing: 6) {
            let rowHeader = HStack(alignment: .top, spacing: 9) {
                Group {
                    if entry.isFailed { Image(systemName: "exclamationmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.danger) }
                    else if isLatestActive { Circle().fill(LunaColors.accent).frame(width: 8, height: 8).padding(2) }
                    else { Image(systemName: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.success) }
                }.padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.title).font(.footnote.weight(isLatestActive ? .semibold : .medium))
                            .foregroundStyle(entry.isFailed ? LunaColors.danger : LunaColors.primaryText).lineLimit(expanded ? nil : 2).multilineTextAlignment(.leading)
                        if entry.repeatCount > 1 {
                            Text("×\(entry.repeatCount)").font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 5).padding(.vertical, 1).background(LunaColors.secondaryBackground, in: Capsule())
                        }
                    }
                    if !expanded, let brief = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty, brief != entry.title {
                        Text(brief).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    if let d = entry.formattedDuration { Text(d).font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1) }
                    if canExpand { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText) }
                }.padding(.top, 2)
            }.contentShape(Rectangle())

            if canExpand {
                Button { withAnimation(.easeInOut(duration: 0.16)) { if expanded { expandedThinkingIds.remove(entry.id) } else { expandedThinkingIds.insert(entry.id) } } } label: { rowHeader }.buttonStyle(.plain)
            } else { rowHeader }

            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    if let d = entry.detail, !d.isEmpty, d != entry.title { Text(d).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                    if !entry.changedFiles.isEmpty { Text("涉及文件：" + entry.changedFiles.prefix(6).joined(separator: "、")).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                }.padding(.leading, 22)
            }
        }.padding(.vertical, 8)
    }

    // MARK: - 3. 关联子 Bot 协同条 & 4. 追加对话

    private func relatedSubBotsStrip(items: [LunaMausUnifiedBoardItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("关联子任务（\(items.count)）").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { sub in
                        if let subBot = sub.bot {
                            LunaBotJumpChip(target: .init(bot: subBot, threadId: sub.threadId, taskTitle: sub.title, isWorking: sub.isWorking, isPrimaryReturn: false, boardItem: sub)) { drilldownSubItem = sub }
                        }
                    }
                }
            }
        }
    }

    private var followUpConversationHeader: some View {
        HStack {
            Label("追加对话（\(followUpMessages.count)）", systemImage: "bubble.left.and.bubble.right.fill").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText); Spacer()
            if isThinkingSectionExpanded && followUpMessages.count > 2 {
                Button("收起执行记录") { withAnimation(.easeInOut(duration: 0.2)) { hasUserToggledThinking = true; isThinkingSectionExpanded = false } }
                    .font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
            }
        }.padding(.top, 2)
    }

    private func chatBubbleRow(_ msg: LunaMausMessage, attachedWidgets: [LunaMausMessage] = [], attachedMediaMessages: [LunaMausMessage] = [], showFallbackConfirmBar: Bool = false) -> some View {
        let isStreaming = msg.id.hasPrefix("stream-") || (isWorking && !msg.isUser && msg.id == messages.last?.id)
        let baseExtracted = LunaMessageAttachmentsExtractor.extract(from: msg)
        let extracted: (cleanText: String, images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) = {
            guard !attachedMediaMessages.isEmpty else { return baseExtracted }
            var images: [LunaChatAttachmentItem] = []
            var files: [LunaChatAttachmentItem] = []
            var seen = Set<String>()
            func append(_ item: LunaChatAttachmentItem) {
                let dk = "\(item.isImage ? "img" : "file"):\(item.cacheKey.lowercased())"
                guard seen.insert(dk).inserted else { return }
                if item.isImage { images.append(item) } else { files.append(item) }
            }
            for mediaMsg in attachedMediaMessages {
                let mExt = LunaMessageAttachmentsExtractor.extract(from: mediaMsg)
                mExt.images.forEach(append)
                mExt.files.forEach(append)
            }
            baseExtracted.images.forEach(append)
            baseExtracted.files.forEach(append)
            return (baseExtracted.cleanText, images, files)
        }()
        let allowEnglish = derivedSnapshot.allowEnglishByMessageId[msg.id] ?? false
        let renderedText = msg.isUser ? extracted.cleanText : LunaWorkNoiseFilter.cleanAssistantDisplayText(extracted.cleanText, isStreaming: isStreaming, allowPureEnglish: allowEnglish)
        let jumpTargets = LunaBotLinkResolver.resolveMessageTargets(message: msg, cleanText: renderedText, digest: msg.turnId.flatMap { maus.digestsByTurnId[$0] }, currentBotId: bot?.id ?? "", currentThreadId: threadId ?? "", in: maus)
        let hasBody = msg.isWidget || !attachedWidgets.isEmpty || !renderedText.isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty || !jumpTargets.isEmpty
        let mdSplit: (markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) = msg.isUser
            ? ([], extracted.files)
            : LunaMarkdownLinkExtractor.extract(fromText: renderedText, files: extracted.files)
        let widgetSummaryText = (msg.widget ?? attachedWidgets.first?.widget)?.root?.firstReadableText
        let shareableText = LunaMessageShareableContentBuilder.build(
            renderedText: renderedText,
            images: extracted.images,
            markdownDocs: mdSplit.markdownDocs,
            files: mdSplit.otherFiles,
            widgetSummary: widgetSummaryText
        )
        let actionText = shareableText.isEmpty ? (msg.isWidget ? "[交互卡片]" : "") : shareableText
        let senderLabel = msg.isUser ? "我" : (bot?.name ?? "助手")

        return Group {
            if msg.isWidget, let targetBot = bot {
                VStack(alignment: .leading, spacing: 5) {
                    LunaWidgetCardView(message: msg, bot: targetBot, threadId: threadId ?? targetBot.activeThreadId)
                    HStack(alignment: .center, spacing: 8) {
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.75))
                        if !actionText.isEmpty {
                            LunaMessageQuickQuoteButton(isQuoted: pendingQuote?.messageId == msg.id) {
                                if let draft = LunaChatQuoteDraft.make(messageId: msg.id, senderLabel: senderLabel, rawText: actionText, maxQuoteChars: 360) {
                                    withAnimation(LunaMotion.snappy) { pendingQuote = draft }
                                    composerFocusRequestToken &+= 1
                                }
                            }
                            LunaMessageQuickCopyButton(textToCopy: actionText)
                        }
                    }
                    .padding(.leading, 4)
                }
            } else if hasBody {
                let segments = renderedText.isEmpty ? [] : LunaMarkdownView.parseSegments(renderedText, isStreaming: isStreaming)
                VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                    if !extracted.images.isEmpty { HStack { if msg.isUser { Spacer(minLength: 36) }; LunaChatBubbleImagesView(images: extracted.images) } }
                    if !mdSplit.otherFiles.isEmpty { HStack { if msg.isUser { Spacer(minLength: 36) }; LunaChatBubbleFilesView(files: mdSplit.otherFiles).equatable() } }
                    ForEach(segments) { seg in
                        switch seg {
                        case .text(_, let blocks):
                            HStack(alignment: .top, spacing: 8) {
                                if msg.isUser { Spacer(minLength: 36) }
                                let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                                LunaMarkdownView(blocks: blocks, isUser: msg.isUser, isStreaming: isStreaming)
                                    .padding(.horizontal, 12).padding(.vertical, 9)
                                    .background(msg.isUser ? LunaColors.surfaceSecondary : LunaColors.surfacePrimary, in: shape)
                                    .overlay(shape.strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                                    .contextMenu {
                                        LunaMessageContextMenuContent(
                                            messageId: msg.id,
                                            senderLabel: msg.isUser ? "我" : (bot?.name ?? "助手"),
                                            text: renderedText,
                                            onQuickQuote: { draft in
                                                withAnimation(LunaMotion.snappy) { pendingQuote = draft }
                                            },
                                            onOpenQuotePicker: { target in
                                                quoteSelectionTarget = target
                                            },
                                            onCopyAll: {
                                                LunaClipboard.copy(renderedText)
                                                LunaHaptics.light()
                                                showContextToast(.init(message: "已复制内容", isError: false))
                                            }
                                        )
                                    }
                                if !msg.isUser { Spacer(minLength: 20) }
                            }
                        case .visual(_, let block):
                            LunaMarkdownView(blocks: [block], isUser: false, isStreaming: isStreaming).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !mdSplit.markdownDocs.isEmpty {
                        LunaInlineMarkdownPreviewStrip(documents: mdSplit.markdownDocs, isStreamingParent: isStreaming)
                            .equatable()
                            .padding(.top, 2)
                    }
                    if !jumpTargets.isEmpty { LunaBotJumpChipsRow(targets: jumpTargets) { handleJump(to: $0) }.padding(.top, 2) }
                    if !attachedWidgets.isEmpty, let targetBot = bot {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(attachedWidgets) { widgetMsg in
                                LunaWidgetCardView(message: widgetMsg, bot: targetBot, threadId: threadId ?? targetBot.activeThreadId)
                                    .id(LunaInlineWidgetLayout.widgetAnchorId(for: widgetMsg.id))
                            }
                        }
                        .padding(.top, 2)
                    }
                    if showFallbackConfirmBar, bot != nil {
                        LunaQuickConfirmFallbackBar(
                            isDisabled: threadState?.isSending == true,
                            sourceText: msg.displayText,
                            onApproveContinue: {
                                sendQuickConfirmReply("没问题，继续", dismissing: msg.id)
                            },
                            onDefer: {
                                sendQuickConfirmReply("暂缓", dismissing: msg.id)
                            },
                            onFocusSupplement: {
                                threadState?.dismissFallbackConfirm(messageId: msg.id)
                                composerFocusRequestToken &+= 1
                            },
                            onSendCustomReply: { reply in
                                sendQuickConfirmReply(reply, dismissing: msg.id)
                            }
                        )
                        .padding(.top, 2)
                    }
                    if !isStreaming, !actionText.isEmpty {
                        HStack(alignment: .center, spacing: 8) {
                            if msg.isUser { Spacer(minLength: 12) }
                            Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(LunaColors.tertiaryText)
                            LunaMessageQuickQuoteButton(isQuoted: pendingQuote?.messageId == msg.id) {
                                if let draft = LunaChatQuoteDraft.make(messageId: msg.id, senderLabel: senderLabel, rawText: actionText, maxQuoteChars: 360) {
                                    withAnimation(LunaMotion.snappy) { pendingQuote = draft }
                                    composerFocusRequestToken &+= 1
                                }
                            }
                            LunaMessageQuickCopyButton(textToCopy: actionText)
                        }
                        .frame(maxWidth: .infinity, alignment: msg.isUser ? .trailing : .leading)
                    }
                }
            }
        }
    }
}

private struct BoardDetailScrollMetrics: Equatable {
    let offsetY: CGFloat
    let distanceFromBottom: CGFloat
}

private struct BoardDetailScrollFocusModifier: ViewModifier {
    @Binding var focusState: LunaChatScrollFocusState
    @Binding var isUserScrolling: Bool
    @Binding var lastDistanceFromBottom: CGFloat
    let programmaticScrollUntil: Date
    let onReattachedToBottom: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .onScrollPhaseChange { _, newPhase in
                    let active = (newPhase == .tracking || newPhase == .interacting || newPhase == .decelerating)
                    isUserScrolling = active
                    if newPhase == .idle, Date() >= programmaticScrollUntil {
                        let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                            current: focusState,
                            distanceFromBottom: lastDistanceFromBottom,
                            upwardDelta: 0,
                            isUserInteracting: false,
                            isSettled: true
                        )
                        if next != focusState {
                            focusState = next
                            if next == .followingBottom {
                                onReattachedToBottom()
                            }
                        }
                    }
                }
                .onScrollGeometryChange(for: BoardDetailScrollMetrics.self) { geo in
                    let distance = LunaChatCollectionAnchorPolicy.distanceFromBottom(
                        contentHeight: geo.contentSize.height,
                        contentOffsetY: geo.contentOffset.y,
                        viewportHeight: geo.containerSize.height,
                        bottomInset: geo.contentInsets.bottom
                    )
                    return BoardDetailScrollMetrics(
                        offsetY: geo.contentOffset.y,
                        distanceFromBottom: distance
                    )
                } action: { old, new in
                    lastDistanceFromBottom = new.distanceFromBottom
                    guard Date() >= programmaticScrollUntil else { return }
                    // 仅内容/容器高度变化（图片异步撑高、流式吐字）而视口未滚动时，不误判为用户上滑脱锁
                    if !isUserScrolling && abs(new.offsetY - old.offsetY) < 0.5 { return }
                    let upwardDelta = max(0, old.offsetY - new.offsetY)
                    let effectiveUserScrolling = isUserScrolling || upwardDelta > LunaChatCollectionAnchorPolicy.leaveBottomUpwardDelta
                    let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                        current: focusState,
                        distanceFromBottom: new.distanceFromBottom,
                        upwardDelta: upwardDelta,
                        isUserInteracting: effectiveUserScrolling,
                        isSettled: !effectiveUserScrolling
                    )
                    if next != focusState {
                        focusState = next
                        if next == .followingBottom {
                            onReattachedToBottom()
                        }
                    }
                }
        } else {
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            // 手指向下拉（页面往上翻读历史）时立即锁死阅读态
                            if value.translation.height > LunaChatCollectionAnchorPolicy.leaveBottomUpwardDelta {
                                focusState = .readingHistory
                            }
                        }
                )
        }
    }
}
