import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - 会话引用草稿模型（纯内存态，不改动持久化与后端协议，100% 向后兼容）

public struct LunaChatQuoteDraft: Equatable, Identifiable {
    public let id, messageId, senderLabel, quotedText, previewText: String

    public static func make(messageId: String, senderLabel: String, rawText: String, maxQuoteChars: Int = 600) -> LunaChatQuoteDraft? {
        let normalized = normalizeRawQuote(rawText, maxChars: maxQuoteChars)
        guard !normalized.isEmpty else { return nil }
        let singleLine = normalized.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let preview = singleLine.count > 120 ? String(singleLine.prefix(120)) + "…" : singleLine
        let cleanSender = senderLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(id: "\(messageId)-\(UUID().uuidString.prefix(8))", messageId: messageId, senderLabel: cleanSender.isEmpty ? "消息" : cleanSender, quotedText: normalized, previewText: preview)
    }

    public func composeMarkdown(with replyText: String) -> String {
        let quoteLines = quotedText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { let t = $0.trimmingCharacters(in: .whitespaces); return t.isEmpty ? ">" : "> \(t)" }.joined(separator: "\n")
        let cleanReply = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanReply.isEmpty ? quoteLines : "\(quoteLines)\n\n\(cleanReply)"
    }

    private static func normalizeRawQuote(_ raw: String, maxChars: Int) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n").map { line -> String in
            var s = line.trimmingCharacters(in: .whitespaces)
            while s.hasPrefix(">") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return s
        }
        var compacted: [String] = []; var lastEmpty = false
        for l in lines {
            if l.isEmpty { if !lastEmpty && !compacted.isEmpty { compacted.append("") }; lastEmpty = true }
            else { compacted.append(l); lastEmpty = false }
        }
        while compacted.last?.isEmpty == true { compacted.removeLast() }
        let joined = compacted.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.count > maxChars ? String(joined.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : joined
    }
}

public struct LunaQuoteParagraph: Identifiable, Equatable { public let id: Int; public let text: String; public let badge: String? }

public enum LunaQuoteParagraphExtractor {
    public static func extract(from rawText: String) -> [LunaQuoteParagraph] {
        let cleaned = LunaMarkdownView.simplifyLocalFileLinks(rawText).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let lines = cleaned.components(separatedBy: "\n")
        var items: [LunaQuoteParagraph] = [], buf: [String] = [], idx = 0, nextId = 0

        func flush(_ badge: String? = nil) {
            let j = buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !j.isEmpty { items.append(.init(id: nextId, text: j, badge: badge)); nextId += 1 }
            buf.removeAll(keepingCapacity: true)
        }

        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fp = String(repeating: trimmed.hasPrefix("```") ? "`" : "~", count: 3)
                idx += 1; var codeLines: [String] = []
                while idx < lines.count {
                    if lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(fp) { idx += 1; break }
                    codeLines.append(lines[idx]); idx += 1
                }
                let body = codeLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty { items.append(.init(id: nextId, text: body, badge: "代码片段")); nextId += 1 }
                continue
            }
            if trimmed.isEmpty { flush(); idx += 1; continue }
            let noSpace = trimmed.replacingOccurrences(of: " ", with: "")
            if noSpace.count >= 3 && (noSpace.allSatisfy { $0 == "-" } || noSpace.allSatisfy { $0 == "*" } || noSpace.allSatisfy { $0 == "_" }) { flush(); idx += 1; continue }
            if trimmed.hasPrefix(">") {
                flush(); var qLines: [String] = []
                while idx < lines.count, lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var s = lines[idx].trimmingCharacters(in: .whitespaces)
                    while s.hasPrefix(">") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
                    if !s.isEmpty { qLines.append(s) }; idx += 1
                }
                let qBody = qLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !qBody.isEmpty { items.append(.init(id: nextId, text: qBody, badge: "原引用")); nextId += 1 }
                continue
            }
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let rest = String(trimmed.dropFirst(hashes.count)).trimmingCharacters(in: .whitespaces)
                if (1...6).contains(hashes.count), !rest.isEmpty { flush(); items.append(.init(id: nextId, text: rest, badge: "标题")); nextId += 1; idx += 1; continue }
            }
            if isListLine(trimmed) { flush(); items.append(.init(id: nextId, text: trimmed, badge: nil)); nextId += 1; idx += 1; continue }
            buf.append(trimmed); idx += 1
        }
        flush()
        return items.isEmpty ? [.init(id: 0, text: cleaned, badge: nil)] : items
    }

    private static func isListLine(_ t: String) -> Bool {
        if ["- ", "* ", "+ ", "• "].contains(where: t.hasPrefix) { return true }
        let d = t.prefix(while: \.isNumber)
        guard !d.isEmpty, d.count <= 3, let first = t.dropFirst(d.count).first else { return false }
        return first == "、" || ((first == "." || first == ")") && t.dropFirst(d.count + 1).first == " ")
    }

    public static func shouldOfferParagraphPicker(for text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 60 || extract(from: t).count > 1
    }
}

