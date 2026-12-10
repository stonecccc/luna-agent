import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - 三端统一根导航壳（iPad .regular / macOS 共享侧边栏，iPhone / 分屏自动回退底部 TabBar）

struct LunaRootTabView: View {
    @Environment(LunaStore.self) var store
    @Environment(\.lunaLayoutClass) private var layoutClass
    #if os(macOS)
        @Environment(\.openSettings) var openSettings
    #endif
    @Bindable private var announcementCenter = LunaAnnouncementCenter.shared
    @Bindable private var onboarding = LunaOnboardingState.shared
    var maus = LunaMausBotStore.shared
    var router = AppRouter.shared
    @Bindable private var visualPresenter = LunaVisualFullScreenPresenter.shared
    @Bindable private var inAppBrowser = LunaInAppBrowserPresenter.shared
    private var hapticHub = LunaHapticHub.shared
    @State private var showRootQRScanner = false; @State private var showRootManualConfig =
        false; @State private var isKeyboardVisible = false
    @State private var isSidebarCollapsed = false; @State private var mountedTabs: Set<LunaTab> = [.inbox]
    #if os(macOS)
        @State var showAllMacBots = false
        @State var showMacCreateBotSheet = false
        @State var macSidebarQuickModelBot: LunaMausBot? = nil
        @State var macSidebarEditingBot: LunaMausBot? = nil
        @State var macSidebarNewTaskBot: LunaMausBot? = nil
    #endif
    @State private var pendingDeepLinkPairRaw: String? = nil
    @State private var pendingDeepLinkTargetSummary: String = "未知连接地址"
    @State private var showDeepLinkSwitchConfirm = false
    @State private var deepLinkAlertMessage: String? = nil

    private var shouldShowBottomTabBar: Bool {
        !layoutClass.isRegular && !isKeyboardVisible && !router.isCustomTabBarHidden
    }

    private var fallbackTabHandoffPayload: LunaHandoffPayload? {
        guard !router.isTaskDetailActive else { return nil }
        if store.selectedTab == .inbox, maus.isConfigured, maus.primaryBot != nil { return nil }
        return LunaHandoffPayload.tab(store.selectedTab.rawValue)
    }

