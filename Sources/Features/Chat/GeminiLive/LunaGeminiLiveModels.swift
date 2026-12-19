import Foundation

// MARK: - Gemini Live Phase 1+2 协议模型、音频帧工具与确定性状态机

public enum LunaGeminiLivePhase: Equatable, Sendable {
    case idle
    case connecting
    case listening
    case speaking
    case reconnecting
    case sleeping
    case ended
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .connecting, .listening, .speaking, .reconnecting:
            return true
        case .idle, .sleeping, .ended, .failed:
            return false
        }
    }

    public var userFacingStatusText: String {
        switch self {
        case .idle:
            return "准备就绪"
        case .connecting:
            return "正在接通语音…"
        case .listening:
            return "你可以直接说话"
        case .speaking:
            return "正在回复，随时可插话"
        case .reconnecting:
            return "正在为你无缝续接…"
        case .sleeping:
            return "长时间无声音，已自动休眠"
        case .ended:
            return "通话已结束"
        case .failed:
            return "语音连接暂时中断"
        }
    }
}

public enum LunaGeminiLiveRole: String, Codable, Equatable, Sendable {
    case user
    case assistant
}

public struct LunaGeminiLiveTranscriptLine: Identifiable, Equatable, Sendable {
    public let id: String
    public let role: LunaGeminiLiveRole
    public var text: String
    public var isFinal: Bool
    public var timestamp: Date

    public init(
        id: String = UUID().uuidString,
        role: LunaGeminiLiveRole,
        text: String,
        isFinal: Bool,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.isFinal = isFinal
        self.timestamp = timestamp
    }
}

public enum LunaGeminiLiveToolStatus: String, Equatable, Sendable {
    case running
    case dispatched
    case completed
    case failed

    public var isInFlight: Bool {
        self == .running || self == .dispatched
    }
}

public struct LunaGeminiLiveToolCapsule: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public var label: String
    public var status: LunaGeminiLiveToolStatus
    public var summary: String?
    public var asyncPending: Bool
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        label: String,
        status: LunaGeminiLiveToolStatus,
        summary: String? = nil,
        asyncPending: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.label = label
        self.status = status
        self.summary = summary
        self.asyncPending = asyncPending
        self.updatedAt = updatedAt
    }

    public var displayText: String {
        if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return summary
        }
        return label
    }

    public static func defaultFriendlyLabel(forToolName name: String) -> String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "dispatch_to_benben":
            return "主助手正在后台处理…"
        case "get_team_status":
            return "正在查看团队在线状态…"
        case "get_today_todos":
            return "正在查看今日待办…"
        case "get_running_tasks":
            return "正在查看进行中的任务…"
        default:
            return "正在后台处理…"
        }
    }
}

public struct LunaGeminiLiveDispatchedTask: Equatable, Sendable {
    public let task: String
    public let status: String

    public init(task: String, status: String) {
        self.task = task
        self.status = status
    }
}

public struct LunaGeminiLiveSummaryInfo: Equatable, Sendable {
    public let written: Bool
    public let threadId: String?
    public let botId: String?
    public let durationSeconds: Int
    public let summary: String
    public let dispatchedTasks: [LunaGeminiLiveDispatchedTask]

    public init(
        written: Bool,
        threadId: String?,
        botId: String?,
        durationSeconds: Int,
        summary: String,
        dispatchedTasks: [LunaGeminiLiveDispatchedTask]
    ) {
        self.written = written
        self.threadId = threadId
        self.botId = botId
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.dispatchedTasks = dispatchedTasks
    }
}

// MARK: - 网关 URL 与模型白名单构造

