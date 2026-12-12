#if canImport(PhotosUI)
import PhotosUI
#endif
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif
#if os(iOS)
import VisionKit
#endif
import UniformTypeIdentifiers

// MARK: - 附件格式化、相机封装、剪贴板与独立状态隔离输入栏

enum LunaAttachmentFormatters {
    private static let mimeMap: [String: String] = [
        "pdf": "application/pdf", "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png",
        "gif": "image/gif", "webp": "image/webp", "heic": "image/heic", "heif": "image/heic",
        "txt": "text/plain", "md": "text/markdown", "markdown": "text/markdown", "json": "application/json",
        "csv": "text/csv", "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls": "application/vnd.ms-excel", "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt": "application/vnd.ms-powerpoint", "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "zip": "application/zip", "mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/wav",
        "mp4": "video/mp4", "mov": "video/quicktime", "m4v": "video/x-m4v",
        "webm": "video/webm", "mkv": "video/x-matroska", "avi": "video/x-msvideo", "3gp": "video/3gpp"
    ]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "3gp"]

    static func byteSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func isVideo(filename: String, mime: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return mime.lowercased().hasPrefix("video/") || videoExtensions.contains(ext)
    }

    static func mimeType(forExtension ext: String) -> String { mimeMap[ext.lowercased()] ?? "application/octet-stream" }

    static func iconName(forFilename name: String, mime: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if mime.hasPrefix("image/") || ["jpg", "jpeg", "png", "gif", "webp", "heic"].contains(ext) { return "photo.fill" }
        if ext == "pdf" || mime == "application/pdf" { return "doc.richtext.fill" }
        if ["xls", "xlsx", "csv"].contains(ext) { return "tablecells.fill" }
        if ["ppt", "pptx"].contains(ext) { return "rectangle.on.rectangle.angled" }
        if ["zip", "rar", "7z", "gz", "tar"].contains(ext) { return "archivebox.fill" }
        if mime.hasPrefix("audio/") || ["mp3", "m4a", "wav"].contains(ext) { return "waveform" }
        if isVideo(filename: name, mime: mime) { return "film.fill" }
        return "doc.text.fill"
    }
}

#if os(iOS)
struct LunaCameraImagePicker: UIViewControllerRepresentable {
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: LunaCameraImagePicker
        init(parent: LunaCameraImagePicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPicked(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
#else
struct LunaCameraImagePicker: View {
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 12) {
            Text("macOS 端请使用「选择文件」或「相册」添加图片").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
            Button("关闭") { dismiss() }
        }.padding(24)
    }
}
#endif

// LunaClipboard 已统一收口至 Sources/Core/Platform/LunaPlatformCompat.swift

private struct LunaPickedVideoTransfer: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension.lowercased()
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("luna_pick_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct LunaComposerTextInjection: Equatable {
    let id = UUID()
    let text: String
    let replaceTrailingAt: Bool
}

struct LunaChatComposerBar: View {
    let placeholder: String, isBusy: Bool, isSending: Bool
    var photoPickerRequestToken: Int = 0
    var focusRequestToken: Int = 0
    @Binding var pendingQuote: LunaChatQuoteDraft?
    var textInjection: LunaComposerTextInjection? = nil
    var onDraftTextChanged: ((String) -> Void)? = nil
    var onMentionTriggerTap: (() -> Void)? = nil
    var onStartVoiceCall: (() -> Void)? = nil
    let onInterrupt: () -> Void
    let onSend: (_ text: String, _ images: [LunaPendingChatImage], _ files: [LunaPendingChatFile]) async -> String?

    init(
        placeholder: String,
        isBusy: Bool,
        isSending: Bool,
        photoPickerRequestToken: Int = 0,
        focusRequestToken: Int = 0,
        pendingQuote: Binding<LunaChatQuoteDraft?> = .constant(nil),
        textInjection: LunaComposerTextInjection? = nil,
        onDraftTextChanged: ((String) -> Void)? = nil,
        onMentionTriggerTap: (() -> Void)? = nil,
        onStartVoiceCall: (() -> Void)? = nil,
        onInterrupt: @escaping () -> Void,
        onSend: @escaping (_ text: String, _ images: [LunaPendingChatImage], _ files: [LunaPendingChatFile]) async -> String?
    ) {
        self.placeholder = placeholder
        self.isBusy = isBusy
        self.isSending = isSending
        self.photoPickerRequestToken = photoPickerRequestToken
        self.focusRequestToken = focusRequestToken
        self._pendingQuote = pendingQuote
        self.textInjection = textInjection
        self.onDraftTextChanged = onDraftTextChanged
        self.onMentionTriggerTap = onMentionTriggerTap
        self.onStartVoiceCall = onStartVoiceCall
        self.onInterrupt = onInterrupt
        self.onSend = onSend
    }

