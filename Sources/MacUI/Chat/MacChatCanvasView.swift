#if os(macOS)
import SwiftUI

// MARK: - ChatGPT Mac 级纯净对话画布（720pt 黄金列宽 + 零外框欢迎舞台 + 底部羽化渐隐 + 悬浮玻璃输入舱）

struct MacChatCanvasView: View {
    let initialBot: LunaMausBot
    let initialThreadId: String?
    let showsToolbar: Bool
    let onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?

    private var maus = LunaMausBotStore.shared
    private var workspaceModeStore = LunaChatWorkspaceModeStore.shared
    @Bindable private var router = AppRouter.shared
    @Environment(\.colorScheme) private var scheme

    @State private var selectedThreadId: String
    @State private var visibleWindowSize = LunaChatPaginationPolicy.defaultPageSize
    @State private var copiedMessageId: String? = nil
    @State private var pendingQuote: LunaChatQuoteDraft? = nil
    @State private var composerFocusToken = 0
    @State private var composerTextInjection: LunaComposerTextInjection? = nil
    @State private var showThreadSwitcher = false
    @State private var showQuickModelPicker = false
    @State private var showModelEditor = false
    @State private var showNewTaskSheet = false
    @State private var showHiddenProcessSheet = false
    @State private var showMentionPicker = false
    @State private var showGeminiLiveCall = false
    @State private var sendErrorNotice: String? = nil
    @State private var toastNotice: (text: String, isError: Bool)? = nil
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var isNearBottom = true
    @State private var highlightedWidgetId: String? = nil
    @State private var workingStartedAt: Date? = nil
    @State private var dismissedInterruptedSignature: String? = nil

    init(
        bot: LunaMausBot,
        threadId: String? = nil,
        showsToolbar: Bool = true,
        onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil
    ) {
        self.initialBot = bot
        self.initialThreadId = threadId
        self.showsToolbar = showsToolbar
        self.onOpenBoardTask = onOpenBoardTask
        let resolvedTid = (threadId?.isEmpty == false ? threadId! : bot.activeThreadId)
        self._selectedThreadId = State(initialValue: resolvedTid)
    }

    private var bot: LunaMausBot {
        maus.bots.first { $0.id == initialBot.id } ?? initialBot
    }

    private var currentThreadId: String {
        selectedThreadId.isEmpty ? bot.activeThreadId : selectedThreadId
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
        if let title = currentTask?.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty,
           !["new thread", "新对话", "子话题"].contains(title.lowercased()) {
            return title
        }
        return currentThreadId == bot.activeThreadId ? "\(botDisplayName) · 主会话" : botDisplayName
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
        threadState.job?.isActive == true || (currentThreadId == bot.activeThreadId && bot.isBusy)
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
        return LunaLatestRoundInteractionResolver.activePendingWidgets(in: currentIndexed, receiptStore: receiptStore)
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
        let receiptStore = LunaWidgetLocalReceiptStore.shared
        let activeIds = Set(LunaLatestRoundInteractionResolver.activePendingWidgets(in: messages, receiptStore: receiptStore).map(\.id))
        return Set(messages.filter { $0.widget != nil && !activeIds.contains($0.id) }.map(\.id))
    }

