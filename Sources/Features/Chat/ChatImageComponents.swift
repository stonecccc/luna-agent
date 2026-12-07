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

// MARK: - 1. 待发送附件模型（图片 + 通用文件）

public struct LunaPendingChatImage: Identifiable {
    public let id = UUID()
    public let filename: String, jpegData: Data, previewImage: UIImage

    public static func from(image: UIImage, filename: String? = nil) -> LunaPendingChatImage? {
        let resized = resizeIfNeeded(image, maxDimension: 1600)
        guard let data = resized.jpegData(compressionQuality: 0.78) else { return nil }
        return .init(filename: filename ?? "photo_\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 100...999)).jpg", jpegData: data, previewImage: resized)
    }

    /// 后台线程 ImageIO 下采样 + JPEG 编码，确保主线程 0 ms 阻塞。
    public static func fromDataAsync(_ rawData: Data, filename: String? = nil, maxDimension: CGFloat = 1600) async -> LunaPendingChatImage? {
        await Task.detached(priority: .userInitiated) {
            guard let thumb = LunaChatImageMemoryCache.downsampledThumbnail(from: rawData, maxPixelSize: maxDimension) else { return nil }
            return Self.from(image: thumb, filename: filename)
        }.value
    }

    public static func fromImageAsync(_ image: UIImage, filename: String? = nil) async -> LunaPendingChatImage? {
        await Task.detached(priority: .userInitiated) {
            Self.from(image: image, filename: filename)
        }.value
    }

    private static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let s = image.size, maxSide = max(s.width, s.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let scale = maxDimension / maxSide
        let newSize = CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded())
        return UIGraphicsImageRenderer(size: newSize).image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

public enum LunaVideoThumbnailExtractor {
    public static func extract(from url: URL, maxDimension: CGFloat = 480) async -> (thumbnail: UIImage?, durationSeconds: Double?) {
        let asset = AVURLAsset(url: url)
        let duration: Double? = await {
            guard let cm = try? await asset.load(.duration) else { return nil }
            let sec = CMTimeGetSeconds(cm)
            return (sec.isFinite && sec > 0) ? sec : nil
        }()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let targetTime = CMTime(seconds: min(0.5, max(0, (duration ?? 0) * 0.1)), preferredTimescale: 600)
        let thumb: UIImage? = await {
            guard let cgImage = try? await generator.image(at: targetTime).image else { return nil }
            return UIImage(cgImage: cgImage)
        }()
        return (thumb, duration)
    }
}

public struct LunaPendingChatFile: Identifiable {
    public static let maxAttachmentBytes = 200 * 1024 * 1024

