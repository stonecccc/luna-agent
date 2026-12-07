import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Native Infinite Zoomable & Pannable Canvas Container (UIScrollView / NSScrollView)

struct LunaWhiteboardViewportSnapshot: Equatable {
    var zoomScale: CGFloat = 1.0
    var visibleWorldRect: CGRect = CGRect(x: -400, y: -300, width: 800, height: 600)
}

#if os(iOS)
struct LunaWhiteboardScrollCanvas<Content: View>: UIViewRepresentable {
    let surfaceSize: CGSize
    let fitTargetWorldRect: CGRect?
    let fitRequestToken: Int
    let isScrollDisabled: Bool
    let onViewportChanged: (LunaWhiteboardViewportSnapshot) -> Void
    let onTwoFingerTapUndo: () -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 0.25
        scrollView.maximumZoomScale = 2.0
        scrollView.bouncesZoom = true
        scrollView.bounces = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.decelerationRate = .normal
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never

        let host = UIHostingController(rootView: content())
        host.view.backgroundColor = .clear
        host.view.frame = CGRect(origin: .zero, size: surfaceSize)
        scrollView.addSubview(host.view)
        scrollView.contentSize = surfaceSize

        let twoFingerTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(twoFingerTap)

        context.coordinator.hostingController = host
        context.coordinator.scrollView = scrollView
        context.coordinator.lastFitToken = fitRequestToken

        let coordinator = context.coordinator
        let targetRect = fitTargetWorldRect
        Task { @MainActor in
            coordinator.fitToWorldRect(targetRect, animated: false)
        }
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        scrollView.isScrollEnabled = !isScrollDisabled
        if let host = context.coordinator.hostingController {
            host.rootView = content()
        }
        if context.coordinator.lastFitToken != fitRequestToken {
            context.coordinator.lastFitToken = fitRequestToken
            context.coordinator.fitToWorldRect(fitTargetWorldRect, animated: true)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: LunaWhiteboardScrollCanvas
        var hostingController: UIHostingController<Content>?
        weak var scrollView: UIScrollView?
        var lastFitToken: Int = 0
        private var lastReportedScale: CGFloat = 1.0

        init(parent: LunaWhiteboardScrollCanvas) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            reportViewport(from: scrollView)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            // Only notify SwiftUI when crossing meaningful zoom thresholds (dot grid 0.45 / semantic zoom 0.60)
            let s = scrollView.zoomScale
            let crossedDot = (lastReportedScale < 0.45) != (s < 0.45)
            let crossedSemantic = (lastReportedScale < 0.60) != (s < 0.60)
            if crossedDot || crossedSemantic || abs(s - lastReportedScale) > 0.12 {
                lastReportedScale = s
                reportViewport(from: scrollView)
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { reportViewport(from: scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            reportViewport(from: scrollView)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            reportViewport(from: scrollView)
        }

        @objc func handleTwoFingerTap() {
            parent.onTwoFingerTapUndo()
        }

        func fitToWorldRect(_ worldRect: CGRect?, animated: Bool) {
            guard let scrollView else { return }
            let viewport = scrollView.bounds.size
            guard viewport.width > 40, viewport.height > 40 else { return }

            let targetWorld = (worldRect ?? CGRect(x: -220, y: -160, width: 440, height: 320)).insetBy(dx: -72, dy: -96)
            let surfaceRect = LunaWhiteboardGeometry.surfaceRect(fromWorld: targetWorld)

            let scaleX = viewport.width / max(surfaceRect.width, 1)
            let scaleY = viewport.height / max(surfaceRect.height, 1)
            let idealScale = min(max(min(scaleX, scaleY), scrollView.minimumZoomScale), 1.05)

            let centerSurface = CGPoint(x: surfaceRect.midX, y: surfaceRect.midY)
            let maxOffsetX = max(0, parent.surfaceSize.width * idealScale - viewport.width)
            let maxOffsetY = max(0, parent.surfaceSize.height * idealScale - viewport.height)
            let targetOffset = CGPoint(
                x: min(max(centerSurface.x * idealScale - viewport.width / 2, 0), maxOffsetX),
                y: min(max(centerSurface.y * idealScale - viewport.height / 2, 0), maxOffsetY)
            )

            let apply = {
                scrollView.zoomScale = idealScale
                scrollView.contentOffset = targetOffset
            }
            if animated {
                UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                    apply()
                } completion: { [weak self] _ in
                    self?.reportViewport(from: scrollView)
                }
            } else {
                apply()
                reportViewport(from: scrollView)
            }
        }

        private func reportViewport(from scrollView: UIScrollView) {
            let scale = max(scrollView.zoomScale, 0.01)
            lastReportedScale = scale
            let visSurface = CGRect(
                x: scrollView.contentOffset.x / scale,
                y: scrollView.contentOffset.y / scale,
                width: scrollView.bounds.width / scale,
                height: scrollView.bounds.height / scale
            )
            let visWorld = CGRect(
                x: visSurface.origin.x - LunaWhiteboardGeometry.worldOrigin.x,
                y: visSurface.origin.y - LunaWhiteboardGeometry.worldOrigin.y,
                width: visSurface.width,
                height: visSurface.height
            )
            parent.onViewportChanged(LunaWhiteboardViewportSnapshot(zoomScale: scale, visibleWorldRect: visWorld))
        }
    }
}
#elseif os(macOS)
private final class LunaFlippedCanvasDocumentView: NSView {
    override var isFlipped: Bool { true }
}

struct LunaWhiteboardScrollCanvas<Content: View>: NSViewRepresentable {
    let surfaceSize: CGSize
    let fitTargetWorldRect: CGRect?
    let fitRequestToken: Int
    let isScrollDisabled: Bool
    let onViewportChanged: (LunaWhiteboardViewportSnapshot) -> Void
    let onTwoFingerTapUndo: () -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.25
        scrollView.maxMagnification = 2.0
        scrollView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true

