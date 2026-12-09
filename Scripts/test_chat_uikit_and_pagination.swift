#!/usr/bin/env swift
import Foundation

// 抽取并编译运行真实生产代码中的 P0 稳定卡片策略、P1 游标分页策略与 UICollectionView 底部锚点策略，
// 同时执行关键架构不变量静态核验。
// 运行方式：swift Scripts/test_chat_uikit_and_pagination.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func extractBlock(from relPath: String, begin: String, end: String) -> String {
    let url = rootURL.appendingPathComponent(relPath)
    guard let src = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取生产源码: \(url.path)\n", stderr)
        exit(1)
    }
    guard let s = src.range(of: begin), let e = src.range(of: end), s.upperBound < e.lowerBound else {
        fputs("❌ 未找到标记 \(begin) ... \(end) in \(relPath)\n", stderr)
        exit(1)
    }
    return String(src[s.upperBound..<e.lowerBound])
}

func readCore(_ relPath: String) -> String {
    let url = rootURL.appendingPathComponent(relPath)
    guard let src = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取生产源码: \(url.path)\n", stderr)
        exit(1)
    }
    return src.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
        .joined(separator: "\n")
}

let imageCore = readCore("Packages/LunaCore/Sources/LunaCore/LunaChatImageScrollStabilityCore.swift")
let collectionCore = readCore("Packages/LunaCore/Sources/LunaCore/LunaChatCollectionAnchorPolicy.swift")

// 架构级静态门禁检查
let chatViewSource = (try? String(contentsOf: rootURL.appendingPathComponent("Sources/Features/Chat/MausBotChatView.swift"), encoding: .utf8)) ?? ""
let mdReaderSource = (try? String(contentsOf: rootURL.appendingPathComponent("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift"), encoding: .utf8)) ?? ""
let collectionSource = (try? String(contentsOf: rootURL.appendingPathComponent("Sources/Features/Chat/LunaChatCollectionView.swift"), encoding: .utf8)) ?? ""

var staticFailed = 0
func staticExpect(_ name: String, _ ok: Bool) {
    if ok {
        print("✅ PASS [静态架构: \(name)]")
    } else {
        fputs("❌ FAIL [静态架构: \(name)]\n", stderr)
        staticFailed += 1
    }
}

staticExpect("外层会话页已彻底切断对 displayedCharCount 的监听", !chatViewSource.contains(".onChange(of: threadState.activeStreamBubble.displayedCharCount)"))
staticExpect("外层会话页已彻底切断对 messages.last?.displayText.count 的监听", !chatViewSource.contains(".onChange(of: messages.last?.displayText.count"))
staticExpect("iOS 端已接入 LunaChatCollectionView 真复用容器", chatViewSource.contains("LunaChatCollectionView("))
staticExpect("Markdown 报告卡默认状态接入策略折叠值", mdReaderSource.contains("LunaChatFileCardStabilityPolicy.markdownPreviewDefaultExpanded"))
staticExpect("P1-1 UIHostingConfiguration 绑定 .id(itemId) 防止复用串状态", collectionSource.contains("builder()\n                        .id(itemId)"))
staticExpect("P1-2 activeStream 按会话 ID 隔离防止跨会话流式串台", collectionSource.contains("case activeStream(String)") && chatViewSource.contains("id: .activeStream(tidSnap)"))
staticExpect("P1-3 命中顶部插历史立即解除贴底锁与近底态", collectionSource.contains("if let anchorId = prependAnchorId {\n                    // 只要命中顶部插入更早历史（含 oldAttrs 缺失回退分支），立刻解除贴底锁，防止 layoutSubviews 把视口拽回底部\n                    hasPerformedInitialPin = true\n                    cv.isPinnedToBottom = false\n                    updateNearBottomIfNeeded(false)"))
staticExpect("P0-1A 消息 signature 剥离高频抖动 progressSnapshot 防重入崩溃", !chatViewSource.contains("h.combine(progressSnapshot)"))
staticExpect("自动跟随场景功能已彻底移除", !chatViewSource.contains("LunaChatWorkspaceMode") && !chatViewSource.contains("workspaceRefreshTask"))
staticExpect("P2-3 语音通话结束刷新回调统一使用 defaultPageSize", !chatViewSource.contains("limit: 200, tail: 60"))

if staticFailed > 0 {
    exit(1)
}

