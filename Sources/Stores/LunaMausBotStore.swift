import Foundation
import Observation
import OSLog
import SwiftUI

@MainActor
@Observable
public final class LunaMausBotStore {
    public static let shared = LunaMausBotStore()

    // MARK: - 4 个独立 @Observable 领域小管家（精细观察隔离，避免跨模块无谓重绘）
    public let connection = LunaConnectionStore()
    public let chat = LunaChatStore()
    public let board = LunaBoardStore()
    public let providers = LunaProviderStore()

    public var baseURL = ""
    public var bots: [LunaMausBot] = [] {
        didSet {
            guard bots != oldValue else { return }
            botsVersion &+= 1
            let n = subBots.filter(\.isWorking).count; if workingSubBotsCount != n { workingSubBotsCount = n }
            invalidateBoardCache(); reconcileTrackedTasksAndNotify()
        }
    }
    public private(set) var workingSubBotsCount = 0
    public private(set) var botsVersion = 0

    // MARK: - 领域小管家兼容转发（保持现有视图与调用 100% 零破坏）

    public var instances: [LunaMausInstance] {
        get { providers.instances }
        set { providers.instances = newValue }
    }
    public var serverAPIConfig: LunaMausServerAPIConfig {
        get { providers.serverAPIConfig }
        set { providers.serverAPIConfig = newValue }
    }
    public internal(set) var catalogRevision: Int {
        get { providers.catalogRevision }
        set { providers.catalogRevision = newValue }
    }

    public var boardCards: [LunaMausBoardCard] {
        get { board.boardCards }
        set { board.boardCards = newValue }
    }
    public var threadColumns: [String: LunaMausThreadBoardState] {
        get { board.threadColumns }
        set { board.threadColumns = newValue }
    }
    public var hiddenBoardThreadIds: Set<String> {
        get { board.hiddenBoardThreadIds }
        set { board.hiddenBoardThreadIds = newValue }
    }
    public var locallyClosedThreadIds: Set<String> {
        get { board.locallyClosedThreadIds }
        set { board.locallyClosedThreadIds = newValue }
    }
    public var isLoadingBoard: Bool {
        get { board.isLoadingBoard }
        set { board.isLoadingBoard = newValue }
    }
    public var queuedTasks: [LunaTaskQueueItem] {
        get { board.queuedTasks }
        set { board.queuedTasks = newValue }
    }
    public var taskQueueSummary: LunaTaskQueueSummary? {
        get { board.taskQueueSummary }
        set { board.taskQueueSummary = newValue }
    }
    public var taskQueueLocks: LunaTaskQueueLocks {
        get { board.taskQueueLocks }
        set { board.taskQueueLocks = newValue }
    }
    public var isLoadingTaskQueue: Bool {
        get { board.isLoadingTaskQueue }
        set { board.isLoadingTaskQueue = newValue }
    }
    public var mutatingQueueTaskIds: Set<String> {
        get { board.mutatingQueueTaskIds }
        set { board.mutatingQueueTaskIds = newValue }
    }
    var taskQueueUnsupportedBaseURL: String? {
        get { board.taskQueueUnsupportedBaseURL }
        set { board.taskQueueUnsupportedBaseURL = newValue }
    }
    public var resumingCollabGroupIds: Set<String> {
        get { board.resumingCollabGroupIds }
        set { board.resumingCollabGroupIds = newValue }
    }
    public var isResumingInterruptedTasks: Bool {
        get { board.isResumingInterruptedTasks }
        set { board.isResumingInterruptedTasks = newValue }
    }
    public var lastCollabResumeNotice: String? {
        get { board.lastCollabResumeNotice }
        set { board.lastCollabResumeNotice = newValue }
    }
    public var boardVersion: Int { board.boardVersion }
    var cachedBoardVersion: Int {
        get { board.cachedBoardVersion }
        set { board.cachedBoardVersion = newValue }
    }
    var cachedBoardItemsWithPrimary: [LunaMausUnifiedBoardItem] {
        get { board.cachedBoardItemsWithPrimary }
        set { board.cachedBoardItemsWithPrimary = newValue }
    }
    var cachedBoardItemsSubOnly: [LunaMausUnifiedBoardItem] {
        get { board.cachedBoardItemsSubOnly }
        set { board.cachedBoardItemsSubOnly = newValue }
    }

