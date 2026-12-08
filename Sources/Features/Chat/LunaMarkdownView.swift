import SwiftUI

// MARK: - 统一原生块级 + 行内 Markdown 渲染组件（主会话与看板会话共用）

public struct LunaMarkdownView: View, Equatable {
    public static func == (lhs: LunaMarkdownView, rhs: LunaMarkdownView) -> Bool {
        lhs.text == rhs.text
            && lhs.isUser == rhs.isUser
            && lhs.isStreaming == rhs.isStreaming
            && lhs.overrideBlocks == rhs.overrideBlocks
    }

    public let text: String
    public let isUser: Bool
    public var isStreaming: Bool = false
    private let overrideBlocks: [LunaRichBlock]?

    public init(text: String, isUser: Bool, isStreaming: Bool = false) {
        self.text = text; self.isUser = isUser; self.isStreaming = isStreaming; self.overrideBlocks = nil
    }
    public init(blocks: [LunaRichBlock], isUser: Bool, isStreaming: Bool = false) {
        self.text = ""; self.isUser = isUser; self.isStreaming = isStreaming; self.overrideBlocks = blocks
    }

    private var blocks: [LunaRichBlock] {
        overrideBlocks ?? RichMarkdownBlockCache.shared.blocks(for: text, isStreaming: isStreaming, parser: Self.parseBlocks)
    }

    public nonisolated static func parseSegments(_ text: String, isStreaming: Bool = false) -> [LunaMarkdownSegment] {
        LunaMarkdownSegment.split(RichMarkdownBlockCache.shared.blocks(for: text, isStreaming: isStreaming, parser: Self.parseBlocks))
    }

    // MARK: - 独立冻结块子视图（开放给阅读器 UICollectionView 真虚拟化复用，零双层嵌套）

    public var body: some View {
        let resolvedBlocks = blocks
        let lastBlockId = resolvedBlocks.last?.id
        #if os(macOS)
        let blockSpacing: CGFloat = 11
        #else
        let blockSpacing: CGFloat = 9
        #endif
        VStack(alignment: .leading, spacing: blockSpacing) {
            ForEach(resolvedBlocks) { block in
                LunaMarkdownBlockRow(
                    block: block,
                    isUser: isUser,
                    isStreamingTail: isStreaming && block.id == lastBlockId
                )
                .equatable()
            }
        }
        .tint(LunaColors.accent)
        #if os(macOS)
        .textSelection(.enabled)
        #endif
    }

