#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Services/LunaHandoffService.swift 的核心逻辑，
// 验证 iOS/macOS Info.plist 声明一致、NSUserActivity 编解码与恢复路由、零隐私与防密钥注入护栏。
// 运行方式：swift Scripts/test_handoff_activity.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Core/Services/LunaHandoffService.swift")
let phonePlistURL = rootURL.appendingPathComponent("Info/Phone.plist")
let macPlistURL = rootURL.appendingPathComponent("Info/Mac.plist")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_LUNA_HANDOFF_CORE"
let endMarker = "// END_LUNA_HANDOFF_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation

\(coreCode)

var passed = 0
var failed = 0

func expect(_ cond: @autoclosure () -> Bool, _ msg: String, file: StaticString = #file, line: UInt = #line) {
    if cond() {
        passed += 1
    } else {
        failed += 1
        fputs("❌ FAIL [\\(line)]: \\(msg)\\n", stderr)
    }
}

func loadPlistActivityTypes(path: String) -> [String] {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
          let types = obj["NSUserActivityTypes"] as? [String] else {
        return []
    }
    return types
}

// 1. 验证 iOS / macOS 双端 Info.plist 统一声明 NSUserActivityTypes
let phoneTypes = loadPlistActivityTypes(path: "\(phonePlistURL.path)")
let macTypes = loadPlistActivityTypes(path: "\(macPlistURL.path)")
expect(phoneTypes == LunaHandoffActivityType.allTypes, "Phone.plist NSUserActivityTypes 必须与常量一致，实际: \\(phoneTypes)")
expect(macTypes == LunaHandoffActivityType.allTypes, "Mac.plist NSUserActivityTypes 必须与常量一致，实际: \\(macTypes)")
expect(LunaHandoffActivityType.allTypes.allSatisfy { $0.hasPrefix("ai.llmrelay.pilink.activity.") }, "所有活动类型必须使用通用前缀 ai.llmrelay.pilink.activity.*")

// 2. 主会话 chat 编解码与恢复路由
if let chatPayload = LunaHandoffPayload.chat(botId: "bot-main-01", threadId: "thr_2026_abc", isPrimary: true) {
    let activity = LunaHandoffCodec.makeActivity(for: chatPayload)
    expect(activity.activityType == LunaHandoffActivityType.chat, "主会话 activityType 应为 chat")
    expect(activity.isEligibleForHandoff == true, "必须开启 isEligibleForHandoff")
    expect(activity.isEligibleForSearch == false, "必须关闭 isEligibleForSearch 防止隐私索引")
    expect(activity.isEligibleForPublicIndexing == false, "必须关闭 isEligibleForPublicIndexing")
    expect(activity.title == "Luna Agent · 对话", "主会话标题应为通用非敏感标题")
    expect(activity.requiredUserInfoKeys?.isSubset(of: LunaHandoffCodec.UserInfoKey.allowedKeys) == true, "requiredUserInfoKeys 必须在白名单内")

    let decoded = LunaHandoffCodec.decode(activity)
    expect(decoded == chatPayload, "主会话 NSUserActivity 往返编解码应完全一致")
    if let decoded {
        expect(LunaHandoffCodec.resolveRoute(for: decoded) == .openPrimaryChat(threadId: "thr_2026_abc"), "主会话应恢复到 openPrimaryChat")
    }
} else {
    expect(false, "主会话 payload 不应为 nil")
}

// 3. 非主 Bot 对话 chat 编解码与路由决策
if let subChat = LunaHandoffPayload.chat(botId: "bot-dev-02", threadId: "thr_sub_99", isPrimary: false) {
    let activity = LunaHandoffCodec.makeActivity(for: subChat)
    let decoded = LunaHandoffCodec.decode(activity)
    expect(decoded == subChat, "子 Bot 会话往返编解码应一致")
    if let decoded {
        expect(LunaHandoffCodec.resolveRoute(for: decoded) == .openTask(botId: "bot-dev-02", threadId: "thr_sub_99", itemId: nil), "子 Bot 会话应路由到 openTask")
    }
} else {
    expect(false, "子 Bot 会话 payload 不应为 nil")
}

// 4. 任务详情 task 编解码与恢复路由
if let taskPayload = LunaHandoffPayload.task(botId: "bot-ios-03", threadId: "thr_task_77", itemId: "card:task-77") {
    let activity = LunaHandoffCodec.makeActivity(for: taskPayload)
    expect(activity.activityType == LunaHandoffActivityType.task, "任务详情 activityType 应为 task")
    expect(activity.title == "Luna Agent · 任务详情", "任务详情标题应为通用非敏感标题")
    let decoded = LunaHandoffCodec.decode(activity)
    expect(decoded == taskPayload, "任务详情往返编解码应一致")
    if let decoded {
        expect(LunaHandoffCodec.resolveRoute(for: decoded) == .openTask(botId: "bot-ios-03", threadId: "thr_task_77", itemId: "card:task-77"), "任务详情应路由到 openTask 并保留 itemId")
    }
} else {
    expect(false, "任务详情 payload 不应为 nil")
}

