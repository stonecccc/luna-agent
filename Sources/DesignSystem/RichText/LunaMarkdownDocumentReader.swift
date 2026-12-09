import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - 1. 后台预编译文档模型、独立分舱缓存与 Markdown 文档识别

/// 后台预编译后的只读文档快照：所有行内富文本、代码着色、表格列宽/单元格与目录大纲均在后台线程完成，主线程仅做纯数据绑定。
public struct LunaPrecomputedMarkdownDocument: Sendable {
    public let rawText: String
    public let blocks: [LunaRichBlock]
    public let inlineAttributedByBlockId: [Int: AttributedString]
    public let codeHighlightedByBlockId: [Int: AttributedString]
    public let tableLayoutsByBlockId: [Int: LunaPrecomputedTableLayout]
    public let headings: [LunaMarkdownHeadingItem]
    public let shareFileURL: URL?
    public let canShareFile: Bool
    public let isFullyPrecomputed: Bool
    public let revision: Int

    public init(
        rawText: String,
        blocks: [LunaRichBlock],
        inlineAttributedByBlockId: [Int: AttributedString],
        codeHighlightedByBlockId: [Int: AttributedString],
        tableLayoutsByBlockId: [Int: LunaPrecomputedTableLayout],
        headings: [LunaMarkdownHeadingItem],
        shareFileURL: URL?,
        canShareFile: Bool,
        isFullyPrecomputed: Bool,
        revision: Int = 1
    ) {
        self.rawText = rawText
        self.blocks = blocks
        self.inlineAttributedByBlockId = inlineAttributedByBlockId
        self.codeHighlightedByBlockId = codeHighlightedByBlockId
        self.tableLayoutsByBlockId = tableLayoutsByBlockId
        self.headings = headings
        self.shareFileURL = shareFileURL
        self.canShareFile = canShareFile
        self.isFullyPrecomputed = isFullyPrecomputed
        self.revision = revision
    }
}

/// 长文档独立 LRU 缓存（与聊天主屏 600 条 InlineMarkdownCache 严格分舱隔离，最多 8 篇 / 8MB，响应内存告警自动清理）。
public final class LunaParsedDocumentCache: @unchecked Sendable {
    public static let shared = LunaParsedDocumentCache()

    private final class Box: NSObject {
        let document: LunaPrecomputedMarkdownDocument
        init(_ document: LunaPrecomputedMarkdownDocument) { self.document = document }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 8
        c.totalCostLimit = 8 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "markdown.parsedDocument", cache: c)
        return c
    }()

    private init() {}

    public func document(forKey key: String) -> LunaPrecomputedMarkdownDocument? {
        guard !key.isEmpty else { return nil }
        return cache.object(forKey: key as NSString)?.document
    }

    public func store(_ document: LunaPrecomputedMarkdownDocument, forKey key: String) {
        guard !key.isEmpty else { return }
        let estimatedCost = max(4096, document.rawText.utf8.count * 4 + document.blocks.count * 256)
        cache.setObject(Box(document), forKey: key as NSString, cost: estimatedCost)
    }

    public func remove(forKey key: String) {
        guard !key.isEmpty else { return }
        cache.removeObject(forKey: key as NSString)
    }

    public func purgeAll() {
        cache.removeAllObjects()
    }

    public static func cacheKey(for source: LunaMarkdownReaderRequest.Source) -> String {
        switch source {
        case .localFile(let url):
            return "file|\(url.standardizedFileURL.path)"
        case .remoteURL(let url):
            return "url|\(url.absoluteString.lowercased())"
        case .inlineText(let text):
            return "inline|\(text.utf8.count)|\(text.hashValue)"
        }
    }
}

/// 后台预编译管线：先编译首屏 25 块立刻上屏（<16ms 主线程预算），剩余块在低优先级后台补齐。
public enum LunaMarkdownPrecompiler {
    public static let initialPrecompileBlockBudget = 25

    public nonisolated static func extractHeadings(from blocks: [LunaRichBlock]) -> [LunaMarkdownHeadingItem] {
        var result: [LunaMarkdownHeadingItem] = []
        for block in blocks {
            if case .heading(let id, let level, let text) = block, level >= 1 && level <= 3 {
                let cleanTitle = InlineMarkdownCache.stripResidualMarkers(text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanTitle.isEmpty {
                    result.append(LunaMarkdownHeadingItem(id: id, level: level, title: cleanTitle))
                }
            }
        }
        return result
    }

    public nonisolated static func precompileInitial(
        rawText: String,
        blocks: [LunaRichBlock]? = nil,
        shareFileURL: URL?,
        canShareFile: Bool
    ) -> LunaPrecomputedMarkdownDocument {
        let resolvedBlocks: [LunaRichBlock]
        if let blocks {
            resolvedBlocks = blocks
        } else {
            let cleaned = LunaMarkdownDocumentReaderSheet.stripLeadingYAMLFrontmatter(rawText)
            resolvedBlocks = LunaMarkdownView.parseBlocks(cleaned, isStreaming: false)
        }
        let headings = extractHeadings(from: resolvedBlocks)
        let limit = min(resolvedBlocks.count, initialPrecompileBlockBudget)
        var inlines: [Int: AttributedString] = [:]
        var codes: [Int: AttributedString] = [:]
        var tables: [Int: LunaPrecomputedTableLayout] = [:]
        inlines.reserveCapacity(limit)

        for idx in 0..<limit {
            compileSingleBlock(resolvedBlocks[idx], inlines: &inlines, codes: &codes, tables: &tables)
        }

        return LunaPrecomputedMarkdownDocument(
            rawText: rawText,
            blocks: resolvedBlocks,
            inlineAttributedByBlockId: inlines,
            codeHighlightedByBlockId: codes,
            tableLayoutsByBlockId: tables,
            headings: headings,
            shareFileURL: shareFileURL,
            canShareFile: canShareFile,
            isFullyPrecomputed: limit >= resolvedBlocks.count,
            revision: 1
        )
    }

    public nonisolated static func precompileRemaining(
        from initial: LunaPrecomputedMarkdownDocument
    ) -> LunaPrecomputedMarkdownDocument {
        guard !initial.isFullyPrecomputed else { return initial }
        var inlines = initial.inlineAttributedByBlockId
        var codes = initial.codeHighlightedByBlockId
        var tables = initial.tableLayoutsByBlockId
        inlines.reserveCapacity(initial.blocks.count)

        for block in initial.blocks {
            if Task.isCancelled { return initial }
            if inlines[block.id] != nil || codes[block.id] != nil || tables[block.id] != nil {
                continue
            }
            compileSingleBlock(block, inlines: &inlines, codes: &codes, tables: &tables)
        }

        return LunaPrecomputedMarkdownDocument(
            rawText: initial.rawText,
            blocks: initial.blocks,
            inlineAttributedByBlockId: inlines,
            codeHighlightedByBlockId: codes,
            tableLayoutsByBlockId: tables,
            headings: initial.headings,
            shareFileURL: initial.shareFileURL,
            canShareFile: initial.canShareFile,
            isFullyPrecomputed: true,
            revision: initial.revision + 1
        )
    }

    private nonisolated static func compileSingleBlock(
        _ block: LunaRichBlock,
        inlines: inout [Int: AttributedString],
        codes: inout [Int: AttributedString],
        tables: inout [Int: LunaPrecomputedTableLayout]
    ) {
        switch block {
        case .heading(let id, _, let text),
             .paragraph(let id, let text),
             .bullet(let id, _, _, let text),
             .checklist(let id, _, _, let text),
             .quote(let id, let text),
             .callout(let id, _, _, let text):
            let cleaned = text.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(text) : text
            inlines[id] = InlineMarkdownCache.buildAttributedString(for: cleaned, highlightStatusKeywords: true)
        case .code(let id, let lang, let code, _):
            let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count <= LunaMarkdownBlockRow.longCodeCollapseThresholdLines {
                codes[id] = LunaFastCodeHighlighter.highlight(code, language: lang)
            }
        case .table(let id, let headers, _, let rows):
            tables[id] = LunaPrecomputedTableLayout.precompute(headers: headers, rows: rows, isFullScreen: false)
        case .divider, .chart, .htmlView, .mermaid:
            break
        }
    }
}

public enum LunaMarkdownDocumentDetector {
    public static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]

