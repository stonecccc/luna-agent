import SwiftUI
import Observation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - 共享全屏入口胶囊按钮

struct LunaFullScreenPillButton: View {
    let accessibilityLabel: String
    let action: () -> Void
    var body: some View {
        Button {
            LunaHaptics.light(); action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .semibold))
                Text("全屏").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(LunaColors.accent)
            .padding(.horizontal, 9).padding(.vertical, 4.5)
            .background(LunaColors.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - iOS 屏幕方向管理器

#if os(iOS)
final class LunaAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.orientationLock }
}

@MainActor
@Observable
final class LunaOrientationManager {
    static let shared = LunaOrientationManager()
    var isLandscape = false
    private var restoreTask: Task<Void, Never>?

    func syncCurrentOrientation() {
        if let scene = activeWindowScene { isLandscape = scene.interfaceOrientation.isLandscape }
    }
    func toggleLandscape() { setLandscape(!isLandscape) }

    func setLandscape(_ landscape: Bool) {
        restoreTask?.cancel(); isLandscape = landscape
        LunaAppDelegate.orientationLock = landscape ? .landscape : .portrait
        applyGeometryUpdate(landscape ? .landscapeRight : .portrait)
    }

    func restorePortraitAndUnlock() {
        restoreTask?.cancel()
        let wasLandscape = isLandscape || (activeWindowScene?.interfaceOrientation.isLandscape == true)
        isLandscape = false
        guard wasLandscape else { LunaAppDelegate.orientationLock = .allButUpsideDown; notifySupportedOrientationsChanged(); return }
        LunaAppDelegate.orientationLock = .portrait
        applyGeometryUpdate(.portrait)
        restoreTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            LunaAppDelegate.orientationLock = .allButUpsideDown
            notifySupportedOrientationsChanged()
        }
    }

    private var activeWindowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private func applyGeometryUpdate(_ orientations: UIInterfaceOrientationMask) {
        notifySupportedOrientationsChanged()
        activeWindowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
    }

    private func notifySupportedOrientationsChanged() {
        for window in activeWindowScene?.windows ?? [] {
            var vc = window.rootViewController
            while let cur = vc { cur.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = cur.presentedViewController }
        }
    }
}
#endif

// MARK: - 全局全屏可视化内容模型与协调器

public enum LunaFullScreenVisualItem: Identifiable {
    case chart(id: String, spec: LunaChartSpec)
    case htmlView(id: String, html: String, title: String)
    case mermaid(id: String, code: String)
    case table(id: String, headers: [String], alignments: [LunaTableAlignment], rows: [[String]])

    public var id: String {
        switch self {
        case .chart(let id, _), .htmlView(let id, _, _), .mermaid(let id, _), .table(let id, _, _, _): return id
        }
    }
    var title: String {
        switch self {
        case .chart(_, let spec): let t = spec.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""; return t.isEmpty ? "数据图表" : t
        case .htmlView(_, _, let title): return title.isEmpty ? "图表视图" : title
        case .mermaid: return "流程图"
        case .table(_, let h, _, let r): return "数据表格 · \(r.count)行×\(h.count)列"
        }
    }
}

@MainActor
@Observable
public final class LunaVisualFullScreenPresenter {
    public static let shared = LunaVisualFullScreenPresenter()
    public var activeItem: LunaFullScreenVisualItem? = nil

    public func present(_ item: LunaFullScreenVisualItem) {
        #if os(macOS)
        LunaMacVisualWindowManager.shared.present(item)
        #else
        activeItem = item
        #endif
    }

    public func dismiss() {
        #if os(iOS)
        LunaOrientationManager.shared.restorePortraitAndUnlock()
        #endif
        activeItem = nil
    }
}

#if os(macOS)
@MainActor
final class LunaMacVisualWindowManager: NSObject, NSWindowDelegate {
    static let shared = LunaMacVisualWindowManager()
    private var window: NSWindow?

