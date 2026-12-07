import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct PiLinkPhoneApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(LunaAppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = LunaStore()
    @State private var didRunColdStart = false

    var body: some Scene {
        WindowGroup {
            LunaRootTabView()
                .environmentObject(store)
                .lunaAdaptiveEnvironment()
                #if os(macOS)
                .frame(minWidth: 900, minHeight: 600)
                #endif
                .task {
                    guard !didRunColdStart else { return }
                    didRunColdStart = true
                    await performColdStart()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background { LunaMausBotStore.shared.stopEventStream() }
                    else if newPhase == .active, didRunColdStart { Task { await AppSyncCoordinator.shared.syncAll(trigger: .foreground, store: store) } }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1200, height: 800)
        #endif
        .commands {
            CommandMenu("导航") {
                Button("工作台") { store.selectedTab = .results }.keyboardShortcut("1", modifiers: .command)
                Button("智能助理") { store.selectedTab = .inbox }.keyboardShortcut("2", modifiers: .command)
                Button("看板") { store.selectedTab = .board }.keyboardShortcut("3", modifiers: .command)
                Divider()
                #if os(macOS)
                Button("手机扫码配对…") { AppRouter.shared.showMacPairQRSheet = true }.keyboardShortcut("p", modifiers: [.command, .shift])
                #endif
                Button("打开设置…") { AppRouter.shared.showGlobalSettingsSheet = true }.keyboardShortcut(",", modifiers: .command)
            }
        }
    }

    @MainActor
    private func performColdStart() async {
        let envCfg = AppConfigStore.shared.config
        if envCfg.api.isConfigured { store.applyImportedConfigFile(envCfg) }

        LunaNotificationManager.shared.onErrorQuickAction = { action, kind, targetId, title, body in
            let isFix = (action == "fix")
            let instruction = isFix
                ? "用户在手表/通知里点击了「一键修复」。请立即排查并直接修复这个问题，验证通过后汇报结果。"
                : "用户在手表/通知里点击了「探明原因」。请先查明根本原因和影响范围，给出大白话结论与修复方案，暂不改动生产环境。"
            let prompt = "\(instruction)\n来源：\(kind)\n标识：\(targetId.isEmpty ? "无" : targetId)\n标题：\(title)\n详情：\(body)"
            let maus = LunaMausBotStore.shared
            guard let primary = maus.primaryBot else { return "尚未连接 MausBot，请先在手机端完成配置" }
            let sent = await maus.sendMessage(to: primary, threadId: nil, text: prompt)
            return sent ? (isFix ? "已派给 \(primary.name) 立即修复" : "已派给 \(primary.name) 探明原因") : "发送失败，请检查 MausBot 连接"
        }
        AppRouter.shared.bind(store: store)
        LunaNotificationManager.shared.onOpenTaskNotification = { [store] botId, threadId, isPrimary in
            AppRouter.shared.openTaskRoute(botId: botId, threadId: threadId.isEmpty ? nil : threadId, isPrimary: isPrimary, store: store)
        }

        LunaOnboardingState.shared.evaluateAutoPresent(store: store)
        // 延后非关键 WatchSession 激活，让首帧与主会话连接零阻塞
        Task(priority: .utility) { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            LunaWatchDiaryManager.shared.activateWatchSession()
        }
        await AppSyncCoordinator.shared.syncAll(trigger: .coldStart, store: store)
    }
}

// MARK: - 独立顶部横幅层（隔离通知/同步状态重绘，避免刷新整个 3-Tab 树）

private struct LunaRootTopBannersOverlay: View {
    private var syncService = LunaRemoteConfigSyncService.shared
    @ObservedObject private var notificationManager = LunaNotificationManager.shared

    var body: some View {
        VStack(spacing: 6) {
            LunaTaskCompletionBannerView(manager: notificationManager) { item in
                AppRouter.shared.openTaskRoute(botId: item.botId, threadId: item.threadId, isPrimary: item.isPrimary)
            }
            LunaConfigSyncBanner(syncService: syncService)
        }
        .animation(.easeInOut(duration: 0.25), value: syncService.bannerMessage)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: notificationManager.activeCompletionBanner)
    }
}

