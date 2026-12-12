import Foundation; import LunaConnectKit
import Observation
import OSLog
import SwiftUI

// MARK: - 非阻塞发件箱状态机与 202 响应解析（跨平台可单测）

public enum LunaOutboundDeliveryState: Equatable, Hashable, Sendable {
    case sending
    case steered
    case queued(queueId: String)
    case failed(reason: String)

    /// 凡处于 sending / queued / failed 的本地乐观气泡，不受 45s 过期清理限制，永不被吞。
    public var preventsExpiryCleanup: Bool {
        switch self {
        case .sending, .queued, .failed:
            return true
        case .steered:
            return false
        }
    }
}

public struct LunaOutboundSendResponse: Equatable, Sendable {
    public let ok: Bool
    public let steered: Bool
    public let queued: Bool
    public let queueId: String?
    public let serverMessageId: String?

    public init(ok: Bool, steered: Bool, queued: Bool, queueId: String?, serverMessageId: String?) {
        self.ok = ok
        self.steered = steered
        self.queued = queued
        self.queueId = queueId
        self.serverMessageId = serverMessageId
    }

    public static func parse(data: Data) -> LunaOutboundSendResponse {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return LunaOutboundSendResponse(ok: true, steered: false, queued: false, queueId: nil, serverMessageId: nil)
        }
        let ok = (obj["ok"] as? Bool) ?? true
        let steered = (obj["steered"] as? Bool) ?? false
        let queued = (obj["queued"] as? Bool) ?? false
        let queueId = (obj["queueId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let msgObj = obj["message"] as? [String: Any]
        let serverMessageId = (msgObj?["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return LunaOutboundSendResponse(
            ok: ok,
            steered: steered,
            queued: queued,
            queueId: (queueId?.isEmpty == false) ? queueId : nil,
            serverMessageId: (serverMessageId?.isEmpty == false) ? serverMessageId : nil
        )
    }

    public func resolvedDeliveryState() -> LunaOutboundDeliveryState? {
        if queued, let qid = queueId, !qid.isEmpty {
            return .queued(queueId: qid)
        }
        if steered {
            return .steered
        }
        return nil
    }
}

public struct LunaOutboundQueueEntry: Identifiable, Sendable {
    public let id: String               // sendId (UUID)，幂等去重键
    public let localMessageId: String   // "local-\(sendId)"
    public let botId: String
    public let threadId: String
    public let finalText: String
    public let uploadedAttachments: [LunaUploadedAttachment]
    public let clientContextJSON: Data?

    public init(
        sendId: String,
        botId: String,
        threadId: String,
        finalText: String,
        uploadedAttachments: [LunaUploadedAttachment],
        clientContextJSON: Data? = nil
    ) {
        self.id = sendId
        self.localMessageId = "local-\(sendId)"
        self.botId = botId
        self.threadId = threadId
        self.finalText = finalText
        self.uploadedAttachments = uploadedAttachments
        self.clientContextJSON = clientContextJSON
    }
}

/// 按 threadId 隔离的非阻塞保序发件箱：0ms 乐观入队，后台串行按序投递，绝不锁输入框，支持同 sendId 幂等重试。
@MainActor
public final class LunaThreadOutboxQueue {
    private var pendingByThread: [String: [LunaOutboundQueueEntry]] = [:]
    private var runningThreads: Set<String> = []
    private var failedEntriesByLocalId: [String: LunaOutboundQueueEntry] = [:]

    public init() {}

    public func enqueue(
        _ entry: LunaOutboundQueueEntry,
        deliver: @escaping @MainActor (LunaOutboundQueueEntry) async -> Bool
    ) {
        failedEntriesByLocalId.removeValue(forKey: entry.localMessageId)
        pendingByThread[entry.threadId, default: []].append(entry)
        drainIfNeeded(threadId: entry.threadId, deliver: deliver)
    }

    public func recordFailed(_ entry: LunaOutboundQueueEntry) {
        failedEntriesByLocalId[entry.localMessageId] = entry
    }

    public func failedEntry(forLocalMessageId localId: String) -> LunaOutboundQueueEntry? {
        failedEntriesByLocalId[localId]
    }

    public func removeFailedEntry(forLocalMessageId localId: String) {
        failedEntriesByLocalId.removeValue(forKey: localId)
    }

    public func pendingCount(for threadId: String) -> Int {
        pendingByThread[threadId]?.count ?? 0
    }

    public func resetAll() {
        pendingByThread.removeAll()
        runningThreads.removeAll()
        failedEntriesByLocalId.removeAll()
    }

    private func drainIfNeeded(
        threadId: String,
        deliver: @escaping @MainActor (LunaOutboundQueueEntry) async -> Bool
    ) {
        guard !runningThreads.contains(threadId) else { return }
        runningThreads.insert(threadId)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.runningThreads.remove(threadId) }
            while var queue = self.pendingByThread[threadId], !queue.isEmpty {
                let next = queue.removeFirst()
                if queue.isEmpty {
                    self.pendingByThread.removeValue(forKey: threadId)
                } else {
                    self.pendingByThread[threadId] = queue
                }
                let ok = await deliver(next)
                if !ok {
                    self.failedEntriesByLocalId[next.localMessageId] = next
                }
            }
        }
    }
}