    func present(_ item: LunaFullScreenVisualItem) {
        let hosting = NSHostingController(rootView: LunaVisualFullScreenView(
            item: item, onClose: { [weak self] in self?.closeWindow() }, onToggleMacFullScreen: { [weak self] in self?.window?.toggleFullScreen(nil) }
        ))
        if let existing = window {
            existing.title = item.title; existing.contentViewController = hosting
            existing.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return
        }
        let sf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: min(max(sf.width * 0.82, 920), 1440), height: min(max(sf.height * 0.82, 620), 960)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        win.title = item.title; win.titleVisibility = .hidden; win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false; win.collectionBehavior = [.fullScreenPrimary]; win.minSize = NSSize(width: 720, height: 500)
        win.contentViewController = hosting; win.delegate = self; win.center(); win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true); self.window = win
    }

    func closeWindow() {
        guard let win = window else { return }
        if win.styleMask.contains(.fullScreen) { win.toggleFullScreen(nil) }
        win.close()
    }
    func windowWillClose(_ notification: Notification) { window = nil }
}
#endif

// MARK: - 统一全屏可视化查看器

struct LunaVisualFullScreenView: View {
    let item: LunaFullScreenVisualItem
    let onClose: () -> Void
    var onToggleMacFullScreen: (() -> Void)? = nil

    @State private var zoomScale: CGFloat = 1.0
    @State private var requestedZoomTarget: CGFloat? = nil
    @State private var copiedCodeId: Int? = nil
    #if os(iOS)
    private var orientationManager = LunaOrientationManager.shared
    #endif

    private var supportsScaleControls: Bool { switch item { case .chart, .table: return true; default: return false } }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(LunaColors.separator)
            contentArea.frame(maxWidth: .infinity, maxHeight: .infinity).background(LunaColors.background)
        }
        .background(LunaColors.background.ignoresSafeArea())
        #if os(iOS)
        .onAppear { orientationManager.syncCurrentOrientation() }
        .onDisappear { orientationManager.restorePortraitAndUnlock() }
        #endif
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(item.title).font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
            Spacer(minLength: 8)
            if supportsScaleControls && abs(zoomScale - 1.0) > 0.05 {
                Button { requestedZoomTarget = 1.0 } label: {
                    Text("\(Int((zoomScale * 100).rounded()))% 重置").font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 9).padding(.vertical, 5)
                        .background(LunaColors.surfaceElevated, in: Capsule())
                }.buttonStyle(.plain)
            }
            #if os(iOS)
            Button { LunaHaptics.selection(); orientationManager.toggleLandscape() } label: {
                Label(orientationManager.isLandscape ? "竖屏" : "横屏", systemImage: orientationManager.isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6.5).background(LunaColors.accent, in: Capsule())
            }.buttonStyle(.plain).accessibilityLabel(orientationManager.isLandscape ? "切换为竖屏" : "切换为横屏")
            #elseif os(macOS)
            if supportsScaleControls {
                HStack(spacing: 4) {
                    Button { requestedZoomTarget = max(0.85, zoomScale - 0.25) } label: {
                        Image(systemName: "minus.magnifyingglass").font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28)
                    }.buttonStyle(.plain).help("缩小")
                    Button { requestedZoomTarget = min(3.5, zoomScale + 0.25) } label: {
                        Image(systemName: "plus.magnifyingglass").font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28)
                    }.buttonStyle(.plain).help("放大")
                }.foregroundStyle(LunaColors.primaryText).padding(.horizontal, 4).background(LunaColors.surfaceElevated, in: Capsule())
            }
            if let onToggleMacFullScreen {
                Button(action: onToggleMacFullScreen) {
                    Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 6).background(LunaColors.accent, in: Capsule())
                }.buttonStyle(.plain)
            }
            #endif
            Button {
                LunaHaptics.light()
                #if os(iOS)
                orientationManager.restorePortraitAndUnlock()
                #endif
                onClose()
            } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(LunaColors.primaryText)
                    .frame(width: 32, height: 32).background(LunaColors.surfaceElevated, in: Circle())
            }.buttonStyle(.plain).keyboardShortcut(.escape, modifiers: []).accessibilityLabel("关闭全屏")
        }
        .padding(.horizontal, 16)
        #if os(macOS)
        .padding(.leading, 68)
        #endif
        .padding(.vertical, 10).background(LunaColors.surfacePrimary)
    }

    @ViewBuilder
    private var contentArea: some View {
        switch item {
        case .chart(_, let spec):
            GeometryReader { geo in
                let count = spec.data?.count ?? 0
                let baseW = max(geo.size.width - 24, CGFloat(count > 8 ? count * 62 : 0))
                let baseH = max(geo.size.height - 32, 320)
                LunaNativeZoomScrollContainer(zoomScale: $zoomScale, requestedZoomTarget: $requestedZoomTarget) {
                    LunaNativeChartCard(spec: spec, isFullScreen: true)
                        .frame(width: baseW, alignment: .topLeading)
                        .frame(minHeight: baseH, alignment: .topLeading)
                        .padding(12)
                }
            }
        case .htmlView(_, let html, let title):
            LunaHTMLChartCardView(html: html, title: title, blockId: 0, copiedCodeId: $copiedCodeId, onCopy: copyText, isFullScreen: true)
        case .mermaid(_, let code):
            LunaMermaidCardView(code: code, blockId: 0, copiedCodeId: $copiedCodeId, onCopy: copyText, isFullScreen: true)
        case .table(_, let headers, let alignments, let rows):
            LunaNativeZoomScrollContainer(zoomScale: $zoomScale, requestedZoomTarget: $requestedZoomTarget) {
                LunaMarkdownTableView(headers: headers, alignments: alignments, rows: rows, isUser: false, isFullScreen: true)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(12)
            }
        }
    }

    private func copyText(_ value: String) { UIPasteboard.general.string = value }
}

