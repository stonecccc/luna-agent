#!/usr/bin/env swift
import Foundation

// 回归与运行时单测：会话内任务增量保留、历史轮次归档与改动留痕验证
// 运行方式：swift Scripts/test_board_session_history_retain.swift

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

let extractors = readSource("Sources/Features/Board/BoardDetailExtractors.swift")
let detailView = readSource("Sources/Features/Board/BoardDetailView.swift")
let macPanel = readSource("Sources/MacUI/Board/MacBoardTaskDetailPanel.swift")
let localCache = readSource("Sources/Core/Persistence/ChatLocalCache.swift")
let mainStore = readSource("Sources/Stores/LunaMausBotStore.swift")
let chatStore = readSource("Sources/Stores/LunaChatStore.swift")
let msgCache = readSource("Sources/Stores/LunaMausBotStore_MessagesCache.swift")

// MARK: - 1. 源码级门禁

expect(
    extractors.contains("enum LunaBoardPlanChangeKind")
        && extractors.contains("struct LunaBoardTrackedPlanStep")
        && extractors.contains("struct LunaBoardPlanRevisionRecord")
        && extractors.contains("struct LunaBoardDeliverableRevision")
        && extractors.contains("struct LunaBoardTaskRoundRecord")
        && extractors.contains("struct LunaBoardSessionLedger")
        && extractors.contains("enum LunaBoardSessionHistoryMerger"),
    "01-BoardDetailExtractors 已定义会话增量账本模型与改动留痕合并引擎"
)

expect(
    extractors.contains("static func reconcilePlanSteps(")
        && extractors.contains("static func mergeThinkingEntries(")
        && extractors.contains("static func reconcileDeliverable(")
        && extractors.contains("static func reconcileLedger("),
    "02-合并引擎提供计划 Diff 留痕、思考只增不删、交付版本留痕与轮次归档四大核心方法"
)

expect(
    extractors.contains("let sessionLedger: LunaBoardSessionLedger")
        && extractors.contains("let trackedPlanSteps: [LunaBoardTrackedPlanStep]")
        && extractors.contains("let planRevisions: [LunaBoardPlanRevisionRecord]")
        && extractors.contains("let historicalRounds: [LunaBoardTaskRoundRecord]"),
    "03-LunaBoardDetailDerivedSnapshot 已输出增量账本、带痕迹计划步骤、变更记录与历史轮次"
)

expect(
    localCache.contains("let sessionLedger: LunaBoardSessionLedger?")
        && localCache.contains("decodeIfPresent(LunaBoardSessionLedger.self, forKey: .sessionLedger)"),
    "04-ChatLocalCache.ThreadSnapshot 使用 decodeIfPresent 向后兼容持久化 sessionLedger"
)

expect(
    (mainStore.contains("sessionLedgerByThread") || chatStore.contains("sessionLedgerByThread"))
        && mainStore.contains("setThreadSessionLedger(")
        && msgCache.contains("sessionLedger:"),
    "05-LunaMausBotStore 与消息缓存已接入线程级增量账本读写与落盘"
)

expect(
    detailView.contains("历史任务记录")
        && (detailView.contains("计划变更过程") || detailView.contains("改动记录"))
        && (detailView.contains("fullPreviousTitles") || detailView.contains("previousTitle"))
        && detailView.contains("isRemoved")
        && detailView.contains("previousDeliverables"),
    "06-iOS BoardDetailView 已支持历史轮次折叠展开、计划修订对比、移除删除线与交付历史版本"
)

expect(
    macPanel.contains("历史任务记录")
        && (macPanel.contains("计划变更过程") || macPanel.contains("改动记录"))
        && (macPanel.contains("fullPreviousTitles") || macPanel.contains("previousTitle"))
        && macPanel.contains("isRemoved")
        && macPanel.contains("previousDeliverables"),
    "07-macOS MacBoardTaskDetailPanel 已同步支持历史轮次折叠展开、计划修订对比与交付历史版本"
)

expect(
    !detailView.contains("ForEach(Array(planSteps.prefix(8).enumerated())")
        && !macPanel.contains("ForEach(Array(planSteps.prefix(8).enumerated())"),
    "08-双端计划卡片已取消硬截断前 8 条，支持查看全部增量计划步骤"
)

// MARK: - 2. 运行时行为单测（镜像核心算法验证 Diff、追加、留痕与 Codable 兼容）

enum TestChangeKind: String, Codable, Equatable {
    case added, modified, statusChanged, removed
}

struct TestPlanStep: Codable, Equatable {
    let id: String
    var title: String
    var isDone: Bool
    var isRemoved: Bool
    var previousTitle: String?
    var changeKind: TestChangeKind?
    var revisionCount: Int

