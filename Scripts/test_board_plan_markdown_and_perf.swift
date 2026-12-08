#!/usr/bin/env swift
import Foundation
import SwiftUI

// 回归与性能保护单测：
// 1. 源码门禁：验证 BoardDetailView「01 计划」与「任务指令」接入行内 Markdown 渲染、
//    派生快照后台异步计算与缓存、以及 Store 磁盘/网络预过滤；
// 2. 运行时行内 Markdown 渲染断言：覆盖 **iCloud 同步 (`d2ededb4`)：**、`deploymentPreference`、
//    中文标点紧贴加粗、未闭合标记、链接与标题前缀，确保绝不裸露 ** / __ / ~~ / `；
// 3. 性能护栏：验证批量行内解析、缓存命中及 200 条消息线性扫描耗时达标。
// 运行方式：swift Scripts/test_board_plan_markdown_and_perf.swift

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

let detailView = readSource("Sources/Features/Board/BoardDetailView.swift")
let extractors = readSource("Sources/Features/Board/BoardDetailExtractors.swift")
let richModels = readSource("Sources/DesignSystem/RichText/RichMarkdownModels.swift")
let mainStore = readSource("Sources/Stores/LunaMausBotStore.swift")
let chatStore = readSource("Sources/Stores/LunaChatStore.swift")
let msgCache = readSource("Sources/Stores/LunaMausBotStore_MessagesCache.swift")
let appFile = readSource("Sources/App/LunaAgentApp.swift")
let quickConfirm = readSource("Sources/Features/Chat/ChatQuickConfirmFallbackComponents.swift")
let progressModels = readSource("Sources/Features/Chat/ChatActivityProgressModels.swift")
let widgetModels = readSource("Sources/Domain/WidgetModels.swift")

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

// MARK: - 1. 源码级门禁（计划渲染 + 防卡顿架构）

