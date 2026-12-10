import AVFoundation
import Foundation
import MediaPlayer
import Observation
import Speech
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

// MARK: - 可插拔语音转文字引擎协议

protocol SpeechTranscriptionEngine {
    var engineName: String { get }
    func transcribe(audioURL: URL) async throws -> String
}

enum WatchDiaryError: LocalizedError {
    case speechPermissionDenied, speechRecognizerUnavailable, audioFileMissing
    case missingAPIConfig(String), invalidResponse(String), emptyTranscript, microphoneDenied

    var errorDescription: String? {
        switch self {
        case .speechPermissionDenied: return "尚未开启语音识别权限，请在系统设置中允许「语音识别」。"
        case .speechRecognizerUnavailable: return "当前设备暂不可用中文语音识别，请稍后重试或切换为接口转文字。"
        case .audioFileMissing: return "找不到这段录音的本地音频文件。"
        case .missingAPIConfig(let d), .invalidResponse(let d): return d
        case .emptyTranscript: return "未识别到清晰人声，可尝试播放原声确认或重新转写。"
        case .microphoneDenied: return "尚未开启麦克风权限，请在系统设置中允许访问麦克风。"
        }
    }
}

struct AppleLocalSpeechEngine: SpeechTranscriptionEngine {
    let preferOnDevice: Bool
    var engineName: String { "手机本地识别" }

    func transcribe(audioURL: URL) async throws -> String {
        let status: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus() != .notDetermined
            ? SFSpeechRecognizer.authorizationStatus()
            : await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw WatchDiaryError.speechPermissionDenied }
        guard FileManager.default.fileExists(atPath: audioURL.path) else { throw WatchDiaryError.audioFileMissing }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable else { throw WatchDiaryError.speechRecognizerUnavailable }
        let req = SFSpeechURLRecognitionRequest(url: audioURL); req.shouldReportPartialResults = false; req.addsPunctuation = true
        if preferOnDevice && recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false; var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: req) { res, err in
                guard !resumed else { return }
                if let err { resumed = true; task?.cancel(); cont.resume(throwing: err); return }
                if let res, res.isFinal {
                    resumed = true
                    let text = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { cont.resume(throwing: WatchDiaryError.emptyTranscript) } else { cont.resume(returning: text) }
                }
            }
        }
    }
}


struct OpenAICompatibleSTTEngine: SpeechTranscriptionEngine {
    let baseURL: String; let model: String; let apiKey: String
    var engineName: String { "接口转文字（\(model)）" }

    func transcribe(audioURL: URL) async throws -> String {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines), key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { throw WatchDiaryError.missingAPIConfig("尚未连接语音转文字服务，请先「重新扫码」，或改用苹果本机离线识别。") }
        guard !key.isEmpty else { throw WatchDiaryError.missingAPIConfig("语音转文字连接凭证缺失，请先「重新扫码」，或改用苹果本机离线识别。") }
        guard let audioData = try? Data(contentsOf: audioURL), !audioData.isEmpty else { throw WatchDiaryError.audioFileMissing }
        guard let url = LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: base),
              APIClient.isSecureBearerDestination(url) else {
            throw WatchDiaryError.missingAPIConfig("连接地址不安全或无效，请先「重新扫码」后再试。")
        }
        let boundary = "LunaWatchDiary-\(UUID().uuidString)"
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines); let chosenModel = m.isEmpty ? "whisper-1" : m
        let mime = audioURL.pathExtension.lowercased() == "wav" ? "audio/wav" : (audioURL.pathExtension.lowercased() == "mp3" ? "audio/mpeg" : "audio/mp4")
        var body = Data()
        for (k, v) in [("model", chosenModel), ("language", "zh"), ("response_format", "json")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(audioURL.lastPathComponent)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(audioData); body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let req = APIClient.makeBearerRequest(
            url: url,
            method: "POST",
            token: key,
            timeout: LunaWatchDiarySTTSessionPolicy.requestTimeoutSeconds,
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            body: body
        )
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await LunaWatchDiarySTTSessionPolicy.sharedSession.data(for: req)
        } catch let urlErr as URLError {
            if urlErr.code == .timedOut {
                throw WatchDiaryError.invalidResponse("语音转文字等待超时，录音较长或网络较慢，请稍后重试。")
            }
            throw WatchDiaryError.invalidResponse("网络连接不太稳定，语音转文字未能完成，请检查网络后重试。")
        } catch {
            throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或配置后重试。")
        }
        guard let http = resp as? HTTPURLResponse else { throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或配置后重试。") }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw WatchDiaryError.invalidResponse("连接凭证已失效，请先「重新扫码」，或切回苹果本机离线识别。")
            }
            if http.statusCode == 404 {
                throw WatchDiaryError.invalidResponse("当前中转站暂未开通语音转文字接口，请检查中转站配置或切回苹果本机离线识别。")
            }
            throw WatchDiaryError.invalidResponse("语音转文字服务暂时不可用，请检查网络或中转站配置后重试。")
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let text = json["text"] as? String {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty { throw WatchDiaryError.emptyTranscript }; return cleaned
        }
        if let plain = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty { return plain }
        throw WatchDiaryError.emptyTranscript
    }
}

// MARK: - iPhone 端手表日记总管

