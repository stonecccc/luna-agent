import Foundation

// MARK: - 流式气泡轮次隔离与落库去重纯函数核心（防连续 Assistant 粘连、防误删新轮流式）


// MARK: - SSE 长连接保活、重连与增量流式事件处理

extension LunaMausBotStore {

    public func setActiveThreadForLiveUpdates(_ threadId: String?) {
        activeThreadIdForSSE = threadId
        if let tid = threadId, !tid.isEmpty {
            preloadThreadFromDiskIfNeeded(threadId: tid)
            if lastActiveThreadId != tid {
                lastActiveThreadId = tid
                let botId = bots.first(where: { $0.activeThreadId == tid || ($0.tasks?.contains(where: { $0.threadId == tid }) ?? false) })?.id
                localCache.saveMetaAsync(botId: botId, threadId: tid)
            }
            startEventStreamIfNeeded()
        }
    }

    public func clearActiveThreadForLiveUpdates(ifMatching threadId: String) {
        guard !threadId.isEmpty, activeThreadIdForSSE == threadId else { return }
        activeThreadIdForSSE = nil
    }

    public var currentLiveThreadId: String? {
        [activeThreadIdForSSE, lastActiveThreadId, primaryBot?.activeThreadId].compactMap { $0 }.first { !$0.isEmpty }
    }

    public func ensureGlobalConnection() {
        reloadConfigFromPersistence()
        guard isConfigured else { return }
        startEventStreamIfNeeded(forceRestartIfStale: true)
    }

    public func reconnectNow() async {
        reloadConfigFromPersistence()
        guard isConfigured else { return }
        routeEpoch &+= 1
        await APIClient.shared.resetConnectionsForRouteSwitch()
        stopEventStream()
        sealStaleActiveStreamBubbles()
        consecutiveFailures = 0
        lastFailureBucketAt = .distantPast
        isAuthExpiredError = false
        isReconnecting = true
        startEventStreamIfNeeded(forceRestartIfStale: true)
        async let b: Void = refreshBots()
        async let i: Void = refreshInstances()
        let threadsToSync = activeStreamOrLiveThreadIds()
        if let tid = currentLiveThreadId {
            async let m: Void = loadMessages(threadId: tid, bypassCoalesce: true, bypassETagCache: true)
            async let j: Void = loadJob(threadId: tid)
            _ = await (b, i, m, j)
        } else {
            _ = await (b, i)
        }
        for tid in threadsToSync where tid != currentLiveThreadId {
            await loadMessages(threadId: tid, bypassCoalesce: true, bypassETagCache: true)
        }
    }

    /// 切网/回前台瞬间唤醒正处于退避睡眠或已僵死的 SSE 任务
    public func wakeSSEIfReconnectingOrStale() {
        reloadConfigFromPersistence()
        guard isConfigured else { return }
        let currentBase = APIClient.trimBaseURL(self.baseURL)
        if let sleepTask = sseSleepTask {
            sleepTask.cancel()
            sseSleepTask = nil
        }
        if sseTask == nil {
            startEventStreamIfNeeded(forceRestartIfStale: true)
            return
        }
        let baseMismatch = !sseBoundBaseURL.isEmpty && sseBoundBaseURL != currentBase
        let isStale = !isSSEConnected || Date().timeIntervalSince(lastSSEActivityAt) > sseStaleThresholdSeconds
        if baseMismatch || isStale {
            stopEventStream()
            startEventStreamIfNeeded(forceRestartIfStale: true)
        }
    }

