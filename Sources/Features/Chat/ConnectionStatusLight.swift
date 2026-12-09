import SwiftUI

// MARK: - 唯一网络红黄绿状态灯求值器（iOS / iPadOS / macOS 全端共用单一真值）

@MainActor
enum LunaNetworkTrafficLightEvaluator {
    static func mappedRouteKind(
        maus: LunaMausBotStore = .shared,
        endpointRouter: LunaEndpointRouter = .shared
    ) -> LunaNetworkTrafficRouteKind {
        guard maus.isConfigured else { return .disconnected }
        switch endpointRouter.resolvedActiveEndpointKind {
        case .lan, .bonjour:
            return .lanDirect
        case .ipv6Direct:
            return .ipv6Direct
        case .tailnet, .tunnel, .publicEndpoint:
            return .publicRelay
        }
    }

    static func currentPresentation(
        maus: LunaMausBotStore = .shared,
        endpointRouter: LunaEndpointRouter = .shared,
        isManualReconnecting: Bool = false
    ) -> LunaNetworkTrafficLightPresentation {
        LunaNetworkTrafficLightPresentation.evaluate(
            LunaNetworkTrafficLightInput(
                isConfigured: maus.isConfigured,
                isAuthExpired: maus.isAuthExpiredError,
                hasNetworkPath: endpointRouter.hasNetworkPath,
                isNoNetworkGraceExpired: endpointRouter.isNoNetworkGraceExpired,
                isConnected: maus.isConnected,
                isSSEConnected: maus.isSSEConnected,
                isWithinDisconnectGracePeriod: maus.isWithinDisconnectGracePeriod,
                isReconnecting: maus.isReconnecting || isManualReconnecting,
                isProbingOrSwitchingRoute: endpointRouter.isProbingRoutes || endpointRouter.isActivelyRecoveringRoute,
                isServerBusy: maus.isServerBusy,
                consecutiveFailures: maus.consecutiveFailures,
                hasActiveSSETask: maus.sseTask != nil,
                routeKind: mappedRouteKind(maus: maus, endpointRouter: endpointRouter),
                lastLatencyMs: maus.lastLatencyMs
            )
        )
    }

    static func toneColor(for tone: LunaNetworkTrafficLightTone) -> Color {
        switch tone {
        case .green: return LunaColors.success
        case .yellow: return LunaColors.warning
        case .red: return LunaColors.danger
        }
    }
}

// MARK: - 唯一共享红黄绿灯芯（统一圆点尺寸、发光阴影与呼吸动效）

struct LunaTrafficLightOrb: View {
    enum Size {
        case regular
        case mini

        var coreDiameter: CGFloat {
            switch self {
            case .regular: return 9
            case .mini: return 7
            }
        }

        var haloRestDiameter: CGFloat {
            switch self {
            case .regular: return 14
            case .mini: return 11
            }
        }

        var haloPulseDiameter: CGFloat {
            switch self {
            case .regular: return 18
            case .mini: return 14
            }
        }
    }

    let tone: LunaNetworkTrafficLightTone
    let shouldPulse: Bool
    var size: Size = .regular

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing = false

    private var toneColor: Color {
        LunaNetworkTrafficLightEvaluator.toneColor(for: tone)
    }

    var body: some View {
        let haloSize = (shouldPulse && isBreathing) ? size.haloPulseDiameter : size.haloRestDiameter
        ZStack {
            Circle()
                .fill(toneColor.opacity(shouldPulse && isBreathing ? 0.30 : 0.16))
                .frame(width: haloSize, height: haloSize)

            Circle()
                .fill(toneColor)
                .frame(width: size.coreDiameter, height: size.coreDiameter)
                .shadow(color: toneColor.opacity(0.45), radius: 2.5)
        }
        .frame(width: size.haloPulseDiameter, height: size.haloPulseDiameter)
        .onAppear { updateBreathingAnimation(shouldPulse: shouldPulse) }
        .onChange(of: shouldPulse) { _, newValue in
            updateBreathingAnimation(shouldPulse: newValue)
        }
    }

    private func updateBreathingAnimation(shouldPulse: Bool) {
        if shouldPulse && !reduceMotion {
            isBreathing = false
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                isBreathing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                isBreathing = false
            }
        }
    }
}

// MARK: - 主会话 / 子机器人会话 / 侧边栏唯一共享红黄绿状态灯按钮

struct LunaNetworkTrafficLightButton: View {
    enum Style {
        /// 自定义顶栏紧凑圆盘形态（30×30pt）
        case compactCircle
        /// 系统原生导航栏 / 工具栏承载形态（避免 iOS 26 玻璃叠玻璃，macOS 贴合工具栏高度）
        case toolbarItem
    }

    var style: Style = .compactCircle
    var onOpenSettings: (() -> Void)? = nil

    private var maus = LunaMausBotStore.shared
    private var endpointRouter = LunaEndpointRouter.shared

    @State private var showStatusPopover = false
    @State private var isManualReconnecting = false

    private var presentation: LunaNetworkTrafficLightPresentation {
        LunaNetworkTrafficLightEvaluator.currentPresentation(
            maus: maus,
            endpointRouter: endpointRouter,
            isManualReconnecting: isManualReconnecting
        )
    }

    private var toneColor: Color {
        LunaNetworkTrafficLightEvaluator.toneColor(for: presentation.tone)
    }

    private var popoverArrowEdge: Edge {
        #if os(macOS)
        return .bottom
        #else
        return .top
        #endif
    }

