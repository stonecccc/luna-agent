#!/usr/bin/env swift
import Foundation

// 回归单测：三端机器人编辑页「删除机器人」与隐藏内置助手（sidebar.showHelper -> sidebarHidden）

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

// 与 Sources/Domain/BotModels.swift 中 LunaMausBot + LunaBotRemovalPolicy 同构验证
struct TestMausBot: Codable, Equatable {
    var id: String
    var name: String
    var chiefOfStaff: Bool?
    var isDefaultBot: Bool?
    var sidebarHidden: Bool?
    var hidden: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, chiefOfStaff, defaultBot, sidebarHidden, hidden
    }

    init(
        id: String,
        name: String,
        chiefOfStaff: Bool? = nil,
        isDefaultBot: Bool? = nil,
        sidebarHidden: Bool? = nil,
        hidden: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.chiefOfStaff = chiefOfStaff
        self.isDefaultBot = isDefaultBot
        self.sidebarHidden = sidebarHidden
        self.hidden = hidden
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        chiefOfStaff = try c.decodeIfPresent(Bool.self, forKey: .chiefOfStaff)
        if let boolFlag = try? c.decodeIfPresent(Bool.self, forKey: .defaultBot) {
            isDefaultBot = boolFlag
        } else if c.contains(.defaultBot), (try? c.decodeNil(forKey: .defaultBot)) == false {
            isDefaultBot = true
        } else {
            isDefaultBot = nil
        }
        sidebarHidden = try c.decodeIfPresent(Bool.self, forKey: .sidebarHidden)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(chiefOfStaff, forKey: .chiefOfStaff)
        try c.encodeIfPresent(isDefaultBot, forKey: .defaultBot)
        try c.encodeIfPresent(sidebarHidden, forKey: .sidebarHidden)
        try c.encodeIfPresent(hidden, forKey: .hidden)
    }

    var isBuiltInHelperBot: Bool {
        if let isDefaultBot { return isDefaultBot }
        return chiefOfStaff != true
            && name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("mausbot") == .orderedSame
    }

    var isHiddenFromLists: Bool {
        sidebarHidden == true || hidden == true
    }
}

enum TestBotRemovalAction: Equatable {
    case protectedPrimary(reason: String)
    case hideBuiltInHelper(reason: String, isAlreadyHidden: Bool)
    case deleteCustomBot(confirmTitle: String, confirmMessage: String)
}

enum TestBotRemovalPolicy {
    static func visibleBots(from bots: [TestMausBot]) -> [TestMausBot] {
        bots.filter { !$0.isHiddenFromLists }
    }

    static func action(for bot: TestMausBot, isPrimaryBot: Bool) -> TestBotRemovalAction {
        let displayName = bot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = displayName.isEmpty ? "该机器人" : displayName
        if isPrimaryBot || bot.chiefOfStaff == true {
            return .protectedPrimary(
                reason: "「\(safeName)」是当前主助手（总管），为防止误删导致主入口不可用，不支持直接删除。"
            )
        }
        if bot.isBuiltInHelperBot {
            return .hideBuiltInHelper(
                reason: "「\(safeName)」是系统内置助手，不支持彻底删除；你可以将它从列表隐藏，隐藏后仍可在后台正常工作。",
                isAlreadyHidden: bot.sidebarHidden == true
            )
        }
        return .deleteCustomBot(
            confirmTitle: "确认删除「\(safeName)」吗？",
            confirmMessage: "删除后将无法恢复，该机器人的配置与对话入口也会一并移除。"
        )
    }
}

print("1) 验证 defaultBot / sidebarHidden / hidden 解码与老缓存兼容")
do {
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()

    let builtInObjJSON = #"{"id":"helper-1","name":"MausBot","defaultBot":{},"sidebarHidden":true}"#.data(using: .utf8)!
    let helperObj = try decoder.decode(TestMausBot.self, from: builtInObjJSON)
    check(helperObj.isDefaultBot == true, "defaultBot: {} 正确识别为内置助手")
    check(helperObj.isBuiltInHelperBot == true, "isBuiltInHelperBot == true")
    check(helperObj.sidebarHidden == true, "sidebarHidden == true 正确解析")
    check(helperObj.isHiddenFromLists == true, "sidebarHidden == true 默认从列表隐藏")

    let builtInPersonJSON = #"{"id":"helper-2","name":"Starter","defaultBot":{"person":"owner@example.com"},"sidebarHidden":false}"#.data(using: .utf8)!
    let helperPerson = try decoder.decode(TestMausBot.self, from: builtInPersonJSON)
    check(helperPerson.isDefaultBot == true, "defaultBot: {person:...} 正确识别为内置助手")
    check(helperPerson.isHiddenFromLists == false, "sidebarHidden == false 时可见")

    let roundTrip = try decoder.decode(TestMausBot.self, from: encoder.encode(helperObj))
    check(roundTrip == helperObj, "本地缓存编解码往返保留 defaultBot 与 sidebarHidden")

    let legacyCacheJSON = #"{"id":"bot-old","name":"研发助手"}"#.data(using: .utf8)!
    let legacyBot = try decoder.decode(TestMausBot.self, from: legacyCacheJSON)
    check(legacyBot.isDefaultBot == nil && legacyBot.sidebarHidden == nil, "老版本本地缓存 JSON 无新字段时无损解码")
    check(legacyBot.isBuiltInHelperBot == false && legacyBot.isHiddenFromLists == false, "普通老缓存机器人默认可见且可删")

    let fallbackMausJSON = #"{"id":"bot-maus","name":"MausBot"}"#.data(using: .utf8)!
    let fallbackMaus = try decoder.decode(TestMausBot.self, from: fallbackMausJSON)
    check(fallbackMaus.isBuiltInHelperBot == true, "未返回 defaultBot 字段时按名称兜底识别系统内置 MausBot")
} catch {
    failed += 1
    print("  [FAIL] JSON 解码异常: \(error)")
}