// MARK: - 原生缩放滚动容器（iOS UIScrollView / macOS NSScrollView，彻底消除缩放与滚动手势冲突）

#if os(iOS)
private struct LunaNativeZoomScrollContainer<Content: View>: UIViewRepresentable {
    @Binding var zoomScale: CGFloat
    @Binding var requestedZoomTarget: CGFloat?
    let content: Content

    init(zoomScale: Binding<CGFloat>, requestedZoomTarget: Binding<CGFloat?>, @ViewBuilder content: () -> Content) {
        self._zoomScale = zoomScale
        self._requestedZoomTarget = requestedZoomTarget
        self.content = content()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 0.85
        scrollView.maximumZoomScale = 3.5
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.showsHorizontalScrollIndicator = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.decelerationRate = .normal
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear

        let hosting = UIHostingController(rootView: content)
        hosting.view.backgroundColor = .clear
        hosting.safeAreaRegions = []
        scrollView.addSubview(hosting.view)
        context.coordinator.hostingController = hosting
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        guard let hosting = context.coordinator.hostingController else { return }
        hosting.rootView = content

        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return }

        let savedScale = scrollView.zoomScale
        let fitting = hosting.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        let targetW = max(fitting.width, boundsSize.width)
        let targetH = max(fitting.height, boundsSize.height)
        let currentBase = context.coordinator.lastBaseSize
        if abs(currentBase.width - targetW) > 1 || abs(currentBase.height - targetH) > 1 {
            context.coordinator.lastBaseSize = CGSize(width: targetW, height: targetH)
            if abs(savedScale - 1.0) > 0.001 {
                scrollView.zoomScale = 1.0
            }
            hosting.view.frame = CGRect(origin: .zero, size: CGSize(width: targetW, height: targetH))
            scrollView.contentSize = CGSize(width: targetW, height: targetH)
            if abs(savedScale - 1.0) > 0.001 {
                scrollView.zoomScale = savedScale
            }
            context.coordinator.centerContentIfNeeded(in: scrollView)
        }

