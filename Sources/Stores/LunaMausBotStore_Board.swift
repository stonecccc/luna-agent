import Foundation
import SwiftUI

// MARK: - 基于 OpenMausBot 的原生看板模型与操作

public enum LunaMausBoardColumn: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case todo = "todo"
    case inProgress = "in_progress"
    case inReview = "in_review"
    case done = "done"

    public var id: String { rawValue }
    public var label: String {
        switch self { case .todo: return "待办"; case .inProgress: return "进行中"; case .inReview: return "待确认"; case .done: return "已完成" }
    }
    public var systemImage: String {
        switch self { case .todo: return "circle"; case .inProgress: return "play.circle.fill"; case .inReview: return "exclamationmark.bubble.fill"; case .done: return "checkmark.circle.fill" }
    }
    public var tint: Color {
        switch self { case .todo: return .secondary; case .inProgress: return .blue; case .inReview: return .orange; case .done: return .green }
    }
}

public enum LunaMausBoardPriority: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case urgent = "urgent"
    case high = "high"
    case medium = "medium"
    case low = "low"

    public var id: String { rawValue }
    public var label: String {
        switch self { case .urgent: return "紧急"; case .high: return "高"; case .medium: return "中"; case .low: return "低" }
    }
    public var tint: Color {
        switch self { case .urgent: return .red; case .high: return .orange; case .medium: return .blue; case .low: return .secondary }
    }
}

public struct LunaMausBoardCard: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var description: String?
    public var column: String
    public var priority: String?
    public var botId: String?
    public var threadId: String?
    public var createdAt: Double?
    public var updatedAt: Double?
    public var delegatedByBotId: String?
    public var parentThreadId: String?
    public var planSteps: [String]?
    public var thinkingSummary: String?
    public var resultSummary: String?

    public var resolvedColumn: LunaMausBoardColumn { LunaMausBoardColumn(rawValue: column) ?? .todo }
    public var resolvedPriority: LunaMausBoardPriority { LunaMausBoardPriority(rawValue: priority ?? "medium") ?? .medium }
}

public struct LunaMausThreadBoardState: Codable, Hashable, Sendable {
    public var column: String
    public var priority: String?
    public var updatedAt: Double?

    public var resolvedColumn: LunaMausBoardColumn { LunaMausBoardColumn(rawValue: column) ?? .inProgress }
    public var resolvedPriority: LunaMausBoardPriority { LunaMausBoardPriority(rawValue: priority ?? "medium") ?? .medium }
}

private struct MausBoardEnvelope: Decodable, Sendable {
    let ok: Bool?
    let cards: [LunaMausBoardCard]?
    let threadColumns: [String: LunaMausThreadBoardState]?
}

public struct LunaMausUnifiedBoardItem: Identifiable, Hashable {
    public enum Source: Hashable {
        case customCard(LunaMausBoardCard)
        case botThread(bot: LunaMausBot, threadId: String, isMainThread: Bool)
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let column: LunaMausBoardColumn
    public let priority: LunaMausBoardPriority
    public let bot: LunaMausBot?
    public let threadId: String?
    public let isWorking: Bool
    public let needsAttention: Bool
    public let updatedAtMs: Double
    public let source: Source

    public var isCustomCard: Bool { if case .customCard = source { return true }; return false }
    public var customCardId: String? { if case .customCard(let card) = source { return card.id }; return nil }
}

// MARK: - 协同任务组聚合总卡模型（P0-1）与中断恢复状态（P0-2）

public struct LunaBoardCollabMemberStatus: Identifiable, Hashable {
    public let id: String
    public let item: LunaMausUnifiedBoardItem
    public let botName: String
    public let cleanTaskTitle: String
    public let state: LunaSessionActivityState
    public let isInterrupted: Bool
    public let interruptionReason: String?
    public let isStalled: Bool
    public let silentMinutes: Int
}

public struct LunaBoardCollabGroup: Identifiable, Hashable {
    public enum OverallTone: Hashable {
        case interrupted, attention, working, completed, idle

        public var label: String {
            switch self {
            case .interrupted: return "中断待续跑"
            case .attention: return "待你确认"
            case .working: return "并行推进中"
            case .completed: return "全部完成"
            case .idle: return "待推进"
            }
        }

        public var color: Color {
            switch self {
            case .interrupted: return LunaColors.danger
            case .attention: return LunaColors.warning
            case .working: return LunaColors.accent
            case .completed: return LunaColors.success
            case .idle: return LunaColors.secondaryText
            }
        }

        public var icon: String {
            switch self {
            case .interrupted: return "exclamationmark.triangle.fill"
            case .attention: return "exclamationmark.bubble.fill"
            case .working: return "person.2.wave.2.fill"
            case .completed: return "checkmark.seal.fill"
            case .idle: return "rectangle.3.group"
            }
        }
    }

    public let id: String
    public let title: String
    public let members: [LunaBoardCollabMemberStatus]
    public let completedCount: Int
    public let workingCount: Int
    public let attentionCount: Int
    public let interruptedCount: Int
    public let stalledCount: Int
    public let updatedAtMs: Double

    public var totalCount: Int { members.count }
    public var items: [LunaMausUnifiedBoardItem] { members.map(\.item) }
    public var interruptedItems: [LunaMausUnifiedBoardItem] { members.filter(\.isInterrupted).map(\.item) }
    public var distinctBotIds: Set<String> {
        Set(members.compactMap { $0.item.bot?.id }.filter { !$0.isEmpty })
    }
    public var isMultiBotCollab: Bool {
        distinctBotIds.count >= 2
    }
    public var distinctSpecialistCount: Int {
        if !distinctBotIds.isEmpty { return distinctBotIds.count }
        let names = Set(members.map(\.botName).filter { !$0.isEmpty })
        return max(names.count, 1)
    }

    public var overallTone: OverallTone {
        if interruptedCount > 0 { return .interrupted }
        if attentionCount > 0 { return .attention }
        if workingCount > 0 { return .working }
        if completedCount == totalCount && totalCount > 0 { return .completed }
        return .idle
    }

    /// 协同任务组在统一看板中的归属列（与单人任务卡共用「待办 / 进行中 / 待确认 / 已完成」）
    public var resolvedColumn: LunaMausBoardColumn {
        if workingCount > 0 { return .inProgress }
        if attentionCount > 0 || interruptedCount > 0 { return .inReview }
        if completedCount == totalCount && totalCount > 0 { return .done }
        if members.contains(where: { $0.item.column == .inReview }) { return .inReview }
        if members.contains(where: { $0.item.column == .inProgress }) { return .inProgress }
        if !members.isEmpty && members.allSatisfy({ $0.item.column == .done }) { return .done }
        return .todo
    }

    public var progressState: LunaSessionActivityState {
        switch overallTone {
        case .interrupted: return .stuck
        case .attention: return .blocked
        case .working: return .working
        case .completed: return .completed
        case .idle: return .idle
        }
    }

    public var progressRatio: Double {
        guard totalCount > 0 else { return 0 }
        if completedCount == totalCount { return 1.0 }
        let base = Double(completedCount) / Double(totalCount)
        let workingBoost = workingCount > 0 ? (0.35 * Double(workingCount) / Double(totalCount)) : 0
        return min(max(base + workingBoost, workingCount > 0 ? 0.14 : 0.04), 0.96)
    }

    public var progressPercent: Int { Int((progressRatio * 100.0).rounded()) }

    public var summaryLine: String {
        if interruptedCount > 0 {
            return "\(interruptedCount) 项任务意外中断 · 已完成 \(completedCount)/\(totalCount)，可一键续跑"
        }
        var parts: [String] = ["已完成 \(completedCount)/\(totalCount)"]
        if workingCount > 0 { parts.append("\(workingCount) 项推进中") }
        if attentionCount > 0 { parts.append("\(attentionCount) 项待确认") }
        if stalledCount > 0 { parts.append("\(stalledCount) 项超5分钟无更新") }
        return parts.joined(separator: " · ")
    }
}

public extension LunaMausBotStore {
    var visibleBots: [LunaMausBot] {
        LunaBotRemovalPolicy.visibleBots(from: bots)
    }

    var primaryBot: LunaMausBot? {
        visibleBots.first(where: { $0.chiefOfStaff == true })
            ?? visibleBots.first
            ?? bots.first(where: { $0.chiefOfStaff == true })
            ?? bots.first
    }

    var primaryBotName: String {
        let name = primaryBot?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "AI 助手" : name
    }

