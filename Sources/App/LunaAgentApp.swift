import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit

final class LunaMacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 关闭主窗口后继续常驻顶部菜单栏，保持与手机 / iPad 后台连接不断线
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain && !(window is NSPanel) {
                let id = window.identifier?.rawValue ?? ""
                if !id.contains("Settings") {
                    window.makeKeyAndOrderFront(nil)
                    break
                }
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        LunaEngineSupervisor.shared.stopManagedEngineForAppTermination()
    }
}
#endif

@main
struct LunaAgentApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(LunaAppDelegate.self) private var appDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(LunaMacAppDelegate.self) private var macAppDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = LunaStore()
    @State private var didRunColdStart = false
    @State private var wasInBackground = false

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                #if os(macOS)
                MacRootWindowView()
                    .frame(minWidth: 980, minHeight: 660)
                #else
                LunaRootTabView()
                #endif
            }
            .environment(store)
            .lunaAdaptiveEnvironment()
                .task {
                    guard !didRunColdStart else { return }
                    didRunColdStart = true
                    await performColdStart()
                }
                .onChange(of: scenePhase) { oldPhase, newPhase in
                    if newPhase == .background {
                        wasInBackground = true
                        LunaEndpointRouter.shared.handleAppEnteredBackground()
                        LunaMausBotStore.shared.stopEventStream()
                        LunaClientDiagnosticsBridge.shared.stopStreamForBackground()
                    } else if newPhase == .active, didRunColdStart {
                        if wasInBackground {
                            wasInBackground = false
                            Task {
                                let vpnChanged = await LunaEndpointRouter.shared.handleAppBecameActive(fromBackground: true)
                                await AppSyncCoordinator.shared.syncAll(
                                    trigger: .foreground,
                                    store: store,
                                    vpnStateChanged: vpnChanged
                                )
                                LunaClientDiagnosticsBridge.shared.resumeIfEnabled()
                            }
                        } else if oldPhase == .inactive {
                            Task {
                                _ = await LunaEndpointRouter.shared.handleAppBecameActive(fromBackground: false)
                            }
                        }
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 840)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        #endif
        .commands {
            #if os(macOS)
            CommandGroup(replacing: .newItem) {
                Button("新建对话 / 任务") {
                    AppRouter.shared.openNewConversationOrTask(store: store)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("手机 / iPad 扫码配对…") {
                    AppRouter.shared.showMacPairQRSheet = true
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            }
            #endif

            CommandMenu("导航") {
                #if os(macOS)
                Button("智能助理") { store.selectedTab = .inbox }.keyboardShortcut("1", modifiers: .command)
                Button("任务看板") { store.selectedTab = .board }.keyboardShortcut("2", modifiers: .command)
                Button("工作台") { store.selectedTab = .results }.keyboardShortcut("3", modifiers: .command)
                Button("通知中心") { AppRouter.shared.toggleNotificationCenter() }.keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("快速跳转…") { AppRouter.shared.showQuickSwitcher.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("悬浮快速派活 (⌥ Space)") { LunaMacQuickDispatchController.shared.togglePanel() }
                Button("搜索看板任务…") {
                    store.selectedTab = .board
                    AppRouter.shared.selectedTab = .board
                    AppRouter.shared.macBoardSearchFocusNonce &+= 1
                }.keyboardShortcut("f", modifiers: .command)
                Button("立即刷新同步") {
                    if store.selectedTab == .board {
                        AppRouter.shared.macBoardRefreshNonce &+= 1
                    }
                    Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                }.keyboardShortcut("r", modifiers: .command)
                Button("展开 / 收起右侧面板") {
                    if store.selectedTab == .board {
                        AppRouter.shared.macBoardToggleDetailNonce &+= 1
                    } else {
                        withAnimation(LunaMotion.snappy) { AppRouter.shared.showChatInspector.toggle() }
                    }
                }.keyboardShortcut("\\", modifiers: .command)
                #else
                Button("工作台") { store.selectedTab = .results }.keyboardShortcut("1", modifiers: .command)
                Button("智能助理") { store.selectedTab = .inbox }.keyboardShortcut("2", modifiers: .command)
                Button("看板") { store.selectedTab = .board }.keyboardShortcut("3", modifiers: .command)
                Button("通知中心") { AppRouter.shared.toggleNotificationCenter() }.keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("打开设置…") { AppRouter.shared.showGlobalSettingsSheet = true }.keyboardShortcut(",", modifiers: .command)
                #endif
            }

            #if os(macOS)
            CommandMenu("显示") {
                Button("放大文字") {
                    AppRouter.shared.zoomInMacFont()
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("缩小文字") {
                    AppRouter.shared.zoomOutMacFont()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("实际大小") {
                    AppRouter.shared.resetMacFontScale()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("新建助手…") {
                    AppRouter.shared.showMacCreateBotSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("切换四列看板 / 紧凑清单") {
                    store.selectedTab = .board
                    AppRouter.shared.selectedTab = .board
                    AppRouter.shared.macBoardLayoutToggleNonce &+= 1
                }
                .keyboardShortcut("l", modifiers: [.command, .option])

                Button("工坊：白板与任务") {
                    AppRouter.shared.selectMacBoardDisplayMode(.list, store: store)
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("工坊：视频工坊") {
                    AppRouter.shared.selectMacBoardDisplayMode(.videoStudio, store: store)
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Button("工坊：苹果 App 工坊") {
                    AppRouter.shared.selectMacBoardDisplayMode(.appleAppStudio, store: store)
                }
                .keyboardShortcut("3", modifiers: [.command, .option])

                Button("工坊：网页工坊") {
                    AppRouter.shared.selectMacBoardDisplayMode(.webStudio, store: store)
                }
                .keyboardShortcut("4", modifiers: [.command, .option])
            }
            #endif
        }
        #if os(macOS)
        Settings {
            MacSettingsWindowView()
                .environment(store)
                .lunaAdaptiveEnvironment()
        }

        MenuBarExtra {
            LunaMacMenuBarContentView(store: store)
        } label: {
            LunaMacMenuBarLabelView()
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    @MainActor
    private func performColdStart() async {
        // P1 零竞态自举：首包发出前同步预载 TLS 直连指纹
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()

        let envCfg = AppConfigStore.shared.config
        if envCfg.api.isConfigured { store.applyImportedConfigFile(envCfg, triggerInitialSync: false) }

        LunaNotificationManager.shared.onErrorQuickAction = { action, kind, targetId, title, body in
            let isFix = (action == "fix")
            let instruction = isFix
                ? "用户在手表/通知里点击了「一键修复」。请立即排查并直接修复这个问题，验证通过后汇报结果。"
                : "用户在手表/通知里点击了「探明原因」。请先查明根本原因和影响范围，给出大白话结论与修复方案，暂不改动生产环境。"
            let prompt = "\(instruction)\n来源：\(kind)\n标识：\(targetId.isEmpty ? "无" : targetId)\n标题：\(title)\n详情：\(body)"
            let maus = LunaMausBotStore.shared
            guard let primary = maus.primaryBot else { return "尚未连接 Luna Agent 电脑端，请先扫码直连" }
            let sent = await maus.sendMessage(to: primary, threadId: nil, text: prompt)
            return sent ? (isFix ? "已派给 \(primary.name) 立即修复" : "已派给 \(primary.name) 探明原因") : "发送失败，请检查 Luna Agent 连接状态"
        }
        LunaNotificationManager.shared.onDecisionQuickAction = { action, replyText, botId, threadId in
            let maus = LunaMausBotStore.shared
            let targetBot = maus.bots.first(where: { $0.id == botId }) ?? maus.primaryBot
            guard let bot = targetBot else { return false }
            let messageText: String = {
                switch action {
                case "approve": return "按推荐执行"
                case "pause": return "先暂停，等我确认后再继续"
                default:
                    let clean = (replyText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return clean.isEmpty ? "收到，请继续" : clean
                }
            }()
            return await maus.sendMessage(
                to: bot,
                threadId: threadId.isEmpty ? nil : threadId,
                text: messageText
            )
        }
        AppRouter.shared.bind(store: store)
        #if os(macOS)
        LunaMacQuickDispatchController.shared.registerGlobalHotKeyIfNeeded()
        #endif
        LunaAppShortcutsProvider.updateAppShortcutParameters()
        LunaNotificationManager.shared.onOpenTaskNotification = { [store] botId, threadId, isPrimary in
            AppRouter.shared.openTaskRoute(botId: botId, threadId: threadId.isEmpty ? nil : threadId, isPrimary: isPrimary, store: store)
        }

        LunaEndpointRouter.shared.startMonitoringIfNeeded()
        LunaClientDiagnosticsBridge.shared.startIfEnabled()
        LunaICloudSyncService.shared.startIfNeeded(store: store)
        #if os(macOS)
        // Phase 2 脱沙盒独立版：原位零损接管本机 ~/.openmausbot 或使用内置静态 Node 24 启动 A/B 槽位，
        // 执行 6 项启动健康探针并在异常时 3 秒内自动回滚。
        if !LunaStandaloneZoneLayout.isRunningInAppSandbox() {
            let engineState = await LunaEngineSupervisor.shared.bootOrTakeOver()
            if engineState.isHealthyRunning, let localURL = engineState.activeLocalBaseURL {
                let maus = LunaMausBotStore.shared
                maus.reloadConfigFromPersistence()
                if !maus.isConfigured && !AppConfigStore.shared.isMausBotConfigured {
                    let bannerText: String
                    if case .observingExternal(_, _, true) = engineState {
                        bannerText = "已原位接管本机原有助手与聊天记录"
                    } else if case .runningManaged(_, _, .inPlaceLegacy, _, _) = engineState {
                        bannerText = "已原位接管本机原有助手与聊天记录"
                    } else {
                        bannerText = "本机助手已就绪"
                    }
                    AppConfigStore.shared.updateAPI({ api in
                        api.mausBotURL = localURL
                    }, message: bannerText)
                    maus.applyConfig(baseURL: localURL, token: nil)
                    LunaOnboardingState.shared.hasCompleted = true
                }
            }
        }
        #endif
        await LunaOnboardingState.shared.evaluateAutoPresentAsync(store: store)
        // 延后非关键 WatchSession 激活，让首帧与主会话连接零阻塞
        Task(priority: .utility) { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            LunaWatchDiaryManager.shared.activateWatchSession()
        }
        await AppSyncCoordinator.shared.syncAll(trigger: .coldStart, store: store)
        Task(priority: .utility) { @MainActor in
            await LunaOnboardingState.shared.evaluateZeroEngineSetupIfNeeded()
        }
        LunaSystemLiveActivityCoordinator.shared.reconcileOnLaunch(hasActiveTasks: !LunaMausBotStore.shared.trackedActiveTasks.isEmpty)
        AppRouter.shared.consumePendingHandoffIfReady(store: store)
        AppRouter.shared.restorePendingDraftIfReady(store: store)
    }
}

// MARK: - 独立顶部横幅层（隔离通知/同步状态重绘，避免刷新整个 3-Tab 树）

private struct LunaRootTopBannersOverlay: View {
    private var syncService = LunaRemoteConfigSyncService.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var notificationManager = LunaNotificationManager.shared

    var body: some View {
        VStack(spacing: 6) {
            LunaTaskCompletionBannerView(
                manager: notificationManager,
                onPrimaryAction: { item in
                    if item.outcome == .needsInput {
                        AppRouter.shared.openPendingWidget(botId: item.botId, threadId: item.threadId, widgetMessageId: nil, isPrimary: item.isPrimary)
                    } else {
                        AppRouter.shared.openTaskRoute(botId: item.botId, threadId: item.threadId, isPrimary: item.isPrimary)
                    }
                },
                onOpenCenter: {
                    AppRouter.shared.openNotificationCenter()
                }
            )
            LunaConfigSyncBanner(syncService: syncService)
        }
        .animation(.easeInOut(duration: 0.25), value: syncService.bannerMessage)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: notificationManager.activeCompletionBanner)
    }
}

// MARK: - 三端统一根导航壳（iPad .regular / macOS 共享侧边栏，iPhone / 分屏自动回退底部 TabBar）

struct LunaRootTabView: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.lunaLayoutClass) private var layoutClass
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    @Bindable private var announcementCenter = LunaAnnouncementCenter.shared
    @Bindable private var onboarding = LunaOnboardingState.shared
    private var maus = LunaMausBotStore.shared, router = AppRouter.shared
    @Bindable private var visualPresenter = LunaVisualFullScreenPresenter.shared
    @Bindable private var inAppBrowser = LunaInAppBrowserPresenter.shared
    private var hapticHub = LunaHapticHub.shared
    @State private var showRootQRScanner = false; @State private var showRootManualConfig = false; @State private var isKeyboardVisible = false
    @State private var isSidebarCollapsed = false; @State private var mountedTabs: Set<LunaTab> = [.inbox]
    #if os(macOS)
    @State private var showAllMacBots = false
    @State private var showMacCreateBotSheet = false
    @State private var macSidebarQuickModelBot: LunaMausBot? = nil
    @State private var macSidebarEditingBot: LunaMausBot? = nil
    @State private var macSidebarNewTaskBot: LunaMausBot? = nil
    #endif
    @State private var pendingDeepLinkPairRaw: String? = nil
    @State private var pendingDeepLinkTargetSummary: String = "未知连接地址"
    @State private var showDeepLinkSwitchConfirm = false
    @State private var deepLinkAlertMessage: String? = nil

    private var shouldShowBottomTabBar: Bool { !layoutClass.isRegular && !isKeyboardVisible && !router.isCustomTabBarHidden }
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
                    Tab(LunaTab.results.title, systemImage: store.selectedTab == .results ? LunaTab.results.selectedSystemImage : LunaTab.results.systemImage, value: LunaTab.results) {
                        LunaResultsView()
                            .toolbar(router.isCustomTabBarHidden ? .hidden : .visible, for: .tabBar)
                    }
                    Tab(LunaTab.inbox.title, systemImage: store.selectedTab == .inbox ? LunaTab.inbox.selectedSystemImage : LunaTab.inbox.systemImage, value: LunaTab.inbox) {
                        LunaInboxView()
                            .toolbar(router.isCustomTabBarHidden ? .hidden : .visible, for: .tabBar)
                    }
                    Tab(LunaTab.board.title, systemImage: store.selectedTab == .board ? LunaTab.board.selectedSystemImage : LunaTab.board.systemImage, value: LunaTab.board) {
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
                        boardBadgeCount: maus.workingSubBotsCount, isConnected: maus.isConnected, primaryBotName: maus.primaryBot?.name,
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
                        LunaFullWidthTabBar(selectedTab: $bindableStore.selectedTab, boardBadgeCount: maus.workingSubBotsCount)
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
        .sheet(item: $announcementCenter.pendingAnnouncement) { LunaAnnouncementSheet(announcement: $0) { announcementCenter.dismissCurrentAnnouncement() } }
        .fullScreenCover(item: $visualPresenter.activeItem, onDismiss: { isKeyboardVisible = false }) { LunaVisualFullScreenView(item: $0) { visualPresenter.dismiss() } }
        .fullScreenCover(isPresented: $onboarding.isPresented) { LunaOnboardingView(store: store, onOpenQRScanner: nil, onFinish: { onboarding.markCompleted() }) }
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
        .sheet(isPresented: Binding(get: { router.showMacPairQRSheet }, set: { router.showMacPairQRSheet = $0 })) { LunaPairQRCodeSheet() }
        #if !os(macOS)
        .sheet(isPresented: Binding(get: { router.showNotificationCenter }, set: { router.showNotificationCenter = $0 })) {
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
        .sheet(isPresented: Binding(get: { router.showGlobalSettingsSheet }, set: { router.showGlobalSettingsSheet = $0 })) {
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
        .alert("连接提示", isPresented: Binding(get: { deepLinkAlertMessage != nil }, set: { if !$0 { deepLinkAlertMessage = nil } })) {
            Button("好的", role: .cancel) { deepLinkAlertMessage = nil }
        } message: {
            Text(deepLinkAlertMessage ?? "")
        }
    }

    private func handleIncomingDeepLink(_ url: URL) {
        if url.scheme?.lowercased() == "luna-agent" {
            let host = url.host?.lowercased() ?? ""
            if host == "share" {
                let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let sharedText = comps?.queryItems?.first(where: { $0.name == "text" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
                return
            }
            if host == "action" && url.path.lowercased().contains("board") {
                store.selectedTab = .board
                AppRouter.shared.selectedTab = .board
                return
            }
        }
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
            let display: String
            if let port = comps.port, port != 80, port != 443 {
                display = "\(host):\(port)"
            } else {
                display = host
            }
            if seen.insert(display.lowercased()).inserted {
                hosts.append(display)
            }
        }
        guard !hosts.isEmpty else { return "未提供有效连接地址" }
        let shown = hosts.prefix(2).joined(separator: " / ")
        return hosts.count > 2 ? "\(shown) 等 \(hosts.count) 个地址" : shown
    }

    @ViewBuilder private var rootTabsContent: some View {
        ZStack {
            tabLayer(.inbox) { LunaInboxView() }
            tabLayer(.results) { LunaResultsView() }
            tabLayer(.board) { LunaBoardView() }
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .layoutPriority(0)
        .clipped()
    }

    @ViewBuilder private func tabLayer<Content: View>(_ tab: LunaTab, @ViewBuilder content: () -> Content) -> some View {
        if mountedTabs.contains(tab) || store.selectedTab == tab {
            let active = (store.selectedTab == tab)
            content().opacity(active ? 1 : 0).allowsHitTesting(active).accessibilityHidden(!active).zIndex(active ? 1 : 0)
        }
    }

    #if os(macOS)
    private var sortedMacBots: [LunaMausBot] {
        let primaryId = maus.primaryBot?.id
        return maus.visibleBots.sorted { lhs, rhs in
            let lPrimary = lhs.id == primaryId
            let rPrimary = rhs.id == primaryId
            if lPrimary != rPrimary { return lPrimary }
            if lhs.isWorking != rhs.isWorking { return lhs.isWorking }
            return false
        }
    }

    private var macMultiDeviceNames: [String] {
        let meshNodes = AppConfigStore.shared.config.mesh.nodes
        if meshNodes.count >= 2 {
            return meshNodes.map { node in
                let trimmed = node.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? "已配对电脑" : trimmed
            }
        }
        let onlineDevices = LunaGroupBoardStore.shared.devices.filter(\.online)
        if onlineDevices.count >= 2 {
            return onlineDevices.map(\.name)
        }
        return []
    }

    private var macSidebarTrafficLight: LunaNetworkTrafficLightPresentation {
        LunaNetworkTrafficLightEvaluator.currentPresentation(maus: maus)
    }

    private var macSidebarHostLabel: String {
        if !maus.isConfigured { return "尚未连接电脑" }
        if !maus.isConnected {
            return maus.isReconnecting ? "正在重新连接…" : "已断开连接"
        }
        let relation = LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: maus.baseURL,
            isConfigured: maus.isConfigured,
            serverEnvironmentId: AppConfigStore.shared.config.api.serverEnvironmentId,
            localServerEnvId: nil
        )
        return relation == .remoteClient ? "远端主控在线" : "我的电脑已在线"
    }

    private func macSidebarShortcut(for tab: LunaTab) -> String {
        switch tab {
        case .inbox: return "⌘1"
        case .board: return "⌘2"
        case .results: return "⌘3"
        }
    }

    @ViewBuilder
    private func macNativeSidebar(selectedTab: Binding<LunaTab>) -> some View {
        let macOrderedTabs: [LunaTab] = [.inbox, .board, .results]
        let allBots = sortedMacBots
        let visibleBots = (showAllMacBots || allBots.count <= 8) ? allBots : Array(allBots.prefix(8))
        let multiDevices = macMultiDeviceNames
        let primaryId = maus.primaryBot?.id

        List {
            Section {
                ForEach(macOrderedTabs) { tab in
                    let isSelected = (selectedTab.wrappedValue == tab)
                    let badgeCount = (tab == .board) ? maus.workingSubBotsCount : 0
                    Button {
                        selectedTab.wrappedValue = tab
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                                .frame(width: 20)
                            Text(tab.title)
                                .font(LunaTypography.sidebarNav(isSelected: isSelected))
                                .foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if badgeCount > 0 {
                                Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                    .font(LunaTypography.microSemibold.monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(LunaColors.warning, in: Capsule())
                            } else {
                                Text(macSidebarShortcut(for: tab))
                                    .font(LunaTypography.microMono)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(isSelected ? LunaColors.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                        .lunaMacHover(cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }

            if !allBots.isEmpty {
                Section {
                    if multiDevices.count >= 2 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(Array(multiDevices.enumerated()), id: \.offset) { idx, devName in
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(idx == 0 ? LunaColors.success : LunaColors.secondaryText.opacity(0.5))
                                            .frame(width: 5, height: 5)
                                        Text(devName)
                                            .font(LunaTypography.microMedium)
                                            .foregroundStyle(idx == 0 ? LunaColors.primaryText : LunaColors.secondaryText)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(idx == 0 ? LunaColors.accent.opacity(0.10) : LunaColors.surfaceElevated.opacity(0.65), in: Capsule())
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 4, trailing: 10))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    ForEach(visibleBots) { bot in
                        let isSelected = (selectedTab.wrappedValue == .inbox && (router.selectedMacBotId ?? primaryId) == bot.id)
                        let isPrimary = (bot.id == primaryId)
                        let hasUnread = (bot.tasks ?? []).contains { $0.unread == true }
                        Button {
                            router.selectMacBot(bot.id, store: store)
                        } label: {
                            HStack(spacing: 9) {
                                LunaMausBotAvatar(bot: bot, size: 26)
                                Text(bot.name)
                                    .font(LunaTypography.sidebarItem(isSelected: isSelected))
                                    .foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                if isPrimary {
                                    Text("主")
                                        .font(LunaTypography.microSemibold)
                                        .foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(LunaColors.accentSoft, in: Capsule())
                                }
                                Spacer(minLength: 4)
                                if bot.isWorking {
                                    Circle()
                                        .fill(LunaColors.warning)
                                        .frame(width: 6, height: 6)
                                } else if hasUnread {
                                    Circle()
                                        .fill(LunaColors.accent)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(isSelected ? LunaColors.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                            .lunaMacHover(cornerRadius: 8)
                        }
                        .buttonStyle(.plain)
                        .help(bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)")
                        .contextMenu {
                            Button {
                                macSidebarQuickModelBot = bot
                            } label: {
                                Label("快速切换模型", systemImage: "cpu")
                            }
                            Button {
                                macSidebarEditingBot = bot
                            } label: {
                                Label("编辑机器人", systemImage: "pencil")
                            }
                            Button {
                                macSidebarNewTaskBot = bot
                            } label: {
                                Label("新建独立话题", systemImage: "square.and.pencil")
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    if allBots.count > 8 {
                        Button {
                            withAnimation(LunaMotion.snappy) {
                                showAllMacBots.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(showAllMacBots ? "收起部分机器人" : "查看全部 \(allBots.count) 位")
                                    .font(LunaTypography.metaMedium)
                                    .foregroundStyle(LunaColors.secondaryText)
                                Spacer()
                                Image(systemName: showAllMacBots ? "chevron.up" : "chevron.right")
                                    .font(LunaTypography.microSemibold)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .lunaMacHover(cornerRadius: 7)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("机器人")
                            .font(LunaTypography.sidebarSection)
                            .foregroundStyle(LunaColors.secondaryText)
                        Text("\(allBots.count)")
                            .font(LunaTypography.microMedium.monospacedDigit())
                            .foregroundStyle(LunaColors.tertiaryText)
                        Spacer()
                        Button {
                            showMacCreateBotSheet = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                                .lunaMacHover(cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                        .help("新建机器人")
                        .accessibilityLabel("新建机器人")
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    LunaTrafficLightOrb(
                        tone: macSidebarTrafficLight.tone,
                        shouldPulse: macSidebarTrafficLight.shouldPulse,
                        size: .mini
                    )
                    Text(macSidebarHostLabel)
                        .font(LunaTypography.metaMedium)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                            .lunaMacHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("打开设置 (⌘,)")
                    .accessibilityLabel("打开设置")
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
            }
        }
    }
    #endif
}

// MARK: - iPad + macOS 自适应侧边栏 & 紧凑屏通栏底栏

private struct LunaAdaptiveSidebarView: View {
    @Binding var selectedTab: LunaTab; @Binding var isCollapsed: Bool
    let boardBadgeCount: Int; let isConnected: Bool; let primaryBotName: String?; let onOpenPairAction, onOpenSettings: () -> Void

    private func shortcutLabel(for tab: LunaTab) -> String { switch tab { case .results: "⌘1"; case .inbox: "⌘2"; case .board: "⌘3" } }

    var body: some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image("LunaBrandIcon").resizable().scaledToFit().frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                if !isCollapsed {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Luna Agent").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        HStack(spacing: 5) {
                            Circle().fill(isConnected ? LunaColors.success : LunaColors.tertiaryText).frame(width: 6, height: 6)
                            Text(isConnected ? (primaryBotName ?? "已连接") : "未连接").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4); collapseToggleButton
                }
            }.padding(.horizontal, isCollapsed ? 8 : 12).padding(.top, 14)

            if isCollapsed { collapseToggleButton }

            VStack(spacing: 4) {
                ForEach(LunaTab.allCases) { tab in
                    let isSelected = (selectedTab == tab), badgeCount = (tab == .board) ? boardBadgeCount : 0
                    Button { LunaHaptics.selection(); withAnimation(LunaMotion.snappy) { selectedTab = tab } } label: {
                        HStack(spacing: 10) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage).font(.body.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).frame(width: 22)
                                if isCollapsed && badgeCount > 0 { Circle().fill(LunaColors.warning).frame(width: 7, height: 7).offset(x: 3, y: -2) }
                            }
                            if !isCollapsed {
                                Text(tab.title).font(.footnote.weight(isSelected ? .semibold : .medium)).foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                Spacer()
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.warning, in: Capsule())
                                } else { Text(shortcutLabel(for: tab)).font(.system(.caption2, design: .rounded).weight(.medium)).foregroundStyle(LunaColors.tertiaryText) }
                            }
                        }
                        .padding(.horizontal, isCollapsed ? 10 : 11).padding(.vertical, 9).frame(maxWidth: isCollapsed ? nil : .infinity)
                        .background(isSelected ? LunaColors.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tab.title)
                }
            }.padding(.horizontal, 8)

            Spacer()

            VStack(spacing: 6) {
                #if !os(macOS)
                Button(action: onOpenPairAction) {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent).frame(width: 20)
                        if !isCollapsed {
                            Text("扫码连接电脑").font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                            Spacer()
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 8).background(LunaColors.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                #endif

                LunaNotificationSidebarRow(isCollapsed: isCollapsed) {
                    LunaHaptics.selection()
                    AppRouter.shared.openNotificationCenter()
                }

                Button(action: onOpenSettings) {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.secondaryText).frame(width: 20)
                        if !isCollapsed { Text("设置").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText); Spacer(); Text("⌘,").font(.system(.caption2, design: .rounded).weight(.medium)).foregroundStyle(LunaColors.tertiaryText) }
                    }.padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.horizontal, 8).padding(.bottom, isCollapsed ? 14 : 6)

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 3) {
                    Text("快捷键").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                    Text("⌘1/2/3 切换 · ⌘4 通知 · ⌘, 设置").font(.caption).foregroundStyle(LunaColors.secondaryText)
                }.padding(.horizontal, 12).padding(.bottom, 14)
            }
        }
        .frame(width: isCollapsed ? 64 : 216).frame(maxHeight: .infinity)
        .background(LunaColors.secondaryBackground.opacity(0.65)).animation(LunaMotion.snappy, value: isCollapsed)
    }

    private var collapseToggleButton: some View {
        Button { LunaHaptics.selection(); withAnimation(LunaMotion.snappy) { isCollapsed.toggle() } } label: {
            Image(systemName: isCollapsed ? "sidebar.left" : "chevron.left.to.line").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                .frame(width: 26, height: 26).background(LunaColors.surfaceElevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }.buttonStyle(.plain).accessibilityLabel(isCollapsed ? "展开侧边栏" : "收起侧边栏")
    }
}

private struct LunaFullWidthTabBar: View {
    @Binding var selectedTab: LunaTab; let boardBadgeCount: Int
    @Namespace private var tabIndicatorNamespace

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(LunaColors.separator).frame(height: 0.5)
            HStack(spacing: 4) {
                ForEach(LunaTab.allCases) { tab in
                    let isSelected = (selectedTab == tab), badgeCount = (tab == .board) ? boardBadgeCount : 0
                    Button { guard selectedTab != tab else { return }; LunaHaptics.light(); withAnimation(LunaMotion.snappy) { selectedTab = tab } } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                if isSelected { Capsule().fill(LunaColors.accent).frame(width: 24, height: 2).matchedGeometryEffect(id: "lunaTabTopIndicator", in: tabIndicatorNamespace) }
                                else { Color.clear.frame(width: 24, height: 2) }
                            }.padding(.top, 2)
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage).font(.title3.weight(isSelected ? .semibold : .regular))
                                    .symbolRenderingMode(.hierarchical).foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).frame(height: 24)
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1.5).background(LunaColors.warning, in: Capsule()).offset(x: 13, y: -5)
                                }
                            }
                            Text(tab.title).font(.caption.weight(isSelected ? .semibold : .medium)).foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
                        }.frame(maxWidth: .infinity).frame(height: 56).contentShape(Rectangle())
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).accessibilityLabel(tab.title).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.padding(.horizontal, 8).padding(.top, 2).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity).background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
    }
}

#if os(macOS)
private struct LunaMacMenuBarLabelView: View {
    private var maus = LunaMausBotStore.shared
    private var notificationCenter = LunaNotificationCenterStore.shared

    private var badgeColor: Color? {
        if maus.isConfigured && !maus.isConnected {
            return LunaColors.danger
        }
        if notificationCenter.unreadCount > 0 {
            return LunaColors.warning
        }
        return nil
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "moon.stars")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 15, weight: .medium))
            if let badgeColor {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 5, height: 5)
                    .offset(x: 2, y: -1)
            }
        }
        .accessibilityLabel("Luna Agent")
    }
}

private struct LunaMacMenuBarContentView: View {
    let store: LunaStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    private var endpointRouter = LunaEndpointRouter.shared

    private var statusColor: Color {
        if !maus.isConfigured { return LunaColors.tertiaryText }
        if maus.isConnected { return LunaColors.success }
        if maus.isReconnecting { return LunaColors.warning }
        return LunaColors.danger
    }

    private var statusTitle: String {
        if !maus.isConfigured { return "尚未配对" }
        if maus.isConnected { return "在线 · \(endpointRouter.activeChannelBadgeText)" }
        if maus.isReconnecting { return "正在重新连上…" }
        return "已断开 · 点此重连"
    }

    private func ensureMainWindowVisible() {
        let mainWindows = NSApp.windows.filter { window in
            guard window.canBecomeMain, !(window is NSPanel) else { return false }
            let id = window.identifier?.rawValue ?? ""
            if id.contains("Settings") { return false }
            return true
        }
        if let visible = mainWindows.first(where: { $0.isVisible && !$0.isMiniaturized }) {
            visible.makeKeyAndOrderFront(nil)
        } else if let minimized = mainWindows.first(where: { $0.isMiniaturized }) {
            minimized.deminiaturize(nil)
            minimized.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some View {
        let count = maus.workingSubBotsCount
        VStack(alignment: .leading, spacing: 10) {
            // 顶部状态行（红/黄灯点击直接重连）
            Button {
                if !maus.isConnected {
                    Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(statusTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Spacer()
                    if count > 0 {
                        Text("\(count) 个任务在忙")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.warning)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(LunaColors.warning.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(LunaColors.surfaceElevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 精简主操作（配对入口已收口至设置）
            VStack(spacing: 4) {
                menuBarPrimaryRow(icon: "bubble.left.and.bubble.right.fill", title: "打开主窗口", shortcut: "⌘1") {
                    ensureMainWindowVisible()
                    dismiss()
                }
                menuBarPrimaryRow(icon: "bolt.fill", title: "快速问一句", shortcut: "⌘N") {
                    ensureMainWindowVisible()
                    AppRouter.shared.openNewConversationOrTask(store: store)
                    dismiss()
                }
            }

            Divider()

            VStack(spacing: 2) {
                menuBarSecondaryRow(title: "设置…", shortcut: "⌘,") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                    dismiss()
                }
                menuBarSecondaryRow(title: "退出 Luna Agent", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    private func menuBarPrimaryRow(icon: String, title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(LunaColors.accent)
                    .frame(width: 22)
                Text(title)
                    .font(LunaTypography.sidebarItem(isSelected: false))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text(shortcut)
                    .font(LunaTypography.microMono)
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(LunaColors.surfacePrimary.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .lunaMacHover(cornerRadius: 9)
        }
        .buttonStyle(.plain)
    }

    private func menuBarSecondaryRow(title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(LunaTypography.metaMedium)
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
                Text(shortcut)
                    .font(LunaTypography.microMono)
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .lunaMacHover(cornerRadius: 7)
        }
        .buttonStyle(.plain)
    }
}
#endif

private struct LunaHideRootTabBarModifier: ViewModifier {
    let hidden: Bool; @State private var token = UUID()
    func body(content: Content) -> some View {
        content.onAppear { if hidden { AppRouter.shared.pushHideRootTabBar(token) } }.onDisappear { AppRouter.shared.popHideRootTabBar(token) }
    }
}

extension View { func lunaHideRootTabBar(_ hidden: Bool = true) -> some View { modifier(LunaHideRootTabBarModifier(hidden: hidden)) } }