    public enum LoadError: LocalizedError {
        case unreadable(String)
        case empty(String)
        case tooLarge(filename: String, maxMB: Int)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "未能读取「\(name)」，请重新选择或确认文件已在本地下载。"
            case .empty(let name): return "「\(name)」内容为空，无法发送。"
            case .tooLarge(let name, let maxMB): return "「\(name)」超过 \(maxMB) MB，建议先剪短或压缩后再发送。"
            }
        }
    }

    public let id = UUID()
    public let filename: String, mimeType: String, data: Data
    public let previewImage: UIImage?
    public let durationSeconds: Double?
    public var isVideo: Bool { LunaAttachmentFormatters.isVideo(filename: filename, mime: mimeType) }
    public var sizeText: String { LunaAttachmentFormatters.byteSize(data.count) }
    public var durationText: String? { durationSeconds.flatMap { $0 > 0 ? LunaAttachmentFormatters.formatDuration($0) : nil } }
    public var iconName: String { LunaAttachmentFormatters.iconName(forFilename: filename, mime: mimeType) }

    public init(filename: String, mimeType: String, data: Data, previewImage: UIImage? = nil, durationSeconds: Double? = nil) {
        self.filename = filename; self.mimeType = mimeType; self.data = data
        self.previewImage = previewImage; self.durationSeconds = durationSeconds
    }

    public static func from(securityScopedURL url: URL) -> LunaPendingChatFile? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= maxAttachmentBytes else { return nil }
        return .init(filename: url.lastPathComponent, mimeType: LunaAttachmentFormatters.mimeType(forExtension: url.pathExtension.lowercased()), data: data)
    }

    public static func fromVideoURL(_ url: URL, preferredFilename: String? = nil) async -> Result<LunaPendingChatFile, LoadError> {
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
        let name = (preferredFilename?.isEmpty == false) ? preferredFilename! : "video_\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 100...999)).\(ext)"
        let mime = LunaAttachmentFormatters.mimeType(forExtension: ext)
        return await loadFileAsync(url: url, filename: name, mimeType: mime.hasPrefix("video/") ? mime : "video/mp4", extractVideoMeta: true)
    }

    public static func fromSecurityScopedURLAsync(_ url: URL) async -> Result<LunaPendingChatFile, LoadError> {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let mime = LunaAttachmentFormatters.mimeType(forExtension: url.pathExtension.lowercased())
        return await loadFileAsync(url: url, filename: name, mimeType: mime, extractVideoMeta: LunaAttachmentFormatters.isVideo(filename: name, mime: mime))
    }

    private static func loadFileAsync(url: URL, filename: String, mimeType: String, extractVideoMeta: Bool) async -> Result<LunaPendingChatFile, LoadError> {
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue, size > maxAttachmentBytes {
            return .failure(.tooLarge(filename: filename, maxMB: maxAttachmentBytes / (1024 * 1024)))
        }
        let meta: (thumbnail: UIImage?, durationSeconds: Double?) = extractVideoMeta ? await LunaVideoThumbnailExtractor.extract(from: url, maxDimension: 480) : (nil, nil)
        guard let data = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: url, options: .mappedIfSafe) }).value else {
            return .failure(.unreadable(filename))
        }
        guard !data.isEmpty else { return .failure(.empty(filename)) }
        if data.count > maxAttachmentBytes { return .failure(.tooLarge(filename: filename, maxMB: maxAttachmentBytes / (1024 * 1024))) }
        return .success(.init(filename: filename, mimeType: mimeType, data: data, previewImage: meta.thumbnail, durationSeconds: meta.durationSeconds))
    }
}

// BEGIN_CHAT_IMAGE_SCROLL_STABILITY_CORE
public enum LunaChatImageLayoutMetrics {
    public static let defaultMaxWidth: CGFloat = 230
    public static let defaultMaxHeight: CGFloat = 220
    public static let defaultMinWidth: CGFloat = 120
    public static let defaultMinHeight: CGFloat = 110
    public static let placeholderSize = CGSize(width: 210, height: 158)

    public static func normalizedCacheKey(urlOrPath: String, fallbackName: String) -> String {
        let trimmed = urlOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedQuery: String = {
            let noFragment = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
            return noFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? noFragment
        }()
        let rawTail: String
        if strippedQuery.contains("/") {
            rawTail = (strippedQuery as NSString).lastPathComponent
        } else {
            rawTail = strippedQuery
        }
        let decoded = (rawTail.removingPercentEncoding ?? rawTail).trimmingCharacters(in: .whitespacesAndNewlines)
        if !decoded.isEmpty { return decoded }
        let fallback = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "image" : fallback
    }

    public static func bubbleSize(
        pixelWidth: CGFloat,
        pixelHeight: CGFloat,
        maxWidth: CGFloat = defaultMaxWidth,
        maxHeight: CGFloat = defaultMaxHeight,
        minWidth: CGFloat = defaultMinWidth,
        minHeight: CGFloat = defaultMinHeight
    ) -> CGSize {
        guard pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth > 0, pixelHeight > 0 else {
            return placeholderSize
        }
        let aspect = pixelWidth / pixelHeight
        var width: CGFloat
        var height: CGFloat
        if aspect >= 1 {
            width = maxWidth
            height = width / aspect
            if height > maxHeight {
                height = maxHeight
                width = height * aspect
            }
        } else {
            height = maxHeight
            width = height * aspect
            if width > maxWidth {
                width = maxWidth
                height = width / aspect
            }
        }
        let clampedW = min(maxWidth, max(minWidth, width.rounded(.toNearestOrAwayFromZero)))
        let clampedH = min(maxHeight, max(minHeight, height.rounded(.toNearestOrAwayFromZero)))
        return CGSize(width: clampedW, height: clampedH)
    }
}

