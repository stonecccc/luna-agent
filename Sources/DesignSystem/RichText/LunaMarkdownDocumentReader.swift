import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - 1. Markdown 文档识别与多编码安全解码

/// 控制 Markdown 文档阅读器在何种块数阈值内使用全量 VStack，避免 iOS LazyVStack 动态高度重算引发向上回弹/滑不到底。
public enum LunaMarkdownScrollLayoutPolicy {
    public static let eagerStackBlockThreshold = 240

    public static func shouldUseEagerStack(blockCount: Int) -> Bool {
        blockCount <= eagerStackBlockThreshold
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
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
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

// MARK: - 3. 原生带格式 Markdown 文档阅读器视图（iOS / macOS 通用）

public struct LunaMarkdownDocumentReaderSheet: View {
    public let request: LunaMarkdownReaderRequest
    public let onDismiss: () -> Void

    private enum DisplayMode: Equatable {
        case formatted
        case rawSource
    }

    private enum LoadState {
        case loading
        case loaded(rawText: String, blocks: [LunaRichBlock], shareFileURL: URL?)
        case failed(message: String, fallbackWebURL: URL?)
    }

    @State private var displayMode: DisplayMode = .formatted
    @State private var loadState: LoadState = .loading
    @State private var copiedRawSource = false
    @State private var reloadToken = 0
    @State private var nestedBrowserRequest: LunaInAppBrowserRequest? = nil

    public init(request: LunaMarkdownReaderRequest, onDismiss: @escaping () -> Void) {
        self.request = request
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch loadState {
                case .loading:
                    loadingView
                case .loaded(let rawText, let blocks, _):
                    if displayMode == .formatted {
                        formattedReaderBody(blocks: blocks)
                    } else {
                        rawSourceReaderBody(rawText: rawText)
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

                if case .loaded(let rawText, _, let shareFileURL) = loadState {
                    ToolbarItemGroup(placement: .primaryAction) {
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

                        if let shareFileURL, FileManager.default.fileExists(atPath: shareFileURL.path) {
                            ShareLink(item: shareFileURL, preview: SharePreview(request.title)) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("分享文档")
                        } else {
                            ShareLink(item: rawText, preview: SharePreview(request.title)) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("分享文档")
                        }
                    }
                }
            }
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
        .task(id: "\(request.id.uuidString)-\(reloadToken)") {
            await loadDocument()
        }
    }

    // MARK: - 排版阅读主视图（默认）

    private func formattedReaderBody(blocks: [LunaRichBlock]) -> some View {
        ScrollView {
            Group {
                if LunaMarkdownScrollLayoutPolicy.shouldUseEagerStack(blockCount: blocks.count) {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(blocks) { block in
                            LunaMarkdownView(blocks: [block], isUser: false, isStreaming: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .geometryGroup()
                } else {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        ForEach(blocks) { block in
                            LunaMarkdownView(blocks: [block], isUser: false, isStreaming: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .geometryGroup()
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 36)
            .lunaReadableWidth(760)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.visible)
    }

    // MARK: - 原文视图（可选轻切换）

    private func rawSourceReaderBody(rawText: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("原始 Markdown 文本")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    LunaCopyActionButton(
                        "复制全文",
                        copiedTitle: "已复制全文",
                        tint: LunaColors.accent,
                        background: LunaColors.surfacePrimary,
                        payload: { rawText }
                    )
                }

                Text(rawText)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(4)
                    .foregroundStyle(LunaColors.primaryText)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.6)
                    )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .lunaReadableWidth(780)
            .geometryGroup()
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.visible)
    }

    // MARK: - 加载态 & 容错态

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在排版打开文档…")
                .font(.subheadline)
                .foregroundStyle(LunaColors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func failedView(message: String, fallbackWebURL: URL?) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 36))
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
                    loadState = .loading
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

    // MARK: - 文档读取与后台解析

    private func loadDocument() async {
        loadState = .loading
        switch request.source {
        case .inlineText(let text):
            let blocks = await parseBlocksOffMain(text)
            let shareURL = await writeTempShareFile(text: text, preferredName: request.title)
            loadState = .loaded(rawText: text, blocks: blocks, shareFileURL: shareURL)

        case .localFile(let fileURL):
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: fileURL)
                }.value
                let rawText = LunaTextEncodingDecoder.decode(data)
                let blocks = await parseBlocksOffMain(rawText)
                loadState = .loaded(rawText: rawText, blocks: blocks, shareFileURL: fileURL)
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
                    onProgress: nil
                )
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: res.localURL)
                }.value
                let rawText = LunaTextEncodingDecoder.decode(data)
                let blocks = await parseBlocksOffMain(rawText)
                loadState = .loaded(rawText: rawText, blocks: blocks, shareFileURL: res.localURL)
            } catch {
                loadState = .failed(message: "网络不太稳定，暂时没能拉取到文档内容，请重试。", fallbackWebURL: remoteURL)
            }
        }
    }

    private func parseBlocksOffMain(_ rawText: String) async -> [LunaRichBlock] {
        await Task.detached(priority: .userInitiated) {
            let cleaned = Self.stripLeadingYAMLFrontmatter(rawText)
            return LunaMarkdownView.parseBlocks(cleaned, isStreaming: false)
        }.value
    }

    private func writeTempShareFile(text: String, preferredName: String) async -> URL? {
        await Task.detached(priority: .utility) {
            let safeName = LunaMediaCacheService.sanitizedFilename(preferredName)
            let finalName = safeName.lowercased().hasSuffix(".md") || safeName.lowercased().hasSuffix(".markdown") ? safeName : "\(safeName).md"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(finalName)
            guard let data = text.data(using: .utf8) else { return nil }
            try? data.write(to: url, options: .atomic)
            return url
        }.value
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
    final class Entry: NSObject {
        let rawText: String
        let previewBlocks: [LunaRichBlock]
        let localFileURL: URL?
        let hasMoreContent: Bool
        init(rawText: String, previewBlocks: [LunaRichBlock], localFileURL: URL?, hasMoreContent: Bool) {
            self.rawText = rawText
            self.previewBlocks = previewBlocks
            self.localFileURL = localFileURL
            self.hasMoreContent = hasMoreContent
        }
    }

    private let cache: NSCache<NSString, Entry> = {
        let c = NSCache<NSString, Entry>()
        c.countLimit = 80
        c.totalCostLimit = 6 * 1024 * 1024
        return c
    }()

    func entry(for key: String) -> Entry? {
        cache.object(forKey: key as NSString)
    }

    func store(_ entry: Entry, for key: String) {
        cache.setObject(entry, forKey: key as NSString, cost: max(128, entry.rawText.utf8.count))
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
                                            .font(.system(size: 10, weight: .semibold))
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
                            .font(.system(size: 10, weight: .semibold))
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
                                .font(.system(size: 9.5, weight: .semibold))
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
                                .font(.system(size: 9.5, weight: .semibold))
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

                        if entry.hasMoreContent {
                            LinearGradient(
                                colors: [LunaColors.surfacePrimary.opacity(0), LunaColors.surfacePrimary.opacity(0.92), LunaColors.surfacePrimary],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 52)
                            .overlay(alignment: .bottom) {
                                HStack(spacing: 4) {
                                    Text("点此全屏阅读完整文档")
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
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
        if let localURL = entry?.localFileURL, FileManager.default.fileExists(atPath: localURL.path) {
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

            let entry = try await Task.detached(priority: .userInitiated) { () throws -> LunaInlineMarkdownPreviewCache.Entry in
                let data = try Data(contentsOf: localURL)
                let rawText = LunaTextEncodingDecoder.decode(data)
                let cleaned = LunaMarkdownDocumentReaderSheet.stripLeadingYAMLFrontmatter(rawText)
                let allBlocks = LunaMarkdownView.parseBlocks(cleaned, isStreaming: false)
                let maxPreviewBlocks = LunaChatFileCardStabilityPolicy.maxInlineMarkdownPreviewBlocks
                var lightweight: [LunaRichBlock] = []
                lightweight.reserveCapacity(maxPreviewBlocks)
                var skippedHeavy = false
                for block in allBlocks {
                    switch block {
                    case .htmlView, .mermaid, .chart:
                        skippedHeavy = true
                    default:
                        if lightweight.count < maxPreviewBlocks {
                            lightweight.append(block)
                        }
                    }
                }
                let hasMore = skippedHeavy || allBlocks.count > maxPreviewBlocks || cleaned.count > 360
                return LunaInlineMarkdownPreviewCache.Entry(
                    rawText: rawText,
                    previewBlocks: lightweight,
                    localFileURL: localURL,
                    hasMoreContent: hasMore
                )
            }.value

            LunaInlineMarkdownPreviewCache.shared.store(entry, for: doc.id)
            loadedEntries[doc.id] = entry
            failedIds.remove(doc.id)
        } catch {
            failedIds.insert(doc.id)
        }
    }
}
