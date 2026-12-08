import SwiftUI

extension LunaMausBotChatView {
    #if os(macOS)
    // MARK: - macOS 单行原生融合工具栏（52pt，与系统交通灯同行，主控严格 ≤3 组）

    @ToolbarContentBuilder
    var macUnifiedToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            HStack(spacing: 8) {
                if isPrimaryBotChat {
                    Button {
                        showAvatarSkinPicker = true
                    } label: {
                        LunaLivePrimaryBotAvatar(
                            bot: bot,
                            threadId: currentThreadId,
                            progressSnapshot: progressSnapshot,
                            isSending: threadState.isSending,
                            size: 24
                        )
                    }
                    .buttonStyle(.plain)
                    .help("切换主助手形象")
                    .accessibilityLabel("切换主助手形象")
                } else {
                    LunaMausBotAvatar(bot: bot, size: 24)
                }

                Button {
                    showThreadSwitcherSheet.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(currentThreadTitle)
                            .font(LunaTypography.pageTitle)
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(LunaTypography.microSemibold)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .lunaMacHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("切换或新建会话")
                .accessibilityLabel("切换或新建会话")
                .popover(isPresented: $showThreadSwitcherSheet, arrowEdge: .bottom) {
                    LunaChatThreadSwitcherSheet(
                        bot: bot, botDisplayName: botDisplayName, currentThreadId: currentThreadId,
                        activeTasks: visibleThreadTasks, closedTasks: closedThreadTasks, hiddenProcessCount: hiddenProcessMessages.count,
                        onSelectThread: { switchThread(to: $0); showThreadSwitcherSheet = false },
                        onCloseTask: handleCloseThread, onReopenTask: handleReopenThread,
                        onCreateNew: { showThreadSwitcherSheet = false; showNewTaskSheet = true },
                        onInspectHiddenProcess: hiddenProcessMessages.isEmpty ? nil : { showThreadSwitcherSheet = false; showHiddenProcessSheet = true },
                        onDismiss: { showThreadSwitcherSheet = false }
                    )
                    .frame(width: 340, height: 460)
                }

                Menu {
                    Section("当前会话状态") {
                        Text("上下文：\(contextDisplayState.summaryText)")
                        Button {
                            Task {
                                let res = await maus.compactContext(botId: bot.id, threadId: currentThreadId)
                                showContextToast(.init(message: res.message, isError: !res.ok))
                            }
                        } label: {
                            Label("整理压缩上下文", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        if !currentThreadId.isEmpty {
                            Button {
                                LunaClipboard.copy(currentThreadId)
                                showContextToast(.init(message: "已复制会话编号", isError: false))
                            } label: {
                                Label("复制会话编号", systemImage: "doc.on.doc")
                            }
                        }
                    }

                    if workspaceMode != .standard || !isWorkspaceModeAuto {
                        Section("专属界面") {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    workspaceModeStore.setSessionOverride(nil, for: currentThreadId, previousMode: workspaceMode)
                                }
                            } label: {
                                Label("自动跟随场景（推荐）", systemImage: isWorkspaceModeAuto ? "checkmark" : "sparkles")
                            }
                            if workspaceMode != .standard {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        workspaceModeStore.setSessionOverride(.standard, for: currentThreadId, previousMode: workspaceMode)
                                    }
                                } label: {
                                    Label("暂时收起专属界面", systemImage: !isWorkspaceModeAuto && workspaceMode == .standard ? "checkmark" : "bubble.left.and.bubble.right")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .lunaMacHover(cornerRadius: 6)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("会话详情与操作")
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            // 1. 模型快切胶囊（原地轻浮层）
            Button {
                showQuickModelPicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(LunaColors.accent).frame(width: 5, height: 5)
                    Text(bot.modelDisplayText)
                        .font(LunaTypography.metaMedium.monospaced())
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(LunaColors.surfaceElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                .frame(maxWidth: 140)
            }
            .buttonStyle(.plain)
            .help("快速切换模型")
            .accessibilityLabel("快速切换模型")
            .popover(isPresented: $showQuickModelPicker, arrowEdge: .bottom) {
                LunaQuickModelPickerSheet(
                    bot: bot,
                    threadId: currentThreadId,
                    onModelChanged: { msg in showNoModelGuideBanner = false; showContextToast(.init(message: msg, isError: false)) },
                    onOpenFullEditor: { showQuickModelPicker = false; showModelEditor = true }
                )
                .frame(width: 320, height: 420)
            }

            // 2. 紧凑网络红绿灯
            if embedded {
                LunaNetworkTrafficLightButton()
            }

            // 3. 通知铃铛 + 右侧双栏开关
            if embedded {
                LunaNotificationBellButton(bindGlobalPopover: AppRouter.shared.selectedTab == .inbox)
            }

            Button {
                withAnimation(LunaMotion.snappy) {
                    AppRouter.shared.showChatInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(AppRouter.shared.showChatInspector ? LunaColors.accent : LunaColors.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(AppRouter.shared.showChatInspector ? LunaColors.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                    .lunaMacHover(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .help("展开 / 收起右侧双栏 (⌘\\)")
            .accessibilityLabel("右侧双栏详情")
        }
    }
    #endif

    // MARK: - 顶部紧凑悬浮信息舱

    var compactHeaderBar: some View {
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
                    LunaMausBotAvatar(bot: bot, size: 30)
                } else {
                    Circle().fill(maus.connectionHealth == .green ? LunaColors.success : LunaColors.warning).frame(width: 7, height: 7)
                }

                Button { LunaHaptics.selection(); showThreadSwitcherSheet = true } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(currentThreadTitle).font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        }
                        if isPrimaryBotChat {
                            HStack(spacing: 4) {
                                Circle().fill(maus.connectionHealth == .green ? primaryAvatarLiveState.accentColor : LunaColors.warning).frame(width: 5.5, height: 5.5)
                                Text(primaryAvatarLiveState == .idle ? "在线 · 点头像换肤" : primaryAvatarLiveState.statusHint)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                }.buttonStyle(.plain).layoutPriority(1).accessibilityLabel("切换或关闭会话")

                Spacer(minLength: 4)

                Button { LunaHaptics.selection(); showQuickModelPicker = true } label: {
                    HStack(spacing: 5) {
                        Circle().fill(LunaColors.accent).frame(width: 5, height: 5)
                        Text(bot.modelDisplayText).font(.system(.caption, design: .monospaced).weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(LunaColors.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    .frame(maxWidth: 96)
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).layoutPriority(-1).accessibilityLabel("快速切换模型")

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
                                .font(.caption.weight(.semibold))
                            if let badge = workspaceMode.compactBadgeTitle {
                                Text(badge).font(.caption.weight(.semibold))
                            } else {
                                Text("恢复自动").font(.caption.weight(.medium))
                            }
                        }
                        .foregroundStyle(specialized ? accent : LunaColors.secondaryText)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(specialized ? accent.opacity(0.14) : LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(specialized ? accent.opacity(0.4) : LunaColors.separator, lineWidth: 0.5))
                    }
                    .accessibilityLabel("当前专属界面设置")
                }

                if embedded {
                    LunaNetworkTrafficLightButton()
                }

                #if os(macOS)
                Button {
                    withAnimation(LunaMotion.snappy) {
                        AppRouter.shared.showChatInspector.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppRouter.shared.showChatInspector ? LunaColors.accent : LunaColors.secondaryText)
                        .frame(width: 30, height: 30)
                        .background(AppRouter.shared.showChatInspector ? LunaColors.accentSoft : LunaColors.surfaceElevated, in: Circle())
                        .overlay(Circle().strokeBorder(AppRouter.shared.showChatInspector ? LunaColors.accent.opacity(0.35) : LunaColors.separator, lineWidth: 0.5))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
                .help("展开 / 收起右侧双栏 (⌘\\)")
                .accessibilityLabel("右侧双栏详情")
                #endif

                if embedded, let onOpenSettings {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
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
                    if !currentThreadId.isEmpty { LunaSessionIdCopyChip(threadId: currentThreadId, onCopied: showContextToast) }
                    if contextDisplayState.shouldSuggestFreshTopic { LunaChatFreshTopicPill(botId: bot.id, threadId: currentThreadId, onFeedback: showContextToast) }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(LunaColors.surfacePrimary.opacity(0.92)).background(.ultraThinMaterial)
    }

    // MARK: - 会话列表与消息行

    var visibleThreadTasks: [LunaMausTask] {
        bot.sortedTasks.filter { t in
            guard t.threadId != bot.activeThreadId, !maus.isThreadClosed(t) else { return false }
            if t.threadId == currentThreadId || t.unread == true { return true }
            let raw = (t.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !raw.isEmpty && raw != "new thread" && raw != "新对话"
        }
    }

    var closedThreadTasks: [LunaMausTask] {
        bot.sortedTasks.filter { t in
            guard t.threadId != bot.activeThreadId, maus.isThreadClosed(t) else { return false }
            let raw = (t.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !raw.isEmpty && raw != "new thread" && raw != "新对话"
        }
    }

    func handleCloseThread(_ task: LunaMausTask) {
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

    func handleReopenThread(_ task: LunaMausTask) {
        let bid = bot.id, title = task.displayTitle
        Task {
            let res = await maus.reopenThread(botId: bid, threadId: task.threadId)
            if res.ok { LunaHaptics.success(); showContextToast(.init(message: "已恢复会话「\(title)」", isError: false)) }
            else { showContextToast(.init(message: res.message, isError: true)) }
        }
    }

    var emptyConversationCard: some View {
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
                                    .font(.body.weight(.semibold))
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

    var noModelGuideCard: some View {
        let guide = LunaNewUserChatGuidance.noModelFriendlyGuide()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title3.weight(.semibold))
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

    func handlePossibleNoModelError(_ rawError: String) -> Bool {
        let noReadyInstances = !maus.instances.isEmpty && maus.instances.allSatisfy { !$0.isAvailable }
        if LunaNewUserChatGuidance.isUnconfiguredModelError(rawError) || (noReadyInstances && !rawError.isEmpty) {
            showNoModelGuideBanner = true
            sendErrorNotice = nil
            return true
        }
        return false
    }

    func resolveFallbackConfirm(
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

    func messageRow(_ msg: LunaMausMessage, attachedWidgets: [LunaMausMessage], attachedMediaMessages: [LunaMausMessage] = [], allowPureEnglish: Bool, activeWorkspaceMode: LunaChatWorkspaceMode, latestAssistantId: String?, activeFallbackConfirmMessageId: String?, supersededWidgetIds: Set<String> = []) -> some View {
        let baseRecord = msg.isCompaction ? nil : threadState.completedProcessRecord(for: msg, digestsByTurnId: maus.digestsByTurnId)
        let isExpanded = expandedDigestIds.contains(msg.id)
        let isStreamingMsg = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
            messageId: msg.id,
            isUser: msg.isUser,
            turnTerminal: msg.turnTerminal,
            isLatestMessage: msg.id == messages.last?.id,
            isCurrentThreadJobActive: currentJob?.isActive == true
        )
        let isLatestAssistant = msg.id == latestAssistantId
        let isFallbackActive = activeFallbackConfirmMessageId == msg.id
        let activeHighlightId: String? = {
            guard let hid = highlightedWidgetId else { return nil }
            if hid == msg.id || attachedWidgets.contains(where: { $0.id == hid }) { return hid }
            return nil
        }()
        let rowSupersededWidgets: Set<String> = {
            guard !supersededWidgetIds.isEmpty else { return [] }
            var ids = Set<String>()
            if supersededWidgetIds.contains(msg.id) { ids.insert(msg.id) }
            for w in attachedWidgets where supersededWidgetIds.contains(w.id) {
                ids.insert(w.id)
            }
            return ids
        }()
        return LunaChatMessageRowView(
            msg: msg,
            attachedWidgets: attachedWidgets,
            attachedMediaMessages: attachedMediaMessages,
            allowPureEnglish: allowPureEnglish,
            activeWorkspaceMode: activeWorkspaceMode,
            isLatestAssistant: isLatestAssistant,
            isStreamingMsg: isStreamingMsg,
            isFallbackConfirmActive: isFallbackActive,
            isDigestExpanded: isExpanded,
            isQuoted: pendingQuote?.messageId == msg.id,
            isCopied: copiedMessageId == msg.id,
            highlightedWidgetId: activeHighlightId,
            supersededWidgetIds: rowSupersededWidgets,
            isPrimaryBotChat: isPrimaryBotChat,
            primaryAvatarLiveState: (isStreamingMsg || isLatestAssistant) ? primaryAvatarLiveState : .idle,
            bot: bot,
            botDisplayName: botDisplayName,
            threadId: currentThreadId,
            completedProcessRecord: baseRecord,
            isComposerLocked: activeWorkspaceMode == .meetingMinutes ? isComposerLocked : false,
            isSending: isFallbackActive ? threadState.isSending : false,
            progressSnapshot: isStreamingMsg ? progressSnapshot : nil,
            onToggleDigest: {
                LunaHaptics.selection()
                withAnimation(.easeInOut(duration: 0.18)) {
                    if expandedDigestIds.contains(msg.id) { expandedDigestIds.remove(msg.id) } else { expandedDigestIds.insert(msg.id) }
                }
            },
            onQuickQuote: { id, senderLabel, text in
                triggerQuickQuote(id: id, senderLabel: senderLabel, text: text)
            },
            onQuickQuoteDraft: { draft in
                withAnimation(LunaMotion.snappy) { pendingQuote = draft }
            },
            onOpenQuotePicker: { target in
                quoteSelectionTarget = target
            },
            onCopyAll: { id, text in
                LunaClipboard.copy(text)
                LunaHaptics.light()
                copiedMessageId = id
            },
            onSendWorkspaceQuickCommand: { cmd in
                sendWorkspaceQuickCommand(cmd)
            },
            onDismissFallbackConfirm: { msgId in
                threadState.dismissFallbackConfirm(messageId: msgId)
            },
            onFocusComposer: {
                composerFocusRequestToken &+= 1
            }
        )
        .equatable()
    }

    func triggerQuickQuote(id: String, senderLabel: String, text: String) {
        guard let draft = LunaChatQuoteDraft.make(messageId: id, senderLabel: senderLabel, rawText: text, maxQuoteChars: 360) else { return }
        withAnimation(LunaMotion.snappy) { pendingQuote = draft }
        composerFocusRequestToken &+= 1
    }

    func messageContextMenu(id: String, senderLabel: String, text: String) -> some View {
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

}

// MARK: - 单行消息预计算缓存与 Equatable 隔离视图（消除滚动/流式期间重复正则扫描与全量重算）

private enum LunaChatRowRenderCache {
    final class Entry: NSObject {
        let renderedText: String
        let reasoningChunks: [String]
        let images: [LunaChatAttachmentItem]
        let markdownDocs: [LunaMarkdownPreviewReference]
        let otherFiles: [LunaChatAttachmentItem]
        let segments: [LunaMarkdownSegment]
        let shareableFullText: String

        init(
            renderedText: String,
            reasoningChunks: [String],
            images: [LunaChatAttachmentItem],
            markdownDocs: [LunaMarkdownPreviewReference],
            otherFiles: [LunaChatAttachmentItem],
            segments: [LunaMarkdownSegment],
            shareableFullText: String
        ) {
            self.renderedText = renderedText
            self.reasoningChunks = reasoningChunks
            self.images = images
            self.markdownDocs = markdownDocs
            self.otherFiles = otherFiles
            self.segments = segments
            self.shareableFullText = shareableFullText
        }
    }

    private static let cache: NSCache<NSString, Entry> = {
        let c = NSCache<NSString, Entry>()
        c.countLimit = 400
        LunaCacheRegistry.shared.register(id: "chat.messageListResolved", cache: c)
        return c
    }()

    static func resolve(
        msg: LunaMausMessage,
        attachedMediaMessages: [LunaMausMessage],
        widgetSummaryText: String?,
        isStreaming: Bool,
        allowPureEnglish: Bool
    ) -> Entry {
        let mediaSig = attachedMediaMessages.isEmpty ? "" : attachedMediaMessages.map { "\($0.id):\($0.attachments?.count ?? 0)" }.joined(separator: ",")
        let rawLen = (msg.text ?? msg.displayText).count
        let key = "\(msg.id)|\(rawLen)|\((msg.text ?? "").hashValue)|\(msg.attachments?.count ?? 0)|\(mediaSig)|\(isStreaming ? 1 : 0)|\(allowPureEnglish ? 1 : 0)|\(widgetSummaryText?.count ?? 0)" as NSString
        if !isStreaming, let hit = cache.object(forKey: key) {
            return hit
        }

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

        let cleaned = msg.isUser
            ? (extracted.cleanText, [String]())
            : LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(
                extracted.cleanText,
                isStreaming: isStreaming,
                allowPureEnglish: allowPureEnglish
            )
        let renderedText = cleaned.0
        let mdSplit: (markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) = msg.isUser
            ? ([], extracted.files)
            : LunaMarkdownLinkExtractor.extract(fromText: renderedText, files: extracted.files)
        let segments = renderedText.isEmpty ? [] : LunaMarkdownView.parseSegments(renderedText, isStreaming: isStreaming)
        let shareableFullText = LunaMessageShareableContentBuilder.build(
            renderedText: renderedText,
            images: extracted.images,
            markdownDocs: mdSplit.markdownDocs,
            files: mdSplit.otherFiles,
            widgetSummary: widgetSummaryText
        )

        let entry = Entry(
            renderedText: renderedText,
            reasoningChunks: cleaned.1,
            images: extracted.images,
            markdownDocs: mdSplit.markdownDocs,
            otherFiles: mdSplit.otherFiles,
            segments: segments,
            shareableFullText: shareableFullText
        )
        if !isStreaming {
            cache.setObject(entry, forKey: key)
        }
        return entry
    }
}

struct LunaChatMessageRowView: View, Equatable {
    let msg: LunaMausMessage
    let attachedWidgets: [LunaMausMessage]
    let attachedMediaMessages: [LunaMausMessage]
    let allowPureEnglish: Bool
    let activeWorkspaceMode: LunaChatWorkspaceMode
    let isLatestAssistant: Bool
    let isStreamingMsg: Bool
    let isFallbackConfirmActive: Bool
    let isDigestExpanded: Bool
    let isQuoted: Bool
    let isCopied: Bool
    let highlightedWidgetId: String?
    let supersededWidgetIds: Set<String>
    let isPrimaryBotChat: Bool
    let primaryAvatarLiveState: BotAvatarState
    let bot: LunaMausBot
    let botDisplayName: String
    let threadId: String
    let completedProcessRecord: LunaCompletedProcessRecord?
    let isComposerLocked: Bool
    let isSending: Bool
    let progressSnapshot: LunaChatProgressSnapshot?

    let onToggleDigest: () -> Void
    let onQuickQuote: (String, String, String) -> Void
    let onQuickQuoteDraft: (LunaChatQuoteDraft) -> Void
    let onOpenQuotePicker: (LunaQuoteSelectionTarget) -> Void
    let onCopyAll: (String, String) -> Void
    let onSendWorkspaceQuickCommand: (String) -> Void
    let onDismissFallbackConfirm: (String) -> Void
    let onFocusComposer: () -> Void

    #if os(macOS)
    @State private var isHovered = false
    #endif

    static func == (lhs: LunaChatMessageRowView, rhs: LunaChatMessageRowView) -> Bool {
        lhs.msg == rhs.msg
            && lhs.attachedWidgets == rhs.attachedWidgets
            && lhs.attachedMediaMessages == rhs.attachedMediaMessages
            && lhs.allowPureEnglish == rhs.allowPureEnglish
            && lhs.activeWorkspaceMode == rhs.activeWorkspaceMode
            && lhs.isLatestAssistant == rhs.isLatestAssistant
            && lhs.isStreamingMsg == rhs.isStreamingMsg
            && lhs.isFallbackConfirmActive == rhs.isFallbackConfirmActive
            && lhs.isDigestExpanded == rhs.isDigestExpanded
            && lhs.isQuoted == rhs.isQuoted
            && lhs.isCopied == rhs.isCopied
            && lhs.highlightedWidgetId == rhs.highlightedWidgetId
            && lhs.supersededWidgetIds == rhs.supersededWidgetIds
            && lhs.isPrimaryBotChat == rhs.isPrimaryBotChat
            && lhs.primaryAvatarLiveState == rhs.primaryAvatarLiveState
            && lhs.bot.id == rhs.bot.id
            && lhs.botDisplayName == rhs.botDisplayName
            && lhs.threadId == rhs.threadId
            && lhs.completedProcessRecord == rhs.completedProcessRecord
            && lhs.isComposerLocked == rhs.isComposerLocked
            && lhs.isSending == rhs.isSending
            && lhs.progressSnapshot == rhs.progressSnapshot
    }

    var body: some View {
        let effectiveAttachedWidgets: [LunaMausMessage] = {
            var raw = attachedWidgets
            if msg.isWidget && !raw.contains(where: { $0.effectiveWidgetDeduplicationKey == msg.effectiveWidgetDeduplicationKey }) {
                raw.insert(msg, at: 0)
            }
            var seenKeys = Set<String>()
            return raw.filter { seenKeys.insert($0.effectiveWidgetDeduplicationKey).inserted }
        }()
        let widgetSummaryText = (msg.widget ?? effectiveAttachedWidgets.first?.widget)?.root?.firstReadableText
        let cached = LunaChatRowRenderCache.resolve(
            msg: msg,
            attachedMediaMessages: attachedMediaMessages,
            widgetSummaryText: widgetSummaryText,
            isStreaming: isStreamingMsg,
            allowPureEnglish: allowPureEnglish
        )
        let renderedText = cached.renderedText
        let processRecord: LunaCompletedProcessRecord? = completedProcessRecord ?? {
            guard !msg.isUser, !isStreamingMsg, !cached.reasoningChunks.isEmpty else { return nil }
            let steps = cached.reasoningChunks.enumerated().map { idx, _ in
                LunaLiveActivityStep(id: "reason-\(msg.id)-\(idx)", title: "已自动收起第 \(idx + 1) 段思考过程", detail: "为保持中文阅读清爽，内部推理段落已折叠", isDone: true, at: msg.createdDate)
            }
            return .init(steps: steps)
        }()

        let isPureWidget = msg.isWidget
            && cached.images.isEmpty
            && cached.otherFiles.isEmpty
            && cached.markdownDocs.isEmpty
            && ((msg.kind ?? "").lowercased() == "widget" || renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let nonPureAttachedWidgets: [LunaMausMessage] = isPureWidget ? [] : effectiveAttachedWidgets
        let quoteFallbackText = cached.shareableFullText.isEmpty ? (msg.isWidget ? "[交互卡片]" : "") : cached.shareableFullText
        let hasVisible = msg.isWidget || !nonPureAttachedWidgets.isEmpty || !renderedText.isEmpty || !cached.images.isEmpty || !cached.otherFiles.isEmpty || !cached.markdownDocs.isEmpty

        Group {
            if msg.isCompaction {
                LunaCompactionDividerRow(message: msg).padding(.horizontal, 16)
            } else if isPureWidget {
                VStack(alignment: .leading, spacing: 5) {
                    LunaWidgetCardView(
                        message: msg,
                        bot: bot,
                        threadId: threadId,
                        isHighlighted: highlightedWidgetId == msg.id,
                        isSuperseded: supersededWidgetIds.contains(msg.id)
                    )
                    .id(LunaInlineWidgetLayout.widgetAnchorId(for: msg.id))
                    HStack(alignment: .center, spacing: 8) {
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(LunaColors.tertiaryText)
                        if !quoteFallbackText.isEmpty {
                            LunaMessageQuickQuoteButton(isQuoted: isQuoted) {
                                onQuickQuote(msg.id, botDisplayName, quoteFallbackText)
                            }
                            LunaMessageQuickCopyButton(textToCopy: quoteFallbackText)
                        }
                    }
                    .padding(.leading, 10)
                }.padding(.horizontal, 12)
            } else if hasVisible {
                #if os(iOS)
                let visualPad: CGFloat = 4
                let rowHPad: CGFloat = 16
                #else
                let visualPad: CGFloat = 18
                let rowHPad: CGFloat = 24
                #endif

                VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                    if !msg.isUser, !isStreamingMsg, let record = processRecord {
                        LunaCompletedProcessStrip(record: record, isExpanded: isDigestExpanded, onToggle: onToggleDigest)
                            .padding(.horizontal, rowHPad)
                    }

                    if !cached.images.isEmpty {
                        VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                            HStack {
                                if msg.isUser { Spacer(minLength: 40) }
                                LunaChatBubbleImagesView(images: cached.images)
                                    .equatable()
                                    .contextMenu {
                                        if !quoteFallbackText.isEmpty {
                                            contextMenuContent(id: msg.id, senderLabel: msg.isUser ? "我" : botDisplayName, text: quoteFallbackText)
                                        }
                                    }
                            }
                        }.padding(.horizontal, rowHPad)
                    }

                    if !cached.otherFiles.isEmpty {
                        HStack {
                            if msg.isUser { Spacer(minLength: 40) }
                            LunaChatBubbleFilesView(files: cached.otherFiles)
                                .equatable()
                                .contextMenu {
                                    if !quoteFallbackText.isEmpty {
                                        contextMenuContent(id: msg.id, senderLabel: msg.isUser ? "我" : botDisplayName, text: quoteFallbackText)
                                    }
                                }
                        }.padding(.horizontal, rowHPad)
                    }

                    if !msg.isUser, !isStreamingMsg, activeWorkspaceMode == .businessFinance, let fs = LunaFinanceReplyParser.parse(text: renderedText) {
                        LunaFinanceHighlightCard(summary: fs).padding(.horizontal, rowHPad)
                    }

                    ForEach(cached.segments) { segment in
                        switch segment {
                        case .text(_, let textBlocks):
                            if msg.isUser {
                                HStack(alignment: .top, spacing: 8) {
                                    #if os(macOS)
                                    Spacer(minLength: 100)
                                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    LunaMarkdownView(blocks: textBlocks, isUser: true, isStreaming: isStreamingMsg)
                                        .equatable()
                                        .padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(LunaColors.surfaceSecondary, in: shape)
                                        .overlay(shape.strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                                        .frame(maxWidth: 560, alignment: .trailing)
                                        .contextMenu { contextMenuContent(id: msg.id, senderLabel: "我", text: renderedText) }
                                    #else
                                    Spacer(minLength: 40)
                                    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    LunaMarkdownView(blocks: textBlocks, isUser: true, isStreaming: isStreamingMsg)
                                        .equatable()
                                        .padding(.horizontal, 15).padding(.vertical, 11)
                                        .background(LunaColors.surfaceSecondary, in: shape)
                                        .overlay(shape.strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                                        .contextMenu { contextMenuContent(id: msg.id, senderLabel: "我", text: renderedText) }
                                    #endif
                                }.padding(.horizontal, rowHPad)
                            } else {
                                let isFirstTextSegment = cached.segments.first?.id == segment.id
                                #if os(macOS)
                                let avatarSize: CGFloat = 28
                                let avatarSpacing: CGFloat = 12
                                #else
                                let avatarSize: CGFloat = 26
                                let avatarSpacing: CGFloat = isPrimaryBotChat ? 9 : 12
                                #endif
                                HStack(alignment: .top, spacing: avatarSpacing) {
                                    if isPrimaryBotChat {
                                        if isFirstTextSegment {
                                            LunaLivePrimaryBotAvatar(
                                                bot: bot,
                                                threadId: threadId,
                                                progressSnapshot: isStreamingMsg ? progressSnapshot : nil,
                                                isSending: false,
                                                overrideState: (isStreamingMsg || (isLatestAssistant && primaryAvatarLiveState == .done)) ? primaryAvatarLiveState : .idle,
                                                size: avatarSize,
                                                animated: isStreamingMsg || isLatestAssistant,
                                                showStatusRing: isStreamingMsg || isLatestAssistant
                                            )
                                            .padding(.top, 1)
                                        } else {
                                            Color.clear.frame(width: avatarSize, height: 1)
                                        }
                                    } else {
                                        RoundedRectangle(cornerRadius: 1, style: .continuous).fill(LunaColors.accent).frame(width: 2).padding(.vertical, 2)
                                    }
                                    LunaMarkdownView(blocks: textBlocks, isUser: false, isStreaming: isStreamingMsg)
                                        .equatable()
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, rowHPad).padding(.vertical, 2)
                                .contextMenu { contextMenuContent(id: msg.id, senderLabel: botDisplayName, text: renderedText) }
                            }
                        case .visual(_, let visualBlock):
                            LunaMarkdownView(blocks: [visualBlock], isUser: false, isStreaming: isStreamingMsg)
                                .equatable()
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, visualPad).padding(.vertical, 2)
                        }
                    }

                    if !cached.markdownDocs.isEmpty {
                        LunaInlineMarkdownPreviewStrip(documents: cached.markdownDocs, isStreamingParent: isStreamingMsg)
                            .equatable()
                            .padding(.horizontal, rowHPad)
                            .padding(.top, 2)
                    }

                    if !msg.isUser, !isStreamingMsg, activeWorkspaceMode == .meetingMinutes,
                       let minutes = LunaMeetingMinutesParser.parse(messageId: msg.id, text: renderedText) {
                        LunaMeetingStructuredCard(data: minutes, isBusy: isComposerLocked) { items in
                            let numbered = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                            onSendWorkspaceQuickCommand("请帮我把以下勾选的会议待办同步到任务中心，并确认每一项的负责人与截止时间：\n\(numbered)")
                        }.padding(.horizontal, rowHPad)
                    }

                    if !nonPureAttachedWidgets.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(nonPureAttachedWidgets) { widgetMsg in
                                LunaWidgetCardView(
                                    message: widgetMsg,
                                    bot: bot,
                                    threadId: threadId,
                                    isHighlighted: highlightedWidgetId == widgetMsg.id,
                                    isSuperseded: supersededWidgetIds.contains(widgetMsg.id)
                                )
                                .id(LunaInlineWidgetLayout.widgetAnchorId(for: widgetMsg.id))
                            }
                        }
                        .padding(.horizontal, rowHPad - 4)
                        .padding(.top, 2)
                    }

                    if isFallbackConfirmActive {
                        LunaQuickConfirmFallbackBar(
                            isDisabled: isSending,
                            sourceText: msg.displayText,
                            onApproveContinue: {
                                onDismissFallbackConfirm(msg.id)
                                onSendWorkspaceQuickCommand("没问题，继续")
                            },
                            onDefer: {
                                onDismissFallbackConfirm(msg.id)
                                onSendWorkspaceQuickCommand("暂缓")
                            },
                            onFocusSupplement: {
                                onDismissFallbackConfirm(msg.id)
                                onFocusComposer()
                            },
                            onSendCustomReply: { reply in
                                onDismissFallbackConfirm(msg.id)
                                onSendWorkspaceQuickCommand(reply)
                            }
                        )
                        .padding(.horizontal, rowHPad)
                        #if os(macOS)
                        .padding(.leading, isPrimaryBotChat ? 40 : 14)
                        #else
                        .padding(.leading, isPrimaryBotChat ? 35 : 14)
                        #endif
                        .padding(.top, 2)
                    }

                    let canQuickQuote = !isStreamingMsg && !quoteFallbackText.isEmpty
                    #if os(macOS)
                    let showMacHoverActions = isHovered || isQuoted || isCopied
                    #endif
                    HStack(alignment: .center, spacing: 8) {
                        if msg.isUser { Spacer(minLength: 12) }
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(LunaTypography.microMono)
                            .foregroundStyle(LunaColors.tertiaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        if canQuickQuote {
                            HStack(spacing: 6) {
                                LunaMessageQuickQuoteButton(isQuoted: isQuoted) {
                                    onQuickQuote(msg.id, msg.isUser ? "我" : botDisplayName, quoteFallbackText)
                                }
                                LunaMessageQuickCopyButton(textToCopy: quoteFallbackText)
                            }
                            #if os(macOS)
                            .opacity(showMacHoverActions ? 1 : 0)
                            .allowsHitTesting(showMacHoverActions)
                            .animation(.easeOut(duration: 0.12), value: showMacHoverActions)
                            #endif
                        }
                        if isCopied {
                            Text("已复制")
                                .font(LunaTypography.micro)
                                .foregroundStyle(LunaColors.accent)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: msg.isUser ? .trailing : .leading)
                    .padding(.horizontal, rowHPad)
                    #if os(macOS)
                    .padding(.leading, msg.isUser ? 0 : (isPrimaryBotChat ? 40 : 14))
                    #else
                    .padding(.leading, msg.isUser ? 0 : (isPrimaryBotChat ? 35 : 14))
                    #endif
                }
                #if os(macOS)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isHovered = hovering
                    }
                }
                #endif
            }
        }
    }

    private func contextMenuContent(id: String, senderLabel: String, text: String) -> some View {
        LunaMessageContextMenuContent(
            messageId: id,
            senderLabel: senderLabel,
            text: text,
            onQuickQuote: onQuickQuoteDraft,
            onOpenQuotePicker: onOpenQuotePicker,
            onCopyAll: { onCopyAll(id, text) }
        )
    }
}