    public static func isMarkdownFile(name: String?, mimeType: String? = nil, urlOrPath: String? = nil) -> Bool {
        if let mime = mimeType?.lowercased(), mime.contains("markdown") {
            return true
        }
        if let name, !name.isEmpty {
            let ext = ((name as NSString).pathExtension).lowercased()
            if markdownExtensions.contains(ext) { return true }
        }
        if let raw = urlOrPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if let url = URL(string: raw), isMarkdownURL(url) { return true }
            let clean = raw.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? raw
            let ext = ((clean as NSString).pathExtension).lowercased()
            if markdownExtensions.contains(ext) { return true }
        }
        return false
    }

    public static func isMarkdownURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if markdownExtensions.contains(ext) { return true }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = comps.queryItems {
            for item in items {
                let key = item.name.lowercased()
                guard ["file", "filename", "name", "path", "doc"].contains(key),
                      let val = item.value?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else { continue }
                let qExt = ((val as NSString).pathExtension).lowercased()
                if markdownExtensions.contains(qExt) { return true }
            }
        }
        return false
    }

    public static func displayTitle(for url: URL, preferredTitle: String? = nil) -> String {
        if let preferred = preferredTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty {
            return preferred
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let qName = comps.queryItems?.first(where: { ["filename", "name", "file"].contains($0.name.lowercased()) })?.value,
           !qName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let base = (qName as NSString).lastPathComponent
            return (base.removingPercentEncoding ?? base).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let rawName = url.lastPathComponent
        let decoded = (rawName.removingPercentEncoding ?? rawName).trimmingCharacters(in: .whitespacesAndNewlines)
        if !decoded.isEmpty && decoded != "/" { return decoded }
        return "Markdown 文档"
    }
}

public enum LunaTextEncodingDecoder {
    /// 优先按 UTF-8（含 BOM 剥离）解码，失败时依次回退 GB18030 / GBK / Big5 / UTF-16，彻底避免中文乱码。
    public static func decode(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }

        var payload = data
        // 1. UTF-8 BOM (EF BB BF)
        if payload.count >= 3, payload[0] == 0xEF, payload[1] == 0xBB, payload[2] == 0xBF {
            payload = payload.dropFirst(3)
            if let s = String(data: payload, encoding: .utf8) { return normalizeNewlines(s) }
        }

        // 2. 严格 UTF-8 优先
        if let s = String(data: payload, encoding: .utf8) {
            return normalizeNewlines(s)
        }

        // 3. UTF-16 BOM
        if payload.count >= 2,
           (payload[0] == 0xFF && payload[1] == 0xFE) || (payload[0] == 0xFE && payload[1] == 0xFF),
           let s = String(data: payload, encoding: .utf16) {
            return normalizeNewlines(s)
        }

        // 4. 中文常见编码回退（GB18030 → GBK → Big5 → UTF-16LE/BE）
        let cfEncodings: [CFStringEncodings] = [.GB_18030_2000, .GBK_95, .big5]
        for cfEnc in cfEncodings {
            let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue))
            if let s = String(data: payload, encoding: String.Encoding(rawValue: nsEnc)) {
                return normalizeNewlines(s)
            }
        }
        if let s = String(data: payload, encoding: .utf16LittleEndian) { return normalizeNewlines(s) }
        if let s = String(data: payload, encoding: .utf16BigEndian) { return normalizeNewlines(s) }

        // 5. 最终容错 UTF-8，确保绝不空白
        return normalizeNewlines(String(decoding: payload, as: UTF8.self))
    }

    private static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

// MARK: - 2. 全局 Markdown 文档阅读器请求与协调器

public struct LunaMarkdownReaderRequest: Identifiable, Equatable {
    public enum Source: Equatable {
        case localFile(URL)
        case remoteURL(URL)
        case inlineText(String)
    }

    public let id = UUID()
    public let title: String
    public let source: Source

    public init(title: String, source: Source) {
        self.title = title
        self.source = source
    }
}

@MainActor
@Observable
public final class LunaMarkdownReaderPresenter {
    public static let shared = LunaMarkdownReaderPresenter()
    public var activeRequest: LunaMarkdownReaderRequest? = nil
    private init() {}

    /// 打开已下载到本地的 Markdown 文件。
    public func openLocalFile(url: URL, title: String? = nil) {
        dismissKeyboardIfNeeded()
        let displayTitle = LunaMarkdownDocumentDetector.displayTitle(for: url, preferredTitle: title)
        activeRequest = LunaMarkdownReaderRequest(title: displayTitle, source: .localFile(url))
    }