public struct LunaQuoteSelectionTarget: Identifiable, Equatable {
    public enum Mode: String, CaseIterable, Identifiable { case paragraphs = "按段点选", freeSelect = "自由选词"; public var id: String { rawValue } }
    public let id, messageId, senderLabel, fullText: String; public let initialMode: Mode
    public init(messageId: String, senderLabel: String, fullText: String, initialMode: Mode) {
        self.id = "\(messageId)-\(initialMode.rawValue)-\(UUID().uuidString.prefix(6))"
        self.messageId = messageId; self.senderLabel = senderLabel; self.fullText = fullText; self.initialMode = initialMode
    }
}

// MARK: - 气泡底部轻量一键「引用」与「复制」快捷按钮（全消息类型统一覆盖）

enum LunaMessageShareableContentBuilder {
    static func build(
        renderedText: String,
        images: [LunaChatAttachmentItem] = [],
        markdownDocs: [LunaMarkdownPreviewReference] = [],
        files: [LunaChatAttachmentItem] = [],
        widgetSummary: String? = nil
    ) -> String {
        var parts: [String] = []
        let cleanText = renderedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanText.isEmpty { parts.append(cleanText) }

        let mdNames = markdownDocs.map(\.title).filter { !$0.isEmpty }
        if !mdNames.isEmpty {
            let line = "[文档] \(mdNames.joined(separator: "、"))"
            if cleanText.isEmpty || !mdNames.allSatisfy({ cleanText.contains($0) }) {
                parts.append(line)
            }
        }
        let imgNames = images.map(\.name).filter { !$0.isEmpty }
        if !imgNames.isEmpty {
            parts.append("[图片] \(imgNames.joined(separator: "、"))")
        } else if !images.isEmpty {
            parts.append("[图片] \(images.count) 张")
        }
        let fileNames = files.map(\.name).filter { !$0.isEmpty }
        if !fileNames.isEmpty {
            parts.append("[文件] \(fileNames.joined(separator: "、"))")
        }
        if let ws = widgetSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !ws.isEmpty {
            if cleanText.isEmpty || !cleanText.contains(ws) {
                parts.append("[卡片] \(ws)")
            }
        }
        return parts.joined(separator: "\n")
    }
}

struct LunaMessageQuickCopyButton: View {
    let textToCopy: String
    var onCopied: (() -> Void)? = nil
    @State private var showCopied = false
    @State private var resetTask: Task<Void, Never>? = nil

    var body: some View {
        Button {
            LunaClipboard.copy(textToCopy)
            LunaHaptics.light()
            onCopied?()
            resetTask?.cancel()
            withAnimation(.easeInOut(duration: 0.16)) { showCopied = true }
            resetTask = Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) { showCopied = false }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                Text(showCopied ? "已复制" : "复制")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(showCopied ? LunaColors.success : LunaColors.secondaryText.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                (showCopied ? LunaColors.success.opacity(0.14) : LunaColors.surfaceElevated.opacity(0.85)),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    showCopied ? LunaColors.success.opacity(0.42) : LunaColors.separator.opacity(0.75),
                    lineWidth: 0.6
                )
            )
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
        .accessibilityLabel("复制整段消息")
    }
}

struct LunaMessageQuickQuoteButton: View {
    let isQuoted: Bool
    let action: () -> Void

    var body: some View {
        Button {
            LunaHaptics.selection()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrowshape.turn.up.left")
                    .font(.system(size: 10, weight: .semibold))
                Text(isQuoted ? "已引用" : "引用")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isQuoted ? LunaColors.accent : LunaColors.secondaryText.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                (isQuoted ? LunaColors.accent.opacity(0.12) : LunaColors.surfaceSecondary.opacity(0.7)),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isQuoted ? LunaColors.accent.opacity(0.30) : LunaColors.rimTop.opacity(0.5),
                        lineWidth: 0.5
                    )
            )
            .frame(minWidth: 52, minHeight: 34, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
        .fixedSize(horizontal: true, vertical: false)
        .padding(.vertical, -5)
        .accessibilityLabel(isQuoted ? "已引用该条消息，点击继续输入" : "引用回复此消息")
        .help("引用回复")
    }
}

