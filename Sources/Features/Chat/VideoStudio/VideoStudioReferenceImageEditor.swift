import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
#if canImport(PencilKit) && os(iOS)
import PencilKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 1. 多图参考图横向预览条（支持系统 PhotosPicker 编号多选 + macOS 文件多选/拖拽 + 点图原生编辑）

struct LunaReferenceImagePickerStrip: View {
    @Binding var referenceImages: [LunaPendingChatImage]
    var maxCount: Int = 6
    var helperHint: String = "支持多选最多 6 张，点缩略图可裁剪或圈画标注"

    @State private var pickedPhotoItems: [PhotosPickerItem] = []
    @State private var editingIndex: Int? = nil
    @State private var isLoadingPhotos = false
    @State private var isDropTargeted = false
    #if os(macOS)
    @State private var showMacFileImporter = false
    #endif

    private var remainingSlots: Int {
        max(0, maxCount - referenceImages.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !referenceImages.isEmpty {
                    Text("已选 \(referenceImages.count)/\(maxCount) 张参考图（点图可裁剪/圈画）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.success)
                } else {
                    Text(helperHint)
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                }

                Spacer(minLength: 4)

                if isLoadingPhotos {
                    ProgressView()
                        .controlSize(.mini)
                }

                #if os(macOS)
                if remainingSlots > 0 {
                    Button {
                        showMacFileImporter = true
                    } label: {
                        Label("选文件", systemImage: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                }
                #endif

                if !referenceImages.isEmpty {
                    Button("清空") {
                        LunaHaptics.selection()
                        withAnimation(.easeOut(duration: 0.16)) {
                            referenceImages.removeAll()
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .buttonStyle(.plain)
                }
            }

            if !referenceImages.isEmpty || isDropTargeted {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(referenceImages.enumerated()), id: \.element.id) { idx, item in
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    LunaHaptics.light()
                                    editingIndex = idx
                                } label: {
                                    ZStack {
                                        platformImage(item.previewImage)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 68, height: 68)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .strokeBorder(LunaColors.separator.opacity(0.8), lineWidth: 0.7)
                                            )

                                        VStack {
                                            Spacer()
                                            HStack {
                                                Text("\(idx + 1)")
                                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Color.black.opacity(0.62), in: Capsule())
                                                Spacer()
                                                Image(systemName: "crop.rotate")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(4)
                                                    .background(LunaColors.accent.opacity(0.92), in: Circle())
                                            }
                                            .padding(4)
                                        }
                                    }
                                    .frame(width: 68, height: 68)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("编辑第 \(idx + 1) 张参考图")

                                Button {
                                    LunaHaptics.selection()
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        if referenceImages.indices.contains(idx) {
                                            referenceImages.remove(at: idx)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.white, Color.black.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                                .accessibilityLabel("移除第 \(idx + 1) 张参考图")
                            }
                            .padding(.top, 5)
                            .padding(.trailing, 4)
                        }

                        if remainingSlots > 0 {
                            PhotosPicker(
                                selection: $pickedPhotoItems,
                                maxSelectionCount: remainingSlots,
                                selectionBehavior: .ordered,
                                matching: .images
                            ) {
                                VStack(spacing: 4) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .semibold))
                                    Text("添加")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 68, height: 68)
                                .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(LunaColors.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 5)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(isDropTargeted ? 8 : 0)
        .background(
            isDropTargeted
                ? RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LunaColors.accentSoft.opacity(0.6))
                : nil
        )
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onChange(of: pickedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let itemsToLoad = Array(newItems.prefix(remainingSlots))
            pickedPhotoItems = []
            loadPickedPhotoItems(itemsToLoad)
        }
        #if os(macOS)
        .fileImporter(
            isPresented: $showMacFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                loadImageFileURLs(Array(urls.prefix(remainingSlots)))
            }
        }
        #endif
        .sheet(isPresented: Binding(
            get: { editingIndex != nil && referenceImages.indices.contains(editingIndex ?? -1) },
            set: { if !$0 { editingIndex = nil } }
        )) {
            if let idx = editingIndex, referenceImages.indices.contains(idx) {
                LunaReferenceImageEditorSheet(
                    sourceImage: referenceImages[idx].previewImage,
                    filename: referenceImages[idx].filename
                ) { edited in
                    if referenceImages.indices.contains(idx) {
                        referenceImages[idx] = edited
                    }
                    editingIndex = nil
                }
            }
        }
    }

