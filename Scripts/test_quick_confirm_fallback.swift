#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行真实生产代码 ChatQuickConfirmFallbackComponents.swift 中的 LunaQuickConfirmFallbackDetector
// 运行方式：swift Scripts/test_quick_confirm_fallback.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Features/Chat/ChatQuickConfirmFallbackComponents.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_QUICK_CONFIRM_FALLBACK_CORE"
let endMarker = "// END_QUICK_CONFIRM_FALLBACK_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation

\(coreCode)

var passed = 0
var failed = 0

func assertTrigger(
    _ name: String,
    text: String,
    hasImagePreview: Bool = false,
    isUser: Bool = false,
    isWidget: Bool = false,
    isStreaming: Bool = false,
    hasAttachedWidget: Bool = false,
    isLatestMeaningfulMessage: Bool = true,
    expected: Bool
) {
    let actual = LunaQuickConfirmFallbackDetector.shouldTrigger(
        text: text,
        hasImagePreview: hasImagePreview,
        isUser: isUser,
        isWidget: isWidget,
        isStreaming: isStreaming,
        hasAttachedWidget: hasAttachedWidget,
        isLatestMeaningfulMessage: isLatestMeaningfulMessage
    )
    if actual != expected {
        fputs("❌ FAIL [\\(name)]: expected=\\(expected), actual=\\(actual)\\n", stderr)
        failed += 1
    } else {
        print("✅ PASS [\\(name)]: \\(actual)")
        passed += 1
    }
}

// --- 正向触发用例 ---
assertTrigger("01-明确需拍板", text: "方案已经整理好了，**需拍板：**直接推送还是先本地保留。", expected: true)
assertTrigger("02-请确认", text: "以上是本次修改清单，请确认无误后我开始打包。", expected: true)
assertTrigger("03-满意的话", text: "首版封面已生成，满意的话我就继续做后续镜头。", expected: true)
assertTrigger("04-要不要", text: "要不要现在顺手把测试环境也一起重启？", expected: true)
assertTrigger("05-是否继续", text: "第一步排查完毕，是否继续执行清理操作。", expected: true)
assertTrigger("06-可以吗", text: "按这个排期推进可以吗", expected: true)
assertTrigger("07-没问题的话", text: "没问题的话我现在就提交代码。", expected: true)
assertTrigger("08-附带预览图无文案", text: "", hasImagePreview: true, expected: true)
assertTrigger("09-附带预览图普通文案", text: "这是最新的首页截图。", hasImagePreview: true, expected: true)
assertTrigger("10-纯中文问号结尾", text: "你看这版文案节奏怎么样？", expected: true)
assertTrigger("11-问号后带括号推荐附注", text: "现在直接发版上线吗？（推荐）", expected: true)
assertTrigger("12-方案A与方案B对比", text: "这里有两个选择：方案A 轻量改动，方案B 重构底层。", expected: true)
assertTrigger("13-预览关键词", text: "我先发一版预览给你过目。", expected: true)

// --- 反向防误触用例 ---
assertTrigger("14-普通陈述性完工汇报", text: "**已办成：** 已完成编译验证并上传新版本，当前线上运行正常。", expected: false)
assertTrigger("15-已有服务端widget时不触发", text: "请确认是否继续？", hasAttachedWidget: true, expected: false)
assertTrigger("16-流式生成中不触发", text: "请确认是否继续？", isStreaming: true, expected: false)
assertTrigger("17-非最后一条消息不触发", text: "请确认是否继续？", isLatestMeaningfulMessage: false, expected: false)
assertTrigger("18-用户消息不触发", text: "要不要继续？", isUser: true, expected: false)
assertTrigger("19-独立widget消息不触发", text: "请确认？", isWidget: true, expected: false)
assertTrigger("20-纯代码块内问号不误触", text: "```swift\\nlet x = a ? b : c\\n```", expected: false)
assertTrigger("21-纯URL末尾问号不误触", text: "https://example.com/report?", expected: false)
assertTrigger("22-空消息无图不触发", text: "   \\n  ", hasImagePreview: false, expected: false)

