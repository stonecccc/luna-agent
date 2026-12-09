#if os(macOS)
import AppKit
import SwiftUI

/// Mac 输入框粘贴 / 拖放统一载荷（支持系统截屏 PNG/TIFF、网页复制图与 Finder 文件 URL）
enum MacComposerPastedPayload: Sendable {
    case imageData(Data, suggestedName: String)
    case fileURLs([URL])
}

/// 纯正 macOS AppKit 输入视图（借鉴 Sidekick / Macai 成熟架构）：
/// 1. 覆写 `paste(_:)` 按「文件 URL → 图像数据（PNG/TIFF/NSImage）→ 纯文本」分流，绝不把 PDF 图标误判为图片；
/// 2. 支持直接拖放图片/文件进入输入框，同时透传拖拽高亮态；
/// 3. 正确处理 Enter 发送 / Shift+Enter 换行，并以 `!hasMarkedText()` 防止中文输入法选词回车误发；
/// 4. 1–7 行平滑自适应增高，超过后自动滚屏。
struct MacComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    @Binding var isFocused: Bool
    let placeholder: String
    let font: NSFont
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let returnSendsMessage: Bool
    let focusRequestToken: Int
    let onSubmit: () -> Void
    let onPastePayload: (MacComposerPastedPayload) -> Void
    let onDropTargetedChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.font = font
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 2, height: 6)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.placeholderText = placeholder
        textView.onPastePayload = { payload in
            context.coordinator.parent.onPastePayload(payload)
        }
        textView.onDropTargetedChanged = { targeted in
            context.coordinator.parent.onDropTargetedChanged(targeted)
        }
        textView.registerForDraggedTypes(
            [.fileURL, ComposerNSTextView.legacyFilenamesType] + ComposerNSTextView.supportedImagePasteboardTypes
        )

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusRequestToken = focusRequestToken

        DispatchQueue.main.async {
            context.coordinator.recalculateHeight(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }

        // 绝不打断中文/日文等输入法的拼音组字态
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.recalculateHeight(textView)
        }

        if textView.font != font {
            textView.font = font
            context.coordinator.recalculateHeight(textView)
        }
        if textView.placeholderText != placeholder {
            textView.placeholderText = placeholder
            textView.needsDisplay = true
        }

        if context.coordinator.lastFocusRequestToken != focusRequestToken {
            context.coordinator.lastFocusRequestToken = focusRequestToken
            DispatchQueue.main.async {
                guard let window = textView.window else { return }
                if window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
                let end = (textView.string as NSString).length
                textView.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacComposerTextView
        weak var textView: ComposerNSTextView?
        var lastFocusRequestToken: Int = 0

        init(parent: MacComposerTextView) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.isFocused = true
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.isFocused = false
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? ComposerNSTextView else { return }
            if !tv.hasMarkedText() {
                let updated = tv.string
                if parent.text != updated {
                    parent.text = updated
                }
            }
            tv.needsDisplay = true
            recalculateHeight(tv)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            // 输入法正在组字/选词时，回车交给输入法确认上屏，绝不误发送
            if textView.hasMarkedText() {
                return false
            }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            let isShiftOrOption = flags.contains(.shift) || flags.contains(.option)
            let isCommand = flags.contains(.command)

            if parent.returnSendsMessage {
                if isShiftOrOption {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onSubmit()
                return true
            } else {
                if isCommand {
                    parent.onSubmit()
                    return true
                }
                return false
            }
        }

        func recalculateHeight(_ tv: NSTextView) {
            guard let layoutManager = tv.layoutManager,
                  let textContainer = tv.textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let used = layoutManager.usedRect(for: textContainer).height + tv.textContainerInset.height * 2
            let clamped = min(max(used, parent.minHeight), parent.maxHeight)
            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.measuredHeight = clamped
                }
            }
        }
    }
}

