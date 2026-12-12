import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Bots / 消息 / Job 拉取（ETag 304 + compact=1 + 后台解码）、附件上传与消息收发

extension LunaMausBotStore {

    /// 断网防抖判定：认证失效(401/403)立即判为断连，普通网络/超时抖动需连续失败 >= 2 次才置为断连。
    public nonisolated static func shouldMarkDisconnectedAfterRefreshFailure(
        consecutiveFailures: Int,
        httpStatusCode: Int? = nil
    ) -> Bool {
        if let code = httpStatusCode, code == 401 || code == 403 {
            return true
        }
        return consecutiveFailures >= 2
    }

    public func refreshBots() async {
        reloadConfigFromPersistence()
        guard isConfigured else { isConnected = false; return }
        let reqEpoch = routeEpoch
        let reqBaseURL = baseURL
        let reqToken = resolvedToken
        isLoadingBots = true; defer { isLoadingBots = false }
        let reqStart = Date()
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: reqBaseURL, token: reqToken, path: "/api/bots?messages=0&compact=1", timeout: 8, coalesce: true)
            guard reqEpoch == routeEpoch else { return }
            let elapsedMs = max(1, Int(Date().timeIntervalSince(reqStart) * 1000))
            if res.notModified && !bots.isEmpty {
                recordTransportSuccess(reqEpoch: reqEpoch, latencyMs: elapsedMs)
                lastBotsRefreshAt = Date()
                return
            }
            let decoded: [LunaMausBot]? = await Task.detached(priority: .userInitiated) {
                (try? APIClient.decoder.decode(MausBotsEnvelope.self, from: res.data))?.bots ?? (try? APIClient.decoder.decode([LunaMausBot].self, from: res.data))
            }.value
            guard reqEpoch == routeEpoch else { return }
            guard let validBots = decoded, (!validBots.isEmpty || bots.isEmpty) else {
                recordTransportFailure(reqEpoch: reqEpoch, routerReason: "bots-refresh-error")
                return
            }
            if bots != validBots { bots = validBots; localCache.saveBotsAsync(validBots) }
            if let tid = primaryBot?.activeThreadId, !tid.isEmpty { preloadThreadFromDiskIfNeeded(threadId: tid) }
            recordTransportSuccess(reqEpoch: reqEpoch, latencyMs: elapsedMs)
            lastBotsRefreshAt = Date()
        } catch APIClient.ClientError.httpStatus(let code, _) {
            guard recordTransportFailure(reqEpoch: reqEpoch, httpStatusCode: code, routerReason: "bots-refresh-error") else { return }
            if code == 401 || code == 403 {
                lastError = "连接口令已经失效，扫一下电脑的新二维码就能立刻恢复，聊天记录不会丢。"
            } else if bots.isEmpty {
                let mapped = LunaErrorCatalog.map(statusCode: code, isMidChat: true)
                lastError = "\(mapped.title)，\(mapped.detail)"
            }
        } catch {
            if let urlErr = error as? URLError, urlErr.code == .cancelled { return }
            let isTimeout = (error as? URLError)?.code == .timedOut
            guard recordTransportFailure(reqEpoch: reqEpoch, isTimeout: isTimeout, isSSETransport: false, routerReason: "bots-refresh-error") else { return }
            if bots.isEmpty {
                if isServerBusy {
                    lastError = "电脑正在忙，稍候自动刷新。"
                } else {
                    let mapped = LunaErrorCatalog.map(error: error, isMidChat: true, isOnCellularOnly: LunaEndpointRouter.shared.isOnCellularOnly)
                    lastError = "\(mapped.title)，\(mapped.detail)"
                }
            }
        }
    }

    public func loadMessages(
        threadId: String,
        limit: Int = LunaChatPaginationPolicy.defaultPageSize,
        tail: Int? = LunaChatPaginationPolicy.defaultPageSize,
        bypassCoalesce: Bool = false,
        bypassETagCache: Bool = false
    ) async {
        guard !threadId.isEmpty else { return }
        if (_messagesByThread[threadId] ?? []).isEmpty { await preloadThreadFromDiskAsync(threadId: threadId) }
        guard isConfigured else { return }

        let reqEpoch = routeEpoch
        let reqBaseURL = baseURL
        let reqToken = resolvedToken
        let myGen = bumpMessageGeneration(for: threadId)
        let currentCached = _messagesByThread[threadId] ?? []
        let hadCached = !currentCached.isEmpty
        let hasActiveStreamPlaceholder = currentCached.contains { $0.id.hasPrefix("stream-") }
            || (threadStates[threadId]?.activeStreamBubble.isActive == true)
        if !hadCached { setThreadLoading(true, for: threadId) }
        defer { setThreadLoading(false, for: threadId) }
        let reqStart = Date()
        let queryPath: String = {
            if let tail, tail > 0 {
                return "/api/threads/\(threadId)/messages?limit=\(limit)&compact=1&tail=\(tail)"
            }
            return "/api/threads/\(threadId)/messages?limit=\(limit)&compact=1"
        }()
        do {
            let res = try await APIClient.shared.getDataWithCache(
                baseURL: reqBaseURL,
                token: reqToken,
                path: queryPath,
                timeout: 8,
                coalesce: !bypassCoalesce,
                useETagCache: !(bypassETagCache || hasActiveStreamPlaceholder)
            )
            guard reqEpoch == routeEpoch else { return }
            let elapsedMs = max(1, Int(Date().timeIntervalSince(reqStart) * 1000))
            if res.notModified && !(_messagesByThread[threadId] ?? []).isEmpty && !hasActiveStreamPlaceholder {
                recordTransportSuccess(reqEpoch: reqEpoch, latencyMs: elapsedMs)
                return
            }
            let parsed: (valid: Bool, rawCount: Int, visible: [LunaMausMessage], digests: [String: LunaMausDigest], boardSummary: LunaMausBoardSummary?, precomputed: LunaPrecomputedThreadFilterResult?, hasMore: Bool?, nextBeforeId: String?) = await Task.detached(priority: .userInitiated) {
                let raw: [LunaMausMessage]; let summary: LunaMausBoardSummary?; let respHasMore: Bool?; let respBeforeId: String?
                if let env = try? APIClient.decoder.decode(MausMessagesEnvelope.self, from: res.data), let list = env.messages {
                    raw = list
                    summary = env.boardSummary
                    respHasMore = env.hasMore
                    respBeforeId = env.nextBeforeId ?? env.oldestId
                } else if let list = try? APIClient.decoder.decode([LunaMausMessage].self, from: res.data) {
                    raw = list
                    summary = nil
                    respHasMore = nil
                    respBeforeId = nil
                } else {
                    return (false, 0, [], [:], nil, nil, nil, nil)
                }
                var dMap: [String: LunaMausDigest] = [:]; var visible: [LunaMausMessage] = []; visible.reserveCapacity(raw.count)
                for msg in raw {
                    if (msg.kind ?? "text").lowercased() == "digest" { if let tid = msg.turnId, let d = msg.digest { dMap[tid] = d } }
                    else if msg.hasVisibleContent { visible.append(msg) }
                }
                let precomputed = LunaPrecomputedThreadFilterResult.build(from: visible)
                for msg in precomputed.chatDisplay.suffix(16) {
                    if let body = msg.text?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                        _ = LunaMarkdownView.parseSegments(body, isStreaming: false)
                    }
                }
                return (true, raw.count, visible, dMap, summary, precomputed, respHasMore, respBeforeId)
            }.value

            guard reqEpoch == routeEpoch else { return }
            guard parsed.valid else {
                recordTransportFailure(reqEpoch: reqEpoch, routerReason: "messages-decode-error")
                return
            }
            let existing = messagesByThread[threadId] ?? []
            let existingServer = existing.filter { !$0.id.hasPrefix("local-") && !$0.id.hasPrefix("stream-") }
            let hasWidgetDelta: Bool = {
                let oldWidgets = existingServer.filter(\.isWidget)
                let newWidgets = parsed.visible.filter(\.isWidget)
                if oldWidgets.count != newWidgets.count { return true }
                return oldWidgets.map { "\($0.id)|\($0.widget?.rev ?? -1)|\($0.widget?.isExplicitlySettledByServer == true ? 1 : 0)" }
                    != newWidgets.map { "\($0.id)|\($0.widget?.rev ?? -1)|\($0.widget?.isExplicitlySettledByServer == true ? 1 : 0)" }
            }()
            let hasAttachmentDelta: Bool = {
                let oldAttIds = existingServer.filter { !($0.attachments ?? []).isEmpty }.map(\.id)
                let newAttIds = parsed.visible.filter { !($0.attachments ?? []).isEmpty }.map(\.id)
                return oldAttIds != newAttIds
            }()
            if (messageFetchGeneration[threadId] ?? myGen) != myGen,
               !hasActiveStreamPlaceholder,
               !hasWidgetDelta,
               !hasAttachmentDelta,
               parsed.visible.count <= existingServer.count,
               (parsed.visible.last?.at ?? 0) <= (existingServer.last?.at ?? 0) { return }
            if parsed.visible.isEmpty && !existing.isEmpty { return }

            let state = threadState(for: threadId)
            let mergeOutcome = mergeThreadMessages(
                existing: existing,
                existingServer: existingServer,
                incoming: parsed.visible,
                threadId: threadId,
                hasLoadedOlderHistory: state.hasLoadedOlderHistory
            )
            let mergedVisible = mergeOutcome.merged
            let oldestServerId = mergedVisible.first(where: { LunaChatPaginationPolicy.isValidCursorId($0.id) })?.id
            let reconciled = LunaChatPaginationPolicy.reconcilePaginationAfterLatestRefresh(
                hasLoadedOlderHistory: state.hasLoadedOlderHistory,
                preservedEarlierPrefix: mergeOutcome.preservedEarlierPrefix,
                currentHasMore: state.hasMoreHistory,
                currentNextBeforeId: state.nextBeforeId,
                responseHasMore: parsed.hasMore,
                receivedCount: parsed.rawCount,
                requestedLimit: tail ?? limit,
                mergedOldestServerId: oldestServerId,
                responseNextBeforeId: parsed.nextBeforeId
            )
            state.hasMoreHistory = reconciled.hasMore
            state.nextBeforeId = reconciled.nextBeforeId
            var digestsChanged = false; var nextDigests = digestsByTurnId
            for (k, v) in parsed.digests where nextDigests[k] != v { nextDigests[k] = v; digestsChanged = true }
            if digestsChanged { digestsByTurnId = nextDigests }
            var summaryChanged = false
            if let s = parsed.boardSummary, _boardSummaryByThread[threadId] != s { setThreadBoardSummary(s, for: threadId); summaryChanged = true }
            let msgsChanged = existing != mergedVisible
            if msgsChanged {
                let pre = (mergedVisible == parsed.visible) ? parsed.precomputed : nil
                setThreadMessages(mergedVisible, for: threadId, precomputed: pre)
            }
            if msgsChanged || digestsChanged || summaryChanged || !hadCached {
                localCache.saveThreadAsync(threadId: threadId, messages: mergedVisible, digests: digestsByTurnId, boardSummary: _boardSummaryByThread[threadId], sessionLedger: _sessionLedgerByThread[threadId])
            }
            let prefetchImages: [LunaChatAttachmentItem] = mergedVisible.suffix(12).flatMap { LunaMessageAttachmentsExtractor.extract(from: $0).images }
            if !prefetchImages.isEmpty {
                Task.detached(priority: .utility) {
                    await LunaChatImagePrefetcher.shared.prefetch(items: Array(prefetchImages.suffix(6)), maxConcurrent: 3)
                }
            }
            recordTransportSuccess(reqEpoch: reqEpoch, latencyMs: elapsedMs)
        } catch APIClient.ClientError.httpStatus(let code, _) {
            guard recordTransportFailure(reqEpoch: reqEpoch, httpStatusCode: code, isSSETransport: false, routerReason: "messages-http-error") else { return }
            if !hadCached {
                lastError = isServerBusy ? "电脑正在忙，稍候自动刷新。" : APIClient.friendlyErrorMessage(APIClient.ClientError.httpStatus(code, ""), fallback: "加载消息失败，请下拉刷新重试。")
            }
        } catch {
            if let urlErr = error as? URLError, urlErr.code == .cancelled { return }
            let isTimeout = (error as? URLError)?.code == .timedOut
            guard recordTransportFailure(reqEpoch: reqEpoch, isTimeout: isTimeout, isSSETransport: false, routerReason: "messages-load-error") else { return }
            if !hadCached {
                lastError = isServerBusy ? "电脑正在忙，稍候自动刷新。" : LunaFriendlyActionTranslator.translateErrorMessage(error.localizedDescription, fallback: "加载消息失败，请下拉刷新重试。")
            }
        }
    }

    private func mergeThreadMessages(
        existing: [LunaMausMessage],
        existingServer: [LunaMausMessage],
        incoming: [LunaMausMessage],
        threadId: String,
        hasLoadedOlderHistory: Bool
    ) -> (merged: [LunaMausMessage], preservedEarlierPrefix: Bool) {
        let serverMerge = LunaChatPaginationPolicy.mergeLatestPage(
            existingServer: existingServer,
            incoming: incoming,
            hasLoadedOlderHistory: hasLoadedOlderHistory,
            idOf: \.id
        )
        var merged = serverMerge.merged

        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let mergedComparables: [LunaOptimisticMessageComparable] = merged.map { Self.optimisticComparable(for: $0) }
        let activeOutboxStates = threadStates[threadId]?.outboundStatesByMessageId ?? [:]
        for p in existing where p.id.hasPrefix("local-") {
            let localComparable = Self.optimisticComparable(for: p)
            if LunaOptimisticMessageMatcher.isPersisted(local: localComparable, in: mergedComparables) {
                threadStates[threadId]?.setOutboundState(nil, for: p.id)
                outboxQueue.removeFailedEntry(forLocalMessageId: p.id)
                continue
            }
            let outboxState = activeOutboxStates[p.id]
            let protectedByOutbox = outboxState?.preventsExpiryCleanup == true
            let age = nowMs - (p.at ?? 0)
            guard protectedByOutbox || sendingThreadIds.contains(threadId) || (age >= -5_000 && age < 45_000) else {
                threadStates[threadId]?.setOutboundState(nil, for: p.id)
                continue
            }
            merged.append(p)
        }
        let serverSnapshots: [LunaStreamMessageSnapshot] = merged.map {
            LunaStreamMessageSnapshot(
                id: $0.id,
                isUser: $0.isUser,
                isWidget: $0.isWidget,
                text: $0.displayText,
                turnId: $0.turnId,
                turnTerminal: $0.turnTerminal,
                atMs: $0.at
            )
        }
        for s in existing where s.id.hasPrefix("stream-") {
            let streamSnapshot = LunaStreamMessageSnapshot(
                id: s.id,
                isUser: s.isUser,
                isWidget: s.isWidget,
                text: s.displayText,
                turnId: s.turnId,
                turnTerminal: s.turnTerminal,
                atMs: s.at
            )
            if LunaStreamBubbleCoordinator.shouldKeepStreamPlaceholder(streamSnapshot, serverMessages: serverSnapshots, nowMs: nowMs) {
                merged.append(s)
            }
        }
        // 重连或拉到最新服务端消息后，按 turnId、正文前缀、时间戳及 120s 兜底超时自动退役独立尾流式气泡，杜绝锁屏/断网幽灵气泡
        if let bubble = threadStates[threadId]?.activeStreamBubble,
           let bubbleSnapshot = bubble.snapshot(),
           LunaStreamBubbleCoordinator.shouldRetireActiveStreamBubble(
               bubbleSnapshot,
               lastEventAtMs: bubble.lastUpdatedAtMs,
               serverMessages: serverSnapshots,
               nowMs: nowMs
           ) {
            bubble.reset()
            cancelStreamIdleSealTimer(for: threadId)
        }
        return (merged, serverMerge.preservedEarlierPrefix)
    }

    public func loadMessages(for bot: LunaMausBot, limit: Int = LunaChatPaginationPolicy.defaultPageSize) async {
        await loadMessages(threadId: bot.activeThreadId, limit: limit, tail: limit)
    }

    /// 按 `beforeId` + `limit` 向上游标分页拉取更早历史（默认每页 40 条，向后兼容旧版网关）
    @discardableResult
    public func loadOlderMessages(threadId: String, pageSize: Int = LunaChatPaginationPolicy.defaultPageSize) async -> Int {
        guard !threadId.isEmpty, isConfigured else { return 0 }
        let state = threadState(for: threadId)
        guard !state.isLoadingOlderHistory, state.hasMoreHistory else { return 0 }
        let existing = messagesByThread[threadId] ?? []
        let oldestServerId = (LunaChatPaginationPolicy.isValidCursorId(state.nextBeforeId) ? state.nextBeforeId : nil)
            ?? existing.first(where: { LunaChatPaginationPolicy.isValidCursorId($0.id) })?.id
        guard let initialBeforeId = oldestServerId, !initialBeforeId.isEmpty else {
            state.hasMoreHistory = false
            return 0
        }

        state.isLoadingOlderHistory = true
        defer { state.isLoadingOlderHistory = false }

        var currentBeforeId = initialBeforeId
        var consecutiveEmptyPages = 0
        var totalAdded = 0

        while true {
            let path = LunaChatPaginationPolicy.buildOlderMessagesPath(threadId: threadId, beforeId: currentBeforeId, limit: pageSize)
            do {
                let res = try await APIClient.shared.getDataWithCache(
                    baseURL: baseURL,
                    token: resolvedToken,
                    path: path,
                    timeout: 8,
                    coalesce: true,
                    useETagCache: false
                )
                let parsed: (valid: Bool, rawCount: Int, visible: [LunaMausMessage], digests: [String: LunaMausDigest], hasMore: Bool?, nextBeforeId: String?) = await Task.detached(priority: .userInitiated) {
                    let raw: [LunaMausMessage]; let respHasMore: Bool?; let respBeforeId: String?
                    if let env = try? APIClient.decoder.decode(MausMessagesEnvelope.self, from: res.data), let list = env.messages {
                        raw = list
                        respHasMore = env.hasMore
                        respBeforeId = env.nextBeforeId ?? env.oldestId
                    } else if let list = try? APIClient.decoder.decode([LunaMausMessage].self, from: res.data) {
                        raw = list
                        respHasMore = nil
                        respBeforeId = nil
                    } else {
                        return (false, 0, [], [:], nil, nil)
                    }
                    var dMap: [String: LunaMausDigest] = [:]; var visible: [LunaMausMessage] = []; visible.reserveCapacity(raw.count)
                    for msg in raw {
                        if (msg.kind ?? "text").lowercased() == "digest" { if let tid = msg.turnId, let d = msg.digest { dMap[tid] = d } }
                        else if msg.hasVisibleContent { visible.append(msg) }
                    }
                    return (true, raw.count, visible, dMap, respHasMore, respBeforeId)
                }.value

                guard parsed.valid else { break }
                let latestExisting = messagesByThread[threadId] ?? []
                let mergeResult = LunaChatPaginationPolicy.mergeOlderIds(older: parsed.visible, existing: latestExisting, idOf: \.id)

                var digestsChanged = false; var nextDigests = digestsByTurnId
                for (k, v) in parsed.digests where nextDigests[k] != v { nextDigests[k] = v; digestsChanged = true }
                if digestsChanged { digestsByTurnId = nextDigests }

                let newOldestId = mergeResult.merged.first(where: { LunaChatPaginationPolicy.isValidCursorId($0.id) })?.id
                let resolvedHasMore = LunaChatPaginationPolicy.resolveHasMore(
                    responseHasMore: parsed.hasMore,
                    receivedCount: parsed.rawCount,
                    requestedLimit: pageSize,
                    oldestMessageId: newOldestId,
                    previousOldestId: currentBeforeId,
                    addedCount: mergeResult.addedCount,
                    responseNextBeforeId: parsed.nextBeforeId
                )
                let resolvedNextCursor = LunaChatPaginationPolicy.isValidCursorId(parsed.nextBeforeId) ? parsed.nextBeforeId : newOldestId
                state.hasMoreHistory = resolvedHasMore
                state.nextBeforeId = resolvedNextCursor

                if mergeResult.addedCount > 0 || (resolvedNextCursor != nil && resolvedNextCursor != currentBeforeId) {
                    state.hasLoadedOlderHistory = true
                }

                if mergeResult.addedCount > 0 {
                    totalAdded += mergeResult.addedCount
                    setThreadMessages(mergeResult.merged, for: threadId)
                    localCache.saveThreadAsync(threadId: threadId, messages: mergeResult.merged, digests: digestsByTurnId, boardSummary: _boardSummaryByThread[threadId], sessionLedger: _sessionLedgerByThread[threadId])
                    break
                }

                consecutiveEmptyPages += 1
                if LunaChatPaginationPolicy.shouldContinueEmptyOlderPageLoop(
                    addedCount: mergeResult.addedCount,
                    hasMore: resolvedHasMore,
                    previousCursor: currentBeforeId,
                    nextCursor: resolvedNextCursor,
                    consecutiveEmptyPages: consecutiveEmptyPages
                ), let nextCursor = resolvedNextCursor {
                    currentBeforeId = nextCursor
                    continue
                }
                break
            } catch APIClient.ClientError.httpStatus(404, _) {
                state.hasMoreHistory = false
                state.nextBeforeId = nil
                break
            } catch {
                break
            }
        }
        return totalAdded
    }

    public func loadJob(threadId: String, bypassETagCache: Bool = false) async {
        guard !threadId.isEmpty, isConfigured else { return }; let reqStartedAt = Date()
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: baseURL, token: resolvedToken, path: "/api/threads/\(threadId)/job", timeout: 12, coalesce: !bypassETagCache, useETagCache: !bypassETagCache)
            if res.notModified, let cached = _jobByThread[threadId] { setThreadJob(cached, for: threadId, fetchedAt: reqStartedAt); return }
            if let snap = await Task.detached(priority: .userInitiated, operation: { try? APIClient.decoder.decode(LunaMausJobSnapshot.self, from: res.data) }).value { setThreadJob(snap, for: threadId, fetchedAt: reqStartedAt) }
        } catch { LunaLog.cache.debug("refreshThreadJob ignored error: \(error.localizedDescription, privacy: .public)") }
    }

    // MARK: - 附件上传（tus 1.0.0 断点续传 + 老网关降级）与消息收发

    private func uploadBinaryAttachmentLegacy(pathAndQuery: String, data bodyData: Data, contentType: String, fallbackName: String, kind: String, timeout: TimeInterval) async throws -> LunaUploadedAttachment {
        try await LunaTusUploader.shared.uploadLegacyBinary(
            baseURL: baseURL,
            token: resolvedToken,
            pathAndQuery: pathAndQuery,
            data: bodyData,
            contentType: contentType,
            fallbackName: fallbackName,
            kind: kind,
            timeout: timeout
        )
    }

    private static func shouldFallbackToLegacyUpload(after error: Error, dataSize: Int) -> Bool {
        if error is CancellationError { return false }
        if let tusErr = error as? LunaTusUploader.TusError {
            switch tusErr {
            case .unsupportedByGateway, .invalidServerResponse:
                return true
            case .serverRejected(let code, _):
                // 401/413 属于鉴权失败或体积超限，直接提示用户；其余如反代拦截 PATCH/403/405/502 自动回退直传
                return code != 401 && code != 413
            case .interrupted(let sent, _, _):
                // 首片尚未传出且文件不超过 25 MB 时，自动尝试直传兜底，避免被中间代理拦住 tus PATCH
                return sent == 0 && dataSize <= 25 * 1024 * 1024
            case .invalidGatewayURL:
                return false
            }
        }
        return false
    }

    public func uploadAttachmentResumable(data: Data, filename: String, mimeType: String, isImage: Bool, resumeKey: String? = nil, onProgress: (@Sendable (LunaMediaUploadProgress) -> Void)? = nil) async throws -> LunaUploadedAttachment {
        let safeMime = mimeType.isEmpty ? (isImage ? "image/jpeg" : "application/octet-stream") : mimeType
        do {
            return try await LunaTusUploader.shared.upload(baseURL: baseURL, token: resolvedToken, data: data, filename: filename, mimeType: safeMime, kind: isImage ? "image" : "file", resumeKey: resumeKey, onProgress: onProgress)
        } catch {
            guard Self.shouldFallbackToLegacyUpload(after: error, dataSize: data.count) else {
                throw error
            }
            onProgress?(LunaMediaUploadProgress(sentBytes: 0, totalBytes: Int64(data.count), isResumed: false))
            let isVideo = !isImage && LunaAttachmentFormatters.isVideo(filename: filename, mime: safeMime)
            let path = isImage ? "/api/attachments?uploadId=\(UUID().uuidString)" : "/api/files?name=\(filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "file.bin")"
            let legacy = try await uploadBinaryAttachmentLegacy(pathAndQuery: path, data: data, contentType: safeMime, fallbackName: filename, kind: isImage ? "image" : "file", timeout: isVideo ? 300 : (isImage ? 90 : 180))
            onProgress?(LunaMediaUploadProgress(sentBytes: Int64(data.count), totalBytes: Int64(data.count), isResumed: false))
            return legacy
        }
    }

    public func uploadImageAttachment(jpegData: Data, filename: String) async throws -> (path: String, name: String) {
        let r = try await uploadAttachmentResumable(data: jpegData, filename: filename, mimeType: "image/jpeg", isImage: true); return (r.path, r.name)
    }
    public func uploadFileAttachment(data fileData: Data, filename: String, mimeType: String) async throws -> (path: String, name: String) {
        let r = try await uploadAttachmentResumable(data: fileData, filename: filename, mimeType: mimeType, isImage: false); return (r.path, r.name)
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func attachmentMatchKeys(for msg: LunaMausMessage) -> Set<String> {
        var keys = Set<String>()
        for att in msg.attachments ?? [] {
            for candidate in [att.path, att.url, att.downloadUrl, att.name] {
                if let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                    let norm = LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: raw, fallbackName: att.resolvedName).lowercased()
                    if !norm.isEmpty { keys.insert(norm) }
                }
            }
        }
        let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
        for item in ext.images + ext.files {
            let k = item.cacheKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !k.isEmpty { keys.insert(k) }
        }
        return keys
    }

    private static func optimisticComparable(for msg: LunaMausMessage) -> LunaOptimisticMessageComparable {
        let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
        return LunaOptimisticMessageComparable(
            isUser: msg.isUser,
            cleanText: ext.cleanText,
            atMs: msg.at,
            attachmentKeys: attachmentMatchKeys(for: msg)
        )
    }

    private static func friendlyUploadErrorMessage(for error: Error, filename: String) -> String {
        if let tusErr = error as? LunaTusUploader.TusError {
            if case .serverRejected(let code, _) = tusErr {
                if code == 401 || code == 403 { return "连接口令已失效，扫一下电脑端新二维码就能恢复上传。" }
                if code == 413 { return "「\(filename)」文件太大了，建议先压缩或剪短后再发。" }
                if code >= 500 { return "电脑端暂时有点忙，稍等几秒点「继续上传」即可重试。" }
            }
            return tusErr.localizedDescription
        }
        if case APIClient.ClientError.httpStatus(let code, _) = error {
            if code == 401 || code == 403 { return "连接口令已失效，扫一下电脑端新二维码就能恢复上传。" }
            if code == 413 { return "「\(filename)」文件太大了，建议先压缩或剪短后再发。" }
            if code == 404 { return "电脑端版本较旧暂不支持此类上传，请更新后点「继续上传」。" }
            if code >= 500 { return "电脑端暂时有点忙，稍等几秒点「继续上传」即可重试。" }
        }
        if let urlErr = error as? URLError {
            if [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlErr.code) { return "网络已断开，连上网后点「继续上传」可从断点接着传。" }
            if urlErr.code == .timedOut { return "当前网络较慢，上传超时，点「继续上传」可从断点接着传。" }
        }
        return "「\(filename)」没传完，点「继续上传」可从断点接着传。"
    }

    @discardableResult
    public func sendMessageWithAttachments(to bot: LunaMausBot, threadId explicitThreadId: String? = nil, text rawText: String, attachments: [(filename: String, mimeType: String, data: Data, isImage: Bool)]) async -> Bool {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return false }
        var uploaded: [LunaUploadedAttachment] = []
        for att in attachments {
            do { uploaded.append(try await uploadAttachmentResumable(data: att.data, filename: att.filename, mimeType: att.mimeType, isImage: att.isImage)) }
            catch { lastError = Self.friendlyUploadErrorMessage(for: error, filename: att.filename); return false }
        }
        return await dispatchMessageWithUploadedAttachments(to: bot, threadId: explicitThreadId, trimmedText: trimmed, uploadedAttachments: uploaded, retryImages: [], retryFiles: [])
    }

    @discardableResult
    public func sendMessage(to bot: LunaMausBot, threadId explicitThreadId: String? = nil, text rawText: String, images: [LunaPendingChatImage] = [], files: [LunaPendingChatFile] = [], clientContext: [String: Any]? = nil) async -> Bool {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return false }
        let tid = (explicitThreadId?.isEmpty == false ? explicitThreadId! : bot.activeThreadId)
        let state = threadState(for: tid)
        guard isConfigured else {
            let msg = "助手还没连上，请先完成配对或检查网络。"; lastError = msg
            state.beginLiveSend(statusText: "收到，正在处理…", retryText: rawText, retryImages: images, retryFiles: files); state.markLiveFailed(msg)
            return false
        }
        if images.isEmpty && files.isEmpty {
            state.beginLiveSend(statusText: "收到，正在处理…", retryText: rawText, retryImages: [], retryFiles: [])
            syncSystemLiveActivity()
            return await dispatchMessageWithUploadedAttachments(to: bot, threadId: tid, trimmedText: trimmed, uploadedAttachments: [], retryImages: [], retryFiles: [], clientContext: clientContext)
        }
        let statuses = images.map { LunaPendingUploadItemStatus(id: $0.id, filename: $0.filename, isImage: true, sizeBytes: $0.jpegData.count, phase: .waiting) }
            + files.map { LunaPendingUploadItemStatus(id: $0.id, filename: $0.filename, isImage: false, sizeBytes: $0.data.count, phase: .waiting) }
        state.pendingUploadBatch = LunaPendingUploadBatch(id: "upload-\(UUID().uuidString)", createdAt: Date(), text: trimmed, images: images, files: files, items: statuses, completedAttachments: [:], isUploading: true, overallError: nil)
        return await executePendingUploadBatch(for: bot, threadId: tid, clientContext: clientContext)
    }

    @discardableResult
    public func retryPendingUpload(to bot: LunaMausBot, threadId explicitThreadId: String? = nil) async -> Bool {
        let tid = (explicitThreadId?.isEmpty == false ? explicitThreadId! : bot.activeThreadId)
        guard let batch = threadState(for: tid).pendingUploadBatch, !batch.isUploading else { return false }
        return await executePendingUploadBatch(for: bot, threadId: tid)
    }

    public func cancelPendingUpload(threadId: String) { threadState(for: threadId).pendingUploadBatch = nil }

    private func uploadSingleBatchItem(threadId tid: String, itemId: UUID, data: Data, filename: String, mimeType: String, isImage: Bool, previewImage: UIImage? = nil, batch: inout LunaPendingUploadBatch) async -> Bool {
        let state = threadState(for: tid)
        if batch.completedAttachments[itemId] != nil { updatePendingUploadItem(threadId: tid, itemId: itemId, phase: .uploaded); return true }
        let total = Int64(data.count)
        updatePendingUploadItem(threadId: tid, itemId: itemId, phase: .uploading(fraction: 0.02, sentBytes: 0, totalBytes: total, isResumed: false))
        do {
            let uploaded = try await uploadAttachmentResumable(data: data, filename: filename, mimeType: mimeType, isImage: isImage) { [weak self] p in
                Task { @MainActor [weak self] in self?.updatePendingUploadItem(threadId: tid, itemId: itemId, phase: .uploading(fraction: p.fraction, sentBytes: p.sentBytes, totalBytes: p.totalBytes, isResumed: p.isResumed)) }
            }
            batch.completedAttachments[itemId] = uploaded; state.pendingUploadBatch?.completedAttachments[itemId] = uploaded
            updatePendingUploadItem(threadId: tid, itemId: itemId, phase: .uploaded)
            if isImage, let previewImage {
                let cacheKey = LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: uploaded.path, fallbackName: uploaded.name)
                LunaChatImageMemoryCache.shared.set(previewImage, for: cacheKey)
                if let uploadedUrl = uploaded.url, !uploadedUrl.isEmpty {
                    let urlKey = LunaChatImageLayoutMetrics.normalizedCacheKey(urlOrPath: uploadedUrl, fallbackName: uploaded.name)
                    if urlKey != cacheKey { LunaChatImageMemoryCache.shared.set(previewImage, for: urlKey) }
                }
                let rawTail = (uploaded.path as NSString).lastPathComponent
                let target = uploaded.url ?? "/api/attachments/\(rawTail.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawTail)"
                Task.detached(priority: .utility) { await LunaMediaCacheService.shared.seedThumbnailCache(urlOrPath: target, data: data) }
            } else if LunaAttachmentFormatters.isVideo(filename: uploaded.name, mime: uploaded.mime) {
                let cacheKey = (uploaded.path as NSString).lastPathComponent
                let target = uploaded.url ?? "/api/attachments/\(cacheKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cacheKey)"
                if let previewImage {
                    LunaChatImageMemoryCache.shared.set(previewImage, for: "vthumb:\(cacheKey)")
                }
                let localDest = LunaMediaCacheService.originalCacheURL(urlOrPath: target, filename: uploaded.name)
                Task.detached(priority: .utility) {
                    if !FileManager.default.fileExists(atPath: localDest.path) {
                        try? data.write(to: localDest, options: .atomic)
                    }
                }
            }
            return true
        } catch {
            let friendly = Self.friendlyUploadErrorMessage(for: error, filename: filename)
            let (sent, tot): (Int64, Int64) = { if case LunaTusUploader.TusError.interrupted(let s, let t, _) = error { return (s, t) }; return (0, total) }()
            updatePendingUploadItem(threadId: tid, itemId: itemId, phase: .failed(message: friendly, sentBytes: sent, totalBytes: tot))
            state.pendingUploadBatch?.isUploading = false; state.pendingUploadBatch?.overallError = friendly; lastError = friendly
            return false
        }
    }

    private func executePendingUploadBatch(for bot: LunaMausBot, threadId tid: String, clientContext: [String: Any]? = nil) async -> Bool {
        let state = threadState(for: tid)
        guard var batch = state.pendingUploadBatch else { return false }
        batch.isUploading = true; batch.overallError = nil; state.pendingUploadBatch = batch
        for img in batch.images { if !(await uploadSingleBatchItem(threadId: tid, itemId: img.id, data: img.jpegData, filename: img.filename, mimeType: "image/jpeg", isImage: true, previewImage: img.previewImage, batch: &batch)) { return false } }
        for file in batch.files { if !(await uploadSingleBatchItem(threadId: tid, itemId: file.id, data: file.data, filename: file.filename, mimeType: file.mimeType, isImage: false, previewImage: file.previewImage, batch: &batch)) { return false } }
        let ordered = (batch.images.map(\.id) + batch.files.map(\.id)).compactMap { state.pendingUploadBatch?.completedAttachments[$0] ?? batch.completedAttachments[$0] }
        state.beginLiveSend(statusText: "收到，正在处理…", retryText: batch.text, retryImages: batch.images, retryFiles: batch.files)
        syncSystemLiveActivity()
        let ok = await dispatchMessageWithUploadedAttachments(to: bot, threadId: tid, trimmedText: batch.text, uploadedAttachments: ordered, retryImages: batch.images, retryFiles: batch.files, clientContext: clientContext)
        if ok { state.pendingUploadBatch = nil } else { state.pendingUploadBatch?.isUploading = false; state.pendingUploadBatch?.overallError = lastError ?? "消息发送未成功，附件已传好，点「继续上传」直接重发。" }
        return ok
    }

    private func updatePendingUploadItem(threadId: String, itemId: UUID, phase: LunaPendingUploadItemStatus.Phase) {
        let state = threadState(for: threadId)
        guard var batch = state.pendingUploadBatch, let idx = batch.items.firstIndex(where: { $0.id == itemId }) else { return }
        batch.items[idx].phase = phase; state.pendingUploadBatch = batch
    }

    private func dispatchMessageWithUploadedAttachments(to bot: LunaMausBot, threadId explicitThreadId: String?, trimmedText: String, uploadedAttachments: [LunaUploadedAttachment], retryImages: [LunaPendingChatImage], retryFiles: [LunaPendingChatFile], clientContext: [String: Any]? = nil) async -> Bool {
        let tid = (explicitThreadId?.isEmpty == false ? explicitThreadId! : bot.activeThreadId)
        let state = threadState(for: tid)
        // 无论是否经由 tus 断点续传，OpenMausBot 上游 POST /api/bots/:id/messages
        // 仅从 text 中的 <attached-image>/<attached-file> 标签识别并持久化附件，忽略顶层 attachments 字段。
        var textParts = uploadedAttachments.map {
            "<\($0.kind == "image" ? "attached-image" : "attached-file") path=\"\(Self.xmlEscape($0.path))\" name=\"\(Self.xmlEscape($0.name))\" />"
        }
        if !trimmedText.isEmpty { textParts.append(trimmedText) }
        let finalText = textParts.joined(separator: "\n\n")
        let optimisticAtts: [LunaMausAttachment]? = uploadedAttachments.isEmpty ? nil : uploadedAttachments.map {
            LunaMausAttachment(kind: $0.kind, path: $0.path, name: $0.name, mime: $0.mime, mimeType: $0.mime, isImage: $0.kind == "image", size: $0.size, url: $0.url, downloadUrl: $0.url, thumbUrl: $0.thumbUrl)
        }
        let sendId = UUID().uuidString
        let localId = "local-\(sendId)"
        bumpMessageGeneration(for: tid)
        let optimistic = LunaMausMessage(
            id: localId,
            at: Date().timeIntervalSince1970 * 1000.0,
            role: "user",
            kind: "text",
            text: finalText,
            displayTextOverride: uploadedAttachments.isEmpty ? nil : trimmedText,
            attachments: optimisticAtts,
            turnId: nil,
            turnTerminal: nil,
            turnSucceeded: nil,
            digest: nil
        )
        var existing = _messagesByThread[tid] ?? []; existing.append(optimistic)
        state.setOutboundState(.sending, for: localId)
        setThreadMessages(existing, for: tid)
        localCache.saveThreadAsync(threadId: tid, messages: existing, digests: digestsByTurnId)

        let contextJSON: Data? = {
            guard let clientContext, !clientContext.isEmpty else { return nil }
            return try? JSONSerialization.data(withJSONObject: clientContext)
        }()
        let entry = LunaOutboundQueueEntry(
            sendId: sendId,
            botId: bot.id,
            threadId: tid,
            finalText: finalText,
            uploadedAttachments: uploadedAttachments,
            clientContextJSON: contextJSON
        )

        // P0-2 非阻塞发件箱：0ms 上屏后立即释放输入框，后台按 threadId 串行保序投递，绝不等待 refreshThreadAfterAction
        outboxQueue.enqueue(entry) { [weak self] queuedEntry in
            guard let self else { return false }
            return await self.deliverOutboxEntry(queuedEntry)
        }
        return true
    }

    private func deliverOutboxEntry(_ entry: LunaOutboundQueueEntry) async -> Bool {
        let tid = entry.threadId
        let state = threadState(for: tid)
        state.setOutboundState(.sending, for: entry.localMessageId)

        var payload: [String: Any] = [
            "text": entry.finalText,
            "threadId": tid,
            "sendId": entry.id
        ]
        if !entry.uploadedAttachments.isEmpty {
            payload["attachments"] = entry.uploadedAttachments.map { $0.toMessagePayloadDictionary() }
        }
        if let ctxData = entry.clientContextJSON,
           let ctxObj = try? JSONSerialization.jsonObject(with: ctxData) as? [String: Any],
           !ctxObj.isEmpty {
            payload["clientContext"] = ctxObj
        }

        do {
            let (respData, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/bots/\(entry.botId)/messages",
                method: "POST",
                jsonBody: payload,
                timeout: 30
            )
            guard (200...299).contains(http.statusCode) else {
                let err = LunaFriendlyActionTranslator.translateErrorMessage(
                    Self.extractServerError(from: respData),
                    fallback: "消息没发出去，点气泡旁「重试」即可重发。"
                )
                state.setOutboundState(.failed(reason: err), for: entry.localMessageId)
                let startedAt = state.liveActivity?.startedAt
                lastError = err
                state.markLiveFailed(err)
                syncSystemLiveActivity(terminalThreadId: tid, terminalPhase: .failed, terminalSummary: err, terminalStartedAt: startedAt)
                return false
            }

            let parsed = LunaOutboundSendResponse.parse(data: respData)
            if let deliveryState = parsed.resolvedDeliveryState() {
                state.setOutboundState(deliveryState, for: entry.localMessageId)
            } else {
                state.setOutboundState(nil, for: entry.localMessageId)
            }
            outboxQueue.removeFailedEntry(forLocalMessageId: entry.localMessageId)
            lastError = nil
            state.markLiveProcessing()
            syncSystemLiveActivity()
            // 后台异步静默刷新，绝不阻塞 Outbox 与发送键
            Task { @MainActor [weak self] in
                await self?.refreshThreadAfterAction(tid)
            }
            return true
        } catch {
            let err = (error as? URLError)?.code == .timedOut
                ? "网络有点慢，没能送达，点「重试」再发一次。"
                : LunaFriendlyActionTranslator.translateErrorMessage(error.localizedDescription, fallback: "没连上电脑，点「重试」再发一次。")
            state.setOutboundState(.failed(reason: err), for: entry.localMessageId)
            let startedAt = state.liveActivity?.startedAt
            lastError = err
            state.markLiveFailed(err)
            syncSystemLiveActivity(terminalThreadId: tid, terminalPhase: .failed, terminalSummary: err, terminalStartedAt: startedAt)
            return false
        }
    }

    /// 点击失败气泡旁「重试」：复用原 sendId 幂等重发，绝不重复建消息。
    public func retryFailedOutboxMessage(threadId: String, localMessageId: String) {
        guard let entry = outboxQueue.failedEntry(forLocalMessageId: localMessageId) else { return }
        let state = threadState(for: threadId)
        state.setOutboundState(.sending, for: localMessageId)
        outboxQueue.enqueue(entry) { [weak self] queuedEntry in
            guard let self else { return false }
            return await self.deliverOutboxEntry(queuedEntry)
        }
    }

    /// 排队中的消息一键「立刻插队」：调 OpenMausBot /queue/:queueId/steer。
    public func steerQueuedMessage(botId: String, threadId: String, localMessageId: String, queueId: String) async {
        guard isConfigured, !botId.isEmpty, !queueId.isEmpty else { return }
        let state = threadState(for: threadId)
        do {
            let (_, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/bots/\(botId)/queue/\(queueId)/steer",
                method: "POST",
                jsonBody: [:],
                timeout: 10
            )
            if (200...299).contains(http.statusCode) {
                state.setOutboundState(.steered, for: localMessageId)
                Task { @MainActor [weak self] in
                    await self?.refreshThreadAfterAction(threadId)
                }
            }
        } catch {
            lastError = "暂时没能插队，消息仍在安全排队中。"
        }
    }

    /// 排队中的消息一键「撤回」：调 OpenMausBot DELETE /queue/:queueId。
    public func cancelQueuedMessage(botId: String, threadId: String, localMessageId: String, queueId: String) async {
        guard isConfigured, !botId.isEmpty, !queueId.isEmpty else { return }
        let state = threadState(for: threadId)
        do {
            let (_, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/bots/\(botId)/queue/\(queueId)",
                method: "DELETE",
                timeout: 10
            )
            if (200...299).contains(http.statusCode) || http.statusCode == 404 {
                state.setOutboundState(nil, for: localMessageId)
                outboxQueue.removeFailedEntry(forLocalMessageId: localMessageId)
                if var list = _messagesByThread[threadId] {
                    list.removeAll { $0.id == localMessageId }
                    setThreadMessages(list, for: threadId, allowEmpty: true)
                    localCache.saveThreadAsync(threadId: threadId, messages: list, digests: digestsByTurnId)
                }
            }
        } catch {
            lastError = "撤回没成功，请检查网络后再试。"
        }
    }

    public func submitWidgetAction(to bot: LunaMausBot, threadId explicitThreadId: String? = nil, messageId: String, ref: String, label: String, rev: Int? = nil, values: [String: LunaWidgetFieldValue] = [:], other: [String: String] = [:], extraNote: String? = nil, recordedNote: String? = nil, forceTextReply: Bool = false) async -> (ok: Bool, errorMessage: String?) {
        guard isConfigured else { return (false, "请先配置服务地址与访问密钥") }
        let tid = (explicitThreadId?.isEmpty == false ? explicitThreadId! : bot.activeThreadId)
        guard !tid.isEmpty, !messageId.isEmpty else { return (false, "当前会话信息不完整，请刷新后重试") }
        let cleanExtra = (extraNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRecorded = (recordedNote ?? extraNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLabel = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "已确认" : label
        let state = threadState(for: tid)
        var body: [String: Any] = ["threadId": tid, "sendId": UUID().uuidString]
        var optimisticMsgId: String? = nil

        if forceTextReply || !cleanExtra.isEmpty {
            var lines: [String] = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [cleanExtra.isEmpty && values.isEmpty && other.isEmpty ? label : "已选：\(label)"]
            for (k, v) in values.sorted(by: { $0.key < $1.key }) { let t = v.textValue.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty && t != "false" { lines.append("\(k): \(t == "true" ? "是" : t)") } }
            for (k, v) in other.sorted(by: { $0.key < $1.key }) { let t = v.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { lines.append("\(k): \(t)") } }
            if !cleanExtra.isEmpty { lines.append("备注：\(cleanExtra)") }
            let composedText = lines.isEmpty ? displayLabel : lines.joined(separator: "\n")
            body["text"] = composedText; body["replyToId"] = messageId

            let localId = "local-\(UUID().uuidString)"
            optimisticMsgId = localId
            let optimistic = LunaMausMessage(id: localId, at: Date().timeIntervalSince1970 * 1000.0, role: "user", kind: "text", text: composedText)
            var current = _messagesByThread[tid] ?? []
            current.append(optimistic)
            setThreadMessages(current, for: tid)
        } else {
            var actionObj: [String: Any] = ["messageId": messageId, "ref": ref]
            if !values.isEmpty { actionObj["values"] = values.mapValues(\.anyJSONValue) }
            let nonEmptyOther = other.compactMapValues { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
            if !nonEmptyOther.isEmpty { actionObj["other"] = nonEmptyOther }
            if let rev { actionObj["rev"] = rev }
            body["widgetAction"] = actionObj
        }

        // 乐观即时切换为「已选」态，绝不锁底部输入框（随时允许边点卡片边发文字）
        let hadPreviousReceipt = LunaWidgetLocalReceiptStore.shared.receipt(for: messageId) != nil
        LunaWidgetLocalReceiptStore.shared.record(messageId: messageId, label: displayLabel, note: cleanRecorded.isEmpty ? nil : cleanRecorded)
        state.markLiveProcessing(statusText: "已提交「\(displayLabel)」，正在处理…"); syncSystemLiveActivity(); bumpMessageGeneration(for: tid)
        do {
            let (respData, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(bot.id)/messages", method: "POST", jsonBody: body, timeout: 30)
            guard (200...299).contains(http.statusCode) else {
                if http.statusCode != 409 && !hadPreviousReceipt {
                    LunaWidgetLocalReceiptStore.shared.remove(messageId: messageId)
                }
                if let localId = optimisticMsgId, var list = _messagesByThread[tid] {
                    list.removeAll { $0.id == localId }; setThreadMessages(list, for: tid)
                }
                let err = LunaFriendlyActionTranslator.translateErrorMessage(Self.extractServerError(from: respData), fallback: http.statusCode == 409 ? "该卡片已提交或已更新，正在为你同步最新状态。" : "这次没提交成功，请点重试。")
                lastError = err; state.clearLiveActivity()
                if http.statusCode == 409 { Task { await loadMessages(threadId: tid, bypassCoalesce: true) } }
                return (false, err)
            }
            invalidateBoardCache()
            lastError = nil
            LunaNotificationCenterStore.shared.clearPendingDecisionRecord(botId: bot.id, threadId: tid)
            // 后台静默同步服务端消息与状态，避免与 SSE 推送重叠触发重复刷新和视图跳动
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard let self else { return }
                async let m: Void = self.loadMessages(threadId: tid, bypassCoalesce: false)
                async let j: Void = self.loadJob(threadId: tid)
                async let b: Void = self.refreshBots()
                _ = await (m, j, b)
            }
            return (true, nil)
        } catch {
            if !hadPreviousReceipt { LunaWidgetLocalReceiptStore.shared.remove(messageId: messageId) }
            if let localId = optimisticMsgId, var list = _messagesByThread[tid] {
                list.removeAll { $0.id == localId }; setThreadMessages(list, for: tid)
            }
            let err = (error as? URLError)?.code == .timedOut ? "提交超时，请检查网络后重试。" : LunaFriendlyActionTranslator.translateErrorMessage(error.localizedDescription, fallback: "提交失败，请检查网络后重试。")
            lastError = err; state.clearLiveActivity(); return (false, err)
        }
    }

    public func interrupt(bot: LunaMausBot, threadId explicitThreadId: String? = nil) async {
        guard isConfigured else { return }
        let tid = (explicitThreadId?.isEmpty == false ? explicitThreadId! : bot.activeThreadId)
        threadStates[tid]?.clearLiveActivity()
        _ = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(bot.id)/interrupt", method: "POST", jsonBody: ["threadId": tid], timeout: 20)
        await refreshThreadAfterAction(tid)
    }

    public func compactContext(botId: String, threadId: String) async -> (ok: Bool, message: String) {
        let cBot = botId.trimmingCharacters(in: .whitespacesAndNewlines), cTid = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured else { return (false, "请先配置服务地址与访问密钥") }
        guard !cBot.isEmpty, !cTid.isEmpty else { return (false, "当前会话信息不完整，请刷新后重试") }
        let state = threadState(for: cTid)
        guard !state.isCompactingContext else { return (false, "正在压缩上下文，请稍候…") }

        let beforeTask = bots.first(where: { $0.id == cBot })?.tasks?.first(where: { $0.threadId == cTid })
        let beforeMsgs = _messagesByThread[cTid] ?? []
        let beforeDisp = LunaContextDisplayState.resolve(task: beforeTask, messages: beforeMsgs)
        let beforeTokens = beforeDisp.effectiveTokens ?? beforeTask?.usage?.context?.tokens ?? 0
        let beforeCompId = beforeMsgs.last(where: { $0.isCompaction })?.id

        state.isCompactingContext = true; manualCompactingThreads.insert(cTid)
        defer { state.isCompactingContext = false; manualCompactingThreads.remove(cTid) }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(cBot)/compact", method: "POST", jsonBody: ["threadId": cTid], timeout: 30)
            if http.statusCode == 409 { return (false, "当前正在回复中，请等本轮结束后再压缩") }
            guard (200...299).contains(http.statusCode) else { return (false, LunaFriendlyActionTranslator.translateErrorMessage(Self.extractServerError(from: data), fallback: "上下文压缩失败，请稍后重试。")) }
            lastError = nil
            var idlePolls = 0
            for pollIdx in 0..<36 {
                let pollIntervalMs: Int = pollIdx == 0 ? 800 : (pollIdx < 5 ? 1200 : (pollIdx < 12 ? 1800 : 2500))
                try? await Task.sleep(for: .milliseconds(pollIntervalMs))
                await refreshThreadAfterAction(cTid)
                let afterTask = bots.first(where: { $0.id == cBot })?.tasks?.first(where: { $0.threadId == cTid })
                let afterMsgs = _messagesByThread[cTid] ?? []
                let afterComp = afterMsgs.last(where: { $0.isCompaction })
                let afterRaw = afterTask?.usage?.context?.tokens ?? 0
                let afterDisp = LunaContextDisplayState.resolve(task: afterTask, messages: afterMsgs)
                let dropped = beforeTokens > 0 && afterRaw > 0 && afterRaw < beforeTokens
                if (afterComp?.id != nil && afterComp?.id != beforeCompId) || dropped {
                    let afterTok = dropped ? afterRaw : ((afterDisp.effectiveTokens ?? 0) > 0 ? afterDisp.effectiveTokens! : (afterComp?.compaction?.estimatedTokensAfter ?? 0))
                    let refBefore = max(beforeTokens, afterComp?.compaction?.tokensBefore ?? 0)
                    if refBefore > 0 && afterTok > 0 && afterTok < refBefore {
                        let pct = max(1, Int((Double(refBefore - afterTok) / Double(refBefore) * 100.0).rounded()))
                        return (true, "上下文已压缩：\(LunaMausTask.formatContextTokens(refBefore, window: nil)) → \(LunaMausTask.formatContextTokens(afterTok, window: nil, approximate: !dropped))（减少约 \(pct)%）")
                    }
                    return (true, "上下文已压缩，关键要点已保留")
                }
                let busy = (threadState(for: cTid).job?.isActive ?? false) || (bots.first(where: { $0.id == cBot })?.isBusy ?? false)
                if !busy {
                    idlePolls += 1
                    if pollIdx >= 2 && idlePolls >= 3 {
                        if beforeDisp.isFreshlyCompacted { return (false, "当前上下文已是压缩状态，发新消息后再压缩即可") }
                        if afterMsgs.filter({ !$0.isCompaction }).count < 2 { return (false, "当前对话历史较短，暂无需压缩") }
                        return (false, "未产生新的压缩记录，可能当前上下文无需压缩或该模型暂不支持")
                    }
                } else { idlePolls = 0 }
            }
            return (true, "后台仍在整理上下文要点，完成后将自动刷新")
        } catch { return (false, LunaFriendlyActionTranslator.translateErrorMessage(error.localizedDescription, fallback: "上下文压缩失败，请检查网络后重试。")) }
    }

    public func startFreshContext(botId: String, threadId: String) async -> (ok: Bool, message: String) {
        let cBot = botId.trimmingCharacters(in: .whitespacesAndNewlines), cTid = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured else { return (false, "请先配置服务地址与访问密钥") }
        guard !cBot.isEmpty, !cTid.isEmpty else { return (false, "当前会话信息不完整，请刷新后重试") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(cBot)/start-fresh", method: "POST", jsonBody: ["threadId": cTid], timeout: 30)
            if http.statusCode == 409 { return (false, "当前正在回复中，稍后再试") }
            guard (200...299).contains(http.statusCode) else { return (false, LunaFriendlyActionTranslator.translateErrorMessage(Self.extractServerError(from: data), fallback: "操作失败，请稍后重试。")) }
            lastError = nil; await refreshThreadAfterAction(cTid)
            return (true, "已清空上下文，下条消息将全新开始")
        } catch { return (false, LunaFriendlyActionTranslator.translateErrorMessage(error.localizedDescription, fallback: "操作失败，请检查网络后重试。")) }
    }

    public func setContextAutoCompactMode(_ mode: LunaContextAutoCompactMode) async -> (ok: Bool, syncedToServer: Bool, message: String) {
        contextAutoCompactMode = mode; defaults.set(mode.rawValue, forKey: contextAutoCompactModeKey)
        LunaICloudSyncService.shared.markLocalSectionChanged("contextAutoCompact")
        guard isConfigured else { contextModeSyncedToGateway = false; return (true, false, "已切换为「\(mode.title)」（\(mode.subtitle)）") }
        isSyncingContextMode = true; defer { isSyncingContextMode = false }
        let ok = (try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/config", method: "PUT", jsonBody: ["contextMode": mode.rawValue, "context": ["autoCompact": true, "compactAt": mode.thresholdFraction]], timeout: 15)).map { (200...299).contains($0.1.statusCode) } ?? false
        contextModeSyncedToGateway = ok
        return (true, ok, ok ? "已切换为「\(mode.title)」（\(mode.subtitle)）" : "已切换为「\(mode.title)」（客户端自动执行，网关待同步）")
    }

    @discardableResult
    public func evaluateAutoCompactIfNeeded(botId: String, threadId: String, task: LunaMausTask?, isBusy: Bool) async -> String? {
        let cBot = botId.trimmingCharacters(in: .whitespacesAndNewlines), cTid = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured, !isBusy, !cBot.isEmpty, !cTid.isEmpty else { return nil }
        let state = threadState(for: cTid)
        guard !state.isCompactingContext else { return nil }
        let msgs = _messagesByThread[cTid] ?? []
        let resolvedTask = task ?? bots.first(where: { $0.id == cBot })?.tasks?.first(where: { $0.threadId == cTid })
        guard !LunaContextDisplayState.resolve(task: resolvedTask, messages: msgs).isFreshlyCompacted,
              let tokens = resolvedTask?.usage?.context?.tokens, tokens > 0, let window = resolvedTask?.usage?.context?.window, window > 0 else { return nil }
        let mode = contextAutoCompactMode
        guard Double(tokens) / Double(window) >= mode.thresholdFraction else { return nil }
        let now = Date()
        if let prev = lastAutoCompactAttemptByThread[cTid], now.timeIntervalSince(prev.at) < 90 || (msgs.count <= prev.msgCount && tokens <= prev.tokens) { return nil }
        lastAutoCompactAttemptByThread[cTid] = (now, msgs.count, tokens)
        guard (await compactContext(botId: cBot, threadId: cTid)).ok else { return nil }
        let afterTask = bots.first(where: { $0.id == cBot })?.tasks?.first(where: { $0.threadId == cTid })
        let pct = Int((LunaContextDisplayState.resolve(task: afterTask, messages: _messagesByThread[cTid] ?? []).usageFraction * 100.0).rounded())
        let notice = pct > 0 ? "\(mode.autoCompactToastPrefix)，上下文降至约 \(pct)%" : "\(mode.autoCompactToastPrefix)，关键要点已保留"
        state.postAutoCompactNotice(notice); return notice
    }

    // MARK: - 会话关闭与恢复

    public func closeThread(botId: String, threadId: String) async -> (ok: Bool, syncedToServer: Bool, message: String) {
        let cBot = botId.trimmingCharacters(in: .whitespacesAndNewlines), cTid = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cBot.isEmpty, !cTid.isEmpty else { return (false, false, "会话信息不完整，请刷新后重试") }
        let archivedMs = Date().timeIntervalSince1970 * 1000.0
        markThreadLocallyClosed(cTid); applyOptimisticArchiveState(botId: cBot, threadId: cTid, archivedAt: archivedMs)
        guard isConfigured else { return (true, false, "已在本地隐藏会话（未连接服务）") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(cBot)/tasks/\(cTid)", method: "PATCH", jsonBody: ["archivedAt": Int64(archivedMs)], timeout: 20)
            if (200...299).contains(http.statusCode) {
                lastError = nil; await refreshBots()
                if bots.first(where: { $0.id == cBot })?.tasks?.first(where: { $0.threadId == cTid })?.isArchivedOrClosed == true { unmarkThreadLocallyClosed(cTid) }
                return (true, true, "已关闭会话")
            }
            if http.statusCode == 409 { return (true, false, "会话仍在执行中，已先在本地隐藏") }
            if [404, 405, 501].contains(http.statusCode) { return (true, false, "已在本地隐藏会话") }
            return (true, false, LunaFriendlyActionTranslator.translateErrorMessage(Self.extractServerError(from: data) ?? "", fallback: "已在本地隐藏会话（云端暂未同步）"))
        } catch { return (true, false, "已在本地隐藏会话（网络异常，稍后自动同步）") }
    }

    public func reopenThread(botId: String, threadId: String) async -> (ok: Bool, message: String) {
        let cBot = botId.trimmingCharacters(in: .whitespacesAndNewlines), cTid = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cBot.isEmpty, !cTid.isEmpty else { return (false, "会话信息不完整，请刷新后重试") }
        unmarkThreadLocallyClosed(cTid); applyOptimisticArchiveState(botId: cBot, threadId: cTid, archivedAt: nil)
        guard isConfigured else { return (true, "已在本地恢复会话") }
        do {
            let (data, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(cBot)/tasks/\(cTid)", method: "PATCH", jsonBody: ["archivedAt": NSNull()], timeout: 20)
            if (200...299).contains(http.statusCode) { lastError = nil; await refreshBots(); return (true, "已恢复会话") }
            return (true, LunaFriendlyActionTranslator.translateErrorMessage(Self.extractServerError(from: data), fallback: "已在本地恢复会话"))
        } catch { return (true, "已在本地恢复会话") }
    }

    private func applyOptimisticArchiveState(botId: String, threadId: String, archivedAt: Double?) {
        guard let bIdx = bots.firstIndex(where: { $0.id == botId }), var tasks = bots[bIdx].tasks, let tIdx = tasks.firstIndex(where: { $0.threadId == threadId }) else { return }
        tasks[tIdx].archivedAt = archivedAt
        if archivedAt == nil { tasks[tIdx].closedAt = nil; tasks[tIdx].closedBy = nil }
        var updated = bots; updated[bIdx].tasks = tasks; bots = updated; localCache.saveBotsAsync(updated)
    }
}
