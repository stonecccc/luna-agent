import CryptoKit
import SwiftUI
import WebKit
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

// MARK: - 2. 全屏 Mermaid 视图桥接控制器（驱动缩放/复位/导出高清图片）

@MainActor
@Observable
final class LunaMermaidWebController {
    var relativeZoom: CGFloat = 1.0
    var isExportingImage = false
    var showSource = false
    var isWideDiagram = false
    weak var webView: WKWebView?
    var exportCompletion: ((Data?) -> Void)?

    func zoomIn() {
        webView?.evaluateJavaScript(
            "window.__lunaMermaidZoomIn && window.__lunaMermaidZoomIn();",
            completionHandler: nil
        )
    }

    func zoomOut() {
        webView?.evaluateJavaScript(
            "window.__lunaMermaidZoomOut && window.__lunaMermaidZoomOut();",
            completionHandler: nil
        )
    }

    func resetZoom() {
        webView?.evaluateJavaScript("window.__lunaMermaidReset && window.__lunaMermaidReset();", completionHandler: nil)
    }

    func exportPNGData() async -> Data? {
        guard let webView else { return nil }
        isExportingImage = true
        defer { isExportingImage = false }

        let svgExported: Data? = await withCheckedContinuation { continuation in
            var resumed = false
            let finish: (Data?) -> Void = { data in
                guard !resumed else { return }
                resumed = true
                self.exportCompletion = nil
                continuation.resume(returning: data)
            }
            self.exportCompletion = finish
            webView.evaluateJavaScript("window.__lunaMermaidExportPNG && window.__lunaMermaidExportPNG();") { _, err in
                if err != nil {
                    finish(nil)
                }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                finish(nil)
            }
        }
        if let svgExported, !svgExported.isEmpty {
            return svgExported
        }
        return await snapshotFallbackPNG(from: webView)
    }

    private func snapshotFallbackPNG(from webView: WKWebView) async -> Data? {
        await withCheckedContinuation { continuation in
            var resumed = false
            let finish: @MainActor (Data?) -> Void = { data in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: data)
            }
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            webView.takeSnapshot(with: config) { image, _ in
                #if os(iOS)
                    let png = image?.pngData()
                #elseif os(macOS)
                    let png: Data? = {
                        if let image,
                           let tiff = image.tiffRepresentation,
                           let rep = NSBitmapImageRep(data: tiff)
                        {
                            return rep.representation(using: .png, properties: [:])
                        }
                        return nil
                    }()
                #endif
                Task { @MainActor in finish(png) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                finish(nil)
            }
        }
    }
}

/// 弱引用 WKScriptMessageHandler 代理，彻底打断 WKUserContentController -> Coordinator/Pool 强引用环。
final class LunaWeakWKScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - 2.5 全局单例离屏 Mermaid 渲染池 + NSCache 快照缓存（列表滚动 0 WebView 重建、零闪烁）

final class LunaMermaidSnapshot: NSObject {
    let image: LunaMermaidPlatformImage
    let naturalSize: CGSize
    let isWide: Bool
    let costBytes: Int

    init(image: LunaMermaidPlatformImage, naturalSize: CGSize, costBytes: Int) {
        self.image = image
        self.naturalSize = naturalSize
        isWide = naturalSize.width / max(1, naturalSize.height) > 1.45
        self.costBytes = costBytes
    }
}

enum LunaMermaidPoolRenderResult {
    case snapshot(LunaMermaidSnapshot)
    case failed(String)
}

