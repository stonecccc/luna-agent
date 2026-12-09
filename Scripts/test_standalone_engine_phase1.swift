import Foundation

@main
struct TestStandaloneEnginePhase1 {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() async {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("luna-phase1-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let supportRoot = tempRoot.appendingPathComponent("AppSupport/LunaAgent", isDirectory: true)
        let homeRoot = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let embeddedNodeRoot = tempRoot.appendingPathComponent("EmbeddedNode", isDirectory: true)
        try! fm.createDirectory(at: homeRoot, withIntermediateDirectories: true)

        // 1. Four-zone skeleton creation + zero touch on legacy ~/.openmausbot
        let layout = LunaStandaloneZoneLayout(
            appSupportRoot: supportRoot,
            homeDirectory: homeRoot,
            embeddedRuntimeRoot: embeddedNodeRoot
        )
        try! layout.ensureSkeletonDirectories(fileManager: fm)
        assertTrue(fm.fileExists(atPath: layout.runtimeRoot.path), "Zone 2 runtime root created")
        assertTrue(fm.fileExists(atPath: layout.slotsDirectory.path), "Zone 2 slots directory created")
        assertTrue(fm.fileExists(atPath: layout.managedDataDirectory.path), "Zone 3 managed data directory created")
        assertTrue(fm.fileExists(atPath: layout.backupsDirectory.path), "Zone 4 backups directory created")
        assertTrue(!fm.fileExists(atPath: layout.legacyOpenMausBotDirectory.path), "Legacy ~/.openmausbot must NOT be created or touched")
        assertTrue(!layout.hasLegacyOpenMausBotData(fileManager: fm), "Legacy data absent before fixture")

        // Create legacy ~/.openmausbot fixture and verify read-only detection leaves it intact
        try! fm.createDirectory(at: layout.legacyOpenMausBotDirectory, withIntermediateDirectories: true)
        let botsFixture = layout.legacyOpenMausBotDirectory.appendingPathComponent("bots.json")
        let originalContent = "{\"bots\":[\"bot-1\"]}"
        try! originalContent.write(to: botsFixture, atomically: true, encoding: .utf8)
        assertTrue(layout.hasLegacyOpenMausBotData(fileManager: fm), "Legacy data detected read-only")

        // 2. Sandboxed mode immediately resolves to .sandboxedRemoteOnly without spawning anything
        let sandboxSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { true },
                externalHealthProbe: { _ in
                    fatalError("Sandboxed mode should not probe local engine")
                },
                nodeVerifier: { _ in
                    fatalError("Sandboxed mode should not spawn embedded Node")
                }
            )
        }
        let sandboxState = await sandboxSupervisor.probeEnvironment(externalPort: 8799)
        assertTrue(sandboxState == .sandboxedRemoteOnly, "Sandboxed runtime should stay remote-only")

        // 3. Existing external 8799 healthy engine -> observingExternal (never hijacks 8799, never spawns Node)
        let observingSupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { port in
                    LunaExternalEngineProbeResult(isHealthy: true, port: port, version: "0.1.199", doctorCheckedCount: 10)
                },
                nodeVerifier: { _ in
                    fatalError("Must NOT launch or verify duplicate Node when external 8799 is healthy")
                }
            )
        }
        let observingState = await observingSupervisor.probeEnvironment(externalPort: 8799)
        assertTrue(
            observingState == .observingExternal(port: 8799, version: "0.1.199", legacyDataPresent: true),
            "Healthy 8799 must enter observingExternal without hijacking"
        )
        let afterContent = try! String(contentsOf: botsFixture, encoding: .utf8)
        assertTrue(afterContent == originalContent, "Legacy bots.json must remain byte-for-byte untouched")

        // 4. No external 8799 + embedded static Node v24 present -> readyToManage
        let fakeNodeBin = embeddedNodeRoot.appendingPathComponent("bin/node")
        try! fm.createDirectory(at: fakeNodeBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! "#!/bin/sh\necho ok\n".write(to: fakeNodeBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeNodeBin.path)

        let readySupervisor = await MainActor.run {
            LunaEngineSupervisor(
                layout: layout,
                isSandboxedProvider: { false },
                externalHealthProbe: { port in
                    LunaExternalEngineProbeResult(isHealthy: false, port: port)
                },
                nodeVerifier: { url in
                    LunaEmbeddedNodeVerification(version: "v24.23.0", sqliteAvailable: true, executablePath: url.path)
                }
            )
        }
        let readyState = await readySupervisor.probeEnvironment(externalPort: 8799)
        assertTrue(
            readyState == .readyToManage(nodeVersion: "v24.23.0", sqliteAvailable: true, legacyDataPresent: true),
            "Clean port + verified Node v24 must enter readyToManage"
        )

        // 5. Real embedded Node v24 binary verification (if staged at /tmp/luna-node-smoke-test/bin/node)
        let realStagedNode = URL(fileURLWithPath: "/tmp/luna-node-smoke-test/bin/node")
        if fm.isExecutableFile(atPath: realStagedNode.path) {
            let realResult = try! await LunaEngineSupervisor.defaultVerifyEmbeddedNode(at: realStagedNode)
            assertTrue(realResult.version.hasPrefix("v24."), "Real embedded Node must be v24.x, got \(realResult.version)")
            assertTrue(realResult.sqliteAvailable, "Real embedded Node must provide node:sqlite DatabaseSync")
            print("PASS: Real static Node subprocess verified (\(realResult.version), sqlite=true)")
        }

        print("ALL PHASE 1 STANDALONE ENGINE TESTS PASSED")
    }
}
