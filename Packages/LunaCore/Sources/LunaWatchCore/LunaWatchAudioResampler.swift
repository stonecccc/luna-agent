@preconcurrency import AVFoundation
import Foundation

// MARK: - 48kHz 硬件 PCM → 16kHz 单声道 AAC 安全重采样写入器

public final class WatchAudioResamplingWriter: @unchecked Sendable {
    public let fileURL: URL
    public let targetSampleRate: Double

    private var audioFile: AVAudioFile?
    private let converter: AVAudioConverter?
    private let outputFormat: AVAudioFormat
    private let needsConversion: Bool

    public init(
        outputURL: URL,
        inputFormat: AVAudioFormat,
        targetSampleRate: Double = 16000,
        bitRate: Int = 24000
    ) throws {
        fileURL = outputURL
        self.targetSampleRate = targetSampleRate
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitRate,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let file = try AVAudioFile(
            forWriting: outputURL,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        audioFile = file
        outputFormat = file.processingFormat

        let sameFormat = abs(inputFormat.sampleRate - outputFormat.sampleRate) < 1.0
            && inputFormat.channelCount == outputFormat.channelCount
            && inputFormat.commonFormat == outputFormat.commonFormat
            && inputFormat.isInterleaved == outputFormat.isInterleaved
        needsConversion = !sameFormat

        if sameFormat {
            converter = nil
        } else {
            guard let audioConverter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
                throw NSError(
                    domain: "WatchAudioResamplingWriter",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "无法初始化音频重采样转换器"]
                )
            }
            converter = audioConverter
        }
    }

    public func write(buffer: AVAudioPCMBuffer) throws {
        guard let file = audioFile, buffer.frameLength > 0 else { return }
        guard needsConversion, let converter else {
            try file.write(from: buffer)
            return
        }

        let ratio = outputFormat.sampleRate / max(1.0, buffer.format.sampleRate)
        let estimatedFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: max(64, estimatedFrames)) else {
            return
        }

        var conversionError: NSError?
        var supplied = false
        let status = converter.convert(to: converted, error: &conversionError) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }

        if let conversionError {
            throw conversionError
        }
        guard status != .error, converted.frameLength > 0 else { return }
        try file.write(from: converted)
    }

    public func finish() {
        audioFile = nil
    }
}