    private func platformImage(_ img: UIImage) -> Image {
        #if os(iOS)
        return Image(uiImage: img)
        #elseif os(macOS)
        return Image(nsImage: img)
        #endif
    }

    private func loadPickedPhotoItems(_ items: [PhotosPickerItem]) {
        isLoadingPhotos = true
        Task { @MainActor in
            defer { isLoadingPhotos = false }
            var appended: [LunaPendingChatImage] = []
            for (offset, item) in items.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                let fname = "lookbook-ref-\(Int(Date().timeIntervalSince1970))-\(offset).jpg"
                if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: fname) {
                    appended.append(pending)
                }
            }
            if !appended.isEmpty {
                LunaHaptics.light()
                let allowed = max(0, maxCount - referenceImages.count)
                referenceImages.append(contentsOf: appended.prefix(allowed))
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard remainingSlots > 0 else { return false }
        let slice = Array(providers.prefix(remainingSlots))
        isLoadingPhotos = true
        Task { @MainActor in
            defer { isLoadingPhotos = false }
            var appended: [LunaPendingChatImage] = []
            for (offset, provider) in slice.enumerated() {
                if let data = await loadDroppedImageData(provider) {
                    let fname = "lookbook-drop-\(Int(Date().timeIntervalSince1970))-\(offset).jpg"
                    if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: fname) {
                        appended.append(pending)
                    }
                }
            }
            if !appended.isEmpty {
                LunaHaptics.light()
                let allowed = max(0, maxCount - referenceImages.count)
                referenceImages.append(contentsOf: appended.prefix(allowed))
            }
        }
        return true
    }

    private func loadDroppedImageData(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { cont in
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        cont.resume(returning: try? Data(contentsOf: url))
                    } else if let url = item as? URL {
                        cont.resume(returning: try? Data(contentsOf: url))
                    } else {
                        cont.resume(returning: nil)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    cont.resume(returning: data)
                }
            } else {
                cont.resume(returning: nil)
            }
        }
    }

    #if os(macOS)
    private func loadImageFileURLs(_ urls: [URL]) {
        isLoadingPhotos = true
        Task { @MainActor in
            defer { isLoadingPhotos = false }
            var appended: [LunaPendingChatImage] = []
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { continue }
                if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: url.lastPathComponent) {
                    appended.append(pending)
                }
            }
            if !appended.isEmpty {
                let allowed = max(0, maxCount - referenceImages.count)
                referenceImages.append(contentsOf: appended.prefix(allowed))
            }
        }
    }
    #endif
}

// MARK: - 2. 轻量多选按钮（嵌入输入框左侧，开启系统编号多选）

struct LunaReferenceMultiPhotoButton: View {
    @Binding var referenceImages: [LunaPendingChatImage]
    var maxCount: Int = 6
    @State private var pickedItems: [PhotosPickerItem] = []

    private var remainingSlots: Int {
        max(0, maxCount - referenceImages.count)
    }