    func isPrimaryBot(_ bot: LunaMausBot?) -> Bool {
        guard let bot, let primary = primaryBot else { return false }
        return bot.id == primary.id
    }

    var subBots: [LunaMausBot] {
        let visible = visibleBots
        guard let primaryId = primaryBot?.id else { return visible }
        return visible.filter { $0.id != primaryId }
    }

    func hasExplicitActiveTask(for bot: LunaMausBot) -> Bool {
        (bot.tasks ?? []).contains { task in
            task.isTaskWorking || (jobByThread[task.threadId]?.isActive == true)
        }
    }

    func isThreadAwaitingUserConfirmation(_ task: LunaMausTask?, threadId: String, in bot: LunaMausBot?) -> Bool {
        if task?.isArchivedOrClosed == true || (!threadId.isEmpty && locallyClosedThreadIds.contains(threadId)) {
            return false
        }
        var serverClaimsAwaiting = (task?.isAwaitingUserConfirmation == true)
            || (!threadId.isEmpty && jobByThread[threadId]?.isAwaitingUserConfirmation == true)
        if !serverClaimsAwaiting, let bot, !threadId.isEmpty, threadId == bot.activeThreadId, task == nil {
            let act = (bot.activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if LunaMausTask.awaitingUserStates.contains(act) { serverClaimsAwaiting = true }
        }

        let msgs = threadId.isEmpty ? [] : (messagesByThread[threadId] ?? [])
        let summary = threadId.isEmpty ? nil : threadState(for: threadId).boardSummary
        let structuredPlan = summary?.plan ?? task?.plan ?? []
        let totalSteps: Int
        let doneSteps: Int
        if !structuredPlan.isEmpty {
            totalSteps = structuredPlan.count
            doneSteps = structuredPlan.filter(\.isDone).count
        } else {
            let rawSteps = summary?.planSteps ?? task?.planSteps ?? []
            totalSteps = rawSteps.count
            doneSteps = rawSteps.filter { raw in
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.hasPrefix("[x]") || t.hasPrefix("[X]") || t.hasPrefix("✓")
            }.count
        }
        let isDoneCol = !threadId.isEmpty && threadColumns[threadId]?.resolvedColumn == .done

        return LunaLatestRoundInteractionResolver.evaluate(
            messages: msgs,
            serverClaimsAwaitingUser: serverClaimsAwaiting,
            isArchivedOrClosed: false,
            isBusy: false,
            doneSteps: doneSteps,
            totalSteps: totalSteps,
            isDoneColumn: isDoneCol
        ).isAwaitingUserReply
    }

    func isTaskThreadWorking(_ task: LunaMausTask?, threadId: String, in bot: LunaMausBot?, fallbackActiveWorkTid: String? = nil) -> Bool {
        if isThreadAwaitingUserConfirmation(task, threadId: threadId, in: bot) { return false }
        if !threadId.isEmpty, jobByThread[threadId]?.isActive == true { return true }
        if task?.isTaskWorking == true { return true }
        // 若服务端已明确下发本线程级状态（如 busy == false / activity == "idle" / 已关闭），严禁回退到 bot.isWorking 覆盖为运行中
        if task?.hasExplicitServerStatus == true { return false }
        // 若本地看板该线程已落位为 .done 且无显式活跃任务，也不得被 bot.isWorking 兜底强行拉回 .inProgress
        if !threadId.isEmpty, threadColumns[threadId]?.resolvedColumn == .done { return false }
        // 仅当旧服务端未提供线程级 busy/activity/handoffState 且无任何线程显式活跃时，回退到 bot.isWorking + activeWorkTid
        if let bot, bot.isWorking, !hasExplicitActiveTask(for: bot) {
            let activeTid = fallbackActiveWorkTid ?? resolvedWorkingThreadId(for: bot)
            return !threadId.isEmpty && threadId == activeTid
        }
        return false
    }

    func resolvedWorkingThreadId(for bot: LunaMausBot) -> String? {
        let mainTid = bot.activeThreadId
        let nonMain = bot.sortedTasks.filter { $0.threadId != mainTid }
        if let active = nonMain.first(where: { jobByThread[$0.threadId]?.isActive == true || $0.isTaskWorking }) { return active.threadId }
        if let recent = nonMain.first(where: { !Self.isPlaceholderThreadTitle($0.title) || $0.parentThreadId != nil || $0.delegatedByBotId != nil || $0.assignmentId != nil }) { return recent.threadId }
        if !mainTid.isEmpty, !LunaWorkNoiseFilter.isEmptyGreetingOnlyThread(messages: messagesByThread[mainTid] ?? []) { return mainTid }
        return nonMain.first?.threadId
    }

    private func isEmptyMainThread(bot: LunaMausBot, threadId: String, title: String?) -> Bool {
        guard threadId == bot.activeThreadId, !isPrimaryBot(bot) else { return false }
        let msgs = messagesByThread[threadId] ?? []
        if LunaWorkNoiseFilter.isEmptyGreetingOnlyThread(messages: msgs) { return true }
        let hasSub = (bot.tasks ?? []).contains { $0.threadId != threadId && (!Self.isPlaceholderThreadTitle($0.title) || $0.parentThreadId != nil || $0.delegatedByBotId != nil) }
        return hasSub && Self.isPlaceholderThreadTitle(title) && msgs.isEmpty
    }

    private static func isPlaceholderThreadTitle(_ raw: String?) -> Bool {
        let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.isEmpty || t == "new thread" || t == "新对话" || t == "主对话" || t == "主会话" || t == "untitled"
            || t.hasSuffix("· 主对话") || t.hasSuffix("· 主会话") || t.hasSuffix("· 会话")
    }

    private var knownBotNameTokens: Set<String> {
        var set = Set<String>()
        for b in bots {
            let trimmed = b.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                set.insert(trimmed.lowercased())
                set.insert(trimmed.replacingOccurrences(of: " ", with: "").lowercased())
            }
        }
        return set
    }

    private func isBotNameOrUninformativeTitle(_ raw: String?, botNameTokens: Set<String>? = nil) -> Bool {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if Self.isPlaceholderThreadTitle(trimmed) { return true }
        if Self.isAbstractCollabTitle(trimmed) { return true }
        let tokens = botNameTokens ?? knownBotNameTokens
        var base = trimmed
        for suffix in [" · 主会话", "·主会话", " · 主对话", "·主对话", " · 会话", "·会话", " · 子任务", "·子任务", " · 任务", "·任务"] {
            if base.hasSuffix(suffix) {
                base = String(base.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let lower = base.lowercased()
        let compact = lower.replacingOccurrences(of: " ", with: "")
        if lower.count < 2 { return true }
        if tokens.contains(lower) || tokens.contains(compact) { return true }
        return false
    }

    private func extractReadableSnippet(from raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. 优先识别派单里的 user asked / 老板原指令 / Done when
        if let range = trimmed.range(of: "the user asked: \"") {
            let rest = trimmed[range.upperBound...]
            if let endQuote = rest.firstIndex(of: "\"") {
                let extracted = Self.sanitizeReadableTaskTitle(String(rest[..<endQuote]))
                if !isBotNameOrUninformativeTitle(extracted) {
                    return String(extracted.prefix(26))
                }
            }
        }
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for idx in lines.indices {
            let line = lines[idx]
            if line.hasPrefix("【老板") && idx + 1 < lines.count {
                let next = Self.sanitizeReadableTaskTitle(lines[idx + 1].trimmingCharacters(in: CharacterSet(charactersIn: "「」\"'")))
                if !isBotNameOrUninformativeTitle(next) {
                    return String(next.prefix(26))
                }
            }
        }

        for line in lines {
            if line.hasPrefix("[From ") || line.hasPrefix("Current time") || line.hasPrefix("Brief from") || line.hasPrefix("Done when:") || line.hasPrefix("【主 Bot") || line.hasPrefix("【制作模式") {
                continue
            }
            var clean = line
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "##", with: "")
                .replacingOccurrences(of: "#", with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-•*>「」\"'")))
            clean = Self.sanitizeReadableTaskTitle(clean)
            if !isBotNameOrUninformativeTitle(clean) {
                return String(clean.prefix(26))
            }
        }
        return nil
    }

