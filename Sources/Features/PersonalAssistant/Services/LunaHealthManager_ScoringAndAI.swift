import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

extension LunaHealthManager {
    // MARK: - 基线差值计算 + 双指标离群防焦虑预警 + 5 维打分

    func recomputeScoresAndBaselineDeltas(for snap: inout LunaHealthSnapshot) {
        let base = snap.baseline
        var deltas: [LunaBaselineDeltaItem] = [], nightDevs: [String] = []

        if let rhr = snap.restingHeartRateBpm, let b = base?.restingHeartRateAvg, b > 20 {
            let d = rhr - b, dev = d >= 3.0
            deltas.append(LunaBaselineDeltaItem(id: "rhr", metricName: "静息心率", deltaText: abs(d) < 1.0 ? "静息心率与平时持平" : "静息心率 \(d >= 0 ? "+" : "")\(Int(d.rounded())) 次/分", isNightCoreDeviation: dev))
            if dev { nightDevs.append("静息心率偏高 \(Int(d.rounded())) 次/分") }
        }
        let hrvRef = base?.hrvAvg ?? snap.avg7dHRVMs
        if let hrv = snap.latestHRVMs, let b = hrvRef, b > 5 {
            let pct = Int((hrv / b * 100.0).rounded()), dev = pct <= 85
            deltas.append(LunaBaselineDeltaItem(id: "hrv", metricName: "HRV", deltaText: "HRV 为平时 \(pct)%", isNightCoreDeviation: dev))
            if dev { nightDevs.append("HRV 降至平时 \(pct)%") }
        }
        if let sleep = snap.sleepTotalMinutes, let b = base?.sleepTotalMinutesAvg, b > 60 {
            let d = Int((sleep - b).rounded()), dev = (sleep / b) <= 0.80 || d <= -60
            deltas.append(LunaBaselineDeltaItem(id: "sleep", metricName: "睡眠", deltaText: abs(d) < 15 ? "睡眠时长与平时相当" : (d > 0 ? "总睡眠比平时多 \(d) 分" : "总睡眠比平时少 \(-d) 分"), isNightCoreDeviation: dev))
            if dev { nightDevs.append("总睡眠比平时少 \(-d) 分") }
        }
        if let resp = snap.respiratoryRate, let b = base?.respiratoryRateAvg, b > 5 {
            let d = resp - b, dev = d >= 1.5
            if abs(d) >= 0.6 { deltas.append(LunaBaselineDeltaItem(id: "resp", metricName: "呼吸", deltaText: String(format: "呼吸频率 %+.1f 次/分", d), isNightCoreDeviation: dev)) }
            if dev { nightDevs.append(String(format: "呼吸偏快 +%.1f 次/分", d)) }
        }
        if let temp = snap.wristTempDeltaC, let b = base?.wristTempDeltaAvg {
            let d = temp - b, dev = d >= 0.4
            if abs(d) >= 0.2 { deltas.append(LunaBaselineDeltaItem(id: "temp", metricName: "腕温", deltaText: String(format: "手腕温度 %+.1f ℃", d), isNightCoreDeviation: dev)) }
            if dev { nightDevs.append(String(format: "夜间腕温偏高 +%.1f℃", d)) }
        }

        var loadRatios: [Double] = []
        if let st = snap.steps, st > 0, let b = base?.dailyStepsAvg, b >= 500 { loadRatios.append(Double(st) / b) }
        if let kc = snap.activeEnergyKcal, kc > 0, let b = base?.dailyActiveEnergyAvg, b >= 80 { loadRatios.append(kc / b) }
        if let ex = snap.exerciseMinutes, ex > 0, let b = base?.dailyExerciseMinutesAvg, b >= 5 { loadRatios.append(ex / b) }
        if !loadRatios.isEmpty {
            let pct = Int((loadRatios.reduce(0, +) / Double(loadRatios.count) * 100.0).rounded()), diff = pct - 100
            let txt = diff >= 20 ? "今日运动负荷比平时高 \(diff)%" : (diff <= -25 ? "今日运动负荷为平时 \(pct)%" : "今日运动负荷接近平时（\(pct)%）")
            snap.activityLoadRatioPct = pct; snap.activityLoadSummary = txt
            deltas.append(LunaBaselineDeltaItem(id: "activity", metricName: "运动负荷", deltaText: txt, isNightCoreDeviation: false))
        } else {
            snap.activityLoadRatioPct = nil
            snap.activityLoadSummary = snap.steps.flatMap { $0 > 0 ? "\($0) 步\(snap.activeEnergyKcal.map { " · \(Int($0.rounded()))千卡" } ?? "")" : nil }
                ?? snap.activeEnergyKcal.flatMap { $0 > 0 ? "活动消耗 \(Int($0.rounded())) 千卡" : nil }
        }

        snap.baselineDeltas = deltas
        snap.dualMetricAlert = nightDevs.count >= 2 ? LunaDualMetricAlert(title: "身体正在扛压，今天建议减负休息", detail: "昨晚有 \(nightDevs.count) 项恢复指标偏离你的个人基线（\(nightDevs.joined(separator: "、"))），注意防着凉、多喝水，别硬撑高强度安排。", triggeredMetrics: nightDevs) : nil

        var heartParts: [(Double, Double)] = []
        if let hrv = snap.latestHRVMs { heartParts.append((hrvRef.flatMap { $0 > 10 ? clampScore(78.0 + (hrv / $0 - 1.0) * 65.0) : nil } ?? clampScore(45.0 + (hrv - 20.0) * (50.0 / 60.0)), 0.6)) }
        if let rhr = snap.restingHeartRateBpm { heartParts.append((base?.restingHeartRateAvg.flatMap { $0 > 20 ? clampScore(85.0 - (rhr - $0) * 4.5) : nil } ?? (rhr <= 60 ? 95 : (rhr <= 70 ? 95 - (rhr - 60) * 1.5 : clampScore(80 - (rhr - 70) * 2.2))), 0.4)) }
        else if let hr = snap.latestHeartRateBpm, heartParts.isEmpty { heartParts.append(((55...95).contains(hr) ? 80.0 : 62.0, 1.0)) }
        let heartSubs = [snap.restingHeartRateBpm.map { "静息 \(Int($0.rounded()))" }, hrvRef.map { "基线 \(Int($0.rounded()))ms" }].compactMap { $0 }
        let heartDim = LunaHealthDimensionScore(id: "heart", title: "心率与 HRV", icon: "heart.fill", weight: 0.25, score: weightedInt(heartParts), primaryMetric: snap.latestHRVMs.map { "HRV \(Int($0.rounded())) ms" } ?? snap.restingHeartRateBpm.map { "静息 \(Int($0.rounded())) 次/分" } ?? snap.latestHeartRateBpm.map { "心率 \(Int($0.rounded())) 次/分" } ?? "暂无", secondaryMetric: heartSubs.isEmpty ? "佩戴手表自动采集" : heartSubs.joined(separator: " · "), detailHint: "结合个人基线评估 HRV 与静息心率恢复状态")

        let sleepScore: Int? = snap.sleepTotalMinutes.flatMap { total -> Int? in
            guard total > 30 else { return nil }
            let h = total / 60.0, dur = (7.0...9.0).contains(h) ? 92 + min(8, (h - 7.0) * 4) : (h < 7.0 ? clampScore(92 - (7.0 - h) * 18) : clampScore(92 - (h - 9.0) * 10))
            let rest = (snap.sleepDeepMinutes ?? 0) + (snap.sleepRemMinutes ?? 0)
            return rest > 0 ? Int((dur * 0.65 + clampScore(55 + min(1.0, (rest / total) / 0.40) * 45) * 0.35).rounded()) : Int(dur.rounded())
        }
        let sleepSubs = [snap.sleepDeepMinutes.flatMap { $0 > 0 ? "深睡 \(Int($0))分" : nil }, snap.sleepRemMinutes.flatMap { $0 > 0 ? "REM \(Int($0))分" : nil }].compactMap { $0 }
        let sleepDim = LunaHealthDimensionScore(id: "sleep", title: "睡眠质量", icon: "bed.double.fill", weight: 0.25, score: sleepScore, primaryMetric: snap.sleepTotalMinutes.flatMap { $0 > 0 ? "\(Int($0)/60)小时\(Int($0)%60)分" : nil } ?? "暂无", secondaryMetric: sleepSubs.isEmpty ? "戴表入睡可记录分期" : sleepSubs.joined(separator: " · "), detailHint: "综合睡眠时长与深睡、快速眼动占比")

        var oxyParts: [(Double, Double)] = []
        if let sp = snap.bloodOxygenPct { oxyParts.append((sp >= 97 ? 96 : (sp >= 95 ? 84 + (sp - 95) * 6 : clampScore(80 - (95 - sp) * 10)), 0.7)) }
        if let rp = snap.respiratoryRate { oxyParts.append(((12...18).contains(rp) ? 92 : (rp > 18 ? clampScore(92 - (rp - 18) * 6) : clampScore(92 - (12 - rp) * 5)), 0.3)) }
        let oxySubs = [snap.respiratoryRate.map { String(format: "呼吸 %.1f", $0) }, snap.wristTempDeltaC.map { String(format: "腕温 %.1f℃", $0) }].compactMap { $0 }
        let oxyDim = LunaHealthDimensionScore(id: "oxygen", title: "血氧与呼吸", icon: "lungs.fill", weight: 0.15, score: weightedInt(oxyParts), primaryMetric: snap.bloodOxygenPct.map { "\(Int($0.rounded()))%" } ?? snap.respiratoryRate.map { String(format: "%.1f 次/分", $0) } ?? "暂无", secondaryMetric: oxySubs.isEmpty ? "血氧与夜间呼吸监测" : oxySubs.joined(separator: " · "), detailHint: "血氧饱和度、呼吸频率与夜间手腕温度")

        var actParts: [(Double, Double)] = []
        if let st = snap.steps, st > 0 { actParts.append((clampScore(Double(st) / max(6000.0, base?.dailyStepsAvg ?? 8000.0) * 100.0), 0.45)) }
        if let kc = snap.activeEnergyKcal, kc > 0 { actParts.append((clampScore(kc / max(320.0, base?.dailyActiveEnergyAvg ?? 450.0) * 100.0), 0.30)) }
        if let ex = snap.exerciseMinutes, ex > 0 { actParts.append((clampScore(ex / max(25.0, base?.dailyExerciseMinutesAvg ?? 30.0) * 100.0), 0.25)) }
        let actSubs = [snap.activeEnergyKcal.map { "活动 \(Int($0.rounded()))千卡" }, snap.exerciseMinutes.map { "锻炼 \(Int($0.rounded()))分" }, snap.vo2Max.map { String(format: "VO₂ %.1f", $0) }].compactMap { $0 }
        let actDim = LunaHealthDimensionScore(id: "activity", title: "运动与负荷", icon: "figure.walk", weight: 0.20, score: weightedInt(actParts), primaryMetric: snap.steps.map { "\($0) 步" } ?? snap.activeEnergyKcal.map { "\(Int($0.rounded())) 千卡" } ?? "暂无", secondaryMetric: actSubs.isEmpty ? "今日步数、活动能量与锻炼时长" : actSubs.joined(separator: " · "), detailHint: "结合个人日均基线评估步数、活动消耗与锻炼时长")

        var moodParts: [(Double, Double)] = []
        if let v = snap.moodValence { moodParts.append((clampScore(66.5 + v * 31.5), 0.7)) }
        if let m = snap.mindfulMinutes, m > 0 { moodParts.append((clampScore(70 + min(30, m * 3)), 0.3)) }
        else if moodParts.isEmpty, let hrv = snap.latestHRVMs, let ref = hrvRef, ref > 10 { moodParts.append((clampScore(75 + (hrv / ref - 1.0) * 50), 1.0)) }
        let moodScore = weightedInt(moodParts)
        let moodDim = LunaHealthDimensionScore(id: "mood", title: "情绪与压力", icon: "face.smiling.inverse", weight: 0.15, score: moodScore, primaryMetric: snap.moodLabel ?? snap.mindfulMinutes.flatMap { $0 > 0 ? "正念 \(Int($0))分" : nil } ?? (moodScore != nil ? "HRV 压力评估" : "暂无"), secondaryMetric: snap.mindfulMinutes.flatMap { $0 > 0 ? "今日正念 \(Int($0.rounded())) 分钟" : nil } ?? (snap.moodLabel != nil ? "来自苹果健康 / 今日打卡" : "可点击下方一键记录心情与行为标签"), detailHint: "结合心理状态、正念与生理压力")

        let dims = [heartDim, sleepDim, oxyDim, actDim, moodDim]; snap.dimensions = dims
        if let overall = weightedInt(dims.compactMap { d in d.score.map { (Double($0), d.weight) } }) {
            snap.overallScore = overall
            snap.overallSummary = snap.dualMetricAlert != nil ? "多项恢复指标偏离个人基线，今天该歇就歇、优先恢复"
                : (overall >= 85 ? "今天身心恢复极佳，可以按节奏推进重要工作或运动" : (overall >= 70 ? "整体状态平稳良好，保持节奏并留出晚间放松时间" : (overall >= 55 ? "今天状态偏一般，建议放缓节奏、多喝水早点休息" : "恢复偏低，今天尽量减负，好好休息也是完成任务")))
        } else {
            snap.overallScore = nil
            snap.overallSummary = hasRequestedAuthorization ? "暂未读到近期健康样本，请确认手表已同步或在系统健康里允许读取" : "点击「授权并读取健康数据」后自动生成今日状态判断"
        }
    }