    var body: some View {
        PhotosPicker(
            selection: $pickedItems,
            maxSelectionCount: max(1, remainingSlots),
            selectionBehavior: .ordered,
            matching: .images
        ) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "photo.stack")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(remainingSlots > 0 ? LunaColors.accent : LunaColors.tertiaryText)
                    .frame(width: 36, height: 36)
                    .background(LunaColors.accentSoft, in: Circle())
                if !referenceImages.isEmpty {
                    Text("\(referenceImages.count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(LunaColors.accent, in: Capsule())
                        .offset(x: 4, y: -3)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(remainingSlots == 0)
        .accessibilityLabel("多选参考图（最多 \(maxCount) 张）")
        .onChange(of: pickedItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let toLoad = Array(newItems.prefix(remainingSlots))
            pickedItems = []
            Task { @MainActor in
                var appended: [LunaPendingChatImage] = []
                for (offset, item) in toLoad.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let fname = "lookbook-ref-\(Int(Date().timeIntervalSince1970))-\(offset).jpg"
                    if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: fname) {
                        appended.append(pending)
                    }
                }
                if !appended.isEmpty {
                    LunaHaptics.light()
                    let allowed = max(0, maxCount - referenceImages.count)
                    referenceImages.append(contentsOf: appended.prefix(allowed))
                }
            }
        }
    }
}

// MARK: - 3. 原生图片编辑页（裁剪/缩放/旋转 + iOS PencilKit / macOS 涂画圈选标注）

enum LunaRefEditMode: String, CaseIterable, Identifiable {
    case cropRotate = "裁剪旋转"
    case markup = "圈画标注"
    var id: String { rawValue }
}

enum LunaRefCropAspect: String, CaseIterable, Identifiable {
    case portrait = "3:4 定妆"
    case square = "1:1 头像"
    case landscape = "16:9 场景"
    var id: String { rawValue }

    var ratio: CGFloat {
        switch self {
        case .portrait: return 3.0 / 4.0
        case .square: return 1.0
        case .landscape: return 16.0 / 9.0
        }
    }
}

private struct LunaMarkupStroke: Identifiable {
    let id = UUID()
    let color: Color
    let lineWidth: CGFloat
    var points: [CGPoint]
}

struct LunaReferenceImageEditorSheet: View {
    let sourceImage: UIImage
    let filename: String
    let onSave: (LunaPendingChatImage) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var editMode: LunaRefEditMode = .cropRotate
    @State private var cropAspect: LunaRefCropAspect = .portrait
    @State private var quarterTurns: Int = 0
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var canvasViewportSize: CGSize = CGSize(width: 300, height: 400)

    @State private var selectedInkIndex: Int = 0
    @State private var isExporting: Bool = false

    #if canImport(PencilKit) && os(iOS)
    @State private var pkDrawing = PKDrawing()
    #else
    @State private var macStrokes: [LunaMarkupStroke] = []
    @State private var activeMacStroke: LunaMarkupStroke? = nil
    #endif