public struct LunaPendingUploadItemStatus: Identifiable, Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case waiting, uploaded
        case uploading(fraction: Double, sentBytes: Int64, totalBytes: Int64, isResumed: Bool)
        case failed(message: String, sentBytes: Int64, totalBytes: Int64)
    }

    public let id: UUID; public let filename: String; public let isImage: Bool; public let sizeBytes: Int; public var phase: Phase
    public var isDone: Bool { if case .uploaded = phase { return true }; return false }
    public var isFailed: Bool { if case .failed = phase { return true }; return false }
}

public struct LunaPendingUploadBatch: Identifiable {
    public let id: String; public let createdAt: Date; public let text: String
    public let images: [LunaPendingChatImage]; public let files: [LunaPendingChatFile]
    public var items: [LunaPendingUploadItemStatus]; public var completedAttachments: [UUID: LunaUploadedAttachment]
    public var isUploading: Bool; public var overallError: String?

    public var hasFailure: Bool { overallError != nil || items.contains(where: \.isFailed) }
    public var overallFraction: Double {
        guard !items.isEmpty else { return 0 }
        let sum = items.reduce(0.0) { acc, item in
            switch item.phase {
            case .waiting: return acc
            case .uploading(let f, _, _, _): return acc + f
            case .uploaded: return acc + 1.0
            case .failed(_, let sent, let total): return acc + (total > 0 ? min(max(Double(sent) / Double(total), 0), 0.99) : 0)
            }
        }
        return min(max(sum / Double(items.count), 0), 1)
    }
}


// MARK: - 独立隔离的尾流式气泡状态（流式期间仅触发尾部单行重绘，零历史列表重算）

@MainActor
@Observable
public final class LunaActiveStreamBubbleState {
    @ObservationIgnored public private(set) var id: String = ""
    @ObservationIgnored public private(set) var text: String = ""
    @ObservationIgnored public private(set) var cleanedTargetText: String = ""
    public private(set) var displayedCleanedText: String = ""
    public private(set) var displayedCharCount: Int = 0
    @ObservationIgnored public private(set) var lastRevealCount: Int = 0
    @ObservationIgnored public private(set) var lastRevealToken: Int = 0
    @ObservationIgnored public private(set) var turnId: String? = nil
    @ObservationIgnored public private(set) var atMs: Double = 0
    @ObservationIgnored public private(set) var lastUpdatedAtMs: Double = 0
    public private(set) var isActive: Bool = false
    public private(set) var hasVisibleStreamingText: Bool = false
    /// 显式存储的积压吐字开关（仅在状态跃迁时触发 @Observable，避免依赖 @ObservationIgnored 的 cleanedTargetText）
    public private(set) var needsPacingTick: Bool = false
    @ObservationIgnored public var needsParagraphBreak: Bool = false

    @ObservationIgnored private var stableRawPrefix: String = ""
    @ObservationIgnored private var stableCleanedPrefix: String = ""
    @ObservationIgnored private var lastAllowPureEnglish: Bool = false
    @ObservationIgnored private var lastPacingDate: Date? = nil
    @ObservationIgnored private var pacingFractionalCarry: Double = 0
    @ObservationIgnored private var displayedUTF8Offset: Int = 0
    @ObservationIgnored private var isDisplayedPrefixSynced: Bool = true

    public init() {}

    private func syncNeedsPacingTick() {
        let next = isActive && displayedCleanedText != cleanedTargetText
        if needsPacingTick != next {
            needsPacingTick = next
        }
    }

    public func snapshot() -> LunaStreamMessageSnapshot? {
        guard isActive else { return nil }
        return LunaStreamMessageSnapshot(
            id: id,
            isUser: false,
            isWidget: false,
            text: text,
            turnId: turnId,
            turnTerminal: false,
            atMs: atMs
        )
    }

    public func isStale(
        nowMs: Double = Date().timeIntervalSince1970 * 1000.0,
        idleTimeoutMs: Double = LunaStreamBubbleCoordinator.defaultIdleSealTimeoutMs
    ) -> Bool {
        guard isActive else { return false }
        let refMs = lastUpdatedAtMs > 0 ? lastUpdatedAtMs : atMs
        guard refMs > 0 else { return false }
        return (nowMs - refMs) >= idleTimeoutMs
    }

