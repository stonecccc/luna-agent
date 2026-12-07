#!/usr/bin/env swift
import Foundation

// 极致性能优化 Batch 1 客户端核心路径纯函数微基准（200 条消息 + 100 次流式 Markdown delta）
// 用法：swift Scripts/bench_chat_stream_perf.swift

// MARK: - 1. 复现新旧流式 Markdown 块解析对比（整篇重解析 vs 前缀稳定块锁定增量解析）

struct BenchBlock { let id: Int; let kind: String; let text: String }

func parseBlocksNaive(_ raw: String) -> [BenchBlock] {
    let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var out: [BenchBlock] = []
    var buf: [String] = []
    var nextId = 0
    var inFence = false
    func flush() {
        let j = buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !j.isEmpty { out.append(BenchBlock(id: nextId, kind: "p", text: j)); nextId += 1 }
        buf.removeAll(keepingCapacity: true)
    }
    for line in lines {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("```") {
            flush()
            inFence.toggle()
            out.append(BenchBlock(id: nextId, kind: "code", text: t)); nextId += 1
        } else if inFence {
            buf.append(line)
        } else if t.isEmpty {
            flush()
        } else if t.hasPrefix("#") {
            flush()
            out.append(BenchBlock(id: nextId, kind: "h", text: t)); nextId += 1
        } else {
            buf.append(line)
        }
    }
    flush()
    return out
}

func hasDoubleNewlineUTF8(_ text: String) -> Bool {
    var prevNL = false
    for b in text.utf8 {
        if b == 0x0A {
            if prevNL { return true }
            prevNL = true
        } else if b != 0x0D {
            prevNL = false
        }
    }
    return false
}

func parseBlocksFast(_ raw: String) -> [BenchBlock] {
    if !raw.utf8.contains(0x0A) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("```") { return [BenchBlock(id: 0, kind: "code", text: trimmed)] }
        if trimmed.hasPrefix("#") { return [BenchBlock(id: 0, kind: "h", text: trimmed)] }
        return [BenchBlock(id: 0, kind: "p", text: trimmed)]
    }
    var normalized = raw
    if normalized.utf8.contains(0x0D) {
        normalized = normalized.replacingOccurrences(of: "\r\n", with: "\n")
    }
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
    var out: [BenchBlock] = []
    var buf: [Substring] = []
    var nextId = 0
    var inFence = false
    func flush() {
        if !buf.isEmpty {
            let j = buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !j.isEmpty { out.append(BenchBlock(id: nextId, kind: "p", text: j)); nextId += 1 }
            buf.removeAll(keepingCapacity: true)
        }
    }
    for line in lines {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("```") {
            flush(); inFence.toggle(); out.append(BenchBlock(id: nextId, kind: "code", text: t)); nextId += 1
        } else if inFence {
            buf.append(line)
        } else if t.isEmpty {
            flush()
        } else if t.hasPrefix("#") {
            flush(); out.append(BenchBlock(id: nextId, kind: "h", text: t)); nextId += 1
        } else {
            buf.append(line)
        }
    }
    flush()
    return out
}
func splitStableStreamingPrefix(_ text: String) -> (prefix: String, tail: String)? {
    guard text.utf8.count >= 64, hasDoubleNewlineUTF8(text) else { return nil }
    var inFence = false
    var fenceChar: Character = "`"
    var lastSafeSplitIndex: String.Index? = nil
    var lineStart = text.startIndex
    while lineStart < text.endIndex {
        let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
        let line = text[lineStart..<lineEnd]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            let ch = trimmed.first ?? "`"
            if !inFence { inFence = true; fenceChar = ch }
            else if ch == fenceChar { inFence = false }
        } else if !inFence, trimmed.isEmpty, lineStart > text.startIndex {
            let nextStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
            if nextStart < text.endIndex { lastSafeSplitIndex = nextStart }
        }
        if lineEnd == text.endIndex { break }
        lineStart = text.index(after: lineEnd)
    }
    guard let splitIdx = lastSafeSplitIndex, splitIdx > text.startIndex, splitIdx < text.endIndex else { return nil }
    return (String(text[..<splitIdx]), String(text[splitIdx...]))
}

// 构造 20 段已输出的长 Markdown 历史 + 100 次流式 delta 追加
var stableDoc = ""
for i in 1...20 {
    stableDoc += "## 第 \(i) 节 核心分析结论\n\n"
    stableDoc += "这是一段用于压测的中文长段落内容，包含 **加粗结论**、`行内代码` 以及多行说明，确保流式输出后期文本长度达到真实生产水平（段落 #\(i)）。\n\n"
    if i % 5 == 0 {
        stableDoc += "```swift\nlet step\(i) = \(i) * 42\nprint(step\(i))\n```\n\n"
    }
}

