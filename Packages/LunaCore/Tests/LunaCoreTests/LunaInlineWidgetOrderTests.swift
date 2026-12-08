import XCTest
@testable import LunaCore

final class LunaInlineWidgetOrderTests: XCTestCase {

    // MARK: - 场景 1：先调 show_widget 再流式输出文字 -> 封口 -> 历史刷新（全周期零上下翻转）

    func testWidgetBeforeTextStaysAnchoredBelowAcrossStreamSealAndHistoryRefresh() {
        let user = LunaInlineWidgetMessageStub(id: "u1", isUser: true, turnId: "t1", atMs: 1_000)
        let widget = LunaInlineWidgetMessageStub(
            id: "w1",
            isWidget: true,
            isAttachableWidget: true,
            turnId: "t1",
            atMs: 2_000,
            widgetDeduplicationKey: "wk-1",
            widgetRevision: 1
        )

        // 阶段 1：widget 已落库，同时本轮回复文字正在 activeStreamBubble 中流式输出
        let streamingItems = [user, widget]
        let arrangedStreaming = LunaInlineWidgetOrderCore.arrange(streamingItems)
        let partitioned = LunaInlineWidgetOrderCore.partitionForActiveStream(
            items: streamingItems,
            rows: arrangedStreaming,
            activeStreamTurnId: "t1",
            activeStreamStartedAtMs: 2_100,
            isActiveStreamVisible: true
        )
        // 卡片必须从 displayRows 剥离到 trailingWidgetIndices（即渲染在 activeStreamBubble 正下方）
        XCTAssertEqual(partitioned.rows.map { streamingItems[$0.messageIndex].id }, ["u1"])
        XCTAssertEqual(partitioned.trailingWidgetIndices.map { streamingItems[$0].id }, ["w1"])

        // 阶段 2：流式封口为 stream-1 追加到数组末尾（位于 widget 之后）
        let sealedStream = LunaInlineWidgetMessageStub(id: "stream-1", turnId: "t1", atMs: 2_100)
        let sealedItems = [user, widget, sealedStream]
        let arrangedSealed = LunaInlineWidgetOrderCore.arrange(sealedItems)
        XCTAssertEqual(arrangedSealed.map { sealedItems[$0.messageIndex].id }, ["u1", "stream-1"])
        XCTAssertEqual(arrangedSealed[1].attachedWidgetIndices.map { sealedItems[$0].id }, ["w1"])

        // 阶段 3A：服务端返回历史顺序为 [u1, w1, m1]
        let serverText = LunaInlineWidgetMessageStub(id: "m1", turnId: "t1", atMs: 2_500)
        let refreshedA = [user, widget, serverText]
        let arrangedRefreshedA = LunaInlineWidgetOrderCore.arrange(refreshedA)
        XCTAssertEqual(arrangedRefreshedA.map { refreshedA[$0.messageIndex].id }, ["u1", "m1"])
        XCTAssertEqual(arrangedRefreshedA[1].attachedWidgetIndices.map { refreshedA[$0].id }, ["w1"])

        // 阶段 3B：服务端返回历史顺序为 [u1, m1, w1]
        let refreshedB = [user, serverText, widget]
        let arrangedRefreshedB = LunaInlineWidgetOrderCore.arrange(refreshedB)
        XCTAssertEqual(arrangedRefreshedB.map { refreshedB[$0.messageIndex].id }, ["u1", "m1"])
        XCTAssertEqual(arrangedRefreshedB[1].attachedWidgetIndices.map { refreshedB[$0].id }, ["w1"])
    }

    // MARK: - 场景 2：无 turnId 时，块尾纯卡片在流式输出期间依然锚定在流式正文下方