    public func append(delta: String, turnId incomingTurnId: String?, threadId: String, allowPureEnglish: Bool) {
        guard !delta.isEmpty else { return }
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let lastSnap = snapshot()
        let needsBreak = needsParagraphBreak
        needsParagraphBreak = false
        let decision = LunaStreamBubbleCoordinator.decideDeltaAction(
            lastMessage: lastSnap,
            incomingDelta: delta,
            incomingTurnId: incomingTurnId,
            needsParagraphBreak: needsBreak
        )
        switch decision {
        case .appendToLast(let mergedText, let resolvedTurn):
            self.text = mergedText
            if let resolvedTurn { self.turnId = resolvedTurn }
            self.lastUpdatedAtMs = nowMs
            if !self.isActive { self.isActive = true }
        case .createNewBubble(let initialText, let resolvedTurn):
            self.id = "stream-\(threadId)-\(UUID().uuidString)"
            self.atMs = nowMs
            self.lastUpdatedAtMs = nowMs
            self.text = initialText
            self.turnId = resolvedTurn
            if !self.isActive { self.isActive = true }
            self.stableRawPrefix = ""
            self.stableCleanedPrefix = ""
            self.cleanedTargetText = ""
            if !self.displayedCleanedText.isEmpty { self.displayedCleanedText = "" }
            if self.displayedCharCount != 0 { self.displayedCharCount = 0 }
            self.lastRevealCount = 0
            self.lastPacingDate = nil
            self.pacingFractionalCarry = 0
            self.displayedUTF8Offset = 0
            self.isDisplayedPrefixSynced = true
        }

        updateCleanedTarget(allowPureEnglish: allowPureEnglish)
        let nextVisible = !cleanedTargetText.isEmpty
        if self.hasVisibleStreamingText != nextVisible {
            self.hasVisibleStreamingText = nextVisible
        }
        reconcileDisplayedAfterTargetUpdate()
        syncNeedsPacingTick()
    }

    /// 60/120Hz 帧同步推进视觉吐字（O(1) UTF-8 偏移推进，避免万字长文每帧重扫前缀）
    public func advancePacing(at now: Date) {
        guard isActive, displayedCleanedText != cleanedTargetText else {
            lastPacingDate = nil
            pacingFractionalCarry = 0
            syncNeedsPacingTick()
            return
        }
        let dt = lastPacingDate.map { now.timeIntervalSince($0) } ?? (1.0 / 60.0)
        lastPacingDate = now

        let utf8 = cleanedTargetText.utf8
        guard isDisplayedPrefixSynced,
              displayedUTF8Offset >= 0,
              displayedUTF8Offset <= utf8.count else {
            snapDisplayedToTarget()
            return
        }
        let startIdx = utf8.index(utf8.startIndex, offsetBy: displayedUTF8Offset)
        let backlog = cleanedTargetText[startIdx...].count
        let step = LunaStreamPacerPolicy.computeRevealStep(
            backlog: backlog,
            dt: dt,
            fractionalCarry: &pacingFractionalCarry
        )
        guard step > 0 else { return }
        let nextEndIdx = cleanedTargetText.index(startIdx, offsetBy: step, limitedBy: cleanedTargetText.endIndex) ?? cleanedTargetText.endIndex
        let nextText = String(cleanedTargetText[..<nextEndIdx])
        if displayedCleanedText != nextText { displayedCleanedText = nextText }
        displayedUTF8Offset = utf8.distance(from: utf8.startIndex, to: nextEndIdx)
        let nextCount = displayedCharCount + step
        let clampedCount = min(nextCount, cleanedTargetText.count)
        if displayedCharCount != clampedCount { displayedCharCount = clampedCount }
        lastRevealCount = step
        lastRevealToken &+= 1
        if displayedUTF8Offset >= utf8.count || displayedCleanedText == cleanedTargetText {
            displayedUTF8Offset = utf8.count
            lastPacingDate = nil
            pacingFractionalCarry = 0
        }
        syncNeedsPacingTick()
    }

    public func flushPacingImmediately() {
        snapDisplayedToTarget()
    }

    private func snapDisplayedToTarget() {
        let prevCount = displayedCharCount
        if displayedCleanedText != cleanedTargetText { displayedCleanedText = cleanedTargetText }
        displayedUTF8Offset = cleanedTargetText.utf8.count
        isDisplayedPrefixSynced = true
        let nextCount = cleanedTargetText.count
        if displayedCharCount != nextCount { displayedCharCount = nextCount }
        lastRevealCount = max(0, displayedCharCount - prevCount)
        if lastRevealCount > 0 { lastRevealToken &+= 1 }
        lastPacingDate = nil
        pacingFractionalCarry = 0
        syncNeedsPacingTick()
    }

    private func reconcileDisplayedAfterTargetUpdate() {
        if cleanedTargetText.isEmpty {
            if !displayedCleanedText.isEmpty {
                displayedCleanedText = ""
                displayedCharCount = 0
                lastRevealCount = 0
            }
            displayedUTF8Offset = 0
            isDisplayedPrefixSynced = true
            return
        }
        // 首字立现：刚出现可见文字时立即释放前 2 字，保证首字 0ms 体感延迟
        if displayedCleanedText.isEmpty {
            let initialCount = min(2, cleanedTargetText.count)
            let endIdx = cleanedTargetText.index(cleanedTargetText.startIndex, offsetBy: initialCount)
            displayedCleanedText = String(cleanedTargetText[..<endIdx])
            displayedUTF8Offset = cleanedTargetText.utf8.distance(from: cleanedTargetText.utf8.startIndex, to: endIdx)
            isDisplayedPrefixSynced = true
            displayedCharCount = initialCount
            lastRevealCount = initialCount
            lastRevealToken &+= 1
            lastPacingDate = Date()
            return
        }
        // 仅在目标文本变化时校验一次前缀稳定性，后续 60fps 帧推进保持 O(1)
        if cleanedTargetText.utf8.count < displayedUTF8Offset || !cleanedTargetText.utf8.starts(with: displayedCleanedText.utf8) {
            isDisplayedPrefixSynced = false
            snapDisplayedToTarget()
        } else {
            isDisplayedPrefixSynced = true
        }
    }