final class ComposerNSTextView: NSTextView {
    static let jpegType = NSPasteboard.PasteboardType("public.jpeg")
    static let heicType = NSPasteboard.PasteboardType("public.heic")
    static let heifType = NSPasteboard.PasteboardType("public.heif")
    static let webpType = NSPasteboard.PasteboardType("org.webmproject.webp")
    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    static let legacyFilenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    static let supportedImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        jpegType,
        heicType,
        heifType,
        webpType,
        gifType,
        .tiff
    ]

    var placeholderText: String = ""
    var onPastePayload: ((MacComposerPastedPayload) -> Void)?
    var onDropTargetedChanged: ((Bool) -> Void)?

    /// 关键修复：纯文本模式下（isRichText=false, importsGraphics=false）必须显式声明支持图片与文件 URL，
    /// 否则 AppKit 默认会灰掉 Edit → Paste 菜单项并在按 Cmd+V 时直接吞掉事件，根本不触发 paste(_:)。
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.fileURL, Self.legacyFilenamesType] + Self.supportedImagePasteboardTypes
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) || item.action == #selector(pasteAsPlainText(_:)) {
            if canAcceptPasteboard(.general) {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    /// 兜底拦截 Cmd+V：即使 SwiftUI 菜单栏尚未刷新校验状态，只要当前输入框是第一响应者且剪贴板有图/文件，立刻放行粘贴
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v" {
            if handleAttachmentPaste(from: .general) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !placeholderText.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        let x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 2)
        let y = textContainerInset.height
        let maxWidth = max(20, bounds.width - x * 2)
        let rect = NSRect(x: x, y: y, width: maxWidth, height: bounds.height - y * 2)
        (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
    }

    /// 覆写粘贴：严格按「文件 URL → 原始图片数据 → 纯文本」分流，杜绝 PDF/文档文件图标被误当成图片
    override func paste(_ sender: Any?) {
        if handleAttachmentPaste(from: .general) {
            return
        }
        super.pasteAsPlainText(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if handleAttachmentPaste(from: .general) {
            return
        }
        super.pasteAsPlainText(sender)
    }

    @discardableResult
    func handleAttachmentPaste(from pb: NSPasteboard, prefix: String = "pasted") -> Bool {
        // 1. 优先识别 Finder 复制的文件 URL（带 .urlReadingFileURLsOnly 过滤，兼容老式 NSFilenamesPboardType）
        let urlOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: urlOptions) as? [URL], !urls.isEmpty {
            dispatchPayload(.fileURLs(urls))
            return true
        }
        if let paths = pb.propertyList(forType: Self.legacyFilenamesType) as? [String], !paths.isEmpty {
            let urls = paths.map { URL(fileURLWithPath: $0) }
            dispatchPayload(.fileURLs(urls))
            return true
        }

        // 2. 识别系统截屏（Cmd+Ctrl+Shift+4）、微信/QQ 截图或浏览器右键「复制图像」产生的图片数据
        let ts = Int(Date().timeIntervalSince1970)
        let typedCandidates: [(NSPasteboard.PasteboardType, String)] = [
            (.png, "png"),
            (Self.jpegType, "jpg"),
            (Self.heicType, "heic"),
            (Self.heifType, "heif"),
            (Self.webpType, "webp"),
            (Self.gifType, "gif"),
            (.tiff, "tiff")
        ]
        for (pbType, ext) in typedCandidates {
            if let data = pb.data(forType: pbType), !data.isEmpty {
                dispatchPayload(.imageData(data, suggestedName: "\(prefix)_\(ts).\(ext)"))
                return true
            }
        }
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation, !tiff.isEmpty {
            dispatchPayload(.imageData(tiff, suggestedName: "\(prefix)_\(ts).tiff"))
            return true
        }

        return false
    }

    private func dispatchPayload(_ payload: MacComposerPastedPayload) {
        if Thread.isMainThread {
            onPastePayload?(payload)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onPastePayload?(payload)
            }
        }
    }

    // MARK: - Drag & Drop

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if canAcceptPasteboard(sender.draggingPasteboard) {
            onDropTargetedChanged?(true)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDropTargetedChanged?(false)
        super.draggingExited(sender)
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        onDropTargetedChanged?(false)
        super.concludeDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTargetedChanged?(false)
        if handleAttachmentPaste(from: sender.draggingPasteboard, prefix: "dropped") {
            return true
        }
        return super.performDragOperation(sender)
    }

    func canAcceptPasteboard(_ pb: NSPasteboard) -> Bool {
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return true
        }
        if pb.availableType(from: [Self.legacyFilenamesType] + Self.supportedImagePasteboardTypes) != nil {
            return true
        }
        return NSImage.canInit(with: pb)
    }
}
#endif