    @State private var draftText = ""
    @State private var pendingImages: [LunaPendingChatImage] = []
    @State private var pendingFiles: [LunaPendingChatFile] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showCameraPicker = false
    @State private var showDocumentScanner = false
    @State private var showFileImporter = false
    @State private var isUploading = false
    @State private var isPreparingAttachment = false
    @State private var attachmentNotice: String? = nil
    @State private var isDropTargeted = false
    @FocusState private var composerFocused: Bool

    #if os(macOS)
    private var router = AppRouter.shared
    private var isIMEMarkedTextActive: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder as? NSTextInputClient else { return false }
        return responder.hasMarkedText()
    }
    #endif

    private var hasDraftContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingImages.isEmpty || !pendingFiles.isEmpty
    }
    private var canSend: Bool { hasDraftContent }

    private var composerButtonSize: CGFloat {
        #if os(macOS)
        32
        #else
        36
        #endif
    }

    @ViewBuilder
    private var composerTextField: some View {
        #if os(macOS)
        TextField(placeholder, text: $draftText, axis: .vertical)
            .lineLimit(1...6)
            .textFieldStyle(.plain)
            .font(LunaTypography.chatBody)
            .foregroundStyle(LunaColors.primaryText)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .frame(minHeight: composerButtonSize, alignment: .center)
            .focused($composerFocused)
            .onKeyPress(keys: [.return]) { press in
                guard !isIMEMarkedTextActive else { return .ignored }
                if router.macReturnSendsMessage {
                    if press.modifiers.contains(.shift) {
                        return .ignored
                    }
                    if press.modifiers.isEmpty || press.modifiers.contains(.command) {
                        guard canSend else { return .handled }
                        sendNow()
                        return .handled
                    }
                } else if press.modifiers.contains(.command) {
                    guard canSend else { return .handled }
                    sendNow()
                    return .handled
                }
                return .ignored
            }
        #else
        TextField(placeholder, text: $draftText, axis: .vertical)
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(LunaColors.primaryText)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(minHeight: composerButtonSize, alignment: .center)
            .focused($composerFocused)
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            if let quote = pendingQuote {
                LunaChatQuotePreviewBar(quote: quote) {
                    withAnimation(LunaMotion.snappy) { pendingQuote = nil }
                }
            }
            if isPreparingAttachment {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在准备所选附件…").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                }.padding(.horizontal, 16).padding(.top, 6)
            }
            if let notice = attachmentNotice {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").font(.caption).foregroundStyle(LunaColors.warning)
                    Text(notice).font(.caption2).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { attachmentNotice = nil } label: {
                        Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(LunaColors.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14).padding(.top, 6)
            }
            LunaPendingAttachmentsStrip(images: $pendingImages, files: $pendingFiles)
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { showPhotoPicker = true } label: { Label("从相册选照片或视频", systemImage: "photo.on.rectangle.angled") }
                    #if !os(macOS)
                    Button { showCameraPicker = true } label: { Label("拍照发送", systemImage: "camera") }
                    if VNDocumentCameraViewController.isSupported {
                        Button { showDocumentScanner = true } label: { Label("扫描文档", systemImage: "doc.viewfinder") }
                    }
                    #endif
                    Button { showFileImporter = true } label: { Label("选择文件或视频", systemImage: "paperclip") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: composerButtonSize == 36 ? 16 : 14.5, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: composerButtonSize, height: composerButtonSize)
                        .background(LunaColors.surfaceElevated.opacity(0.88), in: Circle())
                        .contentShape(Circle())
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                #endif
                .fixedSize()
                .accessibilityLabel("发送照片、视频或文件附件")

                if let onMentionTriggerTap {
                    Button {
                        LunaHaptics.selection()
                        onMentionTriggerTap()
                    } label: {
                        Text("@")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .frame(width: composerButtonSize, height: composerButtonSize)
                            .background(LunaColors.accent.opacity(0.11), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                    .accessibilityLabel("点名指定某位同事")
                }

                composerTextField

                #if os(macOS)
                if !isBusy {
                    Text(router.macReturnSendsMessage ? "↩ 发送 · ⇧↩ 换行" : "⌘↩ 发送")
                        .font(LunaTypography.micro)
                        .foregroundStyle(LunaColors.tertiaryText)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: composerButtonSize)
                        .padding(.trailing, 2)
                }
                #endif

                if isBusy && !hasDraftContent {
                    Button(action: onInterrupt) {
                        Image(systemName: "stop.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: composerButtonSize, height: composerButtonSize)
                            .background(LunaColors.danger, in: Circle())
                            .contentShape(Circle())
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.92)).help("停止当前回复")
                } else if !hasDraftContent, let onStartVoiceCall {
                    Button {
                        LunaHaptics.light()
                        onStartVoiceCall()
                    } label: {
                        Image(systemName: "waveform")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: composerButtonSize, height: composerButtonSize)
                            .background(LunaColors.accent, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                    .accessibilityLabel("实时语音通话")
                    .help("实时语音通话")
                } else {
                    Button(action: sendNow) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: composerButtonSize == 36 ? 15.5 : 14, weight: .semibold))
                            .foregroundStyle(canSend ? .white : LunaColors.tertiaryText)
                            .frame(width: composerButtonSize, height: composerButtonSize)
                            .background(canSend ? LunaColors.accent : LunaColors.surfaceElevated.opacity(0.88), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.92)).disabled(!canSend)
                    #if os(macOS)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(router.macReturnSendsMessage ? "发送消息 (↩ 发送 · ⇧↩ 换行)" : "发送消息 (⌘↩)")
                    #else
                    .help("发送消息")
                    #endif
                }
            }
            #if os(macOS)
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? LunaColors.accent : (composerFocused ? LunaColors.accent.opacity(0.55) : LunaColors.rimTop),
                        lineWidth: isDropTargeted ? 1.8 : 0.6
                    )
                    .animation(LunaMotion.snappy, value: composerFocused)
                    .animation(LunaMotion.snappy, value: isDropTargeted)
            )
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleMacDroppedProviders(providers)
            }
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 14)
            #else
            .padding(.horizontal, 6).padding(.vertical, 6)
            .background(LunaColors.glassSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? LunaColors.accent : (composerFocused ? LunaColors.accent.opacity(0.55) : LunaColors.rimTop),
                        lineWidth: isDropTargeted ? 1.8 : (composerFocused ? 0.75 : 0.5)
                    )
                    .animation(LunaMotion.snappy, value: composerFocused)
                    .animation(LunaMotion.snappy, value: isDropTargeted)
            )
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
            #endif
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .background(LunaColors.background)
        .contentShape(Rectangle())
        .animation(LunaMotion.snappy, value: pendingQuote?.id)
        .onChange(of: pendingQuote?.id) { _, newId in
            if let newId {
                composerFocused = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    if pendingQuote?.id == newId {
                        composerFocused = true
                    }
                }
            }
        }
        .onChange(of: draftText) { _, next in
            onDraftTextChanged?(next)
        }
        .onChange(of: textInjection) { _, injection in
            guard let injection else { return }
            if injection.replaceTrailingAt, draftText.hasSuffix("@") {
                draftText.removeLast()
            }
            if !draftText.isEmpty && !draftText.hasSuffix(" ") && !draftText.hasSuffix("\n") {
                draftText += " "
            }
            draftText += injection.text
            composerFocused = true
        }
        .onChange(of: photoPickerRequestToken) { _, v in if v > 0 { showPhotoPicker = true } }
        .onChange(of: focusRequestToken) { _, token in
            guard token > 0 else { return }
            composerFocused = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                composerFocused = true
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItems, maxSelectionCount: 4, matching: .any(of: [.images, .videos]))
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task {
                isPreparingAttachment = true
                attachmentNotice = nil
                defer { isPreparingAttachment = false }
                var added = false
                var failedNote: String? = nil
                for item in newItems {
                    // 实况照片(Live Photo)同时包含 image 与 movie/video 类型，优先按照片处理；仅纯视频走视频读取通道
                    let hasImageType = item.supportedContentTypes.contains { $0.conforms(to: .image) }
                    let isVideoItem = !hasImageType && item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
                    if isVideoItem {
                        if let picked = try? await item.loadTransferable(type: LunaPickedVideoTransfer.self) {
                            defer { try? FileManager.default.removeItem(at: picked.url) }
                            let res = await LunaPendingChatFile.fromVideoURL(picked.url)
                            switch res {
                            case .success(let file):
                                pendingFiles.append(file); added = true
                            case .failure(let err):
                                failedNote = APIClient.friendlyErrorMessage(err, fallback: "附件处理失败，请重新选择。")
                            }
                        } else {
                            failedNote = "有视频未能从相册读取，请确认已在本地下载后再试。"
                        }
                    } else if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty,
                              let pending = await Task.detached(priority: .userInitiated, operation: {
                                  if let thumb = LunaChatImageMemoryCache.downsampledThumbnail(from: data, maxPixelSize: 1600),
                                     let img = LunaPendingChatImage.from(image: thumb) {
                                      return img
                                  }
                                  return UIImage(data: data).flatMap { LunaPendingChatImage.from(image: $0) }
                              }).value {
                        pendingImages.append(pending); added = true
                    } else {
                        failedNote = "有照片未能读取，可能是 iCloud 还没下载完，请稍后重新选择。"
                    }
                }
                selectedPhotoItems = []
                if let failedNote { attachmentNotice = failedNote }
                if added { composerFocused = true }
            }
        }
        .sheet(isPresented: $showCameraPicker) {
            LunaCameraImagePicker { captured in
                Task {
                    isPreparingAttachment = true
                    defer { isPreparingAttachment = false }
                    if let p = await Task.detached(priority: .userInitiated, operation: { LunaPendingChatImage.from(image: captured) }).value {
                        pendingImages.append(p)
                    }
                }
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showDocumentScanner) {
            LunaChatDocumentScannerView { scannedImages in
                Task { @MainActor in
                    isPreparingAttachment = true
                    defer { isPreparingAttachment = false }
                    var added = false
                    for (idx, img) in scannedImages.enumerated() {
                        guard pendingImages.count < 6 else { break }
                        let fname = "scan-\(Int(Date().timeIntervalSince1970))-\(idx + 1).jpg"
                        if let p = await LunaPendingChatImage.fromImageAsync(img, filename: fname) {
                            pendingImages.append(p)
                            added = true
                        }
                    }
                    if added {
                        LunaHaptics.success()
                        composerFocused = true
                    }
                }
            }
            .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item, .movie, .mpeg4Movie, .quickTimeMovie, .video], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                Task {
                    isPreparingAttachment = true
                    attachmentNotice = nil
                    defer { isPreparingAttachment = false }
                    var added = false
                    var failedNote: String? = nil
                    for url in urls {
                        switch await LunaPendingChatFile.fromSecurityScopedURLAsync(url) {
                        case .success(let file):
                            pendingFiles.append(file); added = true
                        case .failure(let err):
                            failedNote = APIClient.friendlyErrorMessage(err, fallback: "附件处理失败，请重新选择。")
                        }
                    }
                    if let failedNote { attachmentNotice = failedNote }
                    if added { composerFocused = true }
                }
            }
        }
    }

    private func sendNow() {
        let rawText = draftText.trimmingCharacters(in: .whitespacesAndNewlines), imgs = pendingImages, files = pendingFiles
        guard !rawText.isEmpty || !imgs.isEmpty || !files.isEmpty else { return }
        let quote = pendingQuote
        let composedText = quote?.composeMarkdown(with: rawText) ?? rawText
        LunaHaptics.light()
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        composerFocused = false
        draftText = ""; pendingImages = []; pendingFiles = []; pendingQuote = nil

        // 非阻塞发送：立即清空输入框，纯文字与附件上传在后台独立执行，绝不锁死后续输入与连发
        Task {
            if await onSend(composedText, imgs, files) != nil {
                if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draftText = rawText }
                if pendingQuote == nil, let quote { pendingQuote = quote }
                if pendingImages.isEmpty && !imgs.isEmpty { pendingImages = imgs }
                if pendingFiles.isEmpty && !files.isEmpty { pendingFiles = files }
            }
        }
    }

    #if os(macOS)
    private func handleMacDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !validProviders.isEmpty else { return false }
        Task {
            isPreparingAttachment = true
            attachmentNotice = nil
            defer { isPreparingAttachment = false }
            var added = false
            var failedNote: String? = nil
            for provider in validProviders {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let data = item as? Data, let decoded = URL(dataRepresentation: data, relativeTo: nil) {
                            continuation.resume(returning: decoded)
                        } else if let direct = item as? URL {
                            continuation.resume(returning: direct)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                guard let url else { continue }
                let ext = url.pathExtension.lowercased()
                let isImageExt = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"].contains(ext)
                if isImageExt {
                    let maxImageBytes = LunaPendingChatFile.maxAttachmentBytes
                    let loadResult: Result<LunaPendingChatImage, LunaPendingChatFile.LoadError> = await Task.detached(priority: .userInitiated) {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        let filename = url.lastPathComponent
                        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                           size > maxImageBytes {
                            return .failure(.tooLarge(filename: filename, maxMB: maxImageBytes / (1024 * 1024)))
                        }
                        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                            return .failure(.unreadable(filename))
                        }
                        guard !data.isEmpty else {
                            return .failure(.empty(filename))
                        }
                        if data.count > maxImageBytes {
                            return .failure(.tooLarge(filename: filename, maxMB: maxImageBytes / (1024 * 1024)))
                        }
                        if let thumb = LunaChatImageMemoryCache.downsampledThumbnail(from: data, maxPixelSize: 1600),
                           let img = LunaPendingChatImage.from(image: thumb) {
                            return .success(img)
                        }
                        if let fallback = UIImage(data: data).flatMap({ LunaPendingChatImage.from(image: $0) }) {
                            return .success(fallback)
                        }
                        return .failure(.unreadable(filename))
                    }.value
                    switch loadResult {
                    case .success(let pending):
                        pendingImages.append(pending)
                        added = true
                    case .failure(let err):
                        failedNote = APIClient.friendlyErrorMessage(err, fallback: "拖入的图片暂时无法读取，请改用「+」选择图片。")
                    }
                } else {
                    switch await LunaPendingChatFile.fromSecurityScopedURLAsync(url) {
                    case .success(let file):
                        pendingFiles.append(file)
                        added = true
                    case .failure(let err):
                        failedNote = APIClient.friendlyErrorMessage(err, fallback: "拖入的文件暂时无法读取，请改用「+」选择文件。")
                    }
                }
            }
            if let failedNote { attachmentNotice = failedNote }
            if added { composerFocused = true }
        }
        return true
    }
    #endif
}