        let docView = LunaFlippedCanvasDocumentView(frame: CGRect(origin: .zero, size: surfaceSize))
        let host = NSHostingView(rootView: content())
        host.frame = CGRect(origin: .zero, size: surfaceSize)
        host.autoresizingMask = []
        docView.addSubview(host)
        scrollView.documentView = docView

        context.coordinator.scrollView = scrollView
        context.coordinator.hostingView = host
        context.coordinator.lastFitToken = fitRequestToken

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.boundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.magnificationDidEnd(_:)),
            name: NSScrollView.didEndLiveMagnifyNotification,
            object: scrollView
        )

        let coordinator = context.coordinator
        let targetRect = fitTargetWorldRect
        Task { @MainActor in
            coordinator.fitToWorldRect(targetRect, animated: false)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.hostingView?.rootView = content()
        if context.coordinator.lastFitToken != fitRequestToken {
            context.coordinator.lastFitToken = fitRequestToken
            context.coordinator.fitToWorldRect(fitTargetWorldRect, animated: true)
        }
    }

    final class Coordinator: NSObject {
        var parent: LunaWhiteboardScrollCanvas
        weak var scrollView: NSScrollView?
        var hostingView: NSHostingView<Content>?
        var lastFitToken: Int = 0
        private var lastReportAt: Date = .distantPast

        init(parent: LunaWhiteboardScrollCanvas) {
            self.parent = parent
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func boundsDidChange(_ note: Notification) {
            let now = Date()
            guard now.timeIntervalSince(lastReportAt) > 0.15, let scrollView else { return }
            lastReportAt = now
            reportViewport(from: scrollView)
        }

        @objc func magnificationDidEnd(_ note: Notification) {
            guard let scrollView else { return }
            reportViewport(from: scrollView)
        }

        func fitToWorldRect(_ worldRect: CGRect?, animated: Bool) {
            guard let scrollView else { return }
            let viewport = scrollView.bounds.size
            guard viewport.width > 40, viewport.height > 40 else { return }

            let targetWorld = (worldRect ?? CGRect(x: -260, y: -180, width: 520, height: 360)).insetBy(dx: -84, dy: -96)
            let surfaceRect = LunaWhiteboardGeometry.surfaceRect(fromWorld: targetWorld)
            let scaleX = viewport.width / max(surfaceRect.width, 1)
            let scaleY = viewport.height / max(surfaceRect.height, 1)
            let idealScale = min(max(min(scaleX, scaleY), scrollView.minMagnification), 1.05)

            let centerSurface = CGPoint(x: surfaceRect.midX, y: surfaceRect.midY)
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.28
                    scrollView.animator().setMagnification(idealScale, centeredAt: centerSurface)
                } completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        if let sv = self?.scrollView { self?.reportViewport(from: sv) }
                    }
                }
            } else {
                scrollView.setMagnification(idealScale, centeredAt: centerSurface)
                reportViewport(from: scrollView)
            }
        }

        private func reportViewport(from scrollView: NSScrollView) {
            let scale = max(scrollView.magnification, 0.01)
            let visSurface = scrollView.documentVisibleRect
            let visWorld = CGRect(
                x: visSurface.origin.x - LunaWhiteboardGeometry.worldOrigin.x,
                y: visSurface.origin.y - LunaWhiteboardGeometry.worldOrigin.y,
                width: visSurface.width,
                height: visSurface.height
            )
            parent.onViewportChanged(LunaWhiteboardViewportSnapshot(zoomScale: scale, visibleWorldRect: visWorld))
        }
    }
}
#endif