    /// 流式末段新字柔和淡入视图（iOS 18 / macOS 15 渐进启用原生 TextRenderer；旧系统无感降级）
    fileprivate struct LunaStreamingTailTextView: View {
        let attributed: AttributedString?
        let fallbackPlain: String
        let characterCount: Int
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var revealProgress: Double = 1.0

        var body: some View {
            let baseText = attributed.map { Text($0) } ?? Text(fallbackPlain)
            if #available(iOS 18.0, macOS 15.0, *), !reduceMotion {
                baseText
                    .textRenderer(LunaStreamingTailTextRenderer(revealProgress: revealProgress))
                    .onChange(of: characterCount) { oldCount, newCount in
                        guard newCount > oldCount else { return }
                        revealProgress = 0.42
                        withAnimation(.easeOut(duration: 0.13)) {
                            revealProgress = 1.0
                        }
                    }
            } else {
                baseText
            }
        }
    }

    @available(iOS 18.0, macOS 15.0, *)
    private struct LunaStreamingTailTextRenderer: TextRenderer {
        var revealProgress: Double

        var animatableData: Double {
            get { revealProgress }
            set { revealProgress = newValue }
        }

        func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
            let lineCount = layout.count
            guard lineCount > 0 else { return }
            for (lineIndex, line) in layout.enumerated() {
                if lineIndex < lineCount - 1 {
                    ctx.draw(line)
                    continue
                }
                let slices = line.flatMap { $0 }
                let total = slices.count
                guard total > 0 else { continue }
                let trailingWindow = min(total, 6)
                let fadeStart = total - trailingWindow
                for (sliceIndex, slice) in slices.enumerated() {
                    if sliceIndex < fadeStart {
                        ctx.draw(slice)
                    } else {
                        let positionFrac = Double(sliceIndex - fadeStart + 1) / Double(trailingWindow)
                        let alpha = min(1.0, max(0.35, revealProgress + (1.0 - positionFrac) * (1.0 - revealProgress) * 0.65))
                        var sliceCtx = ctx
                        sliceCtx.opacity = alpha
                        sliceCtx.draw(slice)
                    }
                }
            }
        }
    }

    private nonisolated static let fileLinkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(file://[^)]+\)"#)
    private nonisolated static let bareFileRegex = try? NSRegularExpression(pattern: #"file:///[^\s\)\]\>\"']+"#)

    public nonisolated static func simplifyLocalFileLinks(_ input: String) -> String {
        guard input.contains("file://") else { return input }
        var text = input
        if let regex = fileLinkRegex {
            let ns = text as NSString
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                let rawLabel = ns.substring(with: m.range(at: 1))
                let decodedLabel = rawLabel.removingPercentEncoding ?? rawLabel
                if let r = Range(m.range, in: text) { text.replaceSubrange(r, with: decodedLabel) }
            }
        }
        if let bareRegex = bareFileRegex {
            let hasUnclosedMarkdownFileLink = text.range(of: #"\]\(file://[^)]*$"#, options: .regularExpression) != nil
            let ns = text as NSString
            for m in bareRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                if hasUnclosedMarkdownFileLink, let r = Range(m.range, in: text) {
                    let prefixBefore = text[..<r.lowerBound]
                    if prefixBefore.hasSuffix("](") { continue }
                }
                let noFrag = ns.substring(with: m.range).components(separatedBy: "#").first ?? ""
                let rawBase = (noFrag as NSString).lastPathComponent
                let base = (rawBase.removingPercentEncoding ?? rawBase).trimmingCharacters(in: .whitespacesAndNewlines)
                if let r = Range(m.range, in: text) { text.replaceSubrange(r, with: base.isEmpty ? "本地文件" : base) }
            }
        }
        return text
    }

    // MARK: - 块级 GFM + Chart + Mermaid 线性解析器

    private static let calloutTagMap: [String: LunaCalloutKind] = [
        "[!NOTE]": .note, "[!TIP]": .tip, "[!IMPORTANT]": .important,
        "[!WARNING]": .warning, "[!CAUTION]": .caution, "[!SUMMARY]": .summary
    ]
    private static let summaryPrefixes: [(String, LunaCalloutKind, String)] = [
        ("**结论**：", .summary, "结论"), ("**结论**:", .summary, "结论"), ("结论：", .summary, "结论"),
        ("**总结**：", .summary, "总结"), ("**建议**：", .tip, "建议"), ("**风险**：", .warning, "风险提示")
    ]

    public nonisolated static func parseBlocks(_ raw: String, isStreaming: Bool = false) -> [LunaRichBlock] {
        var normalized = raw.contains("file://") ? Self.simplifyLocalFileLinks(raw) : raw
        if normalized.contains("\r") {
            normalized = normalized.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [LunaRichBlock] = [], paraBuf: [String] = []
        var nextId = 0, idx = 0

        func flushParagraph() {
            let joined = paraBuf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                let isClosedParagraph = !isStreaming || (idx < lines.count)
                if isClosedParagraph, let hit = summaryPrefixes.first(where: { joined.hasPrefix($0.0) }) {
                    let body = String(joined.dropFirst(hit.0.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    result.append(body.isEmpty ? .paragraph(id: nextId, text: joined) : .callout(id: nextId, kind: hit.1, title: hit.2, text: body))
                } else {
                    result.append(.paragraph(id: nextId, text: joined))
                }
                nextId += 1
            }
            paraBuf.removeAll(keepingCapacity: true)
        }

        while idx < lines.count {
            let line = lines[idx], trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fc: Character = trimmed.hasPrefix("```") ? "`" : "~", fp = String(repeating: fc, count: 3)
                let lang = String(trimmed.drop { $0 == fc }).trimmingCharacters(in: .whitespaces).lowercased()
                idx += 1
                var codeLines: [String] = [], closed = false
                while idx < lines.count {
                    if lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(fp) { closed = true; idx += 1; break }
                    codeLines.append(lines[idx]); idx += 1
                }
                let body = codeLines.joined(separator: "\n"), blockStream = !closed && isStreaming
                if blockStream && codeLines.isEmpty {
                    // P1-1：未闭合代码块尚在吐首行语言名时统一按 .code 占位，避免 mer -> mermaid 瞬间切段跳动
                    result.append(.code(id: nextId, language: lang, code: body, isStreaming: true))
                } else if ["chart", "luna-chart", "charts"].contains(lang) {
                    result.append(.chart(id: nextId, rawJSON: body, spec: closed ? LunaChartSpec.parse(from: body) : nil, isStreaming: blockStream || !closed))
                } else if ["html-view", "htmlview", "svg"].contains(lang) || (lang == "html" && LunaHTMLChartBuilder.looksLikeVisualHTML(body)) {
                    result.append(.htmlView(id: nextId, html: body, title: closed ? LunaHTMLChartBuilder.extractTitle(from: body) : nil, isStreaming: blockStream || !closed))
                } else if lang == "mermaid" {
                    result.append(.mermaid(id: nextId, code: body, isStreaming: blockStream || !closed))
                } else {
                    result.append(.code(id: nextId, language: lang, code: body, isStreaming: blockStream))
                }
                nextId += 1; continue
            }

            if trimmed.isEmpty { flushParagraph(); idx += 1; continue }

            if idx + 1 < lines.count, let aligns = parseTableSeparator(lines[idx + 1]), let headers = parseTableRow(line), !headers.isEmpty {
                flushParagraph()
                let cols = max(headers.count, aligns.count)
                idx += 2
                var rows: [[String]] = []
                while idx < lines.count {
                    let rl = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard !rl.isEmpty, rl.contains("|"), let row = parseTableRow(lines[idx]) else { break }
                    rows.append(pad(row, to: cols, fill: "")); idx += 1
                }
                result.append(.table(id: nextId, headers: pad(headers, to: cols, fill: ""), alignments: pad(aligns, to: cols, fill: .leading), rows: rows))
                nextId += 1; continue
            }

            if isHorizontalRule(trimmed) { flushParagraph(); result.append(.divider(id: nextId)); nextId += 1; idx += 1; continue }

            if let h = parseHeading(trimmed) {
                flushParagraph()
                if !h.text.isEmpty { result.append(.heading(id: nextId, level: h.level, text: h.text)); nextId += 1 }
                idx += 1; continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var qLines: [String] = []
                while idx < lines.count {
                    let qt = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var b = qt
                    while b.hasPrefix(">") { b = String(b.dropFirst()).trimmingCharacters(in: .whitespaces) }
                    qLines.append(b); idx += 1
                }
                if let first = qLines.first?.trimmingCharacters(in: .whitespaces), let kind = calloutTagMap[first.uppercased()] {
                    let body = qLines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    result.append(.callout(id: nextId, kind: kind, title: nil, text: body.isEmpty ? first : body))
                } else {
                    let qText = qLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !qText.isEmpty { result.append(.quote(id: nextId, text: qText)) }
                }
                nextId += 1; continue
            }

            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
            let lower = trimmed.lowercased()
            if lower.hasPrefix("- [x] ") || lower.hasPrefix("* [x] ") || lower.hasPrefix("- [ ] ") || lower.hasPrefix("* [ ] ") {
                flushParagraph()
                result.append(.checklist(id: nextId, level: indent, checked: lower.hasPrefix("- [x] ") || lower.hasPrefix("* [x] "), text: stripLeadingHeadingPrefix(String(trimmed.dropFirst(6)))))
                nextId += 1; idx += 1; continue
            }
            if ["- ", "* ", "+ ", "• "].contains(where: trimmed.hasPrefix) {
                flushParagraph()
                result.append(.bullet(id: nextId, level: indent, marker: indent == 0 ? "•" : (indent == 1 ? "◦" : "▪"), text: stripLeadingHeadingPrefix(String(trimmed.dropFirst(2)))))
                nextId += 1; idx += 1; continue
            }
            if let ord = parseOrderedListItem(trimmed) {
                flushParagraph()
                result.append(.bullet(id: nextId, level: indent, marker: ord.marker, text: stripLeadingHeadingPrefix(ord.content)))
                nextId += 1; idx += 1; continue
            }
            paraBuf.append(line); idx += 1
        }
        flushParagraph()
        if result.isEmpty {
            let fb = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fb.isEmpty { return [.paragraph(id: 0, text: fb)] }
        }
        return result
    }

    private nonisolated static func isHorizontalRule(_ t: String) -> Bool {
        let c = t.replacingOccurrences(of: " ", with: "")
        return c.count >= 3 && (c.allSatisfy { $0 == "-" } || c.allSatisfy { $0 == "*" } || c.allSatisfy { $0 == "_" })
    }

    private nonisolated static func parseHeading(_ t: String) -> (level: Int, text: String)? {
        let hashes = t.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = t.dropFirst(hashes.count)
        guard let firstChar = rest.first else { return (hashes.count, "") }
        if hashes.count == 1 && ![" ", "\t", "\u{3000}"].contains(firstChar) { return nil }
        var content = String(rest).trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let sub = content.dropLast()
            if sub.isEmpty || sub.hasSuffix(" ") || sub.hasSuffix("#") { content = String(sub).trimmingCharacters(in: .whitespaces) } else { break }
        }
        return (hashes.count, content)
    }

    private nonisolated static func stripLeadingHeadingPrefix(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let h = parseHeading(t), !h.text.isEmpty { return "**\(h.text)**" }
        return t
    }

    private nonisolated static func parseOrderedListItem(_ t: String) -> (marker: String, content: String)? {
        let digits = t.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 4 else { return nil }
        let afterD = t.index(t.startIndex, offsetBy: digits.count)
        guard afterD < t.endIndex else { return nil }
        let sep = t[afterD], afterS = t.index(after: afterD)
        if (sep == "." || sep == ")"), afterS < t.endIndex {
            let nextChar = t[afterS]
            if nextChar == " " || nextChar == "\t" || nextChar == "\u{3000}" {
                let c = String(t[t.index(after: afterS)...]).trimmingCharacters(in: .whitespaces)
                return c.isEmpty ? nil : ("\(digits).", c)
            }
            // 兼容 1.**已办成：** 或 1.中文无空格写法，但避免误伤小数如 1.5 / 2.0
            if !nextChar.isNumber && !nextChar.isASCII {
                let c = String(t[afterS...]).trimmingCharacters(in: .whitespaces)
                return c.isEmpty ? nil : ("\(digits).", c)
            }
            if nextChar == "*" || nextChar == "`" || nextChar == "[" {
                let c = String(t[afterS...]).trimmingCharacters(in: .whitespaces)
                return c.isEmpty ? nil : ("\(digits).", c)
            }
        }
        if sep == "、", afterS < t.endIndex {
            let c = String(t[afterS...]).trimmingCharacters(in: .whitespaces)
            return c.isEmpty ? nil : ("\(digits).", c)
        }
        return nil
    }

    private nonisolated static func parseTableRow(_ line: String) -> [String]? {
        var t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|") else { return nil }
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        let cells = t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        return cells.isEmpty ? nil : cells
    }

    private nonisolated static func parseTableSeparator(_ line: String) -> [LunaTableAlignment]? {
        guard let cells = parseTableRow(line), !cells.isEmpty else { return nil }
        var aligns: [LunaTableAlignment] = []
        for cell in cells {
            let clean = cell.trimmingCharacters(in: .whitespaces)
            let core = clean.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard core.count >= 2 && core.allSatisfy({ $0 == "-" }) else { return nil }
            aligns.append(clean.hasPrefix(":") && clean.hasSuffix(":") ? .center : (clean.hasSuffix(":") ? .trailing : .leading))
        }
        return aligns
    }

    private nonisolated static func pad<T>(_ arr: [T], to count: Int, fill: T) -> [T] {
        arr.count >= count ? Array(arr.prefix(count)) : arr + Array(repeating: fill, count: count - arr.count)
    }
}