@MainActor
@Observable
final class LunaWatchDiaryManager: NSObject {
    static let shared = LunaWatchDiaryManager()
    private(set) var segments: [WatchDiarySegment] = []
    private(set) var prompts: [WatchDiaryPromptTemplate] = []
    private(set) var notes: [WatchDiaryGeneratedNote] = []
    var settings = WatchDiarySettings()
    private(set) var isWatchSupported = false
    private(set) var isWatchSessionActivated = false
    private(set) var isWatchPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isWatchReachable = false
    private(set) var lastReceivedAt: Date?
    private(set) var lastUpdatedAt: Date?
    private(set) var lastNoteGeneratedAt: Date?
    private(set) var playingSegmentId: String?
    private(set) var isPlayingAudio = false
    private(set) var playbackCurrentTime: TimeInterval = 0
    private(set) var playbackDuration: TimeInterval = 0
    private(set) var playbackRate: Float = 1.0
    private(set) var isPhoneRecording = false
    private(set) var phoneRecordingElapsed: TimeInterval = 0
    private(set) var isGeneratingNote = false
    private(set) var localAudioStorageBytes: Int64 = 0
    private(set) var localAudioFileCount: Int = 0
    var statusBanner: String?
    var lastError: String?

    @ObservationIgnored private var audioPlayer: AVPlayer?
    @ObservationIgnored private var playbackTimeObserver: Any?
    @ObservationIgnored private var playbackEndObserver: NSObjectProtocol?
    @ObservationIgnored private var currentPlayingTitle: String = ""
    @ObservationIgnored private var remoteCommandsRegistered = false
    @ObservationIgnored private var phoneRecorder: AVAudioRecorder?
    @ObservationIgnored private var phoneRecordStartedAt: Date?
    @ObservationIgnored private var phoneRecordFileURL: URL?
    @ObservationIgnored private var phoneRecordSegmentId: String?
    @ObservationIgnored private var phoneRecordTimerTask: Task<Void, Never>?
    private var activeTranscriptionIds: Set<String> = []
    private static let recentWatchAlertsKey = "luna.watch.recentAlerts.v1"
    var onReceiveWatchHealthPayload: ((Data) -> Void)?

    private var rootDirectoryURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("WatchDiary", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }
    private var stateFileURL: URL { rootDirectoryURL.appendingPathComponent("diary_store.json") }
    override init() { super.init(); loadPersistedState() }

    func activateWatchSession() {
        #if os(iOS)
        guard WCSession.isSupported() else { isWatchSupported = false; isWatchSessionActivated = false; return }
        isWatchSupported = true; let s = WCSession.default; s.delegate = self
        if s.activationState == .activated {
            refreshWatchSessionState(s)
        } else {
            isWatchSessionActivated = false
            s.activate()
        }
        #else
        isWatchSupported = false
        isWatchSessionActivated = false
        #endif
    }

    var todayKey: String { LunaFormatters.ymd.string(from: Date()) }
    var availableDayKeys: [String] { Set(segments.map(\.dayKey)).union(notes.map(\.dayKey)).union([todayKey]).sorted(by: >) }
    func segments(for dayKey: String) -> [WatchDiarySegment] { segments.filter { $0.dayKey == dayKey }.sorted { $0.startedAt > $1.startedAt } }
    func notes(for dayKey: String) -> [WatchDiaryGeneratedNote] { notes.filter { $0.dayKey == dayKey }.sorted { $0.createdAt > $1.createdAt } }
    var todaySegmentsCount: Int { segments.filter { $0.dayKey == todayKey }.count }
    var todayCompletedCount: Int { segments.filter { $0.dayKey == todayKey && $0.status == .completed }.count }
    var pendingTranscribeCount: Int { segments.filter { $0.status == .pending || $0.status == .transcribing }.count }
    var latestTranscribedDisplay: String {
        guard let latest = segments.filter({ $0.status == .completed }).max(by: { $0.updatedAt < $1.updatedAt }) else { return "暂无转写记录" }
        let hm = LunaFormatters.hm.string(from: latest.updatedAt)
        return latest.dayKey == todayKey ? "今天 \(hm)" : "\(latest.dayKey) \(hm)"
    }
    private var hasConfirmedWatchTraffic: Bool {
        if lastReceivedAt != nil { return true }
        let cutoff = Date().addingTimeInterval(-86400 * 7)
        return segments.contains { $0.source == .watch && $0.updatedAt >= cutoff }
    }

    var watchConnectionBadgeText: String {
        WatchConnectionStatusResolver.badgeText(for: WatchConnectionStateSnapshot(
            pendingTranscribeCount: pendingTranscribeCount,
            isWatchSupported: isWatchSupported,
            isSessionActivated: isWatchSessionActivated,
            isWatchPaired: isWatchPaired,
            isWatchAppInstalled: isWatchAppInstalled,
            isWatchReachable: isWatchReachable,
            hasConfirmedWatchTraffic: hasConfirmedWatchTraffic
        ))
    }

    func currentServiceChannel() -> PersonalAssistantServiceChannel {
        let api = AppConfigStore.shared.config.api
        let rawBase = settings.summaryBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = rawBase.isEmpty ? api.effectiveRelayBaseURL : rawBase
        let effectiveKey = [WatchDiaryKeychain.loadSummaryAPIKey(), WatchDiaryKeychain.loadSTTAPIKey(), LunaKeychain.loadRelayAPIKey() ?? api.relayAPIKey]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        let maus = LunaMausBotStore.shared
        return PersonalAssistantConnectionPolicy.resolveChannel(
            directBaseURL: baseURL,
            directAPIKey: effectiveKey,
            isMainConfigured: maus.isConfigured || AppConfigStore.shared.isMausBotConfigured,
            isMainConnected: maus.isConnected,
            isSSEConnected: maus.isSSEConnected,
            hasLoadedBots: !maus.bots.isEmpty,
            hasActiveEndpoint: LunaEndpointRouter.shared.activeEndpointKind != nil,
            isAuthExpired: maus.isAuthExpiredError
        )
    }

    func clearStaleConnectionErrorIfNeeded() {
        guard let err = lastError, err.contains("尚未连接助理服务") else { return }
        if PersonalAssistantConnectionPolicy.isServiceConnected(currentServiceChannel()) {
            lastError = nil
        }
    }