    func clampScore(_ value: Double) -> Double { max(0, min(100, value)) }
    func weightedInt(_ parts: [(Double, Double)]) -> Int? {
        let w = parts.reduce(0.0) { $0 + $1.1 }; guard w > 0 else { return nil }
        return Int((parts.reduce(0.0) { $0 + $1.0 * $1.1 } / w).rounded())
    }

    func presentMetricsPayload(for s: LunaHealthSnapshot) -> (lines: [String], names: [String], fingerprint: String) {
        var lines: [String] = [], names: [String] = []; let base = s.baseline
        func add(_ n: String, _ l: String) { lines.append(l); names.append(n) }

        if let v = s.restingHeartRateBpm { add("静息心率", "- 静息心率：\(Int(v.rounded())) 次/分\(base?.restingHeartRateAvg.flatMap { $0 > 20 ? "（个人基线 \(Int($0.rounded()))，偏差 \(Int((v - $0).rounded()) >= 0 ? "+" : "")\(Int((v - $0).rounded())) 次/分）" : nil } ?? "")") }
        if let v = s.latestHRVMs { add("HRV", "- 心率变异性（HRV）：\(Int(v.rounded())) ms\((base?.hrvAvg ?? s.avg7dHRVMs).flatMap { $0 > 5 ? "（个人基线 \(Int($0.rounded())) ms，为平时 \(Int((v / $0 * 100.0).rounded()))%）" : nil } ?? "")") }
        if let v = s.latestHeartRateBpm { add("心率", "- 最新心率：\(Int(v.rounded())) 次/分") }
        if let v = s.sleepTotalMinutes, v > 0 {
            var txt = "- 总睡眠：\(Int(v)/60)小时\(Int(v)%60)分"
            if let b = base?.sleepTotalMinutesAvg, b > 60 { let d = Int((v - b).rounded()); txt += "（个人日均 \(Int(b)/60)小时\(Int(b)%60)分，差 \(d >= 0 ? "+\(d)" : "\(d)")分）" }
            let st = [s.sleepDeepMinutes.flatMap { $0 > 0 ? "深睡 \(Int($0.rounded()))分" : nil }, s.sleepRemMinutes.flatMap { $0 > 0 ? "REM \(Int($0.rounded()))分" : nil }, s.sleepCoreMinutes.flatMap { $0 > 0 ? "核心 \(Int($0.rounded()))分" : nil }, s.sleepAwakeMinutes.flatMap { $0 > 0 ? "清醒 \(Int($0.rounded()))分" : nil }].compactMap { $0 }
            if !st.isEmpty { txt += "；分期：\(st.joined(separator: "、"))" }
            add("睡眠", txt)
        }
        if let v = s.bloodOxygenPct { add("血氧", "- 血氧饱和度（SpO₂）：\(Int(v.rounded()))%") }
        if let v = s.respiratoryRate { add("呼吸", String(format: "- 呼吸频率：%.1f 次/分", v) + (base?.respiratoryRateAvg.flatMap { $0 > 5 ? String(format: "（个人基线 %.1f）", $0) : nil } ?? "")) }
        if let v = s.wristTempDeltaC { add("手腕温度", String(format: "- 夜间手腕温度：%.2f ℃", v) + (base?.wristTempDeltaAvg.map { String(format: "（较个人基线 %+.2f ℃）", v - $0) } ?? "")) }
        if let v = s.steps, v > 0 { add("步数", "- 【运动】今日步数：\(v) 步\(base?.dailyStepsAvg.flatMap { $0 >= 300 ? "（平时日均 \(Int($0.rounded())) 步，已达平时 \(Int((Double(v) / $0 * 100.0).rounded()))%）" : nil } ?? "")") }
        if let v = s.activeEnergyKcal, v > 0 { add("活动能量", "- 【运动】活动能量：\(Int(v.rounded())) 千卡\(base?.dailyActiveEnergyAvg.flatMap { $0 >= 50 ? "（平时日均 \(Int($0.rounded())) 千卡，为平时 \(Int((v / $0 * 100.0).rounded()))%）" : nil } ?? "")") }
        if let v = s.exerciseMinutes, v > 0 { add("锻炼", "- 【运动】锻炼时长：\(Int(v.rounded())) 分钟\(base?.dailyExerciseMinutesAvg.flatMap { $0 >= 5 ? "（平时日均 \(Int($0.rounded())) 分钟）" : nil } ?? "")") }
        if let v = s.walkingHeartRateBpm { add("步行心率", "- 【运动】步行平均心率：\(Int(v.rounded())) 次/分") }
        if let v = s.vo2Max, v > 0 { add("VO₂Max", String(format: "- 【运动】最大摄氧量（VO₂Max）：%.1f ml/kg·min", v)) }
        if let v = s.standMinutes, v > 0 { add("站立", "- 站立时长：\(Int(v.rounded())) 分钟") }
        if let load = s.activityLoadSummary, !load.isEmpty { lines.append("- 【运动负荷综合评估】：\(load)") }
        if let v = s.mindfulMinutes, v > 0 { add("正念", "- 正念时长：\(Int(v.rounded())) 分钟") }
        if let v = s.moodLabel, !v.isEmpty { add("情绪", "- 今日情绪：\(v)") }
        if let tags = s.behaviorTags, !tags.isEmpty { lines.append("- 今日行为标签：\(tags.joined(separator: "、"))") }
        if let alert = s.dualMetricAlert { lines.append("- 【防焦虑双指标预警】：\(alert.title)（\(alert.triggeredMetrics.joined(separator: "、"))）") }
        return (lines, names, "\(s.dayKey)|\(lines.joined(separator: "|"))")
    }