let deltas: [String] = (1...100).map { "增量片段\($0)，正在输出最后一段结论内容；" }

// 模拟 200 条历史消息的真实扫描开销（scriptCounts + 数组深比较 + 噪声过滤）
struct MockMsg: Equatable { let id: String; let text: String; let isUser: Bool }
let base200: [MockMsg] = (0..<200).map { MockMsg(id: "m-\($0)", text: "历史消息内容 #\($0) 包含中英文混合测试文本 ABC123 以及一段较长的业务分析摘要用于贴近真实对话长度", isUser: $0 % 2 == 0) }

func scriptCounts(_ s: String) -> (cjk: Int, ascii: Int) {
    var cjk = 0, ascii = 0
    for u in s.unicodeScalars {
        if (0x4E00...0x9FFF).contains(u.value) { cjk += 1 }
        else if (0x41...0x5A).contains(u.value) || (0x61...0x7A).contains(u.value) { ascii += 1 }
    }
    return (cjk, ascii)
}

func hasUTF8Prefix(_ text: String, prefix: String) -> String.Index? {
    let pCount = prefix.utf8.count
    guard pCount > 0, text.utf8.count >= pCount else { return nil }
    guard text.utf8.starts(with: prefix.utf8) else { return nil }
    return text.utf8.index(text.utf8.startIndex, offsetBy: pCount)
}

// --- 旧路径压测：每次 delta 全数组比较 + 200 条语言统计/噪声扫描 + 整篇 Markdown 重解析 ---
let tOldStart = CFAbsoluteTimeGetCurrent()
var oldText = stableDoc
var oldMsgs = base200 + [MockMsg(id: "stream-1", text: oldText, isUser: false)]
var oldChecksum = 0
for d in deltas {
    oldText += d
    var nextMsgs = oldMsgs
    nextMsgs[nextMsgs.count - 1] = MockMsg(id: "stream-1", text: oldText, isUser: false)
    if oldMsgs != nextMsgs { oldMsgs = nextMsgs }
    var englishCount = 0
    for m in oldMsgs where m.isUser {
        let c = scriptCounts(m.text)
        if c.ascii > 0 && c.cjk == 0 { englishCount += 1 }
    }
    let blocks = parseBlocksNaive(oldText)
    oldChecksum &+= oldMsgs.count + englishCount + blocks.count
}
let oldMs = (CFAbsoluteTimeGetCurrent() - tOldStart) * 1000.0

// --- 新路径压测：尾流式气泡物理隔离（零历史数组扫描）+ O(tail) UTF-8 memcmp 前缀锁定增量解析 ---
let tNewStart = CFAbsoluteTimeGetCurrent()
var newText = stableDoc
var cachedStablePrefix = ""
var cachedStableBlocks: [BenchBlock] = []
var newChecksum = 0
for d in deltas {
    newText += d
    let blocks: [BenchBlock]
    if !cachedStablePrefix.isEmpty, let splitIdx = hasUTF8Prefix(newText, prefix: cachedStablePrefix) {
        let remaining = String(newText[splitIdx...])
        let activeTail: String
        if let (addedPrefix, newTail) = splitStableStreamingPrefix(remaining) {
            cachedStablePrefix += addedPrefix
            cachedStableBlocks.append(contentsOf: parseBlocksFast(addedPrefix))
            activeTail = newTail
        } else {
            activeTail = remaining
        }
        blocks = cachedStableBlocks + parseBlocksFast(activeTail)
    } else if let (prefix, tail) = splitStableStreamingPrefix(newText) {
        cachedStablePrefix = prefix
        cachedStableBlocks = parseBlocksFast(prefix)
        blocks = cachedStableBlocks + parseBlocksFast(tail)
    } else {
        blocks = parseBlocksFast(newText)
    }
    newChecksum &+= 201 + blocks.count
}
let newMs = (CFAbsoluteTimeGetCurrent() - tNewStart) * 1000.0

let reductionPct = oldMs > 0 ? ((oldMs - newMs) / oldMs * 100.0) : 0
print(String(format: "[BENCH] 200 msgs + 100 stream deltas | BEFORE: %.2f ms | AFTER: %.2f ms | REDUCTION: %.1f%% (checksums: %d / %d)", oldMs, newMs, reductionPct, oldChecksum, newChecksum))
precondition(reductionPct >= 50.0, "性能提升未达 50% 红线：\(reductionPct)%")
print("[PASS] 客户端流式渲染与隔离微基准达标（提速 \(String(format: "%.1f", reductionPct))% >= 50%）")