public enum LunaGeminiLiveURLBuilder {
    public static func sanitizeModel(_ raw: String?, fallback: String = "gemini-4-live") -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let filtered = String(trimmed.unicodeScalars.filter { allowed.contains($0) })
        return filtered.isEmpty ? fallback : filtered
    }

    public static func isSecureWebSocketDestination(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "wss" { return true }
        guard scheme == "ws", let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        if parts[0] == 100 && (64...127).contains(parts[1]) { return true }
        return false
    }

    /// 严格校验 WebSocket 目标地址与已保存网关地址同源（协议安全等级对应 + host + 归一化端口一致），防止向非网关域名泄露 Bearer Token。
    public static func isSameOriginWithGateway(wsURL: URL, gatewayBaseURL: String) -> Bool {
        let trimmedBase = gatewayBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty, let base = URL(string: trimmedBase) else { return false }
        guard let wsScheme = wsURL.scheme?.lowercased(), let baseScheme = base.scheme?.lowercased() else { return false }
        let schemeMatches: Bool = {
            switch (baseScheme, wsScheme) {
            case ("https", "wss"), ("wss", "wss"), ("http", "ws"), ("ws", "ws"):
                return true
            default:
                return false
            }
        }()
        guard schemeMatches else { return false }
        guard let wsHost = wsURL.host?.lowercased(),
              let baseHost = base.host?.lowercased(),
              !wsHost.isEmpty,
              wsHost == baseHost else { return false }
        func normalizedPort(_ target: URL, scheme: String) -> Int? {
            if let p = target.port { return p }
            if scheme == "https" || scheme == "wss" { return 443 }
            if scheme == "http" || scheme == "ws" { return 80 }
            return nil
        }
        return normalizedPort(wsURL, scheme: wsScheme) == normalizedPort(base, scheme: baseScheme)
    }

    public static func makeWebSocketURL(
        baseURL: String,
        wsPath: String = "/api/ext/gemini-live/ws",
        model: String = "gemini-4-live",
        voice: String = "Aoede",
        threadId: String = "",
        botId: String = "",
        binaryAudio: Bool = true,
        autoStart: Bool = false
    ) -> URL? {
        let trimmedBase = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty else { return nil }
        let normalizedPath = wsPath.hasPrefix("/") ? wsPath : "/\(wsPath)"
        guard var components = URLComponents(string: trimmedBase + normalizedPath) else { return nil }

        switch components.scheme?.lowercased() {
        case "https":
            components.scheme = "wss"
        case "http":
            components.scheme = "ws"
        case "wss", "ws":
            break
        default:
            return nil
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "model", value: sanitizeModel(model)),
            URLQueryItem(name: "voice", value: voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Aoede" : voice),
            URLQueryItem(name: "binaryAudio", value: binaryAudio ? "1" : "0"),
            URLQueryItem(name: "autoStart", value: autoStart ? "1" : "0")
        ]
        let cleanThread = threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanThread.isEmpty {
            items.append(URLQueryItem(name: "threadId", value: cleanThread))
        }
        let cleanBot = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBot.isEmpty {
            items.append(URLQueryItem(name: "botId", value: cleanBot))
        }
        components.queryItems = items
        return components.url
    }
}

// MARK: - 上行 JSON 消息构造（客户端 → 网关）

public enum LunaGeminiLiveOutbound {
    public static func sessionStartJSON(
        model: String = "gemini-4-live",
        voice: String = "Aoede",
        threadId: String = "",
        botId: String = "",
        binaryAudio: Bool = true,
        enableTools: Bool = true,
        writeSummary: Bool = true,
        resumptionHandle: String? = nil
    ) -> String? {
        var obj: [String: Any] = [
            "type": "session.start",
            "model": LunaGeminiLiveURLBuilder.sanitizeModel(model),
            "voice": voice.isEmpty ? "Aoede" : voice,
            "threadId": threadId,
            "botId": botId,
            "binaryAudio": binaryAudio,
            "enableTools": enableTools,
            "writeSummary": writeSummary
        ]
        if let resumptionHandle, !resumptionHandle.isEmpty {
            obj["resumptionHandle"] = resumptionHandle
        } else {
            obj["resumptionHandle"] = NSNull()
        }
        return serializeJSON(obj)
    }

    public static func audioStreamEndJSON() -> String {
        #"{"type":"audio_stream_end"}"#
    }

    public static func textInputJSON(_ text: String) -> String? {
        serializeJSON(["type": "text_input", "text": text])
    }

