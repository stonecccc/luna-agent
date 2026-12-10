import SwiftUI

// MARK: - 1. 统一复制按钮（内置剪贴板 + 轻触反馈 + 1.5 秒「已复制」状态自动回弹）

struct LunaCopyActionButton: View {
    let title: String
    let copiedTitle: String
    let icon: String
    let tint: Color
    let background: Color?
    let strokeColor: Color?
    let font: Font
    let payload: () -> String
    var onCopied: (() -> Void)? = nil

    @State private var didCopy = false
    @State private var resetTask: Task<Void, Never>? = nil

    init(
        _ title: String = "复制",
        copiedTitle: String = "已复制",
        icon: String = "doc.on.doc",
        tint: Color = LunaColors.accent,
        background: Color? = nil,
        strokeColor: Color? = nil,
        font: Font = .caption.weight(.semibold),
        payload: @escaping () -> String,
        onCopied: (() -> Void)? = nil
    ) {
        self.title = title
        self.copiedTitle = copiedTitle
        self.icon = icon
        self.tint = tint
        self.background = background
        self.strokeColor = strokeColor
        self.font = font
        self.payload = payload
        self.onCopied = onCopied
    }

    var body: some View {
        Button {
            LunaClipboard.copy(payload())
            LunaHaptics.light()
            didCopy = true
            onCopied?()
            resetTask?.cancel()
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                didCopy = false
            }
        } label: {
            let label = Label(didCopy ? copiedTitle : title, systemImage: didCopy ? "checkmark" : icon)
                .font(font)
                .foregroundStyle(didCopy ? LunaColors.success : tint)
            if let background {
                label
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(background, in: Capsule())
                    .overlay {
                        if let strokeColor {
                            Capsule().strokeBorder(strokeColor, lineWidth: 0.5)
                        }
                    }
            } else {
                label
            }
        }
        .buttonStyle(.plain)
        .onDisappear { resetTask?.cancel() }
    }
}

// MARK: - 2. 统一原生媒体缩放容器（复用 UIScrollView / NSScrollView，取代手写捏合缩放手势）

#if canImport(UIKit)
import UIKit

struct LunaZoomableMediaContainer<Content: View>: UIViewRepresentable {
    let minZoomScale: CGFloat
    let maxZoomScale: CGFloat
    let resetToken: AnyHashable
    let content: Content

    init(
        minZoomScale: CGFloat = 1.0,
        maxZoomScale: CGFloat = 4.0,
        resetToken: AnyHashable = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.minZoomScale = minZoomScale
        self.maxZoomScale = maxZoomScale
        self.resetToken = resetToken
        self.content = content()
    }

    func makeCoordinator() -> Coordinator { Coordinator(lastResetToken: resetToken) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = minZoomScale
        scroll.maximumZoomScale = maxZoomScale
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear

        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            host.view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            host.view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.hostingController = host

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        scroll.minimumZoomScale = minZoomScale
        scroll.maximumZoomScale = maxZoomScale
        context.coordinator.hostingController?.rootView = content
        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            if abs(scroll.zoomScale - minZoomScale) > 0.01 {
                scroll.setZoomScale(minZoomScale, animated: false)
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var hostingController: UIHostingController<Content>?
        var lastResetToken: AnyHashable

        init(lastResetToken: AnyHashable) {
            self.lastResetToken = lastResetToken
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > scroll.minimumZoomScale + 0.1 {
                scroll.setZoomScale(scroll.minimumZoomScale, animated: true)
            } else {
                let targetScale = min(2.2, scroll.maximumZoomScale)
                let point = gesture.location(in: hostingController?.view)
                let size = CGSize(
                    width: scroll.bounds.width / targetScale,
                    height: scroll.bounds.height / targetScale
                )
                let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
                scroll.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }
    }
}
#elseif canImport(AppKit)
import AppKit

struct LunaZoomableMediaContainer<Content: View>: NSViewRepresentable {
    let minZoomScale: CGFloat
    let maxZoomScale: CGFloat
    let resetToken: AnyHashable
    let content: Content

    init(
        minZoomScale: CGFloat = 1.0,
        maxZoomScale: CGFloat = 4.0,
        resetToken: AnyHashable = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.minZoomScale = minZoomScale
        self.maxZoomScale = maxZoomScale
        self.resetToken = resetToken
        self.content = content()
    }

    func makeCoordinator() -> Coordinator { Coordinator(lastResetToken: resetToken) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.allowsMagnification = true
        scroll.minMagnification = minZoomScale
        scroll.maxMagnification = maxZoomScale
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false

        let host = NSHostingView(rootView: content)
        host.autoresizingMask = [.width, .height]
        scroll.documentView = host

        let doubleClick = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        scroll.addGestureRecognizer(doubleClick)
        context.coordinator.scrollView = scroll
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        scroll.minMagnification = minZoomScale
        scroll.maxMagnification = maxZoomScale
        if let host = scroll.documentView as? NSHostingView<Content> {
            host.rootView = content
        }
        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            if abs(scroll.magnification - minZoomScale) > 0.01 {
                scroll.magnification = minZoomScale
            }
        }
    }

    final class Coordinator: NSObject {
        weak var scrollView: NSScrollView?
        var lastResetToken: AnyHashable

        init(lastResetToken: AnyHashable) {
            self.lastResetToken = lastResetToken
        }

        @objc func handleDoubleClick(_ gesture: NSClickGestureRecognizer) {
            guard let scroll = scrollView else { return }
            let nextMag: CGFloat = scroll.magnification > scroll.minMagnification + 0.1
                ? scroll.minMagnification
                : min(2.2, scroll.maxMagnification)
            let point = gesture.location(in: scroll.documentView)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                scroll.animator().setMagnification(nextMag, centeredAt: point)
            }
        }
    }
}
#endif