func assertEqual<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
    if actual != expected {
        fputs("❌ FAIL [\\(name)]: expected=\\(expected), actual=\\(actual)\\n", stderr)
        failed += 1
    } else {
        print("✅ PASS [\\(name)]: \\(actual)")
        passed += 1
    }
}

// --- 状态机防闪退 / 抗刷新回归用例 ---

// 23. 历史存在旧未点服务端卡片时，绝不封杀最新已完成回复的兜底胶囊
do {
    let rows: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "old-w1", isUser: false, isWidget: true, hasVisibleContent: true),
        .init(id: "u1", isUser: true, renderedText: "检查仓库隐私"),
        .init(id: "a1", isUser: false, renderedText: "清理补丁已经备好，要不要现在合入？")
    ]
    let res = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: .init())
    assertEqual("23-历史旧卡片不误杀最新兜底胶囊", res.activeMessageId, "a1")
    assertEqual("23b-历史旧卡片场景正确锁存", res.nextLatch.latchedMessageId, "a1")
}

// 24. 锁存后出现幽灵空消息、压缩分隔、或后台未落库流式占位时，胶囊必须常驻不闪退
do {
    let baseRows: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "开始"),
        .init(id: "a1", isUser: false, renderedText: "请确认是否直接发布上线？")
    ]
    let r1 = LunaQuickConfirmFallbackResolver.resolve(rows: baseRows, latch: .init())
    assertEqual("24a-首次触发锁存a1", r1.activeMessageId, "a1")

    let refreshedRows = baseRows + [
        .init(id: "c1", isUser: false, isCompaction: true, hasVisibleContent: false),
        .init(id: "ghost-1", isUser: false, hasVisibleContent: false, renderedText: ""),
        .init(id: "stream-bg-1", isUser: false, isStreamingPlaceholder: true, hasVisibleContent: true, renderedText: "后台同步中…")
    ]
    let r2 = LunaQuickConfirmFallbackResolver.resolve(rows: refreshedRows, latch: r1.nextLatch)
    assertEqual("24b-刷新含空消息与流式占位仍常驻a1", r2.activeMessageId, "a1")
    assertEqual("24c-锁存ID未被清掉", r2.nextLatch.latchedMessageId, "a1")
}

// 25. 仅当用户主动点击按钮后才消失，且后续刷新不再死灰复燃
do {
    let rows: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "看下"),
        .init(id: "a1", isUser: false, renderedText: "没问题的话我就直接推上去。")
    ]
    let r1 = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: .init())
    assertEqual("25a-点击前显示a1", r1.activeMessageId, "a1")

    var latch = r1.nextLatch
    latch.dismiss(messageId: "a1")
    let r2 = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: latch)
    assertEqual("25b-点击后立即消失", r2.activeMessageId, nil)

    let r3 = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: r2.nextLatch)
    assertEqual("25c-后续刷新不再复现", r3.activeMessageId, nil)
}

// 26. 仅当用户在a1之后发送新消息后，旧胶囊才消失
do {
    let rows1: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "a1", isUser: false, renderedText: "是否继续执行？")
    ]
    let r1 = LunaQuickConfirmFallbackResolver.resolve(rows: rows1, latch: .init())
    assertEqual("26a-发送前常驻a1", r1.activeMessageId, "a1")

    let rows2 = rows1 + [
        .init(id: "u2", isUser: true, renderedText: "继续")
    ]
    let r2 = LunaQuickConfirmFallbackResolver.resolve(rows: rows2, latch: r1.nextLatch)
    assertEqual("26b-用户发新消息后解除锁存", r2.activeMessageId, nil)
    assertEqual("26c-锁存已清空", r2.nextLatch.latchedMessageId, nil)
}

