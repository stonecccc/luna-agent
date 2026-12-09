import Foundation
import Observation
import SwiftUI

/// macOS 桌面阅读字号三档预设（与 `AppRouter.macFontScale` 双向绑定）
public enum MacFontSizePreset: String, CaseIterable, Identifiable {
    case standard    // 1.00x · 标准（正文 15pt）
    case large       // 1.12x · 偏大（正文 16.8pt）
    case comfortable // 1.25x · 舒适大字（正文 18.8pt）

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .standard: return "标准"
        case .large: return "偏大"
        case .comfortable: return "舒适大字"
        }
    }
    public var scale: Double {
        switch self {
        case .standard: return 1.00
        case .large: return 1.12
        case .comfortable: return 1.25
        }
    }
    public static func nearest(for scale: Double) -> MacFontSizePreset {
        if scale >= 1.18 { return .comfortable }
        if scale >= 1.06 { return .large }
        return .standard
    }
}

/// 独立应用导航路由状态（@Observable 属性级订阅，避免切换 Tab 触发全树重绘）
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var selectedTab: LunaTab = .inbox
    var selectedOfficeId: String? = nil
    var showRootQRScanner: Bool = false
    var showMacPairQRSheet: Bool = false
    var showGlobalSettingsSheet: Bool = false
    var showVoiceDiarySheet: Bool = false
    var showNotificationCenter: Bool = false
    var notificationInitialFilter: LunaNotificationFilter = .all

    // MARK: - macOS 原生桌面交互路由状态
    var showQuickSwitcher: Bool = false
    var showMacCreateBotSheet: Bool = false
    var pendingMacSettingsSection: String? = nil
    var selectedMacBotId: String? = nil
    var pendingMacBotThreadId: String? = nil
    var macBotSessionNonce: Int = 0
    var showChatInspector: Bool = false
    var macBoardSearchFocusNonce: Int = 0
    var macBoardRefreshNonce: Int = 0
    var macBoardToggleDetailNonce: Int = 0
    var macBoardLayoutToggleNonce: Int = 0
    var pendingMacBoardDisplayMode: LunaBoardDisplayMode? = nil
    var macBoardDisplayModeNonce: Int = 0
    private static let lastThreadByBotKey = "luna.mac.lastSelectedThreadIdByBot.v1"
    var lastSelectedThreadIdByBot: [String: String] = {
        (UserDefaults.standard.dictionary(forKey: "luna.mac.lastSelectedThreadIdByBot.v1") as? [String: String]) ?? [:]
    }() {
        didSet {
            UserDefaults.standard.set(lastSelectedThreadIdByBot, forKey: Self.lastThreadByBotKey)
        }
    }

    func rememberMacThread(_ threadId: String, for botId: String) {
        let cleanedBot = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedThread = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBot.isEmpty, !cleanedThread.isEmpty else { return }
        if lastSelectedThreadIdByBot[cleanedBot] != cleanedThread {
            lastSelectedThreadIdByBot[cleanedBot] = cleanedThread
        }
    }

    func lastRememberedMacThread(for botId: String) -> String? {
        let cleaned = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return lastSelectedThreadIdByBot[cleaned]
    }

    private static let macReturnSendsKey = "luna.mac.returnSendsMessage.v1"
    var macReturnSendsMessage: Bool = {
        if UserDefaults.standard.object(forKey: "luna.mac.returnSendsMessage.v1") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "luna.mac.returnSendsMessage.v1")
    }() {
        didSet {
            UserDefaults.standard.set(macReturnSendsMessage, forKey: Self.macReturnSendsKey)
        }
    }

    private static let macFontScaleKey = "luna.mac.fontScale.v1"
    static let macFontScaleMin: Double = 0.95
    static let macFontScaleMax: Double = 1.35
    static let macFontScaleStep: Double = 0.06

    var macFontScale: Double = {
        let saved = UserDefaults.standard.double(forKey: "luna.mac.fontScale.v1")
        guard saved > 0 else { return 1.0 }
        return min(max(saved, 0.95), 1.35)
    }() {
        didSet {
            let clamped = min(max(macFontScale, Self.macFontScaleMin), Self.macFontScaleMax)
            if abs(clamped - macFontScale) > 0.0001 {
                macFontScale = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.macFontScaleKey)
        }
    }

    var macFontSizePreset: MacFontSizePreset {
        get { MacFontSizePreset.nearest(for: macFontScale) }
        set { macFontScale = newValue.scale }
    }

    func zoomInMacFont() {
        macFontScale = min(Self.macFontScaleMax, (macFontScale + Self.macFontScaleStep).rounded(toPlaces: 2))
    }

    func zoomOutMacFont() {
        macFontScale = max(Self.macFontScaleMin, (macFontScale - Self.macFontScaleStep).rounded(toPlaces: 2))
    }

    func resetMacFontScale() {
        macFontScale = 1.0
    }

    func openNewConversationOrTask(store: LunaStore? = nil) {
        let targetStore = store ?? boundStore
        if selectedTab == .board {
            pendingOpenBoardCreateSheet = true
            boardNavigationNonce &+= 1
        } else {
            selectedMacBotId = LunaMausBotStore.shared.primaryBot?.id
            openPrimarySession(threadId: nil, store: targetStore)
            pendingComposerFocusNonce &+= 1
        }
    }

    func selectMacBot(_ botId: String?, store: LunaStore? = nil) {
        selectedMacBotId = botId
        selectedTab = .inbox
        (store ?? boundStore)?.selectedTab = .inbox
    }

    func openMacBotSession(botId: String, threadId: String?, store: LunaStore? = nil) {
        let cleaned = threadId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetTid = (cleaned?.isEmpty == false) ? cleaned : nil
        selectedMacBotId = botId
        pendingMacBotThreadId = targetTid
        if let primaryId = LunaMausBotStore.shared.primaryBot?.id, primaryId == botId {
            pendingPrimaryThreadId = targetTid
            primaryNavigationNonce &+= 1
        }
        macBotSessionNonce &+= 1
        selectedTab = .inbox
        (store ?? boundStore)?.selectedTab = .inbox
    }

    func selectMacBoardDisplayMode(_ mode: LunaBoardDisplayMode, store: LunaStore? = nil) {
        pendingMacBoardDisplayMode = mode
        macBoardDisplayModeNonce &+= 1
        selectedTab = .board
        (store ?? boundStore)?.selectedTab = .board
    }

    var pendingPrimaryThreadId: String? = nil
    var primaryNavigationNonce: Int = 0
    var pendingBoardItem: LunaMausUnifiedBoardItem? = nil
    var boardNavigationNonce: Int = 0
    var pendingHighlightWidgetBotId: String? = nil
    var pendingHighlightWidgetMessageId: String? = nil
    var pendingHighlightWidgetThreadId: String? = nil
    var widgetHighlightNonce: Int = 0

    // MARK: - App Intents / 侧面操作按钮 / Siri 一键直达路由状态
    var pendingComposerFocusNonce: Int = 0
    var pendingVoiceCallNonce: Int = 0
    var pendingComposerPrefillText: String? = LunaPendingIntentDraftStore.peek()
    var pendingOpenBoardCreateSheet: Bool = false
    var pendingBoardCreateTitle: String = ""
    var pendingBoardCreateDescription: String = ""
    var pendingBoardCreateDefaultColumn: LunaMausBoardColumn = .todo
    var pendingBoardFilterNeedsAttention: Bool = false

    private var hiddenTabBarIds: Set<UUID> = []
    var isCustomTabBarHidden: Bool { !hiddenTabBarIds.isEmpty }

    func pushHideRootTabBar(_ token: UUID) { hiddenTabBarIds.insert(token) }
    func popHideRootTabBar(_ token: UUID) { hiddenTabBarIds.remove(token) }

    private var activeTaskDetailTokens: Set<UUID> = []
    var isTaskDetailActive: Bool { !activeTaskDetailTokens.isEmpty }

    func pushActiveTaskDetail(_ token: UUID) { activeTaskDetailTokens.insert(token) }
    func popActiveTaskDetail(_ token: UUID) { activeTaskDetailTokens.remove(token) }

    var pendingHandoffPayload: LunaHandoffPayload? = nil

    @ObservationIgnored weak var boundStore: LunaStore?

    func bind(store: LunaStore) { boundStore = store }

    func openPrimarySession(threadId: String?, store: LunaStore? = nil) {
        let cleaned = threadId?.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingPrimaryThreadId = (cleaned?.isEmpty == false) ? cleaned : nil
        primaryNavigationNonce &+= 1
        selectedTab = .inbox
    }

    func openBoardTask(_ item: LunaMausUnifiedBoardItem, store: LunaStore? = nil) {
        pendingBoardItem = item
        boardNavigationNonce &+= 1
        selectedTab = .board
    }

    func openNotificationCenter(filter: LunaNotificationFilter = .all) {
        notificationInitialFilter = filter
        showNotificationCenter = true
    }

    func toggleNotificationCenter() {
        if showNotificationCenter {
            showNotificationCenter = false
        } else {
            openNotificationCenter(filter: .all)
        }
    }

    func openPendingWidget(botId: String, threadId: String, widgetMessageId: String?, isPrimary: Bool, store: LunaStore? = nil) {
        let cleanedBotId = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingHighlightWidgetBotId = cleanedBotId.isEmpty ? nil : cleanedBotId
        pendingHighlightWidgetMessageId = (widgetMessageId?.isEmpty == false) ? widgetMessageId : nil
        pendingHighlightWidgetThreadId = threadId.isEmpty ? nil : threadId
        widgetHighlightNonce &+= 1
        openTaskRoute(botId: botId, threadId: threadId.isEmpty ? nil : threadId, isPrimary: isPrimary, store: store)
    }

    func matchesPendingWidgetHighlight(botId: String) -> Bool {
        guard let targetBotId = pendingHighlightWidgetBotId, !targetBotId.isEmpty else {
            return false
        }
        return targetBotId == botId
    }

    func clearPendingWidgetHighlight() {
        pendingHighlightWidgetBotId = nil
        pendingHighlightWidgetMessageId = nil
        pendingHighlightWidgetThreadId = nil
    }

    func openTaskRoute(botId: String, threadId: String?, isPrimary: Bool, store: LunaStore? = nil) {
        let maus = LunaMausBotStore.shared
        let targetStore = store ?? boundStore
        if isPrimary { openPrimarySession(threadId: threadId, store: targetStore); return }
        if let bot = maus.bots.first(where: { $0.id == botId }) {
            if maus.isPrimaryBot(bot) { openPrimarySession(threadId: threadId, store: targetStore); return }
            openBoardTask(LunaBotLinkResolver.boardItem(for: bot, threadId: threadId, in: maus), store: targetStore)
            return
        }
        targetStore?.selectedTab = .board
        selectedTab = .board
    }

    func applyIntentRoute(_ route: LunaAppIntentRoute, store: LunaStore? = nil) {
        let targetStore = store ?? boundStore
        switch route {
        case .askLuna(let message, let startVoice):
            openPrimarySession(threadId: nil, store: targetStore)
            if let cleaned = LunaAppIntentFormatter.cleanedText(message) {
                pendingComposerPrefillText = cleaned
                LunaPendingIntentDraftStore.save(cleaned)
                pendingComposerFocusNonce &+= 1
            } else if startVoice {
                pendingVoiceCallNonce &+= 1
            } else {
                pendingComposerFocusNonce &+= 1
            }

        case .checkProgress(let filterNeedsAttention):
            pendingBoardItem = nil
            pendingOpenBoardCreateSheet = false
            pendingBoardFilterNeedsAttention = filterNeedsAttention
            boardNavigationNonce &+= 1
            targetStore?.selectedTab = .board
            selectedTab = .board

        case .createQuickNote(let content, let kind):
            if let payload = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: content, kind: kind) {
                pendingBoardCreateTitle = payload.title
                pendingBoardCreateDescription = payload.detail
            } else {
                pendingBoardCreateTitle = ""
                pendingBoardCreateDescription = ""
            }
            pendingBoardCreateDefaultColumn = .todo
            pendingOpenBoardCreateSheet = true
            pendingBoardFilterNeedsAttention = false
            boardNavigationNonce &+= 1
            targetStore?.selectedTab = .board
            selectedTab = .board

        case .voiceDiary:
            #if os(iOS)
            PersonalAssistantStore.shared.selectedSection = .diary
            showVoiceDiarySheet = true
            #else
            openPrimarySession(threadId: nil, store: targetStore)
            pendingComposerFocusNonce &+= 1
            #endif
        }
    }

    /// 消费并清除待回填的 Siri / 快捷指令待发草稿（仅在主对话框真正拿到文本回填输入框时调用）
    func consumePendingComposerPrefill() -> String? {
        let draft = LunaAppIntentFormatter.cleanedText(pendingComposerPrefillText)
            ?? LunaPendingIntentDraftStore.peek()
        pendingComposerPrefillText = nil
        LunaPendingIntentDraftStore.clear()
        return draft
    }

    /// 配对连上电脑或冷启动拉取 Bots 完成后，自动将持久化的待发草稿恢复到主对话框输入框
    func restorePendingDraftIfReady(store: LunaStore? = nil) {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured, maus.primaryBot != nil else { return }
        guard let draft = LunaAppIntentFormatter.cleanedText(pendingComposerPrefillText)
            ?? LunaPendingIntentDraftStore.peek() else { return }
        pendingComposerPrefillText = draft
        pendingComposerFocusNonce &+= 1
        if selectedTab != .inbox {
            openPrimarySession(threadId: nil, store: store ?? boundStore)
        }
    }

    /// 处理来自另一台 Apple 设备的 Handoff 接力活动
    @discardableResult
    func handleHandoffActivity(_ activity: NSUserActivity, store: LunaStore? = nil) -> Bool {
        guard let payload = LunaHandoffCodec.decode(activity) else { return false }
        return applyHandoffPayload(payload, store: store, allowDeferWhenLoading: true)
    }

    /// 冷启动拉取 Bots 完成后自动兑现尚未完成的 Handoff 接力跳转
    func consumePendingHandoffIfReady(store: LunaStore? = nil) {
        guard let payload = pendingHandoffPayload else { return }
        guard !LunaMausBotStore.shared.bots.isEmpty else { return }
        pendingHandoffPayload = nil
        _ = applyHandoffPayload(payload, store: store, allowDeferWhenLoading: false)
    }

    @discardableResult
    func applyHandoffPayload(_ payload: LunaHandoffPayload, store: LunaStore? = nil, allowDeferWhenLoading: Bool = true) -> Bool {
        let maus = LunaMausBotStore.shared
        let targetStore = store ?? boundStore
        let decision = LunaHandoffCodec.resolveRoute(for: payload)

        switch decision {
        case .switchTab(let rawValue):
            pendingHandoffPayload = nil
            let tab = LunaTab(rawValue: rawValue) ?? .inbox
            targetStore?.selectedTab = tab
            selectedTab = tab
            return true

        case .openPrimaryChat(let threadId):
            openPrimarySession(threadId: threadId, store: targetStore)
            if allowDeferWhenLoading && maus.isConfigured && maus.bots.isEmpty {
                pendingHandoffPayload = payload
            } else {
                pendingHandoffPayload = nil
            }
            return true

        case .openTask(let botId, let threadId, let itemId):
            if allowDeferWhenLoading && maus.isConfigured && maus.bots.isEmpty {
                pendingHandoffPayload = payload
                targetStore?.selectedTab = .board
                selectedTab = .board
                return true
            }
            let allItems = maus.boardItems(includePrimaryBot: true)
            if let itemId, let matched = allItems.first(where: { $0.id == itemId }) {
                pendingHandoffPayload = nil
                openBoardTask(matched, store: targetStore)
                return true
            }
            if let threadId, let matched = allItems.first(where: { $0.threadId == threadId }) {
                pendingHandoffPayload = nil
                if payload.kind == .chat, let b = matched.bot, maus.isPrimaryBot(b) {
                    openPrimarySession(threadId: threadId, store: targetStore)
                } else {
                    openBoardTask(matched, store: targetStore)
                }
                return true
            }
            if let botId, let bot = maus.bots.first(where: { $0.id == botId }) {
                pendingHandoffPayload = nil
                if maus.isPrimaryBot(bot) {
                    openPrimarySession(threadId: threadId, store: targetStore)
                } else {
                    openBoardTask(LunaBotLinkResolver.boardItem(for: bot, threadId: threadId, in: maus), store: targetStore)
                }
                return true
            }
            pendingHandoffPayload = nil
            targetStore?.selectedTab = .board
            selectedTab = .board
            return true
        }
    }
}

