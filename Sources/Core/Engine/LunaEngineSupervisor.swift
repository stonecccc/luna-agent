import Foundation
import Observation

public struct LunaExternalEngineProbeResult: Sendable, Equatable {
    public let isHealthy: Bool
    public let port: Int
    public let version: String?
    public let doctorCheckedCount: Int?

    public init(isHealthy: Bool, port: Int, version: String? = nil, doctorCheckedCount: Int? = nil) {
        self.isHealthy = isHealthy
        self.port = port
        self.version = version
        self.doctorCheckedCount = doctorCheckedCount
    }
}

public struct LunaEmbeddedNodeVerification: Sendable, Equatable {
    public let version: String
    public let sqliteAvailable: Bool
    public let executablePath: String

    public init(version: String, sqliteAvailable: Bool, executablePath: String) {
        self.version = version
        self.sqliteAvailable = sqliteAvailable
        self.executablePath = executablePath
    }
}

/// Minimal abstraction over a managed local OpenMausBot child process so lifecycle & rollback logic
/// can be verified deterministically in automated tests without spawning external daemons.
public protocol LunaManagedProcessHandle: AnyObject, Sendable {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    func terminateGracefully()
}

#if os(macOS)
public final class LunaSystemProcessHandle: LunaManagedProcessHandle, @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var terminated = false

    public init(process: Process) {
        self.process = process
    }

    public var processIdentifier: Int32 {
        process.processIdentifier
    }

    public var isRunning: Bool {
        lock.lock()
        let isTerm = terminated
        lock.unlock()
        if isTerm { return false }
        return process.isRunning
    }

    public func terminateGracefully() {
        lock.lock()
        if terminated {
            lock.unlock()
            return
        }
        terminated = true
        lock.unlock()

        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(1.2)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.03)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }
}
#endif

public struct LunaManagedProcessLaunchRequest: Sendable, Equatable {
    public let nodeExecutable: URL
    public let entrypointScript: URL
    public let workingDirectory: URL
    public let dataDirectory: URL
    public let port: Int
    public let slotVersion: String

    public init(
        nodeExecutable: URL,
        entrypointScript: URL,
        workingDirectory: URL,
        dataDirectory: URL,
        port: Int,
        slotVersion: String
    ) {
        self.nodeExecutable = nodeExecutable
        self.entrypointScript = entrypointScript
        self.workingDirectory = workingDirectory
        self.dataDirectory = dataDirectory
        self.port = port
        self.slotVersion = slotVersion
    }
}

public enum LunaEngineSupervisorState: Sendable, Equatable {
    case idle
    case probing
    case sandboxedRemoteOnly
    /// Detected an already-running external local OpenMausBot (e.g. port 8799).
    /// Preserves zero-disruption compatibility: attaches in-place without hijacking port or moving ~/.openmausbot.
    case observingExternal(port: Int, version: String?, legacyDataPresent: Bool)
    /// No external conflict on port 8799; embedded static Node 24 verified and ready for A/B slot hosting.
    case readyToManage(nodeVersion: String, sqliteAvailable: Bool, legacyDataPresent: Bool)
    /// Phase 2: Launching managed embedded OpenMausBot slot.
    case startingManaged(slotVersion: String, dataMode: LunaDataOwnershipMode)
    /// Phase 2: Managed embedded OpenMausBot slot passed all 6 health probes and is serving locally.
    case runningManaged(port: Int, slotVersion: String, dataMode: LunaDataOwnershipMode, botCount: Int, readyEngineCount: Int)
    /// Phase 2: Hot-switching to a new A/B slot.
    case updatingSlot(fromVersion: String?, toVersion: String)
    /// Phase 2: New slot failed 6-probe health verification within 3s and automatically rolled back to previous stable slot.
    case rolledBack(activeVersion: String, failedVersion: String, reason: String, port: Int, dataMode: LunaDataOwnershipMode)
    case unavailable(reason: String)

