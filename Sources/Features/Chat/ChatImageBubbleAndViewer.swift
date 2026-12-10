import AVFoundation
import ImageIO
#if canImport(PhotosUI)
import PhotosUI
#endif
import QuickLook
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import VisionKit
#endif
import UniformTypeIdentifiers


// MARK: - 4. 下行图片气泡与全屏缩放预览

struct LunaChatBubbleImagesView: View, Equatable {
    static func == (lhs: LunaChatBubbleImagesView, rhs: LunaChatBubbleImagesView) -> Bool {
        lhs.images == rhs.images
    }
    let images: [LunaChatAttachmentItem]
    @State private var activeIndex: Int? = nil
    @State private var fullImagesById: [String: UIImage] = [:]
    @State private var fallbackThumbsById: [String: UIImage] = [:]
    @State private var progressById: [String: Double] = [:]
    @State private var errorById: [String: String] = [:]
    @State private var saveToast: String? = nil

    private func resetFullScreen() {
        activeIndex = nil; progressById = [:]; errorById = [:]
    }

    private func resolvedImage(for item: LunaChatAttachmentItem) -> UIImage? {
        if let full = fullImagesById[item.id] { return full }
        if let cachedFull = LunaChatImageMemoryCache.shared.image(for: "full:\(item.cacheKey)") { return cachedFull }
        if let thumb = fallbackThumbsById[item.id] { return thumb }
        return LunaChatImageMemoryCache.shared.image(for: item.cacheKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(images.enumerated()), id: \.element.id) { idx, ref in
                LunaAuthenticatedImageTile(ref: ref) { thumb in
                    saveToast = nil
                    fallbackThumbsById[ref.id] = thumb
                    errorById[ref.id] = nil
                    activeIndex = idx
                    Task { await loadFullResolutionImage(for: ref, forceRedownload: false) }
                }
            }
        }
        .task(id: images.map(\.cacheKey).joined(separator: "|")) {
            if images.count > 1 {
                await LunaChatImagePrefetcher.shared.prefetch(items: images, maxConcurrent: 3)
            }
        }
        .fullScreenCover(isPresented: Binding(get: { activeIndex != nil }, set: { if !$0 { resetFullScreen() } })) {
            if let startIdx = activeIndex, images.indices.contains(startIdx) {
                LunaZoomableImageSheet(
                    images: images,
                    currentIndex: Binding(
                        get: { min(max(activeIndex ?? startIdx, 0), max(images.count - 1, 0)) },
                        set: { next in
                            activeIndex = next
                            if images.indices.contains(next) {
                                let target = images[next]
                                Task { await loadFullResolutionImage(for: target, forceRedownload: false) }
                            }
                        }
                    ),
                    imageForItem: { item in resolvedImage(for: item) },
                    progressForItem: { item in progressById[item.id] },
                    errorForItem: { item in errorById[item.id] },
                    saveToast: $saveToast,
                    onRetryFullImage: { item in
                        Task { await loadFullResolutionImage(for: item, forceRedownload: false) }
                    },
                    onDismiss: resetFullScreen
                )
            }
        }
    }

    private func loadFullResolutionImage(for ref: LunaChatAttachmentItem, forceRedownload: Bool) async {
        let fullKey = "full:\(ref.cacheKey)"
        if !forceRedownload, let cached = LunaChatImageMemoryCache.shared.image(for: fullKey) {
            fullImagesById[ref.id] = cached; progressById[ref.id] = nil; errorById[ref.id] = nil; return
        }
        errorById[ref.id] = nil; progressById[ref.id] = 0.05
        do {
            let res = try await LunaAttachmentDownloader.fetchOriginalWithRangeResume(for: ref, forceRedownload: forceRedownload) { prog in
                Task { @MainActor in
                    if activeIndex != nil {
                        progressById[ref.id] = prog.fraction > 0 ? prog.fraction : 0.1
                    }
                }
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                (try? Data(contentsOf: res.localURL)).flatMap { $0.isEmpty ? nil : LunaChatImageMemoryCache.downsampledThumbnail(from: $0, maxPixelSize: 4096) }
            }.value
            if let decoded {
                LunaChatImageMemoryCache.shared.set(decoded, for: fullKey)
                fullImagesById[ref.id] = decoded
                progressById[ref.id] = nil
                errorById[ref.id] = nil
            } else {
                progressById[ref.id] = nil
            }
        } catch {
            progressById[ref.id] = nil
            errorById[ref.id] = "原图加载中断，点这里继续加载"
        }
    }
}

