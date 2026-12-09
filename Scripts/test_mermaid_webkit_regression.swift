#!/usr/bin/env swift
import Foundation

// Luna Agent Mermaid 真实 WebKit 几何/矢量/导出/语法容错回归测试驱动
// 从 Sources/DesignSystem/RichText/MermaidCardView.swift 提取真实 LunaMermaidHTMLBuilder，
// 用 macOS 原生 WKWebView + 离线 mermaid.min.js 在 375×812 视口下做真实渲染验收。
// 运行方式：swift Scripts/test_mermaid_webkit_regression.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let mermaidCardURL = rootURL.appendingPathComponent("Sources/DesignSystem/RichText/MermaidCardView.swift")
let mermaidJSURL = rootURL.appendingPathComponent("Sources/DesignSystem/RichText/Resources/mermaid.min.js")

guard let cardSource = try? String(contentsOf: mermaidCardURL, encoding: .utf8) else {
    fputs("❌ 无法读取 MermaidCardView.swift\n", stderr)
    exit(1)
}
guard FileManager.default.fileExists(atPath: mermaidJSURL.path) else {
    fputs("❌ 缺少离线 mermaid.min.js\n", stderr)
    exit(1)
}

// 提取 enum LunaMermaidHTMLBuilder { ... } 的完整源码（括号配对）
func extractEnum(_ name: String, from source: String) -> String? {
    guard let startRange = source.range(of: "enum \(name) {") else { return nil }
    var depth = 0
    var started = false
    var idx = startRange.lowerBound
    while idx < source.endIndex {
        let ch = source[idx]
        if ch == "{" {
            depth += 1
            started = true
        } else if ch == "}" {
            depth -= 1
            if started && depth == 0 {
                return String(source[startRange.lowerBound...idx])
            }
        }
        idx = source.index(after: idx)
    }
    return nil
}

guard let builderSource = extractEnum("LunaMermaidHTMLBuilder", from: cardSource) else {
    fputs("❌ 未找到 enum LunaMermaidHTMLBuilder\n", stderr)
    exit(1)
}