    /// O(tail) 增量噪音清洗：已闭合的稳定前缀只清洗一次并冻结，仅对末尾活跃段执行正则/推理过滤
    private func updateCleanedTarget(allowPureEnglish: Bool) {
        if allowPureEnglish != lastAllowPureEnglish {
            stableRawPrefix = ""
            stableCleanedPrefix = ""
            lastAllowPureEnglish = allowPureEnglish
        }

        if !stableRawPrefix.isEmpty,
           text.utf8.starts(with: stableRawPrefix.utf8) {
            let splitIdx = text.utf8.index(text.utf8.startIndex, offsetBy: stableRawPrefix.utf8.count)
            let remaining = String(text[splitIdx...])
            if let (addedStable, newTail) = LunaStreamPacerPolicy.safeStableCleaningSplit(remaining) {
                let addedClean = LunaWorkNoiseFilter.cleanAssistantDisplayText(
                    addedStable,
                    isStreaming: false,
                    allowPureEnglish: allowPureEnglish
                )
                if !addedClean.isEmpty {
                    stableRawPrefix += addedStable
                    stableCleanedPrefix = stableCleanedPrefix.isEmpty
                        ? addedClean
                        : "\(stableCleanedPrefix)\n\n\(addedClean)"
                    let tailClean = newTail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? ""
                        : LunaWorkNoiseFilter.cleanAssistantDisplayText(
                            newTail,
                            isStreaming: true,
                            allowPureEnglish: allowPureEnglish
                        )
                    cleanedTargetText = tailClean.isEmpty
                        ? stableCleanedPrefix
                        : "\(stableCleanedPrefix)\n\n\(tailClean)"
                    return
                }
            }
            let tailAllowEnglish = allowPureEnglish || !stableCleanedPrefix.isEmpty
            let tailClean = remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : LunaWorkNoiseFilter.cleanAssistantDisplayText(
                    remaining,
                    isStreaming: true,
                    allowPureEnglish: tailAllowEnglish
                )
            cleanedTargetText = tailClean.isEmpty
                ? stableCleanedPrefix
                : "\(stableCleanedPrefix)\n\n\(tailClean)"
            return
        }

        // 首段尚未建立稳定前缀时，尝试一次性切分并锁定稳定前缀
        if let (prefix, tail) = LunaStreamPacerPolicy.safeStableCleaningSplit(text) {
            let prefixClean = LunaWorkNoiseFilter.cleanAssistantDisplayText(
                prefix,
                isStreaming: false,
                allowPureEnglish: allowPureEnglish
            )
            if !prefixClean.isEmpty {
                stableRawPrefix = prefix
                stableCleanedPrefix = prefixClean
                let tailClean = tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? ""
                    : LunaWorkNoiseFilter.cleanAssistantDisplayText(
                        tail,
                        isStreaming: true,
                        allowPureEnglish: allowPureEnglish
                    )
                cleanedTargetText = tailClean.isEmpty
                    ? stableCleanedPrefix
                    : "\(stableCleanedPrefix)\n\n\(tailClean)"
                return
            }
        }

        cleanedTargetText = LunaWorkNoiseFilter.cleanAssistantDisplayText(
            text,
            isStreaming: true,
            allowPureEnglish: allowPureEnglish
        )
    }

    public func sealAsMessage() -> LunaMausMessage? {
        guard isActive else { return nil }
        let snapText = text
        let snapId = id
        let snapAt = atMs
        let snapTurn = turnId
        reset()
        guard !snapText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return LunaMausMessage(
            id: snapId,
            at: snapAt,
            role: "assistant",
            kind: "text",
            text: snapText,
            turnId: snapTurn,
            turnTerminal: true,
            turnSucceeded: nil,
            digest: nil
        )
    }

    public func reset() {
        id = ""
        text = ""
        cleanedTargetText = ""
        if !displayedCleanedText.isEmpty { displayedCleanedText = "" }
        if displayedCharCount != 0 { displayedCharCount = 0 }
        lastRevealCount = 0
        lastRevealToken = 0
        turnId = nil
        atMs = 0
        lastUpdatedAtMs = 0
        if isActive { isActive = false }
        if hasVisibleStreamingText { hasVisibleStreamingText = false }
        if needsPacingTick { needsPacingTick = false }
        needsParagraphBreak = false
        stableRawPrefix = ""
        stableCleanedPrefix = ""
        displayedUTF8Offset = 0
        isDisplayedPrefixSynced = true
        lastPacingDate = nil
        pacingFractionalCarry = 0
    }
}

