import Foundation

/// 线程处于 idle 时对残留思考态（liveActivity）的收尾动作
public enum LunaIdleLiveActivityAction: Equatable, Sendable {
    /// 保留当前状态（例如仍在发送中、处于失败提示、或新轮思考晚于本次 job 请求）
    case keep
    /// 已有落库助手回复且时间吻合，归档步骤并结束思考态
    case finalizeWithLatestMessage
    /// 线程已确认空闲但无匹配时间戳的新回复（时钟偏移、中断或漏事件），直接清空残留思考态
    case clear
}

/// 线程忙碌态与假思考残留自动收尾策略（纯函数，双端共用）
public enum LunaThreadBusyPolicy: Sendable {
    /// 客户端与服务端时钟偏移容忍窗口（秒）
    public static let replyTimestampToleranceSeconds: TimeInterval = 30.0

    /// 判定当前聊天线程是否处于忙碌态：
    /// 1. 若已拉取该线程权威 `/api/threads/<tid>/job` 快照，严格以 `jobIsActive` 为准，绝不被陈旧 `bot.isBusy` 或兄弟子线程拖死；
    /// 2. 仅在尚未拿到线程 job 快照时，主会话可回退到 `botMainThreadBusy`（仅主线程自身 busy/activity，不含子任务）。
    public static func resolveIsThreadBusy(
        hasJobSnapshot: Bool,
        jobIsActive: Bool,
        isMainThread: Bool,
        botMainThreadBusy: Bool
    ) -> Bool {
        if hasJobSnapshot {
            return jobIsActive
        }
        return isMainThread && botMainThreadBusy
    }

    /// 当 `/api/threads/<tid>/job` 确认线程已非活跃（idle/done/cancelled/interrupted）时，
    /// 决定如何收尾可能卡死的 `liveActivity`（带请求发起时间竞态保护，防旧 idle 响应误杀刚发出的新一轮思考）。
    public static func reconcileLiveActivityOnIdleJob(
        liveActivityStartedAt: Date,
        liveActivityIsProcessing: Bool,
        liveActivityIsFailed: Bool,
        isSending: Bool,
        hasActiveStreamBubble: Bool,
        jobIsActive: Bool,
        jobFetchedAt: Date,
        latestPersistedAssistantMessageDate: Date?
    ) -> LunaIdleLiveActivityAction {
        guard !jobIsActive,
              liveActivityIsProcessing,
              !liveActivityIsFailed,
              !isSending,
              !hasActiveStreamBubble else {
            return .keep
        }
        // 竞态保护：若本轮思考是在本次 loadJob 请求发出之后才启动的，忽略旧的 idle 响应
        guard liveActivityStartedAt <= jobFetchedAt else {
            return .keep
        }
        if let replyDate = latestPersistedAssistantMessageDate,
           replyDate.timeIntervalSince(liveActivityStartedAt) >= -replyTimestampToleranceSeconds {
            return .finalizeWithLatestMessage
        }
        return .clear
    }

    /// 当 `/api/threads/<tid>/job` 确认线程已 idle 且 SSE 断连漏收尾导致流式气泡仍未封口时，
    /// 仅在气泡最后增量早于本次 job 请求发起时间时自动封口，防止误封新轮刚到的增量。
    public static func shouldSealStreamBubbleOnIdleJob(
        jobIsActive: Bool,
        isSending: Bool,
        hasActiveStreamBubble: Bool,
        streamLastUpdatedAtMs: Double,
        jobFetchedAtMs: Double
    ) -> Bool {
        guard !jobIsActive, !isSending, hasActiveStreamBubble else { return false }
        return streamLastUpdatedAtMs <= jobFetchedAtMs
    }

    /// 主机器人（默认主助手）的会话一律不允许客户端本地排队拦截，消息随时直发服务端；
    /// 仅非主机器人在忙碌时才走本地排队追问。
    public static func shouldQueueFollowUpLocally(
        isPrimaryBot: Bool,
        isThreadBusy: Bool
    ) -> Bool {
        guard !isPrimaryBot else { return false }
        return isThreadBusy
    }
}
