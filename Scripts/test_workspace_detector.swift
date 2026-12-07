#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行真实生产代码 ChatWorkspaceModeFramework.swift 中的 LunaWorkspaceIntentEngine
// 运行方式：swift Scripts/test_workspace_detector.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let frameworkURL = rootURL.appendingPathComponent("Sources/Features/Chat/ChatWorkspaceModeFramework.swift")

guard let source = try? String(contentsOf: frameworkURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(frameworkURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_WORKSPACE_DETECTOR_CORE"
let endMarker = "// END_WORKSPACE_DETECTOR_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation

enum LunaChatWorkspaceMode: String, CaseIterable, Equatable {
    case standard = "standard"
    case videoStudio = "video_studio"
    case businessFinance = "business_finance"
    case meetingMinutes = "meeting_minutes"
    case opsConsole = "ops_console"
    case releaseDesk = "release_desk"
}

\(coreCode)

typealias Msg = LunaWorkspaceIntentEngine.MessageInput
typealias Att = LunaWorkspaceIntentEngine.AttachmentInput

var passed = 0
var failed = 0

func assertMode(
    _ name: String,
    title: String? = "主会话",
    currentMode: LunaChatWorkspaceMode = .standard,
    messages: [Msg],
    expected: LunaChatWorkspaceMode
) {
    let actual = LunaWorkspaceIntentEngine.detectMode(
        threadTitle: title,
        messages: messages,
        currentMode: currentMode
    )
    if actual != expected {
        fputs("❌ FAIL [\\(name)]: expected=\\(expected.rawValue), actual=\\(actual.rawValue)\\n", stderr)
        failed += 1
    } else {
        print("✅ PASS [\\(name)]: \\(actual.rawValue)")
        passed += 1
    }
}

// 1. 吐槽误跳纪要台 → 绝不触发纪要台
assertMode(
    "01-吐槽误跳纪要台不触发",
    title: "优化工作台跳转逻辑",
    messages: [
        Msg(isUser: true, text: "现在我在用的时候，又无故跳到了纪要台上。去优化一下这几个工作台的跳转逻辑。参考一下我的工作内容", files: [])
    ],
    expected: .standard
)

// 2. 修 Bug / 交互卡片 / 看板 / 清理日志 / 运维收口 → 保持标准聊天
assertMode(
    "02-修Bug与运维收口元讨论保持标准聊天",
    title: "工作主会话",
    messages: [
        Msg(isUser: true, text: "按钮太大了改小一点，看板假待办也修一下，顺便清理日志做一下运维收口", files: [])
    ],
    expected: .standard
)

// 3. 助手长汇报顺口提到纪要台/订单/TestFlight → 绝不把界面拉偏
assertMode(
    "03-助手汇总汇报顺口提及多工作台词不误跳",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "今天各项任务进度怎么样？", files: []),
        Msg(isUser: false, text: "已办成：1）修复了纪要台误跳并加上单测；2）核对了电商客户订单和商品采购价；3）清理了服务器容器日志；4）已打包上传 TestFlight。", files: [])
    ],
    expected: .standard
)

// 4. 顺口提到会议纪要/待会开会（无转写整理意图） → 不误跳纪要台
assertMode(
    "04-顺口提到会议纪要不误跳",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "昨天那个会议纪要发群里了吗？我待会有个会，先不聊了", files: [])
    ],
    expected: .standard
)

// 5. 明确否定句屏蔽纪要台
assertMode(
    "05-否定语境屏蔽纪要台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "这不是会议录音，别进纪要台，帮我普通聊聊就行", files: [Att(name: "voice_clip.m4a", mimeType: "audio/mp4", isVideo: false)])
    ],
    expected: .standard
)

// 6. 视频剧本 + 30秒半自动停顿点 + 配音试演音频 → 稳稳进视频工坊，绝不跳纪要台
assertMode(
    "06-视频剧本与配音试演音频进视频工坊",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我做个视频剧本和分镜脚本，按30秒半自动节奏留好停顿点，先出情绪配音试演", files: []),
        Msg(isUser: false, text: "这是第 1 场配音试听", files: [Att(name: "dub_scene1.mp3", mimeType: "audio/mpeg", isVideo: false)])
    ],
    expected: .videoStudio
)

// 7. Flow 生成短片 + 普通文件名试听音频 → 稳稳进视频工坊
assertMode(
    "07-Flow生成短片加普通文件名试听音频",
    title: "视频方案讨论",
    messages: [
        Msg(isUser: true, text: "我们用 Google Flow 生成一段短片，先定妆锁脸再试听角色音色", files: []),
        Msg(isUser: false, text: "已生成试听版", files: [Att(name: "sample.wav", mimeType: "audio/wav", isVideo: false)])
    ],
    expected: .videoStudio
)