// 27. 服务端延迟为当前消息补发卡片时自动让位，避免重复按钮
do {
    let rows1: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "a1", isUser: false, renderedText: "请拍板方案A还是方案B")
    ]
    let r1 = LunaQuickConfirmFallbackResolver.resolve(rows: rows1, latch: .init())
    assertEqual("27a-卡片到达前先兜底显示a1", r1.activeMessageId, "a1")

    let rows2: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "a1", isUser: false, renderedText: "请拍板方案A还是方案B", hasAttachedWidget: true)
    ]
    let r2 = LunaQuickConfirmFallbackResolver.resolve(rows: rows2, latch: r1.nextLatch)
    assertEqual("27b-本条附着服务端卡片后自动让位", r2.activeMessageId, nil)
}

// 28. 更新的已完成机器人回复到达时接棒重新评估
do {
    let rows1: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "a1", isUser: false, renderedText: "要不要现在合并？")
    ]
    let r1 = LunaQuickConfirmFallbackResolver.resolve(rows: rows1, latch: .init())
    assertEqual("28a-旧回复锁存a1", r1.activeMessageId, "a1")

    let rows2 = rows1 + [
        .init(id: "a2", isUser: false, renderedText: "**已办成：** 全部流程已完成并验证通过。")
    ]
    let r2 = LunaQuickConfirmFallbackResolver.resolve(rows: rows2, latch: r1.nextLatch)
    assertEqual("28b-新已完成陈述回复接棒后隐藏旧胶囊", r2.activeMessageId, nil)

    let rows3 = rows2 + [
        .init(id: "a3", isUser: false, renderedText: "下一步要推上 TestFlight 吗？")
    ]
    let r3 = LunaQuickConfirmFallbackResolver.resolve(rows: rows3, latch: r2.nextLatch)
    assertEqual("28c-新需确认回复接棒锁存a3", r3.activeMessageId, "a3")
}

// MARK: - 任务详情页最新轮次交互卡片与「等待回复」防误标回归用例

// 29. 截图真实场景：旧轮次卡片未点，用户直接打字回复 "a"，助手交付 "已办成" + 计划 2/2 完成，服务端残留 waiting-on-you -> 必须解除红标
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "a0", isUser: false, renderedText: "请选择方案 A 或方案 B"),
        .init(id: "w0", isUser: false, isWidget: true, isPendingActionableWidget: true),
        .init(id: "u1", isUser: true, renderedText: "a"),
        .init(id: "a1", isUser: false, renderedText: "已办成：个人库自动备份已按方案 A 改造上线并实测通过，现在在家离线时照常本机归档、不再报红打扰，等连回公司网络会自动补传。")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true,
        doneSteps: 2,
        totalSteps: 2
    )
    assertEqual("29a-旧卡片不再算待处理", eval.activePendingWidgetIds, [])
    assertEqual("29b-最新轮次无待展示卡片", eval.latestRoundWidgetIds, [])
    assertEqual("29c-已完成任务解除红色等待回复", eval.isAwaitingUserReply, false)
    assertEqual("29d-标记已清理服务端陈旧残留", eval.clearedStaleServerAwaiting, true)
}

// 30. 单轮子任务：用户发 1 条指令，助手返回文本 + 交互卡片 -> 详情页必须提取出该卡片并保持等待回复
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "帮我检查方案"),
        .init(id: "w1", isUser: false, isWidget: true, turnId: "t1", isPendingActionableWidget: true),
        .init(id: "a1", isUser: false, turnId: "t1", renderedText: "请点选下方方案确认")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true
    )
    assertEqual("30a-单轮卡片正确识别为待处理", eval.activePendingWidgetIds, ["w1"])
    assertEqual("30b-单轮卡片纳入最新轮次展示", eval.latestRoundWidgetIds, ["w1"])
    assertEqual("30c-单轮有待点卡片保持等待回复", eval.isAwaitingUserReply, true)
}

// 31. 用户本地刚点击最新轮次卡片提交，服务端尚未同步 -> 立即解除红标，但保留卡片原位显示回执
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "帮我检查方案"),
        .init(id: "w1", isUser: false, isWidget: true, turnId: "t1", isPendingActionableWidget: false, isLocallyResolvedWidget: true),
        .init(id: "a1", isUser: false, turnId: "t1", renderedText: "请点选下方方案确认")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true
    )
    assertEqual("31a-已点击卡片不再待处理", eval.activePendingWidgetIds, [])
    assertEqual("31b-原位保留展示已提交回执", eval.latestRoundWidgetIds, ["w1"])
    assertEqual("31c-立即解除红色等待回复", eval.isAwaitingUserReply, false)
}

