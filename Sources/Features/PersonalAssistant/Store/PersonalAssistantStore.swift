import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Luna 个人助理统一 @Observable 状态门面

@MainActor
@Observable
final class PersonalAssistantStore {
    static let shared = PersonalAssistantStore()

    var selectedSection: PersonalAssistantSection = .health
    private(set) var overview: PersonalAssistantOverview
    private(set) var isSendingUnifiedBrief: Bool = false
    var unifiedBriefNotice: String? = nil

    private let healthBotIdKey = "luna.pa.healthBotId.v1"
    private let diaryBotIdKey = "luna.pa.diaryBotId.v1"

    var healthBotIdOverride: String = "" { didSet { UserDefaults.standard.set(healthBotIdOverride, forKey: healthBotIdKey) } }
    var diaryBotIdOverride: String = "" { didSet { UserDefaults.standard.set(diaryBotIdOverride, forKey: diaryBotIdKey) } }

    private init() {
        healthBotIdOverride = UserDefaults.standard.string(forKey: "luna.pa.healthBotId.v1") ?? ""
        diaryBotIdOverride = UserDefaults.standard.string(forKey: "luna.pa.diaryBotId.v1") ?? ""
        overview = Self.makeOverview()
        startObservingManagers()
    }

    private func startObservingManagers() {
        withObservationTracking {
            _ = LunaHealthManager.shared.snapshot
            _ = LunaHealthManager.shared.isRefreshing
            _ = LunaContextManager.shared.snapshot
            _ = LunaContextManager.shared.isRefreshing
            _ = LunaWatchDiaryManager.shared.segments.count
            _ = LunaWatchDiaryManager.shared.notes.count
            _ = LunaWatchDiaryManager.shared.lastUpdatedAt
            _ = LunaWatchDiaryManager.shared.isWatchSessionActivated
            _ = LunaWatchDiaryManager.shared.isWatchPaired
            _ = LunaWatchDiaryManager.shared.isWatchAppInstalled
            _ = LunaWatchDiaryManager.shared.isWatchReachable
            _ = LunaWatchDiaryManager.shared.lastReceivedAt
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncOverviewFromManagers()
                self.startObservingManagers()
            }
        }
    }

    // MARK: - 专属 Bot 智能路由

    var resolvedHealthBot: LunaMausBot? {
        resolveDedicatedBot(overrideId: healthBotIdOverride, keywords: ["健康", "health", "睡眠", "体能", "运动", "作息"])
    }

    var resolvedDiaryBot: LunaMausBot? {
        resolveDedicatedBot(overrideId: diaryBotIdOverride, keywords: ["录音", "纪要", "语音日记", "会议", "转写", "transcript", "meeting"])
    }

    var resolvedHealthBotName: String { resolvedHealthBot?.name ?? LunaMausBotStore.shared.primaryBotName }
    var resolvedDiaryBotName: String { resolvedDiaryBot?.name ?? LunaMausBotStore.shared.primaryBotName }
    var healthBotRouteHint: String { botRouteHint(overrideId: healthBotIdOverride, resolved: resolvedHealthBot, categoryLabel: "健康") }
    var diaryBotRouteHint: String { botRouteHint(overrideId: diaryBotIdOverride, resolved: resolvedDiaryBot, categoryLabel: "录音/纪要") }

    private func resolveDedicatedBot(overrideId: String, keywords: [String]) -> LunaMausBot? {
        let maus = LunaMausBotStore.shared, bots = maus.bots
        let trimmed = overrideId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let explicit = bots.first(where: { $0.id == trimmed }) { return explicit }
        if let byName = bots.first(where: { bot in keywords.contains { bot.name.lowercased().contains($0) } }) { return byName }
        if let byMeta = bots.first(where: { bot in
            let combined = "\(bot.title ?? "") \(bot.description ?? "")".lowercased()
            return keywords.contains { combined.contains($0) }
        }) { return byMeta }
        return maus.primaryBot
    }

    private func botRouteHint(overrideId: String, resolved: LunaMausBot?, categoryLabel: String) -> String {
        guard let bot = resolved else { return "尚未连接助手，请先在设置中扫码配对" }
        let trimmed = overrideId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && bot.id == trimmed { return "当前已指定：\(bot.name)" }
        return bot.id == LunaMausBotStore.shared.primaryBot?.id
            ? "未发现专职\(categoryLabel)助手，自动使用主助手：\(bot.name)"
            : "已自动匹配专职助手：\(bot.name)"
    }

    func syncOverviewFromManagers() {
        let next = Self.makeOverview()
        if next != overview { overview = next }
    }

    func refreshOnAppear() async {
        LunaWatchDiaryManager.shared.clearStaleConnectionErrorIfNeeded()
        async let h: Void = LunaHealthManager.shared.refreshWithAuthorizationEnsure()
        async let c: Void = refreshContextIfAuthorized()
        async let m: Void = LunaHealthMemoryStore.shared.refreshFromServer()
        async let t: Void = LunaSystemModelTiersStore.shared.refreshIfNeeded()
        _ = await (h, c, m, t)
        syncOverviewFromManagers()
    }

    private func refreshContextIfAuthorized() async {
        if LunaContextManager.shared.hasAnyAuthorizedSource || LunaContextManager.shared.usesPhoneAsSingleSource {
            await LunaContextManager.shared.refreshAll()
        }
    }

    func retryAllPendingTranscriptions() async {
        await LunaWatchDiaryManager.shared.transcribeAllPendingSegments()
        syncOverviewFromManagers()
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func sendUnifiedBriefToPrimaryBot(customQuestion: String? = nil) async {
        guard !isSendingUnifiedBrief else { return }
        let maus = LunaMausBotStore.shared
        guard let targetBot = resolvedHealthBot else {
            unifiedBriefNotice = "尚未连接助手，请先在设置中扫码配对。"
            return
        }
        isSendingUnifiedBrief = true
        unifiedBriefNotice = nil
        defer { isSendingUnifiedBrief = false }

        let health = LunaHealthManager.shared, context = LunaContextManager.shared, diary = LunaWatchDiaryManager.shared
        let cleanQ = customQuestion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var sections = [cleanQ.isEmpty
            ? "请结合我今天的个人基线健康数据、运动负荷、地理位置与足迹、日程航班、持久健康要点和手表语音日记，用简体中文大白话给我今日健康打分、1 句总判断和当下最该做的 2–3 件具体事："
            : "【快捷追问】\(cleanQ)\n请结合下方我今天的完整健康基线、运动负荷、地理位置/足迹、日程航班与健康要点，用简体中文大白话直接回答并给 2–3 条具体建议："]

        let metrics = health.presentMetricsPayload(for: health.snapshot)
        if !metrics.lines.isEmpty {
            let scorePart = (health.snapshot.aiAnalysis?.score ?? health.snapshot.overallScore).map { "\($0) 分" } ?? "暂无总分"
            sections.append("### 1. 今日健康与运动负荷（\(scorePart) · \(LunaHealthManager.currentPeriodLabel())）\n" + metrics.lines.joined(separator: "\n"))
        }
        if context.hasAnyAuthorizedSource {
            sections.append("### 2. 当前地理位置、足迹与日程\n" + context.agentReadableContextSummary())
        }
        let memoryPrompt = LunaHealthMemoryStore.shared.memory.promptContextText
        if !memoryPrompt.isEmpty {
            sections.append("### 3. 个人持久健康要点（仅供参考，非医疗诊断）\n" + memoryPrompt)
        }
        let todaySegs = diary.segments(for: diary.todayKey)
            .filter { !$0.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startedAt < $1.startedAt }
        if !todaySegs.isEmpty {
            let diaryLines = todaySegs.prefix(12).map { seg in
                "- [\(LunaFormatters.hm.string(from: seg.startedAt))]\(seg.contextTag.map { " [\($0)]" } ?? "") \(seg.effectiveTranscript)"
            }.joined(separator: "\n")
            sections.append("### 4. 今日语音日记（\(todaySegs.count) 段）\n" + diaryLines)
        }

        let ok = await maus.sendMessage(to: targetBot, threadId: nil, text: sections.joined(separator: "\n\n"))
        unifiedBriefNotice = ok
            ? (cleanQ.isEmpty
                ? "已把今日健康数据与情境发给「\(targetBot.name)」深度重评，可在「Luna 助理」查看回复。"
                : "已把「\(cleanQ)」连同今日完整数据发给「\(targetBot.name)」，可在「Luna 助理」查看回复。")
            : (maus.lastError ?? "发送失败，请检查网络连接。")
    }

    func triggerHealthReevaluation() async {
        let health = LunaHealthManager.shared
        if !health.snapshot.hasAnyHealthData { await health.refreshWithAuthorizationEnsure() }
        if resolvedHealthBot != nil {
            await sendUnifiedBriefToPrimaryBot(customQuestion: nil)
            await health.analyzeTodayWithFastModel(force: false)
        } else {
            await health.analyzeTodayWithFastModel(force: true)
        }
    }

    private static func makeOverview() -> PersonalAssistantOverview {
        let health = LunaHealthManager.shared, context = LunaContextManager.shared
        let diary = LunaWatchDiaryManager.shared, medical = LunaMedicalUploadStore.shared
        let snap = health.snapshot, score = snap.aiAnalysis?.score ?? snap.overallScore

        let grade: String = {
            if let g = snap.aiAnalysis?.grade, !g.isEmpty { return g }
            guard let s = score else { return "待评估" }
            return s >= 85 ? "极佳" : (s >= 70 ? "良好" : (s >= 55 ? "一般" : "需关注"))
        }()
        let sleepText = snap.sleepTotalMinutes.flatMap { $0 > 0 ? LunaHealthMetricKind.sleep.formatCompactValue($0 / 60.0) : nil } ?? "暂无"
        let locText: String = {
            if let city = context.snapshot.currentLocation?.city, !city.isEmpty { return context.snapshot.isAwayFromHome ? "\(city)·出差" : city }
            if let short = context.snapshot.currentLocation?.shortDisplay, !short.isEmpty { return short }
            if context.usesPhoneAsSingleSource { return context.isCrossDeviceSyncing ? "同步中" : "待手机同步" }
            if context.isLocationDenied { return "定位关闭" }
            return context.isLocationAuthorized ? (context.isLocationRequesting ? "定位中" : "点此定位") : "开启定位"
        }()

        return PersonalAssistantOverview(
            healthScore: score,
            healthGrade: grade,
            recoveryTone: snap.recoveryTone,
            healthHeadline: (snap.aiAnalysis?.headline).flatMap { $0.isEmpty ? nil : $0 } ?? snap.overallSummary,
            activityLoadSummary: snap.activityLoadSummary.flatMap { $0.isEmpty ? nil : $0 } ?? (snap.steps.flatMap { $0 > 0 ? "\($0) 步" : nil } ?? "暂无运动数据"),
            sleepText: sleepText,
            locationText: locText,
            isAwayFromHome: context.snapshot.isAwayFromHome,
            todayFootprintsCount: context.snapshot.todayFootprints.count,
            todayEventsCount: context.snapshot.todayEvents.count,
            nextTravelSummary: context.snapshot.travelItems.first(where: { $0.startDate > Date().addingTimeInterval(-1800) }).map { "\($0.kind.rawValue) \($0.code) · \($0.countdownText)" },
            warningAlertTitle: snap.dualMetricAlert?.title,
            todayBehaviorTagsCount: snap.activeBehaviorTags.count,
            todayDiaryCount: diary.todaySegmentsCount,
            todayTranscribedCount: diary.todayCompletedCount,
            pendingTranscribeCount: diary.pendingTranscribeCount,
            medicalRecordsCount: medical.records.count,
            healthMemoryCount: LunaHealthMemoryStore.shared.memory.totalItemCount,
            watchStatusBadge: diary.watchConnectionBadgeText,
            isWatchReachable: diary.isWatchReachable,
            hasAnyContextPermission: context.hasAnyAuthorizedSource,
            hasAnyDeniedContextPermission: context.hasAnyDeniedPermission,
            healthUpdatedAt: snap.healthRefreshedAt,
            aiAnalysisUpdatedAt: snap.aiAnalysis?.updatedAt,
            contextUpdatedAt: context.snapshot.contextUpdatedAt,
            locationUpdatedAt: context.snapshot.locationOrMotionUpdatedAt,
            calendarUpdatedAt: context.snapshot.calendarOrRemindersUpdatedAt,
            watchDiaryUpdatedAt: diary.lastUpdatedAt,
            medicalUpdatedAt: medical.lastUpdatedAt
        )
    }
}
