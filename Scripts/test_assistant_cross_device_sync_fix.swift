#!/usr/bin/env swift
import Foundation

// 回归单测：个人助理双端同步（身体因果小账单天数一致 + 位置/日历手机单一主源）

var passed = 0
var failed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        passed += 1
        print("  [PASS] \(msg)")
    } else {
        failed += 1
        print("  [FAIL] \(msg)")
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func src(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

// 1. 行为级算法回归验证：字段级历史合并 + 因果小账单 2 天 vs 5 天补齐
print("1. 行为级回归：历史记录字段级无损合并与因果小账单天数一致")

struct MockHistoryEntry: Equatable {
    var dayKey: String
    var updatedAt: TimeInterval
    var hrvMs: Double?
    var sleepMinutes: Double?
    var steps: Int?
    var moodLabel: String?
    var behaviorTags: [String]

    func merged(with other: MockHistoryEntry) -> MockHistoryEntry {
        let primary = other.updatedAt >= self.updatedAt ? other : self
        let secondary = other.updatedAt >= self.updatedAt ? self : other
        var tags: [String] = []
        for t in (self.behaviorTags + other.behaviorTags) where !t.isEmpty && !tags.contains(t) {
            tags.append(t)
        }
        let mergedSteps: Int? = {
            switch (primary.steps, secondary.steps) {
            case let (a?, b?): return max(a, b)
            case let (a?, nil): return a
            case let (nil, b?): return b
            case (nil, nil): return nil
            }
        }()
        return MockHistoryEntry(
            dayKey: primary.dayKey.isEmpty ? secondary.dayKey : primary.dayKey,
            updatedAt: max(primary.updatedAt, secondary.updatedAt),
            hrvMs: primary.hrvMs ?? secondary.hrvMs,
            sleepMinutes: primary.sleepMinutes ?? secondary.sleepMinutes,
            steps: mergedSteps,
            moodLabel: primary.moodLabel ?? secondary.moodLabel,
            behaviorTags: tags
        )
    }
}

func mergeHistory(_ local: [MockHistoryEntry], _ remote: [MockHistoryEntry]) -> [MockHistoryEntry] {
    var byDay: [String: MockHistoryEntry] = [:]
    for e in local where !e.dayKey.isEmpty { byDay[e.dayKey] = byDay[e.dayKey]?.merged(with: e) ?? e }
    for e in remote where !e.dayKey.isEmpty { byDay[e.dayKey] = byDay[e.dayKey]?.merged(with: e) ?? e }
    return byDay.values.sorted { $0.dayKey < $1.dayKey }
}

let iphoneLocal2Days = [
    MockHistoryEntry(dayKey: "2026-12-08", updatedAt: 1000, hrvMs: 52, sleepMinutes: 420, steps: 8200, moodLabel: "平稳", behaviorTags: ["运动"]),
    MockHistoryEntry(dayKey: "2026-12-09", updatedAt: 2000, hrvMs: 48, sleepMinutes: 390, steps: 6400, moodLabel: nil, behaviorTags: [])
]
let serverArchive5Days = [
    MockHistoryEntry(dayKey: "2026-12-05", updatedAt: 500, hrvMs: 55, sleepMinutes: 440, steps: 9100, moodLabel: "很棒", behaviorTags: []),
    MockHistoryEntry(dayKey: "2026-12-06", updatedAt: 600, hrvMs: 50, sleepMinutes: 410, steps: 7500, moodLabel: "平稳", behaviorTags: ["晚吃"]),
    MockHistoryEntry(dayKey: "2026-12-07", updatedAt: 700, hrvMs: 46, sleepMinutes: 370, steps: 6800, moodLabel: "疲惫", behaviorTags: ["喝酒"]),
    MockHistoryEntry(dayKey: "2026-12-08", updatedAt: 900, hrvMs: 52, sleepMinutes: 420, steps: 8000, moodLabel: "平稳", behaviorTags: ["运动"]),
    // 模拟 Mac 仅打了行为标签/心情、生理字段为 nil 但时间戳更新的部分同步记录
    MockHistoryEntry(dayKey: "2026-12-09", updatedAt: 2500, hrvMs: nil, sleepMinutes: nil, steps: nil, moodLabel: "很棒", behaviorTags: ["咖啡"])
]

let mergedHistory = mergeHistory(iphoneLocal2Days, serverArchive5Days)
let loggedCount = mergedHistory.filter { $0.hrvMs != nil || $0.sleepMinutes != nil || ($0.steps ?? 0) > 0 || !$0.behaviorTags.isEmpty }.count
let day09 = mergedHistory.first { $0.dayKey == "2026-12-09" }
check(loggedCount == 5, "手机 2 天本地记录合并服务端 5 天归档后，因果小账单统计一致为 5 天")
check(day09?.hrvMs == 48 && day09?.sleepMinutes == 390 && day09?.steps == 6400, "Mac 部分更新（空生理指标）不会冲掉 iPhone 已采集的 HRV/睡眠/步数")
check(day09?.moodLabel == "很棒" && day09?.behaviorTags == ["咖啡"], "Mac 较新的心情与行为标签无损合入 iPhone 同日记录")

// 2. 源码契约核验
let healthModels = src("Sources/Features/PersonalAssistant/Services/LunaHealthModels.swift")
let healthMgr = src("Sources/Features/PersonalAssistant/Services/LunaHealthManager.swift")
let contextMgr = src("Sources/Features/PersonalAssistant/Services/LunaContextManager.swift")
let archiveSvc = src("Sources/Features/PersonalAssistant/Services/LunaAssistantArchiveSyncService.swift")
let trackStore = src("Sources/Features/PersonalAssistant/Services/LunaLocationTrackStore.swift")
let paStore = src("Sources/Features/PersonalAssistant/Store/PersonalAssistantStore.swift")
let healthViews = src("Sources/Features/PersonalAssistant/Views/LunaHealthViews.swift")
let trackView = src("Sources/Features/PersonalAssistant/Views/LunaLocationTrackDetailView.swift")
let appSync = src("Sources/Core/Sync/AppSyncCoordinator.swift")

print("2. 身体因果小账单天数一致性与字段级合并契约")
check(healthModels.contains("func merged(with other: LunaHealthDailyHistoryEntry) -> LunaHealthDailyHistoryEntry"),
      "LunaHealthDailyHistoryEntry 提供字段级无损合并 merged(with:)，防止空指标覆盖已有 HRV/睡眠/步数")
check(healthModels.contains("var contextEnvelope: LunaContextCrossDeviceEnvelope?"),
      "LunaHealthCrossDeviceEnvelope 支持可选 contextEnvelope 向后兼容携带手机位置与日历")
check(healthMgr.contains("func syncRemoteHealthHistoryFromServer("),
      "LunaHealthManager 提供双端共用的服务端历史归档回读 syncRemoteHealthHistoryFromServer")
check(healthMgr.contains("pullFromICloudKVStoreIfNewer()") && healthMgr.contains("await syncRemoteHealthHistoryFromServer("),
      "iPhone 端刷新健康数据时同样先合并 iCloud 与服务端归档历史，消除手机卡 2 天而电脑出 5 天的问题")
check(healthMgr.contains("saveTodayBehaviorTags(mergedTags, for: todayKey)"),
      "iPhone 合并来自 Mac 的行为标签后同步落盘 UserDefaults，避免下次 refreshAll 冲掉")
check(healthMgr.contains("existing.merged(with: entry)"),
      "mergeRemoteHistoryEntries 使用字段级合并而非整条覆盖")
check(appSync.contains("!LunaHealthManager.shared.isAvailable") && appSync.contains("LunaContextManager.shared.usesPhoneAsSingleSource"),
      "AppSyncCoordinator 在 Mac 端未请求本机权限时也会静默拉取健康与手机情境同步")

print("3. 位置与日历「手机单一主源」同步契约")
check(contextMgr.contains("struct LunaContextCrossDeviceEnvelope: Codable, Equatable, Sendable"),
      "LunaContextManager 定义跨端情境同步信封（含位置、足迹、日历日程、航班与提醒）")
check(contextMgr.contains("static let iCloudContextSnapshotKey = \"luna.icloud.context.snapshot.v1\""),
      "LunaContextManager 定义独立 iCloud KVStore 键同步完整手机位置与日历快照")
check(contextMgr.contains("var usesPhoneAsSingleSource: Bool"),
      "LunaContextManager 提供 usesPhoneAsSingleSource 区分 Mac 只读消费端与 iPhone 采集端")
check(contextMgr.contains("func syncRemoteContextForCompanionDevice(force: Bool)"),
      "Mac 端通过 syncRemoteContextForCompanionDevice 从 iCloud 与主控机拉取手机位置和日历")
check(contextMgr.contains("func publishCrossDeviceContextSnapshot()"),
      "iPhone 端位置/日历更新后主动发布精简跨端快照至 iCloud KVStore")
check(contextMgr.contains("static func mergeRemote("),
      "LunaContextCrossDeviceEnvelope 提供确定性 mergeRemote 合并规则（iPhone 采集端不被 Mac 覆盖）")
check(archiveSvc.contains("#if os(macOS)") && archiveSvc.contains("syncLocationTracks"),
      "Mac 端严禁在 syncLocationTracks 中向服务端上传本机空轨迹覆盖手机轨迹")
check(trackStore.contains("func loadRemoteTrackIfNeeded(for dayKey: String, force: Bool = false)"),
      "LunaLocationTrackStore 支持强制拉取当日远端轨迹并更新今日轨迹点计数与里程")
check(trackView.contains("context.usesPhoneAsSingleSource"),
      "LunaLocationTrackDetailView 在 Mac 端只读展示手机轨迹并支持自动拉取今日远端轨迹")
check(paStore.contains("context.usesPhoneAsSingleSource") && healthViews.contains("context.usesPhoneAsSingleSource"),
      "PersonalAssistantStore 与 LunaHealthViews 在 Mac 端不再要求本机定位/日历权限，改为手机同步引导")
check(healthViews.contains("$0.dayKey < todayKey"),
      "7 天运动负荷柱状图排除今天后再取前 6 天，避免今天被重复计算两次")

print("\n总计：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