// 8. 视频方案偶发提到“录音棚” → 不误触纪要台
assertMode(
    "08-视频方案提及录音棚不误触纪要台",
    title: nil,
    messages: [
        Msg(isUser: true, text: "这个视频生成方案需要像录音棚质感的情绪配音和画面提示词", files: [])
    ],
    expected: .videoStudio
)

// 9. 明确上传会议录音要求转写与整理会议纪要 → 正确触发纪要台
assertMode(
    "09-明确会议录音转写整理触发纪要台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "这是刚开的早会录音，帮我转写音频并整理会议纪要和待办", files: [Att(name: "会议录音_20261206.m4a", mimeType: "audio/mp4", isVideo: false)])
    ],
    expected: .meetingMinutes
)

// 10. 纯文本明确要求妙记整理 + 提取会议决策与待办 → 正确触发纪要台
assertMode(
    "10-纯文本妙记整理与提取会议决策触发纪要台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我做一下今天的妙记整理，把会议决策与待办提炼出来", files: [])
    ],
    expected: .meetingMinutes
)

// 11. 查电商订单 / 客户订单 / 商品采购价销售价 → 正确触发查数舱
assertMode(
    "11-查电商客户订单与商品采购销售价触发查数舱",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我查订单，看看某客户最近订单，顺便查一下这款商品的采购价和销售价", files: [])
    ],
    expected: .businessFinance
)

// 12. 财务对账与认款流水 → 正确触发查数舱
assertMode(
    "12-财务对账与认款流水触发查数舱",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我做一下本月财务对账，核对认款流水和应收款", files: [])
    ],
    expected: .businessFinance
)

// 13. 苹果健康打分 / 睡眠心率运动趋势 → 保持标准聊天，不误跳其他工作台
assertMode(
    "13-苹果健康打分与睡眠心率趋势不误跳其他台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我看看今天苹果健康打分，昨晚睡眠质量和心率趋势怎么样，给点作息建议", files: [])
    ],
    expected: .standard
)

// 14. 纯开发 / 运维问答 / 闲聊 → 保持标准聊天
assertMode(
    "14-纯开发问答与日常闲聊保持标准聊天",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "今天中午吃什么好？顺便问下这段 Swift 异步代码怎么写更干净", files: []),
        Msg(isUser: false, text: "可以吃轻食沙拉；异步代码建议用 async let 并发。", files: [])
    ],
    expected: .standard
)

// 15. 防抖粘性：已在视频工坊时，简短追问保持视频工坊不弹回
assertMode(
    "15-粘性防抖-视频工坊内简短追问保持稳定",
    title: "主会话",
    currentMode: .videoStudio,
    messages: [
        Msg(isUser: true, text: "帮我写个视频剧本和分镜脚本", files: []),
        Msg(isUser: false, text: "已出第 1 版分镜", files: []),
        Msg(isUser: true, text: "继续，再紧凑一点", files: [])
    ],
    expected: .videoStudio
)

// 16. 防抖粘性：已在视频工坊时，顺口提一句别的事不来回横跳
assertMode(
    "16-粘性防抖-视频工坊内顺口提下午开会不横跳纪要台",
    title: "主会话",
    currentMode: .videoStudio,
    messages: [
        Msg(isUser: true, text: "帮我做条视频的剧本分镜和配音试演", files: []),
        Msg(isUser: false, text: "第 1 镜和第 2 镜分镜已准备好", files: []),
        Msg(isUser: true, text: "对了下午开完会我再整理纪要，现在先把第 2 镜的画面提示词改柔和点", files: [])
    ],
    expected: .videoStudio
)

// 17. 防抖粘性：已在视频工坊时，用户明确转向全新强业务意图（查订单与财务对账）→ 平滑切换
assertMode(
    "17-粘性防抖-明确新业务强意图平滑切换至查数舱",
    title: "主会话",
    currentMode: .videoStudio,
    messages: [
        Msg(isUser: true, text: "帮我做条视频分镜", files: []),
        Msg(isUser: false, text: "分镜已出", files: []),
        Msg(isUser: true, text: "视频先放着，帮我查订单里的客户订单、财务对账和认款流水", files: [])
    ],
    expected: .businessFinance
)