    func audioURL(for segment: WatchDiarySegment) -> URL { dayDirectoryURL(for: segment.dayKey).appendingPathComponent(segment.fileName) }

    /// 只读拼接音频路径，不创建任何目录
    private func existingAudioURL(for segment: WatchDiarySegment) -> URL {
        rootDirectoryURL
            .appendingPathComponent(segment.dayKey, isDirectory: true)
            .appendingPathComponent(segment.fileName)
    }

    func hasLocalAudioFile(for segment: WatchDiarySegment) -> Bool {
        guard !segment.dayKey.isEmpty, !segment.fileName.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: existingAudioURL(for: segment).path)
    }

    var formattedLocalAudioStorageSize: String {
        guard localAudioStorageBytes > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: localAudioStorageBytes, countStyle: .file)
    }

    var localAudioStorageSummary: String {
        guard localAudioFileCount > 0 else { return "0 KB（暂无原文件）" }
        return "\(formattedLocalAudioStorageSize)（\(localAudioFileCount) 段）"
    }

    func refreshLocalAudioStorageStats() {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var totalBytes: Int64 = 0
        var count = 0
        for seg in segments {
            guard !seg.dayKey.isEmpty, !seg.fileName.isEmpty else { continue }
            let url = existingAudioURL(for: seg)
            let path = url.path
            guard !seenPaths.contains(path), fm.fileExists(atPath: path) else { continue }
            seenPaths.insert(path)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                totalBytes += Int64(max(0, size))
            }
            count += 1
        }
        localAudioStorageBytes = totalBytes
        localAudioFileCount = count
    }

    private func isSafeToCleanAudio(for seg: WatchDiarySegment, ignoreActiveId: String? = nil) -> Bool {
        guard seg.status == .completed else { return false }
        guard !seg.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard seg.id != playingSegmentId else { return false }
        if ignoreActiveId != seg.id, activeTranscriptionIds.contains(seg.id) { return false }
        return true
    }

    private func removeEmptyDayDirectoryIfNeeded(dayKey: String) {
        guard !dayKey.isEmpty else { return }
        let dir = rootDirectoryURL.appendingPathComponent(dayKey, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path), contents.isEmpty else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    @discardableResult
    private func removeAudioFileForSegment(at index: Int, now: Date) -> Int64? {
        let seg = segments[index]
        guard !seg.dayKey.isEmpty, !seg.fileName.isEmpty else { return nil }
        let url = existingAudioURL(for: seg)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if segments[index].audioCleanedAt == nil {
                segments[index].audioCleanedAt = now
            }
            return nil
        }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        do {
            try FileManager.default.removeItem(at: url)
            segments[index].audioCleanedAt = now
            removeEmptyDayDirectoryIfNeeded(dayKey: seg.dayKey)
            return max(0, size)
        } catch {
            return nil
        }
    }

    @discardableResult
    func cleanAudioFileIfSafe(segmentId: String, now: Date = Date(), ignoreActiveCheck: Bool = false) -> Bool {
        guard let idx = segments.firstIndex(where: { $0.id == segmentId }) else { return false }
        guard isSafeToCleanAudio(for: segments[idx], ignoreActiveId: ignoreActiveCheck ? segmentId : nil) else { return false }
        guard removeAudioFileForSegment(at: idx, now: now) != nil else { return false }
        savePersistedState()
        refreshLocalAudioStorageStats()
        return true
    }

    /// 按当前保留策略安全清理已转写保存的过期本地原音频（绝不删除未转写或转写失败的录音）
    @discardableResult
    func cleanupExpiredAudioFilesIfNeeded(now: Date = Date()) -> (cleanedCount: Int, freedBytes: Int64) {
        let policy = settings.audioRetentionPolicy
        guard let retentionDays = policy.retentionDays else {
            refreshLocalAudioStorageStats()
            return (0, 0)
        }
        let cutoff: Date? = retentionDays > 0
            ? Calendar.current.date(byAdding: .day, value: -retentionDays, to: now)
            : nil
        var cleanedCount = 0
        var freedBytes: Int64 = 0
        var mutated = false
        for idx in segments.indices {
            let seg = segments[idx]
            guard isSafeToCleanAudio(for: seg) else { continue }
            guard hasLocalAudioFile(for: seg) else { continue }
            if let cutoff {
                let referenceDate = max(seg.endedAt, seg.updatedAt)
                guard referenceDate < cutoff else { continue }
            }
            if let freed = removeAudioFileForSegment(at: idx, now: now) {
                cleanedCount += 1
                freedBytes += freed
                mutated = true
            }
        }
        if mutated { savePersistedState() }
        refreshLocalAudioStorageStats()
        return (cleanedCount, freedBytes)
    }

    private func dayDirectoryURL(for dayKey: String) -> URL {
        let dir = rootDirectoryURL.appendingPathComponent(dayKey, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }

    func togglePhoneTestRecording() { if isPhoneRecording { stopPhoneTestRecording() } else { Task { await startPhoneTestRecording() } } }

    func startPhoneTestRecording() async {
        guard await withCheckedContinuation({ c in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }) else {
            lastError = WatchDiaryError.microphoneDenied.localizedDescription; return
        }
        stopPlayback()
        do {
            #if os(iOS)
            let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker]); try s.setActive(true)
            #endif
            let now = Date(), dayKey = LunaFormatters.ymd.string(from: now), segId = "phone-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
            let url = dayDirectoryURL(for: dayKey).appendingPathComponent("\(segId).m4a")
            let rec = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue])
            guard rec.prepareToRecord(), rec.record() else { throw WatchDiaryError.invalidResponse("手机录音启动失败，请重试。") }
            phoneRecorder = rec; phoneRecordStartedAt = now; phoneRecordFileURL = url; phoneRecordSegmentId = segId
            phoneRecordingElapsed = 0; isPhoneRecording = true; lastError = nil
            statusBanner = "手机正在录音，说完点「结束录音」自动进入 Luna 个人助理"
            phoneRecordTimerTask?.cancel()
            phoneRecordTimerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled, let st = self.phoneRecordStartedAt else { break }
                    self.phoneRecordingElapsed = Date().timeIntervalSince(st)
                }
            }
        } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "录音启动失败，请检查麦克风权限后重试。") }
    }

    func stopPhoneTestRecording() {
        phoneRecordTimerTask?.cancel(); phoneRecordTimerTask = nil
        guard let rec = phoneRecorder else { return }
        rec.stop(); phoneRecorder = nil; isPhoneRecording = false
        let startedAt = phoneRecordStartedAt ?? Date(), endedAt = Date(), fileURL = phoneRecordFileURL, segId = phoneRecordSegmentId
        phoneRecordStartedAt = nil; phoneRecordFileURL = nil; phoneRecordSegmentId = nil; phoneRecordingElapsed = 0
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        guard let fileURL, let segId else { return }
        let now = Date()
        segments.insert(WatchDiarySegment(id: segId, dayKey: LunaFormatters.ymd.string(from: startedAt), fileName: fileURL.lastPathComponent, startedAt: startedAt, endedAt: endedAt, duration: max(1, endedAt.timeIntervalSince(startedAt)), source: .phoneTest, status: .pending, transcript: "", contextTag: LunaContextManager.shared.compactContextTag(), createdAt: now, updatedAt: now), at: 0)
        lastUpdatedAt = now; savePersistedState(); refreshLocalAudioStorageStats(); statusBanner = "已保存一段手机录音"
        if settings.autoTranscribeOnReceive { Task { await transcribeSegment(id: segId) } }
    }

    func importAudioFile(from externalURL: URL) {
        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }
        let now = Date(), dayKey = LunaFormatters.ymd.string(from: now), segId = "imp-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
        let dest = dayDirectoryURL(for: dayKey).appendingPathComponent("\(segId).\(externalURL.pathExtension.isEmpty ? "m4a" : externalURL.pathExtension.lowercased())")
        do {
            try FileManager.default.copyItem(at: externalURL, to: dest)
            let dur = max(1, (try? AVAudioPlayer(contentsOf: dest).duration) ?? 10)
            segments.insert(WatchDiarySegment(id: segId, dayKey: dayKey, fileName: dest.lastPathComponent, startedAt: now.addingTimeInterval(-dur), endedAt: now, duration: dur, source: .imported, status: .pending, transcript: "", createdAt: now, updatedAt: now), at: 0)
            lastUpdatedAt = now; savePersistedState(); refreshLocalAudioStorageStats(); statusBanner = "已导入音频到今天的 Luna 个人助理"; lastError = nil
            if settings.autoTranscribeOnReceive { Task { await transcribeSegment(id: segId) } }
        } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "导入音频失败，请确认文件完整后重试。") }
    }

    func togglePlayback(for segment: WatchDiarySegment) {
        if playingSegmentId == segment.id, let player = audioPlayer {
            if isPlayingAudio {
                player.pause()
                isPlayingAudio = false
            } else {
                if playbackDuration > 0, playbackCurrentTime >= playbackDuration - 0.15 {
                    player.seek(to: .zero)
                    playbackCurrentTime = 0
                }
                player.playImmediately(atRate: playbackRate)
                isPlayingAudio = true
            }
            updateNowPlayingInfo()
            return
        }
        stopPlayback()
        let url = existingAudioURL(for: segment)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if segment.audioCleanedAt != nil || segment.status == .completed {
                lastError = nil
                statusBanner = "这段原录音已按设置自动清理，文字内容完整保留"
            } else {
                lastError = WatchDiaryError.audioFileMissing.localizedDescription
            }
            return
        }
        #if os(iOS)
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP, .allowAirPlay])
            try s.setActive(true)
        } catch {
            lastError = APIClient.friendlyErrorMessage(error, fallback: "音频播放暂不可用，请稍后重试。")
            return
        }
        #endif
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        audioPlayer = player
        playingSegmentId = segment.id
        currentPlayingTitle = "语音日记 · \(LunaFormatters.hm.string(from: segment.startedAt))"
        playbackCurrentTime = 0
        playbackDuration = max(segment.duration, 1)
        isPlayingAudio = true
        lastError = nil

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        playbackTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 { self.playbackCurrentTime = sec }
                if let dur = self.audioPlayer?.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.playbackDuration = dur
                }
                self.updateNowPlayingInfo()
            }
        }
        playbackEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlayingAudio = false
                self.playbackCurrentTime = 0
                self.audioPlayer?.seek(to: .zero)
                self.updateNowPlayingInfo()
            }
        }
        registerRemoteCommandsIfNeeded()
        player.playImmediately(atRate: playbackRate)
        updateNowPlayingInfo()
    }

    func seekPlayback(to seconds: TimeInterval) {
        guard let player = audioPlayer else { return }
        let clamped = min(max(0, seconds), max(playbackDuration, 0))
        playbackCurrentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlayingInfo()
    }

    func cyclePlaybackRate() {
        let rates: [Float] = [1.0, 1.25, 1.5, 2.0]
        if let idx = rates.firstIndex(where: { abs($0 - playbackRate) < 0.05 }) {
            playbackRate = rates[(idx + 1) % rates.count]
        } else {
            playbackRate = 1.0
        }
        if isPlayingAudio {
            audioPlayer?.rate = playbackRate
        }
        updateNowPlayingInfo()
    }

    func stopPlayback() {
        if let obs = playbackTimeObserver, let player = audioPlayer {
            player.removeTimeObserver(obs)
        }
        playbackTimeObserver = nil
        if let endObs = playbackEndObserver {
            NotificationCenter.default.removeObserver(endObs)
        }
        playbackEndObserver = nil
        audioPlayer?.pause()
        audioPlayer = nil
        playingSegmentId = nil
        isPlayingAudio = false
        playbackCurrentTime = 0
        playbackDuration = 0
        currentPlayingTitle = ""
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.audioPlayer else { return }
                player.playImmediately(atRate: self.playbackRate)
                self.isPlayingAudio = true
                self.updateNowPlayingInfo()
            }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.audioPlayer?.pause()
                self.isPlayingAudio = false
                self.updateNowPlayingInfo()
            }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.audioPlayer else { return }
                if self.isPlayingAudio {
                    player.pause(); self.isPlayingAudio = false
                } else {
                    player.playImmediately(atRate: self.playbackRate); self.isPlayingAudio = true
                }
                self.updateNowPlayingInfo()
            }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = posEvent.positionTime
            Task { @MainActor [weak self] in
                self?.seekPlayback(to: target)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard playingSegmentId != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: currentPlayingTitle.isEmpty ? "Luna 语音日记" : currentPlayingTitle,
            MPMediaItemPropertyArtist: "Luna Agent",
            MPMediaItemPropertyPlaybackDuration: max(playbackDuration, 1),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playbackCurrentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlayingAudio ? playbackRate : 0.0
        ]
    }

    /// 语音转文字通道真值快照（UI 展示与实际请求共用唯一解析逻辑，避免界面与调用错位）
    struct ResolvedSTTChannel: Equatable {
        let baseURL: String
        let apiKey: String
        let endpointPreview: String
        let usesLegacyOverride: Bool
        let isReady: Bool
    }

    func resolvedSTTChannel() -> ResolvedSTTChannel {
        let api = AppConfigStore.shared.config.api
        let globalBase = api.effectiveRelayBaseURL
        let globalKey = (LunaKeychain.loadRelayAPIKey() ?? api.relayAPIKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyBase = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyKey = WatchDiaryKeychain.loadSTTAPIKey().trimmingCharacters(in: .whitespacesAndNewlines)
        let hasLegacyOverride = !legacyBase.isEmpty || !legacyKey.isEmpty

        let chosenBase = legacyBase.isEmpty ? globalBase : legacyBase
        let chosenKey = legacyKey.isEmpty ? globalKey : legacyKey
        let resolvedURL = LunaWatchDiarySTTSessionPolicy.resolveTranscriptionURL(from: chosenBase)
        let isSecure = resolvedURL.map { APIClient.isSecureBearerDestination($0) } ?? false
        let preview = resolvedURL?.absoluteString ?? chosenBase
        return ResolvedSTTChannel(
            baseURL: chosenBase,
            apiKey: chosenKey,
            endpointPreview: preview,
            usesLegacyOverride: hasLegacyOverride,
            isReady: !chosenBase.isEmpty && !chosenKey.isEmpty && isSecure
        )
    }

    /// 清除早期版本遗留的独立语音接口覆盖，统一归口复用全局中转站
    func resetSTTToUnifiedRelay() {
        settings.apiBaseURL = ""
        WatchDiaryKeychain.saveSTTAPIKey("")
        savePersistedState()
        LunaHaptics.success()
    }

    func transcribeSegment(id: String) async {
        guard !activeTranscriptionIds.contains(id), let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let fileURL = existingAudioURL(for: segments[idx])
        if !FileManager.default.fileExists(atPath: fileURL.path), segments[idx].audioCleanedAt != nil || segments[idx].status == .completed {
            lastError = nil
            statusBanner = "这段原录音已按设置自动清理，文字内容可直接编辑或整理"
            return
        }
        activeTranscriptionIds.insert(id); defer { activeTranscriptionIds.remove(id) }
        segments[idx].status = .transcribing; segments[idx].errorMessage = nil; segments[idx].updatedAt = Date(); savePersistedState()
        let localEngine = AppleLocalSpeechEngine(preferOnDevice: settings.preferOnDeviceSpeech)
        let primaryEngine: SpeechTranscriptionEngine
        let shouldFallbackToLocal: Bool
        if settings.transcriptionMode == .api {
            let channel = resolvedSTTChannel()
            if channel.isReady {
                primaryEngine = OpenAICompatibleSTTEngine(baseURL: channel.baseURL, model: settings.apiModel, apiKey: channel.apiKey)
                shouldFallbackToLocal = true
            } else {
                primaryEngine = localEngine
                shouldFallbackToLocal = false
            }
        } else {
            primaryEngine = localEngine
            shouldFallbackToLocal = false
        }
        do {
            let text: String
            let usedEngineName: String
            do {
                text = try await primaryEngine.transcribe(audioURL: fileURL)
                usedEngineName = primaryEngine.engineName
            } catch {
                if shouldFallbackToLocal {
                    LunaLog.audio.notice("cloud STT unavailable, falling back to Apple local speech: \(error.localizedDescription, privacy: .public)")
                    text = try await localEngine.transcribe(audioURL: fileURL)
                    usedEngineName = localEngine.engineName
                    statusBanner = "电脑端语音接口暂未就绪，已自动改用苹果本机离线识别完成转写"
                } else {
                    throw error
                }
            }
            if let i = segments.firstIndex(where: { $0.id == id }) {
                let now = Date()
                segments[i].transcript = text; segments[i].status = .completed; segments[i].errorMessage = nil
                segments[i].engineUsed = usedEngineName; segments[i].updatedAt = now; lastUpdatedAt = now; savePersistedState()
                if settings.audioRetentionPolicy == .deleteAfterTranscription {
                    _ = cleanAudioFileIfSafe(segmentId: id, now: now, ignoreActiveCheck: true)
                }
            }
        } catch {
            if let i = segments.firstIndex(where: { $0.id == id }) {
                segments[i].status = .failed; segments[i].errorMessage = APIClient.friendlyErrorMessage(error, fallback: "语音转文字暂时失败，请点重试。"); segments[i].updatedAt = Date(); savePersistedState()
            }
        }
    }

    func transcribeAllPending(for dayKey: String) async { for item in segments(for: dayKey) where item.status == .pending || item.status == .failed { await transcribeSegment(id: item.id) } }
    func transcribeAllPendingSegments() async { for item in segments where item.status == .pending || item.status == .failed { await transcribeSegment(id: item.id) } }

    func updateSegmentTranscript(id: String, newText: String) {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[idx].editedTranscript = newText
        if segments[idx].status != .completed && !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { segments[idx].status = .completed }
        let now = Date(); segments[idx].updatedAt = now; lastUpdatedAt = now; savePersistedState()
    }

    func deleteSegment(id: String) {
        if playingSegmentId == id { stopPlayback() }
        if let idx = segments.firstIndex(where: { $0.id == id }) {
            let seg = segments.remove(at: idx)
            try? FileManager.default.removeItem(at: existingAudioURL(for: seg))
            removeEmptyDayDirectoryIfNeeded(dayKey: seg.dayKey)
            savePersistedState()
            refreshLocalAudioStorageStats()
        }
    }

    var defaultPrompt: WatchDiaryPromptTemplate {
        prompts.first { $0.id == settings.defaultPromptId } ?? prompts.first(where: \.isDefault) ?? prompts.first ?? WatchDiaryPromptTemplate.builtInDefaults()[0]
    }

    func upsertPrompt(_ template: WatchDiaryPromptTemplate) {
        var u = template; u.updatedAt = Date()
        if u.isDefault { prompts.indices.forEach { prompts[$0].isDefault = false }; settings.defaultPromptId = u.id }
        if let i = prompts.firstIndex(where: { $0.id == u.id }) { prompts[i] = u } else { prompts.insert(u, at: 0) }
        if !prompts.contains(where: \.isDefault), !prompts.isEmpty { prompts[0].isDefault = true; settings.defaultPromptId = prompts[0].id }
        savePersistedState()
    }

    func setDefaultPrompt(id: String) { prompts.indices.forEach { prompts[$0].isDefault = (prompts[$0].id == id) }; settings.defaultPromptId = id; savePersistedState() }
    func deletePrompt(id: String) {
        guard prompts.count > 1 else { return }; prompts.removeAll { $0.id == id }
        if !prompts.contains(where: \.isDefault), let f = prompts.first { prompts[0].isDefault = true; settings.defaultPromptId = f.id }
        savePersistedState()
    }
    func resetBuiltInPrompts() { prompts = WatchDiaryPromptTemplate.builtInDefaults() + prompts.filter { !$0.isBuiltIn }; settings.defaultPromptId = prompts.first?.id ?? "prompt-extract-todos"; savePersistedState() }

    func generateNote(dayKey: String, prompt: WatchDiaryPromptTemplate, targetSegments: [WatchDiarySegment], scopeLabel: String) async -> WatchDiaryGeneratedNote? {
        let valid = targetSegments.sorted { $0.startedAt < $1.startedAt }.filter { !$0.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { lastError = "所选录音还没有转写好的文字，请先完成转写。"; return nil }
        await LunaSystemModelTiersStore.shared.refreshIfNeeded()
        let api = AppConfigStore.shared.config.api
        let channel = currentServiceChannel()
        let combined = valid.map { "[\(LunaFormatters.hm.string(from: $0.startedAt))-\(LunaFormatters.hm.string(from: $0.endedAt))] \($0.effectiveTranscript)" }.joined(separator: "\n\n")

        switch channel {
        case .directRelay(let baseURL, let effectiveKey):
            let chosenModel = LunaPersonalAssistantModelResolver.resolveModelId(localFallback: settings.summaryModel)
            guard !chosenModel.isEmpty else { lastError = "尚未选定助理模型，请先在「设置 → 系统模型设置」中选定主力模型。"; return nil }
            isGeneratingNote = true; lastError = nil; defer { isGeneratingNote = false }
            do {
                let p = LunaUIConfigStore.shared.current.prompts; let content = try await LunaDirectLLMClient.complete(
                    baseURL: baseURL, apiKey: effectiveKey, format: api.relayAPIFormat, model: chosenModel,
                    systemPrompt: p.watchDiarySystemPrompt,
                    userPrompt: "提示词要求：\n\(prompt.instruction)\n日期：\(dayKey)\n范围：\(scopeLabel)\n录音文字：\n\(combined)",
                    temperature: p.watchDiaryTemperature, maxTokens: p.watchDiaryMaxTokens, timeout: TimeInterval(p.watchDiaryTimeoutSeconds)
                )
                let tags = PersonalAssistantBehaviorTag.extract(from: content + "\n" + combined)
                if !tags.isEmpty { LunaHealthManager.shared.mergeBehaviorTags(tags, forDayKey: dayKey) }
                let note = WatchDiaryGeneratedNote(id: "note-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())", dayKey: dayKey, promptId: prompt.id, promptName: prompt.name, scopeLabel: scopeLabel, sourceSegmentIds: valid.map(\.id), content: content, modelUsed: chosenModel, createdAt: Date())
                notes.insert(note, at: 0); lastNoteGeneratedAt = note.createdAt; savePersistedState()
                statusBanner = tags.isEmpty ? "已生成「\(prompt.name)」并保存到当天日记" : "已生成「\(prompt.name)」并自动记录标签：\(tags.map(\.rawValue).joined(separator: "、"))"
                return note
            } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "保存语音日记失败，请稍后重试。"); return nil }

        case .assistantServiceConnected:
            isGeneratingNote = true; lastError = nil; defer { isGeneratingNote = false }
            let maus = LunaMausBotStore.shared
            var targetBot = PersonalAssistantStore.shared.resolvedDiaryBot ?? maus.primaryBot
            if targetBot == nil {
                await maus.refreshBots()
                targetBot = PersonalAssistantStore.shared.resolvedDiaryBot ?? maus.primaryBot
            }
            guard let bot = targetBot else {
                lastError = "正在同步助手列表，请稍后重试或检查网络连接。"
                return nil
            }
            let message = "【语音日记 · \(prompt.name)】\(dayKey)\n请按以下提示词要求帮我整理\(scopeLabel)的录音文字，并给出清晰结论和待办：\n提示词要求（\(prompt.name)）：\n\(prompt.instruction)\n录音文字：\n\(combined)"
            let sent = await maus.sendMessage(to: bot, threadId: nil, text: message)
            if sent {
                statusBanner = "已按「\(prompt.name)」交给「\(bot.name)」整理，可在「智能助理」查看结果。"
                lastError = nil
            } else {
                lastError = maus.lastError ?? "暂时没发给「\(bot.name)」，请检查网络后再试一次。"
            }
            return nil

        case .authExpired:
            lastError = "连接口令已失效，请先在设置中重新扫码连接。"
            return nil

        case .disconnected:
            lastError = "尚未连接助理服务，请先在设置中扫码连接。"
            return nil
        }
    }

    func deleteNote(id: String) { notes.removeAll { $0.id == id }; savePersistedState() }
    func saveSettings() { savePersistedState() }

    func dailyArchivePayloads() -> [LunaVoiceDailyArchivePayload] {
        Set(segments.map(\.dayKey)).union(notes.map(\.dayKey)).sorted().compactMap { key in
            let s = segments.filter { $0.dayKey == key }, n = notes.filter { $0.dayKey == key }
            guard !s.isEmpty || !n.isEmpty else { return nil }
            return LunaVoiceDailyArchivePayload(dayKey: key, updatedAt: (s.map(\.updatedAt) + n.map(\.createdAt)).max() ?? Date(), segments: s, notes: n)
        }
    }

    @discardableResult
    func pruneSyncedVoiceOlderThan(cutoffDayKey: String, confirmedDates: Set<String>) -> Int {
        guard !confirmedDates.isEmpty else { return 0 }
        var pruned = 0
        for key in Set(segments.map(\.dayKey)).union(notes.map(\.dayKey)) where key < cutoffDayKey && confirmedDates.contains(key) {
            let daySegs = segments.filter { $0.dayKey == key }
            if daySegs.contains(where: { $0.status == .pending || $0.status == .transcribing || $0.id == playingSegmentId }) { continue }
            daySegs.forEach { try? FileManager.default.removeItem(at: audioURL(for: $0)) }
            let dir = rootDirectoryURL.appendingPathComponent(key, isDirectory: true)
            if FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.removeItem(at: dir) }
            segments.removeAll { $0.dayKey == key }; notes.removeAll { $0.dayKey == key }; pruned += 1
        }
        if pruned > 0 { savePersistedState(); refreshLocalAudioStorageStats() }
        return pruned
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: stateFileURL), let st = try? LunaJSON.decoder.decode(WatchDiaryPersistedState.self, from: data) else {
            segments = []; prompts = WatchDiaryPromptTemplate.builtInDefaults(); notes = []; settings = WatchDiarySettings(); lastUpdatedAt = nil; lastNoteGeneratedAt = nil; refreshLocalAudioStorageStats(); return
        }
        segments = st.segments; prompts = st.prompts.isEmpty ? WatchDiaryPromptTemplate.builtInDefaults() : st.prompts; notes = st.notes; settings = st.settings
        lastUpdatedAt = st.lastSyncedAt ?? st.segments.map(\.updatedAt).max()
        lastNoteGeneratedAt = st.lastNoteGeneratedAt ?? st.notes.map(\.createdAt).max()
        refreshLocalAudioStorageStats()
    }

    private func savePersistedState() {
        let st = WatchDiaryPersistedState(segments: segments, prompts: prompts, notes: notes, settings: settings, lastSyncedAt: lastUpdatedAt, lastNoteGeneratedAt: lastNoteGeneratedAt)
        if let data = try? LunaJSON.encoder.encode(st) { try? data.write(to: stateFileURL, options: .atomic) }
    }

    #if os(iOS)
    private func refreshWatchSessionState(_ session: WCSession) {
        let activated = session.activationState == .activated
        isWatchSessionActivated = activated
        guard activated else { return }
        isWatchPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isWatchReachable = session.isReachable
    }

    private func markWatchTrafficReceived(session: WCSession) {
        lastReceivedAt = Date()
        refreshWatchSessionState(session)
    }
    private func sendToWatch(_ payload: [String: Any], alwaysTransferUserInfo: Bool = true) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let s = WCSession.default
        if alwaysTransferUserInfo { s.transferUserInfo(payload); if s.isReachable { s.sendMessage(payload, replyHandler: nil, errorHandler: nil) } }
        else if s.isReachable { s.sendMessage(payload, replyHandler: nil) { _ in s.transferUserInfo(payload) } }
        else { s.transferUserInfo(payload) }
    }
    #endif

    private func registerReceivedWatchSegment(segmentId: String, dayKey: String, fileName: String, startedAt: Date, endedAt: Date, duration: TimeInterval) {
        if segments.contains(where: { $0.id == segmentId }) { sendAckToWatch(segmentId: segmentId); return }
        let now = Date()
        segments.insert(WatchDiarySegment(id: segmentId, dayKey: dayKey, fileName: fileName, startedAt: startedAt, endedAt: endedAt, duration: max(1, duration), source: .watch, status: .pending, transcript: "", contextTag: LunaContextManager.shared.compactContextTag(), createdAt: now, updatedAt: now), at: 0)
        lastReceivedAt = now; lastUpdatedAt = now; savePersistedState(); refreshLocalAudioStorageStats(); sendAckToWatch(segmentId: segmentId)
        if settings.autoTranscribeOnReceive { Task { await transcribeSegment(id: segmentId) } }
    }

    private func sendAckToWatch(segmentId: String) {
        #if os(iOS)
        sendToWatch(["ackSegmentId": segmentId], alwaysTransferUserInfo: false)
        #endif
    }

    /// 只读暴露近期同步给手表的告警记录（供手机通知中心聚合展示）
    var recentWatchAlerts: [LunaWatchAlertRecord] {
        UserDefaults.standard.data(forKey: Self.recentWatchAlertsKey)
            .flatMap { try? LunaJSON.decoder.decode([LunaWatchAlertRecord].self, from: $0) } ?? []
    }

    #if os(iOS)
    /// 手机端标已读/归档后，将对应告警 ID 同步给手表端消除红点
    func syncReadNotificationIdsToWatch(_ ids: [String]) {
        let unique = Array(Set(ids.filter { !$0.isEmpty }))
        guard !unique.isEmpty else { return }
        sendToWatch(["watchReadAck": unique])
    }
    #endif

    func syncNotificationToWatch(_ record: LunaWatchAlertRecord) {
        var recent: [LunaWatchAlertRecord] = UserDefaults.standard.data(forKey: Self.recentWatchAlertsKey).flatMap { try? LunaJSON.decoder.decode([LunaWatchAlertRecord].self, from: $0) } ?? []
        recent.removeAll { $0.id == record.id }; recent.insert(record, at: 0)
        if recent.count > 20 { recent = Array(recent.prefix(20)) }
        if let d = try? LunaJSON.encoder.encode(recent) { UserDefaults.standard.set(d, forKey: Self.recentWatchAlertsKey) }
        #if os(iOS)
        if let d = try? LunaJSON.encoder.encode(record), let j = String(data: d, encoding: .utf8) { sendToWatch(["watchNotification": j]) }
        if WCSession.isSupported(), WCSession.default.activationState == .activated, let d = try? LunaJSON.encoder.encode(recent), let j = String(data: d, encoding: .utf8) {
            try? WCSession.default.updateApplicationContext(["recentWatchNotifications": j, "syncedAt": Date().timeIntervalSince1970])
        }
        #endif
        LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
    }

    fileprivate func handleIncomingWatchPayload(_ payload: [String: Any]) {
        if let dict = payload["watchAction"] as? [String: Any], let action = dict["action"] as? String {
            let nid = (dict["notificationId"] as? String) ?? ""
            Task { @MainActor in
                let msg = await LunaNotificationManager.shared.handleErrorQuickAction(action: action, kind: (dict["kind"] as? String) ?? "automation", targetId: (dict["targetId"] as? String) ?? "", title: (dict["title"] as? String) ?? "手表报错处理", body: (dict["body"] as? String) ?? "")
                #if os(iOS)
                self.sendToWatch(["watchActionAck": ["notificationId": nid, "action": action, "statusText": msg, "updatedAt": Date().timeIntervalSince1970]])
                #endif
                LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
            }
        }
        if let d = payload["watchHealthSnapshot"] as? Data { onReceiveWatchHealthPayload?(d) }
        else if let j = payload["watchHealthSnapshot"] as? String, let d = j.data(using: .utf8) { onReceiveWatchHealthPayload?(d) }
    }
}

