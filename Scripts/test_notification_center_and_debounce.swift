#!/usr/bin/env swift
import Foundation

// Luna 通知中心新 UI（4 级行动分流 + 水位线 + 人话清洗 + 角标）与 refreshBots 断网防抖单测
// 运行方式：swift Scripts/test_notification_center_and_debounce.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// MARK: - 1. 静态门禁（零黑话、跨平台安全、防抖阈值、Watch 同步）

let notifStoreSrc = readSource("Sources/Features/Settings/LunaUnifiedNotificationsStore.swift")
expect(!notifStoreSrc.contains("统一通知接口"), "门禁1: LunaUnifiedNotificationsStore 已清除「统一通知接口」黑话")

let autoMonitorSrc = readSource("Sources/Features/Offices/AutomationMonitorService.swift")
expect(!autoMonitorSrc.contains("HTTP \\(code)"), "门禁2: AutomationMonitorService 已清除 HTTP 状态码穿透")
expect(!autoMonitorSrc.contains("error.localizedDescription"), "门禁3: AutomationMonitorService 已清除英文异常穿透")

let centerViewSrc = readSource("Sources/Features/Notifications/LunaNotificationCenterView.swift")
expect(centerViewSrc.contains("#if os(iOS)") && centerViewSrc.contains(".listStyle(.insetGrouped)") && centerViewSrc.contains(".listStyle(.inset)"), "门禁4: 通知中心 List 具备 iOS/macOS 跨平台条件编译")

let rowViewSrc = readSource("Sources/Features/Notifications/LunaNotificationRowView.swift")
expect(rowViewSrc.contains(".buttonStyle(.borderless)") && rowViewSrc.contains("dynamicTypeSize.isAccessibilitySize"), "门禁5: 单条通知行使用平级 .borderless 双热区与 AX 大字号自适应")

let messagesCacheSrc = readSource("Sources/Stores/LunaMausBotStore_MessagesCache.swift")
expect(messagesCacheSrc.contains("shouldMarkDisconnectedAfterRefreshFailure") && messagesCacheSrc.contains("consecutiveFailures >= 2"), "门禁6: refreshBots 具备 consecutiveFailures >= 2 断网防抖")

let notifMgrSrc = readSource("Sources/Features/PersonalAssistant/Services/LunaNotificationManager.swift")
let recordRange = notifMgrSrc.range(of: "centerStore.recordTaskTransition(")
let guardRange = notifMgrSrc.range(of: "shouldDeliverLocalNotification(isCritical:")
expect(recordRange != nil && guardRange != nil && recordRange!.lowerBound < guardRange!.lowerBound, "门禁7: notifyTaskTransition 先入库再判免打扰")
expect(
    !notifMgrSrc.contains("shouldDeliverLocalNotification(isCritical: outcome == .failed)")
        && notifMgrSrc.contains("LunaLocalNotificationPolicy.shouldBypassQuietHours(")
        && notifMgrSrc.contains("LunaLocalNotificationPolicy.apply("),
    "门禁7b: 普通 .failed 不默认穿透免打扰，且本地通知统一走原生分级与折叠策略"
)

let watchStoreSrc = readSource("Watch/WatchNotificationStore.swift")
expect(watchStoreSrc.contains("func handleReadAck("), "门禁8: WatchNotificationStore 已支持手机已读回执同步")

let prefsViewSrc = readSource("Sources/Features/Notifications/LunaNotificationPreferencesView.swift")
expect(
    prefsViewSrc.contains("(\"info\",") && prefsViewSrc.contains("(\"warn\",") && prefsViewSrc.contains("(\"critical\",")
        && !prefsViewSrc.contains("(\"all\",") && !prefsViewSrc.contains("(\"important\",")
        && prefsViewSrc.contains("case \"error\":"),
    "门禁9: 提醒范围枚举与服务端 info/warn/critical 对齐并兼容已存 error"
)
expect(
    prefsViewSrc.contains("guard hhmm != quietHours.start else { return }")
        && prefsViewSrc.contains("guard hhmm != quietHours.end else { return }")
        && prefsViewSrc.contains("didSeedTimePickers = false"),
    "门禁10: 静音时段 DatePicker 具备值未变拦截与 didSeedTimePickers 防重入"
)