// MARK: - 主会话 ↔ 子 Bot 会话双向一键互跳模型与解析器

public struct LunaBotJumpTarget: Identifiable, Hashable {
    public let id: String
    public let bot: LunaMausBot
    public let threadId: String?
    public let taskTitle: String
    public let isWorking: Bool
    public let isPrimaryReturn: Bool
    public let boardItem: LunaMausUnifiedBoardItem?

    public init(bot: LunaMausBot, threadId: String?, taskTitle: String, isWorking: Bool, isPrimaryReturn: Bool = false, boardItem: LunaMausUnifiedBoardItem? = nil) {
        let tid = (threadId?.isEmpty == false) ? threadId! : bot.activeThreadId
        self.id = "\(isPrimaryReturn ? "parent" : "jump"):\(bot.id):\(tid)"
        self.bot = bot; self.threadId = tid; self.taskTitle = taskTitle
        self.isWorking = isWorking; self.isPrimaryReturn = isPrimaryReturn; self.boardItem = boardItem
    }

    public var primaryReturnLabel: String { "返回主会话 · \(bot.name)" }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let divisor = pow(10.0, Double(places))
        return (self * divisor).rounded() / divisor
    }
}

@MainActor
public enum LunaBotLinkResolver {
    private static let hashtagRegex = try? NSRegularExpression(pattern: #"#([^\s#，。！？、；：,\.!?;:\)\]\】\》"'`\n]{2,40})"#)

    private final class TargetsCacheBox: NSObject {
        let targets: [LunaBotJumpTarget]
        init(_ targets: [LunaBotJumpTarget]) { self.targets = targets }
    }

    private static let messageTargetsCache: NSCache<NSString, TargetsCacheBox> = {
        let c = NSCache<NSString, TargetsCacheBox>(); c.countLimit = 400; c.totalCostLimit = 2 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "router.messageTargets", cache: c)
        return c
    }()

