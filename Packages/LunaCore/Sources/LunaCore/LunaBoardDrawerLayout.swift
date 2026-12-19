import Foundation

/// Mac 端任务看板 / 白板右侧任务详情抽屉的响应式布局计算策略。
/// 保证在任何窗口宽度下都不会撑大父窗口或把左侧边栏 / 右上角关闭按钮挤出屏幕边界。
public struct LunaBoardDrawerLayout: Sendable, Equatable {
    public enum PresentationStyle: Sendable, Equatable {
        /// 宽窗并排分栏：左侧保留看板/白板，右侧并排展示详情抽屉
        case sideBySide
        /// 窄窗右侧浮层抽屉：左侧画布保持完整宽度不被挤压，抽屉带遮罩覆盖在右侧
        case overlay
    }

    public let style: PresentationStyle
    public let primaryWidth: Double
    public let drawerWidth: Double

    /// 当抽屉较窄时收起顶部文字标签，确保关闭按钮（×）始终清晰可见
    public var showsCompactHeaderActions: Bool {
        drawerWidth < 400
    }

    private static let sideBySideThreshold: Double = 840
    private static let minimumPrimaryWidth: Double = 460
    private static let minimumSideBySideDrawerWidth: Double = 340
    private static let maximumSideBySideDrawerWidth: Double = 480
    private static let minimumOverlayDrawerWidth: Double = 300
    private static let maximumOverlayDrawerWidth: Double = 440
    private static let overlayLeadingPeek: Double = 44
    private static let dividerWidth: Double = 1

    public init(style: PresentationStyle, primaryWidth: Double, drawerWidth: Double) {
        self.style = style
        self.primaryWidth = primaryWidth
        self.drawerWidth = drawerWidth
    }

    public static func resolve(availableWidth: Double, isDetailPresented: Bool) -> LunaBoardDrawerLayout {
        guard availableWidth > 0, availableWidth.isFinite else {
            return LunaBoardDrawerLayout(style: .sideBySide, primaryWidth: 0, drawerWidth: 0)
        }

        guard isDetailPresented else {
            return LunaBoardDrawerLayout(style: .sideBySide, primaryWidth: availableWidth, drawerWidth: 0)
        }

        if availableWidth >= sideBySideThreshold {
            let idealDrawer = min(
                max(availableWidth * 0.38, minimumSideBySideDrawerWidth),
                maximumSideBySideDrawerWidth
            )
            let maxAllowedDrawer = max(0, availableWidth - minimumPrimaryWidth - dividerWidth)
            let resolvedDrawer = min(idealDrawer, maxAllowedDrawer)
            let resolvedPrimary = max(0, availableWidth - resolvedDrawer - dividerWidth)
            return LunaBoardDrawerLayout(
                style: .sideBySide,
                primaryWidth: resolvedPrimary,
                drawerWidth: resolvedDrawer
            )
        }

        let targetOverlay = min(
            max(availableWidth - overlayLeadingPeek, minimumOverlayDrawerWidth),
            maximumOverlayDrawerWidth
        )
        let clampedOverlay = min(availableWidth, targetOverlay)
        return LunaBoardDrawerLayout(
            style: .overlay,
            primaryWidth: availableWidth,
            drawerWidth: clampedOverlay
        )
    }

    public static func resolveCompactListWidths(availableWidth: Double) -> (listWidth: Double, detailWidth: Double) {
        guard availableWidth > dividerWidth, availableWidth.isFinite else {
            return (0, 0)
        }
        let minList = min(220, availableWidth * 0.45)
        let listWidth = min(350, max(minList, availableWidth * 0.34))
        let detailWidth = max(0, availableWidth - listWidth - dividerWidth)
        return (listWidth, detailWidth)
    }
}
