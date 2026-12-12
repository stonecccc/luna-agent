import Foundation
import SwiftUI

public struct LunaMausBotModelSelection: Codable, Hashable {
    public var instanceId: String?, model: String?, effort: String?, variant: String?
    public var thinkingLevelText: String {
        if let v = variant, !v.isEmpty { return v }
        return effort ?? ""
    }
}

public struct LunaMausContextUsage: Codable, Hashable {
    public var tokens: Int?, window: Int?
}

public struct LunaMausTaskUsage: Codable, Hashable {
    public var input: Int?, output: Int?, cachedInput: Int?, turns: Int?
    public var context: LunaMausContextUsage?
}

public struct LunaMausPlanItem: Codable, Hashable, Identifiable {
    public var title: String, status: String?, done: Bool?
    public var id: String { "\(title)-\(status ?? "")-\(done ?? false)" }
    public var isDone: Bool {
        done == true || ["done", "completed", "finished"].contains((status ?? "").lowercased())
    }
}

public struct LunaMausToolStep: Codable, Hashable, Identifiable {
    public var at: Double?, turnId: String?, name: String?, summary: String?, toolSummary: String?, title: String?, detail: String?, durationMs: Double?, ok: Bool?
    public var id: String { "\(turnId ?? "")-\(name ?? "")-\(at ?? 0)-\(resolvedSummary)" }
    public var resolvedSummary: String {
        [toolSummary, summary, title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }
}

public struct LunaMausBoardSummary: Codable, Hashable {
    public var plan: [LunaMausPlanItem]?, planSteps: [String]?
    public var thinking: String?, reasoning: String?, thinkingSummary: String?
    public var resultSummary: String?, deliverableSummary: String?
    public var toolSteps: [LunaMausToolStep]?
    public var userInstruction: String?, delegatedInstruction: String?
}

public struct LunaMausClosedBy: Codable, Hashable {
    public var botId: String?, name: String?, at: Double?
}

public struct LunaMausTask: Identifiable, Codable, Hashable {
    public var threadId: String, title: String?
    public var createdAt: Double?, updatedAt: Double?, archivedAt: Double?, closedAt: Double?
    public var closedBy: LunaMausClosedBy?, unread: Bool?, usage: LunaMausTaskUsage?
    public var busy: Bool?, activity: String?, waitingForTeammates: Bool?
    public var delegatedByBotId: String?, delegatedByName: String?, parentThreadId: String?, assignmentId: String?, handoffState: String?
    public var userInstruction: String?, delegatedInstruction: String?
    public var plan: [LunaMausPlanItem]?, planSteps: [String]?
    public var thinking: String?, reasoning: String?, thinkingSummary: String?
    public var resultSummary: String?, deliverableSummary: String?
    public var toolSteps: [LunaMausToolStep]?