    /// Plain-language status summary for non-technical users (zero jargon).
    public var humanSummary: String {
        switch self {
        case .idle:
            return "正在准备本机助手服务"
        case .probing:
            return "正在检查本机助手运行状态…"
        case .sandboxedRemoteOnly:
            return "当前为远程连接模式"
        case let .observingExternal(_, _, legacyDataPresent):
            return legacyDataPresent
                ? "已原位接管本机原有的助手与聊天记录，可直接使用"
                : "已连上本机运行中的助手服务，可直接使用"
        case .readyToManage:
            return "本机独立运行环境已就绪"
        case .startingManaged:
            return "正在启动本机助手服务…"
        case let .runningManaged(_, _, dataMode, botCount, _):
            if dataMode == .inPlaceLegacy, botCount > 0 {
                return "本机助手运行正常，已原位接管原有 \(botCount) 位助手与聊天记录"
            }
            return botCount > 0
                ? "本机助手运行正常，共有 \(botCount) 位助手在线"
                : "本机助手已就绪，连上 AI 模型即可开聊"
        case .updatingSlot:
            return "正在切换新版助手并进行健康体检…"
        case let .rolledBack(_, _, reason, _, _):
            return reason
        case let .unavailable(reason):
            return reason
        }
    }

    public var isHealthyRunning: Bool {
        switch self {
        case .observingExternal, .runningManaged, .rolledBack:
            return true
        default:
            return false
        }
    }

    public var needsAttentionBanner: Bool {
        switch self {
        case .rolledBack, .unavailable:
            return true
        default:
            return false
        }
    }

    public var activePort: Int? {
        switch self {
        case let .observingExternal(port, _, _),
             let .runningManaged(port, _, _, _, _),
             let .rolledBack(_, _, _, port, _):
            return port
        default:
            return nil
        }
    }

    public var activeLocalBaseURL: String? {
        guard let port = activePort else { return nil }
        return "http://127.0.0.1:\(port)"
    }
}

/// Phase 1 + Phase 2 standalone macOS engine supervisor:
/// - Four-zone directory isolation (Bundle Node 24 / A-B Slots / Sacred User Data / Pre-upgrade Backups)
/// - In-place non-destructive takeover of existing `~/.openmausbot` data and external local service
/// - Direct embedded Node 24 subprocess hosting (zero dependency on external 3009/3010 wrapper scripts)
/// - 6 mandatory startup health probes with automatic rollback within 3 seconds on failure
@Observable
@MainActor
public final class LunaEngineSupervisor {
    public static let shared = LunaEngineSupervisor()

    public private(set) var state: LunaEngineSupervisorState = .idle
    public private(set) var lastProbeDate: Date?
    public private(set) var lastNodeVerification: LunaEmbeddedNodeVerification?
    public private(set) var lastHealthReport: LunaHealthProbeReport?
    public private(set) var activeDataMode: LunaDataOwnershipMode = .managedFresh
    public private(set) var legacySummary: LunaLegacyDataSummary = LunaLegacyDataSummary(
        exists: false,
        botCount: 0,
        hasConfigFile: false,
        hasWorkspaces: false
    )
    public private(set) var isRecovering = false

    public let layout: LunaStandaloneZoneLayout
    public let slotManager: LunaEngineSlotManager

    public typealias ExternalHealthProbe = @Sendable (Int) async -> LunaExternalEngineProbeResult
    public typealias NodeVerifier = @Sendable (URL) async throws -> LunaEmbeddedNodeVerification
    public typealias ProcessLauncher = @Sendable (LunaManagedProcessLaunchRequest) throws -> LunaManagedProcessHandle

    private let isSandboxedProvider: @Sendable () -> Bool
    private let externalHealthProbe: ExternalHealthProbe
    private let nodeVerifier: NodeVerifier
    private let healthProber: LunaEngineHealthProber
    private let processLauncher: ProcessLauncher
    private let rollbackWindowSeconds: TimeInterval
    private let probePollIntervalMilliseconds: UInt64

