import Foundation

final class MockProcessHandle: LunaManagedProcessHandle, @unchecked Sendable {
    let processIdentifier: Int32
    private let lock = NSLock()
    private var running: Bool
    private(set) var terminateCallCount = 0

    init(pid: Int32, initiallyRunning: Bool = true) {
        self.processIdentifier = pid
        self.running = initiallyRunning
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func crash() {
        lock.lock()
        running = false
        lock.unlock()
    }

    func terminateGracefully() {
        lock.lock()
        running = false
        terminateCallCount += 1
        lock.unlock()
    }
}

final class LaunchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    var requests: [LunaManagedProcessLaunchRequest] = []
    var handles: [MockProcessHandle] = []

    func record(_ req: LunaManagedProcessLaunchRequest, initiallyRunning: Bool = true) -> MockProcessHandle {
        lock.lock()
        defer { lock.unlock() }
        requests.append(req)
        let handle = MockProcessHandle(pid: Int32(40000 + requests.count), initiallyRunning: initiallyRunning)
        handles.append(handle)
        return handle
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return requests.count
    }

    var lastRequest: LunaManagedProcessLaunchRequest? {
        lock.lock()
        defer { lock.unlock() }
        return requests.last
    }
}

@main
struct TestStandaloneEnginePhase2 {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func makeAllPassingReport(version: String, botCount: Int, readyEngineCount: Int) -> LunaHealthProbeReport {
        LunaHealthProbeReport(
            items: LunaHealthProbeKind.allCases.map {
                LunaHealthProbeItem(kind: $0, passed: true, detail: "正常", latencyMs: 12)
            },
            serverVersion: version,
            botCount: botCount,
            readyEngineCount: readyEngineCount,
            elapsedMs: 40
        )
    }

    static func makeFailingReport(failingKind: LunaHealthProbeKind) -> LunaHealthProbeReport {
        LunaHealthProbeReport(
            items: LunaHealthProbeKind.allCases.map { kind in
                LunaHealthProbeItem(
                    kind: kind,
                    passed: kind != failingKind,
                    detail: kind == failingKind ? "未通过" : "正常",
                    latencyMs: 15
                )
            },
            serverVersion: nil,
            botCount: 0,
            readyEngineCount: 0,
            elapsedMs: 50
        )
    }

    static func createFakeSlotSeed(at dir: URL, version: String, fm: FileManager) throws {
        let pkgDir = dir.appendingPathComponent("node_modules/openmausbot", isDirectory: true)
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        try "{\"name\":\"openmausbot\",\"version\":\"\(version)\"}"
            .write(to: pkgDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "#!/usr/bin/env node\nconsole.log('mock \(version)');\n"
            .write(to: pkgDir.appendingPathComponent("cli.js"), atomically: true, encoding: .utf8)
    }

    static func createFakeNodeBinary(at embeddedNodeRoot: URL, fm: FileManager) throws {
        let binDir = embeddedNodeRoot.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        let nodeBin = binDir.appendingPathComponent("node")
        try "#!/bin/sh\necho v24.23.0\n".write(to: nodeBin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nodeBin.path)
    }

    static func assertZeroJargon(_ text: String, context: String) {
        let forbidden = ["HTTP", "JSON", "Daemon", "Runtime", "stderr", "stdout", "exit code", "Node ", "Port "]
        for token in forbidden {
            assertTrue(
                !text.localizedCaseInsensitiveContains(token),
                "User-facing copy (\(context)) must not contain technical jargon '\(token)': \(text)"
            )
        }
    }

    static func main() async {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("luna-phase2-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let supportRoot = tempRoot.appendingPathComponent("AppSupport/LunaAgent", isDirectory: true)
        let homeRoot = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let embeddedNodeRoot = tempRoot.appendingPathComponent("EmbeddedNode", isDirectory: true)
        try! fm.createDirectory(at: homeRoot, withIntermediateDirectories: true)
        try! createFakeNodeBinary(at: embeddedNodeRoot, fm: fm)

        let layout = LunaStandaloneZoneLayout(
            appSupportRoot: supportRoot,
            homeDirectory: homeRoot,
            embeddedRuntimeRoot: embeddedNodeRoot
        )
        let slotManager = LunaEngineSlotManager(layout: layout, fileManager: fm)

        // Prepare two staged slot seeds: 0.1.199 (stable) and 0.1.200 (candidate that fails probes)
        let seedStable = tempRoot.appendingPathComponent("seed-0.1.199", isDirectory: true)
        let seedBroken = tempRoot.appendingPathComponent("seed-0.1.200", isDirectory: true)
        try! createFakeSlotSeed(at: seedStable, version: "0.1.199", fm: fm)
        try! createFakeSlotSeed(at: seedBroken, version: "0.1.200", fm: fm)

        let v1 = try! slotManager.stageSlot(from: seedStable)
        let v2 = try! slotManager.stageSlot(from: seedBroken)
        assertTrue(v1 == "0.1.199" && v2 == "0.1.200", "Staged slot versions match package.json")
        try! slotManager.activateSlot(version: v1)
        assertTrue(slotManager.resolvedCurrentSlotVersion() == "0.1.199", "Initial active slot is 0.1.199")

        // ============================================================
        // Scenario 1: Fresh install user (no ~/.openmausbot) -> managedFresh + 6 probes pass + 0 engines
        // ============================================================
        let freshRecorder = LaunchRecorder()
        let freshSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { LunaExternalEngineProbeResult(isHealthy: false, port: $0) },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                },
                healthProber: LunaEngineHealthProber { _, alive, _ in
                    assertTrue(alive(), "Managed process should be alive during fresh boot probes")
                    return makeAllPassingReport(version: "0.1.199", botCount: 1, readyEngineCount: 0)
                },
                processLauncher: { req in
                    freshRecorder.record(req)
                },
                rollbackWindowSeconds: 1.0,
                probePollIntervalMilliseconds: 30
            )
        }