    /// 解析看板单张任务卡的清晰大白话主标题（严禁只显示机器人名或无意义占位词）
    private func resolveConcreteBoardTaskTitle(
        rawTitle: String?,
        description: String? = nil,
        threadId: String?,
        bot: LunaMausBot?,
        isWorking: Bool = false
    ) -> String {
        let tokens = knownBotNameTokens
        if let raw = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let sanitized = Self.sanitizeReadableTaskTitle(raw)
            if !sanitized.isEmpty && !isBotNameOrUninformativeTitle(sanitized, botNameTokens: tokens) {
                return sanitized
            }
            if !isBotNameOrUninformativeTitle(raw, botNameTokens: tokens) {
                return raw
            }
        }
        if let descSnippet = extractReadableSnippet(from: description) {
            return descSnippet
        }
        if let tid = threadId, !tid.isEmpty {
            if let summary = boardSummaryByThread[tid] {
                for cand in [summary.userInstruction, summary.delegatedInstruction, summary.resultSummary, summary.deliverableSummary] {
                    if let snippet = extractReadableSnippet(from: cand) {
                        return snippet
                    }
                }
            }
            if let msgs = messagesByThread[tid], !msgs.isEmpty {
                for msg in msgs where msg.isUser {
                    if let snippet = extractReadableSnippet(from: msg.displayText) {
                        return snippet
                    }
                }
                for msg in msgs.reversed() where !msg.isUser && !msg.isWidget {
                    if let snippet = extractReadableSnippet(from: msg.displayText) {
                        return snippet
                    }
                }
            }
        }
        if let role = bot?.roleSummary.trimmingCharacters(in: .whitespacesAndNewlines),
           !role.isEmpty,
           !isBotNameOrUninformativeTitle(role, botNameTokens: tokens) {
            return String(role.prefix(22))
        }
        return isWorking ? "正在处理中的任务" : "待同步任务详情"
    }

    private static func sortBoardItems(_ items: [LunaMausUnifiedBoardItem]) -> [LunaMausUnifiedBoardItem] {
        items.sorted { a, b in
            if a.isWorking != b.isWorking { return a.isWorking && !b.isWorking }
            if a.needsAttention != b.needsAttention { return a.needsAttention && !b.needsAttention }
            return a.updatedAtMs > b.updatedAtMs
        }
    }

    private func makeThreadBoardItem(
        bot: LunaMausBot, threadId: String, title: String, subtitle: String? = nil,
        isMain: Bool, working: Bool, attention: Bool, column: LunaMausBoardColumn,
        saved: LunaMausThreadBoardState?, updatedAtMs: Double
    ) -> LunaMausUnifiedBoardItem {
        LunaMausUnifiedBoardItem(
            id: "thread:\(threadId)", title: title,
            subtitle: subtitle ?? (bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)"),
            column: column, priority: saved?.resolvedPriority ?? (attention ? .high : .medium),
            bot: bot, threadId: threadId, isWorking: working, needsAttention: attention,
            updatedAtMs: updatedAtMs, source: .botThread(bot: bot, threadId: threadId, isMainThread: isMain)
        )
    }

    func boardItems(includePrimaryBot: Bool) -> [LunaMausUnifiedBoardItem] {
        if cachedBoardVersion != boardVersion {
            let withPrimary = computeBoardItems(includePrimaryBot: true)
            cachedBoardItemsWithPrimary = withPrimary
            cachedBoardItemsSubOnly = withPrimary.filter { item in
                if let bot = item.bot, isPrimaryBot(bot) { return false }
                if let bot = item.bot, let tid = item.threadId, isEmptyMainThread(bot: bot, threadId: tid, title: item.title) { return false }
                return true
            }
            cachedBoardVersion = boardVersion
        }
        return includePrimaryBot ? cachedBoardItemsWithPrimary : cachedBoardItemsSubOnly
    }

    private func computeBoardItems(includePrimaryBot: Bool) -> [LunaMausUnifiedBoardItem] {
        var result = unifiedBoardItems
        var covered = Set(result.compactMap(\.threadId))

        for bot in subBots {
            let mainTid = bot.activeThreadId
            let activeWorkTid = resolvedWorkingThreadId(for: bot)
            let sorted = bot.sortedTasks
            let activeTasks = sorted.filter { isTaskThreadWorking($0, threadId: $0.threadId, in: bot, fallbackActiveWorkTid: activeWorkTid) }
            let activeTaskIds = Set(activeTasks.map(\.threadId))
            let recentTasks = sorted.filter { !activeTaskIds.contains($0.threadId) }.prefix(12)
            for task in activeTasks + Array(recentTasks) {
                guard !covered.contains(task.threadId), !hiddenBoardThreadIds.contains(task.threadId) else { continue }
                let title = task.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if isEmptyMainThread(bot: bot, threadId: task.threadId, title: title) { continue }
                let awaitingConfirm = isThreadAwaitingUserConfirmation(task, threadId: task.threadId, in: bot)
                let working = !awaitingConfirm && isTaskThreadWorking(task, threadId: task.threadId, in: bot, fallbackActiveWorkTid: activeWorkTid)
                if Self.isPlaceholderThreadTitle(title) && !working && !awaitingConfirm { continue }

                covered.insert(task.threadId)
                let saved = threadColumns[task.threadId]
                let col: LunaMausBoardColumn = awaitingConfirm ? .inReview : (working ? .inProgress : (saved?.resolvedColumn ?? .done))
                result.append(makeThreadBoardItem(
                    bot: bot, threadId: task.threadId,
                    title: resolveConcreteBoardTaskTitle(rawTitle: title, threadId: task.threadId, bot: bot, isWorking: working),
                    isMain: task.threadId == mainTid, working: working, attention: awaitingConfirm,
                    column: col, saved: saved, updatedAtMs: task.updatedAt ?? task.createdAt ?? 0
                ))
            }
        }
        let filtered = includePrimaryBot ? result : result.filter { item in
            if let bot = item.bot, isPrimaryBot(bot) { return false }
            if let bot = item.bot, let tid = item.threadId, isEmptyMainThread(bot: bot, threadId: tid, title: item.title) { return false }
            return true
        }
        return Self.sortBoardItems(filtered)
    }

