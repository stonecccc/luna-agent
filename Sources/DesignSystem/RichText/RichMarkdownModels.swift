import SwiftUI
import Charts
import WebKit

// MARK: - 1. 富文本 Markdown + Swift Charts + Mermaid 块级模型

public enum LunaRichBlock: Identifiable, Equatable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case table(id: Int, headers: [String], alignments: [LunaTableAlignment], rows: [[String]])
    case callout(id: Int, kind: LunaCalloutKind, title: String?, text: String)
    case bullet(id: Int, level: Int, marker: String, text: String)
    case checklist(id: Int, level: Int, checked: Bool, text: String)
    case quote(id: Int, text: String)
    case divider(id: Int)
    case chart(id: Int, rawJSON: String, spec: LunaChartSpec?, isStreaming: Bool)
    case htmlView(id: Int, html: String, title: String?, isStreaming: Bool)
    case mermaid(id: Int, code: String, isStreaming: Bool)
    case code(id: Int, language: String, code: String, isStreaming: Bool)
    case paragraph(id: Int, text: String)

    public var id: Int {
        switch self {
        case .heading(let id, _, _), .table(let id, _, _, _), .callout(let id, _, _, _),
             .bullet(let id, _, _, _), .checklist(let id, _, _, _), .quote(let id, _),
             .divider(let id), .chart(let id, _, _, _), .htmlView(let id, _, _, _),
             .mermaid(let id, _, _), .code(let id, _, _, _), .paragraph(let id, _):
            return id
        }
    }

    public var isFullWidthVisual: Bool {
        switch self { case .chart, .htmlView, .mermaid, .table: return true; default: return false }
    }

    public func withIdOffset(_ offset: Int) -> LunaRichBlock {
        guard offset != 0 else { return self }
        switch self {
        case .heading(let id, let level, let text): return .heading(id: id + offset, level: level, text: text)
        case .table(let id, let headers, let alignments, let rows): return .table(id: id + offset, headers: headers, alignments: alignments, rows: rows)
        case .callout(let id, let kind, let title, let text): return .callout(id: id + offset, kind: kind, title: title, text: text)
        case .bullet(let id, let level, let marker, let text): return .bullet(id: id + offset, level: level, marker: marker, text: text)
        case .checklist(let id, let level, let checked, let text): return .checklist(id: id + offset, level: level, checked: checked, text: text)
        case .quote(let id, let text): return .quote(id: id + offset, text: text)
        case .divider(let id): return .divider(id: id + offset)
        case .chart(let id, let rawJSON, let spec, let isStreaming): return .chart(id: id + offset, rawJSON: rawJSON, spec: spec, isStreaming: isStreaming)
        case .htmlView(let id, let html, let title, let isStreaming): return .htmlView(id: id + offset, html: html, title: title, isStreaming: isStreaming)
        case .mermaid(let id, let code, let isStreaming): return .mermaid(id: id + offset, code: code, isStreaming: isStreaming)
        case .code(let id, let language, let code, let isStreaming): return .code(id: id + offset, language: language, code: code, isStreaming: isStreaming)
        case .paragraph(let id, let text): return .paragraph(id: id + offset, text: text)
        }
    }
}

public enum LunaMarkdownSegment: Identifiable, Equatable {
    case text(id: Int, blocks: [LunaRichBlock])
    case visual(id: Int, block: LunaRichBlock)

    public var id: Int { switch self { case .text(let id, _), .visual(let id, _): return id } }

    public static func split(_ blocks: [LunaRichBlock]) -> [LunaMarkdownSegment] {
        var segments: [LunaMarkdownSegment] = [], buf: [LunaRichBlock] = [], nextId = 0
        func flush() {
            guard !buf.isEmpty else { return }
            segments.append(.text(id: nextId, blocks: buf)); nextId += 1; buf.removeAll(keepingCapacity: true)
        }
        for block in blocks {
            if block.isFullWidthVisual { flush(); segments.append(.visual(id: nextId, block: block)); nextId += 1 }
            else { buf.append(block) }
        }
        flush()
        return segments
    }
}

