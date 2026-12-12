#if os(macOS)
    import SwiftUI

    // MARK: - macOS 真原生根窗口壳层（通透 NavigationSplitView + 单一焦点路由 + 单页单 Toolbar + 悬浮 ⌘K 命令面板）

    struct MacRootWindowView: View {
        @Environment(LunaStore.self) private var store
        @Environment(\.openSettings) private var openSettings
        private var maus = LunaMausBotStore.shared
        @Bindable private var router = AppRouter.shared
        @Bindable private var announcementCenter = LunaAnnouncementCenter.shared
        @Bindable private var onboarding = LunaOnboardingState.shared
        @Bindable private var visualPresenter = LunaVisualFullScreenPresenter.shared
        private var engineSupervisor = LunaEngineSupervisor.shared

        @State private var sidebarSelection: MacSidebarDestination? = nil
        @State private var dismissedEngineBannerKey: String? = nil
        @State private var showCreateBotSheet = false
        @State private var quickModelBot: LunaMausBot? = nil
        @State private var editingBot: LunaMausBot? = nil
        @State private var newTaskBot: LunaMausBot? = nil
        @State private var showPastePairKeySheet = false

        // DeepLink 安全二次确认
        @State private var pendingDeepLinkPairRaw: String? = nil
        @State private var pendingDeepLinkTargetSummary: String = "未知连接地址"
        @State private var showDeepLinkSwitchConfirm = false
        @State private var deepLinkAlertMessage: String? = nil

        private var resolvedSelection: MacSidebarDestination {
            if let sidebarSelection { return sidebarSelection }
            switch store.selectedTab {
            case .board: return .board
            case .results: return .workbench
            case .inbox:
                let botId = router.selectedMacBotId ?? maus.primaryBot?.id ?? ""
                return .bot(botId)
            }
        }

        private var fallbackTabHandoffPayload: LunaHandoffPayload? {
            guard !router.isTaskDetailActive else { return nil }
            if store.selectedTab == .inbox, maus.isConfigured, maus.primaryBot != nil { return nil }
            return LunaHandoffPayload.tab(store.selectedTab.rawValue)
        }

        var body: some View {
            ZStack {
                // 严禁在 NavigationSplitView 或侧边栏强盖不透明背景色，保留系统原生壁纸透色 vibrancy
                NavigationSplitView {
                    MacSidebarView(
                        selection: $sidebarSelection,
                        onCreateBot: { showCreateBotSheet = true },
                        onQuickSwitchModel: { quickModelBot = $0 },
                        onEditBot: { editingBot = $0 },
                        onCreateNewThread: { newTaskBot = $0 },
                        onSelectBotThread: { bot, tid in
                            router.openMacBotSession(botId: bot.id, threadId: tid, store: store)
                            sidebarSelection = .bot(bot.id)
                        },
                        onSelectRemoteBot: { nodeId, bot in
                            Task {
                                let res = await LunaMeshStore.shared.switchActiveNodeAndWait(
                                    to: nodeId,
                                    selectBotId: bot.id
                                )
                                if res.ok {
                                    let targetId = res.selectedBot?.id ?? bot.id
                                    router.openMacBotSession(botId: targetId, threadId: nil, store: store)
                                    sidebarSelection = .bot(targetId)
                                } else if !res.message.isEmpty {
                                    store.actionNotice = res.message
                                }
                            }
                        }
                    )
                    .navigationSplitViewColumnWidth(min: 224, ideal: 252, max: 300)
                } detail: {
                    VStack(spacing: 0) {
                        if shouldShowEngineAttentionBanner {
                            engineAttentionBanner
                        }
                        detailContent
                    }
                }
                .navigationSplitViewStyle(.balanced)

                // Spotlight 级 ⌘K 居中悬浮玻璃命令面板
                if router.showQuickSwitcher {
                    MacCommandPaletteView(
                        isPresented: Binding(
                            get: { router.showQuickSwitcher },
                            set: { router.showQuickSwitcher = $0 }
                        ),
                        onSelectDestination: { dest in
                            applyDestination(dest)
                        },
                        onSelectRemoteBot: { nodeId, bot in
                            Task {
                                let res = await LunaMeshStore.shared.switchActiveNodeAndWait(
                                    to: nodeId,
                                    selectBotId: bot.id
                                )
                                if res.ok {
                                    let targetId = res.selectedBot?.id ?? bot.id
                                    router.openMacBotSession(botId: targetId, threadId: nil, store: store)
                                    sidebarSelection = .bot(targetId)
                                } else if !res.message.isEmpty {
                                    store.actionNotice = res.message
                                }
                            }
                        },
                        onOpenSettings: {
                            openSettings()
                        },
                        onAskPrimaryBot: { text in
                            if let primary = maus.primaryBot {
                                applyDestination(.bot(primary.id))
                                Task { _ = await maus.sendMessage(to: primary, threadId: nil, text: text) }
                            }
                        }
                    )
                    .zIndex(50)
                    .transition(.opacity)
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                if LunaMarkdownReaderPresenter.shared.openIfMarkdownURL(url) { return .handled }
                return .systemAction
            })
            .onAppear {
                syncSelectionFromStore()
            }
            .onChange(of: sidebarSelection) { _, next in
                guard let next else { return }
                syncStoreFromSelection(next)
            }
            .onChange(of: store.selectedTab) { _, _ in
                syncSelectionFromStore()
            }
            .onChange(of: router.selectedMacBotId) { _, _ in
                if store.selectedTab == .inbox {
                    syncSelectionFromStore()
                }
            }
            .onChange(of: maus.botsVersion) { _, _ in
                if case let .bot(id) = resolvedSelection,
                   id.isEmpty || !maus.visibleBots.contains(where: { $0.id == id }),
                   let primaryId = maus.primaryBot?.id
                {
                    sidebarSelection = .bot(primaryId)
                    router.selectedMacBotId = primaryId
                }
                router.consumePendingHandoffIfReady(store: store)
                router.restorePendingDraftIfReady(store: store)
            }
            .onChange(of: router.showGlobalSettingsSheet) { _, shouldOpen in
                if shouldOpen {
                    router.showGlobalSettingsSheet = false
                    openSettings()
                }
            }
            .onChange(of: router.showMacCreateBotSheet) { _, shouldOpen in
                if shouldOpen {
                    router.showMacCreateBotSheet = false
                    showCreateBotSheet = true
                }
            }
            .background { LunaMarkdownReaderHostOverlay(onDismiss: {}) }
            .sheet(item: $announcementCenter.pendingAnnouncement) {
                LunaAnnouncementSheet(announcement: $0) { announcementCenter.dismissCurrentAnnouncement() }
            }
            .sheet(item: $visualPresenter.activeItem) {
                LunaVisualFullScreenView(item: $0) { visualPresenter.dismiss() }
                    .frame(minWidth: 760, minHeight: 540)
            }
            .sheet(isPresented: $onboarding.isPresented) {
                LunaOnboardingView(store: store, onOpenQRScanner: nil, onFinish: { onboarding.markCompleted() })
                    .frame(minWidth: 520, minHeight: 540)
            }
            .sheet(isPresented: $onboarding.isZeroEngineSetupPresented) {
                LunaZeroEngineSetupSheet(
                    onCompleted: {
                        onboarding.dismissZeroEngineSetup()
                        Task {
                            await maus.refreshInstances()
                            await maus.refreshBots()
                        }
                    },
                    onSkip: {
                        onboarding.dismissZeroEngineSetup()
                    }
                )
                .frame(minWidth: 460, minHeight: 440)
            }
            .sheet(isPresented: Binding(get: { router.showMacPairQRSheet }, set: { router.showMacPairQRSheet = $0 })) {
                LunaPairQRCodeSheet()
                    .frame(width: 640, height: 460)
            }
            .sheet(isPresented: $showPastePairKeySheet) {
                LunaPastePairKeySheet(onConnected: {
                    showPastePairKeySheet = false
                    Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                })
                .frame(width: 480, height: 360)
            }
            .sheet(isPresented: $showCreateBotSheet) {
                MacCreateBotSheet { store.actionNotice = $0 }
            }
            .sheet(item: $quickModelBot) { target in
                LunaQuickModelPickerSheet(
                    bot: target,
                    onModelChanged: { store.actionNotice = $0 },
                    onOpenFullEditor: { editingBot = target }
                )
                .frame(width: 400, height: 500)
            }
            .sheet(item: $editingBot) { target in
                LunaMausBotModelEditorSheet(bot: target) { store.actionNotice = $0 }
            }
            .sheet(item: $newTaskBot) { target in
                LunaChatNewTaskSheet(
                    botId: target.id,
                    botDisplayName: target.name,
                    onCreated: { newThreadId in
                        newTaskBot = nil
                        applyDestination(.bot(target.id))
                        router.openMacBotSession(botId: target.id, threadId: newThreadId, store: store)
                    },
                    onCancel: { newTaskBot = nil }
                )
            }
            .onOpenURL { url in
                handleIncomingDeepLink(url)
            }
            .userActivity(LunaHandoffActivityType.tab, element: fallbackTabHandoffPayload) { payload, activity in
                LunaHandoffCodec.configure(activity, with: payload)
            }
            .onContinueUserActivity(LunaHandoffActivityType.chat) { activity in
                AppRouter.shared.handleHandoffActivity(activity, store: store)
            }
            .onContinueUserActivity(LunaHandoffActivityType.task) { activity in
                AppRouter.shared.handleHandoffActivity(activity, store: store)
            }
            .onContinueUserActivity(LunaHandoffActivityType.tab) { activity in
                AppRouter.shared.handleHandoffActivity(activity, store: store)
            }
            .alert("切换到这台电脑？", isPresented: $showDeepLinkSwitchConfirm) {
                Button("切换到这台电脑", role: .destructive) {
                    if let raw = pendingDeepLinkPairRaw {
                        pendingDeepLinkPairRaw = nil
                        Task {
                            let res = await store.applyUnifiedPairQRCodeDetailed(raw)
                            if !res.ok { deepLinkAlertMessage = res.message }
                        }
                    }
                }
                Button("取消", role: .cancel) { pendingDeepLinkPairRaw = nil }
            } message: {
                Text("这台设备已连接其他电脑。确认要切换到以下连接地址吗？\n\(pendingDeepLinkTargetSummary)")
            }
            .alert(
                "连接提示",
                isPresented: Binding(
                    get: { deepLinkAlertMessage != nil },
                    set: { if !$0 { deepLinkAlertMessage = nil } }
                )
            ) {
                Button("好的", role: .cancel) { deepLinkAlertMessage = nil }
            } message: {
                Text(deepLinkAlertMessage ?? "")
            }
        }

        // MARK: - 单页单 Toolbar 路由（彻底废除 ZStack opacity 隐藏三页）

        @ViewBuilder
        private var detailContent: some View {
            switch resolvedSelection {
            case .board:
                MacBoardWorkspaceView()
            case .workbench:
                MacWorkbenchView()
            case let .bot(botId):
                if !maus.isConfigured {
                    unconfiguredDesktopCanvas
                } else if let bot = resolvedBot(for: botId) {
                    let candidateTid: String? = maus.isPrimaryBot(bot)
                        ? (router.pendingPrimaryThreadId ?? router.pendingMacBotThreadId)
                        : router.pendingMacBotThreadId
                    let validatedTid: String? = {
                        guard let tid = candidateTid?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !tid.isEmpty,
                              LunaMacThreadSelectionPolicy.ownedThreadIds(for: bot).contains(tid)
                        else {
                            return nil
                        }
                        return tid
                    }()
                    MacChatCanvasView(
                        bot: bot,
                        threadId: validatedTid,
                        showsToolbar: true,
                        onOpenBoardTask: { item in
                            router.openBoardTask(item, store: store)
                            sidebarSelection = .board
                        }
                    )
                    .id(bot.id)
                } else {
                    loadingBotsCanvas
                }
            }
        }

        private func resolvedBot(for botId: String) -> LunaMausBot? {
            if !botId.isEmpty, let found = maus.visibleBots.first(where: { $0.id == botId }) {
                return found
            }
            return maus.primaryBot ?? maus.visibleBots.first ?? maus.bots.first
        }

        private var currentEngineBannerKey: String {
            switch engineSupervisor.state {
            case let .rolledBack(active, failed, _, _, _):
                "rolledBack:\(active):\(failed)"
            case let .unavailable(reason):
                "unavailable:\(reason)"
            default:
                ""
            }
        }

        private var shouldShowEngineAttentionBanner: Bool {
            engineSupervisor.state.needsAttentionBanner
                && !currentEngineBannerKey.isEmpty
                && dismissedEngineBannerKey != currentEngineBannerKey
        }

        private var engineAttentionBanner: some View {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MacNativeColors.systemOrange)
                    .font(.system(size: 16, weight: .semibold))

                VStack(alignment: .leading, spacing: 2) {
                    Text(engineSupervisor.state.humanSummary)
                        .font(MacTypography.controlLabel)
                        .foregroundStyle(MacNativeColors.label)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button {
                    Task {
                        let result = await engineSupervisor.recoverEngine()
                        if result.isHealthyRunning, let localURL = result.activeLocalBaseURL {
                            if !maus.isConfigured {
                                AppConfigStore.shared.updateAPI({ $0.mausBotURL = localURL }, message: "本机助手已恢复运行")
                                maus.applyConfig(baseURL: localURL, token: nil)
                            }
                            await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
                        }
                    }
                } label: {
                    Text(engineSupervisor.isRecovering ? "正在恢复…" : "一键恢复")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(engineSupervisor.isRecovering)

                Button {
                    dismissedEngineBannerKey = currentEngineBannerKey
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
                .buttonStyle(.plain)
                .help("暂时隐藏提示")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(MacNativeColors.systemOrange.opacity(0.10))
            .overlay(alignment: .bottom) {
                Divider()
            }
        }

        private var unconfiguredDesktopCanvas: some View {
            VStack(spacing: 18) {
                Image("LunaBrandIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if case .probing = engineSupervisor.state {
                    Text("正在准备本机助手…")
                        .font(MacTypography.welcomeTitle)
                        .foregroundStyle(MacNativeColors.label)
                    ProgressView()
                        .controlSize(.regular)
                } else if case .startingManaged = engineSupervisor.state {
                    Text("正在启动本机助手…")
                        .font(MacTypography.welcomeTitle)
                        .foregroundStyle(MacNativeColors.label)
                    ProgressView()
                        .controlSize(.regular)
                } else {
                    Text(engineSupervisor.state.isHealthyRunning ? "配好 AI 就能立刻开聊" : "连接你的电脑，立即开始使用")
                        .font(MacTypography.welcomeTitle)
                        .foregroundStyle(MacNativeColors.label)

                    Text(
                        engineSupervisor.state.isHealthyRunning
                            ? "本机助手已经就绪，添加任意 AI 密钥或登录账号即可开始对话。"
                            : "你可以显示本机配对码让手机扫码连上，或粘贴另一台主控电脑的连接密钥。"
                    )
                    .font(MacTypography.cardSubtitle)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)

                    HStack(spacing: 10) {
                        if engineSupervisor.state.isHealthyRunning {
                            Button("选一个 AI 大脑") {
                                if let localURL = engineSupervisor.state.activeLocalBaseURL, !maus.isConfigured {
                                    AppConfigStore.shared.updateAPI({ $0.mausBotURL = localURL }, message: "已连上本机助手")
                                    maus.applyConfig(baseURL: localURL, token: nil)
                                }
                                onboarding.isZeroEngineSetupPresented = true
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("显示本机配对码") {
                                router.showMacPairQRSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Button("粘贴连接密钥") {
                            showPastePairKeySheet = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacNativeColors.canvasBackground)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Text("Luna Agent")
                        .font(MacTypography.toolbarTitle)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    MacNativeBellToolbarButton()
                }
            }
        }

        private var loadingBotsCanvas: some View {
            VStack(spacing: 12) {
                if maus.isLoadingBots {
                    ProgressView()
                    Text("正在连接主助手…")
                        .font(MacTypography.cardSubtitle)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                } else {
                    Text("暂未连接到助手")
                        .font(MacTypography.toolbarTitle)
                        .foregroundStyle(MacNativeColors.label)
                    Text(maus.lastError ?? "可点击下方按钮重新连接，或按 ⌘R 刷新。")
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                    Button("重新连接") {
                        Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacNativeColors.canvasBackground)
        }

        // MARK: - 双向路由同步

        private func applyDestination(_ dest: MacSidebarDestination) {
            sidebarSelection = dest
            syncStoreFromSelection(dest)
        }

        private func syncSelectionFromStore() {
            let target: MacSidebarDestination
            switch store.selectedTab {
            case .board: target = .board
            case .results: target = .workbench
            case .inbox:
                let id = router.selectedMacBotId ?? maus.primaryBot?.id ?? ""
                target = .bot(id)
            }
            if sidebarSelection != target {
                sidebarSelection = target
            }
        }

        private func syncStoreFromSelection(_ dest: MacSidebarDestination) {
            let tab: LunaTab
            switch dest {
            case .board: tab = .board
            case .workbench: tab = .results
            case let .bot(botId):
                tab = .inbox
                if !botId.isEmpty, router.selectedMacBotId != botId {
                    router.selectedMacBotId = botId
                    // 侧边栏切换助手时清掉上次跨线程残留，避免误带入其他助手或旧话题的 threadId
                    router.pendingMacBotThreadId = nil
                    if botId == maus.primaryBot?.id { router.pendingPrimaryThreadId = nil }
                }
            }
            if store.selectedTab != tab { store.selectedTab = tab }
            if router.selectedTab != tab { router.selectedTab = tab }
            AppSyncCoordinator.shared.ensureTabDataLoaded(tab: tab, store: store)
        }

        // MARK: - DeepLink 安全处理（与 iOS 对齐）

        private func handleIncomingDeepLink(_ url: URL) {
            if let intentRoute = LunaAppIntentURLCodec.parse(url) {
                AppRouter.shared.applyIntentRoute(intentRoute, store: store)
                return
            }
            if let route = LunaLiveActivityDeepLink.parse(url) {
                AppRouter.shared.openTaskRoute(
                    botId: route.botId,
                    threadId: route.threadId,
                    isPrimary: route.isPrimary,
                    store: store
                )
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "luna-agent" || scheme == "openmausbot" else { return }
            let raw = url.absoluteString
            guard let parsed = LunaPairPayloadParser.parse(raw: raw) else {
                let err = LunaErrorCatalog.error(for: .unrecognizedQR)
                deepLinkAlertMessage = "\(err.title)，\(err.detail)"
                return
            }
            if parsed.isExpired() {
                let err = LunaErrorCatalog.error(for: .expiredQR)
                deepLinkAlertMessage = "\(err.title)，\(err.detail)"
                return
            }
            if maus.isConfigured {
                pendingDeepLinkPairRaw = raw
                pendingDeepLinkTargetSummary = Self.deepLinkRealHostSummary(for: parsed)
                showDeepLinkSwitchConfirm = true
            } else {
                Task {
                    let res = await store.applyUnifiedPairQRCodeDetailed(raw)
                    if !res.ok { deepLinkAlertMessage = res.message }
                }
            }
        }

        private static func deepLinkRealHostSummary(for parsed: LunaParsedPairPayload) -> String {
            var hosts: [String] = []
            var seen: Set<String> = []
            for ep in parsed.endpoints {
                guard let comps = URLComponents(string: ep.url),
                      let host = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !host.isEmpty else { continue }
                let display = (comps.port != nil && comps.port != 80 && comps.port != 443) ? "\(host):\(comps.port!)" :
                    host
                if seen.insert(display.lowercased()).inserted { hosts.append(display) }
            }
            guard !hosts.isEmpty else { return "未提供有效连接地址" }
            let shown = hosts.prefix(2).joined(separator: " / ")
            return hosts.count > 2 ? "\(shown) 等 \(hosts.count) 个地址" : shown
        }
    }
#endif