    var unifiedBoardItems: [LunaMausUnifiedBoardItem] {
        var result: [LunaMausUnifiedBoardItem] = []
        var covered = Set<String>()
        let botMap = Dictionary(bots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for card in boardCards {
            let bot = card.botId.flatMap { botMap[$0] }
            let tid = card.threadId
            if let tid, !tid.isEmpty { covered.insert(tid) }
            let matchedTask = bot?.tasks?.first(where: { $0.threadId == tid })
            let activeWorkTid = bot.flatMap { resolvedWorkingThreadId(for: $0) }
            let awaitingConfirm = tid.map { isThreadAwaitingUserConfirmation(matchedTask, threadId: $0, in: bot) } ?? false
            let working = !awaitingConfirm && (tid.map { isTaskThreadWorking(matchedTask, threadId: $0, in: bot, fallbackActiveWorkTid: activeWorkTid) } ?? false)
            let resolvedCol: LunaMausBoardColumn = awaitingConfirm ? .inReview : (working ? .inProgress : card.resolvedColumn)
            result.append(LunaMausUnifiedBoardItem(
                id: "card:\(card.id)",
                title: resolveConcreteBoardTaskTitle(rawTitle: card.title, description: card.description, threadId: tid, bot: bot, isWorking: working),
                subtitle: (card.description?.isEmpty == false ? card.description! : (bot?.name ?? "未指定助手")),
                column: resolvedCol, priority: card.resolvedPriority,
                bot: bot, threadId: tid, isWorking: working, needsAttention: awaitingConfirm,
                updatedAtMs: max(card.updatedAt ?? 0, matchedTask?.updatedAt ?? 0), source: .customCard(card)
            ))
        }

        for bot in bots {
            let mainTid = bot.activeThreadId
            let activeWorkTid = resolvedWorkingThreadId(for: bot)
            for task in bot.sortedTasks where !covered.contains(task.threadId) && !hiddenBoardThreadIds.contains(task.threadId) {
                if isEmptyMainThread(bot: bot, threadId: task.threadId, title: task.title) { continue }
                let awaitingConfirm = isThreadAwaitingUserConfirmation(task, threadId: task.threadId, in: bot)
                let working = !awaitingConfirm && isTaskThreadWorking(task, threadId: task.threadId, in: bot, fallbackActiveWorkTid: activeWorkTid)
                let saved = threadColumns[task.threadId]
                guard working || awaitingConfirm || saved != nil else { continue }
                if !working && !awaitingConfirm && Self.isPlaceholderThreadTitle(task.title) && saved == nil { continue }

                covered.insert(task.threadId)
                let isMain = task.threadId == mainTid
                let title = task.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                result.append(makeThreadBoardItem(
                    bot: bot, threadId: task.threadId,
                    title: resolveConcreteBoardTaskTitle(rawTitle: title, threadId: task.threadId, bot: bot, isWorking: working),
                    isMain: isMain, working: working, attention: awaitingConfirm,
                    column: awaitingConfirm ? .inReview : (working ? .inProgress : (saved?.resolvedColumn ?? .done)),
                    saved: saved, updatedAtMs: task.updatedAt ?? task.createdAt ?? 0
                ))
            }
            if activeWorkTid == mainTid, !mainTid.isEmpty, !covered.contains(mainTid),
               !hiddenBoardThreadIds.contains(mainTid), !isEmptyMainThread(bot: bot, threadId: mainTid, title: nil) {
                let saved = threadColumns[mainTid]
                let awaitingConfirm = isThreadAwaitingUserConfirmation(nil, threadId: mainTid, in: bot)
                let working = !awaitingConfirm && bot.isWorking
                if working || awaitingConfirm || saved != nil {
                    covered.insert(mainTid)
                    result.append(makeThreadBoardItem(
                        bot: bot, threadId: mainTid,
                        title: resolveConcreteBoardTaskTitle(rawTitle: nil, threadId: mainTid, bot: bot, isWorking: working),
                        subtitle: bot.roleSummary.isEmpty ? "实时处理中" : bot.roleSummary,
                        isMain: true, working: working, attention: awaitingConfirm,
                        column: awaitingConfirm ? .inReview : (working ? .inProgress : (saved?.resolvedColumn ?? .done)),
                        saved: saved, updatedAtMs: Date().timeIntervalSince1970 * 1000.0
                    ))
                }
            }
        }
        return Self.sortBoardItems(result)
    }

    func refreshBoard() async {
        guard isConfigured else { return }
        isLoadingBoard = true
        defer { isLoadingBoard = false }
        do {
            let res = try await APIClient.shared.getDataWithCache(baseURL: baseURL, token: resolvedToken, path: "/api/board?compact=1", timeout: 15, coalesce: true)
            if res.notModified && (!boardCards.isEmpty || !threadColumns.isEmpty) { return }
            if let env = await Task.detached(priority: .userInitiated, operation: { try? APIClient.decoder.decode(MausBoardEnvelope.self, from: res.data) }).value {
                let nextCards = env.cards ?? []; let nextCols = env.threadColumns ?? [:]
                if boardCards != nextCards { boardCards = nextCards }
                if threadColumns != nextCols { threadColumns = nextCols }
            }
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
        } catch { LunaLog.network.debug("refreshBoard ignored error: \(error.localizedDescription, privacy: .public)") }
    }

    @discardableResult
    func createTaskAndSend(botId: String, title: String, text: String) async -> String? {
        guard isConfigured, let bot = bots.first(where: { $0.id == botId }) else { return nil }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? String(trimmedText.prefix(24)) : trimmedTitle
        var targetThreadId: String?
        if let (data, http) = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots/\(botId)/tasks", method: "POST", jsonBody: ["title": effectiveTitle], timeout: 20),
           (200...299).contains(http.statusCode) {
            targetThreadId = await Task.detached(priority: .userInitiated) {
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                return (obj["task"] as? [String: Any])?["threadId"] as? String
                    ?? (obj["threadId"] as? String)
                    ?? (obj["task"] as? [String: Any])?["id"] as? String
            }.value
        }
        let finalTid = targetThreadId ?? bot.activeThreadId
        if let createdTid = targetThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !createdTid.isEmpty {
            registerCreatedTaskLocally(botId: botId, threadId: createdTid, title: effectiveTitle)
        }
        let updatedBot = bots.first(where: { $0.id == botId }) ?? bot
        return await sendMessage(to: updatedBot, threadId: finalTid, text: trimmedText.isEmpty ? trimmedTitle : trimmedText) ? finalTid : nil
    }

    private func registerCreatedTaskLocally(botId: String, threadId: String, title: String) {
        guard let idx = bots.firstIndex(where: { $0.id == botId }) else { return }
        var updatedBot = bots[idx]
        var tasks = updatedBot.tasks ?? []
        if !tasks.contains(where: { $0.threadId == threadId }) {
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            let localTask = LunaMausTask(
                threadId: threadId,
                title: title.isEmpty ? nil : title,
                createdAt: nowMs,
                updatedAt: nowMs,
                archivedAt: nil,
                closedAt: nil,
                closedBy: nil,
                unread: false,
                usage: nil,
                busy: true,
                activity: "working",
                waitingForTeammates: nil,
                delegatedByBotId: nil,
                delegatedByName: nil,
                parentThreadId: nil,
                assignmentId: nil,
                handoffState: nil,
                userInstruction: nil,
                delegatedInstruction: nil,
                plan: nil,
                planSteps: nil,
                thinking: nil,
                reasoning: nil,
                thinkingSummary: nil,
                resultSummary: nil,
                deliverableSummary: nil,
                toolSteps: nil
            )
            tasks.insert(localTask, at: 0)
            updatedBot.tasks = tasks
            bots[idx] = updatedBot
        }
    }

    @discardableResult
    func createBoardCard(title rawTitle: String, description rawDesc: String, column: LunaMausBoardColumn, priority: LunaMausBoardPriority, botId: String?, dispatchNow: Bool) async -> (ok: Bool, message: String, threadId: String?) {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return (false, "请填写任务标题", nil) }
        guard isConfigured else { return (false, "Luna Agent 电脑端未连接", nil) }
        let desc = rawDesc.trimmingCharacters(in: .whitespacesAndNewlines)
        var createdThreadId: String?
        var targetColumn = column
        if dispatchNow, let botId, !botId.isEmpty {
            createdThreadId = await createTaskAndSend(botId: botId, title: title, text: desc.isEmpty ? title : "\(title)\n\n\(desc)")
            if createdThreadId != nil { targetColumn = .inProgress }
        }
        var body: [String: Any] = ["title": title, "description": desc, "column": targetColumn.rawValue, "priority": priority.rawValue]
        if let botId, !botId.isEmpty { body["botId"] = botId }
        if let createdThreadId, !createdThreadId.isEmpty { body["threadId"] = createdThreadId }
        do {
            let (_, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/board/cards", method: "POST", jsonBody: body, timeout: 15)
            guard (200...299).contains(http.statusCode) else { return (false, "没能创建任务，请检查网络后重试", createdThreadId) }
            await refreshBoard()
            return (true, dispatchNow ? "已创建并派给助手开始处理" : "已添加到看板", createdThreadId)
        } catch {
            return (false, APIClient.friendlyErrorMessage(error, fallback: "创建失败，请检查网络后重试。"), createdThreadId)
        }
    }

    func moveBoardItem(_ item: LunaMausUnifiedBoardItem, to column: LunaMausBoardColumn) async {
        guard isConfigured else { return }
        switch item.source {
        case .customCard(let card):
            _ = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/board/cards/\(card.id)", method: "PATCH", jsonBody: ["column": column.rawValue], timeout: 15)
        case .botThread(_, let threadId, _):
            _ = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/board/threads/\(threadId)", method: "PUT", jsonBody: ["column": column.rawValue], timeout: 15)
        }
        await refreshBoard()
    }

    func deleteBoardCard(id: String) async {
        guard isConfigured else { return }
        _ = try? await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/board/cards/\(id)", method: "DELETE", timeout: 15)
        await refreshBoard()
    }

    @discardableResult
    func createBot(name rawName: String, title rawTitle: String, description rawDesc: String, cwd rawCwd: String, instanceId: String?, model: String?, effort: String?) async -> (ok: Bool, message: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return (false, "请输入助手名称") }
        guard isConfigured else { return (false, "Luna Agent 电脑端未连接") }
        var body: [String: Any] = ["name": name]
        for (k, v) in [("title", rawTitle), ("description", rawDesc), ("cwd", rawCwd)] {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { body[k] = clean }
        }
        if let inst = instanceId, !inst.isEmpty, let m = model, !m.isEmpty {
            var sel: [String: Any] = ["instanceId": inst, "model": m]
            if let ef = effort, !ef.isEmpty { sel["effort"] = ef }
            body["modelSelection"] = sel
        }
        do {
            let (_, http) = try await APIClient.shared.send(baseURL: baseURL, token: resolvedToken, path: "/api/bots", method: "POST", jsonBody: body, timeout: 20)
            guard (200...299).contains(http.statusCode) else { return (false, "没能创建助手，请检查网络后重试") }
            await refreshBots()
            return (true, "已创建助手「\(name)」")
        } catch {
            return (false, APIClient.friendlyErrorMessage(error, fallback: "创建失败，请检查网络后重试。"))
        }
    }

