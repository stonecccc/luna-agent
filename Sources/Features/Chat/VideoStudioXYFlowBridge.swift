import AVFoundation
import AVKit
import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif
#if canImport(Photos)
import Photos
#endif

// MARK: - 1. React Flow (xyflow) 节点拓扑生成器（同一份黑板真值驱动）

public enum LunaVideoXYFlowGraphBuilder {
    public static func buildPayload(
        project: LunaVideoProjectSnapshot,
        thumbsByRef: [String: String],
        isDark: Bool,
        showMiniMap: Bool
    ) -> [String: Any] {
        var nodes: [[String: Any]] = []
        var edges: [[String: Any]] = []

        let shotDialoguesCount = project.segments.reduce(0) { acc, seg in
            acc + seg.shots.filter { ($0.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }.count
        }
        let isScriptStage = project.currentStageId == "script" || (project.castOptions.isEmpty && project.segments.isEmpty)
        let hasScriptCol = !project.scripts.isEmpty || shotDialoguesCount > 0 || isScriptStage

        var primaryScriptNodeId: String? = nil
        if hasScriptCol {
            if !project.scripts.isEmpty {
                for (idx, script) in project.scripts.prefix(3).enumerated() {
                    let nid = "script-\(script.id)"
                    if primaryScriptNodeId == nil { primaryScriptNodeId = nid }
                    let data: [String: Any] = [
                        "scriptId": script.id,
                        "title": script.title,
                        "summary": script.displaySummary,
                        "scriptCount": project.scripts.count,
                        "dialogueCount": shotDialoguesCount,
                        "isPlaceholder": false
                    ]
                    nodes.append([
                        "id": nid,
                        "type": "script",
                        "position": ["x": 40, "y": 40 + idx * 230],
                        "data": data
                    ])
                }
            } else {
                let nid = "script-placeholder"
                primaryScriptNodeId = nid
                let firstDialogue = project.segments.flatMap(\.shots).compactMap(\.dialogue)
                    .map { LunaVideoScriptItem.stripMarkdownForSummary($0) }
                    .first { !$0.isEmpty }
                let data: [String: Any] = [
                    "scriptId": "",
                    "title": shotDialoguesCount > 0 ? "项目分镜台词" : "等待生成文案",
                    "summary": firstDialogue ?? "点此查看或发送文案要求，确认后自动进入定妆与分镜。",
                    "scriptCount": 0,
                    "dialogueCount": shotDialoguesCount,
                    "isPlaceholder": shotDialoguesCount == 0
                ]
                nodes.append([
                    "id": nid,
                    "type": "script",
                    "position": ["x": 40, "y": 40],
                    "data": data
                ])
            }
        }

        let castBaseX = hasScriptCol ? 310 : 40
        let hasCast = !project.castOptions.isEmpty
        var castNodeIds: [String] = []
        if hasCast {
            for (idx, opt) in project.castOptions.enumerated() {
                let nid = "cast-\(opt.id)"
                castNodeIds.append(nid)
                var data: [String: Any] = [
                    "castId": opt.id,
                    "label": opt.label,
                    "selected": opt.selected
                ]
                if let ref = opt.effectiveMediaRef, let thumb = thumbsByRef[ref] {
                    data["thumb"] = thumb
                }
                nodes.append([
                    "id": nid,
                    "type": "cast",
                    "position": ["x": castBaseX, "y": 40 + idx * 240],
                    "data": data
                ])
                if let scriptSource = primaryScriptNodeId {
                    edges.append([
                        "id": "e-\(scriptSource)-\(nid)",
                        "source": scriptSource,
                        "target": nid,
                        "type": "smoothstep",
                        "animated": false
                    ])
                }
            }
        }

        let segBaseX = hasCast ? (castBaseX + 240) : (hasScriptCol ? 310 : 40)
        let shotBaseX = segBaseX + 260
        let finalBaseX = shotBaseX + 320

        var cursorY = 40
        let selectedCastId = project.castOptions.first(where: \.selected).map { "cast-\($0.id)" } ?? castNodeIds.first

        for seg in project.segments {
            let segNodeId = "seg-\(seg.id)"
            let shotCount = max(1, seg.shots.count)
            let blockHeight = max(250, shotCount * 245)
            let segY = cursorY + (blockHeight - 130) / 2

            var segData: [String: Any] = [
                "segmentId": seg.id,
                "displayName": seg.displayName,
                "shotCount": seg.shots.count
            ]
            if let bgm = seg.bgmStyle ?? project.bgm?.label, !bgm.isEmpty {
                segData["bgmLabel"] = bgm
            }
            nodes.append([
                "id": segNodeId,
                "type": "segment",
                "position": ["x": segBaseX, "y": segY],
                "data": segData
            ])

            if let castSource = selectedCastId {
                edges.append([
                    "id": "e-\(castSource)-\(segNodeId)",
                    "source": castSource,
                    "target": segNodeId,
                    "type": "smoothstep",
                    "animated": false
                ])
            } else if let scriptSource = primaryScriptNodeId {
                edges.append([
                    "id": "e-\(scriptSource)-\(segNodeId)",
                    "source": scriptSource,
                    "target": segNodeId,
                    "type": "smoothstep",
                    "animated": false
                ])
            }

            let finalNodeId = "final-\(seg.id)"
            var firstShotCoverThumb: String? = nil

            for (sIdx, shot) in seg.shots.enumerated() {
                let shotNodeId = "shot-\(seg.id)-\(shot.id)"
                let shotY = cursorY + sIdx * 245
                var shotData: [String: Any] = [
                    "shotId": shot.id,
                    "displayName": shot.displayName,
                    "isRevised": shot.isRevised,
                    "isApproved": shot.isApproved,
                    "isStale": shot.isStale
                ]
                if let badge = shot.effectiveStaleBadge {
                    shotData["staleBadge"] = badge
                }
                if let sRef = shot.effectiveStartFrame {
                    shotData["startRef"] = sRef
                    if let t = thumbsByRef[sRef] {
                        shotData["startThumb"] = t
                        if firstShotCoverThumb == nil { firstShotCoverThumb = t }
                    }
                }
                if let eRef = shot.effectiveEndFrame {
                    shotData["endRef"] = eRef
                    if let t = thumbsByRef[eRef] {
                        shotData["endThumb"] = t
                    }
                }
                if let cRef = shot.effectiveClip {
                    shotData["clipRef"] = cRef
                }
                nodes.append([
                    "id": shotNodeId,
                    "type": "shot",
                    "position": ["x": shotBaseX, "y": shotY],
                    "data": shotData
                ])
                edges.append([
                    "id": "e-\(segNodeId)-\(shotNodeId)",
                    "source": segNodeId,
                    "target": shotNodeId,
                    "type": "smoothstep"
                ])
                edges.append([
                    "id": "e-\(shotNodeId)-\(finalNodeId)",
                    "source": shotNodeId,
                    "target": finalNodeId,
                    "type": "smoothstep",
                    "animated": seg.effectiveFinalVideo == nil
                ])
            }

            var finalData: [String: Any] = [
                "segmentId": seg.id,
                "displayName": seg.displayName
            ]
            if let vRef = seg.effectiveFinalVideo {
                finalData["videoRef"] = vRef
            }
            if let cover = firstShotCoverThumb {
                finalData["coverThumb"] = cover
            }
            nodes.append([
                "id": finalNodeId,
                "type": "final",
                "position": ["x": finalBaseX, "y": max(cursorY, segY - 70)],
                "data": finalData
            ])

            cursorY += blockHeight + 48
        }

        return [
            "nodes": nodes,
            "edges": edges,
            "theme": isDark ? "dark" : "light",
            "showMiniMap": showMiniMap
        ]
    }
}

// MARK: - 2. 轻量缩略图降采样 Data URI 加载器（零跨域、低内存）

private actor LunaXYFlowThumbLoader {
    static let shared = LunaXYFlowThumbLoader()
    private var dataUriCache: [String: String] = [:]

    func loadThumbs(projectId: String, refs: [String], baseURL: String, token: String, forceRefresh: Bool = false) async -> [String: String] {
        var result: [String: String] = [:]
        var missing: [(ref: String, url: URL)] = []
        for ref in Array(Set(refs)).prefix(36) {
            let key = "\(projectId)|\(ref)"
            if !forceRefresh, let hit = dataUriCache[key] {
                result[ref] = hit
            } else if let url = resolveURL(baseURL: baseURL, projectId: projectId, rawRef: ref) {
                missing.append((ref, url))
            }
        }
        guard !missing.isEmpty else { return result }

        let fetched: [(String, String)] = await withTaskGroup(of: (String, String)?.self) { group in
            var nextIdx = 0
            let maxConcurrent = 4
            func enqueue() {
                guard nextIdx < missing.count else { return }
                let item = missing[nextIdx]
                nextIdx += 1
                group.addTask(priority: .utility) {
                    let safeToken = LunaMediaCacheService.isSameOrigin(url: item.url, gatewayBaseURL: baseURL) ? token : ""
                    guard let res = try? await LunaMediaCacheService.shared.fetchThumbnailData(
                        urlOrPath: item.url.absoluteString,
                        thumbUrl: nil,
                        filename: (item.ref as NSString).lastPathComponent,
                        baseURL: baseURL,
                        token: safeToken,
                        width: 320,
                        forceRefresh: forceRefresh
                    ) else { return nil }
                    guard let jpegData = Self.downsampledJPEGDataStatic(from: res.data, maxWidth: 240) else { return nil }
                    return (item.ref, "data:image/jpeg;base64,\(jpegData.base64EncodedString())")
                }
            }
            for _ in 0..<min(maxConcurrent, missing.count) { enqueue() }
            var pairs: [(String, String)] = []
            while let pair = await group.next() {
                if let pair { pairs.append(pair) }
                enqueue()
            }
            return pairs
        }

        if dataUriCache.count > 80 { dataUriCache.removeAll(keepingCapacity: true) }
        for (ref, uri) in fetched {
            dataUriCache["\(projectId)|\(ref)"] = uri
            result[ref] = uri
        }
        return result
    }

    private func resolveURL(baseURL: String, projectId: String, rawRef: String) -> URL? {
        let trimmed = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") { return URL(string: trimmed) }
        let base = APIClient.trimBaseURL(baseURL)
        guard !base.isEmpty else { return nil }
        if trimmed.hasPrefix("/") { return URL(string: base + trimmed) }
        let encP = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId
        let encPath = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: "\(base)/api/video-studio/projects/\(encP)/media?path=\(encPath)")
    }

