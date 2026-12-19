#!/usr/bin/env swift
import Foundation

// 回归单测：聊天左上角主机器人名修复 + 底部导航「Luna 助理」改名 + 设置页「实时语音对话」配置入口
// 运行方式：swift Scripts/test_header_tab_and_live_voice_settings.swift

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

// MARK: - 1. 源码契约门禁

let msgListSrc = readSource("Sources/Features/Chat/MausBotChatView+MessageList.swift")
let macCanvasSrc = readSource("Sources/MacUI/Chat/MacChatCanvasView.swift")
expect(
    !msgListSrc.contains("Text(currentThreadTitle)")
        && msgListSrc.contains("Text(botDisplayName).font(.body.weight(.semibold))"),
    "门禁1a: 手机/iPad 聊天顶栏左上角固定显示当前机器人名字 botDisplayName，绝不显示会话摘要标题"
)
expect(
    !macCanvasSrc.contains("Text(currentThreadTitle)")
        && macCanvasSrc.contains("Text(botDisplayName)"),
    "门禁1b: macOS 聊天顶栏左上角同步固定显示当前机器人名字 botDisplayName"
)

let wbModelsSrc = readSource("Sources/Domain/WorkbenchModels.swift")
let macSidebarSrc = readSource("Sources/MacUI/Shell/MacSidebarView.swift")
let appSrc = readSource("Sources/App/LunaAgentApp.swift")
expect(
    wbModelsSrc.contains("case .inbox: return \"Luna 助理\"") && !wbModelsSrc.contains("case .inbox: return \"智能助理\""),
    "门禁2a: iOS/iPadOS 底部导航「智能助理」已统一改名为「Luna 助理」"
)
expect(
    macSidebarSrc.contains("Label(\"Luna 助理\", systemImage:") && !macSidebarSrc.contains("Label(\"智能助理\""),
    "门禁2b: macOS 侧边栏一级导航「智能助理」已统一改名为「Luna 助理」"
)
expect(
    appSrc.contains("Button(\"Luna 助理\")") && !appSrc.contains("Button(\"智能助理\")"),
    "门禁2c: 应用菜单栏快捷键入口同步改名为「Luna 助理」"
)

let iosSettingsSrc = readSource("Sources/Features/Settings/LunaSettingsView.swift")
let macSettingsSrc = readSource("Sources/MacUI/Settings/MacSettingsWindowView.swift")
let liveSessionSrc = readSource("Sources/Features/Chat/GeminiLive/LunaGeminiLiveSession.swift")
expect(
    iosSettingsSrc.contains("title: \"实时语音对话\"") && iosSettingsSrc.contains("LunaLiveVoiceSettingsView()"),
    "门禁3a: iOS/iPadOS 设置页具备一级「实时语音对话」入口"
)
expect(
    macSettingsSrc.contains("case liveVoice = \"实时语音对话\"") && macSettingsSrc.contains("LunaLiveVoiceSettingsView()"),
    "门禁3b: macOS 原生设置窗口具备一级「实时语音对话」分类页"
)
expect(
    liveSessionSrc.contains("LunaGeminiLiveSettingsStore.shared") && !liveSessionSrc.contains("voice: \"Aoede\""),
    "门禁3c: 实时语音会话真实消费设置页音色/路由/模型/摘要偏好，移除硬编码音色"
)

// MARK: - 2. 运行时真实偏好引擎单测（直接编译执行 LunaGeminiLiveSettings.swift）

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-live-voice-settings-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let harnessCode = """
import Foundation

@main
struct LiveVoiceSettingsRunner {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("❌ RUNTIME FAIL: \\(msg)\\n", stderr)
            exit(1)
        }
        print("✅ RUNTIME PASS: \\(msg)")
    }

    static func main() {
        // 1) 默认值开箱即用
        let def = LunaGeminiLivePreferences.default
        assertTrue(def.voice == .aoede && def.routePreference == .auto && def.writeSummaryEnabled, "默认偏好为温润女声 Aoede、自动连接、开启通话摘要")

        // 2) 路由解析：auto / gatewayOnly / directOnly
        assertTrue(
            LunaGeminiLivePreferences.resolveRoute(preference: .auto, serverSupportsGateway: true, gatewayBaseURL: "https://example.invalid", hasDirectGoogleKey: true) == .gatewayProxy,
            "自动模式优先走电脑端语音通道"
        )
        assertTrue(
            LunaGeminiLivePreferences.resolveRoute(preference: .auto, serverSupportsGateway: false, gatewayBaseURL: "", hasDirectGoogleKey: true) == .directGoogleAPI,
            "自动模式无电脑端通道时回落本机直连密钥"
        )
        assertTrue(
            LunaGeminiLivePreferences.resolveRoute(preference: .directOnly, serverSupportsGateway: true, gatewayBaseURL: "https://example.invalid", hasDirectGoogleKey: true) == .directGoogleAPI,
            "选择仅本机直连时直接走本机直连"
        )
        assertTrue(
            LunaGeminiLivePreferences.resolveRoute(preference: .gatewayOnly, serverSupportsGateway: false, gatewayBaseURL: "https://example.invalid", hasDirectGoogleKey: true) == .unavailable,
            "选择仅电脑端且电脑端未就绪时不绕道直连"
        )

        // 3) 向后兼容反序列化（空 JSON 不崩溃，字段全兜底默认）
        let decoded = try? JSONDecoder().decode(LunaGeminiLivePreferences.self, from: Data("{}".utf8))
        assertTrue(decoded == .default, "空 JSON 解码平滑回退到默认配置")

        // 4) 模型清洗与大白话状态摘要（零技术黑话）
        assertTrue(LunaGeminiLivePreferences.sanitizedCustomModel(" gemini-2.5-flash;rm ") == "gemini-2.5-flashrm", "自定义模型名自动剔除非法字符")
        let summaryReady = LunaGeminiLivePreferences.statusSummaryText(
            preferences: def,
            serverSupportsGateway: true,
            gatewayBaseURL: "https://example.invalid",
            hasDirectGoogleKey: false
        )
        assertTrue(
            summaryReady.contains("电脑端") && summaryReady.contains("温润女声")
                && !summaryReady.contains("WebSocket") && !summaryReady.contains("API"),
            "设置页状态摘要纯大白话且不含技术黑话: \\(summaryReady)"
        )
    }
}
"""

let harnessURL = tempDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)
let settingsURL = rootURL.appendingPathComponent("Sources/Features/Chat/GeminiLive/LunaGeminiLiveSettings.swift")
let binURL = tempDir.appendingPathComponent("live_voice_settings_test_bin")

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", settingsURL.path, harnessURL.path, "-o", binURL.path]
let compilePipe = Pipe()
compile.standardError = compilePipe
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    let errText = String(data: compilePipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("❌ 编译实时语音配置单测失败:\n\(errText)\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
if run.terminationStatus != 0 {
    fputs("❌ 运行时单测失败\n", stderr)
    exit(1)
}

print("\n全部三项修复与实时语音配置单测通过：\(passed) 项门禁 + 全部运行时断言 0 失败")
if failed > 0 { exit(1) }
