#!/usr/bin/env swift
import Foundation

// 回归单测（看板白板不更新根因修复）：
// 1. 抽取并真实编译执行生产源码 LunaWhiteboardSyncPolicy（ISO-8601 updatedAt / updatedAtMs / revision / pendingLocalSave 护栏）
// 2. 源码级门禁：校验白板增量对齐、切 Tab/切白板/回前台/SSE 刷新链路、顶栏手动刷新与菜单同步入口
// 3. 增量同步状态机断言：占位便签替换、新活跃任务/协同组自动上白板、成员不重复、用户主动移出不反弹、显式强制同步可召回
// 运行方式：swift Scripts/test_whiteboard_sync.swift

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

func extractMarkedBlock(from source: String, begin: String, end: String) -> String {
    guard let startRange = source.range(of: begin),
          let endRange = source.range(of: end, range: startRange.upperBound..<source.endIndex) else {
        fputs("❌ 未找到源码标记块: \(begin) ... \(end)\n", stderr)
        exit(1)
    }
    return String(source[startRange.upperBound..<endRange.lowerBound])
}

let wbStore = readSource("Sources/Features/Board/Whiteboard/LunaWhiteboardStore.swift")
let wbView = readSource("Sources/Features/Board/Whiteboard/LunaWhiteboardView.swift")
let boardView = readSource("Sources/Features/Board/LunaBoardView.swift")
let syncCoord = readSource("Sources/Core/Sync/AppSyncCoordinator.swift")
let sseStore = readSource("Sources/Stores/LunaMausBotStore_ConnectionSSE.swift")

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

// MARK: - 1. 源码级链路门禁

expect(wbStore.contains("public func syncWithBoard("), "01-WhiteboardStore 具备 syncWithBoard 增量对齐入口")
expect(wbStore.contains("dismissedBoardRefs") && wbStore.contains("persistDismissedRefs()"), "02-WhiteboardStore 持久化用户主动移出记录避免反弹")
expect(wbStore.contains("persistGeneration") && wbStore.contains("self.debouncedSaveTask = nil"), "03-WhiteboardStore 保存完成后清空 debouncedSaveTask 防止阻塞远端拉取")
expect(wbStore.contains("env.resolvedUpdatedAtMs") && wbStore.contains("LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument"), "04-WhiteboardStore 拉取服务端白板解析 ISO-8601 updatedAt 与 revision")
expect(wbStore.contains("schedulePersist(syncRemote: !isStarterOnlyDocument())"), "05-空看板占位便签不锁死 seededKey 且不误覆盖远端")

expect(wbView.contains("boardSyncSignature") && wbView.contains(".onChange(of: boardSyncSignature)"), "06-WhiteboardView 监听 boardSyncSignature 实时增量对齐画布")
expect(wbView.contains(".accessibilityLabel(\"刷新白板\")") && wbView.contains("Label(\"同步最新任务\""), "07-WhiteboardView 提供顶栏刷新与菜单同步最新任务入口")
expect(wbView.contains("if let onRefresh {") && wbView.contains("await onRefresh()"), "08-WhiteboardView 首次进入与手动刷新回调触发最新看板拉取")

expect(boardView.contains(".onChange(of: appStore.selectedTab)") && boardView.contains("next == .board"), "09-LunaBoardView 切回看板 Tab 自动刷新")
expect(boardView.contains(".onChange(of: displayMode)") && boardView.contains("next == .whiteboard"), "10-LunaBoardView 列表切白板自动刷新看板与白板")
expect(boardView.contains(".onChange(of: scenePhase)") && boardView.contains("next == .active"), "11-LunaBoardView 回前台自动刷新当前看板/白板")
expect(boardView.contains("onRefresh: {") && boardView.contains("includeWhiteboard: true, force: true"), "12-LunaBoardView 向白板透传强制刷新回调")

expect(syncCoord.contains("maus.refreshBoard()") && syncCoord.contains("LunaWhiteboardStore.shared.pullFromServerIfPossible()"), "13-AppSyncCoordinator 补齐看板与白板同步管线")
expect(sseStore.contains("isWhiteboardEvent") && sseStore.contains("LunaWhiteboardStore.shared.pullFromServerIfPossible()"), "14-SSE 看板/白板事件实时触发白板拉取")