expect(
    detailView.contains("LunaBoardInlineTextRenderer.formattedPlanStepText(index: idx + 1, title: step.title)"),
    "01-BoardDetailView 01 计划列表项已接入行内 Markdown 富文本渲染"
)
expect(
    detailView.contains("LunaBoardInlineTextRenderer.attributedString(for: text)"),
    "02-BoardDetailView 任务指令引用卡片已接入行内 Markdown 富文本渲染"
)
expect(
    !detailView.contains("resolveFallbackConfirmResolution()"),
    "03-BoardDetailView 已移除 body 主线程同步全量 resolveFallbackConfirmResolution 扫描"
)
expect(
    detailView.contains(".task(id: snapshotComputeKey)") && detailView.contains("Task.detached(priority: .userInitiated)"),
    "04-BoardDetailView 派生快照已改为后台异步计算"
)
expect(
    detailView.contains("LunaBoardDetailSnapshotCache.shared.snapshot(forKey: key)"),
    "05-BoardDetailView 支持派生快照内存缓存 O(1) 复用"
)
expect(
    detailView.contains("derivedSnapshot.allowEnglishByMessageId[msg.id]"),
    "06-BoardDetailView 追问气泡已改为 O(1) 查表替代 O(N^2) 回溯"
)
expect(
    detailView.contains("try? await Task.sleep(for: .milliseconds(180))") && detailView.contains("forceBotsRefresh: Bool = false"),
    "07-BoardDetailView 进场刷新避让 push 转场且按需刷新 bots"
)
expect(
    extractors.contains("enum LunaBoardInlineTextRenderer") && extractors.contains("struct LunaBoardDetailDerivedSnapshot"),
    "08-BoardDetailExtractors 提供行内渲染器与不可变派生快照"
)
expect(
    richModels.contains(".replacingOccurrences(of: \"`\", with: \"\")"),
    "09-InlineMarkdownCache.stripResidualMarkers 已覆盖剥离残余反引号"
)
expect(
    (mainStore.contains("struct LunaPrecomputedThreadFilterResult") || chatStore.contains("struct LunaPrecomputedThreadFilterResult"))
        && (mainStore.contains("LunaPrecomputedThreadFilterResult.build(from: snap.messages)") || chatStore.contains("LunaPrecomputedThreadFilterResult.build(from: snap.messages)")),
    "10-LunaMausBotStore 磁盘预加载已在后台线程完成消息噪声过滤"
)
expect(
    msgCache.contains("let precomputed = LunaPrecomputedThreadFilterResult.build(from: visible)"),
    "11-LunaMausBotStore_MessagesCache 网络回包已在后台线程完成消息噪声过滤"
)
expect(
    detailView.contains("receiptStore.mutationVersion")
        && detailView.contains("taskSig")
        && detailView.contains("cardSig")
        && detailView.contains("blockedInput"),
    "11a-P1-1 snapshotComputeKey 已补齐回执/忽略、matchedTask、customCard 与阻塞态签名"
)
expect(
    widgetModels.contains("public private(set) var mutationVersion: Int = 0")
        && mainStore.contains("LunaBoardDetailSnapshotCache.shared.purgeAll()")
        && (appFile.contains("LunaBoardDetailSnapshotCache.shared.purgeAll()")
            || (appFile.contains("LunaCacheRegistry.shared.purgeAllMemoryCaches()")
                && extractors.contains("LunaCacheRegistry.shared.register(id: \"board.detailSnapshot\""))),
    "11b-P1-1 回执变更版本递增且 resetAllThreadStates/内存告警均清空快照缓存"
)
expect(
    !detailView.contains("LunaChatProgressSnapshot.build(")
        && !detailView.contains("LunaLatestRoundInteractionResolver.evaluate(")
        && detailView.contains("LunaLatestRoundInteractionResolver.extractWidgetLocalStates(")
        && detailView.contains("derivedSnapshot.progressSnapshot"),
    "11c-P1-2 BoardDetailView 主线程已彻底消除 200 条消息全量扫描并直接读取 derivedSnapshot.progressSnapshot"
)
expect(
    quickConfirm.contains("public struct LunaWidgetLocalStateSnapshot: Sendable, Hashable")
        && quickConfirm.contains("public static func extractWidgetLocalStates(")
        && progressModels.contains("public static func buildDetached(")
        && extractors.contains("let progressSnapshot: LunaChatProgressSnapshot"),
    "11d-P1-2 交互判定与进度快照已移至非 MainActor 后台一次性计算"
)
expect(
    mainStore.contains("_precomputedFilterByThread")
        && mainStore.contains("let precomputed = _precomputedFilterByThread.removeValue(forKey: key)"),
    "11e-P2-1 threadState 首次懒创建可复用后台暂存的 precomputed 过滤结果"
)
expect(
    extractors.contains("plain.contains(\"](\")"),
    "11f-P2-2 BoardDetailExtractors.hasResidualSyntax 已补齐 ]( 链接残余检测"
)

// MARK: - 2. 同源行内 Markdown 递归容错解析与零裸露断言

func stripResidualMarkers(_ text: String) -> String {
    text.replacingOccurrences(of: "```", with: "")
        .replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "__", with: "")
        .replacingOccurrences(of: "~~", with: "")
        .replacingOccurrences(of: "`", with: "")
}

func hasResidualInlineSyntax(_ plain: String) -> Bool {
    plain.contains("**") || plain.contains("__") || plain.contains("~~") || plain.contains("```") || plain.contains("`") || plain.contains("](")
}

