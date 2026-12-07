import Foundation

// MARK: - 流式气泡轮次隔离与落库去重纯函数核心（防连续 Assistant 粘连、防误删新轮流式）

// BEGIN_STREAM_BUBBLE_CORE
public struct LunaPendingStreamDelta: Equatable, Sendable {
    public var text: String
    public var turnId: String?

    public init(text: String, turnId: String? = nil) {
        self.text = text
        self.turnId = turnId
    }
}

public struct LunaStreamMessageSnapshot: Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let isWidget: Bool
    public let text: String
    public let turnId: String?
    public let turnTerminal: Bool?
    public let atMs: Double?

    public init(
        id: String,
        isUser: Bool = false,
        isWidget: Bool = false,
        text: String,
        turnId: String? = nil,
        turnTerminal: Bool? = nil,
        atMs: Double? = nil
    ) {
        self.id = id
        self.isUser = isUser
        self.isWidget = isWidget
        self.text = text
        self.turnId = turnId
        self.turnTerminal = turnTerminal
        self.atMs = atMs
    }
}

public enum LunaStreamDeltaDecision: Equatable, Sendable {
    case appendToLast(mergedText: String, turnId: String?)
    case createNewBubble(text: String, turnId: String?)
}

public enum LunaStreamBubbleCoordinator {
    /// 流式尾气泡兜底自动封口阈值（毫秒）：超过 120 秒无新事件到达则自动封口，防止锁屏/断网留幽灵气泡
    public static let defaultIdleSealTimeoutMs: Double = 120_000

    /// 决定新到达的 SSE 文本增量应该追加到尾部流式气泡，还是独立新开气泡（杜绝跨轮无换行粘连）
    public static func decideDeltaAction(
        lastMessage: LunaStreamMessageSnapshot?,
        incomingDelta: String,
        incomingTurnId: String?,
        needsParagraphBreak: Bool
    ) -> LunaStreamDeltaDecision {
        let normalizedIncomingTurn = incomingTurnId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let incomingTurn = (normalizedIncomingTurn?.isEmpty == false) ? normalizedIncomingTurn : nil

        guard let last = lastMessage,
              !last.isUser,
              !last.isWidget,
              last.id.hasPrefix("stream-"),
              last.turnTerminal != true else {
            return .createNewBubble(text: incomingDelta, turnId: incomingTurn)
        }

        let normalizedLastTurn = last.turnId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastTurn = (normalizedLastTurn?.isEmpty == false) ? normalizedLastTurn : nil

        // 明确切换了 turnId -> 必须独立成新气泡，绝不粘连到上一轮
        if let lastTurn, let incomingTurn, lastTurn != incomingTurn {
            return .createNewBubble(text: incomingDelta, turnId: incomingTurn)
        }

        let resolvedTurn = incomingTurn ?? lastTurn
        let existingText = last.text
        if needsParagraphBreak,
           !existingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !incomingDelta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let needsBreak = !existingText.hasSuffix("\n") && !incomingDelta.hasPrefix("\n")
            let separator = needsBreak ? "\n\n" : (existingText.hasSuffix("\n\n") || incomingDelta.hasPrefix("\n\n") ? "" : "\n")
            return .appendToLast(mergedText: existingText + separator + incomingDelta, turnId: resolvedTurn)
        }