        // Verify concurrent bootOrTakeOver calls coalesce and only launch ONE process (no port race)
        async let bootA = freshSupervisor.bootOrTakeOver(port: 8799)
        async let bootB = freshSupervisor.bootOrTakeOver(port: 8799)
        let (stateA, stateB) = await (bootA, bootB)
        assertTrue(stateA == stateB, "Concurrent bootOrTakeOver calls return identical state")
        assertTrue(freshRecorder.count == 1, "Concurrent bootOrTakeOver must spawn only 1 process, got \(freshRecorder.count)")
        assertTrue(
            stateA == .runningManaged(port: 8799, slotVersion: "0.1.199", dataMode: .managedFresh, botCount: 1, readyEngineCount: 0),
            "Fresh install enters runningManaged with managedFresh & readyEngineCount=0"
        )
        assertTrue(
            freshRecorder.lastRequest?.dataDirectory == layout.managedDataDirectory,
            "Fresh install OMB_DATA_DIR must point to Zone 3 managedDataDirectory"
        )
        assertTrue(
            freshRecorder.lastRequest?.nodeExecutable == layout.embeddedNodeExecutable,
            "Managed process must use embedded static Node 24 executable"
        )
        assertZeroJargon(stateA.humanSummary, context: "fresh runningManaged")

        // ============================================================
        // Scenario 2: Hot-switch to broken slot 0.1.200 -> fails 6 probes -> auto-rollbacks within 3s!
        // ============================================================
        // Create a dummy config.json in managedDataDirectory to verify Zone 4 pre-upgrade backup
        let managedConfig = layout.managedDataDirectory.appendingPathComponent("config.json")
        try! "{\"demo\":true}".write(to: managedConfig, atomically: true, encoding: .utf8)

