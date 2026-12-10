import LunaCore
import XCTest

final class LunaBoardDrawerLayoutTests: XCTestCase {
    func testClosedDrawerUsesFullWidthAndZeroDrawer() {
        let layout = LunaBoardDrawerLayout.resolve(availableWidth: 1024, isDetailPresented: false)
        XCTAssertEqual(layout.style, .sideBySide)
        XCTAssertEqual(layout.primaryWidth, 1024, accuracy: 0.5)
        XCTAssertEqual(layout.drawerWidth, 0, accuracy: 0.5)
    }

    func testWideWindowUsesSideBySideWithoutOverflow() {
        for width in [840.0, 960.0, 1180.0, 1440.0] {
            let layout = LunaBoardDrawerLayout.resolve(availableWidth: width, isDetailPresented: true)
            XCTAssertEqual(layout.style, .sideBySide, "宽度 \(width) 应使用并排分栏")
            XCTAssertGreaterThanOrEqual(layout.primaryWidth, 460, "宽度 \(width) 左侧看板需保底")
            XCTAssertGreaterThanOrEqual(layout.drawerWidth, 340)
            XCTAssertLessThanOrEqual(layout.drawerWidth, 480)
            XCTAssertLessThanOrEqual(
                layout.primaryWidth + layout.drawerWidth,
                width,
                "总宽度绝不能超过窗口可用宽度 \(width)"
            )
        }
    }

    func testNarrowWindowSwitchesToOverlayWithoutClippingWindow() {
        for width in [260.0, 420.0, 640.0, 780.0, 839.0] {
            let layout = LunaBoardDrawerLayout.resolve(availableWidth: width, isDetailPresented: true)
            XCTAssertEqual(layout.style, .overlay, "窄窗 \(width) 应切为右侧浮层抽屉避免撑出屏幕")
            XCTAssertEqual(layout.primaryWidth, width, accuracy: 0.5)
            XCTAssertGreaterThan(layout.drawerWidth, 0)
            XCTAssertLessThanOrEqual(
                layout.drawerWidth,
                width,
                "浮层抽屉宽度绝不能超过可用宽度 \(width)"
            )
        }
    }

    func testCompactHeaderActionsThreshold() {
        let narrow = LunaBoardDrawerLayout.resolve(availableWidth: 840, isDetailPresented: true)
        XCTAssertTrue(narrow.showsCompactHeaderActions)

        let wide = LunaBoardDrawerLayout.resolve(availableWidth: 1280, isDetailPresented: true)
        XCTAssertFalse(wide.showsCompactHeaderActions)
    }

    func testCompactListWidthsNeverOverflow() {
        for width in [400.0, 600.0, 900.0, 1280.0] {
            let widths = LunaBoardDrawerLayout.resolveCompactListWidths(availableWidth: width)
            XCTAssertGreaterThan(widths.listWidth, 0)
            XCTAssertGreaterThan(widths.detailWidth, 0)
            XCTAssertLessThanOrEqual(widths.listWidth + widths.detailWidth, width)
        }
    }

    func testNonPositiveWidthHandledSafely() {
        let zero = LunaBoardDrawerLayout.resolve(availableWidth: 0, isDetailPresented: true)
        XCTAssertEqual(zero.primaryWidth, 0)
        XCTAssertEqual(zero.drawerWidth, 0)

        let negative = LunaBoardDrawerLayout.resolve(availableWidth: -120, isDetailPresented: true)
        XCTAssertEqual(negative.primaryWidth, 0)
        XCTAssertEqual(negative.drawerWidth, 0)
    }
}