print("2) 验证列表过滤与删除/隐藏策略判定")
let chief = TestMausBot(id: "chief-1", name: "主总管", chiefOfStaff: true)
let helperHidden = TestMausBot(id: "helper-1", name: "MausBot", isDefaultBot: true, sidebarHidden: true)
let helperVisible = TestMausBot(id: "helper-2", name: "MausBot", isDefaultBot: true, sidebarHidden: false)
let archivedBot = TestMausBot(id: "arch-1", name: "已归档助手", hidden: true)
let customBot = TestMausBot(id: "custom-1", name: "测试专员")

let visible = TestBotRemovalPolicy.visibleBots(from: [chief, helperHidden, helperVisible, archivedBot, customBot])
check(visible.map(\.id) == ["chief-1", "helper-2", "custom-1"], "visibleBots 过滤 sidebarHidden 与 hidden 机器人")

if case .protectedPrimary(let reason) = TestBotRemovalPolicy.action(for: chief, isPrimaryBot: true) {
    check(reason.contains("主助手") && !reason.contains("chiefOfStaff"), "主助手受保护且提示语无技术黑话")
} else {
    check(false, "主助手应返回 protectedPrimary")
}

if case .hideBuiltInHelper(let reason, let alreadyHidden) = TestBotRemovalPolicy.action(for: helperVisible, isPrimaryBot: false) {
    check(!alreadyHidden && reason.contains("系统内置助手") && reason.contains("从列表隐藏"), "未隐藏内置助手返回「从列表隐藏」策略")
} else {
    check(false, "内置助手应返回 hideBuiltInHelper")
}

if case .hideBuiltInHelper(_, let alreadyHidden) = TestBotRemovalPolicy.action(for: helperHidden, isPrimaryBot: false) {
    check(alreadyHidden == true, "已隐藏内置助手标记 isAlreadyHidden == true")
} else {
    check(false, "已隐藏内置助手应返回 hideBuiltInHelper(isAlreadyHidden: true)")
}

if case .deleteCustomBot(let title, let msg) = TestBotRemovalPolicy.action(for: customBot, isPrimaryBot: false) {
    check(title == "确认删除「测试专员」吗？", "普通机器人二次确认标题包含机器人名称")
    check(msg.contains("无法恢复"), "普通机器人二次确认正文包含不可恢复提醒")
} else {
    check(false, "普通机器人应返回 deleteCustomBot")
}

print("3) 验证源码接入完整性（三端编辑页与列表过滤）")
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func readSource(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}

let providerViews = readSource("Sources/Features/Settings/MausProviderViews.swift")
check(providerViews.contains("删除机器人"), "编辑弹窗包含「删除机器人」按钮")
check(providerViews.contains("从列表隐藏"), "编辑弹窗包含内置助手「从列表隐藏」按钮")
check(providerViews.contains("主助手受保护"), "编辑弹窗包含主助手防误删保护")
check(providerViews.contains(".alert(deleteConfirmTitle, isPresented: $showDeleteConfirm)"), "编辑弹窗包含原生二次确认弹窗")
check(providerViews.contains("maus.deleteBot(botId: bot.id)"), "编辑弹窗接入 deleteBot 后端接口")
check(providerViews.contains("maus.hideBuiltInBotFromSidebar(botId: bot.id)"), "编辑弹窗接入 hideBuiltInBotFromSidebar 后端接口")

let storeProviders = readSource("Sources/Stores/LunaMausBotStore_Providers.swift")
check(storeProviders.contains("method: \"DELETE\""), "Store 实现 DELETE /api/bots/:id 调用")
check(storeProviders.contains("\"sidebarHidden\": true"), "Store 实现 PATCH sidebarHidden: true 隐藏调用")

for file in [
    "Sources/MacUI/Shell/MacSidebarView.swift",
    "Sources/MacUI/Shell/MacRootWindowView.swift",
    "Sources/App/LunaAgentApp.swift",
    "Sources/Features/Inbox/LunaInboxView.swift",
    "Sources/Features/Settings/MausProviderViews.swift",
    "Sources/Features/Workbench/WorkbenchLedgerViews.swift",
    "Sources/Features/Settings/LunaMacSettingsWindow.swift",
    "Sources/Features/Settings/LunaMeshNodesManagementView.swift",
] {
    let content = readSource(file)
    check(content.contains("visibleBots"), "\(file) 已接入 visibleBots 过滤")
}

print("\n测试结果：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