    var body: some View {
        @Bindable var bindableStore = store
        Group {
            #if os(macOS)
                NavigationSplitView {
                    macNativeSidebar(selectedTab: $bindableStore.selectedTab)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 248, max: 280)
                } detail: {
                    rootTabsContent
                }
                .navigationSplitViewStyle(.balanced)
            #else
                if #available(iOS 18.0, *) {
                    TabView(selection: $bindableStore.selectedTab) {
                        Tab(
                            LunaTab.results.title,
                            systemImage: store.selectedTab == .results ? LunaTab.results.selectedSystemImage : LunaTab
                                .results.systemImage,
                            value: LunaTab.results
                        ) {
                            LunaResultsView()
                                .toolbar(router.isCustomTabBarHidden ? .hidden : .visible, for: .tabBar)
                        }
                        Tab(
                            LunaTab.inbox.title,
                            systemImage: store.selectedTab == .inbox ? LunaTab.inbox.selectedSystemImage : LunaTab.inbox
                                .systemImage,
                            value: LunaTab.inbox
                        ) {
                            LunaInboxView()
                                .toolbar(router.isCustomTabBarHidden ? .hidden : .visible, for: .tabBar)
                        }
                        Tab(
                            LunaTab.board.title,
                            systemImage: store.selectedTab == .board ? LunaTab.board.selectedSystemImage : LunaTab.board
                                .systemImage,
                            value: LunaTab.board
                        ) {
                            LunaBoardView()
                                .toolbar(router.isCustomTabBarHidden ? .hidden : .visible, for: .tabBar)
                        }
                        .badge(maus.workingSubBotsCount)
                    }
                    .tabViewStyle(.sidebarAdaptable)
                } else if layoutClass.isRegular {
                    HStack(spacing: 0) {
                        LunaAdaptiveSidebarView(
                            selectedTab: $bindableStore.selectedTab, isCollapsed: $isSidebarCollapsed,
                            boardBadgeCount: maus.workingSubBotsCount, isConnected: maus.isConnected,
                            primaryBotName: maus.primaryBot?.name,
                            onOpenPairAction: { showRootQRScanner = true },
                            onOpenSettings: { router.showGlobalSettingsSheet = true }
                        )
                        Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                        rootTabsContent
                    }
                } else {
                    VStack(spacing: 0) {
                        rootTabsContent
                        if shouldShowBottomTabBar {
                            LunaFullWidthTabBar(
                                selectedTab: $bindableStore.selectedTab,
                                boardBadgeCount: maus.workingSubBotsCount
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(10)
                        }
                    }
                }
            #endif
        }
        .background(LunaColors.background).tint(LunaColors.accent).accessibilityIdentifier("luna.root.tabs")
        .sensoryFeedback(.impact(weight: .light), trigger: hapticHub.lightTick)
        .sensoryFeedback(.selection, trigger: hapticHub.selectionTick)
        .sensoryFeedback(.success, trigger: hapticHub.successTick)
        .sensoryFeedback(.warning, trigger: hapticHub.warningTick)
        .sensoryFeedback(.error, trigger: hapticHub.errorTick)
        .environment(\.openURL, OpenURLAction { url in
            if LunaMarkdownReaderPresenter.shared.openIfMarkdownURL(url) { return .handled }
            return LunaInAppBrowserPresenter.shared.open(url) ? .handled : .systemAction
        })
        .onAppear {
            mountedTabs.insert(router.selectedTab)
        }
        .onChange(of: router.selectedTab) { _, next in
            mountedTabs.insert(next)
            AppSyncCoordinator.shared.ensureTabDataLoaded(tab: next, store: store)
        }
        .onChange(of: maus.botsVersion) { _, _ in
            router.consumePendingHandoffIfReady(store: store)
            router.restorePendingDraftIfReady(store: store)
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            LunaCacheRegistry.shared.purgeAllMemoryCaches()
            Task { await APIClient.shared.purgeMemoryCache() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            let height = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.height ?? 0
            if height > 60, !isKeyboardVisible { isKeyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        .sheet(item: $inAppBrowser.activeRequest, onDismiss: { isKeyboardVisible = false }) { req in
            LunaSafariSheetView(url: req.url) { inAppBrowser.dismiss() }
                .ignoresSafeArea()
        }
        #endif
        .overlay(alignment: .top) { LunaRootTopBannersOverlay() }
        .background { LunaMarkdownReaderHostOverlay(onDismiss: { isKeyboardVisible = false }) }
        .sheet(item: $announcementCenter.pendingAnnouncement) {
            LunaAnnouncementSheet(announcement: $0) { announcementCenter.dismissCurrentAnnouncement() }
        }
        .fullScreenCover(item: $visualPresenter.activeItem, onDismiss: { isKeyboardVisible = false }) {
            LunaVisualFullScreenView(item: $0) { visualPresenter.dismiss() }
        }
        .fullScreenCover(isPresented: $onboarding.isPresented) { LunaOnboardingView(
            store: store,
            onOpenQRScanner: nil,
            onFinish: { onboarding.markCompleted() }
        ) }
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
        }
        .sheet(isPresented: Binding(get: { router.showMacPairQRSheet }, set: { router.showMacPairQRSheet = $0 })) {
            LunaPairQRCodeSheet()
        }
        #if !os(macOS)
        .sheet(isPresented: Binding(
            get: { router.showNotificationCenter },
            set: { router.showNotificationCenter = $0 }
        )) {
            LunaNotificationCenterView(initialFilter: router.notificationInitialFilter)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        #endif
        #if os(macOS)
        .sheet(isPresented: Binding(get: { router.showQuickSwitcher }, set: { router.showQuickSwitcher = $0 })) {
            LunaMacQuickSwitcherSheet().environment(store)
        }
        .sheet(isPresented: $showMacCreateBotSheet) {
            MacCreateBotSheet { store.actionNotice = $0 }
        }
        .sheet(item: $macSidebarQuickModelBot) { target in
            LunaQuickModelPickerSheet(
                bot: target,
                onModelChanged: { store.actionNotice = $0 },
                onOpenFullEditor: { macSidebarEditingBot = target }
            )
        }
        .sheet(item: $macSidebarEditingBot) { target in
            LunaMausBotModelEditorSheet(bot: target) { store.actionNotice = $0 }
        }
        .sheet(item: $macSidebarNewTaskBot) { target in
            LunaChatNewTaskSheet(
                botId: target.id,
                botDisplayName: target.name,
                onCreated: { newThreadId in
                    macSidebarNewTaskBot = nil
                    router.selectMacBot(target.id, store: store)
                    router.openMacBotSession(botId: target.id, threadId: newThreadId, store: store)
                },
                onCancel: { macSidebarNewTaskBot = nil }
            )
        }
        .onChange(of: router.showGlobalSettingsSheet) { _, shouldOpen in
            if shouldOpen {
                router.showGlobalSettingsSheet = false
                openSettings()
            }
        }
        #else
        .sheet(isPresented: Binding(
            get: { router.showGlobalSettingsSheet },
            set: { router.showGlobalSettingsSheet = $0 }
        )) {
            LunaSettingsView().environment(store).lunaAdaptiveSheetFrame(minWidth: 540, minHeight: 580)
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: Binding(get: { router.showVoiceDiarySheet }, set: { router.showVoiceDiarySheet = $0 })) {
            NavigationStack {
                LunaWatchDiaryHomeView(embedded: false)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { router.showVoiceDiarySheet = false }
                        }
                    }
            }
            .environment(store)
        }
        #endif
        .sheet(isPresented: $showRootQRScanner) {
            NavigationStack {
                QRScanView(
                    found: { raw in showRootQRScanner = false; Task { _ = await store.applyUnifiedPairQRCode(raw) } },
                    manual: {
                        showRootQRScanner = false
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(250))
                            showRootManualConfig = true
                        }
                    }
                )
                .navigationTitle("扫码直连电脑").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showRootQRScanner = false } } }
            }
        }
        .sheet(isPresented: $showRootManualConfig) {
            LunaMausBotConfigSheet(onSaved: {
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
            }, onScanQR: {
                showRootQRScanner = true
            })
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
            Text("这台设备已连接其他电脑。确认要切换到以下真实连接地址吗？\n\(pendingDeepLinkTargetSummary)")
        }
        .alert(
            "连接提示",
            isPresented: Binding(get: { deepLinkAlertMessage != nil }, set: { if !$0 { deepLinkAlertMessage = nil } })
        ) {
            Button("好的", role: .cancel) { deepLinkAlertMessage = nil }
        } message: {
            Text(deepLinkAlertMessage ?? "")
        }
    }

    private func handleShareOrBoardDeepLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "luna-agent" else { return false }
        let host = url.host?.lowercased() ?? ""
        if host == "share" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let sharedText = comps?.queryItems?.first(where: { $0.name == "text" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let autoSend = comps?.queryItems?.first(where: { $0.name == "autoSend" })?.value == "1"
            store.selectedTab = .inbox
            AppRouter.shared.selectedTab = .inbox
            if !sharedText.isEmpty {
                if autoSend, let primary = LunaMausBotStore.shared.primaryBot {
                    Task {
                        _ = await LunaMausBotStore.shared.sendMessage(to: primary, threadId: nil, text: sharedText)
                    }
                } else {
                    AppRouter.shared.pendingComposerPrefillText = sharedText
                }
            }
            return true
        }
        if host == "action", url.path.lowercased().contains("board") {
            store.selectedTab = .board
            AppRouter.shared.selectedTab = .board
            return true
        }
        return false
    }

    private func handleIncomingDeepLink(_ url: URL) {
        if handleShareOrBoardDeepLink(url) { return }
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
        handlePairDeepLink(raw: url.absoluteString)
    }

    private func handlePairDeepLink(raw: String) {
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
        if LunaMausBotStore.shared.isConfigured {
            // 已配对设备必须二次确认，展示真实连接地址域名，防止外部链接用伪造展示名劫持既有配置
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
            let display: String = if let port = comps.port, port != 80, port != 443 {
                "\(host):\(port)"
            } else {
                host
            }
            if seen.insert(display.lowercased()).inserted {
                hosts.append(display)
            }
        }
        guard !hosts.isEmpty else { return "未提供有效连接地址" }
        let shown = hosts.prefix(2).joined(separator: " / ")
        return hosts.count > 2 ? "\(shown) 等 \(hosts.count) 个地址" : shown
    }

    private var rootTabsContent: some View {
        ZStack {
            tabLayer(.inbox) { LunaInboxView() }
            tabLayer(.results) { LunaResultsView() }
            tabLayer(.board) { LunaBoardView() }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .layoutPriority(0)
        .clipped()
    }

    @ViewBuilder private func tabLayer(_ tab: LunaTab, @ViewBuilder content: () -> some View) -> some View {
        if mountedTabs.contains(tab) || store.selectedTab == tab {
            let active = (store.selectedTab == tab)
            content().opacity(active ? 1 : 0).allowsHitTesting(active).accessibilityHidden(!active)
                .zIndex(active ? 1 : 0)
        }
    }
}