    public var isLoadingBots: Bool {
        get { connection.isLoadingBots }
        set { connection.isLoadingBots = newValue }
    }
    public var isConnected: Bool {
        get { connection.isConnected }
        set { connection.isConnected = newValue }
    }
    public var isSSEConnected: Bool {
        get { connection.isSSEConnected }
        set { connection.isSSEConnected = newValue }
    }
    public var isReconnecting: Bool {
        get { connection.isReconnecting }
        set { connection.isReconnecting = newValue }
    }
    public var lastLatencyMs: Int? {
        get { connection.lastLatencyMs }
        set { connection.lastLatencyMs = newValue }
    }
    public var consecutiveFailures: Int {
        get { connection.consecutiveFailures }
        set { connection.consecutiveFailures = newValue }
    }
    public var lastError: String? {
        get { connection.lastError }
        set { connection.lastError = newValue }
    }
    public var lastSyncAt: Date? {
        get { connection.lastSyncAt }
        set { connection.lastSyncAt = newValue }
    }
    public internal(set) var routeEpoch: UInt64 {
        get { connection.routeEpoch }
        set { connection.routeEpoch = newValue }
    }
    public internal(set) var isAuthExpiredError: Bool {
        get { connection.isAuthExpiredError }
        set { connection.isAuthExpiredError = newValue }
    }
    public internal(set) var isServerBusy: Bool {
        get { connection.isServerBusy }
        set { connection.isServerBusy = newValue }
    }
    public internal(set) var hasEverConnectedInSession: Bool {
        get { connection.hasEverConnectedInSession }
        set { connection.hasEverConnectedInSession = newValue }
    }
    public internal(set) var isDisconnectGraceExpired: Bool {
        get { connection.isDisconnectGraceExpired }
        set { connection.isDisconnectGraceExpired = newValue }
    }
    public internal(set) var disconnectGraceStartedAt: Date? {
        get { connection.disconnectGraceStartedAt }
        set { connection.disconnectGraceStartedAt = newValue }
    }
    var sseTask: Task<Void, Never>? {
        get { connection.sseTask }
        set { connection.sseTask = newValue }
    }
    var sseGeneration: Int {
        get { connection.sseGeneration }
        set { connection.sseGeneration = newValue }
    }
    var sseBoundBaseURL: String {
        get { connection.sseBoundBaseURL }
        set { connection.sseBoundBaseURL = newValue }
    }
    var lastSSEEventId: String? {
        get { connection.lastSSEEventId }
        set { connection.lastSSEEventId = newValue }
    }
    var sseSleepTask: Task<Void, Never>? {
        get { connection.sseSleepTask }
        set { connection.sseSleepTask = newValue }
    }
    var lastFailureBucketAt: Date {
        get { connection.lastFailureBucketAt }
        set { connection.lastFailureBucketAt = newValue }
    }
    var lastAutoRouteEvalTriggeredAt: Date {
        get { connection.lastAutoRouteEvalTriggeredAt }
        set { connection.lastAutoRouteEvalTriggeredAt = newValue }
    }
    var disconnectGraceTimerTask: Task<Void, Never>? {
        get { connection.disconnectGraceTimerTask }
        set { connection.disconnectGraceTimerTask = newValue }
    }
    var serverBusyClearTask: Task<Void, Never>? {
        get { connection.serverBusyClearTask }
        set { connection.serverBusyClearTask = newValue }
    }
    var lastSSEActivityAt: Date {
        get { connection.lastSSEActivityAt }
        set { connection.lastSSEActivityAt = newValue }
    }
    var sseStaleThresholdSeconds: TimeInterval { connection.sseStaleThresholdSeconds }
    var activeThreadIdForSSE: String? {
        get { connection.activeThreadIdForSSE }
        set { connection.activeThreadIdForSSE = newValue }
    }
    public internal(set) var lastActiveThreadId: String? {
        get { connection.lastActiveThreadId }
        set { connection.lastActiveThreadId = newValue }
    }
    var lastBotsRefreshAt: Date {
        get { connection.lastBotsRefreshAt }
        set { connection.lastBotsRefreshAt = newValue }
    }

