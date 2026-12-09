import Foundation
import Observation
import SwiftUI

// MARK: - 通知中心聚合中枢（120ms 防抖合流 + 磁盘水位线持久化 + 5 秒撤销快照）

@MainActor
@Observable
public final class LunaNotificationCenterStore {
    public static let shared = LunaNotificationCenterStore()

    private static let cacheFileName = "NotificationCenterCache.json"
    private static let iCloudWatermarksKey = "luna.icloud.notifications.watermarks.v1"
    @ObservationIgnored private var kvObserver: NSObjectProtocol? = nil

    public struct UndoToast: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let message: String
        public let canUndo: Bool
    }

    public struct InlineActionFeedback: Equatable, Sendable {
        public let message: String
        public let isError: Bool
    }

    public private(set) var items: [LunaNotificationItem] = []
    public private(set) var inFlightItemIds: Set<String> = []
    public private(set) var inlineFeedbackById: [String: InlineActionFeedback] = [:]
    public private(set) var activeUndoToast: UndoToast? = nil
    public private(set) var isRefreshing: Bool = false

    @ObservationIgnored private var watermarks: LunaNotificationWatermarkState = .empty
    @ObservationIgnored private var previousWatermarkSnapshot: LunaNotificationWatermarkState? = nil
    @ObservationIgnored private var rebuildDebounceTask: Task<Void, Never>? = nil
    @ObservationIgnored private var undoDismissTask: Task<Void, Never>? = nil
    @ObservationIgnored private var inlineClearTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var warmedDecisionThreadIds: Set<String> = []

    private init() {
        kvObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pullWatermarksFromICloudAndRebuild()
            }
        }
        Task { [weak self] in
            await self?.loadFromDiskAsync()
            self?.pullWatermarksFromICloudAndRebuild()
        }
    }

    // MARK: - 派生统计与三态克制角标

    public var badgeSummary: (actionableCount: Int, hasAlert: Bool, hasUnreadDeliverable: Bool) {
        LunaNotificationAggregator.badgeSummary(from: items)
    }

    public var actionableCount: Int { badgeSummary.actionableCount }
    public var unreadCount: Int { items.filter { !$0.isRead }.count }
    public var pendingDecisionCount: Int { items.filter { $0.priority == .needsDecision }.count }

    public func count(for filter: LunaNotificationFilter) -> Int {
        switch filter {
        case .all: return items.count
        case .actionable: return actionableCount
        case .unread: return unreadCount
        }
    }

    public func filteredItems(for filter: LunaNotificationFilter) -> [LunaNotificationItem] {
        switch filter {
        case .all:
            return items
        case .actionable:
            return items.filter { $0.priority == .needsDecision || $0.priority == .alert }
        case .unread:
            return items.filter { !$0.isRead }
        }
    }

    public func groupedSections(for filter: LunaNotificationFilter) -> [(priority: LunaNotificationPriority, items: [LunaNotificationItem])] {
        let filtered = filteredItems(for: filter)
        return LunaNotificationPriority.allCases.compactMap { priority in
            let group = filtered.filter { $0.priority == priority }
            return group.isEmpty ? nil : (priority, group)
        }
    }

    // MARK: - 持久化去重与任务转换入库（先入库，再判免打扰）

    public func hasDeliveredDedupKey(_ key: String) -> Bool {
        watermarks.deliveredDedupKeys.contains(key)
    }

    public func markDeliveredDedupKey(_ key: String) {
        guard !key.isEmpty else { return }
        if !watermarks.deliveredDedupKeys.contains(key) {
            watermarks.deliveredDedupKeys.append(key)
            if watermarks.deliveredDedupKeys.count > 260 {
                watermarks.deliveredDedupKeys = Array(watermarks.deliveredDedupKeys.suffix(180))
            }
            saveToDiskAsync()
        }
    }

    public func recordTaskTransition(
        dedupKey: String,
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        outcome: LunaTaskCompletionOutcome,
        isPrimary: Bool,
        summary: String?
    ) {
        let aggKey = LunaNotificationAggregator.taskKey(botId: botId, threadId: threadId)
        let nowTs = Date().timeIntervalSince1970
        let prev = watermarks.taskRecordsByKey[aggKey]
        let cleanTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSummary: String = {
            switch outcome {
            case .completed:
                return cleanTitle.isEmpty ? "任务已完成，点右侧查看成果" : "「\(cleanTitle)」已完成，点右侧查看成果"
            case .failed:
                return cleanTitle.isEmpty ? "任务中途卡住了，点这里重试或查看原因" : "「\(cleanTitle)」中途卡住了，点这里重试或排查"
            case .needsInput:
                return cleanTitle.isEmpty ? "有事项等你拍板，点右侧立即确认" : "「\(cleanTitle)」等你拍板，点右侧确认"
            }
        }()
        let cleanSummary = LunaNotificationCopySanitizer.sanitizeSummary(summary, fallback: fallbackSummary)
        let mergedCount = (prev != nil && prev?.dedupKey != dedupKey) ? (prev!.mergedCount + 1) : max(1, prev?.mergedCount ?? 1)

        watermarks.taskRecordsByKey[aggKey] = LunaPersistedTaskNotificationRecord(
            aggregationKey: aggKey,
            dedupKey: dedupKey,
            botId: botId,
            botName: botName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AI 助手" : botName,
            threadId: threadId,
            taskTitle: cleanTitle,
            outcomeRaw: outcome.rawValue,
            isPrimary: isPrimary,
            summary: cleanSummary,
            updatedAt: nowTs,
            mergedCount: mergedCount
        )

        // 控制持久化记录上限（保留最新 80 条）
        if watermarks.taskRecordsByKey.count > 80 {
            let sortedKeys = watermarks.taskRecordsByKey
                .sorted { $0.value.updatedAt > $1.value.updatedAt }
                .prefix(60)
                .map(\.key)
            let keep = Set(sortedKeys)
            watermarks.taskRecordsByKey = watermarks.taskRecordsByKey.filter { keep.contains($0.key) }
        }

        saveToDiskAsync()
        scheduleRebuildFromLiveStores()
    }

    /// 当用户在通知中心行内或聊天页提交交互卡后，立即清理对应线程的持久化 needsInput 记录，消除幽灵 P0
    public func clearPendingDecisionRecord(botId: String, threadId: String) {
        let aggKey = LunaNotificationAggregator.taskKey(botId: botId, threadId: threadId)
        var mutated = false
        if let rec = watermarks.taskRecordsByKey[aggKey], rec.outcomeRaw == LunaTaskCompletionOutcome.needsInput.rawValue {
            watermarks.taskRecordsByKey.removeValue(forKey: aggKey)
            mutated = true
        }
        // 兜底按 threadId 清理（兼容 botId 曾为空或变化的历史记录）
        let extraKeys = watermarks.taskRecordsByKey.compactMap { key, rec -> String? in
            guard rec.threadId == threadId, rec.outcomeRaw == LunaTaskCompletionOutcome.needsInput.rawValue else { return nil }
            return key
        }
        for key in extraKeys {
            watermarks.taskRecordsByKey.removeValue(forKey: key)
            mutated = true
        }
        if mutated {
            saveToDiskAsync()
        }
        scheduleRebuildFromLiveStores()
    }

    // MARK: - 120ms 防抖合流与刷新

    public func scheduleRebuildFromLiveStores() {
        rebuildDebounceTask?.cancel()
        rebuildDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.rebuildFromLiveStoresNow()
        }
    }

    public func refreshFromPullToRefresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await AppSyncCoordinator.shared.syncAll(trigger: .pullToRefresh)
        rebuildFromLiveStoresNow()
        await warmUpPendingDecisionThreadsIfNeeded()
    }

    /// 打开通知中心时按需预热最多前 3 个未加载的待拍板线程，以水合推荐快捷项
    public func warmUpPendingDecisionThreadsIfNeeded() async {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured else { return }
        let board = maus.boardItems(includePrimaryBot: true)
        var toLoad: [String] = []
        for item in board where (item.column == .inReview || item.needsAttention) {
            guard let tid = item.threadId, !tid.isEmpty else { continue }
            if (maus.messagesByThread[tid] ?? []).isEmpty && !warmedDecisionThreadIds.contains(tid) {
                toLoad.append(tid)
                if toLoad.count >= 3 { break }
            }
        }
        guard !toLoad.isEmpty else { return }
        for tid in toLoad { warmedDecisionThreadIds.insert(tid) }
        await withTaskGroup(of: Void.self) { group in
            for tid in toLoad {
                group.addTask {
                    await maus.loadMessages(threadId: tid, limit: 80, tail: 30)
                }
            }
        }
        rebuildFromLiveStoresNow()
    }

    public func rebuildFromLiveStoresNow() {
        let candidates = collectLiveCandidates()
        items = LunaNotificationAggregator.aggregate(candidates: candidates, watermarks: watermarks)
    }

    // MARK: - 读状态 / 归档 / 全部已读 / 5 秒撤销

    public func markRead(_ item: LunaNotificationItem) {
        let nowTs = max(item.updatedAt.timeIntervalSince1970, Date().timeIntervalSince1970)
        watermarks.readWatermarkByKey[item.id] = nowTs
        if let sig = item.widgetSignature, !sig.isEmpty {
            watermarks.seenWidgetIdByKey[item.id] = sig
        }
        saveToDiskAsync()
        rebuildFromLiveStoresNow()
        syncReadToWatchIfNeeded(for: [item])
    }

    public func toggleRead(_ item: LunaNotificationItem) {
        if item.isRead {
            watermarks.readWatermarkByKey.removeValue(forKey: item.id)
            watermarks.seenWidgetIdByKey.removeValue(forKey: item.id)
        } else {
            let nowTs = max(item.updatedAt.timeIntervalSince1970, Date().timeIntervalSince1970)
            watermarks.readWatermarkByKey[item.id] = nowTs
            if let sig = item.widgetSignature, !sig.isEmpty {
                watermarks.seenWidgetIdByKey[item.id] = sig
            }
            syncReadToWatchIfNeeded(for: [item])
        }
        saveToDiskAsync()
        rebuildFromLiveStoresNow()
    }

    public func archive(_ item: LunaNotificationItem) {
        guard item.priority != .needsDecision else { return }
        previousWatermarkSnapshot = watermarks
        let ts = max(item.updatedAt.timeIntervalSince1970, Date().timeIntervalSince1970)
        watermarks.archivedWatermarkByKey[item.id] = ts
        watermarks.readWatermarkByKey[item.id] = ts
        saveToDiskAsync()
        rebuildFromLiveStoresNow()
        syncReadToWatchIfNeeded(for: [item])
        showUndoToast("已归档", canUndo: true)
    }

    public func markAllRead() {
        guard !items.isEmpty else { return }
        previousWatermarkSnapshot = watermarks
        let nowTs = Date().timeIntervalSince1970
        let currentItems = items
        for item in currentItems {
            let ts = max(item.updatedAt.timeIntervalSince1970, nowTs)
            watermarks.readWatermarkByKey[item.id] = ts
            if let sig = item.widgetSignature, !sig.isEmpty {
                watermarks.seenWidgetIdByKey[item.id] = sig
            }
        }
        saveToDiskAsync()
        rebuildFromLiveStoresNow()
        syncReadToWatchIfNeeded(for: currentItems)
        let pending = pendingDecisionCount
        let msg = pending > 0 ? "已全部标为已读，仍有 \(pending) 项待你拍板" : "已全部标为已读"
        showUndoToast(msg, canUndo: true)
    }

    public func undoLastAction() {
        guard let snap = previousWatermarkSnapshot else { return }
        watermarks = snap
        previousWatermarkSnapshot = nil
        undoDismissTask?.cancel()
        undoDismissTask = nil
        withAnimation(.easeOut(duration: 0.2)) { activeUndoToast = nil }
        saveToDiskAsync()
        rebuildFromLiveStoresNow()
        LunaHaptics.selection()
    }

    public func dismissUndoToast() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        withAnimation(.easeOut(duration: 0.2)) { activeUndoToast = nil }
    }

    private func showUndoToast(_ message: String, canUndo: Bool) {
        undoDismissTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            activeUndoToast = UndoToast(message: message, canUndo: canUndo)
        }
        undoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.dismissUndoToast()
        }
    }

    // MARK: - 行内一键直办执行器

    /// 返回 true 表示操作已在行内完成（不需要关闭通知中心）；返回 false 表示需路由跳转（由视图负责关闭并跳转）
    @discardableResult
    public func executeInlineActionIfApplicable(for item: LunaNotificationItem) async -> Bool {
        switch item.primaryAction {
        case .quickSubmitWidget(let botId, let threadId, let messageId, let ref, let label, let rev):
            await performInline(itemId: item.id) {
                let maus = LunaMausBotStore.shared
                guard let bot = maus.bots.first(where: { $0.id == botId }) else {
                    return (false, "暂时连不上这位助手，点左侧进入会话手动确认")
                }
                let msgs = maus.messagesByThread[threadId] ?? []
                if let msg = msgs.first(where: { $0.id == messageId }),
                   let quick = LunaWidgetQuickSubmitHelper.eligibleQuickAction(for: msg.widget?.root) {
                    let res = await LunaWidgetQuickSubmitHelper.submit(bot: bot, threadId: threadId, message: msg, quick: quick)
                    if res.ok {
                        self.clearPendingDecisionRecord(botId: botId, threadId: threadId)
                        return (true, "已确认「\(quick.label)」")
                    }
                    return (false, res.errorMessage ?? "刚刚没发出去，点右侧再试一次")
                } else {
                    let res = await maus.submitWidgetAction(
                        to: bot, threadId: threadId, messageId: messageId,
                        ref: ref, label: label, rev: rev, values: [:], other: [:], extraNote: nil, recordedNote: nil
                    )
                    if res.ok {
                        self.clearPendingDecisionRecord(botId: botId, threadId: threadId)
                        return (true, "已确认「\(label)」")
                    }
                    return (false, res.errorMessage ?? "刚刚没发出去，点右侧再试一次")
                }
            }
            return true

        case .resumeInterrupted(let itemIds):
            await performInline(itemId: item.id) {
                let maus = LunaMausBotStore.shared
                let interrupted = maus.interruptedBoardItems(includePrimaryBot: true)
                let targets = itemIds.isEmpty ? interrupted : interrupted.filter { itemIds.contains($0.id) }
                let finalTargets = targets.isEmpty ? interrupted : targets
                let res = await maus.resumeInterruptedItems(finalTargets)
                if res.succeeded > 0 {
                    return (true, res.failed == 0 ? "已开始续跑" : "已续跑 \(res.succeeded) 项，还有 \(res.failed) 项请重试")
                }
                return (false, "暂时没连上电脑端，连上网后点这里重试")
            }
            return true

        case .retryTriggerRule(let runId, let ruleId):
            await performInline(itemId: item.id) {
                let store = LunaTriggerStore.shared
                let result: (ok: Bool, message: String)
                if let runId, !runId.isEmpty {
                    result = await store.retryRun(runId: runId, ruleId: ruleId)
                } else {
                    result = await store.testRun(ruleId: ruleId)
                }
                if result.ok {
                    return (true, "已重新发起执行")
                }
                return (false, LunaNotificationCopySanitizer.sanitizeSummary(result.message, fallback: "这次没能启动，点这里再试一次"))
            }
            return true

        case .dispatchAutomationFix(let taskId, let displayName):
            await performInline(itemId: item.id) {
                let maus = LunaMausBotStore.shared
                guard let primary = maus.primaryBot else {
                    return (false, "还没连上电脑端主助手，连上网后再试")
                }
                let prompt = "后台巡检「\(displayName)」出现异常（标识：\(taskId)），请帮我快速查明原因并给出处理建议或直接修复。"
                let sent = await maus.sendMessage(to: primary, threadId: nil, text: prompt)
                if sent {
                    return (true, "已交给 \(primary.name) 排查")
                }
                return (false, "指令没发出去，检查网络后点这里重试")
            }
            return true

        case .openPendingWidget, .openThread, .inspectGroupBoardPost, .openPreferences:
            return false
        }
    }

    private func performInline(
        itemId: String,
        work: () async -> (ok: Bool, message: String)
    ) async {
        guard !inFlightItemIds.contains(itemId) else { return }
        inFlightItemIds.insert(itemId)
        inlineFeedbackById.removeValue(forKey: itemId)
        let result = await work()
        inFlightItemIds.remove(itemId)

        if result.ok {
            LunaHaptics.success()
            inlineFeedbackById[itemId] = InlineActionFeedback(message: result.message, isError: false)
            inlineClearTasks[itemId]?.cancel()
            inlineClearTasks[itemId] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1300))
                guard !Task.isCancelled else { return }
                self?.inlineFeedbackById.removeValue(forKey: itemId)
                self?.rebuildFromLiveStoresNow()
            }
        } else {
            LunaHaptics.error()
            inlineFeedbackById[itemId] = InlineActionFeedback(message: result.message, isError: true)
        }
    }

    // MARK: - 5 路实时数据源采集

    private func collectLiveCandidates(now: Date = Date()) -> [LunaNotificationItem] {
        var list: [LunaNotificationItem] = []
        let maus = LunaMausBotStore.shared
        var didMutateWatermarks = false

        func stableDate(forKey key: String, fingerprint: String, explicitTimestamp: TimeInterval? = nil) -> Date {
            let resolved = watermarks.resolveStableTimestamp(
                forKey: key,
                fingerprint: fingerprint,
                explicitTimestamp: explicitTimestamp,
                now: now
            )
            if resolved.didMutate { didMutateWatermarks = true }
            return resolved.date
        }

        // 1. P0 需你拍板 — 路 A：已加载线程的待确认交互卡
        var seenDecisionThreads = Set<String>()
        for bot in maus.bots {
            let isPrimary = maus.isPrimaryBot(bot)
            var candidateThreadIds = Set<String>()
            if !bot.activeThreadId.isEmpty { candidateThreadIds.insert(bot.activeThreadId) }
            for task in bot.sortedTasks where !task.threadId.isEmpty {
                candidateThreadIds.insert(task.threadId)
            }
            for tid in candidateThreadIds {
                let pending = maus.pendingWidgets(for: tid)
                guard let latestWidget = pending.last else { continue }
                seenDecisionThreads.insert(tid)
                let aggKey = LunaNotificationAggregator.taskKey(botId: bot.id, threadId: tid)
                let root = latestWidget.widget?.root
                let rawTitle = root?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? root?.firstReadableText?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? bot.tasks?.first(where: { $0.threadId == tid })?.title
                let summary = LunaNotificationCopySanitizer.sanitizeSummary(
                    rawTitle,
                    fallback: "\(bot.name) 有一项方案等你拍板"
                )
                let sig = "\(latestWidget.id)#\(latestWidget.widget?.rev ?? 0)"
                let explicitTs: TimeInterval? = (latestWidget.at ?? 0) > 0 ? (latestWidget.at! / 1000.0) : nil
                let updatedAt = stableDate(forKey: aggKey, fingerprint: "p0-widget:\(sig):\(summary)", explicitTimestamp: explicitTs)
                let openAction = LunaNotificationAction.openPendingWidget(
                    botId: bot.id, threadId: tid, widgetMessageId: latestWidget.id, isPrimary: isPrimary
                )
                let primaryTitle: String
                let primaryAction: LunaNotificationAction
                if let quick = LunaWidgetQuickSubmitHelper.eligibleQuickAction(for: root) {
                    let cleanLabel = quick.label.trimmingCharacters(in: .whitespacesAndNewlines)
                    primaryTitle = cleanLabel.count <= 6 && !cleanLabel.isEmpty ? cleanLabel : "按推荐执行"
                    primaryAction = .quickSubmitWidget(
                        botId: bot.id, threadId: tid, messageId: latestWidget.id,
                        ref: quick.ref, label: quick.label, rev: latestWidget.widget?.rev
                    )
                } else {
                    primaryTitle = "去拍板"
                    primaryAction = openAction
                }
                list.append(LunaNotificationItem(
                    id: aggKey,
                    priority: .needsDecision,
                    sourceName: bot.name,
                    sourceBotId: bot.id,
                    sourceSymbol: "hand.raised.fill",
                    summary: summary,
                    primaryActionTitle: primaryTitle,
                    primaryAction: primaryAction,
                    secondaryOpenAction: openAction,
                    widgetSignature: sig,
                    updatedAt: updatedAt,
                    mergedCount: pending.count
                ))
            }
        }

        // 1. P0 需你拍板 — 路 B：未打开/未加载线程的看板待拍板兜底（防漏扫）
        let allBoardItems = maus.boardItems(includePrimaryBot: true)
        for boardItem in allBoardItems {
            let isPending = boardItem.column == .inReview || boardItem.needsAttention
            guard isPending, let bot = boardItem.bot else { continue }
            let tid = boardItem.threadId ?? bot.activeThreadId
            guard !tid.isEmpty, !seenDecisionThreads.contains(tid) else { continue }
            seenDecisionThreads.insert(tid)
            let isPrimary = maus.isPrimaryBot(bot)
            let aggKey = LunaNotificationAggregator.taskKey(botId: bot.id, threadId: tid)
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(
                boardItem.title,
                fallback: "\(bot.name) 有一项工作等你确认"
            )
            let explicitTs: TimeInterval? = boardItem.updatedAtMs > 0 ? (boardItem.updatedAtMs / 1000.0) : nil
            let updatedAt = stableDate(forKey: aggKey, fingerprint: "p0-board:\(tid):\(summary)", explicitTimestamp: explicitTs)
            let openAction = LunaNotificationAction.openPendingWidget(
                botId: bot.id, threadId: tid, widgetMessageId: nil, isPrimary: isPrimary
            )
            list.append(LunaNotificationItem(
                id: aggKey,
                priority: .needsDecision,
                sourceName: bot.name,
                sourceBotId: bot.id,
                sourceSymbol: "hand.raised.fill",
                summary: summary,
                primaryActionTitle: "去拍板",
                primaryAction: openAction,
                secondaryOpenAction: openAction,
                widgetSignature: "board:\(tid):\(Int(boardItem.updatedAtMs))",
                updatedAt: updatedAt
            ))
        }

        // 2. P1 需要处理 — ① 重启中断任务（>=2 条聚合为批量续跑）
        let interrupted = maus.interruptedBoardItems(includePrimaryBot: true)
        if interrupted.count >= 2 {
            let latestMs = interrupted.map(\.updatedAtMs).max() ?? 0
            let firstItem = interrupted[0]
            let openFirst: LunaNotificationAction? = firstItem.bot.map {
                .openThread(botId: $0.id, threadId: firstItem.threadId ?? $0.activeThreadId, isPrimary: maus.isPrimaryBot($0))
            }
            let batchFp = "interrupted-batch:" + interrupted.map(\.id).sorted().joined(separator: ",")
            let updatedAt = stableDate(
                forKey: LunaNotificationAggregator.interruptedBatchKey,
                fingerprint: batchFp,
                explicitTimestamp: latestMs > 0 ? (latestMs / 1000.0) : nil
            )
            list.append(LunaNotificationItem(
                id: LunaNotificationAggregator.interruptedBatchKey,
                priority: .alert,
                sourceName: "任务中断恢复",
                sourceBotId: nil,
                sourceSymbol: "arrow.clockwise.circle.fill",
                summary: "有 \(interrupted.count) 项任务因电脑重启暂停，点一下全部接着跑",
                primaryActionTitle: "全部续跑",
                primaryAction: .resumeInterrupted(itemIds: interrupted.map(\.id)),
                secondaryOpenAction: openFirst,
                updatedAt: updatedAt,
                mergedCount: interrupted.count
            ))
        } else if let single = interrupted.first {
            let bot = single.bot
            let tid = single.threadId ?? bot?.activeThreadId ?? single.id
            let isPrimary = bot.map { maus.isPrimaryBot($0) } ?? false
            let title = LunaNotificationCopySanitizer.sanitizeSummary(single.title, fallback: "后台任务")
            let singleKey = "interrupted:\(single.id)"
            let updatedAt = stableDate(
                forKey: singleKey,
                fingerprint: "interrupted-single:\(single.id):\(title)",
                explicitTimestamp: single.updatedAtMs > 0 ? (single.updatedAtMs / 1000.0) : nil
            )
            list.append(LunaNotificationItem(
                id: singleKey,
                priority: .alert,
                sourceName: bot?.name ?? "后台任务",
                sourceBotId: bot?.id,
                sourceSymbol: "arrow.clockwise.circle.fill",
                summary: "「\(title)」因电脑重启暂停了，点右侧一键续跑",
                primaryActionTitle: "一键续跑",
                primaryAction: .resumeInterrupted(itemIds: [single.id]),
                secondaryOpenAction: bot.map { .openThread(botId: $0.id, threadId: tid, isPrimary: isPrimary) },
                updatedAt: updatedAt
            ))
        }

        // 2. P1 需要处理 — ② 失败的实时任务快照（按内容指纹稳定时间戳，防刷新秒复活）
        for (tid, job) in maus.jobByThread {
            let st = (job.state ?? "").lowercased()
            let failedCount = job.counts?.failed ?? 0
            let failed = st == "failed" || st == "error" || failedCount > 0
            guard failed else { continue }
            let matchedBot = maus.bots.first(where: { $0.activeThreadId == tid || ($0.tasks?.contains(where: { $0.threadId == tid }) == true) })
            let botId = matchedBot?.id ?? "unknown"
            let botName = matchedBot?.name ?? "AI 助手"
            let isPrimary = matchedBot.map { maus.isPrimaryBot($0) } ?? false
            let taskTitle = matchedBot?.tasks?.first(where: { $0.threadId == tid })?.title ?? ""
            let fallback = taskTitle.isEmpty ? "任务执行卡住了，点右侧查看并重试" : "「\(taskTitle)」中途卡住了，点右侧查看并重试"
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(job.reason, fallback: fallback)
            let openAction = LunaNotificationAction.openThread(botId: botId, threadId: tid, isPrimary: isPrimary)
            let aggKey = LunaNotificationAggregator.taskKey(botId: botId, threadId: tid)
            let updatedAt = stableDate(
                forKey: aggKey,
                fingerprint: "job-failed:\(tid):\(st):\(failedCount):\(summary)"
            )
            list.append(LunaNotificationItem(
                id: aggKey,
                priority: .alert,
                sourceName: botName,
                sourceBotId: matchedBot?.id,
                sourceSymbol: "exclamationmark.triangle.fill",
                summary: summary,
                primaryActionTitle: "去重试",
                primaryAction: openAction,
                secondaryOpenAction: openAction,
                updatedAt: updatedAt
            ))
        }

        // 2. P1 需要处理 — ③ 自动规则失败
        for rule in LunaTriggerStore.shared.rules where rule.needsAttention && !rule.isRetired {
            let errText = rule.lastRun?.plainError.isEmpty == false ? rule.lastRun?.plainError : rule.statusText
            let attempts = max(1, rule.lastRun?.attempt ?? 1)
            let fallback = attempts > 1
                ? "「\(rule.name)」近期有 \(attempts) 次没跑通，点右侧重试一次"
                : "「\(rule.name)」上次没跑通，点右侧重试一次"
            let cleanErr = LunaNotificationCopySanitizer.sanitizeSummary(errText, fallback: fallback)
            let summary = cleanErr.contains(rule.name) ? cleanErr : "「\(rule.name)」\(cleanErr)"
            let tsMs = rule.lastRun?.finishedAt ?? rule.lastRun?.startedAt ?? rule.lastRun?.createdAt
            let triggerKey = LunaNotificationAggregator.triggerKey(ruleId: rule.id)
            let updatedAt = stableDate(
                forKey: triggerKey,
                fingerprint: "trigger:\(rule.id):\(rule.lastRun?.id ?? ""):\(attempts):\(summary)",
                explicitTimestamp: tsMs.flatMap { $0 > 0 ? Double($0) / 1000.0 : nil }
            )
            list.append(LunaNotificationItem(
                id: triggerKey,
                priority: .alert,
                sourceName: "自动规则",
                sourceBotId: nil,
                sourceSymbol: "alarm.fill",
                summary: LunaNotificationCopySanitizer.truncate(summary, maxLength: 44),
                primaryActionTitle: "重试一次",
                primaryAction: .retryTriggerRule(runId: rule.lastRun?.id, ruleId: rule.id),
                secondaryOpenAction: .retryTriggerRule(runId: rule.lastRun?.id, ruleId: rule.id),
                updatedAt: updatedAt,
                mergedCount: attempts
            ))
        }

        // 2. P1 需要处理 — ④ 自动化监控红/黄灯（优先解析任务自身 lastRunAt，否则按内容指纹稳定时间戳，绝不用轮询刷新时间）
        for task in LunaAutomationMonitorStore.shared.items where task.status == .red || task.status == .yellow {
            let fallback = task.status == .red
                ? "「\(task.displayName)」后台巡检异常，点右侧交主助手排查"
                : "「\(task.displayName)」状态有波动，点右侧交主助手看一下"
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(task.summary, fallback: fallback)
            let finalSummary = summary.contains(task.displayName) ? summary : "「\(task.displayName)」\(summary)"
            let autoKey = LunaNotificationAggregator.automationKey(taskId: task.id)
            let explicitTs = LunaNotificationDateParser.parse(task.lastRunAt)?.timeIntervalSince1970
            let updatedAt = stableDate(
                forKey: autoKey,
                fingerprint: "automation:\(task.id):\(task.status.rawValue):\(task.lastRunAt ?? ""):\(finalSummary)",
                explicitTimestamp: explicitTs
            )
            list.append(LunaNotificationItem(
                id: autoKey,
                priority: .alert,
                sourceName: "后台巡检",
                sourceBotId: nil,
                sourceSymbol: "waveform.path.ecg",
                summary: LunaNotificationCopySanitizer.truncate(finalSummary, maxLength: 44),
                primaryActionTitle: "交主助手排查",
                primaryAction: .dispatchAutomationFix(taskId: task.id, displayName: task.displayName),
                secondaryOpenAction: .dispatchAutomationFix(taskId: task.id, displayName: task.displayName),
                updatedAt: updatedAt
            ))
        }

        // 2. P1 需要处理 — ⑤ 手表告警记录（仅 iOS 且去重）
        #if os(iOS)
        for alert in LunaWatchDiaryManager.shared.recentWatchAlerts {
            guard alert.isError else { continue }
            let alertDate = Date(timeIntervalSince1970: alert.createdAt)
            // 仅保留近 48 小时内告警
            guard now.timeIntervalSince(alertDate) <= 48 * 3600 else { continue }
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(
                alert.body.isEmpty ? alert.title : "\(alert.title)：\(alert.body)",
                fallback: "有一项后台提醒需要留意，点右侧交主助手排查"
            )
            list.append(LunaNotificationItem(
                id: LunaNotificationAggregator.watchAlertKey(recordId: alert.id),
                priority: .alert,
                sourceName: "手表告警",
                sourceBotId: nil,
                sourceSymbol: "applewatch.radiowaves.left.and.right",
                summary: summary,
                primaryActionTitle: "交主助手排查",
                primaryAction: .dispatchAutomationFix(taskId: alert.targetId.isEmpty ? alert.id : alert.targetId, displayName: alert.title),
                secondaryOpenAction: .dispatchAutomationFix(taskId: alert.targetId.isEmpty ? alert.id : alert.targetId, displayName: alert.title),
                watchRecordId: alert.id,
                updatedAt: alertDate
            ))
        }
        #endif

        // 3. P2 已出成果 — ① 持久化的任务状态记录（仅由实时态驱动 P0，历史 needsInput 绝不升格为幽灵 P0 并在退出待确认后自动清理）
        if !maus.bots.isEmpty {
            let staleKeys = LunaNotificationAggregator.staleNeedsInputRecordKeys(
                in: watermarks.taskRecordsByKey,
                activeDecisionThreadIds: seenDecisionThreads
            )
            if !staleKeys.isEmpty {
                for key in staleKeys {
                    watermarks.taskRecordsByKey.removeValue(forKey: key)
                }
                didMutateWatermarks = true
            }
        }
        let cutoff48h = now.addingTimeInterval(-48 * 3600).timeIntervalSince1970
        list.append(contentsOf: LunaNotificationAggregator.buildPersistedTaskCandidates(
            from: watermarks.taskRecordsByKey,
            cutoffTimestamp: cutoff48h
        ))

        // 3. P2 已出成果 — ② 最近 48 小时内转为 .done 的子任务
        for boardItem in allBoardItems where boardItem.column == .done && !boardItem.needsAttention {
            guard let bot = boardItem.bot, !maus.isPrimaryBot(bot) else { continue }
            let ts = boardItem.updatedAtMs / 1000.0
            guard ts >= cutoff48h else { continue }
            let tid = boardItem.threadId ?? bot.activeThreadId
            guard !tid.isEmpty, !seenDecisionThreads.contains(tid) else { continue }
            let aggKey = LunaNotificationAggregator.taskKey(botId: bot.id, threadId: tid)
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(
                boardItem.title,
                fallback: "\(bot.name) 已完成一项交付，点右侧看成果"
            )
            let openAction = LunaNotificationAction.openThread(botId: bot.id, threadId: tid, isPrimary: false)
            list.append(LunaNotificationItem(
                id: aggKey,
                priority: .deliverable,
                sourceName: bot.name,
                sourceBotId: bot.id,
                sourceSymbol: "checkmark.circle.fill",
                summary: summary,
                primaryActionTitle: "看成果",
                primaryAction: openAction,
                secondaryOpenAction: openAction,
                updatedAt: Date(timeIntervalSince1970: ts)
            ))
        }

        // 4. P3 一般动态 — ① 集团公告板普通动态
        for post in LunaGroupBoardStore.shared.posts.prefix(15) {
            let rawText = post.summary.isEmpty ? post.title : "\(post.title)：\(post.summary)"
            let summary = LunaNotificationCopySanitizer.sanitizeSummary(rawText, fallback: post.title)
            let parsedDate = LunaNotificationDateParser.parse(post.updatedAt) ?? LunaNotificationDateParser.parse(post.createdAt)
            let boardKey = LunaNotificationAggregator.groupBoardKey(postId: post.id)
            let updatedAt = stableDate(
                forKey: boardKey,
                fingerprint: "group-board:\(post.id):\(post.updatedAt):\(summary)",
                explicitTimestamp: parsedDate?.timeIntervalSince1970
            )
            let openAction = LunaNotificationAction.inspectGroupBoardPost(postId: post.id)
            list.append(LunaNotificationItem(
                id: boardKey,
                priority: .general,
                sourceName: post.senderName.isEmpty ? "团队动态" : post.senderName,
                sourceBotId: nil,
                sourceSymbol: "megaphone.fill",
                summary: summary,
                primaryActionTitle: "查看",
                primaryAction: openAction,
                secondaryOpenAction: openAction,
                updatedAt: updatedAt
            ))
        }

        // 4. P3 一般动态 — ② 夜间免打扰暂存汇总提示（按条数与结束时间指纹稳定时间戳，防刷新秒复活）
        let quietQueue = LunaUnifiedNotificationsStore.shared.config.runtime.quietQueueCount
        if quietQueue > 0 {
            let qh = LunaUnifiedNotificationsStore.shared.config.quietHours
            let updatedAt = stableDate(
                forKey: LunaNotificationAggregator.quietQueueSummaryKey,
                fingerprint: "quiet-summary:\(quietQueue):\(qh.end)"
            )
            list.append(LunaNotificationItem(
                id: LunaNotificationAggregator.quietQueueSummaryKey,
                priority: .general,
                sourceName: "夜间免打扰",
                sourceBotId: nil,
                sourceSymbol: "moon.fill",
                summary: "夜间暂存了 \(quietQueue) 条普通提醒，将在 \(qh.end) 统一汇总",
                primaryActionTitle: "偏好设置",
                primaryAction: .openPreferences,
                secondaryOpenAction: .openPreferences,
                updatedAt: updatedAt
            ))
        }

        if didMutateWatermarks {
            saveToDiskAsync()
        }

        return list
    }

    private func syncReadToWatchIfNeeded(for items: [LunaNotificationItem]) {
        #if os(iOS)
        let watchIds = items.compactMap(\.watchRecordId)
        guard !watchIds.isEmpty else { return }
        LunaWatchDiaryManager.shared.syncReadNotificationIdsToWatch(watchIds)
        #endif
    }

    // MARK: - 磁盘持久化（Application Support/LunaAgent/NotificationCenterCache.json）

    private static func cacheFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LunaAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(cacheFileName)
    }

    private func loadFromDiskAsync() async {
        let url = Self.cacheFileURL()
        let loaded: LunaNotificationWatermarkState? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? LunaJSON.decoder.decode(LunaNotificationWatermarkState.self, from: data)
        }.value
        if let loaded {
            watermarks = watermarks.merged(with: loaded)
        }
    }

    private func pullWatermarksFromICloudAndRebuild() {
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        if let data = kv.data(forKey: Self.iCloudWatermarksKey),
           let remote = try? LunaJSON.decoder.decode(LunaNotificationWatermarkState.self, from: data) {
            let merged = watermarks.merged(with: remote)
            if merged != watermarks {
                watermarks = merged
                let url = Self.cacheFileURL()
                Task.detached(priority: .utility) {
                    if let d = try? LunaJSON.encoder.encode(merged) {
                        try? d.write(to: url, options: .atomic)
                    }
                }
            }
        }
        rebuildFromLiveStoresNow()
    }

    private func saveToDiskAsync() {
        let snapshot = watermarks
        let url = Self.cacheFileURL()
        if let data = try? LunaJSON.encoder.encode(snapshot), data.count <= 96_000 {
            let kv = NSUbiquitousKeyValueStore.default
            kv.set(data, forKey: Self.iCloudWatermarksKey)
            kv.synchronize()
        }
        Task.detached(priority: .utility) {
            if let data = try? LunaJSON.encoder.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
