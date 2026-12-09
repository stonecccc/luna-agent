#if os(macOS)
import AppKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 唯一视觉签名：双层光学悬浮输入舱（macOS 26 Liquid Glass / 14-15 .regularMaterial，零常驻快捷键废话）

struct MacComposerExternalDrop: Identifiable {
    let id = UUID()
    let payload: MacComposerPastedPayload
}

struct MacQueuedFollowUpItem: Identifiable, Equatable {
    let id: UUID
    let text: String
    let images: [LunaPendingChatImage]
    let files: [LunaPendingChatFile]
    let createdAt: Date

    init(
        id: UUID = UUID(),
        text: String,
        images: [LunaPendingChatImage] = [],
        files: [LunaPendingChatFile] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.images = images
        self.files = files
        self.createdAt = createdAt
    }

    static func == (lhs: MacQueuedFollowUpItem, rhs: MacQueuedFollowUpItem) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text && lhs.images.count == rhs.images.count && lhs.files.count == rhs.files.count
    }

    var summaryLine: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        let attCount = images.count + files.count
        if !trimmed.isEmpty {
            return attCount > 0 ? "\(trimmed)（含 \(attCount) 个附件）" : trimmed
        }
        if !images.isEmpty && !files.isEmpty {
            return "已选 \(images.count) 张图片、\(files.count) 个文件"
        }
        if !images.isEmpty {
            return "已选 \(images.count) 张图片"
        }
        if !files.isEmpty {
            return "已选 \(files.count) 个文件"
        }
        return "待发送追问"
    }
}

/// 输入舱顶部极简「排队追问条」（参考 Codex Queue/Steer：运行中追问可视化停靠，支持一键插队或撤回）
struct MacQueuedFollowUpsBar: View {
    let items: [MacQueuedFollowUpItem]
    let onSteer: (MacQueuedFollowUpItem) -> Void
    let onRemove: (MacQueuedFollowUpItem) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("排队等待中（\(items.count)）· 上一轮结束后自动发送")
                    .font(MacTypography.badge)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            VStack(spacing: 4) {
                ForEach(Array(items.prefix(3))) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(width: 5, height: 5)

                        Text(item.summaryLine)
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.label)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 6)

                        Button {
                            onSteer(item)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("插队")
                                    .font(MacTypography.badge)
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(scheme == .dark ? 0.16 : 0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("不等上一轮，立即插队发出")
                        .accessibilityLabel("立即插队发送")

                        Button {
                            onRemove(item)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                                .macNativeHover(cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                        .help("撤回这条排队追问")
                        .accessibilityLabel("撤回排队追问")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                }

                if items.count > 3 {
                    Text("还有 \(items.count - 3) 条追问在队列中")
                        .font(MacTypography.badge)
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 25)
                        .padding(.top, 1)
                }
            }
            .padding(.bottom, 8)
        }
        .background(
            Color.primary.opacity(scheme == .dark ? 0.06 : 0.035),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
        )
    }
}

struct MacFloatingComposerDock: View {
    let placeholder: String
    let isBusy: Bool
    let isSending: Bool
    var focusRequestToken: Int = 0
    @Binding var pendingQuote: LunaChatQuoteDraft?
    var textInjection: LunaComposerTextInjection? = nil
    var draftReplacement: LunaComposerTextInjection? = nil
    var externalDrop: MacComposerExternalDrop? = nil
    var modelDisplayText: String? = nil
    var onModelCapsuleTap: (() -> Void)? = nil
    var queuedFollowUps: [MacQueuedFollowUpItem] = []
    var onSteerQueuedItem: ((MacQueuedFollowUpItem) -> Void)? = nil
    var onRemoveQueuedItem: ((MacQueuedFollowUpItem) -> Void)? = nil
    var onQueueFollowUp: ((_ text: String, _ images: [LunaPendingChatImage], _ files: [LunaPendingChatFile]) -> Void)? = nil
    var onDraftTextChanged: ((String) -> Void)? = nil
    var onMentionTriggerTap: (() -> Void)? = nil
    var onStartVoiceCall: (() -> Void)? = nil
    let onInterrupt: () -> Void
    let onSend: (_ text: String, _ images: [LunaPendingChatImage], _ files: [LunaPendingChatFile]) async -> String?

    @Environment(\.colorScheme) private var scheme
    private var router = AppRouter.shared

    @State private var draftText = ""
    @State private var editorHeight: CGFloat = 36
    @State private var pendingImages: [LunaPendingChatImage] = []
    @State private var pendingFiles: [LunaPendingChatFile] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var isUploading = false
    @State private var isPreparingAttachment = false
    @State private var attachmentNotice: String? = nil
    @State private var isDropTargeted = false
    @State private var composerFocused = false
    @State private var internalFocusToken = 0