    func testUntypedTurnWidgetAtTailAnchorsBelowActiveStreamWithoutJumping() {
        let user = LunaInlineWidgetMessageStub(id: "u1", isUser: true, atMs: 1_000)
        let widget = LunaInlineWidgetMessageStub(
            id: "w1",
            isWidget: true,
            isAttachableWidget: true,
            turnId: "",
            atMs: 2_000,
            widgetDeduplicationKey: "wk-1"
        )
        let items = [user, widget]
        let rows = LunaInlineWidgetOrderCore.arrange(items)
        let part = LunaInlineWidgetOrderCore.partitionForActiveStream(
            items: items,
            rows: rows,
            activeStreamTurnId: nil,
            activeStreamStartedAtMs: 2_050,
            isActiveStreamVisible: true
        )
        XCTAssertEqual(part.rows.map { items[$0.messageIndex].id }, ["u1"])
        XCTAssertEqual(part.trailingWidgetIndices.map { items[$0].id }, ["w1"])
    }

    // MARK: - 场景 3：同一回合先输出第一段文字 + 调 show_widget + 继续流式输出第二段文字

    func testMidTurnWidgetMovesFromFirstTextToActiveStreamAndFinallyToLastTextOfTurn() {
        let user = LunaInlineWidgetMessageStub(id: "u1", isUser: true, turnId: "t1", atMs: 1_000)
        let text1 = LunaInlineWidgetMessageStub(id: "m1", turnId: "t1", atMs: 1_500)
        let widget = LunaInlineWidgetMessageStub(
            id: "w1",
            isWidget: true,
            isAttachableWidget: true,
            turnId: "t1",
            atMs: 2_000,
            widgetDeduplicationKey: "wk-1"
        )

        // 中途流式输出同 turnId 的补充正文：卡片应从 m1 剥离到流式正文正下方
        let midItems = [user, text1, widget]
        let midRows = LunaInlineWidgetOrderCore.arrange(midItems)
        let midPart = LunaInlineWidgetOrderCore.partitionForActiveStream(
            items: midItems,
            rows: midRows,
            activeStreamTurnId: "t1",
            activeStreamStartedAtMs: 2_100,
            isActiveStreamVisible: true
        )
        XCTAssertEqual(midPart.rows.map { midItems[$0.messageIndex].id }, ["u1", "m1"])
        XCTAssertTrue(midPart.rows[1].attachedWidgetIndices.isEmpty)
        XCTAssertEqual(midPart.trailingWidgetIndices.map { midItems[$0].id }, ["w1"])

        // 补充正文落库为 m2 后：卡片锚定在 m2 正下方（与流式期间一致）
        let text2 = LunaInlineWidgetMessageStub(id: "m2", turnId: "t1", atMs: 2_400)
        let finalItems = [user, text1, widget, text2]
        let finalRows = LunaInlineWidgetOrderCore.arrange(finalItems)
        XCTAssertEqual(finalRows.map { finalItems[$0.messageIndex].id }, ["u1", "m1", "m2"])
        XCTAssertTrue(finalRows[1].attachedWidgetIndices.isEmpty)
        XCTAssertEqual(finalRows[2].attachedWidgetIndices.map { finalItems[$0].id }, ["w1"])
    }

    // MARK: - 场景 4：更早历史回合的交互卡片绝不被当前流式气泡误吸走

