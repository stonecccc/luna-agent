#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行真实生产代码 ChatImageComponents.swift 中的图片布局、缓存键标准化、
// 底部粘性锚点策略与带图乐观消息去重核心逻辑。
// 运行方式：swift Scripts/test_chat_image_scroll_stability.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Features/Chat/ChatImageComponents.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_CHAT_IMAGE_SCROLL_STABILITY_CORE"
let endMarker = "// END_CHAT_IMAGE_SCROLL_STABILITY_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation
import CoreGraphics

\(coreCode)

var passed = 0
var failed = 0

func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)] \\(detail)\\n", stderr)
        failed += 1
    }
}

// 1. 图片尺寸计算与边界钳制
let portraitPhone = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 1290, pixelHeight: 2796)
expect("竖屏手机长截图钳制在安全尺寸内",
       portraitPhone.width >= 120 && portraitPhone.width <= 230 && portraitPhone.height >= 110 && portraitPhone.height <= 220,
       "got \\(portraitPhone)")

let landscape = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 1920, pixelHeight: 1080)
expect("16:9 横图按比例缩放且不越界",
       landscape.width == 230 && landscape.height == 129,
       "got \\(landscape)")

let square = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 1000, pixelHeight: 1000)
expect("1:1 方图受 maxHeight 钳制",
       square.width == 220 && square.height == 220,
       "got \\(square)")

let ultraWide = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 4000, pixelHeight: 400)
expect("超宽图保持最小高度不塌陷",
       ultraWide.width == 230 && ultraWide.height == 110,
       "got \\(ultraWide)")

let invalidZero = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: 0, pixelHeight: 0)
expect("零尺寸回退到稳定占位尺寸", invalidZero == LunaChatImageLayoutMetrics.placeholderSize, "got \\(invalidZero)")

let invalidNaN = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: .nan, pixelHeight: .infinity)
expect("NaN/Infinity 回退到稳定占位尺寸", invalidNaN == LunaChatImageLayoutMetrics.placeholderSize, "got \\(invalidNaN)")

// 2. 缓存键标准化（上传路径 vs URL 编码 vs query 参数）
let uploadKey = LunaChatImageLayoutMetrics.normalizedCacheKey(
    urlOrPath: "/tmp/uploads/屏幕 截图 01.jpg",
    fallbackName: "fallback.jpg"
)
let serverUrlKey = LunaChatImageLayoutMetrics.normalizedCacheKey(
    urlOrPath: "/api/attachments/%E5%B1%8F%E5%B9%95%20%E6%88%AA%E5%9B%BE%2001.jpg?width=480&token=abc#frag",
    fallbackName: "fallback.jpg"
)
expect("上传本地路径与服务端编码URL命中同一缓存键", uploadKey == serverUrlKey && uploadKey == "屏幕 截图 01.jpg",
       "upload=\\(uploadKey), server=\\(serverUrlKey)")

let fallbackKey = LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: "   ", fallbackName: "photo.png")
expect("空路径回退到文件名", fallbackKey == "photo.png", "got \\(fallbackKey)")

// 3. 底部粘性锚点策略
let t0 = Date(timeIntervalSince1970: 1_700_000_000)
let stickyActive = t0.addingTimeInterval(5.0)
let stickyExpired = t0.addingTimeInterval(-1.0)
let noSuppress = Date.distantPast
let suppressActive = t0.addingTimeInterval(3.0)

expect("发图粘性窗口内忽略底部锚点虚假消失",
       LunaChatBottomAnchorPolicy.shouldIgnoreBottomDisappear(now: t0, stickyBottomUntil: stickyActive))
expect("发图粘性窗口过期后恢复正常离底判定",
       !LunaChatBottomAnchorPolicy.shouldIgnoreBottomDisappear(now: t0, stickyBottomUntil: stickyExpired))
expect("发图粘性窗口内即使 isNearBottom=false 也不误标未读蓝点",
       !LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(isNearBottom: false, now: t0, stickyBottomUntil: stickyActive))
expect("非粘性且离底时正常标未读蓝点",
       LunaChatBottomAnchorPolicy.shouldMarkUnreadBelow(isNearBottom: false, now: t0, stickyBottomUntil: stickyExpired))
expect("粘性窗口内自动触发贴底滚动",
       LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(isNearBottom: false, now: t0, stickyBottomUntil: stickyActive, suppressAutoScrollUntil: noSuppress, force: false))
