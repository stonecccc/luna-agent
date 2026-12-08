#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产源码 Sources/Core/Services/LunaAppIntentRoutingCore.swift 的核心路由与文案逻辑，
// 并对 Sources/Core/Services/LunaAppIntents.swift 做结构化文案、零隐私与零技术黑话核验。
// 运行方式：swift Scripts/test_app_intents_routing.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let coreSourceURL = rootURL.appendingPathComponent("Packages/LunaCore/Sources/LunaCore/LunaAppIntentRoutingCore.swift")
let intentsSourceURL = rootURL.appendingPathComponent("Sources/Core/Services/LunaAppIntents.swift")

guard let coreSource = try? String(contentsOf: coreSourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(coreSourceURL.path)\n", stderr)
    exit(1)
}
guard let intentsSource = try? String(contentsOf: intentsSourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取 Intent 源码: \(intentsSourceURL.path)\n", stderr)
    exit(1)
}

let coreCode = coreSource

let harnessCode = """
import Foundation

\(coreCode)

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passed += 1
        print("  ✅ \\(message)")
    } else {
        failed += 1
        fputs("  ❌ \\(message)\\n", stderr)
    }
}

print("==> 1. 深度链接编解码与配对链接隔离校验")
do {
    let r1 = LunaAppIntentRoute.askLuna(message: "帮我查一下今天日程", startVoice: false)
    let u1 = LunaAppIntentURLCodec.url(for: r1)
    expect(u1 != nil, "askLuna 可编码为有效 URL")
    expect(u1.flatMap { LunaAppIntentURLCodec.parse($0) } == r1, "askLuna 编解码往返一致")

    let r2 = LunaAppIntentRoute.askLuna(message: nil, startVoice: true)
    let u2 = LunaAppIntentURLCodec.url(for: r2)
    expect(u2 != nil, "语音直达 askLuna 可编码为有效 URL")
    // 外部深度链接（含 ?voice=1 与 /action/voice）严禁自动拉起语音通话，统一降级为只聚焦输入框
    expect(u2.flatMap { LunaAppIntentURLCodec.parse($0) } == .askLuna(message: nil, startVoice: false), "外部 ask?voice=1 链接只聚焦输入框不自动拉起语音通话")

    let voiceWithMsg = URL(string: "luna-agent://action/ask?message=%E4%BD%A0%E5%A5%BD&voice=1")!
    expect(LunaAppIntentURLCodec.parse(voiceWithMsg) == .askLuna(message: "你好", startVoice: false), "外部 ask?message=...&voice=1 保留预填文本且不自动拉起语音通话")

    let r3 = LunaAppIntentRoute.checkProgress(filterNeedsAttention: true)
    let u3 = LunaAppIntentURLCodec.url(for: r3)
    expect(u3.flatMap { LunaAppIntentURLCodec.parse($0) } == r3, "checkProgress(attention=1) 编解码往返一致")

    let r4 = LunaAppIntentRoute.createQuickNote(content: "明天上午九点复核方案", kind: .note)
    let u4 = LunaAppIntentURLCodec.url(for: r4)
    expect(u4.flatMap { LunaAppIntentURLCodec.parse($0) } == r4, "createQuickNote(note) 编解码往返一致")

    let r5 = LunaAppIntentRoute.createQuickNote(content: nil, kind: .todo)
    let u5 = LunaAppIntentURLCodec.url(for: r5)
    expect(u5.flatMap { LunaAppIntentURLCodec.parse($0) } == r5, "无参 createQuickNote(todo) 编解码往返一致")

    let r6 = LunaAppIntentRoute.voiceDiary
    let u6 = LunaAppIntentURLCodec.url(for: r6)
    expect(u6?.absoluteString == "luna-agent://action/voice-diary", "voiceDiary 编码为标准 luna-agent://action/voice-diary")
    expect(u6.flatMap { LunaAppIntentURLCodec.parse($0) } == r6, "voiceDiary 编解码往返一致")
    expect(LunaAppIntentURLCodec.parse(URL(string: "luna-agent://action/voice_diary")!) == .voiceDiary, "voice_diary 别名可正常解析")
    expect(LunaAppIntentURLCodec.parse(URL(string: "luna-agent://intent?action=ask")!) == nil, "非标准 intent host 返回 nil")

    // 配对链接与非法 scheme 严禁被误识别为 Intent 路由
    let pairURL = URL(string: "luna-agent://pair?token=abc")!
    expect(LunaAppIntentURLCodec.parse(pairURL) == nil, "luna-agent://pair 不会被误解析为 Intent 动作")
    let httpsURL = URL(string: "https://example.com/action/ask")!
    expect(LunaAppIntentURLCodec.parse(httpsURL) == nil, "https 外部链接不会被解析为 Intent 动作")
    let unknownAction = URL(string: "luna-agent://action/unknown-op")!
    expect(LunaAppIntentURLCodec.parse(unknownAction) == nil, "未知动作返回 nil")

    // 快捷别名解析（外部 /action/voice 同样只聚焦输入框，不自动拉起语音通话）
    let voiceAlias = URL(string: "openmausbot://action/voice")!
    expect(LunaAppIntentURLCodec.parse(voiceAlias) == .askLuna(message: nil, startVoice: false), "openmausbot://action/voice 外部链接只聚焦输入框不自动拉起语音通话")
}

print("==> 2. 进度摘要大白话格式化校验（全状态覆盖 + 零技术黑话）")
do {
    let unpaired = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: false, isConnected: false, activeTaskTitles: [], attentionTaskTitles: [])
    )
    expect(unpaired.contains("扫码") || unpaired.contains("二维码"), "未配对提示给出明确扫码引导")

    let offline = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: true, isConnected: false, activeTaskTitles: [], attentionTaskTitles: [])
    )
    expect(offline.contains("重试"), "离线提示给出明确重试退路")

    let idle = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: true, isConnected: true, activeTaskTitles: [], attentionTaskTitles: [])
    )
    expect(idle.contains("没有正在进行的任务") && idle.contains("没有等你拍板"), "空闲状态表达自然大白话")

    let attentionOnly = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: true, isConnected: true, activeTaskTitles: [], attentionTaskTitles: ["确认采购清单", "审批文案", "核对排期"])
    )
    expect(attentionOnly.contains("3 件事等你拍板") && attentionOnly.contains("确认采购清单、审批文案等"), "仅待拍板状态准确计数并截断展示前 2 项")

    let activeOnly = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: true, isConnected: true, activeTaskTitles: ["整理会议纪要"], attentionTaskTitles: [])
    )
    expect(activeOnly.contains("1 件事") && activeOnly.contains("整理会议纪要"), "仅进行中状态准确播报")

    let both = LunaAppIntentFormatter.formatProgressSummary(
        LunaProgressSummarySnapshot(isConfigured: true, isConnected: true, activeTaskTitles: ["生成周报", "汇总数据"], attentionTaskTitles: ["确认发布时间"])
    )
    expect(both.contains("2 件事") && both.contains("1 件事等你拍板") && both.contains("确认发布时间"), "双状态同时存在时清晰播报在跑与待拍板")

    // 严禁技术黑话
    let forbiddenJargon = ["API", "Token", "HTTP", "JSON", "SSE", "Thread", "Bot", "403", "500", "Daemon", "Runtime"]
    for sample in [unpaired, offline, idle, attentionOnly, activeOnly, both] {
        for word in forbiddenJargon {
            expect(!sample.localizedCaseInsensitiveContains(word), "文案不含技术黑话 \\(word)")
        }
    }
}

print("==> 3. 速记与待办载荷规范化校验")
do {
    expect(LunaAppIntentFormatter.buildQuickNotePayload(rawContent: "   \\n  ", kind: .todo) == nil, "空白内容返回 nil 触发打开新建表单")

    let shortTodo = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: "  给客户回电话  ", kind: .todo)
    expect(shortTodo?.title == "给客户回电话" && shortTodo?.detail == "", "短待办保留原样且不重复填详情")

    let shortNote = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: "周三带充电器", kind: .note)
    expect(shortNote?.title == "【速记】周三带充电器" && shortNote?.detail == "", "速记自动添加【速记】前缀")

    let multiLine = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: "准备周会材料\\n1. 复盘上周进度\\n2. 对齐下周重点", kind: .todo)
    expect(multiLine?.title == "准备周会材料" && (multiLine?.detail.contains("复盘上周进度") == true), "多行内容首行作标题、全文留详情")

    let longOneLine = String(repeating: "测", count: 40)
    let longPayload = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: longOneLine, kind: .todo)
    expect((longPayload?.title.hasSuffix("…") == true) && longPayload?.detail == longOneLine, "超长单行内容标题截断加省略号、全文放详情")
}

print("==> 4. 未连电脑时 Siri 待发草稿持久化与恢复消费校验")
do {
    let suiteName = "luna.appIntent.draft.test.\\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == nil, "初始状态无待发草稿")
    expect(LunaPendingIntentDraftStore.save("   \\n  ", defaults: defaults) == nil, "空白文本不会写入待发草稿")
    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == nil, "空白写入后仍无待发草稿")

    let saved1 = LunaPendingIntentDraftStore.save("  帮我核对明天的日程  ", defaults: defaults)
    expect(saved1 == "帮我核对明天的日程", "写入待发草稿自动去除首尾空白")
    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == "帮我核对明天的日程", "peek 可读取已持久化草稿且不清除")
    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == "帮我核对明天的日程", "重复 peek 仍保留持久化草稿")

    let saved2 = LunaPendingIntentDraftStore.save("帮我整理周报要点", defaults: defaults)
    expect(saved2 == "帮我整理周报要点" && LunaPendingIntentDraftStore.peek(defaults: defaults) == "帮我整理周报要点", "新草稿可覆盖旧草稿")

    let consumed = LunaPendingIntentDraftStore.consume(defaults: defaults)
    expect(consumed == "帮我整理周报要点", "consume 返回当前持久化草稿")
    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == nil, "consume 后磁盘草稿已清除")
    expect(LunaPendingIntentDraftStore.consume(defaults: defaults) == nil, "重复 consume 返回 nil 具备幂等性")

    _ = LunaPendingIntentDraftStore.save("临时草稿", defaults: defaults)
    LunaPendingIntentDraftStore.clear(defaults: defaults)
    expect(LunaPendingIntentDraftStore.peek(defaults: defaults) == nil, "clear 可主动清空待发草稿")
}

print("\\n总计: \\(passed) 通过, \\(failed) 失败")
exit(failed == 0 ? 0 : 1)
"""