// MARK: - Dot Grid Background & Bezier Edge Layer

struct LunaWhiteboardDotGrid: View {
    let zoomScale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dotAlpha: Double = {
            if zoomScale < 0.45 { return 0 }
            let t = min(max((zoomScale - 0.45) / 0.25, 0), 1)
            return t * (colorScheme == .dark ? 0.11 : 0.09)
        }()

        ZStack {
            Color.lunaDynamic(light: 0xF8F8FA, dark: 0x0B0B0D)
            if dotAlpha > 0.005 {
                Canvas { context, size in
                    let spacing: CGFloat = 28
                    let dotSize: CGFloat = 2.0
                    let fillColor: Color = colorScheme == .dark ? Color.white.opacity(dotAlpha) : Color.black.opacity(dotAlpha)
                    var x: CGFloat = spacing
                    while x < size.width {
                        var y: CGFloat = spacing
                        while y < size.height {
                            context.fill(Path(ellipseIn: CGRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize)), with: .color(fillColor))
                            y += spacing
                        }
                        x += spacing
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

struct LunaWhiteboardEdgesLayer: View {
    let nodes: [JSONCanvasNode]
    let edges: [JSONCanvasEdge]
    let draggingNodeId: String?
    let draggingOffset: CGSize
    let selectedNodeIds: Set<String>
    let onTapEdge: (JSONCanvasEdge) -> Void

    private func surfaceRect(for node: JSONCanvasNode) -> CGRect {
        var r = LunaWhiteboardGeometry.surfaceRect(fromWorld: node.rect)
        if node.id == draggingNodeId {
            r.origin.x += draggingOffset.width
            r.origin.y += draggingOffset.height
        }
        return r
    }

    var body: some View {
        let rectById = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, surfaceRect(for: $0)) })

        ZStack {
            Canvas { context, _ in
                for edge in edges {
                    guard let src = rectById[edge.fromNode], let dst = rectById[edge.toNode] else { continue }
                    let anchors = LunaWhiteboardGeometry.bestAnchors(from: src, to: dst)
                    let ctrl = LunaWhiteboardGeometry.bezierControlPoints(start: anchors.start, end: anchors.end, startSide: anchors.startSide, endSide: anchors.endSide)

                    var path = Path()
                    path.move(to: anchors.start)
                    path.addCurve(to: anchors.end, control1: ctrl.c1, control2: ctrl.c2)

                    let isHighlighted = selectedNodeIds.contains(edge.fromNode) && selectedNodeIds.contains(edge.toNode)
                    let strokeColor: Color = isHighlighted ? LunaColors.accent : LunaColors.secondaryText.opacity(0.62)
                    context.stroke(path, with: .color(strokeColor), style: StrokeStyle(lineWidth: isHighlighted ? 2.2 : 1.6, lineCap: .round, lineJoin: .round))

                    // Arrowhead at end
                    let angle = atan2(anchors.end.y - ctrl.c2.y, anchors.end.x - ctrl.c2.x)
                    let arrowLen: CGFloat = 9.5
                    let spread: CGFloat = .pi / 6.2
                    let p1 = CGPoint(x: anchors.end.x - arrowLen * cos(angle - spread), y: anchors.end.y - arrowLen * sin(angle - spread))
                    let p2 = CGPoint(x: anchors.end.x - arrowLen * cos(angle + spread), y: anchors.end.y - arrowLen * sin(angle + spread))
                    var arrow = Path()
                    arrow.move(to: p1)
                    arrow.addLine(to: anchors.end)
                    arrow.addLine(to: p2)
                    context.stroke(arrow, with: .color(strokeColor), style: StrokeStyle(lineWidth: isHighlighted ? 2.2 : 1.6, lineCap: .round, lineJoin: .round))
                }
            }
            .allowsHitTesting(false)

            // Interactive edge label pills (tap to edit or delete edge)
            ForEach(edges) { edge in
                if let src = rectById[edge.fromNode], let dst = rectById[edge.toNode] {
                    let anchors = LunaWhiteboardGeometry.bestAnchors(from: src, to: dst)
                    let mid = CGPoint(x: (anchors.start.x + anchors.end.x) / 2, y: (anchors.start.y + anchors.end.y) / 2)
                    Button {
                        onTapEdge(edge)
                    } label: {
                        if let label = edge.label, !label.isEmpty {
                            Text(label)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(LunaColors.glassSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        } else {
                            Circle()
                                .fill(LunaColors.glassSurface)
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                )
                                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        }
                    }
                    .buttonStyle(.plain)
                    .position(mid)
                }
            }
        }
    }
}