public enum LunaChatBottomAnchorPolicy {
    public static func shouldIgnoreBottomDisappear(now: Date, stickyBottomUntil: Date) -> Bool {
        now < stickyBottomUntil
    }

    public static func shouldAutoScrollToBottom(
        isNearBottom: Bool,
        now: Date,
        stickyBottomUntil: Date,
        suppressAutoScrollUntil: Date,
        force: Bool
    ) -> Bool {
        if force { return true }
        if now < suppressAutoScrollUntil { return false }
        return isNearBottom || now < stickyBottomUntil
    }

    public static func shouldMarkUnreadBelow(
        isNearBottom: Bool,
        now: Date,
        stickyBottomUntil: Date
    ) -> Bool {
        !isNearBottom && now >= stickyBottomUntil
    }
}

public struct LunaOptimisticMessageComparable: Equatable {
    public let isUser: Bool
    public let cleanText: String
    public let atMs: Double?
    public let attachmentKeys: Set<String>

    public init(isUser: Bool, cleanText: String, atMs: Double?, attachmentKeys: Set<String>) {
        self.isUser = isUser
        self.cleanText = cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.atMs = atMs
        self.attachmentKeys = Set(attachmentKeys.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    }
}

public enum LunaOptimisticMessageMatcher {
    public static func isPersisted(
        local: LunaOptimisticMessageComparable,
        in serverMessages: [LunaOptimisticMessageComparable],
        maxSkewMs: Double = 120_000
    ) -> Bool {
        let localAt = local.atMs ?? 0
        return serverMessages.contains { candidate in
            guard candidate.isUser else { return false }
            guard candidate.cleanText == local.cleanText else { return false }
            if let candAt = candidate.atMs, localAt > 0, abs(candAt - localAt) >= maxSkewMs {
                return false
            }
            if !local.attachmentKeys.isEmpty {
                return !local.attachmentKeys.isDisjoint(with: candidate.attachmentKeys)
            }
            return true
        }
    }
}
// END_CHAT_IMAGE_SCROLL_STABILITY_CORE

// MARK: - 2. 下行附件统一模型与解析器

struct LunaChatAttachmentItem: Identifiable, Equatable {
    let id: String, name: String, isImage: Bool, isVideo: Bool, urlOrPath: String, thumbUrl: String?, mimeType: String, sizeBytes: Int?

    init(id: String, name: String, isImage: Bool, isVideo: Bool = false, urlOrPath: String, thumbUrl: String? = nil, mimeType: String, sizeBytes: Int?) {
        self.id = id; self.name = name; self.isImage = isImage; self.isVideo = isVideo
        self.urlOrPath = urlOrPath; self.thumbUrl = thumbUrl; self.mimeType = mimeType; self.sizeBytes = sizeBytes
    }

    var cacheKey: String {
        LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: urlOrPath, fallbackName: name)
    }
    var iconName: String { LunaAttachmentFormatters.iconName(forFilename: name, mime: mimeType) }
}

