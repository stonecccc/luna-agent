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
                    Button("Luna 助理") { store.selectedTab = .inbox }.keyboardShortcut("1", modifiers: .command)
                    Button("任务看板") { store.selectedTab = .board }.keyboardShortcut("2", modifiers: .command)
                    Button("工作台") { store.selectedTab = .results }.keyboardShortcut("3", modifiers: .command)
                    Button("通知中心") { AppRouter.shared.toggleNotificationCenter() }.keyboardShortcut(
                        "4",
                        modifiers: .command
                    )
                    Divider()
                    Button("快速跳转…") { AppRouter.shared.showQuickSwitcher.toggle() }.keyboardShortcut(
                        "k",
                        modifiers: .command
                    )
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
                    Button("Luna 助理") { store.selectedTab = .inbox }.keyboardShortcut("2", modifiers: .command)
                    Button("看板") { store.selectedTab = .board }.keyboardShortcut("3", modifiers: .command)
                    Button("通知中心") { AppRouter.shared.toggleNotificationCenter() }.keyboardShortcut(
                        "4",
                        modifiers: .command
                    )
                    Divider()
                    Button("打开设置…") { AppRouter.shared.showGlobalSettingsSheet = true }.keyboardShortcut(
                        ",",
                        modifiers: .command
                    )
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
    private func bindNotificationQuickActions() {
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
        LunaNotificationManager.shared.onOpenTaskNotification = { [store] botId, threadId, isPrimary in
            AppRouter.shared.openTaskRoute(
                botId: botId,
                threadId: threadId.isEmpty ? nil : threadId,
                isPrimary: isPrimary,
                store: store
            )
        }
    }

    #if os(macOS)
        @MainActor
        private func bootMacStandaloneEngineIfNeeded() async {
            // Phase 2 脱沙盒独立版：原位零损接管本机 ~/.openmausbot 或使用内置静态 Node 24 启动 A/B 槽位，
            // 执行 6 项启动健康探针并在异常时 3 秒内自动回滚。
            guard !LunaStandaloneZoneLayout.isRunningInAppSandbox() else { return }
            let engineState = await LunaEngineSupervisor.shared.bootOrTakeOver()
            guard engineState.isHealthyRunning, let localURL = engineState.activeLocalBaseURL else { return }
            let maus = LunaMausBotStore.shared
            maus.reloadConfigFromPersistence()
            if !maus.isConfigured, !AppConfigStore.shared.isMausBotConfigured {
                let bannerText = if case .observingExternal(_, _, true) = engineState {
                    "已原位接管本机原有助手与聊天记录"
                } else if case .runningManaged(_, _, .inPlaceLegacy, _, _) = engineState {
                    "已原位接管本机原有助手与聊天记录"
                } else {
                    "本机助手已就绪"
                }
                AppConfigStore.shared.updateAPI({ api in
                    api.mausBotURL = localURL
                }, message: bannerText)
                maus.applyConfig(baseURL: localURL, token: nil)
                LunaOnboardingState.shared.hasCompleted = true
            }
            // 本机引擎启动就绪后主动拉起/恢复公网中转出站隧道，解决冷启动时序竞态并提前为新用户备好跨网通道
            LunaEndpointRouter.shared.ensureMacRelayTunnelAfterLocalEngineReady(localBaseURL: localURL)
        }
    #endif

    @MainActor
    private func performColdStart() async {
        // P1 零竞态自举：首包发出前同步预载 TLS 直连指纹
        LunaEndpointRouter.shared.syncTLSPinsFromConfig()

        let envCfg = AppConfigStore.shared.config
        if envCfg.api.isConfigured { store.applyImportedConfigFile(envCfg, triggerInitialSync: false) }

        bindNotificationQuickActions()
        AppRouter.shared.bind(store: store)
        #if os(macOS)
            LunaMacQuickDispatchController.shared.registerGlobalHotKeyIfNeeded()
        #endif
        LunaAppShortcutsProvider.updateAppShortcutParameters()

        LunaEndpointRouter.shared.startMonitoringIfNeeded()
        LunaClientDiagnosticsBridge.shared.startIfEnabled()
        LunaICloudSyncService.shared.startIfNeeded(store: store)
        LunaMeshStore.shared.startIfNeeded()
        Task(priority: .utility) { @MainActor in
            await LunaMeshStore.shared.refreshAllNodes()
        }
        #if os(macOS)
            await bootMacStandaloneEngineIfNeeded()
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
        LunaSystemLiveActivityCoordinator.shared
            .reconcileOnLaunch(hasActiveTasks: !LunaMausBotStore.shared.trackedActiveTasks.isEmpty)
        AppRouter.shared.consumePendingHandoffIfReady(store: store)
        AppRouter.shared.restorePendingDraftIfReady(store: store)
    }
}