    private var activeProbeTask: Task<LunaEngineSupervisorState, Never>?
    private var activeLifecycleTask: Task<LunaEngineSupervisorState, Never>?
    private var managedProcess: LunaManagedProcessHandle?
    private var managedPort: Int = 8799
    private var consecutiveCrashRestarts: Int = 0
    private var watchdogTask: Task<Void, Never>?

    public init(
        layout: LunaStandaloneZoneLayout = .live(),
        isSandboxedProvider: @escaping @Sendable () -> Bool = { LunaStandaloneZoneLayout.isRunningInAppSandbox() },
        externalHealthProbe: @escaping ExternalHealthProbe = { await LunaEngineSupervisor.defaultExternalHealthProbe(port: $0) },
        nodeVerifier: @escaping NodeVerifier = { try await LunaEngineSupervisor.defaultVerifyEmbeddedNode(at: $0) },
        healthProber: LunaEngineHealthProber = LunaEngineHealthProber(),
        processLauncher: @escaping ProcessLauncher = { try LunaEngineSupervisor.defaultLaunchManagedProcess($0) },
        rollbackWindowSeconds: TimeInterval = 3.0,
        probePollIntervalMilliseconds: UInt64 = 150
    ) {
        self.layout = layout
        self.slotManager = LunaEngineSlotManager(layout: layout)
        self.isSandboxedProvider = isSandboxedProvider
        self.externalHealthProbe = externalHealthProbe
        self.nodeVerifier = nodeVerifier
        self.healthProber = healthProber
        self.processLauncher = processLauncher
        self.rollbackWindowSeconds = max(0.2, rollbackWindowSeconds)
        self.probePollIntervalMilliseconds = max(20, probePollIntervalMilliseconds)
    }

    // MARK: - Phase 1 Compatible Non-Destructive Probe

    /// Runs a serialized, non-destructive probe. Concurrent callers coalesce onto the in-flight probe task.
    @discardableResult
    public func probeEnvironment(externalPort: Int = 8799) async -> LunaEngineSupervisorState {
        if let activeProbeTask {
            return await activeProbeTask.value
        }

        state = .probing
        let layout = self.layout
        let isSandboxedProvider = self.isSandboxedProvider
        let externalHealthProbe = self.externalHealthProbe
        let nodeVerifier = self.nodeVerifier

        let task = Task<LunaEngineSupervisorState, Never> {
            if isSandboxedProvider() {
                return .sandboxedRemoteOnly
            }

            do {
                try layout.ensureSkeletonDirectories()
            } catch {
                return .unavailable(reason: "无法准备本机存储目录，请检查应用磁盘权限后重试。")
            }

            let legacyPresent = layout.hasLegacyOpenMausBotData()

            // Safe read-only probe of existing local engine (default port 8799).
            let external = await externalHealthProbe(externalPort)
            if external.isHealthy {
                return .observingExternal(
                    port: external.port,
                    version: external.version,
                    legacyDataPresent: legacyPresent
                )
            }

            guard let nodeURL = layout.embeddedNodeExecutable,
                  layout.hasEmbeddedNodeExecutable()
            else {
                return .unavailable(reason: "应用内置引擎组件缺失，请重新安装独立版应用。")
            }

            do {
                let verified = try await nodeVerifier(nodeURL)
                guard verified.version.hasPrefix("v24.") else {
                    return .unavailable(reason: "应用内置运行环境版本不匹配，请重新安装最新独立版。")
                }
                await MainActor.run {
                    self.lastNodeVerification = verified
                }
                return .readyToManage(
                    nodeVersion: verified.version,
                    sqliteAvailable: verified.sqliteAvailable,
                    legacyDataPresent: legacyPresent
                )
            } catch {
                return .unavailable(reason: "本机运行环境自检未通过，请点击一键恢复或稍后重试。")
            }
        }

        activeProbeTask = task
        let result = await task.value
        activeProbeTask = nil
        state = result
        lastProbeDate = Date()
        legacySummary = layout.inspectLegacyDataSummary()
        activeDataMode = layout.resolveActiveDataDirectory().mode
        return result
    }

