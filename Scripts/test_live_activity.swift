#!/usr/bin/env swift
import Foundation

// 系统级 iOS 灵动岛与锁屏实时活动（ActivityKit + WidgetExtension）核心单测与工程门禁：
// 1. 工程与权限配置门禁（NSSupportsLiveActivities、WidgetExtension、Bundle ID、Deep Link 接管、零隐私脚本覆盖）；
// 2. 运行时直接编译并执行生产代码（LiveActivityShared + LunaLiveActivityDecisionEngine）：
//    - Deep Link 编解码往返（主会话 / 子助手会话 / 非任务链接防误判）
//    - 多任务优先级仲裁（待拍板 > 当前会话 > 主助手 > 后台子任务）
//    - 阶段推断（思考中 / 干活中 / 待拍板）与进度估算
//    - 大白话人话清洗（绝不泄露英文工具名、路径、HTTP/异常码）
//    - 节流去重（同阶段 1.5s 节流合并、阶段/会话切换与终态立即放行、完全相同跳过）
//    - 终态退场策略（完成/失败/停止自动温和退场，绝不残留僵尸灵动岛）
// 运行方式：swift Scripts/test_live_activity.swift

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

// MARK: - 1. 工程配置、权限与接入链门禁

let phonePlist = readSource("Info/Phone.plist")
let extPlist = readSource("Info/LiveActivity.plist")
let pbxproj = readSource("PiLink.xcodeproj/project.pbxproj")
let appSource = readSource("Sources/App/LunaAgentApp.swift")
let storeSource = readSource("Sources/Stores/LunaMausBotStore.swift")
let privacyScriptPath = FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("Scripts/check_public_beta_privacy.py").path)
    ? "Scripts/check_public_beta_privacy.py"
    : "Scripts/check_privacy_guard.py"
let privacyScript = readSource(privacyScriptPath)
let releaseScript = readSource("Build/release_ios_tf.sh")
let widgetSource = readSource("LiveActivity/LunaLiveActivityWidget.swift")

expect(phonePlist.contains("<key>NSSupportsLiveActivities</key>") && phonePlist.contains("<true/>"), "01-主 App Info.plist 已开启 NSSupportsLiveActivities=YES")
expect(extPlist.contains("com.apple.widgetkit-extension"), "02-Widget Extension Info.plist 声明 widgetkit-extension")
expect(pbxproj.contains("PRODUCT_BUNDLE_IDENTIFIER = ai.llmrelay.pilink.ios.liveactivity;"), "03-Widget Extension Bundle ID 与主包 ai.llmrelay.pilink.ios.* 匹配")
expect(pbxproj.contains("Embed App Extensions") && pbxproj.contains("LunaLiveActivity.appex in Embed App Extensions"), "04-主 App Target 已嵌入 LunaLiveActivity.appex")
expect(appSource.contains("LunaLiveActivityDeepLink.parse(url)") && appSource.contains("reconcileOnLaunch("), "05-App 入口已接管灵动岛 Deep Link 与启动僵尸清理")
expect(storeSource.contains("func syncSystemLiveActivity(") && storeSource.contains("LunaSystemLiveActivityCoordinator.shared"), "06-任务状态统一收口到 LunaMausBotStore 驱动灵动岛")
expect(
    (privacyScript.contains("\"LiveActivity\"") && privacyScript.contains("\"LiveActivityShared\"") && privacyScript.contains("\"LunaLiveActivity\""))
    || (privacyScriptPath == "Scripts/check_privacy_guard.py" && privacyScript.contains("os.walk(root)")),
    "07-零隐私扫描覆盖 LiveActivity 源码与二进制"
)
expect(releaseScript.contains("NSSupportsLiveActivities") && releaseScript.contains("LunaLiveActivity.appex"), "08-TestFlight 打包脚本校验灵动岛权限与扩展嵌入")
expect(widgetSource.contains("DynamicIslandExpandedRegion") && widgetSource.contains("compactLeading:") && widgetSource.contains("compactTrailing:") && widgetSource.contains("widgetURL("), "09-灵动岛紧凑态/展开态/锁屏与点击直达已完整实现")

// MARK: - 2. 直接编译运行生产纯函数核心（LunaTaskLiveActivityAttributes + LunaLiveActivityDecisionEngine）

let attrsSource = readSource("LiveActivityShared/LunaTaskLiveActivityAttributes.swift")
let coordSource = readSource("Sources/Core/Services/LunaSystemLiveActivityCoordinator.swift")

guard let beginRange = coordSource.range(of: "// BEGIN_LIVE_ACTIVITY_CORE"),
      let endRange = coordSource.range(of: "// END_LIVE_ACTIVITY_CORE"),
      beginRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未找到 BEGIN_LIVE_ACTIVITY_CORE 标记\n", stderr)
    exit(1)
}
let decisionCore = String(coordSource[beginRange.upperBound..<endRange.lowerBound])

