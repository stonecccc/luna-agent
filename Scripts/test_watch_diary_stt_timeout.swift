#!/usr/bin/env swift
import Foundation

// 回归单测（P1-2）：语音日记转文字必须使用独立长超时 URLSession（总时长上限 >= 130 秒），
// 不受 APIClient.shared 的 45 秒会话上限截断，并严格保留 HTTPS/局域网 Bearer 安全校验。
// 运行方式：swift Scripts/test_watch_diary_stt_timeout.swift

let fm = FileManager.default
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

func stripImports(_ src: String) -> String {
    src.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
        .joined(separator: "\n")
}

let diarySource = readSource("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift")
let sessionCore = """
import CryptoKit
import Security
\(stripImports(readSource("Packages/LunaCore/Sources/LunaCore/LunaEndpointRouterCore.swift")))
\(stripImports(readSource("Packages/LunaCore/Sources/LunaCore/LunaNetworkTransport.swift")))
\(stripImports(readSource("Packages/LunaCore/Sources/LunaCore/LunaWatchDiarySTTSessionPolicy.swift")))
"""

// 源码级门禁：确保 OpenAICompatibleSTTEngine 走独立长超时会话而非 APIClient.shared.data，且保留安全校验
guard let engineStart = diarySource.range(of: "struct OpenAICompatibleSTTEngine"),
      let engineEnd = diarySource.range(of: "// MARK: - iPhone 端手表日记总管") else {
    fputs("❌ 未找到 OpenAICompatibleSTTEngine 源码片段\n", stderr)
    exit(1)
}
let engineSource = String(diarySource[engineStart.lowerBound..<engineEnd.lowerBound])

var staticPassed = 0
var staticFailed = 0
func checkStatic(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\(name)]")
        staticPassed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        staticFailed += 1
    }
}

checkStatic("01-转写请求不再走45秒上限的APIClient.shared.data", !engineSource.contains("APIClient.shared.data(for:"))
checkStatic("02-转写请求显式走独立长超时会话LunaWatchDiarySTTSessionPolicy.sharedSession", engineSource.contains("LunaWatchDiarySTTSessionPolicy.sharedSession.data(for:"))
checkStatic("03-严格保留HTTPS或局域网安全目标校验isSecureBearerDestination", engineSource.contains("APIClient.isSecureBearerDestination("))
checkStatic("04-严格保留Bearer安全构造器makeBearerRequest", engineSource.contains("APIClient.makeBearerRequest("))

let harness = """
import Foundation

\(sessionCore)

var passed = 0
var failed = 0

func assertTrue(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\\(name)]\\n", stderr)
        failed += 1
    }
}

let cfg = LunaWatchDiarySTTSessionPolicy.sharedSession.configuration
assertTrue("05-转写独立URLSession总时长上限timeoutIntervalForResource >= 130秒", cfg.timeoutIntervalForResource >= 130)
assertTrue("06-转写独立URLSession单次请求超时timeoutIntervalForRequest >= 120秒", cfg.timeoutIntervalForRequest >= 120)
assertTrue("07-转写请求超时常量requestTimeoutSeconds >= 120秒", LunaWatchDiarySTTSessionPolicy.requestTimeoutSeconds >= 120)
assertTrue("08-转写会话禁用缓存防敏感录音响应落盘", cfg.urlCache == nil)
assertTrue("09-裸域名自动补齐 /v1/audio/transcriptions", LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://relay.example.com")?.absoluteString == "https://relay.example.com/v1/audio/transcriptions")
assertTrue("10-末尾带 /v1/ 自动归一化不重复拼 v1", LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://relay.example.com/v1/")?.absoluteString == "https://relay.example.com/v1/audio/transcriptions")
assertTrue("11-误填 /v1/chat/completions 自动剥离后拼转写接口", LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://relay.example.com/v1/chat/completions")?.absoluteString == "https://relay.example.com/v1/audio/transcriptions")
assertTrue("12-误填 /v1/responses 自动剥离后拼转写接口", LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://relay.example.com/v1/responses")?.absoluteString == "https://relay.example.com/v1/audio/transcriptions")
assertTrue("13-完整转写地址保持原样", LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: "https://relay.example.com/v1/audio/transcriptions")?.absoluteString == "https://relay.example.com/v1/audio/transcriptions")

print("\\n运行时断言: \\(passed) 通过, \\(failed) 失败")
exit(failed == 0 ? 0 : 1)
"""

let tmpDir = fm.temporaryDirectory.appendingPathComponent("luna-stt-timeout-test-\(UUID().uuidString)")
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let testFile = tmpDir.appendingPathComponent("main.swift")
try harness.write(to: testFile, atomically: true, encoding: .utf8)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
proc.arguments = [testFile.path]
try proc.run()
proc.waitUntilExit()

if staticFailed != 0 || proc.terminationStatus != 0 {
    exit(1)
}
exit(0)
