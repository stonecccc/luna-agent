#!/usr/bin/env swift
import Foundation

// Luna Agent 交互卡片置灰/锁定判定专项防回归检查
// 运行方式：swift Scripts/test_widget_settled_policy.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readFile(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取文件: \(url.path)\n", stderr)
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

let policyCore = readFile("Packages/LunaCore/Sources/LunaCore/LunaWidgetSettledPolicyCore.swift")
let widgetModels = readFile("Sources/Domain/WidgetModels.swift")
let widgetCard = readFile("Sources/Features/Chat/LunaWidgetCardView.swift")
let macChatCanvas = readFile("Sources/MacUI/Chat/MacChatCanvasView.swift")
let messagesCache = readFile("Sources/Stores/LunaMausBotStore_MessagesCache.swift")

expect(
    policyCore.contains("public static func supersededWidgetIds(in messages: [MessageStub]) -> Set<String>")
        && policyCore.contains("return []"),
    "1. LunaWidgetSettledPolicyCore 不再将后续出现新消息的未提交卡片判定为 superseded"
)
expect(
    policyCore.contains("normalized == \"submitted\"")
        && policyCore.contains("normalized == \"answered\"")
        && policyCore.contains("normalized == \"expired\"")
        && policyCore.contains("normalized == \"cancelled\""),
    "2. LunaWidgetSettledPolicyCore 仅在本地回执或后端 settled/submitted/answered/expired/cancelled 时锁定卡片"
)
expect(
    policyCore.contains("public static func shouldDisableButton(")
        && widgetModels.contains("public func resolvedButtonAction(formSubmitAction:")
        && widgetCard.contains("LunaWidgetSettledPolicyCore.shouldDisableButton(")
        && messagesCache.contains("forceTextReply: Bool = false"),
    "2b. 交互卡片按钮省略 onClickAction 时走兜底文字回复，绝不提前置灰不可点"
)
expect(
    widgetModels.contains("public var isExplicitlySettledByServer: Bool")
        && widgetModels.contains("message.widget?.isExplicitlySettledByServer != true"),
    "3. WidgetModels 统一通过 isExplicitlySettledByServer 兼容 settled 与 status 字段"
)
expect(
    widgetCard.contains("private var isImplicitlySuperseded: Bool { false }")
        && widgetCard.contains("private var isSettled: Bool { isExplicitlySettled }"),
    "4. LunaWidgetCardView 的 isSettled 仅受显式提交/后端终结态控制，绝不受 isSuperseded 影响"
)
expect(
    macChatCanvas.contains("LunaWidgetSupersedePolicy.supersededWidgetIds(in: messages)")
        && !macChatCanvas.contains("!activeIds.contains($0.id)"),
    "5. macOS 端 MacChatCanvasView 已移除基于最新轮次把旧未提交卡片置灰的逻辑"
)
expect(
    messagesCache.contains("isExplicitlySettledByServer == true ? 1 : 0"),
    "6. 消息缓存增量对比同步感知后端 status 变化，确保卡片终结态及时刷新"
)

print("\nSummary: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