    /// P0-2 按 threadId 粒度的 250ms Trailing Debounce + Single-Flight 合并器（同线程最多 1 路在飞）
    public func scheduleCoalescedMessageRefresh(
        threadId: String,
        bypassETag: Bool,
        expectMediaOrWidget: Bool = false
    ) {
        guard !threadId.isEmpty, isConfigured else { return }
        if inFlightMessageRefreshThreads.contains(threadId) {
            followUpMessageRefreshBypassETag[threadId] = (followUpMessageRefreshBypassETag[threadId] ?? false) || bypassETag
            if expectMediaOrWidget { pendingMessageRefreshExpectMedia[threadId] = true }
            return
        }
        pendingMessageRefreshBypassETag[threadId] = (pendingMessageRefreshBypassETag[threadId] ?? false) || bypassETag
        if expectMediaOrWidget { pendingMessageRefreshExpectMedia[threadId] = true }
        pendingMessageRefreshTasks[threadId]?.cancel()
        pendingMessageRefreshTasks[threadId] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            await self.drainCoalescedMessageRefresh(for: threadId)
        }
    }

    private func drainCoalescedMessageRefresh(for threadId: String) async {
        pendingMessageRefreshTasks.removeValue(forKey: threadId)
        guard !inFlightMessageRefreshThreads.contains(threadId) else {
            let bypass = pendingMessageRefreshBypassETag.removeValue(forKey: threadId) ?? false
            followUpMessageRefreshBypassETag[threadId] = (followUpMessageRefreshBypassETag[threadId] ?? false) || bypass
            return
        }
        inFlightMessageRefreshThreads.insert(threadId)
        defer { inFlightMessageRefreshThreads.remove(threadId) }

        var shouldBypassETag = pendingMessageRefreshBypassETag.removeValue(forKey: threadId) ?? false
        var expectMediaOrWidget = pendingMessageRefreshExpectMedia.removeValue(forKey: threadId) ?? false

        while true {
            let activeEpoch = routeEpoch
            async let m: Void = self.loadMessages(
                threadId: threadId,
                bypassCoalesce: false,
                bypassETagCache: shouldBypassETag
            )
            async let j: Void = self.loadJob(threadId: threadId, bypassETagCache: shouldBypassETag)
            _ = await (m, j)

            if expectMediaOrWidget, activeEpoch == routeEpoch {
                let st = self.threadState(for: threadId)
                if st.isExpectingImagePreview || st.isExpectingWidgetCard || st.pendingMarkdownDocTitle != nil {
                    try? await Task.sleep(for: .milliseconds(280))
                    if activeEpoch == routeEpoch {
                        await self.loadMessages(threadId: threadId, bypassCoalesce: false, bypassETagCache: true)
                    }
                }
            }

            if let followBypass = followUpMessageRefreshBypassETag.removeValue(forKey: threadId) {
                shouldBypassETag = followBypass
                expectMediaOrWidget = pendingMessageRefreshExpectMedia.removeValue(forKey: threadId) ?? false
                continue
            }
            break
        }
    }

    public func startEventStreamIfNeeded(forceRestartIfStale: Bool = false) {
        guard isConfigured else { return }
        let currentBase = APIClient.trimBaseURL(self.baseURL)
        if sseTask != nil {
            let baseChanged = !sseBoundBaseURL.isEmpty && sseBoundBaseURL != currentBase
            let isStale = !isSSEConnected || Date().timeIntervalSince(lastSSEActivityAt) > sseStaleThresholdSeconds
            if baseChanged || (forceRestartIfStale && isStale) { stopEventStream() } else { return }
        }
        sseGeneration &+= 1
        let myGen = sseGeneration
        let myRouteEpoch = routeEpoch
        sseBoundBaseURL = currentBase
        isReconnecting = !isSSEConnected && consecutiveFailures < 2
        if !isSSEConnected || !isConnected {
            beginDisconnectGraceTimerIfNeeded()
        }
        let initialBaseURL = self.baseURL
        let initialToken = self.resolvedToken
        // 关键性能优化（P0-3）：SSE 流读取、按行切分、JSON 解析与 delta 批合并全链路退居后台线程，严禁逐字节调度 @MainActor
        sseTask = Task.detached(priority: .userInitiated) { [weak self] in
            var backoffSec: Double = 1.0
            var activeBaseURL = initialBaseURL
            var activeToken = initialToken
            var hasConnectedOnce = false

            while !Task.isCancelled {
                let stateCheck: (valid: Bool, baseURL: String, token: String, lastEventId: String?)? = await MainActor.run { [weak self] in
                    guard let self, self.isConfigured, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return nil }
                    if !self.isSSEConnected && self.consecutiveFailures < 2 { self.isReconnecting = true }
                    return (true, self.baseURL, self.resolvedToken, self.lastSSEEventId)
                }
                guard let check = stateCheck, check.valid else { break }
                activeBaseURL = check.baseURL
                activeToken = check.token

                let connectStart = Date()
                var connectedAt: Date? = nil
                do {
                    let (bytes, http) = try await APIClient.shared.openSSEStream(
                        baseURL: activeBaseURL,
                        token: activeToken,
                        path: "/api/events",
                        lastEventId: check.lastEventId
                    )
                    guard !Task.isCancelled else { break }
                    guard (200...299).contains(http.statusCode) else {
                        let retryAfter = LunaRequestBackoffGate.parseRetryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After"), maxSeconds: 60.0)
                        let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                            guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return false }
                            self.isSSEConnected = false
                            self.recordTransportFailure(reqEpoch: myRouteEpoch, httpStatusCode: http.statusCode, isSSETransport: true, routerReason: "sse-http-error")
                            return true
                        }
                        if !shouldContinue { break }
                        let jitteredDelay = retryAfter ?? (backoffSec * Double.random(in: 0.85...1.15))
                        await Self.sleepCancellableBackoff(store: self, milliseconds: Int64(max(1000, jitteredDelay * 1000)))
                        backoffSec = min(max(backoffSec * 2.0, 2.0), LunaSSEWatchdogPolicy.maxBackoffSeconds)
                        continue
                    }

                    let handshakeAt = Date()
                    connectedAt = handshakeAt
                    let handshakeMs = max(1, Int(handshakeAt.timeIntervalSince(connectStart) * 1000))
                    let isReconnectHandshake = hasConnectedOnce
                    hasConnectedOnce = true
                    let acceptedHandshake = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return false }
                        self.recordTransportSuccess(reqEpoch: myRouteEpoch, latencyMs: handshakeMs)
                        self.isSSEConnected = true
                        self.isReconnecting = false
                        self.lastSSEActivityAt = handshakeAt
                        self.sealStaleActiveStreamBubbles()
                        let activeStreamThreads = self.threadStates.compactMap { $0.value.activeStreamBubble.isActive ? $0.key : nil }
                        if isReconnectHandshake || !activeStreamThreads.isEmpty {
                            let targetThreads = Set(activeStreamThreads + (self.activeThreadIdForSSE.map { [$0] } ?? []))
                            for tid in targetThreads where !tid.isEmpty { self.scheduleCoalescedMessageRefresh(threadId: tid, bypassETag: true) }
                            if isReconnectHandshake { Task { @MainActor [weak self] in await self?.refreshBots() } }
                        }
                        return true
                    }
                    guard acceptedHandshake else { break }

                    let lastByteBox = LunaAtomicDateBox(initial: handshakeAt)
                    let deltaCoalescer = LunaSSEDeltaCoalescer(windowMs: 36) { [weak self] batch in
                        await MainActor.run { [weak self] in
                            guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return }
                            self.lastSSEActivityAt = Date()
                            for (rawTid, chunk) in batch where !chunk.text.isEmpty {
                                let tid = rawTid.isEmpty ? (self.activeThreadIdForSSE ?? "") : rawTid
                                guard !tid.isEmpty else { continue }
                                if let mdName = chunk.mdName {
                                    self.threadState(for: tid).markExpectingMarkdownDoc(name: mdName)
                                }
                                self.applyStreamDelta(threadId: tid, delta: chunk.text, turnId: chunk.turnId)
                            }
                        }
                    }

                    // P0-3 主动 35s 心跳 Watchdog：服务端每 15s 发 keepalive，连续 35s 无字节立即取消破除 half-open 死连接
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            var currentEventName: String?
                            var lastActivityReportTime = handshakeAt
                            for try await rawLine in bytes.lines {
                                if Task.isCancelled { break }
                                let now = Date()
                                lastByteBox.touch(now)
                                if now.timeIntervalSince(lastActivityReportTime) >= 5.0 {
                                    lastActivityReportTime = now
                                    await MainActor.run { [weak self] in
                                        guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return }
                                        self.lastSSEActivityAt = now
                                    }
                                }
                                if rawLine.isEmpty {
                                    currentEventName = nil
                                    continue
                                }
                                if rawLine.hasPrefix(":") { continue }
                                if rawLine.hasPrefix("id:") {
                                    let eventId = rawLine.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !eventId.isEmpty {
                                        await MainActor.run { [weak self] in
                                            guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return }
                                            self.lastSSEEventId = eventId
                                        }
                                    }
                                    continue
                                }
                                if rawLine.hasPrefix("event:") {
                                    currentEventName = rawLine.dropFirst(6).trimmingCharacters(in: .whitespaces)
                                    continue
                                }
                                guard rawLine.hasPrefix("data:") else { continue }
                                let payload = rawLine.dropFirst(5).trimmingCharacters(in: .whitespaces)
                                let evName = currentEventName
                                currentEventName = nil

                                guard let parsed = LunaSSEBackgroundParser.parse(eventName: evName, payload: payload) else {
                                    continue
                                }
                                switch parsed {
                                case .keepalive:
                                    continue
                                case .delta(let tidKey, let text, let turnId, let mdName):
                                    await deltaCoalescer.enqueue(
                                        threadIdKey: tidKey,
                                        text: text,
                                        turnId: turnId,
                                        mdName: mdName
                                    )
                                case .structured(let event):
                                    await deltaCoalescer.flushNow()
                                    await MainActor.run { [weak self] in
                                        guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return }
                                        self.handleParsedSSEEvent(event)
                                    }
                                }
                            }
                        }

                        group.addTask {
                            while !Task.isCancelled {
                                try await Task.sleep(for: .seconds(5))
                                if Date().timeIntervalSince(lastByteBox.value) >= LunaSSEWatchdogPolicy.idleWatchdogSeconds {
                                    throw URLError(.timedOut)
                                }
                            }
                        }

                        // 任一任务结束（Clean EOF 或 Watchdog 超时）即取消另一任务
                        defer { group.cancelAll() }
                        _ = try await group.next()
                    }
                    await deltaCoalescer.flushNow()

                    let aliveSec = Date().timeIntervalSince(handshakeAt)
                    let eofBackoff = LunaSSEWatchdogPolicy.nextBackoffAfterCleanEOF(currentBackoff: backoffSec, aliveSeconds: aliveSec)
                    backoffSec = eofBackoff.nextBackoff

                    let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return false }
                        self.isSSEConnected = false
                        self.beginDisconnectGraceTimerIfNeeded()
                        if !Task.isCancelled { self.isReconnecting = self.consecutiveFailures < 2 }
                        return true
                    }
                    if !shouldContinue { break }
                    let jitteredEOFDelay = eofBackoff.delaySeconds * Double.random(in: 0.85...1.15)
                    await Self.sleepCancellableBackoff(store: self, milliseconds: Int64(max(850, jitteredEOFDelay * 1000)))
                } catch {
                    if Task.isCancelled { break }
                    if let connectedAt, Date().timeIntervalSince(connectedAt) >= LunaSSEWatchdogPolicy.stableConnectionSeconds {
                        backoffSec = 1.0
                    }
                    let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.sseGeneration == myGen, self.routeEpoch == myRouteEpoch else { return false }
                        self.isSSEConnected = false
                        self.recordTransportFailure(reqEpoch: myRouteEpoch, isSSETransport: true, routerReason: "sse-transport-error")
                        return true
                    }
                    if !shouldContinue { break }
                    let jitteredDelay = backoffSec * Double.random(in: 0.85...1.15)
                    await Self.sleepCancellableBackoff(store: self, milliseconds: Int64(max(1000, jitteredDelay * 1000)))
                    backoffSec = min(max(backoffSec * 2.0, 2.0), LunaSSEWatchdogPolicy.maxBackoffSeconds)
                }
            }

            await MainActor.run { [weak self] in
                guard let self, self.sseGeneration == myGen else { return }
                self.isSSEConnected = false; self.isReconnecting = false; self.sseTask = nil; self.sseSleepTask = nil
            }
        }
    }

    private nonisolated static func sleepCancellableBackoff(store: LunaMausBotStore?, milliseconds: Int64) async {
        let sleepTask = Task<Void, Never> {
            _ = try? await Task.sleep(for: .milliseconds(milliseconds))
        }
        await MainActor.run {
            store?.sseSleepTask = sleepTask
        }
        await sleepTask.value
        await MainActor.run {
            if store?.sseSleepTask == sleepTask {
                store?.sseSleepTask = nil
            }
        }
    }

    public func stopEventStream() {
        sseGeneration &+= 1
        sseSleepTask?.cancel(); sseSleepTask = nil
        sseTask?.cancel(); sseTask = nil
        sseBoundBaseURL = ""
        isSSEConnected = false; isReconnecting = false; lastSSEActivityAt = .distantPast
        deltaFlushTask?.cancel(); deltaFlushTask = nil
    }

    private func handleParsedSSEEvent(_ ev: LunaParsedSSEEvent) {
        lastSSEActivityAt = Date()
        if ev.isVideoProject {
            LunaVideoProjectStore.shared.handleSSEProjectEvent()
            return
        }
        let threadId = ev.threadId ?? activeThreadIdForSSE

        if ev.isThinking {
            if let tid = threadId, !tid.isEmpty {
                let st = threadState(for: tid)
                if st.liveActivity != nil || tid == activeThreadIdForSSE {
                    st.markLiveProcessing(statusText: "正在整理思路…")
                    syncSystemLiveActivity()
                }
            }
            return
        }

        if let tid = threadId, !tid.isEmpty {
            if ev.isAttachTool && ev.detectedMdName == nil { threadState(for: tid).markExpectingImagePreview() }
            if ev.isWidgetTool { threadState(for: tid).markExpectingWidgetCard() }
            if ev.isMarkdownDocTool { threadState(for: tid).markExpectingMarkdownDoc(name: ev.detectedMdName) }
        }

        if ev.isToolEvent {
            if let tid = threadId, !tid.isEmpty {
                let st = threadState(for: tid)
                st.recordLiveStep(toolName: ev.toolName, summary: ev.summaryHint.isEmpty ? nil : ev.summaryHint, target: ev.targetName, isDone: ev.isToolDone, isFailed: ev.isToolFailed)
                syncSystemLiveActivity()
                if ev.isToolFailed {
                    if ev.isAttachTool { st.pendingImagePlaceholderAt = nil }
                    if ev.isWidgetTool { st.pendingWidgetPlaceholderAt = nil }
                    if ev.isMarkdownDocTool {
                        st.pendingMarkdownDocAt = nil
                        st.pendingMarkdownDocName = nil
                    }
                }
                if st.activeStreamBubble.isActive && !st.activeStreamBubble.text.isEmpty {
                    st.activeStreamBubble.needsParagraphBreak = true
                } else if let last = (_messagesByThread[tid] ?? []).last,
                          last.id.hasPrefix("stream-"),
                          last.turnTerminal != true,
                          !last.displayText.isEmpty {
                    streamNeedsSeparatorThreads.insert(tid)
                }
            }
            if ev.rawType.contains("tool") && !ev.shouldRefreshMessages { return }
        }

        if ev.isContextEvent {
            if let tid = (threadId?.isEmpty == false ? threadId : activeThreadIdForSSE), !tid.isEmpty {
                let state = threadState(for: tid)
                state.isCompactingContext = ev.isContextSummarizing ? ev.contextActiveFlag : false
                if ev.isContextSummarizing && ev.contextActiveFlag {
                    state.updateLiveStatusText("正在压缩上下文要点…")
                    syncSystemLiveActivity()
                }
                if !ev.contextActiveFlag || !ev.isContextSummarizing {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let prevCompId = (self._messagesByThread[tid] ?? []).last(where: { $0.isCompaction })?.id
                        await self.refreshThreadAfterAction(tid)
                        let afterMsgs = self._messagesByThread[tid] ?? []
                        let newCompId = afterMsgs.last(where: { $0.isCompaction })?.id
                        if !self.manualCompactingThreads.contains(tid), newCompId != nil, newCompId != prevCompId {
                            let task = self.bots.flatMap { $0.tasks ?? [] }.first(where: { $0.threadId == tid })
                            let pct = Int((LunaContextDisplayState.resolve(task: task, messages: afterMsgs).usageFraction * 100.0).rounded())
                            state.postAutoCompactNotice(pct > 0 ? "\(self.contextAutoCompactMode.autoCompactToastPrefix)，上下文降至约 \(pct)%" : "\(self.contextAutoCompactMode.autoCompactToastPrefix)，关键要点已保留")
                        }
                    }
                }
            }
            return
        }

        if ev.isBoardEvent {
            let isWhiteboardEvent = ev.isWhiteboardEvent
            Task { @MainActor [weak self] in
                if !isWhiteboardEvent {
                    await self?.refreshBoard()
                }
                if isWhiteboardEvent || LunaWhiteboardStore.shared.hasLoadedLocal {
                    await LunaWhiteboardStore.shared.pullFromServerIfPossible()
                }
            }
            return
        }

        if ev.shouldRefreshMessages {
            if let tid = threadId, !tid.isEmpty {
                let hadActiveStreamBubble = threadStates[tid]?.activeStreamBubble.isActive == true
                flushPendingDeltasImmediately(for: tid)
                if LunaStreamBubbleCoordinator.shouldSealActiveStreamBubbleForSSE(
                    rawType: ev.rawType,
                    kind: ev.rawType,
                    isWidgetTool: ev.isWidgetTool,
                    isAttachTool: ev.isAttachTool
                ) {
                    sealActiveStreamBubbles(for: tid)
                }
                let shouldFetchNow = (tid == activeThreadIdForSSE) || (_messagesByThread[tid] != nil)
                let expectMediaOrWidget = ev.isAttachTool || ev.isWidgetTool || ev.isMarkdownDocTool
                if shouldFetchNow {
                    let bypassETag = hadActiveStreamBubble
                        || LunaStreamBubbleCoordinator.isTurnTerminalSSEEvent(rawType: ev.rawType)
                        || expectMediaOrWidget
                    scheduleCoalescedMessageRefresh(
                        threadId: tid,
                        bypassETag: bypassETag,
                        expectMediaOrWidget: expectMediaOrWidget
                    )
                }
            }
            if LunaStreamBubbleCoordinator.isTurnTerminalSSEEvent(rawType: ev.rawType) || Date().timeIntervalSince(lastBotsRefreshAt) >= 2.5 {
                Task { @MainActor [weak self] in await self?.refreshBots() }
            }
            return
        }

        if ev.isStatusOrRuntimeEvent {
            if let tid = threadId, !tid.isEmpty, let act = ev.activityText {
                threadState(for: tid).updateLiveStatusText(act)
                syncSystemLiveActivity()
            }
            let activeTid = activeThreadIdForSSE
            let needBots = Date().timeIntervalSince(lastBotsRefreshAt) >= 2.5
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let activeTid { await self.loadJob(threadId: activeTid) }
                if needBots { await self.refreshBots() }
            }
        }
    }

    private static let markdownFileRegex = try? NSRegularExpression(pattern: #"([A-Za-z0-9_\-\.\u{4E00}-\u{9FFF}·]{1,64}\.md)\b"#, options: [.caseInsensitive])

    private static func firstMarkdownFilename(in text: String) -> String? {
        guard text.lowercased().contains(".md"), let regex = markdownFileRegex else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        let raw = ns.substring(with: m.range(at: 1))
        return (raw as NSString).lastPathComponent
    }

    private func firstNonEmptyString(_ candidates: [Any?], trim: Bool = true) -> String? {
        for raw in candidates {
            if let s = raw as? String {
                let v = trim ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    private func enqueueStreamDelta(threadId: String, delta: String, turnId: String?) {
        let cleanTurn = turnId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let incomingTurn = (cleanTurn?.isEmpty == false) ? cleanTurn : nil
        if let existing = pendingDeltaBuffer[threadId],
           let existingTurn = existing.turnId,
           let incomingTurn,
           existingTurn != incomingTurn {
            flushPendingDeltasImmediately(for: threadId)
        }
        if var existing = pendingDeltaBuffer[threadId] {
            existing.text += delta
            if existing.turnId == nil, let incomingTurn { existing.turnId = incomingTurn }
            pendingDeltaBuffer[threadId] = existing
        } else {
            pendingDeltaBuffer[threadId] = LunaPendingStreamDelta(text: delta, turnId: incomingTurn)
        }
        guard deltaFlushTask == nil else { return }
        deltaFlushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, !Task.isCancelled else { return }
            let snapshot = self.pendingDeltaBuffer
            self.pendingDeltaBuffer.removeAll()
            for (tid, chunk) in snapshot where !chunk.text.isEmpty {
                self.applyStreamDelta(threadId: tid, delta: chunk.text, turnId: chunk.turnId)
            }
            self.deltaFlushTask = nil
        }
    }

    private func flushPendingDeltasImmediately(for threadId: String) {
        guard let buffered = pendingDeltaBuffer.removeValue(forKey: threadId), !buffered.text.isEmpty else { return }
        applyStreamDelta(threadId: threadId, delta: buffered.text, turnId: buffered.turnId)
    }

    func cancelStreamIdleSealTimer(for threadId: String) {
        streamIdleSealTasks.removeValue(forKey: threadId)?.cancel()
    }

    private func scheduleStreamIdleSealTimer(for threadId: String) {
        cancelStreamIdleSealTimer(for: threadId)
        let timeoutMs = LunaStreamBubbleCoordinator.defaultIdleSealTimeoutMs
        let sleepSeconds = max(1.0, timeoutMs / 1000.0)
        streamIdleSealTasks[threadId] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(sleepSeconds))
            guard let self, !Task.isCancelled else { return }
            self.streamIdleSealTasks.removeValue(forKey: threadId)
            guard let bubble = self.threadStates[threadId]?.activeStreamBubble,
                  bubble.isActive,
                  bubble.isStale(idleTimeoutMs: timeoutMs) else { return }
            self.sealActiveStreamBubbles(for: threadId)
        }
    }

    func sealStaleActiveStreamBubbles(nowMs: Double = Date().timeIntervalSince1970 * 1000.0) {
        let staleThreads = threadStates.compactMap { tid, state in
            state.activeStreamBubble.isStale(nowMs: nowMs) ? tid : nil
        }
        for tid in staleThreads {
            sealActiveStreamBubbles(for: tid)
        }
    }

    private func activeStreamOrLiveThreadIds() -> [String] {
        var ids = Set(threadStates.compactMap { $0.value.activeStreamBubble.isActive ? $0.key : nil })
        if let live = currentLiveThreadId, !live.isEmpty { ids.insert(live) }
        return Array(ids)
    }

    /// 当一轮回复完成、落库或触发卡片/附件工具时，立即封口当前未结束的流式气泡，防止下一轮自动唤醒粘连进来
    func sealActiveStreamBubbles(for threadId: String) {
        cancelStreamIdleSealTimer(for: threadId)
        streamNeedsSeparatorThreads.remove(threadId)
        var list = _messagesByThread[threadId] ?? []
        var changed = false
        if let sealed = threadStates[threadId]?.activeStreamBubble.sealAsMessage() {
            list.append(sealed)
            changed = true
        }
        for i in list.indices where list[i].id.hasPrefix("stream-") && list[i].turnTerminal != true {
            list[i].turnTerminal = true
            changed = true
        }
        if changed {
            setThreadMessages(list, for: threadId)
        }
        LunaEndpointRouter.shared.flushDeferredRouteEvaluationIfIdle()
    }

    /// 流式期间物理隔离更新尾流式气泡（不碰历史消息数组，零全量过滤、零历史行重绘）
    private func applyStreamDelta(threadId: String, delta: String, turnId: String? = nil) {
        bumpMessageGeneration(for: threadId)
        let st = threadState(for: threadId)
        let allowPureEnglish = st.resolvedChatLayoutSnapshot(windowSize: 60).lastUserWasPureEnglish
        if streamNeedsSeparatorThreads.remove(threadId) != nil {
            st.activeStreamBubble.needsParagraphBreak = true
        }
        let hadVisibleTextBefore = st.activeStreamBubble.hasVisibleStreamingText
        st.activeStreamBubble.append(
            delta: delta,
            turnId: turnId,
            threadId: threadId,
            allowPureEnglish: allowPureEnglish
        )
        if st.activeStreamBubble.isActive {
            scheduleStreamIdleSealTimer(for: threadId)
        }
        if !st.activeStreamBubble.hasVisibleStreamingText {
            if st.liveActivity == nil || st.liveActivity?.steps.isEmpty == true {
                st.markLiveProcessing(statusText: "正在整理思路…")
                syncSystemLiveActivity()
            }
        } else if !hadVisibleTextBefore && st.liveActivity != nil {
            // P0-2：仅在 hasVisibleStreamingText 从 false -> true 跃迁时更新灵动岛，杜绝每 36ms 全量重建
            syncSystemLiveActivity()
        }
    }
}

