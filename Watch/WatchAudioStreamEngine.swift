@preconcurrency import AVFoundation
import Foundation
import LunaWatchCore

// MARK: - AVAudioEngine 单流常驻 + 后台串行无缝切盘引擎（彻底根治后台 5 分钟切段报错）

struct SealedWatchAudioChunk: Sendable {
    let segmentId: String
    let fileURL: URL
    let startedAt: Date
    let endedAt: Date
    let duration: TimeInterval
    let hasVoiceContent: Bool
}

/// 专职管理 watchOS 单条持续活跃的音频输入流与后台串行 AAC 写盘/无缝切段
final class WatchAudioStreamEngine: @unchecked Sendable {
    var onSegmentSealed: (@Sendable (SealedWatchAudioChunk) -> Void)?
    var onProgressUpdated: (@Sendable (Double, TimeInterval, Bool) -> Void)?
    var onUnexpectedStop: (@Sendable (String) -> Void)?

    private let ioQueue = DispatchQueue(label: "ai.llmrelay.luna.watch.audio-stream", qos: .userInitiated)
    private let config: WatchRecordingSegmentConfig
    private let storageDirectory: URL

    private var engine: AVAudioEngine?
    private var currentWriter: WatchAudioResamplingWriter?
    private var currentSegmentId: String?
    private var currentFileURL: URL?
    private var currentStartedAt: Date?
    private var totalSessionElapsed: TimeInterval = 0
    private var bufferState = WatchRecordingBufferState()
    private var isRunning = false
    private var lastLevelEmitTime: TimeInterval = 0
    private var configChangeObserver: NSObjectProtocol?

    init(storageDirectory: URL, config: WatchRecordingSegmentConfig = .default) {
        self.storageDirectory = storageDirectory
        self.config = config
    }