expect("卡片跳转保护窗口内非强制滚动不抢滚",
       !LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(isNearBottom: true, now: t0, stickyBottomUntil: stickyActive, suppressAutoScrollUntil: suppressActive, force: false))
expect("强制滚动优先于跳转保护",
       LunaChatBottomAnchorPolicy.shouldAutoScrollToBottom(isNearBottom: false, now: t0, stickyBottomUntil: stickyExpired, suppressAutoScrollUntil: suppressActive, force: true))

// 3.1 打开会话初始贴底保护、历史异步落屏与切回前台贴底策略
expect("初始进入贴底保护期大于 1.5 秒以覆盖首帧懒加载布局",
       LunaChatBottomAnchorPolicy.initialEntryStickyDuration >= 1.5)

let hydrationDiff = LunaChatBottomAnchorPolicy.parseWatchKeyDiff(oldKey: "0||0|", newKey: "42|msg-42|0|")
expect("空列表到历史消息落屏识别为初始填充",
       hydrationDiff.isInitialHistoryHydration && hydrationDiff.countIncreased && hydrationDiff.lastIdChanged && hydrationDiff.hasScrollRelevantChange)

let uploadDiff = LunaChatBottomAnchorPolicy.parseWatchKeyDiff(oldKey: "42|msg-42|0|", newKey: "42|msg-42|0|batch-1")
expect("第 4 段上传批次变化正确识别",
       !uploadDiff.isInitialHistoryHydration && uploadDiff.pendingUploadChanged && uploadDiff.hasScrollRelevantChange)

let unchangedDiff = LunaChatBottomAnchorPolicy.parseWatchKeyDiff(oldKey: "42|msg-42|0|", newKey: "42|msg-42|0|")
expect("watchKey 无变化时不触发滚动", !unchangedDiff.hasScrollRelevantChange)

expect("首次历史异步加载完成且用户未上滑时强制贴底（即便弱网超过初始粘性期）",
       LunaChatBottomAnchorPolicy.shouldPinToBottomOnInitialHydration(isInitialHistoryHydration: true, hasUserScrolledUp: false, now: t0, suppressAutoScrollUntil: noSuppress))
expect("首次历史异步加载时若用户已手动上滑则绝不抢滚",
       !LunaChatBottomAnchorPolicy.shouldPinToBottomOnInitialHydration(isInitialHistoryHydration: true, hasUserScrolledUp: true, now: t0, suppressAutoScrollUntil: noSuppress))
expect("首次历史异步加载时若处于卡片跳转保护期则不抢滚",
       !LunaChatBottomAnchorPolicy.shouldPinToBottomOnInitialHydration(isInitialHistoryHydration: true, hasUserScrolledUp: false, now: t0, suppressAutoScrollUntil: suppressActive))

expect("切回前台时原本停在底部则自动贴底",
       LunaChatBottomAnchorPolicy.shouldPinToBottomOnForegroundReturn(isNearBottom: true, hasUserScrolledUp: false, now: t0, stickyBottomUntil: stickyExpired, suppressAutoScrollUntil: noSuppress))
expect("切回前台时若用户此前已上滑看历史则保持原位不拉回",
       !LunaChatBottomAnchorPolicy.shouldPinToBottomOnForegroundReturn(isNearBottom: false, hasUserScrolledUp: true, now: t0, stickyBottomUntil: stickyActive, suppressAutoScrollUntil: noSuppress))
expect("切回前台时若处于卡片跳转保护期则不抢滚",
       !LunaChatBottomAnchorPolicy.shouldPinToBottomOnForegroundReturn(isNearBottom: true, hasUserScrolledUp: false, now: t0, stickyBottomUntil: stickyActive, suppressAutoScrollUntil: suppressActive))

// 4. 带图乐观消息与服务端消息合并去重
let localImgWithText = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "修 bug，发图之后，会话框会没内容",
    atMs: 1_700_000_100_000,
    attachmentKeys: ["photo_770.jpg"]
)
let serverImgWithText = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "修 bug，发图之后，会话框会没内容",
    atMs: 1_700_000_102_500,
    attachmentKeys: ["photo_770.jpg", "photo_770.jpg"]
)
expect("带图+文字乐观消息准确匹配服务端已落库消息",
       LunaOptimisticMessageMatcher.isPersisted(local: localImgWithText, in: [serverImgWithText]))

let localImageOnly = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "",
    atMs: 1_700_000_200_000,
    attachmentKeys: ["img_only.jpg"]
)
let serverImageOnly = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "",
    atMs: 1_700_000_203_000,
    attachmentKeys: ["img_only.jpg"]
)
expect("纯图无文字乐观消息准确匹配服务端消息",
       LunaOptimisticMessageMatcher.isPersisted(local: localImageOnly, in: [serverImageOnly]))

