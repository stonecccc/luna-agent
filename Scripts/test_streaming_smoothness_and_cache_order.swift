#!/usr/bin/env swift
import Foundation

// 回归单测：流式输出丝滑优化（SSE trailing timer 防憋尾字、60/120Hz 自适应吐字策略、安全增量清洗切分）
// 与 ChatLocalCache 单调序号防并发旧快照覆盖。
// 直接从生产源码抽取核心逻辑编译运行，确保 100% 同源。
// 运行方式：swift Scripts/test_streaming_smoothness_and_cache_order.swift

let fm = FileManager.default
let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取生产源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

func extractMarkedBlock(from source: String, begin: String, end: String, label: String) -> String {
    guard let s = source.range(of: begin),
          let e = source.range(of: end),
          s.upperBound < e.lowerBound else {
        fputs("❌ 未找到标记 \(begin) ... \(end) (\(label))\n", stderr)
        exit(1)
    }
    return String(source[s.upperBound..<e.lowerBound])
}

let sseSource = readSource("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift")
let coalescerCore = extractMarkedBlock(
    from: sseSource,
    begin: "// BEGIN_SSE_DELTA_COALESCER_CORE",
    end: "// END_SSE_DELTA_COALESCER_CORE",
    label: "LunaSSEDeltaCoalescer"
)

let storeSource = readSource("Sources/Stores/LunaMausBotStore.swift")
let pacerCore = extractMarkedBlock(
    from: storeSource,
    begin: "// BEGIN_STREAM_PACER_CORE",
    end: "// END_STREAM_PACER_CORE",
    label: "LunaStreamPacerPolicy"
)

let cacheSource = readSource("Sources/Core/Persistence/ChatLocalCache.swift")
let writerCore = extractMarkedBlock(
    from: cacheSource,
    begin: "// BEGIN_CHAT_LOCAL_CACHE_WRITER_CORE",
    end: "// END_CHAT_LOCAL_CACHE_WRITER_CORE",
    label: "DebouncedDiskWriter"
)

// 源码静态护栏检查
let chatViewSource = readSource("Sources/Features/Chat/MausBotChatView.swift")
let chatActionsSource = readSource("Sources/Features/Chat/MausBotChatView+WorkspaceAndActions.swift")
let markdownViewSource = readSource("Sources/Features/Chat/LunaMarkdownView.swift")
let healthSource = readSource("Sources/Features/PersonalAssistant/Services/LunaHealthManager_ScoringAndAI.swift")
let watchDiarySource = readSource("Sources/Features/PersonalAssistant/Services/LunaWatchDiaryManager.swift")

var staticPassed = 0
var staticFailed = 0
func expectStatic(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("✅ PASS [\(name)]")
        staticPassed += 1
    } else {
        fputs("❌ FAIL [\(name)] \(detail)\n", stderr)
        staticFailed += 1
    }
}

expectStatic("流式贴底由隔离气泡 LunaActiveStreamingBubbleRow 内部节流回调驱动（不唤醒外层聊天页）",
             !chatViewSource.contains(".onChange(of: threadState.activeStreamBubble.displayedCharCount)")
                && chatActionsSource.contains("onStreamingTick"))
expectStatic("MausBotChatView 下拉查看历史立即解除贴底锁不抢手势",
             chatViewSource.contains("value.translation.height > 12") && chatViewSource.contains("isNearBottom = false"))
expectStatic("LunaMarkdownView 流式末段跳过 NSCache 写入防缓存污染",
             markdownViewSource.contains("cacheResult: !isStreamingTail"))
expectStatic("健康分析与语音日记报错文案彻底清除已删菜单「连接与中转站」",
             !healthSource.contains("连接与中转站") && !watchDiarySource.contains("连接与中转站"))