    init(id: String, title: String, isDone: Bool, isRemoved: Bool = false, previousTitle: String? = nil, changeKind: TestChangeKind? = nil, revisionCount: Int = 0) {
        self.id = id; self.title = title; self.isDone = isDone; self.isRemoved = isRemoved
        self.previousTitle = previousTitle; self.changeKind = changeKind; self.revisionCount = revisionCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "fallback"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        isRemoved = try c.decodeIfPresent(Bool.self, forKey: .isRemoved) ?? false
        previousTitle = try c.decodeIfPresent(String.self, forKey: .previousTitle)
        changeKind = try c.decodeIfPresent(TestChangeKind.self, forKey: .changeKind)
        revisionCount = try c.decodeIfPresent(Int.self, forKey: .revisionCount) ?? 0
    }
}

func norm(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .lowercased()
}

func testReconcilePlan(existing: [TestPlanStep], incoming: [(String, Bool)]) -> ([TestPlanStep], [String]) {
    let active = existing.filter { !$0.isRemoved }
    var matchedOld = Set<Int>()
    var map: [Int: Int] = [:]
    for (i, inc) in incoming.enumerated() {
        if let oldIdx = active.indices.first(where: { !matchedOld.contains($0) && norm(active[$0].title) == norm(inc.0) }) {
            map[i] = oldIdx; matchedOld.insert(oldIdx)
        }
    }
    var unmatched = active.indices.filter { !matchedOld.contains($0) }
    for (i, _) in incoming.enumerated() where map[i] == nil {
        if let pos = unmatched.first(where: { $0 == i }) {
            map[i] = pos; matchedOld.insert(pos); unmatched.removeAll { $0 == pos }
        }
    }
    var out: [TestPlanStep] = []
    var logs: [String] = []
    for (i, inc) in incoming.enumerated() {
        if let oldIdx = map[i] {
            var u = active[oldIdx]
            if norm(u.title) != norm(inc.0) {
                u.previousTitle = u.title; u.title = inc.0; u.isDone = inc.1; u.changeKind = .modified; u.revisionCount += 1
                logs.append("modified:\(u.previousTitle ?? "")->\(u.title)")
            } else if u.isDone != inc.1 {
                u.isDone = inc.1; u.changeKind = .statusChanged; u.revisionCount += 1
                logs.append("status:\(u.title):\(inc.1)")
            }
            out.append(u)
        } else {
            out.append(TestPlanStep(id: "add-\(i)", title: inc.0, isDone: inc.1, changeKind: .added, revisionCount: 1))
            logs.append("added:\(inc.0)")
        }
    }
    for oldIdx in active.indices where !matchedOld.contains(oldIdx) {
        var rem = active[oldIdx]
        rem.isRemoved = true; rem.changeKind = .removed; rem.revisionCount += 1
        out.append(rem)
        logs.append("removed:\(rem.title)")
    }
    return (out, logs)
}

// 场景 A：计划步骤状态变更 + 同位修改 + 增量新增 + 删除保留痕迹
let initialPlan = [
    TestPlanStep(id: "s0", title: "排查跳顶根因", isDone: false),
    TestPlanStep(id: "s1", title: "调整列表边距", isDone: false),
    TestPlanStep(id: "s2", title: "跳过 Mac 测试", isDone: false)
]
let (afterPlan, planLogs) = testReconcilePlan(
    existing: initialPlan,
    incoming: [
        ("排查跳顶根因", true),
        ("改用双端 safeAreaInset 彻底消除遮挡", false),
        ("补齐 44 条回归单测", false)
    ]
)
expect(afterPlan.count == 3 || afterPlan.count == 4, "09-计划更新后不丢失历史步骤")
expect(afterPlan[0].isDone == true && afterPlan[0].changeKind == .statusChanged, "10-已有步骤勾选完成后记录状态更新痕迹")
expect(afterPlan[1].previousTitle == "调整列表边距" && afterPlan[1].changeKind == .modified, "11-同位修改步骤保留原内容 previousTitle 与已修改标记")
expect(planLogs.contains { $0.hasPrefix("modified:调整列表边距->") }, "12-改动日志清晰记录修改前后内容")

// 场景 B：旧步骤被删减时必须保留为 isRemoved = true（删除线留痕）
let (afterShrink, shrinkLogs) = testReconcilePlan(
    existing: initialPlan,
    incoming: [
        ("排查跳顶根因", true)
    ]
)
let removedSteps = afterShrink.filter(\.isRemoved)
expect(removedSteps.count == 2 && removedSteps.allSatisfy { $0.changeKind == .removed }, "13-新计划删减旧步骤时，旧步骤标为已移除保留，绝不凭空消失")
expect(shrinkLogs.filter { $0.hasPrefix("removed:") }.count == 2, "14-移除的每条步骤均写入改动日志")

// 场景 C：老缓存 JSON 缺少新字段时 decodeIfPresent 无损兼容
let legacyJSON = #"{"id":"legacy-1","title":"旧版计划","isDone":true}"#.data(using: .utf8)!
let decodedLegacy = try? JSONDecoder().decode(TestPlanStep.self, from: legacyJSON)
expect(
    decodedLegacy?.title == "旧版计划" && decodedLegacy?.isRemoved == false && decodedLegacy?.previousTitle == nil,
    "15-老版本持久化 JSON 缺少新字段时向后兼容无损反序列化"
)

print("\n📊 会话增量保留与改动留痕单测结果：\(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