let harnessCode = """
import Foundation
import CoreGraphics

\(imageCore)
\(collectionCore)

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

// MARK: - 1. P0 文件卡默认折叠与图片锁框策略
expect("Markdown 报告卡默认折叠", LunaChatFileCardStabilityPolicy.markdownPreviewDefaultExpanded == false)
expect("Markdown 折叠态紧凑高度为 52~60pt", LunaChatFileCardStabilityPolicy.markdownPreviewCompactHeight >= 52 && LunaChatFileCardStabilityPolicy.markdownPreviewCompactHeight <= 60)
expect("折叠态不自动拉取 Markdown 预览", !LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: false, isStreamingParent: false, hasCachedEntry: false))
expect("流式输出期间即便展开也不自动拉取未缓存预览", !LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: true, isStreamingParent: true, hasCachedEntry: false))
expect("用户展开且非流式、无缓存时允许拉取预览", LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(isExpanded: true, isStreamingParent: false, hasCachedEntry: false))

let metaBox = LunaChatFileCardStabilityPolicy.lockedImageBoxSize(metadataWidth: 1920, metadataHeight: 1080, cachedImageSize: nil)
expect("图片带服务端宽高元数据时首帧即按真实比例锁框", metaBox == CGSize(width: 230, height: 129), "got \\(metaBox)")
let cacheBox = LunaChatFileCardStabilityPolicy.lockedImageBoxSize(metadataWidth: nil, metadataHeight: nil, cachedImageSize: CGSize(width: 1000, height: 1000))
expect("无元数据但命中内存图缓存时按缓存图比例锁框", cacheBox == CGSize(width: 220, height: 220), "got \\(cacheBox)")
let fallbackBox = LunaChatFileCardStabilityPolicy.lockedImageBoxSize(metadataWidth: nil, metadataHeight: nil, cachedImageSize: nil)
expect("既无元数据又无缓存时锁定占位盒尺寸", fallbackBox == LunaChatImageLayoutMetrics.placeholderSize, "got \\(fallbackBox)")

// MARK: - 2. P1 游标分页策略（beforeId + limit=40 + 向后兼容）
expect("默认分页大小为 40", LunaChatPaginationPolicy.defaultPageSize == 40)
let initPath = LunaChatPaginationPolicy.buildInitialMessagesPath(threadId: "t-main")
expect("首屏路径同时携带 limit=40 与 tail=40 兼容新老网关", initPath == "/api/threads/t-main/messages?limit=40&compact=1&tail=40", "got \\(initPath)")
let olderPath = LunaChatPaginationPolicy.buildOlderMessagesPath(threadId: "t-main", beforeId: "msg-100")
expect("上滑分页路径正确携带 beforeId 与 limit=40", olderPath == "/api/threads/t-main/messages?limit=40&compact=1&beforeId=msg-100", "got \\(olderPath)")
let trickyCursor = "msg/100&evil=1#frag space"
let encodedOlderPath = LunaChatPaginationPolicy.buildOlderMessagesPath(threadId: "t-main", beforeId: trickyCursor)
let parsedOlderComps = URLComponents(string: encodedOlderPath)
let parsedBeforeId = parsedOlderComps?.queryItems?.first(where: { $0.name == "beforeId" })?.value
let hasInjectedEvil = parsedOlderComps?.queryItems?.contains(where: { $0.name == "evil" }) ?? true
expect("P2-2 buildOlderMessagesPath 用 URLComponents 安全编码特殊字符且无参数注入", parsedBeforeId == trickyCursor && !hasInjectedEvil, "path=\\(encodedOlderPath), parsed=\\(String(describing: parsedBeforeId))")

expect("后端显式返回 hasMore=false 时停止翻页", !LunaChatPaginationPolicy.resolveHasMore(responseHasMore: false, receivedCount: 40, requestedLimit: 40, oldestMessageId: "m1", previousOldestId: "m41", addedCount: 40))
expect("后端显式返回 hasMore=true 时继续翻页", LunaChatPaginationPolicy.resolveHasMore(responseHasMore: true, receivedCount: 25, requestedLimit: 40, oldestMessageId: "m1", previousOldestId: "m41", addedCount: 25, responseNextBeforeId: "m1"))
expect("噪声过滤后空页但 hasMore=true 且游标前移时允许继续续拉", LunaChatPaginationPolicy.resolveHasMore(responseHasMore: true, receivedCount: 0, requestedLimit: 40, oldestMessageId: "m41", previousOldestId: "m41", addedCount: 0, responseNextBeforeId: "m0-raw"))
expect("临时 ID (local-/stream-/live-) 绝不当作有效游标", !LunaChatPaginationPolicy.isValidCursorId("local-1") && !LunaChatPaginationPolicy.isValidCursorId("stream-2") && !LunaChatPaginationPolicy.isValidCursorId("live-turn-3") && LunaChatPaginationPolicy.isValidCursorId("msg-99"))
expect("老网关忽略 beforeId 返回重复页（addedCount=0）时自动收敛为无更多历史", !LunaChatPaginationPolicy.resolveHasMore(responseHasMore: nil, receivedCount: 40, requestedLimit: 40, oldestMessageId: "m41", previousOldestId: "m41", addedCount: 0))
expect("老网关不返回 hasMore 但收到满页新消息时允许继续翻页", LunaChatPaginationPolicy.resolveHasMore(responseHasMore: nil, receivedCount: 40, requestedLimit: 40, oldestMessageId: "m1", previousOldestId: "m41", addedCount: 40))
expect("老网关不返回 hasMore 且返回不足一页时收敛停止", !LunaChatPaginationPolicy.resolveHasMore(responseHasMore: nil, receivedCount: 12, requestedLimit: 40, oldestMessageId: "m1", previousOldestId: "m41", addedCount: 12))

let merged = LunaChatPaginationPolicy.mergeOlderIds(older: ["m1", "m2", "m3"], existing: ["m3", "m4", "m5"], idOf: { $0 })
expect("旧页前置合并去重并保持时间正序", merged.merged == ["m1", "m2", "m3", "m4", "m5"] && merged.addedCount == 2, "got \\(merged)")
let dupMerged = LunaChatPaginationPolicy.mergeOlderIds(older: ["m3", "m4"], existing: ["m3", "m4", "m5"], idOf: { $0 })
expect("全重复旧页合并 addedCount=0 且不改动原列表", dupMerged.merged == ["m3", "m4", "m5"] && dupMerged.addedCount == 0, "got \\(dupMerged)")

// P1-4: 后台刷新保留已翻历史前缀 & 短会话 hasMoreHistory 收敛
let pagedRefresh = LunaChatPaginationPolicy.mergeLatestPage(
    existingServer: ["m1", "m2", "m3"],
    incoming: ["m2", "m3", "m4", "m5"],
    hasLoadedOlderHistory: true,
    idOf: { $0 }
)
expect("P1-4 已翻页后后台刷新条数更大时仍按 ID 边界保留更早历史前缀", pagedRefresh.merged == ["m1", "m2", "m3", "m4", "m5"] && pagedRefresh.preservedEarlierPrefix, "got \\(pagedRefresh)")

let disjointPagedRefresh = LunaChatPaginationPolicy.mergeLatestPage(
    existingServer: ["m1", "m2"],
    incoming: ["m50", "m51"],
    hasLoadedOlderHistory: true,
    idOf: { $0 }
)
expect("P1-4 已翻页后新消息暴增无交集时仍保留已翻历史前缀", disjointPagedRefresh.merged == ["m1", "m2", "m50", "m51"] && disjointPagedRefresh.preservedEarlierPrefix, "got \\(disjointPagedRefresh)")

let shortThreadRefresh = LunaChatPaginationPolicy.mergeLatestPage(
    existingServer: ["m1", "m2", "m3"],
    incoming: ["m1", "m3"],
    hasLoadedOlderHistory: false,
    idOf: { $0 }
)
expect("P1-4 未翻页短会话从首条覆盖时直接采用最新服务端快照", shortThreadRefresh.merged == ["m1", "m3"] && !shortThreadRefresh.preservedEarlierPrefix, "got \\(shortThreadRefresh)")

let pagedReconcile = LunaChatPaginationPolicy.reconcilePaginationAfterLatestRefresh(
    hasLoadedOlderHistory: true,
    preservedEarlierPrefix: true,
    currentHasMore: true,
    currentNextBeforeId: "m1",
    responseHasMore: false,
    receivedCount: 15,
    requestedLimit: 40,
    mergedOldestServerId: "m1",
    responseNextBeforeId: "m20"
)
expect("P1-4 已翻页后 loadMessages 绝不倒退 nextBeforeId 或覆盖 hasMoreHistory", pagedReconcile.hasMore == true && pagedReconcile.nextBeforeId == "m1", "got \\(pagedReconcile)")

let shortReconcile = LunaChatPaginationPolicy.reconcilePaginationAfterLatestRefresh(
    hasLoadedOlderHistory: false,
    preservedEarlierPrefix: false,
    currentHasMore: true,
    currentNextBeforeId: "m1",
    responseHasMore: false,
    receivedCount: 14,
    requestedLimit: 40,
    mergedOldestServerId: "m1",
    responseNextBeforeId: "m1"
)
expect("P1-4 未翻页短会话刷新后直接收敛 hasMoreHistory=false", shortReconcile.hasMore == false && shortReconcile.nextBeforeId == "m1", "got \\(shortReconcile)")

// P1-5: 全噪声空页自动续拉与上限保护
expect("P1-5 连续空页自动续拉上限为 5", LunaChatPaginationPolicy.maxConsecutiveEmptyPages == 5)
expect("P1-5 空页+hasMore+游标前移+未超上限时继续自动续拉", LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(addedCount: 0, hasMore: true, previousCursor: "m100", nextCursor: "m60", consecutiveEmptyPages: 4))
expect("P1-5 达到连续空页上限(5)时强制停止续拉", !LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(addedCount: 0, hasMore: true, previousCursor: "m100", nextCursor: "m60", consecutiveEmptyPages: 5))
expect("P1-5 游标未严格前移时停止续拉", !LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(addedCount: 0, hasMore: true, previousCursor: "m100", nextCursor: "m100", consecutiveEmptyPages: 1))
expect("P1-5 hasMore=false 或已有新增消息时停止续拉", !LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(addedCount: 0, hasMore: false, previousCursor: "m100", nextCursor: "m60", consecutiveEmptyPages: 1) && !LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(addedCount: 3, hasMore: true, previousCursor: "m100", nextCursor: "m60", consecutiveEmptyPages: 1))

// MARK: - 3. P1 UICollectionView 底部锚定与无跳动补偿策略
expect("贴底距离精确计算", LunaChatCollectionAnchorPolicy.distanceFromBottom(contentHeight: 2000, contentOffsetY: 1300, viewportHeight: 700, bottomInset: 14) == 14)
expect("距离底部 80pt 内判定为贴底", LunaChatCollectionAnchorPolicy.isNearBottom(contentHeight: 2000, contentOffsetY: 1240, viewportHeight: 700, bottomInset: 14))
expect("用户上滑超过 80pt 判定为离底", !LunaChatCollectionAnchorPolicy.isNearBottom(contentHeight: 2000, contentOffsetY: 1100, viewportHeight: 700, bottomInset: 14))
expect("短列表 maxBottomOffsetY 钳制到 -topInset", LunaChatCollectionAnchorPolicy.maxBottomOffsetY(contentHeight: 200, viewportHeight: 700, topInset: 14, bottomInset: 14) == -14)
expect("长列表 maxBottomOffsetY 精确对齐内容底部", LunaChatCollectionAnchorPolicy.maxBottomOffsetY(contentHeight: 2000, viewportHeight: 700, topInset: 14, bottomInset: 14) == 1314)

expect("顶部插入更早消息准确识别原首条锚点", LunaChatCollectionAnchorPolicy.detectPrependAnchor(oldMessageIds: ["m41", "m42"], newMessageIds: ["m1", "m2", "m41", "m42"]) == "m41")
expect("尾部追加新消息不误判为顶部插入", LunaChatCollectionAnchorPolicy.detectPrependAnchor(oldMessageIds: ["m41", "m42"], newMessageIds: ["m41", "m42", "m43"]) == nil)
expect("尾部追加新消息准确识别", LunaChatCollectionAnchorPolicy.didAppendNewTailMessage(oldMessageIds: ["m41", "m42"], newMessageIds: ["m41", "m42", "m43"]))
expect("顶部插入旧消息不误判为尾部新消息", !LunaChatCollectionAnchorPolicy.didAppendNewTailMessage(oldMessageIds: ["m41", "m42"], newMessageIds: ["m1", "m41", "m42"]))

expect("用户主动滑到顶部 120pt 内触发游标分页", LunaChatCollectionAnchorPolicy.shouldTriggerLoadOlder(contentOffsetY: 60, topInset: 14, isUserScrolling: true, canLoadMore: true, isLoadingOlder: false))
expect("非用户滚动时不误触发顶部加载", !LunaChatCollectionAnchorPolicy.shouldTriggerLoadOlder(contentOffsetY: 0, topInset: 14, isUserScrolling: false, canLoadMore: true, isLoadingOlder: false))
expect("加载中不重复触发游标分页", !LunaChatCollectionAnchorPolicy.shouldTriggerLoadOlder(contentOffsetY: 0, topInset: 14, isUserScrolling: true, canLoadMore: true, isLoadingOlder: true))

let kbOffset = LunaChatCollectionAnchorPolicy.bottomPinnedOffsetAfterBoundsChange(oldBoundsHeight: 700, newBoundsHeight: 400, contentHeight: 2000, topInset: 14, bottomInset: 14, wasPinnedToBottom: true)
expect("键盘弹出缩小视口时贴底态自动跟底", kbOffset == 1614, "got \\(String(describing: kbOffset))")
let kbNoPin = LunaChatCollectionAnchorPolicy.bottomPinnedOffsetAfterBoundsChange(oldBoundsHeight: 700, newBoundsHeight: 400, contentHeight: 2000, topInset: 14, bottomInset: 14, wasPinnedToBottom: false)
expect("用户看历史时键盘弹出不强行拉回底部", kbNoPin == nil)

print("\\nSummary: \\(passed) passed, \\(failed) failed")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = fm.temporaryDirectory.appendingPathComponent("luna-chat-uikit-test-\(UUID().uuidString)")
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
    fputs("❌ 编译测试失败\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