    func analyzeTodayWithFastModel(force: Bool = false) async {
        guard !isAnalyzingWithAI else { return }
        let payload = presentMetricsPayload(for: snapshot)
        guard !payload.lines.isEmpty else { aiAnalysisNotice = "暂未采集到可用健康指标，请先刷新苹果健康数据"; return }
        let now = Date(), periodLabel = Self.currentPeriodLabel(now: now), ctxLines = LunaContextManager.shared.promptContextLines(now: now), memText = LunaHealthMemoryStore.shared.memory.promptContextText
        let fullFP = "\(payload.fingerprint)|\(periodLabel)|\(ctxLines.joined(separator: "|"))|\(LunaHealthMemoryStore.shared.memory.updatedAt)"
        if !force, snapshot.aiAnalysis?.dataFingerprint == fullFP { return }

        await LunaSystemModelTiersStore.shared.refreshIfNeeded()
        let diarySettings = LunaWatchDiaryManager.shared.settings, api = AppConfigStore.shared.config.api
        let rawBase = diarySettings.summaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawEffectiveBase = rawBase.isEmpty ? api.effectiveRelayBaseURL : rawBase
        let rawEffectiveKey = [WatchDiaryKeychain.loadSummaryAPIKey(), WatchDiaryKeychain.loadSTTAPIKey(), LunaKeychain.loadRelayAPIKey() ?? api.relayAPIKey].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        let maus = LunaMausBotStore.shared
        let channel = PersonalAssistantConnectionPolicy.resolveChannel(
            directBaseURL: rawEffectiveBase,
            directAPIKey: rawEffectiveKey,
            isMainConfigured: maus.isConfigured || AppConfigStore.shared.isMausBotConfigured,
            isMainConnected: maus.isConnected,
            isSSEConnected: maus.isSSEConnected,
            hasLoadedBots: !maus.bots.isEmpty,
            hasActiveEndpoint: LunaEndpointRouter.shared.activeEndpointKind != nil,
            isAuthExpired: maus.isAuthExpiredError
        )
        let baseURL: String
        let apiKey: String
        switch channel {
        case .directRelay(let b, let k):
            baseURL = b
            apiKey = k
        case .assistantServiceConnected:
            aiAnalysisNotice = force ? "已连接「\(PersonalAssistantStore.shared.resolvedHealthBotName)」，点上方按钮即可由助手深度评估今日状态。" : nil
            return
        case .authExpired:
            aiAnalysisNotice = force ? "连接口令已失效，请先在设置中重新扫码连接。" : nil
            return
        case .disconnected:
            aiAnalysisNotice = force ? "尚未连接助理服务，请先在设置中扫码连接。" : nil
            return
        }
        let chosenModel = LunaPersonalAssistantModelResolver.resolveModelId(localFallback: diarySettings.summaryModel)
        guard !chosenModel.isEmpty else { aiAnalysisNotice = force ? "尚未选定助理模型，请先在「设置 → 系统模型设置」中选定主力模型。" : nil; return }
        isAnalyzingWithAI = true; aiAnalysisNotice = nil; defer { isAnalyzingWithAI = false }

        do {
            let sys = "你是用户的私人健康与行程节奏助理（融合个人 14–30 天基线、运动负荷、地理位置/今日足迹、日程航班、早中晚时段与持久健康要点记忆）。\n严格规则：\n1. 只分析用户实际提供的数据；未出现的指标一律忽略，绝不提“缺少 XX”，不因缺失拉低分数，不做医疗诊断。\n2. 重点融合「运动负荷（步数/活动能量/锻炼时长/步行心率/VO2Max/运动状态）」与「地理位置/今日足迹（常驻 vs 出差、移动跨度、晚间是否已安定）+ 日程航班」，结合当前时段（早间/午间/晚间）给当下最实用的判断。\n3. 贯彻 Gentler Streak 反内疚原则：如果恢复偏低、双指标离群或今日运动/奔波消耗已超平时，明确鼓励“今天该歇就歇，休息也是完成任务”，绝不制造运动焦虑。\n4. 简体中文大白话，短句直接。仅返回合法 JSON，不要 markdown 代码块，不要多余解释。JSON 格式：\n{\"score\": 0到100整数, \"grade\": \"极佳|良好|一般|需休息\", \"recoveryLevel\": \"green|yellow|red\", \"periodLabel\": \"早间|午间|晚间\", \"headline\": \"1句26字以内大白话总判断\", \"actions\": [\"当下最该做的具体动作1（含运动或位置行程结合）\", \"具体动作2\", \"具体动作3\"], \"signals\": [\"关键发现1（带个人基线对比）\", \"关键发现2\"], \"advice\": \"一句温和收尾建议\", \"alerts\": [\"仅当存在明确双指标偏离或高负荷叠加出差风险时填写，正常则为空数组[]\"]}"
            var parts = ["日期：\(snapshot.dayKey.isEmpty ? dayFormatter.string(from: now) : snapshot.dayKey) · 当前时段：\(periodLabel)", "一、个人健康与运动负荷（含 21 天个人基线对比，共 \(payload.names.count) 项）：\n\(payload.lines.joined(separator: "\n"))"]
            if !ctxLines.isEmpty { parts.append("二、地理位置、今日足迹、日程与出行（重点融合）：\n\(ctxLines.joined(separator: "\n"))") }
            if !memText.isEmpty { parts.append("三、长期健康要点记忆（仅供日常参考）：\n\(memText)") }
            let raw = try await LunaDirectLLMClient.complete(baseURL: baseURL, apiKey: apiKey, format: api.relayAPIFormat, model: chosenModel, systemPrompt: sys, userPrompt: parts.joined(separator: "\n\n"), temperature: 0.25, maxTokens: 1200, timeout: 35)
            let parsed = parseFastModelAnalysis(rawContent: raw, analyzedMetrics: payload.names, modelUsed: chosenModel, fingerprint: fullFP, fallbackPeriod: periodLabel)
            var u = snapshot; u.aiAnalysis = parsed
            if let s = parsed.score { u.overallScore = s }; if !parsed.headline.isEmpty { u.overallSummary = parsed.headline }
            snapshot = u; saveCachedSnapshot(); aiAnalysisNotice = nil
        } catch { aiAnalysisNotice = APIClient.friendlyErrorMessage(error, fallback: "智能健康解读暂时不可用，请稍后重试。") }
    }

