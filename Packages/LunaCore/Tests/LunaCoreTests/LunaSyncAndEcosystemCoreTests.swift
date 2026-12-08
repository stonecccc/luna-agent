import Foundation
import Testing
@testable import LunaCore

@Suite("iCloud Sync, AppIntents, Handoff, LiveActivity & Whiteboard Core")
struct LunaSyncAndEcosystemCoreTests {
    @Test("白板同步策略：存在本地待保存修改时绝不接受远端覆盖")
    func whiteboardSyncProtectsPendingLocalSave() {
        let accept = LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
            localNodesCount: 3,
            localUpdatedAtMs: 1_000,
            lastServerRevision: "rev-1",
            remoteNodesCount: 5,
            remoteUpdatedAtMs: 2_000,
            remoteRevision: "rev-2",
            hasPendingLocalSave: true
        )
        #expect(accept == false)

        let ts = LunaWhiteboardSyncPolicy.parseServerTimestampMs(
            updatedAtMs: nil,
            updatedAtISO: "2026-12-08T01:00:00.500Z"
        )
        #expect(ts > 1_700_000_000_000)
    }

    @Test("LiveActivity 阶段终态判定与统一极简中文标签")
    func liveActivityPhaseLabels() {
        for phase in [LunaLiveActivityPhase.thinking, .working, .needsInput, .completed, .failed, .cancelled] {
            #expect(phase.compactLabel.count <= 3)
            #expect(!phase.badgeLabel.isEmpty)
            #expect(!phase.symbolName.isEmpty)
        }
        #expect(LunaLiveActivityPhase.working.badgeLabel == "进行中")
        #expect(LunaLiveActivityPhase.needsInput.badgeLabel == "等你确认")
        #expect(LunaLiveActivityPhase.completed.badgeLabel == "已完成")
        #expect(LunaLiveActivityPhase.failed.badgeLabel == "出错了")
        #expect(LunaLiveActivityPhase.completed.isTerminal == true)
        #expect(LunaLiveActivityPhase.failed.isTerminal == true)
        #expect(LunaLiveActivityPhase.cancelled.isTerminal == true)
        #expect(LunaLiveActivityPhase.thinking.isTerminal == false)
        #expect(LunaLiveActivityPhase.working.isTerminal == false)
        #expect(LunaLiveActivityPhase.needsInput.isTerminal == false)

        // 拦截英文系统句，融合中文任务主题给出极简中文状态
        let sanitizedWorking = LunaLiveActivityDecisionEngine.sanitizeStatusText(
            "Nothing is running in this conversation",
            phase: .working,
            taskTitle: "[示例项目] 优化登录流程"
        )
        #expect(!sanitizedWorking.localizedCaseInsensitiveContains("Nothing is running"))
        #expect(sanitizedWorking.contains("示例项目：优化登录流程"))

        let snap = LunaLiveActivityDecisionEngine.buildTerminalSnapshot(
            botId: "bot-dev",
            botName: "研发助手",
            threadId: "t-1",
            taskTitle: "[示例项目] 优化登录流程",
            isPrimary: false,
            phase: .completed,
            summary: "Nothing is running in this conversation",
            stepCount: 3,
            startedAt: Date().addingTimeInterval(-12)
        )
        #expect(snap.botName == "研发助手")
        #expect(snap.phase.badgeLabel == "已完成")
        #expect(snap.statusText.contains("示例项目：优化登录流程"))
        #expect(!snap.statusText.localizedCaseInsensitiveContains("Nothing"))
    }

    @Test("统一通知文案格式化：极简三要素与英文系统句全面拦截")
    func notificationTextFormatterSanitization() {
        // 1. 拦截 "Nothing is running in this conversation" 等英文系统句
        #expect(LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence("Nothing is running in this conversation") == true)
        #expect(LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence("No active run") == true)
        #expect(LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence("Task completed successfully") == true)
        #expect(LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence("Error Domain=NSURLErrorDomain Code=-1001") == true)
        #expect(LunaNotificationTextFormatter.isBlockedEnglishOrSystemSentence("已完成登录流程优化，编译单测全绿") == false)

        // 2. 正文为英文系统句时，自动回落为带任务主题的中文兜底，不堆叠重复副标题
        let blockedResult = LunaNotificationTextFormatter.formatNotification(
            botName: "研发助手",
            stage: .completed,
            taskTitle: "[测试项目] 接入自动化构建",
            summary: "Nothing is running in this conversation"
        )
        #expect(blockedResult.title == "研发助手 · 已完成")
        #expect(blockedResult.subtitle.isEmpty)
        #expect(blockedResult.body.contains("测试项目：接入自动化构建"))
        #expect(!blockedResult.body.localizedCaseInsensitiveContains("Nothing"))

        // 3. 正文混有英文系统句与中文结论时，剔除英文行保留中文结论
        let mixedResult = LunaNotificationTextFormatter.formatNotification(
            botName: "设计助手",
            stage: .needsConfirmation,
            taskTitle: "首页视觉改版",
            summary: "Nothing is running in this conversation\n**核心结论**：两版配色方案已就绪，等你确认采用哪一版"
        )
        #expect(mixedResult.title == "设计助手 · 等你确认")
        #expect(mixedResult.subtitle == "首页视觉改版")
        #expect(mixedResult.body.contains("两版配色方案已就绪"))
        #expect(!mixedResult.body.contains("**"))
        #expect(!mixedResult.body.localizedCaseInsensitiveContains("Nothing"))

        // 4. 失败阶段标题与兜底
        let failedResult = LunaNotificationTextFormatter.formatNotification(
            botName: "运维助手",
            stage: .failed,
            taskTitle: "服务健康检查",
            summary: "HTTP 502 Bad Gateway timeout"
        )
        #expect(failedResult.title == "运维助手 · 出错了")
        #expect(failedResult.body.contains("服务健康检查"))
        #expect(!failedResult.body.localizedCaseInsensitiveContains("HTTP"))
    }

    @Test("Handoff 载荷编解码往返一致")
    func handoffPayloadRoundTrip() {
        let payload = LunaHandoffPayload(
            kind: .chat,
            tab: "inbox",
            botId: "bot-main",
            threadId: "thread-42",
            itemId: nil,
            isPrimary: true
        )
        #expect(payload.activityType == LunaHandoffActivityType.chat)
        let userInfo = LunaHandoffCodec.encodeUserInfo(payload)
        let decoded = LunaHandoffCodec.decode(activityType: payload.activityType, userInfo: userInfo)
        #expect(decoded == payload)
    }

    @Test("AppIntent URL 编解码与快捷速记/语音速记路由解析")
    func appIntentURLCodec() throws {
        #expect(LunaQuickCaptureKind.fromQueryValue("todo") == .todo)
        #expect(LunaQuickCaptureKind.fromQueryValue("note") == .note)
        let note = LunaQuickNotePayload(title: "买牛奶", detail: "下班顺路", kind: .todo)
        #expect(!note.title.isEmpty)

        // ControlWidget 深度链接：ask 与 voice-diary
        let askURL = try #require(URL(string: "luna-agent://action/ask"))
        #expect(LunaAppIntentURLCodec.parse(askURL) == .askLuna(message: nil, startVoice: false))

        let voiceDiaryURL = try #require(LunaAppIntentURLCodec.url(for: .voiceDiary))
        #expect(voiceDiaryURL.absoluteString == "luna-agent://action/voice-diary")
        #expect(LunaAppIntentURLCodec.parse(voiceDiaryURL) == .voiceDiary)
        #expect(LunaAppIntentURLCodec.parse(try #require(URL(string: "luna-agent://action/voice_diary"))) == .voiceDiary)
        #expect(LunaAppIntentURLCodec.parse(try #require(URL(string: "luna-agent://intent?action=ask"))) == nil)

        let snapshot = LunaProgressSummarySnapshot(
            isConfigured: true,
            isConnected: true,
            activeTaskTitles: ["任务A"],
            attentionTaskTitles: ["任务B"]
        )
        #expect(snapshot.activeCount == 1)
        #expect(snapshot.attentionCount == 1)
    }

    @Test("iCloud 同步载荷编码后严格小于 48KB 预算上限")
    func iCloudPayloadSizeBudget() throws {
        let payload = LunaICloudSyncPayload(
            updatedAt: 1_765_000_000,
            deviceTag: "iPhone",
            primaryBotAvatarSkin: "classic",
            botAvatarOverrides: ["bot-1": "spark"],
            officeNameOverrides: ["default": "默认"],
            chatWorkspaceOverrides: ["t1": "standard"],
            chatWorkspaceEnabledOverrides: ["video_studio": true],
            contextAutoCompactMode: "balanced",
            hiddenBoardThreadIds: ["t-old"]
        )
        let data = try #require(LunaICloudSyncSanitizer.encodeBounded(payload))
        #expect(data.count < LunaICloudSyncPayload.maxEncodedBytes)
        #expect(LunaICloudSyncSanitizer.containsSensitiveSecret("sk-proj-1234567890abcdef1234567890") == true)
        #expect(LunaICloudSyncSanitizer.containsSensitiveSecret("classic") == false)

        let healthy = LunaICloudSyncPayload.quotaHealthReport(usedBytes: 200_000)
        #expect(healthy.isWarning == false && healthy.isOverLimit == false)
        let warn = LunaICloudSyncPayload.quotaHealthReport(usedBytes: 860_000)
        #expect(warn.isWarning == true && warn.isOverLimit == false)
        let over = LunaICloudSyncPayload.quotaHealthReport(usedBytes: 1_100_000)
        #expect(over.isWarning == true && over.isOverLimit == true)
    }
}