    deinit {
        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func startStreaming(resetSessionClock: Bool = true) throws {
        var capturedError: Error?
        ioQueue.sync {
            do {
                try startStreamingLocked(resetSessionClock: resetSessionClock)
            } catch {
                capturedError = error
            }
        }
        if let capturedError {
            throw capturedError
        }
    }

    func stopStreaming(sealCurrentChunk: Bool) -> SealedWatchAudioChunk? {
        ioQueue.sync {
            stopStreamingLocked(sealCurrentChunk: sealCurrentChunk)
        }
    }

    func forceRotateNow() {
        ioQueue.async { [weak self] in
            guard let self, isRunning else { return }
            let hasVoice = bufferState.hasDetectedSpeechInSegment && bufferState.activeSpeechSeconds >= 1.0
            let sealed = sealCurrentFileLocked(hasVoiceContent: hasVoice)
            bufferState.resetForNextSegment()
            if let sealed {
                onSegmentSealed?(sealed)
            }
            if let format = engine?.inputNode.outputFormat(forBus: 0), format.sampleRate > 0 {
                _ = try? openNextFileLocked(inputFormat: format)
            }
        }
    }

    // MARK: - Locked Audio Pipeline

    private func startStreamingLocked(resetSessionClock: Bool) throws {
        _ = stopStreamingLocked(sealCurrentChunk: false)

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "WatchAudioStreamEngine",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "麦克风输入暂未就绪"]
            )
        }

        if resetSessionClock {
            totalSessionElapsed = 0
        }
        bufferState.resetForNextSegment()
        try openNextFileLocked(inputFormat: inputFormat)

        let bufferSize: AVAudioFrameCount = 2048
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) { [weak self] buffer, _ in
            self?.enqueueAudioBuffer(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()
        engine = audioEngine
        isRunning = true
        installConfigurationObserver(for: audioEngine)
    }

    private func stopStreamingLocked(sealCurrentChunk: Bool) -> SealedWatchAudioChunk? {
        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            configChangeObserver = nil
        }
        if let audioEngine = engine {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
        }
        engine = nil
        isRunning = false

        guard sealCurrentChunk else {
            discardCurrentFileLocked()
            return nil
        }
        let hasVoice = bufferState.hasDetectedSpeechInSegment || totalSessionElapsed >= 1.5
        let sealed = sealCurrentFileLocked(hasVoiceContent: hasVoice)
        bufferState.resetForNextSegment()
        return sealed
    }

    private func enqueueAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let copy = copyPCMBuffer(buffer) else { return }
        ioQueue.async { [weak self] in
            self?.processCopiedBufferLocked(copy)
        }
    }

    private func processCopiedBufferLocked(_ buffer: AVAudioPCMBuffer) {
        guard isRunning, buffer.frameLength > 0 else { return }
        let sampleRate = buffer.format.sampleRate
        guard sampleRate > 0 else { return }

        let frameDuration = Double(buffer.frameLength) / sampleRate
        totalSessionElapsed += frameDuration

        let rms = computeBufferRMS(buffer)
        let action = bufferState.ingestFrame(rms: rms, frameDuration: frameDuration, config: config)

        switch action {
        case .writeAudio:
            writeBufferLocked(buffer)
        case .skipSilence:
            break
        case let .rotateNow(hasVoiceContent):
            let sealed = sealCurrentFileLocked(hasVoiceContent: hasVoiceContent)
            if let sealed {
                onSegmentSealed?(sealed)
            }
            do {
                try openNextFileLocked(inputFormat: buffer.format)
            } catch {
                let reason = "切段建档失败"
                _ = stopStreamingLocked(sealCurrentChunk: false)
                onUnexpectedStop?(reason)
                return
            }
        }

        let now = Date().timeIntervalSinceReferenceDate
        if now - lastLevelEmitTime >= 0.14 {
            lastLevelEmitTime = now
            let level = WatchAudioLevelMath.normalizedMeterLevel(fromRMS: rms)
            onProgressUpdated?(level, totalSessionElapsed, bufferState.isSilenceSuspended)
        }
    }

    private func openNextFileLocked(inputFormat: AVAudioFormat) throws {
        let now = Date()
        let segId = "wd-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(6).lowercased())"
        let fileURL = storageDirectory.appendingPathComponent("\(segId).m4a")
        let writer = try WatchAudioResamplingWriter(
            outputURL: fileURL,
            inputFormat: inputFormat,
            targetSampleRate: 16000,
            bitRate: 24000
        )
        currentWriter = writer
        currentSegmentId = segId
        currentFileURL = fileURL
        currentStartedAt = now
    }

    private func writeBufferLocked(_ buffer: AVAudioPCMBuffer) {
        guard let writer = currentWriter else { return }
        do {
            try writer.write(buffer: buffer)
        } catch {
            let sealed = sealCurrentFileLocked(hasVoiceContent: bufferState.hasDetectedSpeechInSegment)
            if let sealed {
                onSegmentSealed?(sealed)
            }
            do {
                try openNextFileLocked(inputFormat: buffer.format)
            } catch {
                _ = stopStreamingLocked(sealCurrentChunk: false)
                onUnexpectedStop?("录音写入通道异常")
            }
        }
    }

    private func sealCurrentFileLocked(hasVoiceContent: Bool) -> SealedWatchAudioChunk? {
        let segId = currentSegmentId
        let fileURL = currentFileURL
        let startedAt = currentStartedAt ?? Date()
        currentWriter?.finish()
        currentWriter = nil
        currentSegmentId = nil
        currentFileURL = nil
        currentStartedAt = nil

        guard let segId, let fileURL else { return nil }
        let endedAt = Date()
        let duration = max(1, endedAt.timeIntervalSince(startedAt))
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?
            .intValue ?? 0
        guard fileSize > 1024 else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        return SealedWatchAudioChunk(
            segmentId: segId,
            fileURL: fileURL,
            startedAt: startedAt,
            endedAt: endedAt,
            duration: duration,
            hasVoiceContent: hasVoiceContent
        )
    }

    private func discardCurrentFileLocked() {
        let url = currentFileURL
        currentWriter?.finish()
        currentWriter = nil
        currentSegmentId = nil
        currentFileURL = nil
        currentStartedAt = nil
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func installConfigurationObserver(for audioEngine: AVAudioEngine) {
        if let existing = configChangeObserver {
            NotificationCenter.default.removeObserver(existing)
        }
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: nil
        ) { [weak self] _ in
            self?.ioQueue.async { [weak self] in
                guard let self, isRunning else { return }
                let sealed = stopStreamingLocked(sealCurrentChunk: true)
                if let sealed {
                    onSegmentSealed?(sealed)
                }
                onUnexpectedStop?("音频通道已切换")
            }
        }
    }

    private func computeBufferRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let pointer = UnsafeBufferPointer(start: channelData[0], count: Int(buffer.frameLength))
        return WatchAudioLevelMath.computeRMS(samples: pointer)
    }

    private func copyPCMBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        let channels = Int(source.format.channelCount)
        let bytesPerFrame = Int(source.format.streamDescription.pointee.mBytesPerFrame)
        let byteCount = Int(source.frameLength) * bytesPerFrame
        guard byteCount > 0 else { return copy }
        if source.format.isInterleaved {
            if let src = source.audioBufferList.pointee.mBuffers.mData,
               let dst = copy.mutableAudioBufferList.pointee.mBuffers.mData
            {
                memcpy(dst, src, byteCount)
            }
        } else if let srcChannels = source.floatChannelData, let dstChannels = copy.floatChannelData {
            for ch in 0 ..< channels {
                memcpy(dstChannels[ch], srcChannels[ch], Int(source.frameLength) * MemoryLayout<Float>.size)
            }
        }
        return copy
    }
}