// MARK: - 后台 SSE 事件解析器（零 @MainActor 调度）

enum LunaParsedSSEOutput: Sendable {
    case keepalive
    case delta(threadIdKey: String, text: String, turnId: String?, mdName: String?)
    case structured(LunaParsedSSEEvent)
}

struct LunaParsedSSEEvent: Sendable {
    let rawType: String
    let threadId: String?
    let turnId: String?
    let isVideoProject: Bool
    let isThinking: Bool
    let toolName: String?
    let summaryHint: String
    let targetName: String?
    let isAttachTool: Bool
    let isWidgetTool: Bool
    let detectedMdName: String?
    let isMarkdownDocTool: Bool
    let isToolEvent: Bool
    let isToolDone: Bool
    let isToolFailed: Bool
    let isContextEvent: Bool
    let isContextSummarizing: Bool
    let contextActiveFlag: Bool
    let isBoardEvent: Bool
    let isWhiteboardEvent: Bool
    let shouldRefreshMessages: Bool
    let isStatusOrRuntimeEvent: Bool
    let activityText: String?
}

enum LunaSSEBackgroundParser {
    private static let markdownFileRegex = try? NSRegularExpression(
        pattern: #"([A-Za-z0-9_\-\.\u{4E00}-\u{9FFF}·]{1,64}\.md)\b"#,
        options: [.caseInsensitive]
    )

