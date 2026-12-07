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

print("\\nSummary: \\(passed) passed, \\(failed) failed")
if failed > 0 { exit(1) }
"""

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