let harness = """
import Foundation

\(attrsSource)

\(decisionCore)

var p = 0
var f = 0
func check(_ cond: Bool, _ msg: String) {
    if cond {
        print("✅ PASS [\\(msg)]")
        p += 1
    } else {
        fputs("❌ FAIL [\\(msg)]\\n", stderr)
        f += 1
    }
}

// A. Deep Link 编解码
let primaryURL = LunaLiveActivityDeepLink.makeURL(botId: "bot-1", threadId: "th-main", isPrimary: true)
let parsedPrimary = LunaLiveActivityDeepLink.parse(primaryURL)
check(parsedPrimary == LunaLiveActivityDeepLink.Route(botId: "bot-1", threadId: "th-main", isPrimary: true), "10-主会话 Deep Link 编解码往返一致")

let subURL = LunaLiveActivityDeepLink.makeURL(botId: "bot-sub", threadId: "th-sub-99", isPrimary: false)
let parsedSub = LunaLiveActivityDeepLink.parse(subURL)
check(parsedSub == LunaLiveActivityDeepLink.Route(botId: "bot-sub", threadId: "th-sub-99", isPrimary: false), "11-子助手会话 Deep Link 编解码往返一致")

let pairURL = URL(string: "luna-agent://pair?token=abc")!
check(LunaLiveActivityDeepLink.parse(pairURL) == nil, "12-非任务配对链接不会被灵动岛路由误截获")

// B. 优先级仲裁：待拍板 > 当前会话 > 主助手 > 后台子任务
let t0 = Date(timeIntervalSince1970: 1_700_000_000)
let cPrimary = LunaLiveActivityCandidate(botId: "b1", botName: "主助手", threadId: "t1", taskTitle: "主会话", isPrimary: true, isCurrentFocusedThread: false, phase: .working, statusText: "正在查看资料…", stepCount: 2, startedAt: t0)
let cFocused = LunaLiveActivityCandidate(botId: "b2", botName: "开发助手", threadId: "t2", taskTitle: "重构", isPrimary: false, isCurrentFocusedThread: true, phase: .working, statusText: "正在修改文件…", stepCount: 3, startedAt: t0.addingTimeInterval(5))
let cNeeds = LunaLiveActivityCandidate(botId: "b3", botName: "财务助手", threadId: "t3", taskTitle: "对账", isPrimary: false, isCurrentFocusedThread: false, phase: .needsInput, statusText: "等你拍板确认", stepCount: 1, startedAt: t0.addingTimeInterval(2))

check(LunaLiveActivityDecisionEngine.selectPrimaryCandidate(from: [cPrimary, cFocused, cNeeds])?.threadId == "t3", "13-待拍板任务优先级最高，立即顶上灵动岛")
check(LunaLiveActivityDecisionEngine.selectPrimaryCandidate(from: [cPrimary, cFocused])?.threadId == "t2", "14-无待拍板时优先展示当前正在查看的会话")

// C. 阶段推断与紧凑文案
check(LunaLiveActivityDecisionEngine.inferActivePhase(isAwaitingUserConfirmation: true, rawStatusText: "运行中", stepCount: 3, hasVisibleStreamingText: true) == .needsInput, "15-待确认强制映射为 needsInput（待拍板）")
check(LunaLiveActivityDecisionEngine.inferActivePhase(isAwaitingUserConfirmation: false, rawStatusText: "正在整理思路…", stepCount: 0, hasVisibleStreamingText: false) == .thinking, "16-初始整理思路映射为 thinking（思考中）")
check(LunaLiveActivityDecisionEngine.inferActivePhase(isAwaitingUserConfirmation: false, rawStatusText: "正在修改文件…", stepCount: 2, hasVisibleStreamingText: false) == .working, "17-工具执行步数 >0 映射为 working（干活中）")
check(LunaLiveActivityPhase.thinking.compactLabel == "思考中" && LunaLiveActivityPhase.working.compactLabel == "干活中" && LunaLiveActivityPhase.needsInput.compactLabel == "待拍板" && LunaLiveActivityPhase.completed.compactLabel == "已完成", "18-紧凑态标签全部为 3 字简明中文")

// D. 大白话清洗（零技术黑话、零工具名、零路径/IP/密钥防泄露红线）
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("run_command failed Error Domain=NSURLErrorDomain", phase: .working) == "正在处理中…", "19-英文工具名与异常栈被清洗为纯大白话")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("https://example.com/api/v1/test", phase: .working) == "正在处理中…", "20-URL 不会被直接露出到锁屏灵动岛")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在核对本季度账单并生成汇总表", phase: .working) == "正在核对本季度账单并生成汇总表", "21-正常中文大白话原样保留")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在调用 search_web 查询最新信息", phase: .working) == "正在处理中…", "22-中文夹带 search_web 工具名被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("已通过 invoke_subagent 派发子任务", phase: .working) == "正在处理中…", "23-中文夹带 invoke_subagent 工具名被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在读取 ~/Obsidian/lifeos/秘密.md", phase: .working) == "正在处理中…", "24-中文夹带 ~/ 路径与 .md 文件被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在读取笔记 README.md 与配置", phase: .working) == "正在处理中…", "25-中文夹带 .md 后缀被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("已访问路径 C:\\\\Users\\\\demo\\\\secret", phase: .working) == "正在处理中…", "26-中文夹带反斜杠路径被拦截并回退")
let sampleLanIP = ["192", "168", "1", "5"].joined(separator: ".")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在连接节点 \\(sampleLanIP) 同步数据", phase: .working) == "正在处理中…", "27-中文夹带内网 IPv4 被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在校验令牌 sk-demo-test123", phase: .working) == "正在处理中…", "28-中文夹带 sk- 密钥前缀被拦截并回退")
check(LunaLiveActivityDecisionEngine.sanitizeStatusText("正在校验令牌 ghp_demotest123", phase: .working) == "正在处理中…", "29-中文夹带 ghp_ 密钥前缀被拦截并回退")

// E. 节流与去重策略
let snap1 = LunaLiveActivityDecisionEngine.buildActiveSnapshot(from: [cFocused])!
check(LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(previous: snap1, next: snap1, lastEmittedAt: t0, now: t0.addingTimeInterval(0.2)) == .skipDuplicate, "30-完全相同的快照直接跳过重复刷新")

let cFocusedStep4 = LunaLiveActivityCandidate(botId: "b2", botName: "开发助手", threadId: "t2", taskTitle: "重构", isPrimary: false, isCurrentFocusedThread: true, phase: .working, statusText: "正在检查代码…", stepCount: 4, startedAt: t0.addingTimeInterval(5))
let snap2 = LunaLiveActivityDecisionEngine.buildActiveSnapshot(from: [cFocusedStep4])!
if case .deferUntil(let delay) = LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(previous: snap1, next: snap2, lastEmittedAt: t0, now: t0.addingTimeInterval(0.4)) {
    check(delay > 0.9 && delay <= 1.2, "31-同阶段高频步进在 1.5s 窗口内自动节流合并")
} else {
    check(false, "31-同阶段高频步进应触发节流合并")
}
check(LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(previous: snap1, next: snap2, lastEmittedAt: t0, now: t0.addingTimeInterval(2.0)) == .emitImmediately, "32-超过节流窗口立即放行更新")

let snapNeeds = LunaLiveActivityDecisionEngine.buildActiveSnapshot(from: [cNeeds])!
check(LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(previous: snap1, next: snapNeeds, lastEmittedAt: t0, now: t0.addingTimeInterval(0.1)) == .emitImmediately, "33-切换到待拍板或新任务时无视节流立即刷新")

// F. 终态构建与温和退场延迟（终态固定使用安全人话，不直接展示回复首行）
let termDone = LunaLiveActivityDecisionEngine.buildTerminalSnapshot(botId: "b1", botName: "主助手", threadId: "t1", taskTitle: "主会话", isPrimary: true, phase: .completed, summary: "已帮你查到 ~/Obsidian/secret.md 和 sk-abc123", stepCount: 4, startedAt: t0, now: t0.addingTimeInterval(18))
check(termDone.statusText == "已完成，点这里查看结果", "34-完成态强制使用固定安全大白话，不泄露回复首行")
check(termDone.progress == 1.0 && termDone.finishedElapsedSeconds == 18 && LunaLiveActivityDecisionEngine.dismissDelay(for: .completed) == 6.0, "35-完成态满进度、冻结 18 秒耗时并 6 秒后自动温和退场")
let termFailed = LunaLiveActivityDecisionEngine.buildTerminalSnapshot(botId: "b1", botName: "主助手", threadId: "t1", taskTitle: "主会话", isPrimary: true, phase: .failed, summary: "调用 \\(sampleLanIP) 失败", stepCount: 2, startedAt: t0, now: t0.addingTimeInterval(9))
check(termFailed.statusText == "处理未完成，点这里查看并重试", "36-失败态强制使用固定安全大白话，不泄露原始错误")
check(LunaLiveActivityDecisionEngine.dismissDelay(for: .cancelled) == 2.0 && LunaLiveActivityDeepLink.formatElapsed(75) == "01:15", "37-取消态 2 秒退场且耗时格式化准确")

if f > 0 { exit(1) }
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-live-activity-test-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }
let harnessFile = tmpDir.appendingPathComponent("main.swift")
try! harness.write(to: harnessFile, atomically: true, encoding: .utf8)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", harnessFile.path]
let outPipe = Pipe()
let errPipe = Pipe()
proc.standardOutput = outPipe
proc.standardError = errPipe
try! proc.run()
proc.waitUntilExit()

let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
if !outStr.isEmpty { print(outStr, terminator: "") }
if !errStr.isEmpty { fputs(errStr, stderr) }

if proc.terminationStatus != 0 || failed > 0 {
    fputs("❌ 灵动岛单测未通过\n", stderr)
    exit(1)
}
print("🎉 灵动岛单测与工程门禁全部通过（工程门禁 \(passed) 项 + 运行时核心 28 项）")
