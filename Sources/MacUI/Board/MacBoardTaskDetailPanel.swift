#if os(macOS)
import SwiftUI

// MARK: - Mac 端右侧结构化任务详情面板（与标准聊天会话彻底区隔）

struct MacBoardTaskDetailPanel: View {
    let item: LunaMausUnifiedBoardItem
    var backBreadcrumbTitle: String? = nil
    var onBackBreadcrumb: (() -> Void)? = nil
    let onClose: () -> Void
    let onOpenInStandardChat: (LunaMausBot, String?) -> Void
    let onSendToWhiteboard: (LunaMausUnifiedBoardItem) -> Void
    let onDeleteOrHide: (LunaMausUnifiedBoardItem) -> Void
    let onDrilldownItem: (LunaMausUnifiedBoardItem) -> Void

    private var maus = LunaMausBotStore.shared
    private var router = AppRouter.shared
    private var receiptStore = LunaWidgetLocalReceiptStore.shared
    @Environment(\.colorScheme) private var scheme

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
    @State private var sendErrorNotice: String? = nil
    @State private var lastFailedFollowUpText: String? = nil
    @State private var contextToast: LunaToastItem? = nil
    @State private var workingStartedAt: Date? = nil
    @State private var showQuickModelPicker = false
    @State private var showModelEditor = false
    @State private var followUpDraft = ""
    @FocusState private var isFollowUpFocused: Bool
    @State private var derivedSnapshot: LunaBoardDetailDerivedSnapshot
    @State private var handoffToken = UUID()

    init(
        item: LunaMausUnifiedBoardItem,
        backBreadcrumbTitle: String? = nil,
        onBackBreadcrumb: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        onOpenInStandardChat: @escaping (LunaMausBot, String?) -> Void,
        onSendToWhiteboard: @escaping (LunaMausUnifiedBoardItem) -> Void,
        onDeleteOrHide: @escaping (LunaMausUnifiedBoardItem) -> Void,
        onDrilldownItem: @escaping (LunaMausUnifiedBoardItem) -> Void
    ) {
        self.item = item
        self.backBreadcrumbTitle = backBreadcrumbTitle
        self.onBackBreadcrumb = onBackBreadcrumb
        self.onClose = onClose
        self.onOpenInStandardChat = onOpenInStandardChat
        self.onSendToWhiteboard = onSendToWhiteboard
        self.onDeleteOrHide = onDeleteOrHide
        self.onDrilldownItem = onDrilldownItem
        self._currentColumn = State(initialValue: item.column)
        self._isThinkingSectionExpanded = State(initialValue: true)
        self._derivedSnapshot = State(initialValue: .placeholder(isWorking: item.isWorking, column: item.column, title: item.title))
    }

    private var bot: LunaMausBot? {
        item.bot.map { b in maus.bots.first { $0.id == b.id } ?? b }
    }

    private var threadId: String? {
        (item.threadId?.isEmpty == false ? item.threadId : nil) ?? bot?.activeThreadId
    }

    private var threadState: LunaMausThreadState? {
        threadId.flatMap { $0.isEmpty ? nil : maus.threadState(for: $0) }
    }

    private var messages: [LunaMausMessage] { threadState?.messages ?? [] }
    private var visibleMessages: [LunaMausMessage] { threadState?.chatDisplayMessages ?? threadState?.visibleWorkMessages ?? [] }
    private var boardSummary: LunaMausBoardSummary? { threadState?.boardSummary }
    private var job: LunaMausJobSnapshot? { threadState?.job }
    private var matchedTask: LunaMausTask? { threadId.flatMap { tid in bot?.tasks?.first { $0.threadId == tid } } }

    private var customCard: LunaMausBoardCard? {
        if case .customCard(let c) = item.source {
            return maus.boardCards.first { $0.id == c.id } ?? c
        }
        return nil
    }

    private var isWorking: Bool {
        if let tid = threadId, !tid.isEmpty {
            return maus.isTaskThreadWorking(matchedTask, threadId: tid, in: bot)
        }
        return false
    }

    private var progressSnapshot: LunaChatProgressSnapshot { derivedSnapshot.progressSnapshot }
    private var planSteps: [LunaBoardPlanStep] { derivedSnapshot.planSteps }
    private var thinkingOverview: LunaBoardThinkingOverview { derivedSnapshot.thinkingOverview }
    private var deliverableText: String? { derivedSnapshot.deliverableText }
    private var followUpRows: [LunaInlineWidgetRow] { derivedSnapshot.followUpRows }
    private var taskInstructions: (userInstruction: String?, delegatedInstruction: String?) { derivedSnapshot.taskInstructions }

