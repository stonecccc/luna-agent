import SwiftUI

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