    private static func downsampledJPEGDataStatic(from data: Data, maxWidth: CGFloat) -> Data? {
        #if os(iOS)
        guard let img = LunaChatImageMemoryCache.downsampledThumbnail(from: data, maxPixelSize: maxWidth) else { return nil }
        return img.jpegData(compressionQuality: 0.72)
        #elseif os(macOS)
        guard let img = LunaChatImageMemoryCache.downsampledThumbnail(from: data, maxPixelSize: maxWidth),
              let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        #endif
    }
}

// MARK: - 3. 离线 xyflow WKWebView 容器（仅渲静态图与连线，交互全部回调原生）

enum LunaXYFlowCanvasEvent {
    case inspectScript(scriptId: String?, title: String)
    case inspectFrame(shotId: String, frameRole: String)
    case playVideo(mediaRef: String, title: String)
    case selectCast(castId: String, label: String)
}

struct LunaVideoXYFlowCanvasContainer: View {
    let project: LunaVideoProjectSnapshot
    let showMiniMap: Bool
    var refreshNonce: Int = 0
    let onEvent: (LunaXYFlowCanvasEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var thumbsByRef: [String: String] = [:]

    private var payloadJSON: String {
        let payload = LunaVideoXYFlowGraphBuilder.buildPayload(
            project: project,
            thumbsByRef: thumbsByRef,
            isDark: colorScheme == .dark,
            showMiniMap: showMiniMap
        )
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    private var mediaRefFingerprint: String {
        let refs = allMediaRefs
        let selectedCast = project.castOptions.first(where: \.selected)?.id ?? ""
        return "\(project.projectId)|\(refs.joined(separator: ","))|\(project.castOptions.count)|\(selectedCast)|\(project.updatedAt ?? "")|\(refreshNonce)"
    }

    private var allMediaRefs: [String] {
        var refs: [String] = []
        for opt in project.castOptions {
            if let r = opt.effectiveMediaRef { refs.append(r) }
        }
        for seg in project.segments {
            for shot in seg.shots {
                if let s = shot.effectiveStartFrame { refs.append(s) }
                if let e = shot.effectiveEndFrame { refs.append(e) }
            }
        }
        return refs
    }

    var body: some View {
        LunaXYFlowWebViewRepresentable(payloadJSON: payloadJSON, onEvent: onEvent)
            .task(id: mediaRefFingerprint) {
                let baseURL = LunaMausBotStore.shared.baseURL
                let token = LunaMausBotStore.shared.resolvedToken
                let loaded = await LunaXYFlowThumbLoader.shared.loadThumbs(
                    projectId: project.projectId,
                    refs: allMediaRefs,
                    baseURL: baseURL,
                    token: token,
                    forceRefresh: refreshNonce > 0
                )
                if !loaded.isEmpty {
                    thumbsByRef = loaded
                }
            }
    }
}

private final class LunaXYFlowWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onEvent: (LunaXYFlowCanvasEvent) -> Void
    var latestPayloadJSON: String = "{}"
    var isReady = false
    weak var webView: WKWebView?

    init(onEvent: @escaping (LunaXYFlowCanvasEvent) -> Void) {
        self.onEvent = onEvent
    }

    func pushGraphIfReady() {
        guard isReady, let webView else { return }
        let js = "window.lunaUpdateGraph && window.lunaUpdateGraph(\(latestPayloadJSON));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            pushGraphIfReady()
        case "inspectScript":
            let sid = (dict["scriptId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let title = (dict["title"] as? String) ?? "项目文案"
            Task { @MainActor in self.onEvent(.inspectScript(scriptId: sid, title: title)) }
        case "inspectFrame":
            if let shotId = dict["shotId"] as? String, let role = dict["frameRole"] as? String {
                Task { @MainActor in self.onEvent(.inspectFrame(shotId: shotId, frameRole: role)) }
            }
        case "playVideo":
            if let ref = dict["mediaRef"] as? String {
                let title = (dict["title"] as? String) ?? "视频预览"
                Task { @MainActor in self.onEvent(.playVideo(mediaRef: ref, title: title)) }
            }
        case "selectCast":
            if let castId = dict["castId"] as? String {
                let label = (dict["label"] as? String) ?? "人物造型"
                Task { @MainActor in self.onEvent(.selectCast(castId: castId, label: label)) }
            }
        default:
            break
        }
    }
}

#if os(iOS)
private struct LunaXYFlowWebViewRepresentable: UIViewRepresentable {
    let payloadJSON: String
    let onEvent: (LunaXYFlowCanvasEvent) -> Void

    func makeCoordinator() -> LunaXYFlowWebCoordinator {
        LunaXYFlowWebCoordinator(onEvent: onEvent)
    }

    func makeUIView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "lunaVideoCanvas")
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = ucc
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.latestPayloadJSON = payloadJSON
        loadOfflineBundle(into: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
        if context.coordinator.latestPayloadJSON != payloadJSON {
            context.coordinator.latestPayloadJSON = payloadJSON
            context.coordinator.pushGraphIfReady()
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: LunaXYFlowWebCoordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "lunaVideoCanvas")
    }
}
#elseif os(macOS)
private struct LunaXYFlowWebViewRepresentable: NSViewRepresentable {
    let payloadJSON: String
    let onEvent: (LunaXYFlowCanvasEvent) -> Void

