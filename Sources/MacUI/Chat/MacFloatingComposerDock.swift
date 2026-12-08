#if os(macOS)
import AppKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 唯一视觉签名：双层光学悬浮输入舱（macOS 26 Liquid Glass / 14-15 .regularMaterial，零常驻快捷键废话）

struct MacFloatingComposerDock: View {
    let placeholder: String
    let isBusy: Bool
    let isSending: Bool
    var focusRequestToken: Int = 0
    @Binding var pendingQuote: LunaChatQuoteDraft?
    var textInjection: LunaComposerTextInjection? = nil
    var onDraftTextChanged: ((String) -> Void)? = nil
    var onMentionTriggerTap: (() -> Void)? = nil
    var onStartVoiceCall: (() -> Void)? = nil
    let onInterrupt: () -> Void
    let onSend: (_ text: String, _ images: [LunaPendingChatImage], _ files: [LunaPendingChatFile]) async -> String?

    @Environment(\.colorScheme) private var scheme
    private var router = AppRouter.shared

    @State private var draftText = ""
    @State private var pendingImages: [LunaPendingChatImage] = []
    @State private var pendingFiles: [LunaPendingChatFile] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var isUploading = false
    @State private var isPreparingAttachment = false
    @State private var attachmentNotice: String? = nil
    @State private var isDropTargeted = false
    @FocusState private var composerFocused: Bool

