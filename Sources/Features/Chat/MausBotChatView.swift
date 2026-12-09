import SwiftUI

// MARK: - OpenMausBot 深度原生对话视图（极简主会话，聚焦主 Bot 对话）

public struct LunaMausBotChatView: View {
    let initialBot: LunaMausBot, initialThreadId: String?, embedded: Bool
    let onOpenSettings: (() -> Void)?, onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?

    var maus = LunaMausBotStore.shared
    var videoStudioStore = LunaVideoStudioModeStore.shared
    var videoProjectStore = LunaVideoProjectStore.shared
    @Environment(\.scenePhase) var scenePhase
    @State var router = AppRouter.shared
    @State var selectedThreadId: String
    @State var expandedDigestIds: Set<String> = []
    @State var copiedMessageId: String? = nil
    @State var showQuickModelPicker = false
    @State var showModelEditor = false
    @State var showNoModelGuideBanner = false
    @State var showModelSourcesSheet = false
    @State var isRetryingConnection = false
    @State var showThreadSwitcherSheet = false
    @State var showNewTaskSheet = false
    @State var showHiddenProcessSheet = false
    @State var sendErrorNotice: String? = nil
    @State var contextToast: LunaContextActionFeedback? = nil
    @State var contextToastDismissTask: Task<Void, Never>? = nil
    @State var scrollRequestToken = 0
    @State var widgetJumpToken = 0
    @State var pendingWidgetJumpId: String? = nil
    @State var pendingWidgetJumpThreadId: String? = nil
    @State var pendingWidgetJumpNeedsWindowExpand = false
    @State var widgetLocateTask: Task<Void, Never>? = nil
    @State var suppressAutoScrollUntil: Date = .distantPast
    @State var stickyBottomUntil: Date = .distantPast
    @State var bottomRecenterTask: Task<Void, Never>? = nil
    @State var highlightedWidgetId: String? = nil
    @State var highlightDismissTask: Task<Void, Never>? = nil
    @State var hiddenPendingBannerSignature: String? = nil
    @State var dismissedInterruptedBannerSignature: String? = nil
    @State var interruptedResumeBannerText: String? = nil
    @State var interruptedResumeBannerTask: Task<Void, Never>? = nil
    @State var visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
    @State var collectionScrollCommand: LunaChatScrollCommand? = nil
    @State var collectionScrollCommandNonce = 0
    @State var collectionBridge = LunaChatCollectionBridge()
    @State var composerPhotoPickerToken = 0
    @State var composerFocusRequestToken = 0
    @State var composerTextInjection: LunaComposerTextInjection? = nil
    @State var workingStartedAt: Date? = nil
    @State var lastAutoScrollAt: Date = .distantPast
    @State var isNearBottom = true
    @State var hasUserScrolledUpInThread = false
    @State var hasUnreadBelow = false
    @State var unreadBelowCount = 0
    @State var lastKnownMessageIdsForWindow: [String] = []
    @State var wasDisconnected = false
    @State var disconnectedSince: Date? = nil
    @State var videoParams = LunaVideoCreativeParams()
    @State var showGeminiLiveCall = false
    @State var pendingQuote: LunaChatQuoteDraft? = nil
    @State var quoteSelectionTarget: LunaQuoteSelectionTarget? = nil
    @State var showAvatarSkinPicker = false

    public init(bot: LunaMausBot, threadId: String? = nil, embedded: Bool = false, onOpenSettings: (() -> Void)? = nil, onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil) {
        self.initialBot = bot; self.initialThreadId = threadId; self.embedded = embedded
        self.onOpenSettings = onOpenSettings; self.onOpenBoardTask = onOpenBoardTask
        let resolvedTid = (threadId?.isEmpty == false ? threadId! : bot.activeThreadId)
        self._selectedThreadId = State(initialValue: resolvedTid)
    }

