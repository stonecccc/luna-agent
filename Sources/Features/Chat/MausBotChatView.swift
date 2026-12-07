import SwiftUI

// MARK: - OpenMausBot 深度原生对话视图（极简主会话，聚焦主 Bot 对话）

public struct LunaMausBotChatView: View {
    let initialBot: LunaMausBot, initialThreadId: String?, embedded: Bool
    let onOpenSettings: (() -> Void)?, onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?

    private var maus = LunaMausBotStore.shared
    private var workspaceModeStore = LunaChatWorkspaceModeStore.shared
    private var videoStudioStore = LunaVideoStudioModeStore.shared
    private var videoProjectStore = LunaVideoProjectStore.shared
    @State private var router = AppRouter.shared
    @State private var selectedThreadId: String
    @State private var expandedDigestIds: Set<String> = []
    @State private var copiedMessageId: String? = nil
    @State private var showQuickModelPicker = false
    @State private var showModelEditor = false
    @State private var showNoModelGuideBanner = false
    @State private var showModelSourcesSheet = false
    @State private var isRetryingConnection = false
    @State private var showThreadSwitcherSheet = false
    @State private var showNewTaskSheet = false
    @State private var showHiddenProcessSheet = false
    @State private var sendErrorNotice: String? = nil
    @State private var contextToast: LunaContextActionFeedback? = nil
    @State private var contextToastDismissTask: Task<Void, Never>? = nil
    @State private var scrollRequestToken = 0
    @State private var widgetJumpToken = 0
    @State private var pendingWidgetJumpId: String? = nil
    @State private var pendingWidgetJumpThreadId: String? = nil
    @State private var pendingWidgetJumpNeedsWindowExpand = false
    @State private var widgetLocateTask: Task<Void, Never>? = nil
    @State private var suppressAutoScrollUntil: Date = .distantPast
    @State private var stickyBottomUntil: Date = .distantPast
    @State private var bottomRecenterTask: Task<Void, Never>? = nil
    @State private var highlightedWidgetId: String? = nil
    @State private var highlightDismissTask: Task<Void, Never>? = nil
    @State private var hiddenPendingBannerSignature: String? = nil
    @State private var dismissedInterruptedBannerSignature: String? = nil
    @State private var interruptedResumeBannerText: String? = nil
    @State private var interruptedResumeBannerTask: Task<Void, Never>? = nil
    @State private var visibleWindowSize = 60
    @State private var composerPhotoPickerToken = 0
    @State private var composerFocusRequestToken = 0
    @State private var workingStartedAt: Date? = nil
    @State private var lastAutoScrollAt: Date = .distantPast
    @State private var isNearBottom = true
    @State private var hasUnreadBelow = false
    @State private var wasDisconnected = false
    @State private var videoParams = LunaVideoCreativeParams()
    @State private var showVideoStudioCanvas = false
    @State private var showGeminiLiveCall = false
    @State private var financeFilter = LunaFinanceFilterState()
    @State private var meetingRecorder = LunaMeetingAudioRecorder()
    @State private var releaseSkipTestFlightPush = false
    @State private var pendingQuote: LunaChatQuoteDraft? = nil
    @State private var quoteSelectionTarget: LunaQuoteSelectionTarget? = nil
    @State private var showAvatarSkinPicker = false
    @State private var cachedWorkspaceMode: LunaChatWorkspaceMode
    @State private var cachedWorkspaceIsAuto: Bool
    @State private var cachedOpsSnapshot: LunaOpsStatusSnapshot = .empty
    @State private var cachedReleaseSnapshot: LunaReleaseStatusSnapshot = .empty
    @State private var workspaceRefreshTask: Task<Void, Never>? = nil

    public init(bot: LunaMausBot, threadId: String? = nil, embedded: Bool = false, onOpenSettings: (() -> Void)? = nil, onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil) {
        self.initialBot = bot; self.initialThreadId = threadId; self.embedded = embedded
        self.onOpenSettings = onOpenSettings; self.onOpenBoardTask = onOpenBoardTask
        let resolvedTid = (threadId?.isEmpty == false ? threadId! : bot.activeThreadId)
        self._selectedThreadId = State(initialValue: resolvedTid)
        self._cachedWorkspaceMode = State(initialValue: LunaChatWorkspaceModeStore.shared.recommendedMode(for: bot))
        self._cachedWorkspaceIsAuto = State(initialValue: true)
    }

