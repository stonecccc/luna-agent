import Foundation

/// The 6 mandatory startup health probes run after launching or hot-switching an OpenMausBot slot.
/// All 6 must pass within the 3-second rollback window; otherwise the supervisor automatically rolls back.
public enum LunaHealthProbeKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case processAlive
    case httpHealth
    case doctorCheck
    case botsReadable
    case instancesReadable
    case eventStreamReady

    public var id: String { rawValue }

    /// Plain Chinese label for non-technical users (zero jargon).
    public var humanTitle: String {
        switch self {
        case .processAlive:
            return "本机服务已启动"
        case .httpHealth:
            return "核心响应正常"
        case .doctorCheck:
            return "内部自检无异常"
        case .botsReadable:
            return "助手清单可正常读取"
        case .instancesReadable:
            return "模型配置可正常读取"
        case .eventStreamReady:
            return "实时消息通道畅通"
        }
    }
}

public struct LunaHealthProbeItem: Sendable, Equatable, Identifiable {
    public let kind: LunaHealthProbeKind
    public let passed: Bool
    public let detail: String
    public let latencyMs: Int

    public var id: LunaHealthProbeKind { kind }

    public init(kind: LunaHealthProbeKind, passed: Bool, detail: String, latencyMs: Int = 0) {
        self.kind = kind
        self.passed = passed
        self.detail = detail
        self.latencyMs = latencyMs
    }
}

public struct LunaHealthProbeReport: Sendable, Equatable {
    public let items: [LunaHealthProbeItem]
    public let serverVersion: String?
    public let botCount: Int
    public let readyEngineCount: Int
    public let elapsedMs: Int

    public init(
        items: [LunaHealthProbeItem],
        serverVersion: String? = nil,
        botCount: Int = 0,
        readyEngineCount: Int = 0,
        elapsedMs: Int = 0
    ) {
        self.items = items
        self.serverVersion = serverVersion
        self.botCount = botCount
        self.readyEngineCount = readyEngineCount
        self.elapsedMs = elapsedMs
    }

    public var allPassed: Bool {
        items.count == LunaHealthProbeKind.allCases.count && items.allSatisfy(\.passed)
    }

    public var passedCount: Int {
        items.filter(\.passed).count
    }

    public var failedItems: [LunaHealthProbeItem] {
        items.filter { !$0.passed }
    }

    /// Plain-language failure reason suitable for end-user banner/settings (zero jargon).
    public var plainFailureSummary: String {
        guard let first = failedItems.first else {
            return "全部 6 项体检均已通过。"
        }
        switch first.kind {
        case .processAlive:
            return "新版助手启动后意外退出，已自动切回稳定版本。"
        case .httpHealth:
            return "新版助手未能正常响应，已自动切回稳定版本。"
        case .doctorCheck:
            return "新版助手内部自检发现异常，已自动切回稳定版本。"
        case .botsReadable:
            return "新版助手未能正常读取你的助手数据，已自动切回稳定版本保护数据。"
        case .instancesReadable:
            return "新版助手未能正常读取模型设置，已自动切回稳定版本。"
        case .eventStreamReady:
            return "新版助手实时消息通道未就绪，已自动切回稳定版本。"
        }
    }
}

/// Runs the 6 startup health probes against a local OpenMausBot instance.
public struct LunaEngineHealthProber: Sendable {
    public typealias RunAllProbes = @Sendable (
        _ port: Int,
        _ isProcessAlive: @Sendable () -> Bool,
        _ expectedMinBots: Int
    ) async -> LunaHealthProbeReport

    public let runProbes: RunAllProbes

    public init(
        runProbes: @escaping RunAllProbes = { port, isProcessAlive, expectedMinBots in
            await LunaEngineHealthProber.defaultRunAllProbes(
                port: port,
                isProcessAlive: isProcessAlive,
                expectedMinBots: expectedMinBots
            )
        }
    ) {
        self.runProbes = runProbes
    }

