import AVFoundation
import Foundation
import Observation

// MARK: - Gemini Live 实时语音会话控制器（WebSocket 双向二进制音频 + 异步工具状态 + 挂断摘要回写）

@MainActor
@Observable
public final class LunaGeminiLiveSession {
    public private(set) var snapshot = LunaGeminiLiveSessionSnapshot()
    public private(set) var isMuted: Bool = false
    public private(set) var inputLevel: Float = 0
    public private(set) var outputLevel: Float = 0
    public private(set) var callDurationSeconds: Int = 0
    public private(set) var isEnding: Bool = false
    public private(set) var didRequestThreadRefresh: Bool = false
    public private(set) var needsDirectKeyConfiguration: Bool = false

    public static var hasDirectGoogleKey: Bool {
        LunaKeychain.hasGoogleLiveAPIKey
    }

    public static var isVoiceCallAvailable: Bool {
        ServerCapabilitiesStore.shared.supportsGeminiLive || LunaKeychain.hasGoogleLiveAPIKey
    }

    @ObservationIgnored private let botDisplayName: String
    @ObservationIgnored private let threadId: String
    @ObservationIgnored private let botId: String
    @ObservationIgnored private let onRefreshChatThread: (@MainActor () async -> Void)?

    @ObservationIgnored private let audioEngine = LunaGeminiLiveAudioEngine()
    @ObservationIgnored private var wsTask: URLSessionWebSocketTask?
    @ObservationIgnored private var receiveTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var durationTask: Task<Void, Never>?
    @ObservationIgnored private var summaryWaitContinuation: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var isClosedIntentionally = false

    public init(
        botDisplayName: String = "",
        threadId: String,
        botId: String,
        onRefreshChatThread: (@MainActor () async -> Void)? = nil
    ) {
        self.botDisplayName = botDisplayName
        self.threadId = threadId
        self.botId = botId
        self.onRefreshChatThread = onRefreshChatThread
        configureAudioCallbacks()
    }

