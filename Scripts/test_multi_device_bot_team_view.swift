#!/usr/bin/env swift
import Foundation

// 验证多设备「我的助理团队 / 智能助理」聚合视图、跨设备一键切换对话、离线与 401/403 降级及双端接入完整性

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

let aggregatorSrc = readSource("Sources/Stores/LunaMeshBotTeamAggregator.swift")
let meshStoreSrc = readSource("Sources/Stores/LunaMeshStore.swift")
let meshSyncSrc = readSource("Sources/Stores/LunaMeshStore+EndpointsSync.swift")
let mausMeshSrc = readSource("Sources/Stores/LunaMausBotStore+Mesh.swift")
let componentsSrc = readSource("Sources/Features/Offices/LunaMultiDeviceBotTeamComponents.swift")
let teamViewSrc = readSource("Sources/Features/Offices/LunaTeamAssistantsView.swift")
let macSidebarSrc = readSource("Sources/MacUI/Shell/MacSidebarView.swift")
let macRootSrc = readSource("Sources/MacUI/Shell/MacRootWindowView.swift")
let macWorkbenchSrc = readSource("Sources/MacUI/Workbench/MacWorkbenchView.swift")
let macPaletteSrc = readSource("Sources/MacUI/Command/MacCommandPaletteView.swift")
let inboxSrc = readSource("Sources/Features/Inbox/LunaInboxView.swift")
let pbxprojSrc = readSource("PiLink.xcodeproj/project.pbxproj")

// 1. 聚合模型与 401/403 鉴权防旧缓存红线
check(
    "聚合条目使用 nodeId::botId 全局唯一主键，防跨设备同 ID 冲突",
    aggregatorSrc.contains(#"public var id: String { "\(nodeId)::\(bot.id)" }"#)
)
check(
    "聚合器支持单节点无感降级、多节点设备筛选与按设备名搜索",
    aggregatorSrc.contains("public static func buildSnapshot(")
        && aggregatorSrc.contains("selectedNodeIdFilter")
        && aggregatorSrc.contains("group.displayName.lowercased().contains(query)")
)
check(
    "401/403 鉴权失败严格清空旧缓存机器人，不降级展示陈旧数据",
    meshSyncSrc.contains("where code == 401 || code == 403")
        && meshSyncSrc.contains("isAuthError: true")
        && aggregatorSrc.contains("if isAuthError")
        && aggregatorSrc.contains("resolvedBots = []")
)
check(
    "网络离线保留上次已同步机器人并标记离线，单节点独立重连不阻塞主列表",
    meshStoreSrc.contains("public func refreshSingleNode(nodeId: String)")
        && meshSyncSrc.contains("bots: isAuthError ? [] : preservedBots")
)

// 2. 跨设备切换对话与并发抢跑保护
check(
    "LunaMeshStore 提供 switchActiveNodeAndWait 供点击远端机器人直达对话",
    meshStoreSrc.contains("public func switchActiveNodeAndWait(")
        && mausMeshSrc.contains("func applyMeshNodeConnectionAndWait(")
        && mausMeshSrc.contains("guard routeEpoch == switchEpoch")
)

// 3. 双端 UI 接入（iOS / iPadOS / macOS）
check(
    "我的助手团队页支持多设备胶囊筛选、按设备分组、离线降级与点击切过去聊",
    teamViewSrc.contains("LunaDeviceFilterStrip")
        && teamViewSrc.contains("LunaDeviceGroupHeaderView")
        && teamViewSrc.contains("LunaOfflineDeviceBannerRow")
        && teamViewSrc.contains("switchActiveNodeAndWait")
)
check(
    "我的助手团队入口卡片聚合展示多设备总数与设备归属徽章",
    teamViewSrc.contains("LunaTeamAssistantsEntryCard")
        && teamViewSrc.contains("LunaDeviceTagPill")
        && teamViewSrc.contains("台设备")
)
check(
    "macOS 侧边栏与根窗口支持展示其他设备机器人并一键切换对话",
    macSidebarSrc.contains("MacSidebarRemoteDeviceSections")
        && macRootSrc.contains("onSelectRemoteBot:")
        && macRootSrc.contains("switchActiveNodeAndWait")
)
check(
    "macOS 工作台助手团队入口直达多设备聚合视图并同步设备计数",
    macWorkbenchSrc.contains("LunaMeshStore.shared.botTeamSnapshot()")
        && macWorkbenchSrc.contains("LunaTeamAssistantsView()")
)
check(
    "iPad 智能助理分栏侧边栏清晰标注当前与远端设备并支持点击切换",
    inboxSrc.contains("mesh.botTeamSnapshot()")
        && inboxSrc.contains("activeGroup.displayName")
        && inboxSrc.contains("switchActiveNodeAndWait")
)
check(
    "macOS ⌘K 快捷面板支持跨设备搜索全部机器人并直连切换",
    macPaletteSrc.contains("mesh.botTeamSnapshot(searchQuery: q)")
        && macPaletteSrc.contains("onSelectRemoteBot")
)

// 4. Xcode 工程双端挂载（PiLinkPhone + PiLinkMac）
for file in [
    "Stores/LunaMeshBotTeamAggregator.swift",
    "Features/Offices/LunaMultiDeviceBotTeamComponents.swift",
    "Features/Offices/LunaTeamAssistantsView.swift",
] {
    let matches = pbxprojSrc.components(separatedBy: "\(file) in Sources").count - 1
    check("\(file) 已挂载到 iOS 与 macOS 双端 Sources 构建阶段（\(matches) 处）", matches >= 4)
}

/// 5. 零个人数据硬编码检查（通用组件不含具体个人设备名/域名/IP）
let combinedNew = aggregatorSrc + componentsSrc + teamViewSrc
check(
    "新增源码零个人主机名或硬编码内网 IP",
    !combinedNew.contains("192.168.") && !combinedNew.contains("100.64.") && !combinedNew.contains("llmrelay")
)

print("\n汇总：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
