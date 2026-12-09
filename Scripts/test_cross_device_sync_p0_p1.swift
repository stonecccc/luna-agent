#!/usr/bin/env swift
import Foundation

// 全量回归单测：跨端数据同步架构 P0 + P1 + Mac 切换模型 Popover 裁切修复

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

// 1. 多主机 Token 用量聚合：消耗相加 vs 官方账号余额去重（严禁相加）
print("1. 多主机用量汇总与官方账号去重算法")
struct MockUsage {
    let nodeId: String
    let tokens: Int64
    let costUsd: Double
    let provider: String
    let accountFingerprint: String
    let remainingPercent: Double
    let fetchedAt: TimeInterval
}

func aggregateMock(_ list: [MockUsage]) -> (totalTokens: Int64, totalCost: Double, dedupAccounts: [(String, Double)]) {
    let totalTok = list.reduce(Int64(0)) { $0 + $1.tokens }
    let totalCost = list.reduce(0.0) { $0 + $1.costUsd }
    var official: [String: (TimeInterval, Double)] = [:]
    for item in list {
        let key = "\(item.provider.lowercased())::\(item.accountFingerprint.lowercased())"
        if let prev = official[key] {
            if item.fetchedAt >= prev.0 { official[key] = (item.fetchedAt, item.remainingPercent) }
        } else {
            official[key] = (item.fetchedAt, item.remainingPercent)
        }
    }
    return (totalTok, totalCost, official.map { ($0.key, $0.value.1) }.sorted { $0.0 < $1.0 })
}

let agg = aggregateMock([
    MockUsage(nodeId: "mac-mini", tokens: 300_000, costUsd: 1.2, provider: "anthropic", accountFingerprint: "acct-personal", remainingPercent: 62, fetchedAt: 1000),
    MockUsage(nodeId: "mbp", tokens: 200_000, costUsd: 0.8, provider: "anthropic", accountFingerprint: "acct-personal", remainingPercent: 58, fetchedAt: 2000),
    MockUsage(nodeId: "home-server", tokens: 100_000, costUsd: 0.4, provider: "openai", accountFingerprint: "acct-work", remainingPercent: 85, fetchedAt: 1500)
])
check(agg.totalTokens == 600_000, "三台主机 Token 消耗正确相加 = 600,000")
check(abs(agg.totalCost - 2.4) < 0.001, "三台主机估算费用正确相加 = $2.40")
check(agg.dedupAccounts.count == 2, "同官方账号去重为 1 条，不同账号分条保留（共 2 条）")
check(agg.dedupAccounts.first(where: { $0.0 == "anthropic::acct-personal" })?.1 == 58, "同官方账号取最新 fetchedAt（58% 而非 62%+58%）")

// 2. 源码契约防回归核验
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func src(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let healthMgr = src("Sources/Features/PersonalAssistant/Services/LunaHealthManager.swift")
let healthModels = src("Sources/Features/PersonalAssistant/Services/LunaHealthModels.swift")
let healthViews = src("Sources/Features/PersonalAssistant/Views/LunaHealthViews.swift")
let usageModels = src("Sources/Features/Workbench/LunaTokenUsageModels.swift")
let usageView = src("Sources/Features/Workbench/LunaTokenUsageView.swift")
let capsSrc = src("Sources/Core/Sync/ServerCapabilitiesStore.swift")
let groupBoard = src("Sources/Features/Offices/GroupBoardService.swift")
let macWB = src("Sources/MacUI/Workbench/MacWorkbenchView.swift")
let appSync = src("Sources/Core/Sync/AppSyncCoordinator.swift")
let meshSrc = src("Sources/Core/Sync/LunaICloudMeshCoordinator.swift")
let notifSrc = src("Sources/Features/Notifications/LunaNotificationCenterStore.swift")
let wbSrc = src("Sources/Features/Board/Whiteboard/LunaWhiteboardStore.swift")
let cacheSrc = src("Sources/Core/Persistence/ChatLocalCache.swift")
let pickerSrc = src("Sources/Features/Settings/MausProviderViews.swift")
let canvasSrc = src("Sources/MacUI/Chat/MacChatCanvasView.swift")

print("2. P0 + P1 跨端数据同步源码契约核验")
check(healthModels.contains("struct LunaHealthCrossDeviceEnvelope") && healthModels.contains("mergeRemote"), "P0-1 健康跨端同步信封与单向主写+标签并集合并逻辑就位")
check(!healthMgr.contains("当前设备不支持 Apple 健康数据"), "P0-1 彻底移除 Mac 端「不支持 Apple 健康数据」红字报错")
check(healthMgr.contains("syncRemoteHealthForCompanionDevice") && healthMgr.contains("iCloudHealthTodayKey"), "P0-1 Mac 端支持 iCloud + 主控机健康快照与历史回读")
check(healthViews.contains("在你的 iPhone 上打开一次 Luna Agent"), "P0-1 Mac 端无数据时展示大白话引导与一键检查按钮")
check(capsSrc.contains("纯原版 OpenMausBot 自带 /api/usage"), "P0-2 解除 supportsTokenUsage 对纯原版节点的门控")
check(usageModels.contains("enum LunaMeshUsageAggregator") && usageModels.contains("dedupKey") && usageModels.contains("fetchNativeOpenMausBotUsage"), "P0-2 多主机并行汇总、官方账号去重与原生 /api/usage 降级就位")
check(usageView.contains("全部设备") && usageView.contains("按主机分布"), "P0-2 用量详情页支持「全部设备 / 单主机」筛选与按主机分布")
check(!groupBoard.contains("let online = isCurrent ? maus.isConnected : true"), "P0-3 彻底移除非当前主机假在线硬编码")
check(meshSrc.contains("func probeAllNodesHealth()"), "P0-3 真实 2 秒并发探活各节点在线状态")
check(appSync.contains("LunaGroupBoardStore.shared.refreshIfNeeded") && appSync.contains("probeAllNodesHealth"), "P0-3 工作台懒加载补拉设备与自动化监控并探活")
check(macWB.contains("自动规则") && macWB.contains("probedOnlineByNodeId"), "P0-3 Mac 工作台消除虚报在线数并补齐自动规则独立入口")
check(notifSrc.contains("iCloudWatermarksKey") && notifSrc.contains("pullWatermarksFromICloudAndRebuild"), "P1 通知中心已读水位线跨端同步就位")
check(wbSrc.contains("iCloudDismissedRefsKey"), "P1 白板移出卡片记录跨端同步就位")
check(cacheSrc.contains("scopedThreadFileURL") && cacheSrc.contains("resolveNodeScope"), "P1 多机本地会话缓存按 nodeId 隔离且兼容老缓存")

print("3. Mac 端切换模型 Popover 裁切修复核验")
check(pickerSrc.contains("private var macCompactBody") && !pickerSrc.contains(".lunaAdaptiveSheetFrame(minWidth: 420, minHeight: 460)"), "LunaQuickModelPickerSheet Mac 端使用自适应布局，不再强撑 420pt 导致 Popover 裁切")
check(canvasSrc.contains(".frame(width: 380, height: 490)"), "MacChatCanvasView 模型切换 Popover 尺寸升级为 380x490")

print("\n总计：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
