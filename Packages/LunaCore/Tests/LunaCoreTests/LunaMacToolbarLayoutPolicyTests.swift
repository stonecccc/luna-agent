import Foundation
import XCTest
@testable import LunaCore

final class LunaMacToolbarLayoutPolicyTests: XCTestCase {
    func testSanitizesMultilineAndExcessWhitespaceThreadTitle() {
        let raw = "  帮我排查 Mac 端\n主机器人切换会话\r\n顶部\t一直在闪烁   的问题  "
        let cleaned = LunaMacToolbarLayoutPolicy.resolvedThreadTitle(
            taskTitle: raw,
            botDisplayName: "主助手",
            isMainThread: false
        )
        XCTAssertEqual(cleaned, "帮我排查 Mac 端 主机器人切换会话 顶部 一直在闪烁 的问题")
        XCTAssertFalse(cleaned.contains("\n"))
        XCTAssertFalse(cleaned.contains("\r"))
        XCTAssertFalse(cleaned.contains("\t"))
    }

    func testPlaceholderTitleFallsBackToMainOrBotName() {
        XCTAssertEqual(
            LunaMacToolbarLayoutPolicy.resolvedThreadTitle(
                taskTitle: "New thread",
                botDisplayName: "主助手",
                isMainThread: true
            ),
            "主助手 · 主会话"
        )
        XCTAssertEqual(
            LunaMacToolbarLayoutPolicy.resolvedThreadTitle(
                taskTitle: "新对话",
                botDisplayName: "主助手",
                isMainThread: false
            ),
            "主助手"
        )
        XCTAssertEqual(
            LunaMacToolbarLayoutPolicy.resolvedThreadTitle(
                taskTitle: "   \n  ",
                botDisplayName: "主助手",
                isMainThread: true
            ),
            "主助手 · 主会话"
        )
    }

    func testToolbarWidthBudgetsFitWithinMinimumDetailColumnWithoutOverflow() {
        // 主窗口最小宽度 980pt，侧边栏最大宽度 300pt → Detail 最小可用宽度 680pt
        // 顶栏左侧标题 + 右侧模型名 + 3 个原生图标按钮 + 间距必须严格小于 680pt，防止 macOS 26 NSToolbar 布局约束震荡闪烁
        let minDetailWidth: Double = 980 - 300
        let fixedTrailingControlsBudget: Double = 160
        let totalMaxWidth = LunaMacToolbarLayoutPolicy.maxThreadTitleWidth
            + LunaMacToolbarLayoutPolicy.maxModelTitleWidth
            + fixedTrailingControlsBudget
        XCTAssertLessThan(totalMaxWidth, minDetailWidth)
        XCTAssertGreaterThanOrEqual(LunaMacToolbarLayoutPolicy.maxThreadTitleWidth, 200)
        XCTAssertGreaterThanOrEqual(LunaMacToolbarLayoutPolicy.maxModelTitleWidth, 120)
    }

    func testSanitizesModelLabelToSingleLine() {
        let cleaned = LunaMacToolbarLayoutPolicy.sanitizedModelLabel("  Gemini 4\nNeon  (Medium) ")
        XCTAssertEqual(cleaned, "Gemini 4 Neon (Medium)")
    }
}