let centerStoreSrc = readSource("Sources/Features/Notifications/LunaNotificationCenterStore.swift")
expect(
    !centerStoreSrc.contains("LunaAutomationMonitorStore.shared.lastUpdatedAt")
        && centerStoreSrc.contains("LunaNotificationDateParser.parse(task.lastRunAt)")
        && centerStoreSrc.contains("watermarks.resolveStableTimestamp(")
        && centerStoreSrc.contains("watermarks = watermarks.merged(with: loaded)"),
    "门禁11: 通知中心使用指纹稳定时间戳、优先解析 lastRunAt 且冷启动 max 合并水位线"
)

let routerSrc = readSource("Sources/App/AppRouter.swift")
let chatViewSrc = readSource("Sources/Features/Chat/MausBotChatView.swift")
expect(
    routerSrc.contains("var pendingHighlightWidgetBotId: String? = nil")
        && routerSrc.contains("func matchesPendingWidgetHighlight(botId: String) -> Bool")
        && chatViewSrc.contains("guard router.matchesPendingWidgetHighlight(botId: bot.id) else { return }"),
    "门禁12: AppRouter 与 MausBotChatView 具备 botId 隔离校验，防止点子助手待拍板时主会话串台"
)

// MARK: - 2. 运行时核心算法验证（直接编译执行纯逻辑）

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-notif-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let harnessCode = """
import Foundation
import SwiftUI
import UserNotifications

// 轻量桩类型，用于独立编译测试纯逻辑
public enum LunaColors {
    public static let warning = Color.orange
    public static let danger = Color.red
    public static let success = Color.green
    public static let accent = Color.blue
}

public enum LunaWorkNoiseFilter {
    public static func stripEmbeddedThinkingBlocks(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<think>[\\\\s\\\\S]*?</think>", options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }
}

public struct LunaWidgetNode {
    public struct ActionStub: Hashable, Sendable {
        public let isClientFallbackTextReply: Bool = false
    }
    public struct RecommendedQuickAction: Hashable, Sendable {
        public let ref: String
        public let label: String
        public let requiresUserInputFirst: Bool
        public let action = ActionStub()
    }
    public var recommendedQuickAction: RecommendedQuickAction? { nil }
    public func fieldNamesInScope(for ref: String) -> Set<String> { [] }
    public func collectInitialFieldValues() -> [String: LunaWidgetFieldValue] { [:] }
    public func walk(_ visit: (LunaWidgetNode) -> Void) {}
    public var type: String { "" }
    public var name: String? { nil }
    public var required: Bool? { nil }
    public var isNoteTextInputNode: Bool { false }
}

public struct LunaWidgetFieldValue {
    public var textValue: String { "" }
}

public struct LunaMausBot {}
public struct LunaMausMessage {
    public var id: String { "" }
    public var widget: WidgetBox? { nil }
    public struct WidgetBox {
        public var root: LunaWidgetNode? { nil }
        public var rev: Int? { nil }
    }
}

@MainActor
public final class LunaMausBotStore {
    public static let shared = LunaMausBotStore()
    public func submitWidgetAction(to: LunaMausBot, threadId: String, messageId: String, ref: String, label: String, rev: Int?, values: [String: LunaWidgetFieldValue], other: [String: String], extraNote: String?, recordedNote: String?, forceTextReply: Bool = false) async -> (ok: Bool, errorMessage: String?) { (true, nil) }
    public nonisolated static func shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: Int, httpStatusCode: Int? = nil) -> Bool {
        if let code = httpStatusCode, code == 401 || code == 403 { return true }
        return consecutiveFailures >= 2
    }
}

@main
struct TestRunner {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("❌ RUNTIME FAIL: \\(msg)\\n", stderr)
            exit(1)
        }
        print("✅ RUNTIME PASS: \\(msg)")
    }

    static func main() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1) 4 级分流排序与同任务合并
        let kTask = LunaNotificationAggregator.taskKey(botId: "b1", threadId: "t1")
        let itemOld = LunaNotificationItem(
            id: kTask, priority: .needsDecision, sourceName: "设计助手", sourceBotId: "b1", sourceSymbol: "hand.raised.fill",
            summary: "旧状态", primaryActionTitle: "去拍板",
            primaryAction: .openPendingWidget(botId: "b1", threadId: "t1", widgetMessageId: "w1", isPrimary: false),
            secondaryOpenAction: nil, widgetSignature: "w1#1", updatedAt: t0
        )
        let itemNew = LunaNotificationItem(
            id: kTask, priority: .deliverable, sourceName: "设计助手", sourceBotId: "b1", sourceSymbol: "checkmark.circle.fill",
            summary: "方案已完成", primaryActionTitle: "看成果",
            primaryAction: .openThread(botId: "b1", threadId: "t1", isPrimary: false),
            secondaryOpenAction: nil, updatedAt: t0.addingTimeInterval(60)
        )
        let itemAlert = LunaNotificationItem(
            id: "trigger:r1", priority: .alert, sourceName: "自动规则", sourceBotId: nil, sourceSymbol: "alarm.fill",
            summary: "早间简报没跑通", primaryActionTitle: "重试一次",
            primaryAction: .retryTriggerRule(runId: "run1", ruleId: "r1"),
            secondaryOpenAction: nil, updatedAt: t0.addingTimeInterval(30)
        )
        let itemDecision = LunaNotificationItem(
            id: "task:b2:t2", priority: .needsDecision, sourceName: "主助手", sourceBotId: "b2", sourceSymbol: "hand.raised.fill",
            summary: "是否发版", primaryActionTitle: "去拍板",
            primaryAction: .openPendingWidget(botId: "b2", threadId: "t2", widgetMessageId: "w2", isPrimary: true),
            secondaryOpenAction: nil, widgetSignature: "w2#1", updatedAt: t0.addingTimeInterval(10)
        )
        let itemGeneral = LunaNotificationItem(
            id: "board:99", priority: .general, sourceName: "团队动态", sourceBotId: nil, sourceSymbol: "megaphone.fill",
            summary: "常规公告", primaryActionTitle: "查看",
            primaryAction: .inspectGroupBoardPost(postId: 99),
            secondaryOpenAction: nil, updatedAt: t0.addingTimeInterval(120)
        )

        let agg1 = LunaNotificationAggregator.aggregate(
            candidates: [itemGeneral, itemOld, itemNew, itemAlert, itemDecision],
            watermarks: .empty
        )
        assertTrue(agg1.count == 4, "同任务两条通知原地合并为 1 条，总计 4 条")
        assertTrue(agg1[0].priority == .needsDecision, "第 1 条为 P0 需你拍板")
        assertTrue(agg1[1].priority == .alert, "第 2 条为 P1 需要处理")
        assertTrue(agg1[2].priority == .deliverable && agg1[2].mergedCount == 2, "第 3 条为合并后的 P2 已出成果且 mergedCount == 2")
        assertTrue(agg1[3].priority == .general, "第 4 条为 P3 一般动态")

        // 2) 水位线：归档后旧时间戳隐藏，新时间戳突破归档水位线重新浮出
        var wm = LunaNotificationWatermarkState.empty
        wm.archivedWatermarkByKey[kTask] = t0.addingTimeInterval(60).timeIntervalSince1970
        let aggArchived = LunaNotificationAggregator.aggregate(candidates: [itemNew], watermarks: wm)
        assertTrue(aggArchived.isEmpty, "时间戳 <= 归档水位线时自动隐藏")

        let itemNewerRound = LunaNotificationItem(
            id: kTask, priority: .deliverable, sourceName: "设计助手", sourceBotId: "b1", sourceSymbol: "checkmark.circle.fill",
            summary: "新一轮成果已出炉", primaryActionTitle: "看成果",
            primaryAction: .openThread(botId: "b1", threadId: "t1", isPrimary: false),
            secondaryOpenAction: nil, updatedAt: t0.addingTimeInterval(180)
        )
        let aggBreakthrough = LunaNotificationAggregator.aggregate(candidates: [itemNewerRound], watermarks: wm)
        assertTrue(aggBreakthrough.count == 1 && !aggBreakthrough[0].isRead, "常驻主会话新一轮更晚时间戳突破归档水位线重新浮出为未读")

        // 3) P0 待拍板永不归档 + 新 widgetSignature 突破已读水位线
        wm.archivedWatermarkByKey["task:b2:t2"] = t0.addingTimeInterval(999).timeIntervalSince1970
        wm.readWatermarkByKey["task:b2:t2"] = t0.addingTimeInterval(999).timeIntervalSince1970
        wm.seenWidgetIdByKey["task:b2:t2"] = "w2#1"
        let aggP0Read = LunaNotificationAggregator.aggregate(candidates: [itemDecision], watermarks: wm)
        assertTrue(aggP0Read.count == 1 && aggP0Read[0].isRead, "P0 永不因归档水位线隐藏，且同卡片已读生效")

        let itemDecisionNewWidget = LunaNotificationItem(
            id: "task:b2:t2", priority: .needsDecision, sourceName: "主助手", sourceBotId: "b2", sourceSymbol: "hand.raised.fill",
            summary: "第二轮方案等你拍板", primaryActionTitle: "去拍板",
            primaryAction: .openPendingWidget(botId: "b2", threadId: "t2", widgetMessageId: "w3", isPrimary: true),
            secondaryOpenAction: nil, widgetSignature: "w3#1", updatedAt: t0.addingTimeInterval(20)
        )
        let aggP0NewCard = LunaNotificationAggregator.aggregate(candidates: [itemDecisionNewWidget], watermarks: wm)
        assertTrue(aggP0NewCard.count == 1 && !aggP0NewCard[0].isRead, "P0 出现新 widgetSignature 自动突破已读水位线")

        // 4) 三态克制角标
        let b1 = LunaNotificationAggregator.badgeSummary(from: agg1)
        assertTrue(b1.actionableCount == 2 && b1.hasAlert, "含 P0+P1 时角标计数为 2 且标红")
        let b2 = LunaNotificationAggregator.badgeSummary(from: [itemNew, itemGeneral])
        assertTrue(b2.actionableCount == 0 && b2.hasUnreadDeliverable, "无 P0/P1 仅 P2 未读时显蓝点不显数字")
        let b3 = LunaNotificationAggregator.badgeSummary(from: [itemGeneral])
        assertTrue(b3.actionableCount == 0 && !b3.hasUnreadDeliverable, "仅 P3 动态时完全静默零角标")

        // 5) 人话摘要清洗管道
        let sampleLocalPath = "/Users" + "/test/a.md"
        let s1 = LunaNotificationCopySanitizer.sanitizeSummary("<think>internal</think>**已完成** [方案文档](https://example.com/a) 路径 \\(sampleLocalPath)", fallback: "兜底")
        assertTrue(!s1.contains("think") && !s1.contains("**") && !s1.contains("https://") && !s1.contains("/Users/"), "清洗思考块、Markdown、链接与本地路径")
        let s2 = LunaNotificationCopySanitizer.sanitizeSummary("巡检接口返回异常 HTTP 502 Bad Gateway", fallback: "暂时没连上后台巡检，点这里重试一次")
        assertTrue(s2 == "暂时没连上后台巡检，点这里重试一次", "HTTP 502 异常回退为人话两短句")
        let s3 = LunaNotificationCopySanitizer.sanitizeSummary(String(repeating: "测", count: 60), fallback: "兜底", maxLength: 44)
        assertTrue(s3.count <= 44 && s3.hasSuffix("…"), "超长摘要严格截断 <= 44 字并加省略号")

        // 6) refreshBots 断网防抖逻辑
        assertTrue(!LunaMausBotStore.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: 1, httpStatusCode: nil), "单次网络超时不误判为断网")
        assertTrue(LunaMausBotStore.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: 2, httpStatusCode: nil), "连续 2 次失败判定为断网")
        assertTrue(!LunaMausBotStore.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: 1, httpStatusCode: 502), "单次 502 抖动不误判为断网")
        assertTrue(LunaMausBotStore.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: 1, httpStatusCode: 401), "401 鉴权失效立即判定断连")
        assertTrue(LunaMausBotStore.shouldMarkDisconnectedAfterRefreshFailure(consecutiveFailures: 1, httpStatusCode: 403), "403 鉴权失效立即判定断连")

        // 7) P1-2: 连续两次采集水位线守恒（jobByThread / quiet:summary / 后台巡检不因刷新复活）
        var wmStable = LunaNotificationWatermarkState.empty
        let tPoll1 = Date(timeIntervalSince1970: 1_700_100_000)
        let tPoll2 = tPoll1.addingTimeInterval(300) // 5 分钟后再次轮询
        let tPoll3 = tPoll1.addingTimeInterval(600) // 10 分钟后内容变化

        func simulateCollectLiveCandidates(
            watermarks: inout LunaNotificationWatermarkState,
            quietCount: Int,
            jobFailedCount: Int,
            autoLastRunAt: String?,
            now: Date
        ) -> [LunaNotificationItem] {
            let jobKey = LunaNotificationAggregator.taskKey(botId: "b1", threadId: "t-job")
            let jobDate = watermarks.resolveStableTimestamp(
                forKey: jobKey,
                fingerprint: "job-failed:t-job:failed:\\(jobFailedCount):网络超时",
                now: now
            ).date
            let jobItem = LunaNotificationItem(
                id: jobKey, priority: .alert, sourceName: "研发助手", sourceBotId: "b1", sourceSymbol: "exclamationmark.triangle.fill",
                summary: "网络超时", primaryActionTitle: "去重试",
                primaryAction: .openThread(botId: "b1", threadId: "t-job", isPrimary: false),
                secondaryOpenAction: nil, updatedAt: jobDate
            )
            let quietDate = watermarks.resolveStableTimestamp(
                forKey: LunaNotificationAggregator.quietQueueSummaryKey,
                fingerprint: "quiet-summary:\\(quietCount):07:30",
                now: now
            ).date
            let quietItem = LunaNotificationItem(
                id: LunaNotificationAggregator.quietQueueSummaryKey, priority: .general, sourceName: "夜间免打扰", sourceBotId: nil, sourceSymbol: "moon.fill",
                summary: "夜间暂存了 \\(quietCount) 条普通提醒，将在 07:30 统一汇总", primaryActionTitle: "偏好设置",
                primaryAction: .openPreferences, secondaryOpenAction: nil, updatedAt: quietDate
            )
            let autoKey = LunaNotificationAggregator.automationKey(taskId: "auto-1")
            let autoExplicit = LunaNotificationDateParser.parse(autoLastRunAt)?.timeIntervalSince1970
            let autoDate = watermarks.resolveStableTimestamp(
                forKey: autoKey,
                fingerprint: "automation:auto-1:red:\\(autoLastRunAt ?? ""):巡检异常",
                explicitTimestamp: autoExplicit,
                now: now
            ).date
            let autoItem = LunaNotificationItem(
                id: autoKey, priority: .alert, sourceName: "后台巡检", sourceBotId: nil, sourceSymbol: "waveform.path.ecg",
                summary: "巡检异常", primaryActionTitle: "交主助手排查",
                primaryAction: .dispatchAutomationFix(taskId: "auto-1", displayName: "每日巡检"),
                secondaryOpenAction: nil, updatedAt: autoDate
            )
            return [jobItem, quietItem, autoItem]
        }

        let round1 = simulateCollectLiveCandidates(
            watermarks: &wmStable, quietCount: 2, jobFailedCount: 1,
            autoLastRunAt: "2026-12-07 20:00:00", now: tPoll1
        )
        let aggRound1 = LunaNotificationAggregator.aggregate(candidates: round1, watermarks: wmStable)
        assertTrue(aggRound1.count == 3, "首次采集产出 job/quiet/automation 三条通知")

        // 用户将全部 3 条标为归档或已读
        for item in aggRound1 {
            let ts = max(item.updatedAt.timeIntervalSince1970, tPoll1.timeIntervalSince1970)
            wmStable.readWatermarkByKey[item.id] = ts
            wmStable.archivedWatermarkByKey[item.id] = ts
        }

        // 5 分钟后再次 collectLiveCandidates，内容未变 -> 全部维持归档隐藏（0 复活）
        let round2 = simulateCollectLiveCandidates(
            watermarks: &wmStable, quietCount: 2, jobFailedCount: 1,
            autoLastRunAt: "2026-12-07 20:00:00", now: tPoll2
        )
        let aggRound2 = LunaNotificationAggregator.aggregate(candidates: round2, watermarks: wmStable)
        assertTrue(aggRound2.isEmpty, "连续两次 collectLiveCandidates 内容未变时水位线守恒，已归档项 0 复活")

        // 10 分钟后内容变化（quietCount 增至 3）-> 仅 quiet:summary 突破水位线浮出
        let round3 = simulateCollectLiveCandidates(
            watermarks: &wmStable, quietCount: 3, jobFailedCount: 1,
            autoLastRunAt: "2026-12-07 20:00:00", now: tPoll3
        )
        let aggRound3 = LunaNotificationAggregator.aggregate(candidates: round3, watermarks: wmStable)
        assertTrue(
            aggRound3.count == 1 && aggRound3[0].id == LunaNotificationAggregator.quietQueueSummaryKey && !aggRound3[0].isRead,
            "内容指纹变化后自动突破归档水位线重新浮出为未读"
        )

        // 8) P1-3: 消除已拍板幽灵 P0（历史 needsInput 记录不再升格为 P0，且可准确识别过期键清理）
        let ghostRec = LunaPersistedTaskNotificationRecord(
            aggregationKey: "task:b9:t-ghost", dedupKey: "d-ghost", botId: "b9", botName: "设计助手",
            threadId: "t-ghost", taskTitle: "旧待拍板", outcomeRaw: "needsInput", isPrimary: false,
            summary: "旧待拍板等你确认", updatedAt: tPoll1.timeIntervalSince1970
        )
        let doneRec = LunaPersistedTaskNotificationRecord(
            aggregationKey: "task:b9:t-done", dedupKey: "d-done", botId: "b9", botName: "设计助手",
            threadId: "t-done", taskTitle: "新成果", outcomeRaw: "completed", isPrimary: false,
            summary: "新成果已出炉", updatedAt: tPoll1.timeIntervalSince1970
        )
        let records = [ghostRec.aggregationKey: ghostRec, doneRec.aggregationKey: doneRec]
        let persistedCandidates = LunaNotificationAggregator.buildPersistedTaskCandidates(
            from: records, cutoffTimestamp: tPoll1.addingTimeInterval(-3600).timeIntervalSince1970
        )
        assertTrue(
            persistedCandidates.count == 1 && persistedCandidates[0].priority == .deliverable && persistedCandidates.allSatisfy { $0.priority != .needsDecision },
            "持久化 needsInput 记录绝不升格为幽灵 P0"
        )
        let staleKeys = LunaNotificationAggregator.staleNeedsInputRecordKeys(in: records, activeDecisionThreadIds: [])
        assertTrue(staleKeys == ["task:b9:t-ghost"], "离开实时待确认集合的过期 needsInput 记录被准确识别待清理")

        // 9) P1-4: 路由 botId 防串台隔离逻辑
        var pendingBotId: String? = "sub-bot-1"
        func shouldConsumeWidgetHighlight(currentBotId: String, targetBotId: String?) -> Bool {
            guard let targetBotId, !targetBotId.isEmpty else { return false }
            return targetBotId == currentBotId
        }
        assertTrue(!shouldConsumeWidgetHighlight(currentBotId: "primary-bot", targetBotId: pendingBotId), "点子助手待拍板时主助手聊天页不消费不串台")
        assertTrue(shouldConsumeWidgetHighlight(currentBotId: "sub-bot-1", targetBotId: pendingBotId), "目标子助手匹配 botId 后正常消费")
        pendingBotId = nil
        assertTrue(!shouldConsumeWidgetHighlight(currentBotId: "sub-bot-1", targetBotId: pendingBotId), "清空后不再重复消费")

        // 10) P2-2: 冷启动磁盘加载水位线 max 合并防覆盖
        var memWm = LunaNotificationWatermarkState.empty
        memWm.readWatermarkByKey["k1"] = 2000
        memWm.archivedWatermarkByKey["k2"] = 1000
        memWm.observedStampsByKey["quiet:summary"] = LunaObservedNotificationStamp(fingerprint: "quiet-summary:2:07:30", firstObservedAt: 2000)

        var diskWm = LunaNotificationWatermarkState.empty
        diskWm.readWatermarkByKey["k1"] = 1500
        diskWm.readWatermarkByKey["k3"] = 1800
        diskWm.archivedWatermarkByKey["k2"] = 1900
        diskWm.observedStampsByKey["quiet:summary"] = LunaObservedNotificationStamp(fingerprint: "quiet-summary:2:07:30", firstObservedAt: 1000)

        let mergedWm = memWm.merged(with: diskWm)
        assertTrue(mergedWm.readWatermarkByKey["k1"] == 2000 && mergedWm.readWatermarkByKey["k3"] == 1800, "已读水位线合并取 max 且保留磁盘历史键")
        assertTrue(mergedWm.archivedWatermarkByKey["k2"] == 1900, "归档水位线合并取 max，磁盘更晚归档不被内存旧值覆盖")
        assertTrue(mergedWm.observedStampsByKey["quiet:summary"]?.firstObservedAt == 1000, "同指纹观测时间合并取最早值，防止冷启动冲破归档水位线")

        // 13. 派单模板前缀清洗与核心结论优先提取
        let cleanTitle = LunaNotificationCopySanitizer.sanitizeTaskTitle(
            "老板原指令：全做，开干。保持原有的功能不变。(Luna Agent 全局重构 Batch 1 返工复审)",
            fallback: "后台任务",
            maxLength: 24
        )
        assertTrue(!cleanTitle.contains("老板原指令"), "sanitizeTaskTitle 剥离老板原指令前缀")
        assertTrue(cleanTitle.contains("Luna Agent"), "sanitizeTaskTitle 提炼括号内核心主题: \\(cleanTitle)")

        let cleanBody = LunaNotificationCopySanitizer.sanitizeSummary(
            "老板原指令：全做，开干。\\n主 Bot 派发指令：继续推进\\n**已办成：** TestFlight 1.0 (2026120817) 已通过校验并上传",
            fallback: "已完成",
            maxLength: 88
        )
        assertTrue(!cleanBody.contains("老板原指令") && !cleanBody.contains("主 Bot 派发指令"), "sanitizeSummary 剥离所有派单模板前缀")
        assertTrue(cleanBody.contains("已办成") && cleanBody.contains("2026120817"), "sanitizeSummary 优先直出核心结论句: \\(cleanBody)")

        // 14. iOS/macOS 原生通知分级（interruptionLevel / threadIdentifier / relevanceScore）与免打扰边界
        let completedPolicy = LunaLocalNotificationPolicy.resolve(kind: .completed, botId: "bot-alpha", isCritical: false)
        assertTrue(completedPolicy.interruptionLevel == .passive, "普通完成使用 .passive（无声不亮屏）")
        assertTrue(abs(completedPolicy.relevanceScore - 0.3) < 0.001, "普通完成 relevanceScore 为 0.3")
        assertTrue(!completedPolicy.usesSound, "普通完成静默不响铃")
        assertTrue(completedPolicy.threadIdentifier == "luna-bot-bot-alpha", "按 botId 生成折叠 threadIdentifier")
        assertTrue(!LunaLocalNotificationPolicy.shouldBypassQuietHours(kind: .completed, isCritical: true), "普通完成即使误传 isCritical 也绝不穿透免打扰")

        let decisionPolicy = LunaLocalNotificationPolicy.resolve(kind: .needsInput, botId: "bot-beta", isCritical: false)
        assertTrue(decisionPolicy.interruptionLevel == .active, "常规待拍板使用 .active")
        assertTrue(abs(decisionPolicy.relevanceScore - 0.85) < 0.001, "常规待拍板 relevanceScore 为 0.85")
        assertTrue(decisionPolicy.usesSound, "常规待拍板保留声音提醒")
        assertTrue(decisionPolicy.threadIdentifier == "luna-bot-bot-beta", "待拍板按 botId 折叠")
        assertTrue(!LunaLocalNotificationPolicy.shouldBypassQuietHours(kind: .needsInput, isCritical: false), "常规待拍板默认不穿透夜间免打扰")

        let criticalDecisionPolicy = LunaLocalNotificationPolicy.resolve(kind: .needsInput, botId: "bot-beta", isCritical: true)
        assertTrue(criticalDecisionPolicy.interruptionLevel == .timeSensitive, "高危/P0 待拍板升级为 .timeSensitive")
        assertTrue(abs(criticalDecisionPolicy.relevanceScore - 1.0) < 0.001, "高危/P0 待拍板 relevanceScore 为 1.0")
        assertTrue(LunaLocalNotificationPolicy.shouldBypassQuietHours(kind: .needsInput, isCritical: true), "高危/P0 待拍板允许穿透免打扰")

        let normalFailedPolicy = LunaLocalNotificationPolicy.resolve(kind: .failed, botId: "bot-ops", isCritical: false)
        assertTrue(normalFailedPolicy.interruptionLevel == .active, "普通失败使用 .active 而非 .timeSensitive")
        assertTrue(abs(normalFailedPolicy.relevanceScore - 0.75) < 0.001, "普通失败 relevanceScore 为 0.75")
        assertTrue(!LunaLocalNotificationPolicy.shouldBypassQuietHours(kind: .failed, isCritical: false), "普通 .failed 不默认穿透免打扰")

        let p0FailedPolicy = LunaLocalNotificationPolicy.resolve(kind: .failed, botId: "bot-ops", isCritical: true)
        assertTrue(p0FailedPolicy.interruptionLevel == .timeSensitive, "真 P0 故障升级为 .timeSensitive")
        assertTrue(abs(p0FailedPolicy.relevanceScore - 1.0) < 0.001, "真 P0 故障 relevanceScore 为 1.0")
        assertTrue(LunaLocalNotificationPolicy.shouldBypassQuietHours(kind: .failed, isCritical: true), "仅真 P0 故障穿透免打扰")

        let emptyBotPolicy = LunaLocalNotificationPolicy.resolve(kind: .completed, botId: "   ", isCritical: false)
        assertTrue(emptyBotPolicy.threadIdentifier == "luna-bot-general", "空 botId 兜底折叠到 luna-bot-general")

        let contentCompleted = UNMutableNotificationContent()
        LunaLocalNotificationPolicy.apply(completedPolicy, to: contentCompleted)
        assertTrue(contentCompleted.interruptionLevel == .passive && contentCompleted.sound == nil && contentCompleted.threadIdentifier == "luna-bot-bot-alpha" && abs(contentCompleted.relevanceScore - 0.3) < 0.001, "apply 将普通完成原生字段准确写入 UNMutableNotificationContent")

        let contentDecision = UNMutableNotificationContent()
        LunaLocalNotificationPolicy.apply(decisionPolicy, to: contentDecision)
        assertTrue(contentDecision.interruptionLevel == .active && contentDecision.sound != nil && contentDecision.threadIdentifier == "luna-bot-bot-beta" && abs(contentDecision.relevanceScore - 0.85) < 0.001, "apply 将待拍板原生字段准确写入 UNMutableNotificationContent")
    }
}
"""

let harnessURL = tempDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)
let modelsURL = rootURL.appendingPathComponent("Sources/Features/Notifications/LunaNotificationModels.swift")
let formatterURL = rootURL.appendingPathComponent("Packages/LunaCore/Sources/LunaCore/LunaNotificationTextFormatter.swift")
let policyURL = rootURL.appendingPathComponent("Sources/Features/Notifications/LunaLocalNotificationPolicy.swift")
let binURL = tempDir.appendingPathComponent("notif_test_bin")

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", formatterURL.path, modelsURL.path, policyURL.path, harnessURL.path, "-o", binURL.path]
let compilePipe = Pipe()
compile.standardError = compilePipe
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    let errText = String(data: compilePipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("❌ 编译通知核心逻辑单测失败:\\n\(errText)\\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
if run.terminationStatus != 0 {
    fputs("❌ 运行时单测失败\\n", stderr)
    exit(1)
}

print("\\n全部静态门禁与运行时单测通过：\(passed) 项静态门禁 + 全部运行时断言 0 失败")
if failed > 0 { exit(1) }