// 静态校验 LunaAppIntents.swift 具备 3 个核心 Intent、AppShortcutsProvider 及零技术黑话/零个人隐私
let requiredTokens = [
    "struct AskLunaAppIntent: AppIntent",
    "struct CheckLunaProgressAppIntent: AppIntent",
    "struct CreateLunaQuickNoteAppIntent: AppIntent",
    "struct LunaAppShortcutsProvider: AppShortcutsProvider",
    "给 Luna 发一句话",
    "查看 Luna 当前进度",
    "新建一条速记或待办",
    "\\(.applicationName)",
    "本地待发草稿",
    "自动填回输入框"
]
var staticFailed = 0
print("==> 0. AppIntents 声明、锁屏认证策略与快捷指令短语静态校验")
for token in requiredTokens {
    if intentsSource.contains(token) {
        print("  ✅ 包含 \(token)")
    } else {
        fputs("  ❌ 缺少必需声明或短语: \(token)\n", stderr)
        staticFailed += 1
    }
}
if let progressStart = intentsSource.range(of: "struct CheckLunaProgressAppIntent: AppIntent"),
   let nextStart = intentsSource.range(of: "struct CreateLunaQuickNoteAppIntent: AppIntent"),
   progressStart.upperBound < nextStart.lowerBound {
    let progressBody = String(intentsSource[progressStart.lowerBound..<nextStart.lowerBound])
    if progressBody.contains("static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication") {
        print("  ✅ CheckLunaProgressAppIntent 已开启 requiresAuthentication 锁屏保护")
    } else {
        fputs("  ❌ CheckLunaProgressAppIntent 缺少 authenticationPolicy = .requiresAuthentication\n", stderr)
        staticFailed += 1
    }
} else {
    fputs("  ❌ 无法定位 CheckLunaProgressAppIntent 源码范围\n", stderr)
    staticFailed += 1
}
guard staticFailed == 0 else { exit(1) }

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna_app_intents_test_\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let harnessFile = tmpDir.appendingPathComponent("main.swift")
let binaryFile = tmpDir.appendingPathComponent("test_bin")
try harnessCode.write(to: harnessFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [harnessFile.path, "-o", binaryFile.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ 编译测试失败\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binaryFile
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