    public static func boardItem(for bot: LunaMausBot, threadId: String?, in maus: LunaMausBotStore) -> LunaMausUnifiedBoardItem {
        let preferredSub = maus.resolvedWorkingThreadId(for: bot)
        let resolvedTid: String = {
            if let tid = threadId, !tid.isEmpty {
                let isEmptyMain = tid == bot.activeThreadId && !maus.isPrimaryBot(bot)
                    && (LunaWorkNoiseFilter.isEmptyGreetingOnlyThread(messages: maus.messagesByThread[tid] ?? [])
                        || (preferredSub != nil && preferredSub != tid && (maus.messagesByThread[tid] ?? []).isEmpty))
                if !isEmptyMain { return tid }
            }
            return (preferredSub?.isEmpty == false ? preferredSub! : bot.activeThreadId)
        }()
        let existing = maus.boardItems(includePrimaryBot: true)
        if let exact = existing.first(where: { $0.threadId == resolvedTid }) { return exact }
        if let byBot = existing.first(where: { $0.bot?.id == bot.id && $0.threadId == preferredSub }) { return byBot }

        let task = bot.tasks?.first(where: { $0.threadId == resolvedTid })
        let rawTitle = (task?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let awaitingConfirm = maus.isThreadAwaitingUserConfirmation(task, threadId: resolvedTid, in: bot)
        let working = !awaitingConfirm && ((maus.jobByThread[resolvedTid]?.isActive == true) || (resolvedTid == preferredSub && bot.isWorking))
        return LunaMausUnifiedBoardItem(
            id: "jump-thread:\(resolvedTid)", title: rawTitle.isEmpty ? "\(bot.name) · 会话" : rawTitle,
            subtitle: bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)",
            column: awaitingConfirm ? .inReview : (working ? .inProgress : .done), priority: (awaitingConfirm || working) ? .high : .medium,
            bot: bot, threadId: resolvedTid, isWorking: working, needsAttention: awaitingConfirm,
            updatedAtMs: task?.updatedAt ?? task?.createdAt ?? Date().timeIntervalSince1970 * 1000.0,
            source: .botThread(bot: bot, threadId: resolvedTid, isMainThread: resolvedTid == bot.activeThreadId)
        )
    }