    /// Default live implementation executing all 6 checks with tight timeouts to fit cleanly within 3s.
    public static func defaultRunAllProbes(
        port: Int,
        isProcessAlive: @Sendable () -> Bool,
        expectedMinBots: Int
    ) async -> LunaHealthProbeReport {
        let startedAt = Date()
        var items: [LunaHealthProbeItem] = []

        // Probe 1: Process alive
        let alive = isProcessAlive()
        items.append(LunaHealthProbeItem(
            kind: .processAlive,
            passed: alive,
            detail: alive ? "运行中" : "服务进程未运行",
            latencyMs: 0
        ))

        guard alive, (1...65535).contains(port) else {
            for remaining in LunaHealthProbeKind.allCases where remaining != .processAlive {
                items.append(LunaHealthProbeItem(kind: remaining, passed: false, detail: "等待服务启动"))
            }
            return LunaHealthProbeReport(
                items: items,
                elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1000)
            )
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.8
        config.timeoutIntervalForResource = 1.0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        // Probe 2 & 3: /api/health + doctor check
        let healthStart = Date()
        var serverVersion: String? = nil
        var httpHealthOK = false
        var doctorOK = false
        var doctorDetail = "等待自检"

        if let healthURL = URL(string: "http://127.0.0.1:\(port)/api/health") {
            do {
                let (data, response) = try await session.data(from: healthURL)
                let latency = Int(Date().timeIntervalSince(healthStart) * 1000)
                if let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let app = (json["app"] as? String)?.lowercased()
                    serverVersion = (json["version"] as? String)
                        ?? ((json["server"] as? [String: Any])?["version"] as? String)
                    httpHealthOK = (app == nil || app == "openmausbot")

                    if let doctor = json["doctor"] as? [String: Any] {
                        let problems = (doctor["problems"] as? [Any]) ?? []
                        doctorOK = problems.isEmpty
                        doctorDetail = doctorOK ? "自检通过" : "检测到 \(problems.count) 项异常"
                    } else {
                        doctorOK = httpHealthOK
                        doctorDetail = httpHealthOK ? "自检通过" : "未返回自检信息"
                    }
                }
                items.append(LunaHealthProbeItem(
                    kind: .httpHealth,
                    passed: httpHealthOK,
                    detail: httpHealthOK ? "响应正常" : "核心服务未就绪",
                    latencyMs: latency
                ))
                items.append(LunaHealthProbeItem(
                    kind: .doctorCheck,
                    passed: doctorOK,
                    detail: doctorDetail,
                    latencyMs: latency
                ))
            } catch {
                let latency = Int(Date().timeIntervalSince(healthStart) * 1000)
                items.append(LunaHealthProbeItem(kind: .httpHealth, passed: false, detail: "等待核心响应", latencyMs: latency))
                items.append(LunaHealthProbeItem(kind: .doctorCheck, passed: false, detail: "暂无法自检", latencyMs: latency))
            }
        }

        // Probe 4: /api/bots readable (and protects legacy bot list from unexpected wipe)
        let botsStart = Date()
        var botCount = 0
        var botsOK = false
        var botsDetail = "无法读取助手清单"
        if let botsURL = URL(string: "http://127.0.0.1:\(port)/api/bots") {
            do {
                let (data, response) = try await session.data(from: botsURL)
                if let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let arr = json["bots"] as? [Any] {
                    botCount = arr.filter { entry in
                        guard let dict = entry as? [String: Any] else { return true }
                        return (dict["archived"] as? Bool) != true
                    }.count
                    if expectedMinBots > 0 && botCount < expectedMinBots {
                        botsOK = false
                        botsDetail = "仅读到 \(botCount) 位助手，少于原有的 \(expectedMinBots) 位"
                    } else {
                        botsOK = true
                        botsDetail = botCount > 0 ? "已读取 \(botCount) 位助手" : "已就绪"
                    }
                }
            } catch {
                botsOK = false
            }
        }
        items.append(LunaHealthProbeItem(
            kind: .botsReadable,
            passed: botsOK,
            detail: botsDetail,
            latencyMs: Int(Date().timeIntervalSince(botsStart) * 1000)
        ))

        // Probe 5: /api/instances readable (and counts ready engines for fresh-user onboarding)
        let instStart = Date()
        var instancesOK = false
        var readyEngineCount = 0
        var instDetail = "无法读取模型配置"
        if let instURL = URL(string: "http://127.0.0.1:\(port)/api/instances") {
            do {
                let (data, response) = try await session.data(from: instURL)
                if let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let arr = json["instances"] as? [[String: Any]] {
                    instancesOK = true
                    readyEngineCount = arr.filter { entry in
                        if let snap = entry["snapshot"] as? [String: Any] {
                            let auth = (snap["authenticated"] as? Bool) ?? false
                            let state = (snap["state"] as? String)?.lowercased() ?? ""
                            return auth || state == "ready"
                        }
                        return false
                    }.count
                    instDetail = readyEngineCount > 0 ? "已有 \(readyEngineCount) 个可用模型" : "待配置模型"
                }
            } catch {
                instancesOK = false
            }
        }
        items.append(LunaHealthProbeItem(
            kind: .instancesReadable,
            passed: instancesOK,
            detail: instDetail,
            latencyMs: Int(Date().timeIntervalSince(instStart) * 1000)
        ))

        // Probe 6: /api/events SSE handshake ready
        let sseStart = Date()
        var sseOK = false
        if let sseURL = URL(string: "http://127.0.0.1:\(port)/api/events") {
            var req = URLRequest(url: sseURL)
            req.httpMethod = "GET"
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 0.8
            do {
                let (bytes, response) = try await session.bytes(for: req)
                if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    sseOK = true
                }
                bytes.task.cancel()
            } catch {
                sseOK = false
            }
        }
        items.append(LunaHealthProbeItem(
            kind: .eventStreamReady,
            passed: sseOK,
            detail: sseOK ? "通道畅通" : "实时通道未就绪",
            latencyMs: Int(Date().timeIntervalSince(sseStart) * 1000)
        ))

        return LunaHealthProbeReport(
            items: items,
            serverVersion: serverVersion,
            botCount: botCount,
            readyEngineCount: readyEngineCount,
            elapsedMs: Int(Date().timeIntervalSince(startedAt) * 1000)
        )
    }
}