    /// 打开远程 HTTP/HTTPS Markdown 链接（自动带网关鉴权或公开下载，并按 UTF-8 解码）。
    public func openRemoteURL(_ url: URL, title: String? = nil) {
        dismissKeyboardIfNeeded()
        let displayTitle = LunaMarkdownDocumentDetector.displayTitle(for: url, preferredTitle: title)
        activeRequest = LunaMarkdownReaderRequest(title: displayTitle, source: .remoteURL(url))
    }

    /// 直接打开内存中的 Markdown 文本。
    public func openInlineMarkdown(_ markdown: String, title: String = "Markdown 文档") {
        dismissKeyboardIfNeeded()
        activeRequest = LunaMarkdownReaderRequest(title: title, source: .inlineText(markdown))
    }

    /// 如果 URL 指向 .md / .markdown 文档，拦截并用内置带格式阅读器打开；返回 true 表示已接管。
    @discardableResult
    public func openIfMarkdownURL(_ url: URL, title: String? = nil) -> Bool {
        guard LunaMarkdownDocumentDetector.isMarkdownURL(url) else { return false }

        if url.isFileURL {
            openLocalFile(url: url, title: title)
            return true
        }

        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            openRemoteURL(url, title: title)
            return true
        }

        // 支持聊天中的相对网关路径，如 /api/attachments/xxx.md
        let raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.scheme == nil, raw.hasPrefix("/") {
            let base = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
            if !base.isEmpty, let fullURL = URL(string: base + raw) {
                openRemoteURL(fullURL, title: title)
                return true
            }
        }
        return false
    }

    public func dismiss() {
        activeRequest = nil
    }

    private func dismissKeyboardIfNeeded() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

// MARK: - 2.5 独立根层 Sheet 宿主（彻底隔离 LunaRootTabView，开关文档零根树重绘）

public struct LunaMarkdownReaderHostOverlay: View {
    @Bindable private var markdownReader = LunaMarkdownReaderPresenter.shared
    public var onDismiss: () -> Void

    public init(onDismiss: @escaping () -> Void = {}) {
        self.onDismiss = onDismiss
    }

    public var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .sheet(item: $markdownReader.activeRequest, onDismiss: onDismiss) { req in
                LunaMarkdownDocumentReaderSheet(request: req) {
                    markdownReader.dismiss()
                }
                .id(req.id)
            }
    }
}

// MARK: - 3. 原生带格式 Markdown 文档阅读器视图（iOS UICollectionView 真虚拟化 / macOS 虚拟化列表）

public struct LunaMarkdownDocumentReaderSheet: View {
    public let request: LunaMarkdownReaderRequest
    public let onDismiss: () -> Void

    private enum DisplayMode: Equatable {
        case formatted
        case rawSource
    }

    private enum LoadState {
        case loading(progress: Double?, statusText: String)
        case loaded(LunaPrecomputedMarkdownDocument)
        case failed(message: String, fallbackWebURL: URL?)
    }

    @State private var displayMode: DisplayMode = .formatted
    @State private var loadState: LoadState
    @State private var reloadToken = 0
    @State private var nestedBrowserRequest: LunaInAppBrowserRequest? = nil
    @State private var showOutlineSheet = false
    @State private var scrollCommand: LunaMarkdownScrollCommand? = nil
    @State private var highlightedBlockId: Int? = nil
    @State private var rawFindNonce: Int = 0
    @State private var copiedFullTextToast = false

    public init(request: LunaMarkdownReaderRequest, onDismiss: @escaping () -> Void) {
        self.request = request
        self.onDismiss = onDismiss
        // 命中文档独立缓存时首帧直接呈现排版正文，零闪烁转圈、零二次读盘
        let key = LunaParsedDocumentCache.cacheKey(for: request.source)
        if let cached = LunaParsedDocumentCache.shared.document(forKey: key) {
            self._loadState = State(initialValue: .loaded(cached))
        } else {
            self._loadState = State(initialValue: .loading(progress: nil, statusText: "正在打开文档…"))
        }
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch loadState {
                case .loading(let progress, let statusText):
                    loadingView(progress: progress, statusText: statusText)
                case .loaded(let doc):
                    if displayMode == .formatted {
                        formattedReaderBody(document: doc)
                    } else {
                        rawSourceReaderBody(rawText: doc.rawText)
                    }
                case .failed(let message, let fallbackWebURL):
                    failedView(message: message, fallbackWebURL: fallbackWebURL)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LunaColors.background)
            .navigationTitle(request.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        LunaHaptics.light()
                        onDismiss()
                    }
                }