    public static func pingJSON(timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> String? {
        serializeJSON(["type": "ping", "ts": timestampMs])
    }

    public static func sessionEndJSON(writeSummary: Bool = true) -> String? {
        serializeJSON(["type": "session.end", "writeSummary": writeSummary])
    }

    public static func audioChunkJSON(pcm16kData: Data) -> String? {
        serializeJSON([
            "type": "audio_chunk",
            "data": pcm16kData.base64EncodedString(),
            "mimeType": "audio/pcm;rate=16000"
        ])
    }

    private static func serializeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - 下行 JSON 事件解析（网关 → 客户端）

public enum LunaGeminiLiveServerEvent: Equatable, Sendable {
    case sessionReady(
        sessionId: String,
        model: String,
        voice: String,
        binaryAudio: Bool,
        resumed: Bool,
        idleSleepSeconds: Int,
        tools: [String]
    )
    case audioChunk(base64Data: String, mimeType: String?)
    case interrupted
    case turnComplete
    case transcript(role: LunaGeminiLiveRole, text: String, isFinal: Bool, ts: Int64?)
    case toolCall(callId: String, name: String, label: String?, status: String, taskSummary: String?)
    case toolResult(callId: String, name: String, status: String, summary: String?, asyncPending: Bool, threadId: String?)
    case sessionResuming(reason: String?, attempt: Int)
    case sessionResumed(attempt: Int, handle: String?)
    case idleWarning(remainingSeconds: Int, message: String)
    case idleSleep(reason: String?, message: String)
    case summarySaved(LunaGeminiLiveSummaryInfo)
    case pong(ts: Int64?)
    case error(code: String, message: String, recoverable: Bool)
    case unknown(String)

    public static func parse(text: String) -> LunaGeminiLiveServerEvent? {
        guard let data = text.data(using: .utf8) else { return nil }
        return parse(data: data)
    }

    public static func parse(data: Data) -> LunaGeminiLiveServerEvent? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = (raw["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !type.isEmpty else {
            return nil
        }

        switch type {
        case "session.ready":
            let sessionId = (raw["sessionId"] as? String) ?? ""
            let model = (raw["model"] as? String) ?? "gemini-4-live"
            let voice = (raw["voice"] as? String) ?? "Aoede"
            let binaryAudio = (raw["binaryAudio"] as? Bool) ?? true
            let resumed = (raw["resumed"] as? Bool) ?? false
            let idleSleepSeconds = (raw["idleSleepSeconds"] as? Int) ?? 90
            let tools = (raw["tools"] as? [String]) ?? []
            return .sessionReady(
                sessionId: sessionId,
                model: model,
                voice: voice,
                binaryAudio: binaryAudio,
                resumed: resumed,
                idleSleepSeconds: idleSleepSeconds,
                tools: tools
            )

        case "audio_chunk":
            let b64 = (raw["data"] as? String) ?? ""
            let mime = raw["mimeType"] as? String
            return .audioChunk(base64Data: b64, mimeType: mime)

        case "interrupted":
            return .interrupted

        case "turn_complete":
            return .turnComplete

        case "transcript":
            let roleStr = ((raw["role"] as? String) ?? "assistant").lowercased()
            let role: LunaGeminiLiveRole = (roleStr == "user") ? .user : .assistant
            let text = (raw["text"] as? String) ?? ""
            let isFinal = (raw["final"] as? Bool) ?? true
            let ts = (raw["ts"] as? NSNumber)?.int64Value
            return .transcript(role: role, text: text, isFinal: isFinal, ts: ts)

        case "tool_call":
            let callId = (raw["callId"] as? String) ?? UUID().uuidString
            let name = (raw["name"] as? String) ?? ""
            let label = raw["label"] as? String
            let status = (raw["status"] as? String) ?? "running"
            let args = raw["args"] as? [String: Any]
            let taskSummary = args?["task"] as? String
            return .toolCall(callId: callId, name: name, label: label, status: status, taskSummary: taskSummary)

        case "tool_result":
            let callId = (raw["callId"] as? String) ?? ""
            let name = (raw["name"] as? String) ?? ""
            let status = (raw["status"] as? String) ?? "completed"
            let summary = raw["summary"] as? String
            let asyncPending = (raw["asyncPending"] as? Bool) ?? false
            let threadId = raw["threadId"] as? String
            return .toolResult(
                callId: callId,
                name: name,
                status: status,
                summary: summary,
                asyncPending: asyncPending,
                threadId: threadId
            )

        case "session.resuming":
            let reason = raw["reason"] as? String
            let attempt = (raw["attempt"] as? Int) ?? 1
            return .sessionResuming(reason: reason, attempt: attempt)

        case "session.resumed":
            let attempt = (raw["attempt"] as? Int) ?? 1
            let handle = raw["handle"] as? String
            return .sessionResumed(attempt: attempt, handle: handle)

        case "idle_warning":
            let remaining = (raw["remainingSeconds"] as? Int) ?? 15
            let msg = (raw["message"] as? String) ?? "长时间未听到声音，\(remaining) 秒后将自动休眠。"
            return .idleWarning(remainingSeconds: remaining, message: msg)

        case "idle_sleep":
            let reason = raw["reason"] as? String
            let msg = (raw["message"] as? String) ?? "长时间未检测到声音，已自动休眠并保存本次通话摘要。"
            return .idleSleep(reason: reason, message: msg)

        case "summary_saved":
            let written = (raw["written"] as? Bool) ?? false
            let threadId = raw["threadId"] as? String
            let botId = raw["botId"] as? String
            let duration = (raw["durationSeconds"] as? Int) ?? 0
            let summary = (raw["summary"] as? String) ?? ""
            let rawTasks = (raw["dispatchedTasks"] as? [[String: Any]]) ?? []
            let tasks = rawTasks.compactMap { item -> LunaGeminiLiveDispatchedTask? in
                guard let task = item["task"] as? String else { return nil }
                return LunaGeminiLiveDispatchedTask(task: task, status: (item["status"] as? String) ?? "completed")
            }
            return .summarySaved(LunaGeminiLiveSummaryInfo(
                written: written,
                threadId: threadId,
                botId: botId,
                durationSeconds: duration,
                summary: summary,
                dispatchedTasks: tasks
            ))

        case "pong":
            let ts = (raw["ts"] as? NSNumber)?.int64Value
            return .pong(ts: ts)

        case "error":
            let code = (raw["code"] as? String) ?? "UNKNOWN"
            let msg = (raw["message"] as? String) ?? ""
            let recoverable = (raw["recoverable"] as? Bool) ?? false
            return .error(code: code, message: msg, recoverable: recoverable)

        default:
            return .unknown(type)
        }
    }
}

// MARK: - 人话报错翻译（零错误码、零技术黑话）

public enum LunaGeminiLiveErrorTranslator {
    public static func friendlyMessage(code: String, serverMessage: String) -> String {
        switch code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "API_KEY_UNAVAILABLE":
            return "电脑端还没有配好实时语音服务，请先在电脑端完成语音配置后再试。"
        case "SESSION_LIMIT_REACHED":
            return "当前同时开启的语音通话太多了，请先挂断其他设备上的通话再试。"
        case "UPSTREAM_CONNECT_FAILED":
            return "暂时连不上语音服务，请检查电脑网络后点下方按钮重试。"
        case "UPSTREAM_CLOSED":
            return "语音连接意外断开了，点一下重新连接就能继续聊。"
        case "INVALID_MESSAGE":
            return "刚才的语音指令没传过去，可以继续说话或重连试试。"
        case "UNAUTHORIZED", "AUTH_FAILED":
            return "连接口令已失效，请回到设置重新扫码连接电脑。"
        case "DIRECT_KEY_MISSING":
            return "还没有配置实时语音密钥，点下方按钮填好就能开始通话。"
        case "DIRECT_AUTH_FAILED", "UNAUTHENTICATED", "PERMISSION_DENIED":
            return "语音密钥无效或没有开通实时语音权限，请检查并重新填写。"
        default:
            let cleaned = serverMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && !containsTechnicalJargon(cleaned) {
                return cleaned
            }
            return "实时语音暂时连不上，请确认电脑在线后点下方按钮重试。"
        }
    }

    public static func friendlyNetworkError(_ error: Error) -> String {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "手机现在没有连上网，请检查网络后重试。"
            case .timedOut:
                return "接通超时了，请确认电脑开机并在线后重试。"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "暂时联系不上你的电脑，请确认网络畅通后重试。"
            case .userAuthenticationRequired:
                return "连接口令已失效，请重新配对电脑后再试。"
            default:
                break
            }
        }
        return "语音连接不小心断开了，点下方按钮就能重新接通。"
    }

    private static func containsTechnicalJargon(_ text: String) -> Bool {
        let lower = text.lowercased()
        let forbidden = ["http ", "401", "403", "404", "500", "502", "503", "websocket", "json", "api_key", "token", "exception", "error:"]
        return forbidden.contains { lower.contains($0) }
    }
}

