import Foundation
import Darwin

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

    func terminateGracefully() async {
        lock.withLock {
            running = false
            terminateCallCount += 1
        }
    }

    func terminateForAppExit(timeoutSeconds: TimeInterval) {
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

        // ============================================================
        // Scenario 5 (P0-1): Launch spec arguments, OMB_PORT & PATH preservation
        // ============================================================
        let specReq = LunaManagedProcessLaunchRequest(
            nodeExecutable: embeddedNodeRoot.appendingPathComponent("bin/node"),
            entrypointScript: layout.slotDirectory(forVersion: "0.1.199").appendingPathComponent("node_modules/openmausbot/cli.js"),
            workingDirectory: layout.slotDirectory(forVersion: "0.1.199"),
            dataDirectory: layout.managedDataDirectory,
            port: 18799,
            slotVersion: "0.1.199"
        )
        let customUserBin = homeRoot.appendingPathComponent(".local/bin").path
        let launchSpec = LunaEngineSupervisor.buildLaunchSpec(
            for: specReq,
            baseEnvironment: ["PATH": "\(customUserBin):/usr/bin"]
        )
        assertTrue(
            launchSpec.arguments == [
                specReq.entrypointScript.path,
                "serve",
                "--lan",
                "--port", "18799",
                "--data-dir", layout.managedDataDirectory.path,
                "--no-open",
                "--no-pair",
            ],
            "P0-1: defaultLaunchManagedProcess must pass cli.js serve --lan --port --data-dir --no-open --no-pair, got \(launchSpec.arguments)"
        )
        assertTrue(launchSpec.environment["HOST"] == "0.0.0.0", "P0-1: HOST must be 0.0.0.0 for LAN pairing")
        assertTrue(launchSpec.environment["OMB_PORT"] == "18799", "P0-1: OMB_PORT must match request port")
        assertTrue(launchSpec.environment["OMB_DATA_DIR"] == layout.managedDataDirectory.path, "P0-1: OMB_DATA_DIR must match dataDirectory")
        let specPath = launchSpec.environment["PATH"] ?? ""
        assertTrue(specPath.hasPrefix(embeddedNodeRoot.appendingPathComponent("bin").path + ":"), "P0-1: PATH must prepend embedded node bin dir")
        assertTrue(specPath.contains(customUserBin), "P0-1: PATH must preserve original user PATH entries")
        assertTrue(specPath.contains("/opt/homebrew/bin"), "P0-1: PATH must include /opt/homebrew/bin fallback")

        // ============================================================
        // Scenario 6 (P0-2): Process group graceful shutdown cleans up grandchildren (zero orphan listeners)
        // ============================================================
        let grandchildPidFile = tempRoot.appendingPathComponent("grandchild.pid")
        let pgroupScript = tempRoot.appendingPathComponent("spawn_tree.sh")
        let scriptBody = """
        #!/bin/sh
        trap '' TERM
        /bin/sleep 30 &
        echo $! > "\(grandchildPidFile.path)"
        wait
        """
        try! scriptBody.write(to: pgroupScript, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pgroupScript.path)

        let pgSpec = LunaManagedProcessLaunchSpec(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [pgroupScript.path],
            workingDirectory: tempRoot,
            environment: ["PATH": "/usr/bin:/bin"]
        )
        let pgHandle = try! LunaEngineSupervisor.spawnProcessInOwnGroup(spec: pgSpec, graceTimeoutSeconds: 0.3)
        let pidWaitDeadline = Date().addingTimeInterval(2.0)
        while !fm.fileExists(atPath: grandchildPidFile.path) && Date() < pidWaitDeadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let grandchildPidStr = (try? String(contentsOf: grandchildPidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let grandchildPid = Int32(grandchildPidStr) ?? 0
        assertTrue(grandchildPid > 0, "P0-2: grandchild pid must be recorded (\(grandchildPidStr))")
        assertTrue(kill(grandchildPid, 0) == 0, "P0-2: grandchild must be alive before shutdown")

        await pgHandle.terminateGracefully()
        assertTrue(!pgHandle.isRunning, "P0-2: parent process must be stopped after terminateGracefully")
        assertTrue(!pgHandle.isProcessGroupAlive, "P0-2: entire process group must be terminated")
        assertTrue(kill(grandchildPid, 0) != 0 && errno == ESRCH, "P0-2: grandchild must be terminated (no orphan left)")

        // ============================================================
        // Scenario 7 (P1-1): External 8799 observingExternal blocks hot-switch + concurrent switch serialization
        // ============================================================
        let extRecorder = LaunchRecorder()
        let extSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { LunaExternalEngineProbeResult(isHealthy: true, port: $0, version: "0.1.199") },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                },
                healthProber: LunaEngineHealthProber { _, _, _ in
                    makeAllPassingReport(version: "0.1.199", botCount: 3, readyEngineCount: 2)
                },
                processLauncher: { req in extRecorder.record(req) },
                rollbackWindowSeconds: 0.4,
                probePollIntervalMilliseconds: 30
            )
        }
        let extBoot = await extSupervisor.bootOrTakeOver(port: 8799)
        assertTrue(extBoot.isObservingExternal, "P1-1: boot should observe healthy external 8799")
        let blockedSwitch = await extSupervisor.switchToSlotWithAutoRollback(targetVersion: "0.1.200", port: 8799)
        assertTrue(blockedSwitch.isObservingExternal, "P1-1: switchToSlotWithAutoRollback must be blocked in observingExternal")
        assertTrue(extRecorder.count == 0, "P1-1: blocked switch must never launch embedded process on occupied 8799")

        // Concurrent switchToSlotWithAutoRollback must serialize via while-loop without overlapping launches
        final class OverlapTracker: @unchecked Sendable {
            private let lock = NSLock()
            var inFlight = 0
            var maxConcurrent = 0
            func enter() {
                lock.lock()
                inFlight += 1
                maxConcurrent = max(maxConcurrent, inFlight)
                lock.unlock()
            }
            func leave() {
                lock.lock()
                inFlight -= 1
                lock.unlock()
            }
        }
        let overlap = OverlapTracker()
        let serialRecorder = LaunchRecorder()
        let serialSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { LunaExternalEngineProbeResult(isHealthy: false, port: $0) },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                },
                healthProber: LunaEngineHealthProber { _, _, _ in
                    overlap.enter()
                    try? await Task.sleep(for: .milliseconds(80))
                    overlap.leave()
                    return makeAllPassingReport(version: serialRecorder.lastRequest?.slotVersion ?? "0.1.199", botCount: 3, readyEngineCount: 2)
                },
                processLauncher: { req in serialRecorder.record(req) },
                rollbackWindowSeconds: 0.5,
                probePollIntervalMilliseconds: 25
            )
        }
        async let sw1 = serialSupervisor.switchToSlotWithAutoRollback(targetVersion: "0.1.200", port: 8799)
        async let sw2 = serialSupervisor.switchToSlotWithAutoRollback(targetVersion: "0.1.199", port: 8799)
        _ = await (sw1, sw2)
        assertTrue(overlap.maxConcurrent == 1, "P1-1: concurrent hot-switches must never overlap (maxConcurrent=\(overlap.maxConcurrent))")
        await serialSupervisor.stopManagedEngineAsync()

        // ============================================================
        // Scenario 8 (P1-2): Legacy multi-bot drop (3 -> 1 default bot) triggers botsReadable fail & 3s rollback
        // ============================================================
        let archivedMixedBots = "{\"bots\":[{\"id\":\"b1\"},{\"id\":\"b2\"},{\"id\":\"b3\"},{\"id\":\"old1\",\"archived\":true},{\"id\":\"old2\",\"archived\":true}]}"
        try! archivedMixedBots.write(to: legacyBotsFile, atomically: true, encoding: .utf8)
        let filteredSummary = layout.inspectLegacyDataSummary(fileManager: fm)
        assertTrue(filteredSummary.botCount == 3, "P1-2: inspectLegacyDataSummary must count only non-archived bots (got \(filteredSummary.botCount))")

        // Spin up a tiny local Python HTTP server simulating an upgraded slot that silently wiped 3 bots down to 1 default bot
        let mockServerScript = tempRoot.appendingPathComponent("mock_drop_server.py")
        let portFile = tempRoot.appendingPathComponent("mock_server.port")
        let serverCode = """
        import http.server, json, socketserver, sys
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args): pass
            def do_GET(self):
                if self.path == '/api/health':
                    body = json.dumps({"app":"openmausbot","version":"0.1.200","doctor":{"problems":[]}}).encode()
                    self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(body)
                elif self.path == '/api/bots':
                    body = json.dumps({"bots":[{"id":"default-bot"}]}).encode()
                    self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(body)
                elif self.path == '/api/instances':
                    body = json.dumps({"instances":[]}).encode()
                    self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(body)
                elif self.path == '/api/events':
                    self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.end_headers()
                    self.wfile.write(b': ok\\n\\n'); self.wfile.flush()
                else:
                    self.send_response(404); self.end_headers()
        httpd = socketserver.TCPServer(('127.0.0.1', 0), Handler)
        with open(sys.argv[1], 'w') as f:
            f.write(str(httpd.server_address[1]))
        httpd.serve_forever()
        """
        try! serverCode.write(to: mockServerScript, atomically: true, encoding: .utf8)
        let httpHandle = try! LunaEngineSupervisor.spawnProcessInOwnGroup(
            spec: LunaManagedProcessLaunchSpec(
                executableURL: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [mockServerScript.path, portFile.path],
                workingDirectory: tempRoot,
                environment: ["PATH": "/usr/bin:/bin"]
            ),
            graceTimeoutSeconds: 0.3
        )
        let httpWaitDeadline = Date().addingTimeInterval(2.0)
        while !fm.fileExists(atPath: portFile.path) && Date() < httpWaitDeadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let mockPort = Int((try? String(contentsOf: portFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        assertTrue(mockPort > 0, "P1-2: mock HTTP server started on ephemeral port \(mockPort)")

        let dropReport = await LunaEngineHealthProber.defaultRunAllProbes(
            port: mockPort,
            isProcessAlive: { true },
            expectedMinBots: 3
        )
        await httpHandle.terminateGracefully()

        let botsProbeItem = dropReport.items.first { $0.kind == .botsReadable }
        assertTrue(botsProbeItem?.passed == false, "P1-2: botsReadable must FAIL when legacy user drops from 3 bots to 1 default bot")
        assertTrue(!dropReport.allPassed, "P1-2: overall 6-probe report must fail on bot count drop")
        assertZeroJargon(dropReport.plainFailureSummary, context: "P1-2 bot drop summary")

        // ============================================================
        // Scenario 9 (P1-3 + P2-1): npm install >64KB output never deadlocks + cleans up .staging-* + Zone 4 backup perms
        // ============================================================
        let npmBin = embeddedNodeRoot.appendingPathComponent("bin/npm")
        let fakeNodeFlood = embeddedNodeRoot.appendingPathComponent("bin/node")
        try! "#!/bin/sh\nfor i in $(seq 1 3000); do echo 'stdout-padding-line-012345678901234567890123456789'; echo 'stderr-padding-line-012345678901234567890123456789' >&2; done\nexit 1\n"
            .write(to: fakeNodeFlood, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNodeFlood.path)
        try! "// fake npm entry\n".write(to: npmBin, atomically: true, encoding: .utf8)

        let npmStart = Date()
        var didThrowNpmFail = false
        do {
            _ = try await slotManager.installSlotUsingEmbeddedNpm(version: "9.9.9")
        } catch {
            didThrowNpmFail = true
        }
        let npmElapsed = Date().timeIntervalSince(npmStart)
        assertTrue(didThrowNpmFail, "P1-3: failing npm install must throw")
        assertTrue(npmElapsed < 5.0, "P1-3: >64KB stdout/stderr must not deadlock Pipe (elapsed: \(npmElapsed)s)")
        let remainingEntries = (try? fm.contentsOfDirectory(atPath: layout.slotsDirectory.path)) ?? []
        let leakedStaging = remainingEntries.filter { $0.hasPrefix(".staging-") }
        assertTrue(leakedStaging.isEmpty, "P1-3: failed npm install must clean up all .staging-* dirs, found \(leakedStaging)")

        // P2-1: Verify Zone 4 backup directory & config.json file permissions (0700 / 0600)
        let permBackupDir = try! slotManager.createPreUpgradeBackup(targetVersion: "0.9.9-perm", dataDirectory: layout.managedDataDirectory)
        let permBackupCfg = permBackupDir.appendingPathComponent("config.json")
        let backupDirPerms = (try? fm.attributesOfItem(atPath: permBackupDir.path)[.posixPermissions] as? Int) ?? 0
        let backupCfgPerms = (try? fm.attributesOfItem(atPath: permBackupCfg.path)[.posixPermissions] as? Int) ?? 0
        assertTrue((backupDirPerms & 0o777) == 0o700, "P2-1: Zone 4 backup dir must be 0700, got \(String(backupDirPerms, radix: 8))")
        assertTrue((backupCfgPerms & 0o777) == 0o600, "P2-1: Zone 4 backup config.json must be 0600, got \(String(backupCfgPerms, radix: 8))")

        print("ALL PHASE 2 STANDALONE ENGINE TESTS PASSED (9/9 SCENARIOS)")
    }
}
