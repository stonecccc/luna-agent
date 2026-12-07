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
    /// 打开会话、切换会话或首次历史消息落屏后的短暂贴底保护期，防止 LazyVStack 撑开把底部锚点挤出视口时误判为用户上滑
    public static let initialEntryStickyDuration: TimeInterval = 2.2

    public struct WatchKeyDiff: Equatable {
        public let oldCount: Int
        public let newCount: Int
        public let countIncreased: Bool
        public let lastIdChanged: Bool
        public let streamStateChanged: Bool
        public let pendingUploadChanged: Bool

        public var isInitialHistoryHydration: Bool {
            oldCount == 0 && newCount > 0
        }

        public var hasScrollRelevantChange: Bool {
            countIncreased || lastIdChanged || streamStateChanged || pendingUploadChanged
        }
    }

    public static func parseWatchKeyDiff(oldKey: String, newKey: String) -> WatchKeyDiff {
        let oldParts = oldKey.split(separator: "|", omittingEmptySubsequences: false)
        let newParts = newKey.split(separator: "|", omittingEmptySubsequences: false)
        let oldCount = oldParts.indices.contains(0) ? (Int(oldParts[0]) ?? 0) : 0
        let newCount = newParts.indices.contains(0) ? (Int(newParts[0]) ?? 0) : 0
        let oldLastId = oldParts.indices.contains(1) ? String(oldParts[1]) : ""
        let newLastId = newParts.indices.contains(1) ? String(newParts[1]) : ""
        let oldStream = oldParts.indices.contains(2) ? String(oldParts[2]) : ""
        let newStream = newParts.indices.contains(2) ? String(newParts[2]) : ""
        let oldUpload = oldParts.indices.contains(3) ? String(oldParts[3]) : ""
        let newUpload = newParts.indices.contains(3) ? String(newParts[3]) : ""
        return WatchKeyDiff(
            oldCount: oldCount,
            newCount: newCount,
            countIncreased: newCount > oldCount,
            lastIdChanged: oldLastId != newLastId && !newLastId.isEmpty,
            streamStateChanged: oldStream != newStream,
            pendingUploadChanged: oldUpload != newUpload
        )
    }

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

    public static func shouldPinToBottomOnInitialHydration(
        isInitialHistoryHydration: Bool,
        hasUserScrolledUp: Bool,
        now: Date,
        suppressAutoScrollUntil: Date
    ) -> Bool {
        guard isInitialHistoryHydration, !hasUserScrolledUp else { return false }
        return now >= suppressAutoScrollUntil
    }

    public static func shouldPinToBottomOnForegroundReturn(
        isNearBottom: Bool,
        hasUserScrolledUp: Bool,
        now: Date,
        stickyBottomUntil: Date,
        suppressAutoScrollUntil: Date
    ) -> Bool {
        guard !hasUserScrolledUp else { return false }
        guard now >= suppressAutoScrollUntil else { return false }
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
public enum LunaChatFileCardStabilityPolicy {
    /// 内联 Markdown 报告预览卡默认折叠为固定高度紧凑条，彻底消除打开/出文件时的高度跳变
    public static let markdownPreviewDefaultExpanded: Bool = false
    /// 折叠态紧凑文档条固定高度（pt）
    public static let markdownPreviewCompactHeight: CGFloat = 54
    /// 展开态预览内容区固定高度（加载中 / 已加载 / 失败严格等高，避免二次跳动）
    public static let markdownPreviewExpandedBodyHeight: CGFloat = 220
    /// 兼容旧常量：内联 Markdown 预览卡片展开态固定内容区高度
    public static let markdownPreviewFixedBodyHeight: CGFloat = 176
    /// 内联 Markdown 预览最多渲染的轻量块数量（跳过 WKWebView/图表重块，防止滚动掉帧）
    public static let maxInlineMarkdownPreviewBlocks: Int = 6
    /// 通用文件卡片最小稳定高度
    public static let fileCardMinHeight: CGFloat = 58
    /// 内联视频卡片固定高度（封面态与播放态统一高度，避免点播跳动）
    public static let videoCardFixedHeight: CGFloat = 176

    /// 仅在用户主动展开且未命中缓存时拉取预览；流式输出期间暂缓自动拉取
    public static func shouldAutoFetchMarkdownPreview(
        isExpanded: Bool,
        isStreamingParent: Bool,
        hasCachedEntry: Bool
    ) -> Bool {
        guard isExpanded, !hasCachedEntry else { return false }
        return !isStreamingParent
    }

    /// 打开会话后的网络刷新完成时，仅在消息列表确实有新增/末条变化或尚未贴底时才补一次滚底，避免无变化时重复抢滚。
    public static func shouldRecenterAfterThreadFetch(
        beforeCount: Int,
        afterCount: Int,
        beforeLastId: String?,
        afterLastId: String?,
        isNearBottom: Bool,
        hasUserScrolledUp: Bool
    ) -> Bool {
        guard afterCount > 0, !hasUserScrolledUp else { return false }
        if beforeCount == 0 { return true }
        if afterCount != beforeCount || afterLastId != beforeLastId { return true }
        return !isNearBottom
    }

    /// 锁定图片气泡外框尺寸：优先使用服务端宽高元数据，其次使用首帧内存缓存图尺寸，否则锁定占位盒（加载前后 0pt 跳动）
    public static func lockedImageBoxSize(
        metadataWidth: CGFloat?,
        metadataHeight: CGFloat?,
        cachedImageSize: CGSize?
    ) -> CGSize {
        if let w = metadataWidth, let h = metadataHeight, w > 0, h > 0 {
            return LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: w, pixelHeight: h)
        }
        if let s = cachedImageSize, s.width > 0, s.height > 0 {
            return LunaChatImageLayoutMetrics.bubbleSize(pixelWidth: s.width, pixelHeight: s.height)
        }
        return LunaChatImageLayoutMetrics.placeholderSize
    }
}

