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
import UniformTypeIdentifiers


// MARK: - 5. 下行通用文件与视频附件卡片

struct LunaChatBubbleFilesView: View, Equatable {
    static func == (lhs: LunaChatBubbleFilesView, rhs: LunaChatBubbleFilesView) -> Bool {
        lhs.files == rhs.files
    }

    let files: [LunaChatAttachmentItem]
    @State private var previewURL: URL? = nil
    @State private var downloadingId: String? = nil
    @State private var downloadProgressById: [String: LunaMediaDownloadProgress] = [:]
    @State private var downloadErrorById: [String: String] = [:]
    @State private var videoThumbsById: [String: UIImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(files, id: \.stableIdentity) { file in
                let isDl = downloadingId == file.id, prog = downloadProgressById[file.id], errMsg = downloadErrorById[file.id]
                VStack(alignment: .leading, spacing: 6) {
                    if file.isVideo {
                        LunaInlineVideoPlayerCard(file: file, thumbnail: videoThumbsById[file.id])
                            .task(id: "vthumb-\(file.stableIdentity)") {
                                await loadVideoThumbnailIfNeeded(file)
                            }
                    } else {
                        Button { Task { await openFile(file) } } label: {
                            HStack(spacing: 10) {
                                Image(systemName: file.iconName).font(.title3).foregroundStyle(LunaColors.accent)
                                    .frame(width: 34, height: 34).background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(2).multilineTextAlignment(.leading)
                                    HStack(spacing: 6) {
                                        if let sz = file.sizeBytes, sz > 0 { Text(LunaAttachmentFormatters.byteSize(sz)).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                                        let subtitle: String = {
                                            if isDl {
                                                if let prog, prog.totalBytes > 0 {
                                                    return "\(prog.isResumed ? "续传下载" : "下载中") \(prog.percentInt)%"
                                                }
                                                return "下载中…"
                                            }
                                            if LunaMarkdownDocumentDetector.isMarkdownFile(name: file.name, mimeType: file.mimeType, urlOrPath: file.urlOrPath) {
                                                return "点按排版阅读"
                                            }
                                            return "点按预览或分享"
                                        }()
                                        Text(subtitle).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.accent)
                                    }
                                }
                                Spacer(minLength: 4)
                                if isDl { ProgressView().controlSize(.small) }
                                else { Image(systemName: errMsg != nil ? "arrow.clockwise.circle.fill" : "arrow.down.circle").font(.subheadline).foregroundStyle(errMsg != nil ? LunaColors.warning : LunaColors.accent) }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .frame(maxWidth: 260, minHeight: LunaChatFileCardStabilityPolicy.fileCardMinHeight, alignment: .leading)
                            .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(alignment: .bottom) {
                                if isDl, let prog, prog.totalBytes > 0 {
                                    ProgressView(value: prog.fraction)
                                        .tint(LunaColors.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.bottom, 3)
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.45), lineWidth: 0.7))
                        }.buttonStyle(.plain)

                        if let errMsg {
                            HStack(spacing: 8) {
                                Text(errMsg).font(.caption2).foregroundStyle(LunaColors.danger)
                                Button("继续下载") { Task { await openFile(file) } }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                            }.padding(.horizontal, 4)
                        }
                    }
                }
            }
        }
        .geometryGroup()
        #if os(iOS)
        .sheet(isPresented: Binding(get: { previewURL != nil }, set: { if !$0 { previewURL = nil } })) {
            if let url = previewURL { LunaQuickLookPreviewSheet(url: url).ignoresSafeArea() }
        }
        #else
        .quickLookPreview($previewURL)
        #endif
    }

    private func loadVideoThumbnailIfNeeded(_ file: LunaChatAttachmentItem) async {
        let key = "vthumb:\(file.cacheKey)"
        if let cached = LunaChatImageMemoryCache.shared.image(for: key) {
            if videoThumbsById[file.id] !== cached { videoThumbsById[file.id] = cached }
            return
        }
        let localURL = LunaAttachmentDownloader.localCacheURL(for: file)
        let localExists = await Task.detached(priority: .utility) {
            FileManager.default.fileExists(atPath: localURL.path)
        }.value
        if localExists,
           let localThumb = await LunaVideoThumbnailExtractor.extract(from: localURL, maxDimension: 480).thumbnail {
            LunaChatImageMemoryCache.shared.set(localThumb, for: key)
            videoThumbsById[file.id] = localThumb
            return
        }
        guard let res = try? await LunaAttachmentDownloader.fetchThumbnailData(for: file, width: 480),
              let img = await Task.detached(priority: .utility, operation: { LunaChatImageMemoryCache.downsampledThumbnail(from: res.data, maxPixelSize: 480) }).value else { return }
        LunaChatImageMemoryCache.shared.set(img, for: key); videoThumbsById[file.id] = img
    }

    private func openFile(_ file: LunaChatAttachmentItem) async {
        guard downloadingId != file.id else { return }
        downloadingId = file.id; downloadErrorById[file.id] = nil
        defer { downloadingId = nil }
        do {
            let res = try await LunaAttachmentDownloader.fetchOriginalWithRangeResume(for: file) { prog in
                Task { @MainActor in downloadProgressById[file.id] = prog }
            }
            downloadProgressById[file.id] = nil
            if LunaMarkdownDocumentDetector.isMarkdownFile(name: file.name, mimeType: file.mimeType, urlOrPath: file.urlOrPath) {
                LunaMarkdownReaderPresenter.shared.openLocalFile(url: res.localURL, title: file.name)
            } else {
                previewURL = res.localURL
            }
        } catch {
            downloadProgressById[file.id] = nil
            downloadErrorById[file.id] = LunaAttachmentErrorFormatter.userFacingMessage(for: error, isVideo: false)
        }
    }
}

