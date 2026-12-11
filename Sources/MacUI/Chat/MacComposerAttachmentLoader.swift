#if os(macOS)
    import AppKit
    import SwiftUI
    import UniformTypeIdentifiers

    // MARK: - 输入舱附件粘贴/拖拽加载器（从 MacFloatingComposerDock 拆出以保持单函数低复杂度）

    enum MacComposerAttachmentLoader {
        private static let imageExtensions: Set<String> = [
            "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp",
        ]

        struct BatchOutcome {
            var images: [LunaPendingChatImage] = []
            var files: [LunaPendingChatFile] = []
            var failedNote: String?
            var hasAdded: Bool { !images.isEmpty || !files.isEmpty }
        }

        static func readClipboardPayload() -> MacComposerPastedPayload? {
            let pb = NSPasteboard.general
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               !urls.isEmpty
            {
                return .fileURLs(urls)
            }
            if let png = pb.data(forType: .png), !png.isEmpty {
                return .imageData(png, suggestedName: "clipboard_\(Int(Date().timeIntervalSince1970)).png")
            }
            if let tiff = pb.data(forType: .tiff), !tiff.isEmpty {
                return .imageData(tiff, suggestedName: "clipboard_\(Int(Date().timeIntervalSince1970)).tiff")
            }
            return nil
        }

        static func loadPayload(_ payload: MacComposerPastedPayload) async -> BatchOutcome {
            switch payload {
            case let .imageData(data, suggestedName):
                await loadImageData(data, suggestedName: suggestedName)
            case let .fileURLs(urls):
                await loadFileURLs(urls)
            }
        }

        private static func loadImageData(_ data: Data, suggestedName: String) async -> BatchOutcome {
            var out = BatchOutcome()
            let maxImageBytes = LunaPendingChatFile.maxAttachmentBytes
            if data.count > maxImageBytes {
                out.failedNote = "图片超过大小上限（\(maxImageBytes / (1024 * 1024))MB），请压缩后再发。"
            } else if let pending = await LunaPendingChatImage.fromDataAsync(data, filename: suggestedName) {
                out.images.append(pending)
            } else {
                out.failedNote = "剪贴板里的图片暂时无法读取，请保存为文件后重试。"
            }
            return out
        }

        private static func loadFileURLs(_ urls: [URL]) async -> BatchOutcome {
            var out = BatchOutcome()
            for url in urls {
                if imageExtensions.contains(url.pathExtension.lowercased()) {
                    switch await loadImageFileURL(url) {
                    case let .success(pending): out.images.append(pending)
                    case let .failure(err):
                        out.failedNote = APIClient.friendlyErrorMessage(err, fallback: "图片暂时无法读取，请改用附件按钮选择。")
                    }
                } else {
                    switch await LunaPendingChatFile.fromSecurityScopedURLAsync(url) {
                    case let .success(file): out.files.append(file)
                    case let .failure(err):
                        out.failedNote = APIClient.friendlyErrorMessage(err, fallback: "文件暂时无法读取，请改用附件按钮选择。")
                    }
                }
            }
            return out
        }

        private static func loadImageFileURL(_ url: URL) async
            -> Result<LunaPendingChatImage, LunaPendingChatFile.LoadError>
        {
            let maxImageBytes = LunaPendingChatFile.maxAttachmentBytes
            return await Task.detached(priority: .userInitiated) {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let filename = url.lastPathComponent
                if let size = (try? FileManager.default
                    .attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                    size > maxImageBytes
                {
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
        }

        static func filterAcceptedDropProviders(_ providers: [NSItemProvider]) -> [NSItemProvider] {
            providers.filter { provider in
                provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.png.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
            }
        }

        static func collectDroppedPayloads(from providers: [NSItemProvider]) async -> [MacComposerPastedPayload] {
            var payloads: [MacComposerPastedPayload] = []
            var collectedURLs: [URL] = []
            for provider in providers {
                if let url = await loadFileURL(from: provider) {
                    collectedURLs.append(url)
                } else if let imagePayload = await loadImagePayload(from: provider) {
                    payloads.append(imagePayload)
                }
            }
            if !collectedURLs.isEmpty {
                payloads.append(.fileURLs(collectedURLs))
            }
            return payloads
        }

        private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
            return await withCheckedContinuation { continuation in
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
        }

        private static func loadImagePayload(from provider: NSItemProvider) async -> MacComposerPastedPayload? {
            let candidates = [UTType.png.identifier, UTType.tiff.identifier, UTType.image.identifier]
            guard let typeId = candidates.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
                return nil
            }
            let data: Data? = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            guard let data, !data.isEmpty else { return nil }
            let ext = (typeId == UTType.png.identifier) ? "png" : "tiff"
            return .imageData(data, suggestedName: "dropped_\(Int(Date().timeIntervalSince1970)).\(ext)")
        }
    }

    // MARK: - 对话欢迎舞台与点名浮层（从 MacChatCanvasView 拆出保持单文件清爽）

    struct MacChatEmptyWelcomeStage: View {
        let bot: LunaMausBot
        let botDisplayName: String
        let isPrimaryBot: Bool
        let quickSuggestions: [String]
        let onTapPrimaryAvatar: () -> Void
        let onSelectSuggestion: (String) -> Void

        @Environment(\.colorScheme) private var scheme

        var body: some View {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    if isPrimaryBot {
                        Button(action: onTapPrimaryAvatar) {
                            MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 44)
                        }
                        .buttonStyle(.plain)
                        .help("点击切换主助手形象")
                        .accessibilityLabel("切换主助手形象")
                    } else {
                        MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 44)
                    }
                    Text(isPrimaryBot ? "有什么可以帮您？" : "直接和 \(botDisplayName) 开始")
                        .font(MacTypography.welcomeTitle)
                        .tracking(-0.3)
                        .foregroundStyle(MacNativeColors.label)
                    if !bot.roleSummary.isEmpty {
                        Text(bot.roleSummary)
                            .font(.system(size: 13))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 10)], spacing: 10) {
                    ForEach(quickSuggestions, id: \.self) { prompt in
                        Button {
                            onSelectSuggestion(prompt)
                        } label: {
                            HStack(spacing: 8) {
                                Text(prompt)
                                    .font(MacTypography.controlLabel)
                                    .foregroundStyle(MacNativeColors.label)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                Color.primary.opacity(scheme == .dark ? 0.045 : 0.03),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(MacNativeColors.separator.opacity(0.45), lineWidth: 0.5)
                            )
                            .macNativeHover(cornerRadius: 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 660)
            }
            .padding(.horizontal, MacTypography.readingHorizontalPadding)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
    }

    struct MacChatMentionPickerPopover: View {
        let bots: [LunaMausBot]
        let onSelectBot: (LunaMausBot) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("点名同事")
                    .font(MacTypography.sidebarSection)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(bots) { candidate in
                            Button {
                                onSelectBot(candidate)
                            } label: {
                                HStack(spacing: 8) {
                                    MacCleanBotAvatar(bot: candidate, size: 18)
                                    Text(candidate.name)
                                        .font(.system(size: 13))
                                        .foregroundStyle(MacNativeColors.label)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                                .macNativeHover(cornerRadius: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
            }
            .frame(width: 220, height: 260)
        }
    }
#endif