                // 严格遵守苹果 PM 8 条：右侧主操作按钮 ≤ 3 枚（目录 / 原文排版切换 / 更多菜单）
                if case .loaded(let doc) = loadState {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if displayMode == .formatted, !doc.headings.isEmpty {
                            Button {
                                LunaHaptics.selection()
                                showOutlineSheet = true
                            } label: {
                                Image(systemName: "list.bullet.indent")
                            }
                            .accessibilityLabel("查看文档目录")
                        }

                        Button {
                            LunaHaptics.selection()
                            withAnimation(.easeInOut(duration: 0.16)) {
                                displayMode = (displayMode == .formatted) ? .rawSource : .formatted
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: displayMode == .formatted ? "doc.plaintext" : "doc.richtext")
                                    .font(.caption.weight(.semibold))
                                Text(displayMode == .formatted ? "原文" : "排版")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(LunaColors.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(displayMode == .formatted ? "切换为原文视图" : "切换为排版视图")

                        Menu {
                            if doc.canShareFile, let shareFileURL = doc.shareFileURL {
                                ShareLink(item: shareFileURL, preview: SharePreview(request.title)) {
                                    Label("分享文档", systemImage: "square.and.arrow.up")
                                }
                            } else {
                                ShareLink(item: doc.rawText, preview: SharePreview(request.title)) {
                                    Label("分享文档", systemImage: "square.and.arrow.up")
                                }
                            }

                            Button {
                                LunaHaptics.light()
                                LunaClipboard.copy(doc.rawText)
                                copiedFullTextToast = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(1600))
                                    copiedFullTextToast = false
                                }
                            } label: {
                                Label(copiedFullTextToast ? "已复制全文" : "复制全文", systemImage: copiedFullTextToast ? "checkmark" : "doc.on.doc")
                            }

                            if displayMode == .rawSource {
                                Button {
                                    LunaHaptics.selection()
                                    rawFindNonce += 1
                                } label: {
                                    Label("在原文中查找", systemImage: "magnifyingglass")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多操作")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if copiedFullTextToast {
                    Text("已复制全文")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .padding(.bottom, 22)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: copiedFullTextToast)
        }
        .tint(LunaColors.accent)
        .lunaAdaptiveSheetFrame(minWidth: 700, minHeight: 620)
        .environment(\.openURL, OpenURLAction { url in
            if LunaMarkdownReaderPresenter.shared.openIfMarkdownURL(url) {
                return .handled
            }
            #if os(iOS)
            if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                nestedBrowserRequest = LunaInAppBrowserRequest(url: url)
                return .handled
            }
            #endif
            return .systemAction
        })
        #if os(iOS)
        .sheet(item: $nestedBrowserRequest) { req in
            LunaSafariSheetView(url: req.url) { nestedBrowserRequest = nil }
                .ignoresSafeArea()
        }
        #endif
        .sheet(isPresented: $showOutlineSheet) {
            if case .loaded(let doc) = loadState {
                LunaMarkdownOutlineSheet(headings: doc.headings) { heading in
                    showOutlineSheet = false
                    jumpToHeading(heading)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .task(id: "\(request.id.uuidString)-\(reloadToken)") {
            await loadDocument()
        }
    }

    private func jumpToHeading(_ heading: LunaMarkdownHeadingItem) {
        LunaHaptics.selection()
        let nextNonce = (scrollCommand?.nonce ?? 0) + 1
        scrollCommand = LunaMarkdownScrollCommand(nonce: nextNonce, blockId: heading.id)
        highlightedBlockId = heading.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            if highlightedBlockId == heading.id {
                highlightedBlockId = nil
            }
        }
    }

    // MARK: - 排版阅读主视图（iOS UICollectionView 真块级虚拟化 / macOS 虚拟化列表）

    @ViewBuilder
    private func formattedReaderBody(document: LunaPrecomputedMarkdownDocument) -> some View {
        #if os(iOS)
        LunaMarkdownCollectionView(
            documentId: request.id,
            document: document,
            scrollCommand: scrollCommand,
            highlightedBlockId: highlightedBlockId
        )
        .ignoresSafeArea(.container, edges: .bottom)
        #else
        ScrollViewReader { proxy in
            List(document.blocks) { block in
                LunaMarkdownBlockRow(
                    block: block,
                    isUser: false,
                    isStreamingTail: false,
                    precomputedInline: document.inlineAttributedByBlockId[block.id],
                    precomputedCode: document.codeHighlightedByBlockId[block.id],
                    precomputedTableLayout: document.tableLayoutsByBlockId[block.id],
                    enableReaderTextSelection: true,
                    isHighlighted: highlightedBlockId == block.id
                )
                .equatable()
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 5)
                .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .id(block.id)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onChange(of: scrollCommand) { _, cmd in
                guard let cmd else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(cmd.blockId, anchor: .top)
                }
            }
        }
        #endif
    }

    // MARK: - 原文视图（系统原生 TextKit 2 UITextView / NSTextView，支持查找与自由划词）

    private func rawSourceReaderBody(rawText: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("原始文本 · \(rawText.count) 字")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
                Button {
                    LunaHaptics.selection()
                    rawFindNonce += 1
                } label: {
                    Label("查找", systemImage: "magnifyingglass")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)

                LunaCopyActionButton(
                    "复制全文",
                    copiedTitle: "已复制全文",
                    tint: LunaColors.accent,
                    background: LunaColors.surfacePrimary,
                    payload: { rawText }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(LunaColors.surfacePrimary)
            Divider().overlay(LunaColors.separator.opacity(0.6))

            LunaNativeRawTextView(text: rawText, findTriggerNonce: rawFindNonce)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 加载态 & 容错态

    private func loadingView(progress: Double?, statusText: String) -> some View {
        VStack(spacing: 14) {
            if let progress, progress > 0 && progress < 1 {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 200)
                    .tint(LunaColors.accent)
            } else {
                ProgressView()
                    .controlSize(.regular)
            }
            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(LunaColors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func failedView(message: String, fallbackWebURL: URL?) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(LunaColors.secondaryText)
            Text("没能打开这篇文档")
                .font(.headline)
                .foregroundStyle(LunaColors.primaryText)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 12) {
                Button {
                    LunaHaptics.light()
                    let key = LunaParsedDocumentCache.cacheKey(for: request.source)
                    LunaParsedDocumentCache.shared.remove(forKey: key)
                    loadState = .loading(progress: nil, statusText: "正在重新打开文档…")
                    reloadToken += 1
                } label: {
                    Text("重新加载")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(LunaColors.accent, in: Capsule())
                }
                .buttonStyle(.plain)

                if let fallbackWebURL {
                    Button {
                        LunaHaptics.light()
                        onDismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(200))
                            #if os(macOS)
                            NSWorkspace.shared.open(fallbackWebURL)
                            #else
                            LunaInAppBrowserPresenter.shared.openRawWebURL(fallbackWebURL)
                            #endif
                        }
                    } label: {
                        Text("用浏览器打开")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - 文档读取与分阶段后台预编译（先出首屏 25 块，剩余块低优先级补齐）

    private func loadDocument() async {
        let cacheKey = LunaParsedDocumentCache.cacheKey(for: request.source)
        if reloadToken == 0, let cached = LunaParsedDocumentCache.shared.document(forKey: cacheKey) {
            loadState = .loaded(cached)
            if !cached.isFullyPrecomputed {
                await finishRemainingPrecompilation(initial: cached, cacheKey: cacheKey)
            }
            return
        }

        loadState = .loading(progress: nil, statusText: "正在打开文档…")
        switch request.source {
        case .inlineText(let text):
            let title = request.title
            let initial = await Self.runDetachedCancellable(priority: .userInitiated) {
                let shareURL = Self.writeTempShareFileSync(text: text, preferredName: title)
                return LunaMarkdownPrecompiler.precompileInitial(
                    rawText: text,
                    shareFileURL: shareURL,
                    canShareFile: shareURL != nil
                )
            }
            guard !Task.isCancelled else { return }
            LunaParsedDocumentCache.shared.store(initial, forKey: cacheKey)
            loadState = .loaded(initial)
            if !initial.isFullyPrecomputed {
                await finishRemainingPrecompilation(initial: initial, cacheKey: cacheKey)
            }

        case .localFile(let fileURL):
            do {
                let initial = try await Self.runDetachedThrowingCancellable(priority: .userInitiated) { () throws -> LunaPrecomputedMarkdownDocument in
                    let data = try Data(contentsOf: fileURL)
                    let rawText = LunaTextEncodingDecoder.decode(data)
                    return LunaMarkdownPrecompiler.precompileInitial(
                        rawText: rawText,
                        shareFileURL: fileURL,
                        canShareFile: true
                    )
                }
                guard !Task.isCancelled else { return }
                LunaParsedDocumentCache.shared.store(initial, forKey: cacheKey)
                loadState = .loaded(initial)
                if !initial.isFullyPrecomputed {
                    await finishRemainingPrecompilation(initial: initial, cacheKey: cacheKey)
                }
            } catch is CancellationError {
                return
            } catch {
                loadState = .failed(message: "本地文件暂时无法读取，可以返回聊天重新点一次试试。", fallbackWebURL: nil)
            }

        case .remoteURL(let remoteURL):
            do {
                let (baseURL, token) = await MainActor.run {
                    let m = LunaMausBotStore.shared
                    return (APIClient.trimBaseURL(m.baseURL), m.resolvedToken)
                }
                let res = try await LunaMediaCacheService.shared.fetchOriginalWithRangeResume(
                    urlOrPath: remoteURL.absoluteString,
                    filename: request.title,
                    baseURL: baseURL,
                    token: token,
                    forceRedownload: reloadToken > 0,
                    onProgress: { prog in
                        guard prog.totalBytes > 0 else { return }
                        let pct = min(99, max(1, Int((Double(prog.receivedBytes) / Double(prog.totalBytes)) * 100)))
                        let frac = min(0.99, Double(prog.receivedBytes) / Double(prog.totalBytes))
                        Task { @MainActor in
                            if case .loading = loadState {
                                loadState = .loading(progress: frac, statusText: "正在获取文档，已加载 \(pct)%…")
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }

                // 若本地落盘文件此前已被内联预览预编译过，直接复用零重复解析
                let localCacheKey = LunaParsedDocumentCache.cacheKey(for: .localFile(res.localURL))
                if reloadToken == 0, let hit = LunaParsedDocumentCache.shared.document(forKey: localCacheKey) {
                    LunaParsedDocumentCache.shared.store(hit, forKey: cacheKey)
                    loadState = .loaded(hit)
                    if !hit.isFullyPrecomputed {
                        await finishRemainingPrecompilation(initial: hit, cacheKey: cacheKey)
                    }
                    return
                }

                let initial = try await Self.runDetachedThrowingCancellable(priority: .userInitiated) { () throws -> LunaPrecomputedMarkdownDocument in
                    let data = try Data(contentsOf: res.localURL)
                    let rawText = LunaTextEncodingDecoder.decode(data)
                    return LunaMarkdownPrecompiler.precompileInitial(
                        rawText: rawText,
                        shareFileURL: res.localURL,
                        canShareFile: true
                    )
                }
                guard !Task.isCancelled else { return }
                LunaParsedDocumentCache.shared.store(initial, forKey: cacheKey)
                LunaParsedDocumentCache.shared.store(initial, forKey: localCacheKey)
                loadState = .loaded(initial)
                if !initial.isFullyPrecomputed {
                    await finishRemainingPrecompilation(initial: initial, cacheKey: cacheKey)
                }
            } catch is CancellationError {
                return
            } catch {
                let isAuthErr = LunaAttachmentErrorFormatter.isAuthFailure(error)
                loadState = .failed(
                    message: LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false),
                    fallbackWebURL: isAuthErr ? nil : remoteURL
                )
            }
        }
    }

    private func finishRemainingPrecompilation(initial: LunaPrecomputedMarkdownDocument, cacheKey: String) async {
        let completed = await Self.runDetachedCancellable(priority: .utility) {
            LunaMarkdownPrecompiler.precompileRemaining(from: initial)
        }
        guard !Task.isCancelled, completed.isFullyPrecomputed else { return }
        LunaParsedDocumentCache.shared.store(completed, forKey: cacheKey)
        if let shareURL = completed.shareFileURL {
            LunaParsedDocumentCache.shared.store(completed, forKey: LunaParsedDocumentCache.cacheKey(for: .localFile(shareURL)))
        }
        loadState = .loaded(completed)
    }

    private static func runDetachedCancellable<T: Sendable>(
        priority: TaskPriority,
        operation: @Sendable @escaping () -> T
    ) async -> T {
        let detached = Task.detached(priority: priority, operation: operation)
        return await withTaskCancellationHandler {
            await detached.value
        } onCancel: {
            detached.cancel()
        }
    }

    fileprivate static func runDetachedThrowingCancellable<T: Sendable>(
        priority: TaskPriority,
        operation: @Sendable @escaping () throws -> T
    ) async throws -> T {
        let detached = Task.detached(priority: priority, operation: operation)
        return try await withTaskCancellationHandler {
            try await detached.value
        } onCancel: {
            detached.cancel()
        }
    }

    private nonisolated static func writeTempShareFileSync(text: String, preferredName: String) -> URL? {
        let safeName = LunaMediaCacheService.sanitizedFilename(preferredName)
        let finalName = safeName.lowercased().hasSuffix(".md") || safeName.lowercased().hasSuffix(".markdown") ? safeName : "\(safeName).md"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(finalName)
        guard let data = text.data(using: .utf8) else { return nil }
        try? data.write(to: url, options: .atomic)
        return url
    }

    /// 排版视图温和剥离文档顶部标准 YAML Frontmatter（原文视图仍完整保留）。
    public nonisolated static func stripLeadingYAMLFrontmatter(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.count >= 3, lines[0].trimmingCharacters(in: .whitespaces) == "---" else { return text }
        let searchLimit = min(lines.count, 40)
        for i in 1..<searchLimit {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                let metaSlice = lines[1..<i]
                let looksLikeYAML = metaSlice.contains { $0.contains(":") }
                if looksLikeYAML {
                    return lines[(i + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return text
            }
        }
        return text
    }
}

// MARK: - 3.5 一键目录大纲半屏弹层（H1–H3 章节快速直达）

private struct LunaMarkdownOutlineSheet: View {
    let headings: [LunaMarkdownHeadingItem]
    let onSelect: (LunaMarkdownHeadingItem) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(headings) { item in
                Button {
                    onSelect(item)
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.level == 1 ? LunaColors.accent : LunaColors.secondaryText.opacity(0.45))
                            .frame(width: item.level == 1 ? 6 : 4.5, height: item.level == 1 ? 6 : 4.5)
                        Text(item.title)
                            .font(item.level == 1 ? .subheadline.weight(.semibold) : (item.level == 2 ? .subheadline : .footnote))
                            .foregroundStyle(item.level <= 2 ? LunaColors.primaryText : LunaColors.secondaryText)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(max(0, item.level - 1)) * 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle("文档目录")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(LunaColors.accent)
    }
}

// MARK: - 4. 回复下方紧跟的内联 Markdown 预览卡片（默认展开 + 限高 + 多文档切换 + 内存/磁盘双缓存）

public struct LunaMarkdownPreviewReference: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let urlOrPath: String

    public init(title: String, urlOrPath: String) {
        let trimmedTarget = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.urlOrPath = trimmedTarget
        self.id = trimmedTarget.lowercased()
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedTitle.isEmpty {
            self.title = cleanedTitle.removingPercentEncoding ?? cleanedTitle
        } else if let u = URL(string: trimmedTarget) {
            self.title = LunaMarkdownDocumentDetector.displayTitle(for: u)
        } else {
            let base = (trimmedTarget as NSString).lastPathComponent
            let dec = (base.removingPercentEncoding ?? base).trimmingCharacters(in: .whitespacesAndNewlines)
            self.title = dec.isEmpty ? "Markdown 文档" : dec
        }
    }
}

public enum LunaMarkdownLinkExtractor {
    private final class CacheBox: NSObject {
        let markdownDocs: [LunaMarkdownPreviewReference]
        let otherFiles: [LunaChatAttachmentItem]
        init(markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) {
            self.markdownDocs = markdownDocs
            self.otherFiles = otherFiles
        }
    }

    private static let cache: NSCache<NSString, CacheBox> = {
        let c = NSCache<NSString, CacheBox>()
        c.countLimit = 300
        LunaCacheRegistry.shared.register(id: "markdown.previewRefs", cache: c)
        return c
    }()
    private static let mdLinkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#)
    private static let bareURLRegex = try? NSRegularExpression(pattern: #"https?://[^\s\)\]\>\"'<>]+"#, options: [.caseInsensitive])

    /// 从消息正文与附件中提取去重后的 Markdown 文档列表（保留出现顺序），带内存缓存避免滚动重复正则扫描。
    static func extract(fromText text: String, files: [LunaChatAttachmentItem]) -> (markdownDocs: [LunaMarkdownPreviewReference], otherFiles: [LunaChatAttachmentItem]) {
        let filesSig = files.isEmpty ? "" : files.map { "\($0.stableIdentity)|\($0.name)" }.joined(separator: ",")
        let cacheKey = "\(text.count)|\(text.hashValue)|\(filesSig)" as NSString
        if let hit = cache.object(forKey: cacheKey) {
            return (hit.markdownDocs, hit.otherFiles)
        }

        var docs: [LunaMarkdownPreviewReference] = []
        var otherFiles: [LunaChatAttachmentItem] = []
        var seen = Set<String>()

        func appendDoc(title: String, urlOrPath: String) {
            let trimmed = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            // 忽略 iOS 无法直接读取的宿主 file:// 路径（macOS 上本地存在的 file:// 除外）
            if trimmed.lowercased().hasPrefix("file://") {
                #if os(macOS)
                guard let u = URL(string: trimmed), FileManager.default.fileExists(atPath: u.path) else { return }
                #else
                return
                #endif
            }
            let normKey = normalizedDedupeKey(trimmed)
            guard seen.insert(normKey).inserted else { return }
            docs.append(LunaMarkdownPreviewReference(title: title, urlOrPath: trimmed))
        }

        for file in files {
            if LunaMarkdownDocumentDetector.isMarkdownFile(name: file.name, mimeType: file.mimeType, urlOrPath: file.urlOrPath) {
                appendDoc(title: file.name, urlOrPath: file.urlOrPath)
            } else {
                otherFiles.append(file)
            }
        }

        if text.contains("]("), let regex = mdLinkRegex {
            let ns = text as NSString
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let label = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let rawURL = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard isFetchableMarkdownLink(rawURL, label: label) else { continue }
                appendDoc(title: label, urlOrPath: rawURL)
            }
        }

        if text.contains("http"), let regex = bareURLRegex {
            let ns = text as NSString
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let rawURL = ns.substring(with: m.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?。，；！？"))
                guard isFetchableMarkdownLink(rawURL, label: nil) else { continue }
                appendDoc(title: "", urlOrPath: rawURL)
            }
        }

        cache.setObject(CacheBox(markdownDocs: docs, otherFiles: otherFiles), forKey: cacheKey)
        return (docs, otherFiles)
    }

    private static func isFetchableMarkdownLink(_ rawURL: String, label: String?) -> Bool {
        let lower = rawURL.lowercased()
        let isSupportedScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("/")
        guard isSupportedScheme else { return false }
        if LunaMarkdownDocumentDetector.isMarkdownFile(name: label, mimeType: nil, urlOrPath: rawURL) {
            return true
        }
        return false
    }

    private static func normalizedDedupeKey(_ raw: String) -> String {
        let noFrag = raw.components(separatedBy: "#").first ?? raw
        if let u = URL(string: noFrag) {
            let tail = u.lastPathComponent.lowercased()
            if !tail.isEmpty, tail != "/" { return "\(u.path.lowercased())|\(u.query?.lowercased() ?? "")" }
        }
        return noFrag.lowercased()
    }
}

final class LunaInlineMarkdownPreviewCache: @unchecked Sendable {
    static let shared = LunaInlineMarkdownPreviewCache()
    final class Entry: NSObject, @unchecked Sendable {
        let rawText: String
        let previewBlocks: [LunaRichBlock]
        let localFileURL: URL?
        let hasMoreContent: Bool
        let mermaidCount: Int
        init(rawText: String, previewBlocks: [LunaRichBlock], localFileURL: URL?, hasMoreContent: Bool, mermaidCount: Int = 0) {
            self.rawText = rawText
            self.previewBlocks = previewBlocks
            self.localFileURL = localFileURL
            self.hasMoreContent = hasMoreContent
            self.mermaidCount = mermaidCount
        }
    }

    private let cache: NSCache<NSString, Entry> = {
        let c = NSCache<NSString, Entry>()
        c.countLimit = 80
        c.totalCostLimit = 6 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "markdown.inlinePreview", cache: c)
        return c
    }()

    func entry(for key: String) -> Entry? {
        cache.object(forKey: key as NSString)
    }

    func store(_ entry: Entry, for key: String) {
        cache.setObject(entry, forKey: key as NSString, cost: max(128, entry.rawText.utf8.count))
    }

    func purgeAll() {
        cache.removeAllObjects()
    }
}

public struct LunaInlineMarkdownPreviewStrip: View, Equatable {
    public static func == (lhs: LunaInlineMarkdownPreviewStrip, rhs: LunaInlineMarkdownPreviewStrip) -> Bool {
        lhs.documents == rhs.documents && lhs.isStreamingParent == rhs.isStreamingParent
    }

    public let documents: [LunaMarkdownPreviewReference]
    public var isStreamingParent: Bool = false

    @State private var selectedIndex: Int = 0
    @State private var isExpanded: Bool = LunaChatFileCardStabilityPolicy.markdownPreviewDefaultExpanded
    @State private var loadedEntries: [String: LunaInlineMarkdownPreviewCache.Entry]
    @State private var loadingIds: Set<String> = []
    @State private var failedIds: Set<String> = []

    public init(documents: [LunaMarkdownPreviewReference], isStreamingParent: Bool = false) {
        self.documents = documents
        self.isStreamingParent = isStreamingParent
        // 同步命中内存缓存，避免展开或滚动复现时先闪一下骨架再二次重绘
        var initial: [String: LunaInlineMarkdownPreviewCache.Entry] = [:]
        if let first = documents.first, let hit = LunaInlineMarkdownPreviewCache.shared.entry(for: first.id) {
            initial[first.id] = hit
        }
        self._loadedEntries = State(initialValue: initial)
    }

    private var activeDoc: LunaMarkdownPreviewReference? {
        guard !documents.isEmpty else { return nil }
        return documents[min(max(selectedIndex, 0), documents.count - 1)]
    }

    public var body: some View {
        if let doc = activeDoc {
            VStack(alignment: .leading, spacing: 0) {
                // 多份文档时仅在展开态或切换后显示顶部横排切换条，默认折叠保持固定 54pt 紧凑单条
                if documents.count > 1 && isExpanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(documents.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = idx == min(max(selectedIndex, 0), documents.count - 1)
                                Button {
                                    LunaHaptics.selection()
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        selectedIndex = idx
                                        if !isExpanded { isExpanded = true }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.richtext")
                                            .font(.caption2.weight(.semibold))
                                        Text(item.title)
                                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(isSelected ? LunaColors.accentSoft : LunaColors.background.opacity(0.65), in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(isSelected ? LunaColors.accent.opacity(0.35) : LunaColors.separator.opacity(0.6), lineWidth: 0.6)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 9)
                        .padding(.bottom, 7)
                    }
                    Divider().overlay(LunaColors.separator.opacity(0.5))
                }

                // 卡片顶部操作栏：文档名 + 收起/展开 + 全屏阅读
                HStack(spacing: 8) {
                    Image(systemName: "doc.richtext.fill")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.accent)
                    Text(doc.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    if documents.count > 1 && !isExpanded {
                        Text("\(documents.count) 份")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(LunaColors.background.opacity(0.8), in: Capsule())
                    }
                    Spacer(minLength: 4)

                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                            Text(isExpanded ? "收起" : "展开")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(LunaColors.background.opacity(0.7), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaHaptics.light()
                        openFullScreen(doc)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.weight(.semibold))
                            Text("全屏阅读")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: LunaChatFileCardStabilityPolicy.markdownPreviewCompactHeight)
                .background(LunaColors.surfacePrimary)

                if isExpanded {
                    Divider().overlay(LunaColors.separator.opacity(0.55))
                    previewContentArea(for: doc)
                }
            }
            .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(LunaColors.separator.opacity(0.75), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .geometryGroup()
            .task(id: "\(doc.id)-\(isExpanded)-\(isStreamingParent)") {
                let hasCached = loadedEntries[doc.id] != nil || LunaInlineMarkdownPreviewCache.shared.entry(for: doc.id) != nil
                if hasCached {
                    if loadedEntries[doc.id] == nil, let cached = LunaInlineMarkdownPreviewCache.shared.entry(for: doc.id) {
                        loadedEntries[doc.id] = cached
                        failedIds.remove(doc.id)
                    }
                    return
                }
                guard LunaChatFileCardStabilityPolicy.shouldAutoFetchMarkdownPreview(
                    isExpanded: isExpanded,
                    isStreamingParent: isStreamingParent,
                    hasCachedEntry: false
                ) else { return }
                await loadPreviewIfNeeded(for: doc, forceRetry: false)
            }
        }
    }

    @ViewBuilder
    private func previewContentArea(for doc: LunaMarkdownPreviewReference) -> some View {
        let entry = loadedEntries[doc.id] ?? LunaInlineMarkdownPreviewCache.shared.entry(for: doc.id)
        let fixedHeight = LunaChatFileCardStabilityPolicy.markdownPreviewExpandedBodyHeight
        Group {
            if let entry {
                Button {
                    LunaHaptics.light()
                    openFullScreen(doc, cachedEntry: entry)
                } label: {
                    ZStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            if entry.previewBlocks.isEmpty {
                                Text("文档包含图表或复杂排版，点此全屏阅读完整内容")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                            } else {
                                LunaMarkdownView(blocks: entry.previewBlocks, isUser: false, isStreaming: false)
                                    .equatable()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.top, 11)
                        .padding(.bottom, entry.hasMoreContent ? 34 : 13)
                        .frame(maxWidth: .infinity, minHeight: fixedHeight, maxHeight: fixedHeight, alignment: .topLeading)
                        .clipped()

                        if entry.hasMoreContent || entry.mermaidCount > 0 {
                            LinearGradient(
                                colors: [LunaColors.surfacePrimary.opacity(0), LunaColors.surfacePrimary.opacity(0.92), LunaColors.surfacePrimary],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 54)
                            .overlay(alignment: .bottom) {
                                HStack(spacing: 6) {
                                    if entry.mermaidCount > 0 {
                                        HStack(spacing: 4) {
                                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                                .font(.caption2.weight(.semibold))
                                            Text("含 \(entry.mermaidCount) 张流程图 · 点此全屏查看")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(LunaColors.accentSoft, in: Capsule())
                                    } else {
                                        Text("点此全屏阅读完整文档")
                                            .font(.caption2.weight(.semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                    }
                                }
                                .foregroundStyle(LunaColors.accent)
                                .padding(.bottom, 8)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: fixedHeight, maxHeight: fixedHeight, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if failedIds.contains(doc.id) {
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(LunaColors.tertiaryText)
                    Text("暂时没能加载文档预览，点下面重试或直接全屏打开")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .multilineTextAlignment(.center)
                    Button("重新加载预览") {
                        LunaHaptics.light()
                        Task { await loadPreviewIfNeeded(for: doc, forceRetry: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(LunaColors.accentSoft, in: Capsule())
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: fixedHeight, maxHeight: fixedHeight)
            } else {
                // 固定等高骨架占位：与加载后的预览内容区严格等高，彻底消除 LazyVStack 上下跳动
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(isStreamingParent ? "正在接收文档内容…" : "正在排版预览…")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LunaColors.separator.opacity(0.28))
                            .frame(width: 140, height: 12)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LunaColors.separator.opacity(0.20))
                            .frame(maxWidth: .infinity, maxHeight: 10)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LunaColors.separator.opacity(0.20))
                            .frame(maxWidth: .infinity, maxHeight: 10)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LunaColors.separator.opacity(0.16))
                            .frame(width: 190, height: 10)
                    }
                    .padding(.top, 4)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: fixedHeight, maxHeight: fixedHeight, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, minHeight: fixedHeight, maxHeight: fixedHeight, alignment: .topLeading)
    }

    private func openFullScreen(_ doc: LunaMarkdownPreviewReference, cachedEntry: LunaInlineMarkdownPreviewCache.Entry? = nil) {
        let entry = cachedEntry ?? loadedEntries[doc.id] ?? LunaInlineMarkdownPreviewCache.shared.entry(for: doc.id)
        if let localURL = entry?.localFileURL {
            LunaMarkdownReaderPresenter.shared.openLocalFile(url: localURL, title: doc.title)
            return
        }
        if let text = entry?.rawText, !text.isEmpty {
            LunaMarkdownReaderPresenter.shared.openInlineMarkdown(text, title: doc.title)
            return
        }
        if let url = resolvedTargetURL(for: doc.urlOrPath) {
            if url.isFileURL {
                LunaMarkdownReaderPresenter.shared.openLocalFile(url: url, title: doc.title)
            } else {
                LunaMarkdownReaderPresenter.shared.openRemoteURL(url, title: doc.title)
            }
        }
    }

    private func resolvedTargetURL(for raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: trimmed), u.scheme != nil { return u }
        if trimmed.hasPrefix("/") {
            let base = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
            if !base.isEmpty { return URL(string: base + trimmed) }
        }
        return nil
    }

    private func loadPreviewIfNeeded(for doc: LunaMarkdownPreviewReference, forceRetry: Bool) async {
        if !forceRetry, let cached = LunaInlineMarkdownPreviewCache.shared.entry(for: doc.id) {
            loadedEntries[doc.id] = cached
            failedIds.remove(doc.id)
            return
        }
        guard !loadingIds.contains(doc.id) else { return }
        loadingIds.insert(doc.id)
        failedIds.remove(doc.id)
        defer { loadingIds.remove(doc.id) }

        do {
            let localURL: URL
            if let direct = URL(string: doc.urlOrPath), direct.isFileURL {
                localURL = direct
            } else {
                let (baseURL, token) = await MainActor.run {
                    let m = LunaMausBotStore.shared
                    return (APIClient.trimBaseURL(m.baseURL), m.resolvedToken)
                }
                let res = try await LunaMediaCacheService.shared.fetchOriginalWithRangeResume(
                    urlOrPath: doc.urlOrPath,
                    filename: doc.title,
                    baseURL: baseURL,
                    token: token,
                    forceRedownload: forceRetry,
                    onProgress: nil
                )
                localURL = res.localURL
            }

            let (entry, precompiled) = try await LunaMarkdownDocumentReaderSheet.runDetachedThrowingCancellable(priority: .userInitiated) { () throws -> (LunaInlineMarkdownPreviewCache.Entry, LunaPrecomputedMarkdownDocument) in
                let data = try Data(contentsOf: localURL)
                let rawText = LunaTextEncodingDecoder.decode(data)
                let cleaned = LunaMarkdownDocumentReaderSheet.stripLeadingYAMLFrontmatter(rawText)
                let allBlocks = LunaMarkdownView.parseBlocks(cleaned, isStreaming: false)
                let precompiled = LunaMarkdownPrecompiler.precompileInitial(
                    rawText: rawText,
                    blocks: allBlocks,
                    shareFileURL: localURL,
                    canShareFile: true
                )
                let maxPreviewBlocks = LunaChatFileCardStabilityPolicy.maxInlineMarkdownPreviewBlocks
                var lightweight: [LunaRichBlock] = []
                lightweight.reserveCapacity(maxPreviewBlocks)
                var skippedHeavy = false
                var mermaidCount = 0
                for block in allBlocks {
                    switch block {
                    case .mermaid:
                        mermaidCount += 1
                        skippedHeavy = true
                    case .htmlView, .chart:
                        skippedHeavy = true
                    default:
                        if lightweight.count < maxPreviewBlocks {
                            lightweight.append(block)
                        }
                    }
                }
                let hasMore = skippedHeavy || allBlocks.count > maxPreviewBlocks || cleaned.count > 360
                let entry = LunaInlineMarkdownPreviewCache.Entry(
                    rawText: rawText,
                    previewBlocks: lightweight,
                    localFileURL: localURL,
                    hasMoreContent: hasMore,
                    mermaidCount: mermaidCount
                )
                return (entry, precompiled)
            }

            guard !Task.isCancelled else { return }

            // 将完整预编译成果写入文档独立缓存，点「全屏阅读」零二次读盘/解码/解析秒开
            LunaParsedDocumentCache.shared.store(precompiled, forKey: LunaParsedDocumentCache.cacheKey(for: .localFile(localURL)))
            if let remoteURL = resolvedTargetURL(for: doc.urlOrPath), !remoteURL.isFileURL {
                LunaParsedDocumentCache.shared.store(precompiled, forKey: LunaParsedDocumentCache.cacheKey(for: .remoteURL(remoteURL)))
            }
            LunaInlineMarkdownPreviewCache.shared.store(entry, for: doc.id)
            loadedEntries[doc.id] = entry
            failedIds.remove(doc.id)
        } catch is CancellationError {
            return
        } catch {
            failedIds.insert(doc.id)
        }
    }
}
