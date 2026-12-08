import SwiftUI

// MARK: - 顶栏通用通知铃铛按钮（视觉 30×30pt + 纵向 44pt 触控热区 + 三态克制角标）

public struct LunaNotificationBellButton: View {
    private var center = LunaNotificationCenterStore.shared
    public var onTap: (() -> Void)?
    public var bindGlobalPopover: Bool = false
    #if os(macOS)
    @State private var showLocalPopover = false
    #endif

    public init(onTap: (() -> Void)? = nil, bindGlobalPopover: Bool = false) {
        self.onTap = onTap
        self.bindGlobalPopover = bindGlobalPopover
    }

    public var body: some View {
        let badge = center.badgeSummary
        let hasBadge = badge.actionableCount > 0 || badge.hasUnreadDeliverable
        let button = Button {
            LunaHaptics.selection()
            if let onTap {
                onTap()
            } else {
                #if os(macOS)
                if bindGlobalPopover {
                    AppRouter.shared.toggleNotificationCenter()
                } else {
                    showLocalPopover.toggle()
                }
                #else
                AppRouter.shared.openNotificationCenter()
                #endif
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: hasBadge ? "bell.badge" : "bell")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(badge.actionableCount > 0 ? LunaColors.primaryText : LunaColors.secondaryText)
                    #if os(macOS)
                    .frame(width: 26, height: 26)
                    #else
                    .frame(width: 30, height: 30)
                    #endif
                    .background(LunaColors.surfaceElevated, in: Circle())
                    .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))

                if badge.actionableCount > 0 {
                    Text(badge.actionableCount > 99 ? "99+" : "\(badge.actionableCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, badge.actionableCount >= 10 ? 4.5 : 4)
                        .padding(.vertical, 1.5)
                        .background(badge.hasAlert ? LunaColors.danger : LunaColors.warning, in: Capsule())
                        .overlay(Capsule().stroke(LunaColors.surfacePrimary, lineWidth: 1.2))
                        .offset(x: 6, y: -4)
                } else if badge.hasUnreadDeliverable {
                    Circle()
                        .fill(LunaColors.accent)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(LunaColors.surfacePrimary, lineWidth: 1.2))
                        .offset(x: 1, y: -1)
                }
            }
            #if os(macOS)
            .frame(minWidth: 28, minHeight: 28)
            #else
            .frame(minWidth: 34, minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
        .accessibilityLabel(accessibilityText(badge: badge))
        .accessibilityIdentifier("topbar.notificationsBell")

        #if os(macOS)
        let popoverBinding = bindGlobalPopover
            ? Binding(get: { AppRouter.shared.showNotificationCenter }, set: { AppRouter.shared.showNotificationCenter = $0 })
            : $showLocalPopover
        button
            .popover(isPresented: popoverBinding, arrowEdge: .bottom) {
                LunaNotificationCenterView(initialFilter: AppRouter.shared.notificationInitialFilter)
                    .frame(width: 380, height: 520)
            }
        #else
        button
        #endif
    }

    private func accessibilityText(badge: (actionableCount: Int, hasAlert: Bool, hasUnreadDeliverable: Bool)) -> String {
        if badge.actionableCount > 0 {
            return "通知中心，有 \(badge.actionableCount) 项待处理"
        }
        if badge.hasUnreadDeliverable {
            return "通知中心，有新成果未查看"
        }
        return "通知中心"
    }
}

// MARK: - iPad / macOS 宽屏侧边栏「通知」快捷行

struct LunaNotificationSidebarRow: View {
    let isCollapsed: Bool
    let action: () -> Void
    private var center = LunaNotificationCenterStore.shared

    var body: some View {
        let badge = center.badgeSummary
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: (badge.actionableCount > 0 || badge.hasUnreadDeliverable) ? "bell.badge" : "bell")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(badge.actionableCount > 0 ? LunaColors.primaryText : LunaColors.secondaryText)
                        .frame(width: 20)
                    if isCollapsed {
                        if badge.actionableCount > 0 {
                            Circle()
                                .fill(badge.hasAlert ? LunaColors.danger : LunaColors.warning)
                                .frame(width: 7, height: 7)
                                .offset(x: 3, y: -2)
                        } else if badge.hasUnreadDeliverable {
                            Circle()
                                .fill(LunaColors.accent)
                                .frame(width: 7, height: 7)
                                .offset(x: 3, y: -2)
                        }
                    }
                }
                if !isCollapsed {
                    Text("通知")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(badge.actionableCount > 0 ? LunaColors.primaryText : LunaColors.secondaryText)
                    Spacer()
                    if badge.actionableCount > 0 {
                        Text(badge.actionableCount > 99 ? "99+" : "\(badge.actionableCount)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badge.hasAlert ? LunaColors.danger : LunaColors.warning, in: Capsule())
                    } else if badge.hasUnreadDeliverable {
                        Circle()
                            .fill(LunaColors.accent)
                            .frame(width: 7, height: 7)
                    } else {
                        Text("⌘4")
                            .font(.system(.caption2, design: .rounded).weight(.medium))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge.actionableCount > 0 ? "通知，有 \(badge.actionableCount) 项待处理" : "通知")
    }
}