public enum LunaChatPaginationPolicy {
    public static let defaultPageSize: Int = 40
    /// 连续拉到全噪声/不可见空页时的自动续拉上限，避免死循环与过度请求
    public static let maxConsecutiveEmptyPages: Int = 5

    public static func buildInitialMessagesPath(threadId: String, limit: Int = defaultPageSize) -> String {
        let safeLimit = max(1, limit)
        var components = URLComponents()
        components.path = "/api/threads/\(threadId)/messages"
        components.queryItems = [
            URLQueryItem(name: "limit", value: "\(safeLimit)"),
            URLQueryItem(name: "compact", value: "1"),
            URLQueryItem(name: "tail", value: "\(safeLimit)")
        ]
        return components.string ?? "/api/threads/\(threadId)/messages?limit=\(safeLimit)&compact=1&tail=\(safeLimit)"
    }

    public static func buildOlderMessagesPath(threadId: String, beforeId: String, limit: Int = defaultPageSize) -> String {
        let safeLimit = max(1, limit)
        var components = URLComponents()
        components.path = "/api/threads/\(threadId)/messages"
        components.queryItems = [
            URLQueryItem(name: "limit", value: "\(safeLimit)"),
            URLQueryItem(name: "compact", value: "1"),
            URLQueryItem(name: "beforeId", value: beforeId)
        ]
        return components.string ?? "/api/threads/\(threadId)/messages?limit=\(safeLimit)&compact=1&beforeId=\(beforeId)"
    }