    // MARK: - 协同任务组聚合（P0-1）与中断检测 / 一键全组续跑（P0-2）

    static func extractCollabProjectPrefix(from rawTitle: String) -> String? {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pairs: [(Character, Character)] = [("[", "]"), ("【", "】")]
        for (open, close) in pairs {
            guard trimmed.first == open,
                  let endIdx = trimmed.firstIndex(of: close),
                  endIdx > trimmed.index(after: trimmed.startIndex) else { continue }
            let inner = String(trimmed[trimmed.index(after: trimmed.startIndex)..<endIdx])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard inner.count >= 2, inner.count <= 24 else { continue }
            let lower = inner.lowercased()
            if ["x", "todo", "done", "wip", "ok", "test"].contains(lower) { continue }
            if inner.allSatisfy(\.isNumber) { continue }
            return inner
        }
        return nil
    }

    static func stripCollabProjectPrefix(from rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = extractCollabProjectPrefix(from: trimmed) else { return trimmed }
        for (open, close) in [("[", "]"), ("【", "】")] {
            let tag = "\(open)\(prefix)\(close)"
            if trimmed.hasPrefix(tag) {
                let rest = String(trimmed.dropFirst(tag.count)).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-:：·/")))
                return rest.isEmpty ? trimmed : rest
            }
        }
        return trimmed
    }

    private func matchedTask(for item: LunaMausUnifiedBoardItem) -> LunaMausTask? {
        guard let tid = item.threadId, !tid.isEmpty else { return nil }
        let liveBot = item.bot.map { b in bots.first(where: { $0.id == b.id }) ?? b }
        return liveBot?.tasks?.first(where: { $0.threadId == tid })
    }