private struct LunaZoomableImageSheet: View {
    let images: [LunaChatAttachmentItem]
    @Binding var currentIndex: Int
    let imageForItem: (LunaChatAttachmentItem) -> UIImage?
    let progressForItem: (LunaChatAttachmentItem) -> Double?
    let errorForItem: (LunaChatAttachmentItem) -> String?
    @Binding var saveToast: String?
    let onRetryFullImage: (LunaChatAttachmentItem) -> Void
    let onDismiss: () -> Void

    @State private var currentZoom: CGFloat = 1.0
    @State private var resetZoomToken: Int = 0
    @State private var showChrome: Bool = true
    @State private var dismissDragOffset: CGFloat = 0
    @State private var toastHideTask: Task<Void, Never>? = nil

    private var currentItem: LunaChatAttachmentItem? {
        images.indices.contains(currentIndex) ? images[currentIndex] : images.first
    }

    private var currentImage: UIImage? {
        currentItem.flatMap(imageForItem)
    }

    private var currentImageName: String {
        currentItem?.name.isEmpty == false ? currentItem!.name : "Luna-Image.png"
    }

    private var backdropOpacity: Double {
        let progress = min(1.0, max(0.0, Double(abs(dismissDragOffset)) / 280.0))
        return max(0.22, 1.0 - progress * 0.78)
    }