        let rollbackRecorder = LaunchRecorder()
        let rollbackSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { LunaExternalEngineProbeResult(isHealthy: false, port: $0) },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                },
                healthProber: LunaEngineHealthProber { _, _, _ in
                    let activeSlot = rollbackRecorder.lastRequest?.slotVersion ?? ""
                    if activeSlot == "0.1.200" {
                        return makeFailingReport(failingKind: .eventStreamReady)
                    }
                    return makeAllPassingReport(version: "0.1.199", botCount: 1, readyEngineCount: 0)
                },
                processLauncher: { req in
                    rollbackRecorder.record(req)
                },
                rollbackWindowSeconds: 0.4,
                probePollIntervalMilliseconds: 40
            )
        }

        let switchStart = Date()
        let rolledState = await rollbackSupervisor.switchToSlotWithAutoRollback(targetVersion: "0.1.200", port: 8799)
        let switchElapsed = Date().timeIntervalSince(switchStart)
        assertTrue(switchElapsed < 3.0, "Auto-rollback must finish well within 3s (actual: \(switchElapsed)s)")
        assertTrue(slotManager.resolvedCurrentSlotVersion() == "0.1.199", "Active slot symlink must roll back to 0.1.199")

        if case let .rolledBack(activeVer, failedVer, reason, port, mode) = rolledState {
            assertTrue(activeVer == "0.1.199", "Rolled back activeVersion is 0.1.199")
            assertTrue(failedVer == "0.1.200", "Rolled back failedVersion is 0.1.200")
            assertTrue(port == 8799 && mode == .managedFresh, "Rolled back port & mode preserved")
            assertZeroJargon(reason, context: "rolledBack reason")
        } else {
            assertTrue(false, "Expected .rolledBack state, got \(rolledState)")
        }

        // Verify Zone 4 pre-upgrade backup snapshot was created without mutating managedDataDirectory
        let backupConfig = layout.backupDirectory(preVersion: "0.1.200").appendingPathComponent("config.json")
        assertTrue(fm.fileExists(atPath: backupConfig.path), "Zone 4 pre-upgrade backup created for config.json")
        assertTrue(
            (try! String(contentsOf: managedConfig, encoding: .utf8)) == "{\"demo\":true}",
            "Original managed config.json untouched"
        )

        // Verify unhealthy 0.1.200 process was terminated gracefully before launching 0.1.199
        assertTrue(rollbackRecorder.handles.count == 2, "Launched candidate then rolled-back stable slot")
        assertTrue(rollbackRecorder.handles[0].terminateCallCount >= 1, "Failed candidate process terminated")
        assertTrue(rollbackRecorder.handles[1].isRunning, "Rolled-back stable slot process is running")

        // Verify one-click recoverEngine() restores clean .runningManaged state
        let recoveredState = await rollbackSupervisor.recoverEngine(port: 8799)
        if case let .runningManaged(port, slotVer, _, _, _) = recoveredState {
            assertTrue(port == 8799 && slotVer == "0.1.199", "One-click recoverEngine restored clean runningManaged")
        } else {
            assertTrue(false, "Expected .runningManaged after recoverEngine, got \(recoveredState)")
        }
        await MainActor.run {
            freshSupervisor.stopManagedEngine()
            rollbackSupervisor.stopManagedEngine()
        }

        // ============================================================
        // Scenario 3: Legacy user with ~/.openmausbot -> in-place zero-loss takeover (OMB_DATA_DIR=~/.openmausbot)
        // ============================================================
        try! fm.createDirectory(at: layout.legacyOpenMausBotDirectory, withIntermediateDirectories: true)
        let legacyBotsFile = layout.legacyOpenMausBotDirectory.appendingPathComponent("bots.json")
        let legacyBotsOriginal = "{\"bots\":[{\"id\":\"b1\"},{\"id\":\"b2\"},{\"id\":\"b3\"}]}"
        try! legacyBotsOriginal.write(to: legacyBotsFile, atomically: true, encoding: .utf8)

        let legacySummary = layout.inspectLegacyDataSummary(fileManager: fm)
        assertTrue(legacySummary.exists && legacySummary.botCount == 3, "Legacy summary detects 3 existing bots read-only")
        let resolvedData = layout.resolveActiveDataDirectory(fileManager: fm)
        assertTrue(
            resolvedData.mode == .inPlaceLegacy && resolvedData.url == layout.legacyOpenMausBotDirectory,
            "Legacy ~/.openmausbot must be attached in-place"
        )

        let legacyRecorder = LaunchRecorder()
        let legacySupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { LunaExternalEngineProbeResult(isHealthy: false, port: $0) },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                },
                healthProber: LunaEngineHealthProber { _, _, expectedMinBots in
                    assertTrue(expectedMinBots == 3, "Legacy takeover must pass expectedMinBots=3 to botsReadable probe")
                    return makeAllPassingReport(version: "0.1.199", botCount: 3, readyEngineCount: 2)
                },
                processLauncher: { req in
                    legacyRecorder.record(req)
                },
                rollbackWindowSeconds: 1.0,
                probePollIntervalMilliseconds: 30
            )
        }

        let legacyState = await legacySupervisor.bootOrTakeOver(port: 8799)
        assertTrue(
            legacyState == .runningManaged(port: 8799, slotVersion: "0.1.199", dataMode: .inPlaceLegacy, botCount: 3, readyEngineCount: 2),
            "Legacy user enters runningManaged with inPlaceLegacy and 3 bots"
        )
        assertTrue(
            legacyRecorder.lastRequest?.dataDirectory == layout.legacyOpenMausBotDirectory,
            "Legacy takeover OMB_DATA_DIR must point directly to ~/.openmausbot"
        )
        assertTrue(
            (try! String(contentsOf: legacyBotsFile, encoding: .utf8)) == legacyBotsOriginal,
            "Legacy bots.json must remain byte-for-byte untouched"
        )
        assertZeroJargon(legacyState.humanSummary, context: "legacy runningManaged")
        await MainActor.run { legacySupervisor.stopManagedEngine() }

        // ============================================================
        // Scenario 4: All 6 probe titles & failure summaries pass zero-jargon check
        // ============================================================
        assertTrue(LunaHealthProbeKind.allCases.count == 6, "Exactly 6 startup health probes defined")
        for kind in LunaHealthProbeKind.allCases {
            assertZeroJargon(kind.humanTitle, context: "probe title \(kind.rawValue)")
            let failReport = makeFailingReport(failingKind: kind)
            assertTrue(!failReport.allPassed, "Report with failing \(kind.rawValue) must not pass")
            assertZeroJargon(failReport.plainFailureSummary, context: "failure summary \(kind.rawValue)")
        }

        print("ALL PHASE 2 STANDALONE ENGINE TESTS PASSED")
    }
}
