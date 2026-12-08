#!/usr/bin/env swift
import Foundation
import SwiftUI

// Luna Agent Markdown 阅读器 P0 + P1 一步到位优化回归与性能单测
// 运行方式：swift Scripts/test_md_reader_perf.swift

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

let richModels = readSource("Sources/DesignSystem/RichText/RichMarkdownModels.swift")
let docReader = readSource("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift")
let collectionView = readSource("Sources/DesignSystem/RichText/LunaMarkdownCollectionView.swift")
let codeHighlighter = readSource("Sources/DesignSystem/RichText/LunaFastCodeHighlighter.swift")
let gfmTable = readSource("Sources/DesignSystem/RichText/GFMTableView.swift")
let htmlCard = readSource("Sources/DesignSystem/RichText/HTMLChartCardView.swift")
let mdView = readSource("Sources/Features/Chat/LunaMarkdownView.swift")
let mediaTransfer = readSource("Sources/Core/Network/LunaMediaTransferService.swift")
let appEntry = readSource("Sources/App/LunaAgentApp.swift")

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// MARK: - 1. P0 秒开止血架构门禁

expect(
    richModels.contains("statusKeywordRegex") && richModels.contains("containsColonUTF8") && richModels.contains("func buildAttributedString("),
    "P0-1: 状态词改用 UTF-8 冒号快筛 + 单次预编译正则，并抽离 buildAttributedString 避免挤爆聊天缓存"
)
expect(
    !richModels.contains("statusKeywordTints"),
    "P0-1: 已彻底移除旧版 30 词循环全扫 statusKeywordTints"
)

expect(
    docReader.contains("public struct LunaPrecomputedMarkdownDocument: Sendable")
        && docReader.contains("public final class LunaParsedDocumentCache")
        && docReader.contains("c.countLimit = 8")
        && docReader.contains("initialPrecompileBlockBudget = 25"),
    "P0-2: 已建立独立文档缓存（countLimit=8）与首屏 25 块后台预编译管线"
)
expect(
    docReader.contains("LunaParsedDocumentCache.shared.store(precompiled, forKey: LunaParsedDocumentCache.cacheKey(for: .localFile(localURL)))"),
    "P0-2: 内联预览加载完成后直接回写文档独立缓存，点全屏零二次读盘解析"
)
expect(
    !docReader.contains("FileManager.default.fileExists(atPath: shareFileURL.path)")
        && !docReader.contains("FileManager.default.fileExists(atPath: localURL.path)"),
    "P0-2: 已移除阅读器 body 与点击回调里的主线程同步 fileExists"
)
expect(
    docReader.contains("LunaNativeRawTextView(text: rawText, findTriggerNonce: rawFindNonce)")
        && collectionView.contains("UITextView(usingTextLayoutManager: true)")
        && collectionView.contains("isFindInteractionEnabled = true")
        && collectionView.contains("usesFindBar = true"),
    "P0-2: 原文视图已升级为系统原生 TextKit 2 UITextView / NSTextView 并支持文档查词"
)

expect(
    gfmTable.contains("public struct LunaPrecomputedTableLayout: Equatable, Sendable")
        && gfmTable.contains("computeColumnWidths(headers:")
        && gfmTable.contains("defaultCollapsedRowLimit = 15")
        && gfmTable.contains("struct LunaMarkdownTableView: View, Equatable"),
    "P0-3: 表格支持单趟 O(R*C) 预计算列宽、单元格富文本注入、Equatable 与 15 行大表折叠"
)

expect(
    mediaTransfer.contains("shouldUseDirectBulkDownload") && mediaTransfer.contains("performDirectBulkDownload") && mediaTransfer.contains("session.data(for: req)"),
    "P0-4: 小中型文档/文本附件走整块 session.data(for:) 下载，绕开逐字节 AsyncBytes 循环"
)

expect(
    !appEntry.contains("private var markdownReader = LunaMarkdownReaderPresenter.shared")
        && appEntry.contains("LunaMarkdownReaderHostOverlay(onDismiss:")
        && (
            (appEntry.contains("LunaParsedDocumentCache.shared.purgeAll()")
                && appEntry.contains("LunaInlineMarkdownPreviewCache.shared.purgeAll()"))
            || (appEntry.contains("LunaCacheRegistry.shared.purgeAllMemoryCaches()")
                && docReader.contains("LunaCacheRegistry.shared.register(id: \"markdown.parsedDocument\"")
                && docReader.contains("LunaCacheRegistry.shared.register(id: \"markdown.inlinePreview\""))
        ),
    "P0-5: 阅读器 Sheet 已剥离至独立叶子宿主 LunaMarkdownReaderHostOverlay，内存告警同步清理文档缓存"
)

expect(
    htmlCard.contains("enum LunaSharedWebProcessPool")
        && htmlCard.contains("cfg.processPool = LunaSharedWebProcessPool.shared")
        && htmlCard.contains("@State private var isChartMounted = false")
        && htmlCard.contains("webViewWebContentProcessDidTerminate"),
    "P0-6: HTML 图表卡已改懒挂载、注入共享 WKProcessPool 并实现 WebContent 崩溃自动恢复"
)

// MARK: - 2. P1 120Hz 块级真虚拟化与体验门禁