    private func resolvedParentThreadId(for item: LunaMausUnifiedBoardItem) -> String? {
        if case .customCard(let card) = item.source,
           let pid = card.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
            return pid
        }
        if let pid = matchedTask(for: item)?.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
            return pid
        }
        return nil
    }

    func boardItemInterruptionReason(_ item: LunaMausUnifiedBoardItem, now: Date = Date()) -> String? {
        guard let tid = item.threadId, !tid.isEmpty else { return nil }
        let liveBot = item.bot.map { b in bots.first(where: { $0.id == b.id }) ?? b }
        let task = liveBot?.tasks?.first(where: { $0.threadId == tid })
        if task?.isArchivedOrClosed == true || locallyClosedThreadIds.contains(tid) { return nil }
        let job = jobByThread[tid]
        if isThreadAwaitingUserConfirmation(task, threadId: tid, in: liveBot) { return nil }

        let liveWorking = isTaskThreadWorking(task, threadId: tid, in: liveBot)
        if !liveWorking {
            if job?.isInterrupted == true || task?.isTaskInterrupted == true {
                return "服务重启或异常导致中断"
            }
            let js = (job?.state ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if js == "stuck" {
                return "执行意外停住，可一键续跑"
            }
            if (js == "failed" || js == "error") && item.column != .done {
                return "本轮执行中断失败，可重新续跑"
            }
            // 兜底识别：处于进行中列但已停止运行，且最后消息是待处理的派单或 24 小时内停滞超 5 分钟
            if item.column == .inProgress, !item.isWorking {
                let updatedSec = item.updatedAtMs > 0 ? (item.updatedAtMs / 1000.0) : 0
                let age = updatedSec > 0 ? now.timeIntervalSince1970 - updatedSec : 0
                if age >= 300 && age <= 86_400 {
                    let msgs = messagesByThread[tid] ?? []
                    if msgs.isEmpty || msgs.last?.isUser == true {
                        return "后台疑似重启中断，尚未收到结果"
                    }
                }
            }
        }
        return nil
    }

    func boardItemSilentMinutes(_ item: LunaMausUnifiedBoardItem, now: Date = Date()) -> Int {
        guard item.updatedAtMs > 0 else { return 0 }
        let diff = now.timeIntervalSince1970 - (item.updatedAtMs / 1000.0)
        return max(0, Int(diff / 60.0))
    }

    func interruptedBoardItems(includePrimaryBot: Bool = false, now: Date = Date()) -> [LunaMausUnifiedBoardItem] {
        boardItems(includePrimaryBot: includePrimaryBot).filter { boardItemInterruptionReason($0, now: now) != nil }
    }

    func buildCollabGroups(from items: [LunaMausUnifiedBoardItem], now: Date = Date()) -> (groups: [LunaBoardCollabGroup], standaloneItems: [LunaMausUnifiedBoardItem]) {
        var prefixBuckets: [String: (title: String, items: [LunaMausUnifiedBoardItem])] = [:]
        var unprefixed: [LunaMausUnifiedBoardItem] = []

        for item in items {
            if let prefix = Self.extractCollabProjectPrefix(from: item.title) {
                let key = prefix.lowercased()
                if var existing = prefixBuckets[key] {
                    existing.items.append(item)
                    prefixBuckets[key] = existing
                } else {
                    prefixBuckets[key] = (title: prefix, items: [item])
                }
            } else {
                unprefixed.append(item)
            }
        }

        var rawGroups: [(id: String, title: String, items: [LunaMausUnifiedBoardItem])] = []
        var leftovers: [LunaMausUnifiedBoardItem] = []

        let botNameTokens = knownBotNameTokens
        for (key, bucket) in prefixBuckets {
            let distinctBots = Set(bucket.items.compactMap { $0.bot?.id }.filter { !$0.isEmpty })
            if bucket.items.count >= 2 && distinctBots.count >= 2 {
                let readableTitle = Self.resolveReadableGroupTitle(candidate: bucket.title, items: bucket.items, botNameTokens: botNameTokens)
                rawGroups.append((id: "prefix:\(key)", title: readableTitle, items: bucket.items))
            } else {
                leftovers.append(contentsOf: bucket.items)
            }
        }

        // 同源父线程兜底聚合：仅限「独立专属项目父话题」（严禁按主助手/任何 Bot 的常驻主会话硬聚合无关子任务）
        let allCandidates = unprefixed + leftovers
        let mainSessionThreadIds = Set(bots.map(\.activeThreadId).filter { !$0.isEmpty })
        var parentBuckets: [String: [LunaMausUnifiedBoardItem]] = [:]
        var noParent: [LunaMausUnifiedBoardItem] = []
        for item in allCandidates {
            if let pid = resolvedParentThreadId(for: item), !mainSessionThreadIds.contains(pid) {
                parentBuckets[pid, default: []].append(item)
            } else {
                noParent.append(item)
            }
        }

        var standalone = noParent
        for (pid, bucket) in parentBuckets {
            let distinctBots = Set(bucket.compactMap { $0.bot?.id }.filter { !$0.isEmpty })
            let recentEnough = bucket.contains { item in
                item.isWorking || item.needsAttention || boardItemInterruptionReason(item, now: now) != nil || boardItemSilentMinutes(item, now: now) <= 1440
            }
            // 父线程必须有明确的专属业务标题（不能是机器人名/占位词/抽象词），否则绝不把无共同前缀的子任务硬聚成一团
            let parentRawTitle: String? = {
                for b in bots {
                    if let t = b.tasks?.first(where: { $0.threadId == pid }) {
                        return t.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                return nil
            }()
            let hasConcreteParentTopic = parentRawTitle.map { !isBotNameOrUninformativeTitle($0, botNameTokens: botNameTokens) } ?? false
            if bucket.count >= 2 && distinctBots.count >= 2 && recentEnough && hasConcreteParentTopic {
                let groupTitle = Self.resolveReadableGroupTitle(candidate: parentRawTitle, items: bucket, botNameTokens: botNameTokens)
                rawGroups.append((id: "parent:\(pid)", title: groupTitle, items: bucket))
            } else {
                standalone.append(contentsOf: bucket)
            }
        }

        let groups: [LunaBoardCollabGroup] = rawGroups.map { raw in
            let members: [LunaBoardCollabMemberStatus] = raw.items.map { item in
                let liveBot = item.bot.map { b in bots.first(where: { $0.id == b.id }) ?? b }
                let tid = item.threadId ?? ""
                let task = tid.isEmpty ? nil : liveBot?.tasks?.first(where: { $0.threadId == tid })
                let job = tid.isEmpty ? nil : jobByThread[tid]
                let working = (!tid.isEmpty && isTaskThreadWorking(task, threadId: tid, in: liveBot)) || item.isWorking
                let state = LunaSessionActivityState.resolve(isBusy: working, job: job, task: task, column: item.column)
                let interruptReason = boardItemInterruptionReason(item, now: now)
                let isInterrupted = interruptReason != nil
                let silentMins = boardItemSilentMinutes(item, now: now)
                let isStalled = (working && silentMins >= 5) || isInterrupted
                let rawClean = Self.stripCollabProjectPrefix(from: item.title)
                let readableClean = Self.sanitizeReadableTaskTitle(rawClean)
                return LunaBoardCollabMemberStatus(
                    id: item.id,
                    item: item,
                    botName: liveBot?.name ?? "未指派",
                    cleanTaskTitle: readableClean.isEmpty ? rawClean : readableClean,
                    state: isInterrupted ? .stuck : state,
                    isInterrupted: isInterrupted,
                    interruptionReason: interruptReason,
                    isStalled: isStalled,
                    silentMinutes: silentMins
                )
            }
            .sorted { a, b in
                let rank: (LunaBoardCollabMemberStatus) -> Int = { m in
                    if m.isInterrupted { return 0 }
                    if m.state == .blocked || m.item.needsAttention { return 1 }
                    if m.state.isInProgressLike || m.item.isWorking { return 2 }
                    if m.state == .queued { return 3 }
                    if m.state == .completed || m.item.column == .done { return 5 }
                    return 4
                }
                let ra = rank(a), rb = rank(b)
                if ra != rb { return ra < rb }
                return a.item.updatedAtMs > b.item.updatedAtMs
            }

            let completedCount = members.filter { !$0.isInterrupted && ($0.state == .completed || $0.item.column == .done) }.count
            let workingCount = members.filter { !$0.isInterrupted && ($0.state.isInProgressLike || $0.item.isWorking) }.count
            let attentionCount = members.filter { !$0.isInterrupted && ($0.state == .blocked || $0.item.needsAttention) }.count
            let interruptedCount = members.filter(\.isInterrupted).count
            let stalledCount = members.filter { $0.isStalled && !$0.isInterrupted }.count
            let latestMs = members.map(\.item.updatedAtMs).max() ?? 0

            return LunaBoardCollabGroup(
                id: raw.id,
                title: raw.title,
                members: members,
                completedCount: completedCount,
                workingCount: workingCount,
                attentionCount: attentionCount,
                interruptedCount: interruptedCount,
                stalledCount: stalledCount,
                updatedAtMs: latestMs
            )
        }
        .sorted { a, b in
            let toneRank: (LunaBoardCollabGroup.OverallTone) -> Int = { t in
                switch t {
                case .interrupted: return 0
                case .attention: return 1
                case .working: return 2
                case .idle: return 3
                case .completed: return 4
                }
            }
            let ra = toneRank(a.overallTone), rb = toneRank(b.overallTone)
            if ra != rb { return ra < rb }
            return a.updatedAtMs > b.updatedAtMs
        }

        return (groups, Self.sortBoardItems(standalone))
    }

    private static let abstractCollabTitleKeywords: [String] = [
        "协同共享会话", "共享会话", "协同任务组", "协同会话", "协同任务", "协同组",
        "协作任务组", "协作会话", "多助手协作", "多人协作", "任务组"
    ]

    static func sanitizeReadableTaskTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        // 去掉诸如 [协同共享会话] / 【协同任务组】 之类的抽象前缀标签
        if let prefix = extractCollabProjectPrefix(from: text), isAbstractCollabTitle(prefix) {
            text = stripCollabProjectPrefix(from: text)
        }
        for phrase in [" · 协同组", "·协同组", "协同共享会话页", "协同共享会话", "协同任务组", "共享会话页", "共享会话"] {
            text = text.replacingOccurrences(of: phrase, with: "")
        }
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-:：·/[]【】")))
        return text
    }

    static func isAbstractCollabTitle(_ raw: String) -> Bool {
        let cleaned = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-:：·/[]【】")))
        guard !cleaned.isEmpty else { return true }
        if isPlaceholderThreadTitle(cleaned) { return true }
        if abstractCollabTitleKeywords.contains(cleaned) { return true }
        let stripped = sanitizeReadableTaskTitle(cleaned)
        return stripped.count < 2
    }

    /// 优先用具体任务/项目名；若分组名太抽象或只是机器人名，自动提取组内核心子任务的真实大白话标题
    static func resolveReadableGroupTitle(
        candidate: String?,
        items: [LunaMausUnifiedBoardItem],
        botNameTokens: Set<String> = []
    ) -> String {
        let isBotNameOnly: (String) -> Bool = { text in
            let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let compact = lower.replacingOccurrences(of: " ", with: "")
            return botNameTokens.contains(lower) || botNameTokens.contains(compact)
        }
        if let cand = candidate {
            let cleaned = sanitizeReadableTaskTitle(cand)
            if !cleaned.isEmpty && !isAbstractCollabTitle(cand) && !isBotNameOnly(cleaned) {
                return String(cleaned.prefix(24))
            }
        }
        let ordered = items.sorted { a, b in
            let score: (LunaMausUnifiedBoardItem) -> Int = { item in
                if item.needsAttention { return 0 }
                if item.isWorking { return 1 }
                if item.column != .done { return 2 }
                return 3
            }
            let sa = score(a), sb = score(b)
            if sa != sb { return sa < sb }
            return a.updatedAtMs > b.updatedAtMs
        }
        for item in ordered {
            let core = sanitizeReadableTaskTitle(stripCollabProjectPrefix(from: item.title))
            if core.count >= 2 && !isAbstractCollabTitle(core) && !isBotNameOnly(core) {
                return String(core.prefix(24))
            }
        }
        for item in ordered {
            let sub = sanitizeReadableTaskTitle(item.subtitle)
            if sub.count >= 2 && !isAbstractCollabTitle(sub) && !isBotNameOnly(sub) {
                return String(sub.prefix(24))
            }
        }
        return items.contains(where: { $0.isWorking || $0.column != .done }) ? "进行中的任务" : "已完成的任务"
    }

    @discardableResult
    func resumeInterruptedItems(
        _ items: [LunaMausUnifiedBoardItem],
        groupId: String? = nil,
        groupTitle: String? = nil
    ) async -> (succeeded: Int, failed: Int, message: String) {
        guard isConfigured else {
            let msg = "尚未连接服务，请检查连接后再试"
            lastCollabResumeNotice = msg
            return (0, items.count, msg)
        }
        var seen = Set<String>()
        var targets: [(bot: LunaMausBot, threadId: String, title: String)] = []
        for item in items {
            guard let rawBot = item.bot,
                  let tid = item.threadId, !tid.isEmpty,
                  seen.insert(tid).inserted else { continue }
            let liveBot = bots.first(where: { $0.id == rawBot.id }) ?? rawBot
            targets.append((bot: liveBot, threadId: tid, title: item.title))
        }
        guard !targets.isEmpty else {
            let msg = "当前没有可续跑的中断任务"
            lastCollabResumeNotice = msg
            return (0, 0, msg)
        }

        if let groupId { resumingCollabGroupIds.insert(groupId) }
        isResumingInterruptedTasks = true
        defer {
            if let groupId { resumingCollabGroupIds.remove(groupId) }
            isResumingInterruptedTasks = !resumingCollabGroupIds.isEmpty
        }

        let promptPrefix = groupTitle.map { "【\($0)】" } ?? ""
        let resumePrompt = "\(promptPrefix)刚才服务重启中断了当前任务，请先核对已有进度和产物，直接从断点继续完成原定工作，完成后汇报结果。"

        var succeeded = 0
        var failed = 0
        await withTaskGroup(of: Bool.self) { group in
            for target in targets {
                group.addTask { @MainActor in
                    await self.sendMessage(to: target.bot, threadId: target.threadId, text: resumePrompt)
                }
            }
            for await ok in group {
                if ok { succeeded += 1 } else { failed += 1 }
            }
        }

        async let b: Void = refreshBots()
        async let bd: Void = refreshBoard()
        _ = await (b, bd)
        await withTaskGroup(of: Void.self) { group in
            for target in targets {
                group.addTask { await self.loadJob(threadId: target.threadId) }
            }
        }

        let summary: String
        if failed == 0 {
            summary = "已唤醒 \(succeeded) 位专员从断点继续推进"
        } else if succeeded > 0 {
            summary = "已续跑 \(succeeded) 项，另有 \(failed) 项未发通，可稍后重试"
        } else {
            summary = "续跑指令未发出，请检查网络连接后重试"
        }
        lastCollabResumeNotice = summary
        return (succeeded, failed, summary)
    }
}

// MARK: - 硬任务队列模型与看板接入（GET / PATCH / DELETE /api/queue）

public struct LunaTaskQueueSummary: Codable, Hashable, Sendable {
    public let total: Int
    public let queued: Int
    public let running: Int
    public let done: Int
    public let cancelled: Int

    public init(total: Int = 0, queued: Int = 0, running: Int = 0, done: Int = 0, cancelled: Int = 0) {
        self.total = total
        self.queued = queued
        self.running = running
        self.done = done
        self.cancelled = cancelled
    }

    private enum CodingKeys: String, CodingKey {
        case total, queued, running, done, cancelled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        self.queued = (try? c.decodeIfPresent(Int.self, forKey: .queued)) ?? 0
        self.running = (try? c.decodeIfPresent(Int.self, forKey: .running)) ?? 0
        self.done = (try? c.decodeIfPresent(Int.self, forKey: .done)) ?? 0
        self.cancelled = (try? c.decodeIfPresent(Int.self, forKey: .cancelled)) ?? 0
    }
}

public struct LunaTaskQueueLocks: Codable, Hashable, Sendable {
    public let busyRepos: [String]
    public let busyBots: [String]

    public static let empty = LunaTaskQueueLocks(busyRepos: [], busyBots: [])

    public init(busyRepos: [String] = [], busyBots: [String] = []) {
        self.busyRepos = busyRepos
        self.busyBots = busyBots
    }

    private enum CodingKeys: String, CodingKey {
        case busyRepos = "busy_repos"
        case busyBots = "busy_bots"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.busyRepos = (try? c.decodeIfPresent([String].self, forKey: .busyRepos)) ?? []
        self.busyBots = (try? c.decodeIfPresent([String].self, forKey: .busyBots)) ?? []
    }
}

public struct LunaTaskQueueScheduler: Codable, Hashable, Sendable {
    public let running: Bool
    public let sseConnected: Bool?
    public let pollIntervalMs: Int?
    public let stalledThresholdMs: Int?
    public let lastTickAt: String?
    public let lastTickError: String?

    private enum CodingKeys: String, CodingKey {
        case running
        case sseConnected = "sse_connected"
        case pollIntervalMs = "poll_interval_ms"
        case stalledThresholdMs = "stalled_threshold_ms"
        case lastTickAt = "last_tick_at"
        case lastTickError = "last_tick_error"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.running = (try? c.decodeIfPresent(Bool.self, forKey: .running)) ?? false
        self.sseConnected = try? c.decodeIfPresent(Bool.self, forKey: .sseConnected)
        self.pollIntervalMs = try? c.decodeIfPresent(Int.self, forKey: .pollIntervalMs)
        self.stalledThresholdMs = try? c.decodeIfPresent(Int.self, forKey: .stalledThresholdMs)
        self.lastTickAt = try? c.decodeIfPresent(String.self, forKey: .lastTickAt)
        self.lastTickError = try? c.decodeIfPresent(String.self, forKey: .lastTickError)
    }
}

public struct LunaTaskQueueItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var targetBotId: String
    public var repoKey: String
    public var priority: Int
    public var priorityLabel: String?
    public var status: String
    public var brief: String
    public var createdAt: String?
    public var updatedAt: String?
    public var startedAt: String?
    public var finishedAt: String?
    public var threadId: String?
    public var stalledNotifiedAt: String?
    public var dispatchAttempts: Int
    public var lastDispatchError: String?

    public init(
        id: String,
        title: String,
        targetBotId: String,
        repoKey: String = "",
        priority: Int = 50,
        priorityLabel: String? = nil,
        status: String = "queued",
        brief: String = "",
        createdAt: String? = nil,
        updatedAt: String? = nil,
        startedAt: String? = nil,
        finishedAt: String? = nil,
        threadId: String? = nil,
        stalledNotifiedAt: String? = nil,
        dispatchAttempts: Int = 0,
        lastDispatchError: String? = nil
    ) {
        self.id = id
        self.title = title
        self.targetBotId = targetBotId
        self.repoKey = repoKey
        self.priority = priority
        self.priorityLabel = priorityLabel
        self.status = status
        self.brief = brief
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.threadId = threadId
        self.stalledNotifiedAt = stalledNotifiedAt
        self.dispatchAttempts = dispatchAttempts
        self.lastDispatchError = lastDispatchError
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, priority, status, brief
        case targetBotId = "target_bot_id"
        case repoKey = "repo_key"
        case priorityLabel = "priority_label"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case threadId = "thread_id"
        case stalledNotifiedAt = "stalled_notified_at"
        case dispatchAttempts = "dispatch_attempts"
        case lastDispatchError = "last_dispatch_error"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "排队任务"
        self.targetBotId = (try? c.decodeIfPresent(String.self, forKey: .targetBotId)) ?? ""
        self.repoKey = (try? c.decodeIfPresent(String.self, forKey: .repoKey)) ?? ""
        if let intVal = try? c.decodeIfPresent(Int.self, forKey: .priority) {
            self.priority = intVal
        } else if let dblVal = try? c.decodeIfPresent(Double.self, forKey: .priority) {
            self.priority = Int(dblVal.rounded())
        } else if let strVal = try? c.decodeIfPresent(String.self, forKey: .priority) {
            self.priority = Self.numericPriority(from: strVal)
        } else {
            self.priority = 50
        }
        self.priorityLabel = try? c.decodeIfPresent(String.self, forKey: .priorityLabel)
        self.status = ((try? c.decodeIfPresent(String.self, forKey: .status)) ?? "queued")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self.brief = (try? c.decodeIfPresent(String.self, forKey: .brief)) ?? ""
        self.createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        self.startedAt = try? c.decodeIfPresent(String.self, forKey: .startedAt)
        self.finishedAt = try? c.decodeIfPresent(String.self, forKey: .finishedAt)
        self.threadId = try? c.decodeIfPresent(String.self, forKey: .threadId)
        self.stalledNotifiedAt = try? c.decodeIfPresent(String.self, forKey: .stalledNotifiedAt)
        self.dispatchAttempts = (try? c.decodeIfPresent(Int.self, forKey: .dispatchAttempts)) ?? 0
        self.lastDispatchError = try? c.decodeIfPresent(String.self, forKey: .lastDispatchError)
    }

    public var isQueued: Bool { status == "queued" }
    public var isRunning: Bool { status == "running" }

    public var resolvedPriority: LunaMausBoardPriority {
        if let label = priorityLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           let parsed = LunaMausBoardPriority(rawValue: label) {
            return parsed
        }
        if priority >= 90 { return .urgent }
        if priority >= 70 { return .high }
        if priority >= 35 { return .medium }
        return .low
    }

    public static func numericPriority(for priority: LunaMausBoardPriority) -> Int {
        switch priority {
        case .urgent: return 100
        case .high: return 80
        case .medium: return 50
        case .low: return 20
        }
    }

    public static func numericPriority(from raw: String) -> Int {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "urgent", "p0": return 100
        case "high", "p1": return 80
        case "medium", "normal", "p2": return 50
        case "low", "p3": return 20
        default:
            if let num = Int(key) { return min(100, max(0, num)) }
            return 50
        }
    }

    public var createdDate: Date? {
        Self.parseISODate(createdAt)
    }

    private static let isoLock = NSLock()
    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func parseISODate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        isoLock.lock()
        defer { isoLock.unlock() }
        if let d = isoFractionalFormatter.date(from: trimmed) { return d }
        return isoPlainFormatter.date(from: trimmed)
    }

    /// 以纯大白话格式化已等待时间（用于看板卡片，不依赖任何英文缩写）
    public func waitingDurationText(now: Date = Date()) -> String {
        guard let created = createdDate else { return "等待中" }
        let seconds = max(0, Int(now.timeIntervalSince(created)))
        if seconds < 60 { return "刚刚入队" }
        let minutes = seconds / 60
        if minutes < 60 { return "已等 \(minutes) 分钟" }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours < 24 {
            return remMinutes > 0 ? "已等 \(hours) 小时 \(remMinutes) 分" : "已等 \(hours) 小时"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "已等 \(days) 天 \(remHours) 小时" : "已等 \(days) 天"
    }

    /// 结合当前锁与助手忙闲状态，给出 0 技术黑话的等待原因
    public func waitingReasonText(botIsWorking: Bool, locks: LunaTaskQueueLocks) -> String {
        if isRunning { return "已轮到执行，正在处理中" }
        let normalizedRepo = repoKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedRepo.isEmpty,
           locks.busyRepos.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedRepo }) {
            return "同项目正在改动，避免冲突排队中"
        }
        if botIsWorking || locks.busyBots.contains(targetBotId) {
            return "负责助手正忙，忙完自动接手"
        }
        if let err = lastDispatchError?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            return "刚才派发遇到波动，系统会自动重试"
        }
        return "正在等待轮到执行"
    }

    /// 与服务端一致的队列排序：高优先级在前，同优先级先入队在前
    public static func sortForBoard(_ items: [LunaTaskQueueItem]) -> [LunaTaskQueueItem] {
        items.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            let ta = a.createdDate?.timeIntervalSince1970 ?? 0
            let tb = b.createdDate?.timeIntervalSince1970 ?? 0
            if ta != tb { return ta < tb }
            return a.id < b.id
        }
    }
}