    func testEarlierRoundWidgetsRemainPinnedToTheirHistoricalHostsDuringNewStream() {
        let u1 = LunaInlineWidgetMessageStub(id: "u1", isUser: true, turnId: "t1", atMs: 1_000)
        let m1 = LunaInlineWidgetMessageStub(id: "m1", turnId: "t1", atMs: 1_500)
        let w1 = LunaInlineWidgetMessageStub(
            id: "w1",
            isWidget: true,
            isAttachableWidget: true,
            turnId: "t1",
            atMs: 1_600,
            widgetDeduplicationKey: "wk-1"
        )
        let u2 = LunaInlineWidgetMessageStub(id: "u2", isUser: true, turnId: "t2", atMs: 5_000)
        let w2 = LunaInlineWidgetMessageStub(
            id: "w2",
            isWidget: true,
            isAttachableWidget: true,
            turnId: "t2",
            atMs: 5_500,
            widgetDeduplicationKey: "wk-2"
        )

        let items = [u1, m1, w1, u2, w2]
        let rows = LunaInlineWidgetOrderCore.arrange(items)
        let part = LunaInlineWidgetOrderCore.partitionForActiveStream(
            items: items,
            rows: rows,
            activeStreamTurnId: "t2",
            activeStreamStartedAtMs: 5_600,
            isActiveStreamVisible: true
        )
        XCTAssertEqual(part.rows.map { items[$0.messageIndex].id }, ["u1", "m1", "u2"])
        XCTAssertEqual(part.rows[1].attachedWidgetIndices.map { items[$0].id }, ["w1"])
        XCTAssertEqual(part.trailingWidgetIndices.map { items[$0].id }, ["w2"])
    }

    // MARK: - 场景 5：纯 widget 落库不得误删已封口的流式正文占位

    func testSealedStreamPlaceholderIsNotDeletedByPureWidgetServerMessage() {
        let nowMs = 100_000.0
        let sealedStream = LunaStreamMessageSnapshot(
            id: "stream-thread-1",
            isUser: false,
            isWidget: false,
            text: "请确认以下方案细节",
            turnId: "t1",
            turnTerminal: true,
            atMs: nowMs - 1_200
        )
        let serverWidgetOnly = LunaStreamMessageSnapshot(
            id: "srv-widget-1",
            isUser: false,
            isWidget: true,
            text: "确认执行",
            turnId: "t1",
            turnTerminal: false,
            atMs: nowMs - 800
        )
        // 服务端仅落库了 widget，尚未落库正文 -> 必须继续保留 stream- 占位，绝不能让文字闪没
        XCTAssertTrue(
            LunaStreamBubbleCoordinator.shouldKeepStreamPlaceholder(
                sealedStream,
                serverMessages: [serverWidgetOnly],
                nowMs: nowMs
            )
        )

        // 当服务端正式正文落库后 -> 立即安全退役 stream- 占位
        let serverText = LunaStreamMessageSnapshot(
            id: "srv-text-1",
            isUser: false,
            isWidget: false,
            text: "请确认以下方案细节，已整理如下",
            turnId: "t1",
            turnTerminal: true,
            atMs: nowMs - 500
        )
        XCTAssertFalse(
            LunaStreamBubbleCoordinator.shouldKeepStreamPlaceholder(
                sealedStream,
                serverMessages: [serverWidgetOnly, serverText],
                nowMs: nowMs
            )
        )
    }

    // MARK: - 场景 6：show_widget 工具完成时不提前封口活跃流式气泡，轮次终止时才封口

    func testSSEWidgetToolDoneDoesNotPrematurelySealActiveStreamBubble() {
        XCTAssertFalse(
            LunaStreamBubbleCoordinator.shouldSealActiveStreamBubbleForSSE(
                rawType: "tool.result",
                kind: "runtime",
                isWidgetTool: true,
                isAttachTool: false
            )
        )
        XCTAssertFalse(
            LunaStreamBubbleCoordinator.shouldSealActiveStreamBubbleForSSE(
                rawType: "widget.updated",
                kind: "message.patch",
                isWidgetTool: true,
                isAttachTool: false
            )
        )
        XCTAssertTrue(
            LunaStreamBubbleCoordinator.shouldSealActiveStreamBubbleForSSE(
                rawType: "turn.complete",
                kind: "runtime",
                isWidgetTool: false,
                isAttachTool: false
            )
        )
        XCTAssertTrue(
            LunaStreamBubbleCoordinator.shouldSealActiveStreamBubbleForSSE(
                rawType: "reply",
                kind: "message",
                isWidgetTool: false,
                isAttachTool: false
            )
        )
    }
}