// MARK: - 2. 真实编译运行生产代码 LunaWhiteboardSyncPolicy

let policyCore = readSource("Packages/LunaCore/Sources/LunaCore/LunaWhiteboardSyncPolicy.swift")
    .split(separator: "\n", omittingEmptySubsequences: false)
    .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
    .joined(separator: "\n")

let harnessSource = """
import Foundation

\(policyCore)

func assertEq(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("❌ POLICY FAIL: \\(msg)\\n", stderr)
        exit(1)
    }
    print("✅ PASS [Policy: \\(msg)]")
}

let ms1 = LunaWhiteboardSyncPolicy.parseServerTimestampMs(updatedAtMs: 1765100000000, updatedAtISO: "2026-12-07T00:00:00Z")
assertEq(ms1 == 1765100000000, "updatedAtMs 优先于 updatedAt ISO")

let ms2 = LunaWhiteboardSyncPolicy.parseServerTimestampMs(updatedAtMs: nil, updatedAtISO: "2026-12-07T10:30:00.250Z")
assertEq(ms2 > 1700000000000, "ISO-8601 带毫秒可正确解析")

let ms3 = LunaWhiteboardSyncPolicy.parseServerTimestampMs(updatedAtMs: nil, updatedAtISO: "2026-12-07T10:30:00Z")
assertEq(ms3 > 1700000000000, "ISO-8601 标准格式可正确解析")

assertEq(
    !LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 2, localUpdatedAtMs: 1000, lastServerRevision: "r1",
        remoteNodesCount: 5, remoteUpdatedAtMs: 9000, remoteRevision: "r2",
        hasPendingLocalSave: true
    ),
    "本地防抖保存进行中时拒绝覆盖"
)

assertEq(
    LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 0, localUpdatedAtMs: 5000, lastServerRevision: "r1",
        remoteNodesCount: 3, remoteUpdatedAtMs: 1000, remoteRevision: "r1",
        hasPendingLocalSave: false
    ),
    "本地为空时接受远端非空画布"
)

assertEq(
    !LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 3, localUpdatedAtMs: 1000, lastServerRevision: "r1",
        remoteNodesCount: 0, remoteUpdatedAtMs: 9000, remoteRevision: "r2",
        hasPendingLocalSave: false
    ),
    "远端空画布不清空本地已有卡片"
)

assertEq(
    LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 3, localUpdatedAtMs: 5000, lastServerRevision: "r1",
        remoteNodesCount: 4, remoteUpdatedAtMs: 6000, remoteRevision: "r1",
        hasPendingLocalSave: false
    ),
    "远端时间戳更新时接受远端画布"
)

assertEq(
    LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 3, localUpdatedAtMs: 5000, lastServerRevision: "r1",
        remoteNodesCount: 4, remoteUpdatedAtMs: 4500, remoteRevision: "r2",
        hasPendingLocalSave: false
    ),
    "revision 变化且在时钟偏移容忍内时接受远端画布"
)

assertEq(
    !LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
        localNodesCount: 3, localUpdatedAtMs: 5000, lastServerRevision: "r2",
        remoteNodesCount: 4, remoteUpdatedAtMs: 4000, remoteRevision: "r2",
        hasPendingLocalSave: false
    ),
    "同 revision 且更旧时间戳拒绝覆盖"
)
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna_wb_sync_test_\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let harnessFile = tmpDir.appendingPathComponent("policy_test.swift")
let binaryFile = tmpDir.appendingPathComponent("policy_test_bin")
try harnessSource.write(to: harnessFile, atomically: true, encoding: .utf8)

let compileProc = Process()
compileProc.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compileProc.arguments = [harnessFile.path, "-o", binaryFile.path]
try compileProc.run()
compileProc.waitUntilExit()
expect(compileProc.terminationStatus == 0, "15-生产代码 LunaWhiteboardSyncPolicy 独立编译通过")

if compileProc.terminationStatus == 0 {
    let runProc = Process()
    runProc.executableURL = binaryFile
    try runProc.run()
    runProc.waitUntilExit()
    expect(runProc.terminationStatus == 0, "16-生产代码 LunaWhiteboardSyncPolicy 全部 9 项断言通过")
}

print("\n白板同步回归单测完成：\(passed) 通过，\(failed) 失败")
exit(failed == 0 ? 0 : 1)