public struct LunaTaskQueueEnvelope: Codable, Sendable {
    public let ok: Bool
    public let items: [LunaTaskQueueItem]
    public let summary: LunaTaskQueueSummary?
    public let locks: LunaTaskQueueLocks?
    public let scheduler: LunaTaskQueueScheduler?

    private enum CodingKeys: String, CodingKey {
        case ok, items, summary, locks, scheduler
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? true
        self.items = (try? c.decodeIfPresent([LunaTaskQueueItem].self, forKey: .items)) ?? []
        self.summary = try? c.decodeIfPresent(LunaTaskQueueSummary.self, forKey: .summary)
        self.locks = try? c.decodeIfPresent(LunaTaskQueueLocks.self, forKey: .locks)
        self.scheduler = try? c.decodeIfPresent(LunaTaskQueueScheduler.self, forKey: .scheduler)
    }
}

private struct LunaTaskQueueMutationEnvelope: Decodable, Sendable {
    let ok: Bool?
    let item: LunaTaskQueueItem?
    let error: String?
}

public extension LunaMausBotStore {
    /// 看板当前可见的「排队中」任务（按选中助手筛选、按优先级与入队顺序排列）
    func visibleQueuedTasks(selectedBotId: String) -> [LunaTaskQueueItem] {
        let onlyQueued = queuedTasks.filter { $0.isQueued }
        let filtered = selectedBotId.isEmpty ? onlyQueued : onlyQueued.filter { $0.targetBotId == selectedBotId }
        return LunaTaskQueueItem.sortForBoard(filtered)
    }

