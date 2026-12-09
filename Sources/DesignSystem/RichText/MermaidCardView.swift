import SwiftUI
import WebKit
import CryptoKit
#if os(iOS)
import UIKit
typealias LunaMermaidPlatformImage = UIImage
#elseif os(macOS)
import AppKit
typealias LunaMermaidPlatformImage = NSImage
#endif

// MARK: - 1. 离线 Mermaid 引擎资源缓存（全局仅读取一次 Bundle，零网络延迟、离线可用）

@MainActor
enum LunaMermaidOfflineEngine {
    private static var cachedScriptSource: String?
    private static var cachedUserScript: WKUserScript?
    private static var didProbeBundle = false

    static var isOfflineBundleAvailable: Bool {
        loadScriptSource() != nil
    }

    static func userScript() -> WKUserScript? {
        if let cachedUserScript { return cachedUserScript }
        guard let source = loadScriptSource() else { return nil }
        let script = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        cachedUserScript = script
        return script
    }

    private static func loadScriptSource() -> String? {
        if didProbeBundle { return cachedScriptSource }
        didProbeBundle = true
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
            Bundle.main.url(forResource: "mermaid.min", withExtension: "js", subdirectory: "Resources")
        ]
        for candidate in candidates {
            if let url = candidate, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                cachedScriptSource = text
                return text
            }
        }
        return nil
    }
}

// MARK: - 2. 全屏 Mermaid 视图桥接控制器（驱动缩放/复位/导出高清图片）

@MainActor
@Observable
final class LunaMermaidWebController {
    var relativeZoom: CGFloat = 1.0
    var isExportingImage = false
    var showSource = false
    var isWideDiagram = false
    fileprivate weak var webView: WKWebView?
    fileprivate var exportCompletion: ((Data?) -> Void)?

    func zoomIn() {
        webView?.evaluateJavaScript("window.__lunaMermaidZoomIn && window.__lunaMermaidZoomIn();", completionHandler: nil)
    }

    func zoomOut() {
        webView?.evaluateJavaScript("window.__lunaMermaidZoomOut && window.__lunaMermaidZoomOut();", completionHandler: nil)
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
                       let rep = NSBitmapImageRep(data: tiff) {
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
private final class LunaWeakWKScriptMessageHandler: NSObject, WKScriptMessageHandler {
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
        self.isWide = naturalSize.width / max(1, naturalSize.height) > 1.45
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
        guard var list = waiters[cacheKey] else { return }
        guard let idx = list.firstIndex(where: { $0.token == token }) else { return }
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
        self.webView = wv
        let html = LunaMermaidHTMLBuilder.buildPoolHostHTML(
            hasOfflineBundle: LunaMermaidOfflineEngine.isOfflineBundleAvailable
        )
        wv.loadHTMLString(html, baseURL: nil)

        hostReadyTimeoutTask?.cancel()
        hostReadyTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, !self.isHostReady else { return }
            self.failAllWaitersAndResetHost(reason: "流程图绘制引擎准备超时，已为你保留原文")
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
            guard !Task.isCancelled, let self, self.activeJob?.reqId == job.reqId else { return }
            self.finishActiveJob(with: .failed("流程图绘制超时，已为你保留原文"))
        }

        let jsCode = LunaMermaidHTMLBuilder.jsonEncodedString(job.code)
        let call = "window.__lunaPoolRender && window.__lunaPoolRender(\(job.reqId), \(jsCode), \(job.isDark ? "true" : "false"));"
        wv.evaluateJavaScript(call) { [weak self] _, err in
            if err != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.activeJob?.reqId == job.reqId else { return }
                    self.finishActiveJob(with: .failed("这张流程图暂时画不出来，已为你保留原文"))
                }
            }
        }
    }

    private func finishActiveJob(with result: LunaMermaidPoolRenderResult) {
        activeTimeoutTask?.cancel()
        activeTimeoutTask = nil
        guard let job = activeJob else { return }
        activeJob = nil
        if case .snapshot(let snap) = result {
            snapshotCache.setObject(snap, forKey: job.cacheKey as NSString, cost: snap.costBytes)
        }
        let callbacks = waiters.removeValue(forKey: job.cacheKey) ?? []
        for entry in callbacks {
            entry.continuation.resume(returning: result)
        }
        pumpNextIfNeeded()
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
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
                self.hostReadyTimeoutTask?.cancel()
                self.hostReadyTimeoutTask = nil
                self.isHostReady = true
                self.pumpNextIfNeeded()
            case "poolDone":
                guard self.activeJob?.reqId == reqId else { return }
                if let dataUrl,
                   let comma = dataUrl.firstIndex(of: ","),
                   let pngData = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])),
                   let image = LunaMermaidPlatformImage(data: pngData) {
                    let snap = LunaMermaidSnapshot(
                        image: image,
                        naturalSize: CGSize(width: max(80, width), height: max(60, height)),
                        costBytes: max(1024, pngData.count * 4)
                    )
                    self.finishActiveJob(with: .snapshot(snap))
                } else {
                    self.finishActiveJob(with: .failed("这张流程图暂时画不出来，已为你保留原文"))
                }
            case "poolError":
                guard self.activeJob?.reqId == reqId else { return }
                self.finishActiveJob(with: .failed(reason ?? "这张流程图暂时画不出来，已为你保留原文"))
            default:
                break
            }
        }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.teardownWebView()
            if var current = self.activeJob {
                self.activeTimeoutTask?.cancel()
                self.activeTimeoutTask = nil
                self.activeJob = nil
                if !current.retriedAfterTerminate {
                    current.retriedAfterTerminate = true
                    self.pendingQueue.insert(current, at: 0)
                } else {
                    let callbacks = self.waiters.removeValue(forKey: current.cacheKey) ?? []
                    for entry in callbacks {
                        entry.continuation.resume(returning: .failed("这张流程图暂时画不出来，已为你保留原文"))
                    }
                }
            }
            if !self.pendingQueue.isEmpty {
                self.ensureWebViewReady()
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            self?.failAllWaitersAndResetHost(reason: "这张流程图暂时画不出来，已为你保留原文")
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in
            self?.failAllWaitersAndResetHost(reason: "这张流程图暂时画不出来，已为你保留原文")
        }
    }
}

