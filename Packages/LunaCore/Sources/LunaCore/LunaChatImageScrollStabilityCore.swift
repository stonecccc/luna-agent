import Foundation
import CoreGraphics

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
