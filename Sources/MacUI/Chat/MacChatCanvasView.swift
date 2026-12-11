#if os(macOS)
    import LunaConnectKit; import SwiftUI
    import UniformTypeIdentifiers

    // MARK: - ChatGPT Mac 级纯净对话画布（720pt 黄金列宽 + 零外框欢迎舞台 + 底部羽化渐隐 + 悬浮玻璃输入舱）

    struct MacChatCanvasView: View {
        let initialBot: LunaMausBot
        let initialThreadId: String?
        let showsToolbar: Bool
        let onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?

        private var maus = LunaMausBotStore.shared
        @Bindable private var router = AppRouter.shared
        @Environment(\.colorScheme) private var scheme

        @State private var selectedThreadId: String
        @State private var visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
        @State private var copiedMessageId: String? = nil
        @State private var pendingQuote: LunaChatQuoteDraft? = nil
        @State private var composerFocusToken = 0
        @State private var composerTextInjection: LunaComposerTextInjection? = nil
        @State private var composerDraftReplacement: LunaComposerTextInjection? = nil
        @State private var externalDrop: MacComposerExternalDrop? = nil
        @State private var isCanvasDropTargeted = false
        @State private var lastDraftEndedWithAt = false
        @State private var showThreadSwitcher = false
        @State private var showQuickModelPicker = false
        @State private var showModelEditor = false
        @State private var showNewTaskSheet = false
        @State private var showHiddenProcessSheet = false
        @State private var showMentionPicker = false
        @State private var showGeminiLiveCall = false
        @State private var sendErrorNotice: String? = nil
        @State private var toastNotice: LunaToastItem? = nil
        @State private var focusState: LunaChatScrollFocusState = .followingBottom
        @State private var isUserScrolling = false
        @State private var isHydratingThread = false
        @State private var unreadBelowCount = 0
        @State private var knownMessageIds: [String] = []
        @State private var lastStreamAutoScrollAt: Date = .distantPast
        @State private var programmaticScrollUntil: Date = .distantPast
        @State private var pendingScrollCommand: MacChatScrollCommand? = nil
        @State private var pinToBottomNonce: Int = 0
        @State private var pinToBottomAnimated: Bool = false
        @State private var trailingPinTask: Task<Void, Never>? = nil
        @State private var highlightedWidgetId: String? = nil
        @State private var widgetHighlightTask: Task<Void, Never>? = nil
        @State private var workingStartedAt: Date? = nil
        @State private var dismissedInterruptedSignature: String? = nil
        @State private var queuedFollowUpsByThread: [String: [MacQueuedFollowUpItem]] = [:]
        @State private var isDrainingQueue = false

        init(
            bot: LunaMausBot,
            threadId: String? = nil,
            showsToolbar: Bool = true,
            onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil
        ) {
            initialBot = bot
            initialThreadId = threadId
            self.showsToolbar = showsToolbar
            self.onOpenBoardTask = onOpenBoardTask
            let remembered = AppRouter.shared.lastRememberedMacThread(for: bot.id)
            let resolvedTid = LunaMacThreadSelectionPolicy.resolveThreadId(
                for: bot,
                requestedThreadId: threadId,
                currentSelectedThreadId: remembered
            )
            _selectedThreadId = State(initialValue: resolvedTid)
        }

        private var bot: LunaMausBot {
            maus.bots.first { $0.id == initialBot.id } ?? initialBot
        }

        private var currentThreadId: String {
            selectedThreadId.isEmpty ? LunaMacThreadSelectionPolicy.preferredLatestThreadId(for: bot) : selectedThreadId
        }

        private var currentTask: LunaMausTask? {
            bot.sortedTasks.first { $0.threadId == currentThreadId }
        }

        private var botDisplayName: String {
            let trimmed = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? maus.primaryBotName : trimmed
        }

        private var isPrimaryBot: Bool { maus.isPrimaryBot(bot) }

        private var currentThreadTitle: String {
            LunaMacToolbarLayoutPolicy.resolvedThreadTitle(
                taskTitle: currentTask?.displayTitle,
                botDisplayName: botDisplayName,
                isMainThread: currentThreadId == bot.activeThreadId
            )
        }

        private var toolbarModelTitle: String {
            LunaMacToolbarLayoutPolicy.sanitizedModelLabel(bot.modelDisplayText)
        }

        private var threadState: LunaMausThreadState {
            maus.threadState(for: currentThreadId)
        }

        private var messages: [LunaMausMessage] {
            threadState.chatDisplayMessages
        }

        private var displayedMessages: ArraySlice<LunaMausMessage> {
            messages.count > visibleWindowSize ? messages.suffix(visibleWindowSize) : messages[...]
        }

        private var earlierHiddenCount: Int {
            max(0, messages.count - displayedMessages.count)
        }

        private var isThreadBusy: Bool {
            LunaThreadBusyPolicy.resolveIsThreadBusy(hasJobSnapshot: threadState.job != nil, jobIsActive: threadState.job?.isActive == true, isMainThread: currentThreadId == bot.activeThreadId, botMainThreadBusy: bot.isMainThreadBusy)
        }

        private var contextDisplayState: LunaContextDisplayState {
            LunaContextDisplayState.resolve(
                task: currentTask ?? bot.tasks?.first { $0.threadId == currentThreadId },
                messages: threadState.messages
            )
        }

        private var allowEnglishByMessageId: [String: Bool] {
            threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).allowEnglishByMessageId
        }

        private var lastUserWasPureEnglish: Bool {
            threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize).lastUserWasPureEnglish
        }

        private var activeInFlightCount: Int {
            guard isPrimaryBot else { return 0 }
            return maus.workingSubBotsCount
        }

        private var interruptedItems: [LunaMausUnifiedBoardItem] {
            if isPrimaryBot {
                return maus.interruptedBoardItems(includePrimaryBot: false)
            }
            if threadState.job?.isInterrupted == true || currentTask?.isTaskInterrupted == true {
                let tid = currentThreadId
                if let matched = maus.boardItems(includePrimaryBot: true).first(where: { $0.threadId == tid }) {
                    return [matched]
                }
            }
            return []
        }

        private var pendingWidgets: [LunaPendingConfirmationTarget] {
            let receiptStore = LunaWidgetLocalReceiptStore.shared
            let currentIndexed = maus.pendingWidgets(for: currentThreadId)
            return LunaLatestRoundInteractionResolver.activePendingWidgets(
                in: currentIndexed,
                receiptStore: receiptStore
            )
            .map {
                LunaPendingConfirmationTarget(
                    threadId: currentThreadId,
                    threadTitle: nil,
                    message: $0,
                    isCurrentThread: true
                )
            }
        }

        private var supersededWidgetIds: Set<String> {
            LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)
        }

        private var effectiveLiveActivity: LunaLiveTurnActivity? {
            let hasActiveStream = threadState.activeStreamBubble.hasVisibleStreamingText
            if let live = threadState.liveActivity {
                if live.isFailed { return live }
                return (hasActiveStream && live.steps.allSatisfy(\.isDone)) ? nil : live
            }
            guard isThreadBusy, !hasActiveStream else { return nil }
            let start = workingStartedAt ?? Date()
            let status = threadState.latestHiddenProcessSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
            return LunaLiveTurnActivity(
                id: "mac-live-\(currentThreadId)",
                startedAt: start,
                phase: .processing,
                currentStatusText: (status?.isEmpty == false) ? status! : "正在思考并处理…",
                steps: []
            )
        }

        private var quickSuggestions: [String] {
            if isPrimaryBot {
                return [
                    "帮我梳理今天的重点事项",
                    "汇总所有助手正在推进的进度",
                    "把刚才的想法整理成执行清单",
                    "检查一下系统与设备运行状态",
                ]
            }
            return [
                "汇报一下你当前手头的进展",
                "帮我分析下面这个问题",
                "给我一个最简洁的落地建议",
            ]
        }

        private var hasAnyTopFloatingPill: Bool {
            if activeInFlightCount > 0 { return true }
            if pendingWidgets.last != nil { return true }
            if !interruptedItems.isEmpty {
                let sig = interruptedItems.map(\.id).joined(separator: ",")
                if dismissedInterruptedSignature != sig { return true }
            }
            if sendErrorNotice != nil || toastNotice != nil { return true }
            return false
        }

        private func pinToBottom(animated: Bool, withTrailingSettle: Bool = false) {
            programmaticScrollUntil = Date().addingTimeInterval(animated ? 0.42 : 0.28)
            pinToBottomAnimated = animated
            pinToBottomNonce &+= 1
            guard withTrailingSettle else { return }
            trailingPinTask?.cancel()
            trailingPinTask = Task { @MainActor in
                for delayMs in [60, 180] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled, focusState == .followingBottom, !isUserScrolling else { return }
                    programmaticScrollUntil = Date().addingTimeInterval(0.20)
                    pinToBottomAnimated = false
                    pinToBottomNonce &+= 1
                }
            }
        }

        var body: some View {
            let core = Group {
                if messages.isEmpty,
                   !threadState.activeStreamBubble.hasVisibleStreamingText,
                   effectiveLiveActivity == nil,
                   threadState.pendingUploadBatch == nil
                {
                    ScrollView(.vertical) {
                        emptyWelcomeStage
                    }
                    .defaultScrollAnchor(.center)
                    .id("mac-empty-welcome-\(currentThreadId)")
                } else {
                    conversationScrollView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacNativeColors.canvasBackground.ignoresSafeArea())
            .overlay {
                if isCanvasDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .background(
                            Color.accentColor.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .padding(12)
                        .overlay {
                            Label("松开即可添加图片或文件到输入框", systemImage: "arrow.down.doc.fill")
                                .font(MacTypography.controlLabel.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL, .image, .png, .tiff], isTargeted: $isCanvasDropTargeted) { providers in
                handleCanvasDroppedProviders(providers)
            }
            // 顶部悬浮微胶囊：原生 safeAreaInset 动态撑开顶部安全区，绝不遮挡「加载更早消息」与首条消息
            .safeAreaInset(edge: .top, spacing: 0) {
                if hasAnyTopFloatingPill {
                    VStack(spacing: 6) {
                        topFloatingPills
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
                }
            }
            // 底部悬浮输入舱：原生 safeAreaInset 动态撑开底部安全区，无论 1 行/7 行/引用/附件/回底按钮均 0 遮挡
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if focusState != .followingBottom, !messages.isEmpty {
                        scrollToBottomButton
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    MacFloatingComposerDock(
                        placeholder: isThreadBusy ? (isPrimaryBot ? "\(botDisplayName)正在忙，随时可直接发送新消息…" : "\(botDisplayName)正在忙，随时可以继续打字排队追问…") : "给 \(botDisplayName) 发消息…",
                        isBusy: isThreadBusy,
                        isSending: threadState.isSending,
                        focusRequestToken: composerFocusToken,
                        pendingQuote: $pendingQuote,
                        textInjection: composerTextInjection,
                        draftReplacement: composerDraftReplacement,
                        externalDrop: externalDrop,
                        queuedFollowUps: isPrimaryBot ? [] : (queuedFollowUpsByThread[currentThreadId] ?? []),
                        onRemoveQueuedItem: { item in
                            removeQueuedFollowUp(item, in: currentThreadId)
                        },
                        onQueueFollowUp: LunaThreadBusyPolicy.shouldQueueFollowUpLocally(isPrimaryBot: isPrimaryBot, isThreadBusy: isThreadBusy) ? { text, images, files in
                            enqueueFollowUp(text: text, images: images, files: files, in: currentThreadId)
                        } : nil,
                        onDraftTextChanged: { newText in
                            handleDraftTextChanged(newText)
                        },
                        onMentionTriggerTap: maus.bots.count > 1 ? { showMentionPicker = true } : nil,
                        onStartVoiceCall: LunaGeminiLiveSession
                            .isVoiceCallAvailable ? { showGeminiLiveCall = true } : nil,
                        onInterrupt: {
                            Task { await maus.interrupt(bot: bot, threadId: currentThreadId) }
                        },
                        onSend: { text, images, files in
                            await performSend(text: text, images: images, files: files)
                        }
                    )
                }
                .padding(.top, 6)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            MacNativeColors.canvasBackground.opacity(0),
                            MacNativeColors.canvasBackground.opacity(0.92),
                            MacNativeColors.canvasBackground,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                )
            }
            .task(id: "\(bot.id)|\(currentThreadId)") {
                trailingPinTask?.cancel()
                isHydratingThread = true
                router.rememberMacThread(currentThreadId, for: bot.id)
                focusState = .followingBottom
                unreadBelowCount = 0
                visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
                knownMessageIds = messages.map(\.id)
                pinToBottom(animated: false, withTrailingSettle: true)
                await maus.loadMessages(threadId: currentThreadId, limit: visibleWindowSize)
                if focusState == .followingBottom, !isUserScrolling {
                    pinToBottom(animated: false, withTrailingSettle: true)
                }
                try? await Task.sleep(for: .milliseconds(220))
                isHydratingThread = false
                maus.startEventStreamIfNeeded()
            }
            .lunaToastAutoDismiss(item: $toastNotice, dismissAnimation: .easeOut(duration: 0.18))
            .onDisappear {
                trailingPinTask?.cancel()
            }
            .onChange(of: selectedThreadId) { _, newTid in
                router.rememberMacThread(newTid, for: bot.id)
            }
            .onChange(of: isThreadBusy) { _, busy in
                if busy {
                    if workingStartedAt == nil { workingStartedAt = Date() }
                } else {
                    workingStartedAt = nil
                    drainNextQueuedFollowUpIfReady(for: currentThreadId)
                }
            }
            .onChange(of: router.pendingComposerFocusNonce) { _, _ in
                if let draft = router.consumePendingComposerPrefill() {
                    composerTextInjection = LunaComposerTextInjection(text: draft, replaceTrailingAt: false)
                }
                composerFocusToken &+= 1
            }
            .onChange(of: router.primaryNavigationNonce) { _, _ in
                guard isPrimaryBot, let requested = router.pendingPrimaryThreadId, !requested.isEmpty else { return }
                let nextTid = LunaMacThreadSelectionPolicy.resolveThreadId(
                    for: bot,
                    requestedThreadId: requested,
                    currentSelectedThreadId: selectedThreadId
                )
                if selectedThreadId != nextTid {
                    selectedThreadId = nextTid
                }
                router.pendingPrimaryThreadId = nil
                if router.pendingMacBotThreadId == requested {
                    router.pendingMacBotThreadId = nil
                }
            }
            .onChange(of: router.macBotSessionNonce) { _, _ in
                guard router.selectedMacBotId == bot.id, let requested = router.pendingMacBotThreadId,
                      !requested.isEmpty else { return }
                let nextTid = LunaMacThreadSelectionPolicy.resolveThreadId(
                    for: bot,
                    requestedThreadId: requested,
                    currentSelectedThreadId: selectedThreadId
                )
                if selectedThreadId != nextTid {
                    selectedThreadId = nextTid
                }
                router.pendingMacBotThreadId = nil
                if isPrimaryBot, router.pendingPrimaryThreadId == requested {
                    router.pendingPrimaryThreadId = nil
                }
            }
            .sheet(isPresented: $showModelEditor) {
                LunaMausBotModelEditorSheet(bot: bot) { msg in
                    showToast(msg, isError: false)
                }
            }
            .sheet(isPresented: $showNewTaskSheet) {
                LunaChatNewTaskSheet(
                    botId: bot.id,
                    botDisplayName: botDisplayName,
                    onCreated: { newTid in
                        showNewTaskSheet = false
                        selectedThreadId = newTid
                    },
                    onCancel: { showNewTaskSheet = false }
                )
            }
            .sheet(isPresented: $showHiddenProcessSheet) {
                LunaChatHiddenProcessSheet(items: threadState.hiddenProcessMessages) {
                    showHiddenProcessSheet = false
                }
            }
            .sheet(isPresented: $showGeminiLiveCall) {
                LunaGeminiLiveCallView(
                    botDisplayName: botDisplayName,
                    threadId: currentThreadId,
                    botId: bot.id,
                    onRefreshChatThread: {
                        let tid = currentThreadId
                        await maus.loadMessages(threadId: tid, limit: visibleWindowSize)
                    },
                    onDismiss: { showGeminiLiveCall = false }
                )
            }
            .popover(isPresented: $showMentionPicker, arrowEdge: .bottom) {
                mentionPickerPopover
            }

            if showsToolbar {
                core
                    .toolbar { macChatToolbar }
                    .inspector(isPresented: $router.showChatInspector) {
                        MacInspectorView(
                            bot: bot,
                            threadId: currentThreadId,
                            contextState: contextDisplayState,
                            messages: messages,
                            onCompactContext: {
                                Task {
                                    let res = await maus.compactContext(botId: bot.id, threadId: currentThreadId)
                                    showToast(res.message, isError: !res.ok)
                                }
                            },
                            onOpenBoardTask: onOpenBoardTask
                        )
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
                    }
            } else {
                core
            }
        }

        // MARK: - 纯净零外框欢迎舞台（彻底消灭卡套卡）

        private var emptyWelcomeStage: some View {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 44)
                    Text(isPrimaryBot ? "有什么可以帮您？" : "直接和 \(botDisplayName) 开始")
                        .font(MacTypography.welcomeTitle)
                        .tracking(-0.3)
                        .foregroundStyle(MacNativeColors.label)
                    if !bot.roleSummary.isEmpty {
                        Text(bot.roleSummary)
                            .font(.system(size: 13))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 10)], spacing: 10) {
                    ForEach(quickSuggestions, id: \.self) { prompt in
                        Button {
                            Task { _ = await performSend(text: prompt, images: [], files: []) }
                        } label: {
                            HStack(spacing: 8) {
                                Text(prompt)
                                    .font(MacTypography.controlLabel)
                                    .foregroundStyle(MacNativeColors.label)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                Color.primary.opacity(scheme == .dark ? 0.045 : 0.03),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(MacNativeColors.separator.opacity(0.45), lineWidth: 0.5)
                            )
                            .macNativeHover(cornerRadius: 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 660)
            }
            .padding(.horizontal, MacTypography.readingHorizontalPadding)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }

        // MARK: - 720pt 黄金列宽对话流

        private var conversationScrollView: some View {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if earlierHiddenCount > 0 {
                            HStack {
                                Spacer()
                                Button("加载更早的 \(min(earlierHiddenCount, 30)) 条消息") {
                                    let anchorId = displayedMessages.first?.id
                                    focusState = .readingHistory
                                    visibleWindowSize += 30
                                    if let anchorId {
                                        DispatchQueue.main.async {
                                            programmaticScrollUntil = Date().addingTimeInterval(0.2)
                                            proxy.scrollTo(anchorId, anchor: .top)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Spacer()
                            }
                            .padding(.top, 14)
                            .padding(.bottom, 10)
                        }

                        let layoutSnapshot = threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize)
                        let streamPartition = LunaInlineWidgetLayout.partitionForActiveStream(
                            rows: layoutSnapshot.displayRows,
                            activeStreamTurnId: threadState.activeStreamBubble.turnId,
                            activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                            isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState
                                .activeStreamBubble.hasVisibleStreamingText
                        )
                        let rowItems = buildMacRowItems(from: streamPartition.rows)
                        let supersededIds = supersededWidgetIds
                        let allowEnglishMap = layoutSnapshot.allowEnglishByMessageId

                        ForEach(rowItems) { item in
                            messageItemView(
                                row: item.row,
                                allowPureEnglish: allowEnglishMap[item.row.message.id] ?? false,
                                supersededIds: supersededIds
                            )
                            .geometryGroup()
                            .id(item.id)
                            .padding(.top, item.topSpacing)
                        }

                        if threadState.activeStreamBubble.hasVisibleStreamingText {
                            let streamText = threadState.activeStreamBubble.displayedCleanedText
                            if !streamText.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 22)
                                        Text(botDisplayName)
                                            .font(MacTypography.controlLabel.weight(.semibold))
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                    }
                                    MacMarkdownView(
                                        text: streamText,
                                        isUser: false,
                                        isStreaming: true,
                                        fontScale: router.macFontScale
                                    )
                                }
                                .id("mac-stream-bubble")
                                .padding(.top, 16)
                            }
                        }

                        // 属于当前流式回合的纯交互卡片固定锚定在活跃流式正文正下方，杜绝流式→落盘上下跳动
                        if !streamPartition.trailingWidgets.isEmpty {
                            ForEach(streamPartition.trailingWidgets) { widgetMsg in
                                messageItemView(
                                    row: LunaInlineWidgetRow(message: widgetMsg),
                                    allowPureEnglish: layoutSnapshot.lastUserWasPureEnglish,
                                    supersededIds: supersededIds
                                )
                                .id(widgetMsg.id)
                                .padding(.top, 10)
                            }
                        }

                        if let activity = effectiveLiveActivity {
                            MacLiveActivityInlineView(
                                activity: activity,
                                bot: bot,
                                botDisplayName: botDisplayName
                            )
                            .id("mac-live-activity")
                            .padding(.top, 16)
                        }

                        if let pending = threadState.pendingUploadBatch {
                            LunaPendingUploadBubbleView(
                                batch: pending,
                                onRetry: {
                                    let tb = bot
                                    let tid = currentThreadId
                                    Task { _ = await maus.retryPendingUpload(to: tb, threadId: tid) }
                                },
                                onCancel: {
                                    maus.cancelPendingUpload(threadId: currentThreadId)
                                }
                            )
                            .id("mac-pending-upload-\(pending.id)")
                            .padding(.top, 12)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("mac-chat-bottom-anchor")
                    }
                    .scrollTargetLayout()
                    .frame(maxWidth: MacTypography.readingColumnMaxWidth)
                    .padding(.horizontal, MacTypography.readingHorizontalPadding)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                }
                .modifier(
                    MacScrollFocusObserverModifier(
                        focusState: $focusState,
                        isUserScrolling: $isUserScrolling,
                        isHydratingThread: isHydratingThread,
                        programmaticScrollUntil: programmaticScrollUntil,
                        pinToBottomNonce: pinToBottomNonce,
                        pinToBottomAnimated: pinToBottomAnimated,
                        onReattachedToBottom: {
                            unreadBelowCount = 0
                            if visibleWindowSize > LunaChatPaginationPolicy.defaultPageSize {
                                visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
                            }
                        }
                    )
                )
                .onChange(of: messages.map(\.id)) { _, newIds in
                    let oldTotal = knownMessageIds.count
                    let delta = LunaChatCollectionAnchorPolicy.appendedTailMessageCount(
                        oldMessageIds: knownMessageIds,
                        newMessageIds: newIds
                    )
                    let isInitialHydration = (oldTotal == 0 && !newIds.isEmpty)
                    knownMessageIds = newIds

                    if isInitialHydration, focusState == .followingBottom {
                        pinToBottom(animated: false, withTrailingSettle: true)
                        DispatchQueue.main.async {
                            proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
                        }
                        return
                    }

                    guard delta > 0 else { return }
                    if focusState != .followingBottom {
                        // 阅读历史 / 定位卡片态：同步扩容滑窗不裁头、累加未读计数，绝对不抢跳！
                        visibleWindowSize = LunaChatCollectionAnchorPolicy.reconcileVisibleWindow(
                            currentWindow: visibleWindowSize,
                            defaultPageSize: LunaChatPaginationPolicy.defaultPageSize,
                            oldTotal: oldTotal,
                            newTotal: newIds.count,
                            focusState: focusState
                        )
                        unreadBelowCount += delta
                    } else if LunaChatCollectionAnchorPolicy.shouldAutoFollowOnTailEvent(
                        focusState: focusState,
                        isUserInteracting: isUserScrolling
                    ) {
                        pinToBottom(animated: true, withTrailingSettle: true)
                    }
                }
                .onChange(of: threadState.activeStreamBubble.displayedCharCount) { _, _ in
                    guard LunaChatCollectionAnchorPolicy.shouldAutoFollowOnTailEvent(
                        focusState: focusState,
                        isUserInteracting: isUserScrolling
                    ) else { return }
                    let now = Date()
                    guard now.timeIntervalSince(lastStreamAutoScrollAt) >= 0.12 else { return }
                    lastStreamAutoScrollAt = now
                    pinToBottom(animated: false, withTrailingSettle: false)
                }
                .onAppear {
                    knownMessageIds = messages.map(\.id)
                    if focusState == .followingBottom {
                        pinToBottom(animated: false, withTrailingSettle: true)
                        if messages.count <= 6 {
                            DispatchQueue.main.async {
                                proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
                            }
                        }
                    }
                }
                .onChange(of: pendingScrollCommand) { _, cmd in
                    guard let cmd else { return }
                    switch cmd.target {
                    case let .bottom(animated):
                        focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserSendOrJumpBottom()
                        unreadBelowCount = 0
                        pinToBottom(animated: animated, withTrailingSettle: true)
                    case let .message(targetId, anchor, animated):
                        programmaticScrollUntil = Date().addingTimeInterval(animated ? 0.35 : 0.18)
                        if animated {
                            withAnimation(.easeInOut(duration: 0.24)) {
                                proxy.scrollTo(targetId, anchor: anchor)
                            }
                        } else {
                            proxy.scrollTo(targetId, anchor: anchor)
                        }
                    }
                }
            }
            .id("mac-chat-scroll-\(currentThreadId)")
        }

        private func buildMacRowItems(from rows: [LunaInlineWidgetRow]) -> [MacChatRowItem] {
            var result: [MacChatRowItem] = []
            result.reserveCapacity(rows.count)
            for index in rows.indices {
                let row = rows[index]
                let prev = index > 0 ? rows[index - 1].message : nil
                let topSpacing: CGFloat = (prev == nil) ? 20 : ((prev!.isUser && !row.message.isUser) ? 16 : 26)
                result.append(MacChatRowItem(row: row, topSpacing: topSpacing))
            }
            return result
        }

        private func resolvedRowHighlightId(for row: LunaInlineWidgetRow) -> String? {
            guard let hid = highlightedWidgetId else { return nil }
            if hid == row.message.id || row.attachedWidgets.contains(where: { $0.id == hid }) { return hid }
            return nil
        }

        private func resolvedRowSupersededIds(
            for row: LunaInlineWidgetRow,
            in supersededIds: Set<String>
        ) -> Set<String> {
            guard !supersededIds.isEmpty else { return [] }
            var ids = Set<String>()
            if supersededIds.contains(row.message.id) { ids.insert(row.message.id) }
            for widget in row.attachedWidgets where supersededIds.contains(widget.id) { ids.insert(widget.id) }
            return ids
        }

        private func resolvedCompletedProcess(for msg: LunaMausMessage) -> LunaCompletedProcessRecord? {
            guard !msg.isUser, !msg.isCompaction, !msg.id.hasPrefix("stream-") else { return nil }
            return threadState.completedProcessRecord(for: msg, digestsByTurnId: maus.digestsByTurnId)
        }

        private func messageItemView(
            row: LunaInlineWidgetRow,
            allowPureEnglish: Bool,
            supersededIds: Set<String>
        ) -> some View {
            let msg = row.message
            return MacMessageRowView(
                message: msg,
                attachedWidgets: row.attachedWidgets,
                attachedMediaMessages: row.attachedMediaMessages,
                bot: bot,
                botDisplayName: botDisplayName,
                threadId: currentThreadId,
                allowPureEnglish: allowPureEnglish,
                highlightedWidgetId: resolvedRowHighlightId(for: row),
                supersededWidgetIds: resolvedRowSupersededIds(for: row, in: supersededIds),
                isCopied: copiedMessageId == msg.id,
                fontScale: router.macFontScale,
                completedProcessRecord: resolvedCompletedProcess(for: msg),
                onCopy: { copyMessageText(msg) },
                onQuote: {
                    pendingQuote = LunaChatQuoteDraft.make(
                        messageId: msg.id,
                        senderLabel: msg.isUser ? "我" : botDisplayName,
                        rawText: msg.displayText
                    )
                },
                onEditAndResend: msg.isUser ? {
                    composerDraftReplacement = LunaComposerTextInjection(
                        text: msg.displayText,
                        replaceTrailingAt: false
                    )
                    composerFocusToken &+= 1
                } : nil,
                onRegenerate: !msg.isUser ? { regenerateReply(forAssistantMessageId: msg.id) } : nil
            )
        }

        private func copyMessageText(_ msg: LunaMausMessage) {
            LunaClipboard.copy(msg.displayText)
            copiedMessageId = msg.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                if copiedMessageId == msg.id { copiedMessageId = nil }
            }
        }

        // MARK: - 顶部极简悬浮微胶囊（仅在有真实状态时出现）

        @ViewBuilder
        private var topFloatingPills: some View {
            if activeInFlightCount > 0 {
                Button {
                    router.selectedTab = .board
                } label: {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                        Text("\(activeInFlightCount) 位助手后台推进中 · 查看")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacNativeColors.label)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .macFloatingControlSurface(in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if let target = pendingWidgets.last {
                Button {
                    locatePendingWidget(messageId: target.message.id)
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(MacNativeColors.systemOrange).frame(width: 6, height: 6)
                        Text("有待确认事项，点击定位")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacNativeColors.label)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .macFloatingControlSurface(in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !interruptedItems.isEmpty {
                let sig = interruptedItems.map(\.id).joined(separator: ",")
                if dismissedInterruptedSignature != sig {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(MacNativeColors.systemOrange)
                        Text("有 \(interruptedItems.count) 项任务因断线暂停")
                            .font(MacTypography.metadataMedium)
                            .foregroundStyle(MacNativeColors.label)
                        Button("一键继续") {
                            Task {
                                let res = await maus.resumeInterruptedItems(interruptedItems)
                                showToast(res.message, isError: res.failed > 0)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button {
                            dismissedInterruptedSignature = sig
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .macFloatingControlSurface(in: Capsule())
                }
            }

            if let sendErrorNotice {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(MacNativeColors.systemRed)
                    Text(sendErrorNotice)
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.label)
                        .lineLimit(1)
                    Button { self.sendErrorNotice = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .macFloatingControlSurface(in: Capsule())
            }

            if let toastNotice {
                HStack(spacing: 6) {
                    Image(systemName: toastNotice.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(toastNotice.isError ? MacNativeColors.systemRed : MacNativeColors.systemGreen)
                    Text(toastNotice.message)
                        .font(MacTypography.metadataMedium)
                        .foregroundStyle(MacNativeColors.label)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .macFloatingControlSurface(in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }

        private var scrollToBottomButton: some View {
            let isStreamingOrBusy = isThreadBusy || threadState.activeStreamBubble.hasVisibleStreamingText
            let pillText = LunaChatCollectionAnchorPolicy.scrollToBottomPillText(
                unreadCount: unreadBelowCount,
                isStreamingOrWorking: isStreamingOrBusy
            )
            return Button {
                pendingScrollCommand = MacChatScrollCommand(target: .bottom(animated: true))
            } label: {
                if let pillText {
                    HStack(spacing: 6) {
                        if unreadBelowCount > 0 {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                        } else if isStreamingOrBusy {
                            Circle()
                                .fill(MacNativeColors.systemBlue)
                                .frame(width: 6, height: 6)
                        }
                        Image(systemName: "arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MacNativeColors.label)
                        Text(pillText)
                            .font(MacTypography.metadataMedium)
                            .foregroundStyle(MacNativeColors.label)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .macFloatingControlSurface(in: Capsule())
                } else {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)
                        .frame(width: 34, height: 34)
                        .macFloatingControlSurface(in: Circle())
                }
            }
            .buttonStyle(.plain)
            .help(pillText ?? "回到底部")
        }

        // MARK: - 纯原生 Unified Toolbar（严格 ≤3 组，零灰圆盘，零越界高度）

        @ToolbarContentBuilder
        private var macChatToolbar: some ToolbarContent {
            ToolbarItem(placement: .navigation) {
                Button {
                    showThreadSwitcher.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text(currentThreadTitle)
                            .font(MacTypography.toolbarTitle)
                            .foregroundStyle(MacNativeColors.label)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                            .fixedSize()
                    }
                    .frame(maxWidth: CGFloat(LunaMacToolbarLayoutPolicy.maxThreadTitleWidth), alignment: .leading)
                    .transaction { $0.animation = nil }
                }
                .help("\(currentThreadTitle)（点击切换或新建话题）")
                .popover(isPresented: $showThreadSwitcher, arrowEdge: .bottom) {
                    LunaChatThreadSwitcherSheet(
                        bot: bot,
                        botDisplayName: botDisplayName,
                        currentThreadId: currentThreadId,
                        activeTasks: bot.sortedTasks.filter { !$0.isArchivedOrClosed },
                        closedTasks: bot.sortedTasks.filter(\.isArchivedOrClosed),
                        hiddenProcessCount: threadState.hiddenProcessMessages.count,
                        onSelectThread: { tid in
                            selectedThreadId = tid
                            showThreadSwitcher = false
                        },
                        onCloseTask: { task in
                            Task {
                                let res = await maus.closeThread(botId: bot.id, threadId: task.threadId)
                                showToast(res.message, isError: !res.ok)
                            }
                        },
                        onReopenTask: { task in
                            Task {
                                let res = await maus.reopenThread(botId: bot.id, threadId: task.threadId)
                                showToast(res.message, isError: !res.ok)
                            }
                        },
                        onCreateNew: {
                            showThreadSwitcher = false
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(80))
                                showNewTaskSheet = true
                            }
                        },
                        onInspectHiddenProcess: threadState.hiddenProcessMessages.isEmpty ? nil : {
                            showThreadSwitcher = false
                            showHiddenProcessSheet = true
                        },
                        onDismiss: { showThreadSwitcher = false }
                    )
                    .frame(width: 380, height: 500)
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                // 1. 极简无框模型快切
                Button {
                    showQuickModelPicker.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(toolbarModelTitle)
                            .font(MacTypography.controlLabel)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                            .fixedSize()
                    }
                    .frame(maxWidth: CGFloat(LunaMacToolbarLayoutPolicy.maxModelTitleWidth), alignment: .trailing)
                    .transaction { $0.animation = nil }
                }
                .help("快速切换当前模型（\(toolbarModelTitle)）")
                .popover(isPresented: $showQuickModelPicker, arrowEdge: .bottom) {
                    LunaQuickModelPickerSheet(
                        bot: bot,
                        threadId: currentThreadId,
                        onModelChanged: { msg in showToast(msg, isError: false) },
                        onOpenFullEditor: {
                            showQuickModelPicker = false
                            showModelEditor = true
                        }
                    )
                    .frame(width: 380, height: 490)
                }

                // 2. 仅异常时才出现的网络警示灯
                MacNetworkAlertToolbarButton()

                // 3. 原生通知铃铛
                MacNativeBellToolbarButton()

                // 4. 原生右侧检查器开关
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        router.showChatInspector.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("展开 / 收起右侧检查器 (⌘\\)")
                .accessibilityLabel("右侧检查器")
            }
        }

        private var mentionPickerPopover: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("点名同事")
                    .font(MacTypography.sidebarSection)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(maus.bots) { candidate in
                            Button {
                                composerTextInjection = LunaComposerTextInjection(
                                    text: "@\(candidate.name) ",
                                    replaceTrailingAt: true
                                )
                                showMentionPicker = false
                            } label: {
                                HStack(spacing: 8) {
                                    MacCleanBotAvatar(bot: candidate, size: 18)
                                    Text(candidate.name)
                                        .font(.system(size: 13))
                                        .foregroundStyle(MacNativeColors.label)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                                .macNativeHover(cornerRadius: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
            }
            .frame(width: 220, height: 260)
        }

        // MARK: - Actions

        private func handleDraftTextChanged(_ newText: String) {
            let endsWithAt = newText.hasSuffix("@")
            defer { lastDraftEndedWithAt = endsWithAt }
            guard maus.bots.count > 1, endsWithAt, !lastDraftEndedWithAt else { return }
            // 仅在行首或空白后输入 @ 时自动弹出点名面板，避免输入邮箱地址误触
            let prefixBeforeAt = newText.dropLast()
            if let prevChar = prefixBeforeAt.last, !prevChar.isWhitespace, !prevChar.isNewline {
                return
            }
            showMentionPicker = true
        }

        private func regenerateReply(forAssistantMessageId assistantMsgId: String) {
            guard let idx = messages.firstIndex(where: { $0.id == assistantMsgId }) else { return }
            let precedingUserText = messages[..<idx]
                .last(where: { $0.isUser && !$0.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
                .displayText
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let prompt = precedingUserText, !prompt.isEmpty else {
                showToast("未找到对应的上一条提问，无法重新生成", isError: true)
                return
            }
            showToast("正在重新生成回复…", isError: false)
            Task {
                _ = await performSend(text: prompt, images: [], files: [])
            }
        }

        private func handleCanvasDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
            let accepted = providers.filter(isSupportedDropProvider)
            guard !accepted.isEmpty else { return false }
            Task { await ingestDroppedProviders(accepted) }
            return true
        }

        private func isSupportedDropProvider(_ provider: NSItemProvider) -> Bool {
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.png.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }

        private func ingestDroppedProviders(_ accepted: [NSItemProvider]) async {
            var collectedURLs: [URL] = []
            for provider in accepted {
                if let url = await loadDroppedFileURL(from: provider) {
                    collectedURLs.append(url)
                    continue
                }
                if let drop = await loadDroppedImage(from: provider) {
                    externalDrop = drop
                }
            }
            if !collectedURLs.isEmpty {
                externalDrop = MacComposerExternalDrop(payload: .fileURLs(collectedURLs))
            }
        }

        private func loadDroppedFileURL(from provider: NSItemProvider) async -> URL? {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
            return await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let decoded = URL(dataRepresentation: data, relativeTo: nil) {
                        continuation.resume(returning: decoded)
                    } else if let direct = item as? URL {
                        continuation.resume(returning: direct)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }

        private func loadDroppedImage(from provider: NSItemProvider) async -> MacComposerExternalDrop? {
            let typeId: String? = [UTType.png.identifier, UTType.tiff.identifier, UTType.image.identifier]
                .first { provider.hasItemConformingToTypeIdentifier($0) }
            guard let typeId else { return nil }
            let data: Data? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            guard let data, !data.isEmpty else { return nil }
            let ext = (typeId == UTType.png.identifier) ? "png" : "tiff"
            return MacComposerExternalDrop(
                payload: .imageData(data, suggestedName: "dropped_\(Int(Date().timeIntervalSince1970)).\(ext)")
            )
        }

        private func performSend(
            text: String,
            images: [LunaPendingChatImage],
            files: [LunaPendingChatFile]
        ) async -> String? {
            sendErrorNotice = nil
            let ok = await maus.sendMessage(
                to: bot,
                threadId: currentThreadId,
                text: text,
                images: images,
                files: files
            )
            if !ok {
                let err = maus.lastError ?? "发送未成功，请检查网络连接后重试。"
                sendErrorNotice = err
                return err
            }
            pendingScrollCommand = MacChatScrollCommand(target: .bottom(animated: true))
            return nil
        }

        // MARK: - 排队追问管理（FIFO 自动出队 + 撤回）

        private func enqueueFollowUp(
            text: String,
            images: [LunaPendingChatImage],
            files: [LunaPendingChatFile],
            in threadId: String
        ) {
            let item = MacQueuedFollowUpItem(text: text, images: images, files: files)
            withAnimation(.easeOut(duration: 0.16)) {
                var list = queuedFollowUpsByThread[threadId] ?? []
                list.append(item)
                queuedFollowUpsByThread[threadId] = list
            }
            showToast("已加入排队，上一轮结束后自动发送", isError: false)
        }

        private func removeQueuedFollowUp(_ item: MacQueuedFollowUpItem, in threadId: String) {
            withAnimation(.easeOut(duration: 0.16)) {
                var list = queuedFollowUpsByThread[threadId] ?? []
                list.removeAll { $0.id == item.id }
                if list.isEmpty {
                    queuedFollowUpsByThread.removeValue(forKey: threadId)
                } else {
                    queuedFollowUpsByThread[threadId] = list
                }
            }
        }

        private func drainNextQueuedFollowUpIfReady(for threadId: String) {
            guard !isDrainingQueue, !isThreadBusy, var list = queuedFollowUpsByThread[threadId],
                  !list.isEmpty else { return }
            let next = list.removeFirst()
            withAnimation(.easeOut(duration: 0.16)) {
                if list.isEmpty {
                    queuedFollowUpsByThread.removeValue(forKey: threadId)
                } else {
                    queuedFollowUpsByThread[threadId] = list
                }
            }
            isDrainingQueue = true
            Task { @MainActor in
                defer { isDrainingQueue = false }
                let err = await performSend(text: next.text, images: next.images, files: next.files)
                if err != nil {
                    // 发送失败不盲目自动重试，放回队首等待下一轮或用户撤回
                    var current = queuedFollowUpsByThread[threadId] ?? []
                    current.insert(next, at: 0)
                    queuedFollowUpsByThread[threadId] = current
                }
            }
        }

        private func locatePendingWidget(messageId: String) {
            focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnLocateAnchor()
            var needsWindowExpand = false
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                let needed = messages.count - idx + 20
                if needed > visibleWindowSize {
                    visibleWindowSize = needed
                    needsWindowExpand = true
                }
            }
            highlightedWidgetId = messageId
            widgetHighlightTask?.cancel()
            widgetHighlightTask = Task { @MainActor in
                if needsWindowExpand {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled else { return }
                }
                let layoutSnapshot = threadState.resolvedChatLayoutSnapshot(windowSize: visibleWindowSize)
                let streamPart = LunaInlineWidgetLayout.partitionForActiveStream(
                    rows: layoutSnapshot.displayRows,
                    activeStreamTurnId: threadState.activeStreamBubble.turnId,
                    activeStreamStartedAtMs: threadState.activeStreamBubble.atMs,
                    isActiveStreamVisible: threadState.activeStreamBubble.isActive && threadState.activeStreamBubble
                        .hasVisibleStreamingText
                )
                let hostId = LunaInlineWidgetLayout.hostMessageId(
                    forWidgetId: messageId,
                    in: streamPart.rows,
                    trailingWidgets: streamPart.trailingWidgets
                ) ?? messageId
                pendingScrollCommand = MacChatScrollCommand(
                    target: .message(id: hostId, anchor: .center, animated: true)
                )
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                if highlightedWidgetId == messageId {
                    highlightedWidgetId = nil
                }
            }
        }

        private func showToast(_ text: String, isError: Bool) {
            withAnimation(.easeOut(duration: 0.18)) {
                toastNotice = LunaToastItem(message: text, isError: isError, duration: .milliseconds(2200))
            }
        }
    }

    private struct MacChatRowItem: Identifiable {
        let row: LunaInlineWidgetRow
        let topSpacing: CGFloat
        var id: String { row.id }
    }

    private struct MacChatScrollCommand: Equatable {
        enum Target: Equatable {
            case bottom(animated: Bool)
            case message(id: String, anchor: UnitPoint, animated: Bool)
        }

        let id = UUID()
        let target: Target
    }
#endif