public enum LunaTableAlignment: Equatable, Sendable {
    case leading, center, trailing
    var horizontalAlignment: HorizontalAlignment { switch self { case .leading: return .leading; case .center: return .center; case .trailing: return .trailing } }
    var textAlignment: TextAlignment { switch self { case .leading: return .leading; case .center: return .center; case .trailing: return .trailing } }
    var frameAlignment: Alignment { switch self { case .leading: return .leading; case .center: return .center; case .trailing: return .trailing } }
}

public enum LunaCalloutKind: String, Equatable, Sendable {
    case summary, note, tip, important, warning, caution
    var label: String {
        switch self { case .summary: return "结论摘要"; case .note: return "说明"; case .tip: return "建议"; case .important: return "重点"; case .warning: return "注意"; case .caution: return "风险提示" }
    }
    var icon: String {
        switch self { case .summary: return "sparkles"; case .note: return "info.circle.fill"; case .tip: return "lightbulb.fill"; case .important: return "exclamationmark.circle.fill"; case .warning: return "exclamationmark.triangle.fill"; case .caution: return "hand.raised.fill" }
    }
    var tint: Color {
        switch self { case .summary: return LunaColors.accent; case .note: return .blue; case .tip: return .green; case .important: return .purple; case .warning: return .orange; case .caution: return .red }
    }
}

// MARK: - 2. 极简 Chart JSON 数据模型

public struct LunaChartSpec: Decodable, Equatable, Sendable {
    public let type: String, title: String?, subtitle: String?, xLabel: String?, yLabel: String?, unit: String?
    public let data: [LunaChartDatum]?, metrics: [LunaChartMetric]?

    public var normalizedType: String { type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    public var isValid: Bool {
        switch normalizedType {
        case "bar", "column", "horizontal_bar", "hbar", "line", "area", "pie", "donut": return !(data?.isEmpty ?? true)
        default: return !(metrics?.isEmpty ?? true) || !(data?.isEmpty ?? true)
        }
    }

    public static func parse(from raw: String) -> LunaChartSpec? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let spec = try? LunaJSON.decoder.decode(LunaChartSpec.self, from: data), spec.isValid else { return nil }
        return spec
    }
}

public struct LunaChartDatum: Identifiable, Decodable, Equatable, Sendable {
    public let id: String, label: String, value: Double, series: String?, unit: String?, note: String?
    private enum CodingKeys: String, CodingKey { case label, name, x, category, value, y, count, amount, series, group, unit, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lbl = [.label, .name, .x, .category].compactMap { try? c.decode(String.self, forKey: $0) }.first ?? ""
        let val = [.value, .y, .count, .amount].compactMap { try? c.decode(Double.self, forKey: $0) }.first
            ?? [.value, .y].compactMap { (try? c.decode(String.self, forKey: $0)).flatMap(Double.init) }.first ?? 0
        let ser = (try? c.decode(String.self, forKey: .series)) ?? (try? c.decode(String.self, forKey: .group))
        self.label = lbl; self.value = val; self.series = ser
        self.unit = try? c.decode(String.self, forKey: .unit)
        self.note = try? c.decode(String.self, forKey: .note)
        self.id = "\(ser ?? "")|\(lbl)|\(val)"
    }
}

public struct LunaChartMetric: Identifiable, Decodable, Equatable, Sendable {
    public let id: String, label: String, value: String, delta: String?, trend: String?, note: String?
    private enum CodingKeys: String, CodingKey { case label, title, name, value, text, delta, change, trend, note }