let runnerSource = """
import AppKit
import WebKit
import Foundation

\(builderSource)

final class WebKitHarness: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var readyPayload: [String: Any]?
    var errorPayload: [String: Any]?
    var exportDataURL: String?
    var exportFallbackTriggered = false
    var lastZoomScale: Double?
    var didFinish = false

    func reset() {
        readyPayload = nil
        errorPayload = nil
        exportDataURL = nil
        exportFallbackTriggered = false
        lastZoomScale = nil
        didFinish = false
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            readyPayload = body
            didFinish = true
        case "error":
            errorPayload = body
            didFinish = true
        case "export":
            exportDataURL = body["dataUrl"] as? String
        case "exportFallback":
            exportFallbackTriggered = true
        case "zoom":
            lastZoomScale = (body["scale"] as? NSNumber)?.doubleValue
        default:
            break
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let mermaidJS = try! String(contentsOfFile: \(String(reflecting: mermaidJSURL.path)), encoding: .utf8)
let userScript = WKUserScript(source: mermaidJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)

let harness = WebKitHarness()
let cfg = WKWebViewConfiguration()
cfg.websiteDataStore = .nonPersistent()
cfg.userContentController.add(harness, name: "lunaMermaid")
cfg.userContentController.addUserScript(userScript)

let viewportW: CGFloat = 375
let viewportH: CGFloat = 812
let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: viewportW, height: viewportH), configuration: cfg)
webView.navigationDelegate = harness

// 挂载到离屏隐藏窗口，确保 WebKit 正常触发 layout 与 requestAnimationFrame
let win = NSWindow(
    contentRect: NSRect(x: -4000, y: -4000, width: viewportW, height: viewportH),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
)
win.contentView = webView
win.orderBack(nil)

func pumpRunLoop(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    return condition()
}

func evalJS(_ script: String, timeout: TimeInterval = 3.0) -> Any? {
    var done = false
    var result: Any?
    webView.evaluateJavaScript(script) { value, _ in
        result = value
        done = true
    }
    _ = pumpRunLoop(until: { done }, timeout: timeout)
    return result
}

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)]\\n", stderr)
        failed += 1
    }
}

func loadAndWait(code: String, isDark: Bool, isFullScreen: Bool, timeout: TimeInterval = 6.0) -> Bool {
    harness.reset()
    let html = LunaMermaidHTMLBuilder.buildHTML(
        code: code,
        isDark: isDark,
        isFullScreen: isFullScreen,
        hasOfflineBundle: true
    )
    webView.loadHTMLString(html, baseURL: nil)
    let ok = pumpRunLoop(until: { harness.didFinish }, timeout: timeout)
    // 等一帧让 transform 生效
    _ = pumpRunLoop(until: { false }, timeout: 0.12)
    return ok
}

struct RectInfo {
    let left: Double
    let right: Double
    let top: Double
    let bottom: Double
    let width: Double
    let height: Double
    let vw: Double
    let vh: Double
    let foreignObjectCount: Int
}

func measureSVG() -> RectInfo? {
    let js = \"\"\"
    (function() {
      const vp = document.getElementById('viewport');
      const svg = document.querySelector('#stage svg');
      if (!vp || !svg) return null;
      const vr = vp.getBoundingClientRect();
      const sr = svg.getBoundingClientRect();
      return {
        left: sr.left - vr.left,
        right: sr.right - vr.left,
        top: sr.top - vr.top,
        bottom: sr.bottom - vr.top,
        width: sr.width,
        height: sr.height,
        vw: vr.width,
        vh: vr.height,
        fo: svg.querySelectorAll('foreignObject').length
      };
    })();
    \"\"\"
    guard let dict = evalJS(js) as? [String: Any],
          let left = (dict["left"] as? NSNumber)?.doubleValue,
          let right = (dict["right"] as? NSNumber)?.doubleValue,
          let top = (dict["top"] as? NSNumber)?.doubleValue,
          let bottom = (dict["bottom"] as? NSNumber)?.doubleValue,
          let width = (dict["width"] as? NSNumber)?.doubleValue,
          let height = (dict["height"] as? NSNumber)?.doubleValue,
          let vw = (dict["vw"] as? NSNumber)?.doubleValue,
          let vh = (dict["vh"] as? NSNumber)?.doubleValue,
          let fo = (dict["fo"] as? NSNumber)?.intValue else {
        return nil
    }
    return RectInfo(left: left, right: right, top: top, bottom: bottom, width: width, height: height, vw: vw, vh: vh, foreignObjectCount: fo)
}

// === Case 1: 宽横图（10 节点 flowchart LR，naturalW > 1200）===
let wideFlowchart = \"\"\"
flowchart LR
    N1[用户发起请求] --> N2[网关鉴权]
    N2 --> N3[路由分发]
    N3 --> N4[模型推理引擎]
    N4 --> N5[工具调用沙箱]
    N5 --> N6[结果聚合器]
    N6 --> N7[Markdown 渲染器]
    N7 --> N8[离屏画布缓存]
    N8 --> N9[全屏矢量视图]
    N9 --> N10[完成交付]
\"\"\"
let wideLoaded = loadAndWait(code: wideFlowchart, isDark: false, isFullScreen: true)
expect(wideLoaded && harness.readyPayload != nil, "WebKit 宽横图渲染完成")
if let r = measureSVG() {
    let inside = r.left >= -2 && r.right <= r.vw + 2 && r.top >= -2 && r.bottom <= r.vh + 2 && r.width > 100
    expect(inside, "P0-1 宽横图几何不偏出 (left=\\(Int(r.left)), right=\\(Int(r.right)), vw=\\(Int(r.vw)), top=\\(Int(r.top)), bottom=\\(Int(r.bottom)), vh=\\(Int(r.vh)))")
    expect(r.foreignObjectCount == 0, "P0-2 宽横图关闭 htmlLabels 无 foreignObject (fo=\\(r.foreignObjectCount))")
} else {
    expect(false, "P0-1 宽横图未测量到 SVG 节点")
}

// === Case 2: 窄小图（2 节点 flowchart TD，naturalW < 240）===
let narrowFlowchart = \"\"\"
flowchart TD
    A[开始] --> B[结束]
\"\"\"
let narrowLoaded = loadAndWait(code: narrowFlowchart, isDark: true, isFullScreen: true)
expect(narrowLoaded && harness.readyPayload != nil, "WebKit 窄小图深色主题渲染完成")
if let r = measureSVG() {
    let inside = r.left >= -2 && r.right <= r.vw + 2 && r.top >= -2 && r.bottom <= r.vh + 2
    let centerOffset = abs(((r.left + r.right) * 0.5) - (r.vw * 0.5))
    expect(inside && centerOffset <= 4.0, "P0-1 窄小图居中不右偏 (left=\\(Int(r.left)), right=\\(Int(r.right)), centerOffset=\\(String(format: "%.1f", centerOffset)))")
} else {
    expect(false, "P0-1 窄小图未测量到 SVG 节点")
}

// === Case 3: 含 </script> + 未加引号的中文括号/冒号 + <br/> 复杂图 ===
let trickyDiagram = \"\"\"
flowchart TD
    A[调用 API (v2): 成功] --> B[处理 </script> 标签<br/>防止截断]
    B --> C[中文分号与箭头]——>D[全部正常渲染]；
\"\"\"
let trickyLoaded = loadAndWait(code: trickyDiagram, isDark: false, isFullScreen: true)
expect(trickyLoaded && harness.readyPayload != nil, "P0-3/P0-4 含 </script> 与未加引号括号/冒号的 AI 中文流程图成功渲染")
if let r = measureSVG() {
    let inside = r.left >= -2 && r.right <= r.vw + 2 && r.top >= -2 && r.bottom <= r.vh + 2
    expect(inside, "P0-3 复杂中文图几何不偏出 (left=\\(Int(r.left)), right=\\(Int(r.right)), top=\\(Int(r.top)), bottom=\\(Int(r.bottom)))")
    expect(r.foreignObjectCount == 0, "P0-2 复杂中文图无 foreignObject (fo=\\(r.foreignObjectCount))")
} else {
    expect(false, "P0-3 复杂中文图未测量到 SVG 节点")
}

// === Case 4: 高清 Canvas PNG 导出（非降级截屏）+ 缩放中心稳定 ===
let _ = evalJS("window.__lunaMermaidExportPNG && window.__lunaMermaidExportPNG();")
let exportDone = pumpRunLoop(until: { harness.exportDataURL != nil || harness.exportFallbackTriggered }, timeout: 4.0)
let hasValidPNG: Bool = {
    guard let url = harness.exportDataURL,
          url.hasPrefix("data:image/png;base64,"),
          let comma = url.firstIndex(of: ",") else { return false }
    let b64 = String(url[url.index(after: comma)...])
    guard let data = Data(base64Encoded: b64), let img = NSImage(data: data) else { return false }
    return data.count > 2000 && img.size.width >= 300
}()
expect(exportDone && !harness.exportFallbackTriggered && hasValidPNG, "P0-2 高清 Canvas PNG 导出走原生路径且非降级截屏 (fallback=\\(harness.exportFallbackTriggered))")

// 缩放中心稳定性：放大 2 次后中心点仍在视口中央附近（关闭过渡动画以便离屏窗口即时测量最终几何）
if let before = measureSVG() {
    let beforeCX = (before.left + before.right) * 0.5
    let _ = evalJS("window.__lunaMermaidZoomIn(); window.__lunaMermaidZoomIn(); document.getElementById('stage').style.transition = 'none';")
    _ = pumpRunLoop(until: { false }, timeout: 0.12)
    if let after = measureSVG() {
        let afterCX = (after.left + after.right) * 0.5
        let scaleGrew = after.width > before.width * 1.4
        let centerStable = abs(afterCX - beforeCX) < 12.0
        expect(scaleGrew && centerStable, "P0-1 放大后宽度增长且中心不漂移 (beforeW=\\(Int(before.width)) -> afterW=\\(Int(after.width)), dCX=\\(String(format: "%.1f", abs(afterCX - beforeCX))))")
    } else {
        expect(false, "P0-1 放大后未能测量 SVG")
    }
}

// === Case 5: 非法语法优雅降级（< 2000ms 内回传 error，不卡死 8 秒超时）===
let t0 = Date()
let badLoaded = loadAndWait(code: "flowchart TD\\n    A --> --> --> {{{broken", isDark: false, isFullScreen: true, timeout: 4.0)
let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
let errReason = (harness.errorPayload?["reason"] as? String) ?? ""
expect(badLoaded && harness.errorPayload != nil && elapsedMs < 2000 && errReason != "timeout", "优雅降级: 非法语法在 \\(elapsedMs)ms 内快速回传失败 (reason=\\(errReason))")

// === Case 6: P1 单例离屏渲染池连续渲染 5 张图（含深浅色交替）无报错且均产出高清 PNG ===
final class PoolHarness: NSObject, WKScriptMessageHandler {
    var hostReady = false
    var results: [Int: (width: Double, height: Double, pngBytes: Int)] = [:]
    var errors: [Int: String] = [:]
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "poolHostReady" {
            hostReady = true
        } else if type == "poolDone", let id = (body["id"] as? NSNumber)?.intValue {
            let w = (body["width"] as? NSNumber)?.doubleValue ?? 0
            let h = (body["height"] as? NSNumber)?.doubleValue ?? 0
            var bytes = 0
            if let dataUrl = body["dataUrl"] as? String,
               let comma = dataUrl.firstIndex(of: ","),
               let data = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])) {
                bytes = data.count
            }
            results[id] = (w, h, bytes)
        } else if type == "poolError", let id = (body["id"] as? NSNumber)?.intValue {
            errors[id] = (body["reason"] as? String) ?? "unknown"
        }
    }
}
let poolHarness = PoolHarness()
let poolCfg = WKWebViewConfiguration()
poolCfg.websiteDataStore = .nonPersistent()
poolCfg.userContentController.add(poolHarness, name: "lunaMermaidPool")
poolCfg.userContentController.addUserScript(userScript)
let poolWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: poolCfg)
poolWebView.loadHTMLString(LunaMermaidHTMLBuilder.buildPoolHostHTML(hasOfflineBundle: true), baseURL: nil)
let hostOK = pumpRunLoop(until: { poolHarness.hostReady }, timeout: 5.0)
expect(hostOK, "P1 单例离屏渲染池宿主就绪")
if hostOK {
    let batch: [(String, Bool)] = [
        (wideFlowchart, false),
        (narrowFlowchart, true),
        (trickyDiagram, false),
        ("sequenceDiagram\\n    用户->>系统: 提问\\n    系统-->>用户: 返回流程图", true),
        ("flowchart LR\\n    A[第一步] --> B[第二步] --> C[完成]", false)
    ]
    var batchOK = true
    for (idx, item) in batch.enumerated() {
        let reqId = idx + 1
        let jsCode = LunaMermaidHTMLBuilder.jsonEncodedString(item.0)
        poolWebView.evaluateJavaScript("window.__lunaPoolRender(\\(reqId), \\(jsCode), \\(item.1 ? "true" : "false"));", completionHandler: nil)
        let done = pumpRunLoop(until: { poolHarness.results[reqId] != nil || poolHarness.errors[reqId] != nil }, timeout: 5.0)
        if !done || (poolHarness.results[reqId]?.pngBytes ?? 0) < 1500 {
            batchOK = false
        }
    }
    expect(batchOK && poolHarness.results.count == 5 && poolHarness.errors.isEmpty, "P1 离屏渲染池连续产出 5 张深浅色高清快照 PNG (成功=\\(poolHarness.results.count)/5)")
}

print("\\n==============================")
print("WebKit 真实渲染几何回归结果: \\(passed) 通过, \\(failed) 失败")
print("==============================")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luna-mermaid-webkit-test-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let srcFile = tmpDir.appendingPathComponent("main.swift")
let binFile = tmpDir.appendingPathComponent("runner")
try runnerSource.write(to: srcFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [srcFile.path, "-o", binFile.path, "-framework", "AppKit", "-framework", "WebKit"]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ 编译 WebKit 回归测试失败\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binFile
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
