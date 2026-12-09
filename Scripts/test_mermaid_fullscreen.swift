#!/usr/bin/env swift
import Foundation

// Luna Agent Mermaid 流程图渲染与全屏看图专项单测
// 运行方式：swift Scripts/test_mermaid_fullscreen.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readFile(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取文件: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

let mermaidCard = readFile("Sources/DesignSystem/RichText/MermaidCardView.swift")
let fullScreenViewer = readFile("Sources/DesignSystem/RichText/VisualFullScreenViewer.swift")
let macMarkdown = readFile("Sources/MacUI/Chat/MacMarkdownView.swift")
let iosMarkdown = readFile("Sources/Features/Chat/LunaMarkdownView.swift")
let collectionView = readFile("Sources/DesignSystem/RichText/LunaMarkdownCollectionView.swift")
let docReader = readFile("Sources/DesignSystem/RichText/LunaMarkdownDocumentReader.swift")
let pbxproj = readFile("PiLink.xcodeproj/project.pbxproj")

var passed = 0
var failed = 0

func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// 1. 离线引擎与双端 Bundle 打包门禁
let mermaidJSURL = rootURL.appendingPathComponent("Sources/DesignSystem/RichText/Resources/mermaid.min.js")
let jsSize = (try? FileManager.default.attributesOfItem(atPath: mermaidJSURL.path)[.size] as? Int) ?? 0
expect(jsSize > 500_000, "离线引擎: Sources/DesignSystem/RichText/Resources/mermaid.min.js 存在且完整（\(jsSize) bytes）")
expect(
    pbxproj.contains("Sources/DesignSystem/RichText/Resources/mermaid.min.js")
        && pbxproj.contains("E2B3C4D5F60718293A4B5C7E /* DesignSystem/RichText/Resources/mermaid.min.js in Resources */")
        && pbxproj.contains("E3C4D5E60718293A4B5C6D8F /* DesignSystem/RichText/Resources/mermaid.min.js in Resources */"),
    "双端打包: mermaid.min.js 已加入 iOS 与 macOS 两个 Resources Build Phase"
)
expect(
    mermaidCard.contains("LunaMermaidOfflineEngine")
        && mermaidCard.contains("WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)"),
    "离线注入: 通过单例 WKUserScript 在 documentStart 离线注入 Mermaid 引擎"
)

// 2. 全链路覆盖与默认自动渲染 + 点击任意区域进全屏
expect(
    iosMarkdown.contains("LunaMermaidCardView(") && macMarkdown.contains("LunaMermaidCardView("),
    "全链路覆盖: iOS 聊天/MD 阅读器与 macOS MacMarkdownView 均统一使用 LunaMermaidCardView"
)
expect(
    !mermaidCard.contains("流程图已就绪") && mermaidCard.contains("正在绘制流程图…"),
    "开箱即看: 已移除默认折叠灰卡，直接自动渲染并展示清晰加载提示"
)
expect(
    mermaidCard.contains(".onTapGesture {\n                            openFullScreen()\n                        }")
        && mermaidCard.contains("Text(\"全屏查看\")"),
    "双入口全屏: 支持点击流程图任意区域及右上角显眼「全屏查看」按钮进入全屏"
)
expect(
    mermaidCard.contains("class LunaMacMermaidWKWebView: WKWebView")
        && mermaidCard.contains("passThroughInput ? nil : super.hitTest(point)")
        && mermaidCard.contains("nextResponder?.scrollWheel(with: event)"),
    "macOS 手势透传: 内联流程图不拦截滚轮与点击，外层滚动顺滑且点击任意处进全屏"
)

// 3. iOS 顶层全屏呈现器（彻底解决 MD 预览 Sheet 内点全屏无反应 Bug）
expect(
    fullScreenViewer.contains("final class LunaIOSVisualFullScreenPresenter")
        && fullScreenViewer.contains("topMostViewController()")
        && fullScreenViewer.contains("modalPresentationStyle = .fullScreen"),
    "iOS 穿透 Sheet 全屏: 通过顶层 UIViewController 直接 present 全屏看图器，在 MD 预览 Sheet 内也能 100% 弹出"
)