enum LunaMessageAttachmentsExtractor {
    private final class CacheBox: NSObject {
        let cleanText: String, images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]
        init(cleanText: String, images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
            self.cleanText = cleanText; self.images = images; self.files = files
        }
    }

    private static let cache: NSCache<NSString, CacheBox> = { let c = NSCache<NSString, CacheBox>(); c.countLimit = 300; c.totalCostLimit = 4 * 1024 * 1024; return c }()
    private static let attachedTagPattern = try? NSRegularExpression(pattern: #"<attached-(image|file)\s+([^>]*?)/?>"#, options: [.caseInsensitive])
    private static let attrPattern = try? NSRegularExpression(pattern: #"(path|name|url)="([^"]*)""#, options: [.caseInsensitive])
    private static let markdownImagePattern = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#)
    private static let videoExts: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi"]

    static func extract(from msg: LunaMausMessage) -> (cleanText: String, images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
        let rawText = msg.text ?? msg.displayText
        let cacheKey = "\(msg.id)|\(rawText.count)|\(rawText.hashValue)|\((msg.displayTextOverride ?? "").count)|\(msg.attachments?.count ?? 0)" as NSString
        if let hit = cache.object(forKey: cacheKey) { return (hit.cleanText, hit.images, hit.files) }

        var images: [LunaChatAttachmentItem] = [], files: [LunaChatAttachmentItem] = [], seen = Set<String>()
        func appendItem(_ item: LunaChatAttachmentItem) {
            let dk = "\(item.isImage ? "img" : "file"):\(item.cacheKey.lowercased())"
            guard seen.insert(dk).inserted else { return }
            if item.isImage { images.append(item) } else { files.append(item) }
        }

        for (idx, att) in (msg.attachments ?? []).enumerated() {
            guard let target = att.resolvedRelativeOrFullURL, !target.isEmpty else { continue }
            appendItem(.init(id: "att-\(idx)-\(att.id)", name: att.resolvedName, isImage: att.resolvedIsImage, isVideo: att.resolvedIsVideo, urlOrPath: target, thumbUrl: att.resolvedThumbURL, mimeType: att.resolvedMime, sizeBytes: att.size))
        }

        var working = msg.displayTextOverride ?? rawText
        if rawText.contains("<attached-"), let regex = attachedTagPattern {
            let ns = rawText as NSString
            for (idx, match) in regex.matches(in: rawText, range: NSRange(location: 0, length: ns.length)).enumerated() {
                let kind = ns.substring(with: match.range(at: 1)).lowercased()
                let attrsStr = ns.substring(with: match.range(at: 2))
                var path = "", url = "", name = (kind == "image") ? "image.jpg" : "附件"
                if let attrRegex = attrPattern {
                    let ans = attrsStr as NSString
                    for am in attrRegex.matches(in: attrsStr, range: NSRange(location: 0, length: ans.length)) {
                        let k = ans.substring(with: am.range(at: 1)).lowercased()
                        let v = ans.substring(with: am.range(at: 2)).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                        if k == "path" { path = v } else if k == "url" { url = v } else if k == "name" { name = v }
                    }
                }
                let target: String = !url.isEmpty ? url : (path.isEmpty ? "" : "/api/attachments/\(((path as NSString).lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)) ?? (path as NSString).lastPathComponent)")
                if !target.isEmpty {
                    let isImg = kind == "image", ext = (name as NSString).pathExtension.lowercased()
                    appendItem(.init(id: "tag-\(idx)-\(target)", name: name, isImage: isImg, isVideo: !isImg && videoExts.contains(ext), urlOrPath: target, mimeType: LunaAttachmentFormatters.mimeType(forExtension: ext), sizeBytes: nil))
                }
            }
            if msg.displayTextOverride == nil {
                working = regex.stringByReplacingMatches(in: working, range: NSRange(location: 0, length: (working as NSString).length), withTemplate: "")
            }
        }

        if working.contains("!["), let mdRegex = markdownImagePattern {
            let ns = working as NSString
            let matches = mdRegex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            for (idx, m) in matches.enumerated() {
                let alt = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let src = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if src.hasPrefix("/api/") || src.hasPrefix("http://") || src.hasPrefix("https://") {
                    appendItem(.init(id: "md-\(idx)-\(src)", name: alt.isEmpty ? (src as NSString).lastPathComponent : alt, isImage: true, urlOrPath: src, mimeType: "image/png", sizeBytes: nil))
                }
            }
            if !matches.isEmpty { working = mdRegex.stringByReplacingMatches(in: working, range: NSRange(location: 0, length: ns.length), withTemplate: "") }
        }

        let cleaned = working.trimmingCharacters(in: .whitespacesAndNewlines)
        cache.setObject(.init(cleanText: cleaned, images: images, files: files), forKey: cacheKey, cost: cleaned.utf8.count + (images.count + files.count) * 256)
        return (cleaned, images, files)
    }
}

// MARK: - 3. 统一鉴权下载与双层缓存

final class LunaChatImageMemoryCache: @unchecked Sendable {
    static let shared = LunaChatImageMemoryCache()
    /// 统一聊天气泡与视频工坊的共享内存缓存（合并原 18 MB + 36 MB 两套孤立缓存，上限收敛至 28 MB 并响应内存告警）
    private let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 48; c.totalCostLimit = 28 * 1024 * 1024; return c }()

    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { max(1, $0.bytesPerRow * $0.height) } ?? max(1, Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
    func purgeAll() {
        cache.removeAllObjects()
    }

    static func downsampledThumbnail(from data: Data, maxPixelSize: CGFloat = 520) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return UIImage(data: data) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map(UIImage.init(cgImage:)) ?? UIImage(data: data)
    }
}