    public static func isValidCursorId(_ id: String?) -> Bool {
        guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return false }
        return !raw.hasPrefix("local-") && !raw.hasPrefix("stream-") && !raw.hasPrefix("live-")
    }

    public static func resolveHasMore(
        responseHasMore: Bool?,
        receivedCount: Int,
        requestedLimit: Int,
        oldestMessageId: String?,
        previousOldestId: String?,
        addedCount: Int? = nil,
        responseNextBeforeId: String? = nil
    ) -> Bool {
        // 新契约：若后端显式给出 hasMore == true 且游标单调前移（非空且不等于上次 beforeId），即使本页全为噪声过滤后为空也允许继续翻页
        if let responseHasMore {
            if !responseHasMore { return false }
            if let nextCursor = responseNextBeforeId, isValidCursorId(nextCursor), nextCursor != previousOldestId {
                return true
            }
            if let addedCount, addedCount <= 0 {
                return false
            }
            return true
        }
        if let addedCount, addedCount <= 0 {
            return false
        }
        guard receivedCount > 0 else { return false }
        if let oldest = oldestMessageId, let prev = previousOldestId, !oldest.isEmpty, oldest == prev {
            return false
        }
        return receivedCount >= max(1, requestedLimit)
    }

    public static func mergeOlderIds<T>(
        older: [T],
        existing: [T],
        idOf: (T) -> String
    ) -> (merged: [T], addedCount: Int) {
        var existingIds = Set<String>()
        existingIds.reserveCapacity(existing.count)
        for item in existing { existingIds.insert(idOf(item)) }
        var seenOlder = Set<String>()
        var uniqueOlder: [T] = []
        uniqueOlder.reserveCapacity(older.count)
        for item in older {
            let key = idOf(item)
            if !existingIds.contains(key), seenOlder.insert(key).inserted {
                uniqueOlder.append(item)
            }
        }
        guard !uniqueOlder.isEmpty else { return (existing, 0) }
        return (uniqueOlder + existing, uniqueOlder.count)
    }

    /// 后台/首屏刷新合并服务端消息：弃用条数比较，改为按 ID 边界与翻页状态保留更早历史前缀，避免刷新误删已翻历史。
    public static func mergeLatestPage<T>(
        existingServer: [T],
        incoming: [T],
        hasLoadedOlderHistory: Bool,
        idOf: (T) -> String
    ) -> (merged: [T], preservedEarlierPrefix: Bool) {
        guard !existingServer.isEmpty else { return (incoming, false) }
        guard !incoming.isEmpty else { return (existingServer, hasLoadedOlderHistory) }

        let incomingIds = Set(incoming.map(idOf))
        if let firstOverlapIdx = existingServer.firstIndex(where: { incomingIds.contains(idOf($0)) }) {
            if firstOverlapIdx > 0 {
                // existingServer[0..<firstOverlapIdx] 位于本次最新页窗口之前，属于更早历史前缀，必须保留
                var seen = Set<String>()
                var result: [T] = []
                result.reserveCapacity(firstOverlapIdx + incoming.count)
                for item in existingServer[..<firstOverlapIdx] {
                    let key = idOf(item)
                    if seen.insert(key).inserted {
                        result.append(item)
                    }
                }
                for item in incoming {
                    let key = idOf(item)
                    if seen.insert(key).inserted {
                        result.append(item)
                    }
                }
                return (result, true)
            }
            // incoming 已从 existingServer 首条起覆盖，直接采用最新服务端快照
            return (incoming, false)
        }

        // 无交集且用户此前已向前翻过页：保留更早历史前缀后再接最新页，绝不抹掉已翻历史
        if hasLoadedOlderHistory {
            var seen = Set<String>()
            var result: [T] = []
            result.reserveCapacity(existingServer.count + incoming.count)
            for item in existingServer {
                let key = idOf(item)
                if seen.insert(key).inserted {
                    result.append(item)
                }
            }
            for item in incoming {
                let key = idOf(item)
                if seen.insert(key).inserted {
                    result.append(item)
                }
            }
            return (result, true)
        }

        return (incoming, false)
    }

    /// 首屏/后台刷新后收敛分页状态：已向前翻页（或保留了更早历史前缀）时绝不倒退 nextBeforeId 或覆盖 hasMoreHistory；
    /// 未翻页时直接按本次首屏响应同步，确保短会话 hasMoreHistory 及时收敛为 false。
    public static func reconcilePaginationAfterLatestRefresh(
        hasLoadedOlderHistory: Bool,
        preservedEarlierPrefix: Bool,
        currentHasMore: Bool,
        currentNextBeforeId: String?,
        responseHasMore: Bool?,
        receivedCount: Int,
        requestedLimit: Int,
        mergedOldestServerId: String?,
        responseNextBeforeId: String?
    ) -> (hasMore: Bool, nextBeforeId: String?) {
        if hasLoadedOlderHistory || preservedEarlierPrefix {
            let keptCursor: String?
            if isValidCursorId(currentNextBeforeId) {
                keptCursor = currentNextBeforeId
            } else {
                keptCursor = isValidCursorId(mergedOldestServerId) ? mergedOldestServerId : nil
            }
            return (currentHasMore, keptCursor)
        }

        let resolvedHasMore = resolveHasMore(
            responseHasMore: responseHasMore,
            receivedCount: receivedCount,
            requestedLimit: requestedLimit,
            oldestMessageId: mergedOldestServerId,
            previousOldestId: nil,
            responseNextBeforeId: responseNextBeforeId
        )
        let resolvedCursor = isValidCursorId(responseNextBeforeId) ? responseNextBeforeId : mergedOldestServerId
        return (resolvedHasMore, resolvedCursor)
    }

    /// 全噪声/不可见空页自动续拉判定：仅在 addedCount == 0、hasMore == true、游标严格前移且未超上限时继续拉下一页。
    public static func shouldContinueEmptyOlderPageLoop(
        addedCount: Int,
        hasMore: Bool,
        previousCursor: String,
        nextCursor: String?,
        consecutiveEmptyPages: Int,
        maxEmptyPages: Int = maxConsecutiveEmptyPages
    ) -> Bool {
        guard addedCount == 0, hasMore else { return false }
        guard consecutiveEmptyPages < max(1, maxEmptyPages) else { return false }
        guard let next = nextCursor, isValidCursorId(next), next != previousCursor else { return false }
        return true
    }
}
// END_CHAT_IMAGE_SCROLL_STABILITY_CORE

