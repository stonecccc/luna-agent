import Foundation

// MARK: - 手表录音静音门控（VAD）与自然断点切段核心状态机

public struct WatchRecordingSegmentConfig: Sendable, Equatable {
    public let minRotateSeconds: TimeInterval
    public let maxRotateSeconds: TimeInterval
    public let naturalPauseSeconds: TimeInterval
    public let silenceSuspendSeconds: TimeInterval
    public let speechRMSThreshold: Float
    public let maxQueueBytes: Int64

    public init(
        minRotateSeconds: TimeInterval = 180,
        maxRotateSeconds: TimeInterval = 300,
        naturalPauseSeconds: TimeInterval = 0.8,
        silenceSuspendSeconds: TimeInterval = 45,
        speechRMSThreshold: Float = 0.014,
        maxQueueBytes: Int64 = 150 * 1024 * 1024
    ) {
        self.minRotateSeconds = minRotateSeconds
        self.maxRotateSeconds = maxRotateSeconds
        self.naturalPauseSeconds = naturalPauseSeconds
        self.silenceSuspendSeconds = silenceSuspendSeconds
        self.speechRMSThreshold = speechRMSThreshold
        self.maxQueueBytes = maxQueueBytes
    }

    public static let `default` = WatchRecordingSegmentConfig()
}

public enum WatchRecordingFrameAction: Sendable, Equatable {
    case writeAudio
    case skipSilence
    case rotateNow(hasVoiceContent: Bool)
}

public struct WatchRecordingBufferState: Sendable, Equatable {
    public private(set) var segmentDuration: TimeInterval = 0
    public private(set) var activeSpeechSeconds: TimeInterval = 0
    public private(set) var trailingSilenceSeconds: TimeInterval = 0
    public private(set) var hasDetectedSpeechInSegment: Bool = false
    public private(set) var isSilenceSuspended: Bool = false

    public init() {}

    /// 根据当前音频帧 RMS 能量与帧时长，决定写盘、跳过纯静音还是自然切段
    public mutating func ingestFrame(
        rms: Float,
        frameDuration: TimeInterval,
        config: WatchRecordingSegmentConfig = .default
    ) -> WatchRecordingFrameAction {
        let dt = max(0, frameDuration)
        let isSpeech = rms >= config.speechRMSThreshold

        if isSpeech {
            trailingSilenceSeconds = 0
            hasDetectedSpeechInSegment = true
            isSilenceSuspended = false
            activeSpeechSeconds += dt
            segmentDuration += dt
        } else {
            trailingSilenceSeconds += dt
            if !isSilenceSuspended {
                segmentDuration += dt
            }
            if trailingSilenceSeconds >= config.silenceSuspendSeconds {
                isSilenceSuspended = true
            }
        }

        if segmentDuration >= config.maxRotateSeconds {
            let hasVoice = hasDetectedSpeechInSegment && activeSpeechSeconds >= 1.0
            resetForNextSegment()
            return .rotateNow(hasVoiceContent: hasVoice)
        }

        if segmentDuration >= config.minRotateSeconds,
           !isSpeech,
           trailingSilenceSeconds >= config.naturalPauseSeconds
        {
            let hasVoice = hasDetectedSpeechInSegment && activeSpeechSeconds >= 1.0
            resetForNextSegment()
            return .rotateNow(hasVoiceContent: hasVoice)
        }

        if isSilenceSuspended, !isSpeech {
            return .skipSilence
        }
        return .writeAudio
    }

    public mutating func resetForNextSegment() {
        segmentDuration = 0
        activeSpeechSeconds = 0
        trailingSilenceSeconds = 0
        hasDetectedSpeechInSegment = false
        isSilenceSuspended = false
    }
}

public enum WatchAudioLevelMath {
    /// 计算浮点 PCM 样本均方根（RMS）
    public static func computeRMS(samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return sqrt(sum / Float(samples.count))
    }

    /// 将 RMS 转为 0...1 平滑 UI 波形电平（低噪音抑制）
    public static func normalizedMeterLevel(fromRMS rms: Float) -> Double {
        let clamped = max(0, min(1, Double(rms)))
        guard clamped > 0.004 else { return 0.06 }
        let db = 20.0 * log10(clamped)
        let normalized = (db + 50.0) / 42.0
        return max(0.08, min(1.0, normalized))
    }
}

// MARK: - 手表待传队列存储守护

public struct WatchQueuedFileInfo: Sendable, Equatable {
    public let segmentId: String
    public let byteSize: Int64
    public let createdAt: Date
    public let isDelivered: Bool

    public init(segmentId: String, byteSize: Int64, createdAt: Date, isDelivered: Bool) {
        self.segmentId = segmentId
        self.byteSize = byteSize
        self.createdAt = createdAt
        self.isDelivered = isDelivered
    }
}

public struct WatchStorageGuardResult: Sendable, Equatable {
    public let totalBytes: Int64
    public let isNearLimit: Bool
    public let evictableDeliveredIds: [String]

    public init(totalBytes: Int64, isNearLimit: Bool, evictableDeliveredIds: [String]) {
        self.totalBytes = totalBytes
        self.isNearLimit = isNearLimit
        self.evictableDeliveredIds = evictableDeliveredIds
    }
}

public enum WatchRecordingStorageGuard {
    public static func evaluate(
        files: [WatchQueuedFileInfo],
        maxBytes: Int64 = WatchRecordingSegmentConfig.default.maxQueueBytes
    ) -> WatchStorageGuardResult {
        let total = files.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
        let warningThreshold = Int64(Double(maxBytes) * 0.80)
        let deliveredOldestFirst = files
            .filter(\.isDelivered)
            .sorted { $0.createdAt < $1.createdAt }
        var remaining = total
        var toEvict: [String] = []
        if total > warningThreshold {
            for item in deliveredOldestFirst where remaining > warningThreshold / 2 {
                toEvict.append(item.segmentId)
                remaining -= max(0, item.byteSize)
            }
        }
        return WatchStorageGuardResult(
            totalBytes: total,
            isNearLimit: remaining >= warningThreshold,
            evictableDeliveredIds: toEvict
        )
    }
}
