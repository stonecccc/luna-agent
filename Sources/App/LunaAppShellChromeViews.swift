import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - 独立顶部横幅层（隔离通知/同步状态重绘，避免刷新整个 3-Tab 树）

struct LunaRootTopBannersOverlay: View {
    private var syncService = LunaRemoteConfigSyncService.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var notificationManager = LunaNotificationManager.shared

    var body: some View {
        VStack(spacing: 6) {
            LunaTaskCompletionBannerView(
                manager: notificationManager,
                onPrimaryAction: { item in
                    if item.outcome == .needsInput {
                        AppRouter.shared.openPendingWidget(
                            botId: item.botId,
                            threadId: item.threadId,
                            widgetMessageId: nil,
                            isPrimary: item.isPrimary
                        )
                    } else {
                        AppRouter.shared.openTaskRoute(
                            botId: item.botId,
                            threadId: item.threadId,
                            isPrimary: item.isPrimary
                        )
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

// MARK: - iPad + macOS 自适应侧边栏 & 紧凑屏通栏底栏

struct LunaAdaptiveSidebarView: View {
    @Binding var selectedTab: LunaTab; @Binding var isCollapsed: Bool
    let boardBadgeCount: Int; let isConnected: Bool; let primaryBotName: String?; let onOpenPairAction,
                                                                                      onOpenSettings: () -> Void

    private func shortcutLabel(for tab: LunaTab)
        -> String { switch tab { case .results: "⌘1"; case .inbox: "⌘2"; case .board: "⌘3" } }

    var body: some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image("LunaBrandIcon").resizable().scaledToFit().frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).shadow(
                        color: .black.opacity(0.18),
                        radius: 4,
                        y: 2
                    )
                if !isCollapsed {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Luna Agent").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        HStack(spacing: 5) {
                            Circle().fill(isConnected ? LunaColors.success : LunaColors.tertiaryText).frame(
                                width: 6,
                                height: 6
                            )
                            Text(isConnected ? (primaryBotName ?? "已连接") : "未连接").font(.caption)
                                .foregroundStyle(LunaColors.secondaryText).lineLimit(1)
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
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                    .font(.body.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                                    .frame(width: 22)
                                if isCollapsed, badgeCount > 0 { Circle().fill(LunaColors.warning).frame(
                                    width: 7,
                                    height: 7
                                ).offset(x: 3, y: -2) }
                            }
                            if !isCollapsed {
                                Text(tab.title).font(.footnote.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                Spacer()
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                        .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2).background(
                                            LunaColors.warning,
                                            in: Capsule()
                                        )
                                } else {
                                    Text(shortcutLabel(for: tab))
                                        .font(.system(.caption2, design: .rounded).weight(.medium))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                }
                            }
                        }
                        .padding(.horizontal, isCollapsed ? 10 : 11).padding(.vertical, 9)
                        .frame(maxWidth: isCollapsed ? nil : .infinity)
                        .background(
                            isSelected ? LunaColors.accent.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        ).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tab.title)
                }
            }.padding(.horizontal, 8)

            Spacer()

            VStack(spacing: 6) {
                #if !os(macOS)
                    Button(action: onOpenPairAction) {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode").font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.accent).frame(width: 20)
                            if !isCollapsed {
                                Text("扫码连接电脑").font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                                Spacer()
                            }
                        }.padding(.horizontal, 10).padding(.vertical, 8).background(
                            LunaColors.accent.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        ).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                #endif

                LunaNotificationSidebarRow(isCollapsed: isCollapsed) {
                    LunaHaptics.selection()
                    AppRouter.shared.openNotificationCenter()
                }

                Button(action: onOpenSettings) {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape").font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText).frame(width: 20)
                        if !isCollapsed {
                            Text("设置").font(.caption.weight(.medium))
                                .foregroundStyle(LunaColors.secondaryText); Spacer(); Text("⌘,").font(.system(
                                    .caption2,
                                    design: .rounded
                                ).weight(.medium)).foregroundStyle(LunaColors.tertiaryText)
                        }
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
            Image(systemName: isCollapsed ? "sidebar.left" : "chevron.left.to.line").font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.secondaryText)
                .frame(width: 26, height: 26).background(
                    LunaColors.surfaceElevated.opacity(0.8),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }.buttonStyle(.plain).accessibilityLabel(isCollapsed ? "展开侧边栏" : "收起侧边栏")
    }
}

struct LunaFullWidthTabBar: View {
    @Binding var selectedTab: LunaTab; let boardBadgeCount: Int
    @Namespace private var tabIndicatorNamespace

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(LunaColors.separator).frame(height: 0.5)
            HStack(spacing: 4) {
                ForEach(LunaTab.allCases) { tab in
                    let isSelected = (selectedTab == tab), badgeCount = (tab == .board) ? boardBadgeCount : 0
                    Button {
                        guard selectedTab != tab
                        else { return }; LunaHaptics.light(); withAnimation(LunaMotion.snappy) { selectedTab = tab }
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                if isSelected {
                                    Capsule().fill(LunaColors.accent).frame(width: 24, height: 2).matchedGeometryEffect(
                                        id: "lunaTabTopIndicator",
                                        in: tabIndicatorNamespace
                                    )
                                } else { Color.clear.frame(width: 24, height: 2) }
                            }.padding(.top, 2)
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                    .font(.title3.weight(isSelected ? .semibold : .regular))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                                    .frame(height: 24)
                                if badgeCount > 0 {
                                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                        .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1.5).background(
                                            LunaColors.warning,
                                            in: Capsule()
                                        ).offset(x: 13, y: -5)
                                }
                            }
                            Text(tab.title).font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText).lineLimit(1)
                        }.frame(maxWidth: .infinity).frame(height: 56).contentShape(Rectangle())
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.96)).accessibilityLabel(tab.title)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.padding(.horizontal, 8).padding(.top, 2).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity).background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
    }
}

#if os(macOS)
    struct LunaMacMenuBarLabelView: View {
        private var maus = LunaMausBotStore.shared
        private var notificationCenter = LunaNotificationCenterStore.shared

        private var badgeColor: Color? {
            if maus.isConfigured, !maus.isConnected {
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

    struct LunaMacMenuBarContentView: View {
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
                    .background(
                        LunaColors.surfaceElevated.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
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

        private func menuBarPrimaryRow(
            icon: String,
            title: String,
            shortcut: String,
            action: @escaping () -> Void
        ) -> some View {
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
                .background(
                    LunaColors.surfacePrimary.opacity(0.75),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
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
        content.onAppear { if hidden { AppRouter.shared.pushHideRootTabBar(token) } }
            .onDisappear { AppRouter.shared.popHideRootTabBar(token) }
    }
}

extension View {
    func lunaHideRootTabBar(_ hidden: Bool = true) -> some View { modifier(LunaHideRootTabBarModifier(hidden: hidden))
    }
}
