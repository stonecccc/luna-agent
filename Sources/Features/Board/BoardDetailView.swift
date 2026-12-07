import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct LunaMausBoardTaskDetailView: View {
    let item: LunaMausUnifiedBoardItem
    private var maus = LunaMausBotStore.shared

    @State private var currentColumn: LunaMausBoardColumn
    @State private var isInstructionsExpanded = false
    @State private var isThinkingSectionExpanded: Bool
    @State private var hasUserToggledThinking = false
    @State private var isShowingAllThinkingHistory = false
    @State private var isDeliverableDetailExpanded = false
    @State private var expandedThinkingIds: Set<String> = []
    @State private var copiedDeliverable = false
    @State private var sendErrorNotice: String? = nil
    @State private var contextToast: LunaContextActionFeedback? = nil
    @State private var contextToastDismissTask: Task<Void, Never>? = nil
    @State private var scrollRequestToken = 0
    @State private var drilldownSubItem: LunaMausUnifiedBoardItem?
    @State private var workingStartedAt: Date? = nil
    @State private var showQuickModelPicker = false
    @State private var showModelEditor = false
    @State private var pendingQuote: LunaChatQuoteDraft? = nil
    @State private var quoteSelectionTarget: LunaQuoteSelectionTarget? = nil
    @State private var composerFocusRequestToken = 0

    init(item: LunaMausUnifiedBoardItem) {
        self.item = item
        self._currentColumn = State(initialValue: item.column)
        self._isThinkingSectionExpanded = State(initialValue: item.isWorking)
    }

    private var bot: LunaMausBot? { item.bot.map { b in maus.bots.first { $0.id == b.id } ?? b } }
    private var threadId: String? { (item.threadId?.isEmpty == false ? item.threadId : nil) ?? bot?.activeThreadId }
    private var threadState: LunaMausThreadState? { threadId.flatMap { $0.isEmpty ? nil : maus.threadState(for: $0) } }
    private var messages: [LunaMausMessage] { threadState?.messages ?? [] }
    private var visibleMessages: [LunaMausMessage] { threadState?.chatDisplayMessages ?? threadState?.visibleWorkMessages ?? [] }
    private var boardSummary: LunaMausBoardSummary? { threadState?.boardSummary }
    private var job: LunaMausJobSnapshot? { threadState?.job }
    private var customCard: LunaMausBoardCard? { if case .customCard(let c) = item.source { return c }; return nil }
    private var matchedTask: LunaMausTask? { threadId.flatMap { tid in bot?.tasks?.first { $0.threadId == tid } } }

    private var followUpMessages: [LunaMausMessage] {
        guard let first = visibleMessages.firstIndex(where: { $0.isUser }) else { return [] }
        let after = visibleMessages.index(after: first)
        guard after < visibleMessages.endIndex, let second = visibleMessages[after...].firstIndex(where: { $0.isUser }) else { return [] }
        return Array(visibleMessages[second...])
    }

    private var taskInstructions: (userInstruction: String?, delegatedInstruction: String?) {
        LunaWorkNoiseFilter.extractInstructions(summary: boardSummary, task: matchedTask, messages: messages)
    }

    private var isWorking: Bool {
        if let tid = threadId, !tid.isEmpty {
            return maus.isTaskThreadWorking(matchedTask, threadId: tid, in: bot)
        }
        return false
    }

    private var contextDisplayState: LunaContextDisplayState { LunaContextDisplayState.resolve(task: matchedTask, messages: messages) }
    private var progressSnapshot: LunaChatProgressSnapshot {
        LunaChatProgressSnapshot.build(botName: bot?.name ?? "助手", isBusy: isWorking, job: job, summary: boardSummary, task: matchedTask, column: currentColumn, messages: messages, startedAt: workingStartedAt)
    }
    private var planSteps: [LunaBoardPlanStep] { Self.extractPlanSteps(summary: boardSummary, card: customCard, task: matchedTask, messages: messages, fallbackTitle: item.title, isDoneColumn: currentColumn == .done) }
    private var thinkingOverview: LunaBoardThinkingOverview { Self.extractThinkingOverview(summary: boardSummary, card: customCard, task: matchedTask, messages: messages, digests: maus.digestsByTurnId) }
    private var deliverableText: String? { Self.extractDeliverableText(summary: boardSummary, card: customCard, task: matchedTask, messages: messages) }
    private var parentMainTarget: LunaBotJumpTarget? { LunaBotLinkResolver.resolveParentMainTarget(currentBot: bot, currentThreadId: threadId, task: matchedTask, card: customCard, in: maus) }

    private var latestInteractionEvaluation: LunaLatestRoundInteractionResolver.Evaluation {
        let serverClaims = job?.isAwaitingUserConfirmation == true || matchedTask?.isAwaitingUserConfirmation == true
        let doneCount = planSteps.filter(\.isDone).count
        return LunaLatestRoundInteractionResolver.evaluate(
            messages: messages,
            serverClaimsAwaitingUser: serverClaims,
            isArchivedOrClosed: matchedTask?.isArchivedOrClosed == true,
            isBusy: isWorking,
            doneSteps: doneCount,
            totalSteps: planSteps.count,
            isDoneColumn: currentColumn == .done
        )
    }

    private var latestRoundWidgetMessages: [LunaMausMessage] {
        let ids = Set(latestInteractionEvaluation.latestRoundWidgetIds)
        guard !ids.isEmpty else { return [] }
        return messages.filter { ids.contains($0.id) }
    }

    private var activePendingWidgetIdSet: Set<String> {
        Set(latestInteractionEvaluation.activePendingWidgetIds)
    }

    private func resolveFallbackConfirmResolution() -> LunaQuickConfirmFallbackResolver.Resolution {
        let latch = threadState?.fallbackConfirmLatch ?? .init()
        guard latestRoundWidgetMessages.isEmpty else {
            return .init(activeMessageId: nil, nextLatch: latch)
        }
        let arranged = LunaInlineWidgetLayout.arrange(visibleMessages)
        let snapshots: [LunaQuickConfirmRowSnapshot] = arranged.map { row in
            let msg = row.message
            let isStream = msg.id.hasPrefix("stream-")
            let hasAttachedWidget = !row.attachedWidgets.isEmpty
            if msg.isUser || msg.isWidget || msg.isCompaction {
                return LunaQuickConfirmRowSnapshot(
                    id: msg.id,
                    isUser: msg.isUser,
                    isWidget: msg.isWidget,
                    isCompaction: msg.isCompaction,
                    isStreamingPlaceholder: isStream,
                    hasVisibleContent: msg.hasVisibleContent || hasAttachedWidget,
                    renderedText: "",
                    hasImagePreview: false,
                    hasAttachedWidget: hasAttachedWidget
                )
            }
            let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
            let cleaned = LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(
                extracted.cleanText,
                isStreaming: isStream,
                allowPureEnglish: false
            )
            let renderedText = cleaned.0
            let hasVisible = hasAttachedWidget || !renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty
            return LunaQuickConfirmRowSnapshot(
                id: msg.id,
                isUser: false,
                isWidget: false,
                isCompaction: false,
                isStreamingPlaceholder: isStream,
                hasVisibleContent: hasVisible,
                renderedText: renderedText,
                hasImagePreview: !extracted.images.isEmpty,
                hasAttachedWidget: hasAttachedWidget
            )
        }
        let base = LunaQuickConfirmFallbackResolver.resolve(rows: snapshots, latch: latch)
        if base.activeMessageId != nil {
            return base
        }
        // 若任务明确处于「等待回复」且服务端未下发交互卡片，为最新已完成助手消息兜底提供一键确认胶囊
        if progressSnapshot.state == .blocked,
           let latestAssistant = snapshots.last(where: { !$0.isUser && !$0.isWidget && !$0.isCompaction && !$0.isStreamingPlaceholder && $0.hasVisibleContent }),
           !base.nextLatch.dismissedMessageIds.contains(latestAssistant.id) {
            var nextLatch = base.nextLatch
            nextLatch.latchedMessageId = latestAssistant.id
            return .init(activeMessageId: latestAssistant.id, nextLatch: nextLatch)
        }
        return base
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
        ScrollViewReader { proxy in
            ScrollView {
                detailScrollContent
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .lunaReadableWidth(960)
            }
            .background(LunaColors.background)
            .refreshable { await refreshAll() }
            .onChange(of: messages.count) { _, _ in
                let res = resolveFallbackConfirmResolution()
                threadState?.syncFallbackConfirmLatch(res.nextLatch)
            }
            .onChange(of: followUpMessages.count) { _, c in if c > 0 { scrollToBottom(proxy) } }
            .onChange(of: scrollRequestToken) { _, _ in scrollToBottom(proxy) }
            .onChange(of: isWorking) { _, busy in
                workingStartedAt = busy ? (workingStartedAt ?? Date()) : nil
                if !hasUserToggledThinking { withAnimation(LunaMotion.snappy) { isThinkingSectionExpanded = busy; isShowingAllThinkingHistory = false } }
                if busy { scrollToBottom(proxy) }
            }
            .onAppear { if isWorking && workingStartedAt == nil { workingStartedAt = Date() } }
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
                LunaConnectionStatusLight()
                Button { Task { await refreshAll() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新任务与会话")
            }
        }
        .task(id: threadId ?? item.id) {
            if let tid = threadId, !tid.isEmpty { maus.setActiveThreadForLiveUpdates(tid) }
            await refreshAll()
        }
        .onDisappear {
            contextToastDismissTask?.cancel()
            if let tid = threadId, !tid.isEmpty { maus.clearActiveThreadForLiveUpdates(ifMatching: tid) }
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

    private func refreshAll() async {
        guard let tid = threadId, !tid.isEmpty else { await maus.refreshBots(); return }
        async let b: Void = maus.refreshBots(); async let m: Void = maus.loadMessages(threadId: tid, limit: 200, bypassCoalesce: true); async let j: Void = maus.loadJob(threadId: tid)
        _ = await (b, m, j)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(isWorking ? "board-chat-working" : "board-chat-bottom", anchor: .bottom) }
    }

    private var detailScrollContent: some View {
        let latestWidgets = latestRoundWidgetMessages
        let latestWidgetIds = Set(latestWidgets.map(\.id))
        let activeFallbackId = resolveFallbackConfirmResolution().activeMessageId
        let followUpRows = LunaInlineWidgetLayout.arrange(followUpMessages)
        let fallbackRenderedInFollowUps = activeFallbackId != nil && followUpRows.contains(where: { $0.message.id == activeFallbackId })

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
            if !relatedSubBotItems.isEmpty {
                relatedSubBotsStrip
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
                                    Text("模型: \(bot.modelDisplayText)").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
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
                                .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(isWorking ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
                            if let delegator = matchedTask?.delegatedByName, !delegator.isEmpty {
                                Text("· 来自 \(delegator)").font(.system(size: 11)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1)
                            }
                        }
                        Text(isWorking && !progressSnapshot.focusDetailText.isEmpty ? progressSnapshot.focusDetailText : item.title)
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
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
            Text(text).font(.caption).foregroundStyle(bodyColor).lineLimit(isInstructionsExpanded ? nil : 3).fixedSize(horizontal: false, vertical: true)
        }.padding(.leading, 8).overlay(alignment: .leading) { Capsule().fill(barColor).frame(width: 2.5) }
    }

    private var instructionQuotesCard: some View {
        let userText = taskInstructions.userInstruction, delegatedText = taskInstructions.delegatedInstruction
        let delegator = matchedTask?.delegatedByName?.isEmpty == false ? matchedTask!.delegatedByName! : "主 Bot"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "quote.opening").font(.caption.weight(.bold)).foregroundStyle(LunaColors.accent)
                Text("任务指令").font(.caption.weight(.bold)).foregroundStyle(LunaColors.primaryText); Spacer()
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
                    isHighlighted: activePendingWidgetIdSet.contains(widgetMsg.id)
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
            Text(idx).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(LunaColors.accent)
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(LunaColors.primaryText); Spacer(); trailing()
        }
    }

    /// 提取交付成果中的 attach_file 图片与文件附件（确保看板详情页 03 交付成果直接展示图片，不被吞掉）
    private var deliverableMediaAttachments: (images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
        let assistantMsgs = visibleMessages.filter { !$0.isUser && !$0.isCompaction }
        guard !assistantMsgs.isEmpty else { return ([], []) }
        let latestTurnId = assistantMsgs.last(where: { $0.effectiveTurnId != nil })?.effectiveTurnId
        var images: [LunaChatAttachmentItem] = []
        var files: [LunaChatAttachmentItem] = []
        var seen = Set<String>()
        func collect(from list: [LunaMausMessage]) {
            for msg in list {
                let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
                for img in ext.images {
                    if seen.insert("img:\(img.cacheKey.lowercased())").inserted { images.append(img) }
                }
                for file in ext.files {
                    if seen.insert("file:\(file.cacheKey.lowercased())").inserted { files.append(file) }
                }
            }
        }
        if let latestTurnId {
            collect(from: assistantMsgs.filter { $0.effectiveTurnId == latestTurnId })
        }
        if images.isEmpty && files.isEmpty {
            let followUpIds = Set(followUpMessages.map(\.id))
            let primaryAssistant = assistantMsgs.filter { !followUpIds.contains($0.id) }
            collect(from: primaryAssistant.isEmpty ? assistantMsgs : primaryAssistant)
        }
        return (images, files)
    }

    private var unifiedTriSectionPanel: some View {
        let doneCount = planSteps.filter(\.isDone).count
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader("01", "计划") {
                    if !planSteps.isEmpty { Text("\(doneCount) / \(planSteps.count) 完成").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.secondaryText) }
                }
                if planSteps.isEmpty { Text("等待拆解步骤").font(.footnote).foregroundStyle(LunaColors.secondaryText) }
                else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(planSteps.prefix(8).enumerated()), id: \.element.id) { idx, step in
                            let isCurrent = isWorking && idx == doneCount
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: step.isDone ? "checkmark.circle.fill" : (isCurrent ? "circle.dashed" : "circle"))
                                    .font(.system(size: 15, weight: .medium)).foregroundStyle(step.isDone ? LunaColors.success : (isCurrent ? LunaColors.accent : LunaColors.tertiaryText)).padding(.top, 1)
                                Text(String(format: "%02d. %@", idx + 1, step.title))
                                    .font(.system(size: 14, weight: step.isDone ? .regular : .medium))
                                    .foregroundStyle(step.isDone ? LunaColors.secondaryText : LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                            }.padding(.vertical, 9)
                            if idx < min(planSteps.count, 8) - 1 { Rectangle().fill(LunaColors.separator).frame(height: 0.5) }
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
                if let res = deliverableText, !res.isEmpty {
                    let s = LunaStructuredDeliverable.parse(from: res)
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5).fill(LunaColors.success).frame(width: 2.5)
                        Text(s.headline).font(.system(size: 15, weight: .semibold)).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 2)
                    if !s.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(s.highlights.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(LunaColors.accent).frame(width: 5, height: 5).padding(.top, 6)
                                    Text(point).font(.system(size: 14)).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(.top, 2)
                    }
                    if s.hasExpandableDetails {
                        Button { withAnimation(LunaMotion.snappy) { isDeliverableDetailExpanded.toggle() } } label: {
                            HStack(spacing: 4) {
                                Text(isDeliverableDetailExpanded ? "收起完整细节" : "查看完整细节").font(.caption.weight(.semibold))
                                Image(systemName: isDeliverableDetailExpanded ? "chevron.up" : "chevron.right").font(.system(size: 10, weight: .semibold))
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
                    Text(isWorking ? "正在产出最终成果…" : "尚未产出结果摘要").font(.footnote).foregroundStyle(LunaColors.secondaryText)
                }
            }.padding(16).lunaCardSurface(cornerRadius: 22)
        }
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
                    Text("02").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(LunaColors.accent)
                    Text("思考与追踪").font(.system(size: isThinkingSectionExpanded ? 16 : 14.5, weight: .semibold)).foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 8)
                    if isWorking {
                        HStack(spacing: 5) {
                            Circle().fill(LunaColors.accent).frame(width: 6, height: 6)
                            Text(summary.isEmpty ? "进行中" : "进行中 · \(summary)").font(.system(size: 12, weight: .medium)).foregroundStyle(LunaColors.accent).lineLimit(1)
                        }
                    } else {
                        Text(summary.isEmpty ? "暂无记录" : summary).font(.system(size: 12, weight: summary.isEmpty ? .regular : .medium))
                            .foregroundStyle(summary.isEmpty ? LunaColors.tertiaryText : LunaColors.secondaryText).lineLimit(1)
                    }
                    Image(systemName: isThinkingSectionExpanded ? "chevron.up" : "chevron.down").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(LunaColors.secondaryText)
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
                                Image(systemName: hidden > 0 ? "chevron.down" : "chevron.up").font(.system(size: 9.5, weight: .semibold))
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
                    if entry.isFailed { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LunaColors.danger) }
                    else if isLatestActive { Circle().fill(LunaColors.accent).frame(width: 8, height: 8).padding(2) }
                    else { Image(systemName: "checkmark.circle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LunaColors.success) }
                }.padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.title).font(.system(size: 13.5, weight: isLatestActive ? .semibold : .medium))
                            .foregroundStyle(entry.isFailed ? LunaColors.danger : LunaColors.primaryText).lineLimit(expanded ? nil : 2).multilineTextAlignment(.leading)
                        if entry.repeatCount > 1 {
                            Text("×\(entry.repeatCount)").font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 5).padding(.vertical, 1).background(LunaColors.secondaryBackground, in: Capsule())
                        }
                    }
                    if !expanded, let brief = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty, brief != entry.title {
                        Text(brief).font(.system(size: 12)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    if let d = entry.formattedDuration { Text(d).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.tertiaryText).lineLimit(1) }
                    if canExpand { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText) }
                }.padding(.top, 2)
            }.contentShape(Rectangle())

            if canExpand {
                Button { withAnimation(.easeInOut(duration: 0.16)) { if expanded { expandedThinkingIds.remove(entry.id) } else { expandedThinkingIds.insert(entry.id) } } } label: { rowHeader }.buttonStyle(.plain)
            } else { rowHeader }

            if expanded {
                VStack(alignment: .leading, spacing: 5) {
                    if let d = entry.detail, !d.isEmpty, d != entry.title { Text(d).font(.system(size: 12.5)).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                    if !entry.changedFiles.isEmpty { Text("涉及文件：" + entry.changedFiles.prefix(6).joined(separator: "、")).font(.system(size: 11.5)).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true) }
                }.padding(.leading, 22)
            }
        }.padding(.vertical, 8)
    }

    // MARK: - 3. 关联子 Bot 协同条 & 4. 追加对话

    private var relatedSubBotsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("关联子任务（\(relatedSubBotItems.count)）").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(relatedSubBotItems) { sub in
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
        let allowEnglish: Bool = {
            guard let idx = followUpMessages.firstIndex(where: { $0.id == msg.id }), let prev = followUpMessages[..<idx].last(where: { $0.isUser }) else { return false }
            let c = LunaWorkNoiseFilter.scriptCounts(prev.displayText); return c.asciiLetters > 0 && c.cjk == 0
        }()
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
                    if !mdSplit.otherFiles.isEmpty { HStack { if msg.isUser { Spacer(minLength: 36) }; LunaChatBubbleFilesView(files: mdSplit.otherFiles) } }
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
                                .font(.system(size: 11, design: .monospaced))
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