// MARK: - 三端统一根导航壳（iPad .regular / macOS 共享侧边栏，iPhone / 分屏自动回退底部 TabBar）

struct LunaRootTabView: View {
    @EnvironmentObject private var store: LunaStore
    @Environment(\.lunaLayoutClass) private var layoutClass
    @Bindable private var announcementCenter = LunaAnnouncementCenter.shared
    @Bindable private var onboarding = LunaOnboardingState.shared
    private var maus = LunaMausBotStore.shared, router = AppRouter.shared
    @Bindable private var visualPresenter = LunaVisualFullScreenPresenter.shared
    @Bindable private var inAppBrowser = LunaInAppBrowserPresenter.shared
    @Bindable private var markdownReader = LunaMarkdownReaderPresenter.shared
    private var hapticHub = LunaHapticHub.shared
    @State private var showRootQRScanner = false; @State private var isKeyboardVisible = false
    @State private var isSidebarCollapsed = false; @State private var mountedTabs: Set<LunaTab> = [.inbox]

    private var shouldShowBottomTabBar: Bool { !layoutClass.isRegular && !isKeyboardVisible && !router.isCustomTabBarHidden }

    var body: some View {
        Group {
            if layoutClass.isRegular {
                HStack(spacing: 0) {
                    LunaAdaptiveSidebarView(
                        selectedTab: $store.selectedTab, isCollapsed: $isSidebarCollapsed,
                        boardBadgeCount: maus.workingSubBotsCount, isConnected: maus.isConnected, primaryBotName: maus.primaryBot?.name,
                        onOpenPairAction: {
                            #if os(macOS)
                            router.showMacPairQRSheet = true
                            #else
                            showRootQRScanner = true
                            #endif
                        },
                        onOpenSettings: { router.showGlobalSettingsSheet = true }
                    )
                    Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                    rootTabsContent
                }
            } else {
                VStack(spacing: 0) {
                    rootTabsContent
                    if shouldShowBottomTabBar {
                        LunaFullWidthTabBar(selectedTab: $store.selectedTab, boardBadgeCount: maus.workingSubBotsCount)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(10)
                    }
                }
            }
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
        .onAppear { mountedTabs.insert(store.selectedTab) }
        .onChange(of: store.selectedTab) { _, next in mountedTabs.insert(next) }
        #if os(iOS)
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
        .sheet(item: $markdownReader.activeRequest, onDismiss: { isKeyboardVisible = false }) { req in
            LunaMarkdownDocumentReaderSheet(request: req) { markdownReader.dismiss() }
        }
        .sheet(item: $announcementCenter.pendingAnnouncement) { LunaAnnouncementSheet(announcement: $0) { announcementCenter.dismissCurrentAnnouncement() } }
        .fullScreenCover(item: $visualPresenter.activeItem, onDismiss: { isKeyboardVisible = false }) { LunaVisualFullScreenView(item: $0) { visualPresenter.dismiss() } }
        .fullScreenCover(isPresented: $onboarding.isPresented) { LunaOnboardingView(store: store, onOpenQRScanner: nil, onFinish: { onboarding.markCompleted() }) }
        .sheet(isPresented: Binding(get: { router.showMacPairQRSheet }, set: { router.showMacPairQRSheet = $0 })) { LunaPairQRCodeSheet() }
        .sheet(isPresented: Binding(get: { router.showGlobalSettingsSheet }, set: { router.showGlobalSettingsSheet = $0 })) {
            LunaSettingsView().environmentObject(store).lunaAdaptiveSheetFrame(minWidth: 540, minHeight: 580)
        }
        .sheet(isPresented: $showRootQRScanner) {
            NavigationStack {
                QRScanView(found: { raw in showRootQRScanner = false; Task { _ = await store.applyUnifiedPairQRCode(raw) } }, manual: { showRootQRScanner = false })
                    .navigationTitle("扫描电脑端配对码").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showRootQRScanner = false } } }
            }
        }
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
                        Text("Luna Agent").font(.system(size: 14, weight: .semibold)).foregroundStyle(LunaColors.primaryText)
                        HStack(spacing: 5) {
                            Circle().fill(isConnected ? LunaColors.success : LunaColors.tertiaryText).frame(width: 6, height: 6)
                            Text(isConnected ? (primaryBotName ?? "已连接") : "未连接").font(.system(size: 11)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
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
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage).font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).frame(width: 22)
                                if isCollapsed && badgeCount > 0 { Circle().fill(LunaColors.warning).frame(width: 7, height: 7).offset(x: 3, y: -2) }
                            }
                            if !isCollapsed {
                                Text(tab.title).font(.system(size: 13.5, weight: isSelected ? .semibold : .medium)).foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                Spacer()
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.warning, in: Capsule())
                                } else { Text(shortcutLabel(for: tab)).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(LunaColors.tertiaryText) }
                            }
                        }
                        .padding(.horizontal, isCollapsed ? 10 : 11).padding(.vertical, 9).frame(maxWidth: isCollapsed ? nil : .infinity)
                        .background(isSelected ? LunaColors.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tab.title)
                }
            }.padding(.horizontal, 8)

            Spacer()

            VStack(spacing: 6) {
                Button(action: onOpenPairAction) {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode").font(.system(size: 14, weight: .semibold)).foregroundStyle(LunaColors.accent).frame(width: 20)
                        if !isCollapsed {
                            #if os(macOS)
                            Text("手机扫码连接").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LunaColors.primaryText)
                            #else
                            Text("扫码连接电脑").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LunaColors.primaryText)
                            #endif
                            Spacer()
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 8).background(LunaColors.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain)

                Button(action: onOpenSettings) {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).foregroundStyle(LunaColors.secondaryText).frame(width: 20)
                        if !isCollapsed { Text("设置").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LunaColors.secondaryText); Spacer(); Text("⌘,").font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(LunaColors.tertiaryText) }
                    }.padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.horizontal, 8).padding(.bottom, isCollapsed ? 14 : 6)

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 3) {
                    Text("快捷键").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                    Text("⌘1/2/3 切换 · ⌘, 设置").font(.system(size: 11)).foregroundStyle(LunaColors.secondaryText)
                }.padding(.horizontal, 12).padding(.bottom, 14)
            }
        }
        .frame(width: isCollapsed ? 64 : 216).frame(maxHeight: .infinity)
        .background(LunaColors.secondaryBackground.opacity(0.65)).animation(LunaMotion.snappy, value: isCollapsed)
    }

    private var collapseToggleButton: some View {
        Button { LunaHaptics.selection(); withAnimation(LunaMotion.snappy) { isCollapsed.toggle() } } label: {
            Image(systemName: isCollapsed ? "sidebar.left" : "chevron.left.to.line").font(.system(size: 12, weight: .semibold)).foregroundStyle(LunaColors.secondaryText)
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
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage).font(.system(size: 20, weight: isSelected ? .semibold : .regular))
                                    .symbolRenderingMode(.hierarchical).foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).frame(height: 24)
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1.5).background(LunaColors.warning, in: Capsule()).offset(x: 13, y: -5)
                                }
                            }
                            Text(tab.title).font(.system(size: 11, weight: isSelected ? .semibold : .medium)).foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
                        }.frame(maxWidth: .infinity).frame(height: 56).contentShape(Rectangle())
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).accessibilityLabel(tab.title).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.padding(.horizontal, 8).padding(.top, 2).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity).background(LunaColors.glassSurface, ignoresSafeAreaEdges: .bottom).background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
    }
}

private struct LunaHideRootTabBarModifier: ViewModifier {
    let hidden: Bool; @State private var token = UUID()
    func body(content: Content) -> some View {
        content.onAppear { if hidden { AppRouter.shared.pushHideRootTabBar(token) } }.onDisappear { AppRouter.shared.popHideRootTabBar(token) }
    }
}

extension View { func lunaHideRootTabBar(_ hidden: Bool = true) -> some View { modifier(LunaHideRootTabBarModifier(hidden: hidden)) } }
