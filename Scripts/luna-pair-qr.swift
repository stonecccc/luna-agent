#!/usr/bin/env swift
import AppKit
import CoreImage
import Foundation

// Reads ~/.multica/config.json and renders a local-only QR code PNG for Luna Agent iOS pairing.
// Never prints the raw token to stdout or stderr.

let args = Array(CommandLine.arguments.dropFirst())
let shouldOpen = args.contains("--open")
let outPath: String = {
    if let idx = args.firstIndex(of: "--out"), idx + 1 < args.count {
        return args[idx + 1]
    }
    return "/tmp/luna-mac-mini-pair-qr.png"
}()

let cfgURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".multica/config.json")

guard let cfgData = try? Data(contentsOf: cfgURL),
      let cfg = try? JSONSerialization.jsonObject(with: cfgData) as? [String: Any],
      let server = cfg["server_url"] as? String, !server.isEmpty,
      let ws = cfg["workspace_id"] as? String, !ws.isEmpty,
      let token = cfg["token"] as? String, !token.isEmpty else {
    fputs("错误：未找到完整的 ~/.multica/config.json（需先执行 multica login）。\n", stderr)
    exit(1)
}

let hostName = Host.current().localizedName ?? "My Mac"
let payload: [String: Any] = [
    "v": 1,
    "type": "luna-multica-pair",
    "server": server,
    "ws": ws,
    "name": "default",
    "token": token,
    "host": hostName
]

guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
      let filter = CIFilter(name: "CIQRCodeGenerator") else {
    fputs("错误：无法生成二维码数据。\n", stderr)
    exit(2)
}

filter.setValue(payloadData, forKey: "inputMessage")
filter.setValue("M", forKey: "inputCorrectionLevel")

guard let ciImage = filter.outputImage else {
    fputs("错误：CoreImage 输出为空。\n", stderr)
    exit(3)
}

let scale: CGFloat = 12
let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
let quietZone: CGFloat = 48
let width = Int(scaled.extent.width + quietZone * 2)
let height = Int(scaled.extent.height + quietZone * 2)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

let ctx = CIContext()
if let cg = ctx.createCGImage(scaled, from: scaled.extent) {
    NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
        .draw(in: NSRect(x: quietZone, y: quietZone, width: scaled.extent.width, height: scaled.extent.height))
}
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("错误：无法编码 PNG。\n", stderr)
    exit(4)
}

let outURL = URL(fileURLWithPath: outPath)
try png.write(to: outURL)
try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outPath)

print("QR_READY \(outPath) (host=\(hostName), ws=\(ws.prefix(8))..., perm=0600)")
if shouldOpen {
    NSWorkspace.shared.open(outURL)
}