    public static func resolveParentMainTarget(currentBot: LunaMausBot?, currentThreadId: String?, task: LunaMausTask?, card: LunaMausBoardCard?, in maus: LunaMausBotStore) -> LunaBotJumpTarget? {
        if let currentBot, maus.isPrimaryBot(currentBot) { return nil }
        let delegatorId = task?.delegatedByBotId ?? card?.delegatedByBotId
        let parentBot = delegatorId.flatMap { id in id.isEmpty ? nil : maus.bots.first(where: { $0.id == id }) } ?? maus.primaryBot
        guard let parentBot, currentBot?.id != parentBot.id else { return nil }

        let parentTid = task?.parentThreadId ?? card?.parentThreadId
        let resolvedTid = (parentTid?.isEmpty == false) ? parentTid! : parentBot.activeThreadId
        let rawTitle = parentBot.tasks?.first(where: { $0.threadId == resolvedTid })?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = (!rawTitle.isEmpty && rawTitle.lowercased() != "new thread" && rawTitle != "新对话") ? rawTitle : ""
        return LunaBotJumpTarget(bot: parentBot, threadId: resolvedTid, taskTitle: title, isWorking: parentBot.isWorking, isPrimaryReturn: true, boardItem: nil)
    }

    public static func resolveSessionSubBotTargets(currentBotId: String, currentThreadId: String, in maus: LunaMausBotStore) -> [LunaBotJumpTarget] {
        guard !currentThreadId.isEmpty else { return [] }
        var results: [LunaBotJumpTarget] = []
        var seen = Set<String>()
        for item in maus.boardItems(includePrimaryBot: false) {
            guard let subBot = item.bot else { continue }
            let itemTid = item.threadId ?? subBot.activeThreadId
            if subBot.id == currentBotId && itemTid == currentThreadId { continue }
            let linkedByCard: Bool = { if case .customCard(let c) = item.source { return c.parentThreadId == currentThreadId }; return false }()
            let linkedByTask = item.threadId.flatMap { tid in subBot.tasks?.first(where: { $0.threadId == tid })?.parentThreadId == currentThreadId } ?? false
            guard linkedByCard || linkedByTask, seen.insert("\(subBot.id):\(itemTid)").inserted else { continue }
            results.append(LunaBotJumpTarget(bot: subBot, threadId: itemTid, taskTitle: item.title, isWorking: item.isWorking || maus.jobByThread[itemTid]?.isActive == true, isPrimaryReturn: false, boardItem: item))
        }
        return results
    }

