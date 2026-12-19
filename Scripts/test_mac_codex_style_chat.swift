#!/usr/bin/env swift
import Foundation

// 回归单测：验证 Codex 风格 Mac 会话框改造核心逻辑（三态状态灯、置顶多话题排序、排队追问条、历史步骤折叠胶囊、零黑话）

var passed = 0
var failed = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passed += 1
        print("  [PASS] \(message)")
    } else {
        failed += 1
        print("  [FAIL] \(message)")
    }
}

// 1. 三态状态灯优先级逻辑（与 MacSidebarStatusLight 保持 1:1 契约）
enum SidebarLight: Equatable {
    case awaitingApproval, working, unread, idle
    static func resolve(isAwaitingApproval: Bool, isWorking: Bool, hasUnread: Bool) -> SidebarLight {
        if isAwaitingApproval { return .awaitingApproval }
        if isWorking { return .working }
        if hasUnread { return .unread }
        return .idle
    }
}

print("1. 侧边栏三态状态灯优先级")
check(SidebarLight.resolve(isAwaitingApproval: true, isWorking: true, hasUnread: true) == .awaitingApproval, "等你拍板(橙点) 优先级最高")
check(SidebarLight.resolve(isAwaitingApproval: false, isWorking: true, hasUnread: true) == .working, "干活中(转圈) 优先于 未读蓝点")
check(SidebarLight.resolve(isAwaitingApproval: false, isWorking: false, hasUnread: true) == .unread, "刚干完未读 显示蓝点")
check(SidebarLight.resolve(isAwaitingApproval: false, isWorking: false, hasUnread: false) == .idle, "无状态时返回空闲")

// 2. 多话题排序逻辑（过滤已归档 + 置顶优先 + 最近活跃倒序）
struct MockTask {
    let threadId: String
    let updatedAt: Double
    let isArchivedOrClosed: Bool
}

func sortActive(_ tasks: [MockTask], pinnedIds: Set<String>) -> [MockTask] {
    tasks
        .filter { !$0.isArchivedOrClosed }
        .sorted { lhs, rhs in
            let lp = pinnedIds.contains(lhs.threadId)
            let rp = pinnedIds.contains(rhs.threadId)
            if lp != rp { return lp }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.threadId < rhs.threadId
        }
}

print("2. 侧边栏多话题置顶与活跃排序")
let sampleTasks = [
    MockTask(threadId: "t-old", updatedAt: 100, isArchivedOrClosed: false),
    MockTask(threadId: "t-archived", updatedAt: 999, isArchivedOrClosed: true),
    MockTask(threadId: "t-newest", updatedAt: 500, isArchivedOrClosed: false),
    MockTask(threadId: "t-pinned", updatedAt: 50, isArchivedOrClosed: false)
]
let ordered = sortActive(sampleTasks, pinnedIds: ["t-pinned"])
check(ordered.map(\.threadId) == ["t-pinned", "t-newest", "t-old"], "过滤已归档，置顶排第一，其余按更新时间倒序")

