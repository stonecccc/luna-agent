import SwiftUI

// MARK: - 主会话顶栏红黄绿网络指示灯（30×30pt 紧凑圆形 + 轻呼吸态 + 原生状态浮层与一键重连）

struct LunaNetworkTrafficLightButton: View {
    private var maus = LunaMausBotStore.shared
    private var syncCoordinator = AppSyncCoordinator.shared
    private var endpointRouter = LunaEndpointRouter.shared

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showStatusPopover = false
    @State private var isManualReconnecting = false
    @State private var isBreathing = false

    private var mappedRouteKind: LunaNetworkTrafficRouteKind {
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

    private var presentation: LunaNetworkTrafficLightPresentation {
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
                routeKind: mappedRouteKind,
                lastLatencyMs: maus.lastLatencyMs
            )
        )
    }

    private var toneColor: Color {
        switch presentation.tone {
        case .green: return LunaColors.success
        case .yellow: return LunaColors.warning
        case .red: return LunaColors.danger
        }
    }

    private var isBusyReconnecting: Bool {
        isManualReconnecting || endpointRouter.isProbingRoutes || endpointRouter.isActivelyRecoveringRoute
    }

    var body: some View {
        let state = presentation
        Button {
            LunaHaptics.selection()
            showStatusPopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(toneColor.opacity(state.shouldPulse && isBreathing ? 0.30 : 0.16))
                    .frame(width: state.shouldPulse && isBreathing ? 18 : 14, height: state.shouldPulse && isBreathing ? 18 : 14)

                Circle()
                    .fill(toneColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: toneColor.opacity(0.45), radius: 2.5)
            }
            .frame(width: 30, height: 30)
            .background(LunaColors.surfaceElevated, in: Circle())
            .overlay(Circle().strokeBorder(toneColor.opacity(0.32), lineWidth: 0.7))
            .frame(minWidth: 34, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityHint("点击查看当前网络线路并支持一键重新连接")
        .accessibilityIdentifier("topbar.networkTrafficLight")
        .onAppear { updateBreathingAnimation(shouldPulse: state.shouldPulse) }
        .onChange(of: state.shouldPulse) { _, newValue in
            updateBreathingAnimation(shouldPulse: newValue)
        }
        .popover(isPresented: $showStatusPopover, arrowEdge: .top) {
            statusPopoverContent(state: state)
                .presentationCompactAdaptation(.popover)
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

    private func statusPopoverContent(state: LunaNetworkTrafficLightPresentation) -> some View {
        let ipv6Diag = endpointRouter.ipv6DiagnosticPresentation(
            isOnline: state.tone != .red,
            activeLatencyMs: maus.lastLatencyMs
        )
        let ipv6Tint: Color = {
            switch ipv6Diag.tone {
            case .green: return LunaColors.success
            case .yellow: return LunaColors.warning
            case .red: return LunaColors.danger
            }
        }()
        let actionTitle = state.tone == .red ? "重新连接" : "强制重测直连"
        let busyTitle = state.tone == .red ? "正在重新连接…" : "正在重测直连…"

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(toneColor)
                    .frame(width: 10, height: 10)
                    .shadow(color: toneColor.opacity(0.4), radius: 3)

                Text(state.routeTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)

                Spacer(minLength: 8)

                Image(systemName: state.routeKind.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(toneColor)
            }

            Text(state.statusSummary)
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
                    Text(state.latencyText)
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
        }
        .padding(14)
        .frame(width: 268)
    }
}

/// 右上角三色连接状态徽章（绿=在线 / 黄=连接中或较慢 / 红=已断连）
/// 在线时展示零黑话通道状态（家里极速直连 / 外出直连中 / 安全云端通道），不暴露任何 IP、端口或技术黑话
struct LunaConnectionStatusLight: View {
    private var maus = LunaMausBotStore.shared
    private var syncCoordinator = AppSyncCoordinator.shared
    private var endpointRouter = LunaEndpointRouter.shared

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var health: LunaConnectionHealth { maus.connectionHealth }

    private var lightColor: Color {
        switch health {
        case .green: return LunaColors.success
        case .yellow: return LunaColors.warning
        case .red: return LunaColors.danger
        }
    }

    private var shortStatusLabel: String {
        switch health {
        case .green:
            return endpointRouter.activeChannelBadgeText
        case .yellow(_, let isSlow):
            if maus.isServerBusy { return "电脑忙" }
            return isSlow ? "网络较慢" : "恢复中"
        case .red:
            if !endpointRouter.hasNetworkPath { return "无网络" }
            return "已断连"
        }
    }

    private var detailStatusText: String {
        switch health {
        case .green:
            return "\(endpointRouter.activeChannelBadgeText) · 响应流畅"
        case .yellow(let reason, _):
            return reason
        case .red(let reason):
            return reason
        }
    }

    private var latencyText: String {
        if let ms = maus.lastLatencyMs {
            return "响应耗时：\(ms) 毫秒"
        }
        return "响应耗时：检测中"
    }

    private var lastSyncText: String {
        if syncCoordinator.isSyncing {
            return syncCoordinator.currentWaveLabel.isEmpty ? "正在同步最新内容…" : syncCoordinator.currentWaveLabel
        }
        if let at = syncCoordinator.lastFullSyncAt ?? maus.lastSyncAt {
            return "最近同步：\(Self.timeFormatter.string(from: at))"
        }
        return "最近同步：使用本地缓存"
    }

    var body: some View {
        Menu {
            Section("当前连接状态") {
                if case .green = health {
                    Label(endpointRouter.activeChannelBadgeText, systemImage: endpointRouter.activeChannelSymbolName)
                }
                Label(detailStatusText, systemImage: statusSymbol)
                if let hint = endpointRouter.activeNetworkHint, !hint.isEmpty, health != .green {
                    Text(hint)
                }
                Text(latencyText)
                Text(lastSyncText)
            }
            Section {
                Button {
                    Task { await syncCoordinator.syncAll(trigger: .manualReconnect) }
                } label: {
                    Label("立即重连并刷新", systemImage: "arrow.clockwise")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(lightColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: lightColor.opacity(0.5), radius: 2.5)
                if case .green = health {
                    Image(systemName: endpointRouter.activeChannelSymbolName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(lightColor)
                }
                Text(shortStatusLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(health == .green ? LunaColors.primaryText : lightColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(lightColor.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(lightColor.opacity(0.28), lineWidth: 0.8))
        }
        .accessibilityLabel("连接状态：\(detailStatusText)")
    }

    private var statusSymbol: String {
        switch health {
        case .green: return "checkmark.circle.fill"
        case .yellow: return "exclamationmark.triangle.fill"
        case .red: return "wifi.slash"
        }
    }
}