    /// 复用看板统一同步管线拉取硬任务队列（不另起后台轮询；原版网关返回 404/503 时自动静默降级）
    func refreshTaskQueue(force: Bool = false) async {
        guard isConfigured else {
            if !queuedTasks.isEmpty { queuedTasks = [] }
            taskQueueSummary = nil
            taskQueueLocks = .empty
            return
        }
        if ServerCapabilitiesStore.shared.profile == .coreOnly {
            if !queuedTasks.isEmpty { queuedTasks = [] }
            return
        }
        let currentBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !force, taskQueueUnsupportedBaseURL == currentBase {
            return
        }
        isLoadingTaskQueue = true
        defer { isLoadingTaskQueue = false }

        do {
            let res = try await APIClient.shared.getDataWithCache(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/queue?status=queued,running",
                timeout: 12,
                coalesce: !force,
                useETagCache: false
            )
            taskQueueUnsupportedBaseURL = nil
            if let env = await Task.detached(priority: .userInitiated, operation: {
                try? APIClient.decoder.decode(LunaTaskQueueEnvelope.self, from: res.data)
            }).value {
                let sorted = LunaTaskQueueItem.sortForBoard(env.items)
                if queuedTasks != sorted { queuedTasks = sorted }
                taskQueueSummary = env.summary
                taskQueueLocks = env.locks ?? .empty
            }
        } catch let APIClient.ClientError.httpStatus(code, _) where code == 404 || code == 503 {
            taskQueueUnsupportedBaseURL = currentBase
            if !queuedTasks.isEmpty { queuedTasks = [] }
            taskQueueSummary = nil
            taskQueueLocks = .empty
        } catch {
            LunaLog.network.debug("refreshTaskQueue ignored error: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 调整排队任务优先级（含一键置顶为紧急）
    @discardableResult
    func updateQueueTaskPriority(id: String, to priority: LunaMausBoardPriority) async -> (ok: Bool, message: String, retryable: Bool) {
        guard isConfigured else {
            return (false, "还没连上电脑端，请先连接后再试。", false)
        }
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !encodedId.isEmpty else {
            return (false, "这条排队记录暂时无法修改，请下拉刷新后再试。", false)
        }
        mutatingQueueTaskIds.insert(id)
        defer { mutatingQueueTaskIds.remove(id) }

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/queue/\(encodedId)",
                method: "PATCH",
                jsonBody: ["priority": priority.rawValue],
                timeout: 15
            )
            if (200...299).contains(http.statusCode) {
                if let env = try? APIClient.decoder.decode(LunaTaskQueueMutationEnvelope.self, from: data),
                   let updated = env.item {
                    applyLocalQueueItemUpdate(updated)
                } else if let idx = queuedTasks.firstIndex(where: { $0.id == id }) {
                    queuedTasks[idx].priority = LunaTaskQueueItem.numericPriority(for: priority)
                    queuedTasks[idx].priorityLabel = priority.rawValue
                    queuedTasks = LunaTaskQueueItem.sortForBoard(queuedTasks)
                }
                await refreshTaskQueue(force: true)
                let tip = priority == .urgent ? "已置顶为紧急优先，空闲时会最先开始" : "优先级已调整为「\(priority.label)」"
                return (true, tip, false)
            }
            if http.statusCode == 409 {
                await refreshTaskQueue(force: true)
                return (false, "这项任务已经开始执行或结束，暂时不能再改优先级，列表已为你刷新。", false)
            }
            if http.statusCode == 404 {
                queuedTasks.removeAll { $0.id == id }
                return (false, "这项排队任务已不存在，已为你同步最新列表。", false)
            }
            return (false, "刚刚没能改好优先级，请点重试再试一次。", true)
        } catch {
            return (false, "网络连接有点波动，没能改好优先级，请点重试。", true)
        }
    }

    /// 取消排队任务并释放锁
    @discardableResult
    func cancelQueueTask(id: String) async -> (ok: Bool, message: String, retryable: Bool) {
        guard isConfigured else {
            return (false, "还没连上电脑端，请先连接后再试。", false)
        }
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !encodedId.isEmpty else {
            return (false, "这条排队记录暂时无法取消，请下拉刷新后再试。", false)
        }
        mutatingQueueTaskIds.insert(id)
        defer { mutatingQueueTaskIds.remove(id) }

        do {
            let (_, http) = try await APIClient.shared.send(
                baseURL: baseURL,
                token: resolvedToken,
                path: "/api/queue/\(encodedId)",
                method: "DELETE",
                timeout: 15
            )
            if (200...299).contains(http.statusCode) {
                queuedTasks.removeAll { $0.id == id }
                await refreshTaskQueue(force: true)
                return (true, "已取消这项排队任务", false)
            }
            if http.statusCode == 404 {
                queuedTasks.removeAll { $0.id == id }
                await refreshTaskQueue(force: true)
                return (true, "这项排队任务已不在队列中，列表已同步", false)
            }
            if http.statusCode == 409 {
                await refreshTaskQueue(force: true)
                return (false, "这项任务状态刚发生变化，列表已为你刷新，请再确认。", false)
            }
            return (false, "刚刚没能取消排队，请点重试再试一次。", true)
        } catch {
            return (false, "网络连接有点波动，没能取消排队，请点重试。", true)
        }
    }

    private func applyLocalQueueItemUpdate(_ item: LunaTaskQueueItem) {
        if item.isQueued || item.isRunning {
            if let idx = queuedTasks.firstIndex(where: { $0.id == item.id }) {
                queuedTasks[idx] = item
            } else {
                queuedTasks.append(item)
            }
            queuedTasks = LunaTaskQueueItem.sortForBoard(queuedTasks)
        } else {
            queuedTasks.removeAll { $0.id == item.id }
        }
    }
}