        if let target = requestedZoomTarget {
            let clamped = min(max(target, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
            DispatchQueue.main.async { self.requestedZoomTarget = nil }
            scrollView.setZoomScale(clamped, animated: true)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: LunaNativeZoomScrollContainer
        var hostingController: UIHostingController<Content>?
        weak var scrollView: UIScrollView?
        var lastBaseSize: CGSize = .zero

        init(parent: LunaNativeZoomScrollContainer) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerContentIfNeeded(in: scrollView)
            let scale = scrollView.zoomScale
            if abs(parent.zoomScale - scale) > 0.01 {
                DispatchQueue.main.async { self.parent.zoomScale = scale }
            }
        }

        func centerContentIfNeeded(in scrollView: UIScrollView) {
            let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
            let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
            scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.08 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let targetScale: CGFloat = 2.0
                let point = gesture.location(in: hostingController?.view)
                let size = CGSize(width: scrollView.bounds.width / targetScale, height: scrollView.bounds.height / targetScale)
                let origin = CGPoint(x: point.x - size.width * 0.5, y: point.y - size.height * 0.5)
                scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }
    }
}
#elseif os(macOS)
private final class LunaFlippedZoomDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private struct LunaNativeZoomScrollContainer<Content: View>: NSViewRepresentable {
    @Binding var zoomScale: CGFloat
    @Binding var requestedZoomTarget: CGFloat?
    let content: Content

    init(zoomScale: Binding<CGFloat>, requestedZoomTarget: Binding<CGFloat?>, @ViewBuilder content: () -> Content) {
        self._zoomScale = zoomScale
        self._requestedZoomTarget = requestedZoomTarget
        self.content = content()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.85
        scrollView.maxMagnification = 3.5
        scrollView.magnification = 1.0
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let docView = LunaFlippedZoomDocumentView()
        let hosting = NSHostingView(rootView: content)
        docView.addSubview(hosting)
        scrollView.documentView = docView

        context.coordinator.hostingView = hosting
        context.coordinator.documentView = docView
        context.coordinator.observe(scrollView: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let hosting = context.coordinator.hostingView, let docView = context.coordinator.documentView else { return }
        hosting.rootView = content

        let fitting = hosting.fittingSize
        let visible = scrollView.contentSize
        let targetSize = NSSize(width: max(fitting.width, visible.width), height: max(fitting.height, visible.height))
        if abs(docView.frame.width - targetSize.width) > 1 || abs(docView.frame.height - targetSize.height) > 1 {
            docView.frame = NSRect(origin: .zero, size: targetSize)
            hosting.frame = NSRect(origin: .zero, size: targetSize)
        }

        if let target = requestedZoomTarget {
            let clamped = min(max(target, scrollView.minMagnification), scrollView.maxMagnification)
            DispatchQueue.main.async { self.requestedZoomTarget = nil }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                scrollView.animator().magnification = clamped
            }
            DispatchQueue.main.async { self.zoomScale = clamped }
        }
    }

    final class Coordinator: NSObject {
        var parent: LunaNativeZoomScrollContainer
        var hostingView: NSHostingView<Content>?
        var documentView: LunaFlippedZoomDocumentView?
        private var observers: [NSObjectProtocol] = []

        init(parent: LunaNativeZoomScrollContainer) { self.parent = parent }

        func observe(scrollView: NSScrollView) {
            let names: [Notification.Name] = [NSScrollView.willStartLiveMagnifyNotification, NSScrollView.didEndLiveMagnifyNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: scrollView, queue: .main) { [weak self, weak scrollView] _ in
                    guard let self, let sv = scrollView else { return }
                    let scale = sv.magnification
                    if abs(self.parent.zoomScale - scale) > 0.01 {
                        self.parent.zoomScale = scale
                    }
                }
            }
        }

        deinit {
            for obs in observers { NotificationCenter.default.removeObserver(obs) }
        }
    }
}
#endif