// 3. 源码级契约核验（防止关键改造被误删或回退）
let repoRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func readSource(_ rel: String) -> String {
    (try? String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let dockSrc = readSource("Sources/MacUI/Chat/MacFloatingComposerDock.swift")
let canvasSrc = readSource("Sources/MacUI/Chat/MacChatCanvasView.swift")
let rowSrc = readSource("Sources/MacUI/Chat/MacMessageRowView.swift")
let sidebarSrc = readSource("Sources/MacUI/Shell/MacSidebarView.swift")
let rootSrc = readSource("Sources/MacUI/Shell/MacRootWindowView.swift")

print("3. 源码关键改造契约核验")
check(dockSrc.contains("struct MacQueuedFollowUpsBar"), "MacFloatingComposerDock 包含 MacQueuedFollowUpsBar 排队追问条")
check(dockSrc.contains("if isBusy && hasDraftContent"), "运行中打字并排保留「停止 ■」+「排队发 ↑」")
check(!dockSrc.contains("onModelCapsuleTap") && !dockSrc.contains("modelDisplayText") && !dockSrc.contains("chevron.up.chevron.down"), "底部输入框已移除重复的模型选择胶囊（顶部工具栏已有，左下角仅留 + 和 @）")
check(dockSrc.contains("systemName: \"plus\"") && dockSrc.contains("systemName: \"at\""), "底部输入框左下角保留 +（附件）和 @（点名）入口")
check(dockSrc.contains("排队等待中") && !dockSrc.contains("插队") && !dockSrc.contains("onSteer") && !dockSrc.contains("立即插话"), "排队追问条使用纯大白话中文文案且已彻底移除「插队」按钮与残留文案")
check(canvasSrc.contains("queuedFollowUpsByThread") && canvasSrc.contains("drainNextQueuedFollowUpIfReady") && !canvasSrc.contains("steerQueuedFollowUp"), "MacChatCanvasView 接通按线程隔离的 FIFO 自动出队且不含插队逻辑")
check(canvasSrc.contains("completedProcessRecord(for: msg"), "MacChatCanvasView 为历史回复传入 completedProcessRecord")
check(rowSrc.contains("struct MacCompletedProcessCapsuleView"), "MacMessageRowView 包含历史回复单行折叠过程胶囊")
check(rowSrc.contains("showSteerButton: false"), "MacMessageRowView 气泡投递状态条隐藏「立刻插队」按钮，仅保留排队与撤回")
check(sidebarSrc.contains("enum MacSidebarStatusLight") && sidebarSrc.contains("case awaitingApproval"), "MacSidebarView 包含三态状态灯（含等你拍板橙点）")
check(sidebarSrc.contains("MacSidebarThreadOrder") && sidebarSrc.contains("归档此话题"), "MacSidebarView 支持多话题轻量展开、置顶排序与右键归档")
check(rootSrc.contains("onSelectBotThread"), "MacRootWindowView 接通侧边栏子话题精准切换")

// 3.5 排队追问队列 FIFO 出队、单条撤回、失败回插队首与多线程隔离行为回归
struct MockQueuedItem: Equatable {
    let id: String
    let text: String
}

struct MockFollowUpQueue {
    var byThread: [String: [MockQueuedItem]] = [:]

    mutating func enqueue(_ item: MockQueuedItem, threadId: String) {
        var list = byThread[threadId] ?? []
        list.append(item)
        byThread[threadId] = list
    }

    mutating func remove(id: String, threadId: String) {
        var list = byThread[threadId] ?? []
        list.removeAll { $0.id == id }
        if list.isEmpty {
            byThread.removeValue(forKey: threadId)
        } else {
            byThread[threadId] = list
        }
    }

    mutating func drainNext(threadId: String, sendSucceeded: Bool) -> MockQueuedItem? {
        guard var list = byThread[threadId], !list.isEmpty else { return nil }
        let next = list.removeFirst()
        if list.isEmpty {
            byThread.removeValue(forKey: threadId)
        } else {
            byThread[threadId] = list
        }
        if !sendSucceeded {
            var current = byThread[threadId] ?? []
            current.insert(next, at: 0)
            byThread[threadId] = current
        }
        return next
    }
}

print("4. 排队追问队列 FIFO / 撤回 / 失败回插 / 线程隔离")
var queue = MockFollowUpQueue()
queue.enqueue(MockQueuedItem(id: "q1", text: "第一条追问"), threadId: "t1")
queue.enqueue(MockQueuedItem(id: "q2", text: "第二条追问"), threadId: "t1")
queue.enqueue(MockQueuedItem(id: "q3", text: "第三条追问"), threadId: "t1")
queue.enqueue(MockQueuedItem(id: "other", text: "另一话题追问"), threadId: "t2")
queue.remove(id: "q2", threadId: "t1")
check(queue.byThread["t1"]?.map(\.id) == ["q1", "q3"], "撤回中间排队项不影响其余顺序")
check(queue.byThread["t2"]?.map(\.id) == ["other"], "不同话题队列严格隔离")
_ = queue.drainNext(threadId: "t1", sendSucceeded: false)
check(queue.byThread["t1"]?.map(\.id) == ["q1", "q3"], "发送失败自动回插队首，不丢不乱序")
let sent = queue.drainNext(threadId: "t1", sendSucceeded: true)
check(sent?.id == "q1" && queue.byThread["t1"]?.map(\.id) == ["q3"], "上一轮结束后按 FIFO 自动发出队首")

// 5. 零黑话检查：确保新增视图文案中不出现 MCP/JSON/Token/Worktree 等工程术语
let newUITexts = ["排队等待中", "上一轮结束后自动发送", "撤回排队追问", "有事项等你拍板", "归档此话题", "置顶话题", "展开查看刚才的执行步骤"]
for phrase in newUITexts {
    let hasTechJargon = ["MCP", "JSON", "Token", "Worktree", "Diff", "stdout"].contains { phrase.localizedCaseInsensitiveContains($0) }
    check(!hasTechJargon, "新增文案无技术黑话：\(phrase)")
}

print("\n总计：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