let harness = """
import Foundation

\(coalescerCore)

\(pacerCore)

\(writerCore)

actor FlushRecorder {
    var batches: [[String: LunaSSEDeltaChunk]] = []
    func record(_ batch: [String: LunaSSEDeltaChunk]) {
        batches.append(batch)
    }
    func allText(for key: String) -> String {
        batches.compactMap { $0[key]?.text }.joined()
    }
    func count() -> Int { batches.count }
    func snapshot(for key: String) -> (count: Int, text: String) {
        (batches.count, batches.compactMap { $0[key]?.text }.joined())
    }
}

@main
struct StreamingSmoothnessAndCacheOrderTestRunner {
    static var passed = 0
    static var failed = 0

    static func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("✅ PASS [\\(name)]")
            passed += 1
        } else {
            fputs("❌ FAIL [\\(name)] \\(detail)\\n", stderr)
            failed += 1
        }
    }

    static func waitUntil(timeoutMs: Int = 1000, pollIntervalMs: Int = 10, _ condition: @escaping () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(timeoutMs))
        while true {
            if await condition() { return true }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(pollIntervalMs))
        }
    }

    static func main() async {
        // MARK: 1. SSE Delta Coalescer 测试
        do {
            let recorder = FlushRecorder()
            let coalescer = LunaSSEDeltaCoalescer(windowMs: 30) { batch in
                await recorder.record(batch)
            }

            // 1.1 首帧 0ms 立即刷出，不等窗口
            await coalescer.enqueue(threadIdKey: "t1", text: "你", turnId: "turn-1", mdName: nil)
            let afterFirst = await recorder.count()
            let firstText = await recorder.allText(for: "t1")
            expect("SSE 首帧 0ms 立即直刷无延迟", afterFirst == 1 && firstText == "你", "count=\\(afterFirst) text=\\(firstText)")

            // 1.2 窗口内连续追加后模型停顿 -> trailing timer 自动刷出尾字，不憋字
            await coalescer.enqueue(threadIdKey: "t1", text: "好", turnId: "turn-1", mdName: nil)
            await coalescer.enqueue(threadIdKey: "t1", text: "呀", turnId: "turn-1", mdName: nil)
            let beforeTimer = await recorder.count()
            expect("窗口内短突发明确合并暂存", beforeTimer == 1, "count=\\(beforeTimer)")

            _ = await waitUntil(timeoutMs: 1000) {
                let snap = await recorder.snapshot(for: "t1")
                return snap.count >= 2 && snap.text == "你好呀"
            }
            let snapAfterTimer = await recorder.snapshot(for: "t1")
            expect("模型停顿后 trailing timer 自动刷出尾字不憋住", snapAfterTimer.count == 2 && snapAfterTimer.text == "你好呀", "count=\\(snapAfterTimer.count) text=\\(snapAfterTimer.text)")

            // 1.3 换 turnId 时立即刷出上一轮再缓冲新一轮
            await coalescer.enqueue(threadIdKey: "t1", text: "A", turnId: "turn-2", mdName: nil)
            await coalescer.enqueue(threadIdKey: "t1", text: "B", turnId: "turn-2", mdName: nil)
            await coalescer.enqueue(threadIdKey: "t1", text: "C", turnId: "turn-3", mdName: nil)
            await coalescer.flushNow()
            let finalText = await recorder.allText(for: "t1")
            expect("换 turnId 与显式 flushNow 完整保序无丢失", finalText == "你好呀ABC", "got=\\(finalText)")
        }

        // MARK: 2. 60/120Hz 自适应吐字策略测试
        do {
            var carry60: Double = 0
            let smallStep = LunaStreamPacerPolicy.computeRevealStep(backlog: 3, dt: 1.0 / 60.0, fractionalCarry: &carry60)
            expect("60Hz 小积压匀速释放 1-2 字", smallStep >= 1 && smallStep <= 2, "step=\\(smallStep)")

            var carryBig: Double = 0
            let bigStep = LunaStreamPacerPolicy.computeRevealStep(backlog: 120, dt: 1.0 / 60.0, fractionalCarry: &carryBig)
            expect("60Hz 大积压自动加速追赶不掉队", bigStep >= 18 && bigStep <= 25, "step=\\(bigStep)")

            // 120Hz ProMotion 小积压靠 fractionalCarry 连续推进，不卡死在 0
            var carry120: Double = 0
            var revealed120 = 0
            var remaining = 10
            for _ in 0..<20 {
                let s = LunaStreamPacerPolicy.computeRevealStep(backlog: remaining, dt: 1.0 / 120.0, fractionalCarry: &carry120)
                revealed120 += s
                remaining -= s
            }
            expect("120Hz ProMotion 小数结转流畅吐完无卡死", remaining == 0 && revealed120 == 10, "rem=\\(remaining) rev=\\(revealed120)")

            var carryFinish: Double = 0
            let finishStep = LunaStreamPacerPolicy.computeRevealStep(backlog: 47, dt: 1.0 / 60.0, fractionalCarry: &carryFinish, isFinishing: true)
            expect("流收尾 isFinishing 一次性释放全部余字", finishStep == 47, "step=\\(finishStep)")
        }

        // MARK: 3. 安全增量清洗边界切分测试
        do {
            let normal = "第一段已完成。\\n\\n第二段正在吐"
            let split1 = LunaStreamPacerPolicy.safeStableCleaningSplit(normal)
            expect("普通段落按空行正确切分稳定前缀与尾部",
                   split1?.stablePrefix == "第一段已完成。\\n\\n" && split1?.tail == "第二段正在吐",
                   "got=\\(String(describing: split1))")

            let insideCode = "```swift\\nlet a = 1\\n\\nlet b = 2"
            let split2 = LunaStreamPacerPolicy.safeStableCleaningSplit(insideCode)
            expect("未闭合代码块内的空行不误切分", split2 == nil, "got=\\(String(describing: split2))")

            let unclosedThink = "<think>正在推理\\n\\n还没结束"
            let split3 = LunaStreamPacerPolicy.safeStableCleaningSplit(unclosedThink)
            expect("未闭合 <think> 块不提前冻结前缀", split3 == nil, "got=\\(String(describing: split3))")

            let closedThink = "<think>推理完</think>\\n\\n正式回答第一段\\n\\n正式回答第二段"
            let split4 = LunaStreamPacerPolicy.safeStableCleaningSplit(closedThink)
            expect("已闭合 <think> 后的段落正常切分冻结",
                   split4 != nil && split4!.tail == "正式回答第二段",
                   "got=\\(String(describing: split4))")
        }

        // MARK: 4. ChatLocalCache 单调递增序号防并发覆盖测试
        do {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("luna-cache-order-test-\\(UUID().uuidString)", isDirectory: true)
            let threadsDir = tmpDir.appendingPathComponent("threads", isDirectory: true)
            let collabDir = tmpDir.appendingPathComponent("collab", isDirectory: true)
            let targetFile = threadsDir.appendingPathComponent("t-order.json")
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let writer = DebouncedDiskWriter(debounce: .milliseconds(30))

            // 4.1 极端并发乱序：新快照 seq=2 先到达，旧快照 seq=1 后到达 -> 必须拒绝 seq=1
            let accepted2 = await writer.schedule(key: "thread:t-order", sequence: 2, dir: threadsDir, fileURL: targetFile) {
                Data("{\\"version\\":2}".utf8)
            }
            let accepted1 = await writer.schedule(key: "thread:t-order", sequence: 1, dir: threadsDir, fileURL: targetFile) {
                Data("{\\"version\\":1}".utf8)
            }
            _ = await waitUntil(timeoutMs: 1000) {
                ((try? String(contentsOf: targetFile, encoding: .utf8)) ?? "") == "{\\"version\\":2}"
            }
            let diskText = (try? String(contentsOf: targetFile, encoding: .utf8)) ?? ""
            expect("并发乱序写入：旧序号 seq=1 被拒绝，磁盘保留新快照 v2",
                   accepted2 && !accepted1 && diskText == "{\\"version\\":2}",
                   "acc2=\\(accepted2) acc1=\\(accepted1) disk=\\(diskText)")

            // 4.2 clearAll(seq=10) 之后迟到的旧写入 seq=9 必须被拦截；后续新写入 seq=11 正常落盘
            await writer.clearAll(sequence: 10, root: tmpDir, threads: threadsDir, collabGroups: collabDir)
            let accepted9 = await writer.schedule(key: "thread:t-order", sequence: 9, dir: threadsDir, fileURL: targetFile) {
                Data("{\\"version\\":9}".utf8)
            }
            let resurrected = await waitUntil(timeoutMs: 1000) {
                FileManager.default.fileExists(atPath: targetFile.path)
            }
            let existsAfterStale = resurrected || FileManager.default.fileExists(atPath: targetFile.path)
            expect("清空缓存后迟到的旧写入 seq=9 被拦截不复活", !accepted9 && !existsAfterStale, "acc9=\\(accepted9) exists=\\(existsAfterStale)")

            let accepted11 = await writer.schedule(key: "thread:t-order", sequence: 11, dir: threadsDir, fileURL: targetFile) {
                Data("{\\"version\\":11}".utf8)
            }
            _ = await waitUntil(timeoutMs: 1000) {
                ((try? String(contentsOf: targetFile, encoding: .utf8)) ?? "") == "{\\"version\\":11}"
            }
            let diskText11 = (try? String(contentsOf: targetFile, encoding: .utf8)) ?? ""
            expect("清空缓存后新序号 seq=11 正常落盘", accepted11 && diskText11 == "{\\"version\\":11}", "disk=\\(diskText11)")
        }

        print("\\n=== 运行时单测汇总：\\(passed) 通过 / \\(failed) 失败 ===")
        if failed > 0 { exit(1) }
    }
}
"""

let tmpDir = fm.temporaryDirectory.appendingPathComponent("luna-stream-cache-test-\(UUID().uuidString)", isDirectory: true)
try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let srcFile = tmpDir.appendingPathComponent("main.swift")
let binFile = tmpDir.appendingPathComponent("runner")
try harness.write(to: srcFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", srcFile.path, "-o", binFile.path]
let compileErr = Pipe()
compile.standardError = compileErr
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    let errText = String(data: compileErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("❌ 编译流式与缓存顺序单测失败:\n\(errText)\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binFile
try run.run()
run.waitUntilExit()

print("=== 静态护栏汇总：\(staticPassed) 通过 / \(staticFailed) 失败 ===")
if staticFailed > 0 || run.terminationStatus != 0 {
    exit(1)
}
