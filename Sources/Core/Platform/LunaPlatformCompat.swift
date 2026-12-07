import SwiftUI
#if os(macOS)
import AppKit

// MARK: - macOS 跨平台兼容层（仅在 macOS Target 下编译，零影响 iOS / watchOS）

enum LunaMacPasteboardProxy {
    static var string: String? {
        get { NSPasteboard.general.string(forType: .string) }
        set {
            NSPasteboard.general.clearContents()
            if let value = newValue {
                NSPasteboard.general.setString(value, forType: .string)
            }
        }
    }
}

final class UIPasteboard {
    static let general = UIPasteboard()
    var string: String? {
        get { LunaMacPasteboardProxy.string }
        set { LunaMacPasteboardProxy.string = newValue }
    }
}

final class UIApplication {
    static let shared = UIApplication()
    static let openSettingsURLString = "x-apple.systempreferences:com.apple.preference.security"

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func open(_ url: URL, options: [String: Any] = [:], completionHandler: ((Bool) -> Void)? = nil) {
        let ok = NSWorkspace.shared.open(url)
        completionHandler?(ok)
    }

    func canOpenURL(_ url: URL) -> Bool {
        true
    }
}

enum LunaCompatTitleDisplayMode {
    case automatic
    case inline
    case large
}

enum LunaCompatKeyboardType {
    case `default`
    case asciiCapable
    case numbersAndPunctuation
    case URL
    case numberPad
    case phonePad
    case namePhonePad
    case emailAddress
    case decimalPad
    case webSearch
}

enum LunaCompatAutocapitalization {
    case never
    case words
    case sentences
    case characters
}

enum LunaCompatLegacyAutocapitalization {
    case none
    case words
    case sentences
    case allCharacters
}

enum LunaCompatListStyle {
    case insetGrouped
    case grouped
}

extension ToolbarItemPlacement {
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var topBarLeading: ToolbarItemPlacement { .navigation }
    static var navigationBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var navigationBarLeading: ToolbarItemPlacement { .navigation }
}

extension View {
    func navigationBarTitleDisplayMode(_ displayMode: LunaCompatTitleDisplayMode) -> some View {
        self
    }

    func keyboardType(_ type: LunaCompatKeyboardType) -> some View {
        self
    }

    func textInputAutocapitalization(_ autocapitalization: LunaCompatAutocapitalization?) -> some View {
        self
    }

    func autocapitalization(_ style: LunaCompatLegacyAutocapitalization) -> some View {
        self
    }

    func fullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content()
                .frame(minWidth: 520, minHeight: 420)
        }
    }

    func fullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { value in
            content(value)
                .frame(minWidth: 520, minHeight: 420)
        }
    }

    func listStyle(_ style: LunaCompatListStyle) -> some View {
        self.listStyle(.inset)
    }

    func navigationBarBackButtonHidden(_ hidesBackButton: Bool) -> some View {
        self
    }
}

extension Color {
    init(uiColor: NSColor) {
        self.init(nsColor: uiColor)
    }
}

// MARK: - macOS UIImage / Image / UIGraphicsImageRenderer 桥接（原生 NSImage 实现）

public typealias UIImage = NSImage

extension NSImage {
    var scale: CGFloat { 1.0 }

    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
    }

    var cgImage: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }

    func pngData() -> Data? {
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

extension Image {
    init(uiImage: NSImage) {
        self.init(nsImage: uiImage)
    }
}

final class UIGraphicsImageRenderer {
    let size: CGSize
    init(size: CGSize) {
        self.size = size
    }

    func image(_ actions: (()) -> Void) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        actions(())
        img.unlockFocus()
        return img
    }
}
#endif

// MARK: - 跨平台统一剪贴板入口（iOS / macOS 唯一出口，替代各处散落 UIPasteboard / NSPasteboard）

enum LunaClipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        LunaMacPasteboardProxy.string = text
        #else
        UIPasteboard.general.string = text
        #endif
    }

    static func readString() -> String? {
        #if os(macOS)
        return LunaMacPasteboardProxy.string
        #else
        guard UIPasteboard.general.hasStrings else { return nil }
        return UIPasteboard.general.string
        #endif
    }
}