    var bot: LunaMausBot { maus.bots.first { $0.id == initialBot.id } ?? initialBot }
    var currentThreadId: String { selectedThreadId.isEmpty ? bot.activeThreadId : selectedThreadId }
    var currentTask: LunaMausTask? { bot.sortedTasks.first { $0.threadId == currentThreadId } }
    var botDisplayName: String {
        let name = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? maus.primaryBotName : name
    }
    var currentThreadTitle: String {
        if let t = currentTask?.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines),
           !t.isEmpty, !["new thread", "新对话", "子话题"].contains(t.lowercased()) { return t }
        return currentThreadId == bot.activeThreadId ? "\(botDisplayName) · 主会话" : botDisplayName
    }
    var threadState: LunaMausThreadState { maus.threadState(for: currentThreadId) }
    var contextDisplayState: LunaContextDisplayState {
        LunaContextDisplayState.resolve(task: currentTask ?? bot.tasks?.first { $0.threadId == currentThreadId }, messages: threadState.messages)
    }
    var messages: [LunaMausMessage] { threadState.chatDisplayMessages }
    var displayedMessages: ArraySlice<LunaMausMessage> { messages.count > visibleWindowSize ? messages.suffix(visibleWindowSize) : messages[...] }
    var earlierHiddenCount: Int { max(0, messages.count - displayedMessages.count) }
    var hiddenProcessMessages: [LunaMausMessage] { threadState.hiddenProcessMessages }
    var currentJob: LunaMausJobSnapshot? { threadState.job }
    var isThreadBusy: Bool { currentJob?.isActive == true || (currentThreadId == bot.activeThreadId && bot.isBusy) }
    var isComposerLocked: Bool { isThreadBusy || threadState.isSending }
    var scrollBottomWatchKey: String {
        "\(messages.count)|\(messages.last?.id ?? "")|\(threadState.activeStreamBubble.isActive ? 1 : 0)|\(threadState.pendingUploadBatch?.id ?? "")"
    }
    var videoExecutionMode: LunaVideoExecutionMode { videoStudioStore.executionMode(for: bot.id) }
    var videoExecutionModeBinding: Binding<LunaVideoExecutionMode> {
        Binding(
            get: { videoStudioStore.executionMode(for: bot.id) },
            set: { videoStudioStore.setExecutionMode($0, for: bot.id) }
        )
    }

    var progressSnapshot: LunaChatProgressSnapshot {
        LunaChatProgressSnapshot.build(
            botName: botDisplayName, isBusy: isThreadBusy, job: currentJob, summary: threadState.boardSummary,
            task: currentTask, column: nil, messages: messages, startedAt: workingStartedAt,
            hiddenProcessSummary: threadState.latestHiddenProcessSummary
        )
    }

    var isPrimaryBotChat: Bool { maus.isPrimaryBot(bot) }
    var activeHandoffPayload: LunaHandoffPayload? {
        guard !router.isTaskDetailActive else { return nil }
        guard !embedded || router.selectedTab == .inbox else { return nil }
        return LunaHandoffPayload.chat(botId: bot.id, threadId: currentThreadId, isPrimary: isPrimaryBotChat)
    }
    var primaryAvatarLiveState: BotAvatarState {
        BotAvatarSkinStore.shared.resolveLiveState(
            for: bot,
            threadId: currentThreadId,
            progressSnapshot: progressSnapshot,
            isSending: threadState.isSending,
            maus: maus
        )
    }

    var allowEnglishByMessageId: [String: Bool] {
        threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).allowEnglishByMessageId
    }

    var lastUserWasPureEnglish: Bool {
        threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).lastUserWasPureEnglish
    }

    var effectiveLiveActivity: LunaLiveTurnActivity? {
        let hasActiveStream: Bool = {
            if threadState.activeStreamBubble.hasVisibleStreamingText { return true }
            guard let last = messages.last, !last.isUser, last.id.hasPrefix("stream-") else { return false }
            return !LunaWorkNoiseFilter.cleanAssistantDisplayText(last.displayText, isStreaming: true, allowPureEnglish: lastUserWasPureEnglish).isEmpty
        }()
        if let live = threadState.liveActivity {
            if live.isFailed { return live }
            return (hasActiveStream && live.steps.allSatisfy(\.isDone)) ? nil : live
        }
        guard isThreadBusy && !hasActiveStream else { return nil }
        let start = progressSnapshot.startedAt ?? workingStartedAt ?? Date()
        let cutoffMs = (start.timeIntervalSince1970 - 5.0) * 1000.0
        let rawSteps = (threadState.boardSummary?.toolSteps ?? currentTask?.toolSteps ?? []).filter { step in
            if let at = step.at, at > 0, at < cutoffMs { return false }
            let s = step.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let n = step.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !(!s.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(s)) && !(s.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(n))
        }
        let steps = rawSteps.suffix(4).map { step -> LunaLiveActivityStep in
            let f = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: step.name, summary: step.summary)
            return .init(id: step.id, title: f.title, detail: f.detail, isDone: step.ok != nil, isFailed: step.ok == false, at: step.at.map { Date(timeIntervalSince1970: $0 / 1000.0) } ?? start)
        }
        let status = progressSnapshot.focusDetailText.isEmpty ? "收到，正在处理…" : progressSnapshot.focusDetailText
        return .init(id: "fallback-\(currentThreadId)", startedAt: start, phase: .processing, currentStatusText: status, steps: steps)
    }

    var pendingConfirmationTargets: [LunaPendingConfirmationTarget] {
        let store = LunaWidgetLocalReceiptStore.shared
        var otherThreadTargets: [LunaPendingConfirmationTarget] = []
        var visitedThreads = Set<String>([currentThreadId])

        // 1. 扫描同 Bot 其他未关闭子线程（及主线程）中的待确认卡片，支持一键跨线程切换并定位
        var candidateThreads: [(tid: String, title: String?)] = []
        if !bot.activeThreadId.isEmpty && !visitedThreads.contains(bot.activeThreadId) {
            candidateThreads.append((bot.activeThreadId, "主会话"))
        }
        for task in bot.sortedTasks where !task.isArchivedOrClosed {
            let tid = task.threadId
            guard !tid.isEmpty, !visitedThreads.contains(tid) else { continue }
            candidateThreads.append((tid, task.displayTitle))
        }
        for cand in candidateThreads {
            guard visitedThreads.insert(cand.tid).inserted else { continue }
            let indexedPending = maus.pendingWidgets(for: cand.tid)
            guard !indexedPending.isEmpty else { continue }
            for msg in LunaLatestRoundInteractionResolver.activePendingWidgets(in: indexedPending, receiptStore: store) {
                otherThreadTargets.append(
                    LunaPendingConfirmationTarget(
                        threadId: cand.tid,
                        threadTitle: cand.title,
                        message: msg,
                        isCurrentThread: false
                    )
                )
            }
        }

        // 2. 当前线程的待确认卡片放后面，使定位条默认优先指向当前线程最新待确认项
        let currentIndexed = maus.pendingWidgets(for: currentThreadId)
        let currentTargets = LunaLatestRoundInteractionResolver.activePendingWidgets(in: currentIndexed, receiptStore: store)
            .map {
                LunaPendingConfirmationTarget(
                    threadId: currentThreadId,
                    threadTitle: nil,
                    message: $0,
                    isCurrentThread: true
                )
            }

        return otherThreadTargets + currentTargets
    }

    var chatInterruptedItems: [LunaMausUnifiedBoardItem] {
        if isPrimaryBotChat {
            return maus.interruptedBoardItems(includePrimaryBot: false)
        }
        if currentJob?.isInterrupted == true || currentTask?.isTaskInterrupted == true {
            let tid = currentThreadId
            let matched = maus.boardItems(includePrimaryBot: true).first(where: { $0.threadId == tid })
            if let matched { return [matched] }
            return [
                LunaMausUnifiedBoardItem(
                    id: "thread:\(tid)",
                    title: currentThreadTitle,
                    subtitle: botDisplayName,
                    column: .inProgress,
                    priority: .high,
                    bot: bot,
                    threadId: tid,
                    isWorking: false,
                    needsAttention: false,
                    updatedAtMs: Date().timeIntervalSince1970 * 1000.0,
                    source: .botThread(bot: bot, threadId: tid, isMainThread: tid == bot.activeThreadId)
                )
            ]
        }
        return []
    }

    func triggerChatInterruptedResume(_ items: [LunaMausUnifiedBoardItem]) {
        LunaHaptics.selection()
        Task {
            let res = await maus.resumeInterruptedItems(items)
            interruptedResumeBannerTask?.cancel()
            withAnimation(LunaMotion.snappy) {
                interruptedResumeBannerText = res.message
            }
            interruptedResumeBannerTask = Task {
                try? await Task.sleep(for: .seconds(4.0))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.25)) {
                        interruptedResumeBannerText = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    func chatInterruptedRecoveryStrip(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
        let isBusy = maus.isResumingInterruptedTasks
        let headline = items.count > 1
            ? "检测到 \(items.count) 项任务因重启中断"
            : (isPrimaryBotChat ? "有 1 项子任务因重启中断" : "当前任务因服务重启中断")
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(LunaColors.warning)
            Text(headline)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                triggerChatInterruptedResume(items)
            } label: {
                HStack(spacing: 4) {
                    if isBusy {
                        ProgressView().controlSize(.mini).tint(.white)
                    } else {
                        Image(systemName: "play.fill").font(.caption2.weight(.bold))
                    }
                    Text(isBusy ? "续跑中…" : "一键续跑")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(LunaColors.warning, in: Capsule())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            .disabled(isBusy)

            Button {
                withAnimation(LunaMotion.snappy) {
                    dismissedInterruptedBannerSignature = signature
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭中断提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(LunaColors.warning.opacity(0.11))
    }

    public var body: some View {
        let layout = threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize)
        let englishMap = layout.allowEnglishByMessageId
        let pendingTargets = pendingConfirmationTargets
        let pendingBannerSignature = pendingTargets.map(\.id).joined(separator: "|")
        let interruptedItems = chatInterruptedItems
        let interruptedSignature = interruptedItems.map(\.id).sorted().joined(separator: "|")
        let displayRows = layout.displayRows
        let fallbackResolution = resolveFallbackConfirm(
            displayRows: displayRows,
            englishMap: englishMap
        )
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                #if !os(macOS)
                compactHeaderBar
                #endif

                LunaGlobalInFlightTaskBarSlot(
                    bot: bot, currentThreadId: currentThreadId, currentThreadTitle: currentThreadTitle,
                    botDisplayName: botDisplayName, isThreadBusy: isThreadBusy, workingStartedAt: workingStartedAt,
                    progressSnapshot: progressSnapshot, hiddenProcessCount: hiddenProcessMessages.count,
                    onOpenBoardTask: onOpenBoardTask,
                    onInspectHiddenProcess: hiddenProcessMessages.isEmpty ? nil : { showHiddenProcessSheet = true }
                )

                if let feedbackText = interruptedResumeBannerText, !feedbackText.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(LunaColors.success)
                        Text(feedbackText).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(LunaColors.success.opacity(0.10))
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else if !interruptedItems.isEmpty, dismissedInterruptedBannerSignature != interruptedSignature {
                    chatInterruptedRecoveryStrip(items: interruptedItems, signature: interruptedSignature)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                #if !os(macOS)
                Rectangle().fill(LunaColors.separator).frame(height: 0.5)
                #endif

                if !pendingTargets.isEmpty, hiddenPendingBannerSignature != pendingBannerSignature {
                    LunaPinnedWidgetOverlayBar(
                        targets: pendingTargets,
                        bot: bot,
                        currentThreadId: currentThreadId,
                        onLocate: { locatePendingWidget($0) },
                        onDismissBanner: { hiddenPendingBannerSignature = pendingBannerSignature }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .layoutPriority(5)

            ZStack(alignment: .top) {
                #if os(iOS)
                iosChatCollectionContainer(
                    layout: layout,
                    englishMap: englishMap,
                    activeFallbackConfirmMessageId: fallbackResolution.activeMessageId
                )
                #else
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            #if os(macOS)
                            let chatRowSpacing: CGFloat = 18
                            #else
                            let chatRowSpacing: CGFloat = 14
                            #endif
                            LazyVStack(alignment: .leading, spacing: chatRowSpacing) {
                                if showNoModelGuideBanner {
                                    noModelGuideCard.padding(.horizontal, 16)
                                } else if let sendErr = sendErrorNotice, !sendErr.isEmpty, effectiveLiveActivity?.isFailed != true {
                                    LunaNoticeBanner(title: "发送未成功", message: sendErr, tone: .danger).padding(.horizontal, 16)
                                } else if messages.isEmpty, let err = maus.lastError, !err.isEmpty {
                                    LunaNoticeBanner(title: "连接提示", message: err, tone: .warning).padding(.horizontal, 16)
                                }

                                if layout.earlierHiddenCount > 0 || (threadState.hasMoreHistory && !messages.isEmpty) {
                                    HStack {
                                        Spacer()
                                        if threadState.isLoadingOlderHistory {
                                            HStack(spacing: 6) {
                                                ProgressView().controlSize(.mini)
                                                Text("正在加载更早历史…").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                            }
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                        } else {
                                            Button {
                                                LunaHaptics.light()
                                                triggerLoadOlderHistory(earlierHiddenCount: layout.earlierHiddenCount)
                                            } label: {
                                                Label(
                                                    layout.earlierHiddenCount > 0
                                                        ? "加载更早 \(min(layout.earlierHiddenCount, LunaChatPaginationPolicy.defaultPageSize)) 条历史（共 \(layout.earlierHiddenCount) 条）"
                                                        : "加载更早历史消息",
                                                    systemImage: "clock.arrow.circlepath"
                                                )
                                                .font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                                .padding(.horizontal, 12).padding(.vertical, 6).background(LunaColors.secondaryBackground, in: Capsule())
                                            }.buttonStyle(.plain)
                                        }
                                        Spacer()
                                    }.padding(.horizontal, 16).padding(.bottom, 2)
                                }

                                if messages.isEmpty && !threadState.activeStreamBubble.isActive {
                                    if threadState.isLoading {
                                        HStack(spacing: 10) {
                                            ProgressView()
                                            Text("正在同步历史对话…").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                                        }.frame(maxWidth: .infinity).padding(32)
                                    } else {
                                        emptyConversationCard.padding(.horizontal, 16)
                                    }
                                } else {
                                    let latestAssistantId = layout.latestAssistantId
                                    let activeFallbackConfirmMessageId = fallbackResolution.activeMessageId
                                    let supersededWidgetIds = LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)
                                    let streamPartition = LunaInlineWidgetLayout.partitionForActiveStream(
                                        rows: displayRows,
                                        activeStreamTurnId: threadState.activeStreamBubble.turnId,
                                        activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                                        isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState.activeStreamBubble.hasVisibleStreamingText
                                    )
                                    ForEach(streamPartition.rows) { row in
                                        messageRow(
                                            row.message,
                                            attachedWidgets: row.attachedWidgets,
                                            attachedMediaMessages: row.attachedMediaMessages,
                                            allowPureEnglish: englishMap[row.message.id] ?? false,
                                            latestAssistantId: latestAssistantId,
                                            activeFallbackConfirmMessageId: activeFallbackConfirmMessageId,
                                            supersededWidgetIds: supersededWidgetIds
                                        )
                                        .geometryGroup()
                                        .id(row.message.id)
                                    }

                                    // 物理隔离的尾流式气泡：流式期间仅本子视图重绘并内部 120ms 节流回调贴底，历史行零重绘
                                    if threadState.activeStreamBubble.isActive {
                                        LunaActiveStreamingBubbleRow(
                                            bubble: threadState.activeStreamBubble,
                                            bot: bot,
                                            threadId: currentThreadId,
                                            isPrimaryBotChat: isPrimaryBotChat,
                                            allowPureEnglish: layout.lastUserWasPureEnglish,
                                            onStreamingTick: {
                                                handleStreamingTextChanged(proxy: proxy)
                                            }
                                        )
                                        .id("maus-active-stream-bubble")
                                    }

                                    // 属于当前流式回合的纯交互卡片固定锚定在活跃流式正文正下方，杜绝流式→落盘上下跳动
                                    if !streamPartition.trailingWidgets.isEmpty {
                                        ForEach(streamPartition.trailingWidgets) { widgetMsg in
                                            messageRow(
                                                widgetMsg,
                                                attachedWidgets: [],
                                                attachedMediaMessages: [],
                                                allowPureEnglish: layout.lastUserWasPureEnglish,
                                                latestAssistantId: latestAssistantId,
                                                activeFallbackConfirmMessageId: nil,
                                                supersededWidgetIds: supersededWidgetIds
                                            )
                                            .geometryGroup()
                                            .id(widgetMsg.id)
                                        }
                                    }
                                }

                                if let pending = threadState.pendingUploadBatch {
                                    LunaPendingUploadBubbleView(
                                        batch: pending,
                                        onRetry: {
                                            LunaHaptics.light()
                                            let tb = bot, tid = currentThreadId
                                            Task { _ = await maus.retryPendingUpload(to: tb, threadId: tid) }
                                        },
                                        onCancel: { maus.cancelPendingUpload(threadId: currentThreadId) }
                                    )
                                    .padding(.horizontal, 16).id("maus-pending-upload-\(pending.id)")
                                }

                                if threadState.isExpectingImagePreview || threadState.isExpectingWidgetCard || threadState.pendingMarkdownDocTitle != nil {
                                    LunaPendingMediaWidgetPlaceholderBar(
                                        expectingImage: threadState.isExpectingImagePreview,
                                        expectingWidget: threadState.isExpectingWidgetCard,
                                        pendingMarkdownDocTitle: threadState.pendingMarkdownDocTitle
                                    )
                                    .padding(.horizontal, 16)
                                    .padding(.leading, isPrimaryBotChat ? 35 : 14)
                                    .id("maus-pending-media-widget-placeholder")
                                }

                                if let live = effectiveLiveActivity {
                                    LunaLiveActivityBubble(
                                        botName: botDisplayName,
                                        activity: live,
                                        primaryAvatarState: isPrimaryBotChat ? primaryAvatarLiveState : nil,
                                        onRetry: live.isFailed ? retryFailedSend : nil,
                                        onDismissError: live.isFailed ? { sendErrorNotice = nil; threadState.clearLiveActivity() } : nil
                                    )
                                    .padding(.horizontal, 16).id("maus-live-activity-bubble")
                                }

                                #if os(macOS)
                                if contextDisplayState.shouldSuggestFreshTopic {
                                    HStack {
                                        LunaChatFreshTopicPill(botId: bot.id, threadId: currentThreadId, onFeedback: showContextToast)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 24)
                                }
                                #endif

                                Color.clear.frame(height: 16).id("maus-chat-bottom")
                                    .onAppear {
                                        isNearBottom = true
                                        hasUnreadBelow = false
                                        hasUserScrolledUpInThread = false
                                    }
                                    .onDisappear {
                                        if !LunaChatBottomAnchorPolicy.shouldIgnoreBottomDisappear(now: Date(), stickyBottomUntil: stickyBottomUntil) {
                                            isNearBottom = false
                                        }
                                    }
                            }
                            #if os(macOS)
                            .lunaReadableWidth(840)
                            .padding(.vertical, 20)
                            #else
                            .lunaReadableWidth(860)
                            .padding(.vertical, 14)
                            #endif
                        }
                        .defaultScrollAnchor(.bottom)
                        .scrollDismissesKeyboard(.interactively)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 10)
                                .onChanged { value in
                                    // 用户手指有任何明显垂直滑动时立即取消排队中的贴底校准，避免与列表滑动拉扯跳动
                                    if abs(value.translation.height) > 10 {
                                        bottomRecenterTask?.cancel()
                                    }
                                    // 用户手指下拉查看历史时立即解除贴底锁，绝不抢夺手势
                                    if value.translation.height > 12 {
                                        hasUserScrolledUpInThread = true
                                        if isNearBottom { isNearBottom = false }
                                        if stickyBottomUntil != .distantPast { stickyBottomUntil = .distantPast }
                                    }
                                }
                        )
                        .refreshable {
                            await maus.refreshBots()
                            await maus.loadMessages(threadId: currentThreadId, bypassCoalesce: true)
                            await maus.loadJob(threadId: currentThreadId)
                        }
                        .onAppear {
                            maus.preloadThreadFromDiskIfNeeded(threadId: currentThreadId)
                            if isThreadBusy && workingStartedAt == nil { workingStartedAt = Date() }
                            pinToBottomForSessionEntry(proxy)
                        }
                        .onChange(of: scenePhase) { _, newPhase in
                            guard newPhase == .active else { return }
                            let now = Date()
                            guard LunaChatBottomAnchorPolicy.shouldPinToBottomOnForegroundReturn(
                                isNearBottom: isNearBottom,
                                hasUserScrolledUp: hasUserScrolledUpInThread,
                                now: now,
                                stickyBottomUntil: stickyBottomUntil,
                                suppressAutoScrollUntil: suppressAutoScrollUntil
                            ) else { return }
                            stickyBottomUntil = max(stickyBottomUntil, now.addingTimeInterval(LunaChatBottomAnchorPolicy.initialEntryStickyDuration))
                            scrollToBottom(proxy, animated: false, throttled: false, force: false, recenterAfterLayout: true)
                        }
                        .onChange(of: scrollBottomWatchKey) { oldKey, newKey in
                            handleScrollBottomWatchKeyChanged(oldKey: oldKey, newKey: newKey, proxy: proxy)
                        }
                        .onChange(of: currentThreadId) { _, newTid in
                            visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize; hasUnreadBelow = false
                            pendingQuote = nil
                            highlightDismissTask?.cancel(); highlightedWidgetId = nil
                            hiddenPendingBannerSignature = nil
                            maus.preloadThreadFromDiskIfNeeded(threadId: newTid)
                            workingStartedAt = isThreadBusy ? Date() : nil
                            if pendingWidgetJumpThreadId == newTid, pendingWidgetJumpId != nil {
                                pendingWidgetJumpThreadId = nil
                                hasUserScrolledUpInThread = true
                                isNearBottom = false
                                stickyBottomUntil = .distantPast
                                bottomRecenterTask?.cancel()
                                suppressAutoScrollUntil = Date().addingTimeInterval(3.5)
                                widgetJumpToken &+= 1
                            } else {
                                widgetLocateTask?.cancel()
                                suppressAutoScrollUntil = .distantPast
                                pinToBottomForSessionEntry(proxy)
                            }
                        }
                        .onChange(of: isThreadBusy) { wasBusy, busy in
                            if isPrimaryBotChat {
                                BotAvatarSkinStore.shared.notifyPrimaryBusyTransition(isBusy: busy, failed: progressSnapshot.state == .failed)
                            }
                            if busy {
                                if workingStartedAt == nil { workingStartedAt = Date() }
                                if isNearBottom { scrollToBottom(proxy, animated: false, throttled: true) }
                            } else {
                                workingStartedAt = nil; evaluateAutoCompact()
                                if wasBusy, progressSnapshot.state != .failed {
                                    let tid = currentThreadId
                                    Task { await videoProjectStore.refresh(threadId: tid, force: true) }
                                }
                            }
                        }
                        .onChange(of: currentTask?.usage?.context?.tokens ?? 0) { _, tokens in
                            if tokens > 0 && !isThreadBusy { evaluateAutoCompact() }
                        }
                        .onChange(of: threadState.autoCompactNoticeToken) { _, _ in
                            if let notice = threadState.autoCompactNotice, !notice.isEmpty {
                                LunaHaptics.success(); showContextToast(.init(message: notice, isError: false))
                            }
                        }
                        .onChange(of: scrollRequestToken) { _, _ in
                            widgetLocateTask?.cancel()
                            suppressAutoScrollUntil = .distantPast
                            hasUserScrolledUpInThread = false
                            isNearBottom = true; hasUnreadBelow = false
                            stickyBottomUntil = max(stickyBottomUntil, Date().addingTimeInterval(LunaChatBottomAnchorPolicy.initialEntryStickyDuration))
                            scrollToBottom(proxy, animated: false, throttled: false, force: true, recenterAfterLayout: true)
                        }
                        .onChange(of: widgetJumpToken) { _, _ in
                            guard let widgetId = pendingWidgetJumpId else { return }
                            let needsExpandDelay = pendingWidgetJumpNeedsWindowExpand
                            pendingWidgetJumpNeedsWindowExpand = false
                            widgetLocateTask?.cancel()
                            hasUserScrolledUpInThread = true
                            isNearBottom = false
                            stickyBottomUntil = .distantPast
                            bottomRecenterTask?.cancel()
                            suppressAutoScrollUntil = Date().addingTimeInterval(3.5)

                            widgetLocateTask = Task { @MainActor in
                                if needsExpandDelay {
                                    try? await Task.sleep(for: .milliseconds(120))
                                    guard !Task.isCancelled else { return }
                                }
                                // 跨线程切换时等待目标线程消息加载就绪（最多约 1.5 秒）
                                var attempts = 0
                                while !messages.contains(where: { $0.id == widgetId }) && attempts < 15 {
                                    try? await Task.sleep(for: .milliseconds(100))
                                    guard !Task.isCancelled else { return }
                                    attempts += 1
                                }
                                // 目标在当前窗口之外时，主动展开历史窗口并等待布局稳定
                                if let idx = messages.firstIndex(where: { $0.id == widgetId }) {
                                    let needed = messages.count - idx + 20
                                    if needed > visibleWindowSize {
                                        visibleWindowSize = needed
                                        try? await Task.sleep(for: .milliseconds(120))
                                        guard !Task.isCancelled else { return }
                                    }
                                }

                                let rawRows = LunaInlineWidgetLayout.arrange(displayedMessages)
                                let streamPart = LunaInlineWidgetLayout.partitionForActiveStream(
                                    rows: rawRows,
                                    activeStreamTurnId: threadState.activeStreamBubble.turnId,
                                    activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                                    isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState.activeStreamBubble.hasVisibleStreamingText
                                )
                                let hostId = LunaInlineWidgetLayout.hostMessageId(
                                    forWidgetId: widgetId,
                                    in: streamPart.rows,
                                    trailingWidgets: streamPart.trailingWidgets
                                ) ?? widgetId
                                let anchorId = LunaInlineWidgetLayout.widgetAnchorId(for: widgetId)

                                // 阶段 1：先滚到 LazyVStack 的直接子视图宿主 ID，强制实例化宿主行及其内部卡片锚点
                                proxy.scrollTo(hostId, anchor: .center)
                                try? await Task.sleep(for: .milliseconds(110))
                                guard !Task.isCancelled else { return }

                                // 阶段 2：精准居中到目标待确认卡片，并触发 1.2 秒柔和呼吸高亮
                                withAnimation(.easeInOut(duration: 0.28)) {
                                    proxy.scrollTo(anchorId, anchor: .center)
                                }
                                flashWidgetHighlight(widgetId)

                                // 阶段 3：二次微调校准，消除懒加载高度估算变化造成的滚动偏移
                                try? await Task.sleep(for: .milliseconds(220))
                                guard !Task.isCancelled else { return }
                                withAnimation(.easeOut(duration: 0.16)) {
                                    proxy.scrollTo(anchorId, anchor: .center)
                                }
                            }
                        }
                        .onChange(of: effectiveLiveActivity) { _, next in
                            if next != nil && isNearBottom { scrollToBottom(proxy, animated: false, throttled: true) }
                        }

                        if !isNearBottom && !messages.isEmpty {
                            LunaChatScrollToBottomButton(hasUnreadBelow: hasUnreadBelow) { scrollRequestToken += 1 }
                                .padding(.trailing, 16).padding(.bottom, 14)
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }
                }
                #endif

                if let toast = contextToast {
                    LunaContextToastPill(feedback: toast) { withAnimation(.easeOut(duration: 0.18)) { contextToast = nil } }
                        .padding(.top, 10).padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity)).zIndex(10)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .layoutPriority(0)

            VStack(spacing: 0) {
                LunaChatComposerBar(
                    placeholder: "给 \(botDisplayName) 发消息…",
                    isBusy: isThreadBusy, isSending: threadState.isSending, photoPickerRequestToken: composerPhotoPickerToken,
                    focusRequestToken: composerFocusRequestToken,
                    pendingQuote: $pendingQuote,
                    textInjection: composerTextInjection,
                    onStartVoiceCall: ServerCapabilitiesStore.shared.supportsGeminiLive ? { showGeminiLiveCall = true } : nil,
                    onInterrupt: { LunaHaptics.light(); Task { await maus.interrupt(bot: bot, threadId: currentThreadId) } },
                    onSend: { text, imagesToSend, filesToSend in
                        let finalText = text
                        let silentContext: [String: Any]? = videoProjectStore.activeProject != nil
                            ? LunaVideoClientContextBuilder.build(preferences: videoParams, executionMode: videoExecutionMode)
                            : nil
                        let tid = currentThreadId, tb = bot
                        let hasMedia = !imagesToSend.isEmpty || !filesToSend.isEmpty
                        sendErrorNotice = nil
                        showNoModelGuideBanner = false
                        isNearBottom = true; hasUnreadBelow = false; hasUserScrolledUpInThread = false
                        stickyBottomUntil = Date().addingTimeInterval(hasMedia ? 6.0 : 2.5)
                        scrollRequestToken += 1
                        let ok = await maus.sendMessage(to: tb, threadId: tid, text: finalText, images: imagesToSend, files: filesToSend, clientContext: silentContext)
                        if ok && hasMedia {
                            stickyBottomUntil = Date().addingTimeInterval(3.0)
                            scrollRequestToken += 1
                        }
                        if !ok {
                            if maus.threadState(for: tid).pendingUploadBatch != nil { return nil }
                            let rawErr = maus.lastError ?? ""
                            if handlePossibleNoModelError(rawErr) { return nil }
                            let err = rawErr.isEmpty ? "发送失败，输入内容已自动保留，请检查网络后重试。" : rawErr
                            sendErrorNotice = err; return err
                        }
                        return nil
                    }
                )
                #if os(macOS)
                .lunaReadableWidth(840)
                #else
                .lunaReadableWidth(860)
                #endif
            }
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .background(LunaColors.background)
            .layoutPriority(10)
            .zIndex(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LunaColors.background).lunaHideRootTabBar(!embedded)
        .navigationTitle(embedded ? "" : botDisplayName).navigationBarTitleDisplayMode(.inline)
        #if os(macOS)
        .toolbar { macUnifiedToolbarContent }
        #endif
        .sheet(isPresented: $showHiddenProcessSheet) { LunaChatHiddenProcessSheet(items: hiddenProcessMessages) { showHiddenProcessSheet = false } }
        #if !os(macOS)
        .sheet(isPresented: $showQuickModelPicker) {
            LunaQuickModelPickerSheet(
                bot: bot,
                threadId: currentThreadId,
                onModelChanged: { msg in showNoModelGuideBanner = false; showContextToast(.init(message: msg, isError: false)) },
                onOpenFullEditor: { showModelEditor = true }
            )
        }
        #endif
        .sheet(isPresented: $showModelSourcesSheet) {
            NavigationStack {
                LunaModelSourcesView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showModelSourcesSheet = false; showNoModelGuideBanner = false } } }
            }
            .lunaAdaptiveSheetFrame(minWidth: 500, minHeight: 540)
        }
        .sheet(isPresented: $showModelEditor) {
            LunaMausBotModelEditorSheet(bot: bot) { msg in
                showContextToast(.init(message: msg, isError: false))
            }
        }
        #if !os(macOS)
        .sheet(isPresented: $showThreadSwitcherSheet) {
            LunaChatThreadSwitcherSheet(
                bot: bot, botDisplayName: botDisplayName, currentThreadId: currentThreadId,
                activeTasks: visibleThreadTasks, closedTasks: closedThreadTasks, hiddenProcessCount: hiddenProcessMessages.count,
                onSelectThread: { switchThread(to: $0); showThreadSwitcherSheet = false },
                onCloseTask: handleCloseThread, onReopenTask: handleReopenThread,
                onCreateNew: { showThreadSwitcherSheet = false; showNewTaskSheet = true },
                onInspectHiddenProcess: hiddenProcessMessages.isEmpty ? nil : { showThreadSwitcherSheet = false; showHiddenProcessSheet = true },
                onDismiss: { showThreadSwitcherSheet = false }
            )
        }
        #endif
        .sheet(isPresented: $showNewTaskSheet) {
            LunaChatNewTaskSheet(botId: bot.id, botDisplayName: botDisplayName, onCreated: { selectedThreadId = $0; showNewTaskSheet = false }, onCancel: { showNewTaskSheet = false })
        }
        .sheet(isPresented: $showAvatarSkinPicker) {
            LunaAvatarSkinPickerSheet()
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
        #if os(iOS)
        .fullScreenCover(isPresented: $showGeminiLiveCall) {
            LunaGeminiLiveCallView(
                botDisplayName: botDisplayName,
                threadId: currentThreadId,
                botId: bot.id,
                onRefreshChatThread: {
                    let tid = currentThreadId
                    await maus.loadMessages(
                        threadId: tid,
                        limit: LunaChatPaginationPolicy.defaultPageSize,
                        tail: LunaChatPaginationPolicy.defaultPageSize,
                        bypassCoalesce: true,
                        bypassETagCache: true
                    )
                    isNearBottom = true
                    hasUserScrolledUpInThread = false
                    hasUnreadBelow = false
                    stickyBottomUntil = Date().addingTimeInterval(2.5)
                    scrollRequestToken += 1
                },
                onDismiss: { showGeminiLiveCall = false }
            )
        }
        #else
        .sheet(isPresented: $showGeminiLiveCall) {
            LunaGeminiLiveCallView(
                botDisplayName: botDisplayName,
                threadId: currentThreadId,
                botId: bot.id,
                onRefreshChatThread: {
                    let tid = currentThreadId
                    await maus.loadMessages(
                        threadId: tid,
                        limit: LunaChatPaginationPolicy.defaultPageSize,
                        tail: LunaChatPaginationPolicy.defaultPageSize,
                        bypassCoalesce: true,
                        bypassETagCache: true
                    )
                    isNearBottom = true
                    hasUserScrolledUpInThread = false
                    hasUnreadBelow = false
                    stickyBottomUntil = Date().addingTimeInterval(2.5)
                    scrollRequestToken += 1
                },
                onDismiss: { showGeminiLiveCall = false }
            )
            .frame(minWidth: 440, minHeight: 620)
        }
        #endif
        .task(id: currentThreadId) {
            await videoProjectStore.refresh(threadId: currentThreadId)
        }
        .toolbar { if !embedded { ToolbarItem(placement: .topBarTrailing) { LunaNetworkTrafficLightButton(style: .toolbarItem) } } }
        #if os(macOS)
        .inspector(isPresented: Binding(get: { router.showChatInspector }, set: { router.showChatInspector = $0 })) {
            macChatInspectorPanel
                .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
        }
        #endif
        .onChange(of: router.primaryNavigationNonce) { _, _ in
            if maus.isPrimaryBot(bot) {
                switchThread(to: (router.pendingPrimaryThreadId?.isEmpty == false) ? router.pendingPrimaryThreadId! : bot.activeThreadId)
                consumePendingIntentComposerAction()
                consumePendingWidgetHighlightIfNeeded()
            }
        }
        .onChange(of: router.pendingComposerFocusNonce) { _, _ in
            if maus.isPrimaryBot(bot) { consumePendingIntentComposerAction() }
        }
        .onChange(of: router.pendingVoiceCallNonce) { _, _ in
            if maus.isPrimaryBot(bot) { consumePendingIntentVoiceAction() }
        }
        .onChange(of: router.widgetHighlightNonce) { _, _ in
            consumePendingWidgetHighlightIfNeeded()
        }
        .onAppear {
            consumePendingWidgetHighlightIfNeeded()
        }
        .onChange(of: maus.connectionHealth) { _, nextHealth in
            switch nextHealth {
            case .red:
                wasDisconnected = true
                if disconnectedSince == nil { disconnectedSince = Date() }
            case .yellow:
                break
            case .green:
                let offlineDuration = disconnectedSince.map { Date().timeIntervalSince($0) } ?? 0
                disconnectedSince = nil
                guard wasDisconnected else { return }
                wasDisconnected = false
                guard offlineDuration >= 3.0 else { return }
                let tid = currentThreadId, tb = bot
                guard !tid.isEmpty else { return }
                maus.scheduleCoalescedMessageRefresh(threadId: tid, bypassETag: false)
                Task {
                    if let pending = maus.threadState(for: tid).pendingUploadBatch, !pending.isUploading, pending.hasFailure {
                        _ = await maus.retryPendingUpload(to: tb, threadId: tid)
                    }
                }
            }
        }
        .onChange(of: initialBot.id) { _, _ in switchThread(to: (initialThreadId?.isEmpty == false) ? initialThreadId! : bot.activeThreadId) }
        .onChange(of: initialThreadId) { _, newTid in switchThread(to: (newTid?.isEmpty == false) ? newTid! : bot.activeThreadId) }
        .task(id: currentThreadId) {
            let tid = currentThreadId
            guard !tid.isEmpty else { return }
            let beforeCount = messages.count
            let beforeLastId = messages.last?.id
            maus.setActiveThreadForLiveUpdates(tid)
            async let m: Void = maus.loadMessages(threadId: tid)
            async let j: Void = maus.loadJob(threadId: tid)
            _ = await (m, j)
            guard !Task.isCancelled, currentThreadId == tid else { return }
            let now = Date()
            let currentFocus: LunaChatScrollFocusState = (isNearBottom && !hasUserScrolledUpInThread) ? .followingBottom : .readingHistory
            if LunaChatCollectionAnchorPolicy.shouldFollowAfterThreadHydration(
                focusState: currentFocus,
                hasUserScrolledUp: hasUserScrolledUpInThread
            ),
               LunaChatFileCardStabilityPolicy.shouldRecenterAfterThreadFetch(
                beforeCount: beforeCount,
                afterCount: messages.count,
                beforeLastId: beforeLastId,
                afterLastId: messages.last?.id,
                isNearBottom: isNearBottom,
                hasUserScrolledUp: hasUserScrolledUpInThread
            ),
               LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(
                   isNearBottom: isNearBottom,
                   now: now,
                   stickyBottomUntil: stickyBottomUntil,
                   suppressAutoScrollUntil: suppressAutoScrollUntil,
                   force: false
               ) {
                scrollRequestToken &+= 1
            }
        }
        .onAppear {
            maus.preloadThreadFromDiskIfNeeded(threadId: currentThreadId)
            threadState.syncFallbackConfirmLatch(fallbackResolution.nextLatch)
            if maus.isPrimaryBot(bot) {
                consumePendingIntentComposerAction()
                consumePendingIntentVoiceAction()
            }
        }
        .onChange(of: fallbackResolution.nextLatch) { _, nextLatch in
            threadState.syncFallbackConfirmLatch(nextLatch)
        }
        .onDisappear {
            contextToastDismissTask?.cancel()
            highlightDismissTask?.cancel()
            bottomRecenterTask?.cancel()
            maus.clearActiveThreadForLiveUpdates(ifMatching: currentThreadId)
        }
        .userActivity(LunaHandoffActivityType.chat, element: activeHandoffPayload) { payload, activity in
            LunaHandoffCodec.configure(activity, with: payload)
        }
    }

    private func consumePendingIntentComposerAction() {
        if let prefill = router.consumePendingComposerPrefill(), !prefill.isEmpty {
            router.pendingComposerFocusNonce = 0
            composerTextInjection = LunaComposerTextInjection(text: prefill, replaceTrailingAt: false)
            composerFocusRequestToken &+= 1
            return
        }
        if router.pendingComposerFocusNonce > 0 {
            router.pendingComposerFocusNonce = 0
            composerFocusRequestToken &+= 1
        }
    }

    private func consumePendingIntentVoiceAction() {
        guard router.pendingVoiceCallNonce > 0 else { return }
        router.pendingVoiceCallNonce = 0
        if ServerCapabilitiesStore.shared.supportsGeminiLive {
            showGeminiLiveCall = true
        } else {
            composerFocusRequestToken &+= 1
        }
    }

    private func consumePendingWidgetHighlightIfNeeded() {
        guard router.matchesPendingWidgetHighlight(botId: bot.id) else { return }
        let targetTid = router.pendingHighlightWidgetThreadId
        let targetMsgId = router.pendingHighlightWidgetMessageId
        guard targetTid != nil || targetMsgId != nil else { return }
        if let targetTid, !targetTid.isEmpty, targetTid != currentThreadId {
            guard maus.isPrimaryBot(bot) else { return }
            switchThread(to: targetTid)
        }
        Task { @MainActor in
            var resolvedId = targetMsgId
            if resolvedId == nil {
                var attempts = 0
                while maus.pendingWidgets(for: currentThreadId).isEmpty && attempts < 15 {
                    try? await Task.sleep(for: .milliseconds(100))
                    attempts += 1
                }
                resolvedId = maus.pendingWidgets(for: currentThreadId).last?.id
            }
            if let widgetId = resolvedId, !widgetId.isEmpty {
                pendingWidgetJumpId = widgetId
                widgetJumpToken &+= 1
            }
            if router.matchesPendingWidgetHighlight(botId: bot.id) {
                router.clearPendingWidgetHighlight()
            }
        }
    }

    func issueCollectionScroll(_ target: LunaChatScrollCommand.Target) {
        collectionScrollCommandNonce &+= 1
        collectionScrollCommand = LunaChatScrollCommand(nonce: collectionScrollCommandNonce, target: target)
    }

    func triggerLoadOlderHistory(earlierHiddenCount: Int) {
        let pageSize = LunaChatPaginationPolicy.defaultPageSize
        if earlierHiddenCount > 0 {
            visibleWindowSize += pageSize
            return
        }
        guard threadState.hasMoreHistory, !threadState.isLoadingOlderHistory else { return }
        let tid = currentThreadId
        Task {
            let added = await maus.loadOlderMessages(threadId: tid, pageSize: pageSize)
            if added > 0, currentThreadId == tid {
                visibleWindowSize = max(visibleWindowSize + added, messages.count)
            }
        }
    }

    #if os(iOS)
    @ViewBuilder
    func iosChatCollectionContainer(
        layout: LunaChatLayoutSnapshot,
        englishMap: [String: Bool],
        activeFallbackConfirmMessageId: String?
    ) -> some View {
        let canLoadMoreOlder = layout.earlierHiddenCount > 0 || (threadState.hasMoreHistory && !messages.isEmpty)
        let collectionEntries = buildCollectionEntries(
            layout: layout,
            englishMap: englishMap,
            activeFallbackConfirmMessageId: activeFallbackConfirmMessageId,
            canLoadMoreOlder: canLoadMoreOlder
        )
        ZStack(alignment: .bottomTrailing) {
            LunaChatCollectionView(
                threadId: currentThreadId,
                entries: collectionEntries,
                messageIds: layout.displayRows.map(\.message.id),
                canLoadMoreOlder: canLoadMoreOlder,
                isLoadingOlder: threadState.isLoadingOlderHistory,
                scrollCommand: collectionScrollCommand,
                bridge: collectionBridge,
                onNearBottomChanged: { near in
                    if isNearBottom != near { isNearBottom = near }
                    if near {
                        if hasUnreadBelow { hasUnreadBelow = false }
                        if unreadBelowCount != 0 { unreadBelowCount = 0 }
                        if hasUserScrolledUpInThread { hasUserScrolledUpInThread = false }
                        if visibleWindowSize > LunaChatPaginationPolicy.defaultPageSize {
                            visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
                        }
                    }
                },
                onUserScrolledUp: {
                    hasUserScrolledUpInThread = true
                    if isNearBottom { isNearBottom = false }
                },
                onUnreadBelowDetected: { delta in
                    unreadBelowCount += max(1, delta)
                    if !hasUnreadBelow { hasUnreadBelow = true }
                },
                onLoadOlder: {
                    triggerLoadOlderHistory(earlierHiddenCount: layout.earlierHiddenCount)
                },
                onRefresh: {
                    await maus.refreshBots()
                    await maus.loadMessages(threadId: currentThreadId, bypassCoalesce: true)
                    await maus.loadJob(threadId: currentThreadId)
                }
            )
            .onAppear {
                lastKnownMessageIdsForWindow = messages.map(\.id)
                maus.preloadThreadFromDiskIfNeeded(threadId: currentThreadId)
                if isThreadBusy && workingStartedAt == nil { workingStartedAt = Date() }
            }
            .onChange(of: messages.map(\.id)) { _, newIds in
                let oldTotal = lastKnownMessageIdsForWindow.count
                let appended = LunaChatCollectionAnchorPolicy.appendedTailMessageCount(
                    oldMessageIds: lastKnownMessageIdsForWindow,
                    newMessageIds: newIds
                )
                lastKnownMessageIdsForWindow = newIds
                guard appended > 0, (hasUserScrolledUpInThread || !isNearBottom) else { return }
                let nextWindow = LunaChatCollectionAnchorPolicy.reconcileVisibleWindow(
                    currentWindow: visibleWindowSize,
                    defaultPageSize: LunaChatPaginationPolicy.defaultPageSize,
                    oldTotal: oldTotal,
                    newTotal: newIds.count,
                    focusState: .readingHistory
                )
                if nextWindow != visibleWindowSize {
                    visibleWindowSize = nextWindow
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active, !hasUserScrolledUpInThread, isNearBottom else { return }
                collectionBridge.pinToBottomIfPinned(animated: false)
            }
            .onChange(of: currentThreadId) { _, newTid in
                visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
                hasUnreadBelow = false
                unreadBelowCount = 0
                lastKnownMessageIdsForWindow = messages.map(\.id)
                pendingQuote = nil
                highlightDismissTask?.cancel(); highlightedWidgetId = nil
                hiddenPendingBannerSignature = nil
                maus.preloadThreadFromDiskIfNeeded(threadId: newTid)
                workingStartedAt = isThreadBusy ? Date() : nil
                if pendingWidgetJumpThreadId == newTid, pendingWidgetJumpId != nil {
                    pendingWidgetJumpThreadId = nil
                    hasUserScrolledUpInThread = true
                    isNearBottom = false
                    widgetJumpToken &+= 1
                } else {
                    widgetLocateTask?.cancel()
                    hasUserScrolledUpInThread = false
                    isNearBottom = true
                }
            }
            .onChange(of: isThreadBusy) { wasBusy, busy in
                if isPrimaryBotChat {
                    BotAvatarSkinStore.shared.notifyPrimaryBusyTransition(isBusy: busy, failed: progressSnapshot.state == .failed)
                }
                if busy {
                    if workingStartedAt == nil { workingStartedAt = Date() }
                    if isNearBottom { collectionBridge.pinToBottomIfPinned(animated: false) }
                } else {
                    workingStartedAt = nil; evaluateAutoCompact()
                    if wasBusy, progressSnapshot.state != .failed {
                        let tid = currentThreadId
                        Task { await videoProjectStore.refresh(threadId: tid, force: true) }
                    }
                }
            }
            .onChange(of: currentTask?.usage?.context?.tokens ?? 0) { _, tokens in
                if tokens > 0 && !isThreadBusy { evaluateAutoCompact() }
            }
            .onChange(of: threadState.autoCompactNoticeToken) { _, _ in
                if let notice = threadState.autoCompactNotice, !notice.isEmpty {
                    LunaHaptics.success(); showContextToast(.init(message: notice, isError: false))
                }
            }
            .onChange(of: scrollRequestToken) { _, _ in
                widgetLocateTask?.cancel()
                hasUserScrolledUpInThread = false
                isNearBottom = true; hasUnreadBelow = false; unreadBelowCount = 0
                issueCollectionScroll(.bottom(animated: false))
            }
            .onChange(of: widgetJumpToken) { _, _ in
                guard let widgetId = pendingWidgetJumpId else { return }
                let needsExpandDelay = pendingWidgetJumpNeedsWindowExpand
                pendingWidgetJumpNeedsWindowExpand = false
                widgetLocateTask?.cancel()
                hasUserScrolledUpInThread = true
                isNearBottom = false

                widgetLocateTask = Task { @MainActor in
                    if needsExpandDelay {
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                    }
                    var attempts = 0
                    while !messages.contains(where: { $0.id == widgetId }) && attempts < 15 {
                        try? await Task.sleep(for: .milliseconds(100))
                        guard !Task.isCancelled else { return }
                        attempts += 1
                    }
                    if let idx = messages.firstIndex(where: { $0.id == widgetId }) {
                        let needed = messages.count - idx + 20
                        if needed > visibleWindowSize {
                            visibleWindowSize = needed
                            try? await Task.sleep(for: .milliseconds(80))
                            guard !Task.isCancelled else { return }
                        }
                    }
                    let rawRows = LunaInlineWidgetLayout.arrange(displayedMessages)
                    let streamPart = LunaInlineWidgetLayout.partitionForActiveStream(
                        rows: rawRows,
                        activeStreamTurnId: threadState.activeStreamBubble.turnId,
                        activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                        isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState.activeStreamBubble.hasVisibleStreamingText
                    )
                    let hostId = LunaInlineWidgetLayout.hostMessageId(
                        forWidgetId: widgetId,
                        in: streamPart.rows,
                        trailingWidgets: streamPart.trailingWidgets
                    ) ?? widgetId
                    issueCollectionScroll(.item(id: .message(hostId), animated: true))
                    flashWidgetHighlight(widgetId)
                }
            }
            .onChange(of: effectiveLiveActivity) { _, next in
                if next != nil && isNearBottom { collectionBridge.pinToBottomIfPinned(animated: false) }
            }

            if !isNearBottom && !messages.isEmpty {
                LunaChatScrollToBottomButton(
                    hasUnreadBelow: hasUnreadBelow,
                    unreadCount: unreadBelowCount,
                    isStreamingOrWorking: isThreadBusy || threadState.activeStreamBubble.hasVisibleStreamingText
                ) {
                    hasUserScrolledUpInThread = false
                    isNearBottom = true
                    hasUnreadBelow = false
                    unreadBelowCount = 0
                    issueCollectionScroll(.bottom(animated: true))
                }
                .padding(.trailing, 16).padding(.bottom, 14)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
    }

    func buildCollectionEntries(
        layout: LunaChatLayoutSnapshot,
        englishMap: [String: Bool],
        activeFallbackConfirmMessageId: String?,
        canLoadMoreOlder: Bool
    ) -> [LunaChatCollectionEntry] {
        var entries: [LunaChatCollectionEntry] = []
        let displayRows = layout.displayRows
        entries.reserveCapacity(displayRows.count + 6)

        if showNoModelGuideBanner {
            entries.append(LunaChatCollectionEntry(id: .banner("no-model"), signature: 1) {
                noModelGuideCard.padding(.horizontal, 16)
            })
        } else if let sendErr = sendErrorNotice, !sendErr.isEmpty, effectiveLiveActivity?.isFailed != true {
            var h = Hasher(); h.combine(sendErr)
            entries.append(LunaChatCollectionEntry(id: .banner("send-error"), signature: h.finalize()) {
                LunaNoticeBanner(title: "发送未成功", message: sendErr, tone: .danger).padding(.horizontal, 16)
            })
        } else if messages.isEmpty, let err = maus.lastError, !err.isEmpty {
            var h = Hasher(); h.combine(err)
            entries.append(LunaChatCollectionEntry(id: .banner("conn-error"), signature: h.finalize()) {
                LunaNoticeBanner(title: "连接提示", message: err, tone: .warning).padding(.horizontal, 16)
            })
        }

        if canLoadMoreOlder || threadState.isLoadingOlderHistory {
            var h = Hasher()
            h.combine(threadState.isLoadingOlderHistory)
            h.combine(layout.earlierHiddenCount)
            h.combine(threadState.hasMoreHistory)
            let isLoadingOlderNow = threadState.isLoadingOlderHistory
            let hiddenCount = layout.earlierHiddenCount
            entries.append(LunaChatCollectionEntry(id: .loadOlderHeader, signature: h.finalize()) {
                
                    HStack {
                        Spacer()
                        if isLoadingOlderNow {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("正在加载更早历史…").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                        } else {
                            Button {
                                LunaHaptics.light()
                                triggerLoadOlderHistory(earlierHiddenCount: hiddenCount)
                            } label: {
                                Label(
                                    hiddenCount > 0
                                        ? "加载更早 \(min(hiddenCount, LunaChatPaginationPolicy.defaultPageSize)) 条历史（共 \(hiddenCount) 条）"
                                        : "上滑或点此加载更早历史",
                                    systemImage: "clock.arrow.circlepath"
                                )
                                .font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(LunaColors.secondaryBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 2)
                
            })
        }

        if messages.isEmpty && !threadState.activeStreamBubble.isActive {
            let isLoadingNow = threadState.isLoading
            var h = Hasher()
            h.combine(isLoadingNow)
            h.combine(bot.id)
            h.combine(currentThreadId)
            entries.append(LunaChatCollectionEntry(id: .emptyState, signature: h.finalize()) {
                
                    Group {
                        if isLoadingNow {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在同步历史对话…").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(32)
                        } else {
                            emptyConversationCard.padding(.horizontal, 16)
                        }
                    }
                
            })
        } else {
            let latestAssistantId = layout.latestAssistantId
            let lastMsgId = messages.last?.id
            let jobActive = currentJob?.isActive == true
            let supersededWidgetIds = LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)
            let streamPartition = LunaInlineWidgetLayout.partitionForActiveStream(
                rows: displayRows,
                activeStreamTurnId: threadState.activeStreamBubble.turnId,
                activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState.activeStreamBubble.hasVisibleStreamingText
            )
            for row in streamPartition.rows {
                let msg = row.message
                let isStreamingMsg = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
                    messageId: msg.id,
                    isUser: msg.isUser,
                    turnTerminal: msg.turnTerminal,
                    isLatestMessage: msg.id == lastMsgId,
                    isCurrentThreadJobActive: jobActive
                )
                let isLatestAssistant = msg.id == latestAssistantId
                let isExpanded = expandedDigestIds.contains(msg.id)
                let isQuoted = pendingQuote?.messageId == msg.id
                let isCopied = copiedMessageId == msg.id
                let isFallbackActive = activeFallbackConfirmMessageId == msg.id
                let activeHighlight: String? = {
                    guard let hid = highlightedWidgetId else { return nil }
                    if hid == msg.id || row.attachedWidgets.contains(where: { $0.id == hid }) { return hid }
                    return nil
                }()
                let baseRecord = msg.isCompaction ? nil : threadState.completedProcessRecord(for: msg, digestsByTurnId: maus.digestsByTurnId)

                var h = Hasher()
                h.combine(msg)
                h.combine(row.attachedWidgets)
                h.combine(row.attachedMediaMessages)
                h.combine(englishMap[msg.id] ?? false)
                h.combine(isLatestAssistant)
                h.combine(isStreamingMsg)
                h.combine(isFallbackActive)
                h.combine(isExpanded)
                h.combine(isQuoted)
                h.combine(isCopied)
                h.combine(activeHighlight)
                h.combine(baseRecord?.steps.count ?? -1)
                h.combine(baseRecord?.steps.last?.id)
                h.combine(baseRecord?.steps.last?.title)
                if isStreamingMsg || isLatestAssistant {
                    h.combine(primaryAvatarLiveState)
                }
                if isStreamingMsg {
                    h.combine(progressSnapshot)
                }
                if isFallbackActive {
                    h.combine(threadState.isSending)
                }
                let rowSupersededWidgets: Set<String> = {
                    guard !supersededWidgetIds.isEmpty else { return [] }
                    var ids = Set<String>()
                    if supersededWidgetIds.contains(msg.id) { ids.insert(msg.id) }
                    for w in row.attachedWidgets where supersededWidgetIds.contains(w.id) {
                        ids.insert(w.id)
                    }
                    return ids
                }()
                if !rowSupersededWidgets.isEmpty {
                    for sid in rowSupersededWidgets.sorted() {
                        h.combine(sid)
                    }
                }

                entries.append(LunaChatCollectionEntry(id: .message(msg.id), signature: h.finalize()) {
                    
                        messageRow(
                            msg,
                            attachedWidgets: row.attachedWidgets,
                            attachedMediaMessages: row.attachedMediaMessages,
                            allowPureEnglish: englishMap[msg.id] ?? false,
                            latestAssistantId: latestAssistantId,
                            activeFallbackConfirmMessageId: activeFallbackConfirmMessageId,
                            supersededWidgetIds: rowSupersededWidgets
                        )
                    
                })
            }

            if threadState.activeStreamBubble.isActive {
                var h = Hasher()
                h.combine(currentThreadId)
                h.combine(bot.id)
                h.combine(layout.lastUserWasPureEnglish)
                let bubbleRef = threadState.activeStreamBubble
                let botSnap = bot
                let tidSnap = currentThreadId
                let primarySnap = isPrimaryBotChat
                let pureEngSnap = layout.lastUserWasPureEnglish
                let bridgeRef = collectionBridge
                entries.append(LunaChatCollectionEntry(id: .activeStream(tidSnap), signature: h.finalize()) {
                    
                        LunaActiveStreamingBubbleRow(
                            bubble: bubbleRef,
                            bot: botSnap,
                            threadId: tidSnap,
                            isPrimaryBotChat: primarySnap,
                            allowPureEnglish: pureEngSnap,
                            onStreamingTick: {
                                bridgeRef.pinToBottomIfPinned(animated: false)
                            }
                        )
                    
                })
            }

            // 属于当前流式回合的纯交互卡片固定锚定在活跃流式正文正下方，杜绝流式→落盘上下跳动
            for widgetMsg in streamPartition.trailingWidgets {
                let isQuoted = pendingQuote?.messageId == widgetMsg.id
                let isCopied = copiedMessageId == widgetMsg.id
                let activeHighlight: String? = (highlightedWidgetId == widgetMsg.id) ? widgetMsg.id : nil
                let isSuperseded = supersededWidgetIds.contains(widgetMsg.id)
                var h = Hasher()
                h.combine(widgetMsg)
                h.combine(isQuoted)
                h.combine(isCopied)
                h.combine(activeHighlight)
                h.combine(isSuperseded)
                let widgetRowSuperseded: Set<String> = isSuperseded ? [widgetMsg.id] : []
                entries.append(LunaChatCollectionEntry(id: .message(widgetMsg.id), signature: h.finalize()) {
                    messageRow(
                        widgetMsg,
                        attachedWidgets: [],
                        attachedMediaMessages: [],
                        allowPureEnglish: layout.lastUserWasPureEnglish,
                        latestAssistantId: latestAssistantId,
                        activeFallbackConfirmMessageId: nil,
                        supersededWidgetIds: widgetRowSuperseded
                    )
                })
            }
        }

        if let pending = threadState.pendingUploadBatch {
            var h = Hasher()
            h.combine(pending.id)
            h.combine(pending.isUploading)
            h.combine(pending.hasFailure)
            h.combine(pending.items.count)
            h.combine(Int((pending.overallFraction * 100).rounded()))
            h.combine(pending.overallError)
            entries.append(LunaChatCollectionEntry(id: .pendingUpload(pending.id), signature: h.finalize()) {
                
                    LunaPendingUploadBubbleView(
                        batch: pending,
                        onRetry: {
                            LunaHaptics.light()
                            let tb = bot, tid = currentThreadId
                            Task { _ = await maus.retryPendingUpload(to: tb, threadId: tid) }
                        },
                        onCancel: { maus.cancelPendingUpload(threadId: currentThreadId) }
                    )
                    .padding(.horizontal, 16)
                
            })
        }

        if threadState.isExpectingImagePreview || threadState.isExpectingWidgetCard || threadState.pendingMarkdownDocTitle != nil {
            var h = Hasher()
            h.combine(threadState.isExpectingImagePreview)
            h.combine(threadState.isExpectingWidgetCard)
            h.combine(threadState.pendingMarkdownDocTitle)
            let expImg = threadState.isExpectingImagePreview
            let expWid = threadState.isExpectingWidgetCard
            let pendingTitle = threadState.pendingMarkdownDocTitle
            let primarySnap = isPrimaryBotChat
            entries.append(LunaChatCollectionEntry(id: .pendingMediaPlaceholder, signature: h.finalize()) {
                
                    LunaPendingMediaWidgetPlaceholderBar(
                        expectingImage: expImg,
                        expectingWidget: expWid,
                        pendingMarkdownDocTitle: pendingTitle
                    )
                    .padding(.horizontal, 16)
                    .padding(.leading, primarySnap ? 35 : 14)
                
            })
        }

        if let live = effectiveLiveActivity {
            var h = Hasher()
            h.combine(live.id)
            h.combine(live.currentStatusText)
            h.combine(live.isFailed)
            h.combine(live.steps.count)
            h.combine(live.steps.last?.id)
            h.combine(live.steps.last?.isDone)
            if isPrimaryBotChat { h.combine(primaryAvatarLiveState) }
            entries.append(LunaChatCollectionEntry(id: .liveActivity, signature: h.finalize()) {
                
                    LunaLiveActivityBubble(
                        botName: botDisplayName,
                        activity: live,
                        primaryAvatarState: isPrimaryBotChat ? primaryAvatarLiveState : nil,
                        onRetry: live.isFailed ? retryFailedSend : nil,
                        onDismissError: live.isFailed ? { sendErrorNotice = nil; threadState.clearLiveActivity() } : nil
                    )
                    .padding(.horizontal, 16)
                
            })
        }

        return entries
    }
    #endif

    #if os(macOS)
    @ViewBuilder
    var macChatInspectorPanel: some View {
        let activeTasks = Array(maus.trackedActiveTasks.values.prefix(5))
        let latestAssistantMessage = threadState.messages.last(where: { !$0.isUser && !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("双栏详情", systemImage: "sidebar.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Button {
                    withAnimation(LunaMotion.snappy) {
                        router.showChatInspector = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(LunaColors.surfaceElevated, in: Circle())
                }
                .buttonStyle(.plain)
                .help("关闭右侧双栏 (⌘\\)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !activeTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("正在进行的任务")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.tertiaryText)
                            ForEach(activeTasks, id: \.threadId) { task in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(LunaColors.warning)
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(task.botName)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(LunaColors.primaryText)
                                        if !task.taskTitle.isEmpty {
                                            Text(task.taskTitle)
                                                .font(.caption2)
                                                .foregroundStyle(LunaColors.secondaryText)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("最新回复速览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.tertiaryText)
                            Spacer()
                            if let msg = latestAssistantMessage, let text = msg.text, !text.isEmpty {
                                Button {
                                    LunaAppServices.shared.copyToClipboard(text, successHaptic: true)
                                    showContextToast(.init(message: "已复制完整回复", isError: false))
                                } label: {
                                    Label("复制全文", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }

                        if let msg = latestAssistantMessage, let text = msg.text, !text.isEmpty {
                            LunaMarkdownView(text: text, isUser: false)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .textSelection(.enabled)
                        } else {
                            Text("对话开始后，这里会同步展示最新报告、表格和文档全文，方便左聊右看。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(14)
            }
        }
        .background(LunaColors.background)
    }
    #endif

}