        return .appendToLast(mergedText: existingText + incomingDelta, turnId: resolvedTurn)
    }

    /// 判断合并服务端消息列表时，是否仍应保留某条本地流式占位消息
    public static func shouldKeepStreamPlaceholder(
        _ stream: LunaStreamMessageSnapshot,
        serverMessages: [LunaStreamMessageSnapshot],
        nowMs: Double
    ) -> Bool {
        guard stream.id.hasPrefix("stream-") else { return false }
        let sAt = stream.atMs ?? 0
        let age = nowMs - sAt
        guard age >= -5_000 && age < 120_000 else { return false }

        let streamTurn = stream.turnId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanStreamText = stream.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleanStreamText.prefix(24))

        let persisted = serverMessages.contains { r in
            guard !r.isUser, !r.id.hasPrefix("stream-") else { return false }
            // 1. 同 turnId 的非 widget 正文/附件消息已落库
            if !streamTurn.isEmpty,
               !r.isWidget,
               let rTurn = r.turnId?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rTurn.isEmpty,
               rTurn == streamTurn {
                return true
            }
            // 2. 已封口流式占位：只要服务端已存在不早于它发起时间的助手消息，即可安全退役
            if stream.turnTerminal == true,
               let rAt = r.atMs, sAt > 0, rAt >= sAt - 2_000 {
                return true
            }
            // 3. 正文前缀或核心片段已被服务端落库消息覆盖
            if !r.isWidget, !prefix.isEmpty {
                let rt = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rt.isEmpty && (rt.hasPrefix(prefix) || rt.contains(prefix) || (rt.count >= 16 && cleanStreamText.hasPrefix(String(rt.prefix(24))))) {
                    return true
                }
            }
            // 4. 时间非常贴近（服务端落库时间在流式发起之后）且同为非 widget 消息
            if !r.isWidget, let rAt = r.atMs, sAt > 0, rAt >= sAt - 1_500 {
                return true
            }
            return false
        }
        return !persisted
    }

    /// 判断独立尾流式气泡（activeStreamBubble）在重连或拉取服务端消息后是否应立即退役清理：
    /// 1) 超过 idleTimeoutMs（默认 120s）无新事件到达 -> 兜底超时退役
    /// 2) 服务端已返回匹配 turnId / 正文前缀 / 时间戳的非 widget 正式助手消息 -> 立即退役，杜绝幽灵气泡
    public static func shouldRetireActiveStreamBubble(
        _ bubble: LunaStreamMessageSnapshot,
        lastEventAtMs: Double,
        serverMessages: [LunaStreamMessageSnapshot],
        nowMs: Double,
        idleTimeoutMs: Double = defaultIdleSealTimeoutMs
    ) -> Bool {
        guard bubble.id.hasPrefix("stream-") else { return true }
        let effectiveLastEventMs = lastEventAtMs > 0 ? lastEventAtMs : (bubble.atMs ?? 0)
        if effectiveLastEventMs > 0, (nowMs - effectiveLastEventMs) >= idleTimeoutMs {
            return true
        }
        let sAt = bubble.atMs ?? 0
        let streamTurn = bubble.turnId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanStreamText = bubble.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleanStreamText.prefix(24))

        return serverMessages.contains { r in
            guard !r.isUser, !r.id.hasPrefix("stream-") else { return false }
            if !streamTurn.isEmpty,
               !r.isWidget,
               let rTurn = r.turnId?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rTurn.isEmpty,
               rTurn == streamTurn {
                return true
            }
            if !r.isWidget, !prefix.isEmpty {
                let rt = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rt.isEmpty && (rt.hasPrefix(prefix) || rt.contains(prefix) || (rt.count >= 16 && cleanStreamText.hasPrefix(String(rt.prefix(24))))) {
                    return true
                }
            }
            if !r.isWidget, let rAt = r.atMs, sAt > 0, rAt >= sAt - 1_500 {
                return true
            }
            return false
        }
    }

    /// 判断 SSE 事件是否需要触发当前线程消息同步（含 widget / attach_file 工具落库与卡片更新）
    public static func shouldRefreshMessagesForSSE(rawType: String, kind: String, toolName: String?, isToolDone: Bool) -> Bool {
        let lowerRaw = rawType.lowercased()
        let lowerKind = kind.lowercased()
        if lowerKind == "message.patch" || lowerKind.contains("widget") || lowerRaw.contains("widget") {
            return true
        }
        if ["message", "turn", "reply", "done", "complete", "finish"].contains(where: lowerRaw.contains) {
            return true
        }
        if isToolDone, let tool = toolName?.lowercased(), !tool.isEmpty {
            if tool.contains("widget") || tool.contains("attach") || tool.contains("show_draft") || tool.contains("publish_page") {
                return true
            }
        }
        return false
    }

    /// 判断当前线程消息是否应被视为“仍在流式输出”（仅未封口的 stream- 占位，或服务端显式标 turnTerminal==false 且本线程正在执行）
    public static func isMessageActivelyStreaming(
        messageId: String,
        isUser: Bool,
        turnTerminal: Bool?,
        isLatestMessage: Bool,
        isCurrentThreadJobActive: Bool
    ) -> Bool {
        if isUser { return false }
        if messageId.hasPrefix("stream-") {
            return turnTerminal != true
        }
        return isCurrentThreadJobActive && isLatestMessage && turnTerminal == false
    }
}
// END_STREAM_BUBBLE_CORE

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
        await APIClient.shared.resetAllBackoff()
        stopEventStream()
        sealStaleActiveStreamBubbles()
        consecutiveFailures = 0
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

    public func startEventStreamIfNeeded(forceRestartIfStale: Bool = false) {
        guard isConfigured else { return }
        if sseTask != nil {
            let isStale = !isSSEConnected || Date().timeIntervalSince(lastSSEActivityAt) > sseStaleThresholdSeconds
            if forceRestartIfStale && isStale { stopEventStream() } else { return }
        }
        sseGeneration &+= 1
        let myGen = sseGeneration
        isReconnecting = !isSSEConnected && consecutiveFailures < 2
        let initialBaseURL = self.baseURL
        let initialToken = self.resolvedToken
        // 关键性能优化（P0-3）：SSE 流读取、按行切分、JSON 解析与 delta 批合并全链路退居后台线程，严禁逐字节调度 @MainActor
        sseTask = Task.detached(priority: .userInitiated) { [weak self] in
            var backoffSec: UInt64 = 2
            var activeBaseURL = initialBaseURL
            var activeToken = initialToken
            var hasConnectedOnce = false

            while !Task.isCancelled {
                let stateCheck: (valid: Bool, baseURL: String, token: String)? = await MainActor.run { [weak self] in
                    guard let self, self.isConfigured, self.sseGeneration == myGen else { return nil }
                    if !self.isSSEConnected && self.consecutiveFailures < 2 { self.isReconnecting = true }
                    return (true, self.baseURL, self.resolvedToken)
                }
                guard let check = stateCheck, check.valid else { break }
                activeBaseURL = check.baseURL
                activeToken = check.token

                let connectStart = Date()
                do {
                    let (bytes, http) = try await APIClient.shared.openSSEStream(baseURL: activeBaseURL, token: activeToken, path: "/api/events")
                    guard !Task.isCancelled else { break }
                    guard (200...299).contains(http.statusCode) else {
                        let retryAfter = LunaRequestBackoffGate.parseRetryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After"), maxSeconds: 60.0)
                        await MainActor.run { [weak self] in
                            guard let self, self.sseGeneration == myGen else { return }
                            self.isSSEConnected = false; self.consecutiveFailures += 1; self.isReconnecting = self.consecutiveFailures < 2
                            if self.consecutiveFailures == 2 {
                                Task { await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: "sse-http-error") }
                            }
                        }
                        let jitteredDelay = retryAfter ?? (Double(backoffSec) * Double.random(in: 0.85...1.15))
                        try? await Task.sleep(for: .milliseconds(Int64(max(1000, jitteredDelay * 1000))))
                        backoffSec = min(backoffSec * 2, 30)
                        continue
                    }

                    let handshakeMs = max(1, Int(Date().timeIntervalSince(connectStart) * 1000))
                    backoffSec = 2
                    let isReconnectHandshake = hasConnectedOnce
                    hasConnectedOnce = true
                    await MainActor.run { [weak self] in
                        guard let self, self.sseGeneration == myGen else { return }
                        self.consecutiveFailures = 0; self.isConnected = true
                        self.isSSEConnected = true; self.isReconnecting = false; self.lastSSEActivityAt = Date()
                        if self.lastLatencyMs == nil { self.lastLatencyMs = handshakeMs }
                        self.sealStaleActiveStreamBubbles()
                        let activeStreamThreads = self.threadStates.compactMap { $0.value.activeStreamBubble.isActive ? $0.key : nil }
                        if isReconnectHandshake || !activeStreamThreads.isEmpty {
                            let targetThreads = Set(activeStreamThreads + (self.activeThreadIdForSSE.map { [$0] } ?? []))
                            for tid in targetThreads where !tid.isEmpty {
                                Task { @MainActor [weak self] in
                                    await self?.loadMessages(threadId: tid, bypassCoalesce: true, bypassETagCache: true)
                                }
                            }
                        }
                    }

                    var currentEventName: String?
                    var lastActivityReportTime = Date()
                    let deltaCoalescer = LunaSSEDeltaCoalescer(windowMs: 24) { [weak self] batch in
                        await MainActor.run { [weak self] in
                            guard let self, self.sseGeneration == myGen else { return }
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

                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let now = Date()
                        if now.timeIntervalSince(lastActivityReportTime) >= 5.0 {
                            lastActivityReportTime = now
                            await MainActor.run { [weak self] in
                                guard let self, self.sseGeneration == myGen else { return }
                                self.lastSSEActivityAt = now
                            }
                        }
                        if rawLine.isEmpty {
                            currentEventName = nil
                            continue
                        }
                        if rawLine.hasPrefix(":") { continue }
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
                                guard let self, self.sseGeneration == myGen else { return }
                                self.handleParsedSSEEvent(event)
                            }
                        }
                    }
                    await deltaCoalescer.flushNow()

                    let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.sseGeneration == myGen else { return false }
                        self.isSSEConnected = false
                        if !Task.isCancelled { self.isReconnecting = self.consecutiveFailures < 2 }
                        return true
                    }
                    if !shouldContinue { break }
                } catch {
                    if Task.isCancelled { break }
                    let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                        guard let self, self.sseGeneration == myGen else { return false }
                        self.isSSEConnected = false
                        self.consecutiveFailures += 1; self.isReconnecting = self.consecutiveFailures < 2
                        if self.consecutiveFailures == 2 {
                            Task { await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: "sse-transport-error") }
                        }
                        return true
                    }
                    if !shouldContinue { break }
                    let jitteredDelay = Double(backoffSec) * Double.random(in: 0.85...1.15)
                    try? await Task.sleep(for: .milliseconds(Int64(max(1000, jitteredDelay * 1000))))
                    backoffSec = min(backoffSec * 2, 30)
                }
            }

            await MainActor.run { [weak self] in
                guard let self, self.sseGeneration == myGen else { return }
                self.isSSEConnected = false; self.isReconnecting = false; self.sseTask = nil
            }
        }
    }

    public func stopEventStream() {
        sseGeneration &+= 1
        sseTask?.cancel(); sseTask = nil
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
                flushPendingDeltasImmediately(for: tid)
                sealActiveStreamBubbles(for: tid)
                let shouldFetchNow = (tid == activeThreadIdForSSE) || (_messagesByThread[tid] != nil)
                let expectMediaOrWidget = ev.isAttachTool || ev.isWidgetTool || ev.isMarkdownDocTool
                if shouldFetchNow {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        async let m: Void = self.loadMessages(threadId: tid, bypassCoalesce: true, bypassETagCache: true)
                        async let j: Void = self.loadJob(threadId: tid)
                        _ = await (m, j)
                        if expectMediaOrWidget {
                            let st = self.threadState(for: tid)
                            if st.isExpectingImagePreview || st.isExpectingWidgetCard || st.pendingMarkdownDocTitle != nil {
                                try? await Task.sleep(for: .milliseconds(280))
                                await self.loadMessages(threadId: tid, bypassCoalesce: true, bypassETagCache: true)
                            }
                        }
                    }
                }
            }
            if Date().timeIntervalSince(lastBotsRefreshAt) >= 2.5 {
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
    private func sealActiveStreamBubbles(for threadId: String) {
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
        } else if st.liveActivity != nil {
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

// BEGIN_SSE_DELTA_COALESCER_CORE
/// SSE 增量合并器：首帧零延迟直刷 + 独立 trailing timer 兜底，彻底杜绝模型停顿憋尾字
struct LunaSSEDeltaChunk: Sendable, Equatable {
    var text: String
    var turnId: String?
    var mdName: String?
}

actor LunaSSEDeltaCoalescer {
    private let window: Duration
    private let windowSeconds: TimeInterval
    private let onFlush: @Sendable ([String: LunaSSEDeltaChunk]) async -> Void
    private var buffer: [String: LunaSSEDeltaChunk] = [:]
    private var lastFlushTime: Date = .distantPast
    private var trailingTask: Task<Void, Never>?

    init(
        windowMs: Int = 24,
        onFlush: @escaping @Sendable ([String: LunaSSEDeltaChunk]) async -> Void
    ) {
        let clampedMs = max(4, windowMs)
        self.window = .milliseconds(clampedMs)
        self.windowSeconds = Double(clampedMs) / 1000.0
        self.onFlush = onFlush
    }

    func enqueue(threadIdKey: String, text: String, turnId: String?, mdName: String?) async {
        guard !text.isEmpty else { return }
        if let existing = buffer[threadIdKey],
           let existingTurn = existing.turnId,
           let incomingTurn = turnId,
           existingTurn != incomingTurn {
            await flushNow()
        }
        if var cur = buffer[threadIdKey] {
            cur.text += text
            if cur.turnId == nil, let turnId { cur.turnId = turnId }
            if cur.mdName == nil, let mdName { cur.mdName = mdName }
            buffer[threadIdKey] = cur
        } else {
            buffer[threadIdKey] = LunaSSEDeltaChunk(text: text, turnId: turnId, mdName: mdName)
        }

        if Date().timeIntervalSince(lastFlushTime) >= windowSeconds {
            await flushNow()
        } else if trailingTask == nil {
            let delay = window
            trailingTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.flushFromTimer()
            }
        }
    }

    func flushNow() async {
        trailingTask?.cancel()
        trailingTask = nil
        guard !buffer.isEmpty else { return }
        let batch = buffer
        buffer.removeAll(keepingCapacity: true)
        lastFlushTime = Date()
        await onFlush(batch)
    }

    private func flushFromTimer() async {
        trailingTask = nil
        await flushNow()
    }
}
// END_SSE_DELTA_COALESCER_CORE
