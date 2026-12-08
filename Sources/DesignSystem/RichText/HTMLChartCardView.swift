import SwiftUI
import WebKit

// MARK: - HTML / SVG 可视化图表沙盒卡片 + 跨平台统一沙盒 WebView（HTML 与 Mermaid 共享）

// MARK: - 共享 WebContent 进程池（避免多张图表并发冷启多进程）

@MainActor
enum LunaSharedWebProcessPool {
    static let shared = WKProcessPool()
}

struct LunaHTMLChartCardView: View {
    let html: String, title: String?, blockId: Int
    @Binding var copiedCodeId: Int?
    let onCopy: (String) -> Void
    var isFullScreen: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isChartMounted = false
    @State private var renderFailed = false
    @State private var contentHeight: CGFloat = 280

    private var displayTitle: String {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? "图表视图" : t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen {
                HStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text(displayTitle).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        LunaHaptics.selection()
                        if showSource { showSource = false; renderFailed = false; isChartMounted = true } else { showSource = true }
                    } label: {
                        Text(showSource ? "看图表" : "原文").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 7).padding(.vertical, 4).background(LunaColors.surfaceElevated.opacity(0.7), in: Capsule())
                    }.buttonStyle(.plain)
                    LunaFullScreenPillButton(accessibilityLabel: "全屏查看图表") {
                        LunaVisualFullScreenPresenter.shared.present(.htmlView(id: "html-\(blockId)-\(html.hashValue)", html: html, title: displayTitle))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).background(LunaColors.surfacePrimary)
                Divider().overlay(LunaColors.separator.opacity(0.55))
            }

            if showSource || renderFailed {
                sourceFallbackView
            } else if isFullScreen || isChartMounted {
                LunaHTMLSandboxWebView(html: html, isDark: colorScheme == .dark, isFullScreen: isFullScreen, contentHeight: $contentHeight, renderFailed: $renderFailed)
                    .frame(maxWidth: .infinity, maxHeight: isFullScreen ? .infinity : nil)
                    .frame(height: isFullScreen ? nil : min(max(contentHeight, 200), 520))
                    .onDisappear { if !isFullScreen { isChartMounted = false } }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line").font(.title3).foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(displayTitle)已就绪").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        Text("点右侧展开渲染，或全屏大窗查看").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button {
                        LunaHaptics.light()
                        renderFailed = false
                        isChartMounted = true
                    } label: {
                        Text("展开看图").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 11).padding(.vertical, 6).background(LunaColors.accent, in: Capsule())
                    }.buttonStyle(.plain)
                }
                .padding(12)
            }
        }
        .background(isFullScreen ? LunaColors.background : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
        .overlay { if !isFullScreen { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.75), lineWidth: 0.75) } }
        .clipShape(RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
    }

    private var sourceFallbackView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if renderFailed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(LunaColors.warning)
                    Text("图表暂时无法加载，已切换为原文查看").font(.caption).foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Button("重试") { renderFailed = false; showSource = false; isChartMounted = true }
                        .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.top, 10)
            }
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                Text(html).font(.system(.caption, design: .monospaced)).foregroundStyle(LunaColors.primaryText)
                    .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: isFullScreen ? .infinity : 260)
            HStack {
                Spacer()
                Button {
                    onCopy(html); copiedCodeId = blockId
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1500))
                        if copiedCodeId == blockId { copiedCodeId = nil }
                    }
                } label: {
                    Label(copiedCodeId == blockId ? "已复制" : "复制原文", systemImage: copiedCodeId == blockId ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium)).foregroundStyle(copiedCodeId == blockId ? LunaColors.success : LunaColors.secondaryText)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.bottom, 10)
        }
    }
}

