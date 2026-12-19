import CryptoKit
import SwiftUI
import WebKit
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - 5. 跨平台 Mermaid 专属 WKWebView（注入离线 UserScript + 双向通信）

final class LunaMermaidWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onReady: (CGFloat, Bool, Bool) -> Void
    var onError: (String?) -> Void
    weak var controller: LunaMermaidWebController?
    var lastKey = ""
    var lastHTML = ""
    private var recoveryAttempts = 0

    init(
        controller: LunaMermaidWebController?,
        onReady: @escaping (CGFloat, Bool, Bool) -> Void,
        onError: @escaping (String?) -> Void
    ) {
        self.controller = controller
        self.onReady = onReady
        self.onError = onError
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let height = (body["height"] as? NSNumber)?.doubleValue ?? 0
        let isLarge = (body["isLarge"] as? Bool) ?? false
        let isWide = (body["isWide"] as? Bool) ?? false
        let scale = (body["scale"] as? NSNumber)?.doubleValue
        let dataUrl = body["dataUrl"] as? String
        let reason = body["reason"] as? String

        Task { @MainActor [weak self] in
            self?.handleScriptEvent(
                type: type,
                height: height,
                isLarge: isLarge,
                isWide: isWide,
                scale: scale,
                dataUrl: dataUrl,
                reason: reason
            )
        }
    }

    @MainActor
    private func handleScriptEvent(
        type: String,
        height: Double,
        isLarge: Bool,
        isWide: Bool,
        scale: Double?,
        dataUrl: String?,
        reason: String?
    ) {
        switch type {
        case "ready":
            recoveryAttempts = 0
            onReady(CGFloat(height), isLarge, isWide)
        case "zoom":
            if let scale, let ctrl = controller {
                let next = CGFloat(scale)
                if abs(ctrl.relativeZoom - next) > 0.01 { ctrl.relativeZoom = next }
            }
        case "export":
            let data = dataUrl.flatMap { url -> Data? in
                guard let comma = url.firstIndex(of: ",") else { return nil }
                return Data(base64Encoded: String(url[url.index(after: comma)...]))
            }
            controller?.exportCompletion?(data)
        case "exportFallback":
            controller?.exportCompletion?(nil)
        case "error":
            onError(reason)
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in self?.onError(nil) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if recoveryAttempts < 2, !lastHTML.isEmpty {
                recoveryAttempts += 1
                webView.loadHTMLString(lastHTML, baseURL: nil)
            } else {
                onError(nil)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}

#if os(iOS)
    struct LunaMermaidWebView: UIViewRepresentable {
        let documentHTML: String
        let cacheKey: String
        let isFullScreen: Bool
        let controller: LunaMermaidWebController?
        let onReady: (CGFloat, Bool, Bool) -> Void
        let onError: (String?) -> Void

        func makeCoordinator() -> LunaMermaidWebCoordinator {
            LunaMermaidWebCoordinator(controller: controller, onReady: onReady, onError: onError)
        }

        func makeUIView(context: Context) -> WKWebView {
            let cfg = WKWebViewConfiguration()
            cfg.processPool = LunaSharedWebProcessPool.shared
            cfg.websiteDataStore = .nonPersistent()
            cfg.userContentController.add(LunaWeakWKScriptMessageHandler(context.coordinator), name: "lunaMermaid")
            if let script = LunaMermaidOfflineEngine.userScript() {
                cfg.userContentController.addUserScript(script)
            }
            let wv = WKWebView(frame: .zero, configuration: cfg)
            wv.navigationDelegate = context.coordinator
            wv.isOpaque = false
            wv.backgroundColor = .clear
            wv.scrollView.isScrollEnabled = false
            wv.scrollView.bounces = false
            wv.scrollView.pinchGestureRecognizer?.isEnabled = false
            wv.isUserInteractionEnabled = isFullScreen
            controller?.webView = wv
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            wv.loadHTMLString(documentHTML, baseURL: nil)
            return wv
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {
            context.coordinator.controller = controller
            context.coordinator.onReady = onReady
            context.coordinator.onError = onError
            controller?.webView = uiView
            if context.coordinator.lastKey != cacheKey {
                context.coordinator.lastKey = cacheKey
                context.coordinator.lastHTML = documentHTML
                uiView.loadHTMLString(documentHTML, baseURL: nil)
            }
        }

        static func dismantleUIView(_ uiView: WKWebView, coordinator: LunaMermaidWebCoordinator) {
            if coordinator.controller?.webView === uiView {
                coordinator.controller?.webView = nil
            }
            uiView.stopLoading()
            uiView.navigationDelegate = nil
            uiView.configuration.userContentController.removeAllScriptMessageHandlers()
            uiView.configuration.userContentController.removeAllUserScripts()
            uiView.loadHTMLString("", baseURL: nil)
        }
    }
#elseif os(macOS)
    final class LunaMacMermaidWKWebView: WKWebView {
        var passThroughInput = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            passThroughInput ? nil : super.hitTest(point)
        }

        override func scrollWheel(with event: NSEvent) {
            if passThroughInput {
                nextResponder?.scrollWheel(with: event)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }

    struct LunaMermaidWebView: NSViewRepresentable {
        let documentHTML: String
        let cacheKey: String
        let isFullScreen: Bool
        let controller: LunaMermaidWebController?
        let onReady: (CGFloat, Bool, Bool) -> Void
        let onError: (String?) -> Void

        func makeCoordinator() -> LunaMermaidWebCoordinator {
            LunaMermaidWebCoordinator(controller: controller, onReady: onReady, onError: onError)
        }

        func makeNSView(context: Context) -> LunaMacMermaidWKWebView {
            let cfg = WKWebViewConfiguration()
            cfg.processPool = LunaSharedWebProcessPool.shared
            cfg.websiteDataStore = .nonPersistent()
            cfg.userContentController.add(LunaWeakWKScriptMessageHandler(context.coordinator), name: "lunaMermaid")
            if let script = LunaMermaidOfflineEngine.userScript() {
                cfg.userContentController.addUserScript(script)
            }
            let wv = LunaMacMermaidWKWebView(frame: .zero, configuration: cfg)
            wv.passThroughInput = !isFullScreen
            wv.navigationDelegate = context.coordinator
            wv.allowsMagnification = false
            wv.setValue(false, forKey: "drawsBackground")
            controller?.webView = wv
            context.coordinator.lastKey = cacheKey
            context.coordinator.lastHTML = documentHTML
            wv.loadHTMLString(documentHTML, baseURL: nil)
            return wv
        }

        func updateNSView(_ nsView: LunaMacMermaidWKWebView, context: Context) {
            nsView.passThroughInput = !isFullScreen
            context.coordinator.controller = controller
            context.coordinator.onReady = onReady
            context.coordinator.onError = onError
            controller?.webView = nsView
            if context.coordinator.lastKey != cacheKey {
                context.coordinator.lastKey = cacheKey
                context.coordinator.lastHTML = documentHTML
                nsView.loadHTMLString(documentHTML, baseURL: nil)
            }
        }

        static func dismantleNSView(_ nsView: LunaMacMermaidWKWebView, coordinator: LunaMermaidWebCoordinator) {
            if coordinator.controller?.webView === nsView {
                coordinator.controller?.webView = nil
            }
            nsView.stopLoading()
            nsView.navigationDelegate = nil
            nsView.configuration.userContentController.removeAllScriptMessageHandlers()
            nsView.configuration.userContentController.removeAllUserScripts()
            nsView.loadHTMLString("", baseURL: nil)
        }
    }
#endif
