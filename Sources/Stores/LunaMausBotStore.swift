import Foundation
import Observation
import SwiftUI

// MARK: - 全局连接健康状态 & 附件上传批次模型

public enum LunaConnectionHealth: Equatable {
    case green, yellow(reason: String, isSlow: Bool = false), red(reason: String)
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

// BEGIN_STREAM_PACER_CORE
/// 60/120Hz 自适应匀速吐字策略与安全增量清洗边界切分（纯函数，无 UI 依赖）
public enum LunaStreamPacerPolicy {
    /// 根据剩余积压字数与帧间隔计算本帧应释放的字符数（支持 60Hz / 120Hz ProMotion 无感自适应）
    public static func computeRevealStep(
        backlog: Int,
        dt: TimeInterval,
        fractionalCarry: inout Double,
        isFinishing: Bool = false
    ) -> Int {
        guard backlog > 0 else {
            fractionalCarry = 0
            return 0
        }
        if isFinishing {
            fractionalCarry = 0
            return backlog
        }
        let safeDt = min(max(dt, 1.0 / 120.0), 0.10)
        let frameScale = safeDt * 60.0
        let ratePer60HzFrame = max(1.5, Double(backlog) / 6.0)
        let budget = ratePer60HzFrame * frameScale + fractionalCarry
        let step = min(backlog, Int(floor(budget)))
        fractionalCarry = max(0, budget - Double(step))
        return step
    }

    private static let thinkingTags = ["think", "thinking", "thought", "reasoning", "analysis", "internal"]

    /// 判断文本前缀是否存在未闭合的思考标签（若存在则不可在当前位置冻结前缀）
    public static func hasUnclosedThinkingTag(_ text: String) -> Bool {
        guard text.contains("<") else { return false }
        let lower = text.lowercased()
        for tag in thinkingTags {
            let openToken = "<\(tag)>"
            let closeToken = "</\(tag)>"
            guard let lastOpen = lower.range(of: openToken, options: .backwards) else { continue }
            if let lastClose = lower.range(of: closeToken, options: .backwards),
               lastClose.lowerBound > lastOpen.lowerBound {
                continue
            }
            return true
        }
        return false
    }

    /// 在不在代码块内、且无未闭合思考标签的最后一个空行（\n\n）处切分稳定前缀与活跃尾部
    public static func safeStableCleaningSplit(_ text: String) -> (stablePrefix: String, tail: String)? {
        guard text.contains("\n\n") else { return nil }
        var inFence = false
        var fenceChar: Character = "`"
        var lastSafeSplit: String.Index? = nil
        var lineStart = text.startIndex

        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let ch = trimmed.first ?? "`"
                if !inFence { inFence = true; fenceChar = ch }
                else if ch == fenceChar { inFence = false }
            } else if !inFence, trimmed.isEmpty, lineEnd < text.endIndex {
                let nextStart = text.index(after: lineEnd)
                if nextStart < text.endIndex {
                    lastSafeSplit = nextStart
                }
            }
            if lineEnd == text.endIndex { break }
            lineStart = text.index(after: lineEnd)
        }