// MARK: - 确定性状态机（供 Session 与回归单测共同使用）

public struct LunaGeminiLiveSessionSnapshot: Equatable, Sendable {
    public var activeMode: LunaGeminiLiveTransportMode = .gatewayProxy
    public var phase: LunaGeminiLivePhase = .idle
    public var sessionId: String = ""
    public var model: String = "gemini-4-live"
    public var voice: String = "Aoede"
    public var binaryAudio: Bool = true
    public var idleSleepSeconds: Int = 90
    public var resumptionHandle: String? = nil
    public var transcripts: [LunaGeminiLiveTranscriptLine] = []
    public var toolCapsules: [LunaGeminiLiveToolCapsule] = []
    public var idleWarningMessage: String? = nil
    public var idleRemainingSeconds: Int? = nil
    public var sleepNoticeMessage: String? = nil
    public var summaryInfo: LunaGeminiLiveSummaryInfo? = nil
    public var transientNotice: String? = nil

    public init() {}
}

public struct LunaGeminiLiveSideEffects: Equatable, Sendable {
    public var shouldFlushPlaybackQueue: Bool = false
    public var shouldStopAudioEngine: Bool = false
    public var shouldRefreshChatThread: Bool = false
    public var decodedAudioPCM24k: Data? = nil

    public init() {}
}