    public var formattedDuration: String {
        let m = callDurationSeconds / 60
        let s = callDurationSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    // MARK: - 生命周期控制

    public func startCall() async {
        guard !snapshot.phase.isActive else { return }
        isClosedIntentionally = false
        isEnding = false
        isMuted = false
        inputLevel = 0
        outputLevel = 0
        callDurationSeconds = 0
        didRequestThreadRefresh = false
        needsDirectKeyConfiguration = false

        snapshot = LunaGeminiLiveSessionSnapshot()
        snapshot.phase = .connecting

        let maus = LunaMausBotStore.shared
        let baseURL = APIClient.trimBaseURL(maus.baseURL)
        let prefs = LunaGeminiLiveSettingsStore.shared.preferences
        let route = LunaGeminiLivePreferences.resolveRoute(
            preference: prefs.routePreference,
            serverSupportsGateway: ServerCapabilitiesStore.shared.supportsGeminiLive,
            gatewayBaseURL: baseURL,
            hasDirectGoogleKey: LunaKeychain.hasGoogleLiveAPIKey
        )

        if route == .unavailable {
            needsDirectKeyConfiguration = true
            snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyMessage(code: "DIRECT_KEY_MISSING", serverMessage: ""))
            return
        }

        let granted = await requestMicrophonePermission()
        guard granted else {
            snapshot.phase = .failed("还没有开启麦克风权限，请前往系统设置允许访问麦克风后再试。")
            return
        }

        switch route {
        case .gatewayProxy:
            await startGatewayProxyCall(baseURL: baseURL, token: maus.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines))
        case .directGoogleAPI:
            await startDirectGoogleLiveCall()
        case .unavailable:
            needsDirectKeyConfiguration = true
            snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyMessage(code: "DIRECT_KEY_MISSING", serverMessage: ""))
        }
    }

    private func startGatewayProxyCall(baseURL: String, token: String) async {
        snapshot.activeMode = .gatewayProxy
        let prefs = LunaGeminiLiveSettingsStore.shared.preferences
        let cap = ServerCapabilitiesStore.shared.geminiLiveCapability
        let wsPath = cap?.resolvedWSPath ?? "/api/ext/gemini-live/ws"
        let customModel = LunaGeminiLivePreferences.sanitizedCustomModel(prefs.customModel)
        let model = customModel.isEmpty ? (cap?.resolvedDefaultModel ?? "gemini-4-live") : customModel
        let selectedVoice = prefs.voice.rawValue
        let writeSummary = prefs.writeSummaryEnabled
        let heartbeatSec = cap?.resolvedHeartbeatIntervalSeconds ?? 20

        guard let wsURL = LunaGeminiLiveURLBuilder.makeWebSocketURL(
            baseURL: baseURL,
            wsPath: wsPath,
            model: model,
            voice: selectedVoice,
            threadId: threadId,
            botId: botId,
            binaryAudio: true,
            autoStart: false
        ) else {
            snapshot.phase = .failed("还没有连接好你的电脑，请回到设置检查连接后再试。")
            return
        }

        guard LunaGeminiLiveURLBuilder.isSecureWebSocketDestination(wsURL),
              LunaGeminiLiveURLBuilder.isSameOriginWithGateway(wsURL: wsURL, gatewayBaseURL: baseURL) else {
            snapshot.phase = .failed("当前网络地址不够安全，无法开启语音通话，请改用安全远程通道或同一 Wi-Fi。")
            return
        }

        let request = APIClient.makeBearerRequest(
            url: wsURL,
            method: "GET",
            token: token,
            timeout: 20
        )

        let task = LunaNetworkTransport.shared.webSocketTask(with: request)
        self.wsTask = task
        task.resume()

        // 建连后立即发送 session.start 首帧
        if let startText = LunaGeminiLiveOutbound.sessionStartJSON(
            model: model,
            voice: selectedVoice,
            threadId: threadId,
            botId: botId,
            binaryAudio: true,
            enableTools: cap?.toolsEnabled ?? true,
            writeSummary: writeSummary,
            resumptionHandle: snapshot.resumptionHandle
        ) {
            do {
                try await task.send(.string(startText))
            } catch {
                teardownTransportAndAudio()
                snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyNetworkError(error))
                return
            }
        }

        // 启动原生全双工音频引擎（单 AVAudioEngine + 硬件 AEC）
        do {
            try await audioEngine.start()
            audioEngine.setMuted(false)
        } catch {
            teardownTransportAndAudio()
            snapshot.phase = .failed(APIClient.friendlyErrorMessage(error, fallback: "语音通话连接失败，请检查网络后重试。"))
            return
        }

        startReceiveLoop(task: task)
        startHeartbeatLoop(intervalSeconds: heartbeatSec)
        startDurationTimer()
    }

    private func startDirectGoogleLiveCall() async {
        let prefs = LunaGeminiLiveSettingsStore.shared.preferences
        let customModel = LunaGeminiLivePreferences.sanitizedCustomModel(prefs.customModel)
        let directModel = customModel.isEmpty ? LunaGoogleLiveDirectProtocol.defaultDirectModel : customModel
        let selectedVoice = prefs.voice.rawValue
        snapshot.activeMode = .directGoogleAPI
        snapshot.binaryAudio = false
        snapshot.model = directModel

        guard let apiKey = LunaKeychain.loadGoogleLiveAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty,
              let request = LunaGoogleLiveDirectProtocol.makeWebSocketRequest(apiKey: apiKey) else {
            needsDirectKeyConfiguration = true
            snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyMessage(code: "DIRECT_KEY_MISSING", serverMessage: ""))
            return
        }

        let task = LunaNetworkTransport.shared.webSocketTask(with: request)
        self.wsTask = task
        task.resume()

        if let setupText = LunaGoogleLiveDirectProtocol.setupJSON(
            model: directModel,
            voice: selectedVoice,
            botDisplayName: botDisplayName,
            customInstruction: prefs.customInstruction
        ) {
            do {
                try await task.send(.string(setupText))
            } catch {
                teardownTransportAndAudio()
                snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyNetworkError(error))
                return
            }
        }

        do {
            try await audioEngine.start()
            audioEngine.setMuted(false)
        } catch {
            teardownTransportAndAudio()
            snapshot.phase = .failed(APIClient.friendlyErrorMessage(error, fallback: "语音通话连接失败，请检查网络后重试。"))
            return
        }

        startReceiveLoop(task: task)
        startDurationTimer()
    }

    public func saveDirectGoogleKeyAndReconnect(_ rawKey: String) async {
        let cleaned = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        LunaKeychain.saveGoogleLiveAPIKey(cleaned)
        needsDirectKeyConfiguration = false
        await reconnect()
    }

    public func toggleMute() {
        guard snapshot.phase.isActive else { return }
        isMuted.toggle()
        audioEngine.setMuted(isMuted)
        if isMuted {
            inputLevel = 0
            switch snapshot.activeMode {
            case .gatewayProxy:
                sendTextFrame(LunaGeminiLiveOutbound.audioStreamEndJSON())
            case .directGoogleAPI:
                sendTextFrame(LunaGoogleLiveDirectProtocol.audioStreamEndJSON())
            }
        }
    }

    /// 主动挂断：停止采集 → 发 session.end → 短暂等待 summary_saved → 断开并刷新聊天流
    public func endCall() async {
        guard !isEnding else { return }
        isEnding = true
        isClosedIntentionally = true
        audioEngine.setMuted(true)
        audioEngine.flushPlayback()
        audioEngine.stop()
        inputLevel = 0
        outputLevel = 0

        if snapshot.activeMode == .gatewayProxy,
           let task = wsTask, task.state == .running,
           let endJSON = LunaGeminiLiveOutbound.sessionEndJSON(writeSummary: LunaGeminiLiveSettingsStore.shared.preferences.writeSummaryEnabled) {
            try? await task.send(.string(endJSON))
            // 最多等待 1.8 秒让网关完成 summary_saved 回写，不卡住用户返回
            await waitForSummaryOrTimeout(seconds: 1.8)
        }

        teardownTransportAndAudio()
        if snapshot.phase != .sleeping {
            snapshot.phase = .ended
        }
        isEnding = false
        await triggerThreadRefreshOnce()
    }

    public func reconnect() async {
        teardownTransportAndAudio()
        await startCall()
    }

    public func cleanupOnDismiss() {
        isClosedIntentionally = true
        resumeSummaryWaiterIfNeeded()
        teardownTransportAndAudio()
    }

    // MARK: - 内部音频与 WebSocket 管线

    private func configureAudioCallbacks() {
        audioEngine.onCapturedPCM16k = { [weak self] pcmChunk, level in
            Task { @MainActor [weak self] in
                guard let self, !self.isMuted, self.snapshot.phase.isActive else { return }
                self.inputLevel = level
                if level > 0.12, self.snapshot.idleWarningMessage != nil {
                    self.snapshot.idleWarningMessage = nil
                    self.snapshot.idleRemainingSeconds = nil
                }
                self.sendAudioChunk(pcmChunk)
            }
        }

        audioEngine.onOutputLevelChanged = { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.outputLevel = level
            }
        }

        audioEngine.onLocalBargeInDetected = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.snapshot.phase == .speaking {
                    self.snapshot.phase = .listening
                }
                self.outputLevel = 0
            }
        }

        audioEngine.onPlaybackDrained = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.outputLevel = 0
                if self.snapshot.phase == .speaking {
                    self.snapshot.phase = .listening
                }
            }
        }
    }

    private func sendAudioChunk(_ pcm16k: Data) {
        guard let task = wsTask, task.state == .running else { return }
        switch snapshot.activeMode {
        case .gatewayProxy:
            if snapshot.binaryAudio {
                task.send(.data(pcm16k)) { _ in }
            } else if let jsonText = LunaGeminiLiveOutbound.audioChunkJSON(pcm16kData: pcm16k) {
                task.send(.string(jsonText)) { _ in }
            }
        case .directGoogleAPI:
            // 直连 Google Live API 需待 setupComplete（进入 listening/speaking）后再发音频帧
            guard snapshot.phase == .listening || snapshot.phase == .speaking else { return }
            if let jsonText = LunaGoogleLiveDirectProtocol.realtimeAudioJSON(pcm16kData: pcm16k) {
                task.send(.string(jsonText)) { _ in }
            }
        }
    }

    private func sendTextFrame(_ text: String) {
        guard let task = wsTask, task.state == .running else { return }
        task.send(.string(text)) { _ in }
    }

    private func startReceiveLoop(task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    switch message {
                    case .data(let rawData):
                        if self.snapshot.activeMode == .directGoogleAPI {
                            // Google Live API 官方常以 UTF-8 JSON 二进制帧下发 serverContent / setupComplete
                            self.handleDirectGooglePayload(rawData)
                        } else if !rawData.isEmpty {
                            if self.snapshot.phase == .listening || self.snapshot.phase == .connecting {
                                self.snapshot.phase = .speaking
                            }
                            self.snapshot.idleWarningMessage = nil
                            self.snapshot.idleRemainingSeconds = nil
                            self.audioEngine.enqueuePCM24k(rawData)
                        }
                    case .string(let text):
                        if self.snapshot.activeMode == .directGoogleAPI {
                            if let data = text.data(using: .utf8) {
                                self.handleDirectGooglePayload(data)
                            }
                        } else {
                            self.handleServerTextMessage(text)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self else { return }
                    if self.isClosedIntentionally || self.snapshot.phase == .sleeping || self.snapshot.phase == .ended {
                        self.resumeSummaryWaiterIfNeeded()
                        return
                    }
                    self.teardownTransportAndAudio()
                    if case .failed = self.snapshot.phase {
                        // 已有明确服务端错误文案，保留不覆盖
                    } else {
                        self.snapshot.phase = .failed(LunaGeminiLiveErrorTranslator.friendlyNetworkError(error))
                    }
                    return
                }
            }
        }
    }

    private func handleServerTextMessage(_ text: String) {
        guard let event = LunaGeminiLiveServerEvent.parse(text: text) else { return }
        applyServerEvent(event)
    }

    private func handleDirectGooglePayload(_ data: Data) {
        let events = LunaGoogleLiveDirectProtocol.parseServerEvents(
            from: data,
            model: snapshot.model,
            voice: snapshot.voice
        )
        for event in events {
            if case let .error(code, _, _) = event,
               code == "DIRECT_AUTH_FAILED" || code == "UNAUTHENTICATED" || code == "PERMISSION_DENIED" {
                needsDirectKeyConfiguration = true
            }
            applyServerEvent(event)
        }
    }

    private func applyServerEvent(_ event: LunaGeminiLiveServerEvent) {
        let effects = LunaGeminiLiveReducer.apply(event: event, to: &snapshot)

        if effects.shouldFlushPlaybackQueue {
            audioEngine.flushPlayback()
            outputLevel = 0
        }
        if let pcm24k = effects.decodedAudioPCM24k {
            audioEngine.enqueuePCM24k(pcm24k)
        }
        if effects.shouldStopAudioEngine {
            audioEngine.stop()
            inputLevel = 0
            outputLevel = 0
            heartbeatTask?.cancel()
            durationTask?.cancel()
        }
        if effects.shouldRefreshChatThread {
            resumeSummaryWaiterIfNeeded()
            Task { @MainActor [weak self] in
                await self?.triggerThreadRefreshOnce()
            }
        }
        if case .summarySaved = event {
            resumeSummaryWaiterIfNeeded()
        }
    }

    private func startHeartbeatLoop(intervalSeconds: Int) {
        heartbeatTask?.cancel()
        let interval = max(5, intervalSeconds)
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self, self.snapshot.phase.isActive else { break }
                if let ping = LunaGeminiLiveOutbound.pingJSON() {
                    self.sendTextFrame(ping)
                }
            }
        }
    }

    private func startDurationTimer() {
        durationTask?.cancel()
        durationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.snapshot.phase.isActive else { break }
                self.callDurationSeconds += 1
            }
        }
    }

    private func waitForSummaryOrTimeout(seconds: Double) async {
        if snapshot.summaryInfo != nil { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            summaryWaitContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
                self?.resumeSummaryWaiterIfNeeded()
            }
        }
    }

    private func resumeSummaryWaiterIfNeeded() {
        if let cont = summaryWaitContinuation {
            summaryWaitContinuation = nil
            cont.resume()
        }
    }

    private func triggerThreadRefreshOnce() async {
        guard !didRequestThreadRefresh else { return }
        didRequestThreadRefresh = true
        await onRefreshChatThread?()
    }

    private func teardownTransportAndAudio() {
        receiveTask?.cancel()
        receiveTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        durationTask?.cancel()
        durationTask = nil

        audioEngine.flushPlayback()
        audioEngine.stop()
        inputLevel = 0
        outputLevel = 0

        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
    }

    private func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { cont in
                AVAudioApplication.requestRecordPermission { allowed in
                    cont.resume(returning: allowed)
                }
            }
        @unknown default:
            return false
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    cont.resume(returning: allowed)
                }
            }
        @unknown default:
            return false
        }
        #endif
    }
}
