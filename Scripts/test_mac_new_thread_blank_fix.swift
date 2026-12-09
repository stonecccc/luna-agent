import Foundation

// 回归验证脚本：Mac 端新建会话空白/看不到内容根治
// 覆盖 4 类根因：
// 1. createTaskAndSend 创建新会话后必须立即将新 task/threadId 注册到本地 bot.tasks，防止 ownedThreadIds 拦截新会话
// 2. MacRootWindowView / LunaAgentApp 右键「新建独立话题」对主助手与非主助手统一路由 openMacBotSession(botId:threadId:)
// 3. MacChatCanvasView 的 .id(currentThreadId) 必须挂在 MacScrollFocusObserverModifier 之外，杜绝跨会话复用脏 ScrollPosition 导致新短会话空白
// 4. 顶栏切换器关闭 Popover 与弹出新建 Sheet 解耦，且 LunaChatNewTaskSheet 在 macOS 使用 grouped 表单并展示失败提示
// 用法：swiftc -DTESTING Scripts/test_mac_new_thread_blank_fix.swift -o /tmp/test_mac_new_thread_blank_fix && /tmp/test_mac_new_thread_blank_fix

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
        print("  [PASS] \(label)")
    } else {
        failed += 1
        print("  [FAIL] \(label)")
    }
}

let repoRoot = FileManager.default.currentDirectoryPath

func readSource(_ relativePath: String) -> String {
    let full = (repoRoot as NSString).appendingPathComponent(relativePath)
    return (try? String(contentsOfFile: full, encoding: .utf8)) ?? ""
}

print("=== 1. 新建会话立即注册本地 bot.tasks（杜绝 ownedThreadIds 误杀新 threadId） ===")
let boardStore = readSource("Sources/Stores/LunaMausBotStore_Board.swift")
check(
    boardStore.contains("registerCreatedTaskLocally("),
    "LunaMausBotStore_Board.createTaskAndSend 创建新会话后立即注册到本地 bot.tasks"
)
check(
    boardStore.contains("bots[idx] = updatedBot"),
    "LunaMausBotStore_Board 注册新会话后写回 bots[idx] 自动触发 didSet(botsVersion & invalidateBoardCache)"
)

print("\n=== 2. MacRootWindowView / LunaAgentApp 新建独立话题统一路由（主助手 + 非主助手全覆盖） ===")
let macRoot = readSource("Sources/MacUI/Shell/MacRootWindowView.swift")
check(
    macRoot.contains("router.openMacBotSession(botId: target.id, threadId: newThreadId, store: store)"),
    "MacRootWindowView 右键新建独立话题对所有助手统一调用 openMacBotSession"
)
check(
    !macRoot.contains("if maus.isPrimaryBot(target) {\n                        router.openPrimarySession(threadId: newThreadId, store: store)\n                    }"),
    "MacRootWindowView 已移除仅主助手生效的旧分支"
)

let appEntry = readSource("Sources/App/LunaAgentApp.swift")
check(
    appEntry.contains("router.openMacBotSession(botId: target.id, threadId: newThreadId, store: store)"),
    "LunaAgentApp 同步对所有助手统一调用 openMacBotSession"
)

print("\n=== 3. MacChatCanvasView 跨会话 ScrollPosition 彻底隔离（杜绝旧长会话 offset 导致新会话空白） ===")
let macCanvas = readSource("Sources/MacUI/Chat/MacChatCanvasView.swift")
let idBeforeModifierPattern = ".id(currentThreadId)\n            .modifier(\n                MacScrollFocusObserverModifier("
check(
    !macCanvas.contains(idBeforeModifierPattern),
    "MacChatCanvasView 不再将 .id(currentThreadId) 放在 MacScrollFocusObserverModifier 内部"
)
check(
    macCanvas.contains(".id(\"mac-chat-scroll-\\(currentThreadId)\")"),
    "MacChatCanvasView 将会话级 .id 挂在 ScrollFocusObserver 之外，确保切换/新建会话重置 ScrollPosition"
)
check(
    macCanvas.contains(".id(\"mac-empty-welcome-\\(currentThreadId)\")"),
    "MacChatCanvasView 空欢迎态按 currentThreadId 隔离，切换空会话时干净重建"
)
check(
    macCanvas.contains("proxy.scrollTo(\"mac-chat-bottom-anchor\", anchor: .bottom)"),
    "MacChatCanvasView 在首条消息/新建会话进入时通过 ScrollViewReader 锚点兜底确保首条消息可见"
)
check(
    macCanvas.contains("try? await Task.sleep(for: .milliseconds(80))\n                            showNewTaskSheet = true"),
    "MacChatCanvasView 顶栏 Popover 关闭后再延迟弹出新建会话 Sheet，避免 AppKit 退场竞争"
)

print("\n=== 4. LunaChatNewTaskSheet macOS 表单体验与失败大白话退路 ===")
let chatComponents = readSource("Sources/Features/Chat/MausBotChatComponents.swift")
check(
    chatComponents.contains(".formStyle(.grouped)"),
    "LunaChatNewTaskSheet 在 macOS 下使用 grouped Form 避免无边距贴边"
)
check(
    chatComponents.contains("createErrorMessage"),
    "LunaChatNewTaskSheet 建会话失败时展示大白话错误提示并保留输入内容可重试"
)

print("\n=== 汇总: \(passed) passed, \(failed) failed ===")
exit(failed == 0 ? 0 : 1)