// MARK: - 3. Mermaid 流程图卡片视图（列表内联走单例离屏缓存零白屏 + 全屏单实例 6x 矢量画布）

struct LunaMermaidCardView: View {
    let code: String
    let blockId: Int
    @Binding var copiedCodeId: Int?
    let onCopy: (String) -> Void
    var isFullScreen: Bool = false
    var externalController: LunaMermaidWebController? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSource = false
    @State private var isRendering = true
    @State private var renderFailed = false
    @State private var errorReason: String = "这张流程图暂时画不出来，已为你保留原文"
    @State private var isLargeDiagram = false
    @State private var contentHeight: CGFloat = 220
    @State private var reloadNonce = 0
    @State private var isHovered = false
    @State private var inlineSnapshot: LunaMermaidSnapshot? = nil

    private var effectiveShowSource: Bool {
        if isFullScreen, let ctrl = externalController {
            return ctrl.showSource
        }
        return showSource
    }

    private func openFullScreen() {
        LunaHaptics.light()
        LunaVisualFullScreenPresenter.shared.present(
            .mermaid(id: "mermaid-\(blockId)-\(code.hashValue)", code: code)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFullScreen {
                headerBar
                Divider().overlay(LunaColors.separator.opacity(0.55))
            }

            if effectiveShowSource || renderFailed {
                sourceOrErrorView
            } else if isFullScreen {
                fullScreenVectorCanvasView
            } else {
                inlineSnapshotCanvasView
            }
        }
        .background(
            isFullScreen ? LunaColors.background : LunaColors.surfacePrimary,
            in: RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous)
        )
        .overlay {
            if !isFullScreen {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(LunaColors.separator.opacity(0.75), lineWidth: 0.75)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFullScreen ? 0 : 12, style: .continuous))
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.accent)
            Text("流程图")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            if renderFailed {
                Text("· 已切原文")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.warning)
            }
            Spacer(minLength: 4)
            Button {
                LunaHaptics.selection()
                if showSource {
                    showSource = false
                    if renderFailed {
                        renderFailed = false
                        isRendering = true
                        reloadNonce += 1
                    }
                } else {
                    showSource = true
                }
            } label: {
                Text(showSource ? "看图" : "原文")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LunaColors.surfaceElevated.opacity(0.75), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                openFullScreen()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.semibold))
                    Text("全屏查看")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全屏查看流程图")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LunaColors.surfacePrimary)
    }

    private func inlineTargetHeight(for snapshot: LunaMermaidSnapshot, availableWidth: CGFloat) -> CGFloat {
        let usableW = max(200, availableWidth - 20)
        let ratio = snapshot.naturalSize.height / max(1, snapshot.naturalSize.width)
        let ideal = ceil(usableW * ratio) + 20
        return min(max(ideal, 100), 420)
    }

    @ViewBuilder
    private var inlineSnapshotCanvasView: some View {
        let isDark = colorScheme == .dark
        let cached = inlineSnapshot ?? LunaMermaidRenderPool.shared.cachedSnapshot(for: code, isDark: isDark)
        let taskKey = "\(isDark)|\(reloadNonce)|\(code)"

        Group {
            if let snap = cached {
                let estimatedH = inlineTargetHeight(for: snap, availableWidth: 340)
                ZStack {
                    #if os(iOS)
                    Image(uiImage: snap.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(8)
                    #elseif os(macOS)
                    Image(nsImage: snap.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(8)
                    #endif

                    // 内联预览层叠加透明点击热区：外层文档丝滑滑动零冲突，轻点任意位置立刻进全屏矢量画布
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            openFullScreen()
                        }
                        #if os(macOS)
                        .onHover { hovering in
                            isHovered = hovering
                        }
                        #endif
                        .overlay(alignment: .bottomTrailing) {
                            if snap.isWide || snap.naturalSize.width > 520 || isHovered {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(snap.isWide || snap.naturalSize.width > 520 ? "轻点放大看全图" : "查看全图")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(LunaColors.primaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.5)
                                )
                                .padding(10)
                                .allowsHitTesting(false)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .frame(height: estimatedH)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在绘制流程图…")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
            }
        }
        .task(id: taskKey) {
            let force = reloadNonce > 0
            if !force, let hit = LunaMermaidRenderPool.shared.cachedSnapshot(for: code, isDark: isDark) {
                inlineSnapshot = hit
                isRendering = false
                renderFailed = false
                isLargeDiagram = hit.isWide || hit.naturalSize.width > 520
                return
            }
            isRendering = true
            let result = await LunaMermaidRenderPool.shared.render(code: code, isDark: isDark, forceRefresh: force)
            guard !Task.isCancelled else { return }
            switch result {
            case .snapshot(let snap):
                inlineSnapshot = snap
                isRendering = false
                renderFailed = false
                isLargeDiagram = snap.isWide || snap.naturalSize.width > 520
            case .failed(let reason):
                isRendering = false
                renderFailed = true
                errorReason = reason
            }
        }
    }

    @ViewBuilder
    private var fullScreenVectorCanvasView: some View {
        let html = LunaMermaidHTMLBuilder.buildHTML(
            code: code,
            isDark: colorScheme == .dark,
            isFullScreen: true,
            hasOfflineBundle: LunaMermaidOfflineEngine.isOfflineBundleAvailable
        )
        let cacheKey = "\(colorScheme == .dark)|true|\(reloadNonce)|\(code)"

        ZStack {
            LunaMermaidWebView(
                documentHTML: html,
                cacheKey: cacheKey,
                isFullScreen: true,
                controller: externalController,
                onReady: { _, isLarge, isWide in
                    isRendering = false
                    renderFailed = false
                    isLargeDiagram = isLarge
                    externalController?.isWideDiagram = isWide
                },
                onError: { reason in
                    isRendering = false
                    renderFailed = true
                    if let reason, !reason.isEmpty {
                        errorReason = reason
                    }
                }
            )
            .opacity(isRendering ? 0.01 : 1.0)
            .animation(.easeOut(duration: 0.18), value: isRendering)

            if isRendering {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在绘制流程图…")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sourceOrErrorView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if renderFailed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(LunaColors.warning)
                    Text(errorReason)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("重试") {
                        LunaHaptics.light()
                        renderFailed = false
                        showSource = false
                        externalController?.showSource = false
                        isRendering = true
                        inlineSnapshot = nil
                        reloadNonce += 1
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
            }

            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(LunaColors.primaryText)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: isFullScreen ? .infinity : 260)

            HStack {
                Spacer()
                Button {
                    onCopy(code)
                    copiedCodeId = blockId
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1500))
                        if copiedCodeId == blockId { copiedCodeId = nil }
                    }
                } label: {
                    Label(
                        copiedCodeId == blockId ? "已复制" : "复制原文",
                        systemImage: copiedCodeId == blockId ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(copiedCodeId == blockId ? LunaColors.success : LunaColors.secondaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }
}

// MARK: - 4. Mermaid HTML 构建器（高对比浅深色主题 + 复杂语法容错 + 全屏 6x 矢量缩放平移画布）

enum LunaMermaidHTMLBuilder {
    static func jsonEncodedString(_ raw: String) -> String {
        let base: String
        if let data = try? JSONSerialization.data(withJSONObject: [raw], options: []),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2 {
            // 去掉外层 [ ]，得到标准双引号转义 JS 字符串字面量
            base = String(str.dropFirst().dropLast())
        } else {
            let escaped = raw
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
            base = "\"\(escaped)\""
        }
        // 堵死 </script> 提前闭合脚本标签及 JS 行分隔符语法错误
        return base
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    static func themeConfigJS(isDark: Bool) -> String {
        let bg = isDark ? "#1C1C1E" : "#FFFFFF"
        let fg = isDark ? "#F2F2F7" : "#111827"
        let nodeFill = isDark ? "#2C2C2E" : "#F3F6FA"
        let nodeBorder = isDark ? "#60A5FA" : "#3B82F6"
        let lineColor = isDark ? "#A1A1AA" : "#475569"
        let secondaryFill = isDark ? "#242426" : "#EEF2FF"
        let tertiaryFill = isDark ? "#1F2937" : "#F8FAFC"
        let clusterBg = isDark ? "#232326" : "#F8FAFC"
        let clusterBorder = isDark ? "#48484A" : "#CBD5E1"
        let edgeLabelBg = isDark ? "#1C1C1E" : "#FFFFFF"
        let noteBg = isDark ? "#3A311D" : "#FEF9C3"
        let noteBorder = isDark ? "#CA8A04" : "#EAB308"
        return """
        {
          startOnLoad: false,
          securityLevel: 'strict',
          htmlLabels: false,
          theme: 'base',
          themeVariables: {
            fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif',
            fontSize: '14px',
            background: '\(bg)',
            mainBkg: '\(nodeFill)',
            primaryColor: '\(nodeFill)',
            primaryTextColor: '\(fg)',
            primaryBorderColor: '\(nodeBorder)',
            secondaryColor: '\(secondaryFill)',
            secondaryTextColor: '\(fg)',
            secondaryBorderColor: '\(nodeBorder)',
            tertiaryColor: '\(tertiaryFill)',
            tertiaryTextColor: '\(fg)',
            tertiaryBorderColor: '\(clusterBorder)',
            lineColor: '\(lineColor)',
            textColor: '\(fg)',
            clusterBkg: '\(clusterBg)',
            clusterBorder: '\(clusterBorder)',
            edgeLabelBackground: '\(edgeLabelBg)',
            actorBkg: '\(nodeFill)',
            actorBorder: '\(nodeBorder)',
            actorTextColor: '\(fg)',
            actorLineColor: '\(lineColor)',
            signalColor: '\(lineColor)',
            signalTextColor: '\(fg)',
            noteBkgColor: '\(noteBg)',
            noteBorderColor: '\(noteBorder)',
            noteTextColor: '\(fg)'
          },
          flowchart: { htmlLabels: false, curve: 'basis', padding: 14, nodeSpacing: 34, rankSpacing: 42, useMaxWidth: false },
          sequence: { useMaxWidth: false, actorMargin: 40, messageMargin: 32 },
          gantt: { useMaxWidth: false }
        }
        """
    }

    static var sharedSanitizeAndErrorJS: String {
        """
          function sanitizeCode(src) {
            let s = String(src || '')
              .replace(/^\\uFEFF/, '')
              .replace(/\\r\\n/g, '\\n')
              .replace(/\\r/g, '\\n')
              .trim();
            // 剥离残留的 YAML frontmatter
            s = s.replace(/^---\\s*\\n[\\s\\S]*?\\n---\\s*\\n/, '').trim();
            // 剥离外层或孤立的 Markdown 代码围栏
            s = s.replace(/^```(?:mermaid)?\\s*\\n?/i, '').replace(/\\n?```\\s*$/, '').trim();
            // 修复常见中文标点与误用箭头
            s = s
              .replace(/——>/g, '-->')
              .replace(/—>/g, '-->')
              .replace(/→/g, '-->')
              .replace(/；/g, ';')
              .replace(/\\u3000/g, ' ')
              .replace(/\\\\+\\n/g, '\\n')
              .replace(/<br\\s*\\/?>/gi, '<br/>');
            // 自动给未加引号、但内部含特殊字符 ( ) : / & < > " 的方括号节点加双引号
            s = s.replace(/([A-Za-z0-9_\\u4e00-\\u9fa5-]+)\\[([^\\]\\n]+)\\]/g, function(full, id, inner, offset, whole) {
              const prev = offset > 0 ? whole[offset - 1] : '';
              const next = whole[offset + full.length] || '';
              if (prev === '[' || next === ']') return full;
              const trimmed = inner.trim();
              if (!trimmed) return full;
              if ((trimmed.startsWith('"') && trimmed.endsWith('"')) || (trimmed.startsWith("'") && trimmed.endsWith("'"))) {
                return full;
              }
              // 保留 Mermaid 梯形/平行四边形/圆柱等特殊图形语法
              if ((trimmed.startsWith('/') && trimmed.endsWith('/')) ||
                  (trimmed.startsWith('\\\\') && trimmed.endsWith('\\\\')) ||
                  (trimmed.startsWith('/') && trimmed.endsWith('\\\\')) ||
                  (trimmed.startsWith('\\\\') && trimmed.endsWith('/')) ||
                  (trimmed.startsWith('(') && trimmed.endsWith(')'))) {
                return full;
              }
              if (/[():\\/&<>"]/.test(trimmed)) {
                const safeInner = trimmed.replace(/"/g, "'");
                return id + '["' + safeInner + '"]';
              }
              return full;
            });
            return s;
          }

          function formatFriendlyError(err) {
            const raw = String((err && (err.message || err.str)) || err || '');
            const lineMatch = raw.match(/line\\s+(\\d+)/i);
            if (lineMatch) {
              return '第 ' + lineMatch[1] + ' 行内容格式有冲突，已为你保留原文';
            }
            return '这张流程图暂时画不出来，已为你保留原文';
          }
        """
    }

    static func buildHTML(code: String, isDark: Bool, isFullScreen: Bool, hasOfflineBundle: Bool) -> String {
        let jsCodeLiteral = jsonEncodedString(code)
        let bg = isDark ? "#1C1C1E" : "#FFFFFF"
        let fg = isDark ? "#F2F2F7" : "#111827"
        let themeJS = themeConfigJS(isDark: isDark)

        let cdnFallbackTag = hasOfflineBundle
            ? ""
            : "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"

        let csp = hasOfflineBundle
            ? "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"
            : "default-src 'none'; script-src 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no" />
        <meta http-equiv="Content-Security-Policy" content="\(csp)" />
        <style>
          :root { color-scheme: \(isDark ? "dark" : "light"); }
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            background: \(bg);
            color: \(fg);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
            overflow: hidden;
            -webkit-user-select: none;
            user-select: none;
            touch-action: none;
          }
          #viewport {
            position: relative;
            width: 100%;
            height: 100%;
            overflow: hidden;
            \(isFullScreen ? "cursor: grab;" : "cursor: pointer;")
          }
          #viewport.dragging { cursor: grabbing; }
          #stage {
            position: absolute;
            top: 0;
            left: 0;
            transform-origin: 0 0;
            will-change: transform;
            display: inline-block;
          }
          #stage svg {
            display: block;
            overflow: visible;
          }
          #stage svg text,
          #stage svg tspan,
          #stage svg .nodeLabel,
          #stage svg .edgeLabel,
          #stage svg .label {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
          }
        </style>
        </head>
        <body>
        <div id="viewport"><div id="stage"></div></div>
        \(cdnFallbackTag)
        <script>
        (function() {
          const IS_FULLSCREEN = \(isFullScreen ? "true" : "false");
          const BG_COLOR = "\(bg)";
          const RAW_CODE = \(jsCodeLiteral);
          const viewport = document.getElementById('viewport');
          const stage = document.getElementById('stage');

          function post(payload) {
            try { window.webkit?.messageHandlers?.lunaMermaid?.postMessage(payload); } catch (_) {}
          }

        \(sharedSanitizeAndErrorJS)

          let naturalW = 600;
          let naturalH = 360;
          let fitScale = 1.0;
          let currentScale = 1.0;
          let tx = 0;
          let ty = 0;
          const MIN_REL = 0.5;
          const MAX_REL = 6.0;

          function applyTransform(animated) {
            stage.style.transition = animated ? 'transform 0.18s cubic-bezier(0.22, 1, 0.36, 1)' : 'none';
            stage.style.transform = 'translate3d(' + tx.toFixed(2) + 'px,' + ty.toFixed(2) + 'px,0) scale(' + currentScale.toFixed(4) + ')';
            if (IS_FULLSCREEN && fitScale > 0) {
              post({ type: 'zoom', scale: currentScale / fitScale });
            }
          }

          function clampPan() {
            const vw = viewport.clientWidth || window.innerWidth || 320;
            const vh = viewport.clientHeight || window.innerHeight || 240;
            const sw = naturalW * currentScale;
            const sh = naturalH * currentScale;
            const margin = 48;
            if (sw <= vw) {
              tx = (vw - sw) * 0.5;
            } else {
              tx = Math.min(margin, Math.max(vw - sw - margin, tx));
            }
            if (sh <= vh) {
              ty = (vh - sh) * 0.5;
            } else {
              ty = Math.min(margin, Math.max(vh - sh - margin, ty));
            }
          }

          function fitToViewport(animated) {
            const vw = Math.max(160, viewport.clientWidth || window.innerWidth || 320);
            const vh = Math.max(160, viewport.clientHeight || window.innerHeight || 240);
            const pad = IS_FULLSCREEN ? 24 : 16;
            const availW = Math.max(80, vw - pad * 2);
            const availH = Math.max(80, vh - pad * 2);

            if (IS_FULLSCREEN) {
              fitScale = Math.min(availW / naturalW, availH / naturalH, 1.8);
              fitScale = Math.max(0.12, fitScale);
              currentScale = fitScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (vh - naturalH * currentScale) * 0.5;
              applyTransform(!!animated);
            } else {
              const inlineScale = Math.min(availW / naturalW, 1.0);
              const fittedH = Math.ceil(naturalH * inlineScale + pad * 2);
              const targetBoxH = Math.min(Math.max(fittedH, 100), 420);
              const finalScale = Math.min(availW / naturalW, (targetBoxH - pad * 2) / naturalH, 1.0);
              fitScale = finalScale;
              currentScale = finalScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (targetBoxH - naturalH * currentScale) * 0.5;
              applyTransform(false);
              post({
                type: 'ready',
                height: fittedH,
                width: naturalW,
                isLarge: finalScale < 0.72,
                isWide: (naturalW / Math.max(1, naturalH)) > 1.45
              });
            }
          }

          function zoomAround(newScale, cx, cy, animated) {
            const minS = fitScale * MIN_REL;
            const maxS = fitScale * MAX_REL;
            const clamped = Math.min(maxS, Math.max(minS, newScale));
            const ratio = clamped / currentScale;
            tx = cx - (cx - tx) * ratio;
            ty = cy - (cy - ty) * ratio;
            currentScale = clamped;
            clampPan();
            applyTransform(animated);
          }

          window.__lunaMermaidZoomIn = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale * 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidZoomOut = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale / 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidReset = function() {
            fitToViewport(true);
          };

          window.__lunaMermaidExportPNG = function() {
            try {
              const svg = stage.querySelector('svg');
              if (!svg) { post({ type: 'exportFallback' }); return; }
              const clone = svg.cloneNode(true);
              clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
              clone.setAttribute('width', String(Math.ceil(naturalW)));
              clone.setAttribute('height', String(Math.ceil(naturalH)));
              const pad = 24;
              const outW = Math.ceil(naturalW + pad * 2);
              const outH = Math.ceil(naturalH + pad * 2);
              const scale = Math.min(3, Math.max(1.5, Math.floor(2800 / Math.max(outW, outH)) || 2));
              const serializer = new XMLSerializer();
              const svgStr = serializer.serializeToString(clone);
              const img = new Image();
              img.onload = function() {
                try {
                  const canvas = document.createElement('canvas');
                  canvas.width = Math.ceil(outW * scale);
                  canvas.height = Math.ceil(outH * scale);
                  const ctx = canvas.getContext('2d');
                  ctx.fillStyle = BG_COLOR;
                  ctx.fillRect(0, 0, canvas.width, canvas.height);
                  ctx.scale(scale, scale);
                  ctx.drawImage(img, pad, pad, naturalW, naturalH);
                  const dataUrl = canvas.toDataURL('image/png');
                  post({ type: 'export', dataUrl: dataUrl });
                } catch (_) {
                  post({ type: 'exportFallback' });
                }
              };
              img.onerror = function() { post({ type: 'exportFallback' }); };
              img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
            } catch (_) {
              post({ type: 'exportFallback' });
            }
          };

          if (IS_FULLSCREEN) {
            // 1) 鼠标拖拽平移 + 滚轮/触控板缩放 + 双击缩放复位
            let dragging = false;
            let lastX = 0, lastY = 0;

            viewport.addEventListener('mousedown', function(e) {
              if (e.button !== 0) return;
              dragging = true;
              lastX = e.clientX;
              lastY = e.clientY;
              viewport.classList.add('dragging');
            });
            window.addEventListener('mousemove', function(e) {
              if (!dragging) return;
              tx += (e.clientX - lastX);
              ty += (e.clientY - lastY);
              lastX = e.clientX;
              lastY = e.clientY;
              clampPan();
              applyTransform(false);
            });
            window.addEventListener('mouseup', function() {
              dragging = false;
              viewport.classList.remove('dragging');
            });

            viewport.addEventListener('wheel', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (e.ctrlKey || e.metaKey || Math.abs(e.deltaY) >= Math.abs(e.deltaX)) {
                const factor = Math.exp(-e.deltaY * (e.ctrlKey ? 0.012 : 0.0025));
                zoomAround(currentScale * factor, cx, cy, false);
              } else {
                tx -= e.deltaX;
                ty -= e.deltaY;
                clampPan();
                applyTransform(false);
              }
            }, { passive: false });

            // macOS 触控板双指捏合（WebKit gesture 事件兼容）
            let gestureStartScale = 1.0;
            viewport.addEventListener('gesturestart', function(e) {
              e.preventDefault();
              gestureStartScale = currentScale;
            }, { passive: false });
            viewport.addEventListener('gesturechange', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = (typeof e.clientX === 'number' && e.clientX > 0) ? (e.clientX - rect.left) : (rect.width * 0.5);
              const cy = (typeof e.clientY === 'number' && e.clientY > 0) ? (e.clientY - rect.top) : (rect.height * 0.5);
              zoomAround(gestureStartScale * (e.scale || 1), cx, cy, false);
            }, { passive: false });
            viewport.addEventListener('gestureend', function(e) {
              e.preventDefault();
            }, { passive: false });

            viewport.addEventListener('dblclick', function(e) {
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (currentScale > fitScale * 1.15) {
                fitToViewport(true);
              } else {
                zoomAround(fitScale * 2.4, cx, cy, true);
              }
            });

            // 2) iOS / 触屏：单指平移 + 双指捏合无级缩放 + 双击自适应/放大
            let touchMode = 'none';
            let prevDist = 0;
            let prevMidX = 0, prevMidY = 0;
            let lastTapTime = 0, lastTapX = 0, lastTapY = 0;
            let movedDuringTouch = false;

            function touchDist(t0, t1) {
              return Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
            }

            viewport.addEventListener('touchstart', function(e) {
              if (e.touches.length === 1) {
                touchMode = 'pan';
                movedDuringTouch = false;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                movedDuringTouch = true;
                prevDist = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                prevMidX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                prevMidY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
              }
            }, { passive: true });

            viewport.addEventListener('touchmove', function(e) {
              e.preventDefault();
              if (touchMode === 'pan' && e.touches.length === 1) {
                const dx = e.touches[0].clientX - lastX;
                const dy = e.touches[0].clientY - lastY;
                if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringTouch = true;
                tx += dx;
                ty += dy;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
                clampPan();
                applyTransform(false);
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                const d = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                const midX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                const midY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
                const factor = d / prevDist;
                tx += (midX - prevMidX);
                ty += (midY - prevMidY);
                const rect = viewport.getBoundingClientRect();
                zoomAround(currentScale * factor, midX - rect.left, midY - rect.top, false);
                prevDist = d;
                prevMidX = midX;
                prevMidY = midY;
              }
            }, { passive: false });

            viewport.addEventListener('touchend', function(e) {
              if (e.touches.length === 0) {
                if (touchMode === 'pan' && !movedDuringTouch && e.changedTouches.length === 1) {
                  const now = Date.now();
                  const t = e.changedTouches[0];
                  if (now - lastTapTime < 320 && Math.hypot(t.clientX - lastTapX, t.clientY - lastTapY) < 40) {
                    const rect = viewport.getBoundingClientRect();
                    if (currentScale > fitScale * 1.15) {
                      fitToViewport(true);
                    } else {
                      zoomAround(fitScale * 2.5, t.clientX - rect.left, t.clientY - rect.top, true);
                    }
                    lastTapTime = 0;
                  } else {
                    lastTapTime = now;
                    lastTapX = t.clientX;
                    lastTapY = t.clientY;
                  }
                }
                touchMode = 'none';
              } else if (e.touches.length === 1) {
                touchMode = 'pan';
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              }
            }, { passive: true });
          }

          window.addEventListener('resize', function() {
            if (naturalW > 0 && naturalH > 0) fitToViewport(false);
          });

          async function renderDiagram() {
            const timeoutId = setTimeout(function() {
              if (!stage.querySelector('svg')) post({ type: 'error', reason: '流程图绘制超时，已为你保留原文' });
            }, 8000);
            try {
              if (!window.mermaid) {
                clearTimeout(timeoutId);
                post({ type: 'error', reason: '绘图组件暂未就绪，已为你保留原文' });
                return;
              }
              mermaid.initialize(\(themeJS));

              let rendered = null;
              try {
                rendered = await mermaid.render('luna-mermaid-svg', RAW_CODE);
              } catch (firstErr) {
                const cleaned = sanitizeCode(RAW_CODE);
                try {
                  rendered = await mermaid.render('luna-mermaid-svg-fallback', cleaned);
                } catch (secondErr) {
                  throw secondErr || firstErr;
                }
              }

              clearTimeout(timeoutId);
              if (!rendered || !rendered.svg) {
                post({ type: 'error', reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              stage.innerHTML = rendered.svg;
              const svg = stage.querySelector('svg');
              if (!svg) {
                post({ type: 'error', reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              svg.removeAttribute('style');
              let vb = svg.viewBox && svg.viewBox.baseVal;
              if (vb && vb.width > 0 && vb.height > 0) {
                naturalW = vb.width;
                naturalH = vb.height;
              } else {
                const box = svg.getBBox ? svg.getBBox() : { x: 0, y: 0, width: 600, height: 360 };
                naturalW = Math.max(120, box.width + 20);
                naturalH = Math.max(80, box.height + 20);
                svg.setAttribute('viewBox', (box.x - 10) + ' ' + (box.y - 10) + ' ' + naturalW + ' ' + naturalH);
              }
              svg.setAttribute('width', String(Math.ceil(naturalW)));
              svg.setAttribute('height', String(Math.ceil(naturalH)));

              fitToViewport(false);
              if (IS_FULLSCREEN) {
                post({
                  type: 'ready',
                  height: naturalH,
                  width: naturalW,
                  isLarge: false,
                  isWide: (naturalW / Math.max(1, naturalH)) > 1.45
                });
              }
              setTimeout(function() {
                if (naturalW > 0 && naturalH > 0) fitToViewport(false);
              }, 60);
            } catch (err) {
              clearTimeout(timeoutId);
              post({ type: 'error', reason: formatFriendlyError(err) });
            }
          }

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', renderDiagram);
          } else {
            renderDiagram();
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    static func buildPoolHostHTML(hasOfflineBundle: Bool) -> String {
        let lightThemeJS = themeConfigJS(isDark: false)
        let darkThemeJS = themeConfigJS(isDark: true)
        let cdnFallbackTag = hasOfflineBundle
            ? ""
            : "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"
        let csp = hasOfflineBundle
            ? "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"
            : "default-src 'none'; script-src 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'unsafe-inline'; img-src data: blob:; font-src data:;"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8" />
        <meta http-equiv="Content-Security-Policy" content="\(csp)" />
        <style>
          html, body {
            margin: 0;
            padding: 0;
            background: transparent;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
          }
          #pool-stage {
            position: absolute;
            top: 0;
            left: 0;
            visibility: hidden;
          }
          #pool-stage svg text,
          #pool-stage svg tspan,
          #pool-stage svg .nodeLabel,
          #pool-stage svg .edgeLabel,
          #pool-stage svg .label {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
          }
        </style>
        </head>
        <body>
        <div id="pool-stage"></div>
        \(cdnFallbackTag)
        <script>
        (function() {
          const LIGHT_CFG = \(lightThemeJS);
          const DARK_CFG = \(darkThemeJS);
          const stage = document.getElementById('pool-stage');

          function post(payload) {
            try { window.webkit?.messageHandlers?.lunaMermaidPool?.postMessage(payload); } catch (_) {}
          }

        \(sharedSanitizeAndErrorJS)

          window.__lunaPoolRender = async function(reqId, rawCode, isDark) {
            try {
              if (!window.mermaid) {
                post({ type: 'poolError', id: reqId, reason: '绘图组件暂未就绪，已为你保留原文' });
                return;
              }
              const bg = isDark ? '#1C1C1E' : '#FFFFFF';
              mermaid.initialize(isDark ? DARK_CFG : LIGHT_CFG);

              let rendered = null;
              try {
                rendered = await mermaid.render('luna-pool-svg-' + reqId, rawCode);
              } catch (firstErr) {
                const cleaned = sanitizeCode(rawCode);
                try {
                  rendered = await mermaid.render('luna-pool-svg-fb-' + reqId, cleaned);
                } catch (secondErr) {
                  throw secondErr || firstErr;
                }
              }

              if (!rendered || !rendered.svg) {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              stage.innerHTML = rendered.svg;
              const svg = stage.querySelector('svg');
              if (!svg) {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              svg.removeAttribute('style');
              let naturalW = 600;
              let naturalH = 360;
              const vb = svg.viewBox && svg.viewBox.baseVal;
              if (vb && vb.width > 0 && vb.height > 0) {
                naturalW = vb.width;
                naturalH = vb.height;
              } else {
                const box = svg.getBBox ? svg.getBBox() : { x: 0, y: 0, width: 600, height: 360 };
                naturalW = Math.max(120, box.width + 20);
                naturalH = Math.max(80, box.height + 20);
                svg.setAttribute('viewBox', (box.x - 10) + ' ' + (box.y - 10) + ' ' + naturalW + ' ' + naturalH);
              }
              svg.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
              svg.setAttribute('width', String(Math.ceil(naturalW)));
              svg.setAttribute('height', String(Math.ceil(naturalH)));

              const pad = 16;
              const outW = Math.ceil(naturalW + pad * 2);
              const outH = Math.ceil(naturalH + pad * 2);
              const scale = Math.min(3, Math.max(1.5, Math.floor(2400 / Math.max(outW, outH)) || 2));
              const serializer = new XMLSerializer();
              const svgStr = serializer.serializeToString(svg);
              stage.innerHTML = '';

              const img = new Image();
              img.onload = function() {
                try {
                  const canvas = document.createElement('canvas');
                  canvas.width = Math.ceil(outW * scale);
                  canvas.height = Math.ceil(outH * scale);
                  const ctx = canvas.getContext('2d');
                  ctx.fillStyle = bg;
                  ctx.fillRect(0, 0, canvas.width, canvas.height);
                  ctx.scale(scale, scale);
                  ctx.drawImage(img, pad, pad, naturalW, naturalH);
                  const dataUrl = canvas.toDataURL('image/png');
                  post({ type: 'poolDone', id: reqId, width: naturalW, height: naturalH, dataUrl: dataUrl });
                } catch (e) {
                  post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                }
              };
              img.onerror = function() {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
              };
              img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
            } catch (err) {
              stage.innerHTML = '';
              post({ type: 'poolError', id: reqId, reason: formatFriendlyError(err) });
            }
          };

          post({ type: 'poolHostReady' });
        })();
        </script>
        </body>
        </html>
        """
    }
}

// MARK: - 5. 跨平台 Mermaid 专属 WKWebView（注入离线 UserScript + 双向通信）

private final class LunaMermaidWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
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
            guard let self else { return }
            switch type {
            case "ready":
                self.recoveryAttempts = 0
                self.onReady(CGFloat(height), isLarge, isWide)
            case "zoom":
                if let scale, let ctrl = self.controller {
                    let next = CGFloat(scale)
                    if abs(ctrl.relativeZoom - next) > 0.01 {
                        ctrl.relativeZoom = next
                    }
                }
            case "export":
                if let dataUrl,
                   let comma = dataUrl.firstIndex(of: ",") {
                    let b64 = String(dataUrl[dataUrl.index(after: comma)...])
                    let data = Data(base64Encoded: b64)
                    self.controller?.exportCompletion?(data)
                } else {
                    self.controller?.exportCompletion?(nil)
                }
            case "exportFallback":
                self.controller?.exportCompletion?(nil)
            case "error":
                self.onError(reason)
            default:
                break
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor [weak self] in self?.onError(nil) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.recoveryAttempts < 2, !self.lastHTML.isEmpty {
                self.recoveryAttempts += 1
                webView.loadHTMLString(self.lastHTML, baseURL: nil)
            } else {
                self.onError(nil)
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
private struct LunaMermaidWebView: UIViewRepresentable {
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
private final class LunaMacMermaidWKWebView: WKWebView {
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

private struct LunaMermaidWebView: NSViewRepresentable {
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
