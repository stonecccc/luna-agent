#if os(macOS)
    import SwiftUI

    // MARK: - macOS 原生会话操作策略（纯逻辑可单测）

    enum MacChatActionButtonPolicy {
        /// 仅当确认当前会话目录是 Git 仓库时在输入舱展示代码仓库入口，避免非代码会话出现多余按钮
        static func shouldShowInlineGitButton(isGitRepo: Bool, isDefinitelyNotGitRepo: Bool) -> Bool {
            !isDefinitelyNotGitRepo && isGitRepo
        }

        /// 输入舱内上下文进度按钮的紧凑文案：超阈值时提示「新话题」，其余显示简洁百分比
        static func contextButtonLabel(usageFraction: Double, shouldSuggestFreshTopic: Bool) -> String? {
            if shouldSuggestFreshTopic {
                return "新话题"
            }
            guard usageFraction > 0 else { return nil }
            let percent = min(max(Int((usageFraction * 100).rounded()), 1), 100)
            return "\(percent)%"
        }

        /// 紧凑 Git 改动徽标文案（零技术黑话）
        static func gitStatusSummary(changedCount: Int, dirty: Bool, ahead: Int, behind: Int) -> String? {
            if changedCount > 0 { return "\(changedCount)改动" }
            if dirty { return "有改动" }
            var parts: [String] = []
            if ahead > 0 { parts.append("↑\(ahead)") }
            if behind > 0 { parts.append("↓\(behind)") }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    // MARK: - 1. 输入舱原生 Git 仓库状态按钮（仅 Git 仓库时显现）

    struct MacSessionGitDockButton: View {
        let botId: String
        let threadId: String?
        let onOpenGitSheet: () -> Void

        private var maus = LunaMausBotStore.shared
        @Environment(\.colorScheme) private var scheme
        @State private var gitStore = SessionGitStore()

        private var taskKey: String {
            "\(botId)|\(threadId ?? "")|\(maus.baseURL)|\(!maus.resolvedToken.isEmpty)"
        }

        private var hasDirtyChanges: Bool {
            gitStore.isGitRepo && ((gitStore.status?.changedCount ?? 0) > 0 || gitStore.status?.dirty == true)
        }

        var body: some View {
            Group {
                if MacChatActionButtonPolicy.shouldShowInlineGitButton(
                    isGitRepo: gitStore.isGitRepo,
                    isDefinitelyNotGitRepo: gitStore.isDefinitelyNotGitRepo
                ), let status = gitStore.status {
                    let changeSummary = MacChatActionButtonPolicy.gitStatusSummary(
                        changedCount: status.changedCount,
                        dirty: status.dirty,
                        ahead: status.ahead,
                        behind: status.behind
                    )
                    Button(action: onOpenGitSheet) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(
                                    hasDirtyChanges ? MacNativeColors.systemOrange : MacNativeColors.secondaryLabel
                                )

                            Text(status.compactBranchLabel)
                                .font(MacTypography.metadataMedium)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if let changeSummary {
                                Text(changeSummary)
                                    .font(MacTypography.badge)
                                    .foregroundStyle(hasDirtyChanges ? MacNativeColors.systemOrange : Color.accentColor)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .frame(maxWidth: 180)
                        .background(
                            hasDirtyChanges
                                ? MacNativeColors.systemOrange.opacity(scheme == .dark ? 0.14 : 0.09)
                                : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                        .macNativeHover(cornerRadius: 15)
                    }
                    .buttonStyle(.plain)
                    .help("查看当前分支「\(status.branch)」的代码改动与提交记录")
                    .accessibilityLabel("代码仓库分支 \(status.branch)")
                }
            }
            .task(id: taskKey) {
                await gitStore.load(botId: botId, threadId: threadId, force: false)
            }
        }
    }

    // MARK: - 2. 输入舱原生上下文环与 Popover 管理面板

    struct MacContextDockControl: View {
        let botId: String
        let threadId: String
        let contextState: LunaContextDisplayState
        let isExternalRunning: Bool
        let onFeedback: (LunaContextActionFeedback) -> Void

        @Environment(\.colorScheme) private var scheme
        private var maus = LunaMausBotStore.shared

        @State private var showPopover = false
        @State private var showStartFreshConfirm = false
        @State private var isRunning = false
        @State private var runningLabel = ""

        private var effectiveRunning: Bool { isRunning || isExternalRunning }

        private var clampedUsage: Double {
            min(max(contextState.usageFraction, 0), 1)
        }

        private var ringTint: Color {
            if contextState.isFreshlyCompacted { return MacNativeColors.systemGreen }
            if clampedUsage >= 0.85 { return MacNativeColors.systemRed }
            if clampedUsage >= 0.65 || contextState.shouldSuggestFreshTopic { return MacNativeColors.systemOrange }
            return Color.accentColor
        }

        var body: some View {
            let label = MacChatActionButtonPolicy.contextButtonLabel(
                usageFraction: clampedUsage,
                shouldSuggestFreshTopic: contextState.shouldSuggestFreshTopic
            )
            Button {
                showPopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    if effectiveRunning {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                        Text(runningLabel.isEmpty ? "整理中…" : runningLabel)
                            .font(MacTypography.badge)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        ZStack {
                            Circle()
                                .stroke(MacNativeColors.separator.opacity(0.65), lineWidth: 1.8)
                            Circle()
                                .trim(from: 0, to: max(0.06, clampedUsage))
                                .stroke(ringTint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 12, height: 12)

                        if let label {
                            Text(label)
                                .font(MacTypography.badge)
                                .foregroundStyle(
                                    contextState.shouldSuggestFreshTopic ? ringTint : MacNativeColors.secondaryLabel
                                )
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(
                    contextState.shouldSuggestFreshTopic
                        ? ringTint.opacity(scheme == .dark ? 0.14 : 0.09)
                        : Color.primary.opacity(scheme == .dark ? 0.07 : 0.045),
                    in: Capsule()
                )
                .contentShape(Capsule())
                .macNativeHover(cornerRadius: 15)
            }
            .buttonStyle(.plain)
            .disabled(effectiveRunning)
            .help(contextState.summaryText.map { "上下文占用：\($0)，点击整理或清空重开" } ?? "查看与管理当前对话上下文")
            .accessibilityLabel("对话上下文管理")
            .popover(isPresented: $showPopover, arrowEdge: .top) {
                MacContextControlPopover(
                    contextState: contextState,
                    selectedMode: maus.contextAutoCompactMode,
                    isSyncingMode: maus.isSyncingContextMode,
                    isRunning: effectiveRunning,
                    onSelectMode: switchAutoMode,
                    onCompactNow: {
                        showPopover = false
                        runContextAction(label: "整理中…") {
                            await LunaMausBotStore.shared.compactContext(botId: botId, threadId: threadId)
                        }
                    },
                    onRequestStartFresh: {
                        showPopover = false
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(120))
                            showStartFreshConfirm = true
                        }
                    }
                )
                .frame(width: 310)
            }
            .alert("清空上下文重新开始？", isPresented: $showStartFreshConfirm) {
                Button("清空重开", role: .destructive) {
                    runContextAction(label: "清空中…") {
                        await LunaMausBotStore.shared.startFreshContext(botId: botId, threadId: threadId)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("聊天记录会保留，但助手会忘记之前的对话上下文，下一条消息将从零开始。")
            }
        }

        private func switchAutoMode(to mode: LunaContextAutoCompactMode) {
            Task {
                let res = await LunaMausBotStore.shared.setContextAutoCompactMode(mode)
                onFeedback(.init(message: res.message, isError: !res.ok))
            }
        }

        private func runContextAction(label: String, work: @escaping () async -> (ok: Bool, message: String)) {
            guard !isRunning else { return }
            isRunning = true
            runningLabel = label
            Task {
                let res = await work()
                isRunning = false
                runningLabel = ""
                onFeedback(.init(message: res.message, isError: !res.ok))
            }
        }
    }

    struct MacContextControlPopover: View {
        let contextState: LunaContextDisplayState
        let selectedMode: LunaContextAutoCompactMode
        let isSyncingMode: Bool
        let isRunning: Bool
        let onSelectMode: (LunaContextAutoCompactMode) -> Void
        let onCompactNow: () -> Void
        let onRequestStartFresh: () -> Void

        private var clampedUsage: Double {
            min(max(contextState.usageFraction, 0), 1)
        }

        private var barTint: Color {
            if contextState.isFreshlyCompacted { return MacNativeColors.systemGreen }
            if clampedUsage >= 0.85 { return MacNativeColors.systemRed }
            if clampedUsage >= 0.65 { return MacNativeColors.systemOrange }
            return Color.accentColor
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("当前上下文占用")
                            .font(MacTypography.sidebarRowSelected)
                            .foregroundStyle(MacNativeColors.label)
                        Spacer()
                        Text(contextState.summaryText ?? "待统计")
                            .font(MacTypography.badge)
                            .foregroundStyle(
                                contextState.isFreshlyCompacted ? MacNativeColors.systemGreen : MacNativeColors
                                    .secondaryLabel
                            )
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MacNativeColors.separator.opacity(0.45))
                            Capsule()
                                .fill(barTint)
                                .frame(width: max(clampedUsage > 0 ? 6 : 0, geo.size.width * clampedUsage))
                        }
                    }
                    .frame(height: 5)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("自动整理模式")
                            .font(MacTypography.controlLabel)
                            .foregroundStyle(MacNativeColors.label)
                        if isSyncingMode {
                            ProgressView().controlSize(.mini)
                        }
                    }

                    Picker("自动整理模式", selection: Binding(
                        get: { selectedMode },
                        set: { next in
                            guard next != selectedMode else { return }
                            onSelectMode(next)
                        }
                    )) {
                        ForEach(LunaContextAutoCompactMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(isRunning)

                    Text(selectedMode.subtitle)
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack(spacing: 8) {
                    Button(action: onCompactNow) {
                        Label(
                            contextState.isFreshlyCompacted ? "重新整理" : "立即整理",
                            systemImage: "arrow.down.right.and.arrow.up.left"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(isRunning)

                    Button(role: .destructive, action: onRequestStartFresh) {
                        Label("清空重开", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isRunning)
                }
            }
            .padding(16)
        }
    }

    // MARK: - 3. 聊天顶栏低频操作原生菜单（收拢非主操按钮，守住主按钮 ≤3 红线）

    struct MacChatSessionOverflowMenu: View {
        let isPrimaryBot: Bool
        let threadId: String
        let hiddenProcessCount: Int
        let onNewTopic: () -> Void
        let onCompactContext: () -> Void
        let onRequestFreshContext: () -> Void
        let onOpenGitSheet: () -> Void
        let onInspectHiddenProcess: (() -> Void)?
        let onCopyThreadId: () -> Void
        let onOpenAvatarSkinPicker: (() -> Void)?
        let onOpenBotEditor: () -> Void

        var body: some View {
            Menu {
                Button(action: onNewTopic) {
                    Label("新建独立话题", systemImage: "square.and.pencil")
                }

                Divider()

                Button(action: onCompactContext) {
                    Label("整理对话上下文", systemImage: "arrow.down.right.and.arrow.up.left")
                }

                Button(role: .destructive, action: onRequestFreshContext) {
                    Label("清空上下文重开", systemImage: "arrow.counterclockwise")
                }

                Button(action: onOpenGitSheet) {
                    Label("查看代码仓库", systemImage: "arrow.triangle.branch")
                }

                if hiddenProcessCount > 0, let onInspectHiddenProcess {
                    Button(action: onInspectHiddenProcess) {
                        Label("查看后台执行过程（\(hiddenProcessCount)）", systemImage: "list.bullet.rectangle")
                    }
                }

                if !threadId.isEmpty {
                    Button(action: onCopyThreadId) {
                        Label("复制会话编号", systemImage: "doc.on.doc")
                    }
                }

                Divider()

                if isPrimaryBot, let onOpenAvatarSkinPicker {
                    Button(action: onOpenAvatarSkinPicker) {
                        Label("切换主助手形象", systemImage: "sparkles")
                    }
                }

                Button(action: onOpenBotEditor) {
                    Label("编辑助手设置", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .help("更多会话操作")
            .accessibilityLabel("更多会话操作")
        }
    }

    // MARK: - 4. 桌面端 Git 仓库面板与二次确认弹窗宿主

    struct MacSessionGitSheetHost: View {
        let botId: String
        let threadId: String?
        @State private var gitStore = SessionGitStore()

        var body: some View {
            SessionGitSheet(store: gitStore, botId: botId, threadId: threadId)
                .frame(minWidth: 520, minHeight: 540)
        }
    }

    struct MacChatSecondarySheetsModifier: ViewModifier {
        let botId: String
        let threadId: String
        @Binding var showSessionGitSheet: Bool
        @Binding var showAvatarSkinPicker: Bool
        @Binding var showFreshContextConfirm: Bool
        let onFeedback: (LunaContextActionFeedback) -> Void

        func body(content: Content) -> some View {
            content
                .sheet(isPresented: $showSessionGitSheet) {
                    MacSessionGitSheetHost(botId: botId, threadId: threadId)
                }
                .sheet(isPresented: $showAvatarSkinPicker) {
                    LunaAvatarSkinPickerSheet()
                }
                .alert("清空上下文重新开始？", isPresented: $showFreshContextConfirm) {
                    Button("清空重开", role: .destructive) {
                        Task {
                            let res = await LunaMausBotStore.shared.startFreshContext(botId: botId, threadId: threadId)
                            onFeedback(.init(message: res.message, isError: !res.ok))
                        }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("聊天记录会保留，但助手会忘记之前的对话上下文，下一条消息将从零开始。")
                }
        }
    }
#endif