// MARK: - 独立冻结块子视图（聊天页与长文档 UICollectionView 块级真虚拟化共用，零双层嵌套）

struct LunaMarkdownBlockRow: View, Equatable {
    nonisolated static let longCodeCollapseThresholdLines = 120
    nonisolated static let longCodePreviewLineCount = 40

    static func == (lhs: LunaMarkdownBlockRow, rhs: LunaMarkdownBlockRow) -> Bool {
        lhs.block == rhs.block
            && lhs.isUser == rhs.isUser
            && lhs.isStreamingTail == rhs.isStreamingTail
            && lhs.precomputedInline == rhs.precomputedInline
            && lhs.precomputedCode == rhs.precomputedCode
            && lhs.precomputedTableLayout == rhs.precomputedTableLayout
            && lhs.enableReaderTextSelection == rhs.enableReaderTextSelection
            && lhs.isHighlighted == rhs.isHighlighted
    }

    let block: LunaRichBlock
    let isUser: Bool
    let isStreamingTail: Bool
    var precomputedInline: AttributedString? = nil
    var precomputedCode: AttributedString? = nil
    var precomputedTableLayout: LunaPrecomputedTableLayout? = nil
    var enableReaderTextSelection: Bool = false
    var isHighlighted: Bool = false

    @State private var copiedCodeId: Int? = nil
    @State private var isQuoteExpanded: Bool = false
    @State private var isCodeExpanded: Bool = false