/// 并发限流图片预取器（最多 3 路并行，后台静默填充内存 + 磁盘二级缓存，绝不阻塞文字与交互卡片渲染）
actor LunaChatImagePrefetcher {
    static let shared = LunaChatImagePrefetcher()
    private var activeKeys = Set<String>()

    func prefetch(items: [LunaChatAttachmentItem], maxConcurrent: Int = 3) async {
        let candidates = items.filter { item in
            item.isImage && LunaChatImageMemoryCache.shared.image(for: item.cacheKey) == nil
        }.prefix(8)
        guard !candidates.isEmpty else { return }

        var toFetch: [LunaChatAttachmentItem] = []
        for item in candidates {
            if activeKeys.insert(item.cacheKey).inserted {
                toFetch.append(item)
            }
        }
        guard !toFetch.isEmpty else { return }
        defer {
            for item in toFetch { activeKeys.remove(item.cacheKey) }
        }

        let limit = max(1, min(maxConcurrent, 4))
        await withTaskGroup(of: Void.self) { group in
            var nextIdx = 0
            func enqueueNext() {
                guard nextIdx < toFetch.count else { return }
                let item = toFetch[nextIdx]
                nextIdx += 1
                group.addTask(priority: .utility) {
                    guard let res = try? await LunaAttachmentDownloader.fetchThumbnailData(for: item, width: 480, forceRefresh: false) else { return }
                    if let thumb = LunaChatImageMemoryCache.downsampledThumbnail(from: res.data, maxPixelSize: 520) {
                        LunaChatImageMemoryCache.shared.set(thumb, for: item.cacheKey)
                    }
                }
            }
            for _ in 0..<min(limit, toFetch.count) { enqueueNext() }
            while await group.next() != nil { enqueueNext() }
        }
    }
}

/// 统一固定比例毛玻璃脉冲骨架（聊天气泡与视频工坊复用，彻底消除空白等待感）
struct LunaImageSkeletonPlaceholder: View {
    var caption: String = "正在加载图片…"
    var cornerRadius: CGFloat = 12
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LunaColors.surfaceSecondary.opacity(pulse ? 0.52 : 0.22))
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            }
            .padding(8)
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(LunaColors.separator.opacity(0.45), lineWidth: 0.5)
        )
        .onAppear {
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// 0 延迟三合一呼吸预告卡片（图片 / 操作按键 / MD 方案文档，到达后原地平滑替换）
struct LunaPendingMediaWidgetPlaceholderBar: View {
    let expectingImage: Bool
    let expectingWidget: Bool
    var pendingMarkdownDocTitle: String? = nil
    @State private var breathe = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if expectingImage {
                placeholderRow(icon: "photo.on.rectangle.angled", text: "正在传图片预览…")
            }
            if let mdTitle = pendingMarkdownDocTitle, !mdTitle.isEmpty {
                placeholderRow(icon: "doc.richtext.fill", text: "正在加载方案文档 \(mdTitle)…")
            }
            if expectingWidget {
                placeholderRow(icon: "hand.tap.fill", text: "正在准备操作按键…")
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func placeholderRow(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LunaColors.accent)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            ProgressView().controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.accent.opacity(breathe ? 0.45 : 0.18), lineWidth: 0.8))
    }
}

enum LunaAttachmentDownloader {
    static func localCacheURL(for item: LunaChatAttachmentItem) -> URL {
        LunaMediaCacheService.originalCacheURL(urlOrPath: item.urlOrPath, filename: item.name)
    }