// MARK: - 2. 下行附件统一模型与解析器

struct LunaChatAttachmentItem: Identifiable, Equatable {
    let id: String, name: String, isImage: Bool, isVideo: Bool, urlOrPath: String, thumbUrl: String?, mimeType: String, sizeBytes: Int?
    let pixelWidth: CGFloat?, pixelHeight: CGFloat?

    init(
        id: String,
        name: String,
        isImage: Bool,
        isVideo: Bool = false,
        urlOrPath: String,
        thumbUrl: String? = nil,
        mimeType: String,
        sizeBytes: Int?,
        pixelWidth: CGFloat? = nil,
        pixelHeight: CGFloat? = nil
    ) {
        self.id = id; self.name = name; self.isImage = isImage; self.isVideo = isVideo
        self.urlOrPath = urlOrPath; self.thumbUrl = thumbUrl; self.mimeType = mimeType; self.sizeBytes = sizeBytes
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
    }

    var cacheKey: String {
        LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: urlOrPath, fallbackName: name)
    }
    /// 跨列表刷新与附件合并稳定的视图身份键（不依赖易变的数组下标）
    var stableIdentity: String {
        let kind = isImage ? "img" : (isVideo ? "vid" : "file")
        let key = cacheKey.lowercased()
        return key.isEmpty ? "\(kind):\(id)" : "\(kind):\(key)"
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
            appendItem(.init(
                id: "att-\(idx)-\(att.id)",
                name: att.resolvedName,
                isImage: att.resolvedIsImage,
                isVideo: att.resolvedIsVideo,
                urlOrPath: target,
                thumbUrl: att.resolvedThumbURL,
                mimeType: att.resolvedMime,
                sizeBytes: att.size,
                pixelWidth: att.width.map { CGFloat($0) },
                pixelHeight: att.height.map { CGFloat($0) }
            ))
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