    public var id: String { threadId }
    public static let awaitingUserStates: Set<String> = [
        "waiting-on-you", "waiting_on_you", "waiting_for_user", "waiting_user",
        "needs_input", "needs_person", "pending_approval", "awaiting_approval", "blocked"
    ]
    public var isArchivedOrClosed: Bool { (archivedAt ?? 0) > 0 || (closedAt ?? 0) > 0 || closedBy != nil }
    public var isAwaitingUserConfirmation: Bool {
        if isArchivedOrClosed { return false }
        let act = (activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Self.awaitingUserStates.contains(act) { return true }
        let hs = (handoffState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.awaitingUserStates.contains(hs)
    }
    public static let interruptedStates: Set<String> = [
        "cancelled", "canceled", "stopped", "stalled", "interrupted", "aborted", "terminated", "restarted"
    ]
    public var isTaskInterrupted: Bool {
        if isArchivedOrClosed || isAwaitingUserConfirmation || busy == true { return false }
        let act = (activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Self.interruptedStates.contains(act) { return true }
        let hs = (handoffState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.interruptedStates.contains(hs)
    }
    public static let terminalStates: Set<String> = [
        "idle", "done", "completed", "finished", "error", "failed"
    ]
    public static func isWorkingActivity(_ raw: String?) -> Bool {
        let act = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !act.isEmpty else { return false }
        return !terminalStates.contains(act) && !awaitingUserStates.contains(act) && !interruptedStates.contains(act)
    }
    /// 服务端是否已明确下发线程级状态（busy / activity / handoffState / 归档关闭），
    /// 若已明确下发且为非活跃态，禁止被 bot.isWorking 旧版兜底逻辑强行覆盖为运行中
    public var hasExplicitServerStatus: Bool {
        if isArchivedOrClosed || busy != nil { return true }
        if let a = activity?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { return true }
        if let h = handoffState?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty { return true }
        return false
    }
    public var isTaskWorking: Bool {
        if isArchivedOrClosed || isAwaitingUserConfirmation || isTaskInterrupted { return false }
        if busy == true { return true }
        if Self.isWorkingActivity(activity) { return true }
        let hs = (handoffState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["running", "working", "in_progress", "queued"].contains(hs)
    }
    public var isTaskQueuedOnly: Bool {
        if busy == true || isArchivedOrClosed { return false }
        let act = (activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if act == "queued" { return true }
        let hs = (handoffState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return hs == "queued"
    }
    public var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "子话题" : t
    }
    public var updatedDate: Date? {
        guard let ms = updatedAt ?? createdAt, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000.0)
    }
    public var contextSummaryText: String? {
        guard let ctx = usage?.context, let tokens = ctx.tokens, tokens > 0 else { return nil }
        return Self.formatContextTokens(tokens, window: ctx.window)
    }

    public static func formatContextTokens(_ tokens: Int, window: Int?, approximate: Bool = false) -> String {
        let prefix = approximate ? "~" : ""
        let tokenStr = tokens >= 1000
            ? String(format: "%@%.0fK", prefix, max(Double(tokens) / 1000.0, 1.0))
            : "\(prefix)\(max(tokens, 0))"
        guard let win = window, win > 0 else { return tokenStr }
        let pct = min(max(Int((Double(tokens) / Double(win) * 100.0).rounded()), 0), 100)
        return "\(tokenStr) (\(pct)%)"
    }
}

/// 自动上下文压缩两档模式（对齐网关 contextMode: "eco" | "deep"）
public enum LunaContextAutoCompactMode: String, CaseIterable, Codable, Hashable, Identifiable {
    case eco = "eco", deep = "deep"
    public var id: String { rawValue }
    public var title: String { self == .eco ? "省着用" : "记更多" }
    public var shortLabel: String { self == .eco ? "省着用" : "记更多" }
    public var subtitle: String { self == .eco ? "聊得长时更早整理重点，更省额度" : "保留更多历史细节，长任务更连贯" }
    public var symbolName: String { self == .eco ? "leaf.fill" : "brain.head.profile" }
    public var thresholdFraction: Double { self == .eco ? 0.45 : 0.80 }
    public var thresholdPercent: Int { self == .eco ? 45 : 80 }
    public var autoCompactToastPrefix: String { self == .eco ? "已自动省流压缩" : "已自动深度记忆压缩" }
}

/// 会话上下文有效展示态
public struct LunaContextDisplayState: Equatable {
    public let summaryText: String?, usageFraction: Double, isFreshlyCompacted: Bool, isFreshStart: Bool
    public let effectiveTokens: Int?, window: Int?, shouldSuggestFreshTopic: Bool

    public static func resolve(task: LunaMausTask?, messages: [LunaMausMessage]) -> LunaContextDisplayState {
        let rawTokens = task?.usage?.context?.tokens
        let rawWindow = task?.usage?.context?.window
        let denom = Double(max(rawWindow ?? 200_000, 1))
        let lastCompIdx = messages.lastIndex(where: \.isCompaction)
        let lastBotReplyIdx = messages.lastIndex { !$0.isUser && !$0.isCompaction && ($0.kind ?? "text").lowercased() == "text" && !$0.displayText.isEmpty }

        if let compIdx = lastCompIdx, (lastBotReplyIdx == nil || compIdx > lastBotReplyIdx!) {
            let comp = messages[compIdx].compaction
            if comp?.fresh == true {
                return .init(summaryText: "已清空 (0%)", usageFraction: 0, isFreshlyCompacted: true, isFreshStart: true, effectiveTokens: 0, window: rawWindow, shouldSuggestFreshTopic: false)
            }
            if let est = comp?.estimatedTokensAfter, est > 0 {
                let capped = (rawTokens ?? 0) > 0 ? min(est, rawTokens!) : est
                let label = "已压缩 · " + LunaMausTask.formatContextTokens(capped, window: rawWindow, approximate: true)
                return .init(summaryText: label, usageFraction: min(max(Double(capped) / denom, 0.03), 1.0), isFreshlyCompacted: true, isFreshStart: false, effectiveTokens: capped, window: rawWindow, shouldSuggestFreshTopic: false)
            }
            return .init(summaryText: "已压缩", usageFraction: 0.08, isFreshlyCompacted: true, isFreshStart: false, effectiveTokens: nil, window: rawWindow, shouldSuggestFreshTopic: false)
        }

        let frac = (rawTokens ?? 0) > 0 ? min(max(Double(rawTokens!) / denom, 0.05), 1.0) : 0.0
        let sinceComp = lastCompIdx.map { max(0, messages.count - 1 - $0) } ?? messages.count
        let suggestFresh = (rawTokens ?? 0) >= 100_000 || (task?.usage?.turns ?? 0) >= 25 || sinceComp >= 40
        return .init(summaryText: task?.contextSummaryText, usageFraction: frac, isFreshlyCompacted: false, isFreshStart: false, effectiveTokens: rawTokens, window: rawWindow, shouldSuggestFreshTopic: suggestFresh)
    }
}

public struct LunaMausBot: Identifiable, Codable, Hashable {
    public var id: String, threadId: String?, mainThreadId: String?, name: String
    public var title: String?, description: String?, soul: String?, avatarUrl: String?, color: String?
    public var busy: Bool?, activity: String?, unread: Bool?, cwd: String?, chiefOfStaff: Bool?
    public var isDefaultBot: Bool?, sidebarHidden: Bool?, hidden: Bool?
    public var modelSelection: LunaMausBotModelSelection?, tasks: [LunaMausTask]?

    private enum CodingKeys: String, CodingKey {
        case id, threadId, mainThreadId, name, title, description, soul, avatarUrl, color
        case busy, activity, unread, cwd, chiefOfStaff
        case defaultBot, sidebarHidden, hidden
        case modelSelection, tasks
    }

    public init(
        id: String,
        threadId: String? = nil,
        mainThreadId: String? = nil,
        name: String,
        title: String? = nil,
        description: String? = nil,
        soul: String? = nil,
        avatarUrl: String? = nil,
        color: String? = nil,
        busy: Bool? = nil,
        activity: String? = nil,
        unread: Bool? = nil,
        cwd: String? = nil,
        chiefOfStaff: Bool? = nil,
        isDefaultBot: Bool? = nil,
        sidebarHidden: Bool? = nil,
        hidden: Bool? = nil,
        modelSelection: LunaMausBotModelSelection? = nil,
        tasks: [LunaMausTask]? = nil
    ) {
        self.id = id
        self.threadId = threadId
        self.mainThreadId = mainThreadId
        self.name = name
        self.title = title
        self.description = description
        self.soul = soul
        self.avatarUrl = avatarUrl
        self.color = color
        self.busy = busy
        self.activity = activity
        self.unread = unread
        self.cwd = cwd
        self.chiefOfStaff = chiefOfStaff
        self.isDefaultBot = isDefaultBot
        self.sidebarHidden = sidebarHidden
        self.hidden = hidden
        self.modelSelection = modelSelection
        self.tasks = tasks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        threadId = try c.decodeIfPresent(String.self, forKey: .threadId)
        mainThreadId = try c.decodeIfPresent(String.self, forKey: .mainThreadId)
        name = try c.decode(String.self, forKey: .name)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        soul = try c.decodeIfPresent(String.self, forKey: .soul)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        busy = try c.decodeIfPresent(Bool.self, forKey: .busy)
        activity = try c.decodeIfPresent(String.self, forKey: .activity)
        unread = try c.decodeIfPresent(Bool.self, forKey: .unread)
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd)
        chiefOfStaff = try c.decodeIfPresent(Bool.self, forKey: .chiefOfStaff)
        if let boolFlag = try? c.decodeIfPresent(Bool.self, forKey: .defaultBot) {
            isDefaultBot = boolFlag
        } else if c.contains(.defaultBot), (try? c.decodeNil(forKey: .defaultBot)) == false {
            isDefaultBot = true
        } else {
            isDefaultBot = nil
        }
        sidebarHidden = try c.decodeIfPresent(Bool.self, forKey: .sidebarHidden)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        modelSelection = try c.decodeIfPresent(LunaMausBotModelSelection.self, forKey: .modelSelection)
        tasks = try c.decodeIfPresent([LunaMausTask].self, forKey: .tasks)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(threadId, forKey: .threadId)
        try c.encodeIfPresent(mainThreadId, forKey: .mainThreadId)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(soul, forKey: .soul)
        try c.encodeIfPresent(avatarUrl, forKey: .avatarUrl)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(busy, forKey: .busy)
        try c.encodeIfPresent(activity, forKey: .activity)
        try c.encodeIfPresent(unread, forKey: .unread)
        try c.encodeIfPresent(cwd, forKey: .cwd)
        try c.encodeIfPresent(chiefOfStaff, forKey: .chiefOfStaff)
        try c.encodeIfPresent(isDefaultBot, forKey: .defaultBot)
        try c.encodeIfPresent(sidebarHidden, forKey: .sidebarHidden)
        try c.encodeIfPresent(hidden, forKey: .hidden)
        try c.encodeIfPresent(modelSelection, forKey: .modelSelection)
        try c.encodeIfPresent(tasks, forKey: .tasks)
    }

    /// 系统内置不可删助手（后端 `defaultBot` 标记；旧版兼容兜底识别默认内置 MausBot）。
    public var isBuiltInHelperBot: Bool {
        if let isDefaultBot { return isDefaultBot }
        return chiefOfStaff != true
            && name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("mausbot") == .orderedSame
    }

    /// 是否应在侧边栏与机器人列表中默认隐藏（兼容 `sidebar.showHelper = false` 对应的 `sidebarHidden` 及已归档 `hidden`）。
    public var isHiddenFromLists: Bool {
        sidebarHidden == true || hidden == true
    }

    public var activeThreadId: String {
        if let m = mainThreadId, !m.isEmpty { return m }
        if let t = threadId, !t.isEmpty { return t }
        return id
    }
    public var sortedTasks: [LunaMausTask] {
        (tasks ?? []).sorted { ($0.updatedAt ?? $0.createdAt ?? 0) > ($1.updatedAt ?? $1.createdAt ?? 0) }
    }
    public var isMainThreadBusy: Bool { busy == true || LunaMausTask.isWorkingActivity(activity) }
    public var isBusy: Bool { isMainThreadBusy || (tasks ?? []).contains(where: \.isTaskWorking) }
    public var isWorking: Bool { isBusy }
    public var subtitleText: String {
        for raw in [title, description] {
            if let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return Self.localizedRoleLabel(t) }
        }
        return "实时智能助手"
    }
    private static func localizedRoleLabel(_ raw: String) -> String {
        if LunaWorkNoiseFilter.containsCJK(raw) { return raw }
        let lower = raw.lowercased()
        if lower.contains("general assistant") || lower == "assistant" { return "通用智能助手" }
        return lower.contains("chief of staff") ? "参谋长与总管" : "实时智能助手"
    }
    public var roleSummary: String { subtitleText }
    public var modelDisplayText: String {
        let raw = modelSelection?.model ?? ""
        return raw.isEmpty ? "默认模型" : (raw.components(separatedBy: "/").last ?? raw)
    }
    public var badgeColor: Color {
        switch (color ?? "").lowercased() {
        case "orange": return .orange
        case "blue": return .blue
        case "green", "emerald": return .green
        case "purple", "violet": return .purple
        case "pink", "rose": return .pink
        case "teal", "cyan": return .teal
        default: return LunaColors.accent
        }
    }
    public var avatarSymbol: String { chiefOfStaff == true ? "sparkles" : "cpu.fill" }
}

/// 机器人删除与系统内置助手隐藏策略（跨平台纯逻辑可单测）：
/// - 主助手（总管）默认受保护，防止误把自己主入口删空；
/// - 系统内置助手（如 `defaultBot` / `MausBot`）不允许删除，仅支持从列表隐藏（对应后端 `sidebar.showHelper = false` -> `sidebarHidden = true`）；
/// - 普通自定义机器人允许走二次确认后彻底删除。
public enum LunaBotRemovalAction: Equatable, Sendable {
    case protectedPrimary(reason: String)
    case hideBuiltInHelper(reason: String, isAlreadyHidden: Bool)
    case deleteCustomBot(confirmTitle: String, confirmMessage: String)
}

public enum LunaBotRemovalPolicy {
    public static func visibleBots(from bots: [LunaMausBot]) -> [LunaMausBot] {
        bots.filter { !$0.isHiddenFromLists }
    }

    public static func action(for bot: LunaMausBot, isPrimaryBot: Bool) -> LunaBotRemovalAction {
        let displayName = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = displayName.isEmpty ? "该机器人" : displayName
        if isPrimaryBot || bot.chiefOfStaff == true {
            return .protectedPrimary(
                reason: "「\(safeName)」是当前主助手（总管），为防止误删导致主入口不可用，不支持直接删除。"
            )
        }
        if bot.isBuiltInHelperBot {
            return .hideBuiltInHelper(
                reason: "「\(safeName)」是系统内置助手，不支持彻底删除；你可以将它从列表隐藏，隐藏后仍可在后台正常工作。",
                isAlreadyHidden: bot.sidebarHidden == true
            )
        }
        return .deleteCustomBot(
            confirmTitle: "确认删除「\(safeName)」吗？",
            confirmMessage: "删除后将无法恢复，该机器人的配置与对话入口也会一并移除。"
        )
    }
}

/// Mac 端会话默认选中与防回跳策略（跨平台可单测）：默认锁定主会话或按最新更新时间倒序的活跃会话，刷新列表绝不踢回最老会话。
public enum LunaMacThreadSelectionPolicy {
    public static func ownedThreadIds(for bot: LunaMausBot) -> Set<String> {
        var ids = Set<String>()
        if let m = bot.mainThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { ids.insert(m) }
        if let t = bot.threadId?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { ids.insert(t) }
        if !bot.id.isEmpty { ids.insert(bot.id) }
        for task in bot.tasks ?? [] {
            let tid = task.threadId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tid.isEmpty { ids.insert(tid) }
        }
        return ids
    }

    public static func preferredLatestThreadId(for bot: LunaMausBot) -> String {
        if let newestActive = bot.sortedTasks.first(where: { !$0.isArchivedOrClosed && !$0.threadId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.threadId {
            return newestActive
        }
        if let main = bot.mainThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !main.isEmpty {
            return main
        }
        if let newestAny = bot.sortedTasks.first(where: { !$0.threadId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.threadId {
            return newestAny
        }
        return bot.activeThreadId
    }

    public static func resolveThreadId(
        for bot: LunaMausBot,
        requestedThreadId: String?,
        currentSelectedThreadId: String?
    ) -> String {
        let known = ownedThreadIds(for: bot)
        if let req = requestedThreadId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !req.isEmpty,
           known.contains(req) {
            return req
        }
        let closedIds = Set(
            (bot.tasks ?? [])
                .filter(\.isArchivedOrClosed)
                .map { $0.threadId.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        if let cur = currentSelectedThreadId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cur.isEmpty,
           known.contains(cur),
           !closedIds.contains(cur) {
            return cur
        }
        return preferredLatestThreadId(for: bot)
    }
}

// MARK: - 员工功能头像预设与本地持久化

public struct LunaBotAvatarPreset: Identifiable, Hashable {
    public let id: String, assetName: String, label: String
}

@MainActor
@Observable
public final class LunaBotAvatarStore {
    public static let shared = LunaBotAvatarStore()
    public static let assetPresets: [LunaBotAvatarPreset] = [
        .init(id: "chief", assetName: "BotAvatar_chief", label: "总管参谋"),
        .init(id: "dev", assetName: "BotAvatar_dev", label: "程序开发"),
        .init(id: "design", assetName: "BotAvatar_design", label: "视觉设计"),
        .init(id: "apple", assetName: "BotAvatar_apple", label: "苹果开发"),
        .init(id: "ops", assetName: "BotAvatar_ops", label: "设备运维"),
        .init(id: "finance", assetName: "BotAvatar_finance", label: "财务经营"),
        .init(id: "research", assetName: "BotAvatar_research", label: "内容调研"),
        .init(id: "daily", assetName: "BotAvatar_daily", label: "日常自动化")
    ]
    public static let symbolPresets: [(symbol: String, label: String)] = [
        ("sparkles", "星光"), ("cpu.fill", "芯片"), ("paintbrush.fill", "画笔"), ("iphone", "移动"),
        ("server.rack", "服务"), ("chart.line.uptrend.xyaxis", "数据"), ("doc.text.magnifyingglass", "调研"), ("clock.arrow.circlepath", "定时")
    ]
    public static let emojiPresets: [String] = ["✨", "💻", "🎨", "📱", "🛠️", "📊", "🔍", "⚡️"]

    private static let assetMatchRules: [([String], String)] = [
        (["ios", "macos", "testflight", "苹果"], "BotAvatar_apple"),
        (["设计", "ui", "ux", "视觉", "图标"], "BotAvatar_design"),
        (["财务", "经营", "erp", "对账"], "BotAvatar_finance"),
        (["运维", "服务器", "网络", "中转"], "BotAvatar_ops"),
        (["调研", "内容", "知识", "文章"], "BotAvatar_research"),
        (["巡检", "定时", "自动化", "日常"], "BotAvatar_daily"),
        (["开发", "全栈", "代码", "程序"], "BotAvatar_dev"),
        (["总管", "参谋", "chief"], "BotAvatar_chief")
    ]

    private let defaultsKey = "luna.botAvatarOverrides.v1"
    public private(set) var overrides: [String: String] = [:]

    private init() {
        overrides = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
    }

    public func overrideValue(for botId: String) -> String? {
        let raw = overrides[botId]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    public func setOverride(_ value: String?, for botId: String) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        overrides[botId] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(overrides, forKey: defaultsKey)
        LunaICloudSyncService.shared.markLocalSectionChanged("botAvatarOverrides")
    }

    public func applySyncedOverrides(_ next: [String: String]) {
        guard overrides != next else { return }
        overrides = next
        UserDefaults.standard.set(overrides, forKey: defaultsKey)
    }

    public func resolvedAssetName(for bot: LunaMausBot) -> String? {
        if let custom = overrideValue(for: bot.id) {
            return custom.hasPrefix("asset:") ? "BotAvatar_\(custom.dropFirst(6))" : nil
        }
        if bot.chiefOfStaff == true { return "BotAvatar_chief" }
        let combined = "\(bot.name) \(bot.title ?? "") \(bot.description ?? "")".lowercased()
        return Self.assetMatchRules.first { $0.0.contains(where: combined.contains) }?.1
    }

    public func resolvedEmoji(for bot: LunaMausBot) -> String? {
        guard let custom = overrideValue(for: bot.id), custom.hasPrefix("emoji:") else { return nil }
        let e = String(custom.dropFirst(6))
        return e.isEmpty ? nil : e
    }

    public func resolvedSymbol(for bot: LunaMausBot) -> String {
        if let custom = overrideValue(for: bot.id), custom.hasPrefix("sf:") {
            let sym = String(custom.dropFirst(3))
            if !sym.isEmpty { return sym }
        }
        return bot.avatarSymbol
    }
}

public struct LunaMausDigestTool: Codable, Hashable, Identifiable {
    public var name: String, count: Int?, failed: Int?, sample: String?
    public var id: String { "\(name)-\(count ?? 0)-\(sample ?? "")" }
}

public struct LunaMausDigestFiles: Codable, Hashable {
    public var changed: [String]?, added: [String]?, deleted: [String]?
    public var totalCount: Int { (changed?.count ?? 0) + (added?.count ?? 0) + (deleted?.count ?? 0) }
}

public struct LunaMausDigest: Codable, Hashable {
    public var turnId: String?, durationMs: Double?, tools: [LunaMausDigestTool]?, toolCalls: Int?, files: LunaMausDigestFiles?

    public var summaryLabel: String {
        let totalSteps = max(toolCalls ?? 0, tools?.reduce(0) { $0 + max($1.count ?? 1, 1) } ?? 0)
        var parts: [String] = [
            totalSteps > 0 ? "完成了 \(totalSteps) 步操作"
                : ((files?.totalCount ?? 0) > 0 ? "改动了 \(files!.totalCount) 个文件" : "已完成处理")
        ]
        if let ms = durationMs, ms >= 1000 {
            let secs = Int((ms / 1000.0).rounded())
            parts.append(secs < 60 ? "\(secs)秒" : "\(secs / 60)分\(String(format: "%02d", secs % 60))秒")
        }
        return parts.joined(separator: " · ")
    }
}

public struct LunaMausAttachment: Identifiable, Codable, Hashable, Sendable {
    public var kind: String?, path: String?, name: String?, mime: String?, mimeType: String?
    public var isImage: Bool?, size: Int?, url: String?, downloadUrl: String?, thumbUrl: String?
    public var width: Int?, height: Int?

    public var id: String { "\(kind ?? "att"):\(url ?? path ?? name ?? UUID().uuidString)" }
    public var resolvedName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        if let p = path, !p.isEmpty { return (p as NSString).lastPathComponent }
        if let u = url, !u.isEmpty { return (u as NSString).lastPathComponent }
        return "附件"
    }
    public var resolvedMime: String { (mimeType ?? mime ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    public var resolvedIsImage: Bool {
        if let isImage { return isImage }
        return (kind ?? "").lowercased() == "image" || resolvedMime.hasPrefix("image/")
            || ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"].contains((resolvedName as NSString).pathExtension.lowercased())
    }
    public var resolvedIsVideo: Bool {
        (kind ?? "").lowercased() == "video" || resolvedMime.hasPrefix("video/")
            || ["mp4", "mov", "m4v", "webm", "mkv", "avi"].contains((resolvedName as NSString).pathExtension.lowercased())
    }
    public var resolvedThumbURL: String? {
        let c = (thumbUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }
    public var resolvedRelativeOrFullURL: String? {
        let c = (url ?? downloadUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.isEmpty { return c }
        guard let p = path, !p.isEmpty else { return nil }
        let file = (p as NSString).lastPathComponent
        return "/api/attachments/\(file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file)"
    }
}

public struct LunaMausCompaction: Codable, Hashable {
    public var summary: String?, firstKeptId: String?, foldedThroughId: String?, tokensBefore: Int?, by: String?, fresh: Bool?

    public init(summary: String? = nil, firstKeptId: String? = nil, foldedThroughId: String? = nil, tokensBefore: Int? = nil, by: String? = nil, fresh: Bool? = nil) {
        self.summary = summary; self.firstKeptId = firstKeptId; self.foldedThroughId = foldedThroughId
        self.tokensBefore = tokensBefore; self.by = by; self.fresh = fresh
    }

    public var estimatedTokensAfter: Int {
        if fresh == true { return 0 }
        let trimmed = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? 0 : max(Int((Double(trimmed.utf8.count) / 3.0).rounded()) + 800, 1000)
    }
}

public struct LunaMausMessage: Identifiable, Codable, Hashable {
    public var id: String, at: Double?, role: String, kind: String?, text: String?, displayTextOverride: String?
    public var attachments: [LunaMausAttachment]?, turnId: String?, sentInTurn: String?, turnTerminal: Bool?, turnSucceeded: Bool?
    public var digest: LunaMausDigest?, compaction: LunaMausCompaction?, engineCompaction: Bool?, widget: LunaWidgetPayload?
    public var widgetId: String?
    public var thinking: String?, reasoning: String?

    enum CodingKeys: String, CodingKey {
        case id, at, role, kind, text, attachments, turnId, sentInTurn, turnTerminal, turnSucceeded, digest, compaction, engineCompaction, widget, widgetId, thinking, reasoning
        case widgetIdSnake = "widget_id"
        case displayTextOverride = "displayText"
    }

    public init(
        id: String, at: Double? = nil, role: String, kind: String? = nil, text: String? = nil,
        displayTextOverride: String? = nil, attachments: [LunaMausAttachment]? = nil, turnId: String? = nil,
        sentInTurn: String? = nil, turnTerminal: Bool? = nil, turnSucceeded: Bool? = nil, digest: LunaMausDigest? = nil,
        compaction: LunaMausCompaction? = nil, engineCompaction: Bool? = nil, widget: LunaWidgetPayload? = nil,
        widgetId: String? = nil, thinking: String? = nil, reasoning: String? = nil
    ) {
        self.id = id; self.at = at; self.role = role; self.kind = kind; self.text = text
        self.displayTextOverride = displayTextOverride; self.attachments = attachments; self.turnId = turnId
        self.sentInTurn = sentInTurn; self.turnTerminal = turnTerminal; self.turnSucceeded = turnSucceeded; self.digest = digest
        self.compaction = compaction; self.engineCompaction = engineCompaction; self.widget = widget
        self.widgetId = widgetId; self.thinking = thinking; self.reasoning = reasoning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        at = try c.decodeIfPresent(Double.self, forKey: .at)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        displayTextOverride = try c.decodeIfPresent(String.self, forKey: .displayTextOverride)
        attachments = try c.decodeIfPresent([LunaMausAttachment].self, forKey: .attachments)
        turnId = try c.decodeIfPresent(String.self, forKey: .turnId)
        sentInTurn = try c.decodeIfPresent(String.self, forKey: .sentInTurn)
        turnTerminal = try c.decodeIfPresent(Bool.self, forKey: .turnTerminal)
        turnSucceeded = try c.decodeIfPresent(Bool.self, forKey: .turnSucceeded)
        digest = try c.decodeIfPresent(LunaMausDigest.self, forKey: .digest)
        compaction = try c.decodeIfPresent(LunaMausCompaction.self, forKey: .compaction)
        engineCompaction = try c.decodeIfPresent(Bool.self, forKey: .engineCompaction)
        widget = try c.decodeIfPresent(LunaWidgetPayload.self, forKey: .widget)
        let camelWidgetId = try c.decodeIfPresent(String.self, forKey: .widgetId)
        let snakeWidgetId = try c.decodeIfPresent(String.self, forKey: .widgetIdSnake)
        widgetId = camelWidgetId ?? snakeWidgetId
        thinking = try c.decodeIfPresent(String.self, forKey: .thinking)
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(at, forKey: .at)
        try c.encode(role, forKey: .role)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(displayTextOverride, forKey: .displayTextOverride)
        try c.encodeIfPresent(attachments, forKey: .attachments)
        try c.encodeIfPresent(turnId, forKey: .turnId)
        try c.encodeIfPresent(sentInTurn, forKey: .sentInTurn)
        try c.encodeIfPresent(turnTerminal, forKey: .turnTerminal)
        try c.encodeIfPresent(turnSucceeded, forKey: .turnSucceeded)
        try c.encodeIfPresent(digest, forKey: .digest)
        try c.encodeIfPresent(compaction, forKey: .compaction)
        try c.encodeIfPresent(engineCompaction, forKey: .engineCompaction)
        try c.encodeIfPresent(widget, forKey: .widget)
        try c.encodeIfPresent(widgetId, forKey: .widgetId)
        try c.encodeIfPresent(thinking, forKey: .thinking)
        try c.encodeIfPresent(reasoning, forKey: .reasoning)
    }

    /// 统一回合标识：attach_file 独立消息在 OpenMausBot 中写入 sentInTurn 而非 turnId
    public var effectiveTurnId: String? {
        if let t = turnId?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if let s = sentInTurn?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        return nil
    }

    /// 交互卡片去重唯一键：优先取显式 widgetId（消息级/payload级/根节点ID），否则回退为消息 ID
    public var effectiveWidgetDeduplicationKey: String {
        for candidate in [widgetId, widget?.widgetId, widget?.root?.nodeId] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return "wid:\(trimmed)"
            }
        }
        return "msg:\(id)"
    }

    /// 交互卡片修订号（同 widget_id 去重时优先保留较新修订）
    public var effectiveWidgetRevision: Int {
        widget?.rev ?? 0
    }

    public var isUser: Bool { role == "user" }
    public var isCompaction: Bool { (kind ?? "").lowercased() == "compaction" || compaction != nil }
    public var isWidget: Bool { (kind ?? "").lowercased() == "widget" || widget != nil }
    public var displayText: String { (displayTextOverride ?? text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    public var hasVisibleContent: Bool {
        isCompaction || isWidget || !displayText.isEmpty || !(attachments ?? []).isEmpty || !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var thinkingText: String? {
        let raw = (thinking ?? reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }
    public var createdDate: Date {
        guard let ms = at, ms > 0 else { return Date() }
        return Date(timeIntervalSince1970: ms / 1000.0)
    }
}

public struct LunaMausJobConversation: Codable, Hashable {
    public var busy: Bool?, activity: String?, queued: Int?
}

public struct LunaMausJobCounts: Codable, Hashable {
    public var queued: Int?, running: Int?, waiting: Int?, needsInput: Int?, completed: Int?, failed: Int?
}

public struct LunaMausJobSnapshot: Codable, Hashable {
    public var threadId: String?, state: String?, reason: String?, conversation: LunaMausJobConversation?, counts: LunaMausJobCounts?

    public var isAwaitingUserConfirmation: Bool {
        if (counts?.needsInput ?? 0) > 0 { return true }
        let st = (state ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let act = (conversation?.activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return LunaMausTask.awaitingUserStates.contains(st) || LunaMausTask.awaitingUserStates.contains(act)
    }
    public var isInterrupted: Bool {
        if conversation?.busy == true || (counts?.running ?? 0) > 0 || isAwaitingUserConfirmation { return false }
        let st = (state ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if LunaMausTask.interruptedStates.contains(st) { return true }
        let act = (conversation?.activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if LunaMausTask.interruptedStates.contains(act) { return true }
        let r = (reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !r.isEmpty && (r.contains("restart") || r.contains("cancelled") || r.contains("canceled") || r.contains("stalled") || r.contains("interrupted") || r.contains("重启") || r.contains("中断")) {
            return ["", "idle", "stuck", "failed", "error"].contains(st)
        }
        return false
    }
    public var isActive: Bool {
        if isAwaitingUserConfirmation || isInterrupted { return false }
        if conversation?.busy == true { return true }
        let st = (state ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (!st.isEmpty && !["idle", "done", "completed", "finished", "error", "failed", "cancelled", "canceled", "stopped", "stalled", "interrupted"].contains(st))
            || (counts?.running ?? 0) > 0
            || (counts?.queued ?? 0) > 0
    }
    public var statusText: String {
        if let running = counts?.running, running > 0 { return "正在推进 \(running) 项操作…" }
        if let act = conversation?.activity, !act.isEmpty, act.lowercased() != "idle" {
            return LunaFriendlyActionTranslator.translateActivity(act)
        }
        return isActive ? "正在整理思路…" : "在线待命"
    }
}

struct MausBotsEnvelope: Decodable { let bots: [LunaMausBot]? }
struct MausMessagesEnvelope: Decodable {
    let messages: [LunaMausMessage]?
    let boardSummary: LunaMausBoardSummary?
    let hasMore: Bool?
    let nextBeforeId: String?
    let oldestId: String?
    let totalCount: Int?
}

public struct LunaMausBotSkill: Identifiable, Codable, Hashable, Sendable {
    public var name: String, description: String?, enabled: Bool, origin: String?, allBots: Bool?, editable: Bool?
    public var id: String { name }
    public var isProjectSkill: Bool { origin == "project" }
    public var isToggleable: Bool { origin != "project" }
    public var isSharedAcrossBots: Bool { allBots == true }
    public var shortDescription: String {
        let raw = (description ?? "").replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "已挂载的专项能力" : raw
    }

    public init(name: String, description: String? = nil, enabled: Bool = true, origin: String? = nil, allBots: Bool? = nil, editable: Bool? = nil) {
        self.name = name; self.description = description; self.enabled = enabled
        self.origin = origin; self.allBots = allBots; self.editable = editable
    }

    private enum CodingKeys: String, CodingKey { case name, description, enabled, origin, allBots, editable }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        allBots = try c.decodeIfPresent(Bool.self, forKey: .allBots)
        editable = try c.decodeIfPresent(Bool.self, forKey: .editable)
    }
}

struct MausBotSkillsEnvelope: Decodable { let skills: [LunaMausBotSkill]? }
struct MausBotSkillUpdateEnvelope: Decodable { let skill: LunaMausBotSkill? }