public struct LunaChatLayoutSnapshot {
    public let displayedMessages: [LunaMausMessage]
    public let earlierHiddenCount: Int
    public let displayRows: [LunaInlineWidgetRow]
    public let allowEnglishByMessageId: [String: Bool]
    public let lastUserWasPureEnglish: Bool
    public let latestAssistantId: String?
}

struct LunaPrecomputedThreadFilterResult: Sendable {
    let visibleWork: [LunaMausMessage]
    let chatDisplay: [LunaMausMessage]
    let hiddenProcess: [LunaMausMessage]
    let latestHiddenSummary: String?

    static func build(from messages: [LunaMausMessage]) -> LunaPrecomputedThreadFilterResult {
        let filtered = LunaWorkNoiseFilter.filterWorkMessages(messages)
        let visibleWork: [LunaMausMessage] = (filtered.isEmpty && !messages.isEmpty)
            ? { let fb = messages.filter(\.hasVisibleContent); return fb.isEmpty ? messages : fb }()
            : filtered
        let split = LunaWorkNoiseFilter.filterChatDisplayMessages(messages)
        let latestHiddenSummary = LunaWorkNoiseFilter.latestProcessSummary(from: split.hiddenProcess)
        return LunaPrecomputedThreadFilterResult(
            visibleWork: visibleWork,
            chatDisplay: split.visible,
            hiddenProcess: split.hiddenProcess,
            latestHiddenSummary: latestHiddenSummary
        )
    }
}

// MARK: - 单线程隔离状态（每个 threadId 独立 @Observable）

@MainActor
@Observable
public final class LunaMausThreadState {
    public let threadId: String
    public let activeStreamBubble = LunaActiveStreamBubbleState()
    public var messages: [LunaMausMessage] = []
    public var boardSummary: LunaMausBoardSummary? = nil
    public var job: LunaMausJobSnapshot? = nil
    public var isLoading = false
    public var isSending = false
    public var outboundStatesByMessageId: [String: LunaOutboundDeliveryState] = [:]
    public var hasMoreHistory = true
    public var isLoadingOlderHistory = false
    public var hasLoadedOlderHistory = false
    public var nextBeforeId: String? = nil
    public var pendingUploadBatch: LunaPendingUploadBatch? = nil
    public var isCompactingContext = false
    public var autoCompactNotice: String? = nil
    public var autoCompactNoticeToken = 0
    public private(set) var visibleWorkMessages: [LunaMausMessage] = []
    public private(set) var chatDisplayMessages: [LunaMausMessage] = []
    public private(set) var hiddenProcessMessages: [LunaMausMessage] = []
    public private(set) var latestHiddenProcessSummary: String? = nil
    public var liveActivity: LunaLiveTurnActivity? = nil
    public var pendingImagePlaceholderAt: Date? = nil
    public var pendingWidgetPlaceholderAt: Date? = nil
    public var pendingMarkdownDocAt: Date? = nil
    public var pendingMarkdownDocName: String? = nil
    public private(set) var completedProcessByMessageId: [String: LunaCompletedProcessRecord] = [:]
    public private(set) var completedProcessByTurnId: [String: LunaCompletedProcessRecord] = [:]
    public var fallbackConfirmLatch = LunaQuickConfirmFallbackLatch()
    @ObservationIgnored public var failedRetryPayload: (text: String, images: [LunaPendingChatImage], files: [LunaPendingChatFile])? = nil
    public private(set) var revision = 0
    @ObservationIgnored private var cachedLayoutRevision = -1
    @ObservationIgnored private var cachedLayoutWindowSize = -1
    @ObservationIgnored private var cachedLayoutSnapshot: LunaChatLayoutSnapshot? = nil

    public init(threadId: String) { self.threadId = threadId }

    public func setOutboundState(_ state: LunaOutboundDeliveryState?, for messageId: String) {
        if let state {
            if outboundStatesByMessageId[messageId] != state {
                outboundStatesByMessageId[messageId] = state
            }
        } else {
            outboundStatesByMessageId.removeValue(forKey: messageId)
        }
    }

    public func outboundState(for messageId: String) -> LunaOutboundDeliveryState? {
        outboundStatesByMessageId[messageId]
    }

    /// 按 (revision, windowSize) 缓存聊天派生布局与语言判定，避免 body 重绘重复扫描。
    public func resolvedChatLayoutSnapshot(windowSize: Int) -> LunaChatLayoutSnapshot {
        let rev = revision
        if cachedLayoutRevision == rev, cachedLayoutWindowSize == windowSize, let cached = cachedLayoutSnapshot {
            return cached
        }
        let all = chatDisplayMessages
        let displayed = all.count > windowSize ? Array(all.suffix(windowSize)) : all
        let earlier = max(0, all.count - displayed.count)
        let rows = LunaInlineWidgetLayout.arrange(displayed)
        var englishMap: [String: Bool] = [:]
        englishMap.reserveCapacity(displayed.count)
        var curPureEnglish = false
        for msg in displayed {
            if msg.isUser {
                let c = LunaWorkNoiseFilter.scriptCounts(msg.displayText)
                curPureEnglish = c.asciiLetters > 0 && c.cjk == 0
            } else {
                englishMap[msg.id] = curPureEnglish
            }
        }
        let lastUserPureEnglish: Bool = {
            guard let u = all.last(where: \.isUser) else { return false }
            let c = LunaWorkNoiseFilter.scriptCounts(u.displayText)
            return c.asciiLetters > 0 && c.cjk == 0
        }()
        let latestAssistantId = displayed.last(where: { !$0.isUser && !$0.isWidget })?.id
        let snapshot = LunaChatLayoutSnapshot(
            displayedMessages: displayed,
            earlierHiddenCount: earlier,
            displayRows: rows,
            allowEnglishByMessageId: englishMap,
            lastUserWasPureEnglish: lastUserPureEnglish,
            latestAssistantId: latestAssistantId
        )
        cachedLayoutRevision = rev
        cachedLayoutWindowSize = windowSize
        cachedLayoutSnapshot = snapshot
        return snapshot
    }
    func postAutoCompactNotice(_ text: String) { autoCompactNotice = text; autoCompactNoticeToken &+= 1 }