    private let inkPalette: [(name: String, color: Color)] = [
        ("红", Color(red: 1.0, green: 0.23, blue: 0.19)),
        ("橙", Color(red: 1.0, green: 0.58, blue: 0.0)),
        ("蓝", Color(red: 0.0, green: 0.48, blue: 1.0)),
        ("白", Color.white)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("编辑模式", selection: $editMode) {
                    ForEach(LunaRefEditMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // 主画布区（裁剪框 + 实时缩放平移旋转 + 圈画标注层）
                GeometryReader { geo in
                    let frameSize = fittedCropSize(in: geo.size, aspect: cropAspect.ratio)
                    ZStack {
                        Color.black.opacity(0.92)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        ZStack {
                            platformImage(sourceImage)
                                .resizable()
                                .scaledToFill()
                                .rotationEffect(.degrees(Double(quarterTurns * 90)))
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                                .frame(width: frameSize.width, height: frameSize.height)
                                .clipped()

                            // 九宫格辅助线（裁剪模式）
                            if editMode == .cropRotate {
                                cropGridOverlay
                                    .frame(width: frameSize.width, height: frameSize.height)
                                    .allowsHitTesting(false)
                            }

                            // 原生圈画标注层（iOS 使用 PencilKit PKCanvasView，macOS 使用 Canvas 自由画笔）
                            #if canImport(PencilKit) && os(iOS)
                            LunaPencilKitOverlayView(
                                drawing: $pkDrawing,
                                inkColor: UIColor(inkPalette[selectedInkIndex].color),
                                isDrawingEnabled: editMode == .markup
                            )
                            .frame(width: frameSize.width, height: frameSize.height)
                            .allowsHitTesting(editMode == .markup)
                            #else
                            macMarkupOverlay(size: frameSize)
                                .frame(width: frameSize.width, height: frameSize.height)
                                .allowsHitTesting(editMode == .markup)
                            #endif
                        }
                        .frame(width: frameSize.width, height: frameSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.4)
                        )
                        .contentShape(Rectangle())
                        .gesture(
                            editMode == .cropRotate
                            ? SimultaneousGesture(
                                DragGesture()
                                    .onChanged { val in
                                        panOffset = CGSize(
                                            width: lastPanOffset.width + val.translation.width,
                                            height: lastPanOffset.height + val.translation.height
                                        )
                                    }
                                    .onEnded { _ in lastPanOffset = panOffset },
                                MagnificationGesture()
                                    .onChanged { scale in
                                        zoomScale = min(4.0, max(1.0, lastZoomScale * scale))
                                    }
                                    .onEnded { _ in lastZoomScale = zoomScale }
                            )
                            : nil
                        )
                        .onAppear { canvasViewportSize = frameSize }
                        .onChange(of: frameSize) { _, next in canvasViewportSize = next }
                    }
                }
                .padding(.horizontal, 16)

                // 底部工具栏（随模式切换，保持极简）
                if editMode == .cropRotate {
                    cropControlsBar
                } else {
                    markupControlsBar
                }
            }
            .padding(.bottom, 16)
            .background(LunaColors.background)
            .navigationTitle("编辑参考图")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        exportEditedImage()
                    } label: {
                        if isExporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("完成").fontWeight(.semibold)
                        }
                    }
                    .disabled(isExporting)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    private var cropGridOverlay: some View {
        Canvas { ctx, size in
            var path = Path()
            for i in 1...2 {
                let x = size.width * CGFloat(i) / 3.0
                let y = size.height * CGFloat(i) / 3.0
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            ctx.stroke(path, with: .color(.white.opacity(0.38)), lineWidth: 0.7)
        }
    }

    private var cropControlsBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(LunaRefCropAspect.allCases) { aspect in
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            cropAspect = aspect
                            panOffset = .zero
                            lastPanOffset = .zero
                        }
                    } label: {
                        Text(aspect.rawValue)
                            .font(.system(size: 12.5, weight: cropAspect == aspect ? .semibold : .medium))
                            .foregroundStyle(cropAspect == aspect ? .white : LunaColors.primaryText)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(cropAspect == aspect ? LunaColors.accent : LunaColors.secondaryBackground, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    LunaHaptics.light()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        quarterTurns = (quarterTurns + 1) % 4
                    }
                } label: {
                    Label("旋转", systemImage: "rotate.right")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("还原") {
                    LunaHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        quarterTurns = 0
                        zoomScale = 1.0
                        lastZoomScale = 1.0
                        panOffset = .zero
                        lastPanOffset = .zero
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .buttonStyle(.borderless)
            }

            HStack(spacing: 10) {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(LunaColors.secondaryText)
                Slider(value: $zoomScale, in: 1.0...4.0) { _ in
                    lastZoomScale = zoomScale
                }
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(LunaColors.secondaryText)
            }
        }
        .padding(.horizontal, 16)
    }

    private var markupControlsBar: some View {
        HStack(spacing: 12) {
            Text("画笔")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LunaColors.secondaryText)
            ForEach(Array(inkPalette.enumerated()), id: \.offset) { idx, ink in
                Button {
                    LunaHaptics.selection()
                    selectedInkIndex = idx
                } label: {
                    Circle()
                        .fill(ink.color)
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .strokeBorder(selectedInkIndex == idx ? LunaColors.accent : LunaColors.separator, lineWidth: selectedInkIndex == idx ? 2.5 : 1)
                                .padding(-3)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button("清空标注") {
                LunaHaptics.selection()
                #if canImport(PencilKit) && os(iOS)
                pkDrawing = PKDrawing()
                #else
                macStrokes.removeAll()
                activeMacStroke = nil
                #endif
            }
            .font(.system(size: 12.5, weight: .semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
    }

    #if !os(iOS)
    private func macMarkupOverlay(size: CGSize) -> some View {
        Canvas { ctx, _ in
            for stroke in macStrokes + (activeMacStroke.map { [$0] } ?? []) {
                guard stroke.points.count >= 2 else { continue }
                var path = Path()
                path.addLines(stroke.points)
                ctx.stroke(
                    path,
                    with: .color(stroke.color),
                    style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    let pt = val.location
                    if activeMacStroke == nil {
                        activeMacStroke = LunaMarkupStroke(
                            color: inkPalette[selectedInkIndex].color,
                            lineWidth: 4.5,
                            points: [pt]
                        )
                    } else {
                        activeMacStroke?.points.append(pt)
                    }
                }
                .onEnded { _ in
                    if let finished = activeMacStroke {
                        macStrokes.append(finished)
                        activeMacStroke = nil
                    }
                }
        )
    }
    #endif

    private func fittedCropSize(in container: CGSize, aspect: CGFloat) -> CGSize {
        let maxW = max(120, container.width - 24)
        let maxH = max(120, container.height - 24)
        if maxW / maxH > aspect {
            return CGSize(width: maxH * aspect, height: maxH)
        } else {
            return CGSize(width: maxW, height: maxW / aspect)
        }
    }

    private func platformImage(_ img: UIImage) -> Image {
        #if os(iOS)
        return Image(uiImage: img)
        #elseif os(macOS)
        return Image(nsImage: img)
        #endif
    }

    @MainActor
    private func exportEditedImage() {
        isExporting = true
        let renderSize = canvasViewportSize
        let snapshotView = ZStack {
            platformImage(sourceImage)
                .resizable()
                .scaledToFill()
                .rotationEffect(.degrees(Double(quarterTurns * 90)))
                .scaleEffect(zoomScale)
                .offset(panOffset)
                .frame(width: renderSize.width, height: renderSize.height)
                .clipped()

            #if canImport(PencilKit) && os(iOS)
            if !pkDrawing.bounds.isEmpty {
                Image(uiImage: pkDrawing.image(from: CGRect(origin: .zero, size: renderSize), scale: 2.0))
                    .resizable()
                    .frame(width: renderSize.width, height: renderSize.height)
            }
            #else
            Canvas { ctx, _ in
                for stroke in macStrokes {
                    guard stroke.points.count >= 2 else { continue }
                    var path = Path()
                    path.addLines(stroke.points)
                    ctx.stroke(
                        path,
                        with: .color(stroke.color),
                        style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            .frame(width: renderSize.width, height: renderSize.height)
            #endif
        }
        .frame(width: renderSize.width, height: renderSize.height)
        .clipped()

        let renderer = ImageRenderer(content: snapshotView)
        renderer.scale = 3.0
        #if os(iOS)
        let rendered = renderer.uiImage ?? sourceImage
        #elseif os(macOS)
        let rendered = renderer.nsImage ?? sourceImage
        #endif

        Task { @MainActor in
            defer { isExporting = false }
            if let pending = await LunaPendingChatImage.fromImageAsync(rendered, filename: filename) {
                LunaHaptics.success()
                onSave(pending)
                dismiss()
            } else {
                dismiss()
            }
        }
    }
}

#if canImport(PencilKit) && os(iOS)
private struct LunaPencilKitOverlayView: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let inkColor: UIColor
    let isDrawingEnabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(drawing: $drawing) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: inkColor, width: 5)
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.isUserInteractionEnabled = isDrawingEnabled
        return canvas
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        uiView.tool = PKInkingTool(.pen, color: inkColor, width: 5)
        uiView.isUserInteractionEnabled = isDrawingEnabled
        if uiView.drawing.dataRepresentation() != drawing.dataRepresentation() {
            uiView.drawing = drawing
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        init(drawing: Binding<PKDrawing>) { self.drawing = drawing }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            drawing.wrappedValue = canvasView.drawing
        }
    }
}
#endif