public enum LunaGeminiLiveReducer {
    public static func apply(
        event: LunaGeminiLiveServerEvent,
        to state: inout LunaGeminiLiveSessionSnapshot,
        now: Date = Date()
    ) -> LunaGeminiLiveSideEffects {
        var effects = LunaGeminiLiveSideEffects()

        switch event {
        case let .sessionReady(sessionId, model, voice, binaryAudio, _, idleSleepSeconds, _):
            state.sessionId = sessionId
            state.model = model
            state.voice = voice
            state.binaryAudio = binaryAudio
            state.idleSleepSeconds = max(15, idleSleepSeconds)
            state.phase = .listening
            state.idleWarningMessage = nil
            state.idleRemainingSeconds = nil
            state.sleepNoticeMessage = nil
            state.transientNotice = nil

        case let .audioChunk(base64Data, _):
            if let pcm = Data(base64Encoded: base64Data), !pcm.isEmpty {
                effects.decodedAudioPCM24k = pcm
                state.phase = .speaking
                state.idleWarningMessage = nil
                state.idleRemainingSeconds = nil
            }

        case .interrupted:
            effects.shouldFlushPlaybackQueue = true
            if state.phase == .speaking || state.phase == .reconnecting {
                state.phase = .listening
            }
            state.idleWarningMessage = nil
            state.idleRemainingSeconds = nil

        case .turnComplete:
            if state.phase == .speaking {
                state.phase = .listening
            }

        case let .transcript(role, rawText, isFinal, _):
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { break }
            state.idleWarningMessage = nil
            state.idleRemainingSeconds = nil
            if let lastIdx = state.transcripts.indices.last,
               state.transcripts[lastIdx].role == role,
               !state.transcripts[lastIdx].isFinal {
                state.transcripts[lastIdx].text = text
                state.transcripts[lastIdx].isFinal = isFinal
                state.transcripts[lastIdx].timestamp = now
            } else {
                state.transcripts.append(LunaGeminiLiveTranscriptLine(
                    role: role,
                    text: text,
                    isFinal: isFinal,
                    timestamp: now
                ))
                if state.transcripts.count > 60 {
                    state.transcripts.removeFirst(state.transcripts.count - 60)
                }
            }

        case let .toolCall(callId, name, rawLabel, _, _):
            let label = {
                let cleaned = (rawLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? LunaGeminiLiveToolCapsule.defaultFriendlyLabel(forToolName: name) : cleaned
            }()
            if let idx = state.toolCapsules.firstIndex(where: { $0.id == callId }) {
                state.toolCapsules[idx].label = label
                state.toolCapsules[idx].status = .running
                state.toolCapsules[idx].updatedAt = now
            } else {
                state.toolCapsules.append(LunaGeminiLiveToolCapsule(
                    id: callId,
                    name: name,
                    label: label,
                    status: .running,
                    updatedAt: now
                ))
                if state.toolCapsules.count > 6 {
                    state.toolCapsules.removeFirst(state.toolCapsules.count - 6)
                }
            }

        case let .toolResult(callId, name, rawStatus, summary, asyncPending, _):
            let mappedStatus: LunaGeminiLiveToolStatus = {
                switch rawStatus.lowercased() {
                case "dispatched", "pending", "running":
                    return .dispatched
                case "failed", "error":
                    return .failed
                default:
                    return .completed
                }
            }()
            if let idx = state.toolCapsules.firstIndex(where: { $0.id == callId || (!callId.isEmpty && $0.id == callId) }) {
                state.toolCapsules[idx].status = mappedStatus
                state.toolCapsules[idx].summary = summary
                state.toolCapsules[idx].asyncPending = asyncPending
                state.toolCapsules[idx].updatedAt = now
            } else {
                let label = LunaGeminiLiveToolCapsule.defaultFriendlyLabel(forToolName: name)
                state.toolCapsules.append(LunaGeminiLiveToolCapsule(
                    id: callId.isEmpty ? UUID().uuidString : callId,
                    name: name,
                    label: label,
                    status: mappedStatus,
                    summary: summary,
                    asyncPending: asyncPending,
                    updatedAt: now
                ))
            }

        case .sessionResuming:
            if state.phase.isActive {
                state.phase = .reconnecting
            }

        case let .sessionResumed(_, handle):
            if let handle, !handle.isEmpty {
                state.resumptionHandle = handle
            }
            if state.phase == .reconnecting || state.phase == .connecting {
                state.phase = .listening
            }

        case let .idleWarning(remainingSeconds, message):
            state.idleRemainingSeconds = remainingSeconds
            state.idleWarningMessage = message

        case let .idleSleep(_, message):
            state.phase = .sleeping
            state.idleWarningMessage = nil
            state.idleRemainingSeconds = nil
            state.sleepNoticeMessage = message
            effects.shouldFlushPlaybackQueue = true
            effects.shouldStopAudioEngine = true

        case let .summarySaved(info):
            state.summaryInfo = info
            if info.written {
                effects.shouldRefreshChatThread = true
            }

        case .pong, .unknown:
            break

        case let .error(code, message, recoverable):
            let friendly = LunaGeminiLiveErrorTranslator.friendlyMessage(code: code, serverMessage: message)
            if recoverable {
                state.transientNotice = friendly
            } else {
                state.phase = .failed(friendly)
                effects.shouldFlushPlaybackQueue = true
                effects.shouldStopAudioEngine = true
            }
        }

        return effects
    }
}

// MARK: - PCM16LE 音频帧工具（16k 上行 / 24k 下行 / RMS 电平）

public enum LunaPCM16Codec {
    /// 将 16-bit signed little-endian PCM 字节流转为归一化 Float32 [-1, 1] 样本数组，同时返回 RMS 音量电平 [0, 1]
    public static func decodePCM16LEToFloat32(_ data: Data) -> (samples: [Float], level: Float) {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return ([], 0) }
        var samples = [Float](repeating: 0, count: sampleCount)
        var sumSquares: Double = 0

        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            for i in 0..<sampleCount {
                let lo = UInt16(base.load(fromByteOffset: i * 2, as: UInt8.self))
                let hi = UInt16(base.load(fromByteOffset: i * 2 + 1, as: UInt8.self))
                let int16Val = Int16(bitPattern: lo | (hi << 8))
                let f = Float(int16Val) / 32768.0
                samples[i] = f
                sumSquares += Double(f * f)
            }
        }