// 5. 顶层 Tab 接力编解码与路由
for (tabName, expectedTitle) in [("results", "Luna Agent · 工作台"), ("board", "Luna Agent · 看板"), ("inbox", "Luna Agent · 智能助理")] {
    if let tabPayload = LunaHandoffPayload.tab(tabName) {
        let activity = LunaHandoffCodec.makeActivity(for: tabPayload)
        expect(activity.title == expectedTitle, "Tab \\(tabName) 标题应匹配")
        let decoded = LunaHandoffCodec.decode(activity)
        expect(decoded == tabPayload, "Tab \\(tabName) 往返编解码应一致")
        if let decoded {
            expect(LunaHandoffCodec.resolveRoute(for: decoded) == .switchTab(rawValue: tabName), "Tab \\(tabName) 应路由到 switchTab")
        }
    } else {
        expect(false, "合法 Tab \\(tabName) 不应为 nil")
    }
}
expect(LunaHandoffPayload.tab("unknown_tab") == nil, "非法 Tab 必须被拒绝")

// 6. 敏感信息与密钥注入防御护栏（测试样本以运行时拼接构造，避免源码触发静态扫描误报）
let secretSamples = [
    ["sk", "proj", "dummy0001"].joined(separator: "-"),
    ["sk", "prefix", "dummy0002"].joined(separator: "_"),
    ["Bearer", "eyJhbGciOiJIUzI1NiJ9.dummy"].joined(separator: " "),
    ["ghp", "dummyTokenSample"].joined(separator: "_"),
    "https://example.com/private?token=abc",
    "my_password_value",
    "contains spaces and text",
    "line1\\nline2",
    String(repeating: "a", count: 129)
]
for sample in secretSamples {
    expect(LunaHandoffCodec.sanitizeIdentifier(sample) == nil, "敏感或非法字符串必须被过滤: \\(sample.prefix(24))")
}

// 合法 ID 含 task-/desk-/ask- 子串绝不可被 sk- 规则误杀
for safeId in ["card:task-77", "desk-01", "ask-main-thread"] {
    expect(LunaHandoffCodec.sanitizeIdentifier(safeId) == safeId, "合法标识符不应被误杀: \\(safeId)")
}

let poisonedTask = LunaHandoffPayload.task(botId: "sk-123456", threadId: "https://evil.test", itemId: "Bearer secret")
expect(poisonedTask == nil, "全部字段均为敏感/非法值时必须拒绝构造任务 payload")

// 7. 畸形或伪造 NSUserActivity 解码防御
expect(LunaHandoffCodec.decode(activityType: "com.unknown.activity", userInfo: ["v": 1, "kind": "tab", "tab": "board"]) == nil, "未知 activityType 必须拒绝")
expect(LunaHandoffCodec.decode(activityType: LunaHandoffActivityType.tab, userInfo: ["v": 99, "kind": "tab", "tab": "board"]) == nil, "不支持的 schemaVersion 必须拒绝")
expect(LunaHandoffCodec.decode(activityType: LunaHandoffActivityType.chat, userInfo: ["v": 1, "kind": "task", "botId": "b1"]) == nil, "activityType 与 kind 不匹配必须拒绝")
expect(LunaHandoffCodec.decode(activityType: LunaHandoffActivityType.task, userInfo: ["v": 1, "kind": "task"]) == nil, "缺少任何有效标识的 task 必须拒绝")

// 8. 外部多传的敏感键不会污染解码结果
let noisyUserInfo: [AnyHashable: Any] = [
    "v": 1,
    "kind": "chat",
    "tab": "inbox",
    "botId": "bot-01",
    "threadId": "thr-01",
    "isPrimary": true,
    "apiKey": "sk-should-not-leak",
    "messageBody": "私密聊天正文"
]
if let cleaned = LunaHandoffCodec.decode(activityType: LunaHandoffActivityType.chat, userInfo: noisyUserInfo) {
    let reencoded = LunaHandoffCodec.encodeUserInfo(cleaned)
    expect(reencoded["apiKey"] == nil && reencoded["messageBody"] == nil, "重编码后的 userInfo 绝不能保留未授权敏感键")
    expect(Set(reencoded.keys).isSubset(of: LunaHandoffCodec.UserInfoKey.allowedKeys), "重编码键集必须严格落在白名单内")
} else {
    expect(false, "含合法核心标识的噪声 userInfo 应正常恢复并剥离未知键")
}

print("Handoff 单测完成: passed=\\(passed), failed=\\(failed)")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = FileManager.default.temporaryDirectory
let tmpFile = tmpDir.appendingPathComponent("test_handoff_activity_\\(UUID().uuidString).swift")
try harnessCode.write(to: tmpFile, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmpFile) }

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", tmpFile.path]
try proc.run()
proc.waitUntilExit()
exit(proc.terminationStatus)