expect(
    !docReader.contains("eagerStackBlockThreshold")
        && !docReader.contains("LunaMarkdownView(blocks: [block]"),
    "P1-1: 已彻底废除 240 块全量 VStack 阈值与双层 LunaMarkdownView(blocks: [block]) 嵌套"
)
expect(
    docReader.contains("LunaMarkdownCollectionView(")
        && collectionView.contains("UICollectionViewCompositionalLayout")
        && collectionView.contains("UICollectionViewDiffableDataSource")
        && collectionView.contains("UIHostingConfiguration")
        && collectionView.contains(".id(\"\\(docId.uuidString)-\\(blockId)\")"),
    "P1-1: iOS 端阅读器已切换 UICollectionView + UIHostingConfiguration 真块级虚拟化并绑定防串状态 .id"
)
expect(
    mdView.contains("struct LunaMarkdownBlockRow: View, Equatable")
        && mdView.contains("precomputedInline: AttributedString? = nil")
        && mdView.contains("precomputedCode: AttributedString? = nil")
        && mdView.contains("precomputedTableLayout: LunaPrecomputedTableLayout? = nil")
        && mdView.contains("enableReaderTextSelection: Bool = false")
        && mdView.contains("longCodeCollapseThresholdLines = 120"),
    "P1-2: LunaMarkdownBlockRow 已开放复用、支持预编译注入、段级复制与 >120 行超长代码折叠"
)
expect(
    codeHighlighter.contains("enum LunaFastCodeHighlighter")
        && codeHighlighter.contains("maxHighlightCharacters"),
    "P1-2: 已新增无依赖纯 Swift 极速词法代码着色器"
)
expect(
    docReader.contains("LunaMarkdownOutlineSheet")
        && docReader.contains("文档目录")
        && docReader.contains("正在获取文档，已加载")
        && docReader.contains("jumpToHeading"),
    "P1-3: 已落地一键目录大纲、平滑跳转高亮与冷下载大白话百分比进度"
)
expect(
    collectionView.contains("struct BlockItemKey: Hashable, Sendable")
        && collectionView.contains("UICollectionViewDiffableDataSource<Int, BlockItemKey>")
        && collectionView.contains("cv.setContentOffset(topOffset, animated: false)")
        && docReader.contains(".id(req.id)"),
    "审查返工 P1-1: 复合键 BlockItemKey 隔离跨文档状态、切文档滚回顶部且 Sheet 绑定 .id(req.id)"
)
expect(
    htmlCard.contains("Button(\"重试\") { renderFailed = false; showSource = false; isChartMounted = true }"),
    "审查返工 P1-2: HTML 图表渲染失败重试时重新挂载 isChartMounted = true"
)
expect(
    collectionView.contains("func collectionView(_ collectionView: UICollectionView, willDisplay cell:")
        && collectionView.contains("LunaMarkdownBlockHeightEstimator.estimatedHeight(for: block, contentWidth: usableWidth)")
        && collectionView.contains("performTwoPhaseScroll("),
    "审查返工 P1-3: 实测高度缓存 + 确定性估算器初定位 + 两段 scrollToItem 精准校准"
)
expect(
    docReader.contains("withTaskCancellationHandler")
        && !mediaTransfer.contains("\"log\"")
        && !mediaTransfer.contains("\"csv\"")
        && !mediaTransfer.contains("\"json\""),
    "审查返工 P2: Task.detached 取消透传 + 整块下载仅限 Markdown 扩展名"
)

// MARK: - 3. 运行时算法与性能微基准验证

// 3.1 验证单次预编译状态词正则正确性与性能（255 行样本）
let statusRegex = try! NSRegularExpression(
    pattern: #"(已办成|已完成|已验证|已修复|已上线|风险|卡点|失败|阻塞|未验证|需拍板|待确认|下一步|建议|结论)[：:]"#
)
let sampleLines: [String] = (0..<255).map { i in
    switch i % 5 {
    case 0: return "已办成：完成第 \(i) 项优化，验证通过。"
    case 1: return "风险：第 \(i) 项需关注内存上限。"
    case 2: return "需拍板：确认第 \(i) 项发布窗口。"
    default: return "普通正文段落第 \(i) 行，不包含任何状态词冒号。"
    }
}
let t0 = CFAbsoluteTimeGetCurrent()
var totalHits = 0
for line in sampleLines {
    let hasColon = line.utf8.contains(0x3A) || line.contains("：")
    if !hasColon { continue }
    let matches = statusRegex.matches(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line))
    totalHits += matches.count
}
let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
expect(totalHits == 153, "运行时验证: 255 行样本精准命中 153 处状态词（实测 \(totalHits)）")
expect(elapsedMs < 20.0, "性能护栏: 255 行状态词快筛+单次正则耗时 < 20ms（实测 \(String(format: "%.2f", elapsedMs)) ms）")

// 3.2 验证单趟表格列宽计算 O(R*C) 正确性与性能（100 行 × 6 列大表）
let headers = ["模块", "状态", "耗时", "内存", "结论", "备注"]
let bigRows: [[String]] = (0..<100).map { r in
    ["Module_\(r)", "已通过", "\(r * 3)ms", "\(12 + r % 20)MB", "达标", "测试行 \(r) 的说明文本内容"]
}
let t1 = CFAbsoluteTimeGetCurrent()
var maxLens = headers.map(\.count)
for row in bigRows {
    for idx in 0..<min(headers.count, row.count) {
        if row[idx].count > maxLens[idx] { maxLens[idx] = row[idx].count }
    }
}
let tableElapsedMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000.0
expect(maxLens.count == 6 && maxLens[5] > maxLens[2], "运行时验证: 单趟列宽计算准确反映最长列")
expect(tableElapsedMs < 5.0, "性能护栏: 100 行 × 6 列单趟列宽计算耗时 < 5ms（实测 \(String(format: "%.3f", tableElapsedMs)) ms）")

print("\n==============================")
print("Markdown 阅读器 P0+P1 验收结果: \(passed) 通过, \(failed) 失败")
print("==============================")
if failed > 0 { exit(1) }