    private func showToastMessage(_ message: String) {
        toastHideTask?.cancel()
        saveToast = message
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2200))
            if !Task.isCancelled, saveToast == message {
                withAnimation(.easeOut(duration: 0.2)) { saveToast = nil }
            }
        }
    }

    private func saveImageToDiskOrPhotos() {
        guard let image = currentImage else {
            showToastMessage("图片还在加载，稍后再试")
            return
        }
        #if os(iOS)
        LunaPhotoLibrarySaver.save(image) { error in
            Task { @MainActor in
                if error == nil {
                    LunaHaptics.light()
                    showToastMessage("已保存到系统相册")
                } else {
                    showToastMessage("没拿到相册权限，请在系统设置中允许保存照片")
                }
            }
        }
        #else
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        let baseName = currentImageName.isEmpty ? "Luna-Image.png" : currentImageName
        panel.nameFieldStringValue = baseName.contains(".") ? baseName : "\(baseName).png"
        if panel.runModal() == .OK, let url = panel.url, let data = image.pngData() {
            do {
                try data.write(to: url)
                showToastMessage("已保存到 \(url.lastPathComponent)")
            } catch {
                showToastMessage("保存失败，请换个文件夹再试")
            }
        }
        #endif
    }

    var body: some View {
        ZStack {
            Color.black.opacity(backdropOpacity).ignoresSafeArea()

            #if os(iOS)
            if images.count > 1 {
                LunaIOSPagedZoomableImageCanvas(
                    images: images,
                    currentIndex: $currentIndex,
                    imageForItem: imageForItem,
                    resetZoomToken: resetZoomToken,
                    onZoomChanged: { zoom in currentZoom = zoom },
                    onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    },
                    onDismissDragChanged: { offset in dismissDragOffset = offset },
                    onDismiss: onDismiss
                )
                .offset(y: dismissDragOffset)
                .ignoresSafeArea()
            } else if let img = currentImage {
                LunaIOSZoomableImageCanvas(
                    image: img,
                    resetZoomToken: resetZoomToken,
                    onZoomChanged: { zoom in currentZoom = zoom },
                    onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    },
                    onDismissDragChanged: { offset in dismissDragOffset = offset },
                    onDismiss: onDismiss
                )
                .offset(y: dismissDragOffset)
                .ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
            }
            #else
            if let img = currentImage {
                LunaMacZoomableImageCanvas(
                    image: img,
                    currentZoom: $currentZoom,
                    resetZoomToken: resetZoomToken,
                    onSingleTap: {
                        withAnimation(.easeInOut(duration: 0.2)) { showChrome.toggle() }
                    }
                )
            } else {
                ProgressView().tint(.white)
            }
            #endif

            // 顶部悬浮操作栏（苹果相册风：单击可隐藏）
            if showChrome {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            onDismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.black.opacity(0.56), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                        .accessibilityLabel("关闭图片预览")

                        if images.count > 1 {
                            HStack(spacing: 6) {
                                Button {
                                    if currentIndex > 0 { currentIndex -= 1; currentZoom = 1.0 }
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(currentIndex > 0 ? 1 : 0.35))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(currentIndex <= 0)
                                .keyboardShortcut(.leftArrow, modifiers: [])

                                Text("\(currentIndex + 1) / \(images.count)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)

                                Button {
                                    if currentIndex < images.count - 1 { currentIndex += 1; currentZoom = 1.0 }
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(currentIndex < images.count - 1 ? 1 : 0.35))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(currentIndex >= images.count - 1)
                                .keyboardShortcut(.rightArrow, modifiers: [])
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.56), in: Capsule())
                        }

                        Spacer(minLength: 8)

                        if currentZoom > 1.05 {
                            Button {
                                resetZoomToken += 1
                            } label: {
                                HStack(spacing: 4) {
                                    Text(String(format: "%.1f×", currentZoom))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                    Text("还原")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.black.opacity(0.56), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("还原图片缩放")
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 8) {
                            #if os(macOS)
                            Button {
                                currentZoom = max(1.0, currentZoom / 1.35)
                            } label: {
                                Image(systemName: "minus.magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.56), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(currentZoom <= 1.01)
                            .accessibilityLabel("缩小")

                            Button {
                                currentZoom = min(6.0, currentZoom * 1.35)
                            } label: {
                                Image(systemName: "plus.magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.56), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(currentZoom >= 5.95)
                            .accessibilityLabel("放大")
                            #endif

                            Button {
                                saveImageToDiskOrPhotos()
                            } label: {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(Color.black.opacity(0.56), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("保存图片")

                            if let img = currentImage {
                                let swiftImage = Image(uiImage: img)
                                ShareLink(item: swiftImage, preview: SharePreview(currentImageName, image: swiftImage)) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(Color.black.opacity(0.56), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("分享图片")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    if let item = currentItem, let progress = progressForItem(item) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("正在加载高清原图 \(Int((progress * 100).rounded()))%")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68), in: Capsule())
                    } else if let item = currentItem, let err = errorForItem(item) {
                        Button { onRetryFullImage(item) } label: {
                            Label(err, systemImage: "arrow.clockwise.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.75), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
                .transition(.opacity)
            }

            if let toast = saveToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.bottom, 32)
                }
                .transition(.opacity)
            }
        }
        #if os(iOS)
        .statusBarHidden(!showChrome)
        #else
        .frame(minWidth: 720, minHeight: 540)
        #endif
        .onDisappear { toastHideTask?.cancel() }
    }
}

#if os(iOS)
/// 异步保存图片到系统相册并回传真实结果，避免无权限时假报成功
private final class LunaPhotoLibrarySaver: NSObject {
    private static var activeSavers: [ObjectIdentifier: LunaPhotoLibrarySaver] = [:]
    private let completion: (Error?) -> Void

    private init(completion: @escaping (Error?) -> Void) {
        self.completion = completion
    }

    static func save(_ image: UIImage, completion: @escaping (Error?) -> Void) {
        let saver = LunaPhotoLibrarySaver(completion: completion)
        activeSavers[ObjectIdentifier(saver)] = saver
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(handleSave(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func handleSave(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer?) {
        completion(error)
        Self.activeSavers.removeValue(forKey: ObjectIdentifier(self))
    }
}

/// iOS 原生多图滑动容器（UIPageViewController + 原生 UIScrollView 缩放页）
private struct LunaIOSPagedZoomableImageCanvas: UIViewControllerRepresentable {
    let images: [LunaChatAttachmentItem]
    @Binding var currentIndex: Int
    let imageForItem: (LunaChatAttachmentItem) -> UIImage?
    let resetZoomToken: Int
    let onZoomChanged: (CGFloat) -> Void
    let onSingleTap: () -> Void
    let onDismissDragChanged: (CGFloat) -> Void
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 20])
        pager.view.backgroundColor = .clear
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        if let initial = context.coordinator.pageController(at: currentIndex) {
            pager.setViewControllers([initial], direction: .forward, animated: false)
        }
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        if let current = pager.viewControllers?.first as? PageHostingController {
            if current.index == currentIndex {
                current.rootView = context.coordinator.pageView(for: currentIndex)
            } else if let target = context.coordinator.pageController(at: currentIndex) {
                let dir: UIPageViewController.NavigationDirection = currentIndex > current.index ? .forward : .reverse
                pager.setViewControllers([target], direction: dir, animated: true)
            }
        }
    }

    struct PageContentView: View {
        let image: UIImage?
        let resetZoomToken: Int
        let onZoomChanged: (CGFloat) -> Void
        let onSingleTap: () -> Void
        let onDismissDragChanged: (CGFloat) -> Void
        let onDismiss: () -> Void

        var body: some View {
            if let img = image {
                LunaIOSZoomableImageCanvas(
                    image: img,
                    resetZoomToken: resetZoomToken,
                    onZoomChanged: onZoomChanged,
                    onSingleTap: onSingleTap,
                    onDismissDragChanged: onDismissDragChanged,
                    onDismiss: onDismiss
                )
                .ignoresSafeArea()
            } else {
                ZStack {
                    Color.clear
                    ProgressView().tint(.white)
                }
                .contentShape(Rectangle())
                .onTapGesture { onSingleTap() }
            }
        }
    }

    final class PageHostingController: UIHostingController<PageContentView> {
        let index: Int
        init(index: Int, rootView: PageContentView) {
            self.index = index
            super.init(rootView: rootView)
            view.backgroundColor = .clear
            safeAreaRegions = []
        }
        @MainActor @objc required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: LunaIOSPagedZoomableImageCanvas
        init(parent: LunaIOSPagedZoomableImageCanvas) { self.parent = parent }

        func pageView(for index: Int) -> PageContentView {
            let img: UIImage? = parent.images.indices.contains(index) ? parent.imageForItem(parent.images[index]) : nil
            return PageContentView(
                image: img,
                resetZoomToken: parent.resetZoomToken,
                onZoomChanged: parent.onZoomChanged,
                onSingleTap: parent.onSingleTap,
                onDismissDragChanged: parent.onDismissDragChanged,
                onDismiss: parent.onDismiss
            )
        }

        func pageController(at index: Int) -> PageHostingController? {
            guard parent.images.indices.contains(index) else { return nil }
            return PageHostingController(index: index, rootView: pageView(for: index))
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let cur = viewController as? PageHostingController else { return nil }
            return pageController(at: cur.index - 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let cur = viewController as? PageHostingController else { return nil }
            return pageController(at: cur.index + 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let cur = pageViewController.viewControllers?.first as? PageHostingController else { return }
            if parent.currentIndex != cur.index {
                let nextIndex = cur.index
                Task { @MainActor in
                    self.parent.currentIndex = nextIndex
                    self.parent.onZoomChanged(1.0)
                }
            }
        }
    }
}

/// 苹果相册级 iOS 原生 UIScrollView 图片查看器：
/// - 双指无极缩放（1x–6x）
/// - 放大后单指任意方向丝滑拖拽 + 原生惯性减速与边缘吸附
/// - 双击以触点为中心精准放大（2.8x）/ 还原（1x）
/// - 1x 态下拉跟手关闭（放大后自动禁用，零手势冲突）
/// - 高清原图加载完成后无缝替换，保持当前缩放倍率与查看区域不跳动
private struct LunaIOSZoomableImageCanvas: UIViewRepresentable {
    let image: UIImage
    let resetZoomToken: Int
    let onZoomChanged: (CGFloat) -> Void
    let onSingleTap: () -> Void
    let onDismissDragChanged: (CGFloat) -> Void
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onZoomChanged: onZoomChanged,
            onSingleTap: onSingleTap,
            onDismissDragChanged: onDismissDragChanged,
            onDismiss: onDismiss
        )
    }

    func makeUIView(context: Context) -> LunaZoomContainerScrollView {
        let scrollView = LunaZoomContainerScrollView()
        scrollView.backgroundColor = .clear
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 6.0
        scrollView.bounces = true
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.decelerationRate = .normal
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)
        scrollView.imageView = imageView
        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = imageView
        context.coordinator.lastResetToken = resetZoomToken
        context.coordinator.attachLiveTextIfSupported(to: imageView, image: image)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        let dismissPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDismissPan(_:)))
        dismissPan.delegate = context.coordinator
        scrollView.addGestureRecognizer(dismissPan)
        context.coordinator.dismissPan = dismissPan

        return scrollView
    }

    func updateUIView(_ scrollView: LunaZoomContainerScrollView, context: Context) {
        context.coordinator.onZoomChanged = onZoomChanged
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDismissDragChanged = onDismissDragChanged
        context.coordinator.onDismiss = onDismiss

        if scrollView.imageView?.image !== image {
            scrollView.updateImagePreservingViewport(image)
            context.coordinator.analyzeLiveTextIfSupported(image: image)
        }

        if context.coordinator.lastResetToken != resetZoomToken {
            context.coordinator.lastResetToken = resetZoomToken
            scrollView.setZoomScale(1.0, animated: true)
        }
    }

    final class LunaZoomContainerScrollView: UIScrollView {
        weak var imageView: UIImageView?
        private var lastLaidOutBoundsSize: CGSize = .zero
        private var baseFittedSize: CGSize = .zero
        private var lastImageAspectRatio: CGFloat = 0

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            if bounds.size != lastLaidOutBoundsSize {
                lastLaidOutBoundsSize = bounds.size
                relayoutBaseImageFrame(resetZoom: zoomScale <= 1.02)
            } else {
                updateCenteringInsets()
            }
        }

        func updateImagePreservingViewport(_ newImage: UIImage) {
            guard let imageView else { return }
            let newRatio = (newImage.size.height > 0) ? (newImage.size.width / newImage.size.height) : 1.0
            let aspectMatches = lastImageAspectRatio > 0 && abs(newRatio - lastImageAspectRatio) < 0.03
            imageView.image = newImage
            if aspectMatches, baseFittedSize.width > 0 {
                // 高清原图替换缩略图：宽高比一致时无缝更新，保持用户当前缩放倍率与位置
                return
            }
            relayoutBaseImageFrame(resetZoom: true)
        }

        func relayoutBaseImageFrame(resetZoom: Bool) {
            guard let imageView, let img = imageView.image, img.size.width > 0, img.size.height > 0,
                  bounds.width > 0, bounds.height > 0 else { return }
            let oldZoom = zoomScale
            let oldOffset = contentOffset
            let oldContentSize = contentSize

            let scale = min(bounds.width / img.size.width, bounds.height / img.size.height)
            let fitted = CGSize(width: max(1, (img.size.width * scale).rounded(.down)),
                                height: max(1, (img.size.height * scale).rounded(.down)))
            baseFittedSize = fitted
            lastImageAspectRatio = img.size.width / img.size.height

            if resetZoom {
                setZoomScale(1.0, animated: false)
                imageView.transform = .identity
                imageView.frame = CGRect(origin: .zero, size: fitted)
                contentSize = fitted
                updateCenteringInsets()
                contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
            } else {
                // 横竖屏切换且处于放大态时，先归 1 重算基准尺寸，再按比例恢复缩放与焦点
                let normalizedCenterX = oldContentSize.width > 0 ? (oldOffset.x + bounds.width * 0.5) / oldContentSize.width : 0.5
                let normalizedCenterY = oldContentSize.height > 0 ? (oldOffset.y + bounds.height * 0.5) / oldContentSize.height : 0.5
                setZoomScale(1.0, animated: false)
                imageView.transform = .identity
                imageView.frame = CGRect(origin: .zero, size: fitted)
                contentSize = fitted
                let targetZoom = min(maximumZoomScale, max(minimumZoomScale, oldZoom))
                setZoomScale(targetZoom, animated: false)
                updateCenteringInsets()
                let newOffsetX = normalizedCenterX * contentSize.width - bounds.width * 0.5
                let newOffsetY = normalizedCenterY * contentSize.height - bounds.height * 0.5
                let clampedX = min(max(newOffsetX, -contentInset.left), max(-contentInset.left, contentSize.width - bounds.width + contentInset.right))
                let clampedY = min(max(newOffsetY, -contentInset.top), max(-contentInset.top, contentSize.height - bounds.height + contentInset.bottom))
                contentOffset = CGPoint(x: clampedX, y: clampedY)
            }
        }

        func updateCenteringInsets() {
            let hInset = max(0, (bounds.width - contentSize.width) * 0.5)
            let vInset = max(0, (bounds.height - contentSize.height) * 0.5)
            let target = UIEdgeInsets(top: vInset, left: hInset, bottom: vInset, right: hInset)
            if contentInset != target {
                contentInset = target
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        weak var scrollView: LunaZoomContainerScrollView?
        weak var imageView: UIImageView?
        weak var dismissPan: UIPanGestureRecognizer?
        var lastResetToken: Int = 0
        private var liveTextInteraction: ImageAnalysisInteraction?
        private var liveTextAnalyzer: ImageAnalyzer?
        private var liveTextTask: Task<Void, Never>?

        @MainActor
        func attachLiveTextIfSupported(to imageView: UIImageView, image: UIImage) {
            guard ImageAnalyzer.isSupported else { return }
            let interaction = ImageAnalysisInteraction()
            interaction.preferredInteractionTypes = [.textSelection, .dataDetectors]
            imageView.addInteraction(interaction)
            liveTextInteraction = interaction
            liveTextAnalyzer = ImageAnalyzer()
            analyzeLiveTextIfSupported(image: image)
        }

        @MainActor
        func analyzeLiveTextIfSupported(image: UIImage) {
            guard ImageAnalyzer.isSupported,
                  let interaction = liveTextInteraction,
                  let analyzer = liveTextAnalyzer else { return }
            liveTextTask?.cancel()
            liveTextTask = Task { @MainActor in
                let config = ImageAnalyzer.Configuration([.text, .machineReadableCode])
                if let analysis = try? await analyzer.analyze(image, configuration: config), !Task.isCancelled {
                    interaction.analysis = analysis
                }
            }
        }
        var onZoomChanged: (CGFloat) -> Void
        var onSingleTap: () -> Void
        var onDismissDragChanged: (CGFloat) -> Void
        var onDismiss: () -> Void

        init(
            onZoomChanged: @escaping (CGFloat) -> Void,
            onSingleTap: @escaping () -> Void,
            onDismissDragChanged: @escaping (CGFloat) -> Void,
            onDismiss: @escaping () -> Void
        ) {
            self.onZoomChanged = onZoomChanged
            self.onSingleTap = onSingleTap
            self.onDismissDragChanged = onDismissDragChanged
            self.onDismiss = onDismiss
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? LunaZoomContainerScrollView)?.updateCenteringInsets()
            let scale = scrollView.zoomScale
            Task { @MainActor [weak self] in self?.onZoomChanged(scale) }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            (scrollView as? LunaZoomContainerScrollView)?.updateCenteringInsets()
            Task { @MainActor [weak self] in self?.onZoomChanged(scale) }
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let imageView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let targetScale: CGFloat = min(scrollView.maximumZoomScale, 2.8)
                let tapInImage = gesture.location(in: imageView)
                let zoomWidth = scrollView.bounds.width / targetScale
                let zoomHeight = scrollView.bounds.height / targetScale
                let zoomRect = CGRect(
                    x: tapInImage.x - zoomWidth * 0.5,
                    y: tapInImage.y - zoomHeight * 0.5,
                    width: zoomWidth,
                    height: zoomHeight
                )
                scrollView.zoom(to: zoomRect, animated: true)
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === dismissPan, let scrollView, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return true
            }
            // 只要处于放大态，彻底放行给 UIScrollView 原生拖拽，绝不干扰平移
            guard scrollView.zoomScale <= 1.02 else { return false }
            let velocity = pan.velocity(in: scrollView)
            return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.15
        }

        @objc func handleDismissPan(_ gesture: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            let translation = gesture.translation(in: scrollView)
            let velocity = gesture.velocity(in: scrollView)
            switch gesture.state {
            case .changed:
                let y = max(0, translation.y)
                onDismissDragChanged(y)
            case .ended, .cancelled:
                if translation.y > 110 || velocity.y > 900 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        onDismissDragChanged(0)
                    }
                }
            default:
                break
            }
        }
    }
}
#else
/// macOS 端原生 NSScrollView 图片查看画布（原生双指捏合、惯性滚动、双击放大/还原）
private struct LunaMacZoomableImageCanvas: NSViewRepresentable {
    let image: UIImage
    @Binding var currentZoom: CGFloat
    let resetZoomToken: Int
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 1.0
        scrollView.maxMagnification = 6.0
        scrollView.magnification = 1.0
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let imageView = NSImageView()
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.width, .height]
        scrollView.documentView = imageView

        let singleClick = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleClick(_:)))
        singleClick.numberOfClicksRequired = 1
        let doubleClick = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        scrollView.addGestureRecognizer(singleClick)
        scrollView.addGestureRecognizer(doubleClick)

        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView
        context.coordinator.observe(scrollView: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
            let fitSize = scrollView.contentSize
            if fitSize.width > 0, fitSize.height > 0 {
                context.coordinator.imageView?.frame = NSRect(origin: .zero, size: fitSize)
            }
        }
        if context.coordinator.lastResetToken != resetZoomToken {
            context.coordinator.lastResetToken = resetZoomToken
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                scrollView.animator().magnification = 1.0
            }
            Task { @MainActor in self.currentZoom = 1.0 }
        } else if abs(scrollView.magnification - currentZoom) > 0.03 {
            let clamped = min(max(currentZoom, scrollView.minMagnification), scrollView.maxMagnification)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                scrollView.animator().magnification = clamped
            }
        }
    }

    final class Coordinator: NSObject {
        var parent: LunaMacZoomableImageCanvas
        weak var imageView: NSImageView?
        weak var scrollView: NSScrollView?
        var lastResetToken: Int = 0
        private var observers: [NSObjectProtocol] = []

        init(parent: LunaMacZoomableImageCanvas) {
            self.parent = parent
            self.lastResetToken = parent.resetZoomToken
        }

        func observe(scrollView: NSScrollView) {
            let names: [Notification.Name] = [NSScrollView.willStartLiveMagnifyNotification, NSScrollView.didEndLiveMagnifyNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: scrollView, queue: .main) { [weak self, weak scrollView] _ in
                    guard let self, let sv = scrollView else { return }
                    let scale = sv.magnification
                    if abs(self.parent.currentZoom - scale) > 0.02 {
                        self.parent.currentZoom = scale
                    }
                }
            }
        }

        @objc func handleSingleClick(_ gesture: NSClickGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDoubleClick(_ gesture: NSClickGestureRecognizer) {
            guard let sv = scrollView else { return }
            let target: CGFloat = sv.magnification > 1.05 ? 1.0 : 2.6
            let point = gesture.location(in: sv.documentView)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                sv.animator().setMagnification(target, centeredAt: point)
            }
            Task { @MainActor in self.parent.currentZoom = target }
        }

        deinit {
            for obs in observers { NotificationCenter.default.removeObserver(obs) }
        }
    }
}
#endif

