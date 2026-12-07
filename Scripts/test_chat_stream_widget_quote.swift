#!/usr/bin/env swift
import Foundation

// 回归单测：连续 Assistant 消息防粘连、交互卡片（Widget）防丢失与引用功能判定
// 直接从生产源码抽取核心逻辑编译执行，确保测试与生产 100% 同源。
// 运行方式：swift Scripts/test_chat_stream_widget_quote.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

func extractMarkedBlock(from source: String, begin: String, end: String, label: String) -> String {
    guard let s = source.range(of: begin),
          let e = source.range(of: end),
          s.upperBound < e.lowerBound else {
        fputs("❌ 未找到标记 \(begin) ... \(end) (\(label))\n", stderr)
        exit(1)
    }
    return String(source[s.upperBound..<e.lowerBound])
}

let sseSource = readSource("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift")
let streamCore = extractMarkedBlock(
    from: sseSource,
    begin: "// BEGIN_STREAM_BUBBLE_CORE",
    end: "// END_STREAM_BUBBLE_CORE",
    label: "LunaStreamBubbleCoordinator"
)

let widgetModelsSource = readSource("Sources/Domain/WidgetModels.swift")
guard let arrangeStart = widgetModelsSource.range(of: "public struct LunaInlineWidgetRow"),
      let arrangeEnd = widgetModelsSource.range(of: "/// 顶部待确认定位条的目标项") else {
    fputs("❌ 未在 WidgetModels.swift 中找到 LunaInlineWidgetLayout 定义\n", stderr)
    exit(1)
}
let inlineWidgetCore = String(widgetModelsSource[arrangeStart.lowerBound..<arrangeEnd.lowerBound])

let quoteSource = readSource("Sources/Features/Chat/ChatQuoteComponents.swift")
guard let quoteStart = quoteSource.range(of: "public struct LunaChatQuoteDraft"),
      let quoteEnd = quoteSource.range(of: "public struct LunaQuoteSelectionTarget") else {
    fputs("❌ 未在 ChatQuoteComponents.swift 中找到 LunaChatQuoteDraft 定义\n", stderr)
    exit(1)
}
let quoteCore = String(quoteSource[quoteStart.lowerBound..<quoteEnd.lowerBound])

