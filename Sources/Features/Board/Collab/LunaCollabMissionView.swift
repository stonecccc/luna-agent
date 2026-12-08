import SwiftUI

// MARK: - 多人协作任务态势详情页（五层竖向沙盘 · 0 聊天气泡 · iPhone 单列 / iPad-Mac 45/55 双栏）

struct LunaCollabMissionView: View {
    let initialGroup: LunaBoardCollabGroup
    var showInlineBackButton: Bool = false
    var isEmbeddedInMacInspector: Bool = false
    var onCloseInspector: (() -> Void)? = nil
    var onOpenMemberTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.lunaLayoutClass) private var layoutClass
    private var maus = LunaMausBotStore.shared

    @State private var store: LunaCollabSessionStore
    @State private var isOriginalRequestExpanded = false
    @State private var currentDecisionIndex = 0
    @State private var isManualRefreshing = false

    // 钻取抽屉 / 宽屏右栏选中态
    @State private var activeDrilldownMemberId: String? = nil
    @State private var drilldownBoardItem: LunaMausUnifiedBoardItem? = nil

    // 唯一底部轻指令条状态
    @State private var isCommandExpanded = false
    @State private var showMentionPicker = false
    @State private var explicitTargetMember: LunaCollabMember? = nil
    @State private var composerInjection: LunaComposerTextInjection? = nil
    @State private var pendingQuote: LunaChatQuoteDraft? = nil

    // 顶部轻吐司
    @State private var toastBanner: (text: String, isError: Bool)? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    init(
        group: LunaBoardCollabGroup,
        showInlineBackButton: Bool = false,
        isEmbeddedInMacInspector: Bool = false,
        onCloseInspector: (() -> Void)? = nil,
        onOpenMemberTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil
    ) {
        self.initialGroup = group
        self.showInlineBackButton = showInlineBackButton
        self.isEmbeddedInMacInspector = isEmbeddedInMacInspector
        self.onCloseInspector = onCloseInspector
        self.onOpenMemberTask = onOpenMemberTask
        self._store = State(initialValue: LunaCollabSessionStore(group: group))
    }

    private var liveGroup: LunaBoardCollabGroup {
        let allItems = maus.boardItems(includePrimaryBot: false)
        let split = maus.buildCollabGroups(from: allItems)
        return split.groups.first(where: { $0.id == initialGroup.id }) ?? initialGroup
    }

    private var isOrchestratorStreaming: Bool {
        guard let chief = store.orchestratorBot else { return false }
        let tid = store.parentThreadId ?? chief.activeThreadId
        return maus.isTaskThreadWorking(nil, threadId: tid, in: chief)
    }

    private var isResumingInterrupted: Bool {
        maus.resumingCollabGroupIds.contains(store.group.id) || maus.isResumingInterruptedTasks
    }

    var body: some View {
        let plan = store.buildFlowPlan()
        let selectedSnap = activeDrilldownMemberId.flatMap { id in
            plan.memberSnapshots.first { $0.id == id }
        }

        VStack(spacing: 0) {
            if isEmbeddedInMacInspector {
                macInspectorHeaderBar(title: plan.cleanGroupTitle, interruptedCount: plan.interruptedMembers.count)
            } else {
                topNavigationBar(title: plan.cleanGroupTitle)
            }

            if layoutClass.isRegular && !isEmbeddedInMacInspector {
                regularSplitBody(plan: plan, selectedSnapshot: selectedSnap)
            } else {
                compactSingleColumnBody(plan: plan)
            }
        }
        .background(embeddedBackgroundColor)
        .lunaHideNavigationBar()
        .navigationDestination(item: $drilldownBoardItem) { item in
            LunaMausBoardTaskDetailView(item: item)
        }
        .sheet(isPresented: Binding(
            get: { (!layoutClass.isRegular || isEmbeddedInMacInspector) && onOpenMemberTask == nil && activeDrilldownMemberId != nil && selectedSnap != nil },
            set: { if !$0 { activeDrilldownMemberId = nil } }
        )) {
            if let snap = selectedSnap {
                CollabMemberDrilldownSheet(
                    snapshot: snap,
                    store: store,
                    isEmbeddedInSplitPane: false,
                    onOpenSingleChat: { item in
                        activeDrilldownMemberId = nil
                        drilldownBoardItem = item
                    },
                    onOpenArtifact: { art in
                        handleOpenArtifact(art)
                    },
                    onSendDirectMessage: { member in
                        activeDrilldownMemberId = nil
                        activateDirectCommand(for: member)
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $store.activeImagePreview) { req in
            CollabImageArtifactPreviewSheet(
                request: req,
                gatewayBaseURL: maus.baseURL,
                token: maus.resolvedToken,
                onDismiss: { store.activeImagePreview = nil }
            )
        }
        .onChange(of: liveGroup) { _, updated in
            store.syncGroupSnapshot(updated)
        }
        .task {
            await store.loadInitial()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { break }
                await store.refresh(incremental: true)
            }
        }
    }

    private var embeddedBackgroundColor: Color {
        #if os(macOS)
        if isEmbeddedInMacInspector { return MacNativeColors.canvasBackground }
        #endif
        return LunaColors.background
    }

    // MARK: - 1. 顶部极简导航栏（44pt，左侧原生返回 + 中间大白话标题，零多余按钮）

    private func macInspectorHeaderBar(title: String, interruptedCount: Int) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                    .help(title)
                Text("多人协作态势 · \(store.group.distinctSpecialistCount) 人协作")
                    .font(.system(size: 11.5))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if interruptedCount > 0 {
                Button {
                    handleResumeAllInterrupted()
                } label: {
                    HStack(spacing: 4) {
                        if isResumingInterrupted {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 9.5, weight: .bold))
                        }
                        Text(isResumingInterrupted ? "续跑中…" : "一键续跑")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(LunaColors.warning)
                .controlSize(.small)
                .disabled(isResumingInterrupted)
            }

            Button {
                Task { await performManualRefresh() }
            } label: {
                if isManualRefreshing {
                    ProgressView().controlSize(.mini).frame(width: 24, height: 24)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .help("刷新协作态势")
            .accessibilityLabel("刷新协作态势")

            if let onCloseInspector {
                Button(action: onCloseInspector) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("收起详情面板 (Esc)")
                .accessibilityLabel("收起详情面板")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(embeddedBackgroundColor)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.45)
        }
    }

    private func topNavigationBar(title: String) -> some View {
        HStack(spacing: 10) {
            Button {
                LunaHaptics.light()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
            .accessibilityLabel("返回看板")

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)

                if isManualRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            Spacer(minLength: 4)

            // 右侧对称留白保持呼吸感，彻底删掉多余常驻刷新按钮
            Color.clear
                .frame(width: 44, height: 44)
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .background(LunaColors.background)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.45)
        }
    }

    // MARK: - 2. 紧凑屏（iPhone）单列竖向流转布局

    private func compactSingleColumnBody(plan: CollabFlowPlan) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 0).id("collab-top-anchor")

                        statusBannersIfNeeded

                        // 2. 态势总览带
                        CollabOverviewHeroBar(
                            plan: plan,
                            isOriginalRequestExpanded: $isOriginalRequestExpanded
                        )

                        // 置顶行动区（中断恢复 + 单卡分页待拍板）
                        if !plan.interruptedMembers.isEmpty || !plan.pendingDecisions.isEmpty {
                            CollabPinnedActionArea(
                                interruptedCount: plan.interruptedMembers.count,
                                isResumingInterrupted: isResumingInterrupted,
                                pendingDecisions: plan.pendingDecisions,
                                currentDecisionIndex: $currentDecisionIndex,
                                onResumeAllInterrupted: handleResumeAllInterrupted
                            )
                            .id("collab-pinned-actions")
                        }

                        // 全员完成且无待拍板/中断时，成果区自动上移至态势总览带正下方
                        if plan.isAllCompletedCleanly && !plan.deliverables.isEmpty {
                            CollabDeliverablesSection(
                                deliverables: plan.deliverables,
                                openingArtifactId: store.openingArtifactId,
                                onOpen: handleOpenArtifact
                            )
                        }

                        // 3. 协作流转主视图（0 聊天气泡）
                        CollabFlowTimelineSection(
                            plan: plan,
                            orchestratorBot: store.orchestratorBot,
                            selectedMemberId: nil,
                            resolveBot: { store.resolveBot(for: $0) },
                            onTapMember: { snap in
                                if isEmbeddedInMacInspector, let onOpenMemberTask, let item = snap.member.boardItem {
                                    onOpenMemberTask(item)
                                } else {
                                    activeDrilldownMemberId = snap.id
                                }
                            },
                            onOpenArtifact: handleOpenArtifact,
                            onJumpToDecision: { dec in
                                jumpToDecision(dec, in: plan, proxy: proxy)
                            },
                            onResumeSingleMember: handleResumeSingleMember
                        )

                        // 4. 本任务成果区（推进中/未完成态置底）
                        if !(plan.isAllCompletedCleanly && !plan.deliverables.isEmpty) {
                            CollabDeliverablesSection(
                                deliverables: plan.deliverables,
                                openingArtifactId: store.openingArtifactId,
                                onOpen: handleOpenArtifact
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await performManualRefresh()
                }

                // 5. 唯一轻量底部指令条（46pt 收起态 / 平滑展开态）
                CollabCompactCommandDock(
                    store: store,
                    pendingDecisionCount: plan.pendingDecisions.count,
                    isOrchestratorStreaming: isOrchestratorStreaming,
                    isExpanded: $isCommandExpanded,
                    showMentionPicker: $showMentionPicker,
                    explicitTargetMember: $explicitTargetMember,
                    composerInjection: $composerInjection,
                    pendingQuote: $pendingQuote,
                    onTapJumpToDecisions: {
                        withAnimation(LunaMotion.spring) {
                            proxy.scrollTo("collab-pinned-actions", anchor: .top)
                        }
                    },
                    onSendSuccess: { msg in
                        showToast(msg, isError: false)
                    },
                    onSendFailure: { err in
                        showToast(err, isError: true)
                    }
                )
            }
        }
    }

    // MARK: - 3. 宽屏（iPad 横屏 / Mac）45% 左栏 + 55% 右栏非对称双栏

    private func regularSplitBody(plan: CollabFlowPlan, selectedSnapshot: CollabMemberActivitySnapshot?) -> some View {
        GeometryReader { geo in
            let leftWidth = max(340, min(geo.size.width * 0.45, 520))
            HStack(spacing: 0) {
                // 左栏（45%）：态势总览带 + 竖向流转主视图 + 底部轻指令条
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 16) {
                                statusBannersIfNeeded

                                CollabOverviewHeroBar(
                                    plan: plan,
                                    isOriginalRequestExpanded: $isOriginalRequestExpanded
                                )

                                if !plan.interruptedMembers.isEmpty || !plan.pendingDecisions.isEmpty {
                                    CollabPinnedActionArea(
                                        interruptedCount: plan.interruptedMembers.count,
                                        isResumingInterrupted: isResumingInterrupted,
                                        pendingDecisions: plan.pendingDecisions,
                                        currentDecisionIndex: $currentDecisionIndex,
                                        onResumeAllInterrupted: handleResumeAllInterrupted
                                    )
                                    .id("collab-pinned-actions")
                                }

                                CollabFlowTimelineSection(
                                    plan: plan,
                                    orchestratorBot: store.orchestratorBot,
                                    selectedMemberId: activeDrilldownMemberId,
                                    resolveBot: { store.resolveBot(for: $0) },
                                    onTapMember: { snap in
                                        withAnimation(LunaMotion.snappy) {
                                            activeDrilldownMemberId = (activeDrilldownMemberId == snap.id) ? nil : snap.id
                                        }
                                    },
                                    onOpenArtifact: handleOpenArtifact,
                                    onJumpToDecision: { dec in
                                        jumpToDecision(dec, in: plan, proxy: proxy)
                                    },
                                    onResumeSingleMember: handleResumeSingleMember
                                )
                            }
                            .padding(16)
                        }
                        .refreshable {
                            await performManualRefresh()
                        }

                        CollabCompactCommandDock(
                            store: store,
                            pendingDecisionCount: plan.pendingDecisions.count,
                            isOrchestratorStreaming: isOrchestratorStreaming,
                            isExpanded: $isCommandExpanded,
                            showMentionPicker: $showMentionPicker,
                            explicitTargetMember: $explicitTargetMember,
                            composerInjection: $composerInjection,
                            pendingQuote: $pendingQuote,
                            onTapJumpToDecisions: {
                                withAnimation(LunaMotion.spring) {
                                    proxy.scrollTo("collab-pinned-actions", anchor: .top)
                                }
                            },
                            onSendSuccess: { msg in
                                showToast(msg, isError: false)
                            },
                            onSendFailure: { err in
                                showToast(err, isError: true)
                            }
                        )
                    }
                }
                .frame(width: leftWidth)

                Divider().opacity(0.45)

                // 右栏（55%）：默认展示「本任务成果」总览；选中某成员时直接展示该成员的「工作进展 / 完整对话」面板
                Group {
                    if let snap = selectedSnapshot {
                        CollabMemberDrilldownSheet(
                            snapshot: snap,
                            store: store,
                            isEmbeddedInSplitPane: true,
                            onOpenSingleChat: { item in
                                drilldownBoardItem = item
                            },
                            onOpenArtifact: handleOpenArtifact,
                            onSendDirectMessage: { member in
                                activateDirectCommand(for: member)
                            }
                        )
                    } else {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 16) {
                                CollabDeliverablesSection(
                                    deliverables: plan.deliverables,
                                    openingArtifactId: store.openingArtifactId,
                                    onOpen: handleOpenArtifact
                                )
                                if plan.deliverables.isEmpty {
                                    Text("点击左侧任意同事卡片，可在此直接查看工作进展与完整对话")
                                        .font(.footnote)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.top, 24)
                                }
                            }
                            .padding(20)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - 顶部断网横幅与即时轻吐司

    @ViewBuilder
    private var statusBannersIfNeeded: some View {
        if store.lastSyncFailed {
            LunaStatusBanner(
                icon: "wifi.exclamationmark",
                text: "暂时没连上，下面显示的是刚才的进度",
                tint: LunaColors.warning,
                actionTitle: "重新连线",
                onAction: {
                    Task { await performManualRefresh() }
                }
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }

        if let toast = toastBanner {
            LunaStatusBanner(
                icon: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                text: toast.text,
                tint: toast.isError ? LunaColors.warning : LunaColors.success,
                onDismiss: {
                    withAnimation(LunaMotion.snappy) { toastBanner = nil }
                }
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - 交互动作处理

    private func performManualRefresh() async {
        isManualRefreshing = true
        defer { isManualRefreshing = false }
        await store.refresh(incremental: false)
    }

    private func handleOpenArtifact(_ item: LunaCollabArtifactItem) {
        Task {
            if let err = await store.openArtifact(item) {
                showToast(err, isError: true)
            }
        }
    }

    private func handleResumeAllInterrupted() {
        LunaHaptics.light()
        Task {
            let res = await maus.resumeInterruptedItems(
                store.interruptedBoardItems,
                groupId: store.group.id,
                groupTitle: store.group.title
            )
            showToast(res.message, isError: res.succeeded == 0)
            await store.refresh(incremental: false)
        }
    }

    private func handleResumeSingleMember(_ member: LunaCollabMember) {
        LunaHaptics.light()
        let items = member.boardItem.map { [$0] } ?? store.interruptedBoardItems
        Task {
            let res = await maus.resumeInterruptedItems(
                items,
                groupId: store.group.id,
                groupTitle: store.group.title
            )
            showToast(res.message, isError: res.succeeded == 0)
            await store.refresh(incremental: false)
        }
    }

    private func jumpToDecision(_ decision: CollabPendingDecision, in plan: CollabFlowPlan, proxy: ScrollViewProxy) {
        if let idx = plan.pendingDecisions.firstIndex(where: { $0.id == decision.id }) {
            currentDecisionIndex = idx
        }
        withAnimation(LunaMotion.spring) {
            proxy.scrollTo("collab-pinned-actions", anchor: .top)
        }
    }

    private func activateDirectCommand(for member: LunaCollabMember) {
        explicitTargetMember = member
        composerInjection = LunaComposerTextInjection(text: "@\(member.shortName) ", replaceTrailingAt: false)
        withAnimation(LunaMotion.snappy) {
            isCommandExpanded = true
            showMentionPicker = false
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        toastTask?.cancel()
        withAnimation(LunaMotion.snappy) {
            toastBanner = (text, isError)
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(isError ? 3.5 : 2.2))
            guard !Task.isCancelled else { return }
            withAnimation(LunaMotion.snappy) {
                toastBanner = nil
            }
        }
    }
}