    func parseFastModelAnalysis(rawContent: String, analyzedMetrics: [String], modelUsed: String, fingerprint: String, fallbackPeriod: String) -> LunaHealthAIAnalysis {
        var cleaned = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: #"^```[a-zA-Z]*\n?"#, with: "", options: .regularExpression).replacingOccurrences(of: #"\n?```$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") { cleaned = String(cleaned[start...end]) }
        guard let data = cleaned.data(using: .utf8), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return LunaHealthAIAnalysis(score: snapshot.overallScore, grade: "良好", recoveryLevel: snapshot.recoveryTone, periodLabel: fallbackPeriod, headline: String(cleaned.prefix(60)), actions: [], signals: [], advice: cleaned, alerts: [], analyzedMetrics: analyzedMetrics, modelUsed: modelUsed, updatedAt: Date(), dataFingerprint: fingerprint)
        }
        let str: (String, String) -> String = { k, d in (obj[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? d }
        let arr: (String) -> [String] = { k in (obj[k] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        let scoreVal = (obj["score"] as? Int) ?? (obj["score"] as? Double).map { Int($0.rounded()) }
        let pLabel = str("periodLabel", fallbackPeriod)
        return LunaHealthAIAnalysis(score: scoreVal.map { max(0, min(100, $0)) }, grade: str("grade", "良好"), recoveryLevel: (obj["recoveryLevel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), periodLabel: pLabel.isEmpty ? fallbackPeriod : pLabel, headline: str("headline", ""), actions: arr("actions"), signals: arr("signals"), advice: str("advice", ""), alerts: arr("alerts"), analyzedMetrics: analyzedMetrics, modelUsed: modelUsed, updatedAt: Date(), dataFingerprint: fingerprint)
    }
}