    public var isExpectingImagePreview: Bool {
        guard let at = pendingImagePlaceholderAt else { return false }
        return Date().timeIntervalSince(at) < 18.0
    }

    public var isExpectingWidgetCard: Bool {
        guard let at = pendingWidgetPlaceholderAt else { return false }
        return Date().timeIntervalSince(at) < 18.0
    }

    public var pendingMarkdownDocTitle: String? {
        guard let at = pendingMarkdownDocAt, Date().timeIntervalSince(at) < 18.0 else { return nil }
        let name = (pendingMarkdownDocName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "方案文档" : name
    }

    func markExpectingImagePreview() {
        pendingImagePlaceholderAt = Date()
    }

    func markExpectingWidgetCard() {
        pendingWidgetPlaceholderAt = Date()
    }

    func markExpectingMarkdownDoc(name: String? = nil) {
        pendingMarkdownDocAt = Date()
        if let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
            pendingMarkdownDocName = clean
        }
    }

    func clearPendingPlaceholders() {
        pendingImagePlaceholderAt = nil
        pendingWidgetPlaceholderAt = nil
        pendingMarkdownDocAt = nil
        pendingMarkdownDocName = nil
    }

    func setMessages(_ next: [LunaMausMessage], precomputed: LunaPrecomputedThreadFilterResult? = nil) {
        guard messages != next else { return }
        messages = next
        let resolved = precomputed ?? LunaPrecomputedThreadFilterResult.build(from: next)
        visibleWorkMessages = resolved.visibleWork
        chatDisplayMessages = resolved.chatDisplay
        hiddenProcessMessages = resolved.hiddenProcess
        latestHiddenProcessSummary = resolved.latestHiddenSummary
        let splitVisible = resolved.chatDisplay
        if let imgAt = pendingImagePlaceholderAt {
            let threshold = imgAt.addingTimeInterval(-6.0)
            let arrived = splitVisible.contains { msg in
                !msg.isUser && !(msg.attachments ?? []).isEmpty && msg.createdDate >= threshold
            }
            if arrived || Date().timeIntervalSince(imgAt) >= 18.0 { pendingImagePlaceholderAt = nil }
        }
        if let wAt = pendingWidgetPlaceholderAt {
            let threshold = wAt.addingTimeInterval(-6.0)
            let arrived = splitVisible.contains { msg in
                msg.isWidget && msg.createdDate >= threshold
            }
            if arrived || Date().timeIntervalSince(wAt) >= 18.0 { pendingWidgetPlaceholderAt = nil }
        }
        if let mdAt = pendingMarkdownDocAt {
            let threshold = mdAt.addingTimeInterval(-6.0)
            let arrived = splitVisible.contains { msg in
                guard !msg.isUser, !msg.id.hasPrefix("stream-"), msg.createdDate >= threshold else { return false }
                let hasMdAtt = (msg.attachments ?? []).contains { $0.resolvedName.lowercased().hasSuffix(".md") }
                let hasMdText = (msg.text ?? "").lowercased().contains(".md")
                return hasMdAtt || hasMdText
            }
            if arrived || Date().timeIntervalSince(mdAt) >= 18.0 {
                pendingMarkdownDocAt = nil
                pendingMarkdownDocName = nil
            }
        }
        reconcileLiveActivityWithDisplayMessages(splitVisible)
        revision &+= 1
    }

    func setBoardSummary(_ next: LunaMausBoardSummary?) {
        guard boardSummary != next else { return }
        boardSummary = next
        if let steps = next?.toolSteps, !steps.isEmpty { syncToolStepsFromBoardSummary(steps) }
        revision &+= 1
    }

    func setJob(_ next: LunaMausJobSnapshot?, fetchedAt: Date = Date()) {
        if job == next { if let next, !next.isActive, liveActivity != nil { reconcileLiveActivityWithJob(next, fetchedAt: fetchedAt) }; return }
        job = next
        if let next { reconcileLiveActivityWithJob(next, fetchedAt: fetchedAt) }
        revision &+= 1
    }

