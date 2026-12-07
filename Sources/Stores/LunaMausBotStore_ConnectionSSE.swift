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
        stopEventStream()
        consecutiveFailures = 0
        isReconnecting = true
        startEventStreamIfNeeded(forceRestartIfStale: true)
        async let b: Void = refreshBots()
        async let i: Void = refreshInstances()
        if let tid = currentLiveThreadId {
            async let m: Void = loadMessages(threadId: tid)
            async let j: Void = loadJob(threadId: tid)
            _ = await (b, i, m, j)
        } else {
            _ = await (b, i)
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
        sseTask = Task { [weak self] in
            var backoffSec: UInt64 = 2
            while !Task.isCancelled {
                guard let self, self.isConfigured, self.sseGeneration == myGen else { break }
                if !self.isSSEConnected && self.consecutiveFailures < 2 { self.isReconnecting = true }
                let connectStart = Date()
                do {
                    let (bytes, http) = try await APIClient.shared.openSSEStream(baseURL: self.baseURL, token: self.resolvedToken, path: "/api/events")
                    guard self.sseGeneration == myGen, !Task.isCancelled else { break }
                    guard (200...299).contains(http.statusCode) else {
                        self.isSSEConnected = false; self.consecutiveFailures += 1; self.isReconnecting = self.consecutiveFailures < 2
                        if self.consecutiveFailures == 2 {
                            Task { await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: "sse-http-error") }
                        }
                        try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                        backoffSec = min(backoffSec * 2, 20)
                        continue
                    }
                    let handshakeMs = max(1, Int(Date().timeIntervalSince(connectStart) * 1000))
                    backoffSec = 2; self.consecutiveFailures = 0; self.isConnected = true
                    self.isSSEConnected = true; self.isReconnecting = false; self.lastSSEActivityAt = Date()
                    if self.lastLatencyMs == nil { self.lastLatencyMs = handshakeMs }

                    var currentEventName: String?
                    var lineBytes = Data()
                    lineBytes.reserveCapacity(1024)

                    @MainActor
                    func processBufferedLine(_ rawLineData: Data) async {
                        var slice = rawLineData
                        if slice.last == 0x0D { slice.removeLast() }
                        let line = LunaTextEncodingDecoder.decode(slice)
                        self.lastSSEActivityAt = Date()
                        if line.isEmpty {
                            currentEventName = nil
                            return
                        }
                        if line.hasPrefix(":") { return }
                        if line.hasPrefix("event:") {
                            currentEventName = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            await self.handleSSEEvent(eventName: currentEventName, payload: line.dropFirst(5).trimmingCharacters(in: .whitespaces))
                            currentEventName = nil
                        }
                    }

                    for try await byte in bytes {
                        if Task.isCancelled || self.sseGeneration != myGen { break }
                        if byte == 0x0A {
                            let completed = lineBytes
                            lineBytes.removeAll(keepingCapacity: true)
                            await processBufferedLine(completed)
                        } else {
                            lineBytes.append(byte)
                        }
                    }
                    if !lineBytes.isEmpty, !Task.isCancelled, self.sseGeneration == myGen {
                        await processBufferedLine(lineBytes)
                    }
                    guard self.sseGeneration == myGen else { break }
                    self.isSSEConnected = false
                    if !Task.isCancelled { self.isReconnecting = self.consecutiveFailures < 2 }
                } catch {
                    guard self.sseGeneration == myGen else { break }
                    self.isSSEConnected = false
                    if Task.isCancelled { break }
                    self.consecutiveFailures += 1; self.isReconnecting = self.consecutiveFailures < 2
                    if self.consecutiveFailures == 2 {
                        Task { await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: "sse-transport-error") }
                    }
                    try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                    backoffSec = min(backoffSec * 2, 20)
                }
            }
            if let self, self.sseGeneration == myGen {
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

    private func handleSSEEvent(eventName: String?, payload: String) async {
        guard !payload.isEmpty, payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        lastSSEActivityAt = Date()
        let kind = (json["kind"] as? String)?.lowercased() ?? ""
        if ["ping", "hello", "keepalive"].contains(kind) { return }

        let nested = json["event"] as? [String: Any]
        let nestedType = (nested?["type"] as? String)?.lowercased() ?? ""
        let rawType = !nestedType.isEmpty ? nestedType : (!kind.isEmpty ? kind : (eventName ?? (json["type"] as? String) ?? (json["event"] as? String) ?? "").lowercased())
        if rawType.contains("video_project") || rawType.contains("video-project") {
            LunaVideoProjectStore.shared.handleSSEProjectEvent()
            return
        }
        let threadId = firstNonEmptyString([json["threadId"], json["thread_id"], nested?["threadId"], nested?["thread_id"]]) ?? activeThreadIdForSSE
        let turnId = firstNonEmptyString([nested?["turnId"], nested?["turn_id"], json["turnId"], json["turn_id"]])

        if rawType.contains("think") || rawType.contains("reason") || rawType.contains("thought") {
            if let tid = threadId, !tid.isEmpty {
                let st = threadState(for: tid)
                if st.liveActivity != nil || tid == activeThreadIdForSSE { st.markLiveProcessing(statusText: "正在整理思路…") }
            }
            return
        }

        let toolName = firstNonEmptyString([nested?["toolName"], nested?["tool"], nested?["name"], json["toolName"], json["tool"]])
        let lowerTool = (toolName ?? "").lowercased()
        let summaryHint = firstNonEmptyString([nested?["toolSummary"], nested?["summary"], nested?["title"], json["toolSummary"], json["summary"], json["title"]]) ?? ""
        let isWidgetEvent = rawType.contains("widget") || kind.contains("widget")
        let isAttachTool = lowerTool.contains("attach")
        let isWidgetTool = lowerTool.contains("widget") || isWidgetEvent
        let detectedMdName = Self.firstMarkdownFilename(in: summaryHint) ?? Self.firstMarkdownFilename(in: payload)
        let isMarkdownDocTool = lowerTool.contains("show_draft") || (isAttachTool && detectedMdName != nil) || ((lowerTool.contains("write") || lowerTool.contains("file")) && detectedMdName != nil)
        if let tid = threadId, !tid.isEmpty {
            if isAttachTool && detectedMdName == nil { threadState(for: tid).markExpectingImagePreview() }
            if isWidgetTool { threadState(for: tid).markExpectingWidgetCard() }
            if isMarkdownDocTool { threadState(for: tid).markExpectingMarkdownDoc(name: detectedMdName) }
        }
        var isToolDone = false
        if rawType.contains("tool") || (kind == "runtime" && toolName != nil) {
            let isFailed = rawType.contains("error") || rawType.contains("fail") || (nested?["ok"] as? Bool == false) || (json["ok"] as? Bool == false)
            isToolDone = isFailed || ["result", "end", "done", "finish", "complete"].contains(where: rawType.contains)
            if let tid = threadId, !tid.isEmpty {
                let summary = firstNonEmptyString([nested?["toolSummary"], nested?["summary"], nested?["title"], json["toolSummary"], json["summary"], json["title"]])
                let target = firstNonEmptyString([nested?["target"], nested?["botName"], nested?["recipient"], json["target"], json["botName"], json["recipient"]])
                threadState(for: tid).recordLiveStep(toolName: toolName, summary: summary, target: target, isDone: isToolDone, isFailed: isFailed)
                if isFailed {
                    if isAttachTool { threadState(for: tid).pendingImagePlaceholderAt = nil }
                    if isWidgetTool { threadState(for: tid).pendingWidgetPlaceholderAt = nil }
                    if isMarkdownDocTool {
                        threadState(for: tid).pendingMarkdownDocAt = nil
                        threadState(for: tid).pendingMarkdownDocName = nil
                    }
                }
                // 工具调用穿插在文字输出之间时，标记分段，防止工具返回后的文字直接无换行粘在前面
                if let last = (_messagesByThread[tid] ?? []).last,
                   last.id.hasPrefix("stream-"),
                   last.turnTerminal != true,
                   !last.displayText.isEmpty {
                    streamNeedsSeparatorThreads.insert(tid)
                }
            }
            let needsToolRefresh = LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(
                rawType: rawType,
                kind: kind,
                toolName: toolName,
                isToolDone: isToolDone
            )
            if rawType.contains("tool") && !needsToolRefresh { return }
        }

        if rawType.contains("delta") || rawType.contains("chunk") || rawType == "token" {
            let delta = firstNonEmptyString([json["delta"], json["text"], json["chunk"], nested?["delta"], nested?["text"], nested?["chunk"]], trim: false) ?? ""
            if let tid = threadId, !tid.isEmpty, !delta.isEmpty {
                if let mdName = Self.firstMarkdownFilename(in: delta) {
                    threadState(for: tid).markExpectingMarkdownDoc(name: mdName)
                }
                enqueueStreamDelta(threadId: tid, delta: delta, turnId: turnId)
                return
            }
        }

        if rawType == "context.summarizing" || rawType == "context.compacted" || kind == "context.summarizing" || kind == "context.compacted" {
            let activeFlag = (nested?["active"] as? Bool) ?? (json["active"] as? Bool) ?? (rawType == "context.summarizing")
            if let tid = (threadId?.isEmpty == false ? threadId : activeThreadIdForSSE), !tid.isEmpty {
                let state = threadState(for: tid)
                let isSummarizing = rawType == "context.summarizing" || kind == "context.summarizing"
                state.isCompactingContext = isSummarizing ? activeFlag : false
                if isSummarizing && activeFlag { state.updateLiveStatusText("正在压缩上下文要点…") }
                if !activeFlag || !isSummarizing {
                    let prevCompId = (_messagesByThread[tid] ?? []).last(where: { $0.isCompaction })?.id
                    await refreshThreadAfterAction(tid)
                    let afterMsgs = _messagesByThread[tid] ?? []
                    let newCompId = afterMsgs.last(where: { $0.isCompaction })?.id
                    if !manualCompactingThreads.contains(tid), newCompId != nil, newCompId != prevCompId {
                        let task = bots.flatMap { $0.tasks ?? [] }.first(where: { $0.threadId == tid })
                        let pct = Int((LunaContextDisplayState.resolve(task: task, messages: afterMsgs).usageFraction * 100.0).rounded())
                        state.postAutoCompactNotice(pct > 0 ? "\(contextAutoCompactMode.autoCompactToastPrefix)，上下文降至约 \(pct)%" : "\(contextAutoCompactMode.autoCompactToastPrefix)，关键要点已保留")
                    }
                }
            }
            return
        }

        if !isWidgetEvent && (rawType.contains("board") || rawType.contains("card") || kind.contains("board")) { await refreshBoard(); return }

        if LunaStreamBubbleCoordinator.shouldRefreshMessagesForSSE(rawType: rawType, kind: kind, toolName: toolName, isToolDone: isToolDone) {
            if let tid = threadId, !tid.isEmpty {
                flushPendingDeltasImmediately(for: tid)
                sealActiveStreamBubbles(for: tid)
                let shouldFetchNow = (tid == activeThreadIdForSSE) || (_messagesByThread[tid] != nil)
                let expectMediaOrWidget = isAttachTool || isWidgetTool || isMarkdownDocTool
                if shouldFetchNow {
                    // 非阻塞毫秒级立即拉新（绕过 ETag 304），不卡 SSE 读循环；若服务端尚在落库则 280ms 后静默补拉 1 次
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

        if ["bot", "job", "status", "runtime"].contains(where: rawType.contains) || kind == "bot" || kind == "runtime" {
            if let tid = threadId, !tid.isEmpty,
               let act = firstNonEmptyString([nested?["activity"], nested?["phase"], nested?["status"], json["activity"], json["phase"], json["status"]]) {
                threadState(for: tid).updateLiveStatusText(act)
            }
            if let activeTid = activeThreadIdForSSE { await loadJob(threadId: activeTid) }
            if Date().timeIntervalSince(lastBotsRefreshAt) >= 2.5 { await refreshBots() }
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
            try? await Task.sleep(nanoseconds: 100_000_000)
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

    /// 当一轮回复完成、落库或触发卡片/附件工具时，立即封口当前未结束的流式气泡，防止下一轮自动唤醒粘连进来
    private func sealActiveStreamBubbles(for threadId: String) {
        streamNeedsSeparatorThreads.remove(threadId)
        guard var list = _messagesByThread[threadId], !list.isEmpty else { return }
        var changed = false
        for i in list.indices where list[i].id.hasPrefix("stream-") && list[i].turnTerminal != true {
            list[i].turnTerminal = true
            changed = true
        }
        if changed {
            setThreadMessages(list, for: threadId)
        }
    }

    private func applyStreamDelta(threadId: String, delta: String, turnId: String? = nil) {
        bumpMessageGeneration(for: threadId)
        var list = _messagesByThread[threadId] ?? []
        let lastSnapshot: LunaStreamMessageSnapshot? = list.last.map {
            LunaStreamMessageSnapshot(
                id: $0.id,
                isUser: $0.isUser,
                isWidget: $0.isWidget,
                text: $0.text ?? "",
                turnId: $0.turnId,
                turnTerminal: $0.turnTerminal,
                atMs: $0.at
            )
        }
        let needsBreak = streamNeedsSeparatorThreads.remove(threadId) != nil
        let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
            lastMessage: lastSnapshot,
            incomingDelta: delta,
            incomingTurnId: turnId,
            needsParagraphBreak: needsBreak
        )
        switch decision {
        case .appendToLast(let mergedText, let resolvedTurn):
            if let last = list.last {
                list[list.count - 1] = LunaMausMessage(
                    id: last.id,
                    at: last.at,
                    role: last.role,
                    kind: last.kind,
                    text: mergedText,
                    turnId: resolvedTurn ?? last.turnId,
                    turnTerminal: last.turnTerminal,
                    turnSucceeded: last.turnSucceeded,
                    digest: last.digest
                )
            }
        case .createNewBubble(let initialText, let resolvedTurn):
            list.append(
                LunaMausMessage(
                    id: "stream-\(threadId)-\(UUID().uuidString)",
                    at: Date().timeIntervalSince1970 * 1000.0,
                    role: "assistant",
                    kind: "text",
                    text: initialText,
                    turnId: resolvedTurn,
                    turnTerminal: false,
                    turnSucceeded: nil,
                    digest: nil
                )
            )
        }
        setThreadMessages(list, for: threadId)
        if let latest = list.last, latest.id.hasPrefix("stream-") {
            let counts = LunaWorkNoiseFilter.scriptCounts(list.last(where: { $0.isUser })?.displayText ?? "")
            let clean = LunaWorkNoiseFilter.cleanAssistantDisplayText(latest.displayText, isStreaming: true, allowPureEnglish: counts.asciiLetters > 0 && counts.cjk == 0)
            if clean.isEmpty {
                let st = threadState(for: threadId)
                if st.liveActivity == nil || st.liveActivity?.steps.isEmpty == true { st.markLiveProcessing(statusText: "正在整理思路…") }
            }
        }
    }
}