        let rms = Float(sqrt(sumSquares / Double(sampleCount)))
        let normalized = min(1.0, max(0.0, rms * 3.8))
        return (samples, normalized)
    }

    /// 计算 PCM16LE 数据的归一化音量电平 [0, 1]
    public static func normalizedLevel(pcm16LE data: Data) -> Float {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return 0 }
        var sumSquares: Double = 0
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            for i in 0..<sampleCount {
                let lo = UInt16(base.load(fromByteOffset: i * 2, as: UInt8.self))
                let hi = UInt16(base.load(fromByteOffset: i * 2 + 1, as: UInt8.self))
                let int16Val = Int16(bitPattern: lo | (hi << 8))
                let f = Double(int16Val) / 32768.0
                sumSquares += f * f
            }
        }
        let rms = Float(sqrt(sumSquares / Double(sampleCount)))
        return min(1.0, max(0.0, rms * 4.2))
    }

    /// 将 Float32 样本数组编码为 16-bit signed little-endian PCM 字节流
    public static func encodeFloat32ToPCM16LE(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var out = Data(count: samples.count * 2)
        out.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            for i in 0..<samples.count {
                let clamped = max(-1.0, min(1.0, samples[i]))
                let scaled = Int16(clamped >= 1.0 ? Int16.max : Int16(clamped * 32767.0))
                let bits = UInt16(bitPattern: scaled)
                base.storeBytes(of: UInt8(bits & 0xFF), toByteOffset: i * 2, as: UInt8.self)
                base.storeBytes(of: UInt8((bits >> 8) & 0xFF), toByteOffset: i * 2 + 1, as: UInt8.self)
            }
        }
        return out
    }
}

