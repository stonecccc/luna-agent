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

    @Test("LiveActivity 阶段终态判定与中文紧凑标签不超过 3 字")
    func liveActivityPhaseLabels() {
        for phase in [LunaLiveActivityPhase.thinking, .working, .needsInput, .completed, .failed, .cancelled] {
            #expect(phase.compactLabel.count <= 3)
            #expect(!phase.badgeLabel.isEmpty)
            #expect(!phase.symbolName.isEmpty)
        }
        #expect(LunaLiveActivityPhase.completed.isTerminal == true)
        #expect(LunaLiveActivityPhase.failed.isTerminal == true)
        #expect(LunaLiveActivityPhase.cancelled.isTerminal == true)
        #expect(LunaLiveActivityPhase.thinking.isTerminal == false)
        #expect(LunaLiveActivityPhase.working.isTerminal == false)
        #expect(LunaLiveActivityPhase.needsInput.isTerminal == false)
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

    @Test("AppIntent URL 编解码与快捷速记类型解析")
    func appIntentURLCodec() {
        #expect(LunaQuickCaptureKind.fromQueryValue("todo") == .todo)
        #expect(LunaQuickCaptureKind.fromQueryValue("note") == .note)
        let note = LunaQuickNotePayload(title: "买牛奶", detail: "下班顺路", kind: .todo)
        #expect(!note.title.isEmpty)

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
    }
}
