#if os(macOS)
import SwiftUI

// MARK: - 全站统一纯原生 Toolbar 控件（零灰圆盘、零厚边框胶囊、零 44pt 越界）

/// 顶栏网络状态灯：与 iOS / iPadOS 主会话和子机器人会话共用唯一红黄绿灯组件，绿/黄/红三态一致呈现
struct MacNetworkAlertToolbarButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        LunaNetworkTrafficLightButton(
            style: .toolbarItem,
            onOpenSettings: { openSettings() }
        )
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

/// 侧边栏左下角与顶栏共用的统一连接状态 Popover（复用唯一共享状态浮层）
struct MacConnectionStatusPopover: View {
    @Binding var isPresented: Bool
    @Environment(\.openSettings) private var openSettings
    @State private var isManualReconnecting = false

    var body: some View {
        LunaNetworkTrafficLightPopoverContent(
            isPresented: $isPresented,
            isManualReconnecting: $isManualReconnecting,
            onOpenSettings: { openSettings() }
        )
    }
}
#endif