// MARK: - 双通道传输模式与路由择优（网关代理优先，用户自有 Keychain 密钥直连兜底）

public enum LunaGeminiLiveTransportMode: String, Equatable, Sendable {
    /// 经已配对电脑/网关扩展服务代理（支持后台派活工具与挂断摘要回写，客户端零密钥）
    case gatewayProxy
    /// 用户自有密钥直连 Google Live 实时语音服务（公测/独立模式开箱即用，密钥仅存本机 Keychain）
    case directGoogleAPI
}

public enum LunaGeminiLiveRouteResolution: Equatable, Sendable {
    case gatewayProxy
    case directGoogleAPI
    case unavailable
}

public enum LunaGeminiLiveRouteResolver {
    public static func resolve(
        serverSupportsGateway: Bool,
        gatewayBaseURL: String,
        hasDirectGoogleKey: Bool
    ) -> LunaGeminiLiveRouteResolution {
        let trimmedBase = gatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if serverSupportsGateway && !trimmedBase.isEmpty {
            return .gatewayProxy
        }
        if hasDirectGoogleKey {
            return .directGoogleAPI
        }
        return .unavailable
    }
}

// MARK: - Google Live API 官方直连协议编解码（v1beta BidiGenerateContent）

public enum LunaGoogleLiveDirectProtocol {
    public static let endpointURLString =
        "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    public static let defaultDirectModel = "gemini-2.5-flash-native-audio-preview-12-2025"

