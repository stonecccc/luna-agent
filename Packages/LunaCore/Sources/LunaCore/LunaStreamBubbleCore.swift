import Foundation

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
            // 2. 已封口流式占位：只要服务端已存在不早于它发起时间的非 widget 正文/附件助手消息，即可安全退役
            // （注意：纯 widget 卡片落库不代表正文已落库，严禁据此误删已封口的流式正文占位）
            if stream.turnTerminal == true,
               !r.isWidget,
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
        if lowerRaw.contains("heartbeat") || lowerRaw.contains("keepalive") || lowerRaw.contains("typing") || lowerRaw.contains("item.started") || lowerRaw.contains("item.updated") {
            return false
        }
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

    /// 判断是否属于轮次终止类 SSE 事件（仅终止或存在活跃流式气泡/附件卡片时才绕过 ETag 缓存）
    public static func isTurnTerminalSSEEvent(rawType: String) -> Bool {
        let low = rawType.lowercased()
        return low.contains("turn.complete")
            || low.contains("turn.done")
            || low.contains("turn.finish")
            || low.contains("reply")
            || low == "done"
            || low == "completed"
    }

    /// 判断触发消息同步的 SSE 事件是否应立即封口当前活跃尾流式气泡：
    /// 当仅因 `show_widget` / `attach_file` 工具完成触发拉取（且非轮次终止事件）时，
    /// 不应提前封口，避免把同一回合正文切成两段导致交互卡片在文字中间或上方跳动。
    public static func shouldSealActiveStreamBubbleForSSE(
        rawType: String,
        kind: String,
        isWidgetTool: Bool,
        isAttachTool: Bool
    ) -> Bool {
        if isTurnTerminalSSEEvent(rawType: rawType) {
            return true
        }
        let lowerKind = kind.lowercased()
        let lowerRaw = rawType.lowercased()
        if lowerKind == "message.patch" || lowerKind.contains("widget") || lowerRaw.contains("widget") {
            return false
        }
        if isWidgetTool || isAttachTool {
            return false
        }
        return true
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

/// P0-1/P0-3/P0-5 纯函数核心：路由代次隔离、1.5s 失败窗口聚合、>=2 自愈触发冷却与 EWMA 延迟平滑
public struct LunaRouteHealthTracker: Sendable {
    public private(set) var routeEpoch: UInt64 = 0
    public private(set) var boundBaseURL: String = ""
    public private(set) var consecutiveFailures: Int = 0
    public private(set) var lastLatencyMs: Int? = nil
    public private(set) var isServerBusy: Bool = false
    private var lastFailureBucketAt: Date = .distantPast
    private var lastAutoRouteEvalAt: Date = .distantPast

    public init(initialBaseURL: String = "") {
        self.boundBaseURL = initialBaseURL
    }

    /// 切换路由：递增代次、清零失败与旧延迟毛刺
    @discardableResult
    public mutating func switchRoute(to newBaseURL: String) -> Bool {
        let clean = newBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty, clean != boundBaseURL else { return false }
        boundBaseURL = clean
        routeEpoch &+= 1
        consecutiveFailures = 0
        isServerBusy = false
        lastLatencyMs = nil
        lastFailureBucketAt = .distantPast
        return true
    }

    /// 记录成功：旧代次包直接丢弃；有效包用 EWMA (0.6 new + 0.4 old) 平滑更新延迟
    @discardableResult
    public mutating func recordSuccess(reqEpoch: UInt64, latencyMs: Int?) -> Bool {
        guard reqEpoch == routeEpoch else { return false }
        consecutiveFailures = 0
        isServerBusy = false
        if let ms = latencyMs {
            let clamped = max(1, ms)
            if let old = lastLatencyMs {
                lastLatencyMs = max(1, Int((0.6 * Double(clamped) + 0.4 * Double(old)).rounded()))
            } else {
                lastLatencyMs = clamped
            }
        }
        return true
    }

    /// 记录失败：
    /// 1) 旧代次包直接丢弃；
    /// 2) SSE 心跳仍活跃且仅为业务超时/繁忙时，只置 isServerBusy，绝不累加失败也不触发切道；
    /// 3) 1.5s 窗口内并发失败只计 1 次；>= 2 且满 10s 冷却返回 shouldEvaluateRoute = true
    public mutating func recordFailure(
        reqEpoch: UInt64,
        isSSEHeartbeatAlive: Bool = false,
        isBusinessTimeoutOrBusy: Bool = false,
        now: Date = Date()
    ) -> (accepted: Bool, shouldEvaluateRoute: Bool) {
        guard reqEpoch == routeEpoch else { return (false, false) }
        if isSSEHeartbeatAlive && isBusinessTimeoutOrBusy {
            isServerBusy = true
            return (true, false)
        }
        if consecutiveFailures == 0 || now.timeIntervalSince(lastFailureBucketAt) >= 1.5 {
            lastFailureBucketAt = now
            consecutiveFailures += 1
        }
        let shouldEval = consecutiveFailures >= 2 && now.timeIntervalSince(lastAutoRouteEvalAt) >= 10.0
        if shouldEval {
            lastAutoRouteEvalAt = now
        }
        return (true, shouldEval)
    }
}

/// P0-3 SSE 主动看门狗与 Clean EOF 退避策略纯函数
public enum LunaSSEWatchdogPolicy {
    public static let idleWatchdogSeconds: TimeInterval = 35.0
    public static let stableConnectionSeconds: TimeInterval = 15.0
    public static let minCleanEOFBackoffSeconds: Double = 1.0
    public static let maxBackoffSeconds: Double = 20.0

    public static func nextBackoffAfterCleanEOF(currentBackoff: Double, aliveSeconds: TimeInterval) -> (delaySeconds: Double, nextBackoff: Double) {
        if aliveSeconds >= stableConnectionSeconds {
            return (minCleanEOFBackoffSeconds, minCleanEOFBackoffSeconds)
        }
        let delay = max(minCleanEOFBackoffSeconds, min(currentBackoff, maxBackoffSeconds))
        let next = min(max(delay * 2.0, 2.0), maxBackoffSeconds)
        return (delay, next)
    }
}

/// P0-2 按 threadId 粒度的 Trailing Debounce + Single-Flight 合并器（同线程永远最多 1 路在飞）
public actor LunaThreadRefreshCoalescer {
    private let debounceMs: UInt64
    private let executor: @Sendable (String, Bool) async -> Void
    private var pendingTasks: [String: Task<Void, Never>] = [:]
    private var inFlightThreads: Set<String> = []
    private var pendingBypassETag: [String: Bool] = [:]
    private var followUpNeedsBypassETag: [String: Bool] = [:]

    public init(debounceMs: UInt64 = 250, executor: @escaping @Sendable (String, Bool) async -> Void) {
        self.debounceMs = debounceMs
        self.executor = executor
    }

    public func enqueue(threadId: String, bypassETag: Bool) {
        guard !threadId.isEmpty else { return }
        if inFlightThreads.contains(threadId) {
            followUpNeedsBypassETag[threadId] = (followUpNeedsBypassETag[threadId] ?? false) || bypassETag
            return
        }
        pendingBypassETag[threadId] = (pendingBypassETag[threadId] ?? false) || bypassETag
        pendingTasks[threadId]?.cancel()
        let delayNs = debounceMs * 1_000_000
        pendingTasks[threadId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await self?.runIfReady(threadId: threadId)
        }
    }

    public func cancelAll() {
        for task in pendingTasks.values { task.cancel() }
        pendingTasks.removeAll()
        pendingBypassETag.removeAll()
        followUpNeedsBypassETag.removeAll()
    }

    private func runIfReady(threadId: String) async {
        pendingTasks.removeValue(forKey: threadId)
        guard !inFlightThreads.contains(threadId) else {
            let flag = pendingBypassETag.removeValue(forKey: threadId) ?? false
            followUpNeedsBypassETag[threadId] = (followUpNeedsBypassETag[threadId] ?? false) || flag
            return
        }
        inFlightThreads.insert(threadId)
        var currentBypass = pendingBypassETag.removeValue(forKey: threadId) ?? false
        while true {
            await executor(threadId, currentBypass)
            if let followBypass = followUpNeedsBypassETag.removeValue(forKey: threadId) {
                currentBypass = followBypass
                continue
            }
            break
        }
        inFlightThreads.remove(threadId)
    }
}
