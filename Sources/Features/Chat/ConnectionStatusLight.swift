import SwiftUI

/// 右上角红黄绿三色连接状态灯（绿=在线流畅 / 黄=连接中或卡顿 / 红=已断连）
/// 点击弹出轻量菜单：展示连接状态、延迟毫秒数、最近同步时间与「立即重连」按钮
struct LunaConnectionStatusLight: View {
    private var maus = LunaMausBotStore.shared
    private var syncCoordinator = AppSyncCoordinator.shared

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
        case .green: return "在线"
        case .yellow(_, let isSlow): return isSlow ? "网络较慢" : "连接中"
        case .red: return "已断连"
        }
    }

    private var detailStatusText: String {
        switch health {
        case .green:
            return "全局长连接在线 · 响应流畅"
        case .yellow(let reason, _):
            return reason
        case .red(let reason):
            return reason
        }
    }

    private var latencyText: String {
        if let ms = maus.lastLatencyMs {
            return "最近延迟：\(ms) ms"
        }
        return "最近延迟：待测"
    }

    private var lastSyncText: String {
        if syncCoordinator.isSyncing {
            return syncCoordinator.currentWaveLabel.isEmpty ? "全量同步中…" : syncCoordinator.currentWaveLabel
        }
        if let at = syncCoordinator.lastFullSyncAt ?? maus.lastSyncAt {
            return "最近统一同步：\(Self.timeFormatter.string(from: at))"
        }
        return "最近同步：使用本地缓存"
    }

    var body: some View {
        Menu {
            Section("连接与统一同步") {
                Label(detailStatusText, systemImage: statusSymbol)
                Text(latencyText)
                Text(lastSyncText)
            }
            Section {
                Button {
                    Task { await syncCoordinator.syncAll(trigger: .manualReconnect) }
                } label: {
                    Label("立即重连并全量同步", systemImage: "arrow.clockwise")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(lightColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: lightColor.opacity(0.55), radius: 3)
                if case .green = health {
                    // 绿灯状态下极简圆点，不抢视觉焦点
                } else {
                    Text(shortStatusLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(lightColor)
                }
            }
            .padding(.horizontal, health == .green ? 8 : 9)
            .frame(height: 30)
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
