import Foundation
import Testing
@testable import LunaConnectKit

struct LunaThreadBusyPolicyTests {

    @Test("权威线程 job 为 idle 时，即使 bot.isBusy 仍陈旧为 true 也必须判定为空闲")
    func idleJobOverridesStaleBotBusy() {
        let busy = LunaThreadBusyPolicy.resolveIsThreadBusy(
            hasJobSnapshot: true,
            jobIsActive: false,
            isMainThread: true,
            botMainThreadBusy: true
        )
        #expect(busy == false)
    }

    @Test("线程 job 为 active 时判定为忙碌")
    func activeJobIsBusy() {
        let busy = LunaThreadBusyPolicy.resolveIsThreadBusy(
            hasJobSnapshot: true,
            jobIsActive: true,
            isMainThread: false,
            botMainThreadBusy: false
        )
        #expect(busy == true)
    }

    @Test("尚未拉到线程 job 时，主会话可回退到主线程 busy 状态，子会话不误判")
    func missingJobFallsBackOnlyForMainThread() {
        #expect(
            LunaThreadBusyPolicy.resolveIsThreadBusy(
                hasJobSnapshot: false,
                jobIsActive: false,
                isMainThread: true,
                botMainThreadBusy: true
            ) == true
        )
        #expect(
            LunaThreadBusyPolicy.resolveIsThreadBusy(
                hasJobSnapshot: false,
                jobIsActive: false,
                isMainThread: false,
                botMainThreadBusy: true
            ) == false
        )
    }

    @Test("SSE 断连漏收尾但 job 已 idle 且最新助手消息已落库时，自动收尾清除假思考态")
    func idleJobFinalizesStuckLiveActivityWithPersistedReply() {
        let now = Date(timeIntervalSince1970: 1_765_400_120)
        let startedAt = now.addingTimeInterval(-107)
        let replyDate = now.addingTimeInterval(-10)
        let action = LunaThreadBusyPolicy.reconcileLiveActivityOnIdleJob(
            liveActivityStartedAt: startedAt,
            liveActivityIsProcessing: true,
            liveActivityIsFailed: false,
            isSending: false,
            hasActiveStreamBubble: false,
            jobIsActive: false,
            jobFetchedAt: now,
            latestPersistedAssistantMessageDate: replyDate
        )
        #expect(action == .finalizeWithLatestMessage)
    }

    @Test("SSE 断连或时钟偏移导致消息时间早于开始时间，job 已 idle 仍必须清掉假思考态")
    func idleJobClearsStuckLiveActivityEvenWithoutMatchingMessageTimestamp() {
        let now = Date(timeIntervalSince1970: 1_765_400_120)
        let startedAt = now.addingTimeInterval(-107)
        let oldReplyDate = startedAt.addingTimeInterval(-120)
        let action = LunaThreadBusyPolicy.reconcileLiveActivityOnIdleJob(
            liveActivityStartedAt: startedAt,
            liveActivityIsProcessing: true,
            liveActivityIsFailed: false,
            isSending: false,
            hasActiveStreamBubble: false,
            jobIsActive: false,
            jobFetchedAt: now,
            latestPersistedAssistantMessageDate: oldReplyDate
        )
        #expect(action == .clear)
    }

    @Test("竞态保护：新轮思考开始于旧 loadJob 发出之后，旧 idle 响应绝不误清")
    func staleIdleJobDoesNotClearNewerLiveActivity() {
        let fetchedAt = Date(timeIntervalSince1970: 1_765_400_100)
        let newerStartedAt = fetchedAt.addingTimeInterval(0.3)
        let action = LunaThreadBusyPolicy.reconcileLiveActivityOnIdleJob(
            liveActivityStartedAt: newerStartedAt,
            liveActivityIsProcessing: true,
            liveActivityIsFailed: false,
            isSending: false,
            hasActiveStreamBubble: false,
            jobIsActive: false,
            jobFetchedAt: fetchedAt,
            latestPersistedAssistantMessageDate: nil
        )
        #expect(action == .keep)
    }

    @Test("SSE 断连后残留未封口流式气泡且 job 已确认 idle 时自动封口，新增量到达则不误封")
    func idleJobSealsStaleStreamBubbleButPreservesNewerDelta() {
        let fetchedAtMs: Double = 1_765_400_100_000
        #expect(
            LunaThreadBusyPolicy.shouldSealStreamBubbleOnIdleJob(
                jobIsActive: false,
                isSending: false,
                hasActiveStreamBubble: true,
                streamLastUpdatedAtMs: fetchedAtMs - 500,
                jobFetchedAtMs: fetchedAtMs
            ) == true
        )
        #expect(
            LunaThreadBusyPolicy.shouldSealStreamBubbleOnIdleJob(
                jobIsActive: false,
                isSending: false,
                hasActiveStreamBubble: true,
                streamLastUpdatedAtMs: fetchedAtMs + 200,
                jobFetchedAtMs: fetchedAtMs
            ) == false
        )
    }

    @Test("主机器人会话一律不触发客户端本地排队拦截，非主机器人忙碌时才排队")
    func primaryBotNeverQueuesLocally() {
        #expect(
            LunaThreadBusyPolicy.shouldQueueFollowUpLocally(
                isPrimaryBot: true,
                isThreadBusy: true
            ) == false
        )
        #expect(
            LunaThreadBusyPolicy.shouldQueueFollowUpLocally(
                isPrimaryBot: true,
                isThreadBusy: false
            ) == false
        )
        #expect(
            LunaThreadBusyPolicy.shouldQueueFollowUpLocally(
                isPrimaryBot: false,
                isThreadBusy: true
            ) == true
        )
        #expect(
            LunaThreadBusyPolicy.shouldQueueFollowUpLocally(
                isPrimaryBot: false,
                isThreadBusy: false
            ) == false
        )
    }
}