    func beginLiveSend(statusText: String = "收到，正在处理…", retryText: String, retryImages: [LunaPendingChatImage], retryFiles: [LunaPendingChatFile]) {
        fallbackConfirmLatch.clearLatchOnUserSend()
        failedRetryPayload = (retryText, retryImages, retryFiles)
        liveActivity = LunaLiveTurnActivity(startedAt: Date(), phase: .sending, currentStatusText: statusText, steps: [])
    }

    func syncFallbackConfirmLatch(_ next: LunaQuickConfirmFallbackLatch) {
        if fallbackConfirmLatch != next {
            fallbackConfirmLatch = next
        }
    }

    func dismissFallbackConfirm(messageId: String) {
        fallbackConfirmLatch.dismiss(messageId: messageId)
    }

    func markLiveProcessing(statusText: String? = nil) {
        var cur = liveActivity ?? LunaLiveTurnActivity(startedAt: Date(), phase: .processing, currentStatusText: statusText ?? "收到，正在处理…", steps: [])
        if case .failed = cur.phase { return }
        cur.phase = .processing
        if let s = statusText, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cur.currentStatusText = s }
        liveActivity = cur
    }

    func markLiveFailed(_ message: String) {
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = clean.isEmpty ? "发送未成功，请检查网络后重试。" : clean
        var next = liveActivity ?? LunaLiveTurnActivity(startedAt: Date(), phase: .failed(display), currentStatusText: "发送未成功", steps: [])
        next.phase = .failed(display); next.currentStatusText = "发送未成功"; liveActivity = next
    }

    func clearLiveActivity() { liveActivity = nil; failedRetryPayload = nil }

    func recordLiveStep(toolName: String?, summary: String? = nil, target: String? = nil, isDone: Bool = false, isFailed: Bool = false) {
        var cur = liveActivity ?? LunaLiveTurnActivity(startedAt: Date(), phase: .processing, currentStatusText: "收到，正在处理…", steps: [])
        if case .failed = cur.phase { return }
        cur.phase = .processing
        let t = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: toolName, summary: summary, target: target)
        let stepLine = LunaLiveActivityStep(title: t.title, detail: t.detail).displayLine
        if let idx = cur.steps.indices.last, cur.steps[idx].title == t.title, (!cur.steps[idx].isDone || isDone) {
            if let d = t.detail, !d.isEmpty { cur.steps[idx].detail = d }
            if isDone { cur.steps[idx].isDone = true; cur.steps[idx].isFailed = isFailed }
        } else {
            if !isDone { for i in cur.steps.indices where !cur.steps[i].isDone { cur.steps[i].isDone = true } }
            cur.steps.append(LunaLiveActivityStep(title: t.title, detail: t.detail, isDone: isDone, isFailed: isFailed, at: Date()))
            if cur.steps.count > 16 { cur.steps.removeFirst(cur.steps.count - 16) }
        }
        cur.currentStatusText = isDone ? (isFailed ? "\(stepLine) 遇到异常" : "正在整理结果…") : "正在\(stepLine)…"
        liveActivity = cur
    }

    func updateLiveStatusText(_ rawActivityOrStatus: String?) {
        let t = LunaFriendlyActionTranslator.translateActivity(rawActivityOrStatus)
        guard !t.isEmpty, t != "在线待命", var cur = liveActivity else { return }
        if case .failed = cur.phase { return }
        cur.phase = .processing; cur.currentStatusText = t; liveActivity = cur
    }

    private func syncToolStepsFromBoardSummary(_ toolSteps: [LunaMausToolStep]) {
        guard var cur = liveActivity, !cur.isFailed else { return }
        let cutoffMs = (cur.startedAt.timeIntervalSince1970 - 3.0) * 1000.0
        let relevant = toolSteps.filter { step in
            if let at = step.at, at > 0, at < cutoffMs { return false }
            let s = step.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let n = step.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !LunaWorkNoiseFilter.isInternalDispatchNoise(s.isEmpty ? n : s)
        }
        var changed = false
        for step in relevant.suffix(8) {
            let t = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: step.name, summary: step.summary)
            guard !cur.steps.contains(where: { $0.title == t.title && $0.detail == t.detail }) else { continue }
            for i in cur.steps.indices where !cur.steps[i].isDone { cur.steps[i].isDone = true }
            cur.steps.append(LunaLiveActivityStep(title: t.title, detail: t.detail, isDone: step.ok != nil, isFailed: step.ok == false, at: step.at.map { Date(timeIntervalSince1970: $0 / 1000.0) } ?? Date()))
            changed = true
        }
        if changed {
            if cur.steps.count > 16 { cur.steps.removeFirst(cur.steps.count - 16) }
            if let last = cur.steps.last { cur.currentStatusText = last.isDone ? "正在整理结果…" : "正在\(last.displayLine)…" }
            liveActivity = cur
        }
    }

    private func reconcileLiveActivityWithJob(_ job: LunaMausJobSnapshot, fetchedAt: Date = Date()) {
        guard let cur = liveActivity, !cur.isFailed else { return }
        if job.isActive { if let act = job.conversation?.activity, !act.isEmpty, act.lowercased() != "idle" { updateLiveStatusText(act) }; return }
        let persistedLast = chatDisplayMessages.last.flatMap { (!$0.isUser && !$0.id.hasPrefix("stream-")) ? $0 : nil }
        let action = LunaThreadBusyPolicy.reconcileLiveActivityOnIdleJob(liveActivityStartedAt: cur.startedAt, liveActivityIsProcessing: cur.phase == .processing, liveActivityIsFailed: cur.isFailed, isSending: isSending, hasActiveStreamBubble: activeStreamBubble.isActive, jobIsActive: job.isActive, jobFetchedAt: fetchedAt, latestPersistedAssistantMessageDate: persistedLast?.createdDate)
        if action == .finalizeWithLatestMessage, let persistedLast { finalizeLiveActivity(for: persistedLast) } else if action != .keep { clearLiveActivity() }
    }

    private func reconcileLiveActivityWithDisplayMessages(_ visible: [LunaMausMessage]) {
        guard let cur = liveActivity, !cur.isFailed, let last = visible.last, !last.isUser, last.createdDate.timeIntervalSince(cur.startedAt) >= -3.0 else { return }
        if !last.id.hasPrefix("stream-") || last.turnTerminal == true { finalizeLiveActivity(for: last) }
    }

    func finalizeLiveActivity(for message: LunaMausMessage) {
        guard let cur = liveActivity, !cur.isFailed else { return }
        let steps = cur.steps.map { var c = $0; c.isDone = true; return c }
        if !steps.isEmpty {
            let record = LunaCompletedProcessRecord(steps: steps, durationSeconds: max(1, Int(Date().timeIntervalSince(cur.startedAt).rounded())))
            completedProcessByMessageId[message.id] = record
            if let tid = message.turnId, !tid.isEmpty { completedProcessByTurnId[tid] = record }
        }
        liveActivity = nil; failedRetryPayload = nil
    }

    public func completedProcessRecord(for msg: LunaMausMessage, digestsByTurnId: [String: LunaMausDigest]) -> LunaCompletedProcessRecord? {
        guard !msg.isUser else { return nil }
        if let local = completedProcessByMessageId[msg.id], !local.steps.isEmpty { return local }
        if let tid = msg.turnId, let local = completedProcessByTurnId[tid], !local.steps.isEmpty { return local }
        if let tid = msg.turnId, let digest = digestsByTurnId[tid] {
            let r = LunaCompletedProcessRecord.fromDigest(digest)
            if !r.steps.isEmpty || !r.changedFiles.isEmpty { return r }
        }
        return nil
    }
}