    public var digestsByTurnId: [String: LunaMausDigest] {
        get { chat.digestsByTurnId }
        set { chat.digestsByTurnId = newValue }
    }
    public internal(set) var pendingWidgetsVersion: Int {
        get { chat.pendingWidgetsVersion }
        set { chat.pendingWidgetsVersion = newValue }
    }
    public var contextAutoCompactMode: LunaContextAutoCompactMode {
        get { chat.contextAutoCompactMode }
        set { chat.contextAutoCompactMode = newValue }
    }
    public var isSyncingContextMode: Bool {
        get { chat.isSyncingContextMode }
        set { chat.isSyncingContextMode = newValue }
    }
    public var contextModeSyncedToGateway: Bool {
        get { chat.contextModeSyncedToGateway }
        set { chat.contextModeSyncedToGateway = newValue }
    }
    var threadStates: [String: LunaMausThreadState] {
        get { chat.threadStates }
        set { chat.threadStates = newValue }
    }
    var _messagesByThread: [String: [LunaMausMessage]] {
        get { chat._messagesByThread }
        set { chat._messagesByThread = newValue }
    }
    var _precomputedFilterByThread: [String: LunaPrecomputedThreadFilterResult] {
        get { chat._precomputedFilterByThread }
        set { chat._precomputedFilterByThread = newValue }
    }
    var pendingWidgetsByThread: [String: [LunaMausMessage]] {
        get { chat.pendingWidgetsByThread }
        set { chat.pendingWidgetsByThread = newValue }
    }
    var _boardSummaryByThread: [String: LunaMausBoardSummary] {
        get { chat._boardSummaryByThread }
        set { chat._boardSummaryByThread = newValue }
    }
    var _sessionLedgerByThread: [String: LunaBoardSessionLedger] {
        get { chat._sessionLedgerByThread }
        set { chat._sessionLedgerByThread = newValue }
    }
    var _jobByThread: [String: LunaMausJobSnapshot] {
        get { chat._jobByThread }
        set { chat._jobByThread = newValue }
    }
    var _loadingThreadIds: Set<String> {
        get { chat._loadingThreadIds }
        set { chat._loadingThreadIds = newValue }
    }
    var _sendingThreadIds: Set<String> {
        get { chat._sendingThreadIds }
        set { chat._sendingThreadIds = newValue }
    }
    var lastAutoCompactAttemptByThread: [String: (at: Date, msgCount: Int, tokens: Int)] {
        get { chat.lastAutoCompactAttemptByThread }
        set { chat.lastAutoCompactAttemptByThread = newValue }
    }
    var manualCompactingThreads: Set<String> {
        get { chat.manualCompactingThreads }
        set { chat.manualCompactingThreads = newValue }
    }
    var pendingMessageRefreshTasks: [String: Task<Void, Never>] {
        get { chat.pendingMessageRefreshTasks }
        set { chat.pendingMessageRefreshTasks = newValue }
    }
    var inFlightMessageRefreshThreads: Set<String> {
        get { chat.inFlightMessageRefreshThreads }
        set { chat.inFlightMessageRefreshThreads = newValue }
    }
    var followUpMessageRefreshBypassETag: [String: Bool] {
        get { chat.followUpMessageRefreshBypassETag }
        set { chat.followUpMessageRefreshBypassETag = newValue }
    }
    var pendingMessageRefreshBypassETag: [String: Bool] {
        get { chat.pendingMessageRefreshBypassETag }
        set { chat.pendingMessageRefreshBypassETag = newValue }
    }
    var pendingMessageRefreshExpectMedia: [String: Bool] {
        get { chat.pendingMessageRefreshExpectMedia }
        set { chat.pendingMessageRefreshExpectMedia = newValue }
    }
    var pendingDeltaBuffer: [String: LunaPendingStreamDelta] {
        get { chat.pendingDeltaBuffer }
        set { chat.pendingDeltaBuffer = newValue }
    }
    var deltaFlushTask: Task<Void, Never>? {
        get { chat.deltaFlushTask }
        set { chat.deltaFlushTask = newValue }
    }
    var streamIdleSealTasks: [String: Task<Void, Never>] {
        get { chat.streamIdleSealTasks }
        set { chat.streamIdleSealTasks = newValue }
    }
    var streamNeedsSeparatorThreads: Set<String> {
        get { chat.streamNeedsSeparatorThreads }
        set { chat.streamNeedsSeparatorThreads = newValue }
    }
    var hydratedDiskThreadIds: Set<String> {
        get { chat.hydratedDiskThreadIds }
        set { chat.hydratedDiskThreadIds = newValue }
    }
    var inflightDiskHydrationIds: Set<String> {
        get { chat.inflightDiskHydrationIds }
        set { chat.inflightDiskHydrationIds = newValue }
    }
    var messageFetchGeneration: [String: Int] {
        get { chat.messageFetchGeneration }
        set { chat.messageFetchGeneration = newValue }
    }