#if os(iOS)
extension LunaWatchDiaryManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { Task { @MainActor [weak self] in self?.refreshWatchSessionState(session) } }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { Task { @MainActor [weak self] in self?.isWatchSessionActivated = false } }
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.isWatchSessionActivated = false }
        session.activate()
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor [weak self] in self?.refreshWatchSessionState(session) } }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor [weak self] in self?.refreshWatchSessionState(session) } }
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let meta = file.metadata ?? [:], now = Date(), iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let segId = (meta["segmentId"] as? String) ?? "wd-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
        let startedAt = (meta["startedAt"] as? String).flatMap { try? iso.parse($0) } ?? now
        let endedAt = (meta["endedAt"] as? String).flatMap { try? iso.parse($0) } ?? now
        let duration = (meta["duration"] as? TimeInterval) ?? max(1, endedAt.timeIntervalSince(startedAt))
        let dayKey = (meta["dayKey"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: startedAt)
            return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        }()
        let fileName = "\(segId).\(file.fileURL.pathExtension.isEmpty ? "m4a" : file.fileURL.pathExtension.lowercased())"
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("WatchDiary", isDirectory: true).appendingPathComponent(dayKey, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(fileName); try? FileManager.default.removeItem(at: dest)
        if (try? FileManager.default.moveItem(at: file.fileURL, to: dest)) == nil, (try? FileManager.default.copyItem(at: file.fileURL, to: dest)) == nil { return }
        Task { @MainActor [weak self] in
            self?.markWatchTrafficReceived(session: session)
            self?.registerReceivedWatchSegment(segmentId: segId, dayKey: dayKey, fileName: fileName, startedAt: startedAt, endedAt: endedAt, duration: duration)
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.markWatchTrafficReceived(session: session)
            self?.handleIncomingWatchPayload(message)
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            self?.markWatchTrafficReceived(session: session)
            self?.handleIncomingWatchPayload(userInfo)
        }
    }
}
#endif
