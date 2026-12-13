import Foundation
import Observation
#if os(macOS)
import Darwin
#endif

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
    func terminateGracefully() async
    func terminateForAppExit(timeoutSeconds: TimeInterval)
}

public extension LunaManagedProcessHandle {
    func terminateForAppExit(timeoutSeconds: TimeInterval) {
        Task { await terminateGracefully() }
    }
}

#if os(macOS)
/// Manages a POSIX process group (`pgid == pid`, created via `posix_spawn` + `POSIX_SPAWN_SETPGROUP`)
/// so stopping `cli.js serve` cleanly terminates both the wrapper and its child `dist-server/index.js`
/// without blocking the main thread or leaving orphan port-8799 listeners behind.
public final class LunaSystemProcessHandle: LunaManagedProcessHandle, @unchecked Sendable {
    public let processIdentifier: Int32
    private let graceTimeoutSeconds: TimeInterval
    private let lock = NSLock()
    private var exited = false
    private var exitSource: DispatchSourceProcess?

    public init(processIdentifier: Int32, graceTimeoutSeconds: TimeInterval = 2.0) {
        self.processIdentifier = processIdentifier
        self.graceTimeoutSeconds = max(0.2, graceTimeoutSeconds)

        let source = DispatchSource.makeProcessSource(
            identifier: processIdentifier,
            eventMask: .exit,
            queue: .global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            self?.reapIfExited()
        }
        self.exitSource = source
        source.resume()
        self.reapIfExited()
    }

    deinit {
        lock.lock()
        let src = exitSource
        exitSource = nil
        lock.unlock()
        src?.cancel()
    }

    public var isRunning: Bool {
        reapIfExited()
        lock.lock()
        let isExited = exited
        lock.unlock()
        if isExited { return false }
        return kill(processIdentifier, 0) == 0 || errno == EPERM
    }

    public var isProcessGroupAlive: Bool {
        reapIfExited()
        return Self.checkProcessGroupAlive(processIdentifier)
    }

