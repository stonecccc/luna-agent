import Foundation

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
        let threadId = firstNonEmptyString([json["threadId"], json["thread_id"], nested?["threadId"], nested?["thread_id"]]) ?? activeThreadIdForSSE

        if rawType.contains("think") || rawType.contains("reason") || rawType.contains("thought") {
            if let tid = threadId, !tid.isEmpty {
                let st = threadState(for: tid)
                if st.liveActivity != nil || tid == activeThreadIdForSSE { st.markLiveProcessing(statusText: "正在整理思路…") }
            }
            return
        }

        let toolName = firstNonEmptyString([nested?["toolName"], nested?["tool"], nested?["name"], json["toolName"], json["tool"]])
        if rawType.contains("tool") || (kind == "runtime" && toolName != nil) {
            if let tid = threadId, !tid.isEmpty {
                let summary = firstNonEmptyString([nested?["toolSummary"], nested?["summary"], nested?["title"], json["toolSummary"], json["summary"], json["title"]])
                let target = firstNonEmptyString([nested?["target"], nested?["botName"], nested?["recipient"], json["target"], json["botName"], json["recipient"]])
                let isFailed = rawType.contains("error") || rawType.contains("fail") || (nested?["ok"] as? Bool == false) || (json["ok"] as? Bool == false)
                let isDone = isFailed || ["result", "end", "done", "finish", "complete"].contains(where: rawType.contains)
                threadState(for: tid).recordLiveStep(toolName: toolName, summary: summary, target: target, isDone: isDone, isFailed: isFailed)
            }
            if rawType.contains("tool") && !rawType.contains("message") { return }
        }

        if rawType.contains("delta") || rawType.contains("chunk") || rawType == "token" {
            let delta = firstNonEmptyString([json["delta"], json["text"], json["chunk"], nested?["delta"], nested?["text"], nested?["chunk"]], trim: false) ?? ""
            if let tid = threadId, !tid.isEmpty, !delta.isEmpty { enqueueStreamDelta(threadId: tid, delta: delta); return }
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

        if rawType.contains("board") || rawType.contains("card") || kind.contains("board") { await refreshBoard(); return }

        if ["message", "turn", "reply", "done", "complete", "finish"].contains(where: rawType.contains) || kind == "message.patch" {
            if let tid = threadId, !tid.isEmpty, tid == activeThreadIdForSSE {
                flushPendingDeltasImmediately(for: tid)
                async let m: Void = loadMessages(threadId: tid, bypassCoalesce: true)
                async let j: Void = loadJob(threadId: tid)
                _ = await (m, j)
            }
            if Date().timeIntervalSince(lastBotsRefreshAt) >= 2.5 { await refreshBots() }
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

    private func firstNonEmptyString(_ candidates: [Any?], trim: Bool = true) -> String? {
        for raw in candidates {
            if let s = raw as? String {
                let v = trim ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    private func enqueueStreamDelta(threadId: String, delta: String) {
        pendingDeltaBuffer[threadId, default: ""] += delta
        guard deltaFlushTask == nil else { return }
        deltaFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let self, !Task.isCancelled else { return }
            let snapshot = self.pendingDeltaBuffer
            self.pendingDeltaBuffer.removeAll()
            for (tid, d) in snapshot where !d.isEmpty { self.applyStreamDelta(threadId: tid, delta: d) }
            self.deltaFlushTask = nil
        }
    }

    private func flushPendingDeltasImmediately(for threadId: String) {
        guard let buffered = pendingDeltaBuffer.removeValue(forKey: threadId), !buffered.isEmpty else { return }
        applyStreamDelta(threadId: threadId, delta: buffered)
    }

    private func applyStreamDelta(threadId: String, delta: String) {
        bumpMessageGeneration(for: threadId)
        var list = _messagesByThread[threadId] ?? []
        if let last = list.last, last.id.hasPrefix("stream-") {
            list[list.count - 1] = LunaMausMessage(id: last.id, at: last.at, role: last.role, kind: last.kind, text: (last.text ?? "") + delta, turnId: last.turnId, turnTerminal: last.turnTerminal, turnSucceeded: last.turnSucceeded, digest: last.digest)
        } else {
            list.append(LunaMausMessage(id: "stream-\(threadId)-\(UUID().uuidString)", at: Date().timeIntervalSince1970 * 1000.0, role: "assistant", kind: "text", text: delta, turnId: nil, turnTerminal: false, turnSucceeded: nil, digest: nil))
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