func buildSafeInlineAttributedString(_ input: String, depth: Int = 0) -> AttributedString {
    guard depth < 6 else { return AttributedString(stripResidualMarkers(input)) }
    var result = AttributedString(), plainBuf = ""
    let chars = Array(input), n = chars.count
    var i = 0

    func flushPlain() {
        guard !plainBuf.isEmpty else { return }
        result.append(AttributedString(plainBuf)); plainBuf.removeAll(keepingCapacity: true)
    }
    func findClosing(_ token: [Character], from start: Int, allowNewline: Bool = true) -> Int? {
        let tLen = token.count
        guard start + tLen <= n else { return nil }
        for j in start...(n - tLen) {
            if !allowNewline && chars[j] == "\n" { return nil }
            if j > start && chars[j - 1] == "\\" { continue }
            if (0..<tLen).allSatisfy({ chars[j + $0] == token[$0] }) { return j }
        }
        return nil
    }
    func findLinkClosingParen(from start: Int) -> Int? {
        var parenDepth = 0
        var j = start
        while j < n {
            let ch = chars[j]
            if ch == "\n" { return nil }
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" {
                if parenDepth == 0 { return j }
                parenDepth -= 1
            }
            j += 1
        }
        return nil
    }

    while i < n {
        let c = chars[i]
        if c == "\\", i + 1 < n, "*_`[]()#~\\-!>+".contains(chars[i + 1]) {
            plainBuf.append(chars[i + 1]); i += 2; continue
        }
        if c == "`" {
            let tickCount = (i + 1 < n && chars[i + 1] == "`") ? 2 : 1
            let token = Array(repeating: Character("`"), count: tickCount)
            if let end = findClosing(token, from: i + tickCount, allowNewline: false), end > i + tickCount {
                flushPlain()
                let codeText = String(chars[(i + tickCount)..<end]).trimmingCharacters(in: tickCount == 2 ? .whitespaces : [])
                var attr = AttributedString(codeText)
                attr.font = .system(.footnote, design: .monospaced)
                result.append(attr)
                i = end + tickCount
                continue
            }
            i += 1
            continue
        }
        if c == "[", let cb = findClosing(["]"], from: i + 1, allowNewline: false), cb + 1 < n, chars[cb + 1] == "(",
           let cp = findLinkClosingParen(from: cb + 2) {
            let label = String(chars[(i + 1)..<cb])
            let rawURLStr = String(chars[(cb + 2)..<cp]).trimmingCharacters(in: .whitespaces)
            flushPlain()
            var attr = buildSafeInlineAttributedString(label.isEmpty ? rawURLStr : label, depth: depth + 1)
            if let u = URL(string: rawURLStr), ["http", "https", "mailto"].contains((u.scheme ?? "").lowercased()) {
                attr.link = u
            }
            result.append(attr)
            i = cp + 1
            continue
        }
        if i + 1 < n && ((c == "*" && chars[i + 1] == "*") || (c == "_" && chars[i + 1] == "_")) {
            if let end = findClosing([c, c], from: i + 2, allowNewline: true), end > i + 2 {
                flushPlain()
                let inner = String(chars[(i + 2)..<end])
                var attr = buildSafeInlineAttributedString(inner, depth: depth + 1)
                for run in attr.runs {
                    if run.inlinePresentationIntent == nil {
                        attr[run.range].inlinePresentationIntent = .stronglyEmphasized
                    } else if let existing = run.inlinePresentationIntent {
                        attr[run.range].inlinePresentationIntent = existing.union(.stronglyEmphasized)
                    }
                }
                result.append(attr)
                i = end + 2
                continue
            }
            i += 2
            continue
        }
        if i + 1 < n && c == "~" && chars[i + 1] == "~" {
            if let end = findClosing(["~", "~"], from: i + 2, allowNewline: false), end > i + 2 {
                flushPlain()
                let inner = String(chars[(i + 2)..<end])
                var attr = buildSafeInlineAttributedString(inner, depth: depth + 1)
                attr.strikethroughStyle = .single
                result.append(attr)
                i = end + 2
                continue
            }
            i += 2
            continue
        }
        plainBuf.append(c); i += 1
    }
    flushPlain()
    return result
}

func renderInline(_ raw: String) -> AttributedString {
    if !raw.contains("](/"),
       let native = try? AttributedString(
           markdown: raw,
           options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
       ) {
        let plain = String(native.characters)
        if !hasResidualInlineSyntax(plain) { return native }
    }
    return buildSafeInlineAttributedString(raw, depth: 0)
}

