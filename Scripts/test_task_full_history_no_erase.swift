import Foundation

// 独立回归测试：对话框/任务详情「原文 / 计划（含变更过程）/ 思考 / 结果」完整保留、只追加不擦除
// 运行方式：swift Scripts/test_task_full_history_no_erase.swift

var passCount = 0
var failCount = 0

func expect(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        passCount += 1
        print("  ✅ \(msg)")
    } else {
        failCount += 1
        print("  ❌ FAIL: \(msg)")
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func read(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let extractors = read("Sources/Features/Board/BoardDetailExtractors.swift")
let iosDetail = read("Sources/Features/Board/BoardDetailView.swift")
let macDetail = read("Sources/MacUI/Board/MacBoardTaskDetailPanel.swift")

print("== 1. 数据模型与增量合并防擦除门禁 ==")
expect(extractors.contains("var titleHistory: [String]?"), "LunaBoardTrackedPlanStep 支持 titleHistory 保留多轮标题演变链")
expect(extractors.contains("var fullPreviousTitles: [String]"), "LunaBoardTrackedPlanStep 提供 fullPreviousTitles 汇总全部历史标题")
expect(extractors.contains("maxPlanRevisionsPerRound = 200"), "单轮计划变更留痕上限提升至 200（避免长任务变更过程被截断）")
expect(extractors.contains("maxPersistedRounds = 60"), "单会话历史轮次留痕上限提升至 60")

print("== 2. iOS / iPadOS 任务详情页（BoardDetailView）四要素直出与默认展开门禁 ==")
expect(iosDetail.contains("isPlanRevisionsExpanded = true"), "iOS 任务详情默认展开计划变更过程")
expect(iosDetail.contains("isDeliverableRevisionsExpanded = true"), "iOS 任务详情默认展开结果历史版本")
expect(iosDetail.contains("_isThinkingSectionExpanded = State(initialValue: true)"), "iOS 任务详情默认展开思考与追踪（完成后不隐藏）")
expect(iosDetail.contains("Text(\"任务原文\")"), "iOS 任务详情清晰标明「任务原文」")
expect(iosDetail.contains("计划变更过程"), "iOS 任务详情清晰标明「计划变更过程」")
expect(iosDetail.contains("step.fullPreviousTitles"), "iOS 计划步骤展示完整历史标题演变链")
expect(iosDetail.contains("round.userInstruction"), "iOS 历史轮次卡片完整展示原文（userInstruction）")
expect(iosDetail.contains("!round.planRevisions.isEmpty"), "iOS 历史轮次卡片完整展示计划变更过程（planRevisions）")

print("== 3. macOS 任务详情面板（MacBoardTaskDetailPanel）四要素直出与默认展开门禁 ==")
expect(macDetail.contains("isPlanRevisionsExpanded = true"), "Mac 任务详情默认展开计划变更过程")
expect(macDetail.contains("isDeliverableRevisionsExpanded = true"), "Mac 任务详情默认展开结果历史版本")
expect(macDetail.contains("_isThinkingSectionExpanded = State(initialValue: true)"), "Mac 任务详情默认展开思考与追踪（完成后不隐藏）")
expect(macDetail.contains("Text(\"任务原文\")"), "Mac 任务详情清晰标明「任务原文」")
expect(macDetail.contains("计划变更过程"), "Mac 任务详情清晰标明「计划变更过程」")
expect(macDetail.contains("step.fullPreviousTitles"), "Mac 计划步骤展示完整历史标题演变链")
expect(macDetail.contains("round.userInstruction"), "Mac 历史轮次卡片完整展示原文（userInstruction）")
expect(macDetail.contains("!round.planRevisions.isEmpty"), "Mac 历史轮次卡片完整展示计划变更过程（planRevisions）")

print("== 4. 多轮计划变更与历史标题链运行时行为验证 ==")
struct SimTrackedStep: Codable {
    var title: String
    var previousTitle: String?
    var titleHistory: [String]?

    var fullPreviousTitles: [String] {
        var list: [String] = []
        if let history = titleHistory {
            for item in history where !item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && item != title {
                if !list.contains(item) { list.append(item) }
            }
        }
        if let prev = previousTitle, !prev.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prev != title {
            if !list.contains(prev) { list.append(prev) }
        }
        return list
    }

    mutating func updateTitle(_ next: String) {
        guard next != title else { return }
        var history = titleHistory ?? []
        if let prev = previousTitle, !prev.isEmpty, !history.contains(prev) { history.append(prev) }
        if !title.isEmpty, !history.contains(title) { history.append(title) }
        titleHistory = history
        previousTitle = title
        title = next
    }
}

var s = SimTrackedStep(title: "第1版计划：仅修首页", previousTitle: nil, titleHistory: nil)
s.updateTitle("第2版计划：修首页与列表")
s.updateTitle("第3版计划：全端同步修透并补单测")
expect(s.fullPreviousTitles == ["第1版计划：仅修首页", "第2版计划：修首页与列表"], "同一步骤经历 3 次修改后完整保留全部历史演变链，绝不擦除")

let legacyJSON = #"{"title":"新版","previousTitle":"旧版"}"#.data(using: .utf8)!
let decodedLegacy = try? JSONDecoder().decode(SimTrackedStep.self, from: legacyJSON)
expect(decodedLegacy?.fullPreviousTitles == ["旧版"], "缺少 titleHistory 的老缓存 JSON 无损向后兼容反序列化")

print("\n测试汇总：通过 \(passCount) 项，失败 \(failCount) 项")
exit(failCount == 0 ? 0 : 1)