    // MARK: - Phase 2: Boot / In-Place Takeover + 6-Probe Verification + 3s Auto-Rollback

    /// Boots the embedded OpenMausBot runtime or takes over an already-running local instance in-place.
    /// Serialized via `activeLifecycleTask` to prevent duplicate process launches or port races.
    @discardableResult
    public func bootOrTakeOver(port: Int = 8799) async -> LunaEngineSupervisorState {
        if let activeLifecycleTask {
            return await activeLifecycleTask.value
        }

        let task = Task<LunaEngineSupervisorState, Never> { @MainActor in
            self.managedPort = port
            self.legacySummary = self.layout.inspectLegacyDataSummary()
            let (dataDir, dataMode) = self.layout.resolveActiveDataDirectory()
            self.activeDataMode = dataMode

            // If we already manage a live healthy process, refresh probes and keep serving.
            if let existing = self.managedProcess, existing.isRunning {
                let report = await self.healthProber.runProbes(
                    port,
                    { existing.isRunning },
                    dataMode == .inPlaceLegacy ? self.legacySummary.botCount : 0
                )
                self.lastHealthReport = report
                if report.allPassed, let currentSlot = self.slotManager.resolvedCurrentSlotVersion() {
                    let runningState = LunaEngineSupervisorState.runningManaged(
                        port: port,
                        slotVersion: currentSlot,
                        dataMode: dataMode,
                        botCount: report.botCount,
                        readyEngineCount: report.readyEngineCount
                    )
                    self.state = runningState
                    self.lastProbeDate = Date()
                    return runningState
                }
            }

            let probeState = await self.probeEnvironment(externalPort: port)
            switch probeState {
            case .sandboxedRemoteOnly:
                return .sandboxedRemoteOnly

            case let .observingExternal(extPort, extVersion, legacyPresent):
                // Existing external local OpenMausBot is already healthy -> attach in-place, run read-only 6-probe check.
                let report = await self.healthProber.runProbes(
                    extPort,
                    { true },
                    legacyPresent ? self.legacySummary.botCount : 0
                )
                self.lastHealthReport = report
                let finalState = LunaEngineSupervisorState.observingExternal(
                    port: extPort,
                    version: extVersion ?? report.serverVersion,
                    legacyDataPresent: legacyPresent
                )
                self.state = finalState
                return finalState

            case .readyToManage:
                return await self.launchActiveSlotWithAutoRollback(port: port, dataDirectory: dataDir, dataMode: dataMode)

            case let .unavailable(reason):
                return .unavailable(reason: reason)

            default:
                return probeState
            }
        }

        activeLifecycleTask = task
        let result = await task.value
        activeLifecycleTask = nil
        return result
    }

    /// Hot-switches to a staged target slot version with pre-upgrade backup (Zone 4),
    /// 6-probe verification, and automatic rollback within 3 seconds if any probe fails.
    @discardableResult
    public func switchToSlotWithAutoRollback(targetVersion: String, port: Int = 8799) async -> LunaEngineSupervisorState {
        if let activeLifecycleTask {
            _ = await activeLifecycleTask.value
        }

        let task = Task<LunaEngineSupervisorState, Never> { @MainActor in
            guard !self.isSandboxedProvider() else {
                self.state = .sandboxedRemoteOnly
                return .sandboxedRemoteOnly
            }

            self.managedPort = port
            self.legacySummary = self.layout.inspectLegacyDataSummary()
            let (dataDir, dataMode) = self.layout.resolveActiveDataDirectory()
            self.activeDataMode = dataMode

            let previousVersion = self.slotManager.resolvedCurrentSlotVersion()
            self.state = .updatingSlot(fromVersion: previousVersion, toVersion: targetVersion)

            // Zone 4: Read-only snapshot of critical metadata before switching slots.
            _ = try? self.slotManager.createPreUpgradeBackup(targetVersion: targetVersion, dataDirectory: dataDir)

            do {
                try self.slotManager.activateSlot(version: targetVersion)
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? "切换新版助手失败，当前版本未受影响。"
                let unavailable = LunaEngineSupervisorState.unavailable(reason: msg)
                self.state = unavailable
                return unavailable
            }

            return await self.launchActiveSlotWithAutoRollback(
                port: port,
                dataDirectory: dataDir,
                dataMode: dataMode,
                failedCandidateVersion: targetVersion
            )
        }

        activeLifecycleTask = task
        let result = await task.value
        activeLifecycleTask = nil
        return result
    }