    private var effectiveLiveActivity: LunaLiveTurnActivity? {
        let hasActiveStream = threadState.activeStreamBubble.hasVisibleStreamingText
        if let live = threadState.liveActivity {
            if live.isFailed { return live }
            return (hasActiveStream && live.steps.allSatisfy(\.isDone)) ? nil : live
        }
        guard isThreadBusy && !hasActiveStream else { return nil }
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
                "检查一下系统与设备运行状态"
            ]
        }
        return [
            "汇报一下你当前手头的进展",
            "帮我分析下面这个问题",
            "给我一个最简洁的落地建议"
        ]
    }

    var body: some View {
        let core = ZStack(alignment: .bottom) {
            MacNativeColors.canvasBackground
                .ignoresSafeArea()

            if messages.isEmpty && !threadState.activeStreamBubble.hasVisibleStreamingText && effectiveLiveActivity == nil {
                emptyWelcomeStage
            } else {
                conversationScrollView
            }

            // 顶部悬浮微胶囊（后台并行 / 断线续跑 / 待确认 / 轻量 Toast）
            VStack(spacing: 6) {
                topFloatingPills
                Spacer()
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // 底部 36pt 羽化渐隐遮罩 + 居中悬浮光学输入舱
            VStack(spacing: 0) {
                if !isNearBottom && !messages.isEmpty {
                    scrollToBottomButton
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                MacFloatingComposerDock(
                    placeholder: "给 \(botDisplayName) 发消息…",
                    isBusy: isThreadBusy,
                    isSending: threadState.isSending,
                    focusRequestToken: composerFocusToken,
                    pendingQuote: $pendingQuote,
                    textInjection: composerTextInjection,
                    onMentionTriggerTap: maus.bots.count > 1 ? { showMentionPicker = true } : nil,
                    onStartVoiceCall: isPrimaryBot ? { showGeminiLiveCall = true } : nil,
                    onInterrupt: {
                        Task { await maus.interrupt(bot: bot, threadId: currentThreadId) }
                    },
                    onSend: { text, images, files in
                        await performSend(text: text, images: images, files: files)
                    }
                )
            }
            .background(alignment: .top) {
                LinearGradient(
                    colors: [
                        MacNativeColors.canvasBackground.opacity(0),
                        MacNativeColors.canvasBackground.opacity(0.86),
                        MacNativeColors.canvasBackground
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 54)
                .offset(y: -36)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(bot.id)|\(currentThreadId)") {
            await maus.loadMessages(threadId: currentThreadId, limit: visibleWindowSize)
            maus.startEventStreamIfNeeded()
        }
        .onChange(of: isThreadBusy) { _, busy in
            if busy {
                if workingStartedAt == nil { workingStartedAt = Date() }
            } else {
                workingStartedAt = nil
            }
        }
        .onChange(of: router.pendingComposerFocusNonce) { _, _ in
            if let draft = router.consumePendingComposerPrefill() {
                composerTextInjection = LunaComposerTextInjection(text: draft, replaceTrailingAt: false)
            }
            composerFocusToken &+= 1
        }
        .onChange(of: router.primaryNavigationNonce) { _, _ in
            if isPrimaryBot, let tid = router.pendingPrimaryThreadId, !tid.isEmpty {
                selectedThreadId = tid
            } else if isPrimaryBot {
                selectedThreadId = bot.activeThreadId
            }
        }
        .onChange(of: router.macBotSessionNonce) { _, _ in
            if router.selectedMacBotId == bot.id {
                if let tid = router.pendingMacBotThreadId, !tid.isEmpty {
                    selectedThreadId = tid
                } else {
                    selectedThreadId = bot.activeThreadId
                }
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
                                .font(.system(size: 13))
                                .foregroundStyle(MacNativeColors.label)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .medium))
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
        .padding(.bottom, 110)
        .offset(y: -20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                visibleWindowSize += 30
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.top, 14)
                        .padding(.bottom, 10)
                    }

                    let slice = Array(displayedMessages)
                    let supersededIds = supersededWidgetIds
                    let allowEnglishMap = allowEnglishByMessageId

                    ForEach(slice.indices, id: \.self) { index in
                        let msg = slice[index]
                        let prev = index > 0 ? slice[index - 1] : nil
                        let topSpacing: CGFloat = (prev == nil) ? 20 : ((prev!.isUser && !msg.isUser) ? 16 : 26)
                        messageItemView(
                            msg: msg,
                            allowPureEnglish: allowEnglishMap[msg.id] ?? false,
                            isSuperseded: supersededIds.contains(msg.id)
                        )
                        .id(msg.id)
                        .padding(.top, topSpacing)
                    }

                    if threadState.activeStreamBubble.hasVisibleStreamingText {
                        let streamText = threadState.activeStreamBubble.displayedCleanedText
                        if !streamText.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 7) {
                                    MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 18)
                                    Text(botDisplayName)
                                        .font(.system(size: 12.5, weight: .semibold))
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

                    if let activity = effectiveLiveActivity {
                        MacLiveActivityInlineView(
                            activity: activity,
                            bot: bot,
                            botDisplayName: botDisplayName
                        )
                        .id("mac-live-activity")
                        .padding(.top, 16)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("mac-chat-bottom-anchor")
                        .onAppear { isNearBottom = true }
                        .onDisappear { isNearBottom = false }
                }
                .frame(maxWidth: MacTypography.readingColumnMaxWidth)
                .padding(.horizontal, MacTypography.readingHorizontalPadding)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.bottom, 132, for: .scrollContent)
            .onChange(of: messages.count) { _, _ in
                if isNearBottom {
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onChange(of: threadState.activeStreamBubble.displayedCharCount) { _, _ in
                if isNearBottom {
                    proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macChatScrollToBottom)) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("mac-chat-bottom-anchor", anchor: .bottom)
                }
            }
        }
    }

    private func messageItemView(
        msg: LunaMausMessage,
        allowPureEnglish: Bool,
        isSuperseded: Bool
    ) -> some View {
        MacMessageRowView(
            message: msg,
            bot: bot,
            botDisplayName: botDisplayName,
            threadId: currentThreadId,
            allowPureEnglish: allowPureEnglish,
            isHighlightedWidget: highlightedWidgetId == msg.id,
            isSupersededWidget: isSuperseded,
            isCopied: copiedMessageId == msg.id,
            fontScale: router.macFontScale,
            onCopy: {
                LunaClipboard.copy(msg.displayText)
                copiedMessageId = msg.id
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1500))
                    if copiedMessageId == msg.id { copiedMessageId = nil }
                }
            },
            onQuote: {
                pendingQuote = LunaChatQuoteDraft.make(
                    messageId: msg.id,
                    senderLabel: msg.isUser ? "我" : botDisplayName,
                    rawText: msg.displayText
                )
            }
        )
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
                highlightedWidgetId = target.message.id
                NotificationCenter.default.post(name: .macChatScrollToBottom, object: nil)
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
                        .font(.system(size: 11.5))
                        .foregroundStyle(MacNativeColors.systemOrange)
                    Text("有 \(interruptedItems.count) 项任务因断线暂停")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MacNativeColors.label)
                    Button("一键继续") {
                        Task {
                            let res = await maus.resumeInterruptedItems(interruptedItems)
                            showToast(res.message, isError: res.failed > 0)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    Button {
                        dismissedInterruptedSignature = sig
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .macFloatingControlSurface(in: Capsule())
            }
        }

        if let sendErrorNotice {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.systemRed)
                Text(sendErrorNotice)
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.label)
                    .lineLimit(1)
                Button { self.sendErrorNotice = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .macFloatingControlSurface(in: Capsule())
        }

        if let toastNotice {
            HStack(spacing: 6) {
                Image(systemName: toastNotice.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(toastNotice.isError ? MacNativeColors.systemRed : MacNativeColors.systemGreen)
                Text(toastNotice.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MacNativeColors.label)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .macFloatingControlSurface(in: Capsule())
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var scrollToBottomButton: some View {
        Button {
            NotificationCenter.default.post(name: .macChatScrollToBottom, object: nil)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacNativeColors.label)
                .frame(width: 30, height: 30)
                .macFloatingControlSurface(in: Circle())
        }
        .buttonStyle(.plain)
        .help("回到底部")
    }

    // MARK: - 纯原生 Unified Toolbar（严格 ≤3 组，零灰圆盘，零越界高度）

    @ToolbarContentBuilder
    private var macChatToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                showThreadSwitcher.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(currentThreadTitle)
                        .font(MacTypography.toolbarTitle)
                        .foregroundStyle(MacNativeColors.label)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
            }
            .help("切换或新建话题")
            .popover(isPresented: $showThreadSwitcher, arrowEdge: .bottom) {
                LunaChatThreadSwitcherSheet(
                    bot: bot,
                    botDisplayName: botDisplayName,
                    currentThreadId: currentThreadId,
                    activeTasks: bot.sortedTasks.filter { !$0.isArchivedOrClosed },
                    closedTasks: bot.sortedTasks.filter { $0.isArchivedOrClosed },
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
                        showNewTaskSheet = true
                    },
                    onInspectHiddenProcess: threadState.hiddenProcessMessages.isEmpty ? nil : {
                        showThreadSwitcher = false
                        showHiddenProcessSheet = true
                    },
                    onDismiss: { showThreadSwitcher = false }
                )
                .frame(width: 340, height: 460)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            // 1. 极简无框模型快切
            Button {
                showQuickModelPicker.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(bot.modelDisplayText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }
            }
            .help("快速切换当前模型")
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
                .frame(width: 320, height: 420)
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
                            composerTextInjection = LunaComposerTextInjection(text: "@\(candidate.name) ", replaceTrailingAt: true)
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
        NotificationCenter.default.post(name: .macChatScrollToBottom, object: nil)
        return nil
    }

    private func showToast(_ text: String, isError: Bool) {
        toastDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toastNotice = (text, isError)
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                toastNotice = nil
            }
        }
    }
}

private extension Notification.Name {
    static let macChatScrollToBottom = Notification.Name("luna.mac.chat.scrollToBottom")
}
#endif