enum LunaHTMLChartBuilder {
    private static let titleRegexes: [NSRegularExpression] = [
        #"<title[^>]*>(.*?)</title>"#, #"<h1[^>]*>(.*?)</h1>"#, #"<h2[^>]*>(.*?)</h2>"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive, .dotMatchesLineSeparators]) }
    private static let stripTagsRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let htmlTagRegex = try? NSRegularExpression(pattern: #"<html[^>]*>"#, options: [.caseInsensitive])
    private static let visualMarkers = ["<svg", "<canvas", "<table", "<style", "chart", "echarts", "plotly", "highcharts", "<!doctype", "<html", "display:grid", "display: flex", "display:flex"]

    static func extractTitle(from rawHTML: String) -> String? {
        let range = NSRange(rawHTML.startIndex..<rawHTML.endIndex, in: rawHTML)
        for rx in titleRegexes {
            guard let m = rx.firstMatch(in: rawHTML, range: range), let r = Range(m.range(at: 1), in: rawHTML) else { continue }
            var title = String(rawHTML[r])
            if let strip = stripTagsRegex {
                title = strip.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..<title.endIndex, in: title), withTemplate: "")
            }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return String(title.prefix(32)) }
        }
        return nil
    }

    static func looksLikeVisualHTML(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return visualMarkers.contains { lower.contains($0) }
    }

    static func buildDocument(rawHTML: String, isDark: Bool, isFullScreen: Bool) -> String {
        let trimmed = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        let bg = isDark ? "#161617" : "#FFFFFF", fg = isDark ? "#F5F5F7" : "#1D1D1F"
        let border = isDark ? "rgba(255,255,255,0.12)" : "rgba(0,0,0,0.09)"
        let bridgeScript = """
        <script>(function(){function r(){try{var b=document.body,e=document.documentElement,h=Math.max(b?b.scrollHeight:0,b?b.offsetHeight:0,e?e.scrollHeight:0);if(h>40){window.webkit?.messageHandlers?.lunaHTMLChart?.postMessage({type:'height',value:Math.ceil(h)});}}catch(x){}}window.addEventListener('load',function(){r();setTimeout(r,180);setTimeout(r,600);setTimeout(r,1400);});if(typeof ResizeObserver!=='undefined'&&document.body){new ResizeObserver(r).observe(document.body);}window.addEventListener('resize',r);})();</script>
        """
        let baseStyle = """
        <meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=\(isFullScreen ? "4.0" : "2.0"),user-scalable=\(isFullScreen ? "yes" : "no")" />
        <style>:root{color-scheme:\(isDark ? "dark" : "light");}html,body{margin:0;padding:\(isFullScreen ? "12px" : "8px");width:100%;box-sizing:border-box;background:\(bg);color:\(fg);font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC",sans-serif;-webkit-text-size-adjust:100%;overflow-x:auto;}*,*::before,*::after{box-sizing:border-box;}svg{max-width:100%;height:auto;}canvas{max-width:100%;}table{width:100%;border-collapse:collapse;}th,td{border-color:\(border);}</style>
        """
        let lower = trimmed.lowercased()
        if lower.contains("<!doctype") || lower.contains("<html") {
            var doc = trimmed
            if let hr = doc.range(of: "<head>", options: .caseInsensitive) {
                doc.insert(contentsOf: "\n\(baseStyle)\n", at: hr.upperBound)
            } else if let m = htmlTagRegex?.firstMatch(in: doc, range: NSRange(doc.startIndex..<doc.endIndex, in: doc)),
                      let r = Range(m.range, in: doc) {
                doc.insert(contentsOf: "\n<head>\(baseStyle)</head>\n", at: r.upperBound)
            }
            if let be = doc.range(of: "</body>", options: .caseInsensitive) { doc.insert(contentsOf: "\n\(bridgeScript)\n", at: be.lowerBound) }
            else { doc.append("\n\(bridgeScript)") }
            return doc
        }
        return "<!doctype html><html><head><meta charset=\"utf-8\" />\(baseStyle)</head><body>\(trimmed)\(bridgeScript)</body></html>"
    }
}