    private var isIMEMarkedTextActive: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder as? NSTextInputClient else { return false }
        return responder.hasMarkedText()
    }

    private var hasDraftContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pendingImages.isEmpty
            || !pendingFiles.isEmpty
    }

    private var canSend: Bool {
        hasDraftContent && !isUploading && !isSending
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let quote = pendingQuote {
                    LunaChatQuotePreviewBar(quote: quote) {
                        withAnimation(.easeOut(duration: 0.16)) { pendingQuote = nil }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }

                if isPreparingAttachment {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在准备附件…")
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                }

                if let notice = attachmentNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(MacNativeColors.systemOrange)
                        Text(notice)
                            .font(.system(size: 12))
                            .foregroundStyle(MacNativeColors.label)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button { attachmentNotice = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MacNativeColors.systemOrange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }

                LunaPendingAttachmentsStrip(images: $pendingImages, files: $pendingFiles)

                // 上层：纯净无干扰多行输入区（1–7 行自适应）
                TextField(placeholder, text: $draftText, axis: .vertical)
                    .lineLimit(1...7)
                    .textFieldStyle(.plain)
                    .font(MacTypography.body)
                    .foregroundStyle(MacNativeColors.label)
                    .focused($composerFocused)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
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

                // 下层：对称圆形控制条（左侧「+」附件与右侧「↑」发送键 30×30 等大、边距与圆角同心对齐）
                HStack(alignment: .center, spacing: 6) {
                    Menu {
                        Button { showFileImporter = true } label: {
                            Label("选择文件或视频", systemImage: "paperclip")
                        }
                        Button { showPhotoPicker = true } label: {
                            Label("从相册选择照片", systemImage: "photo.on.rectangle.angled")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 30, height: 30)
                            .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
                            .contentShape(Circle())
                            .macNativeHover(cornerRadius: 15)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("添加文件、图片或视频附件")
                    .accessibilityLabel("添加附件")

                    if let onMentionTriggerTap {
                        Button(action: onMentionTriggerTap) {
                            Image(systemName: "at")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .frame(width: 30, height: 30)
                                .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Circle())
                                .contentShape(Circle())
                                .macNativeHover(cornerRadius: 15)
                        }
                        .buttonStyle(.plain)
                        .help("点名指定某位助手")
                        .accessibilityLabel("点名助手")
                    }

                    Spacer(minLength: 8)

                    trailingActionButton
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
            .macFloatingControlSurface(
                in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                isFocused: composerFocused,
                isDropTargeted: isDropTargeted
            )
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.accentColor.opacity(0.08))
                        .overlay {
                            Label("松开即可添加附件", systemImage: "arrow.down.doc")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDroppedProviders(providers)
            }
        }
        .frame(maxWidth: MacTypography.composerMaxWidth)
        .padding(.horizontal, MacTypography.readingHorizontalPadding)
        .padding(.bottom, 16)
        .onChange(of: draftText) { _, newValue in
            onDraftTextChanged?(newValue)
        }
        .onChange(of: focusRequestToken) { _, _ in
            composerFocused = true
        }
        .onChange(of: pendingQuote?.id) { _, newId in
            if newId != nil { composerFocused = true }
        }
        .onChange(of: textInjection?.id) { _, _ in
            guard let injection = textInjection else { return }
            if injection.replaceTrailingAt, let range = draftText.range(of: "@", options: .backwards) {
                draftText.replaceSubrange(range.lowerBound..<draftText.endIndex, with: injection.text)
            } else {
                draftText += injection.text
            }
            composerFocused = true
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItems, maxSelectionCount: 6, matching: .any(of: [.images, .videos]))
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                isPreparingAttachment = true
                attachmentNotice = nil
                defer { isPreparingAttachment = false }
                var added = false
                var failedNote: String? = nil
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let pending = await Task.detached(priority: .userInitiated, operation: {
                           if let thumb = LunaChatImageMemoryCache.downsampledThumbnail(from: data, maxPixelSize: 1600),
                              let img = LunaPendingChatImage.from(image: thumb) {
                               return img
                           }
                           return UIImage(data: data).flatMap { LunaPendingChatImage.from(image: $0) }
                       }).value {
                        pendingImages.append(pending)
                        added = true
                    } else {
                        failedNote = "部分所选媒体未能读取，请改用「选择文件」重试。"
                    }
                }
                selectedPhotoItems = []
                if let failedNote { attachmentNotice = failedNote }
                if added { composerFocused = true }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item, .movie, .mpeg4Movie, .quickTimeMovie, .video],
            allowsMultipleSelection: true
        ) { result in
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
                            pendingFiles.append(file)
                            added = true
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

    @ViewBuilder
    private var trailingActionButton: some View {
        if isBusy && !hasDraftContent {
            Button(action: onInterrupt) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(width: 30, height: 30)
                    .background(scheme == .dark ? Color.white : Color.primary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("停止当前回复")
            .accessibilityLabel("停止当前回复")
        } else if !hasDraftContent, let onStartVoiceCall {
            Button(action: onStartVoiceCall) {
                Image(systemName: "waveform")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
                    .contentShape(Circle())
                    .macNativeHover(cornerRadius: 15)
            }
            .buttonStyle(.plain)
            .help("实时语音通话")
            .accessibilityLabel("实时语音通话")
        } else {
            let activeBg: Color = {
                if !canSend { return Color.primary.opacity(scheme == .dark ? 0.10 : 0.06) }
                return scheme == .dark ? Color.white : Color.accentColor
            }()
            let activeFg: Color = {
                if !canSend { return MacNativeColors.tertiaryLabel }
                return scheme == .dark ? Color.black : Color.white
            }()

            Button(action: sendNow) {
                Image(systemName: (isUploading || isSending) ? "hourglass" : "arrow.up")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(activeFg)
                    .frame(width: 30, height: 30)
                    .background(activeBg, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .help(router.macReturnSendsMessage ? "发送 (↩) · 换行 (⇧↩)" : "发送 (⌘↩)")
            .accessibilityLabel("发送消息")
        }
    }

    private func sendNow() {
        let rawText = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let imgs = pendingImages
        let files = pendingFiles
        guard !rawText.isEmpty || !imgs.isEmpty || !files.isEmpty else { return }
        let quote = pendingQuote
        let composedText = quote?.composeMarkdown(with: rawText) ?? rawText
        draftText = ""
        pendingImages = []
        pendingFiles = []
        pendingQuote = nil
        isUploading = !imgs.isEmpty || !files.isEmpty

        Task {
            defer { isUploading = false }
            if await onSend(composedText, imgs, files) != nil {
                if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draftText = rawText }
                if pendingQuote == nil, let quote { pendingQuote = quote }
                if pendingImages.isEmpty && !imgs.isEmpty { pendingImages = imgs }
                if pendingFiles.isEmpty && !files.isEmpty { pendingFiles = files }
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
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
                        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else {
                            return .failure(.unreadable(filename))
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
                        failedNote = APIClient.friendlyErrorMessage(err, fallback: "拖入的图片暂时无法读取，请改用附件按钮选择。")
                    }
                } else {
                    switch await LunaPendingChatFile.fromSecurityScopedURLAsync(url) {
                    case .success(let file):
                        pendingFiles.append(file)
                        added = true
                    case .failure(let err):
                        failedNote = APIClient.friendlyErrorMessage(err, fallback: "拖入的文件暂时无法读取，请改用附件按钮选择。")
                    }
                }
            }
            if let failedNote { attachmentNotice = failedNote }
            if added { composerFocused = true }
        }
        return true
    }
}
#endif