    private var latestRoundWidgetMessages: [LunaMausMessage] {
        let ids = Set(derivedSnapshot.latestRoundWidgetIds)
        guard !ids.isEmpty else { return [] }
        return messages.filter { ids.contains($0.id) }
    }

    private var activePendingWidgetIdSet: Set<String> {
        derivedSnapshot.activePendingWidgetIdSet
    }

    private var relatedSubBotItems: [LunaMausUnifiedBoardItem] {
        guard let tid = threadId else { return [] }
        return maus.boardItems(includePrimaryBot: false).filter { c in
            guard c.id != item.id else { return false }
            if case .customCard(let card) = c.source, card.parentThreadId == tid { return true }
            return c.threadId.flatMap { ct in c.bot?.tasks?.first { $0.threadId == ct }?.parentThreadId } == tid
        }
    }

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
        let latch = threadState?.fallbackConfirmLatch
        let latchSig = "\(latch?.latchedMessageId ?? "")|\(latch?.dismissedMessageIds.count ?? 0)"
        let receiptSig = "\(receiptStore.mutationVersion)|\(receiptStore.receipts.count)|\(receiptStore.dismissedIds.count)"
        let taskSig = matchedTask.map { "\(Int($0.updatedAt ?? 0))|\($0.hashValue)" } ?? "nil"
        let cardSig = customCard.map { "\($0.id)|\(Int($0.updatedAt ?? 0))|\($0.hashValue)" } ?? "nil"
        let startedSec = workingStartedAt.map { Int($0.timeIntervalSince1970) } ?? 0
        let botNameSig = bot?.name ?? ""
        return "mac#\(tid)#r\(rev)#m\(msgCount)#l\(lastMsgId)#d\(digestCount)#w\(isWorking ? 1 : 0)#c\(currentColumn.rawValue)#ja\(jobAwait)#js\(jobState)#ji\(jobInterrupted)#ta\(taskAwait)#ar\(archived)#fc\(latchSig)#rc\(receiptSig)#tk\(taskSig)#cd\(cardSig)#st\(startedSec)#bn\(botNameSig)"
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.55))
                .frame(height: 0.5)

            if isWorking || progressSnapshot.state == .failed || progressSnapshot.state == .stuck || progressSnapshot.state == .blocked {
                LunaChatProgressBanner(snapshot: progressSnapshot)
                Rectangle()
                    .fill(MacNativeColors.separator.opacity(0.45))
                    .frame(height: 0.5)
            }

            ZStack(alignment: .top) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        if taskInstructions.userInstruction != nil || taskInstructions.delegatedInstruction != nil {
                            instructionQuotesSection
                        }

                        let latestWidgets = latestRoundWidgetMessages
                        let activeFallbackId = derivedSnapshot.fallbackConfirmResolution.activeMessageId
                        if !latestWidgets.isEmpty, let targetBot = bot {
                            pendingWidgetsSection(widgets: latestWidgets, targetBot: targetBot)
                        } else if let fallbackId = activeFallbackId, bot != nil {
                            fallbackConfirmSection(messageId: fallbackId)
                        }

                        planSection
                        thinkingSection
                        deliverableSection

                        if !derivedSnapshot.historicalRounds.isEmpty {
                            historicalRoundsSection(rounds: derivedSnapshot.historicalRounds)
                        }

                        if !relatedSubBotItems.isEmpty {
                            relatedSubTasksSection(items: relatedSubBotItems)
                        }

                        if !followUpRows.isEmpty {
                            followUpSummarySection(rows: followUpRows, excludedWidgetIds: Set(latestWidgets.map(\.id)))
                        } else if messages.isEmpty && threadState?.isLoading == true {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在同步任务进展…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }

                        if let err = sendErrorNotice, !err.isEmpty {
                            errorRetryStrip(err)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }

                if let toast = contextToast {
                    LunaContextToastPill(feedback: .init(message: toast.message, isError: toast.isError)) {
                        withAnimation(.easeOut(duration: 0.16)) { contextToast = nil }
                    }
                    .padding(.top, 10)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let targetBot = bot {
                compactFollowUpDock(for: targetBot)
            }
        }
        .background(MacNativeColors.canvasBackground)
        .task(id: snapshotComputeKey) {
            await recomputeDerivedSnapshot(forKey: snapshotComputeKey)
        }
        .task(id: threadId ?? item.id) {
            if let tid = threadId, !tid.isEmpty {
                maus.setActiveThreadForLiveUpdates(tid)
            }
            await refreshDetail(forceBotsRefresh: false)
        }
        .onAppear {
            if isWorking && workingStartedAt == nil { workingStartedAt = Date() }
            router.pushActiveTaskDetail(handoffToken)
        }
        .lunaToastAutoDismiss(item: $contextToast, dismissAnimation: .easeOut(duration: 0.18))
        .onDisappear {
            router.popActiveTaskDetail(handoffToken)
            if let tid = threadId, !tid.isEmpty { maus.clearActiveThreadForLiveUpdates(ifMatching: tid) }
        }
        .onChange(of: isWorking) { _, busy in
            workingStartedAt = busy ? (workingStartedAt ?? Date()) : nil
            if busy && !hasUserToggledThinking {
                withAnimation(.easeOut(duration: 0.18)) {
                    isThinkingSectionExpanded = true
                }
            }
        }
        .sheet(isPresented: $showQuickModelPicker) {
            if let targetBot = bot {
                LunaQuickModelPickerSheet(
                    bot: targetBot,
                    threadId: threadId,
                    onModelChanged: { msg in showToast(msg, isError: false) },
                    onOpenFullEditor: { showModelEditor = true }
                )
            }
        }
        .sheet(isPresented: $showModelEditor) {
            if let targetBot = bot {
                LunaMausBotModelEditorSheet(bot: targetBot) { msg in
                    showToast(msg, isError: false)
                }
            }
        }
    }

    // MARK: - 1. 顶部任务状态栏（52pt，零重复双导航栏，右侧严格 ≤3 个控件）

    private var panelHeader: some View {
        HStack(spacing: 10) {
            if let backTitle = backBreadcrumbTitle, let onBack = onBackBreadcrumb {
                Button(action: onBack) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(backTitle)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .macNativeHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("返回\(backTitle)")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                    .lineLimit(1)
                    .help(item.title)

                HStack(spacing: 6) {
                    MacCleanBotAvatar(bot: bot, fallbackName: bot?.name ?? "未指派", size: 15)
                    Text(bot?.name ?? "未指派助手")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)

                    Text("·")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)

                    Menu {
                        ForEach(LunaMausBoardColumn.allCases) { col in
                            Button {
                                currentColumn = col
                                Task { await maus.moveBoardItem(item, to: col) }
                            } label: {
                                Label(col.label, systemImage: col == currentColumn ? "checkmark" : col.systemImage)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(MacBoardFormatters.columnTint(for: currentColumn))
                                .frame(width: 6, height: 6)
                            Text(currentColumn.label)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("快速切换任务所在列")
                }
            }

            Spacer(minLength: 6)

            // 控件 1：在标准会话中打开 ↗
            if let targetBot = bot {
                Button {
                    onOpenInStandardChat(targetBot, threadId)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 12.5))
                        Text("会话中打开")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在标准聊天会话中打开这项任务")
                .accessibilityLabel("在标准会话中打开")
            }

            // 控件 2：⋯ 更多低频操作
            Menu {
                Button {
                    Task { await refreshDetail(forceBotsRefresh: true) }
                } label: {
                    Label("刷新任务进展", systemImage: "arrow.clockwise")
                }

                if bot != nil {
                    Button {
                        showQuickModelPicker = true
                    } label: {
                        Label("快速切换模型", systemImage: "cpu")
                    }
                }

                if let targetBot = bot, let tid = threadId, !tid.isEmpty {
                    Button {
                        Task {
                            let res = await maus.compactContext(botId: targetBot.id, threadId: tid)
                            showToast(res.message, isError: !res.ok)
                        }
                    } label: {
                        Label("整理对话上下文", systemImage: "sparkles")
                    }
                }

                Button {
                    onSendToWhiteboard(item)
                } label: {
                    Label("放到白板", systemImage: "rectangle.on.rectangle.angled")
                }

                if let tid = threadId, !tid.isEmpty {
                    Button {
                        LunaClipboard.copy(tid)
                        showToast("已复制任务编号", isError: false)
                    } label: {
                        Label("复制任务编号", systemImage: "doc.on.doc")
                    }
                }

                Divider()

                if item.customCardId != nil {
                    Button(role: .destructive) {
                        onDeleteOrHide(item)
                    } label: {
                        Label("删除卡片", systemImage: "trash")
                    }
                } else if let tid = threadId, !tid.isEmpty {
                    Button(role: .destructive) {
                        onDeleteOrHide(item)
                    } label: {
                        Label("从看板移除", systemImage: "eye.slash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
                    .macNativeHover(cornerRadius: 6)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
            .accessibilityLabel("更多操作")

            // 控件 3：关闭详情面板
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
                    .macNativeHover(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .help("收起详情面板 (Esc)")
            .accessibilityLabel("收起任务详情")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    // MARK: - 2. 任务指令引用

    private var instructionQuotesSection: some View {
        let userText = taskInstructions.userInstruction
        let delegatedText = taskInstructions.delegatedInstruction
        let delegator = matchedTask?.delegatedByName?.isEmpty == false ? matchedTask!.delegatedByName! : "主助手"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "quote.opening")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("任务原文")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Spacer()
                if (userText?.count ?? 0) > 90 || (delegatedText?.count ?? 0) > 90 {
                    Button(isInstructionsExpanded ? "收起" : "展开全文") {
                        withAnimation(.easeOut(duration: 0.16)) { isInstructionsExpanded.toggle() }
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }
            }

            if let userText, !userText.isEmpty {
                quoteLine(title: "原指令", text: userText, accent: Color.accentColor)
            }
            if let delegatedText, !delegatedText.isEmpty {
                quoteLine(title: "\(delegator)派发", text: delegatedText, accent: MacNativeColors.separator)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MacNativeColors.codeSurfaceFill(scheme))
        )
    }

    private func quoteLine(title: String, text: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MacNativeColors.secondaryLabel)
            Text(LunaBoardInlineTextRenderer.attributedString(for: text))
                .font(.system(size: 12.5))
                .foregroundStyle(MacNativeColors.label)
                .lineLimit(isInstructionsExpanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 9)
        .overlay(alignment: .leading) {
            Capsule().fill(accent.opacity(0.75)).frame(width: 2.5)
        }
    }

    // MARK: - 3. 待你确认区（最高优先级置顶）

    private func pendingWidgetsSection(widgets: [LunaMausMessage], targetBot: LunaMausBot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !activePendingWidgetIdSet.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.systemOrange)
                    Text("待你确认")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)
                    Spacer()
                    Text("点选即可回复")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }
            ForEach(widgets) { widgetMsg in
                LunaWidgetCardView(
                    message: widgetMsg,
                    bot: targetBot,
                    threadId: threadId ?? targetBot.activeThreadId,
                    isHighlighted: activePendingWidgetIdSet.contains(widgetMsg.id)
                )
            }
        }
    }

    private func fallbackConfirmSection(messageId: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("快捷确认")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Spacer()
            }
            LunaQuickConfirmFallbackBar(
                isDisabled: threadState?.isSending == true,
                sourceText: deliverableText ?? "",
                onApproveContinue: { sendQuickConfirmReply("没问题，继续", dismissing: messageId) },
                onDefer: { sendQuickConfirmReply("暂缓", dismissing: messageId) },
                onFocusSupplement: {
                    threadState?.dismissFallbackConfirm(messageId: messageId)
                    isFollowUpFocused = true
                },
                onSendCustomReply: { reply in sendQuickConfirmReply(reply, dismissing: messageId) }
            )
        }
    }

    // MARK: - 4. 01 计划 / 02 思考与追踪 / 03 交付成果（单列清爽无套娃）

    private func numberedSectionHeader<Trailing: View>(_ index: String, _ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 7) {
            Text(index)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(MacNativeColors.label)
            Spacer()
            trailing()
        }
    }

    private var planSection: some View {
        let trackedSteps = derivedSnapshot.trackedPlanSteps
        let activeSteps = trackedSteps.filter { !$0.isRemoved }
        let doneCount = activeSteps.filter(\.isDone).count
        let totalRounds = derivedSnapshot.sessionLedger.rounds.count
        let planRevisions = derivedSnapshot.planRevisions
        let visibleTrackedSteps = (isShowingAllPlanSteps || trackedSteps.count <= 8) ? trackedSteps : Array(trackedSteps.prefix(8))
        let hiddenPlanCount = max(trackedSteps.count - visibleTrackedSteps.count, 0)
        let isPreparing = !derivedSnapshot.isReady && (!messages.isEmpty || threadState?.isLoading == true)

        return VStack(alignment: .leading, spacing: 8) {
            numberedSectionHeader("01", "计划") {
                if !activeSteps.isEmpty {
                    let roundPrefix = totalRounds > 1 ? "第 \(totalRounds) 轮 · " : ""
                    Text("\(roundPrefix)\(doneCount) / \(activeSteps.count) 完成")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }

            if trackedSteps.isEmpty {
                Text(isPreparing ? "正在整理任务计划…" : "等待拆解步骤")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visibleTrackedSteps.enumerated()), id: \.element.id) { idx, step in
                        let isCurrent = isWorking && !step.isRemoved && !step.isDone && idx == doneCount
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: step.isRemoved ? "minus.circle" : (step.isDone ? "checkmark.circle.fill" : (isCurrent ? "circle.dashed" : "circle")))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(
                                    step.isRemoved
                                        ? MacNativeColors.tertiaryLabel
                                        : (step.isDone ? MacNativeColors.systemGreen : (isCurrent ? Color.accentColor : MacNativeColors.tertiaryLabel))
                                )
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(LunaBoardInlineTextRenderer.formattedPlanStepText(index: idx + 1, title: step.title))
                                        .font(.system(size: 13, weight: (step.isDone || step.isRemoved) ? .regular : .medium))
                                        .foregroundStyle(step.isRemoved ? MacNativeColors.tertiaryLabel : (step.isDone ? MacNativeColors.secondaryLabel : MacNativeColors.label))
                                        .strikethrough(step.isRemoved, color: MacNativeColors.tertiaryLabel)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let kind = step.changeKind, kind != .statusChanged {
                                        macPlanChangeBadge(kind)
                                    }
                                }
                                ForEach(Array(step.fullPreviousTitles.enumerated()), id: \.offset) { _, prev in
                                    Text("原：\(LunaBoardInlineTextRenderer.plainText(for: prev))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                                        .strikethrough(true, color: MacNativeColors.tertiaryLabel)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.vertical, 7)

                        if idx < visibleTrackedSteps.count - 1 {
                            Rectangle()
                                .fill(MacNativeColors.separator.opacity(0.45))
                                .frame(height: 0.5)
                        }
                    }
                }

                if hiddenPlanCount > 0 || (isShowingAllPlanSteps && trackedSteps.count > 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { isShowingAllPlanSteps.toggle() }
                    } label: {
                        Text(hiddenPlanCount > 0 ? "展开全部 \(trackedSteps.count) 项计划（还有 \(hiddenPlanCount) 项）" : "收起较后计划")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                if !planRevisions.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { isPlanRevisionsExpanded.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                            Text(isPlanRevisionsExpanded ? "计划变更过程（\(planRevisions.count) 处）" : "展开计划变更过程（\(planRevisions.count) 处）")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: isPlanRevisionsExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    .buttonStyle(.plain)

                    if isPlanRevisionsExpanded {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(planRevisions) { rev in
                                HStack(alignment: .top, spacing: 6) {
                                    macPlanChangeBadge(rev.kind)
                                    Text(rev.summary)
                                        .font(.system(size: 12))
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacNativeColors.codeSurfaceFill(scheme)))
                    }
                }
            }
        }
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MacNativeColors.separator.opacity(0.4)).frame(height: 0.5)
        }
    }

    private func macPlanChangeBadge(_ kind: LunaBoardPlanChangeKind) -> some View {
        let tint: Color = {
            switch kind {
            case .added: return MacNativeColors.systemGreen
            case .modified: return .orange
            case .statusChanged: return Color.accentColor
            case .removed: return MacNativeColors.tertiaryLabel
            }
        }()
        return Text(kind.badgeText)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private var thinkingSection: some View {
        let overview = thinkingOverview
        let entries = overview.entries
        let summary = overview.collapsedSummaryText
        let limit = isWorking ? 3 : 8
        let visible = (isShowingAllThinkingHistory || entries.count <= limit) ? entries : Array(entries.suffix(limit))
        let hidden = max(entries.count - visible.count, 0)

        return VStack(alignment: .leading, spacing: isThinkingSectionExpanded ? 8 : 0) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    hasUserToggledThinking = true
                    isThinkingSectionExpanded.toggle()
                    if !isThinkingSectionExpanded { isShowingAllThinkingHistory = false }
                }
            } label: {
                HStack(spacing: 7) {
                    Text("02")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                    Text("思考与追踪")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)
                    Spacer(minLength: 6)
                    Text(summary.isEmpty ? (isWorking ? "进行中" : "暂无记录") : summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(isWorking ? Color.accentColor : MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                    Image(systemName: isThinkingSectionExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isThinkingSectionExpanded {
                if entries.isEmpty {
                    Text(isWorking ? "正在整理思路并准备下一步…" : "本次任务未记录详细步骤")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { idx, entry in
                            thinkingRow(entry, isLatestActive: isWorking && idx == visible.count - 1)
                            if idx < visible.count - 1 {
                                Rectangle()
                                    .fill(MacNativeColors.separator.opacity(0.4))
                                    .frame(height: 0.5)
                                    .padding(.leading, 20)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MacNativeColors.codeSurfaceFill(scheme))
                    )

                    if hidden > 0 || (isShowingAllThinkingHistory && entries.count > limit) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { isShowingAllThinkingHistory = hidden > 0 }
                        } label: {
                            Text(hidden > 0 ? "查看全部 \(entries.count) 条记录（还有 \(hidden) 条）" : "收起较早记录")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MacNativeColors.separator.opacity(0.4)).frame(height: 0.5)
        }
    }

    private func thinkingRow(_ entry: LunaBoardThinkingEntry, isLatestActive: Bool) -> some View {
        let expanded = expandedThinkingIds.contains(entry.id)
        let canExpand = entry.hasExpandableContent

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Group {
                    if entry.isFailed {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(MacNativeColors.systemRed)
                    } else if isLatestActive {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7).padding(2)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(MacNativeColors.systemGreen)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: isLatestActive ? .semibold : .regular))
                        .foregroundStyle(entry.isFailed ? MacNativeColors.systemRed : MacNativeColors.label)
                        .lineLimit(expanded ? nil : 2)
                    if !expanded, let brief = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty, brief != entry.title {
                        Text(brief)
                            .font(.system(size: 12.5))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if let d = entry.formattedDuration {
                    Text(d)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard canExpand else { return }
                withAnimation(.easeOut(duration: 0.14)) {
                    if expanded { expandedThinkingIds.remove(entry.id) }
                    else { expandedThinkingIds.insert(entry.id) }
                }
            }

            if expanded, let d = entry.detail, !d.isEmpty, d != entry.title {
                Text(d)
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
        .padding(.vertical, 6)
    }

    private var deliverableSection: some View {
        let isPreparing = !derivedSnapshot.isReady && (!messages.isEmpty || threadState?.isLoading == true)
        let media = derivedSnapshot.deliverableMedia

        return VStack(alignment: .leading, spacing: 10) {
            numberedSectionHeader("03", "交付成果") {
                if let res = deliverableText, !res.isEmpty {
                    LunaCopyActionButton(
                        "复制成果",
                        copiedTitle: "已复制",
                        icon: "doc.on.doc",
                        tint: MacNativeColors.systemGreen,
                        background: MacNativeColors.systemGreen.opacity(0.12),
                        strokeColor: MacNativeColors.systemGreen.opacity(0.28),
                        font: .system(size: 12.5, weight: .semibold),
                        payload: { LunaRichMessageView.simplifyLocalFileLinks(res) }
                    )
                }
            }

            if !media.images.isEmpty {
                LunaChatBubbleImagesView(images: media.images)
            }
            if !media.files.isEmpty {
                LunaChatBubbleFilesView(files: media.files)
            }

            if let s = derivedSnapshot.structuredDeliverable {
                HStack(alignment: .top, spacing: 9) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(MacNativeColors.systemGreen)
                        .frame(width: 2.5)
                    Text(s.headline)
                        .font(MacTypography.bodyMedium)
                        .foregroundStyle(MacNativeColors.label)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !s.highlights.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(s.highlights.enumerated()), id: \.offset) { _, point in
                            HStack(alignment: .top, spacing: 7) {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 7)
                                Text(point)
                                    .font(MacTypography.body)
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                if s.hasExpandableDetails {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { isDeliverableDetailExpanded.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isDeliverableDetailExpanded ? "收起完整细节" : "查看完整细节")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: isDeliverableDetailExpanded ? "chevron.up" : "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)

                    if isDeliverableDetailExpanded {
                        LunaMarkdownView(text: s.fullCleanedMarkdown, isUser: false, isStreaming: false)
                            .equatable()
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(MacNativeColors.codeSurfaceFill(scheme))
                            )
                    }
                }
            } else if media.images.isEmpty && media.files.isEmpty {
                Text(isPreparing ? "正在整理交付成果…" : (isWorking ? "正在产出最终成果…" : "尚未产出结果摘要"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }

            let previousDeliverables = derivedSnapshot.deliverableRevisions
            if !previousDeliverables.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { isDeliverableRevisionsExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                        Text(isDeliverableRevisionsExpanded ? "收起之前版本" : "已修订 · 查看之前版本（\(previousDeliverables.count) 版）")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: isDeliverableRevisionsExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                }
                .buttonStyle(.plain)

                if isDeliverableRevisionsExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(previousDeliverables.reversed()) { rev in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("第 \(rev.versionNumber) 版")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                                Text(LunaBoardInlineTextRenderer.plainText(for: rev.content))
                                    .font(.system(size: 12))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacNativeColors.codeSurfaceFill(scheme)))
                        }
                    }
                }
            }
        }
    }

    private func historicalRoundsSection(rounds: [LunaBoardTaskRoundRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("历史任务记录")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Spacer()
                Text("保留 \(rounds.count) 轮")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }

            ForEach(rounds) { round in
                let isExpanded = expandedHistoricalRoundIds.contains(round.id)
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            if isExpanded { expandedHistoricalRoundIds.remove(round.id) }
                            else { expandedHistoricalRoundIds.insert(round.id) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("第 \(round.roundNumber) 轮")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(round.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(MacNativeColors.label)
                                    .lineLimit(isExpanded ? nil : 1)
                                Text("计划 \(round.donePlanCount)/\(round.activePlanSteps.count) · 思考 \(round.totalThinkingSteps) 步" + (round.planRevisions.isEmpty ? "" : " · \(round.planRevisions.count) 处改动"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        VStack(alignment: .leading, spacing: 8) {
                            if let instr = round.userInstruction, !instr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("原文").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(MacNativeColors.secondaryLabel)
                                    Text(LunaBoardInlineTextRenderer.plainText(for: instr))
                                        .font(.system(size: 12))
                                        .foregroundStyle(MacNativeColors.label)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if !round.planSteps.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("计划").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(MacNativeColors.secondaryLabel)
                                    ForEach(Array(round.planSteps.enumerated()), id: \.element.id) { idx, step in
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Image(systemName: step.isRemoved ? "minus.circle" : (step.isDone ? "checkmark.circle.fill" : "circle"))
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(step.isRemoved ? MacNativeColors.tertiaryLabel : (step.isDone ? MacNativeColors.systemGreen : MacNativeColors.tertiaryLabel))
                                                Text("\(idx + 1). \(LunaBoardInlineTextRenderer.plainText(for: step.title))")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(step.isRemoved ? MacNativeColors.tertiaryLabel : MacNativeColors.label)
                                                    .strikethrough(step.isRemoved, color: MacNativeColors.tertiaryLabel)
                                                if let kind = step.changeKind, kind != .statusChanged {
                                                    macPlanChangeBadge(kind)
                                                }
                                            }
                                            ForEach(Array(step.fullPreviousTitles.enumerated()), id: \.offset) { _, prev in
                                                Text("原：\(LunaBoardInlineTextRenderer.plainText(for: prev))")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                                                    .strikethrough(true, color: MacNativeColors.tertiaryLabel)
                                                    .padding(.leading, 16)
                                            }
                                        }
                                    }
                                }
                            }
                            if !round.planRevisions.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("计划变更过程（\(round.planRevisions.count) 处）")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                    ForEach(round.planRevisions) { rev in
                                        HStack(alignment: .top, spacing: 5) {
                                            macPlanChangeBadge(rev.kind)
                                            Text(rev.summary)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }

                            if !round.thinkingEntries.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("思考与追踪（\(round.thinkingEntries.count) 条）")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                    ForEach(round.thinkingEntries) { entry in
                                        Text("• \(entry.title)")
                                            .font(.system(size: 12))
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }

                            if let deliv = round.deliverableText, !deliv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("交付成果").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(MacNativeColors.secondaryLabel)
                                    Text(LunaBoardInlineTextRenderer.plainText(for: deliv))
                                        .font(.system(size: 12))
                                        .foregroundStyle(MacNativeColors.label)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacNativeColors.codeSurfaceFill(scheme)))
            }
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MacNativeColors.separator.opacity(0.4)).frame(height: 0.5)
        }
    }

    // MARK: - 5. 关联子任务 & 后续补充记录

    private func relatedSubTasksSection(items: [LunaMausUnifiedBoardItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("关联子任务（\(items.count)）")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacNativeColors.secondaryLabel)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { sub in
                        Button {
                            onDrilldownItem(sub)
                        } label: {
                            HStack(spacing: 6) {
                                MacCleanBotAvatar(bot: sub.bot, fallbackName: sub.subtitle, size: 16)
                                Text(sub.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(MacNativeColors.label)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(MacNativeColors.controlSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(MacNativeColors.separator.opacity(0.5), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func followUpSummarySection(rows: [LunaInlineWidgetRow], excludedWidgetIds: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("后续补充记录（\(rows.count)）")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacNativeColors.secondaryLabel)

            ForEach(rows) { row in
                let msg = row.message
                let skip = msg.isWidget && excludedWidgetIds.contains(msg.id)
                if !skip {
                    let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
                    let allowEnglish = derivedSnapshot.allowEnglishByMessageId[msg.id] ?? false
                    let text = msg.isUser
                        ? extracted.cleanText
                        : LunaWorkNoiseFilter.cleanAssistantDisplayText(extracted.cleanText, isStreaming: false, allowPureEnglish: allowEnglish)
                    if !text.isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(msg.isUser ? "我" : (bot?.name ?? "助手"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(msg.isUser ? Color.accentColor : MacNativeColors.secondaryLabel)
                                Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                                Spacer()
                            }
                            if !extracted.images.isEmpty {
                                LunaChatBubbleImagesView(images: extracted.images)
                            }
                            if !extracted.files.isEmpty {
                                LunaChatBubbleFilesView(files: extracted.files)
                            }
                            if !text.isEmpty {
                                LunaMarkdownView(text: text, isUser: msg.isUser, isStreaming: false)
                                    .equatable()
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(msg.isUser ? MacNativeColors.userBubbleFill(scheme) : MacNativeColors.codeSurfaceFill(scheme))
                        )
                    }
                }
            }
        }
    }

    private func errorRetryStrip(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(MacNativeColors.systemRed)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(MacNativeColors.label)
            Spacer()
            if let retryText = lastFailedFollowUpText, let targetBot = bot {
                Button("重试") {
                    sendFollowUp(text: retryText, to: targetBot)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MacNativeColors.systemRed.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - 6. 底部轻量补充指令条（44pt，区别于标准会话大悬浮输入舱）

    private func compactFollowUpDock(for targetBot: LunaMausBot) -> some View {
        let trimmed = followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSending = threadState?.isSending == true

        return VStack(spacing: 0) {
            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.55))
                .frame(height: 0.5)

            HStack(spacing: 8) {
                TextField("给 \(targetBot.name) 发一条补充指令或追问…", text: $followUpDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($isFollowUpFocused)
                    .onSubmit {
                        if !trimmed.isEmpty && !isSending {
                            sendFollowUp(text: trimmed, to: targetBot)
                        }
                    }

                if isWorking {
                    Button {
                        Task { await maus.interrupt(bot: targetBot, threadId: threadId) }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(MacNativeColors.systemRed)
                    }
                    .buttonStyle(.plain)
                    .help("停止当前执行")
                    .accessibilityLabel("停止当前执行")
                } else {
                    Button {
                        guard !trimmed.isEmpty else { return }
                        sendFollowUp(text: trimmed, to: targetBot)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(trimmed.isEmpty || isSending ? MacNativeColors.tertiaryLabel : Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmed.isEmpty || isSending)
                    .help("发送补充指令")
                    .accessibilityLabel("发送补充指令")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(MacNativeColors.canvasBackground)
        }
    }

    // MARK: - 数据刷新与动作

    private func sendFollowUp(text: String, to targetBot: LunaMausBot) {
        let payload = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { return }
        followUpDraft = ""
        sendErrorNotice = nil
        lastFailedFollowUpText = nil
        threadState?.fallbackConfirmLatch.clearLatchOnUserSend()
        let tid = threadId
        Task {
            let ok = await maus.sendMessage(to: targetBot, threadId: tid, text: payload)
            if !ok {
                lastFailedFollowUpText = payload
                sendErrorNotice = "没能发出补充指令，请检查网络后点右侧重试。"
            }
        }
    }

    private func sendQuickConfirmReply(_ text: String, dismissing messageId: String) {
        let payload = text.trimmingCharacters(in: .whitespacesAndNewlines)
        followUpDraft = ""; sendErrorNotice = nil; lastFailedFollowUpText = nil
        let (tid, targetBot, state) = (threadId, bot, threadState)
        Task {
            let res = await maus.performQuickConfirmReply(
                payload, dismissing: messageId, threadState: state, to: targetBot, threadId: tid,
                clearLatchOnSend: true, fallbackErrorMessage: "没能发出补充指令，请检查网络后点右侧重试。"
            )
            if !res.ok { lastFailedFollowUpText = payload; sendErrorNotice = res.message }
        }
    }

    private func refreshDetail(forceBotsRefresh: Bool) async {
        guard let tid = threadId, !tid.isEmpty else {
            await maus.refreshBots()
            return
        }
        if forceBotsRefresh || maus.bots.isEmpty || Date().timeIntervalSince(maus.lastBotsRefreshAt) > 15 {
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

    private func showToast(_ message: String, isError: Bool) {
        withAnimation(.easeOut(duration: 0.18)) {
            contextToast = LunaToastItem(message: message, isError: isError, duration: .seconds(isError ? 4.5 : 3.2))
        }
    }
}
#endif
