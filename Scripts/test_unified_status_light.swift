#!/usr/bin/env swift
import Foundation

// 验证主会话与所有子机器人会话（iOS / iPadOS / macOS 三端）红黄绿状态灯完全收口到唯一共享组件

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

func readSource(_ relativePath: String) -> String {
    let url = root.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ FAIL: 无法读取 \(relativePath)\n", stderr)
        exit(1)
    }
    return content
}

var passed = 0
var failed = 0

func check(_ name: String, _ condition: Bool) {
    if condition {
        print("✅ PASS: \(name)")
        passed += 1
    } else {
        fputs("❌ FAIL: \(name)\n", stderr)
        failed += 1
    }
}

let statusLightSrc = readSource("Sources/Features/Chat/ConnectionStatusLight.swift")
let chatViewSrc = readSource("Sources/Features/Chat/MausBotChatView.swift")
let chatListSrc = readSource("Sources/Features/Chat/MausBotChatView+MessageList.swift")
let boardDetailSrc = readSource("Sources/Features/Board/BoardDetailView.swift")
let inboxSrc = readSource("Sources/Features/Inbox/LunaInboxView.swift")
let macToolbarSrc = readSource("Sources/MacUI/Shell/MacUnifiedToolbar.swift")
let macSidebarSrc = readSource("Sources/MacUI/Shell/MacSidebarView.swift")
let appSrc = readSource("Sources/App/LunaAgentApp.swift")

// 1. 唯一共享组件与求值器存在，且旧版胶囊 LunaConnectionStatusLight 已彻底下线
check("存在唯一共享求值器 LunaNetworkTrafficLightEvaluator", statusLightSrc.contains("enum LunaNetworkTrafficLightEvaluator"))
check("存在唯一共享灯芯 LunaTrafficLightOrb", statusLightSrc.contains("struct LunaTrafficLightOrb: View"))
check("存在唯一共享弹窗 LunaNetworkTrafficLightPopoverContent", statusLightSrc.contains("struct LunaNetworkTrafficLightPopoverContent: View"))
check("旧版胶囊 LunaConnectionStatusLight 已从源码中彻底移除",
      !statusLightSrc.contains("struct LunaConnectionStatusLight")
        && !boardDetailSrc.contains("LunaConnectionStatusLight")
        && !inboxSrc.contains("LunaConnectionStatusLight"))

// 2. 主会话与所有子机器人会话统一使用 LunaNetworkTrafficLightButton
check("主会话顶部使用 LunaNetworkTrafficLightButton", chatListSrc.contains("LunaNetworkTrafficLightButton()"))
check("子机器人独立会话顶栏使用 LunaNetworkTrafficLightButton(style: .toolbarItem)", chatViewSrc.contains("LunaNetworkTrafficLightButton(style: .toolbarItem)"))
check("子机器人任务详情页顶栏使用 LunaNetworkTrafficLightButton(style: .toolbarItem)", boardDetailSrc.contains("LunaNetworkTrafficLightButton(style: .toolbarItem)"))
check("iPad 侧边栏全部助手顶栏使用 LunaNetworkTrafficLightButton()", inboxSrc.contains("LunaNetworkTrafficLightButton()"))
check("子机器人独立会话左上角已移除硬编码 7pt 静态圆点，统一展示头像",
      !chatListSrc.contains("Circle().fill(maus.connectionHealth == .green ? LunaColors.success : LunaColors.warning)"))

// 3. macOS 顶栏与侧边栏全部收口到共享组件与求值器，不再手写第二套逻辑
check("macOS 顶栏状态灯直接复用 LunaNetworkTrafficLightButton(style: .toolbarItem)",
      macToolbarSrc.contains("LunaNetworkTrafficLightButton(") && macToolbarSrc.contains("style: .toolbarItem"))
check("macOS 状态弹窗直接复用 LunaNetworkTrafficLightPopoverContent",
      macToolbarSrc.contains("LunaNetworkTrafficLightPopoverContent(") && !macToolbarSrc.contains("private var statusHeadline"))
check("macOS 侧边栏复用 LunaTrafficLightOrb 与 LunaNetworkTrafficLightEvaluator",
      macSidebarSrc.contains("LunaTrafficLightOrb(") && macSidebarSrc.contains("LunaNetworkTrafficLightEvaluator.currentPresentation"))
check("App 侧边栏复用 LunaTrafficLightOrb 与 LunaNetworkTrafficLightEvaluator",
      appSrc.contains("LunaTrafficLightOrb(") && appSrc.contains("LunaNetworkTrafficLightEvaluator.currentPresentation"))

print("\n汇总：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