        guard let splitIdx = lastSafeSplit, splitIdx > text.startIndex, splitIdx < text.endIndex else { return nil }
        let prefix = String(text[..<splitIdx])
        guard !hasUnclosedThinkingTag(prefix) else { return nil }
        return (prefix, String(text[splitIdx...]))
    }
}
// END_STREAM_PACER_CORE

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
        }

        updateCleanedTarget(allowPureEnglish: allowPureEnglish)
        let nextVisible = !cleanedTargetText.isEmpty
        if self.hasVisibleStreamingText != nextVisible {
            self.hasVisibleStreamingText = nextVisible
        }
        reconcileDisplayedAfterTargetUpdate()
        syncNeedsPacingTick()
    }

    /// 60/120Hz 帧同步推进视觉吐字（由 TimelineView 在屏幕刷新时调用）
    public func advancePacing(at now: Date) {
        guard isActive, displayedCleanedText != cleanedTargetText else {
            lastPacingDate = nil
            pacingFractionalCarry = 0
            syncNeedsPacingTick()
            return
        }
        let dt = lastPacingDate.map { now.timeIntervalSince($0) } ?? (1.0 / 24.0)
        lastPacingDate = now

        guard cleanedTargetText.utf8.starts(with: displayedCleanedText.utf8) else {
            snapDisplayedToTarget()
            return
        }
        let startIdx = cleanedTargetText.utf8.index(
            cleanedTargetText.utf8.startIndex,
            offsetBy: displayedCleanedText.utf8.count
        )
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
        let nextCount = nextText.count
        if displayedCharCount != nextCount { displayedCharCount = nextCount }
        lastRevealCount = step
        lastRevealToken &+= 1
        if displayedCleanedText == cleanedTargetText {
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
            return
        }
        // 首字立现：刚出现可见文字时立即释放前 2 字，保证首字 0ms 体感延迟
        if displayedCleanedText.isEmpty {
            let initialCount = min(2, cleanedTargetText.count)
            let endIdx = cleanedTargetText.index(cleanedTargetText.startIndex, offsetBy: initialCount)
            displayedCleanedText = String(cleanedTargetText[..<endIdx])
            displayedCharCount = initialCount
            lastRevealCount = initialCount
            lastRevealToken &+= 1
            lastPacingDate = Date()
            return
        }
        // 若噪音清洗导致前缀变化或缩短，立即对齐目标避免越界
        if !cleanedTargetText.utf8.starts(with: displayedCleanedText.utf8) {
            snapDisplayedToTarget()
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

    func setJob(_ next: LunaMausJobSnapshot?) {
        guard job != next else { return }
        job = next
        if let next { reconcileLiveActivityWithJob(next) }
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

    private func reconcileLiveActivityWithJob(_ job: LunaMausJobSnapshot) {
        guard let cur = liveActivity, !cur.isFailed else { return }
        if job.isActive {
            if let act = job.conversation?.activity, !act.isEmpty, act.lowercased() != "idle" { updateLiveStatusText(act) }
        } else if cur.phase == .processing, let last = chatDisplayMessages.last, !last.isUser, !last.id.hasPrefix("stream-"), last.createdDate.timeIntervalSince(cur.startedAt) >= -3.0 {
            finalizeLiveActivity(for: last)
        }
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

@MainActor
@Observable
public final class LunaMausBotStore {
    public static let shared = LunaMausBotStore()

    public var baseURL = ""
    public var bots: [LunaMausBot] = [] {
        didSet {
            guard bots != oldValue else { return }
            botsVersion &+= 1
            let n = subBots.filter(\.isWorking).count; if workingSubBotsCount != n { workingSubBotsCount = n }
            invalidateBoardCache(); reconcileTrackedTasksAndNotify()
        }
    }
    public var instances: [LunaMausInstance] = []
    public var serverAPIConfig: LunaMausServerAPIConfig = .empty
    public var boardCards: [LunaMausBoardCard] = [] { didSet { if boardCards != oldValue { invalidateBoardCache() } } }
    public var threadColumns: [String: LunaMausThreadBoardState] = [:] { didSet { if threadColumns != oldValue { invalidateBoardCache() } } }
    public var hiddenBoardThreadIds: Set<String> = [] { didSet { if hiddenBoardThreadIds != oldValue { invalidateBoardCache() } } }
    public var locallyClosedThreadIds: Set<String> = []
    public var isLoadingBoard = false
    public var queuedTasks: [LunaTaskQueueItem] = []
    public var taskQueueSummary: LunaTaskQueueSummary? = nil
    public var taskQueueLocks: LunaTaskQueueLocks = .empty
    public var isLoadingTaskQueue = false
    public var mutatingQueueTaskIds: Set<String> = []
    @ObservationIgnored var taskQueueUnsupportedBaseURL: String? = nil
    public var resumingCollabGroupIds: Set<String> = []
    public var isResumingInterruptedTasks = false
    public var lastCollabResumeNotice: String? = nil
    public var digestsByTurnId: [String: LunaMausDigest] = [:]
    public var isLoadingBots = false; public var isConnected = false; public var isSSEConnected = false; public var isReconnecting = false
    public var lastLatencyMs: Int? = nil; public var consecutiveFailures = 0; public var lastError: String?; public var lastSyncAt: Date?
    public internal(set) var routeEpoch: UInt64 = 0
    public internal(set) var isAuthExpiredError = false
    public internal(set) var isServerBusy = false
    public internal(set) var hasEverConnectedInSession = false
    public internal(set) var isDisconnectGraceExpired = false
    public internal(set) var disconnectGraceStartedAt: Date? = nil
    public private(set) var workingSubBotsCount = 0; public private(set) var botsVersion = 0; public private(set) var boardVersion = 0
    public private(set) var pendingWidgetsVersion = 0
    public internal(set) var catalogRevision = 0

    public var contextAutoCompactMode: LunaContextAutoCompactMode = .eco
    public var isSyncingContextMode = false; public var contextModeSyncedToGateway = false

    @ObservationIgnored var threadStates: [String: LunaMausThreadState] = [:]
    @ObservationIgnored var _messagesByThread: [String: [LunaMausMessage]] = [:]
    @ObservationIgnored var _precomputedFilterByThread: [String: LunaPrecomputedThreadFilterResult] = [:]
    @ObservationIgnored var pendingWidgetsByThread: [String: [LunaMausMessage]] = [:]
    @ObservationIgnored var _boardSummaryByThread: [String: LunaMausBoardSummary] = [:]
    @ObservationIgnored var _jobByThread: [String: LunaMausJobSnapshot] = [:]
    @ObservationIgnored var _loadingThreadIds: Set<String> = []; @ObservationIgnored var _sendingThreadIds: Set<String> = []
    @ObservationIgnored var cachedBoardVersion = -1
    @ObservationIgnored var cachedBoardItemsWithPrimary: [LunaMausUnifiedBoardItem] = []; @ObservationIgnored var cachedBoardItemsSubOnly: [LunaMausUnifiedBoardItem] = []

    @ObservationIgnored let defaults = UserDefaults.standard
    @ObservationIgnored let baseURLKey = "luna.mausbot.baseURL.v1"
    @ObservationIgnored let hiddenBoardThreadsKey = "luna.mausbot.hiddenBoardThreadIds.v1"
    @ObservationIgnored let locallyClosedThreadsKey = "luna.mausbot.locallyClosedThreadIds.v1"
    @ObservationIgnored let contextAutoCompactModeKey = "luna.contextAutoCompactMode.v1"
    @ObservationIgnored var lastAutoCompactAttemptByThread: [String: (at: Date, msgCount: Int, tokens: Int)] = [:]
    @ObservationIgnored var manualCompactingThreads: Set<String> = []
    @ObservationIgnored let localCache = ChatLocalCache.shared
    @ObservationIgnored var sseTask: Task<Void, Never>?; @ObservationIgnored var sseGeneration = 0
    @ObservationIgnored var sseBoundBaseURL: String = ""
    @ObservationIgnored var lastSSEEventId: String? = nil
    @ObservationIgnored var sseSleepTask: Task<Void, Never>? = nil
    @ObservationIgnored var lastFailureBucketAt: Date = .distantPast
    @ObservationIgnored var lastAutoRouteEvalTriggeredAt: Date = .distantPast
    @ObservationIgnored var disconnectGraceTimerTask: Task<Void, Never>? = nil
    @ObservationIgnored var serverBusyClearTask: Task<Void, Never>? = nil
    @ObservationIgnored var pendingMessageRefreshTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var inFlightMessageRefreshThreads: Set<String> = []
    @ObservationIgnored var followUpMessageRefreshBypassETag: [String: Bool] = [:]
    @ObservationIgnored var pendingMessageRefreshBypassETag: [String: Bool] = [:]
    @ObservationIgnored var pendingMessageRefreshExpectMedia: [String: Bool] = [:]
    @ObservationIgnored var lastSSEActivityAt: Date = .distantPast; @ObservationIgnored let sseStaleThresholdSeconds: TimeInterval = 35
    @ObservationIgnored var activeThreadIdForSSE: String?; @ObservationIgnored public internal(set) var lastActiveThreadId: String?
    @ObservationIgnored var lastBotsRefreshAt: Date = .distantPast
    @ObservationIgnored var pendingDeltaBuffer: [String: LunaPendingStreamDelta] = [:]; @ObservationIgnored var deltaFlushTask: Task<Void, Never>?
    @ObservationIgnored var streamIdleSealTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var streamNeedsSeparatorThreads: Set<String> = []
    @ObservationIgnored var hydratedDiskThreadIds: Set<String> = []; @ObservationIgnored var inflightDiskHydrationIds: Set<String> = []
    @ObservationIgnored var cachedMausBotToken = ""; @ObservationIgnored var messageFetchGeneration: [String: Int] = [:]

    struct TrackedActiveTask { let botId, botName, threadId, taskTitle: String; let isPrimary: Bool; let startedAt: Date; var didNotifyNeedsInput = false }
    @ObservationIgnored var trackedActiveTasks: [String: TrackedActiveTask] = [:]; @ObservationIgnored var hasPrimedTaskTracker = false

    public var messagesByThread: [String: [LunaMausMessage]] { _messagesByThread }
    public var boardSummaryByThread: [String: LunaMausBoardSummary] { _boardSummaryByThread }
    public var jobByThread: [String: LunaMausJobSnapshot] { _jobByThread }
    public var loadingThreadIds: Set<String> { _loadingThreadIds }
    public var sendingThreadIds: Set<String> { _sendingThreadIds }
    public func trackedTaskStartDate(for threadId: String) -> Date? { trackedActiveTasks[threadId]?.startedAt }
    func invalidateBoardCache() { boardVersion &+= 1 }

    public func threadState(for threadId: String) -> LunaMausThreadState {
        let key = threadId.isEmpty ? "_empty_" : threadId
        if let existing = threadStates[key] { return existing }
        let s = LunaMausThreadState(threadId: key)
        if let m = _messagesByThread[key] {
            let precomputed = _precomputedFilterByThread.removeValue(forKey: key)
            s.setMessages(m, precomputed: precomputed)
        }
        if let b = _boardSummaryByThread[key] { s.setBoardSummary(b) }
        if let j = _jobByThread[key] { s.setJob(j) }
        s.isLoading = _loadingThreadIds.contains(key); s.isSending = _sendingThreadIds.contains(key)
        threadStates[key] = s; return s
    }

    public func pendingWidgets(for threadId: String) -> [LunaMausMessage] {
        _ = pendingWidgetsVersion
        return pendingWidgetsByThread[threadId] ?? []
    }

    func resetAllThreadStates() {
        LunaSystemLiveActivityCoordinator.shared.endAllImmediately()
        LunaBoardDetailSnapshotCache.shared.purgeAll()
        for task in streamIdleSealTasks.values { task.cancel() }
        streamIdleSealTasks.removeAll()
        _messagesByThread.removeAll(); _precomputedFilterByThread.removeAll(); pendingWidgetsByThread.removeAll(); pendingWidgetsVersion &+= 1
        _boardSummaryByThread.removeAll(); _jobByThread.removeAll(); _loadingThreadIds.removeAll(); _sendingThreadIds.removeAll()
        for s in threadStates.values {
            s.activeStreamBubble.reset(); s.setMessages([]); s.setBoardSummary(nil); s.setJob(nil); s.clearLiveActivity(); s.isLoading = false; s.isSending = false
            s.hasMoreHistory = true
            s.isLoadingOlderHistory = false
            s.hasLoadedOlderHistory = false
            s.nextBeforeId = nil
        }
    }

    func setThreadMessages(_ msgs: [LunaMausMessage], for threadId: String, allowEmpty: Bool = false, precomputed: LunaPrecomputedThreadFilterResult? = nil) {
        if !allowEmpty, msgs.isEmpty, let existing = _messagesByThread[threadId], !existing.isEmpty { return }
        let oldPending = pendingWidgetsByThread[threadId] ?? []
        let newPending = LunaLatestRoundInteractionResolver.activePendingWidgets(in: msgs)
        let oldHasPending = !oldPending.isEmpty
        let newHasPending = !newPending.isEmpty
        if oldPending != newPending {
            if newPending.isEmpty { pendingWidgetsByThread.removeValue(forKey: threadId) } else { pendingWidgetsByThread[threadId] = newPending }
            pendingWidgetsVersion &+= 1
        }
        _messagesByThread[threadId] = msgs
        let prevLive = threadStates[threadId]?.liveActivity
        if let state = threadStates[threadId] {
            _precomputedFilterByThread.removeValue(forKey: threadId)
            state.setMessages(msgs, precomputed: precomputed)
            if prevLive != nil, state.liveActivity == nil {
                syncSystemLiveActivity(terminalThreadId: threadId, terminalPhase: .completed, terminalSummary: nil, terminalStartedAt: prevLive?.startedAt, terminalStepCount: prevLive?.steps.count ?? 0)
            }
        } else if let precomputed {
            _precomputedFilterByThread[threadId] = precomputed
        } else {
            _precomputedFilterByThread.removeValue(forKey: threadId)
        }
        if oldHasPending != newHasPending { invalidateBoardCache() }
        if oldPending != newPending || prevLive != nil {
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        }
    }
    func setThreadBoardSummary(_ summary: LunaMausBoardSummary, for threadId: String) {
        _boardSummaryByThread[threadId] = summary
        threadStates[threadId]?.setBoardSummary(summary)
        if threadStates[threadId]?.liveActivity != nil { syncSystemLiveActivity() }
    }
    func setThreadJob(_ job: LunaMausJobSnapshot, for threadId: String) {
        let prev = _jobByThread[threadId]
        let prevLive = threadStates[threadId]?.liveActivity
        let changed = (prev?.isActive == true) != job.isActive || (prev?.isAwaitingUserConfirmation == true) != job.isAwaitingUserConfirmation
        _jobByThread[threadId] = job; threadStates[threadId]?.setJob(job)
        if changed { invalidateBoardCache() }
        reconcileTrackedTasksAndNotify()
        if prevLive != nil, threadStates[threadId]?.liveActivity == nil {
            let st = (job.state ?? "").lowercased()
            let phase: LunaLiveActivityPhase = job.isAwaitingUserConfirmation ? .needsInput : ((st == "failed" || st == "error" || (job.counts?.failed ?? 0) > 0) ? .failed : ((st == "cancelled" || st == "canceled" || st == "stopped") ? .cancelled : .completed))
            if phase.isTerminal {
                syncSystemLiveActivity(terminalThreadId: threadId, terminalPhase: phase, terminalSummary: nil, terminalStartedAt: prevLive?.startedAt, terminalStepCount: prevLive?.steps.count ?? 0)
            } else {
                syncSystemLiveActivity()
            }
        } else if job.isActive || job.isAwaitingUserConfirmation {
            syncSystemLiveActivity()
        }
    }
    func setThreadLoading(_ loading: Bool, for threadId: String) {
        if loading { _loadingThreadIds.insert(threadId) } else { _loadingThreadIds.remove(threadId) }
        threadStates[threadId]?.isLoading = loading
    }
    func setThreadSending(_ sending: Bool, for threadId: String) {
        if sending { _sendingThreadIds.insert(threadId) } else { _sendingThreadIds.remove(threadId) }
        threadStates[threadId]?.isSending = sending
    }
    func refreshThreadAfterAction(_ threadId: String) async {
        async let b: Void = refreshBots(); async let m: Void = loadMessages(threadId: threadId, bypassCoalesce: true); async let j: Void = loadJob(threadId: threadId)
        _ = await (b, m, j)
    }

    /// EWMA 平滑更新延迟（新值权重 0.6，旧值权重 0.4），避免单次毛刺导致黄灯长期卡死
    public func recordObservedLatencyMs(_ newMs: Int) {
        let clamped = max(1, newMs)
        if let old = lastLatencyMs {
            lastLatencyMs = max(1, Int((0.6 * Double(clamped) + 0.4 * Double(old)).rounded()))
        } else {
            lastLatencyMs = clamped
        }
    }

    /// 开始 2.5 秒断连静默宽限期（未满 2.5s 时 UI 保持稳定，避免锁屏亮屏/切网瞬间闪黄闪红）
    func beginDisconnectGraceTimerIfNeeded() {
        guard disconnectGraceStartedAt == nil else { return }
        disconnectGraceStartedAt = Date()
        isDisconnectGraceExpired = false
        disconnectGraceTimerTask?.cancel()
        disconnectGraceTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard let self, !Task.isCancelled else { return }
            if !self.isSSEConnected || !self.isConnected {
                self.isDisconnectGraceExpired = true
            }
        }
    }

    /// 恢复健康连接时立刻终止宽限期计时器
    func clearDisconnectGraceTimer() {
        disconnectGraceTimerTask?.cancel()
        disconnectGraceTimerTask = nil
        disconnectGraceStartedAt = nil
        isDisconnectGraceExpired = false
    }

    /// 当前是否仍处于 2.5 秒静默宽限期内（未配置或 401/403 口令失效不走宽限期）
    public var isWithinDisconnectGracePeriod: Bool {
        guard isConfigured, !isAuthExpiredError else { return false }
        guard !isSSEConnected || !isConnected || isReconnecting else { return false }
        if isDisconnectGraceExpired { return false }
        if let started = disconnectGraceStartedAt {
            return Date().timeIntervalSince(started) < 2.5
        }
        return false
    }

    /// 当前 SSE 通道心跳是否活跃（用于区分「物理真断网」与「电脑主进程繁忙」）
    public var isSSEHeartbeatAlive: Bool {
        isSSEConnected && Date().timeIntervalSince(lastSSEActivityAt) <= sseStaleThresholdSeconds
    }

    func markServerBusyTemporarily() {
        isServerBusy = true
        serverBusyClearTask?.cancel()
        serverBusyClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !Task.isCancelled else { return }
            self.isServerBusy = false
        }
    }

    func clearServerBusyState() {
        serverBusyClearTask?.cancel()
        serverBusyClearTask = nil
        isServerBusy = false
    }

    /// 校验代次后记录成功响应；若属于旧路由代次则直接丢弃并返回 false
    @discardableResult
    func recordTransportSuccess(reqEpoch: UInt64, latencyMs: Int? = nil) -> Bool {
        guard reqEpoch == routeEpoch else { return false }
        consecutiveFailures = 0
        isConnected = true
        isAuthExpiredError = false
        clearServerBusyState()
        hasEverConnectedInSession = true
        lastError = nil
        lastSyncAt = Date()
        clearDisconnectGraceTimer()
        if let ms = latencyMs {
            recordObservedLatencyMs(ms)
        }
        return true
    }

    /// 校验代次后记录传输失败：
    /// 1) 旧路由代次的超时/取消包直接丢弃，绝不污染当前健康通道；
    /// 2) 当 SSE 心跳仍活跃且仅为单次业务请求超时/繁忙时，判定为「电脑正在忙」，绝不标红断连、不触发切道拆连接；
    /// 3) 1.5s 窗口内并发多路失败只计 1 次失败轮次；
    /// 4) 连续失败 >= 2 且满足 10s 冷却时触发路由重评（彻底修复 == 2 锁死自愈）。
    @discardableResult
    func recordTransportFailure(
        reqEpoch: UInt64,
        httpStatusCode: Int? = nil,
        isTimeout: Bool = false,
        isSSETransport: Bool = false,
        routerReason: String,
        now: Date = Date()
    ) -> Bool {
        guard reqEpoch == routeEpoch else { return false }
        if let code = httpStatusCode, code == 401 || code == 403 {
            isAuthExpiredError = true
            clearServerBusyState()
            isConnected = false
            isReconnecting = false
            clearDisconnectGraceTimer()
            isDisconnectGraceExpired = true
            return true
        }
        let isBusyStatus = httpStatusCode.map { $0 == 429 || (500...599).contains($0) } ?? false
        if !isSSETransport && isSSEHeartbeatAlive && (isTimeout || isBusyStatus) {
            // 物理链路与 SSE 心跳均畅通，仅电脑主进程繁忙：温和提示，绝不标红断连、不拆连接、不切道
            markServerBusyTemporarily()
            return true
        }
        if consecutiveFailures == 0 || now.timeIntervalSince(lastFailureBucketAt) >= 1.5 {
            lastFailureBucketAt = now
            consecutiveFailures += 1
        }
        beginDisconnectGraceTimerIfNeeded()
        if Self.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: consecutiveFailures, httpStatusCode: httpStatusCode) {
            isConnected = false
            isReconnecting = false
        } else {
            isReconnecting = true
        }
        if consecutiveFailures >= 2 && now.timeIntervalSince(lastAutoRouteEvalTriggeredAt) >= 10.0 {
            lastAutoRouteEvalTriggeredAt = now
            let normalizedReason = routerReason.contains("error") ? routerReason : "\(routerReason)-error"
            Task { await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: normalizedReason) }
        }
        return true
    }

    public func resetLastSSEEventIdForServerChange() {
        lastSSEEventId = nil
    }

    func cancelAllCoalescedMessageRefreshes() {
        for task in pendingMessageRefreshTasks.values { task.cancel() }
        pendingMessageRefreshTasks.removeAll()
        inFlightMessageRefreshThreads.removeAll()
        followUpMessageRefreshBypassETag.removeAll()
        pendingMessageRefreshBypassETag.removeAll()
        pendingMessageRefreshExpectMedia.removeAll()
    }

    public var connectionHealth: LunaConnectionHealth {
        guard isConfigured else { return .red(reason: "还没连上电脑，扫码即可开始使用") }
        if isAuthExpiredError {
            return .red(reason: "连接口令已失效，扫一下电脑新二维码即可恢复")
        }
        let router = LunaEndpointRouter.shared
        if !router.hasNetworkPath {
            if router.isNoNetworkGraceExpired {
                return .red(reason: "手机现在没有连上网，连上网后会自动恢复")
            }
            return .green
        }
        if isSSEConnected {
            if isServerBusy { return .yellow(reason: "电脑正在忙，稍候自动刷新", isSlow: true) }
            if let ms = lastLatencyMs, ms >= 4000 { return .yellow(reason: "当前网络有点慢，正在尽量加快响应", isSlow: true) }
            return .green
        }
        // 2.5 秒静默宽限期内保持绿灯，彻底消除亮屏/切网瞬间的误报闪烁
        if isWithinDisconnectGracePeriod {
            return .green
        }
        if isReconnecting || router.isActivelyRecoveringRoute || (sseTask != nil && consecutiveFailures < 2) {
            return .yellow(reason: "正在重新连接电脑，稍等片刻…", isSlow: false)
        }
        return isConnected
            ? .yellow(reason: "正在恢复实时同步…", isSlow: false)
            : .red(reason: "暂时联系不上你的电脑，点击即可重试")
    }

    func reconcileTrackedTasksAndNotify() {
        guard !bots.isEmpty else { return }
        let now = Date(); var running: [String: TrackedActiveTask] = [:]
        func make(_ bot: LunaMausBot, _ name: String, _ tid: String, _ raw: String?, _ primary: Bool, _ fb: String) -> TrackedActiveTask {
            let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let prev = trackedActiveTasks[tid]
            return TrackedActiveTask(botId: bot.id, botName: name, threadId: tid, taskTitle: (!t.isEmpty && t.lowercased() != "new thread" && t != "新对话") ? t : fb, isPrimary: primary, startedAt: prev?.startedAt ?? now, didNotifyNeedsInput: prev?.didNotifyNeedsInput ?? false)
        }
        for bot in bots {
            let isP = isPrimaryBot(bot), name = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
            for task in bot.sortedTasks where !task.threadId.isEmpty && running[task.threadId] == nil && (_jobByThread[task.threadId]?.isActive == true || task.isTaskWorking) {
                running[task.threadId] = make(bot, name, task.threadId, task.title, isP, isP ? "\(name) · 主会话" : "\(name) 后台任务")
            }
            let wTid = isP ? bot.activeThreadId : (resolvedWorkingThreadId(for: bot) ?? bot.activeThreadId)
            let wTask = bot.sortedTasks.first(where: { $0.threadId == wTid })
            if bot.isWorking
                && !hasExplicitActiveTask(for: bot)
                && wTask?.hasExplicitServerStatus != true
                && threadColumns[wTid]?.resolvedColumn != .done
                && !wTid.isEmpty
                && running[wTid] == nil {
                running[wTid] = make(bot, name, wTid, wTask?.title, isP, isP ? "\(name) · 主会话" : "\(name) 后台任务")
            }
        }
        if !hasPrimedTaskTracker {
            hasPrimedTaskTracker = true; trackedActiveTasks = running
            if !running.isEmpty { LunaNotificationManager.shared.requestAuthorizationIfNeeded() }
            syncSystemLiveActivity()
            return
        }
        if running.keys.contains(where: { trackedActiveTasks[$0] == nil }) { LunaNotificationManager.shared.requestAuthorizationIfNeeded() }

        for (tid, var active) in running {
            guard let job = _jobByThread[tid] else { continue }
            if job.isAwaitingUserConfirmation && !active.didNotifyNeedsInput {
                active.didNotifyNeedsInput = true; running[tid] = active
                LunaNotificationManager.shared.notifyTaskTransition(dedupKey: "\(tid):needsInput:\(Int(active.startedAt.timeIntervalSince1970))", botId: active.botId, botName: active.botName, threadId: tid, taskTitle: active.taskTitle, outcome: .needsInput, isPrimary: active.isPrimary, summary: job.reason)
            }
        }
        var lastTerminal: (prev: TrackedActiveTask, phase: LunaLiveActivityPhase, summary: String?, steps: Int)? = nil
        for (tid, prev) in trackedActiveTasks where running[tid] == nil {
            let job = _jobByThread[tid], st = (job?.state ?? "").lowercased()
            let needs = job?.isAwaitingUserConfirmation == true
            let failed = st == "failed" || st == "error" || (job?.counts?.failed ?? 0) > 0
            let cancelled = st == "cancelled" || st == "canceled" || st == "stopped" || st == "aborted"
            let outcome: LunaTaskCompletionOutcome = needs ? .needsInput : (failed ? .failed : .completed)
            let summary = (job?.reason?.isEmpty == false ? job?.reason : nil) ?? (_messagesByThread[tid] ?? []).last(where: { !$0.isUser && !$0.displayText.isEmpty }).flatMap {
                LunaWorkNoiseFilter.stripEmbeddedThinkingBlocks($0.displayText).components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
            LunaNotificationManager.shared.notifyTaskTransition(dedupKey: "\(tid):\(outcome.rawValue):\(Int(prev.startedAt.timeIntervalSince1970))", botId: prev.botId, botName: prev.botName, threadId: tid, taskTitle: prev.taskTitle, outcome: outcome, isPrimary: prev.isPrimary, summary: summary)
            let livePhase: LunaLiveActivityPhase = needs ? .needsInput : (failed ? .failed : (cancelled ? .cancelled : .completed))
            lastTerminal = (prev, livePhase, livePhase.isTerminal ? nil : job?.reason, threadStates[tid]?.liveActivity?.steps.count ?? 0)
        }
        trackedActiveTasks = running
        if running.isEmpty {
            LunaEndpointRouter.shared.flushDeferredRouteEvaluationIfIdle()
        }
        LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        if let term = lastTerminal, running.isEmpty {
            if term.phase.isTerminal {
                let snap = LunaLiveActivityDecisionEngine.buildTerminalSnapshot(
                    botId: term.prev.botId,
                    botName: term.prev.botName,
                    threadId: term.prev.threadId,
                    taskTitle: term.prev.taskTitle,
                    isPrimary: term.prev.isPrimary,
                    phase: term.phase,
                    summary: term.summary,
                    stepCount: term.steps,
                    startedAt: term.prev.startedAt
                )
                LunaSystemLiveActivityCoordinator.shared.finish(with: snap)
            } else {
                let candidate = LunaLiveActivityCandidate(
                    botId: term.prev.botId,
                    botName: term.prev.botName,
                    threadId: term.prev.threadId,
                    taskTitle: term.prev.taskTitle,
                    isPrimary: term.prev.isPrimary,
                    isCurrentFocusedThread: term.prev.threadId == activeThreadIdForSSE,
                    phase: .needsInput,
                    statusText: LunaFriendlyActionTranslator.sanitizeProcessText(term.summary, fallback: "等你拍板确认，轻点直达") ?? "等你拍板确认，轻点直达",
                    stepCount: term.steps,
                    startedAt: term.prev.startedAt
                )
                LunaSystemLiveActivityCoordinator.shared.syncActive(candidates: [candidate])
            }
        } else {
            syncSystemLiveActivity()
        }
    }

    /// 统一收口刷新系统级 iOS 灵动岛与锁屏实时活动（一件事只走一条线）
    func syncSystemLiveActivity(
        terminalThreadId: String? = nil,
        terminalPhase: LunaLiveActivityPhase? = nil,
        terminalSummary: String? = nil,
        terminalStartedAt: Date? = nil,
        terminalStepCount: Int = 0
    ) {
        var candidates: [LunaLiveActivityCandidate] = []
        var seenThreadIds: Set<String> = []

        func resolveBotInfo(for threadId: String) -> (botId: String, botName: String, taskTitle: String, isPrimary: Bool) {
            if let tracked = trackedActiveTasks[threadId] {
                return (tracked.botId, tracked.botName, tracked.taskTitle, tracked.isPrimary)
            }
            if let bot = bots.first(where: { $0.activeThreadId == threadId || ($0.tasks?.contains(where: { $0.threadId == threadId }) ?? false) }) {
                let isP = isPrimaryBot(bot)
                let cleanName = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = cleanName.isEmpty ? "Luna 助手" : cleanName
                let rawTitle = bot.tasks?.first(where: { $0.threadId == threadId })?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = (!rawTitle.isEmpty && rawTitle.lowercased() != "new thread" && rawTitle != "新对话") ? rawTitle : (isP ? "\(name) · 主会话" : "\(name) 任务")
                return (bot.id, name, title, isP)
            }
            if let primary = primaryBot {
                let name = primary.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return (primary.id, name.isEmpty ? "Luna 助手" : name, "主会话", true)
            }
            return ("", "Luna 助手", "当前任务", true)
        }

        // 1. 收集服务端追踪到的全部进行中任务（含主助手与子助手）
        for (tid, tracked) in trackedActiveTasks {
            let st = threadStates[tid]
            let job = _jobByThread[tid]
            let awaiting = (job?.isAwaitingUserConfirmation == true) || !(pendingWidgetsByThread[tid] ?? []).isEmpty
            let stepCount = st?.liveActivity?.steps.count ?? 0
            let hasStream = st?.activeStreamBubble.hasVisibleStreamingText == true
            let rawStatus: String = {
                if awaiting {
                    return LunaFriendlyActionTranslator.sanitizeProcessText(job?.reason, fallback: "等你拍板确认，轻点直达") ?? "等你拍板确认，轻点直达"
                }
                if let liveText = st?.liveActivity?.currentStatusText, !liveText.isEmpty {
                    return liveText
                }
                if hasStream {
                    return "正在组织回复…"
                }
                if let act = job?.conversation?.activity, !act.isEmpty {
                    return LunaFriendlyActionTranslator.translateActivity(act)
                }
                return "正在处理中…"
            }()
            let phase = LunaLiveActivityDecisionEngine.inferActivePhase(
                isAwaitingUserConfirmation: awaiting,
                rawStatusText: rawStatus,
                stepCount: stepCount,
                hasVisibleStreamingText: hasStream
            )
            candidates.append(LunaLiveActivityCandidate(
                botId: tracked.botId,
                botName: tracked.botName,
                threadId: tid,
                taskTitle: tracked.taskTitle,
                isPrimary: tracked.isPrimary,
                isCurrentFocusedThread: tid == activeThreadIdForSSE,
                phase: phase,
                statusText: rawStatus,
                stepCount: stepCount,
                startedAt: st?.liveActivity?.startedAt ?? tracked.startedAt
            ))
            seenThreadIds.insert(tid)
        }

        // 2. 补充本地刚发起、服务端尚未回传的活跃线程（保证发出瞬间 0 延迟上岛）
        for (tid, st) in threadStates where !seenThreadIds.contains(tid) {
            guard let live = st.liveActivity, !live.isFailed else { continue }
            let info = resolveBotInfo(for: tid)
            let awaiting = (_jobByThread[tid]?.isAwaitingUserConfirmation == true) || !(pendingWidgetsByThread[tid] ?? []).isEmpty
            let hasStream = st.activeStreamBubble.hasVisibleStreamingText
            let rawStatus = awaiting
                ? (LunaFriendlyActionTranslator.sanitizeProcessText(_jobByThread[tid]?.reason, fallback: "等你拍板确认，轻点直达") ?? "等你拍板确认，轻点直达")
                : (hasStream && live.steps.isEmpty ? "正在组织回复…" : live.currentStatusText)
            let phase = LunaLiveActivityDecisionEngine.inferActivePhase(
                isAwaitingUserConfirmation: awaiting,
                rawStatusText: rawStatus,
                stepCount: live.steps.count,
                hasVisibleStreamingText: hasStream
            )
            candidates.append(LunaLiveActivityCandidate(
                botId: info.botId,
                botName: info.botName,
                threadId: tid,
                taskTitle: info.taskTitle,
                isPrimary: info.isPrimary,
                isCurrentFocusedThread: tid == activeThreadIdForSSE,
                phase: phase,
                statusText: rawStatus,
                stepCount: live.steps.count,
                startedAt: live.startedAt
            ))
            seenThreadIds.insert(tid)
        }

        if !candidates.isEmpty {
            LunaSystemLiveActivityCoordinator.shared.syncActive(candidates: candidates)
            return
        }

        if let tid = terminalThreadId, let phase = terminalPhase, phase.isTerminal {
            let info = resolveBotInfo(for: tid)
            let snap = LunaLiveActivityDecisionEngine.buildTerminalSnapshot(
                botId: info.botId,
                botName: info.botName,
                threadId: tid,
                taskTitle: info.taskTitle,
                isPrimary: info.isPrimary,
                phase: phase,
                summary: terminalSummary,
                stepCount: terminalStepCount,
                startedAt: terminalStartedAt ?? Date().addingTimeInterval(-1)
            )
            LunaSystemLiveActivityCoordinator.shared.finish(with: snap)
        }
    }

    @discardableResult func bumpMessageGeneration(for threadId: String) -> Int {
        let next = (messageFetchGeneration[threadId] ?? 0) + 1; messageFetchGeneration[threadId] = next; return next
    }

    private init() {
        if let s = defaults.stringArray(forKey: hiddenBoardThreadsKey) { hiddenBoardThreadIds = Set(s) }
        if let s = defaults.stringArray(forKey: locallyClosedThreadsKey) { locallyClosedThreadIds = Set(s) }
        if let raw = defaults.string(forKey: contextAutoCompactModeKey), let m = LunaContextAutoCompactMode(rawValue: raw) { contextAutoCompactMode = m }
        reloadConfigFromPersistence()
        Task { [weak self] in await self?.hydrateLocalCacheAsync() }
    }

    private func hydrateLocalCacheAsync() async {
        async let cachedBots = localCache.loadBotsAsync(); async let meta = localCache.loadMetaAsync()
        let (b, m) = await (cachedBots, meta)
        if bots.isEmpty && !b.isEmpty { bots = b }
        if lastActiveThreadId == nil, let tid = m?.lastActiveThreadId, !tid.isEmpty { lastActiveThreadId = tid }
        if let tid = [lastActiveThreadId, primaryBot?.activeThreadId].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
            await preloadThreadFromDiskAsync(threadId: tid)
        }
    }

    public func preloadThreadFromDiskIfNeeded(threadId: String) {
        guard !threadId.isEmpty, (_messagesByThread[threadId] ?? []).isEmpty, !hydratedDiskThreadIds.contains(threadId), inflightDiskHydrationIds.insert(threadId).inserted else { return }
        Task { [weak self] in await self?.preloadThreadFromDiskAsync(threadId: threadId) }
    }

    func preloadThreadFromDiskAsync(threadId: String) async {
        guard !threadId.isEmpty else { return }
        defer { inflightDiskHydrationIds.remove(threadId) }
        guard (_messagesByThread[threadId] ?? []).isEmpty, !hydratedDiskThreadIds.contains(threadId), let snap = await localCache.loadThreadAsync(threadId: threadId) else { return }
        let precomputed: LunaPrecomputedThreadFilterResult? = snap.messages.isEmpty ? nil : await Task.detached(priority: .userInitiated) {
            LunaPrecomputedThreadFilterResult.build(from: snap.messages)
        }.value
        if (_messagesByThread[threadId] ?? []).isEmpty && !snap.messages.isEmpty {
            hydratedDiskThreadIds.insert(threadId)
            setThreadMessages(snap.messages, for: threadId, precomputed: precomputed)
        }
        if !snap.digests.isEmpty {
            var merged = digestsByTurnId; var changed = false
            for (k, v) in snap.digests where merged[k] == nil { merged[k] = v; changed = true }
            if changed { digestsByTurnId = merged }
        }
        if _boardSummaryByThread[threadId] == nil, let s = snap.boardSummary { setThreadBoardSummary(s, for: threadId) }
    }

    public func hideBoardThread(_ threadId: String) { guard !threadId.isEmpty else { return }; hiddenBoardThreadIds.insert(threadId); defaults.set(Array(hiddenBoardThreadIds), forKey: hiddenBoardThreadsKey); LunaICloudSyncService.shared.markLocalSectionChanged("hiddenBoardThreads") }
    public func unhideBoardThread(_ threadId: String) { hiddenBoardThreadIds.remove(threadId); defaults.set(Array(hiddenBoardThreadIds), forKey: hiddenBoardThreadsKey); LunaICloudSyncService.shared.markLocalSectionChanged("hiddenBoardThreads") }
    public func applySyncedHiddenBoardThreadIds(_ ids: Set<String>) { guard hiddenBoardThreadIds != ids else { return }; hiddenBoardThreadIds = ids; defaults.set(Array(hiddenBoardThreadIds), forKey: hiddenBoardThreadsKey) }
    public func applySyncedContextAutoCompactMode(_ mode: LunaContextAutoCompactMode) { guard contextAutoCompactMode != mode else { return }; contextAutoCompactMode = mode; defaults.set(mode.rawValue, forKey: contextAutoCompactModeKey) }
    public func isThreadClosed(_ task: LunaMausTask) -> Bool { task.isArchivedOrClosed || locallyClosedThreadIds.contains(task.threadId) }
    func markThreadLocallyClosed(_ threadId: String) { guard !threadId.isEmpty, locallyClosedThreadIds.insert(threadId).inserted else { return }; defaults.set(Array(locallyClosedThreadIds), forKey: locallyClosedThreadsKey) }
    func unmarkThreadLocallyClosed(_ threadId: String) { guard !threadId.isEmpty, locallyClosedThreadIds.remove(threadId) != nil else { return }; defaults.set(Array(locallyClosedThreadIds), forKey: locallyClosedThreadsKey) }

    public var resolvedToken: String {
        if !cachedMausBotToken.isEmpty { return cachedMausBotToken }
        for cand in [LunaKeychain.loadMausBotToken(), AppConfigStore.shared.config.api.mausBotToken] {
            if let s = cand?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                cachedMausBotToken = s
                return s
            }
        }
        return ""
    }
    public var hasStoredToken: Bool { !resolvedToken.isEmpty }
    public var isConfigured: Bool {
        let cleanURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return false }
        return hasStoredToken || LunaAPIConfig.isLoopbackURL(cleanURL)
    }

    public func reloadConfigFromPersistence() {
        let envAPI = AppConfigStore.shared.config.api
        let stored = defaults.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let norm = LunaAPIConfig.migrateLegacyCloudServerURL(!envAPI.mausBotURL.isEmpty ? envAPI.mausBotURL : stored)
        if !norm.isEmpty && baseURL != norm { baseURL = norm }
        if !envAPI.mausBotToken.isEmpty {
            if cachedMausBotToken != envAPI.mausBotToken { cachedMausBotToken = envAPI.mausBotToken }
            if LunaKeychain.loadMausBotToken()?.isEmpty ?? true { LunaKeychain.saveMausBotToken(envAPI.mausBotToken) }
        } else if let kc = LunaKeychain.loadMausBotToken()?.trimmingCharacters(in: .whitespacesAndNewlines), !kc.isEmpty, cachedMausBotToken != kc { cachedMausBotToken = kc }
    }

    public func clearConfig() {
        routeEpoch &+= 1
        lastSSEEventId = nil
        clearDisconnectGraceTimer()
        cancelAllCoalescedMessageRefreshes()
        stopEventStream(); baseURL = ""; cachedMausBotToken = ""; hydratedDiskThreadIds.removeAll(); inflightDiskHydrationIds.removeAll()
        defaults.removeObject(forKey: baseURLKey); LunaKeychain.saveMausBotToken("")
        AppConfigStore.shared.config.api.mausBotURL = ""; AppConfigStore.shared.config.api.mausBotToken = ""
        _ = AppConfigStore.shared.save(message: "已清空 Luna Agent 连接配置")
        bots = []; resetAllThreadStates(); digestsByTurnId = [:]; isConnected = false; isAuthExpiredError = false; hasEverConnectedInSession = false; lastLatencyMs = nil; lastError = nil
        queuedTasks = []; taskQueueSummary = nil; taskQueueLocks = .empty; taskQueueUnsupportedBaseURL = nil; mutatingQueueTaskIds.removeAll()
        Task {
            await APIClient.shared.resetConnectionsForRouteSwitch()
            await APIClient.shared.clearAllETagCache()
        }
    }

    public func testConnection(baseURL rawURL: String, token rawToken: String) async -> (ok: Bool, message: String) {
        let root = APIClient.trimBaseURL(LunaAPIConfig.migrateLegacyCloudServerURL(rawURL))
        let tok = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !root.isEmpty, URL(string: root + "/api/bots?messages=0&compact=1") != nil else {
            return (false, "连接地址填写有误，请检查后重试。")
        }
        if tok.isEmpty && !LunaAPIConfig.isLoopbackURL(root) {
            return (false, "请填写连接口令，或直接扫描电脑上的二维码。")
        }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: root, token: tok, path: "/api/bots?messages=0&compact=1", timeout: 10, coalesce: false, useETagCache: false)
            let count = await Task.detached(priority: .userInitiated) { (try? APIClient.decoder.decode(MausBotsEnvelope.self, from: res.data))?.bots?.count }.value
            return (true, count.map { "直连成功，已同步 \($0) 位助手" } ?? "直连成功")
        } catch APIClient.ClientError.httpStatus(let code, _) {
            let mapped = LunaErrorCatalog.map(statusCode: code)
            return (false, "\(mapped.title)，\(mapped.detail)")
        } catch {
            let mapped = LunaErrorCatalog.map(error: error, hasOnlyLocalEndpoints: LunaAPIConfig.isLocalNetworkHost(URL(string: root)?.host ?? ""), isOnCellularOnly: LunaEndpointRouter.shared.isOnCellularOnly)
            return (false, "\(mapped.title)，\(mapped.detail)")
        }
    }

    public func applyConfig(baseURL rawURL: String, token rawToken: String?, triggerInitialSync: Bool = true) {
        let oldBaseURL = APIClient.trimBaseURL(self.baseURL)
        let cleanURL = APIClient.trimBaseURL(LunaAPIConfig.migrateLegacyCloudServerURL(rawURL))
        let baseURLChanged = !cleanURL.isEmpty && cleanURL != oldBaseURL
        if !cleanURL.isEmpty { baseURL = cleanURL; defaults.set(cleanURL, forKey: baseURLKey) }
        if let tok = rawToken?.trimmingCharacters(in: .whitespacesAndNewlines), !tok.isEmpty {
            cachedMausBotToken = tok
            LunaKeychain.saveMausBotToken(tok)
            isAuthExpiredError = false
        }
        lastError = nil
        if baseURLChanged {
            routeEpoch &+= 1
            consecutiveFailures = 0
            lastFailureBucketAt = .distantPast
            lastLatencyMs = nil
            isAuthExpiredError = false
            clearServerBusyState()
            cancelAllCoalescedMessageRefreshes()
            // 硬停旧 SSE，彻底杜绝 REST 走新路、SSE 挂旧路的脑裂与 50s 死连接假在线
            stopEventStream()
        }
        queuedTasks = []; taskQueueSummary = nil; taskQueueLocks = .empty; taskQueueUnsupportedBaseURL = nil; mutatingQueueTaskIds.removeAll()
        guard isConfigured else { return }
        if baseURLChanged {
            let switchEpoch = routeEpoch
            Task { @MainActor [weak self] in
                await APIClient.shared.resetConnectionsForRouteSwitch()
                guard let self, self.routeEpoch == switchEpoch, self.isConfigured else { return }
                // 立即重启新 SSE，绝不等待 REST 串行跑完
                self.startEventStreamIfNeeded(forceRestartIfStale: true)
                if triggerInitialSync {
                    async let b: Void = self.refreshBots()
                    async let i: Void = self.refreshInstances()
                    async let s: Void = self.refreshServerConfig()
                    _ = await (b, i, s)
                }
            }
        } else if triggerInitialSync {
            startEventStreamIfNeeded(forceRestartIfStale: false)
            Task { @MainActor [weak self] in
                guard let self else { return }
                async let b: Void = self.refreshBots()
                async let i: Void = self.refreshInstances()
                async let s: Void = self.refreshServerConfig()
                _ = await (b, i, s)
            }
        }
    }

    nonisolated static func extractServerError(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["error", "message", "detail"] {
                if let s = (obj[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : String(raw.prefix(160))
    }
}