    func makeCoordinator() -> LunaXYFlowWebCoordinator {
        LunaXYFlowWebCoordinator(onEvent: onEvent)
    }

    func makeNSView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "lunaVideoCanvas")
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = ucc
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.latestPayloadJSON = payloadJSON
        loadOfflineBundle(into: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
        if context.coordinator.latestPayloadJSON != payloadJSON {
            context.coordinator.latestPayloadJSON = payloadJSON
            context.coordinator.pushGraphIfReady()
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: LunaXYFlowWebCoordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "lunaVideoCanvas")
    }
}
#endif

private func loadOfflineBundle(into webView: WKWebView) {
    if let url = Bundle.main.url(forResource: "luna-xyflow-canvas", withExtension: "html") {
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    } else {
        let fallback = "<html><body style='font-family:-apple-system;display:flex;align-items:center;justify-content:center;height:100vh;color:#888;'>画布资源加载中…</body></html>"
        webView.loadHTMLString(fallback, baseURL: nil)
    }
}

// MARK: - 4. 原生 AVPlayer 视频播放 Sheet（利用后端 HTTP Range + Bearer Token 鉴权，杜绝 WebView 播放爆内存）

struct LunaVideoStudioNativePlayerSheet: View {
    let projectId: String
    let mediaRef: String
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer? = nil
    @State private var errorMessage: String? = nil
    @State private var isSaving = false
    @State private var saveToast: String? = nil
    #if os(iOS)
    private var orientationManager = LunaOrientationManager.shared
    #endif

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else if let err = errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "video.slash")
                            .font(.system(size: 32))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("重新加载") {
                            setupPlayer()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(LunaColors.accent, in: Capsule())
                        .buttonStyle(.plain)
                    }
                } else {
                    ProgressView("正在缓冲视频…")
                        .tint(.white)
                        .foregroundStyle(.white)
                }

                if let toast = saveToast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.8), in: Capsule())
                            .padding(.bottom, 28)
                    }
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        Task { await saveVideo() }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.mini)
                        } else {
                            #if os(iOS)
                            Label("存相册", systemImage: "square.and.arrow.down")
                            #else
                            Label("保存", systemImage: "square.and.arrow.down")
                            #endif
                        }
                    }
                    .disabled(isSaving)
                }
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        LunaHaptics.selection()
                        orientationManager.toggleLandscape()
                    } label: {
                        Label(
                            orientationManager.isLandscape ? "竖屏" : "横屏",
                            systemImage: orientationManager.isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate"
                        )
                        .labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel(orientationManager.isLandscape ? "切换为竖屏播放" : "切换为横屏全屏播放")
                }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        player?.pause()
                        #if os(iOS)
                        orientationManager.restorePortraitAndUnlock()
                        #endif
                        dismiss()
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                #if os(iOS)
                orientationManager.syncCurrentOrientation()
                #endif
                setupPlayer()
            }
            .onDisappear {
                player?.pause()
                #if os(iOS)
                orientationManager.restorePortraitAndUnlock()
                #endif
            }
        }
    }

    private func setupPlayer() {
        errorMessage = nil
        guard let url = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: mediaRef) else {
            errorMessage = "视频地址暂时无法打开，请返回刷新项目后重试"
            return
        }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
        try? session.setActive(true)
        #endif
        let maus = LunaMausBotStore.shared
        let token = maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        var headers: [String: String] = [:]
        if !token.isEmpty, LunaMediaCacheService.isSameOrigin(url: url, gatewayBaseURL: maus.baseURL) {
            headers["Authorization"] = "Bearer \(token)"
        }
        let asset = AVURLAsset(url: url, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        self.player = p
        p.play()
    }

    private static let directDownloadSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: LunaDirectTLSURLSessionDelegate.shared, delegateQueue: nil)
    }()

    private func saveVideo() async {
        guard !isSaving else { return }
        guard let url = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: mediaRef) else {
            saveToast = "视频暂时没准备好，请稍后再试"
            return
        }
        isSaving = true
        defer { isSaving = false }
        let maus = LunaMausBotStore.shared
        let safeToken = LunaMediaCacheService.isSameOrigin(url: url, gatewayBaseURL: maus.baseURL) ? maus.resolvedToken : ""
        let req = APIClient.makeBearerRequest(url: url, method: "GET", token: safeToken, timeout: 90)
        do {
            let (tmpURL, resp) = try await Self.directDownloadSession.download(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                saveToast = "视频下载未成功，请检查网络后重试"
                return
            }
            let localMP4 = FileManager.default.temporaryDirectory.appendingPathComponent("luna-video-\(UUID().uuidString).mp4")
            try? FileManager.default.removeItem(at: localMP4)
            try FileManager.default.moveItem(at: tmpURL, to: localMP4)
            defer { try? FileManager.default.removeItem(at: localMP4) }

            #if os(iOS)
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                saveToast = "未获得相册权限，请在系统设置中开启"
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: localMP4)
            }
            LunaHaptics.success()
            saveToast = "已保存到系统相册"
            #elseif os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(title.isEmpty ? "video" : title).mp4"
            if panel.runModal() == .OK, let dest = panel.url {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: localMP4, to: dest)
                saveToast = "已保存到 \(dest.lastPathComponent)"
            }
            #endif
        } catch {
            saveToast = "保存失败，请稍后重试"
        }
    }
}