#if os(iOS)
private struct LunaQuickLookPreviewSheet: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let vc = QLPreviewController()
        vc.dataSource = context.coordinator
        return vc
    }
    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            uiViewController.reloadData()
        }
    }
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            FileManager.default.fileExists(atPath: url.path) ? 1 : 0
        }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
#endif

// MARK: - 6. 输入框上方待发送附件条 & 上传中气泡

struct LunaPendingAttachmentsStrip: View {
    @Binding var images: [LunaPendingChatImage]
    @Binding var files: [LunaPendingChatFile]
    @State private var previewImageItem: LunaPendingChatImage? = nil

    var body: some View {
        if !images.isEmpty || !files.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(images) { item in
                        ZStack(alignment: .topTrailing) {
                            Button { previewImageItem = item } label: {
                                Image(uiImage: item.previewImage).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("预览待发送图片")
                            Button { images.removeAll { $0.id == item.id } } label: {
                                Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(.white, Color.black.opacity(0.65))
                            }.offset(x: 4, y: -4).accessibilityLabel("移除图片")
                        }.padding(.top, 5).padding(.trailing, 4)
                    }
                    ForEach(files) { file in
                        if file.isVideo {
                            ZStack(alignment: .topTrailing) {
                                ZStack {
                                    if let thumb = file.previewImage {
                                        Image(uiImage: thumb).resizable().scaledToFill().frame(width: 64, height: 64).clipped()
                                    } else {
                                        Rectangle().fill(LunaColors.surfaceRecessed).frame(width: 64, height: 64)
                                            .overlay(Image(systemName: "film.fill").font(.title3).foregroundStyle(LunaColors.secondaryText))
                                    }
                                    Color.black.opacity(0.22)
                                    Image(systemName: "play.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                        .padding(6).background(Color.black.opacity(0.45), in: Circle())
                                    VStack {
                                        Spacer()
                                        HStack {
                                            Spacer()
                                            Text(file.durationText ?? "视频")
                                                .font(.caption2.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5).padding(.vertical, 2)
                                                .background(Color.black.opacity(0.68), in: Capsule())
                                        }.padding(4)
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Button { files.removeAll { $0.id == file.id } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(.white, Color.black.opacity(0.65))
                                }.offset(x: 4, y: -4).accessibilityLabel("移除视频")
                            }.padding(.top, 5).padding(.trailing, 4)
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: file.iconName).font(.subheadline).foregroundStyle(LunaColors.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.filename).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1).frame(maxWidth: 120, alignment: .leading)
                                    Text(file.sizeText).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                }
                                Button { files.removeAll { $0.id == file.id } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                }.buttonStyle(.plain).accessibilityLabel("移除文件")
                            }.padding(.horizontal, 9).padding(.vertical, 8).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(.top, 5)
                        }
                    }
                }.padding(.horizontal, 12).padding(.vertical, 4)
            }
            .sheet(item: $previewImageItem) { item in
                NavigationStack {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: item.previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(12)
                    }
                    .navigationTitle("待发送图片")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { previewImageItem = nil }
                        }
                        ToolbarItem(placement: .destructiveAction) {
                            Button("移除", role: .destructive) {
                                images.removeAll { $0.id == item.id }
                                previewImageItem = nil
                            }
                        }
                    }
                }
            }
        }
    }
}

struct LunaPendingUploadBubbleView: View {
    let batch: LunaPendingUploadBatch, onRetry: () -> Void, onCancel: () -> Void
    private func status(for id: UUID) -> LunaPendingUploadItemStatus? { batch.items.first { $0.id == id } }

