import CoreGraphics
import Foundation
import Testing
@testable import LunaCore

@Suite("Chat, Streaming, Coalescer, DiskWriter & WorkspaceIntent Core")
struct LunaChatAndStreamingCoreTests {
    @Test("SSE 增量合并器首帧直刷并在 turnId 切换时强制先刷旧轮次")
    func sseDeltaCoalescerFlushesOnFirstFrameAndTurnSwitch() async {
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            var batches: [[String: LunaSSEDeltaChunk]] = []
            func append(_ b: [String: LunaSSEDeltaChunk]) {
                lock.lock(); batches.append(b); lock.unlock()
            }
        }
        let recorder = Recorder()
        let coalescer = LunaSSEDeltaCoalescer(windowMs: 40) { batch in
            recorder.append(batch)
        }

        await coalescer.enqueue(threadIdKey: "t1", text: "你好", turnId: "turn-1", mdName: nil)
        #expect(recorder.batches.count == 1)
        #expect(recorder.batches[0]["t1"]?.text == "你好")

        await coalescer.enqueue(threadIdKey: "t1", text: "，世界", turnId: "turn-1", mdName: nil)
        // 切换 turnId 必须先刷新旧轮次缓冲，不能把两轮字粘在一起
        await coalescer.enqueue(threadIdKey: "t1", text: "新轮次", turnId: "turn-2", mdName: nil)
        await coalescer.flushNow()

