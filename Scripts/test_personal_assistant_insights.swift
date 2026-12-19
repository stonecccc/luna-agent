#!/usr/bin/env swift
import Foundation

// 回归门禁：验证 Luna Agent 新增环境/训练传感器采集、当地天气气压、语音即时自动打标与每周精力因果周报链路
// 运行方式：swift Scripts/test_personal_assistant_insights.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readText(_ rel: String) -> String {
    let url = rootURL.appendingPathComponent(rel)
    guard let s = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取文件: \(url.path)\n", stderr)
        exit(1)
    }
    return s
}

let healthModels = readText("Sources/Features/PersonalAssistant/Services/LunaHealthModels.swift")
let healthMgr = readText("Sources/Features/PersonalAssistant/Services/LunaHealthManager.swift")
let healthQueries = readText("Sources/Features/PersonalAssistant/Services/LunaHealthManager_QueriesAndPersistence.swift")
let healthScoring = readText("Sources/Features/PersonalAssistant/Services/LunaHealthManager_ScoringAndAI.swift")
let healthViews = readText("Sources/Features/PersonalAssistant/Views/LunaHealthViews.swift")
let paModels = readText("Sources/Features/PersonalAssistant/Models/PersonalAssistantModels.swift")
let contextMgr = readText("Sources/Features/PersonalAssistant/Services/LunaContextManager.swift")
let contextLoc = readText("Sources/Features/PersonalAssistant/Services/LunaContextManager+LocationDelegate.swift")
let diaryMgr = readText("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift")
let diaryHybrid = readText("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryHybridService.swift")

var passed = 0
var failed = 0

func expect(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

expect("01 HealthKit 扩展权限包含日照/环境噪音/耳机音量/爬楼/体能训练",
       healthMgr.contains(".timeInDaylight")
       && healthMgr.contains(".environmentalAudioExposure")
       && healthMgr.contains(".headphoneAudioExposure")
       && healthMgr.contains(".flightsClimbed")
       && healthMgr.contains("HKObjectType.workoutType()"))

expect("02 HealthKit 查询包含今日体能训练与日照时长聚合",
       healthQueries.contains("func fetchTodayWorkouts")
       && healthQueries.contains("func fetchTodayDaylightMinutes")
       && healthModels.contains("struct LunaWorkoutSummary"))

expect("03 定位情境支持 Open-Meteo 实时天气与气压及 30 分钟节流缓存",
       contextMgr.contains("struct LunaLocalWeather")
       && contextLoc.contains("api.open-meteo.com/v1/forecast")
       && contextLoc.contains("age < 1800 && movedMeters < 5000")
       && contextMgr.contains("当地天气与气压"))

expect("04 行为标签扩展支持身体不适/午睡/熬夜晚睡共 9 类",
       paModels.contains("case discomfort = \"身体不适\"")
       && paModels.contains("case nap = \"午睡\"")
       && paModels.contains("case lateNight = \"熬夜/晚睡\""))

expect("05 单条语音转写与编辑后均立即自动抽取并合并行为标签",
       diaryHybrid.contains("autoExtractBehaviorTagsFromTranscript(text, dayKey: segments[i].dayKey)")
       && diaryHybrid.contains("autoExtractBehaviorTagsFromTranscript(finalTranscript, dayKey: segments[i].dayKey)")
       && diaryMgr.contains("func autoExtractBehaviorTagsFromTranscript"))

expect("06 每日健康 AI 评估已融合新传感器、天气气压与今日语音日记摘要",
       healthScoring.contains("白天日照时长")
       && healthScoring.contains("环境平均噪音")
       && healthScoring.contains("今日体能训练")
       && healthScoring.contains("healthPromptDigest(forDayKey: todayKey)"))

expect("07 每周精力与压力因果周报具备双通道生成与本地持久化",
       healthModels.contains("struct LunaWeeklyCausalReport")
       && healthScoring.contains("func generateWeeklyCausalReport")
       && healthScoring.contains("recentDaysDiaryDigest")
       && healthQueries.contains("func saveWeeklyCausalReport"))

expect("08 健康页展示环境训练胶囊、当地天气气压与每周因果周报卡片",
       healthViews.contains("envPills")
       && healthViews.contains("weeklyCausalReportSection")
       && healthViews.contains("ctx.localWeather"))

print("\nPersonal Assistant Insights Summary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
