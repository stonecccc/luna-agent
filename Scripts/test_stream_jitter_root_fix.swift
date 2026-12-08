#!/usr/bin/env swift
import Foundation

// Luna Agent（iOS / Mac 端）聊天界面流式输出零抖动回归单测（P0-1~P0-3 + P1-1~P1-4）
// 运行方式：swift Scripts/test_stream_jitter_root_fix.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readText(_ rel: String) -> String {
    let url = rootURL.appendingPathComponent(rel)
    guard let s = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取文件: \(url.path)\n", stderr)
        exit(1)
    }
    return s
}

let cvSrc = readText("Sources/Features/Chat/LunaChatCollectionView.swift")
let actionsSrc = readText("Sources/Features/Chat/MausBotChatView+WorkspaceAndActions.swift")
let chatSrc = readText("Sources/Features/Chat/MausBotChatView.swift")
let storeSrc = readText("Sources/Stores/LunaMausBotStore.swift")
let chatStoreSrc = readText("Sources/Stores/LunaChatStore.swift")
let sseSrc = readText("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift")
let mdSrc = readText("Sources/Features/Chat/LunaMarkdownView.swift")
let tableSrc = readText("Sources/DesignSystem/RichText/GFMTableView.swift")

var passed = 0
var failed = 0

func expect(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

expect("01 P0-1 UIHostingConfiguration 锁定顶左对齐并切断布局隐式动画", cvSrc.contains(".frame(maxWidth: .infinity, alignment: .topLeading)") && cvSrc.contains("tx.disablesAnimations = true"))
expect("02 P0-1 layoutSubviews 使用 CATransaction 禁用动画且双向覆盖增高与缩高", cvSrc.contains("CATransaction.setDisableActions(true)") && cvSrc.contains("abs(newContentHeight - oldContentHeight) > 0.5") && cvSrc.contains("isAdjustingBottomOffset"))
expect("03 P0-1 pinToBottomIfPinned 守卫 !cv.isDecelerating 且异步 RunLoop 合并防重入", cvSrc.contains("!cv.isDecelerating") && cvSrc.contains("pendingBottomPinScheduled"))
expect("04 P0-1 流式吐字降频至 24Hz 且流式气泡内头像静默 animated: false", actionsSrc.contains("minimumInterval: 1.0 / 24.0") && actionsSrc.contains("animated: false,"))
expect("05 P0-2 LunaActiveStreamBubbleState 隔离 lastUpdatedAtMs 等高频字段为 @ObservationIgnored", chatStoreSrc.contains("@ObservationIgnored public private(set) var lastUpdatedAtMs") && chatStoreSrc.contains("@ObservationIgnored public private(set) var cleanedTargetText") && chatStoreSrc.contains("public private(set) var needsPacingTick: Bool = false"))
expect("06 P0-2 父视图 MausBotChatView 不再在 body 调用 activeStreamBubble.isStale()", !chatSrc.contains("activeStreamBubble.isStale()"))
expect("07 P0-2 SSE delta 合并窗口调优至 36ms 且灵动岛仅跃迁刷新", sseSrc.contains("LunaSSEDeltaCoalescer(windowMs: 36)") && sseSrc.contains("hadVisibleTextBefore"))
expect("08 P0-3 LunaMarkdownView 移除流式态 .geometryGroup() 并下线逐帧 withAnimation 末字渲染", !mdSrc.contains(".geometryGroup()") && !mdSrc.contains("LunaMarkdownView.LunaStreamingTailTextView("))
expect("09 P1-1 流式表格锁定固定等宽 116pt 列宽", tableSrc.contains("var isStreaming: Bool = false") && tableSrc.contains("Array(repeating: CGFloat(116), count: headers.count)") && mdSrc.contains("isStreaming: isStreamingTail"))
expect("10 P1-1 未闭合 file:// 链接、尾段 callout、首行语言名代码块均具备防突变保护", mdSrc.contains("hasUnclosedMarkdownFileLink") && mdSrc.contains("isClosedParagraph") && mdSrc.contains("blockStream && codeLines.isEmpty"))
expect("11 P1-2 CollectionView Coordinator 具备实测高度缓存 measuredHeights", cvSrc.contains("measuredHeights: [LunaChatCollectionItemID: CGFloat]") && cvSrc.contains("willDisplay cell:"))
expect("12 P1-3 流式气泡底部预留 20pt 轻态栏防收尾弹跳", actionsSrc.contains(".frame(height: 20, alignment: .leading)"))
expect("13 P1-4 macOS 流式滚底改为无动画跟底 animated: false", actionsSrc.contains("scrollToBottom(proxy, animated: false, throttled: true, minThrottleInterval: 0.09)"))

print("\nStream Jitter Root Fix Summary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