    var body: some View {
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 8) {
                if !batch.images.isEmpty {
                    VStack(alignment: .trailing, spacing: 6) {
                        ForEach(batch.images) { img in
                            let st = status(for: img.id)
                            let box = LunaChatImageLayoutMetrics.bubbleSize(
                                pixelWidth: img.previewImage.size.width,
                                pixelHeight: img.previewImage.size.height,
                                maxWidth: 220,
                                maxHeight: 210
                            )
                            ZStack(alignment: .bottom) {
                                Image(uiImage: img.previewImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: box.width, height: box.height)
                                    .clipped()
                                    .overlay(overlayDimColor(for: st))
                                imageStatusOverlay(for: st).padding(8)
                            }
                            .frame(width: box.width, height: box.height)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                if !batch.files.isEmpty {
                    VStack(alignment: .trailing, spacing: 6) {
                        ForEach(batch.files) { file in
                            let st = status(for: file.id)
                            if file.isVideo, let thumb = file.previewImage {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottom) {
                                        Image(uiImage: thumb).resizable().scaledToFill().frame(width: 220, height: 136).clipped()
                                            .overlay(overlayDimColor(for: st))
                                        VStack {
                                            HStack {
                                                Label(file.durationText ?? "视频", systemImage: "film.fill")
                                                    .font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Color.black.opacity(0.6), in: Capsule())
                                                Spacer()
                                                Text(file.sizeText).font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(.white)
                                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Color.black.opacity(0.6), in: Capsule())
                                            }.padding(8)
                                            Spacer()
                                        }
                                        imageStatusOverlay(for: st).padding(8)
                                    }
                                    .frame(width: 220, height: 136)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 10) {
                                        Image(systemName: file.iconName).font(.title3).foregroundStyle(LunaColors.accent)
                                            .frame(width: 32, height: 32).background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.filename).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                            Text(fileStatusLine(for: st, sizeText: file.sizeText)).font(.caption2.monospacedDigit())
                                                .foregroundStyle(st?.isFailed == true ? LunaColors.danger : LunaColors.secondaryText)
                                        }
                                        Spacer(minLength: 4)
                                        if st?.isDone == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(LunaColors.success) }
                                        else if st?.isFailed == true { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(LunaColors.danger) }
                                        else { ProgressView().controlSize(.small) }
                                    }
                                    if case .uploading(let frac, _, _, _) = st?.phase { ProgressView(value: max(frac, 0.03)).tint(LunaColors.accent) }
                                }
                                .padding(10).frame(maxWidth: 250, alignment: .leading)
                                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.45), lineWidth: 0.7))
                            }
                        }
                    }
                }
                if !batch.text.isEmpty {
                    Text(batch.text).font(.subheadline).foregroundStyle(LunaColors.primaryText).padding(.horizontal, 14).padding(.vertical, 10)
                        .background(LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.rimTop, lineWidth: 0.5))
                }
                if batch.isUploading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("正在上传 \(Int((batch.overallFraction * 100).rounded()))%").font(.caption2.weight(.medium).monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }.padding(.horizontal, 10).padding(.vertical, 5).background(LunaColors.secondaryBackground, in: Capsule())
                } else if let err = batch.overallError {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(err).font(.caption).foregroundStyle(LunaColors.danger).multilineTextAlignment(.trailing)
                        HStack(spacing: 10) {
                            Button("取消", action: onCancel).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).buttonStyle(.plain)
                            Button(action: onRetry) {
                                Label("继续上传", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 6).background(LunaColors.accent, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }.padding(10).background(LunaColors.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.danger.opacity(0.28), lineWidth: 0.7))
                }
            }
        }
    }

    private func overlayDimColor(for status: LunaPendingUploadItemStatus?) -> Color {
        switch status?.phase { case .uploaded: return .clear; case .failed: return .black.opacity(0.42); default: return .black.opacity(0.28) }
    }

    @ViewBuilder
    private func imageStatusOverlay(for status: LunaPendingUploadItemStatus?) -> some View {
        switch status?.phase {
        case .uploaded:
            Label("已上传", systemImage: "checkmark.circle.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.55), in: Capsule())
        case .uploading(let frac, _, _, let resumed):
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini).tint(.white)
                    Text("\(resumed ? "续传中" : "上传中") \(Int((frac * 100).rounded()))%").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                }
                ProgressView(value: max(frac, 0.04)).tint(.white).frame(maxWidth: 160)
            }.padding(.horizontal, 10).padding(.vertical, 6).background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .failed(_, let sent, let total):
            let pct = total > 0 ? Int((Double(sent) / Double(total) * 100).rounded()) : 0
            Label(pct > 0 ? "已暂停 \(pct)%" : "等待重试", systemImage: "wifi.exclamationmark").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 5).background(LunaColors.danger.opacity(0.88), in: Capsule())
        case .waiting, .none:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).tint(.white)
                Text("准备上传…").font(.caption2.weight(.medium)).foregroundStyle(.white)
            }.padding(.horizontal, 9).padding(.vertical, 5).background(Color.black.opacity(0.55), in: Capsule())
        }
    }

    private func fileStatusLine(for status: LunaPendingUploadItemStatus?, sizeText: String) -> String {
        switch status?.phase {
        case .waiting, .none: return "\(sizeText) · 等待上传"
        case .uploading(let frac, _, _, let resumed): return "\(sizeText) · \(resumed ? "断点续传" : "上传中") \(Int((frac * 100).rounded()))%"
        case .uploaded: return "\(sizeText) · 已上传"
        case .failed(_, let sent, let total):
            return (sent > 0 && total > 0) ? "\(sizeText) · 已传 \(Int((Double(sent) / Double(total) * 100).rounded()))%，等待继续" : "\(sizeText) · 上传中断"
        }
    }
}