    @ObservationIgnored let defaults = UserDefaults.standard
    @ObservationIgnored let baseURLKey = "luna.mausbot.baseURL.v1"
    @ObservationIgnored let hiddenBoardThreadsKey = "luna.mausbot.hiddenBoardThreadIds.v1"
    @ObservationIgnored let locallyClosedThreadsKey = "luna.mausbot.locallyClosedThreadIds.v1"
    @ObservationIgnored let contextAutoCompactModeKey = "luna.contextAutoCompactMode.v1"
    @ObservationIgnored let localCache = ChatLocalCache.shared
    @ObservationIgnored var cachedMausBotToken = ""

    struct TrackedActiveTask { let botId, botName, threadId, taskTitle: String; let isPrimary: Bool; let startedAt: Date; var didNotifyNeedsInput = false }
    @ObservationIgnored var trackedActiveTasks: [String: TrackedActiveTask] = [:]; @ObservationIgnored var hasPrimedTaskTracker = false
    @ObservationIgnored let outboxQueue = LunaThreadOutboxQueue()
    @ObservationIgnored var threadLRUOrder: [String] = []
    static let maxCachedThreadsInMemory = 12

    public var messagesByThread: [String: [LunaMausMessage]] { chat._messagesByThread }
    public var boardSummaryByThread: [String: LunaMausBoardSummary] { chat._boardSummaryByThread }
    public var sessionLedgerByThread: [String: LunaBoardSessionLedger] { chat._sessionLedgerByThread }
    public func sessionLedger(for threadId: String?) -> LunaBoardSessionLedger? {
        guard let tid = threadId, !tid.isEmpty else { return nil }
        return _sessionLedgerByThread[tid]
    }
    public var jobByThread: [String: LunaMausJobSnapshot] { chat._jobByThread }
    public var loadingThreadIds: Set<String> { chat._loadingThreadIds }
    public var sendingThreadIds: Set<String> { chat._sendingThreadIds }
    public func trackedTaskStartDate(for threadId: String) -> Date? { trackedActiveTasks[threadId]?.startedAt }
    func invalidateBoardCache() { board.invalidateBoardCache() }

    public func threadState(for threadId: String) -> LunaMausThreadState {
        let key = threadId.isEmpty ? "_empty_" : threadId
        touchThreadLRU(key)
        if let existing = threadStates[key] { return existing }
        let s = LunaMausThreadState(threadId: key)
        if let m = _messagesByThread[key] {
            let precomputed = _precomputedFilterByThread.removeValue(forKey: key)
            s.setMessages(m, precomputed: precomputed)
        }
        if let b = _boardSummaryByThread[key] { s.setBoardSummary(b) }
        if let j = _jobByThread[key] { s.setJob(j) }
        s.isLoading = _loadingThreadIds.contains(key); s.isSending = _sendingThreadIds.contains(key)
        threadStates[key] = s
        evictInactiveThreadsIfNeeded(keeping: key)
        return s
    }

    func touchThreadLRU(_ threadId: String) {
        guard !threadId.isEmpty, threadId != "_empty_" else { return }
        if let idx = threadLRUOrder.firstIndex(of: threadId) {
            if idx != threadLRUOrder.count - 1 {
                threadLRUOrder.remove(at: idx)
                threadLRUOrder.append(threadId)
            }
        } else {
            threadLRUOrder.append(threadId)
        }
    }