    private var bot: LunaMausBot { maus.bots.first { $0.id == initialBot.id } ?? initialBot }
    private var currentThreadId: String { selectedThreadId.isEmpty ? bot.activeThreadId : selectedThreadId }
    private var currentTask: LunaMausTask? { bot.sortedTasks.first { $0.threadId == currentThreadId } }
    private var botDisplayName: String {
        let name = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? maus.primaryBotName : name
    }
    private var currentThreadTitle: String {
        if let t = currentTask?.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines),
           !t.isEmpty, !["new thread", "新对话", "子话题"].contains(t.lowercased()) { return t }
        return currentThreadId == bot.activeThreadId ? "\(botDisplayName) · 主会话" : botDisplayName
    }
    private var threadState: LunaMausThreadState { maus.threadState(for: currentThreadId) }
    private var contextDisplayState: LunaContextDisplayState {
        LunaContextDisplayState.resolve(task: currentTask ?? bot.tasks?.first { $0.threadId == currentThreadId }, messages: threadState.messages)
    }
    private var messages: [LunaMausMessage] { threadState.chatDisplayMessages }
    private var displayedMessages: ArraySlice<LunaMausMessage> { messages.count > visibleWindowSize ? messages.suffix(visibleWindowSize) : messages[...] }
    private var earlierHiddenCount: Int { max(0, messages.count - displayedMessages.count) }
    private var hiddenProcessMessages: [LunaMausMessage] { threadState.hiddenProcessMessages }
    private var currentJob: LunaMausJobSnapshot? { threadState.job }
    private var isThreadBusy: Bool { currentJob?.isActive == true || (currentThreadId == bot.activeThreadId && bot.isBusy) }
    private var isComposerLocked: Bool { isThreadBusy || threadState.isSending }
    private var workspaceMode: LunaChatWorkspaceMode { cachedWorkspaceMode }
    private var isWorkspaceModeAuto: Bool { cachedWorkspaceIsAuto }
    private var scrollBottomWatchKey: String {
        "\(messages.count)|\(messages.last?.id ?? "")|\(threadState.activeStreamBubble.isActive ? 1 : 0)|\(threadState.pendingUploadBatch?.id ?? "")"
    }
    private var workspaceEventKey: String {
        let caps = ServerCapabilitiesStore.shared
        let enabledSig = LunaChatWorkspaceMode.specializedModes.map { workspaceModeStore.isModeEnabled($0) ? "1" : "0" }.joined()
        return "\(bot.id)|\(currentThreadId)|\(currentTask?.displayTitle ?? "")|\(messages.count)|\(messages.last?.id ?? "")|\(isThreadBusy ? 1 : 0)|\(workspaceModeStore.sessionOverrides[currentThreadId]?.rawValue ?? "auto")|\(caps.profile.rawValue)|\(enabledSig)"
    }
    private var videoExecutionMode: LunaVideoExecutionMode { videoStudioStore.executionMode(for: bot.id) }
    private var videoExecutionModeBinding: Binding<LunaVideoExecutionMode> {
        Binding(
            get: { videoStudioStore.executionMode(for: bot.id) },
            set: { videoStudioStore.setExecutionMode($0, for: bot.id) }
        )
    }

    private var progressSnapshot: LunaChatProgressSnapshot {
        LunaChatProgressSnapshot.build(
            botName: botDisplayName, isBusy: isThreadBusy, job: currentJob, summary: threadState.boardSummary,
            task: currentTask, column: nil, messages: messages, startedAt: workingStartedAt,
            hiddenProcessSummary: threadState.latestHiddenProcessSummary
        )
    }

    private var isPrimaryBotChat: Bool { maus.isPrimaryBot(bot) }
    private var primaryAvatarLiveState: BotAvatarState {
        BotAvatarSkinStore.shared.resolveLiveState(
            for: bot,
            threadId: currentThreadId,
            progressSnapshot: progressSnapshot,
            isSending: threadState.isSending,
            maus: maus
        )
    }

    private var allowEnglishByMessageId: [String: Bool] {
        threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).allowEnglishByMessageId
    }

    private var lastUserWasPureEnglish: Bool {
        threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).lastUserWasPureEnglish
    }

    private var effectiveLiveActivity: LunaLiveTurnActivity? {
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

    private var pendingConfirmationTargets: [LunaPendingConfirmationTarget] {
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

    private var chatInterruptedItems: [LunaMausUnifiedBoardItem] {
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

    private func triggerChatInterruptedResume(_ items: [LunaMausUnifiedBoardItem]) {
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
    private func chatInterruptedRecoveryStrip(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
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
                        Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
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
                    .font(.system(size: 10, weight: .semibold))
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
        let activeMode = cachedWorkspaceMode
        let fallbackResolution = resolveFallbackConfirm(
            displayRows: displayRows,
            englishMap: englishMap,
            activeMode: activeMode
        )
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                compactHeaderBar
                workspaceTopSlot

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

                Rectangle().fill(LunaColors.separator).frame(height: 0.5)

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
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                if showNoModelGuideBanner {
                                    noModelGuideCard.padding(.horizontal, 16)
                                } else if let sendErr = sendErrorNotice, !sendErr.isEmpty, effectiveLiveActivity?.isFailed != true {
                                    LunaNoticeBanner(title: "发送未成功", message: sendErr, tone: .danger).padding(.horizontal, 16)
                                } else if messages.isEmpty, let err = maus.lastError, !err.isEmpty {
                                    LunaNoticeBanner(title: "连接提示", message: err, tone: .warning).padding(.horizontal, 16)
                                }

                                if layout.earlierHiddenCount > 0 {
                                    HStack {
                                        Spacer()
                                        Button {
                                            LunaHaptics.light()
                                            visibleWindowSize += 60
                                            let tid = currentThreadId
                                            Task { await maus.loadMessages(threadId: tid, limit: 200, tail: nil) }
                                        } label: {
                                            Label("加载更早 \(min(layout.earlierHiddenCount, 60)) 条历史（共 \(layout.earlierHiddenCount) 条）", systemImage: "clock.arrow.circlepath")
                                                .font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                                .padding(.horizontal, 12).padding(.vertical, 6).background(LunaColors.secondaryBackground, in: Capsule())
                                        }.buttonStyle(.plain)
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
                                        workspaceEmptyCard.padding(.horizontal, 16)
                                    }
                                } else {
                                    let latestAssistantId = layout.latestAssistantId
                                    let activeFallbackConfirmMessageId = fallbackResolution.activeMessageId
                                    ForEach(displayRows) { row in
                                        messageRow(
                                            row.message,
                                            attachedWidgets: row.attachedWidgets,
                                            attachedMediaMessages: row.attachedMediaMessages,
                                            allowPureEnglish: englishMap[row.message.id] ?? false,
                                            activeWorkspaceMode: activeMode,
                                            latestAssistantId: latestAssistantId,
                                            activeFallbackConfirmMessageId: activeFallbackConfirmMessageId
                                        )
                                        .geometryGroup()
                                        .id(row.message.id)
                                    }

                                    // 物理隔离的尾流式气泡：流式期间仅本子视图重绘，历史行零重绘；超时未封口时自动隐藏防幽灵气泡
                                    if threadState.activeStreamBubble.isActive && !threadState.activeStreamBubble.isStale() {
                                        LunaActiveStreamingBubbleRow(
                                            bubble: threadState.activeStreamBubble,
                                            bot: bot,
                                            threadId: currentThreadId,
                                            isPrimaryBotChat: isPrimaryBotChat,
                                            allowPureEnglish: layout.lastUserWasPureEnglish
                                        )
                                        .id("maus-active-stream-bubble")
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

                                Color.clear.frame(height: 16).id("maus-chat-bottom")
                                    .onAppear { isNearBottom = true; hasUnreadBelow = false }
                                    .onDisappear {
                                        if !LunaChatBottomAnchorPolicy.shouldIgnoreBottomDisappear(now: Date(), stickyBottomUntil: stickyBottomUntil) {
                                            isNearBottom = false
                                        }
                                    }
                            }
                            .lunaReadableWidth(860)
                            .padding(.vertical, 14)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .refreshable {
                            await maus.refreshBots()
                            await maus.loadMessages(threadId: currentThreadId, bypassCoalesce: true)
                            await maus.loadJob(threadId: currentThreadId)
                        }
                        .onAppear {
                            if isThreadBusy && workingStartedAt == nil { workingStartedAt = Date() }
                            scrollToBottom(proxy, animated: false, throttled: false)
                        }
                        .onChange(of: scrollBottomWatchKey) { oldKey, newKey in
                            handleScrollBottomWatchKeyChanged(oldKey: oldKey, newKey: newKey, proxy: proxy)
                        }
                        .onChange(of: messages.last?.displayText.count ?? 0) { _, _ in
                            handleStreamingTextChanged(proxy: proxy)
                        }
                        .onChange(of: currentThreadId) { _, newTid in
                            visibleWindowSize = 60; hasUnreadBelow = false
                            pendingQuote = nil
                            highlightDismissTask?.cancel(); highlightedWidgetId = nil
                            hiddenPendingBannerSignature = nil
                            maus.preloadThreadFromDiskIfNeeded(threadId: newTid)
                            workingStartedAt = isThreadBusy ? Date() : nil
                            if pendingWidgetJumpThreadId == newTid, pendingWidgetJumpId != nil {
                                pendingWidgetJumpThreadId = nil
                                isNearBottom = false
                                suppressAutoScrollUntil = Date().addingTimeInterval(3.5)
                                widgetJumpToken &+= 1
                            } else {
                                widgetLocateTask?.cancel()
                                suppressAutoScrollUntil = .distantPast
                                isNearBottom = true
                                scrollToBottom(proxy, animated: false, throttled: false, force: true)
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
                            isNearBottom = true; hasUnreadBelow = false
                            scrollToBottom(proxy, animated: false, throttled: false, force: true, recenterAfterLayout: true)
                        }
                        .onChange(of: widgetJumpToken) { _, _ in
                            guard let widgetId = pendingWidgetJumpId else { return }
                            let needsExpandDelay = pendingWidgetJumpNeedsWindowExpand
                            pendingWidgetJumpNeedsWindowExpand = false
                            widgetLocateTask?.cancel()
                            isNearBottom = false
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

                                let currentRows = LunaInlineWidgetLayout.arrange(displayedMessages)
                                let hostId = LunaInlineWidgetLayout.hostMessageId(forWidgetId: widgetId, in: currentRows) ?? widgetId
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

                if let toast = contextToast {
                    LunaContextToastPill(feedback: toast) { withAnimation(.easeOut(duration: 0.18)) { contextToast = nil } }
                        .padding(.top, 10).padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity)).zIndex(10)
                } else if let hint = connectionOverlayHint {
                    HStack(spacing: 8) {
                        if isRetryingConnection {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle().fill(hint.isError ? LunaColors.danger : LunaColors.warning).frame(width: 7, height: 7)
                        }
                        Text(hint.text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button {
                            guard !isRetryingConnection else { return }
                            LunaHaptics.light()
                            isRetryingConnection = true
                            Task {
                                await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: "chat-banner-retry", force: true)
                                await maus.reconnectNow()
                                isRetryingConnection = false
                            }
                        } label: {
                            Text(isRetryingConnection ? "重连中" : "重试")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(LunaColors.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isRetryingConnection)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke((hint.isError ? LunaColors.danger : LunaColors.warning).opacity(0.35), lineWidth: 1))
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .zIndex(9)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .layoutPriority(0)

            VStack(spacing: 0) {
                workspaceComposerAccessorySlot.lunaReadableWidth(860)

                LunaChatComposerBar(
                    placeholder: workspaceMode.composerPlaceholder(botName: botDisplayName),
                    isBusy: isThreadBusy, isSending: threadState.isSending, photoPickerRequestToken: composerPhotoPickerToken,
                    focusRequestToken: composerFocusRequestToken,
                    pendingQuote: $pendingQuote,
                    onStartVoiceCall: ServerCapabilitiesStore.shared.supportsGeminiLive ? { showGeminiLiveCall = true } : nil,
                    onInterrupt: { LunaHaptics.light(); Task { await maus.interrupt(bot: bot, threadId: currentThreadId) } },
                    onSend: { text, imagesToSend, filesToSend in
                        var finalText = text
                        if workspaceMode == .releaseDesk { finalText = LunaReleasePrompts.decorate(finalText, skipTestFlightPush: releaseSkipTestFlightPush) }
                        let silentContext: [String: Any]? = (workspaceMode == .videoStudio || videoProjectStore.activeProject != nil)
                            ? LunaVideoClientContextBuilder.build(preferences: videoParams, executionMode: videoExecutionMode)
                            : nil
                        let tid = currentThreadId, tb = bot
                        let hasMedia = !imagesToSend.isEmpty || !filesToSend.isEmpty
                        sendErrorNotice = nil
                        showNoModelGuideBanner = false
                        isNearBottom = true; hasUnreadBelow = false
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
                ).lunaReadableWidth(860)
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
        .sheet(isPresented: $showHiddenProcessSheet) { LunaChatHiddenProcessSheet(items: hiddenProcessMessages) { showHiddenProcessSheet = false } }
        .sheet(isPresented: $showQuickModelPicker) {
            LunaQuickModelPickerSheet(
                bot: bot,
                threadId: currentThreadId,
                onModelChanged: { msg in showNoModelGuideBanner = false; showContextToast(.init(message: msg, isError: false)) },
                onOpenFullEditor: { showModelEditor = true }
            )
        }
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
        .fullScreenCover(isPresented: $showVideoStudioCanvas) {
            LunaVideoStudioCanvasView(
                bot: bot,
                threadId: currentThreadId,
                botDisplayName: botDisplayName,
                isBusy: isComposerLocked,
                executionMode: videoExecutionModeBinding,
                creativeParams: $videoParams,
                onBackToChat: { showVideoStudioCanvas = false },
                onSendCommand: { text, images, ctx in
                    await maus.sendMessage(to: bot, threadId: currentThreadId, text: text, images: images, clientContext: ctx)
                }
            )
        }
        .fullScreenCover(isPresented: $showGeminiLiveCall) {
            LunaGeminiLiveCallView(
                botDisplayName: botDisplayName,
                threadId: currentThreadId,
                botId: bot.id,
                onRefreshChatThread: {
                    let tid = currentThreadId
                    await maus.loadMessages(threadId: tid, limit: 200, tail: 60, bypassCoalesce: true, bypassETagCache: true)
                    isNearBottom = true
                    hasUnreadBelow = false
                    stickyBottomUntil = Date().addingTimeInterval(2.5)
                    scrollRequestToken += 1
                },
                onDismiss: { showGeminiLiveCall = false }
            )
        }
        #else
        .sheet(isPresented: $showVideoStudioCanvas) {
            LunaVideoStudioCanvasView(
                bot: bot,
                threadId: currentThreadId,
                botDisplayName: botDisplayName,
                isBusy: isComposerLocked,
                executionMode: videoExecutionModeBinding,
                creativeParams: $videoParams,
                onBackToChat: { showVideoStudioCanvas = false },
                onSendCommand: { text, images, ctx in
                    await maus.sendMessage(to: bot, threadId: currentThreadId, text: text, images: images, clientContext: ctx)
                }
            )
            .frame(minWidth: 820, minHeight: 620)
        }
        .sheet(isPresented: $showGeminiLiveCall) {
            LunaGeminiLiveCallView(
                botDisplayName: botDisplayName,
                threadId: currentThreadId,
                botId: bot.id,
                onRefreshChatThread: {
                    let tid = currentThreadId
                    await maus.loadMessages(threadId: tid, limit: 200, tail: 60, bypassCoalesce: true, bypassETagCache: true)
                    isNearBottom = true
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
        .toolbar { if !embedded { ToolbarItem(placement: .topBarTrailing) { LunaConnectionStatusLight() } } }
        .onChange(of: router.primaryNavigationNonce) { _, _ in
            if maus.isPrimaryBot(bot) {
                switchThread(to: (router.pendingPrimaryThreadId?.isEmpty == false) ? router.pendingPrimaryThreadId! : bot.activeThreadId)
            }
        }
        .onChange(of: maus.connectionHealth) { _, nextHealth in
            switch nextHealth {
            case .red, .yellow: wasDisconnected = true
            case .green:
                guard wasDisconnected else { return }
                wasDisconnected = false
                let tid = currentThreadId, tb = bot
                guard !tid.isEmpty else { return }
                Task {
                    async let m: Void = maus.loadMessages(threadId: tid, bypassCoalesce: true)
                    async let j: Void = maus.loadJob(threadId: tid)
                    _ = await (m, j)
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
            maus.setActiveThreadForLiveUpdates(tid)
            async let m: Void = maus.loadMessages(threadId: tid)
            async let j: Void = maus.loadJob(threadId: tid)
            _ = await (m, j)
        }
        .onAppear {
            maus.preloadThreadFromDiskIfNeeded(threadId: currentThreadId)
            refreshWorkspaceState(immediate: true)
            threadState.syncFallbackConfirmLatch(fallbackResolution.nextLatch)
        }
        .onChange(of: fallbackResolution.nextLatch) { _, nextLatch in
            threadState.syncFallbackConfirmLatch(nextLatch)
        }
        .onChange(of: workspaceEventKey) { _, _ in
            refreshWorkspaceState(immediate: false)
        }
        .onDisappear {
            contextToastDismissTask?.cancel()
            highlightDismissTask?.cancel()
            workspaceRefreshTask?.cancel()
            if meetingRecorder.isRecording { meetingRecorder.cancelRecording() }
            maus.clearActiveThreadForLiveUpdates(ifMatching: currentThreadId)
        }
    }

    // MARK: - 顶部紧凑悬浮信息舱

    private var compactHeaderBar: some View {
        let usageFrac = contextDisplayState.usageFraction
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                if isPrimaryBotChat {
                    Button {
                        LunaHaptics.selection()
                        showAvatarSkinPicker = true
                    } label: {
                        LunaLivePrimaryBotAvatar(
                            bot: bot,
                            threadId: currentThreadId,
                            progressSnapshot: progressSnapshot,
                            isSending: threadState.isSending,
                            size: 36
                        )
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.93))
                    .accessibilityLabel("切换主助手形象")
                } else if embedded {
                    LunaConnectionStatusLight()
                } else {
                    Circle().fill(maus.connectionHealth == .green ? LunaColors.success : LunaColors.warning).frame(width: 7, height: 7)
                }

                Button { LunaHaptics.selection(); showThreadSwitcherSheet = true } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(currentThreadTitle).font(.system(size: 16, weight: .semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(LunaColors.secondaryText)
                        }
                        if isPrimaryBotChat {
                            HStack(spacing: 4) {
                                Circle().fill(maus.connectionHealth == .green ? primaryAvatarLiveState.accentColor : LunaColors.warning).frame(width: 5.5, height: 5.5)
                                Text(primaryAvatarLiveState == .idle ? "在线 · 点头像换肤" : primaryAvatarLiveState.statusHint)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                }.buttonStyle(.plain).accessibilityLabel("切换或关闭会话")

                Spacer(minLength: 6)

                Button { LunaHaptics.selection(); showQuickModelPicker = true } label: {
                    HStack(spacing: 5) {
                        Circle().fill(LunaColors.accent).frame(width: 5, height: 5)
                        Text(bot.modelDisplayText).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(LunaColors.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).accessibilityLabel("快速切换模型")

                if workspaceMode != .standard || !isWorkspaceModeAuto {
                    Menu {
                        Button {
                            LunaHaptics.selection()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                workspaceModeStore.setSessionOverride(nil, for: currentThreadId, previousMode: workspaceMode)
                            }
                        } label: {
                            Label("自动跟随场景（推荐）", systemImage: isWorkspaceModeAuto ? "checkmark" : "sparkles")
                        }
                        if workspaceMode != .standard {
                            Button {
                                LunaHaptics.selection()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    workspaceModeStore.setSessionOverride(.standard, for: currentThreadId, previousMode: workspaceMode)
                                }
                            } label: {
                                Label("暂时收起专属界面", systemImage: !isWorkspaceModeAuto && workspaceMode == .standard ? "checkmark" : "bubble.left.and.bubble.right")
                            }
                        }
                        Menu("切换当前工作台") {
                            ForEach(LunaChatWorkspaceMode.specializedModes) { mode in
                                Button {
                                    LunaHaptics.selection()
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        workspaceModeStore.setSessionOverride(mode, for: currentThreadId, previousMode: workspaceMode)
                                    }
                                } label: {
                                    Label(mode.displayName, systemImage: (!isWorkspaceModeAuto && workspaceMode == mode) ? "checkmark" : mode.symbolName)
                                }
                            }
                        }
                        if let stripTitle = workspaceMode.topStripTitle {
                            let collapsed = workspaceModeStore.isTopStripCollapsed(for: workspaceMode)
                            Divider()
                            Button {
                                LunaHaptics.selection()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    workspaceModeStore.setTopStripCollapsed(!collapsed, for: workspaceMode)
                                }
                            } label: {
                                Label(collapsed ? "展开\(stripTitle)" : "收起\(stripTitle)", systemImage: collapsed ? "chevron.down" : "chevron.up")
                            }
                        }
                    } label: {
                        let accent = workspaceMode.accentColor, specialized = workspaceMode != .standard
                        HStack(spacing: 4) {
                            Image(systemName: specialized ? workspaceMode.symbolName : "sparkles")
                                .font(.system(size: 11.5, weight: .semibold))
                            if let badge = workspaceMode.compactBadgeTitle {
                                Text(badge).font(.system(size: 11, weight: .semibold))
                            } else {
                                Text("恢复自动").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .foregroundStyle(specialized ? accent : LunaColors.secondaryText)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(specialized ? accent.opacity(0.14) : LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(specialized ? accent.opacity(0.4) : LunaColors.separator, lineWidth: 0.5))
                    }
                    .accessibilityLabel("当前专属界面设置")
                }

                if embedded, let onOpenSettings {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).foregroundStyle(LunaColors.secondaryText)
                            .frame(width: 30, height: 30).background(LunaColors.surfaceElevated, in: Circle())
                            .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.94)).accessibilityLabel("设置")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    HStack(spacing: 5) {
                        if usageFrac > 0 && !threadState.isCompactingContext {
                            ZStack {
                                Circle().stroke(LunaColors.separator, lineWidth: 1.8)
                                Circle().trim(from: 0, to: usageFrac)
                                    .stroke(contextDisplayState.isFreshlyCompacted ? LunaColors.success : LunaColors.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                    .rotationEffect(.degrees(-90)).animation(.easeInOut(duration: 0.3), value: usageFrac)
                            }.frame(width: 11, height: 11)
                        }
                        LunaContextActionMenu(
                            botId: bot.id, threadId: currentThreadId, summaryText: contextDisplayState.summaryText,
                            usageFraction: usageFrac, isExternalRunning: threadState.isCompactingContext,
                            isFreshlyCompacted: contextDisplayState.isFreshlyCompacted, onFeedback: showContextToast
                        )
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4.5)
                    .background(LunaColors.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))

                    SessionGitToolbarButton(botId: bot.id, threadId: currentThreadId, showLeadingSeparator: false)
                    videoStudioCanvasEntryChip
                    if !currentThreadId.isEmpty { LunaSessionIdCopyChip(threadId: currentThreadId, onCopied: showContextToast) }
                    if contextDisplayState.shouldSuggestFreshTopic { LunaChatFreshTopicPill(botId: bot.id, threadId: currentThreadId, onFeedback: showContextToast) }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(LunaColors.surfacePrimary.opacity(0.92)).background(.ultraThinMaterial)
    }

    // MARK: - 会话列表与消息行

    private var visibleThreadTasks: [LunaMausTask] {
        bot.sortedTasks.filter { t in
            guard t.threadId != bot.activeThreadId, !maus.isThreadClosed(t) else { return false }
            if t.threadId == currentThreadId || t.unread == true { return true }
            let raw = (t.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !raw.isEmpty && raw != "new thread" && raw != "新对话"
        }
    }

    private var closedThreadTasks: [LunaMausTask] {
        bot.sortedTasks.filter { t in
            guard t.threadId != bot.activeThreadId, maus.isThreadClosed(t) else { return false }
            let raw = (t.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !raw.isEmpty && raw != "new thread" && raw != "新对话"
        }
    }

    private func handleCloseThread(_ task: LunaMausTask) {
        if task.threadId == currentThreadId {
            let fallback = visibleThreadTasks.first { $0.threadId != task.threadId }?.threadId ?? bot.activeThreadId
            switchThread(to: fallback)
        }
        let bid = bot.id, title = task.displayTitle
        Task {
            let res = await maus.closeThread(botId: bid, threadId: task.threadId)
            if res.ok {
                LunaHaptics.success()
                showContextToast(.init(message: res.syncedToServer ? "已关闭会话「\(title)」" : "\(res.message)「\(title)」", isError: false))
            } else { showContextToast(.init(message: res.message, isError: true)) }
        }
    }

    private func handleReopenThread(_ task: LunaMausTask) {
        let bid = bot.id, title = task.displayTitle
        Task {
            let res = await maus.reopenThread(botId: bid, threadId: task.threadId)
            if res.ok { LunaHaptics.success(); showContextToast(.init(message: "已恢复会话「\(title)」", isError: false)) }
            else { showContextToast(.init(message: res.message, isError: true)) }
        }
    }

    private var emptyConversationCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                if isPrimaryBotChat {
                    Button {
                        LunaHaptics.selection()
                        showAvatarSkinPicker = true
                    } label: {
                        LunaLivePrimaryBotAvatar(
                            bot: bot,
                            threadId: currentThreadId,
                            progressSnapshot: progressSnapshot,
                            isSending: threadState.isSending,
                            size: 72
                        )
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
                    .accessibilityLabel("切换主助手形象")
                } else {
                    LunaBrandMark(size: 56, showGlow: true)
                }
                Text("直接和 \(botDisplayName) 对话").font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Text(isPrimaryBotChat ? "\(bot.subtitleText) · 点头像可随时换肤" : bot.subtitleText)
                    .font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
            .padding(.bottom, 8)
            .padding(.horizontal, 18)

            VStack(alignment: .leading, spacing: 10) {
                Text("不知道先发什么？点一下直接试试")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 4)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(LunaNewUserChatGuidance.defaultStarterPrompts) { item in
                        Button {
                            LunaHaptics.light()
                            sendWorkspaceQuickCommand(item.prompt)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.separator.opacity(0.45), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(isComposerLocked)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .lunaCardSurface(cornerRadius: 18)
    }

    private var noModelGuideCard: some View {
        let guide = LunaNewUserChatGuidance.noModelFriendlyGuide()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LunaColors.warning)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(guide.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(guide.detail)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button { showNoModelGuideBanner = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(LunaColors.tertiaryText)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                Button {
                    LunaHaptics.selection()
                    showModelSourcesSheet = true
                } label: {
                    Text(guide.primaryTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    LunaHaptics.selection()
                    showQuickModelPicker = true
                } label: {
                    Text("切换已有模型")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(LunaColors.tertiaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.warning.opacity(0.32), lineWidth: 1))
    }

    private func handlePossibleNoModelError(_ rawError: String) -> Bool {
        let noReadyInstances = !maus.instances.isEmpty && maus.instances.allSatisfy { !$0.isAvailable }
        if LunaNewUserChatGuidance.isUnconfiguredModelError(rawError) || (noReadyInstances && !rawError.isEmpty) {
            showNoModelGuideBanner = true
            sendErrorNotice = nil
            return true
        }
        return false
    }

    private func resolveFallbackConfirm(
        displayRows: [LunaInlineWidgetRow],
        englishMap: [String: Bool],
        activeMode: LunaChatWorkspaceMode
    ) -> LunaQuickConfirmFallbackResolver.Resolution {
        let latch = threadState.fallbackConfirmLatch
        let candidateIds: Set<String> = {
            var set = Set<String>()
            if let latched = latch.latchedMessageId { set.insert(latched) }
            for row in displayRows.reversed() where !row.message.isUser && !row.message.isWidget && !row.message.isCompaction {
                set.insert(row.message.id)
                if set.count >= 5 { break }
            }
            return set
        }()

        let snapshots: [LunaQuickConfirmRowSnapshot] = displayRows.map { row in
            let msg = row.message
            let isStream = msg.id.hasPrefix("stream-")
            let hasAttachedWidget = !row.attachedWidgets.isEmpty
            if msg.isUser || msg.isWidget || msg.isCompaction || !candidateIds.contains(msg.id) {
                return LunaQuickConfirmRowSnapshot(
                    id: msg.id,
                    isUser: msg.isUser,
                    isWidget: msg.isWidget,
                    isCompaction: msg.isCompaction,
                    isStreamingPlaceholder: isStream,
                    hasVisibleContent: msg.hasVisibleContent || hasAttachedWidget,
                    renderedText: "",
                    hasImagePreview: false,
                    hasAttachedWidget: hasAttachedWidget,
                    suppressedBySpecializedBar: false
                )
            }
            let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
            let cleaned = LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(
                extracted.cleanText,
                isStreaming: isStream,
                allowPureEnglish: englishMap[msg.id] ?? false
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
                hasAttachedWidget: hasAttachedWidget,
                suppressedBySpecializedBar: false
            )
        }

        return LunaQuickConfirmFallbackResolver.resolve(
            rows: snapshots,
            latch: latch,
            suppressAllForSpecializedGate: false
        )
    }

    private func messageRow(_ msg: LunaMausMessage, attachedWidgets: [LunaMausMessage], attachedMediaMessages: [LunaMausMessage] = [], allowPureEnglish: Bool, activeWorkspaceMode: LunaChatWorkspaceMode, latestAssistantId: String?, activeFallbackConfirmMessageId: String?) -> some View {
        let baseRecord = msg.isCompaction ? nil : threadState.completedProcessRecord(for: msg, digestsByTurnId: maus.digestsByTurnId)
        let isExpanded = expandedDigestIds.contains(msg.id)
        let isStreamingMsg = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
            messageId: msg.id,
            isUser: msg.isUser,
            turnTerminal: msg.turnTerminal,
            isLatestMessage: msg.id == messages.last?.id,
            isCurrentThreadJobActive: currentJob?.isActive == true
        )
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
        let cleaned = msg.isUser ? (extracted.cleanText, [String]())
            : LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(extracted.cleanText, isStreaming: isStreamingMsg, allowPureEnglish: allowPureEnglish)
        let renderedText = cleaned.0

        let processRecord: LunaCompletedProcessRecord? = baseRecord ?? {
            guard !msg.isUser, !isStreamingMsg, !cleaned.1.isEmpty else { return nil }
            let steps = cleaned.1.enumerated().map { idx, _ in
                LunaLiveActivityStep(id: "reason-\(msg.id)-\(idx)", title: "已自动收起第 \(idx + 1) 段思考过程", detail: "为保持中文阅读清爽，内部推理段落已折叠", isDone: true, at: msg.createdDate)
            }
            return .init(steps: steps)
        }()

        let isPureWidget = msg.isWidget
            && extracted.images.isEmpty
            && extracted.files.isEmpty
            && ((msg.kind ?? "").lowercased() == "widget" || renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let effectiveAttachedWidgets: [LunaMausMessage] = {
            var raw = attachedWidgets
            if !isPureWidget && msg.isWidget && !raw.contains(where: { $0.effectiveWidgetDeduplicationKey == msg.effectiveWidgetDeduplicationKey }) {
                raw.insert(msg, at: 0)
            }
            var seenKeys = Set<String>()
            return raw.filter { seenKeys.insert($0.effectiveWidgetDeduplicationKey).inserted }
        }()
        let mdSplitForActions: (markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) = msg.isUser
            ? ([], extracted.files)
            : LunaMarkdownLinkExtractor.extract(fromText: renderedText, files: extracted.files)
        let widgetSummaryText = (msg.widget ?? effectiveAttachedWidgets.first?.widget)?.root?.firstReadableText
        let shareableFullText = LunaMessageShareableContentBuilder.build(
            renderedText: renderedText,
            images: extracted.images,
            markdownDocs: mdSplitForActions.markdownDocs,
            files: mdSplitForActions.otherFiles,
            widgetSummary: widgetSummaryText
        )
        let quoteFallbackText = shareableFullText.isEmpty ? (msg.isWidget ? "[交互卡片]" : "") : shareableFullText

        let hasVisible = msg.isWidget || !effectiveAttachedWidgets.isEmpty || !renderedText.isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty
        return Group {
            if msg.isCompaction {
                LunaCompactionDividerRow(message: msg).padding(.horizontal, 16)
            } else if isPureWidget {
                VStack(alignment: .leading, spacing: 5) {
                    LunaWidgetCardView(
                        message: msg,
                        bot: bot,
                        threadId: currentThreadId,
                        isHighlighted: highlightedWidgetId == msg.id
                    )
                    .id(LunaInlineWidgetLayout.widgetAnchorId(for: msg.id))
                    HStack(alignment: .center, spacing: 8) {
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(LunaColors.tertiaryText)
                        if !quoteFallbackText.isEmpty {
                            LunaMessageQuickQuoteButton(isQuoted: pendingQuote?.messageId == msg.id) {
                                triggerQuickQuote(id: msg.id, senderLabel: botDisplayName, text: quoteFallbackText)
                            }
                            LunaMessageQuickCopyButton(textToCopy: quoteFallbackText)
                        }
                    }
                    .padding(.leading, 10)
                }.padding(.horizontal, 12)
            } else if hasVisible {
                let segments = renderedText.isEmpty ? [] : LunaMarkdownView.parseSegments(renderedText, isStreaming: isStreamingMsg)
                let mdSplit: (markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) = msg.isUser
                    ? ([], extracted.files)
                    : LunaMarkdownLinkExtractor.extract(fromText: renderedText, files: extracted.files)
                #if os(iOS)
                let visualPad: CGFloat = 4
                #else
                let visualPad: CGFloat = 12
                #endif

                VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                    if !msg.isUser, !isStreamingMsg, let record = processRecord {
                        LunaCompletedProcessStrip(record: record, isExpanded: isExpanded) {
                            LunaHaptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if isExpanded { expandedDigestIds.remove(msg.id) } else { expandedDigestIds.insert(msg.id) }
                            }
                        }.padding(.horizontal, 16)
                    }

                    if !extracted.images.isEmpty {
                        VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                            HStack {
                                if msg.isUser { Spacer(minLength: 40) }
                                LunaChatBubbleImagesView(images: extracted.images)
                                    .contextMenu {
                                        if !quoteFallbackText.isEmpty {
                                            messageContextMenu(id: msg.id, senderLabel: msg.isUser ? "我" : botDisplayName, text: quoteFallbackText)
                                        }
                                    }
                            }
                        }.padding(.horizontal, 16)
                    }

                    if !mdSplit.otherFiles.isEmpty {
                        HStack {
                            if msg.isUser { Spacer(minLength: 40) }
                            LunaChatBubbleFilesView(files: mdSplit.otherFiles)
                                .contextMenu {
                                    if !quoteFallbackText.isEmpty {
                                        messageContextMenu(id: msg.id, senderLabel: msg.isUser ? "我" : botDisplayName, text: quoteFallbackText)
                                    }
                                }
                        }.padding(.horizontal, 16)
                    }

                    if !msg.isUser, !isStreamingMsg, activeWorkspaceMode == .businessFinance, let fs = LunaFinanceReplyParser.parse(text: renderedText) {
                        LunaFinanceHighlightCard(summary: fs).padding(.horizontal, 16)
                    }

                    ForEach(segments) { segment in
                        switch segment {
                        case .text(_, let textBlocks):
                            if msg.isUser {
                                HStack(alignment: .top, spacing: 8) {
                                    Spacer(minLength: 40)
                                    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    LunaMarkdownView(blocks: textBlocks, isUser: true, isStreaming: isStreamingMsg)
                                        .padding(.horizontal, 15).padding(.vertical, 11)
                                        .background(LunaColors.surfaceSecondary, in: shape)
                                        .overlay(shape.strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                                        .contextMenu { messageContextMenu(id: msg.id, senderLabel: "我", text: renderedText) }
                                }.padding(.horizontal, 16)
                            } else {
                                let isFirstTextSegment = segments.first?.id == segment.id
                                let isLatestAssistantMsg = msg.id == latestAssistantId
                                HStack(alignment: .top, spacing: isPrimaryBotChat ? 9 : 12) {
                                    if isPrimaryBotChat {
                                        if isFirstTextSegment {
                                            LunaLivePrimaryBotAvatar(
                                                bot: bot,
                                                threadId: currentThreadId,
                                                progressSnapshot: isStreamingMsg ? progressSnapshot : nil,
                                                isSending: false,
                                                overrideState: (isStreamingMsg || (isLatestAssistantMsg && primaryAvatarLiveState == .done)) ? primaryAvatarLiveState : .idle,
                                                size: 26,
                                                animated: isStreamingMsg || isLatestAssistantMsg,
                                                showStatusRing: isStreamingMsg || isLatestAssistantMsg
                                            )
                                            .padding(.top, 1)
                                        } else {
                                            Color.clear.frame(width: 26, height: 1)
                                        }
                                    } else {
                                        RoundedRectangle(cornerRadius: 1, style: .continuous).fill(LunaColors.accent).frame(width: 2).padding(.vertical, 2)
                                    }
                                    LunaMarkdownView(blocks: textBlocks, isUser: false, isStreaming: isStreamingMsg).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 2)
                                .contextMenu { messageContextMenu(id: msg.id, senderLabel: botDisplayName, text: renderedText) }
                            }
                        case .visual(_, let visualBlock):
                            LunaMarkdownView(blocks: [visualBlock], isUser: false, isStreaming: isStreamingMsg)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, visualPad).padding(.vertical, 2)
                        }
                    }

                    if !mdSplit.markdownDocs.isEmpty {
                        LunaInlineMarkdownPreviewStrip(documents: mdSplit.markdownDocs, isStreamingParent: isStreamingMsg)
                            .padding(.horizontal, 16)
                            .padding(.top, 2)
                    }

                    if !msg.isUser, !isStreamingMsg, activeWorkspaceMode == .meetingMinutes,
                       let minutes = LunaMeetingMinutesParser.parse(messageId: msg.id, text: renderedText) {
                        LunaMeetingStructuredCard(data: minutes, isBusy: isComposerLocked) { items in
                            let numbered = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                            sendWorkspaceQuickCommand("请帮我把以下勾选的会议待办同步到任务中心，并确认每一项的负责人与截止时间：\n\(numbered)")
                        }.padding(.horizontal, 16)
                    }

                    if !effectiveAttachedWidgets.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(effectiveAttachedWidgets) { widgetMsg in
                                LunaWidgetCardView(
                                    message: widgetMsg,
                                    bot: bot,
                                    threadId: currentThreadId,
                                    isHighlighted: highlightedWidgetId == widgetMsg.id
                                )
                                .id(LunaInlineWidgetLayout.widgetAnchorId(for: widgetMsg.id))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                    }

                    if activeFallbackConfirmMessageId == msg.id {
                        LunaQuickConfirmFallbackBar(
                            isDisabled: threadState.isSending,
                            onApproveContinue: {
                                threadState.dismissFallbackConfirm(messageId: msg.id)
                                sendWorkspaceQuickCommand("没问题，继续")
                            },
                            onDefer: {
                                threadState.dismissFallbackConfirm(messageId: msg.id)
                                sendWorkspaceQuickCommand("暂缓")
                            },
                            onFocusSupplement: {
                                threadState.dismissFallbackConfirm(messageId: msg.id)
                                composerFocusRequestToken &+= 1
                            }
                        )
                        .padding(.horizontal, 16)
                        .padding(.leading, isPrimaryBotChat ? 35 : 14)
                        .padding(.top, 2)
                    }

                    let canQuickQuote = !isStreamingMsg && !quoteFallbackText.isEmpty
                    HStack(alignment: .center, spacing: 8) {
                        if msg.isUser { Spacer(minLength: 12) }
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(LunaColors.tertiaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        if canQuickQuote {
                            LunaMessageQuickQuoteButton(isQuoted: pendingQuote?.messageId == msg.id) {
                                triggerQuickQuote(id: msg.id, senderLabel: msg.isUser ? "我" : botDisplayName, text: quoteFallbackText)
                            }
                            LunaMessageQuickCopyButton(textToCopy: quoteFallbackText)
                        }
                        if copiedMessageId == msg.id {
                            Text("已复制")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.accent)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: msg.isUser ? .trailing : .leading)
                    .padding(.horizontal, 16)
                    .padding(.leading, msg.isUser ? 0 : (isPrimaryBotChat ? 35 : 14))
                }
            }
        }
    }

    private func triggerQuickQuote(id: String, senderLabel: String, text: String) {
        guard let draft = LunaChatQuoteDraft.make(messageId: id, senderLabel: senderLabel, rawText: text, maxQuoteChars: 360) else { return }
        withAnimation(LunaMotion.snappy) { pendingQuote = draft }
        composerFocusRequestToken &+= 1
    }

    private func messageContextMenu(id: String, senderLabel: String, text: String) -> some View {
        LunaMessageContextMenuContent(
            messageId: id,
            senderLabel: senderLabel,
            text: text,
            onQuickQuote: { draft in
                withAnimation(LunaMotion.snappy) { pendingQuote = draft }
            },
            onOpenQuotePicker: { target in
                quoteSelectionTarget = target
            },
            onCopyAll: {
                LunaClipboard.copy(text)
                LunaHaptics.light()
                copiedMessageId = id
            }
        )
    }

    // MARK: - 统一专属工作台会话插槽

    private func topStripCollapsedBinding(for mode: LunaChatWorkspaceMode) -> Binding<Bool> {
        Binding(get: { workspaceModeStore.isTopStripCollapsed(for: mode) }, set: { workspaceModeStore.setTopStripCollapsed($0, for: mode) })
    }

    @ViewBuilder
    private var videoStudioCanvasEntryChip: some View {
        let activeProject = videoProjectStore.activeProject
        let needsAttention = activeProject?.isWaitingApproval == true
        Button {
            LunaHaptics.selection()
            showVideoStudioCanvas = true
            Task { await videoProjectStore.refresh(threadId: currentThreadId, force: true) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "film.stack.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(activeProject?.statusBadge?.isEmpty == false ? "视频工坊 · \(activeProject!.statusBadge!)" : "视频工坊")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if needsAttention {
                    Circle()
                        .fill(LunaColors.warning)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(needsAttention ? LunaColors.accent : LunaColors.primaryText)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(needsAttention ? LunaColors.accentSoft : LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(needsAttention ? LunaColors.accent.opacity(0.42) : LunaColors.separator, lineWidth: 0.5))
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
        .accessibilityLabel("打开全屏画布视频工坊")
    }

    @ViewBuilder
    private var workspaceTopSlot: some View {
        switch workspaceMode {
        case .standard, .videoStudio: EmptyView()
        case .businessFinance:
            LunaFinanceFilterHeaderBar(filter: $financeFilter, isCollapsed: topStripCollapsedBinding(for: .businessFinance), isBusy: isComposerLocked) {
                sendWorkspaceQuickCommand(financeFilter.buildQueryCommand())
            }.transition(.move(edge: .top).combined(with: .opacity))
        case .meetingMinutes:
            LunaMeetingStatusHeaderBar(recorder: meetingRecorder, isCollapsed: topStripCollapsedBinding(for: .meetingMinutes), isBusy: isComposerLocked) {
                if let res = meetingRecorder.finishAndBuildFile() { sendWorkspaceAudioAttachment(res.file, prompt: LunaMeetingPrompts.transcribeAndSummarize) }
            }.transition(.move(edge: .top).combined(with: .opacity))
        case .opsConsole:
            LunaOpsStatusHeaderBar(
                snapshot: cachedOpsSnapshot,
                isCollapsed: topStripCollapsedBinding(for: .opsConsole), isBusy: isComposerLocked,
                onTapAlerts: { sendWorkspaceQuickCommand(LunaOpsQuickAction.inspectAlerts.prompt) },
                onTapCloudGPU: { sendWorkspaceQuickCommand(LunaOpsQuickAction.checkCloudGPU.prompt) }
            ).transition(.move(edge: .top).combined(with: .opacity))
        case .releaseDesk:
            LunaReleaseStatusHeaderBar(
                snapshot: cachedReleaseSnapshot,
                isCollapsed: topStripCollapsedBinding(for: .releaseDesk), isBusy: isComposerLocked
            ) { sendWorkspaceQuickCommand(LunaReleasePrompts.checkTestFlightStatus) }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func refreshWorkspaceState(immediate: Bool) {
        workspaceRefreshTask?.cancel()
        let curBot = bot, curTid = currentThreadId, curTitle = currentTask?.displayTitle, curMsgs = messages
        let applyResolved: @MainActor () -> Void = {
            let res = workspaceModeStore.resolvedMode(for: curBot, threadId: curTid, threadTitle: curTitle, messages: curMsgs)
            if cachedWorkspaceMode != res.mode || cachedWorkspaceIsAuto != res.isAuto {
                withAnimation(.easeInOut(duration: 0.2)) {
                    cachedWorkspaceMode = res.mode
                    cachedWorkspaceIsAuto = res.isAuto
                }
            }
            switch res.mode {
            case .opsConsole:
                let next = LunaOpsStatusSnapshot.extract(from: curMsgs)
                if cachedOpsSnapshot != next { cachedOpsSnapshot = next }
            case .releaseDesk:
                let next = LunaReleaseStatusSnapshot.extract(from: curMsgs)
                if cachedReleaseSnapshot != next { cachedReleaseSnapshot = next }
            case .standard, .videoStudio, .businessFinance, .meetingMinutes:
                break
            }
        }
        let hasManualOrRole = (!curTid.isEmpty && workspaceModeStore.sessionOverrides[curTid] != nil)
            || workspaceModeStore.recommendedMode(for: curBot) != .standard
        if immediate || hasManualOrRole {
            applyResolved()
        } else {
            workspaceRefreshTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                applyResolved()
            }
        }
    }

    @ViewBuilder
    private var workspaceEmptyCard: some View {
        switch workspaceMode {
        case .standard, .videoStudio: emptyConversationCard
        case .businessFinance: LunaFinanceEmptyCard(botName: botDisplayName, onQuickPrompt: sendWorkspaceQuickCommand)
        case .meetingMinutes:
            LunaMeetingEmptyCard(botName: botDisplayName, isBusy: isComposerLocked, onStartRecording: { Task { await meetingRecorder.startRecording() } }, onQuickPrompt: sendWorkspaceQuickCommand)
        case .opsConsole: LunaOpsEmptyCard(botName: botDisplayName, onQuickPrompt: sendWorkspaceQuickCommand)
        case .releaseDesk: LunaReleaseEmptyCard(botName: botDisplayName, onPickScreenshot: { composerPhotoPickerToken += 1 }, onQuickPrompt: sendWorkspaceQuickCommand)
        }
    }

    @ViewBuilder
    private var workspaceComposerAccessorySlot: some View {
        switch workspaceMode {
        case .standard, .videoStudio: EmptyView()
        case .businessFinance:
            LunaFinanceComposerAccessoryBar(filter: financeFilter, isBusy: isComposerLocked, onSendCommand: sendWorkspaceQuickCommand)
        case .meetingMinutes:
            LunaMeetingComposerAccessoryBar(recorder: meetingRecorder, isBusy: isComposerLocked, onSendCommand: sendWorkspaceQuickCommand, onSendAudioFile: sendWorkspaceAudioAttachment)
        case .opsConsole:
            LunaOpsComposerAccessoryBar(isBusy: isComposerLocked, onSendCommand: sendWorkspaceQuickCommand)
        case .releaseDesk:
            LunaReleaseComposerAccessoryBar(
                skipTestFlightPush: $releaseSkipTestFlightPush, isBusy: isComposerLocked,
                onPickScreenshot: { composerPhotoPickerToken += 1 },
                onCheckTestFlight: { sendWorkspaceQuickCommand(LunaReleasePrompts.checkTestFlightStatus) },
                onBuildMacPackage: { sendWorkspaceQuickCommand(LunaReleasePrompts.buildMacPackage) }
            )
        }
    }

    // MARK: - 发送、上下文压缩与滚动辅助

    private func switchThread(to nextTid: String) {
        guard !nextTid.isEmpty else { return }
        maus.preloadThreadFromDiskIfNeeded(threadId: nextTid)
        selectedThreadId = nextTid
    }

    private func evaluateAutoCompact() {
        let bid = bot.id, tid = currentThreadId, task = currentTask
        Task { _ = await maus.evaluateAutoCompactIfNeeded(botId: bid, threadId: tid, task: task, isBusy: false) }
    }

    private func sendWorkspaceQuickCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dispatchWorkspaceMessage(text: trimmed, files: [], errorFallback: "发送失败，请检查网络后重试。")
    }

    private func sendWorkspaceAudioAttachment(_ file: LunaPendingChatFile, prompt: String) {
        dispatchWorkspaceMessage(text: prompt, files: [file], errorFallback: "音频发送失败，请检查网络后重试。")
    }

    private func dispatchWorkspaceMessage(text: String, files: [LunaPendingChatFile], errorFallback: String) {
        guard !isComposerLocked else {
            showContextToast(.init(message: "助手正在处理中，请稍候或先点停止", isError: false)); return
        }
        let tb = bot, tid = currentThreadId
        sendErrorNotice = nil
        showNoModelGuideBanner = false
        isNearBottom = true; hasUnreadBelow = false
        stickyBottomUntil = Date().addingTimeInterval(files.isEmpty ? 2.5 : 6.0)
        scrollRequestToken += 1
        Task {
            let ok = await maus.sendMessage(to: tb, threadId: tid, text: text, images: [], files: files)
            if !ok, (files.isEmpty || maus.threadState(for: tid).pendingUploadBatch == nil) {
                let rawErr = maus.lastError ?? ""
                if !handlePossibleNoModelError(rawErr) {
                    sendErrorNotice = rawErr.isEmpty ? errorFallback : rawErr
                }
            }
        }
    }

    private func retryFailedSend() {
        guard let payload = threadState.failedRetryPayload else { return }
        let tb = bot, tid = currentThreadId
        sendErrorNotice = nil
        showNoModelGuideBanner = false
        isNearBottom = true; hasUnreadBelow = false
        stickyBottomUntil = Date().addingTimeInterval((payload.images.isEmpty && payload.files.isEmpty) ? 2.5 : 6.0)
        scrollRequestToken += 1; LunaHaptics.light()
        Task {
            if !(await maus.sendMessage(to: tb, threadId: tid, text: payload.text, images: payload.images, files: payload.files)) {
                let rawErr = maus.lastError ?? ""
                if !handlePossibleNoModelError(rawErr) {
                    sendErrorNotice = rawErr.isEmpty ? "发送失败，请检查网络后重试。" : rawErr
                }
            }
        }
    }

    private var connectionOverlayHint: (text: String, isError: Bool)? {
        let router = LunaEndpointRouter.shared
        return LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: maus.isConfigured,
            isConnected: maus.isConnected,
            isReconnecting: maus.isReconnecting,
            isSwitchingRoute: router.isSwitchingRoute,
            isOnCellularOnly: router.isOnCellularOnly,
            hasNetworkPath: router.hasNetworkPath,
            activeNetworkHint: router.activeNetworkHint
        )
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

    private func locatePendingWidget(_ target: LunaPendingConfirmationTarget) {
        widgetLocateTask?.cancel()
        isNearBottom = false
        suppressAutoScrollUntil = Date().addingTimeInterval(3.5)

        let widgetMsg = target.message
        if !target.threadId.isEmpty && target.threadId != currentThreadId {
            pendingWidgetJumpThreadId = target.threadId
            pendingWidgetJumpId = widgetMsg.id
            pendingWidgetJumpNeedsWindowExpand = false
            switchThread(to: target.threadId)
            return
        }

        pendingWidgetJumpThreadId = nil
        if let idx = messages.firstIndex(where: { $0.id == widgetMsg.id }) {
            let needed = messages.count - idx + 20
            if needed > visibleWindowSize {
                visibleWindowSize = needed
                pendingWidgetJumpNeedsWindowExpand = true
            } else {
                pendingWidgetJumpNeedsWindowExpand = false
            }
        } else {
            pendingWidgetJumpNeedsWindowExpand = false
        }
        pendingWidgetJumpId = widgetMsg.id
        widgetJumpToken &+= 1
    }

    private func flashWidgetHighlight(_ widgetId: String) {
        highlightDismissTask?.cancel()
        withAnimation(.easeInOut(duration: 0.20)) {
            highlightedWidgetId = widgetId
        }
        highlightDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.30)) {
                if highlightedWidgetId == widgetId { highlightedWidgetId = nil }
            }
        }
    }

    private func handleScrollBottomWatchKeyChanged(oldKey: String, newKey: String, proxy: ScrollViewProxy) {
        let oldParts = oldKey.split(separator: "|", omittingEmptySubsequences: false)
        let newParts = newKey.split(separator: "|", omittingEmptySubsequences: false)
        let oldCount = oldParts.indices.contains(0) ? (Int(oldParts[0]) ?? 0) : 0
        let newCount = newParts.indices.contains(0) ? (Int(newParts[0]) ?? 0) : 0
        let oldLastId = oldParts.indices.contains(1) ? String(oldParts[1]) : ""
        let newLastId = newParts.indices.contains(1) ? String(newParts[1]) : ""
        let oldPending = oldParts.indices.contains(2) ? String(oldParts[2]) : ""
        let newPending = newParts.indices.contains(2) ? String(newParts[2]) : ""

        let pendingChanged = oldPending != newPending
        let countIncreased = newCount > oldCount
        let lastIdChanged = oldLastId != newLastId && !newLastId.isEmpty
        guard pendingChanged || countIncreased || lastIdChanged else { return }

        let now = Date()
        if LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil,
            suppressAutoScrollUntil: suppressAutoScrollUntil,
            force: false
        ) {
            let isSticky = now < stickyBottomUntil
            let shouldForce = pendingChanged || isSticky
            scrollToBottom(
                proxy,
                animated: false,
                throttled: !shouldForce,
                force: shouldForce,
                recenterAfterLayout: pendingChanged || lastIdChanged || isSticky
            )
        } else if countIncreased && LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil
        ) {
            hasUnreadBelow = true
        }
    }

    private func handleStreamingTextChanged(proxy: ScrollViewProxy) {
        guard isThreadBusy else { return }
        let now = Date()
        if LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil,
            suppressAutoScrollUntil: suppressAutoScrollUntil,
            force: false
        ) {
            scrollToBottom(proxy, animated: false, throttled: true)
        } else if LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil
        ) {
            hasUnreadBelow = true
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool, throttled: Bool, force: Bool = false, recenterAfterLayout: Bool = false) {
        let now = Date()
        if !force && now < suppressAutoScrollUntil { return }
        if throttled && now.timeIntervalSince(lastAutoScrollAt) < 0.30 { return }
        lastAutoScrollAt = now
        if recenterAfterLayout { bottomRecenterTask?.cancel() }
        // 延迟到当前帧布局测量完成后再滚动，彻底避免 LazyVStack 在图片/上传卡片高度变化时丢锚点引发整屏闪黑
        let task = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            if !force && Date() < suppressAutoScrollUntil { return }
            if animated {
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("maus-chat-bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("maus-chat-bottom", anchor: .bottom)
            }
            if recenterAfterLayout {
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                let nowCheck = Date()
                if !force && nowCheck < suppressAutoScrollUntil { return }
                if isNearBottom || nowCheck < stickyBottomUntil {
                    proxy.scrollTo("maus-chat-bottom", anchor: .bottom)
                }
            }
        }
        if recenterAfterLayout { bottomRecenterTask = task }
    }
}

/// Isolated subview so board/workbench state updates only redraw the top in-flight strip, not the entire chat transcript.
private struct LunaGlobalInFlightTaskBarSlot: View {
    @Environment(LunaStore.self) private var store
    private var maus = LunaMausBotStore.shared
    let bot: LunaMausBot, currentThreadId: String, currentThreadTitle: String, botDisplayName: String
    let isThreadBusy: Bool, workingStartedAt: Date?, progressSnapshot: LunaChatProgressSnapshot
    let hiddenProcessCount: Int, onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?, onInspectHiddenProcess: (() -> Void)?

    private var globalInFlightTasks: [LunaGlobalInFlightTask] {
        var list: [LunaGlobalInFlightTask] = [], seen = Set<String>()
        if isThreadBusy {
            seen.insert("\(bot.id):\(currentThreadId)")
            list.append(.init(bot: bot, threadId: currentThreadId, title: currentThreadTitle, phaseLabel: progressSnapshot.currentPhaseLabel, isPrimary: true, startedAt: progressSnapshot.startedAt ?? workingStartedAt, boardItem: nil))
        }
        if maus.isPrimaryBot(bot) {
            for item in maus.boardItems(includePrimaryBot: false) {
                guard let subBot = item.bot else { continue }
                let tid = (item.threadId?.isEmpty == false) ? item.threadId! : subBot.activeThreadId
                let job = maus.jobByThread[tid]
                let active = item.isWorking || job?.isActive == true
                guard active, seen.insert("\(subBot.id):\(tid)").inserted else { continue }
                let st = LunaSessionActivityState.resolve(isBusy: active, job: job, task: subBot.tasks?.first { $0.threadId == tid }, column: item.column)
                let start = maus.trackedTaskStartDate(for: tid) ?? (item.updatedAtMs > 0 ? Date(timeIntervalSince1970: item.updatedAtMs / 1000.0) : nil)
                list.append(.init(bot: subBot, threadId: tid, title: item.title, phaseLabel: st.shortLabel, isPrimary: false, startedAt: start, boardItem: item))
            }
            for subBot in maus.subBots where subBot.isWorking {
                let tid = maus.resolvedWorkingThreadId(for: subBot) ?? subBot.activeThreadId
                guard seen.insert("\(subBot.id):\(tid)").inserted else { continue }
                let bi = LunaBotLinkResolver.boardItem(for: subBot, threadId: tid, in: maus)
                let start = maus.trackedTaskStartDate(for: tid) ?? subBot.sortedTasks.first { $0.threadId == tid }?.updatedDate
                list.append(.init(bot: subBot, threadId: tid, title: bi.title, phaseLabel: "工作中", isPrimary: false, startedAt: start, boardItem: bi))
            }
        }
        return list
    }

    var body: some View {
        let tasks = globalInFlightTasks
        let show = isThreadBusy || !tasks.isEmpty
        Group {
            if show {
                LunaGlobalInFlightTaskBar(
                    primaryBotName: botDisplayName, isPrimaryBusy: isThreadBusy, primarySnapshot: progressSnapshot,
                    inFlightTasks: tasks, hiddenProcessCount: hiddenProcessCount,
                    onSelectTask: { task in
                        guard !task.isPrimary else { return }
                        let item = task.boardItem ?? LunaBotLinkResolver.boardItem(for: task.bot, threadId: task.threadId, in: maus)
                        if let onOpenBoardTask { onOpenBoardTask(item) } else { AppRouter.shared.openBoardTask(item, store: store) }
                    },
                    onInspectHiddenProcess: onInspectHiddenProcess
                )
                .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: show)
    }
}

// MARK: - 独立隔离的尾流式气泡视图（@Observable 属性级追踪，流式增量仅重绘本视图）

private struct LunaActiveStreamingBubbleRow: View {
    let bubble: LunaActiveStreamBubbleState
    let bot: LunaMausBot
    let threadId: String
    let isPrimaryBotChat: Bool
    let allowPureEnglish: Bool

    var body: some View {
        let raw = bubble.text
        let cleaned = LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(
            raw,
            isStreaming: true,
            allowPureEnglish: allowPureEnglish
        ).0
        if !cleaned.isEmpty {
            let segments = LunaMarkdownView.parseSegments(cleaned, isStreaming: true)
            #if os(iOS)
            let visualPad: CGFloat = 4
            #else
            let visualPad: CGFloat = 12
            #endif
            VStack(alignment: .leading, spacing: 6) {
                ForEach(segments) { segment in
                    switch segment {
                    case .text(_, let textBlocks):
                        let isFirstTextSegment = segments.first?.id == segment.id
                        HStack(alignment: .top, spacing: isPrimaryBotChat ? 9 : 12) {
                            if isPrimaryBotChat {
                                if isFirstTextSegment {
                                    LunaLivePrimaryBotAvatar(
                                        bot: bot,
                                        threadId: threadId,
                                        progressSnapshot: nil,
                                        isSending: false,
                                        overrideState: .working,
                                        size: 26,
                                        animated: true,
                                        showStatusRing: true
                                    )
                                    .padding(.top, 1)
                                } else {
                                    Color.clear.frame(width: 26, height: 1)
                                }
                            } else {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(LunaColors.accent)
                                    .frame(width: 2)
                                    .padding(.vertical, 2)
                            }
                            LunaMarkdownView(blocks: textBlocks, isUser: false, isStreaming: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 2)
                    case .visual(_, let visualBlock):
                        LunaMarkdownView(blocks: [visualBlock], isUser: false, isStreaming: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, visualPad)
                            .padding(.vertical, 2)
                    }
                }
            }
        }
    }
}