// 32. 自动化定时任务（无用户消息）：旧 turnId 卡片被新 turnId 的已完成结论覆盖 -> 过期卡片不再触发等待回复
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "w1", isUser: false, isWidget: true, turnId: "turn-1", isPendingActionableWidget: true),
        .init(id: "a2", isUser: false, turnId: "turn-2", renderedText: "已办成：故障已自动自愈恢复正常。")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true
    )
    assertEqual("32a-旧turn卡片被覆盖", eval.activePendingWidgetIds, [])
    assertEqual("32b-旧turn卡片不再展示", eval.latestRoundWidgetIds, [])
    assertEqual("32c-新turn已办成后解除等待回复", eval.isAwaitingUserReply, false)
}

// 33. 交付正文虽以「已办成」开头，但结尾仍在追问「需拍板」 -> 不误清等待回复
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "先检查仓库"),
        .init(id: "a1", isUser: false, renderedText: "已办成：初检已完成。\\n需拍板：是否现在执行清理并推上 TestFlight？")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true,
        doneSteps: 2,
        totalSteps: 2
    )
    assertEqual("33-含需拍板追问时保持等待回复", eval.isAwaitingUserReply, true)
}

// 34. 用户刚发出新回复但助手尚未产出新内容，服务端残留 waiting-on-you -> 解除红标
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "a1", isUser: false, renderedText: "请确认是否继续？"),
        .init(id: "u2", isUser: true, renderedText: "没问题，继续")
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true
    )
    assertEqual("34-用户已回复后解除等待回复", eval.isAwaitingUserReply, false)
}

// 35. 消息尚未加载完成（空列表）但服务端声明等待回复 -> 暂信服务端，避免过早消标
do {
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: [],
        serverClaimsAwaitingUser: true
    )
    assertEqual("35-空消息列表暂信服务端状态", eval.isAwaitingUserReply, true)
}

// 36. 已归档/已关闭线程即使残留卡片与服务端标志 -> 永远不标等待回复
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "w1", isUser: false, isWidget: true, isPendingActionableWidget: true)
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true,
        isArchivedOrClosed: true
    )
    assertEqual("36-已关闭线程不标等待回复", eval.isAwaitingUserReply, false)
}

// 37. 多轮任务中，第 1 轮旧卡片过期，第 2 轮新卡片有效 -> 只展示并激活第 2 轮卡片
do {
    let msgs: [LunaTaskMessageInteractionSnapshot] = [
        .init(id: "w1", isUser: false, isWidget: true, isPendingActionableWidget: true),
        .init(id: "u1", isUser: true, renderedText: "a"),
        .init(id: "a1", isUser: false, renderedText: "请二次确认发布范围"),
        .init(id: "w2", isUser: false, isWidget: true, isPendingActionableWidget: true)
    ]
    let eval = LunaLatestRoundInteractionResolver.evaluate(
        messages: msgs,
        serverClaimsAwaitingUser: true
    )
    assertEqual("37a-只激活第2轮新卡片", eval.activePendingWidgetIds, ["w2"])
    assertEqual("37b-只展示第2轮新卡片", eval.latestRoundWidgetIds, ["w2"])
    assertEqual("37c-保持等待回复", eval.isAwaitingUserReply, true)
}

// 38. 同轮已存在独立服务端 widget，紧跟着又输出一条问句正文 -> 兜底确认胶囊必须让位，杜绝同一个事出两次按钮
do {
    let rows: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "帮我出方案"),
        .init(id: "w1", isUser: false, isWidget: true, hasVisibleContent: true),
        .init(id: "a1", isUser: false, renderedText: "方案已经整理好，请确认是否继续？")
    ]
    let res = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: .init())
    assertEqual("38-同轮已有独立widget时不重复弹兜底按钮", res.activeMessageId, nil)
    assertEqual("38b-同轮已有独立widget时清空latch", res.nextLatch.latchedMessageId, nil)
}