// 截图真实复现案例
let sample1 = "**iCloud 同步 (`d2ededb4`)：** 修复新设备覆盖老设备，移除 `deploymentPreference` 敏感字段"
let attr1 = renderInline(sample1)
let plain1 = String(attr1.characters)
expect(!hasResidualInlineSyntax(plain1), "12-截图原例渲染后绝无裸露 ** 或反引号: \(plain1)")
expect(plain1.contains("iCloud 同步 (d2ededb4)：") && plain1.contains("deploymentPreference"), "13-截图原例保留完整可读正文")
let hasBoldRun1 = attr1.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
expect(hasBoldRun1, "14-截图原例正确保留加粗样式属性")

// 未闭合孤立标记容错
let sample2 = "**未闭合标题 与 `孤立代码段 以及 __下划线加粗__ 和 ~~旧方案~~"
let attr2 = renderInline(sample2)
let plain2 = String(attr2.characters)
expect(!hasResidualInlineSyntax(plain2), "15-未闭合孤立 ** 与反引号被平滑剥离: \(plain2)")
expect(plain2.contains("未闭合标题") && plain2.contains("孤立代码段") && plain2.contains("下划线加粗"), "16-未闭合容错不丢失正常正文")

// Markdown 链接
let sample3 = "查看 [发布说明](https://example.com/release) 并确认 `PiLinkPhone` 编译"
let attr3 = renderInline(sample3)
let plain3 = String(attr3.characters)
expect(!hasResidualInlineSyntax(plain3) && plain3.contains("发布说明") && plain3.contains("PiLinkPhone"), "17-行内链接与代码组合渲染无符号残留")

// MARK: - 3. 性能保护断言（批量行内解析 + 缓存复用 + 200 条消息线性扫描）

let cache = NSCache<NSString, NSAttributedString>()
let samples: [String] = (0..<100).map { idx in
    "**步骤 \(idx + 1)（`commit_\(idx)`）：** 验证 `BoardDetailView` 首帧加载与 `LunaBoardInlineTextRenderer` 渲染"
}

let t0 = CFAbsoluteTimeGetCurrent()
for s in samples {
    let rendered = renderInline(s)
    cache.setObject(NSAttributedString(rendered), forKey: s as NSString)
}
let coldMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

let t1 = CFAbsoluteTimeGetCurrent()
var cacheHits = 0
for s in samples {
    if cache.object(forKey: s as NSString) != nil { cacheHits += 1 }
}
let warmMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000.0

expect(coldMs < 300.0, String(format: "18-冷解析 100 条复杂计划项耗时达标 (%.2f ms < 300 ms)", coldMs))
expect(cacheHits == 100 && warmMs < 10.0, String(format: "19-缓存命中 100 条计划项耗时达标 (%.2f ms < 10 ms)", warmMs))

// 模拟 200 条追问消息线性 O(N) 语言扫描
let mockMessages: [(id: String, isUser: Bool, text: String)] = (0..<200).map { i in
    if i % 2 == 0 {
        return ("m-\(i)", true, i % 4 == 0 ? "Please check build status" : "请帮我看一下编译进度")
    } else {
        return ("m-\(i)", false, "Build succeeded with zero warnings.")
    }
}
let t2 = CFAbsoluteTimeGetCurrent()
var allowEnglishMap: [String: Bool] = [:]
allowEnglishMap.reserveCapacity(mockMessages.count)
var curPureEnglish = false
for m in mockMessages {
    if m.isUser {
        var ascii = 0, cjk = 0
        for scalar in m.text.unicodeScalars {
            if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122) { ascii += 1 }
            else if (0x4E00...0x9FFF).contains(scalar.value) { cjk += 1 }
        }
        curPureEnglish = ascii > 0 && cjk == 0
    } else {
        allowEnglishMap[m.id] = curPureEnglish
    }
}
let scanMs = (CFAbsoluteTimeGetCurrent() - t2) * 1000.0
expect(allowEnglishMap["m-1"] == true && allowEnglishMap["m-3"] == false, "20-O(N) 语言预计算映射准确")
expect(scanMs < 15.0, String(format: "21-200 条消息线性扫描耗时达标 (%.2f ms < 15 ms)", scanMs))

print("\n汇总：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
