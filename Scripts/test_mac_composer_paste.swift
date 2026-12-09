import AppKit
import Foundation

@main
@MainActor
struct MacComposerPasteTests {
    static func assertTrue(_ cond: @autoclosure () -> Bool, _ msg: String) {
        if !cond() {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
        print("  ✓ \(msg)")
    }

    static func make2x2PNGData() -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.setColor(.systemBlue, atX: 0, y: 0)
        return rep.representation(using: .png, properties: [:])!
    }

    static func make2x2TIFFData() -> Data {
        let img = NSImage(size: NSSize(width: 2, height: 2))
        img.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        img.unlockFocus()
        return img.tiffRepresentation!
    }

    static func main() {
        let tv = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 60))
        tv.isRichText = false
        tv.importsGraphics = false

        // 1. 纯文本模式下 readablePasteboardTypes 仍必须包含图片与文件 URL
        let readable = tv.readablePasteboardTypes
        assertTrue(readable.contains(.png), "readablePasteboardTypes includes .png even when isRichText=false")
        assertTrue(readable.contains(.tiff), "readablePasteboardTypes includes .tiff even when isRichText=false")
        assertTrue(readable.contains(.fileURL), "readablePasteboardTypes includes .fileURL")
        assertTrue(readable.contains(ComposerNSTextView.jpegType), "readablePasteboardTypes includes public.jpeg")

        // 2. 仅含 PNG 图片的剪贴板（无纯文本）必须被接受并触发 .imageData 回调
        do {
            let pb = NSPasteboard.withUniqueName()
            defer { pb.releaseGlobally() }
            pb.clearContents()
            let png = make2x2PNGData()
            pb.setData(png, forType: .png)

            assertTrue(tv.canAcceptPasteboard(pb), "PNG-only pasteboard is accepted by ComposerNSTextView")

            var receivedImageBytes = 0
            var receivedName = ""
            tv.onPastePayload = { payload in
                if case .imageData(let data, let name) = payload {
                    receivedImageBytes = data.count
                    receivedName = name
                }
            }
            let handled = tv.handleAttachmentPaste(from: pb)
            assertTrue(handled, "handleAttachmentPaste returns true for PNG-only pasteboard")
            assertTrue(receivedImageBytes == png.count && receivedName.hasSuffix(".png"), "PNG payload delivered intact (\(receivedImageBytes) bytes, \(receivedName))")
        }

        // 3. 仅含 TIFF 图片的剪贴板（系统截屏/右键复制常见格式）必须触发 .imageData
        do {
            let pb = NSPasteboard.withUniqueName()
            defer { pb.releaseGlobally() }
            pb.clearContents()
            let tiff = make2x2TIFFData()
            pb.setData(tiff, forType: .tiff)

            assertTrue(tv.canAcceptPasteboard(pb), "TIFF-only pasteboard is accepted by ComposerNSTextView")

            var gotTiff = false
            tv.onPastePayload = { payload in
                if case .imageData(let data, let name) = payload, !data.isEmpty, name.hasSuffix(".tiff") {
                    gotTiff = true
                }
            }
            assertTrue(tv.handleAttachmentPaste(from: pb) && gotTiff, "TIFF-only pasteboard triggers .imageData callback")
        }

        // 4. Finder 复制 PDF（同时含 fileURL 与图标 TIFF）必须优先走 .fileURLs，绝不误判为图片
        do {
            let pb = NSPasteboard.withUniqueName()
            defer { pb.releaseGlobally() }
            pb.clearContents()
            let pdfURL = URL(fileURLWithPath: "/tmp/sample-doc.pdf")
            pb.writeObjects([pdfURL as NSURL])
            pb.setData(make2x2TIFFData(), forType: .tiff)

            var gotURLs: [URL] = []
            var gotImage = false
            tv.onPastePayload = { payload in
                switch payload {
                case .fileURLs(let urls): gotURLs = urls
                case .imageData: gotImage = true
                }
            }
            let handled = tv.handleAttachmentPaste(from: pb)
            assertTrue(handled && !gotImage && gotURLs.first?.lastPathComponent == "sample-doc.pdf", "PDF fileURL + icon TIFF routes to .fileURLs, not .imageData")
        }

        // 5. 纯文本剪贴板不拦截，交由 super.pasteAsPlainText
        do {
            let pb = NSPasteboard.withUniqueName()
            defer { pb.releaseGlobally() }
            pb.clearContents()
            pb.setString("普通中文文本", forType: .string)

            assertTrue(!tv.canAcceptPasteboard(pb), "Plain-text pasteboard is not treated as attachment")
            assertTrue(!tv.handleAttachmentPaste(from: pb), "Plain-text pasteboard falls through to pasteAsPlainText")
        }

        // 6. 静态门禁：validateUserInterfaceItem / performKeyEquivalent / pasteAsPlainText 必须完整覆写
        let src = (try? String(contentsOfFile: "Sources/MacUI/Chat/MacComposerTextView.swift", encoding: .utf8)) ?? ""
        assertTrue(src.contains("override func validateUserInterfaceItem("), "ComposerNSTextView overrides validateUserInterfaceItem")
        assertTrue(src.contains("override func performKeyEquivalent("), "ComposerNSTextView overrides performKeyEquivalent for Cmd+V fallback")
        assertTrue(src.contains("override func pasteAsPlainText("), "ComposerNSTextView overrides pasteAsPlainText")

        print("ALL_MAC_COMPOSER_PASTE_TESTS_PASSED")
    }
}