private struct LunaAuthenticatedImageTile: View {
    let ref: LunaChatAttachmentItem, onTap: (UIImage) -> Void
    @State private var loadedImage: UIImage?
    @State private var isLoading = false
    @State private var loadFailed = false
    @State private var lockedBoxSize: CGSize

    init(ref: LunaChatAttachmentItem, onTap: @escaping (UIImage) -> Void) {
        self.ref = ref
        self.onTap = onTap
        // 同步命中内存缓存，并首帧锁定外框尺寸：加载前后高度 0pt 跳动
        let hit = LunaChatImageMemoryCache.shared.image(for: ref.cacheKey)
        self._loadedImage = State(initialValue: hit)
        self._isLoading = State(initialValue: hit == nil)
        self._lockedBoxSize = State(initialValue: LunaChatFileCardStabilityPolicy.lockedImageBoxSize(
            metadataWidth: ref.pixelWidth,
            metadataHeight: ref.pixelHeight,
            cachedImageSize: hit?.size
        ))
    }

    var body: some View {
        let box = lockedBoxSize
        Group {
            if let img = loadedImage {
                Button { onTap(img) } label: {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: box.width, height: box.height)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(width: box.width, height: box.height)
                .transition(.opacity)
            } else if isLoading {
                LunaImageSkeletonPlaceholder(caption: "正在加载图片…", cornerRadius: 12)
                    .frame(width: box.width, height: box.height)
            } else {
                Button { Task { await loadIfNeeded(forceRetry: true) } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: loadFailed ? "arrow.clockwise" : "photo")
                            .font(.title3)
                            .foregroundStyle(LunaColors.secondaryText)
                        Text(loadFailed ? "图片没加载出来，点这里重试" : ref.name)
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    .frame(width: box.width, height: box.height)
                    .background(LunaColors.surfaceSecondary.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.4), lineWidth: 0.5))
                }.buttonStyle(.plain)
            }
        }
        .frame(width: box.width, height: box.height)
        .task(id: ref.cacheKey) { await loadIfNeeded(forceRetry: false) }
    }

    private func loadIfNeeded(forceRetry: Bool) async {
        let key = ref.cacheKey
        if !forceRetry, let cached = LunaChatImageMemoryCache.shared.image(for: key) {
            if loadedImage !== cached { loadedImage = cached }
            return
        }
        isLoading = true; loadFailed = false
        defer { isLoading = false }
        do {
            let res = try await LunaAttachmentDownloader.fetchThumbnailData(for: ref, width: 480, forceRefresh: forceRetry)
            let thumb = await Task.detached(priority: .userInitiated) { LunaChatImageMemoryCache.downsampledThumbnail(from: res.data, maxPixelSize: 520) }.value
            if let thumb { LunaChatImageMemoryCache.shared.set(thumb, for: key); loadedImage = thumb } else { loadFailed = true }
        } catch { loadFailed = true }
    }
}