@MainActor
final class LunaMermaidRenderPool: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = LunaMermaidRenderPool()

    private let snapshotCache: NSCache<NSString, LunaMermaidSnapshot> = {
        let c = NSCache<NSString, LunaMermaidSnapshot>()
        c.countLimit = 48
        c.totalCostLimit = 24 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "markdown.mermaidSnapshot", cache: c)
        return c
    }()

    private struct PendingJob {
        let reqId: Int
        let cacheKey: String
        let code: String
        let isDark: Bool
        var retriedAfterTerminate: Bool = false
    }

    private var webView: WKWebView?
    private var isHostReady = false
    private var nextReqId = 1
    private var activeJob: PendingJob?
    private var activeTimeoutTask: Task<Void, Never>?
    private var hostReadyTimeoutTask: Task<Void, Never>?
    private var pendingQueue: [PendingJob] = []
    private struct WaiterEntry {
        let token: UUID
        let continuation: CheckedContinuation<LunaMermaidPoolRenderResult, Never>
    }

    private var waiters: [String: [WaiterEntry]] = [:]

    static func cacheKey(code: String, isDark: Bool) -> String {
        let payload = "\(isDark ? "D" : "L")|\(code)"
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func cachedSnapshot(for code: String, isDark: Bool) -> LunaMermaidSnapshot? {
        let key = Self.cacheKey(code: code, isDark: isDark)
        return snapshotCache.object(forKey: key as NSString)
    }

    func invalidate(code: String, isDark: Bool) {
        let key = Self.cacheKey(code: code, isDark: isDark)
        snapshotCache.removeObject(forKey: key as NSString)
    }

    func render(code: String, isDark: Bool, forceRefresh: Bool = false) async -> LunaMermaidPoolRenderResult {
        let key = Self.cacheKey(code: code, isDark: isDark)
        if !forceRefresh, let hit = snapshotCache.object(forKey: key as NSString) {
            return .snapshot(hit)
        }
        if forceRefresh {
            snapshotCache.removeObject(forKey: key as NSString)
        }

        let waiterToken = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .failed("已取消绘制"))
                    return
                }
                let alreadyQueued = waiters[key] != nil
                waiters[key, default: []].append(WaiterEntry(token: waiterToken, continuation: continuation))
                if !alreadyQueued {
                    let reqId = nextReqId
                    nextReqId += 1
                    pendingQueue.append(PendingJob(reqId: reqId, cacheKey: key, code: code, isDark: isDark))
                    ensureWebViewReady()
                    pumpNextIfNeeded()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(cacheKey: key, token: waiterToken)
            }
        }
    }

    private func cancelWaiter(cacheKey: String, token: UUID) {
        guard var list = waiters[cacheKey], let idx = list.firstIndex(where: { $0.token == token }) else { return }
        let removed = list.remove(at: idx)
        if list.isEmpty {
            waiters.removeValue(forKey: cacheKey)
            pendingQueue.removeAll { $0.cacheKey == cacheKey }
        } else {
            waiters[cacheKey] = list
        }
        removed.continuation.resume(returning: .failed("已取消绘制"))
    }

    private func ensureWebViewReady() {
        guard webView == nil else { return }
        isHostReady = false
        let cfg = WKWebViewConfiguration()
        cfg.processPool = LunaSharedWebProcessPool.shared
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(LunaWeakWKScriptMessageHandler(self), name: "lunaMermaidPool")
        if let script = LunaMermaidOfflineEngine.userScript() {
            cfg.userContentController.addUserScript(script)
        }
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: cfg)
        wv.navigationDelegate = self
        webView = wv
        let html = LunaMermaidHTMLBuilder.buildPoolHostHTML(
            hasOfflineBundle: LunaMermaidOfflineEngine.isOfflineBundleAvailable
        )
        wv.loadHTMLString(html, baseURL: nil)

        hostReadyTimeoutTask?.cancel()
        hostReadyTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, !self.isHostReady else { return }
            failAllWaitersAndResetHost(reason: "流程图绘制引擎准备超时，已为你保留原文")
        }
    }

    private func teardownWebView() {
        hostReadyTimeoutTask?.cancel()
        hostReadyTimeoutTask = nil
        if let wv = webView {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.configuration.userContentController.removeAllScriptMessageHandlers()
            wv.configuration.userContentController.removeAllUserScripts()
        }
        webView = nil
        isHostReady = false
    }

    private func failAllWaitersAndResetHost(reason: String) {
        activeTimeoutTask?.cancel()
        activeTimeoutTask = nil
        activeJob = nil
        pendingQueue.removeAll()
        let allWaiters = waiters
        waiters.removeAll()
        teardownWebView()
        for (_, list) in allWaiters {
            for entry in list {
                entry.continuation.resume(returning: .failed(reason))
            }
        }
    }

    private func pumpNextIfNeeded() {
        guard isHostReady, activeJob == nil, !pendingQueue.isEmpty, let wv = webView else { return }
        let job = pendingQueue.removeFirst()
        activeJob = job
        activeTimeoutTask?.cancel()
        activeTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, activeJob?.reqId == job.reqId else { return }
            finishActiveJob(with: .failed("流程图绘制超时，已为你保留原文"))
        }

        let jsCode = LunaMermaidHTMLBuilder.jsonEncodedString(job.code)
        let call = "window.__lunaPoolRender && window.__lunaPoolRender(\(job.reqId), \(jsCode), \(job.isDark ? "true" : "false"));"
        wv.evaluateJavaScript(call) { [weak self] _, err in
            if err != nil {
                Task { @MainActor [weak self] in
                    guard let self, activeJob?.reqId == job.reqId else { return }
                    finishActiveJob(with: .failed("这张流程图暂时画不出来，已为你保留原文"))
                }
            }
        }
    }

    private func finishActiveJob(with result: LunaMermaidPoolRenderResult) {
        activeTimeoutTask?.cancel()
        activeTimeoutTask = nil
        guard let job = activeJob else { return }
        activeJob = nil
        if case let .snapshot(snap) = result {
            snapshotCache.setObject(snap, forKey: job.cacheKey as NSString, cost: snap.costBytes)
        }
        let callbacks = waiters.removeValue(forKey: job.cacheKey) ?? []
        for entry in callbacks {
            entry.continuation.resume(returning: result)
        }
        pumpNextIfNeeded()
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let reqId = (body["id"] as? NSNumber)?.intValue ?? -1
        let width = (body["width"] as? NSNumber)?.doubleValue ?? 600
        let height = (body["height"] as? NSNumber)?.doubleValue ?? 360
        let dataUrl = body["dataUrl"] as? String
        let reason = body["reason"] as? String

        Task { @MainActor [weak self] in
            guard let self else { return }
            switch type {
            case "poolHostReady":
                hostReadyTimeoutTask?.cancel()
                hostReadyTimeoutTask = nil
                isHostReady = true
                pumpNextIfNeeded()
            case "poolDone":
                guard activeJob?.reqId == reqId else { return }
                if let dataUrl,
                   let comma = dataUrl.firstIndex(of: ","),
                   let pngData = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])),
                   let image = LunaMermaidPlatformImage(data: pngData)
                {
                    let snap = LunaMermaidSnapshot(
                        image: image,
                        naturalSize: CGSize(width: max(80, width), height: max(60, height)),
                        costBytes: max(1024, pngData.count * 4)
                    )
                    finishActiveJob(with: .snapshot(snap))
                } else {
                    finishActiveJob(with: .failed("这张流程图暂时画不出来，已为你保留原文"))
                }
            case "poolError":
                guard activeJob?.reqId == reqId else { return }
                finishActiveJob(with: .failed(reason ?? "这张流程图暂时画不出来，已为你保留原文"))
            default:
                break
            }
        }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            teardownWebView()
            if var current = activeJob {
                activeTimeoutTask?.cancel()
                activeTimeoutTask = nil
                activeJob = nil
                if !current.retriedAfterTerminate {
                    current.retriedAfterTerminate = true
                    pendingQueue.insert(current, at: 0)
                } else {
                    let callbacks = waiters.removeValue(forKey: current.cacheKey) ?? []
                    for entry in callbacks {
                        entry.continuation.resume(returning: .failed("这张流程图暂时画不出来，已为你保留原文"))
                    }
                }
            }
            if !pendingQueue.isEmpty {
                ensureWebViewReady()
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            self?.failAllWaitersAndResetHost(reason: "这张流程图暂时画不出来，已为你保留原文")
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        Task { @MainActor [weak self] in
            self?.failAllWaitersAndResetHost(reason: "这张流程图暂时画不出来，已为你保留原文")
        }
    }
}