final class LunaHTMLWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onHeight: (CGFloat) -> Void
    var onError: () -> Void
    var allowLinkOpen: Bool
    var lastKey = ""
    var lastHTML = ""
    private var processRecoveryAttempts = 0

    init(allowLinkOpen: Bool = true, onHeight: @escaping (CGFloat) -> Void, onError: @escaping () -> Void) {
        self.allowLinkOpen = allowLinkOpen; self.onHeight = onHeight; self.onError = onError
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let heightValue = body["value"] as? Double
        Task { @MainActor [weak self] in
            if type == "height", let h = heightValue, h > 40 {
                self?.processRecoveryAttempts = 0
                self?.onHeight(CGFloat(h) + 12)
            } else if type == "error" {
                self?.onError()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in self?.onError() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.processRecoveryAttempts < 2, !self.lastHTML.isEmpty {
                self.processRecoveryAttempts += 1
                webView.loadHTMLString(self.lastHTML, baseURL: nil)
            } else {
                self.onError()
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if allowLinkOpen, navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            Task { @MainActor in
                if !LunaInAppBrowserPresenter.shared.open(url) {
                    UIApplication.shared.open(url)
                }
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(allowLinkOpen || navigationAction.navigationType == .other ? .allow : .cancel)
    }
}

struct LunaSandboxWebView: View {
    let handlerName: String, documentHTML: String, cacheKey: String, isFullScreen: Bool
    var allowLinkOpen: Bool = true, maxInlineZoom: CGFloat = 1.0
    @Binding var contentHeight: CGFloat
    @Binding var renderFailed: Bool

    var body: some View {
        LunaSandboxWebViewRepresentable(
            handlerName: handlerName, documentHTML: documentHTML, cacheKey: cacheKey,
            isFullScreen: isFullScreen, allowLinkOpen: allowLinkOpen, maxInlineZoom: maxInlineZoom,
            contentHeight: $contentHeight, renderFailed: $renderFailed
        )
    }
}

struct LunaHTMLSandboxWebView: View {
    let html: String, isDark: Bool, isFullScreen: Bool
    @Binding var contentHeight: CGFloat
    @Binding var renderFailed: Bool

    var body: some View {
        LunaSandboxWebView(
            handlerName: "lunaHTMLChart",
            documentHTML: LunaHTMLChartBuilder.buildDocument(rawHTML: html, isDark: isDark, isFullScreen: isFullScreen),
            cacheKey: "\(isDark)|\(isFullScreen)|\(html)",
            isFullScreen: isFullScreen,
            allowLinkOpen: true,
            maxInlineZoom: 1.0,
            contentHeight: $contentHeight,
            renderFailed: $renderFailed
        )
    }
}

#if os(iOS)
private struct LunaSandboxWebViewRepresentable: UIViewRepresentable {
    let handlerName: String, documentHTML: String, cacheKey: String, isFullScreen: Bool, allowLinkOpen: Bool, maxInlineZoom: CGFloat
    @Binding var contentHeight: CGFloat
    @Binding var renderFailed: Bool

    func makeCoordinator() -> LunaHTMLWebCoordinator {
        LunaHTMLWebCoordinator(allowLinkOpen: allowLinkOpen, onHeight: { contentHeight = $0 }, onError: { renderFailed = true })
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.processPool = LunaSharedWebProcessPool.shared
        cfg.userContentController.add(context.coordinator, name: handlerName)
        cfg.websiteDataStore = .nonPersistent()
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false; wv.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = true; wv.scrollView.bounces = isFullScreen
        wv.scrollView.minimumZoomScale = 1.0; wv.scrollView.maximumZoomScale = isFullScreen ? 4.0 : maxInlineZoom
        wv.scrollView.pinchGestureRecognizer?.isEnabled = isFullScreen || maxInlineZoom > 1.0
        context.coordinator.lastKey = cacheKey
        context.coordinator.lastHTML = documentHTML
        wv.loadHTMLString(documentHTML, baseURL: nil)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastKey != cacheKey {
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            uiView.loadHTMLString(documentHTML, baseURL: nil)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: LunaHTMLWebCoordinator) {
        uiView.stopLoading(); uiView.navigationDelegate = nil
        uiView.configuration.userContentController.removeAllScriptMessageHandlers()
        uiView.loadHTMLString("", baseURL: nil)
    }
}
#elseif os(macOS)
private struct LunaSandboxWebViewRepresentable: NSViewRepresentable {
    let handlerName: String, documentHTML: String, cacheKey: String, isFullScreen: Bool, allowLinkOpen: Bool, maxInlineZoom: CGFloat
    @Binding var contentHeight: CGFloat
    @Binding var renderFailed: Bool

    func makeCoordinator() -> LunaHTMLWebCoordinator {
        LunaHTMLWebCoordinator(allowLinkOpen: allowLinkOpen, onHeight: { contentHeight = $0 }, onError: { renderFailed = true })
    }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.processPool = LunaSharedWebProcessPool.shared
        cfg.userContentController.add(context.coordinator, name: handlerName)
        cfg.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.allowsMagnification = isFullScreen
        context.coordinator.lastKey = cacheKey
        context.coordinator.lastHTML = documentHTML
        wv.loadHTMLString(documentHTML, baseURL: nil)
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastKey != cacheKey {
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            nsView.loadHTMLString(documentHTML, baseURL: nil)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: LunaHTMLWebCoordinator) {
        nsView.stopLoading(); nsView.navigationDelegate = nil
        nsView.configuration.userContentController.removeAllScriptMessageHandlers()
        nsView.loadHTMLString("", baseURL: nil)
    }
}
#endif