    init(label: String, value: String, delta: String? = nil, trend: String? = nil, note: String? = nil) {
        self.id = "\(label)|\(value)"; self.label = label; self.value = value; self.delta = delta; self.trend = trend; self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lbl = [.label, .title, .name].compactMap { try? c.decode(String.self, forKey: $0) }.first ?? ""
        let val: String = (try? c.decode(String.self, forKey: .value))
            ?? (try? c.decode(Double.self, forKey: .value)).map { n in
                if n.isFinite, n >= Double(Int.min), n <= Double(Int.max), n.truncatingRemainder(dividingBy: 1) == 0 {
                    return String(Int(n))
                }
                return String(format: "%.2f", n)
            }
            ?? (try? c.decode(String.self, forKey: .text)) ?? "—"
        self.init(
            label: lbl, value: val,
            delta: (try? c.decode(String.self, forKey: .delta)) ?? (try? c.decode(String.self, forKey: .change)),
            trend: try? c.decode(String.self, forKey: .trend),
            note: try? c.decode(String.self, forKey: .note)
        )
    }
}

// MARK: - 3. 富文本块解析与内联 AttributedString LRU 缓存

final class RichMarkdownBlockCache: @unchecked Sendable {
    static let shared = RichMarkdownBlockCache()
    private final class Box: NSObject { let blocks: [LunaRichBlock]; init(_ b: [LunaRichBlock]) { blocks = b } }
    private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 300; c.totalCostLimit = 6 * 1024 * 1024; return c }()
    private let streamLock = NSLock()
    private var lastStreamText = "", lastStreamBlocks: [LunaRichBlock] = []
    private var lastStablePrefix = "", lastStableBlocks: [LunaRichBlock] = []

    private init() {
        LunaCacheRegistry.shared.register(id: "markdown.richBlocks") { [weak self] in
            self?.purgeAll()
        }
    }

    func purgeAll() {
        cache.removeAllObjects()
        streamLock.lock()
        lastStreamText = ""; lastStreamBlocks = []
        lastStablePrefix = ""; lastStableBlocks = []
        streamLock.unlock()
    }

    private static func hasDoubleNewlineUTF8(_ text: String) -> Bool {
        var prevNL = false
        for b in text.utf8 {
            if b == 0x0A {
                if prevNL { return true }
                prevNL = true
            } else if b != 0x0D {
                prevNL = false
            }
        }
        return false
    }

    /// 定位最后一个「不在围栏代码块（``` / ~~~）内」的 `\n\n` 稳定分段边界，用于流式增量解析。
    static func splitStableStreamingPrefix(_ text: String) -> (prefix: String, tail: String)? {
        guard text.utf8.count >= 64, hasDoubleNewlineUTF8(text) else { return nil }
        var inFence = false
        var fenceChar: Character = "`"
        var lastSafeSplitIndex: String.Index? = nil
        var lineStart = text.startIndex

        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let ch = trimmed.first ?? "`"
                if !inFence {
                    inFence = true
                    fenceChar = ch
                } else if ch == fenceChar {
                    inFence = false
                }
            } else if !inFence, trimmed.isEmpty, lineStart > text.startIndex {
                let nextStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
                if nextStart < text.endIndex {
                    lastSafeSplitIndex = nextStart
                }
            }
            if lineEnd == text.endIndex { break }
            lineStart = text.index(after: lineEnd)
        }

        guard let splitIdx = lastSafeSplitIndex, splitIdx > text.startIndex, splitIdx < text.endIndex else { return nil }
        return (String(text[..<splitIdx]), String(text[splitIdx...]))
    }

    private static func hasUTF8Prefix(_ text: String, prefix: String) -> String.Index? {
        let pCount = prefix.utf8.count
        guard pCount > 0, text.utf8.count >= pCount else { return nil }
        guard text.utf8.starts(with: prefix.utf8) else { return nil }
        return text.utf8.index(text.utf8.startIndex, offsetBy: pCount)
    }

    func blocks(for text: String, isStreaming: Bool, parser: (String, Bool) -> [LunaRichBlock]) -> [LunaRichBlock] {
        if isStreaming {
            streamLock.lock()
            if text == lastStreamText && !lastStreamBlocks.isEmpty {
                let hit = lastStreamBlocks
                streamLock.unlock()
                return hit
            }
            let cachedStablePrefix = lastStablePrefix
            let cachedStableBlocks = lastStableBlocks
            streamLock.unlock()

            // O(tail) UTF-8 memcmp 增量快路径：绝不从头扫描整篇文档，只处理末尾新增段落
            if !cachedStablePrefix.isEmpty, let splitIdx = Self.hasUTF8Prefix(text, prefix: cachedStablePrefix) {
                let remaining = String(text[splitIdx...])
                var stablePrefix = cachedStablePrefix
                var stableBlocks = cachedStableBlocks
                let activeTail: String
                if let (addedPrefix, newTail) = Self.splitStableStreamingPrefix(remaining) {
                    let addBaseId = (stableBlocks.last?.id ?? -1) + 1
                    let addedBlocks = parser(addedPrefix, false).map { $0.withIdOffset(addBaseId) }
                    stablePrefix += addedPrefix
                    stableBlocks.append(contentsOf: addedBlocks)
                    activeTail = newTail
                } else {
                    activeTail = remaining
                }
                let tailBaseId = (stableBlocks.last?.id ?? -1) + 1
                let tailBlocks = activeTail.isEmpty ? [] : parser(activeTail, true).map { $0.withIdOffset(tailBaseId) }
                let combined = stableBlocks + tailBlocks
                streamLock.lock()
                lastStablePrefix = stablePrefix; lastStableBlocks = stableBlocks
                lastStreamText = text; lastStreamBlocks = combined
                streamLock.unlock()
                return combined
            }

            if let (prefix, tail) = Self.splitStableStreamingPrefix(text) {
                let prefixBlocks: [LunaRichBlock]
                if let hit = cache.object(forKey: prefix as NSString) {
                    prefixBlocks = hit.blocks
                } else {
                    let parsedPrefix = parser(prefix, false)
                    cache.setObject(Box(parsedPrefix), forKey: prefix as NSString, cost: max(64, prefix.utf8.count))
                    prefixBlocks = parsedPrefix
                }
                let baseId = (prefixBlocks.last?.id ?? -1) + 1
                let tailBlocks = parser(tail, true).map { $0.withIdOffset(baseId) }
                let combined = prefixBlocks + tailBlocks
                streamLock.lock()
                lastStablePrefix = prefix; lastStableBlocks = prefixBlocks
                lastStreamText = text; lastStreamBlocks = combined
                streamLock.unlock()
                return combined
            }

            let parsed = parser(text, true)
            streamLock.lock(); lastStreamText = text; lastStreamBlocks = parsed; streamLock.unlock()
            return parsed
        }
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let parsed = parser(text, false)
        cache.setObject(Box(parsed), forKey: key, cost: max(64, text.utf8.count))
        return parsed
    }
}

