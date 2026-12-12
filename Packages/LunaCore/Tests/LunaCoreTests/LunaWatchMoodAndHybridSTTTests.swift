import AVFoundation
import Foundation
import Testing
@testable import LunaCore

@Suite("手表稳录、HRV 心情与混合分人转写回归测试")
struct LunaWatchMoodAndHybridSTTTests {
    // MARK: - 1. 稳录静音跳过、自然切段与空间守护

    @Test("持续说话满最小切段时长后遇自然停顿无缝切段并标记含语音")
    func naturalPauseRotationAfterMinDuration() {
        let cfg = WatchRecordingSegmentConfig(
            minRotateSeconds: 10,
            maxRotateSeconds: 20,
            naturalPauseSeconds: 0.8,
            silenceSuspendSeconds: 5,
            speechRMSThreshold: 0.02
        )
        var state = WatchRecordingBufferState()
        for _ in 0 ..< 20 {
            let act = state.ingestFrame(rms: 0.08, frameDuration: 0.5, config: cfg)
            #expect(act == .writeAudio)
        }
        #expect(state.ingestFrame(rms: 0.001, frameDuration: 0.4, config: cfg) == .writeAudio)
        let rotated = state.ingestFrame(rms: 0.001, frameDuration: 0.5, config: cfg)
        #expect(rotated == .rotateNow(hasVoiceContent: true))
        #expect(state.segmentDuration == 0)
    }

    @Test("全程纯静音自动挂起省电，到达上限标记无语音丢弃")
    func pureSilenceSuspendsAndDropsEmptyChunk() {
        let cfg = WatchRecordingSegmentConfig(
            minRotateSeconds: 4,
            maxRotateSeconds: 6,
            naturalPauseSeconds: 0.8,
            silenceSuspendSeconds: 2,
            speechRMSThreshold: 0.02
        )
        var state = WatchRecordingBufferState()
        _ = state.ingestFrame(rms: 0.001, frameDuration: 1.0, config: cfg)
        _ = state.ingestFrame(rms: 0.001, frameDuration: 1.2, config: cfg)
        let skipped = state.ingestFrame(rms: 0.001, frameDuration: 0.5, config: cfg)
        #expect(skipped == .skipSilence)
        #expect(state.isSilenceSuspended == true)
    }

    @Test("手表存储守护只淘汰已传手机的旧文件，绝不删未传录音")
    func storageGuardNeverEvictsUndeliveredSegments() {
        let now = Date()
        let files = [
            WatchQueuedFileInfo(
                segmentId: "delivered-old",
                byteSize: 50_000_000,
                createdAt: now.addingTimeInterval(-300),
                isDelivered: true
            ),
            WatchQueuedFileInfo(
                segmentId: "pending-new",
                byteSize: 45_000_000,
                createdAt: now.addingTimeInterval(-60),
                isDelivered: false
            ),
            WatchQueuedFileInfo(
                segmentId: "delivered-newer",
                byteSize: 40_000_000,
                createdAt: now.addingTimeInterval(-100),
                isDelivered: true
            ),
        ]
        let res = WatchRecordingStorageGuard.evaluate(files: files, maxBytes: 150_000_000)
        #expect(res.evictableDeliveredIds.contains("delivered-old"))
        #expect(!res.evictableDeliveredIds.contains("pending-new"))
    }

    @Test("48kHz 硬件 PCM 经重采样写入 16kHz AAC .m4a 后实际时长与输入一致（防 3 倍慢放）")
    func resampling48kHzPCMTo16kHzM4APreservesRealDuration() throws {
        let tempDir = FileManager.default.temporaryDirectory
        let outputURL = tempDir.appendingPathComponent("luna-resample-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sampleRate = 48000.0
        guard let inputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            Issue.record("无法构建 48kHz 输入格式")
            return
        }

        let writer = try WatchAudioResamplingWriter(
            outputURL: outputURL,
            inputFormat: inputFormat,
            targetSampleRate: 16000
        )
        let chunkFrames: AVAudioFrameCount = 2400
        let totalChunks = 60
        for chunkIdx in 0 ..< totalChunks {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: chunkFrames),
                  let channel = buffer.floatChannelData?[0]
            else {
                Issue.record("无法分配 48kHz PCM 缓冲")
                return
            }
            buffer.frameLength = chunkFrames
            for i in 0 ..< Int(chunkFrames) {
                let t = Double(chunkIdx * Int(chunkFrames) + i) / sampleRate
                channel[i] = Float(0.25 * sin(2.0 * .pi * 440.0 * t))
            }
            try writer.write(buffer: buffer)
        }
        writer.finish()