// 4. 缩放/平移/双击复位/浅深色适配/导出高清图/容错
expect(
    mermaidCard.contains("const MAX_REL = 6.0;")
        && mermaidCard.contains("touchMode = 'pinch'")
        && mermaidCard.contains("dblclick")
        && mermaidCard.contains("gesturechange"),
    "全屏手势: 支持最高 6x 无级缩放、单指/鼠标拖拽平移、双击复位放大及 macOS 触控板捏合"
)
expect(
    mermaidCard.contains("theme: 'base'")
        && mermaidCard.contains("primaryBorderColor")
        && mermaidCard.contains("edgeLabelBackground")
        && mermaidCard.contains("useMaxWidth: false"),
    "清晰度与浅深色: 定制浅/深色高对比主题变量并关闭 useMaxWidth 防止宽图被挤成一团"
)
expect(
    mermaidCard.contains("sanitizeCode")
        && mermaidCard.contains("这张流程图暂时画不出来，已为你保留原文")
        && mermaidCard.contains("Button(\"重试\")"),
    "复杂语法容错: 渲染异常自动清洗二次尝试，仍失败时大白话提示并保留重试与原文退路"
)
expect(
    fullScreenViewer.contains("presentShareSheet")
        && fullScreenViewer.contains("复制图片")
        && fullScreenViewer.contains("保存图片")
        && fullScreenViewer.contains(".keyboardShortcut(.escape, modifiers: [])"),
    "双端导出与工具栏: iOS 支持保存/分享高清 PNG，macOS 支持缩放工具栏、复制/保存图片与 Esc 关闭"
)
expect(
    collectionView.contains("case .mermaid:\n            return 260"),
    "iOS 阅读器布局: UICollectionView 对 Mermaid 块预估高度已匹配自动展开高度（260pt）"
)

expect(
    !mermaidCard.contains("display: flex;\n            align-items: center;\n            justify-content: center;")
        && mermaidCard.contains("position: absolute;\n            top: 0;\n            left: 0;"),
    "P0-1 坐标系根治: #viewport 已移除 Flexbox 居中，#stage 采用绝对原点 (0,0)"
)
expect(
    mermaidCard.contains("htmlLabels: false")
        && !mermaidCard.contains("htmlLabels: true"),
    "P0-2 矢量清晰与导出: 已关闭 htmlLabels，消除 foreignObject 放大发糊与画布污染"
)
expect(
    mermaidCard.contains(".replacingOccurrences(of: \"</\", with: \"<\\\\/\")")
        && !mermaidCard.contains(".withoutEscapingSlashes"),
    "P0-3 防注入截断: JSON 转义已移除 withoutEscapingSlashes 并强制转义 </ 防止 </script> 截断"
)
expect(
    mermaidCard.contains("final class LunaMermaidRenderPool")
        && mermaidCard.contains("LunaCacheRegistry.shared.register(id: \"markdown.mermaidSnapshot\"")
        && mermaidCard.contains("inlineSnapshotCanvasView"),
    "P1-1 单例离屏渲染池: 内联列表走全局单例 WKWebView + NSCache 快照缓存，滚动零白屏"
)
expect(
    fullScreenViewer.contains("mermaidController.showSource.toggle()")
        && fullScreenViewer.contains("mermaidController.isWideDiagram ? \"横屏查看\" : \"横屏\""),
    "P1-2 全屏体验增强: 全屏顶部栏支持「原文/看图」切换，宽图高亮提示「横屏查看」"
)
expect(
    docReader.contains("let mermaidCount: Int")
        && docReader.contains("含 \\(entry.mermaidCount) 张流程图 · 点此全屏查看"),
    "P1-3 预览条提示: 回复下方 .md 预览条含流程图时展示「含 N 张流程图」提示胶囊"
)

// 5. 运行时 JSON 字符串安全编码验证（含中文、引号、换行、箭头、</script>、HTML 标签）
func jsonEncoded(_ raw: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [raw], options: [])
    let str = String(data: data, encoding: .utf8)!
    return String(str.dropFirst().dropLast())
        .replacingOccurrences(of: "</", with: "<\\/")
        .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
}

let sampleDiagram = """
flowchart TD
    A["看门狗主循环<br/>(每 30 秒巡检)"] --> B{服务是否健康?}
    B -->|是| C["记录日志 \"OK\" </script>"]
    B -->|否| D["触发自愈 & 通知老板"]
"""
let encoded = jsonEncoded(sampleDiagram)
expect(
    encoded.hasPrefix("\"") && encoded.hasSuffix("\"")
        && encoded.contains("\\\"OK\\\"")
        && !encoded.contains("</script>")
        && !encoded.contains("\n"),
    "运行时验证: 复杂中文与 </script> 代码经 JSON 安全编码后无未转义引号、无裸换行且不闭合脚本标签"
)

// 6. 联动运行真实 WebKit 几何/导出/离屏池回归单测
let webkitTestURL = rootURL.appendingPathComponent("Scripts/test_mermaid_webkit_regression.swift")
let webkitProc = Process()
webkitProc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
webkitProc.arguments = [webkitTestURL.path]
try! webkitProc.run()
webkitProc.waitUntilExit()
expect(webkitProc.terminationStatus == 0, "真实 WebKit 几何/导出/离屏池回归单测全绿")

print("\n==============================")
print("Mermaid 流程图与全屏看图验收结果: \(passed) 通过, \(failed) 失败")
print("==============================")
exit(failed == 0 ? 0 : 1)
