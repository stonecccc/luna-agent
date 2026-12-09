@preconcurrency import AVFoundation
import Foundation

// MARK: - 原生单 AVAudioEngine 全双工实时语音引擎（16kHz 采集 + 24kHz 播放 + 硬件 AEC + 瞬间 Barge-in）

final class LunaGeminiLiveAudioEngine: @unchecked Sendable {
    enum EngineError: LocalizedError {
        case invalidInputFormat
        case converterCreationFailed
        case startFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidInputFormat:
                return "当前麦克风暂时不可用，请检查录音权限或外接耳机后重试。"
            case .converterCreationFailed:
                return "音频通道初始化失败，请重试。"
            case .startFailed:
                return "音频设备启动失败，请确认没有被其他通话占用后重试。"
            }
        }
    }

    /// 每次采集到一个 60ms 16kHz PCM16LE 单声道帧（1920 bytes）及其归一化音量电平 [0, 1]
    var onCapturedPCM16k: (@Sendable (Data, Float) -> Void)?
    /// 下行播放音量电平回调 [0, 1]
    var onOutputLevelChanged: (@Sendable (Float) -> Void)?
    /// 本地检测到用户在 AI 播报时开口插话（已先在引擎内瞬清播放队列）
    var onLocalBargeInDetected: (@Sendable () -> Void)?
    /// 下行播放队列已全部播完
    var onPlaybackDrained: (@Sendable () -> Void)?

    private let audioQueue = DispatchQueue(label: "com.lunaagent.geminilive.audio", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()

    private let captureTargetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!

    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 24_000,
        channels: 1,
        interleaved: false
    )!

    /// 60ms @ 16kHz mono Int16 = 960 samples = 1920 bytes（契约建议 40–100ms / 1280–3200 bytes）
    private let targetChunkBytes = 1920

    private var isStarted = false
    private var isPlayerAttached = false
    private var isMutedFlag = false
    private var captureAccumulator = Data()
    private var pendingScheduledBuffers = 0
    private var playbackGeneration: UInt64 = 0
    private var consecutiveSpeechFramesWhilePlaying = 0
    private var lastLocalBargeInAt: Date = .distantPast
    private var configurationChangeObserver: NSObjectProtocol?
    #if os(iOS)
    private var interruptionObserver: NSObjectProtocol?
    #endif

    deinit {
        stopLocked()
    }

    func setMuted(_ muted: Bool) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.isMutedFlag = muted
            if muted {
                self.captureAccumulator.removeAll(keepingCapacity: true)
                self.consecutiveSpeechFramesWhilePlaying = 0
            }
        }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            audioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: EngineError.startFailed("引擎已释放"))
                    return
                }
                do {
                    try self.startLocked()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        audioQueue.async { [weak self] in
            self?.stopLocked()
        }
    }

    /// 将服务端下发的 24kHz PCM16LE 单声道音频送入播放队列
    func enqueuePCM24k(_ pcmData: Data) {
        guard !pcmData.isEmpty else { return }
        audioQueue.async { [weak self] in
            guard let self, self.isStarted, self.engine.isRunning else { return }
            let (samples, level) = LunaPCM16Codec.decodePCM16LEToFloat32(pcmData)
            guard !samples.isEmpty else { return }

            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: self.playbackFormat,
                frameCapacity: AVAudioFrameCount(samples.count)
            ) else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            if let channelData = buffer.floatChannelData?[0] {
                samples.withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    channelData.update(from: base, count: samples.count)
                }
            }

            let generation = self.playbackGeneration
            self.pendingScheduledBuffers += 1
            if !self.playerNode.isPlaying {
                self.playerNode.play()
            }
            self.onOutputLevelChanged?(level)

            self.playerNode.scheduleBuffer(buffer) { [weak self] in
                guard let self else { return }
                self.audioQueue.async {
                    guard self.playbackGeneration == generation else { return }
                    self.pendingScheduledBuffers = max(0, self.pendingScheduledBuffers - 1)
                    if self.pendingScheduledBuffers == 0 {
                        self.onOutputLevelChanged?(0)
                        self.onPlaybackDrained?()
                    }
                }
            }
        }
    }

    /// Barge-in 瞬间清空播放器队列（严格遵循 stop → reset → play）
    func flushPlayback() {
        audioQueue.async { [weak self] in
            self?.flushPlaybackLocked()
        }
    }

    // MARK: - Locked Internals

    private func flushPlaybackLocked() {
        playbackGeneration &+= 1
        pendingScheduledBuffers = 0
        consecutiveSpeechFramesWhilePlaying = 0
        if isPlayerAttached {
            playerNode.stop()
            playerNode.reset()
            if isStarted && engine.isRunning {
                playerNode.play()
            }
        }
        onOutputLevelChanged?(0)
    }

    private func startLocked() throws {
        if isStarted { return }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            try? session.setPreferredSampleRate(16_000)
            try? session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true, options: [])
        } catch {
            throw EngineError.startFailed(error.localizedDescription)
        }
        installInterruptionObserver()
        #endif

        let inputNode = engine.inputNode
        #if os(macOS)
        try? inputNode.setVoiceProcessingEnabled(true)
        #endif

        if !isPlayerAttached {
            engine.attach(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: playbackFormat)
            isPlayerAttached = true
        }

        let hwInputFormat = inputNode.outputFormat(forBus: 0)
        guard hwInputFormat.sampleRate > 0, hwInputFormat.channelCount > 0 else {
            throw EngineError.invalidInputFormat
        }
        guard let converter = AVAudioConverter(from: hwInputFormat, to: captureTargetFormat) else {
            throw EngineError.converterCreationFailed
        }

        installConfigurationChangeObserverLocked()

        captureAccumulator.removeAll(keepingCapacity: true)
        pendingScheduledBuffers = 0
        consecutiveSpeechFramesWhilePlaying = 0

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwInputFormat) { [weak self] buffer, _ in
            guard let self, let copied = Self.copyPCMBuffer(buffer) else { return }
            self.audioQueue.async {
                self.processCapturedBufferLocked(copied, converter: converter)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
            isStarted = true
        } catch {
            inputNode.removeTap(onBus: 0)
            throw EngineError.startFailed(error.localizedDescription)
        }
    }

    /// 在实时音频线程同步深拷贝 AVAudioPCMBuffer，杜绝 CoreAudio 复用缓冲导致的野指针/爆音崩溃。
    static func copyPCMBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = source.frameLength
        guard frames > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: frames) else {
            return nil
        }
        copy.frameLength = frames
        let srcList = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let dstList = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard srcList.count == dstList.count else { return nil }
        for idx in 0..<srcList.count {
            let byteSize = Int(srcList[idx].mDataByteSize)
            guard byteSize > 0,
                  let srcData = srcList[idx].mData,
                  let dstData = dstList[idx].mData else { continue }
            memcpy(dstData, srcData, byteSize)
            dstList[idx].mDataByteSize = srcList[idx].mDataByteSize
        }
        return copy
    }

    private func installConfigurationChangeObserverLocked() {
        if let obs = configurationChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        configurationChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.audioQueue.async {
                self.handleConfigurationChangeLocked()
            }
        }
    }

    private func handleConfigurationChangeLocked() {
        guard isStarted else { return }
        flushPlaybackLocked()
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning {
            engine.stop()
        }

        let inputNode = engine.inputNode
        #if os(macOS)
        try? inputNode.setVoiceProcessingEnabled(true)
        #endif
        let hwInputFormat = inputNode.outputFormat(forBus: 0)
        guard hwInputFormat.sampleRate > 0, hwInputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: hwInputFormat, to: captureTargetFormat) else {
            return
        }

        if isPlayerAttached {
            engine.disconnectNodeOutput(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: playbackFormat)
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwInputFormat) { [weak self] buffer, _ in
            guard let self, let copied = Self.copyPCMBuffer(buffer) else { return }
            self.audioQueue.async {
                self.processCapturedBufferLocked(copied, converter: converter)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            playerNode.play()
        } catch {
            inputNode.removeTap(onBus: 0)
        }
    }

    private func stopLocked() {
        if let obs = configurationChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            configurationChangeObserver = nil
        }
        #if os(iOS)
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
            interruptionObserver = nil
        }
        #endif

        guard isStarted else { return }
        isStarted = false
        playbackGeneration &+= 1
        pendingScheduledBuffers = 0
        consecutiveSpeechFramesWhilePlaying = 0
        captureAccumulator.removeAll(keepingCapacity: false)

        engine.inputNode.removeTap(onBus: 0)
        if isPlayerAttached {
            playerNode.stop()
            playerNode.reset()
        }
        engine.stop()

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    private func processCapturedBufferLocked(_ inputBuffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        guard isStarted else { return }
        if isMutedFlag { return }

        let ratio = captureTargetFormat.sampleRate / max(1.0, inputBuffer.format.sampleRate)
        let outCapacity = max(256, AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio) + 64)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: captureTargetFormat, frameCapacity: outCapacity) else {
            return
        }

        var didSupplyInput = false
        var conversionError: NSError?
        let status = converter.convert(to: outBuffer, error: &conversionError) { _, outStatus in
            if didSupplyInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            didSupplyInput = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        guard status != .error, conversionError == nil, outBuffer.frameLength > 0,
              let int16Ptr = outBuffer.int16ChannelData?[0] else {
            return
        }

        let byteCount = Int(outBuffer.frameLength) * MemoryLayout<Int16>.size
        captureAccumulator.append(UnsafeBufferPointer(start: int16Ptr, count: Int(outBuffer.frameLength)))

        while captureAccumulator.count >= targetChunkBytes {
            let chunk = Data(captureAccumulator.prefix(targetChunkBytes))
            captureAccumulator.removeFirst(targetChunkBytes)
            let level = LunaPCM16Codec.normalizedLevel(pcm16LE: chunk)

            // 本地低延迟 Barge-in 检测：硬件 AEC 下仍检测到持续人声能量（>= 2 帧 ≈ 120ms）时抢先清空播放队列
            if pendingScheduledBuffers > 0 {
                if level >= 0.28 {
                    consecutiveSpeechFramesWhilePlaying += 1
                    let now = Date()
                    if consecutiveSpeechFramesWhilePlaying >= 2,
                       now.timeIntervalSince(lastLocalBargeInAt) > 0.6 {
                        lastLocalBargeInAt = now
                        flushPlaybackLocked()
                        onLocalBargeInDetected?()
                    }
                } else {
                    consecutiveSpeechFramesWhilePlaying = 0
                }
            } else {
                consecutiveSpeechFramesWhilePlaying = 0
            }

            onCapturedPCM16k?(chunk, level)
        }
        _ = byteCount
    }

    #if os(iOS)
    private func installInterruptionObserver() {
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] note in
            guard let self,
                  let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            self.audioQueue.async {
                switch type {
                case .began:
                    self.flushPlaybackLocked()
                    self.engine.pause()
                case .ended:
                    guard self.isStarted else { return }
                    try? AVAudioSession.sharedInstance().setActive(true, options: [])
                    try? self.engine.start()
                    self.playerNode.play()
                @unknown default:
                    break
                }
            }
        }
    }
    #endif
}