    private static func credentials() async -> (baseURL: String, token: String) {
        await MainActor.run {
            let m = LunaMausBotStore.shared
            return (m.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")), m.resolvedToken)
        }
    }

    static func fetchThumbnailData(for item: LunaChatAttachmentItem, width: Int = 480, forceRefresh: Bool = false) async throws -> (data: Data, localURL: URL) {
        let c = await credentials()
        return try await LunaMediaCacheService.shared.fetchThumbnailData(urlOrPath: item.urlOrPath, thumbUrl: item.thumbUrl, filename: item.name, baseURL: c.baseURL, token: c.token, width: width, forceRefresh: forceRefresh)
    }

    static func fetchOriginalWithRangeResume(for item: LunaChatAttachmentItem, forceRedownload: Bool = false, onProgress: (@Sendable (LunaMediaDownloadProgress) -> Void)? = nil) async throws -> (localURL: URL, totalBytes: Int64) {
        let c = await credentials()
        return try await LunaMediaCacheService.shared.fetchOriginalWithRangeResume(urlOrPath: item.urlOrPath, filename: item.name, baseURL: c.baseURL, token: c.token, forceRedownload: forceRedownload, onProgress: onProgress)
    }

    static func fetchData(for item: LunaChatAttachmentItem) async throws -> (data: Data, localURL: URL) {
        let res = try await fetchOriginalWithRangeResume(for: item)
        let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: res.localURL) }.value
        return (data, res.localURL)
    }
}

// MARK: - 4. 下行图片气泡与全屏缩放预览

struct LunaChatBubbleImagesView: View {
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
            try? await Task.sleep(nanoseconds: 2_200_000_000)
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
                                .font(.system(size: 15, weight: .semibold))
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
                                        .font(.system(size: 12, weight: .semibold))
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
                                        .font(.system(size: 12, weight: .semibold))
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
                                    .font(.system(size: 14, weight: .semibold))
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
                                    .font(.system(size: 14, weight: .semibold))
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
                                    .font(.system(size: 15, weight: .semibold))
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
                                        .font(.system(size: 15, weight: .semibold))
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

    final class PageHostingController: UIHostingController<AnyView> {
        let index: Int
        init(index: Int, rootView: AnyView) {
            self.index = index
            super.init(rootView: rootView)
            view.backgroundColor = .clear
            safeAreaRegions = []
        }
        @MainActor @objc required dynamic init?(coder aDecoder: NSCoder) { fatalError() }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: LunaIOSPagedZoomableImageCanvas
        init(parent: LunaIOSPagedZoomableImageCanvas) { self.parent = parent }