    /// One-click recovery for end users when engine is rolled back or unavailable.
    @discardableResult
    public func recoverEngine(port: Int = 8799) async -> LunaEngineSupervisorState {
        isRecovering = true
        defer { isRecovering = false }

        consecutiveCrashRestarts = 0
        stopManagedEngine()

        // If current slot is broken and a previous stable slot exists, restore previous first.
        if let current = slotManager.resolvedCurrentSlotVersion(),
           let report = lastHealthReport, !report.allPassed {
            if (try? slotManager.rollbackToPreviousStable(reason: "用户触发一键恢复（跳过异常版本 \(current)）")) != nil {
                // Rolled back symlink; bootOrTakeOver will launch the restored slot cleanly.
            }
        }
        return await bootOrTakeOver(port: port)
    }

    /// Stops any managed child process and cancels the crash watchdog (called on app termination).
    public func stopManagedEngine() {
        watchdogTask?.cancel()
        watchdogTask = nil
        managedProcess?.terminateGracefully()
        managedProcess = nil
    }

    // MARK: - Internal Slot Launch & 3s Auto-Rollback Engine

    private func launchActiveSlotWithAutoRollback(
        port: Int,
        dataDirectory: URL,
        dataMode: LunaDataOwnershipMode,
        failedCandidateVersion: String? = nil
    ) async -> LunaEngineSupervisorState {
        guard let nodeURL = layout.embeddedNodeExecutable,
              layout.hasEmbeddedNodeExecutable()
        else {
            let s = LunaEngineSupervisorState.unavailable(reason: "应用内置运行组件缺失，请重新安装独立版应用。")
            state = s
            return s
        }

        let activeVersion: String
        do {
            guard let seeded = try slotManager.ensureSeededActiveSlot() else {
                let s = LunaEngineSupervisorState.unavailable(reason: "尚未找到本机助手核心文件，请检查网络或重新安装独立版。")
                state = s
                return s
            }
            activeVersion = seeded
        } catch {
            let s = LunaEngineSupervisorState.unavailable(reason: "准备本机助手版本时出错，请点击一键恢复重试。")
            state = s
            return s
        }

        state = .startingManaged(slotVersion: activeVersion, dataMode: dataMode)

        let expectedMinBots = (dataMode == .inPlaceLegacy) ? legacySummary.botCount : 0
        let firstAttempt = await startAndVerifySlot(
            version: activeVersion,
            nodeURL: nodeURL,
            dataDirectory: dataDirectory,
            port: port,
            expectedMinBots: expectedMinBots
        )

        if firstAttempt.report.allPassed {
            try? slotManager.markActiveSlotHealthy(version: activeVersion)
            lastHealthReport = firstAttempt.report
            consecutiveCrashRestarts = 0
            startProcessWatchdog(port: port, dataDirectory: dataDirectory, dataMode: dataMode)
            let running = LunaEngineSupervisorState.runningManaged(
                port: port,
                slotVersion: activeVersion,
                dataMode: dataMode,
                botCount: firstAttempt.report.botCount,
                readyEngineCount: firstAttempt.report.readyEngineCount
            )
            state = running
            lastProbeDate = Date()
            return running
        }

        // 6-probe check failed within 3-second budget -> terminate unhealthy slot and auto-rollback.
        stopManagedEngine()
        let failureSummary = firstAttempt.report.plainFailureSummary
        lastHealthReport = firstAttempt.report

        if let rolledBackVersion = try? slotManager.rollbackToPreviousStable(reason: failureSummary) {
            let rollbackAttempt = await startAndVerifySlot(
                version: rolledBackVersion,
                nodeURL: nodeURL,
                dataDirectory: dataDirectory,
                port: port,
                expectedMinBots: expectedMinBots
            )
            lastHealthReport = rollbackAttempt.report
            if rollbackAttempt.report.allPassed {
                startProcessWatchdog(port: port, dataDirectory: dataDirectory, dataMode: dataMode)
                let rolledState = LunaEngineSupervisorState.rolledBack(
                    activeVersion: rolledBackVersion,
                    failedVersion: failedCandidateVersion ?? activeVersion,
                    reason: failureSummary,
                    port: port,
                    dataMode: dataMode
                )
                state = rolledState
                lastProbeDate = Date()
                return rolledState
            }
            stopManagedEngine()
        }

        let failedState = LunaEngineSupervisorState.unavailable(
            reason: "本机助手启动体检未通过，点击「一键恢复」可重新修复启动。"
        )
        state = failedState
        lastProbeDate = Date()
        return failedState
    }