    var body: some View {
        blockContent
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHighlighted ? LunaColors.accent.opacity(0.14) : Color.clear)
                    .padding(.horizontal, -6)
                    .padding(.vertical, -3)
            )
            .animation(.easeInOut(duration: 0.25), value: isHighlighted)
    }

    @ViewBuilder
    private var blockContent: some View {
        switch block {
        case .heading(_, let level, let content):
            applyReaderSelection(headingView(level: level, content: content), copyableText: content)
        case .table(_, let headers, let alignments, let rows):
            LunaMarkdownTableView(
                headers: headers,
                alignments: alignments,
                rows: rows,
                isUser: isUser,
                isStreaming: isStreamingTail,
                precomputedLayout: precomputedTableLayout
            )
            .equatable()
        case .callout(_, let kind, let title, let content):
            applyReaderSelection(calloutView(kind: kind, title: title, content: content), copyableText: content)
        case .bullet(_, let level, let marker, let content):
            let row = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).font(LunaTypography.chatBodySemibold).foregroundStyle(LunaColors.accent)
                    .frame(minWidth: marker.count > 1 ? 22 : 11, alignment: .leading)
                inlineText(content).font(LunaTypography.chatBody).lineSpacing(LunaTypography.chatLineSpacing).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, CGFloat(min(level, 4)) * 14)
            applyReaderSelection(row, copyableText: content)
        case .checklist(_, let level, let checked, let content):
            let row = HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(LunaTypography.chatBody)
                    .foregroundStyle(checked ? LunaColors.success : LunaColors.secondaryText)
                inlineText(content).font(LunaTypography.chatBody).lineSpacing(LunaTypography.chatLineSpacing).strikethrough(checked, color: LunaColors.secondaryText)
                    .foregroundStyle(checked ? LunaColors.secondaryText : LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, CGFloat(min(level, 4)) * 14)
            applyReaderSelection(row, copyableText: content)
        case .quote(let id, let content):
            applyReaderSelection(quoteCardView(id: id, content: content), copyableText: content)
        case .divider:
            Divider().overlay(LunaColors.separator).padding(.vertical, 3)
        case .chart(let id, let rawJSON, let spec, let streaming):
            if streaming { LunaSkeletonMediaCard(title: "正在生成数据图表…", icon: "chart.bar.xaxis") }
            else if let spec { LunaNativeChartCard(spec: spec) }
            else { codeBlockView(id: id, lang: "chart", code: rawJSON, hint: "图表数据格式未完整，已平滑回退为文本展示") }
        case .htmlView(let id, let html, let title, let streaming):
            if streaming { LunaSkeletonMediaCard(title: "正在生成图表视图…", icon: "chart.xyaxis.line") }
            else { LunaHTMLChartCardView(html: html, title: title, blockId: id, copiedCodeId: $copiedCodeId, onCopy: LunaClipboard.copy) }
        case .mermaid(let id, let code, let streaming):
            if streaming { LunaSkeletonMediaCard(title: "正在绘制流程图…", icon: "point.3.connected.trianglepath.dotted") }
            else { LunaMermaidCardView(code: code, blockId: id, copiedCodeId: $copiedCodeId, onCopy: LunaClipboard.copy) }
        case .code(let id, let lang, let code, _):
            codeBlockView(id: id, lang: lang, code: code, hint: nil)
        case .paragraph(_, let content):
            let p = inlineText(content)
                .font(LunaTypography.chatBody)
                .lineSpacing(LunaTypography.chatLineSpacing)
                .foregroundStyle(LunaColors.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            applyReaderSelection(p, copyableText: content)
        }
    }

    @ViewBuilder
    private func applyReaderSelection<V: View>(_ view: V, copyableText: String) -> some View {
        if enableReaderTextSelection {
            view
                .textSelection(.enabled)
                .contextMenu {
                    Button {
                        LunaHaptics.light()
                        LunaClipboard.copy(InlineMarkdownCache.stripResidualMarkers(copyableText))
                    } label: {
                        Label("复制本段内容", systemImage: "doc.on.doc")
                    }
                }
        } else {
            view
        }
    }

    private func headingView(level: Int, content: String) -> some View {
        let font = LunaTypography.mdHeading(level)
        #if os(macOS)
        let topPad: CGFloat = level == 1 ? 14 : (level == 2 ? 12 : (level == 3 ? 8 : 6))
        let bottomPad: CGFloat = level == 1 ? 4 : (level == 2 ? 3 : 2)
        #else
        let topPad: CGFloat = level == 1 ? 8 : (level == 2 ? 6 : 4)
        let bottomPad: CGFloat = level <= 2 ? 2 : 1
        #endif
        return VStack(alignment: .leading, spacing: 4) {
            inlineText(content).font(font).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
            if level <= 2 && !isUser { Rectangle().fill(LunaColors.separator).frame(height: 0.5) }
        }
        .padding(.top, topPad)
        .padding(.bottom, bottomPad)
    }

    private func quoteCardView(id: Int, content: String) -> some View {
        let isLong = content.count > 160 || content.components(separatedBy: "\n").count > 4
        let cardFill = isUser ? LunaColors.background.opacity(0.72) : LunaColors.surfacePrimary
        let cardBorder = isUser ? LunaColors.separator.opacity(0.8) : LunaColors.rimTop

        return HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(isUser ? LunaColors.accent : LunaColors.accent.opacity(0.82))
                .frame(width: 3)
                .padding(.vertical, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "quote.opening")
                        .font(LunaTypography.microSemibold)
                        .foregroundStyle(LunaColors.accent.opacity(0.85))
                    Text("引用")
                        .font(LunaTypography.metaSemibold)
                        .foregroundStyle(LunaColors.accent.opacity(0.85))
                    Spacer(minLength: 4)
                    if isLong {
                        Button {
                            LunaHaptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isQuoteExpanded.toggle()
                            }
                        } label: {
                            Text(isQuoteExpanded ? "收起" : "展开全文")
                                .font(LunaTypography.metaSemibold)
                                .foregroundStyle(LunaColors.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }

                inlineText(content)
                    .font(LunaTypography.quoteBody)
                    .lineSpacing(LunaTypography.quoteLineSpacing)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit((isLong && !isQuoteExpanded) ? 4 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.6)
        )
    }

    private func calloutView(kind: LunaCalloutKind, title: String?, content: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(kind.tint).frame(width: 3.5)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: kind.icon).font(LunaTypography.metaSemibold).foregroundStyle(kind.tint)
                    Text(title?.isEmpty == false ? title! : kind.label).font(LunaTypography.metaSemibold).foregroundStyle(kind.tint)
                }
                inlineText(content).font(LunaTypography.chatBody).lineSpacing(LunaTypography.chatLineSpacing).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(isUser ? LunaColors.background.opacity(0.72) : kind.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(kind.tint.opacity(0.24), lineWidth: 0.75))
    }

    private func codeBlockView(id: Int, lang: String, code: String, hint: String?) -> some View {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        let isVeryLong = lines.count > Self.longCodeCollapseThresholdLines
        let shouldCollapse = isVeryLong && !isCodeExpanded
        let displayPlainCode = shouldCollapse ? lines.prefix(Self.longCodePreviewLineCount).joined(separator: "\n") : code

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(lang.isEmpty ? "代码" : lang).font(LunaTypography.metaMedium).foregroundStyle(LunaColors.secondaryText)
                if isVeryLong {
                    Text("· \(lines.count) 行").font(LunaTypography.micro).foregroundStyle(LunaColors.tertiaryText)
                }
                if let hint { Text("· \(hint)").font(LunaTypography.micro).foregroundStyle(LunaColors.warning).lineLimit(1) }
                Spacer()
                Button {
                    LunaClipboard.copy(code); copiedCodeId = id
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1500))
                        if copiedCodeId == id { copiedCodeId = nil }
                    }
                } label: {
                    Label(copiedCodeId == id ? "已复制" : "复制", systemImage: copiedCodeId == id ? "checkmark" : "doc.on.doc")
                        .font(LunaTypography.metaMedium).foregroundStyle(copiedCodeId == id ? LunaColors.success : LunaColors.secondaryText)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 7).background(LunaColors.surfacePrimary)
            Rectangle().fill(LunaColors.separator).frame(height: 0.5)
            ScrollView(.horizontal, showsIndicators: true) {
                Group {
                    if !shouldCollapse, let precomputedCode {
                        Text(precomputedCode)
                    } else if shouldCollapse {
                        Text(LunaFastCodeHighlighter.highlight(displayPlainCode, language: lang))
                    } else {
                        Text(code)
                    }
                }
                .font(LunaTypography.codeBody)
                .lineSpacing(LunaTypography.codeLineSpacing)
                .foregroundStyle(LunaColors.primaryText)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isVeryLong {
                Divider().overlay(LunaColors.separator.opacity(0.5))
                HStack {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isCodeExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCodeExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                            Text(isCodeExpanded ? "收起代码" : "展开完整代码（共 \(lines.count) 行）")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(LunaColors.surfacePrimary)
            }
        }
        .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
    }

    @ViewBuilder
    private func inlineText(_ raw: String) -> some View {
        if !isStreamingTail, let precomputedInline {
            Text(precomputedInline)
        } else {
            let cleaned = raw.contains("file://") ? LunaMarkdownView.simplifyLocalFileLinks(raw) : raw
            let attr = InlineMarkdownCache.shared.attributedString(
                for: cleaned,
                highlightStatusKeywords: !isUser,
                cacheResult: !isStreamingTail,
                isStreamingTail: isStreamingTail
            )
            // P0-3：流式末段直接渲染原生 Text，下线逐帧 130ms withAnimation 频闪，且保持 isStreamingTail 切换零视图重建跳变
            if let attr {
                Text(attr)
            } else {
                Text(InlineMarkdownCache.stripResidualMarkers(cleaned))
            }
        }
    }
}
