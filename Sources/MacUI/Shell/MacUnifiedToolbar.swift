#if os(macOS)
import SwiftUI

// MARK: - 全站统一纯原生 Toolbar 控件（零灰圆盘、零厚边框胶囊、零 44pt 越界）

/// 异常警示灯：网络正常时在顶栏完全隐身（由侧边栏左下角静默承接），仅黄/红异常时浮现
struct MacNetworkAlertToolbarButton: View {
    private var maus = LunaMausBotStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    @State private var showPopover = false

    private var presentation: LunaNetworkTrafficLightPresentation {
        let routeKind: LunaNetworkTrafficRouteKind = {
            guard maus.isConfigured else { return .disconnected }
            switch endpointRouter.resolvedActiveEndpointKind {
            case .lan, .bonjour: return .lanDirect
            case .ipv6Direct: return .ipv6Direct
            case .tailnet, .tunnel, .publicEndpoint: return .publicRelay
            }
        }()
        return LunaNetworkTrafficLightPresentation.evaluate(
            LunaNetworkTrafficLightInput(
                isConfigured: maus.isConfigured,
                isAuthExpired: maus.isAuthExpiredError,
                hasNetworkPath: endpointRouter.hasNetworkPath,
                isNoNetworkGraceExpired: endpointRouter.isNoNetworkGraceExpired,
                isConnected: maus.isConnected,
                isSSEConnected: maus.isSSEConnected,
                isWithinDisconnectGracePeriod: maus.isWithinDisconnectGracePeriod,
                isReconnecting: maus.isReconnecting,
                isProbingOrSwitchingRoute: endpointRouter.isProbingRoutes || endpointRouter.isActivelyRecoveringRoute,
                isServerBusy: maus.isServerBusy,
                consecutiveFailures: maus.consecutiveFailures,
                hasActiveSSETask: maus.sseTask != nil,
                routeKind: routeKind,
                lastLatencyMs: maus.lastLatencyMs
            )
        )
    }

    var body: some View {
        let state = presentation
        if state.tone != .green {
            Button {
                showPopover.toggle()
            } label: {
                Image(systemName: state.tone == .red ? "wifi.exclamationmark" : "wifi")
                    .foregroundStyle(state.tone == .red ? MacNativeColors.systemRed : MacNativeColors.systemOrange)
            }
            .help(state.accessibilityLabel)
            .accessibilityLabel(state.accessibilityLabel)
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                MacConnectionStatusPopover(isPresented: $showPopover)
            }
        }
    }
}

/// 纯原生通知铃铛按钮（无灰圆盘、无描边，使用 palette 精准着色角标）
struct MacNativeBellToolbarButton: View {
    private var center = LunaNotificationCenterStore.shared
    @Bindable private var router = AppRouter.shared

    var body: some View {
        let badge = center.badgeSummary
        let hasBadge = badge.actionableCount > 0 || badge.hasUnreadDeliverable
        let badgeColor: Color = {
            if badge.hasAlert { return MacNativeColors.systemRed }
            if badge.actionableCount > 0 { return MacNativeColors.systemOrange }
            return Color.accentColor
        }()

        Button {
            router.toggleNotificationCenter()
        } label: {
            if hasBadge {
                Image(systemName: "bell.badge")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(badgeColor, MacNativeColors.label)
            } else {
                Image(systemName: "bell")
            }
        }
        .help(badge.actionableCount > 0 ? "通知中心（\(badge.actionableCount) 项待处理）" : "通知中心 (⌘4)")
        .accessibilityLabel("通知中心")
        .popover(
            isPresented: Binding(
                get: { router.showNotificationCenter },
                set: { router.showNotificationCenter = $0 }
            ),
            arrowEdge: .bottom
        ) {
            LunaNotificationCenterView(initialFilter: router.notificationInitialFilter)
                .frame(width: 380, height: 520)
        }
    }
}

/// 侧边栏左下角与顶栏警示灯共用的极简连接状态 Popover
struct MacConnectionStatusPopover: View {
    @Binding var isPresented: Bool
    @Environment(LunaStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    private var maus = LunaMausBotStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    @State private var isReconnecting = false

    private var statusColor: Color {
        if !maus.isConfigured { return MacNativeColors.tertiaryLabel }
        if maus.isConnected { return MacNativeColors.systemGreen }
        if maus.isReconnecting || isReconnecting { return MacNativeColors.systemOrange }
        return MacNativeColors.systemRed
    }

    private var statusHeadline: String {
        if !maus.isConfigured { return "尚未连接电脑" }
        if maus.isConnected { return "连接正常" }
        if maus.isReconnecting || isReconnecting { return "正在重新连接…" }
        return "暂时断开连接"
    }

    private var routeSummary: String {
        guard maus.isConfigured else { return "前往设置粘贴连接密钥或显示本机配对码" }
        if maus.isConnected {
            let latency = maus.lastLatencyMs.map { " · \($0)ms" } ?? ""
            return "当前线路：\(endpointRouter.activeChannelBadgeText)\(latency)"
        }
        return maus.lastError ?? "可点击下方按钮立即尝试重新连接"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusHeadline)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Spacer()
                if maus.isConnected, !maus.bots.isEmpty {
                    Text("\(maus.bots.count) 位助手在线")
                        .font(MacTypography.metadata.monospacedDigit())
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }

            Text(routeSummary)
                .font(.system(size: 12))
                .foregroundStyle(MacNativeColors.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack(spacing: 8) {
                Button {
                    guard !isReconnecting else { return }
                    isReconnecting = true
                    Task {
                        await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
                        isReconnecting = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isReconnecting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isReconnecting ? "重连中…" : "立即重连")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isReconnecting)

                Button("连接设置…") {
                    isPresented = false
                    openSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
        }
        .padding(14)
        .frame(width: 290)
    }
}
#endif