    private func startAndVerifySlot(
        version: String,
        nodeURL: URL,
        dataDirectory: URL,
        port: Int,
        expectedMinBots: Int
    ) async -> (launched: Bool, report: LunaHealthProbeReport) {
        stopManagedEngine()

        guard let entrypoint = slotManager.entrypointForSlot(version: version) else {
            let items = LunaHealthProbeKind.allCases.map {
                LunaHealthProbeItem(kind: $0, passed: false, detail: "缺少启动文件")
            }
            return (false, LunaHealthProbeReport(items: items))
        }

        let slotDir = layout.slotDirectory(forVersion: version)
        let request = LunaManagedProcessLaunchRequest(
            nodeExecutable: nodeURL,
            entrypointScript: entrypoint,
            workingDirectory: slotDir,
            dataDirectory: dataDirectory,
            port: port,
            slotVersion: version
        )

        let handle: LunaManagedProcessHandle
        do {
            handle = try processLauncher(request)
        } catch {
            let items = LunaHealthProbeKind.allCases.map {
                LunaHealthProbeItem(kind: $0, passed: false, detail: "启动失败")
            }
            return (false, LunaHealthProbeReport(items: items))
        }
        managedProcess = handle

        let deadline = Date().addingTimeInterval(rollbackWindowSeconds)

        while true {
            let report = await healthProber.runProbes(
                port,
                { handle.isRunning },
                expectedMinBots
            )
            if report.allPassed {
                return (true, report)
            }
            // Fast-fail if child process already exited before 3s timeout.
            if !handle.isRunning {
                return (true, report)
            }
            if Date() >= deadline {
                return (true, report)
            }
            let remainingNs = UInt64(max(0.01, deadline.timeIntervalSinceNow) * 1_000_000_000)
            let sleepNs = min(probePollIntervalMilliseconds * 1_000_000, remainingNs)
            try? await Task.sleep(nanoseconds: sleepNs)
        }
    }

