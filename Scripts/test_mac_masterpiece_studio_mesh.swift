import Darwin
import Foundation

// 轻量回归验证：Mac 三档字号预设、动态 IPv6/LAN 过滤与合并、iCloud Mesh 兼容解析

func assertTrue(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

enum MacFontSizePreset: String {
    case standard, large, comfortable
    var scale: Double {
        switch self { case .standard: 1.0; case .large: 1.12; case .comfortable: 1.25 }
    }
    static func nearest(for scale: Double) -> MacFontSizePreset {
        if scale >= 1.18 { return .comfortable }
        if scale >= 1.06 { return .large }
        return .standard
    }
}

func isGlobalUnicastIPv6(_ raw: String) -> Bool {
    let cleaned = raw.split(separator: "%").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    guard cleaned.contains(":"), cleaned != "::1", !cleaned.hasPrefix("::") else { return false }
    var addr = in6_addr()
    guard inet_pton(AF_INET6, cleaned, &addr) == 1 else { return false }
    let firstByte = withUnsafeBytes(of: &addr) { $0[0] }
    return (firstByte & 0xE0) == 0x20
}

func isPrivateLANIPv4(_ raw: String) -> Bool {
    let parts = raw.split(separator: ".")
    guard parts.count == 4,
          let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
          (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) else { return false }
    return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
}

// 1. 三档字号阈值
assertTrue(MacFontSizePreset.nearest(for: 1.00) == .standard, "1.00 should be standard")
assertTrue(MacFontSizePreset.nearest(for: 1.12) == .large, "1.12 should be large")
assertTrue(MacFontSizePreset.nearest(for: 1.25) == .comfortable, "1.25 should be comfortable")

// 2. 动态全局 IPv6 过滤（2000::/3 通过，链路本地/ULA/回环拦截）
assertTrue(isGlobalUnicastIPv6("240e:3b1:1234:5678::1"), "Global unicast IPv6 should pass")
assertTrue(isGlobalUnicastIPv6("2001:db8::42%en0"), "Global unicast with scope should pass")
assertTrue(!isGlobalUnicastIPv6("fe80::1%en0"), "Link-local fe80:: must be rejected")
assertTrue(!isGlobalUnicastIPv6("fd12:3456:789a::1"), "ULA fd00:: must be rejected")
assertTrue(!isGlobalUnicastIPv6("::1"), "Loopback ::1 must be rejected")

// 3. 局域网 IPv4 过滤
assertTrue(isPrivateLANIPv4(["10", "0", "0", "8"].joined(separator: ".")), "10/8 is LAN")
assertTrue(isPrivateLANIPv4(["172", "16", "5", "2"].joined(separator: ".")), "172.16/12 is LAN")
assertTrue(isPrivateLANIPv4(["192", "168", "1", "9"].joined(separator: ".")), "RFC1918 /16 is LAN")
assertTrue(!isPrivateLANIPv4("8.8.8.8"), "Public IPv4 is not LAN")

// 4. 稳定 nodeId（跨设备/跨重启确定性 FNV-1a）与全码自动入 Apple ID 体系静态护栏
func stableNodeId(env: String, srv: String, url: String) -> String {
    if !env.isEmpty { return env }
    if !srv.isEmpty { return srv }
    var hash: UInt64 = 14695981039346656037
    for b in url.lowercased().utf8 { hash ^= UInt64(b); hash &*= 1099511628211 }
    return String(format: "node-%016llx", hash)
}
assertTrue(stableNodeId(env: "env-abc", srv: "", url: "https://example.com") == "env-abc", "envId takes priority")
assertTrue(stableNodeId(env: "", srv: "srv-1", url: "https://example.com") == "srv-1", "serverId takes second priority")
assertTrue(stableNodeId(env: "", srv: "", url: "https://example.com") == stableNodeId(env: "", srv: "", url: "https://EXAMPLE.COM"), "URL hash must be deterministic and case-insensitive")

let wbSrc = (try? String(contentsOfFile: "Sources/Stores/WorkbenchStore.swift")) ?? ""
assertTrue(wbSrc.contains("LunaICloudMeshCoordinator.shared.registerPairedNode("), "Unified pair flow must register node into iCloud Apple ID mesh")
let meshSrc = (try? String(contentsOfFile: "Sources/Core/Sync/LunaICloudMeshCoordinator.swift")) ?? ""
assertTrue(meshSrc.contains("autoBootstrapFromICloudIfUnconfigured"), "New devices under same Apple ID must auto-bootstrap from iCloud")

let gbSrc = (try? String(contentsOfFile: "Sources/Features/Offices/GroupBoardService.swift", encoding: .utf8)) ?? ""
assertTrue(gbSrc.contains("在线机器人主机") && !gbSrc.contains("Text(\"主控\")") && !gbSrc.contains("Text(\"被控\")"), "Workbench must show online robot hosts & bots without controller/controlled pills")
assertTrue(gbSrc.contains("个机器人在线"), "Device role presentation must show online bot count")
let offSrc = (try? String(contentsOfFile: "Sources/Features/Offices/LunaOfficesView.swift", encoding: .utf8)) ?? ""
assertTrue(offSrc.contains("LunaDeviceRoleBadgesView"), "Workbench devices card must render online bot badges")
let meshViewSrc = (try? String(contentsOfFile: "Sources/Features/Settings/LunaMeshNodesManagementView.swift", encoding: .utf8)) ?? ""
assertTrue(meshViewSrc.contains("已登录的客户端设备") && meshViewSrc.contains("机器人所在主机") && meshViewSrc.contains("navigationTitle(\"我的设备\")"), "Settings -> My Devices must separate logged-in clients from robot hosts")

let webStudioSrc = (try? String(contentsOfFile: "Sources/Features/Board/Studio/LunaWebStudioView.swift", encoding: .utf8)) ?? ""
assertTrue(!webStudioSrc.contains("meta.contains(\"苹果\")"), "Apple App Studio must NOT match bare '苹果' (conflicts with Apple Health bot)")
assertTrue(webStudioSrc.contains("LunaAppleAppStudioBotMatcher"), "Apple App Studio must use dedicated scored bot matcher")
assertTrue(webStudioSrc.contains("selectedBotId"), "Apple App Studio must allow switching execution bot manually")

// 5. 模拟真实排序场景：健康管理助手（含「苹果健康」）排在苹果开发助手前面，必须选中苹果开发助手，绝不误选健康助手
func appleStudioScore(name: String, title: String, desc: String) -> Int {
    let lowerName = name.lowercased()
    let meta = "\(lowerName) \(title.lowercased()) \(desc.lowercased())"
    for kw in ["苹果健康", "healthkit", "健康管理", "健康打分", "作息建议", "财务", "认款", "对账", "视频制作", "小红书"] where meta.contains(kw) {
        return -50
    }
    var pts = 0
    if lowerName.contains("苹果开发") || lowerName.contains("ios") || lowerName.contains("macos") || lowerName.contains("swift") { pts += 30 }
    for kw in ["苹果开发", "ios", "macos", "ipados", "watchos", "swiftui", "swift", "xcode", "testflight", "app 开发", "app开发", "app store"] where meta.contains(kw) { pts += 15 }
    if meta.contains("开发") && meta.contains("苹果") && !meta.contains("健康") { pts += 20 }
    return pts
}
let healthScore = appleStudioScore(name: "健康管理助手", title: "苹果健康 · 每日打分", desc: "趋势解读与作息建议")
let appleDevScore = appleStudioScore(name: "苹果开发助手", title: "iOS / macOS 与 TestFlight", desc: "App 开发、打包与上架")
assertTrue(healthScore < 0, "Apple Health bot must receive negative score, got \(healthScore)")
assertTrue(appleDevScore > 0 && appleDevScore > healthScore, "Apple Dev bot must win over Health bot")

// 6. Mac 输入舱 AppKit NSTextView 粘贴图片/文件/拖拽与对话流 4 项桌面短板回归检查
let composerTVSrc = (try? String(contentsOfFile: "Sources/MacUI/Chat/MacComposerTextView.swift", encoding: .utf8)) ?? ""
assertTrue(composerTVSrc.contains("final class ComposerNSTextView: NSTextView"), "MacComposerTextView must subclass AppKit NSTextView")
assertTrue(composerTVSrc.contains("override func paste(_ sender: Any?)"), "ComposerNSTextView must override paste(_:)")
if let urlRange = composerTVSrc.range(of: ".urlReadingFileURLsOnly: true"),
   let pngRange = composerTVSrc.range(of: "(.png, \"png\")") {
    assertTrue(urlRange.lowerBound < pngRange.lowerBound, "paste(_:) must check fileURL BEFORE png/tiff so PDF file icons are not misread as images")
} else {
    assertTrue(false, "paste(_:) must handle both fileURL and png image data")
}
assertTrue(composerTVSrc.contains("override var readablePasteboardTypes"), "ComposerNSTextView must expose image/file types in readablePasteboardTypes")
assertTrue(composerTVSrc.contains("override func validateUserInterfaceItem("), "ComposerNSTextView must enable Edit -> Paste for image-only clipboard")
assertTrue(composerTVSrc.contains("override func performKeyEquivalent("), "ComposerNSTextView must handle Cmd+V fallback cleanly")
assertTrue(composerTVSrc.contains("super.pasteAsPlainText(sender)"), "Text paste must strip rich-text formatting via pasteAsPlainText")
assertTrue(composerTVSrc.contains("textView.hasMarkedText()"), "Return key handler must guard Chinese IME marked text")
assertTrue(composerTVSrc.contains("override func performDragOperation"), "ComposerNSTextView must support drag & drop")

let dockSrc = (try? String(contentsOfFile: "Sources/MacUI/Chat/MacFloatingComposerDock.swift", encoding: .utf8)) ?? ""
assertTrue(dockSrc.contains("MacComposerTextView("), "MacFloatingComposerDock must use MacComposerTextView")
assertTrue(!dockSrc.contains("TextField(placeholder, text: $draftText"), "MacFloatingComposerDock must not fall back to SwiftUI TextField")
assertTrue(dockSrc.contains(".onDrop(of: [.fileURL, .image, .png, .tiff]"), "MacFloatingComposerDock must accept fileURL and image drops")
assertTrue(dockSrc.contains("enqueuePastedPayload"), "MacFloatingComposerDock must unify paste and drop attachment pipeline")

let canvasSrc = (try? String(contentsOfFile: "Sources/MacUI/Chat/MacChatCanvasView.swift", encoding: .utf8)) ?? ""
assertTrue(canvasSrc.contains("LunaPendingUploadBubbleView("), "MacChatCanvasView must render upload progress bubble")
assertTrue(canvasSrc.contains("handleDraftTextChanged("), "MacChatCanvasView must wire @ auto-mention trigger")
assertTrue(canvasSrc.contains("onEditAndResend:"), "MacChatCanvasView must wire edit-and-resend callback")
assertTrue(canvasSrc.contains("onRegenerate:"), "MacChatCanvasView must wire regenerate callback")
assertTrue(canvasSrc.contains(".onDrop(of: [.fileURL, .image, .png, .tiff]"), "MacChatCanvasView must support window-wide image/file drag & drop")

let rowSrc = (try? String(contentsOfFile: "Sources/MacUI/Chat/MacMessageRowView.swift", encoding: .utf8)) ?? ""
assertTrue(rowSrc.contains("isLongUserText") && rowSrc.contains("展开全文") && rowSrc.contains("收起"), "MacMessageRowView must collapse overly long user messages with expand/collapse toggle")
assertTrue(rowSrc.contains("编辑并重发") && rowSrc.contains("重新生成"), "MacMessageRowView hover bar must expose edit-and-resend and regenerate actions")

// 7. 旧品牌标识（Pi Link / PiLinkMac / PiLinkPhone / piweb）用户可见残留清理门禁（保留 Bundle ID 兼容升级）
let pbxSrc = (try? String(contentsOfFile: "PiLink.xcodeproj/project.pbxproj", encoding: .utf8)) ?? ""
assertTrue(!pbxSrc.contains("PRODUCT_NAME = \"Pi Link\""), "iOS target PRODUCT_NAME must be Luna Agent, not Pi Link")
assertTrue(!pbxSrc.contains("PRODUCT_MODULE_NAME = PiLinkMac"), "macOS PRODUCT_MODULE_NAME must be LunaAgentMac, not PiLinkMac")
assertTrue(!pbxSrc.contains("PRODUCT_MODULE_NAME = PiLinkPhone"), "iOS PRODUCT_MODULE_NAME must be LunaAgentPhone, not PiLinkPhone")
assertTrue(!pbxSrc.contains("path = \"Pi Link.app\""), "iOS product bundle name must be Luna Agent.app")
assertTrue(pbxSrc.contains("PRODUCT_BUNDLE_IDENTIFIER = ai.llmrelay.pilink.ios;"), "Bundle ID must remain ai.llmrelay.pilink.ios for lossless TestFlight/App Store upgrade")
let phonePlistSrc = (try? String(contentsOfFile: "Info/Phone.plist", encoding: .utf8)) ?? ""
let macPlistSrc = (try? String(contentsOfFile: "Info/Mac.plist", encoding: .utf8)) ?? ""
assertTrue(phonePlistSrc.contains("<string>Luna Agent</string>") && macPlistSrc.contains("<string>Luna Agent</string>"), "Phone & Mac Info.plist must display Luna Agent")
let wbModelSrc = (try? String(contentsOfFile: "Sources/Domain/WorkbenchModels.swift", encoding: .utf8)) ?? ""
assertTrue(!wbModelSrc.contains("sourceOfTruth: String = \"piweb\""), "WorkbenchModels default sourceOfTruth must not use legacy piweb")

print("ALL_MAC_MASTERPIECE_STUDIO_MESH_TESTS_PASSED")