// MARK: - 乐观气泡投递状态微胶囊（已插话 / 排队中·立刻插队·撤回 / 没发出去·重试）

struct LunaOutboundStatusBadgeView: View {
    let botId: String
    let threadId: String
    let messageId: String
    var showSteerButton: Bool = true

    private var maus = LunaMausBotStore.shared
    private var deliveryState: LunaOutboundDeliveryState? {
        maus.threadState(for: threadId).outboundState(for: messageId)
    }

    var body: some View {
        if let state = deliveryState {
            HStack(spacing: 6) {
                switch state {
                case .sending:
                    Text("发送中…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LunaColors.tertiaryText)
                case .steered:
                    Label("已插话", systemImage: "bolt.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(LunaColors.accent.opacity(0.12), in: Capsule())
                case .queued(let queueId):
                    HStack(spacing: 6) {
                        Label("已接住 · 排队中", systemImage: "clock.badge.checkmark")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                        if showSteerButton {
                            Button("立刻插队") {
                                Task {
                                    await maus.steerQueuedMessage(
                                        botId: botId,
                                        threadId: threadId,
                                        localMessageId: messageId,
                                        queueId: queueId
                                    )
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .buttonStyle(.plain)
                        }
                        Button("撤回") {
                            Task {
                                await maus.cancelQueuedMessage(
                                    botId: botId,
                                    threadId: threadId,
                                    localMessageId: messageId,
                                    queueId: queueId
                                )
                            }
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LunaColors.tertiaryText)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LunaColors.surfaceElevated.opacity(0.9), in: Capsule())
                case .failed:
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.danger)
                        Text("没发出去")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.danger)
                        Button("重试") {
                            maus.retryFailedOutboxMessage(threadId: threadId, localMessageId: messageId)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LunaColors.danger.opacity(0.10), in: Capsule())
                }
            }
        }
    }
}

#if os(iOS)
private struct LunaChatDocumentScannerView: UIViewControllerRepresentable {
    let onScanCompleted: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: LunaChatDocumentScannerView
        init(parent: LunaChatDocumentScannerView) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            for idx in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: idx))
            }
            parent.onScanCompleted(images)
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
        }
    }
}
#endif
