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

public enum LunaEngineSupervisorState: Sendable, Equatable {
    case idle
    case probing
    case sandboxedRemoteOnly
    /// Detected an already-running external local OpenMausBot (e.g. port 8799).
    /// Phase 1 invariant: NEVER hijack port 8799, NEVER spawn a duplicate engine, NEVER touch ~/.openmausbot.
    case observingExternal(port: Int, version: String?, legacyDataPresent: Bool)
    /// No external conflict on port 8799; embedded static Node 24 verified and ready for Phase 2 A/B slot hosting.
    case readyToManage(nodeVersion: String, sqliteAvailable: Bool, legacyDataPresent: Bool)
    case unavailable(reason: String)

    public var humanSummary: String {
        switch self {
        case .idle:
            return "尚未检查本机引擎状态"
        case .probing:
            return "正在检查本机引擎状态…"
        case .sandboxedRemoteOnly:
            return "当前为远程连接模式"
        case let .observingExternal(port, version, _):
            if let version, !version.isEmpty {
                return "已检测到本机运行中的智能引擎（端口 \(port)，版本 \(version)），保持原位兼容不抢占"
            }
            return "已检测到本机运行中的智能引擎（端口 \(port)），保持原位兼容不抢占"
        case let .readyToManage(nodeVersion, sqliteAvailable, _):
            let dbText = sqliteAvailable ? "内置数据库就绪" : "数据库待检"
            return "内置独立运行环境已就绪（Node \(nodeVersion)，\(dbText)）"
        case let .unavailable(reason):
            return reason
        }
    }
}

/// Phase 1 standalone engine supervisor:
/// - Initializes the four-zone directory skeleton idempotently
/// - Performs non-destructive in-place environment probing (never hijacks existing port 8799 or moves ~/.openmausbot)
/// - Verifies embedded official static Node v24 LTS under Hardened Runtime
@Observable
@MainActor
public final class LunaEngineSupervisor {
    public static let shared = LunaEngineSupervisor()

    public private(set) var state: LunaEngineSupervisorState = .idle
    public private(set) var lastProbeDate: Date?
    public private(set) var lastNodeVerification: LunaEmbeddedNodeVerification?
    public let layout: LunaStandaloneZoneLayout

    public typealias ExternalHealthProbe = @Sendable (Int) async -> LunaExternalEngineProbeResult
    public typealias NodeVerifier = @Sendable (URL) async throws -> LunaEmbeddedNodeVerification

    private let isSandboxedProvider: @Sendable () -> Bool
    private let externalHealthProbe: ExternalHealthProbe
    private let nodeVerifier: NodeVerifier
    private var activeProbeTask: Task<LunaEngineSupervisorState, Never>?

    public init(
        layout: LunaStandaloneZoneLayout = .live(),
        isSandboxedProvider: @escaping @Sendable () -> Bool = { LunaStandaloneZoneLayout.isRunningInAppSandbox() },
        externalHealthProbe: @escaping ExternalHealthProbe = { await LunaEngineSupervisor.defaultExternalHealthProbe(port: $0) },
        nodeVerifier: @escaping NodeVerifier = { try await LunaEngineSupervisor.defaultVerifyEmbeddedNode(at: $0) }
    ) {
        self.layout = layout
        self.isSandboxedProvider = isSandboxedProvider
        self.externalHealthProbe = externalHealthProbe
        self.nodeVerifier = nodeVerifier
    }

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
                return .unavailable(reason: "无法创建本机运行目录，请检查应用存储权限。")
            }

            let legacyPresent = layout.hasLegacyOpenMausBotData()

            // Step 1: Safe read-only probe of existing local engine (default port 8799).
            // Never bind, kill, or take over an already-running external service in Phase 1.
            let external = await externalHealthProbe(externalPort)
            if external.isHealthy {
                return .observingExternal(
                    port: external.port,
                    version: external.version,
                    legacyDataPresent: legacyPresent
                )
            }

            // Step 2: Verify embedded official static Node 24 LTS subprocess capability.
            guard let nodeURL = layout.embeddedNodeExecutable,
                  layout.hasEmbeddedNodeExecutable()
            else {
                return .unavailable(reason: "未检测到内置运行引擎组件，请重新安装独立版应用。")
            }

            do {
                let verified = try await nodeVerifier(nodeURL)
                guard verified.version.hasPrefix("v24.") else {
                    return .unavailable(reason: "内置运行环境版本不匹配（需 v24 LTS，当前为 \(verified.version)）。")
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
                return .unavailable(reason: "内置运行环境启动自检未通过，请稍后重试或重新安装独立版。")
            }
        }

        activeProbeTask = task
        let result = await task.value
        activeProbeTask = nil
        state = result
        lastProbeDate = Date()
        return result
    }

    // MARK: - Default Live Implementations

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