// MARK: - OpenMausBot 原生会话引擎


/// 主对话、消息缓存、流式气泡、上传批次与上下文压缩独立小管家。
/// 独立 `@Observable` 隔离聊天状态，确保看板/设置页状态变动不牵连对话渲染。
@MainActor
@Observable
public final class LunaChatStore {
    public var digestsByTurnId: [String: LunaMausDigest] = [:]
    public internal(set) var pendingWidgetsVersion = 0
    public var contextAutoCompactMode: LunaContextAutoCompactMode = .eco
    public var isSyncingContextMode = false
    public var contextModeSyncedToGateway = false

    @ObservationIgnored var threadStates: [String: LunaMausThreadState] = [:]
    @ObservationIgnored var _messagesByThread: [String: [LunaMausMessage]] = [:]
    @ObservationIgnored var _precomputedFilterByThread: [String: LunaPrecomputedThreadFilterResult] = [:]
    @ObservationIgnored var pendingWidgetsByThread: [String: [LunaMausMessage]] = [:]
    @ObservationIgnored var _boardSummaryByThread: [String: LunaMausBoardSummary] = [:]
    @ObservationIgnored var _sessionLedgerByThread: [String: LunaBoardSessionLedger] = [:]
    @ObservationIgnored var _jobByThread: [String: LunaMausJobSnapshot] = [:]
    @ObservationIgnored var _loadingThreadIds: Set<String> = []
    @ObservationIgnored var _sendingThreadIds: Set<String> = []

    @ObservationIgnored var lastAutoCompactAttemptByThread: [String: (at: Date, msgCount: Int, tokens: Int)] = [:]
    @ObservationIgnored var manualCompactingThreads: Set<String> = []
    @ObservationIgnored var pendingMessageRefreshTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var inFlightMessageRefreshThreads: Set<String> = []
    @ObservationIgnored var followUpMessageRefreshBypassETag: [String: Bool] = [:]
    @ObservationIgnored var pendingMessageRefreshBypassETag: [String: Bool] = [:]
    @ObservationIgnored var pendingMessageRefreshExpectMedia: [String: Bool] = [:]
    @ObservationIgnored var pendingDeltaBuffer: [String: LunaPendingStreamDelta] = [:]
    @ObservationIgnored var deltaFlushTask: Task<Void, Never>?
    @ObservationIgnored var streamIdleSealTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var streamNeedsSeparatorThreads: Set<String> = []
    @ObservationIgnored var hydratedDiskThreadIds: Set<String> = []
    @ObservationIgnored var inflightDiskHydrationIds: Set<String> = []
    @ObservationIgnored var messageFetchGeneration: [String: Int] = [:]

    public init() {}
}