    private static func checkProcessGroupAlive(_ pgid: Int32) -> Bool {
        guard pgid > 0 else { return false }
        if kill(-pgid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private func reapIfExited() {
        lock.lock()
        if exited {
            lock.unlock()
            return
        }
        lock.unlock()

        var status: Int32 = 0
        let result = waitpid(processIdentifier, &status, WNOHANG)
        if result == processIdentifier || (result == -1 && errno == ECHILD) {
            lock.lock()
            exited = true
            let src = exitSource
            exitSource = nil
            lock.unlock()
            src?.cancel()
        }
    }

    public func terminateGracefully() async {
        guard processIdentifier > 0 else { return }

        if isRunning || isProcessGroupAlive {
            // Signal the entire process group first so both cli.js and dist-server/index.js receive SIGTERM.
            _ = kill(-processIdentifier, SIGTERM)
            _ = kill(processIdentifier, SIGTERM)

            let graceDeadline = Date().addingTimeInterval(graceTimeoutSeconds)
            while (isRunning || isProcessGroupAlive) && Date() < graceDeadline {
                try? await Task.sleep(for: .milliseconds(50))
            }

            if isRunning || isProcessGroupAlive {
                _ = kill(-processIdentifier, SIGKILL)
                _ = kill(processIdentifier, SIGKILL)

                let killDeadline = Date().addingTimeInterval(0.5)
                while (isRunning || isProcessGroupAlive) && Date() < killDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
        }

        reapIfExited()
        let src: DispatchSourceProcess? = lock.withLock {
            let current = exitSource
            exitSource = nil
            return current
        }
        src?.cancel()
    }

    /// Bounded synchronous cleanup reserved exclusively for `NSApplicationDelegate.applicationWillTerminate`.
    public func terminateForAppExit(timeoutSeconds: TimeInterval) {
        guard processIdentifier > 0 else { return }
        let boundedTimeout = min(max(0.15, timeoutSeconds), 1.5)

        if isRunning || isProcessGroupAlive {
            _ = kill(-processIdentifier, SIGTERM)
            _ = kill(processIdentifier, SIGTERM)

            let graceDeadline = Date().addingTimeInterval(boundedTimeout)
            while (isRunning || isProcessGroupAlive) && Date() < graceDeadline {
                usleep(20_000)
            }

            if isRunning || isProcessGroupAlive {
                _ = kill(-processIdentifier, SIGKILL)
                _ = kill(processIdentifier, SIGKILL)

                let killDeadline = Date().addingTimeInterval(0.3)
                while (isRunning || isProcessGroupAlive) && Date() < killDeadline {
                    usleep(15_000)
                }
            }
        }

        reapIfExited()
        let src: DispatchSourceProcess? = lock.withLock {
            let current = exitSource
            exitSource = nil
            return current
        }
        src?.cancel()
    }
}
#endif

public struct LunaManagedProcessLaunchSpec: Sendable, Equatable {
    public let executableURL: URL
    public let arguments: [String]
    public let workingDirectory: URL
    public let environment: [String: String]

    public init(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL,
        environment: [String: String]
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
    }
}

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

    public var isObservingExternal: Bool {
        if case .observingExternal = self {
            return true
        }
        return false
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
    public private(set) var isSwitchingSlot = false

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
    private var managedProcessStartedAt: Date?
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

    /// Serializes all lifecycle transitions (boot, hot-switch, recover, watchdog) on `@MainActor`
    /// using a FIFO task tail-chain so queued callers never overwrite or spin-livelock an active task.
    private func runSerializedLifecycle(
        coalesceWithExisting: Bool = false,
        _ operation: @escaping @MainActor () async -> LunaEngineSupervisorState
    ) async -> LunaEngineSupervisorState {
        if coalesceWithExisting, let existing = activeLifecycleTask {
            return await existing.value
        }
        let previous = activeLifecycleTask
        let task = Task<LunaEngineSupervisorState, Never> { @MainActor in
            if let previous {
                _ = await previous.value
            }
            return await operation()
        }
        activeLifecycleTask = task
        let result = await task.value
        if activeLifecycleTask == task {
            activeLifecycleTask = nil
        }
        return result
    }

    /// Boots the embedded OpenMausBot runtime or takes over an already-running local instance in-place.
    /// Serialized via `runSerializedLifecycle` to prevent duplicate process launches or port races.
    @discardableResult
    public func bootOrTakeOver(port: Int = 8799) async -> LunaEngineSupervisorState {
        await runSerializedLifecycle(coalesceWithExisting: true) {
            await self.performBootOrTakeOverUnlocked(port: port)
        }
    }

    private func performBootOrTakeOverUnlocked(port: Int) async -> LunaEngineSupervisorState {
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

    /// Hot-switches to a staged target slot version with pre-upgrade backup (Zone 4),
    /// 6-probe verification, and automatic rollback within 3 seconds if any probe fails.
    /// Blocked safely when observing an external local OpenMausBot on the target port.
    @discardableResult
    public func switchToSlotWithAutoRollback(targetVersion: String, port: Int = 8799) async -> LunaEngineSupervisorState {
        await runSerializedLifecycle(coalesceWithExisting: false) {
            guard !self.isSandboxedProvider() else {
                self.state = .sandboxedRemoteOnly
                return .sandboxedRemoteOnly
            }

            // Guard against hijacking an external local OpenMausBot already serving the port.
            if case .observingExternal = self.state {
                return self.state
            }
            if self.managedProcess == nil || !(self.managedProcess?.isRunning ?? false) {
                let external = await self.externalHealthProbe(port)
                if external.isHealthy {
                    let legacyPresent = self.layout.hasLegacyOpenMausBotData()
                    let extState = LunaEngineSupervisorState.observingExternal(
                        port: external.port,
                        version: external.version,
                        legacyDataPresent: legacyPresent
                    )
                    self.state = extState
                    return extState
                }
            }

            self.isSwitchingSlot = true
            defer { self.isSwitchingSlot = false }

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

            self.consecutiveCrashRestarts = 0
            return await self.launchActiveSlotWithAutoRollback(
                port: port,
                dataDirectory: dataDir,
                dataMode: dataMode,
                failedCandidateVersion: targetVersion
            )
        }
    }

    /// One-click recovery for end users when engine is rolled back or unavailable.
    @discardableResult
    public func recoverEngine(port: Int = 8799) async -> LunaEngineSupervisorState {
        await runSerializedLifecycle(coalesceWithExisting: false) {
            self.isRecovering = true
            defer { self.isRecovering = false }

            self.consecutiveCrashRestarts = 0
            await self.stopManagedEngineAsync()

            // If current slot is broken and a previous stable slot exists, restore previous first.
            if let current = self.slotManager.resolvedCurrentSlotVersion(),
               let report = self.lastHealthReport, !report.allPassed {
                if (try? self.slotManager.rollbackToPreviousStable(reason: "用户触发一键恢复（跳过异常版本 \(current)）")) != nil {
                    // Rolled back symlink; performBootOrTakeOverUnlocked will launch the restored slot cleanly.
                }
            }
            return await self.performBootOrTakeOverUnlocked(port: port)
        }
    }

    /// Asynchronously stops any managed child process group and cancels the crash watchdog without blocking the main thread.
    public func stopManagedEngineAsync() async {
        watchdogTask?.cancel()
        watchdogTask = nil
        let proc = managedProcess
        managedProcess = nil
        managedProcessStartedAt = nil
        if let proc {
            await proc.terminateGracefully()
        }
    }

    /// Fire-and-forget stop helper for non-async callers (never blocks `@MainActor` with `Thread.sleep`).
    public func stopManagedEngine() {
        watchdogTask?.cancel()
        watchdogTask = nil
        let proc = managedProcess
        managedProcess = nil
        managedProcessStartedAt = nil
        if let proc {
            Task.detached(priority: .userInitiated) {
                await proc.terminateGracefully()
            }
        }
    }

    /// Bounded synchronous cleanup reserved for `NSApplicationDelegate.applicationWillTerminate`.
    public func stopManagedEngineForAppTermination(timeoutSeconds: TimeInterval = 1.2) {
        watchdogTask?.cancel()
        watchdogTask = nil
        let proc = managedProcess
        managedProcess = nil
        managedProcessStartedAt = nil
        proc?.terminateForAppExit(timeoutSeconds: timeoutSeconds)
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
        await stopManagedEngineAsync()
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
            await stopManagedEngineAsync()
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
        await stopManagedEngineAsync()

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
        managedProcessStartedAt = Date()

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
                if proc.isRunning {
                    // Only reset crash counter after the process stays healthy for at least 60 seconds.
                    if let startedAt = self.managedProcessStartedAt,
                       self.consecutiveCrashRestarts > 0,
                       Date().timeIntervalSince(startedAt) >= 60 {
                        self.consecutiveCrashRestarts = 0
                    }
                    continue
                }
                _ = await self.runSerializedLifecycle(coalesceWithExisting: false) {
                    // Re-verify after acquiring the lifecycle lock so an interleaved hot-switch is never interrupted.
                    guard self.managedProcess === proc, !proc.isRunning else {
                        return self.state
                    }
                    guard self.consecutiveCrashRestarts < 3 else {
                        self.state = .unavailable(reason: "本机助手多次意外退出，请点击「一键恢复」尝试修复。")
                        return self.state
                    }
                    self.consecutiveCrashRestarts += 1
                    return await self.launchActiveSlotWithAutoRollback(
                        port: port,
                        dataDirectory: dataDirectory,
                        dataMode: dataMode
                    )
                }
                break
            }
        }
    }

    // MARK: - Default Live Implementations

    /// Pure launch specification builder so CLI arguments and environment variables are deterministically testable.
    public nonisolated static func buildLaunchSpec(
        for request: LunaManagedProcessLaunchRequest,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> LunaManagedProcessLaunchSpec {
        let nodeBinDir = request.nodeExecutable.deletingLastPathComponent().path
        var pathParts: [String] = []
        var seen = Set<String>()

        func appendPath(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            pathParts.append(trimmed)
        }

        appendPath(nodeBinDir)
        if let existingPath = baseEnvironment["PATH"] {
            for component in existingPath.split(separator: ":").map(String.init) {
                appendPath(component)
            }
        }
        for fallback in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] {
            appendPath(fallback)
        }

        var env = baseEnvironment
        env["PATH"] = pathParts.joined(separator: ":")
        env["HOST"] = "0.0.0.0"
        env["OMB_PORT"] = "\(request.port)"
        env["PORT"] = "\(request.port)"
        env["OMB_DATA_DIR"] = request.dataDirectory.path
        env["NO_COLOR"] = "1"

        let arguments = [
            request.entrypointScript.path,
            "serve",
            "--lan",
            "--port", "\(request.port)",
            "--data-dir", request.dataDirectory.path,
            "--no-open",
            "--no-pair",
        ]

        return LunaManagedProcessLaunchSpec(
            executableURL: request.nodeExecutable,
            arguments: arguments,
            workingDirectory: request.workingDirectory,
            environment: env
        )
    }

    public nonisolated static func defaultLaunchManagedProcess(
        _ request: LunaManagedProcessLaunchRequest
    ) throws -> LunaManagedProcessHandle {
        #if os(macOS)
        let spec = buildLaunchSpec(for: request)
        return try spawnProcessInOwnGroup(spec: spec)
        #else
        throw NSError(
            domain: "LunaEngineSupervisor",
            code: 2001,
            userInfo: [NSLocalizedDescriptionKey: "Managed local engine is only supported on macOS"]
        )
        #endif
    }

    #if os(macOS)
    /// Spawns a child process in its own POSIX process group (`POSIX_SPAWN_SETPGROUP`, `pgroup = 0`)
    /// with stdin/stdout/stderr redirected to `/dev/null` and working directory set via `addchdir_np`.
    public nonisolated static func spawnProcessInOwnGroup(
        spec: LunaManagedProcessLaunchSpec,
        graceTimeoutSeconds: TimeInterval = 2.0
    ) throws -> LunaSystemProcessHandle {
        var fileActions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        if #available(macOS 26.0, *) {
            posix_spawn_file_actions_addchdir(&fileActions, spec.workingDirectory.path)
        } else {
            posix_spawn_file_actions_addchdir_np(&fileActions, spec.workingDirectory.path)
        }

        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        let argvStrings = [spec.executableURL.path] + spec.arguments
        let envStrings = spec.environment.map { "\($0.key)=\($0.value)" }

        var cArgv: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
        cArgv.append(nil)
        defer { cArgv.forEach { if let p = $0 { free(p) } } }

        var cEnvp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
        cEnvp.append(nil)
        defer { cEnvp.forEach { if let p = $0 { free(p) } } }

        var pid: pid_t = 0
        let spawnStatus = posix_spawn(
            &pid,
            spec.executableURL.path,
            &fileActions,
            &attr,
            &cArgv,
            &cEnvp
        )
        guard spawnStatus == 0, pid > 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(spawnStatus),
                userInfo: [NSLocalizedDescriptionKey: "Failed to spawn managed process group (errno \(spawnStatus))"]
            )
        }

        return LunaSystemProcessHandle(processIdentifier: pid, graceTimeoutSeconds: graceTimeoutSeconds)
    }
    #endif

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