// 39. 同轮前一条消息已附着服务端 widget，后面又补了一条带问号的补充说明 -> 兜底确认胶囊立即让位，不双重弹出
do {
    let rows: [LunaQuickConfirmRowSnapshot] = [
        .init(id: "u1", isUser: true, renderedText: "开始检查"),
        .init(id: "a1", isUser: false, renderedText: "结果已生成", hasAttachedWidget: true),
        .init(id: "a2", isUser: false, renderedText: "如需补充备注可以直接告诉我，要不要现在推进？")
    ]
    let res = LunaQuickConfirmFallbackResolver.resolve(rows: rows, latch: .init(latchedMessageId: "a2"))
    assertEqual("39-同轮前一条已附着widget时不重复弹兜底按钮", res.activeMessageId, nil)
    assertEqual("39b-自动解除旧latch", res.nextLatch.latchedMessageId, nil)
}

// 40-44: 兜底多选编号识别与一键全选指令生成
do {
    let sample = "下面有 3 个可并行推进的优化项：\\n1. **语音转文字修复**：清理旧地址覆盖并补齐 URL 归一化\\n2. **设置页瘦身**：一级页收敛到 6-7 项\\n3. **看板状态修复**：排除 waiting-on-you 误判\\n老板想先上哪几个？"
    let opts = LunaQuickConfirmFallbackDetector.extractMultiSelectOptions(from: sample)
    assertEqual("40-识别3个编号并列可选项", opts.count, 3)
    assertEqual("40b-首项标题去粗体与冒号后简洁干净", opts.first?.label, "语音转文字修复")
    let allCmd = LunaQuickConfirmFallbackDetector.buildMultiSelectCommand(options: opts, selectedIndices: Set([1, 2, 3]))
    assertEqual("41-全选生成一键全选指令", allCmd.contains("全选执行") && allCmd.contains("1、2、3"), true)
    let partialCmd = LunaQuickConfirmFallbackDetector.buildMultiSelectCommand(options: opts, selectedIndices: Set([1, 3]))
    assertEqual("42-勾选子集生成精准编号与标题指令", partialCmd.contains("1、3") && partialCmd.contains("语音转文字修复") && partialCmd.contains("看板状态修复"), true)

    let circled = "可以选以下几个方向：\\n① 瘦身设置页\\n② 整合统一连接\\n老板要哪几个？"
    let circledOpts = LunaQuickConfirmFallbackDetector.extractMultiSelectOptions(from: circled)
    assertEqual("43-兼容圆圈序号①②提取", circledOpts.count, 2)

    let nonQuestionReport = "本次已完成 3 项改动：\\n1. 修复编译警告\\n2. 补齐单测\\n3. 更新文档。"
    assertEqual("44-纯完工汇报编号列表不误触多选条", LunaQuickConfirmFallbackDetector.extractMultiSelectOptions(from: nonQuestionReport).count, 0)
}

print("\\nSummary: \\(passed) passed, \\(failed) failed")
if failed > 0 { exit(1) }
"""

// 静态校验 WidgetCard 自动全选/取消全选能力已落地
let widgetCardURL = rootURL.appendingPathComponent("Sources/Features/Chat/LunaWidgetCardView.swift")
let widgetCardSource = (try? String(contentsOf: widgetCardURL, encoding: .utf8)) ?? ""
guard widgetCardSource.contains("collectEditableCheckboxFields") && widgetCardSource.contains("widget.checkboxSelectAll") else {
    fputs("❌ FAIL [45-LunaWidgetCardView 缺少 >=2 个 Checkbox 自动全选/取消全选按钮]\n", stderr)
    exit(1)
}
print("✅ PASS [45-LunaWidgetCardView 具备 >=2 个 Checkbox 自动全选/取消全选按钮]")

let tempDir = fm.temporaryDirectory.appendingPathComponent("luna-quick-confirm-test-\(UUID().uuidString)")
try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let harnessFile = tempDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessFile, atomically: true, encoding: .utf8)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
proc.arguments = [harnessFile.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
