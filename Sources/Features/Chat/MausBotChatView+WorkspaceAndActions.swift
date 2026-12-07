import SwiftUI

extension LunaMausBotChatView {
    // MARK: - 统一专属工作台会话插槽

    func topStripCollapsedBinding(for mode: LunaChatWorkspaceMode) -> Binding<Bool> {
        Binding(get: { workspaceModeStore.isTopStripCollapsed(for: mode) }, set: { workspaceModeStore.setTopStripCollapsed($0, for: mode) })
    }

    @ViewBuilder
    var videoStudioCanvasEntryChip: some View {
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
    var workspaceTopSlot: some View {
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

    func refreshWorkspaceState(immediate: Bool) {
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
    var workspaceEmptyCard: some View {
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
    var workspaceComposerAccessorySlot: some View {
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

    func switchThread(to nextTid: String) {
        guard !nextTid.isEmpty else { return }
        maus.preloadThreadFromDiskIfNeeded(threadId: nextTid)
        selectedThreadId = nextTid
    }

    func evaluateAutoCompact() {
        let bid = bot.id, tid = currentThreadId, task = currentTask
        Task { _ = await maus.evaluateAutoCompactIfNeeded(botId: bid, threadId: tid, task: task, isBusy: false) }
    }

    func sendWorkspaceQuickCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dispatchWorkspaceMessage(text: trimmed, files: [], errorFallback: "发送失败，请检查网络后重试。")
    }

    func sendWorkspaceAudioAttachment(_ file: LunaPendingChatFile, prompt: String) {
        dispatchWorkspaceMessage(text: prompt, files: [file], errorFallback: "音频发送失败，请检查网络后重试。")
    }

    func dispatchWorkspaceMessage(text: String, files: [LunaPendingChatFile], errorFallback: String) {
        guard !isComposerLocked else {
            showContextToast(.init(message: "助手正在处理中，请稍候或先点停止", isError: false)); return
        }
        let tb = bot, tid = currentThreadId
        sendErrorNotice = nil
        showNoModelGuideBanner = false
        isNearBottom = true; hasUnreadBelow = false; hasUserScrolledUpInThread = false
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

    func retryFailedSend() {
        guard let payload = threadState.failedRetryPayload else { return }
        let tb = bot, tid = currentThreadId
        sendErrorNotice = nil
        showNoModelGuideBanner = false
        isNearBottom = true; hasUnreadBelow = false; hasUserScrolledUpInThread = false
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

    var connectionOverlayHint: (text: String, isError: Bool)? {
        let router = LunaEndpointRouter.shared
        let noNetElapsed: TimeInterval = {
            guard !router.hasNetworkPath else { return 0 }
            if router.isNoNetworkGraceExpired { return LunaConnectionGracePolicy.noNetworkGraceSeconds }
            return router.noNetworkSince.map { Date().timeIntervalSince($0) } ?? 0
        }()
        return LunaNewUserChatGuidance.connectionBannerCopy(
            isConfigured: maus.isConfigured,
            isConnected: maus.isConnected,
            isReconnecting: maus.isReconnecting,
            isSwitchingRoute: router.isActivelyRecoveringRoute,
            isOnCellularOnly: router.isOnCellularOnly,
            hasNetworkPath: router.hasNetworkPath,
            activeNetworkHint: router.activeNetworkHint,
            isWithinGracePeriod: maus.isWithinDisconnectGracePeriod,
            isAuthExpired: maus.isAuthExpiredError,
            noNetworkDuration: noNetElapsed,
            isServerBusy: maus.isServerBusy
        )
    }

    func showContextToast(_ feedback: LunaContextActionFeedback) {
        contextToastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { contextToast = feedback }
        contextToastDismissTask = Task {
            try? await Task.sleep(for: .seconds(feedback.isError ? 5.0 : 4.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { contextToast = nil }
        }
    }

    func locatePendingWidget(_ target: LunaPendingConfirmationTarget) {
        widgetLocateTask?.cancel()
        hasUserScrolledUpInThread = true
        isNearBottom = false
        stickyBottomUntil = .distantPast
        bottomRecenterTask?.cancel()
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

    func flashWidgetHighlight(_ widgetId: String) {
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

    func pinToBottomForSessionEntry(_ proxy: ScrollViewProxy) {
        let now = Date()
        guard pendingWidgetJumpId == nil, now >= suppressAutoScrollUntil else { return }
        hasUserScrolledUpInThread = false
        isNearBottom = true
        hasUnreadBelow = false
        stickyBottomUntil = max(stickyBottomUntil, now.addingTimeInterval(LunaChatBottomAnchorPolicy.initialEntryStickyDuration))
        scrollToBottom(proxy, animated: false, throttled: false, force: true, recenterAfterLayout: true)
    }

    func handleScrollBottomWatchKeyChanged(oldKey: String, newKey: String, proxy: ScrollViewProxy) {
        let diff = LunaChatBottomAnchorPolicy.parseWatchKeyDiff(oldKey: oldKey, newKey: newKey)
        guard diff.hasScrollRelevantChange else { return }

        let now = Date()
        if LunaChatBottomAnchorPolicy.shouldPinToBottomOnInitialHydration(
            isInitialHistoryHydration: diff.isInitialHistoryHydration,
            hasUserScrolledUp: hasUserScrolledUpInThread,
            now: now,
            suppressAutoScrollUntil: suppressAutoScrollUntil
        ) {
            isNearBottom = true
            hasUnreadBelow = false
            stickyBottomUntil = max(stickyBottomUntil, now.addingTimeInterval(LunaChatBottomAnchorPolicy.initialEntryStickyDuration))
            scrollToBottom(proxy, animated: false, throttled: false, force: true, recenterAfterLayout: true)
            return
        }

        let pendingChanged = diff.streamStateChanged || diff.pendingUploadChanged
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
                recenterAfterLayout: pendingChanged || diff.lastIdChanged || isSticky
            )
        } else if diff.countIncreased && LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil
        ) {
            hasUnreadBelow = true
        }
    }

    func handleStreamingTextChanged(proxy: ScrollViewProxy) {
        guard isThreadBusy || threadState.activeStreamBubble.isActive else { return }
        let now = Date()
        if LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil,
            suppressAutoScrollUntil: suppressAutoScrollUntil,
            force: false
        ) {
            scrollToBottom(proxy, animated: false, throttled: true, minThrottleInterval: 0.09)
        } else if LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(
            isNearBottom: isNearBottom,
            now: now,
            stickyBottomUntil: stickyBottomUntil
        ) {
            hasUnreadBelow = true
        }
    }

    func scrollToBottom(
        _ proxy: ScrollViewProxy,
        animated: Bool,
        throttled: Bool,
        force: Bool = false,
        recenterAfterLayout: Bool = false,
        minThrottleInterval: TimeInterval = 0.30
    ) {
        let now = Date()
        if !force && now < suppressAutoScrollUntil { return }
        if throttled && now.timeIntervalSince(lastAutoScrollAt) < minThrottleInterval { return }
        lastAutoScrollAt = now
        if recenterAfterLayout { bottomRecenterTask?.cancel() }
        // 延迟到当前帧布局测量完成后再滚动，彻底避免 LazyVStack 在图片/上传卡片高度变化时丢锚点引发整屏闪黑
        let task = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            if !force && Date() < suppressAutoScrollUntil { return }
            if !force && !isNearBottom && Date() >= stickyBottomUntil { return }
            if animated {
                withAnimation(.easeOut(duration: 0.14)) { proxy.scrollTo("maus-chat-bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("maus-chat-bottom", anchor: .bottom)
            }
            if recenterAfterLayout {
                for delayMs in [120, 320] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    let nowCheck = Date()
                    if !force && nowCheck < suppressAutoScrollUntil { return }
                    guard !hasUserScrolledUpInThread else { return }
                    if isNearBottom || nowCheck < stickyBottomUntil {
                        proxy.scrollTo("maus-chat-bottom", anchor: .bottom)
                    } else {
                        return
                    }
                }
            }
        }
        if recenterAfterLayout { bottomRecenterTask = task }
    }
}

/// Isolated subview so board/workbench state updates only redraw the top in-flight strip, not the entire chat transcript.
struct LunaGlobalInFlightTaskBarSlot: View {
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

struct LunaActiveStreamingBubbleRow: View {
    let bubble: LunaActiveStreamBubbleState
    let bot: LunaMausBot
    let threadId: String
    let isPrimaryBotChat: Bool
    let allowPureEnglish: Bool
    var onStreamingTick: (() -> Void)? = nil

    @State private var lastScrollCallbackAt: Date = .distantPast

    var body: some View {
        let cleaned = bubble.displayedCleanedText
        Group {
            if !cleaned.isEmpty {
                let segments = LunaMarkdownView.parseSegments(cleaned, isStreaming: true)
                let lastSegmentId = segments.last?.id
                #if os(iOS)
                let visualPad: CGFloat = 4
                #else
                let visualPad: CGFloat = 12
                #endif
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(segments) { segment in
                        let isTailSegment = (segment.id == lastSegmentId)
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
                                            animated: false,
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
                                LunaMarkdownView(blocks: textBlocks, isUser: false, isStreaming: isTailSegment)
                                    .equatable()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 2)
                        case .visual(_, let visualBlock):
                            LunaMarkdownView(blocks: [visualBlock], isUser: false, isStreaming: isTailSegment)
                                .equatable()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, visualPad)
                                .padding(.vertical, 2)
                        }
                    }
                    // P1-3：预留与正式消息底部时间栏等高的 20pt 轻态栏，防止流式结束切换正式气泡时底部骤增弹跳
                    HStack(spacing: 4) {
                        Text("正在输入…")
                            .font(.system(size: 11))
                            .foregroundStyle(LunaColors.tertiaryText)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 20, alignment: .leading)
                    .padding(.leading, isPrimaryBotChat ? 51 : 30)
                    .padding(.trailing, 16)
                }
            }
        }
        // P0-1：24Hz 平滑吐字节流（减少 60-80% UIKit 自撑高失效），切掉同步重入 onStreamingTick
        .background {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !bubble.needsPacingTick)) { timeline in
                Color.clear
                    .onChange(of: timeline.date) { _, now in
                        bubble.advancePacing(at: now)
                    }
            }
        }
        .onChange(of: bubble.displayedCharCount) { _, newCount in
            guard newCount > 0, let onStreamingTick else { return }
            let now = Date()
            if now.timeIntervalSince(lastScrollCallbackAt) >= 0.12 {
                lastScrollCallbackAt = now
                onStreamingTick()
            }
        }
    }
}