// 18. 防抖粘性：已在纪要台时，用户吐槽误跳 → 立即退回标准聊天
assertMode(
    "18-粘性防抖-纪要台内吐槽误跳立即退回标准聊天",
    title: "主会话",
    currentMode: .meetingMinutes,
    messages: [
        Msg(isUser: true, text: "帮我整理会议纪要", files: []),
        Msg(isUser: true, text: "怎么又无故跳到了纪要台，别跳了，优化一下跳转逻辑", files: [])
    ],
    expected: .standard
)

// 19. 明确 GPU 算力实例操作 → 触发运维控制台
assertMode(
    "19-明确释放云端GPU触发运维控制台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我查一下云端 GPU 算力实例状态，不用了就释放 GPU", files: [])
    ],
    expected: .opsConsole
)

// 20. 明确要求打包上传 TestFlight（非吐槽/非修Bug） → 触发发版工作台
assertMode(
    "20-明确要求Release打包上传TestFlight触发发版台",
    title: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我递增 Build 号，直接 Release 打包并上传 TestFlight", files: [])
    ],
    expected: .releaseDesk
)

// 21. 验证日志决策元数据：自动切入视频工坊返回命中标签与正置信分差
let dVideo = LunaWorkspaceIntentEngine.detectDecision(
    threadTitle: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我写个视频剧本和分镜脚本，再出情绪配音试演", files: [])
    ],
    currentMode: .standard
)
if dVideo.mode == .videoStudio && dVideo.reason == "intent_threshold" && !dVideo.matchedTags.isEmpty && dVideo.scoreDelta >= 12 {
    print("✅ PASS [21-日志元数据-自动切换标签与分差]: reason=\\(dVideo.reason), delta=\\(dVideo.scoreDelta), tags=\\(dVideo.matchedTags)")
    passed += 1
} else {
    fputs("❌ FAIL [21-日志元数据-自动切换标签与分差]: \\(dVideo)\\n", stderr)
    failed += 1
}

// 22. 验证日志决策元数据：元讨论屏蔽返回 meta_suppression 与屏蔽标签
let dMeta = LunaWorkspaceIntentEngine.detectDecision(
    threadTitle: "主会话",
    messages: [
        Msg(isUser: true, text: "又无故跳到了纪要台，优化一下跳转逻辑", files: [])
    ],
    currentMode: .meetingMinutes
)
if dMeta.mode == .standard && dMeta.reason == "meta_suppression" && !dMeta.matchedTags.isEmpty {
    print("✅ PASS [22-日志元数据-元讨论屏蔽标签]: reason=\\(dMeta.reason), tags=\\(dMeta.matchedTags)")
    passed += 1
} else {
    fputs("❌ FAIL [22-日志元数据-元讨论屏蔽标签]: \\(dMeta)\\n", stderr)
    failed += 1
}

// 23. 验证日志决策元数据：粘性跨台切换返回 hysteresis_switch 且分差 >= 6
let dSwitch = LunaWorkspaceIntentEngine.detectDecision(
    threadTitle: "主会话",
    messages: [
        Msg(isUser: true, text: "帮我做条视频分镜", files: []),
        Msg(isUser: true, text: "视频先放着，帮我查订单里的客户订单和财务对账", files: [])
    ],
    currentMode: .videoStudio
)
if dSwitch.mode == .businessFinance && dSwitch.reason == "hysteresis_switch" && dSwitch.scoreDelta >= 6 && !dSwitch.matchedTags.isEmpty {
    print("✅ PASS [23-日志元数据-粘性切换分差与标签]: reason=\\(dSwitch.reason), delta=\\(dSwitch.scoreDelta), tags=\\(dSwitch.matchedTags)")
    passed += 1
} else {
    fputs("❌ FAIL [23-日志元数据-粘性切换分差与标签]: \\(dSwitch)\\n", stderr)
    failed += 1
}

if failed > 0 {
    fputs("❌ 失败 \\(failed) 项，通过 \\(passed) 项\\n", stderr)
    exit(1)
}
print("🎉 全部 \\(passed) 项工作台跳转逻辑自动化单测通过（直跑生产内核）！")
"""

let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
let tmpFile = tmpDir.appendingPathComponent("luna_workspace_detector_test_\(ProcessInfo.processInfo.processIdentifier).swift")
defer { try? fm.removeItem(at: tmpFile) }

do {
    try harnessCode.write(to: tmpFile, atomically: true, encoding: .utf8)
} catch {
    fputs("❌ 写入临时测试文件失败: \(error)\n", stderr)
    exit(1)
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", tmpFile.path]
do {
    try proc.run()
    proc.waitUntilExit()
    exit(proc.terminationStatus)
} catch {
    fputs("❌ 执行 swift 测试失败: \(error)\n", stderr)
    exit(1)
}
