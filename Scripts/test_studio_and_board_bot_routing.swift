import Foundation

// 独立回归测试：四合一工坊统一路由匹配器 + 看板新建任务默认落给主助手（零个人隐私硬编码）
// 运行方式：swift Scripts/test_studio_and_board_bot_routing.swift

struct FakeBot {
    let id: String
    let name: String
    let title: String?
    let description: String?
    let chiefOfStaff: Bool
}

var passCount = 0
var failCount = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passCount += 1
        print("  ✅ \(message)")
    } else {
        failCount += 1
        print("  ❌ FAIL: \(message)")
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func readSource(_ relativePath: String) -> String {
    let url = root.appendingPathComponent(relativePath)
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

let webStudioSrc = readSource("Sources/Features/Board/Studio/LunaWebStudioView.swift")
let boardViewSrc = readSource("Sources/Features/Board/LunaBoardView.swift")
let macBoardSrc = readSource("Sources/MacUI/Board/MacBoardWorkspaceView.swift")
let boardSheetsSrc = readSource("Sources/Features/Board/MausBoardSheets.swift")
let boardCardsSrc = readSource("Sources/Features/Board/LunaBoardCardsAndHosts.swift")
let videoSheetSrc = readSource("Sources/MacUI/Board/MacCreateVideoProjectSheet.swift")

print("== 1. 源码结构门禁（静态路由封堵核验） ==")
expect(webStudioSrc.contains("public enum LunaStudioKind"), "已定义统一工坊枚举 LunaStudioKind")
expect(webStudioSrc.contains("public enum LunaStudioBotMatcher"), "已抽离统一工坊匹配器 LunaStudioBotMatcher")
expect(webStudioSrc.contains("LunaAppleAppStudioBotMatcher"), "保留 LunaAppleAppStudioBotMatcher 兼容别名")
expect(webStudioSrc.contains("LunaStudioBotMatcher.bestBot(for: .web"), "网页工坊已接入 LunaStudioBotMatcher(.web)")
expect(webStudioSrc.contains("LunaStudioBotMatcher.bestBot(for: .appleApp"), "苹果 App 工坊已接入 LunaStudioBotMatcher(.appleApp)")
expect(webStudioSrc.contains("selectedWebBotId") || webStudioSrc.contains("webSelectedBotId"), "网页工坊支持手动切换执行助手状态")
expect(webStudioSrc.contains("切换负责修改网页的执行助手") || webStudioSrc.contains("执行助手："), "网页工坊顶栏已补齐一键切换执行助手入口")
expect(boardCardsSrc.contains("LunaStudioBotMatcher.bestBot(for: .video"), "视频工坊宿主已接入 LunaStudioBotMatcher(.video)")
expect(videoSheetSrc.contains("LunaStudioBotMatcher.bestBot(for: .video"), "Mac 新建视频弹窗已接入 LunaStudioBotMatcher(.video)")

expect(!boardViewSrc.contains("maus.subBots.first"), "iOS/通用看板新建任务不再默认取 subBots.first")
expect(boardViewSrc.contains("defaultBoardTaskBotId") || boardViewSrc.contains("maus.primaryBot"), "iOS/通用看板新建任务默认优先主助手 primaryBot")
expect(!macBoardSrc.contains("maus.subBots.first"), "Mac 看板新建任务不再默认取 subBots.first")
expect(macBoardSrc.contains("defaultBoardTaskBotId") || macBoardSrc.contains("maus.primaryBot"), "Mac 看板新建任务默认优先主助手 primaryBot")
expect(boardSheetsSrc.contains("maus.primaryBot?.id ?? maus.bots.first?.id"), "看板建卡弹窗 onAppear 默认优先 primaryBot 而非 bots.first")

print("== 2. 编译并实测 LunaStudioBotMatcher 真实打分与防错派逻辑 ==")
// 提取源码中的 LunaStudioKind 与 LunaStudioBotMatcher 逻辑，通过子进程 swiftc 实跑真实实现
let matcherStartMarker = "// MARK: - 四合一工坊统一精准路由匹配器"
let matcherEndMarker = "// MARK: - 苹果 App 工坊（"

if let startRange = webStudioSrc.range(of: matcherStartMarker),
   let endRange = webStudioSrc.range(of: matcherEndMarker),
   startRange.lowerBound < endRange.lowerBound {
    let matcherCode = String(webStudioSrc[startRange.lowerBound..<endRange.lowerBound])
    let harness = """
    import Foundation

    public struct LunaMausBot: Identifiable {
        public let id: String
        public let name: String
        public let title: String?
        public let description: String?
        public let chiefOfStaff: Bool?
    }

    \(matcherCode)

    func check(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("RUNTIME_FAIL: \\(msg)\\n", stderr)
            exit(1)
        }
        print("  ✅ [runtime] \\(msg)")
    }

    let chief = LunaMausBot(id: "chief-1", name: "主总管", title: "参谋长与总管", description: "日常问答与多专员任务拆解", chiefOfStaff: true)
    let reviewer = LunaMausBot(id: "rev-1", name: "代码审查官", title: "独立代码与安全审查", description: "发版前把关与只读审查", chiefOfStaff: false)
    let appleDev = LunaMausBot(id: "apple-1", name: "苹果开发助手", title: "iOS / macOS 开发", description: "负责 iOS / macOS 原生 App 开发、Xcode 编译与 TestFlight 分发", chiefOfStaff: false)
    let webDev = LunaMausBot(id: "web-1", name: "系统与程序开发", title: "全栈网站与个人小工具", description: "负责网站与 Web 前端、后端接口与业务脚本；不做 iOS/macOS 原生 App", chiefOfStaff: false)
    let health = LunaMausBot(id: "health-1", name: "健康管理助手", title: "苹果健康 · 每日打分", description: "仅限个人健康与体检分析，不负责苹果 App 开发", chiefOfStaff: false)
    let research = LunaMausBot(id: "res-1", name: "内容与调研助手", title: "小红书 · 知识整理 · 全网调研", description: "全网与 GitHub 调研、小红书与图文知识整理；一切视频分镜与出片归视频制作助手", chiefOfStaff: false)
    let video = LunaMausBot(id: "vid-1", name: "视频制作助手", title: "AI大片 · 剪辑配音", description: "所有视频端到端出片、剪辑、Remotion 动画视频", chiefOfStaff: false)

    // 故意把干扰项（审查官、苹果开发、健康、调研）排在最前面，验证彻底脱离列表顺序依赖
    let adversarialBots = [reviewer, health, appleDev, research, webDev, video, chief]

    // 1. 网页工坊：苹果开发排在前面也绝不误选，且“不做 iOS/macOS”否定句不误杀系统与程序开发
    let pickedWeb = LunaStudioBotMatcher.bestBot(for: .web, from: adversarialBots, primaryBot: chief)
    check(pickedWeb?.id == "web-1", "网页工坊精准命中系统与程序开发（苹果开发排在前面且 web 简介含否定句）")
    check(LunaStudioBotMatcher.score(for: .web, name: appleDev.name, title: appleDev.title, description: appleDev.description) < 0, "网页工坊对苹果开发助手反向排除得分 < 0")

    // 2. 苹果 App 工坊：健康管理助手排在前面也绝不误选
    let pickedApple = LunaStudioBotMatcher.bestBot(for: .appleApp, from: adversarialBots, primaryBot: chief)
    check(pickedApple?.id == "apple-1", "苹果 App 工坊精准命中苹果开发助手（健康助手排前面不劫持）")
    check(LunaStudioBotMatcher.score(for: .appleApp, name: health.name, title: health.title, description: health.description) < 0, "苹果 App 工坊对健康管理助手反向排除得分 < 0")
    let compatApple = LunaAppleAppStudioBotMatcher.bestBot(from: adversarialBots, primaryBot: chief)
    check(compatApple?.id == "apple-1", "LunaAppleAppStudioBotMatcher 兼容入口结果一致")

    // 3. 视频工坊：含「一切视频分镜与出片归视频制作助手」的调研助手排在前面绝不劫持
    let pickedVideo = LunaStudioBotMatcher.bestBot(for: .video, from: adversarialBots, primaryBot: chief)
    check(pickedVideo?.id == "vid-1", "视频工坊精准命中视频制作助手（调研助手排前面不劫持）")
    check(LunaStudioBotMatcher.score(for: .video, name: research.name, title: research.title, description: research.description) < 0, "视频工坊对内容与调研助手反向排除得分 < 0")

    // 4. 白板与任务：固定落主总管
    let pickedBoard = LunaStudioBotMatcher.bestBot(for: .whiteboard, from: adversarialBots, primaryBot: chief)
    check(pickedBoard?.id == "chief-1", "白板与任务固定落主总管")

    // 5. 无任何专业匹配时兜底主总管
    let onlyGeneric = [reviewer, health, chief]
    let fallbackWeb = LunaStudioBotMatcher.bestBot(for: .web, from: onlyGeneric, primaryBot: chief)
    check(fallbackWeb?.id == "chief-1", "网页工坊无匹配专员时兜底回退主总管")

    // 6. 看板新建任务默认执行人：未手选时优先主总管，而非排首位的审查官；已手选则尊重手选
    let defaultId = LunaStudioBotMatcher.defaultBoardTaskBotId(selectedBotId: "", primaryBot: chief, bots: adversarialBots)
    check(defaultId == "chief-1", "看板新建任务未手选时默认落给主总管（绝不取排首位的审查官）")
    let manualId = LunaStudioBotMatcher.defaultBoardTaskBotId(selectedBotId: "web-1", primaryBot: chief, bots: adversarialBots)
    check(manualId == "web-1", "看板新建任务已手选筛选机器人时保留该选择")
    let inferredChiefId = LunaStudioBotMatcher.defaultBoardTaskBotId(selectedBotId: "", primaryBot: nil, bots: adversarialBots)
    check(inferredChiefId == "chief-1", "primaryBot 为 nil 时仍自动识别 chiefOfStaff == true 的主总管")
    """

    let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("test_luna_studio_matcher_runtime.swift")
    try? harness.write(to: tmpFile, atomically: true, encoding: .utf8)
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
    proc.arguments = [tmpFile.path]
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    try? proc.run()
    proc.waitUntilExit()
    let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    if !outStr.isEmpty { print(outStr, terminator: "") }
    if !errStr.isEmpty { print(errStr, terminator: "") }
    expect(proc.terminationStatus == 0, "LunaStudioBotMatcher 运行时 10 项打分与路由断言全部通过")
    try? FileManager.default.removeItem(at: tmpFile)
} else {
    expect(false, "源码尚未包含统一标记「\(matcherStartMarker)」与「\(matcherEndMarker)」")
}

print("\n测试汇总：通过 \(passCount) 项，失败 \(failCount) 项")
exit(failCount == 0 ? 0 : 1)