    /// 构造带 Header 鉴权的直连请求（密钥走 x-goog-api-key 请求头，绝不拼进 URL Query）
    public static func makeWebSocketRequest(apiKey: String, timeout: TimeInterval = 20) -> URLRequest? {
        let cleaned = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let url = URL(string: endpointURLString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(cleaned, forHTTPHeaderField: "x-goog-api-key")
        return req
    }

    public static func normalizedModelPath(_ rawModel: String) -> String {
        let cleaned = LunaGeminiLiveURLBuilder.sanitizeModel(rawModel)
        let effective = cleaned.isEmpty ? defaultDirectModel : cleaned
        return effective.hasPrefix("models/") ? effective : "models/\(effective)"
    }

    /// 构造官方 BidiGenerateContent 首帧 setup JSON
    public static func setupJSON(
        model: String = defaultDirectModel, voice: String = "Aoede",
        botDisplayName: String = "", customInstruction: String = ""
    ) -> String? {
        let cleanVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Aoede" : voice
        let personaName = botDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let roleHint = personaName.isEmpty ? "你是用户的贴心实时语音助手。" : "你是「\(personaName)」，用户的贴心实时语音助手。"
        let extra = customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let systemText = "\(roleHint) 请用自然、简短、口语化的中文回复，像真人面对面聊天一样直接给结论；用户随时可以打断插话，被打断时顺着新问题继续聊。\(extra.isEmpty ? "" : " 额外风格要求：\(extra)")"
        let payload: [String: Any] = [
            "setup": [
                "model": normalizedModelPath(model),
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": [
                            "prebuiltVoiceConfig": [
                                "voiceName": cleanVoice
                            ]
                        ]
                    ]
                ],
                "inputAudioTranscription": [:] as [String: Any],
                "outputAudioTranscription": [:] as [String: Any],
                "systemInstruction": [
                    "parts": [
                        ["text": systemText]
                    ]
                ]
            ]
        ]
        return serializeJSON(payload)
    }

    /// 构造上行 16kHz PCM16LE 实时音频帧
    public static func realtimeAudioJSON(pcm16kData: Data) -> String? {
        guard !pcm16kData.isEmpty else { return nil }
        let payload: [String: Any] = [
            "realtimeInput": [
                "mediaChunks": [
                    [
                        "mimeType": "audio/pcm;rate=16000",
                        "data": pcm16kData.base64EncodedString()
                    ]
                ]
            ]
        ]
        return serializeJSON(payload)
    }

    /// 构造静音/闭麦结束通知帧
    public static func audioStreamEndJSON() -> String {
        #"{"realtimeInput":{"audioStreamEnd":true}}"#
    }

    /// 将官方下行 JSON 翻译为统一的 LunaGeminiLiveServerEvent 列表，直接复用同一套状态机
    public static func parseServerEvents(
        from data: Data,
        model: String = defaultDirectModel,
        voice: String = "Aoede"
    ) -> [LunaGeminiLiveServerEvent] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var events: [LunaGeminiLiveServerEvent] = []

        if raw["setupComplete"] != nil {
            events.append(.sessionReady(
                sessionId: "direct-\(UUID().uuidString.prefix(8))",
                model: model,
                voice: voice,
                binaryAudio: false,
                resumed: false,
                idleSleepSeconds: 90,
                tools: []
            ))
        }

        if let errObj = raw["error"] as? [String: Any] {
            let status = (errObj["status"] as? String) ?? ""
            let codeNum = errObj["code"] as? Int
            let msg = (errObj["message"] as? String) ?? ""
            let mappedCode: String
            if codeNum == 401 || codeNum == 403 || status == "UNAUTHENTICATED" || status == "PERMISSION_DENIED" {
                mappedCode = "DIRECT_AUTH_FAILED"
            } else {
                mappedCode = status.isEmpty ? "UPSTREAM_CLOSED" : status
            }
            events.append(.error(code: mappedCode, message: msg, recoverable: false))
        }

        if raw["goAway"] != nil {
            events.append(.sessionResuming(reason: "go_away", attempt: 1))
        }

        if let serverContent = raw["serverContent"] as? [String: Any] {
            if (serverContent["interrupted"] as? Bool) == true {
                events.append(.interrupted)
            }

            if let inputTrans = serverContent["inputTranscription"] as? [String: Any],
               let text = inputTrans["text"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                events.append(.transcript(role: .user, text: text, isFinal: false, ts: nil))
            }

            if let outputTrans = serverContent["outputTranscription"] as? [String: Any],
               let text = outputTrans["text"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                events.append(.transcript(role: .assistant, text: text, isFinal: false, ts: nil))
            }

            if let modelTurn = serverContent["modelTurn"] as? [String: Any],
               let parts = modelTurn["parts"] as? [[String: Any]] {
                for part in parts {
                    if let inline = part["inlineData"] as? [String: Any],
                       let b64 = inline["data"] as? String,
                       !b64.isEmpty {
                        let mime = (inline["mimeType"] as? String) ?? "audio/pcm;rate=24000"
                        if mime.lowercased().hasPrefix("audio/pcm") {
                            events.append(.audioChunk(base64Data: b64, mimeType: mime))
                        }
                    }
                }
            }

            if (serverContent["turnComplete"] as? Bool) == true {
                events.append(.turnComplete)
            }
        }

        return events
    }

    private static func serializeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