let serverDifferentImage = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "修 bug，发图之后，会话框会没内容",
    atMs: 1_700_000_102_500,
    attachmentKeys: ["other_999.jpg"]
)
expect("同文字但不同附件不误判为同一条消息",
       !LunaOptimisticMessageMatcher.isPersisted(local: localImgWithText, in: [serverDifferentImage]))

let serverTooOld = LunaOptimisticMessageComparable(
    isUser: true,
    cleanText: "修 bug，发图之后，会话框会没内容",
    atMs: 1_700_000_300_000,
    attachmentKeys: ["photo_770.jpg"]
)
expect("时间差超过 120 秒不误合并",
       !LunaOptimisticMessageMatcher.isPersisted(local: localImgWithText, in: [serverTooOld]))

let serverAssistantSame = LunaOptimisticMessageComparable(
    isUser: false,
    cleanText: "修 bug，发图之后，会话框会没内容",
    atMs: 1_700_000_101_000,
    attachmentKeys: ["photo_770.jpg"]
)
expect("非用户消息不匹配用户乐观消息",
       !LunaOptimisticMessageMatcher.isPersisted(local: localImgWithText, in: [serverAssistantSame]))

// 5. 文件卡片稳定性与防拉扯策略
expect("Markdown 内联预览区固定高度在合理范围以防加载前后高度突变跳动",
       LunaChatFileCardStabilityPolicy.markdownPreviewFixedBodyHeight >= 150 && LunaChatFileCardStabilityPolicy.markdownPreviewFixedBodyHeight <= 200)
expect("内联预览轻量块数受控避免滚动掉帧",
       LunaChatFileCardStabilityPolicy.maxInlineMarkdownPreviewBlocks >= 4 && LunaChatFileCardStabilityPolicy.maxInlineMarkdownPreviewBlocks <= 8)
expect("通用文件卡片具备稳定最小高度",
       LunaChatFileCardStabilityPolicy.fileCardMinHeight >= 54)
expect("视频卡片固定高度一致避免点播跳动",
       LunaChatFileCardStabilityPolicy.videoCardFixedHeight == 176)

expect("流式输出期间暂缓自动拉取未缓存 Markdown 预览",
       !LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: true, isStreamingParent: true, hasCachedEntry: false))
expect("收起态不自动拉取 Markdown 预览",
       !LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: false, isStreamingParent: false, hasCachedEntry: false))
expect("已命中缓存不重复拉取 Markdown 预览",
       !LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: true, isStreamingParent: false, hasCachedEntry: true))
expect("展开且流式结束且未缓存时自动拉取预览",
       LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: true, isStreamingParent: false, hasCachedEntry: false))

expect("打开会话网络刷新无新增且已在底部时不重复抢滚",
       !LunaChatFileCardStabilityPolicy.shouldRecenterAfterThreadFetch(beforeCount: 20, afterCount: 20, beforeLastId: "m-20", afterLastId: "m-20", isNearBottom: true, hasUserScrolledUp: false))
expect("打开会话网络刷新首次落屏（0→N）正常滚底",
       LunaChatFileCardStabilityPolicy.shouldRecenterAfterThreadFetch(beforeCount: 0, afterCount: 20, beforeLastId: nil, afterLastId: "m-20", isNearBottom: true, hasUserScrolledUp: false))
expect("打开会话网络刷新发现新末条消息时正常滚底",
       LunaChatFileCardStabilityPolicy.shouldRecenterAfterThreadFetch(beforeCount: 20, afterCount: 21, beforeLastId: "m-20", afterLastId: "m-21", isNearBottom: true, hasUserScrolledUp: false))
expect("用户已手动上滑时网络刷新绝不抢滚",
       !LunaChatFileCardStabilityPolicy.shouldRecenterAfterThreadFetch(beforeCount: 20, afterCount: 21, beforeLastId: "m-20", afterLastId: "m-21", isNearBottom: false, hasUserScrolledUp: true))

print("\\nSummary: \\(passed) passed, \\(failed) failed")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = fm.temporaryDirectory.appendingPathComponent("luna-img-scroll-test-\(UUID().uuidString)")
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let harnessURL = tmpDir.appendingPathComponent("main.swift")
let binURL = tmpDir.appendingPathComponent("runner")
try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [harnessURL.path, "-o", binURL.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ 编译回归测试失败\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