// MARK: - 输入框上方引用预览条 & 长按菜单

struct LunaChatQuotePreviewBar: View {
    let quote: LunaChatQuoteDraft; let onClear: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(LunaColors.accent).frame(width: 3).padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "quote.opening").font(.system(size: 9, weight: .bold)).foregroundStyle(LunaColors.accent)
                    Text("引用 · \(quote.senderLabel)").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).lineLimit(1)
                }
                Text(quote.previewText).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2).multilineTextAlignment(.leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { LunaHaptics.light(); onClear() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(LunaColors.tertiaryText).frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("取消引用")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct LunaMessageContextMenuContent: View {
    let messageId, senderLabel, text: String
    let onQuickQuote: (LunaChatQuoteDraft) -> Void; let onOpenQuotePicker: (LunaQuoteSelectionTarget) -> Void; let onCopyAll: () -> Void

    var body: some View {
        let multi = LunaQuoteParagraphExtractor.shouldOfferParagraphPicker(for: text)
        if multi {
            Button { LunaHaptics.selection(); onOpenQuotePicker(.init(messageId: messageId, senderLabel: senderLabel, fullText: text, initialMode: .paragraphs)) } label: { Label("引用某段", systemImage: "quote.opening") }
        }
        Button {
            if let d = LunaChatQuoteDraft.make(messageId: messageId, senderLabel: senderLabel, rawText: text, maxQuoteChars: 360) { LunaHaptics.selection(); onQuickQuote(d) }
        } label: { Label(multi ? "引用整条" : "引用", systemImage: multi ? "text.quote" : "quote.opening") }
        Button { LunaHaptics.selection(); onOpenQuotePicker(.init(messageId: messageId, senderLabel: senderLabel, fullText: text, initialMode: .freeSelect)) } label: { Label("选择文字", systemImage: "selection.pin.in.out") }
        Divider()
        Button(action: onCopyAll) { Label("复制全部", systemImage: "doc.on.doc") }
    }
}

// MARK: - 按段点选 / 自由选词引用弹窗

struct LunaChatQuotePickerSheet: View {
    let target: LunaQuoteSelectionTarget; let onSelectQuote: (LunaChatQuoteDraft) -> Void; let onCopiedSelection: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var mode: LunaQuoteSelectionTarget.Mode
    @State private var selectedFreeText = ""
    private let paragraphs: [LunaQuoteParagraph]

    init(target: LunaQuoteSelectionTarget, onSelectQuote: @escaping (LunaChatQuoteDraft) -> Void, onCopiedSelection: ((String) -> Void)? = nil) {
        self.target = target; self.onSelectQuote = onSelectQuote; self.onCopiedSelection = onCopiedSelection
        let extracted = LunaQuoteParagraphExtractor.extract(from: target.fullText)
        self.paragraphs = extracted
        self._mode = State(initialValue: (target.initialMode == .paragraphs && extracted.count <= 1) ? .freeSelect : target.initialMode)
    }

    private var cleanSelectedFreeText: String { selectedFreeText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if paragraphs.count > 1 {
                    Picker("引用方式", selection: $mode) { ForEach(LunaQuoteSelectionTarget.Mode.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
                }
                if mode == .paragraphs && paragraphs.count > 1 { paragraphsListView } else { freeSelectView }
            }
            .background(LunaColors.background).navigationTitle(mode == .paragraphs ? "点选要引用的段落" : "选择文字引用").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("引用整条") { applyQuote(raw: target.fullText, maxChars: 360) } }
            }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 420)
    }

    private var paragraphsListView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("轻点任意一段，即可带入输入框精准提问").font(.caption).foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 4)
                ForEach(paragraphs) { para in
                    Button { applyQuote(raw: para.text, maxChars: 1200) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(LunaColors.accent.opacity(0.75)).frame(width: 3).padding(.vertical, 2)
                            VStack(alignment: .leading, spacing: 5) {
                                if let badge = para.badge {
                                    Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                                        .padding(.horizontal, 7).padding(.vertical, 2).background(LunaColors.accentSoft, in: Capsule())
                                }
                                Text(para.text).font(.subheadline).foregroundStyle(LunaColors.primaryText).multilineTextAlignment(.leading).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "quote.opening").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText).padding(.top, 2)
                        }
                        .padding(12).background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.985))
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    private var freeSelectView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "hand.draw").font(.caption).foregroundStyle(LunaColors.accent)
                Text(cleanSelectedFreeText.isEmpty ? "长按或拖动选中任意文字，再点下方按钮引用" : "已选中 \(cleanSelectedFreeText.count) 字")
                    .font(.caption).foregroundStyle(cleanSelectedFreeText.isEmpty ? LunaColors.secondaryText : LunaColors.accent)
                Spacer()
            }.padding(.horizontal, 16).padding(.vertical, 8)
            LunaSelectableQuoteTextView(text: LunaMarkdownView.simplifyLocalFileLinks(target.fullText), selectedText: $selectedFreeText)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Button {
                    let t = cleanSelectedFreeText.isEmpty ? target.fullText : cleanSelectedFreeText
                    LunaClipboard.copy(t); LunaHaptics.light(); onCopiedSelection?(cleanSelectedFreeText.isEmpty ? "已复制全部内容" : "已复制选中文字"); dismiss()
                } label: {
                    Label(cleanSelectedFreeText.isEmpty ? "复制全部" : "复制选中", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                Button { applyQuote(raw: cleanSelectedFreeText, maxChars: 1200) } label: {
                    Label("引用选中文字", systemImage: "quote.opening").font(.subheadline.weight(.semibold))
                        .foregroundStyle(cleanSelectedFreeText.isEmpty ? LunaColors.tertiaryText : .white).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(cleanSelectedFreeText.isEmpty ? LunaColors.surfaceElevated : LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(cleanSelectedFreeText.isEmpty)
            }.padding(.horizontal, 16).padding(.vertical, 12).background(LunaColors.background)
        }
    }

    private func applyQuote(raw: String, maxChars: Int) {
        guard let d = LunaChatQuoteDraft.make(messageId: target.messageId, senderLabel: target.senderLabel, rawText: raw, maxQuoteChars: maxChars) else { return }
        LunaHaptics.success(); onSelectQuote(d); dismiss()
    }
}