        func pageView(for index: Int) -> AnyView {
            guard parent.images.indices.contains(index) else { return AnyView(Color.clear) }
            let item = parent.images[index]
            if let img = parent.imageForItem(item) {
                return AnyView(
                    LunaIOSZoomableImageCanvas(
                        image: img,
                        resetZoomToken: parent.resetZoomToken,
                        onZoomChanged: parent.onZoomChanged,
                        onSingleTap: parent.onSingleTap,
                        onDismissDragChanged: parent.onDismissDragChanged,
                        onDismiss: parent.onDismiss
                    )
                    .ignoresSafeArea()
                )
            }
            return AnyView(
                ZStack {
                    Color.clear
                    ProgressView().tint(.white)
                }
                .contentShape(Rectangle())
                .onTapGesture { self.parent.onSingleTap() }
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
                DispatchQueue.main.async {
                    self.parent.currentIndex = cur.index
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
            DispatchQueue.main.async { [weak self] in self?.onZoomChanged(scale) }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            (scrollView as? LunaZoomContainerScrollView)?.updateCenteringInsets()
            DispatchQueue.main.async { [weak self] in self?.onZoomChanged(scale) }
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
            DispatchQueue.main.async { self.currentZoom = 1.0 }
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
            DispatchQueue.main.async { self.parent.currentZoom = target }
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

    init(ref: LunaChatAttachmentItem, onTap: @escaping (UIImage) -> Void) {
        self.ref = ref
        self.onTap = onTap
        // 同步命中内存缓存，避免乐观消息插入或服务端消息替换时从占位塌陷再弹开；未命中则首帧直接进入毛玻璃骨架态
        let hit = LunaChatImageMemoryCache.shared.image(for: ref.cacheKey)
        self._loadedImage = State(initialValue: hit)
        self._isLoading = State(initialValue: hit == nil)
    }

    var body: some View {
        Group {
            if let img = loadedImage {
                let box = LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: img.size.width, pixelHeight: img.size.height)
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
                    .frame(
                        width: LunaChatImageLayoutMetrics.placeholderSize.width,
                        height: LunaChatImageLayoutMetrics.placeholderSize.height
                    )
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
                    .frame(
                        width: LunaChatImageLayoutMetrics.placeholderSize.width,
                        height: LunaChatImageLayoutMetrics.placeholderSize.height
                    )
                    .background(LunaColors.surfaceSecondary.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.4), lineWidth: 0.5))
                }.buttonStyle(.plain)
            }
        }.task(id: ref.cacheKey) { await loadIfNeeded(forceRetry: false) }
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

// MARK: - 5. 下行通用文件与视频附件卡片

struct LunaChatBubbleFilesView: View {
    let files: [LunaChatAttachmentItem]
    @State private var previewURL: URL? = nil
    @State private var downloadingId: String? = nil
    @State private var downloadProgressById: [String: LunaMediaDownloadProgress] = [:]
    @State private var downloadErrorById: [String: String] = [:]
    @State private var videoThumbsById: [String: UIImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(files) { file in
                let isDl = downloadingId == file.id, prog = downloadProgressById[file.id], errMsg = downloadErrorById[file.id]
                VStack(alignment: .leading, spacing: 6) {
                    if file.isVideo {
                        LunaInlineVideoPlayerCard(file: file, thumbnail: videoThumbsById[file.id])
                    } else {
                        Button { Task { await openFile(file) } } label: {
                            VStack(alignment: .leading, spacing: 6) {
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
                                if isDl, let prog, prog.totalBytes > 0 { ProgressView(value: prog.fraction).tint(LunaColors.accent) }
                            }
                            .padding(10).frame(maxWidth: 260, alignment: .leading)
                            .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.separator.opacity(0.45), lineWidth: 0.7))
                        }.buttonStyle(.plain)

                        if let errMsg {
                            HStack(spacing: 8) {
                                Text(errMsg).font(.caption2).foregroundStyle(LunaColors.danger)
                                Button("继续下载") { Task { await openFile(file) } }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                            }.padding(.horizontal, 4)
                        }
                    }
                }.task(id: "vthumb-\(file.id)") { if file.isVideo { await loadVideoThumbnailIfNeeded(file) } }
            }
        }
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
        if let cached = LunaChatImageMemoryCache.shared.image(for: key) { videoThumbsById[file.id] = cached; return }
        let localURL = LunaAttachmentDownloader.localCacheURL(for: file)
        if FileManager.default.fileExists(atPath: localURL.path),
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
        } catch { downloadErrorById[file.id] = "网络中断，已保存下载进度" }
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
                                Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.white, Color.black.opacity(0.65))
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
                                    Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                        .padding(6).background(Color.black.opacity(0.45), in: Circle())
                                    VStack {
                                        Spacer()
                                        HStack {
                                            Spacer()
                                            Text(file.durationText ?? "视频")
                                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5).padding(.vertical, 2)
                                                .background(Color.black.opacity(0.68), in: Capsule())
                                        }.padding(4)
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Button { files.removeAll { $0.id == file.id } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.white, Color.black.opacity(0.65))
                                }.offset(x: 4, y: -4).accessibilityLabel("移除视频")
                            }.padding(.top, 5).padding(.trailing, 4)
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: file.iconName).font(.subheadline).foregroundStyle(LunaColors.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.filename).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1).frame(maxWidth: 120, alignment: .leading)
                                    Text(file.sizeText).font(.system(size: 10)).foregroundStyle(LunaColors.secondaryText)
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
                                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
                                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Color.black.opacity(0.6), in: Capsule())
                                                Spacer()
                                                Text(file.sizeText).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.white)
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
                    Text(batch.text).font(.system(size: 15)).foregroundStyle(LunaColors.primaryText).padding(.horizontal, 14).padding(.vertical, 10)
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
