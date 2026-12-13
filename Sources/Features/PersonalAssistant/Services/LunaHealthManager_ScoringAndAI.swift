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
        if let v = s.flightsClimbed, v > 0 { add("爬楼", "- 爬楼层数：\(v) 层") }
        if let v = s.timeInDaylightMinutes, v > 0 { add("日照", "- 【环境】白天日照时长：\(Int(v.rounded())) 分钟\(v < 15 ? "（偏少，建议白天适度见光）" : "")") }
        if let v = s.environmentalAudioDb, v > 10 { add("环境噪音", "- 【环境】环境平均噪音：\(Int(v.rounded())) dB\(v >= 75 ? "（偏吵，易增加隐性交感神经压力）" : "")") }
        if let v = s.headphoneAudioDb, v > 10 { add("耳机音量", "- 【环境】耳机平均音量：\(Int(v.rounded())) dB") }
        if let workouts = s.todayWorkouts, !workouts.isEmpty {
            add("体能训练", "- 【运动】今日体能训练：\(workouts.prefix(4).map(\.shortDisplay).joined(separator: "、"))")
        }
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
        let todayKey = snapshot.dayKey.isEmpty ? dayFormatter.string(from: now) : snapshot.dayKey
        let voiceDigest = LunaWatchDiaryManager.shared.healthPromptDigest(forDayKey: todayKey)
        let fullFP = "\(payload.fingerprint)|\(periodLabel)|\(ctxLines.joined(separator: "|"))|\(voiceDigest.prefix(160))|\(LunaHealthMemoryStore.shared.memory.updatedAt)"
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
            let promptCfg = LunaUIConfigStore.shared.current.prompts
            let sys = promptCfg.healthSystemPrompt
            var parts = ["日期：\(snapshot.dayKey.isEmpty ? dayFormatter.string(from: now) : snapshot.dayKey) · 当前时段：\(periodLabel)", "一、个人健康与运动负荷（含 21 天个人基线对比，共 \(payload.names.count) 项）：\n\(payload.lines.joined(separator: "\n"))"]
            if !ctxLines.isEmpty { parts.append("二、地理位置、天气气压、今日足迹、日程与出行（重点融合）：\n\(ctxLines.joined(separator: "\n"))") }
            if !voiceDigest.isEmpty { parts.append("三、今日语音日记与随口记录要点（用于交叉判断压力、耗电场景与行为）：\n\(voiceDigest)") }
            if !memText.isEmpty { parts.append("四、长期健康要点记忆（仅供日常参考）：\n\(memText)") }
            let raw = try await LunaDirectLLMClient.complete(baseURL: baseURL, apiKey: apiKey, format: api.relayAPIFormat, model: chosenModel, systemPrompt: sys, userPrompt: parts.joined(separator: "\n\n"), temperature: promptCfg.healthTemperature, maxTokens: promptCfg.healthMaxTokens, timeout: TimeInterval(promptCfg.healthTimeoutSeconds))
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

    // MARK: - 每周精力与压力因果周报（融合 7-14 天生理、环境、足迹、行为标签与语音日记）

    func buildWeeklyCausalPromptPayload() -> (text: String, sampleDays: Int, fingerprint: String) {
        let sorted = dailyHistory
            .filter { $0.hrvMs != nil || $0.restingHeartRateBpm != nil || $0.sleepTotalMinutes != nil || ($0.steps ?? 0) > 0 || !$0.behaviorTags.isEmpty }
            .sorted { $0.dayKey < $1.dayKey }
        let recent = Array(sorted.suffix(14))
        var lines: [String] = []
        for e in recent {
            var segs: [String] = []
            if let hrv = e.hrvMs { segs.append("HRV \(Int(hrv.rounded()))ms") }
            if let rhr = e.restingHeartRateBpm { segs.append("静息心率 \(Int(rhr.rounded()))") }
            if let sl = e.sleepTotalMinutes, sl > 0 {
                let deep = e.sleepDeepMinutes.map { "/深睡\(Int($0.rounded()))分" } ?? ""
                segs.append("睡\(Int(sl)/60)h\(Int(sl)%60)m\(deep)")
            }
            if let st = e.steps, st > 0 { segs.append("\(st)步") }
            if let dl = e.timeInDaylightMinutes, dl > 0 { segs.append("日照\(Int(dl.rounded()))分") }
            if let db = e.environmentalAudioDb, db > 10 { segs.append("噪音\(Int(db.rounded()))dB") }
            if let wk = e.workoutSummaryText, !wk.isEmpty { segs.append("训练:\(wk)") }
            if let mood = e.moodLabel, !mood.isEmpty { segs.append("心情:\(mood)") }
            if !e.behaviorTags.isEmpty { segs.append("标签:[\(e.behaviorTags.joined(separator: ","))]") }
            if let city = e.city, !city.isEmpty { segs.append(e.isAwayFromHome ? "出差@\(city)" : city) }
            if !segs.isEmpty { lines.append("- \(e.dayKey)：\(segs.joined(separator: "｜"))") }
        }
        let ledger = causalLedgerSummary()
        let voiceDigest = LunaWatchDiaryManager.shared.recentDaysDiaryDigest(days: 7)
        var sections: [String] = []
        if !lines.isEmpty {
            sections.append("一、最近 \(lines.count) 天生理、环境与行为记录：\n\(lines.joined(separator: "\n"))")
        }
        if !ledger.items.isEmpty {
            let ledgerLines = ledger.items.map { "- \($0.tag.rawValue)：\($0.summaryText)" }.joined(separator: "\n")
            sections.append("二、客观次日恢复统计（因果小账单）：\n\(ledgerLines)")
        }
        if !voiceDigest.isEmpty {
            sections.append("三、最近 7 天语音日记要点：\n\(voiceDigest)")
        }
        let fullText = sections.joined(separator: "\n\n")
        let fp = "\(recent.count)|\(recent.last?.dayKey ?? "")|\(ledger.items.count)|\(voiceDigest.count)"
        return (fullText, recent.count, fp)
    }

    func generateWeeklyCausalReport(force: Bool = false) async {
        guard !isGeneratingWeeklyReport else { return }
        let payload = buildWeeklyCausalPromptPayload()
        guard payload.sampleDays >= 2 else {
            weeklyReportNotice = "至少需要 2 天真实健康或行为记录，才能生成因果周报（绝不编造规律）。"
            return
        }
        if !force, let cached = weeklyCausalReport, cached.dataFingerprint == payload.fingerprint {
            weeklyReportNotice = nil
            return
        }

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
        switch channel {
        case .directRelay(let baseURL, let apiKey):
            let chosenModel = LunaPersonalAssistantModelResolver.resolveModelId(localFallback: diarySettings.summaryModel)
            guard !chosenModel.isEmpty else {
                weeklyReportNotice = "尚未选定助理模型，请先在「设置 → 系统模型设置」中选定主力模型。"
                return
            }
            isGeneratingWeeklyReport = true
            weeklyReportNotice = nil
            defer { isGeneratingWeeklyReport = false }
            let sysPrompt = """
            你是用户的私人精力与健康因果复盘教练。请仅根据提供的真实历史记录与语音要点，用简体中文大白话输出严格 JSON（不要 markdown 代码块），严禁编造未出现的数据或因果。
            JSON 字段要求：
            {
              "headline": "一句话总结本周身体恢复与精力趋势（≤28字）",
              "energyDrains": ["最耗电的规律或场景（最多3条，每条结合具体数据或标签）"],
              "energyBoosters": ["最帮你回血的习惯或场景（最多3条，没有明显证据可写1条温和观察）"],
              "voiceAndMoodPattern": "从语音记录和情绪标签中看出的压力点或关注焦点（若无语音记录明确说明暂缺语音样本）",
              "nextWeekActions": ["下周最值得做的1-3条具体可执行微调"]
            }
            """
            do {
                let raw = try await LunaDirectLLMClient.complete(
                    baseURL: baseURL, apiKey: apiKey, format: api.relayAPIFormat, model: chosenModel,
                    systemPrompt: sysPrompt, userPrompt: payload.text,
                    temperature: 0.3, maxTokens: 900, timeout: 45
                )
                weeklyCausalReport = parseWeeklyCausalReport(rawContent: raw, sampleDays: payload.sampleDays, modelUsed: chosenModel, fingerprint: payload.fingerprint)
                saveWeeklyCausalReport()
                weeklyReportNotice = nil
            } catch {
                weeklyReportNotice = APIClient.friendlyErrorMessage(error, fallback: "本周因果周报暂时生成失败，请稍后重试。")
            }
        case .assistantServiceConnected:
            isGeneratingWeeklyReport = true
            weeklyReportNotice = nil
            defer { isGeneratingWeeklyReport = false }
            var targetBot = PersonalAssistantStore.shared.resolvedHealthBot ?? maus.primaryBot
            if targetBot == nil {
                await maus.refreshBots()
                targetBot = PersonalAssistantStore.shared.resolvedHealthBot ?? maus.primaryBot
            }
            guard let bot = targetBot else {
                weeklyReportNotice = "正在同步助手列表，请稍后重试。"
                return
            }
            let msg = "【每周精力与压力因果周报请求】请基于以下最近 \(payload.sampleDays) 天真实数据，用大白话为我整理：1) 一句话状态定调；2) 最耗电 TOP 规律；3) 最回血 TOP 规律；4) 语音/情绪里的隐性压力点；5) 下周 1-3 条可执行微调（绝不编造数据）。\n\n\(payload.text)"
            let sent = await maus.sendMessage(to: bot, threadId: nil, text: msg)
            weeklyReportNotice = sent ? "已把最近 \(payload.sampleDays) 天跨维度数据交给「\(bot.name)」深度复盘，可在「Luna 助理」查看。" : (maus.lastError ?? "暂时没发给助手，请检查网络后再试。")
        case .authExpired:
            weeklyReportNotice = "连接口令已失效，请先在设置中重新扫码连接。"
        case .disconnected:
            weeklyReportNotice = "尚未连接助理服务，请先在设置中扫码连接。"
        }
    }

    func parseWeeklyCausalReport(rawContent: String, sampleDays: Int, modelUsed: String, fingerprint: String) -> LunaWeeklyCausalReport {
        var cleaned = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: #"^```[a-zA-Z]*\n?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\n?```$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return LunaWeeklyCausalReport(
                headline: String(cleaned.prefix(40)),
                sampleDaysCount: sampleDays,
                energyDrains: [],
                energyBoosters: [],
                voiceAndMoodPattern: cleaned,
                nextWeekActions: [],
                modelUsed: modelUsed,
                updatedAt: Date(),
                dataFingerprint: fingerprint
            )
        }
        let str: (String, String) -> String = { k, d in (obj[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? d }
        let arr: (String) -> [String] = { k in (obj[k] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return LunaWeeklyCausalReport(
            headline: str("headline", "已完成最近 \(sampleDays) 天精力复盘"),
            sampleDaysCount: sampleDays,
            energyDrains: Array(arr("energyDrains").prefix(3)),
            energyBoosters: Array(arr("energyBoosters").prefix(3)),
            voiceAndMoodPattern: str("voiceAndMoodPattern", ""),
            nextWeekActions: Array(arr("nextWeekActions").prefix(3)),
            modelUsed: modelUsed,
            updatedAt: Date(),
            dataFingerprint: fingerprint
        )
    }
}