        let texts = recorder.batches.compactMap { $0["t1"]?.text }
        #expect(texts.contains("，世界"))
        #expect(texts.contains("新轮次"))
    }

    @Test("防抖落盘执行器拒绝乱序旧序号，防止并发写覆盖新数据")
    func debouncedDiskWriterRejectsStaleSequence() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("luna-writer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("thread.json")

        let writer = DebouncedDiskWriter(debounce: .milliseconds(20))
        let accepted2 = await writer.schedule(key: "t1", sequence: 2, dir: tmpDir, fileURL: fileURL) {
            Data("v2".utf8)
        }
        let accepted1 = await writer.schedule(key: "t1", sequence: 1, dir: tmpDir, fileURL: fileURL) {
            Data("v1-stale".utf8)
        }
        #expect(accepted2 == true)
        #expect(accepted1 == false)

        for _ in 0..<25 {
            if FileManager.default.fileExists(atPath: fileURL.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let written = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(written == "v2")
    }

    @Test("流式 Pacer 识别未闭合思考标签并计算正向步进")
    func streamPacerPolicy() {
        #expect(LunaStreamPacerPolicy.hasUnclosedThinkingTag("<think>正在分析...") == true)
        #expect(LunaStreamPacerPolicy.hasUnclosedThinkingTag("<think>完毕</think>正文") == false)
        var carry: Double = 0
        let step = LunaStreamPacerPolicy.computeRevealStep(backlog: 60, dt: 0.024, fractionalCarry: &carry, isFinishing: false)
        #expect(step > 0 && step <= 60)
    }

    @Test("聊天集合视图锚点策略：首条未变且尾部新增判定与触底判断")
    func chatCollectionAnchorPolicy() {
        #expect(LunaChatCollectionAnchorPolicy.didAppendNewTailMessage(oldMessageIds: ["1", "2"], newMessageIds: ["1", "2", "3"]) == true)
        #expect(LunaChatCollectionAnchorPolicy.didAppendNewTailMessage(oldMessageIds: ["1", "2"], newMessageIds: ["1", "2"]) == false)
        #expect(LunaChatCollectionAnchorPolicy.detectPrependAnchor(oldMessageIds: ["3", "4"], newMessageIds: ["1", "2", "3", "4"]) == "3")
        #expect(LunaChatCollectionAnchorPolicy.isNearBottom(contentHeight: 1500, contentOffsetY: 950, viewportHeight: 500, bottomInset: 0) == true)
        #expect(LunaChatCollectionAnchorPolicy.isNearBottom(contentHeight: 1500, contentOffsetY: 200, viewportHeight: 500, bottomInset: 0) == false)
    }

    @Test("专属工作台意图识别：元讨论与健康语境不误跳，明确视频创作意图命中视频工坊")
    func workspaceIntentEngineDetection() {
        // 元讨论屏蔽
        let metaDecision = LunaWorkspaceIntentEngine.detectDecision(
            threadTitle: nil,
            messages: [
                .init(isUser: true, text: "为什么刚才又无故跳到视频工坊了，修 bug 一下跳转逻辑")
            ],
            currentMode: .standard
        )
        #expect(metaDecision.mode == .standard)

        // 健康咨询不误跳
        let healthDecision = LunaWorkspaceIntentEngine.detectDecision(
            threadTitle: nil,
            messages: [
                .init(isUser: true, text: "帮我看下今日健康打分和睡眠趋势、心率变异性 HRV")
            ],
            currentMode: .standard
        )
        #expect(healthDecision.mode == .standard)

        // 明确视频制作意图
        let videoDecision = LunaWorkspaceIntentEngine.detectDecision(
            threadTitle: nil,
            messages: [
                .init(isUser: true, text: "帮我做条视频，先写剧本分镜和定妆照，准备用可灵生成大片")
            ],
            currentMode: .standard
        )
        #expect(videoDecision.mode == .videoStudio)
    }

    @Test("图片气泡尺寸锁框与分页路径构造稳定")
    func chatImageMetricsAndPagination() {
        let key = LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: "/api/attachments/a.png?thumb=1", fallbackName: "a.png")
        #expect(!key.isEmpty)
        let box = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 1600, pixelHeight: 900)
        #expect(box.width > 0 && box.height > 0)
        let path = LunaChatPaginationPolicy.buildInitialMessagesPath(threadId: "t-123", limit: 30)
        #expect(path.contains("t-123"))
        #expect(path.contains("limit=30"))
    }

    @Test("快速确认兜底多选提取器正确识别编号选项")
    func quickConfirmMultiSelectExtraction() {
        let text = """
        请勾选要执行的方案，您想选哪几个？
        1. 先备份数据库
        2. 直接原地升级
        3. 暂缓处理
        """
        let opts = LunaQuickConfirmFallbackDetector.extractMultiSelectOptions(from: text)
        #expect(opts.count == 3)
        let cmd = LunaQuickConfirmFallbackDetector.buildMultiSelectCommand(options: opts, selectedIndices: [1, 3])
        #expect(cmd.contains("先备份数据库"))
        #expect(cmd.contains("暂缓处理"))
    }

    @Test("流式气泡轮次协调器：新轮次 delta 启动新气泡且不污染旧轮次")
    func streamBubbleCoordinatorDecisions() {
        let prev = LunaStreamMessageSnapshot(
            id: "m1",
            isUser: false,
            isWidget: false,
            text: "旧轮次回复",
            turnId: "turn-1",
            turnTerminal: true,
            atMs: 1_000
        )
        let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
            lastMessage: prev,
            incomingDelta: "新轮次开头",
            incomingTurnId: "turn-2",
            needsParagraphBreak: false
        )
        #expect(decision == .createNewBubble(text: "新轮次开头", turnId: "turn-2"))
    }

    @Test("未提交交互卡片不因后续新用户消息或新助手回复而置灰锁定")
    func pendingWidgetStaysInteractiveAfterNewMessages() {
        let timeline: [LunaWidgetSettledPolicyCore.MessageStub] = [
            .init(id: "w-1", isUser: false, isWidget: true, turnId: "turn-1"),
            .init(id: "u-2", isUser: true, isWidget: false, turnId: nil),
            .init(id: "a-2", isUser: false, isWidget: false, turnId: "turn-2"),
            .init(id: "w-2", isUser: false, isWidget: true, turnId: "turn-2"),
            .init(id: "u-3", isUser: true, isWidget: false, turnId: nil)
        ]
        #expect(LunaWidgetSettledPolicyCore.supersededWidgetIds(in: timeline).isEmpty)

        // 未提交且后端未终结 -> 保持可点击、可勾选、可提交
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: nil, hasLocalReceipt: false) == false)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: "pending", hasLocalReceipt: false) == false)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: "open", hasLocalReceipt: false) == false)

        // 用户本地真正提交 -> 锁定
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: nil, hasLocalReceipt: true) == true)

        // 后端明确返回 settled 或 status=submitted/cancelled/canceled -> 锁定
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: true, serverStatus: nil, hasLocalReceipt: false) == true)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: "submitted", hasLocalReceipt: false) == true)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: " SUBMITTED ", hasLocalReceipt: false) == true)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: "cancelled", hasLocalReceipt: false) == true)
        #expect(LunaWidgetSettledPolicyCore.isWidgetSettled(hasServerSettled: false, serverStatus: "canceled", hasLocalReceipt: false) == true)
        #expect(LunaWidgetSettledPolicyCore.isCancelled(serverStatus: "cancelled") == true)
        #expect(LunaWidgetSettledPolicyCore.isCancelled(serverStatus: "canceled") == true)
        #expect(LunaWidgetSettledPolicyCore.isCancelled(serverStatus: "submitted") == false)
    }
}