let harness = """
import Foundation

// 最小桩类型，用于直接编译生产级 LunaInlineWidgetLayout 与 LunaQuoteParagraphExtractor
public struct LunaMausAttachment: Hashable, Sendable {
    public var kind: String?
    public var name: String?
    public init(kind: String? = nil, name: String? = nil) { self.kind = kind; self.name = name }
}

public struct LunaMausMessage: Identifiable, Hashable, Sendable {
    public var id: String
    public var at: Double?
    public var role: String
    public var kind: String?
    public var text: String?
    public var attachments: [LunaMausAttachment]?
    public var turnId: String?
    public var sentInTurn: String?
    public var turnTerminal: Bool?
    public var hasWidgetPayload: Bool
    public var widgetId: String?
    public var widgetRev: Int

    public init(
        id: String,
        at: Double? = nil,
        role: String = "assistant",
        kind: String? = "text",
        text: String? = nil,
        attachments: [LunaMausAttachment]? = nil,
        turnId: String? = nil,
        sentInTurn: String? = nil,
        turnTerminal: Bool? = nil,
        hasWidgetPayload: Bool = false,
        widgetId: String? = nil,
        widgetRev: Int = 0
    ) {
        self.id = id
        self.at = at
        self.role = role
        self.kind = kind
        self.text = text
        self.attachments = attachments
        self.turnId = turnId
        self.sentInTurn = sentInTurn
        self.turnTerminal = turnTerminal
        self.hasWidgetPayload = hasWidgetPayload
        self.widgetId = widgetId
        self.widgetRev = widgetRev
    }

    public var effectiveTurnId: String? {
        if let t = turnId?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if let s = sentInTurn?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        return nil
    }

    public var effectiveWidgetDeduplicationKey: String {
        if let wid = widgetId?.trimmingCharacters(in: .whitespacesAndNewlines), !wid.isEmpty {
            return "wid:\\(wid)"
        }
        return "msg:\\(id)"
    }

    public var effectiveWidgetRevision: Int { widgetRev }

    public var isUser: Bool { role == "user" }
    public var isCompaction: Bool { (kind ?? "").lowercased() == "compaction" }
    public var isWidget: Bool { (kind ?? "").lowercased() == "widget" || hasWidgetPayload }
    public var displayText: String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum LunaMarkdownView {
    public static func simplifyLocalFileLinks(_ s: String) -> String { s }
}

\(streamCore)

\(inlineWidgetCore)

\(quoteCore)

var passed = 0
var failed = 0

func assertTrue(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)]\\n", stderr)
        failed += 1
    }
}

func assertEqual<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
    if actual == expected {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)]: expected=\\(expected), actual=\\(actual)\\n", stderr)
        failed += 1
    }
}

// MARK: - 1. 连续 Assistant 消息不粘连测试

do {
    // 1.1 上一轮流式已封口（turnTerminal=true），下一轮新 delta 必须新开独立气泡
    let sealedPrev = LunaStreamMessageSnapshot(
        id: "stream-t1-1",
        text: "第一轮汇报已完成，正在等待后续通知。",
        turnId: "turn-1",
        turnTerminal: true,
        atMs: 1000
    )
    let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
        lastMessage: sealedPrev,
        incomingDelta: "**已办成：** 第二轮自动唤醒汇报。",
        incomingTurnId: nil,
        needsParagraphBreak: false
    )
    assertEqual(
        "01-已封口流式消息不与下一轮粘连",
        decision,
        .createNewBubble(text: "**已办成：** 第二轮自动唤醒汇报。", turnId: nil)
    )
}

do {
    // 1.2 不同 turnId 的连续流式 delta 必须独立成气泡
    let activePrev = LunaStreamMessageSnapshot(
        id: "stream-t1-2",
        text: "第一轮回复正文。",
        turnId: "turn-A",
        turnTerminal: false,
        atMs: 1000
    )
    let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
        lastMessage: activePrev,
        incomingDelta: "第二轮回复正文。",
        incomingTurnId: "turn-B",
        needsParagraphBreak: false
    )
    assertEqual(
        "02-不同turnId强制新开独立气泡",
        decision,
        .createNewBubble(text: "第二轮回复正文。", turnId: "turn-B")
    )
}

do {
    // 1.3 同轮中间穿插工具调用后继续吐字，自动补空行分段，不无换行粘连
    let activeSameTurn = LunaStreamMessageSnapshot(
        id: "stream-t1-3",
        text: "第一步已完成。",
        turnId: "turn-C",
        turnTerminal: false,
        atMs: 1000
    )
    let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
        lastMessage: activeSameTurn,
        incomingDelta: "**已办成：** 第二步结果如下。",
        incomingTurnId: "turn-C",
        needsParagraphBreak: true
    )
    assertEqual(
        "03-同轮工具调用后自动补段落换行",
        decision,
        .appendToLast(mergedText: "第一步已完成。\\n\\n**已办成：** 第二步结果如下。", turnId: "turn-C")
    )
}

do {
    // 1.4 第一轮在 t=10000 落库，第二轮在 t=15000 启动流式输出，不能因 10 秒窗口误判第二轮已落库
    let serverMsgs: [LunaStreamMessageSnapshot] = [
        .init(id: "srv-1", text: "第一轮已落库汇报内容，状态一切正常。", turnId: "turn-1", turnTerminal: true, atMs: 10_000)
    ]
    let secondStream = LunaStreamMessageSnapshot(
        id: "stream-t1-second",
        text: "**已办成：** 第二轮刚吐出的新回复",
        turnId: "turn-2",
        turnTerminal: false,
        atMs: 15_000
    )
    assertTrue(
        "04-第二轮新流式不被第一轮落库消息误吞",
        LunaStreamBubbleCoordinator.shouldKeepStreamPlaceholder(secondStream, serverMessages: serverMsgs, nowMs: 16_000)
    )

    // 当第二轮也落库后，占位立即退役
    let serverMsgsAfter = serverMsgs + [
        .init(id: "srv-2", text: "**已办成：** 第二轮刚吐出的新回复，附带完整卡片。", turnId: "turn-2", turnTerminal: true, atMs: 17_000)
    ]
    assertTrue(
        "05-第二轮落库后占位准确清除",
        !LunaStreamBubbleCoordinator.shouldKeepStreamPlaceholder(secondStream, serverMessages: serverMsgsAfter, nowMs: 18_000)
    )
}

// MARK: - 2. SSE 刷新与交互卡片（Widget）防丢失测试

do {
    assertTrue("06-widget事件触发消息刷新", LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(rawType: "widget.created", kind: "widget", toolName: nil, isToolDone: false))
    assertTrue("07-show_widget工具完成触发消息刷新", LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(rawType: "tool_result", kind: "runtime", toolName: "show_widget", isToolDone: true))
    assertTrue("08-attach_file工具完成触发消息刷新", LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(rawType: "tool_end", kind: "runtime", toolName: "attach_file", isToolDone: true))
    assertTrue("09-普通只读工具不盲目触发刷新", !LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(rawType: "tool_result", kind: "runtime", toolName: "read_file", isToolDone: true))
}

do {
    // 2.1 连续两轮 Assistant 回复，第二轮带图片与纯 widget（先调 show_widget 再发正文），卡片必须绑定到第二轮且两轮独立成行
    let m1 = LunaMausMessage(id: "a1", at: 1000, role: "assistant", kind: "text", text: "第一轮状态汇总。", turnId: "t1", turnTerminal: true)
    let w2 = LunaMausMessage(id: "w2", at: 2000, role: "assistant", kind: "widget", text: nil, turnId: "t2", hasWidgetPayload: true)
    let m2 = LunaMausMessage(id: "a2", at: 2100, role: "assistant", kind: "text", text: "第二轮效果图已完成。", attachments: [.init(kind: "image", name: "preview.png")], turnId: "t2", turnTerminal: true)

    let rows = LunaInlineWidgetLayout.arrange([m1, w2, m2])
    assertEqual("10-连续两轮独立成两行不合并", rows.count, 2)
    assertEqual("11-第一轮不误挂第二轮卡片", rows[0].attachedWidgets.count, 0)
    assertEqual("12-第二轮精准挂载对应交互卡片", rows[1].attachedWidgets.map(\\.id), ["w2"])
}

do {
    // 2.2 复合消息（同一条消息同时带图片、正文和 widget）既保留正文气泡，又完整挂出自身 widget
    let composite = LunaMausMessage(
        id: "comp-1",
        at: 3000,
        role: "assistant",
        kind: "text",
        text: "方案已生成，请确认是否进入下一步。",
        attachments: [.init(kind: "image", name: "grid.png")],
        turnId: "t3",
        turnTerminal: true,
        hasWidgetPayload: true
    )
    let rows = LunaInlineWidgetLayout.arrange([composite])
    assertEqual("13-复合消息保留独立气泡行", rows.count, 1)
    assertEqual("14-复合消息正文完整保留", rows[0].message.id, "comp-1")
    assertEqual("15-复合消息自身widget自动挂出不丢失", rows[0].attachedWidgets.map(\\.id), ["comp-1"])
}

do {
    // 2.3 无 turnId 时，第一轮的 widget 紧跟第一轮后/前，不跨轮漂移到第二轮
    let w1 = LunaMausMessage(id: "w1", at: 1000, role: "assistant", kind: "widget", text: nil, turnId: nil, hasWidgetPayload: true)
    let m1 = LunaMausMessage(id: "a1", at: 1100, role: "assistant", kind: "text", text: "第一轮回复", turnId: nil)
    let m2 = LunaMausMessage(id: "a2", at: 2000, role: "assistant", kind: "text", text: "第二轮回复", turnId: nil)
    let rows = LunaInlineWidgetLayout.arrange([w1, m1, m2])
    assertEqual("16-无turnId卡片绑定紧随其后的第一条原文而非跨越到最后", rows[0].attachedWidgets.map(\\.id), ["w1"])
    assertEqual("17-第二轮不被抢走卡片", rows[1].attachedWidgets.count, 0)
}

// MARK: - 3. 引用功能可用性与引用草稿测试

do {
    // 3.1 后台子任务繁忙但当前线程已完成（turnTerminal 为 nil 或 true）时，已落库消息绝不误判为流式（从而保证引用按钮必现）
    let activeWhileOtherTaskBusy = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
        messageId: "srv-msg-100",
        isUser: false,
        turnTerminal: nil,
        isLatestMessage: true,
        isCurrentThreadJobActive: true
    )
    assertTrue("18-已落库消息turnTerminal为nil时不误判流式", !activeWhileOtherTaskBusy)

    let activeExplicitOpen = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
        messageId: "srv-msg-101",
        isUser: false,
        turnTerminal: false,
        isLatestMessage: true,
        isCurrentThreadJobActive: true
    )
    assertTrue("19-服务端显式turnTerminal为false且本线程活跃时识别为流式", activeExplicitOpen)

    let sealedStream = LunaStreamBubbleCoordinator.isMessageActivelyStreaming(
        messageId: "stream-msg-1",
        isUser: false,
        turnTerminal: true,
        isLatestMessage: true,
        isCurrentThreadJobActive: false
    )
    assertTrue("20-已封口stream占位不再阻断引用按钮", !sealedStream)
}

do {
    // 3.2 引用草稿生成与 Markdown 组装
    let draft = LunaChatQuoteDraft.make(
        messageId: "a2",
        senderLabel: "主助手",
        rawText: "**已办成：** 新版预览图已核验通过。\\n- 细节 1 已对齐",
        maxQuoteChars: 360
    )
    assertTrue("21-引用草稿成功构建", draft != nil)
    let md = draft?.composeMarkdown(with: "进入下一阶段") ?? ""
    assertTrue("22-引用Markdown包含引用前缀与回复正文", md.hasPrefix("> ") && md.contains("\\n\\n进入下一阶段"))

    let paras = LunaQuoteParagraphExtractor.extract(from: "> 原引用内容\\n\\n正文结论第一段\\n- 要点一")
    assertEqual("23-引用段落提取器正确拆出原引用与正文段落", paras.count, 3)
    assertEqual("24-首段识别为原引用标签", paras.first?.badge, "原引用")
}

do {
    // 3.3 同轮 attach_file（sentInTurn）+ show_widget + 正文完整聚合
    let img1 = LunaMausMessage(
        id: "att-1",
        role: "bot",
        kind: "text",
        text: "",
        attachments: [.init(kind: "image", name: "grid_a.jpg")],
        turnId: nil,
        sentInTurn: "turn-ep3"
    )
    let img2 = LunaMausMessage(
        id: "att-2",
        role: "bot",
        kind: "text",
        text: "",
        attachments: [.init(kind: "image", name: "grid_b.jpg")],
        turnId: nil,
        sentInTurn: "turn-ep3"
    )
    let widget = LunaMausMessage(
        id: "w-ep3",
        role: "bot",
        kind: "widget",
        text: "",
        turnId: nil,
        hasWidgetPayload: true
    )
    let body = LunaMausMessage(
        id: "body-ep3",
        role: "bot",
        kind: "text",
        text: "新版首尾帧拼图已附在上方，请确认。",
        turnId: "turn-ep3"
    )
    let rows = LunaInlineWidgetLayout.arrange([img1, img2, widget, body])
    assertEqual("25-同轮两张attach_file图片+卡片+正文聚合为1个完整气泡行", rows.count, 1)
    assertEqual("26-宿主消息为正文气泡", rows.first?.message.id, "body-ep3")
    assertEqual("27-两张attach_file图片完整归并至attachedMediaMessages", rows.first?.attachedMediaMessages.map(\\.id), ["att-1", "att-2"])
    assertEqual("28-确认卡片完整归并至attachedWidgets", rows.first?.attachedWidgets.map(\\.id), ["w-ep3"])

    // 无正文独立 attach_file 图片保留独立展示，不被吞掉
    let soloImg = LunaMausMessage(
        id: "solo-img",
        role: "bot",
        kind: "text",
        text: "",
        attachments: [.init(kind: "image", name: "solo.jpg")],
        turnId: nil,
        sentInTurn: "turn-solo"
    )
    let soloRows = LunaInlineWidgetLayout.arrange([soloImg])
    assertEqual("29-无正文独立attach_file图片保留原位独立展示", soloRows.map(\\.message.id), ["solo-img"])
}

// MARK: - 4. 防回归：fallback_text 卡片严格归并到文字结果下方 & 同 widget_id 严格去重

do {
    // 4.1 真实 OpenMausBot 场景：先调 show_widget（服务端自动填入 fallback_text），再输出文字结果 -> 必须归并到文字结果下方（结果在上 -> 按钮在下）
    let wWithFallback = LunaMausMessage(
        id: "w-fb-1",
        at: 1000,
        role: "bot",
        kind: "widget",
        text: "请选择下一步：确认继续 / 暂缓",
        turnId: "turn-fb",
        hasWidgetPayload: true,
        widgetId: "confirm-deploy"
    )
    let resultBody = LunaMausMessage(
        id: "body-fb-1",
        at: 1200,
        role: "bot",
        kind: "text",
        text: "分析结果已整理完毕，请确认是否继续。",
        turnId: "turn-fb"
    )
    let rows = LunaInlineWidgetLayout.arrange([wWithFallback, resultBody])
    assertEqual("30-带fallback_text的widget归并到文字结果下方仅1行", rows.count, 1)
    assertEqual("31-宿主必须是文字结果消息（结果在上）", rows.first?.message.id, "body-fb-1")
    assertEqual("32-确认按钮卡片紧跟文字结果下方（按钮在下）", rows.first?.attachedWidgets.map(\\.id), ["w-fb-1"])
}

do {
    // 4.2 同一 widget_id 在多条消息（如 update_widget / 缓存叠加）中出现两次 -> 严格去重只留最新 rev 的 1 张
    let wOld = LunaMausMessage(
        id: "w-dup-1",
        at: 2000,
        role: "bot",
        kind: "widget",
        text: "旧版卡片兜底文案",
        turnId: "turn-dup",
        hasWidgetPayload: true,
        widgetId: "same-card-id",
        widgetRev: 1
    )
    let body = LunaMausMessage(
        id: "body-dup-1",
        at: 2100,
        role: "bot",
        kind: "text",
        text: "结果已输出，请点下方按钮确认。",
        turnId: "turn-dup"
    )
    let wNew = LunaMausMessage(
        id: "w-dup-2",
        at: 2200,
        role: "bot",
        kind: "widget",
        text: "新版卡片兜底文案",
        turnId: "turn-dup",
        hasWidgetPayload: true,
        widgetId: "same-card-id",
        widgetRev: 2
    )
    let rows = LunaInlineWidgetLayout.arrange([wOld, body, wNew])
    assertEqual("33-同widget_id重复消息合并后仅1行", rows.count, 1)
    assertEqual("34-同widget_id严格去重只保留最新rev的1张卡片", rows.first?.attachedWidgets.map(\\.id), ["w-dup-2"])
}

do {
    // 4.3 复合消息与独立 widget 共用同一 widget_id 时全局仅保留最新 1 份，绝不出现两次
    let comp = LunaMausMessage(
        id: "comp-dup",
        at: 3000,
        role: "bot",
        kind: "text",
        text: "首段文字结果",
        turnId: "turn-mix",
        hasWidgetPayload: true,
        widgetId: "mix-wid",
        widgetRev: 1
    )
    let wLatest = LunaMausMessage(
        id: "w-mix-latest",
        at: 3100,
        role: "bot",
        kind: "widget",
        text: "兜底文案",
        turnId: "turn-mix",
        hasWidgetPayload: true,
        widgetId: "mix-wid",
        widgetRev: 2
    )
    let rows = LunaInlineWidgetLayout.arrange([comp, wLatest])
    let totalWidgets = rows.reduce(0) { $0 + $1.attachedWidgets.count }
    assertEqual("35-复合消息与独立widget同widget_id全局仅渲染1次", totalWidgets, 1)
    assertEqual("36-保留最新版本卡片", rows.first?.attachedWidgets.map(\\.id), ["w-mix-latest"])
}

// MARK: - 5. P1-1 锁屏/断网重连后独立尾流式气泡自动退役与 120s 兜底封口（防幽灵气泡）

do {
    let nowMs: Double = 2_000_000
    let activeBubble = LunaStreamMessageSnapshot(
        id: "stream-t1-abc",
        isUser: false,
        isWidget: false,
        text: "正在为你整理今日待办，目前已梳理出前半部分内容…",
        turnId: "turn-reconnect-1",
        turnTerminal: false,
        atMs: nowMs - 15_000
    )
    // 5.1 断线丢收尾事件，重连后服务端返回同 turnId 正式消息 -> 尾气泡立即退役
    let persistedByTurn = LunaStreamMessageSnapshot(
        id: "msg-server-901",
        isUser: false,
        isWidget: false,
        text: "今日待办已全部整理完成，共 5 项。",
        turnId: "turn-reconnect-1",
        turnTerminal: true,
        atMs: nowMs - 8_000
    )
    assertTrue(
        "37-断线重连后同turnId正式消息落库应立即退役独立尾气泡",
        LunaStreamBubbleCoordinator.shouldRetireActiveStreamBubble(
            activeBubble,
            lastEventAtMs: nowMs - 10_000,
            serverMessages: [persistedByTurn],
            nowMs: nowMs
        )
    )

    // 5.2 断线重连后服务端消息无 turnId，但时间戳不早于尾气泡发起时间 -> 尾气泡立即退役
    let activeNoTurn = LunaStreamMessageSnapshot(
        id: "stream-t1-noturn",
        isUser: false,
        isWidget: false,
        text: "半截未收尾内容",
        turnId: nil,
        turnTerminal: false,
        atMs: nowMs - 12_000
    )
    let persistedByTimestamp = LunaStreamMessageSnapshot(
        id: "msg-server-902",
        isUser: false,
        isWidget: false,
        text: "完整回复已保存",
        turnId: nil,
        turnTerminal: true,
        atMs: nowMs - 5_000
    )
    assertTrue(
        "38-无turnId时服务端新消息时间戳匹配应立即退役尾气泡",
        LunaStreamBubbleCoordinator.shouldRetireActiveStreamBubble(
            activeNoTurn,
            lastEventAtMs: nowMs - 9_000,
            serverMessages: [persistedByTimestamp],
            nowMs: nowMs
        )
    )

    // 5.3 锁屏/断网超 120s 无任何新事件，即使服务端尚未返回新消息 -> 兜底超时自动退役封口
    assertTrue(
        "39-超过120秒无新事件到达应兜底超时自动退役防幽灵气泡",
        LunaStreamBubbleCoordinator.shouldRetireActiveStreamBubble(
            activeBubble,
            lastEventAtMs: nowMs - 125_000,
            serverMessages: [],
            nowMs: nowMs
        )
    )

    // 5.4 正在正常持续输出中的长流式（总时长超120s但2秒前刚收到delta，且服务端无对应落库消息）-> 保留不误杀
    let longRunningBubble = LunaStreamMessageSnapshot(
        id: "stream-t1-long",
        isUser: false,
        isWidget: false,
        text: "正在持续输出长报告正文内容…",
        turnId: "turn-long-running",
        turnTerminal: false,
        atMs: nowMs - 140_000
    )
    let olderServerMsg = LunaStreamMessageSnapshot(
        id: "msg-server-old",
        isUser: false,
        isWidget: false,
        text: "上一轮很久以前的回复",
        turnId: "turn-prev",
        turnTerminal: true,
        atMs: nowMs - 300_000
    )
    assertTrue(
        "40-正常持续流式输出且未落库时不应误退役尾气泡",
        !LunaStreamBubbleCoordinator.shouldRetireActiveStreamBubble(
            longRunningBubble,
            lastEventAtMs: nowMs - 2_000,
            serverMessages: [olderServerMsg],
            nowMs: nowMs
        )
    )
}

print("\\n总计: \\(passed) 通过, \\(failed) 失败")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = fm.temporaryDirectory.appendingPathComponent("luna-stream-widget-quote-test-\(UUID().uuidString)")
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let testFile = tmpDir.appendingPathComponent("main.swift")
try harness.write(to: testFile, atomically: true, encoding: .utf8)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
proc.arguments = [testFile.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