    /// P1 内存治理：常驻内存最多保留最近 12 个活跃线程的消息与状态，其余仅留磁盘 ChatLocalCache 按需 5ms 热载，防 Jetsam 强杀。
    func evictInactiveThreadsIfNeeded(keeping protectedThreadId: String? = nil) {
        guard threadLRUOrder.count > Self.maxCachedThreadsInMemory else { return }
        var protected: Set<String> = ["_empty_"]
        if let protectedThreadId, !protectedThreadId.isEmpty { protected.insert(protectedThreadId) }
        if let activeSSE = activeThreadIdForSSE, !activeSSE.isEmpty { protected.insert(activeSSE) }
        if let primaryTid = primaryBot?.activeThreadId, !primaryTid.isEmpty { protected.insert(primaryTid) }

        var idx = 0
        while threadLRUOrder.count > Self.maxCachedThreadsInMemory && idx < threadLRUOrder.count {
            let candidate = threadLRUOrder[idx]
            if protected.contains(candidate)
                || _loadingThreadIds.contains(candidate)
                || outboxQueue.pendingCount(for: candidate) > 0
                || threadStates[candidate]?.activeStreamBubble.isActive == true
                || !(threadStates[candidate]?.outboundStatesByMessageId.isEmpty ?? true) {
                idx += 1
                continue
            }
            threadLRUOrder.remove(at: idx)
            threadStates.removeValue(forKey: candidate)
            _messagesByThread.removeValue(forKey: candidate)
            _precomputedFilterByThread.removeValue(forKey: candidate)
            _boardSummaryByThread.removeValue(forKey: candidate)
            _sessionLedgerByThread.removeValue(forKey: candidate)
            _jobByThread.removeValue(forKey: candidate)
        }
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
        _boardSummaryByThread.removeAll(); _sessionLedgerByThread.removeAll(); _jobByThread.removeAll(); _loadingThreadIds.removeAll(); _sendingThreadIds.removeAll()
        outboxQueue.resetAll()
        threadLRUOrder.removeAll()
        for s in threadStates.values {
            s.activeStreamBubble.reset(); s.setMessages([]); s.setBoardSummary(nil); s.setJob(nil); s.clearLiveActivity(); s.isLoading = false; s.isSending = false
            s.outboundStatesByMessageId.removeAll()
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
        let changed = _boardSummaryByThread[threadId] != summary
        _boardSummaryByThread[threadId] = summary
        threadStates[threadId]?.setBoardSummary(summary)
        if changed, !threadId.isEmpty {
            let msgs = _messagesByThread[threadId] ?? []
            let tailMsgs = msgs.count > 30 ? Array(msgs.suffix(30)) : msgs
            let merged = LunaBoardSessionHistoryMerger.reconcileLedger(
                threadId: threadId,
                existing: _sessionLedgerByThread[threadId],
                messages: tailMsgs,
                boardSummary: summary,
                card: nil,
                task: nil,
                digests: digestsByTurnId,
                fallbackTitle: "",
                isDoneColumn: false,
                isWorking: false
            )
            if !merged.rounds.isEmpty {
                _sessionLedgerByThread[threadId] = merged
            }
        }
        if threadStates[threadId]?.liveActivity != nil { syncSystemLiveActivity() }
    }
    func setThreadSessionLedger(_ ledger: LunaBoardSessionLedger, for threadId: String, persist: Bool = true) {
        guard !threadId.isEmpty else { return }
        guard _sessionLedgerByThread[threadId] != ledger else { return }
        _sessionLedgerByThread[threadId] = ledger
        if persist {
            let msgs = _messagesByThread[threadId] ?? []
            localCache.saveThreadAsync(
                threadId: threadId,
                messages: msgs,
                digests: digestsByTurnId,
                boardSummary: _boardSummaryByThread[threadId],
                sessionLedger: ledger
            )
        }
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
                let cleanReason = job.reason.flatMap { raw -> String? in
                    let s = LunaNotificationCopySanitizer.sanitizeSummary(raw, fallback: "", maxLength: 60)
                    return s.isEmpty ? nil : s
                }
                let fallbackMsg = (_messagesByThread[tid] ?? []).last(where: { !$0.isUser && !$0.displayText.isEmpty })?.displayText
                let cleanFallback = fallbackMsg.flatMap { raw -> String? in
                    let s = LunaNotificationCopySanitizer.sanitizeSummary(raw, fallback: "", maxLength: 60)
                    return s.isEmpty ? nil : s
                }
                LunaNotificationManager.shared.notifyTaskTransition(dedupKey: "\(tid):needsInput:\(Int(active.startedAt.timeIntervalSince1970))", botId: active.botId, botName: active.botName, threadId: tid, taskTitle: active.taskTitle, outcome: .needsInput, isPrimary: active.isPrimary, summary: cleanReason ?? cleanFallback)
            }
        }
        var lastTerminal: (prev: TrackedActiveTask, phase: LunaLiveActivityPhase, summary: String?, steps: Int)? = nil
        for (tid, prev) in trackedActiveTasks where running[tid] == nil {
            let job = _jobByThread[tid], st = (job?.state ?? "").lowercased()
            let needs = job?.isAwaitingUserConfirmation == true
            let failed = st == "failed" || st == "error" || (job?.counts?.failed ?? 0) > 0
            let cancelled = st == "cancelled" || st == "canceled" || st == "stopped" || st == "aborted"
            let outcome: LunaTaskCompletionOutcome = needs ? .needsInput : (failed ? .failed : .completed)
            // 先清洗 job.reason（拦截 "Nothing is running in this conversation" 等英文系统句），无效时再回落到最后一条机器人中文回复
            let cleanReason = job?.reason.flatMap { raw -> String? in
                let s = LunaNotificationCopySanitizer.sanitizeSummary(raw, fallback: "", maxLength: 60)
                return s.isEmpty ? nil : s
            }
            let lastAssistantText = (_messagesByThread[tid] ?? []).last(where: { !$0.isUser && !$0.displayText.isEmpty })?.displayText
            let cleanReply = lastAssistantText.flatMap { raw -> String? in
                let s = LunaNotificationCopySanitizer.sanitizeSummary(raw, fallback: "", maxLength: 60)
                return s.isEmpty ? nil : s
            }
            let summary = cleanReason ?? cleanReply
            LunaNotificationManager.shared.notifyTaskTransition(dedupKey: "\(tid):\(outcome.rawValue):\(Int(prev.startedAt.timeIntervalSince1970))", botId: prev.botId, botName: prev.botName, threadId: tid, taskTitle: prev.taskTitle, outcome: outcome, isPrimary: prev.isPrimary, summary: summary)
            let livePhase: LunaLiveActivityPhase = needs ? .needsInput : (failed ? .failed : (cancelled ? .cancelled : .completed))
            lastTerminal = (prev, livePhase, livePhase.isTerminal ? nil : cleanReason, threadStates[tid]?.liveActivity?.steps.count ?? 0)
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
                    statusText: LunaFriendlyActionTranslator.sanitizeProcessText(term.summary, fallback: "等你确认，轻点直达") ?? "等你确认，轻点直达",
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
                    return LunaFriendlyActionTranslator.sanitizeProcessText(job?.reason, fallback: "等你确认，轻点直达") ?? "等你确认，轻点直达"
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
                ? (LunaFriendlyActionTranslator.sanitizeProcessText(_jobByThread[tid]?.reason, fallback: "等你确认，轻点直达") ?? "等你确认，轻点直达")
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
        if _sessionLedgerByThread[threadId] == nil, let ledger = snap.sessionLedger { _sessionLedgerByThread[threadId] = ledger }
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

    /// 改连本机助手时彻底清理旧远端主控机残留的 Keychain 与内存 Token，避免跨源携带异机 Token。
    public func resetRemoteCredentialsForLocalHost() {
        cachedMausBotToken = ""
        LunaKeychain.deleteMausBotToken()
        isAuthExpiredError = false
    }

    public func applyConfig(baseURL rawURL: String, token rawToken: String?, triggerInitialSync: Bool = true, clearToken: Bool = false) {
        let oldBaseURL = APIClient.trimBaseURL(self.baseURL)
        let cleanURL = APIClient.trimBaseURL(LunaAPIConfig.migrateLegacyCloudServerURL(rawURL))
        let baseURLChanged = !cleanURL.isEmpty && cleanURL != oldBaseURL
        if !cleanURL.isEmpty { baseURL = cleanURL; defaults.set(cleanURL, forKey: baseURLKey) }
        if clearToken {
            resetRemoteCredentialsForLocalHost()
        } else if let tok = rawToken?.trimmingCharacters(in: .whitespacesAndNewlines), !tok.isEmpty {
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