    public static func resolveMessageTargets(message: LunaMausMessage, cleanText: String, digest: LunaMausDigest?, currentBotId: String, currentThreadId: String, in maus: LunaMausBotStore) -> [LunaBotJumpTarget] {
        let cacheKey = "\(maus.botsVersion)|\(maus.boardVersion)|\(currentBotId)|\(currentThreadId)|\(message.id)|\(cleanText.count)|\(cleanText.hashValue)|\(digest?.tools?.count ?? 0)" as NSString
        if let hit = messageTargetsCache.object(forKey: cacheKey) { return hit.targets }

        var results: [LunaBotJumpTarget] = []
        var seen = Set<String>()

        func appendTarget(bot: LunaMausBot, threadId: String?, titleOverride: String? = nil) {
            let tid = (threadId?.isEmpty == false) ? threadId! : bot.activeThreadId
            guard !(bot.id == currentBotId && tid == currentThreadId), seen.insert("\(bot.id):\(tid)").inserted else { return }
            let isPrimary = maus.isPrimaryBot(bot)
            let raw = (titleOverride ?? bot.tasks?.first(where: { $0.threadId == tid })?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (!raw.isEmpty && raw.lowercased() != "new thread" && raw != "新对话") ? raw : (isPrimary ? "" : (bot.title ?? ""))
            let working = (maus.jobByThread[tid]?.isActive == true) || (tid == bot.activeThreadId && bot.isWorking)
            results.append(LunaBotJumpTarget(bot: bot, threadId: tid, taskTitle: title, isWorking: working, isPrimaryReturn: isPrimary, boardItem: isPrimary ? nil : boardItem(for: bot, threadId: tid, in: maus)))
        }

        if !cleanText.isEmpty, let regex = hashtagRegex {
            let ns = cleanText as NSString
            let allItems = maus.boardItems(includePrimaryBot: true)
            for match in regex.matches(in: cleanText, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges >= 2 {
                let tag = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard tag.count >= 2 else { continue }
                let low = tag.lowercased()
                if let item = allItems.first(where: { let t = $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return t == low || t.contains(low) || low.contains(t) }), let bot = item.bot {
                    appendTarget(bot: bot, threadId: item.threadId, titleOverride: item.title); continue
                }
                outer: for bot in maus.bots {
                    for task in bot.sortedTasks {
                        let t = (task.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if t.count >= 2 && (t == low || t.contains(low) || low.contains(t)) {
                            appendTarget(bot: bot, threadId: task.threadId, titleOverride: task.title); break outer
                        }
                    }
                }
            }
        }

        let digestSamples = (digest?.tools ?? []).compactMap(\.sample).joined(separator: "\n")
        let hasCoord = (digest?.tools ?? []).contains { let n = $0.name.lowercased(); return n.contains("coordinate_bots") || n.contains("post_to_thread") }
        let haystack = digestSamples.isEmpty ? cleanText : "\(cleanText)\n\(digestSamples)"
        if !haystack.isEmpty {
            let candidates = maus.bots.filter { $0.id != currentBotId && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 }.sorted { $0.name.count > $1.name.count }
            for bot in candidates {
                let name = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard haystack.localizedCaseInsensitiveContains(name) || (!digestSamples.isEmpty && digestSamples.contains(bot.id)) else { continue }
                let best = selectBestTask(for: bot, parentThreadId: currentThreadId, messageAtMs: message.at)
                appendTarget(bot: bot, threadId: best?.threadId ?? bot.activeThreadId, titleOverride: best?.title)
                if results.count >= 4 { break }
            }
        }

        if hasCoord && results.isEmpty {
            for target in resolveSessionSubBotTargets(currentBotId: currentBotId, currentThreadId: currentThreadId, in: maus).prefix(3) {
                if seen.insert("\(target.bot.id):\(target.threadId ?? target.bot.activeThreadId)").inserted { results.append(target) }
            }
        }

        let finalTargets = Array(results.prefix(4))
        messageTargetsCache.setObject(TargetsCacheBox(finalTargets), forKey: cacheKey, cost: max(128, finalTargets.count * 256))
        return finalTargets
    }

    private static func selectBestTask(for bot: LunaMausBot, parentThreadId: String, messageAtMs: Double?) -> LunaMausTask? {
        let nonMain = bot.sortedTasks.filter { $0.threadId != bot.activeThreadId }
        let pool = nonMain.isEmpty ? bot.sortedTasks : nonMain
        if let matched = pool.first(where: { $0.parentThreadId == parentThreadId }) { return matched }
        if let msgAt = messageAtMs, msgAt > 0,
           let near = pool.compactMap({ task -> (LunaMausTask, Double)? in
               guard let ts = task.updatedAt ?? task.createdAt, ts > 0 else { return nil }
               let diff = abs(ts - msgAt); return diff <= 7_200_000 ? (task, diff) : nil
           }).sorted(by: { $0.1 < $1.1 }).first?.0 { return near }
        return pool.first
    }
}

// MARK: - 双向一键跳转芯片组件

public struct LunaBotJumpChip: View {
    let target: LunaBotJumpTarget
    let action: () -> Void

    public init(target: LunaBotJumpTarget, action: @escaping () -> Void) { self.target = target; self.action = action }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if target.isPrimaryReturn {
                    Image(systemName: "arrow.uturn.backward.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text(target.primaryReturnLabel).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).lineLimit(1)
                } else {
                    Circle().fill(target.isWorking ? LunaColors.warning : LunaColors.success).frame(width: 6, height: 6)
                    Image(systemName: target.bot.avatarSymbol).font(.caption2.weight(.semibold)).foregroundStyle(target.bot.badgeColor)
                    Text(target.bot.name).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    if target.isWorking { Text("· 进行中").font(.caption2).foregroundStyle(LunaColors.warning).lineLimit(1) }
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                    .foregroundStyle(target.isPrimaryReturn ? LunaColors.accent.opacity(0.8) : LunaColors.secondaryText.opacity(0.75))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(target.isPrimaryReturn ? LunaColors.accent.opacity(0.11) : LunaColors.secondaryBackground, in: Capsule())
            .overlay(Capsule().stroke(target.isPrimaryReturn ? LunaColors.accent.opacity(0.28) : target.bot.badgeColor.opacity(0.24), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}

public struct LunaBotJumpChipsRow: View {
    let targets: [LunaBotJumpTarget]
    let onSelect: (LunaBotJumpTarget) -> Void

    public init(targets: [LunaBotJumpTarget], onSelect: @escaping (LunaBotJumpTarget) -> Void) { self.targets = targets; self.onSelect = onSelect }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(targets) { target in LunaBotJumpChip(target: target) { onSelect(target) } }
            }
        }
    }
}