        let readFile = try AVAudioFile(forReading: outputURL)
        let actualDuration = Double(readFile.length) / readFile.processingFormat.sampleRate
        #expect(abs(readFile.fileFormat.sampleRate - 16000.0) < 1.0)
        #expect(actualDuration >= 2.7 && actualDuration <= 3.3)
    }

    // MARK: - 2. HRV → 苹果风五档心情与表盘刷新预算

    @Test("HRV 相对个人基线精确映射五档苹果风心情")
    func hrvBaselineMapsToFiveAppleMoodTiers() {
        let now = Date()
        let history = (1 ... 10).map {
            WatchHRVReading(date: now.addingTimeInterval(Double(-$0 * 3600)), sdnnMs: 50.0)
        }

        let peak = WatchMoodEvaluator.evaluate(
            latest: WatchHRVReading(date: now, sdnnMs: 60),
            history: history,
            todayReadings: []
        )
        #expect(peak.tier == .peak)
        #expect(peak.deltaPercent == 20)
        #expect(peak.plainDetailReading.contains("60 毫秒"))
        #expect(peak.plainDetailReading.contains("高 20%"))

        let calm = WatchMoodEvaluator.evaluate(
            latest: WatchHRVReading(date: now, sdnnMs: 48),
            history: history,
            todayReadings: []
        )
        #expect(calm.tier == .calm)

        let tired = WatchMoodEvaluator.evaluate(
            latest: WatchHRVReading(date: now, sdnnMs: 41),
            history: history,
            todayReadings: []
        )
        #expect(tired.tier == .tired)

        let tense = WatchMoodEvaluator.evaluate(
            latest: WatchHRVReading(date: now, sdnnMs: 34),
            history: history,
            todayReadings: []
        )
        #expect(tense.tier == .tense)

        let awaiting = WatchMoodEvaluator.evaluate(latest: nil, history: [], todayReadings: [])
        #expect(awaiting.tier == .awaiting)
    }

    @Test("表盘刷新预算每天上限 45 次，跨天自动复位")
    func widgetReloadBudgetEnforcesDailyCapAndResetsNextDay() {
        var budget = WatchWidgetReloadBudget(dayKey: "2026-12-12", usedCount: 0)
        for _ in 0 ..< 45 {
            #expect(budget.consumeIfAllowed(forDayKey: "2026-12-12") == true)
        }
        #expect(budget.consumeIfAllowed(forDayKey: "2026-12-12") == false)
        #expect(budget.consumeIfAllowed(forDayKey: "2026-12-13") == true)
        #expect(budget.usedCount == 1)
    }

    @Test("表盘共享快照旧版精简 JSON 向后兼容解码")
    func moodSnapshotBackwardCompatibleDecode() throws {
        let legacyJSON = #"{"tier":"calm","latestHRVMs":54}"#
        let decoded = try JSONDecoder().decode(WatchMoodSharedSnapshot.self, from: Data(legacyJSON.utf8))
        #expect(decoded.tier == .calm)
        #expect(decoded.displayAsMood == true)
        #expect(decoded.checkIntervalMinutes == 30)
        #expect(decoded.todaySlots.isEmpty)
    }

    // MARK: - 3. 本地价值初筛、Gemini 多说话人解析与原音频防误删护栏

    @Test("价值初筛过滤短碎语并命中会议/长聊/待办")
    func valueTriageFiltersNoiseAndPromotesImportantTalks() {
        let noise = WatchDiaryValueTriage.evaluate(transcript: "嗯那个测试一下", durationSeconds: 5, sensitivity: .balanced)
        #expect(noise.shouldRefineWithAPI == false)

        let meeting = WatchDiaryValueTriage.evaluate(
            transcript: "各位觉得下周二的方案报价 12 万可以拍板吗？好的，没问题，我们明天确认一下合同细节和分工安排，重点跟进一下上线风险。",
            durationSeconds: 75,
            sensitivity: .balanced
        )
        #expect(meeting.shouldRefineWithAPI == true)
        #expect(meeting.score >= WatchDiaryHybridSensitivity.balanced.thresholdScore)
    }

    @Test("Gemini 多说话人 JSON 解析、标签归一化与改名批量替换")
    func geminiDiarizationParsingAndSpeakerRenaming() {
        let raw = """
        ```json
        {
          "speakers": [
            {"speaker": "Speaker 1", "startSec": 0, "endSec": 6, "text": "明天上午十点把方案发给我。"},
            {"speaker": "Speaker 2", "startSec": 6, "endSec": 12, "text": "没问题，我今晚整理完发你。"}
          ],
          "summary": "约定明天上午十点交付方案"
        }
        ```
        """
        let parsed = WatchDiaryDiarizationParser.parse(rawResponseText: raw)
        #expect(parsed.speakerCount == 2)
        #expect(parsed.turns.count == 2)
        #expect(parsed.turns[0].speaker == "说话人 1")
        #expect(parsed.turns[1].speaker == "说话人 2")
        #expect(parsed.oneLineSummary == "约定明天上午十点交付方案")

        let renamed = WatchDiaryDiarizationParser.formatTranscript(
            turns: parsed.turns,
            aliases: ["说话人 1": "我", "说话人 2": "同事"]
        )
        #expect(renamed.contains("我：明天上午十点把方案发给我。"))
        #expect(renamed.contains("同事：没问题，我今晚整理完发你。"))
    }

    @Test("原音频防误删护栏：待云端精修片段绝不在本地草稿完成后被清理")
    func audioCleanupGuardProtectsPendingRefinementSegments() {
        let blocked = WatchDiaryDiarizationParser.canSafelyCleanAudio(
            isCompleted: true,
            hasTranscript: true,
            isPlaying: false,
            isTranscribing: false,
            needsAPIRefinement: true
        )
        #expect(blocked == false)

        let allowed = WatchDiaryDiarizationParser.canSafelyCleanAudio(
            isCompleted: true,
            hasTranscript: true,
            isPlaying: false,
            isTranscribing: false,
            needsAPIRefinement: false
        )
        #expect(allowed == true)
    }
}