    private var composerNSFont: NSFont {
        NSFont.systemFont(ofSize: max(12, 15 * CGFloat(router.macFontScale)), weight: .regular)
    }

    private var hasDraftContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pendingImages.isEmpty
            || !pendingFiles.isEmpty
    }

    private var canSend: Bool {
        hasDraftContent
    }

    var body: some View {
        VStack(spacing: 8) {
            if !queuedFollowUps.isEmpty, let onSteerQueuedItem, let onRemoveQueuedItem {
                MacQueuedFollowUpsBar(
                    items: queuedFollowUps,
                    onSteer: onSteerQueuedItem,
                    onRemove: onRemoveQueuedItem
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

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
                            .font(.system(size: 13))
                            .foregroundStyle(MacNativeColors.systemOrange)
                        Text(notice)
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.label)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button { attachmentNotice = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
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

                // 上层：AppKit NSTextView 原生输入区（支持 Cmd+V 粘贴截屏/网页图/Finder 文件、拖拽、中文 IME 防误发、1–7 行平滑增高）
                MacComposerTextView(
                    text: $draftText,
                    measuredHeight: $editorHeight,
                    isFocused: $composerFocused,
                    placeholder: placeholder,
                    font: composerNSFont,
                    minHeight: 36,
                    maxHeight: 168,
                    returnSendsMessage: router.macReturnSendsMessage,
                    focusRequestToken: focusRequestToken &+ internalFocusToken,
                    onSubmit: {
                        guard canSend else { return }
                        sendNow()
                    },
                    onPastePayload: { payload in
                        enqueuePastedPayload(payload)
                    },
                    onDropTargetedChanged: { targeted in
                        isDropTargeted = targeted
                    }
                )
                .frame(height: editorHeight)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)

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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
                            .contentShape(Circle())
                            .macNativeHover(cornerRadius: 17)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("添加文件、图片或视频附件")
                    .accessibilityLabel("添加附件")

                    if let onMentionTriggerTap {
                        Button(action: onMentionTriggerTap) {
                            Image(systemName: "at")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .frame(width: 34, height: 34)
                                .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Circle())
                                .contentShape(Circle())
                                .macNativeHover(cornerRadius: 17)
                        }
                        .buttonStyle(.plain)
                        .help("点名指定某位助手")
                        .accessibilityLabel("点名助手")
                    }

                    if let modelDisplayText, !modelDisplayText.isEmpty, let onModelCapsuleTap {
                        Button(action: onModelCapsuleTap) {
                            HStack(spacing: 4) {
                                Text(modelDisplayText)
                                    .font(MacTypography.metadataMedium)
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .frame(maxWidth: 168)
                            .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())
                            .contentShape(Capsule())
                            .macNativeHover(cornerRadius: 15)
                        }
                        .buttonStyle(.plain)
                        .help("快速切换当前模型")
                        .accessibilityLabel("当前模型 \(modelDisplayText)，点击切换")
                    }

                    Spacer(minLength: 8)

                    trailingActionButton
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
            .macFloatingControlSurface(
                in: RoundedRectangle(cornerRadius: 22, style: .continuous),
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
            .onDrop(of: [.fileURL, .image, .png, .tiff], isTargeted: $isDropTargeted) { providers in
                handleDroppedProviders(providers)
            }
            }
        }
        .frame(maxWidth: MacTypography.composerMaxWidth)
        .padding(.horizontal, MacTypography.readingHorizontalPadding)
        .padding(.bottom, 16)
        .onChange(of: draftText) { _, newValue in
            onDraftTextChanged?(newValue)
        }
        .onChange(of: pendingQuote?.id) { _, newId in
            if newId != nil { internalFocusToken &+= 1 }
        }
        .onChange(of: textInjection?.id) { _, _ in
            guard let injection = textInjection else { return }
            if injection.replaceTrailingAt, let range = draftText.range(of: "@", options: .backwards) {
                draftText.replaceSubrange(range.lowerBound..<draftText.endIndex, with: injection.text)
            } else {
                draftText += injection.text
            }
            internalFocusToken &+= 1
        }
        .onChange(of: draftReplacement?.id) { _, _ in
            guard let replacement = draftReplacement else { return }
            draftText = replacement.text
            internalFocusToken &+= 1
        }
        .onChange(of: externalDrop?.id) { _, _ in
            guard let dropped = externalDrop else { return }
            enqueuePastedPayload(dropped.payload)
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
                if added { internalFocusToken &+= 1 }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item, .movie, .mpeg4Movie, .quickTimeMovie, .video],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                enqueuePastedPayload(.fileURLs(urls))
            }
        }
    }

    @ViewBuilder
    private var trailingActionButton: some View {
        if isBusy && hasDraftContent {
            // Codex 风格：AI 回复中打字不覆盖停止键，并排保留「停止 ■」+「排队发 ↑」
            HStack(spacing: 6) {
                Button(action: onInterrupt) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(MacNativeColors.label)
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Circle())
                        .contentShape(Circle())
                        .macNativeHover(cornerRadius: 16)
                }
                .buttonStyle(.plain)
                .help("停止当前回复")
                .accessibilityLabel("停止当前回复")

                Button(action: sendNow) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(width: 32, height: 32)
                        .background(scheme == .dark ? Color.white : Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(onQueueFollowUp != nil ? "加入排队，上一轮结束后自动发送" : "立即插话发送")
                .accessibilityLabel("排队发送")
            }
        } else if isBusy && !hasDraftContent {
            Button(action: onInterrupt) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(width: 34, height: 34)
                    .background(scheme == .dark ? Color.white : Color.primary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("停止当前回复")
            .accessibilityLabel("停止当前回复")
        } else if !hasDraftContent, let onStartVoiceCall {
            Button(action: onStartVoiceCall) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
                    .contentShape(Circle())
                    .macNativeHover(cornerRadius: 17)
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
                Image(systemName: "arrow.up")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(activeFg)
                    .frame(width: 30, height: 30)
                    .background(activeBg, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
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

        if isBusy, let onQueueFollowUp {
            onQueueFollowUp(composedText, imgs, files)
            return
        }

        // 非阻塞发送：立即清空输入框，后台并发投递，绝不锁死发送键或出现沙漏
        Task {
            if await onSend(composedText, imgs, files) != nil {
                if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draftText = rawText }
                if pendingQuote == nil, let quote { pendingQuote = quote }
                if pendingImages.isEmpty && !imgs.isEmpty { pendingImages = imgs }
                if pendingFiles.isEmpty && !files.isEmpty { pendingFiles = files }
            }
        }
    }

    private func enqueuePastedPayload(_ payload: MacComposerPastedPayload) {
        Task { @MainActor in
            isPreparingAttachment = true
            attachmentNotice = nil
            defer { isPreparingAttachment = false }
            var added = false
            var failedNote: String? = nil

            switch payload {
            case .imageData(let data, let suggestedName):
                let maxImageBytes = LunaPendingChatFile.maxAttachmentBytes
                if data.count > maxImageBytes {
                    failedNote = "图片超过大小上限（\(maxImageBytes / (1024 * 1024))MB），请压缩后再发。"
                } else if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: suggestedName) {
                    pendingImages.append(pending)
                    added = true
                } else {
                    failedNote = "剪贴板里的图片暂时无法读取，请保存为文件后重试。"
                }
            case .fileURLs(let urls):
                let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp"]
                let maxImageBytes = LunaPendingChatFile.maxAttachmentBytes
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    if imageExts.contains(ext) {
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
                            if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: filename) {
                                return .success(pending)
                            }
                            return .failure(.unreadable(filename))
                        }.value
                        switch loadResult {
                        case .success(let pending):
                            pendingImages.append(pending)
                            added = true
                        case .failure(let err):
                            failedNote = APIClient.friendlyErrorMessage(err, fallback: "图片暂时无法读取，请改用附件按钮选择。")
                        }
                    } else {
                        switch await LunaPendingChatFile.fromSecurityScopedURLAsync(url) {
                        case .success(let file):
                            pendingFiles.append(file)
                            added = true
                        case .failure(let err):
                            failedNote = APIClient.friendlyErrorMessage(err, fallback: "文件暂时无法读取，请改用附件按钮选择。")
                        }
                    }
                }
            }

            if let failedNote { attachmentNotice = failedNote }
            if added { internalFocusToken &+= 1 }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let accepted = providers.filter { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.png.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        guard !accepted.isEmpty else { return false }
        Task {
            var collectedURLs: [URL] = []
            for provider in accepted {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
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
                    if let url {
                        collectedURLs.append(url)
                        continue
                    }
                }

                let imageTypeId: String? = {
                    if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) { return UTType.png.identifier }
                    if provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier) { return UTType.tiff.identifier }
                    if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) { return UTType.image.identifier }
                    return nil
                }()
                if let typeId = imageTypeId {
                    let data: Data? = await withCheckedContinuation { continuation in
                        provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
                            continuation.resume(returning: data)
                        }
                    }
                    if let data, !data.isEmpty {
                        let ext = (typeId == UTType.png.identifier) ? "png" : "tiff"
                        enqueuePastedPayload(.imageData(data, suggestedName: "dropped_\(Int(Date().timeIntervalSince1970)).\(ext)"))
                    }
                }
            }
            if !collectedURLs.isEmpty {
                enqueuePastedPayload(.fileURLs(collectedURLs))
            }
        }
        return true
    }
}
#endif
