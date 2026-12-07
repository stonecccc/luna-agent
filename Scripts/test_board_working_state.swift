#!/usr/bin/env swift
import Foundation

// 回归单测（7bb8a737「一直运行中且点停止无效」）：
// 1. bot.activity == "waiting-on-you" / 中断态 / 终态时，bot.isBusy / bot.isWorking 必须为 false；
// 2. 子线程服务端明确返回 busy == false, activity == "idle" 且 saved.column == .done 时，
//    绝不被 bot.isWorking + resolvedWorkingThreadId 兜底覆盖为 .inProgress。
// 运行方式：swift Scripts/test_board_working_state.swift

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

let botModels = readSource("Sources/Domain/BotModels.swift")
let boardStore = readSource("Sources/Stores/LunaMausBotStore_Board.swift")
let mainStore = readSource("Sources/Stores/LunaMausBotStore.swift")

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

// 1. 源码级门禁：确保生产代码已接上 isWorkingActivity 与 hasExplicitServerStatus 护栏
expect(botModels.contains("LunaMausTask.isWorkingActivity(activity)"), "01-Bot.isBusy 复用 LunaMausTask.isWorkingActivity 排除等待/中断/终态")
expect(botModels.contains("public var hasExplicitServerStatus: Bool"), "02-Task 具备 hasExplicitServerStatus 明确状态判定")
expect(boardStore.contains("if task?.hasExplicitServerStatus == true { return false }"), "03-Board.isTaskThreadWorking 禁止覆盖已明确返回非活跃状态的线程")
expect(boardStore.contains("threadColumns[threadId]?.resolvedColumn == .done { return false }"), "04-Board.isTaskThreadWorking 禁止将已落位 .done 的线程拉回运行中")
expect(mainStore.contains("wTask?.hasExplicitServerStatus != true") && mainStore.contains("threadColumns[wTid]?.resolvedColumn != .done"), "05-Store.reconcileTrackedTasksAndNotify 同步遵守明确状态与 .done 护栏")

// 2. 运行时状态机仿真断言（同源核心逻辑）
let awaitingUserStates: Set<String> = [
    "waiting-on-you", "waiting_on_you", "waiting_for_user", "waiting_user",
    "needs_input", "needs_person", "pending_approval", "awaiting_approval", "blocked"
]
let interruptedStates: Set<String> = [
    "cancelled", "canceled", "stopped", "stalled", "interrupted", "aborted", "terminated", "restarted"
]
let terminalStates: Set<String> = [
    "idle", "done", "completed", "finished", "error", "failed"
]

func isWorkingActivity(_ raw: String?) -> Bool {
    let act = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !act.isEmpty else { return false }
    return !terminalStates.contains(act) && !awaitingUserStates.contains(act) && !interruptedStates.contains(act)
}

struct MockTask {
    var threadId: String
    var busy: Bool?
    var activity: String?
    var handoffState: String?
    var isArchivedOrClosed: Bool = false

    var hasExplicitServerStatus: Bool {
        if isArchivedOrClosed || busy != nil { return true }
        if let a = activity?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { return true }
        if let h = handoffState?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty { return true }
        return false
    }
    var isTaskWorking: Bool {
        if isArchivedOrClosed { return false }
        let act = (activity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hs = (handoffState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if awaitingUserStates.contains(act) || awaitingUserStates.contains(hs) { return false }
        if busy != true && (interruptedStates.contains(act) || interruptedStates.contains(hs)) { return false }
        if busy == true { return true }
        if isWorkingActivity(activity) { return true }
        return ["running", "working", "in_progress", "queued"].contains(hs)
    }
}

struct MockBot {
    var busy: Bool?
    var activity: String?
    var tasks: [MockTask]
    var isWorking: Bool {
        busy == true || isWorkingActivity(activity) || tasks.contains(where: \.isTaskWorking)
    }
}

func evalThreadWorking(task: MockTask?, bot: MockBot, savedColumnIsDone: Bool) -> Bool {
    if task?.isTaskWorking == true { return true }
    if task?.hasExplicitServerStatus == true { return false }
    if savedColumnIsDone { return false }
    return bot.isWorking
}

// 场景 A（7bb8a737 真实故障复现）：bot.activity == "waiting-on-you" + 子线程 busy == false, activity == "idle" + saved.column == .done
let doneChild = MockTask(threadId: "7bb8a737", busy: false, activity: "idle", handoffState: nil)
let waitingBot = MockBot(busy: false, activity: "waiting-on-you", tasks: [doneChild])
expect(!waitingBot.isWorking, "06-Bot 处于 waiting-on-you 时 isWorking 必须为 false")
expect(doneChild.hasExplicitServerStatus, "07-子线程 busy=false, activity=idle 识别为已明确下发状态")
expect(!evalThreadWorking(task: doneChild, bot: waitingBot, savedColumnIsDone: true), "08-7bb8a737 故障场景下子线程保持已完成且 isWorking == false")

// 场景 B：即使 Bot 自身 busy == true，已明确返回 busy=false, activity=idle 的已完成子线程也不得被覆盖为运行中
let busyBot = MockBot(busy: true, activity: "working", tasks: [doneChild])
expect(busyBot.isWorking, "09-Bot 显式 busy=true 时 isWorking 为 true")
expect(!evalThreadWorking(task: doneChild, bot: busyBot, savedColumnIsDone: true), "10-Bot 忙碌时绝不误把已完成子线程拉回运行中")

// 场景 C：旧服务端未下发线程级状态且未落位 .done 时，仍保留向后兼容兜底
let legacyTask = MockTask(threadId: "legacy-1", busy: nil, activity: nil, handoffState: nil)
let legacyBot = MockBot(busy: true, activity: "working", tasks: [legacyTask])
expect(evalThreadWorking(task: legacyTask, bot: legacyBot, savedColumnIsDone: false), "11-旧服务端缺省线程状态时保留兼容回退")

// 场景 D：中断态 / 终态 activity 均不误判为忙碌
for nonWorking in ["idle", "done", "completed", "finished", "error", "failed", "cancelled", "stopped", "waiting-on-you", "needs_input"] {
    expect(!isWorkingActivity(nonWorking), "12-非活跃状态 \(nonWorking) 不误判为运行中")
}
for working in ["working", "thinking", "running", "streaming"] {
    expect(isWorkingActivity(working), "13-活跃状态 \(working) 正确识别为运行中")
}

print("\n总计: \(passed) 通过, \(failed) 失败")
exit(failed == 0 ? 0 : 1)