    private func startProcessWatchdog(port: Int, dataDirectory: URL, dataMode: LunaDataOwnershipMode) {
        watchdogTask?.cancel()
        watchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { break }
                guard let proc = self.managedProcess else { break }
                if !proc.isRunning {
                    guard self.consecutiveCrashRestarts < 3 else {
                        self.state = .unavailable(reason: "本机助手多次意外退出，请点击「一键恢复」尝试修复。")
                        break
                    }
                    self.consecutiveCrashRestarts += 1
                    _ = await self.launchActiveSlotWithAutoRollback(
                        port: port,
                        dataDirectory: dataDirectory,
                        dataMode: dataMode
                    )
                    break
                }
            }
        }
    }

    // MARK: - Default Live Implementations

    public nonisolated static func defaultLaunchManagedProcess(
        _ request: LunaManagedProcessLaunchRequest
    ) throws -> LunaManagedProcessHandle {
        #if os(macOS)
        let process = Process()
        process.executableURL = request.nodeExecutable
        process.arguments = [request.entrypointScript.path]
        process.currentDirectoryURL = request.workingDirectory

        // Self-contained clean environment using embedded Node 24; zero external 3009/3010 script dependencies.
        let nodeBinDir = request.nodeExecutable.deletingLastPathComponent().path
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(nodeBinDir):/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOST"] = "127.0.0.1"
        env["PORT"] = "\(request.port)"
        env["OMB_DATA_DIR"] = request.dataDirectory.path
        env["NO_COLOR"] = "1"
        process.environment = env

        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return LunaSystemProcessHandle(process: process)
        #else
        throw NSError(
            domain: "LunaEngineSupervisor",
            code: 2001,
            userInfo: [NSLocalizedDescriptionKey: "Managed local engine is only supported on macOS"]
        )
        #endif
    }

    public nonisolated static func defaultExternalHealthProbe(port: Int) async -> LunaExternalEngineProbeResult {
        guard (1...65535).contains(port),
              let url = URL(string: "http://127.0.0.1:\(port)/api/health")
        else {
            return LunaExternalEngineProbeResult(isHealthy: false, port: port)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 1.5
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2.0
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return LunaExternalEngineProbeResult(isHealthy: false, port: port)
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let version = (json["version"] as? String)
                    ?? ((json["server"] as? [String: Any])?["version"] as? String)
                let doctorChecked = (json["doctor"] as? [String: Any])?["checked"] as? Int
                return LunaExternalEngineProbeResult(
                    isHealthy: true,
                    port: port,
                    version: version,
                    doctorCheckedCount: doctorChecked
                )
            }
            return LunaExternalEngineProbeResult(isHealthy: true, port: port)
        } catch {
            return LunaExternalEngineProbeResult(isHealthy: false, port: port)
        }
    }

    public nonisolated static func defaultVerifyEmbeddedNode(at nodeExecutable: URL) async throws -> LunaEmbeddedNodeVerification {
        #if os(macOS)
        return try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = nodeExecutable
            process.arguments = [
                "-e",
                "const s = require('node:sqlite'); process.stdout.write(JSON.stringify({version: process.version, sqlite: typeof s.DatabaseSync === 'function'}));",
            ]
            // Minimal clean environment so embedded Node does not depend on Homebrew/user shell PATH.
            process.environment = [
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "NO_COLOR": "1",
            ]

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()

            let deadline = Date().addingTimeInterval(5.0)
            while process.isRunning && Date() < deadline {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(50))
            }
            if process.isRunning {
                process.terminate()
                throw NSError(
                    domain: "LunaEngineSupervisor",
                    code: 1001,
                    userInfo: [NSLocalizedDescriptionKey: "Embedded Node verification timed out"]
                )
            }

            let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            guard process.terminationStatus == 0 else {
                let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw NSError(
                    domain: "LunaEngineSupervisor",
                    code: Int(process.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "Embedded Node exited with status \(process.terminationStatus): \(errText)"]
                )
            }

            guard let payload = try JSONSerialization.jsonObject(with: outData) as? [String: Any],
                  let version = payload["version"] as? String,
                  let sqlite = payload["sqlite"] as? Bool
            else {
                throw NSError(
                    domain: "LunaEngineSupervisor",
                    code: 1002,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid JSON from embedded Node probe"]
                )
            }

            return LunaEmbeddedNodeVerification(
                version: version,
                sqliteAvailable: sqlite,
                executablePath: nodeExecutable.path
            )
        }.value
        #else
        throw NSError(
            domain: "LunaEngineSupervisor",
            code: 1003,
            userInfo: [NSLocalizedDescriptionKey: "Embedded Node is only supported on macOS"]
        )
        #endif
    }
}