// MARK: - 跨平台原生可自由选词文本容器

#if os(iOS)
private struct LunaSelectableQuoteTextView: UIViewRepresentable {
    let text: String; @Binding var selectedText: String
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView(); tv.isEditable = false; tv.isSelectable = true; tv.backgroundColor = .clear
        tv.font = .preferredFont(forTextStyle: .body); tv.textColor = .label; tv.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 16, right: 6)
        tv.delegate = context.coordinator; tv.text = text; return tv
    }
    func updateUIView(_ uiView: UITextView, context: Context) { if uiView.text != text { uiView.text = text } }
    final class Coordinator: NSObject, UITextViewDelegate {
        let parent: LunaSelectableQuoteTextView; init(parent: LunaSelectableQuoteTextView) { self.parent = parent }
        func textViewDidChangeSelection(_ textView: UITextView) {
            let r = textView.selectedRange
            guard r.length > 0, let ns = textView.text as NSString?, r.location + r.length <= ns.length else {
                if !parent.selectedText.isEmpty { DispatchQueue.main.async { self.parent.selectedText = "" } }; return
            }
            let picked = ns.substring(with: r); if picked != parent.selectedText { DispatchQueue.main.async { self.parent.selectedText = picked } }
        }
    }
}
#elseif os(macOS)
private struct LunaSelectableQuoteTextView: NSViewRepresentable {
    let text: String; @Binding var selectedText: String
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let tv = NSTextView(); tv.isEditable = false; tv.isSelectable = true; tv.drawsBackground = false
        tv.font = .systemFont(ofSize: 14); tv.textColor = .labelColor; tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.autoresizingMask = [.width]; tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false; tv.textContainer?.widthTracksTextView = true
        tv.string = text; tv.delegate = context.coordinator; scroll.documentView = tv; return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) { if let tv = nsView.documentView as? NSTextView, tv.string != text { tv.string = text } }
    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: LunaSelectableQuoteTextView; init(parent: LunaSelectableQuoteTextView) { self.parent = parent }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let r = tv.selectedRange(), ns = tv.string as NSString
            guard r.length > 0, r.location + r.length <= ns.length else {
                if !parent.selectedText.isEmpty { DispatchQueue.main.async { self.parent.selectedText = "" } }; return
            }
            let picked = ns.substring(with: r); if picked != parent.selectedText { DispatchQueue.main.async { self.parent.selectedText = picked } }
        }
    }
}
#endif