    var body: some View {
        let state = presentation
        Button {
            LunaHaptics.selection()
            showStatusPopover.toggle()
        } label: {
            buttonLabel(state: state)
        }
        #if os(macOS)
        .buttonStyle(.plain)
        .help(state.accessibilityLabel)
        #else
        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
        #endif
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityHint("点击查看当前网络线路并支持一键重新连接")
        .accessibilityIdentifier("topbar.networkTrafficLight")
        .popover(isPresented: $showStatusPopover, arrowEdge: popoverArrowEdge) {
            LunaNetworkTrafficLightPopoverContent(
                isPresented: $showStatusPopover,
                isManualReconnecting: $isManualReconnecting,
                onOpenSettings: onOpenSettings
            )
            .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder
    private func buttonLabel(state: LunaNetworkTrafficLightPresentation) -> some View {
        switch style {
        case .compactCircle:
            LunaTrafficLightOrb(tone: state.tone, shouldPulse: state.shouldPulse, size: .regular)
                .frame(width: 30, height: 30)
                .background(LunaColors.surfaceElevated, in: Circle())
                .overlay(Circle().strokeBorder(toneColor.opacity(0.32), lineWidth: 0.7))
                #if !os(macOS)
                .frame(minWidth: 34, minHeight: 44)
                #endif
                .contentShape(Rectangle())

        case .toolbarItem:
            #if os(macOS)
            LunaTrafficLightOrb(tone: state.tone, shouldPulse: state.shouldPulse, size: .regular)
                .frame(width: 26, height: 26)
                .background(LunaColors.surfaceElevated.opacity(0.72), in: Circle())
                .overlay(Circle().strokeBorder(toneColor.opacity(0.30), lineWidth: 0.6))
                .contentShape(Circle())
            #else
            if #available(iOS 26.0, *) {
                // iOS 26 原生导航栏自带玻璃圆盘容器，直接承载灯芯避免玻璃叠玻璃
                LunaTrafficLightOrb(tone: state.tone, shouldPulse: state.shouldPulse, size: .regular)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            } else {
                LunaTrafficLightOrb(tone: state.tone, shouldPulse: state.shouldPulse, size: .regular)
                    .frame(width: 30, height: 30)
                    .background(LunaColors.surfaceElevated, in: Circle())
                    .overlay(Circle().strokeBorder(toneColor.opacity(0.32), lineWidth: 0.7))
                    .frame(minWidth: 34, minHeight: 44)
                    .contentShape(Rectangle())
            }
            #endif
        }
    }
}

// MARK: - 唯一共享网络状态弹窗（iOS / iPadOS / macOS 顶栏与侧边栏共用）

struct LunaNetworkTrafficLightPopoverContent: View {
    @Binding var isPresented: Bool
    @Binding var isManualReconnecting: Bool
    var onOpenSettings: (() -> Void)? = nil

    private var maus = LunaMausBotStore.shared
    private var syncCoordinator = AppSyncCoordinator.shared
    private var endpointRouter = LunaEndpointRouter.shared

    private var state: LunaNetworkTrafficLightPresentation {
        LunaNetworkTrafficLightEvaluator.currentPresentation(
            maus: maus,
            endpointRouter: endpointRouter,
            isManualReconnecting: isManualReconnecting
        )
    }

    private var isBusyReconnecting: Bool {
        isManualReconnecting || endpointRouter.isProbingRoutes || endpointRouter.isActivelyRecoveringRoute
    }

    var body: some View {
        let current = state
        let toneColor = LunaNetworkTrafficLightEvaluator.toneColor(for: current.tone)
        let ipv6Diag = endpointRouter.ipv6DiagnosticPresentation(
            isOnline: current.tone != .red,
            activeLatencyMs: maus.lastLatencyMs
        )
        let ipv6Tint = LunaNetworkTrafficLightEvaluator.toneColor(for: ipv6Diag.tone)
        let headline = maus.isServerBusy && current.tone == .yellow ? "\(current.routeTitle) · 电脑忙" : current.routeTitle
        let actionTitle = current.tone == .red ? "立即重连并刷新" : "强制重测直连"
        let busyTitle = current.tone == .red ? "正在重新连接…" : "正在重测直连…"

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(toneColor)
                    .frame(width: 10, height: 10)
                    .shadow(color: toneColor.opacity(0.4), radius: 3)

                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)

                Spacer(minLength: 8)

                Image(systemName: current.routeKind.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(toneColor)
            }

            Text(current.statusSummary)
                .font(.caption)
                .foregroundStyle(LunaColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label("实时延迟", systemImage: "gauge.with.dots.needle.33percent")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Text(current.latencyText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(LunaColors.primaryText)
                }

                HStack(spacing: 6) {
                    Label("IPv6 诊断", systemImage: "bolt.horizontal.fill")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer(minLength: 8)
                    Text(ipv6Diag.summaryText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ipv6Tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            HStack(spacing: 8) {
                Button {
                    LunaHaptics.selection()
                    guard !isBusyReconnecting else { return }
                    isManualReconnecting = true
                    Task {
                        await syncCoordinator.syncAll(trigger: .manualReconnect)
                        isManualReconnecting = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isBusyReconnecting {
                            ProgressView()
                                .controlSize(.small)
                            Text(busyTitle)
                                .font(.subheadline.weight(.semibold))
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                            Text(actionTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(LunaColors.accent)
                .controlSize(.regular)
                .disabled(isBusyReconnecting)

                if let onOpenSettings {
                    Button("连接设置…") {
                        isPresented = false
                        onOpenSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
        }
        .padding(14)
        .frame(width: onOpenSettings == nil ? 268 : 300)
    }
}