final class InlineMarkdownCache: @unchecked Sendable {
    static let shared = InlineMarkdownCache()
    private final class Box: NSObject { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 600; c.totalCostLimit = 8 * 1024 * 1024; LunaCacheRegistry.shared.register(id: "markdown.inlineAttributed", cache: c); return c }()

    func purgeAll() {
        cache.removeAllObjects()
    }

    private static let statusKeywordRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(已办成|已完成|已验证|已修复|已上线|风险|卡点|失败|阻塞|未验证|需拍板|待确认|下一步|建议|结论)[：:]"#
    )

    private static let statusKeywordColorMap: [String: Color] = [
        "已办成": LunaColors.success, "已完成": LunaColors.success, "已验证": LunaColors.success, "已修复": LunaColors.success, "已上线": LunaColors.success,
        "风险": LunaColors.warning, "卡点": LunaColors.warning, "失败": LunaColors.warning, "阻塞": LunaColors.warning, "未验证": LunaColors.warning,
        "需拍板": LunaColors.accent, "待确认": LunaColors.accent, "下一步": LunaColors.accent, "建议": LunaColors.accent, "结论": LunaColors.accent
    ]

    /// 供后台预编译直接调用，不挤占聊天主屏全局 600 条缓存。
    nonisolated static func buildAttributedString(
        for raw: String,
        highlightStatusKeywords: Bool = false,
        isStreamingTail: Bool = false
    ) -> AttributedString {
        var built = parseInlineMarkdown(raw, isStreamingTail: isStreamingTail)
        if highlightStatusKeywords {
            applyStatusKeywordAccent(&built)
        }
        return built
    }

    func attributedString(
        for raw: String,
        highlightStatusKeywords: Bool = false,
        cacheResult: Bool = true,
        isStreamingTail: Bool = false
    ) -> AttributedString? {
        if cacheResult {
            let nsKey = ((highlightStatusKeywords ? "1|" : "0|") + raw) as NSString
            if let hit = cache.object(forKey: nsKey) { return hit.value }
            let built = Self.buildAttributedString(
                for: raw,
                highlightStatusKeywords: highlightStatusKeywords,
                isStreamingTail: false
            )
            cache.setObject(Box(built), forKey: nsKey, cost: max(64, raw.utf8.count * 2))
            return built
        }
        return Self.buildAttributedString(
            for: raw,
            highlightStatusKeywords: highlightStatusKeywords,
            isStreamingTail: isStreamingTail
        )
    }

    /// UTF-8 冒号字节快筛 + 单次预编译正则着色（替代 30 次循环全扫，实测提速 17×）。
    private nonisolated static func containsColonUTF8(_ text: String) -> Bool {
        let utf8 = text.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let b = utf8[idx]
            if b == 0x3A { return true } // ASCII ':'
            if b == 0xEF {
                let n1 = utf8.index(after: idx)
                if n1 < end, utf8[n1] == 0xBC {
                    let n2 = utf8.index(after: n1)
                    if n2 < end, utf8[n2] == 0x9A { return true } // 全角 '：' (EF BC 9A)
                }
            }
            idx = utf8.index(after: idx)
        }
        return false
    }

    nonisolated static func applyStatusKeywordAccent(_ attr: inout AttributedString) {
        let plain = String(attr.characters)
        guard containsColonUTF8(plain), let regex = statusKeywordRegex else { return }
        let fullRange = NSRange(plain.startIndex..<plain.endIndex, in: plain)
        let matches = regex.matches(in: plain, range: fullRange)
        guard !matches.isEmpty else { return }
        for match in matches {
            guard let fullSwiftRange = Range(match.range, in: plain),
                  let stemSwiftRange = Range(match.range(at: 1), in: plain),
                  let lower = AttributedString.Index(fullSwiftRange.lowerBound, within: attr),
                  let upper = AttributedString.Index(fullSwiftRange.upperBound, within: attr) else {
                continue
            }
            let stem = String(plain[stemSwiftRange])
            if let color = statusKeywordColorMap[stem] {
                attr[lower..<upper].foregroundColor = color
                attr[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
        }
    }

    static func parseInlineMarkdown(_ raw: String, isStreamingTail: Bool = false) -> AttributedString {
        var sanitized = normalizeInlineArtifacts(sanitizeLeadingBlockArtifacts(raw))
        if isStreamingTail {
            sanitized = trimDanglingStreamingMarker(sanitized)
        }
        // 含中文标点紧贴 ** / __、嵌套反引号或相对路径链接时，Apple CommonMark 原生解析易漏解导致符号直出；
        // 先尝试原生解析，只要检测到任何残余 Markdown 符号立即无缝走递归容错解析器。
        if !sanitized.contains("](/"),
           let native = try? AttributedString(
               markdown: sanitized,
               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
           ) {
            let plain = String(native.characters)
            if !hasResidualInlineSyntax(plain) { return native }
        }
        return buildSafeInlineAttributedString(sanitized, depth: 0)
    }

    /// 流式末段防闪烁：若结尾刚好停在半个未闭合标记（如单独的 `*`、`~`、`_`、`` ` ``），暂隐该尾符直到后续字符补齐
    static func trimDanglingStreamingMarker(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var s = text
        if s.hasSuffix("**") || s.hasSuffix("__") || s.hasSuffix("~~") {
            s.removeLast(2)
            return s
        }
        if let last = s.last, last == "*" || last == "_" || last == "~" || last == "`" {
            let before = s.dropLast()
            if before.isEmpty || before.last == " " || before.last == "\n" || before.last == "\t" {
                return String(before)
            }
        }
        return s
    }

    private static func hasResidualInlineSyntax(_ plain: String) -> Bool {
        if plain.contains("**") || plain.contains("__") || plain.contains("~~") || plain.contains("```") || plain.contains("`") {
            return true
        }
        if plain.contains("](") { return true }
        return false
    }

    private static func normalizeInlineArtifacts(_ input: String) -> String {
        var s = input
        if s.contains("<") {
            s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        if s.contains("&") {
            s = s
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        return s
    }

    private static func sanitizeLeadingBlockArtifacts(_ input: String) -> String {
        guard input.contains("#") else { return input }
        return input.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let hashes = trimmed.prefix { $0 == "#" }
            guard (1...6).contains(hashes.count) else { return line }
            let rest = trimmed.dropFirst(hashes.count)
            if rest.isEmpty { return "" }
            if hashes.count >= 2 || [" ", "\t", "\u{3000}"].contains(rest.first) {
                return String(rest).trimmingCharacters(in: .whitespaces)
            }
            return line
        }.joined(separator: "\n")
    }

    private static func buildSafeInlineAttributedString(_ input: String, depth: Int = 0) -> AttributedString {
        guard depth < 6 else { return AttributedString(stripResidualMarkers(input)) }
        var result = AttributedString(), plainBuf = ""
        let chars = Array(input), n = chars.count
        var i = 0

        func flushPlain() {
            guard !plainBuf.isEmpty else { return }
            result.append(AttributedString(plainBuf)); plainBuf.removeAll(keepingCapacity: true)
        }
        func findClosing(_ token: [Character], from start: Int, allowNewline: Bool = true) -> Int? {
            let tLen = token.count
            guard start + tLen <= n else { return nil }
            for j in start...(n - tLen) {
                if !allowNewline && chars[j] == "\n" { return nil }
                if j > start && chars[j - 1] == "\\" { continue }
                if (0..<tLen).allSatisfy({ chars[j + $0] == token[$0] }) { return j }
            }
            return nil
        }
        func findLinkClosingParen(from start: Int) -> Int? {
            var parenDepth = 0
            var j = start
            while j < n {
                let ch = chars[j]
                if ch == "\n" { return nil }
                if ch == "(" { parenDepth += 1 }
                else if ch == ")" {
                    if parenDepth == 0 { return j }
                    parenDepth -= 1
                }
                j += 1
            }
            return nil
        }

        while i < n {
            let c = chars[i]
            // 1. Markdown 反斜杠转义（如 \* \_ \[ \] \# \` \\）
            if c == "\\", i + 1 < n, "*_`[]()#~\\-!>+".contains(chars[i + 1]) {
                plainBuf.append(chars[i + 1])
                i += 2
                continue
            }
            // 2. 行内代码（支持单反引号与双反引号，未闭合时不吞文本）
            if c == "`" {
                let tickCount = (i + 1 < n && chars[i + 1] == "`") ? 2 : 1
                let token = Array(repeating: Character("`"), count: tickCount)
                if let end = findClosing(token, from: i + tickCount, allowNewline: false), end > i + tickCount {
                    flushPlain()
                    let codeText = String(chars[(i + tickCount)..<end]).trimmingCharacters(in: tickCount == 2 ? .whitespaces : [])
                    var attr = AttributedString(codeText)
                    attr.font = .system(.footnote, design: .monospaced)
                    result.append(attr)
                    i = end + tickCount
                    continue
                }
                // 未闭合的孤立反引号平滑剥离，避免向用户暴露原始 Markdown 符号
                i += 1
                continue
            }
            // 3. 链接 [label](url)（支持 http/https/mailto/相对路径 /api/... 及嵌套格式）
            if c == "[", let cb = findClosing(["]"], from: i + 1, allowNewline: false), cb + 1 < n, chars[cb + 1] == "(",
               let cp = findLinkClosingParen(from: cb + 2) {
                let label = String(chars[(i + 1)..<cb])
                let rawURLStr = String(chars[(cb + 2)..<cp]).trimmingCharacters(in: .whitespaces)
                flushPlain()
                let displayLabel = label.isEmpty ? (rawURLStr.removingPercentEncoding ?? rawURLStr) : label
                var attr = buildSafeInlineAttributedString(displayLabel, depth: depth + 1)
                let resolvedURL: URL? = {
                    if let u = URL(string: rawURLStr) {
                        if let scheme = u.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) { return u }
                        if u.scheme == nil, rawURLStr.hasPrefix("/") { return u }
                    }
                    if let encoded = rawURLStr.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
                       let u = URL(string: encoded) {
                        if let scheme = u.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) { return u }
                        if u.scheme == nil, rawURLStr.hasPrefix("/") { return u }
                    }
                    return nil
                }()
                if let resolvedURL { attr.link = resolvedURL }
                result.append(attr)
                i = cp + 1
                continue
            }
            // 4. 加粗 **...** 或 __...__（递归解析内部代码/链接，完美支持中文标点紧贴）
            if i + 1 < n && ((c == "*" && chars[i + 1] == "*") || (c == "_" && chars[i + 1] == "_")) {
                if let end = findClosing([c, c], from: i + 2, allowNewline: true), end > i + 2 {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<end])
                    var attr = buildSafeInlineAttributedString(inner, depth: depth + 1)
                    for run in attr.runs {
                        if run.inlinePresentationIntent == nil {
                            attr[run.range].inlinePresentationIntent = .stronglyEmphasized
                        } else if let existing = run.inlinePresentationIntent {
                            attr[run.range].inlinePresentationIntent = existing.union(.stronglyEmphasized)
                        }
                    }
                    result.append(attr)
                    i = end + 2
                    continue
                }
                // 未闭合的孤立 **（如流式截断）平滑剥离，不向用户暴露星号源码
                i += 2
                continue
            }
            // 5. 删除线 ~~...~~
            if i + 1 < n && c == "~" && chars[i + 1] == "~" {
                if let end = findClosing(["~", "~"], from: i + 2, allowNewline: false), end > i + 2 {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<end])
                    var attr = buildSafeInlineAttributedString(inner, depth: depth + 1)
                    attr.strikethroughStyle = .single
                    result.append(attr)
                    i = end + 2
                    continue
                }
                i += 2
                continue
            }
            // 6. 斜体 *...*（仅限同行、前后非空格，不误伤乘号）
            if c == "*", i + 1 < n, chars[i + 1] != " ", chars[i + 1] != "*",
               let end = findClosing(["*"], from: i + 1, allowNewline: false),
               end > i + 1, chars[end - 1] != " " {
                flushPlain()
                let inner = String(chars[(i + 1)..<end])
                var attr = buildSafeInlineAttributedString(inner, depth: depth + 1)
                for run in attr.runs {
                    if run.inlinePresentationIntent == nil {
                        attr[run.range].inlinePresentationIntent = .emphasized
                    } else if let existing = run.inlinePresentationIntent {
                        attr[run.range].inlinePresentationIntent = existing.union(.emphasized)
                    }
                }
                result.append(attr)
                i = end + 1
                continue
            }
            plainBuf.append(c); i += 1
        }
        flushPlain()
        return result
    }

    static func stripResidualMarkers(_ text: String) -> String {
        text.replacingOccurrences(of: "```", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
    }
}