    static func firstMarkdownFilename(in text: String) -> String? {
        guard text.lowercased().contains(".md"), let regex = markdownFileRegex else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        let raw = ns.substring(with: m.range(at: 1))
        return (raw as NSString).lastPathComponent
    }

    private static func firstNonEmpty(_ candidates: [Any?], trim: Bool = true) -> String? {
        for raw in candidates {
            if let s = raw as? String {
                let v = trim ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    static func parse(eventName: String?, payload: String) -> LunaParsedSSEOutput? {
        guard !payload.isEmpty, payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let kind = (json["kind"] as? String)?.lowercased() ?? ""
        if ["ping", "hello", "keepalive"].contains(kind) { return .keepalive }

        let nested = json["event"] as? [String: Any]
        let nestedType = (nested?["type"] as? String)?.lowercased() ?? ""
        let rawType = !nestedType.isEmpty ? nestedType : (!kind.isEmpty ? kind : (eventName ?? (json["type"] as? String) ?? (json["event"] as? String) ?? "").lowercased())

        if rawType.contains("delta") || rawType.contains("chunk") || rawType == "token" {
            let delta = firstNonEmpty([json["delta"], json["text"], json["chunk"], nested?["delta"], nested?["text"], nested?["chunk"]], trim: false) ?? ""
            if !delta.isEmpty {
                let tid = firstNonEmpty([json["threadId"], json["thread_id"], nested?["threadId"], nested?["thread_id"]]) ?? ""
                let turnId = firstNonEmpty([nested?["turnId"], nested?["turn_id"], json["turnId"], json["turn_id"]])
                return .delta(threadIdKey: tid, text: delta, turnId: turnId, mdName: firstMarkdownFilename(in: delta))
            }
        }

        let threadId = firstNonEmpty([json["threadId"], json["thread_id"], nested?["threadId"], nested?["thread_id"]])
        let turnId = firstNonEmpty([nested?["turnId"], nested?["turn_id"], json["turnId"], json["turn_id"]])
        let isVideoProject = rawType.contains("video_project") || rawType.contains("video-project")
        let isThinking = rawType.contains("think") || rawType.contains("reason") || rawType.contains("thought")

        let toolName = firstNonEmpty([nested?["toolName"], nested?["tool"], nested?["name"], json["toolName"], json["tool"]])
        let lowerTool = (toolName ?? "").lowercased()
        let summaryHint = firstNonEmpty([nested?["toolSummary"], nested?["summary"], nested?["title"], json["toolSummary"], json["summary"], json["title"]]) ?? ""
        let targetName = firstNonEmpty([nested?["target"], nested?["botName"], nested?["recipient"], json["target"], json["botName"], json["recipient"]])
        let isWidgetEvent = rawType.contains("widget") || kind.contains("widget")
        let isAttachTool = lowerTool.contains("attach")
        let isWidgetTool = lowerTool.contains("widget") || isWidgetEvent
        let detectedMdName = firstMarkdownFilename(in: summaryHint) ?? firstMarkdownFilename(in: payload)
        let isMarkdownDocTool = lowerTool.contains("show_draft") || (isAttachTool && detectedMdName != nil) || ((lowerTool.contains("write") || lowerTool.contains("file")) && detectedMdName != nil)

        let isToolEvent = rawType.contains("tool") || (kind == "runtime" && toolName != nil)
        let isToolFailed = isToolEvent && (rawType.contains("error") || rawType.contains("fail") || (nested?["ok"] as? Bool == false) || (json["ok"] as? Bool == false))
        let isToolDone = isToolEvent && (isToolFailed || ["result", "end", "done", "finish", "complete"].contains(where: rawType.contains))

        let isContextSummarizing = rawType == "context.summarizing" || kind == "context.summarizing"
        let isContextEvent = isContextSummarizing || rawType == "context.compacted" || kind == "context.compacted"
        let contextActiveFlag = (nested?["active"] as? Bool) ?? (json["active"] as? Bool) ?? isContextSummarizing
        let isWhiteboardEvent = !isWidgetEvent && (rawType.contains("whiteboard") || kind.contains("whiteboard"))
        let isBoardEvent = isWhiteboardEvent || (!isWidgetEvent && (rawType.contains("board") || rawType.contains("card") || kind.contains("board")))
        let shouldRefreshMessages = LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(
            rawType: rawType,
            kind: kind,
            toolName: toolName,
            isToolDone: isToolDone
        )
        let isStatusOrRuntimeEvent = ["bot", "job", "status", "runtime"].contains(where: rawType.contains) || kind == "bot" || kind == "runtime"
        let activityText = firstNonEmpty([nested?["activity"], nested?["phase"], nested?["status"], json["activity"], json["phase"], json["status"]])

        return .structured(LunaParsedSSEEvent(
            rawType: rawType,
            threadId: threadId,
            turnId: turnId,
            isVideoProject: isVideoProject,
            isThinking: isThinking,
            toolName: toolName,
            summaryHint: summaryHint,
            targetName: targetName,
            isAttachTool: isAttachTool,
            isWidgetTool: isWidgetTool,
            detectedMdName: detectedMdName,
            isMarkdownDocTool: isMarkdownDocTool,
            isToolEvent: isToolEvent,
            isToolDone: isToolDone,
            isToolFailed: isToolFailed,
            isContextEvent: isContextEvent,
            isContextSummarizing: isContextSummarizing,
            contextActiveFlag: contextActiveFlag,
            isBoardEvent: isBoardEvent,
            isWhiteboardEvent: isWhiteboardEvent,
            shouldRefreshMessages: shouldRefreshMessages,
            isStatusOrRuntimeEvent: isStatusOrRuntimeEvent,
            activityText: activityText
        ))
    }
}


private final class LunaAtomicDateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Date

    init(initial: Date = Date()) {
        self.storage = initial
    }

    var value: Date {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func touch(_ date: Date = Date()) {
        lock.lock()
        storage = date
        lock.unlock()
    }
}
