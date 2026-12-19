import AVFoundation
import Foundation
import LunaCore
import MediaPlayer
import Observation
#if canImport(WatchConnectivity)
    import WatchConnectivity
#endif

// MARK: - iPhone 端手表日记总管

@MainActor
@Observable
final class LunaWatchDiaryManager: NSObject {
    static let shared = LunaWatchDiaryManager()
    var segments: [WatchDiarySegment] = []
    private(set) var prompts: [WatchDiaryPromptTemplate] = []
    private(set) var notes: [WatchDiaryGeneratedNote] = []
    var settings = WatchDiarySettings()
    private(set) var isWatchSupported = false
    private(set) var isWatchSessionActivated = false
    private(set) var isWatchPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isWatchReachable = false
    private(set) var lastReceivedAt: Date?
    var lastUpdatedAt: Date?
    private(set) var lastNoteGeneratedAt: Date?
    var playingSegmentId: String?
    var isPlayingAudio = false
    var playbackCurrentTime: TimeInterval = 0
    var playbackDuration: TimeInterval = 0
    var playbackRate: Float = 1.0
    private(set) var isPhoneRecording = false
    private(set) var phoneRecordingElapsed: TimeInterval = 0
    private(set) var isGeneratingNote = false
    private(set) var localAudioStorageBytes: Int64 = 0
    private(set) var localAudioFileCount: Int = 0
    var statusBanner: String?
    var lastError: String?

    @ObservationIgnored var audioPlayer: AVPlayer?
    @ObservationIgnored var playbackTimeObserver: Any?
    @ObservationIgnored var playbackEndObserver: NSObjectProtocol?
    @ObservationIgnored var currentPlayingTitle: String = ""
    @ObservationIgnored var remoteCommandsRegistered = false
    @ObservationIgnored private var phoneRecorder: AVAudioRecorder?
    @ObservationIgnored private var phoneRecordStartedAt: Date?
    @ObservationIgnored private var phoneRecordFileURL: URL?
    @ObservationIgnored private var phoneRecordSegmentId: String?
    @ObservationIgnored private var phoneRecordTimerTask: Task<Void, Never>?
    var activeTranscriptionIds: Set<String> = []
    private static let recentWatchAlertsKey = "luna.watch.recentAlerts.v1"
    var onReceiveWatchHealthPayload: ((Data) -> Void)?

    private var rootDirectoryURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(
            "WatchDiary",
            isDirectory: true
        )
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true
        ) }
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
    var availableDayKeys: [String] {
        Set(segments.map(\.dayKey)).union(notes.map(\.dayKey)).union([todayKey]).sorted(by: >)
    }

    func segments(for dayKey: String) -> [WatchDiarySegment] { segments.filter { $0.dayKey == dayKey }
        .sorted { $0.startedAt > $1.startedAt }
    }

    func notes(for dayKey: String) -> [WatchDiaryGeneratedNote] { notes.filter { $0.dayKey == dayKey }
        .sorted { $0.createdAt > $1.createdAt }
    }

    var todaySegmentsCount: Int { segments.filter { $0.dayKey == todayKey }.count }
    var todayCompletedCount: Int { segments.filter { $0.dayKey == todayKey && $0.status == .completed }.count }
    var pendingTranscribeCount: Int { segments.filter { $0.status == .pending || $0.status == .transcribing }.count }
    var latestTranscribedDisplay: String {
        guard let latest = segments.filter({ $0.status == .completed }).max(by: { $0.updatedAt < $1.updatedAt })
        else { return "暂无转写记录" }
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
        let effectiveKey = [
            WatchDiaryKeychain.loadSummaryAPIKey(),
            WatchDiaryKeychain.loadSTTAPIKey(),
            LunaKeychain.loadRelayAPIKey() ?? api.relayAPIKey,
        ]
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

    func audioURL(for segment: WatchDiarySegment) -> URL { dayDirectoryURL(for: segment.dayKey)
        .appendingPathComponent(segment.fileName)
    }

    /// 只读拼接音频路径，不创建任何目录
    func existingAudioURL(for segment: WatchDiarySegment) -> URL {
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
        let isBusy = (ignoreActiveId != seg.id) && activeTranscriptionIds.contains(seg.id)
        return WatchDiaryDiarizationParser.canSafelyCleanAudio(
            isCompleted: seg.status == .completed,
            hasTranscript: !seg.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            isPlaying: seg.id == playingSegmentId,
            isTranscribing: isBusy,
            needsAPIRefinement: seg.needsAPIRefinement == true
        )
    }

    private func removeEmptyDayDirectoryIfNeeded(dayKey: String) {
        guard !dayKey.isEmpty else { return }
        let dir = rootDirectoryURL.appendingPathComponent(dayKey, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path),
              contents.isEmpty else { return }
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
        guard let idx = segments.firstIndex(where: { $0.id == segmentId }), isSafeToCleanAudio(
            for: segments[idx],
            ignoreActiveId: ignoreActiveCheck ? segmentId : nil
        ), removeAudioFileForSegment(at: idx, now: now) != nil else { return false }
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
            guard isSafeToCleanAudio(for: seg), hasLocalAudioFile(for: seg) else { continue }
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
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true
        ) }
        return dir
    }

    func togglePhoneTestRecording() {
        if isPhoneRecording { stopPhoneTestRecording() } else { Task { await startPhoneTestRecording() } }
    }

    func startPhoneTestRecording() async {
        guard await withCheckedContinuation({ c in
            AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } })
        else {
            lastError = WatchDiaryError.microphoneDenied.localizedDescription; return
        }
        stopPlayback()
        do {
            #if os(iOS)
                let s = AVAudioSession.sharedInstance(); try s.setCategory(
                    .playAndRecord,
                    mode: .spokenAudio,
                    options: [.defaultToSpeaker]
                ); try s.setActive(true)
            #endif
            let now = Date(), dayKey = LunaFormatters.ymd.string(from: now), segId = "phone-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
            let url = dayDirectoryURL(for: dayKey).appendingPathComponent("\(segId).m4a")
            let rec = try AVAudioRecorder(
                url: url,
                settings: [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 32000,
                    AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
                ]
            )
            guard rec.prepareToRecord(), rec.record() else { throw WatchDiaryError.invalidResponse("手机录音启动失败，请重试。") }
            phoneRecorder = rec; phoneRecordStartedAt = now; phoneRecordFileURL = url; phoneRecordSegmentId = segId
            phoneRecordingElapsed = 0; isPhoneRecording = true; lastError = nil
            statusBanner = "手机正在录音，说完点「结束录音」自动进入 Luna 个人助理"
            phoneRecordTimerTask?.cancel()
            phoneRecordTimerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled, let st = phoneRecordStartedAt else { break }
                    phoneRecordingElapsed = Date().timeIntervalSince(st)
                }
            }
        } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "录音启动失败，请检查麦克风权限后重试。") }
    }

    func stopPhoneTestRecording() {
        phoneRecordTimerTask?.cancel(); phoneRecordTimerTask = nil
        guard let rec = phoneRecorder else { return }
        rec.stop(); phoneRecorder = nil; isPhoneRecording = false
        let startedAt = phoneRecordStartedAt ?? Date(), endedAt = Date(), fileURL = phoneRecordFileURL,
            segId = phoneRecordSegmentId
        phoneRecordStartedAt = nil; phoneRecordFileURL = nil; phoneRecordSegmentId = nil; phoneRecordingElapsed = 0
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        guard let fileURL, let segId else { return }
        let now = Date()
        segments.insert(
            WatchDiarySegment(
                id: segId,
                dayKey: LunaFormatters.ymd.string(from: startedAt),
                fileName: fileURL.lastPathComponent,
                startedAt: startedAt,
                endedAt: endedAt,
                duration: max(
                    1,
                    endedAt.timeIntervalSince(startedAt)
                ),
                source: .phoneTest,
                status: .pending,
                transcript: "",
                contextTag: LunaContextManager.shared.compactContextTag(),
                createdAt: now,
                updatedAt: now
            ),
            at: 0
        )
        lastUpdatedAt = now; savePersistedState(); refreshLocalAudioStorageStats(); statusBanner = "已保存一段手机录音"
        if settings.autoTranscribeOnReceive { Task { await transcribeSegment(id: segId) } }
    }

    func importAudioFile(from externalURL: URL) {
        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }
        let now = Date(), dayKey = LunaFormatters.ymd.string(from: now), segId = "imp-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
        let dest = dayDirectoryURL(for: dayKey)
            .appendingPathComponent(
                "\(segId).\(externalURL.pathExtension.isEmpty ? "m4a" : externalURL.pathExtension.lowercased())"
            )
        do {
            try FileManager.default.copyItem(at: externalURL, to: dest)
            let dur = max(1, (try? AVAudioPlayer(contentsOf: dest).duration) ?? 10)
            segments.insert(
                WatchDiarySegment(
                    id: segId,
                    dayKey: dayKey,
                    fileName: dest.lastPathComponent,
                    startedAt: now.addingTimeInterval(-dur),
                    endedAt: now,
                    duration: dur,
                    source: .imported,
                    status: .pending,
                    transcript: "",
                    createdAt: now,
                    updatedAt: now
                ),
                at: 0
            )
            lastUpdatedAt = now; savePersistedState(); refreshLocalAudioStorageStats(); statusBanner =
                "已导入音频到今天的 Luna 个人助理"; lastError = nil
            if settings.autoTranscribeOnReceive { Task { await transcribeSegment(id: segId) } }
        } catch { lastError = APIClient.friendlyErrorMessage(error, fallback: "导入音频失败，请确认文件完整后重试。") }
    }

    func transcribeSegment(id: String) async {
        guard !activeTranscriptionIds.contains(id),
              let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let fileURL = existingAudioURL(for: segments[idx])
        if !FileManager.default.fileExists(atPath: fileURL.path),
           segments[idx].audioCleanedAt != nil || segments[idx].status == .completed
        {
            lastError = nil
            statusBanner = "这段原录音已按设置自动清理，文字内容可直接编辑或整理"
            return
        }
        activeTranscriptionIds.insert(id); defer { activeTranscriptionIds.remove(id) }
        segments[idx].status = .transcribing; segments[idx].errorMessage = nil; segments[idx]
            .updatedAt = Date(); savePersistedState()
        await performHybridOrDirectTranscription(id: id, fileURL: fileURL)
    }

    func transcribeAllPending(for dayKey: String) async {
        for item in segments(for: dayKey)
            where item.status == .pending || item.status == .failed { await transcribeSegment(id: item.id) }
    }

    func transcribeAllPendingSegments() async {
        for item in segments
            where item.status == .pending || item.status == .failed { await transcribeSegment(id: item.id) }
    }

    func updateSegmentTranscript(id: String, newText: String) {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[idx].editedTranscript = newText
        if segments[idx].status != .completed,
           !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { segments[idx].status = .completed }
        let now = Date(); segments[idx].updatedAt = now; lastUpdatedAt = now; savePersistedState()
        autoExtractBehaviorTagsFromTranscript(newText, dayKey: segments[idx].dayKey)
    }

    func autoExtractBehaviorTagsFromTranscript(_ text: String, dayKey: String) {
        let tags = PersonalAssistantBehaviorTag.extract(from: text)
        guard !tags.isEmpty else { return }
        LunaHealthManager.shared.mergeBehaviorTags(tags, forDayKey: dayKey)
    }

    /// 供健康每日评估使用的当天语音要点摘要（严格限长，避免挤占模型上下文）
    func healthPromptDigest(forDayKey dayKey: String, maxChars: Int = 600) -> String {
        let dayNotes = notes.filter { $0.dayKey == dayKey }
        if let latestNote = dayNotes.first {
            let trimmed = latestNote.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(maxChars))
            }
        }
        let daySegs = segments(for: dayKey)
            .filter { seg in
                let raw = (seg.editedTranscript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? (seg.editedTranscript ?? "")
                    : seg.transcript
                return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { $0.startedAt < $1.startedAt }
        guard !daySegs.isEmpty else { return "" }
        var lines: [String] = []
        var total = 0
        for seg in daySegs.suffix(12) {
            let timeStr = LunaFormatters.hm.string(from: seg.startedAt)
            let raw = (seg.editedTranscript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? (seg.editedTranscript ?? "")
                : seg.transcript
            let clean = raw
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let snippet = String(clean.prefix(90))
            let line = "- \(timeStr)：\(snippet)"
            if total + line.count > maxChars { break }
            lines.append(line)
            total += line.count
        }
        return lines.joined(separator: "\n")
    }

    /// 供每周因果周报使用的近 N 天语音日记浓缩摘要
    func recentDaysDiaryDigest(days: Int = 7, maxChars: Int = 1400) -> String {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var sections: [String] = []
        var total = 0
        for offset in 0..<days {
            guard let dt = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = LunaFormatters.ymd.string(from: dt)
            let digest = healthPromptDigest(forDayKey: key, maxChars: 220)
            guard !digest.isEmpty else { continue }
            let block = "[\(key)]\n\(digest)"
            if total + block.count > maxChars { break }
            sections.append(block)
            total += block.count
        }
        return sections.joined(separator: "\n")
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
        prompts.first { $0.id == settings.defaultPromptId } ?? prompts.first(where: \.isDefault) ?? prompts
            .first ?? WatchDiaryPromptTemplate.builtInDefaults()[0]
    }

    func upsertPrompt(_ template: WatchDiaryPromptTemplate) {
        var u = template; u.updatedAt = Date()
        if u.isDefault { prompts.indices.forEach { prompts[$0].isDefault = false }; settings.defaultPromptId = u.id }
        if let i = prompts.firstIndex(where: { $0.id == u.id }) { prompts[i] = u } else { prompts.insert(u, at: 0) }
        if !prompts.contains(where: \.isDefault),
           !prompts.isEmpty { prompts[0].isDefault = true; settings.defaultPromptId = prompts[0].id }
        savePersistedState()
    }

    func setDefaultPrompt(id: String) {
        prompts.indices.forEach { prompts[$0].isDefault = (prompts[$0].id == id) }; settings
            .defaultPromptId = id; savePersistedState()
    }

    func deletePrompt(id: String) {
        guard prompts.count > 1 else { return }; prompts.removeAll { $0.id == id }
        if !prompts.contains(where: \.isDefault),
           let f = prompts.first { prompts[0].isDefault = true; settings.defaultPromptId = f.id }
        savePersistedState()
    }

    func resetBuiltInPrompts() {
        prompts = WatchDiaryPromptTemplate.builtInDefaults() + prompts.filter { !$0.isBuiltIn }; settings
            .defaultPromptId = prompts.first?.id ?? "prompt-extract-todos"; savePersistedState()
    }

    func generateNote(
        dayKey: String,
        prompt: WatchDiaryPromptTemplate,
        targetSegments: [WatchDiarySegment],
        scopeLabel: String
    ) async -> WatchDiaryGeneratedNote? {
        let valid = targetSegments.sorted { $0.startedAt < $1.startedAt }
            .filter { !$0.effectiveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { lastError = "所选录音还没有转写好的文字，请先完成转写。"; return nil }
        await LunaSystemModelTiersStore.shared.refreshIfNeeded()
        let combined = valid.map {
            "[\(LunaFormatters.hm.string(from: $0.startedAt))-\(LunaFormatters.hm.string(from: $0.endedAt))] \($0.effectiveTranscript)"
        }.joined(separator: "\n\n")

        switch currentServiceChannel() {
        case let .directRelay(baseURL, effectiveKey):
            return await generateNoteViaDirectRelay(
                baseURL: baseURL,
                effectiveKey: effectiveKey,
                dayKey: dayKey,
                prompt: prompt,
                valid: valid,
                scopeLabel: scopeLabel,
                combined: combined
            )
        case .assistantServiceConnected:
            await sendNoteRequestToAssistantBot(
                dayKey: dayKey,
                prompt: prompt,
                scopeLabel: scopeLabel,
                combined: combined
            )
            return nil
        case .authExpired:
            lastError = "连接口令已失效，请先在设置中重新扫码连接。"
            return nil
        case .disconnected:
            lastError = "尚未连接助理服务，请先在设置中扫码连接。"
            return nil
        }
    }

    private func generateNoteViaDirectRelay(
        baseURL: String,
        effectiveKey: String,
        dayKey: String,
        prompt: WatchDiaryPromptTemplate,
        valid: [WatchDiarySegment],
        scopeLabel: String,
        combined: String
    ) async -> WatchDiaryGeneratedNote? {
        let chosenModel = LunaPersonalAssistantModelResolver.resolveModelId(localFallback: settings.summaryModel)
        guard !chosenModel.isEmpty else {
            lastError = "尚未选定助理模型，请先在「设置 → 系统模型设置」中选定主力模型。"
            return nil
        }
        isGeneratingNote = true
        lastError = nil
        defer { isGeneratingNote = false }
        do {
            let api = AppConfigStore.shared.config.api
            let p = LunaUIConfigStore.shared.current.prompts
            let content = try await LunaDirectLLMClient.complete(
                baseURL: baseURL, apiKey: effectiveKey, format: api.relayAPIFormat, model: chosenModel,
                systemPrompt: p.watchDiarySystemPrompt,
                userPrompt: "提示词要求：\n\(prompt.instruction)\n日期：\(dayKey)\n范围：\(scopeLabel)\n录音文字：\n\(combined)",
                temperature: p.watchDiaryTemperature, maxTokens: p.watchDiaryMaxTokens,
                timeout: TimeInterval(p.watchDiaryTimeoutSeconds)
            )
            let tags = PersonalAssistantBehaviorTag.extract(from: content + "\n" + combined)
            if !tags.isEmpty { LunaHealthManager.shared.mergeBehaviorTags(tags, forDayKey: dayKey) }
            let note = WatchDiaryGeneratedNote(
                id: "note-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())",
                dayKey: dayKey, promptId: prompt.id, promptName: prompt.name, scopeLabel: scopeLabel,
                sourceSegmentIds: valid.map(\.id), content: content, modelUsed: chosenModel, createdAt: Date()
            )
            notes.insert(note, at: 0)
            lastNoteGeneratedAt = note.createdAt
            savePersistedState()
            statusBanner = tags.isEmpty
                ? "已生成「\(prompt.name)」并保存到当天日记"
                : "已生成「\(prompt.name)」并自动记录标签：\(tags.map(\.rawValue).joined(separator: "、"))"
            return note
        } catch {
            lastError = APIClient.friendlyErrorMessage(error, fallback: "保存语音日记失败，请稍后重试。")
            return nil
        }
    }

    private func sendNoteRequestToAssistantBot(
        dayKey: String,
        prompt: WatchDiaryPromptTemplate,
        scopeLabel: String,
        combined: String
    ) async {
        isGeneratingNote = true
        lastError = nil
        defer { isGeneratingNote = false }
        let maus = LunaMausBotStore.shared
        var targetBot = PersonalAssistantStore.shared.resolvedDiaryBot ?? maus.primaryBot
        if targetBot == nil {
            await maus.refreshBots()
            targetBot = PersonalAssistantStore.shared.resolvedDiaryBot ?? maus.primaryBot
        }
        guard let bot = targetBot else {
            lastError = "正在同步助手列表，请稍后重试或检查网络连接。"
            return
        }
        let tags = PersonalAssistantBehaviorTag.extract(from: combined)
        if !tags.isEmpty { LunaHealthManager.shared.mergeBehaviorTags(tags, forDayKey: dayKey) }
        let message = "【语音日记 · \(prompt.name)】\(dayKey)\n请按以下提示词要求帮我整理\(scopeLabel)的录音文字，并给出清晰结论和待办：\n提示词要求（\(prompt.name)）：\n\(prompt.instruction)\n录音文字：\n\(combined)"
        let sent = await maus.sendMessage(to: bot, threadId: nil, text: message)
        statusBanner = sent ? "已按「\(prompt.name)」交给「\(bot.name)」整理，可在「Luna 助理」查看结果。" : nil
        lastError = sent ? nil : (maus.lastError ?? "暂时没发给「\(bot.name)」，请检查网络后再试一次。")
    }

    func deleteNote(id: String) { notes.removeAll { $0.id == id }; savePersistedState() }
    func saveSettings() { savePersistedState() }

    func dailyArchivePayloads() -> [LunaVoiceDailyArchivePayload] {
        Set(segments.map(\.dayKey)).union(notes.map(\.dayKey)).sorted().compactMap { key in
            let s = segments.filter { $0.dayKey == key }, n = notes.filter { $0.dayKey == key }
            guard !s.isEmpty || !n.isEmpty else { return nil }
            return LunaVoiceDailyArchivePayload(
                dayKey: key,
                updatedAt: (s.map(\.updatedAt) + n.map(\.createdAt)).max() ?? Date(),
                segments: s,
                notes: n
            )
        }
    }

    @discardableResult
    func pruneSyncedVoiceOlderThan(cutoffDayKey: String, confirmedDates: Set<String>) -> Int {
        guard !confirmedDates.isEmpty else { return 0 }
        var pruned = 0
        for key in Set(segments.map(\.dayKey)).union(notes.map(\.dayKey))
            where key < cutoffDayKey && confirmedDates.contains(key)
        {
            let daySegs = segments.filter { $0.dayKey == key }
            if daySegs
                .contains(where: { $0.status == .pending || $0.status == .transcribing || $0.id == playingSegmentId })
            {
                continue
            }
            daySegs.forEach { try? FileManager.default.removeItem(at: audioURL(for: $0)) }
            let dir = rootDirectoryURL.appendingPathComponent(key, isDirectory: true)
            if FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.removeItem(at: dir) }
            segments.removeAll { $0.dayKey == key }; notes.removeAll { $0.dayKey == key }; pruned += 1
        }
        if pruned > 0 { savePersistedState(); refreshLocalAudioStorageStats() }
        return pruned
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: stateFileURL), let st = try? LunaJSON.decoder.decode(
            WatchDiaryPersistedState.self,
            from: data
        ) else {
            segments = []; prompts = WatchDiaryPromptTemplate
                .builtInDefaults(); notes = []; settings = WatchDiarySettings(); lastUpdatedAt =
                nil; lastNoteGeneratedAt = nil; refreshLocalAudioStorageStats(); return
        }
        segments = st.segments; prompts = st.prompts.isEmpty ? WatchDiaryPromptTemplate.builtInDefaults() : st
            .prompts; notes = st.notes; settings = st.settings
        lastUpdatedAt = st.lastSyncedAt ?? st.segments.map(\.updatedAt).max()
        lastNoteGeneratedAt = st.lastNoteGeneratedAt ?? st.notes.map(\.createdAt).max()
        refreshLocalAudioStorageStats()
    }

    func savePersistedState() {
        let st = WatchDiaryPersistedState(
            segments: segments,
            prompts: prompts,
            notes: notes,
            settings: settings,
            lastSyncedAt: lastUpdatedAt,
            lastNoteGeneratedAt: lastNoteGeneratedAt
        )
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

        func sendToWatch(_ payload: [String: Any], alwaysTransferUserInfo: Bool = true) {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
            let s = WCSession.default
            if alwaysTransferUserInfo { s.transferUserInfo(payload); if s.isReachable { s.sendMessage(
                payload,
                replyHandler: nil,
                errorHandler: nil
            ) } } else if s.isReachable { s.sendMessage(payload, replyHandler: nil) { _ in s.transferUserInfo(payload) } }
            else { s.transferUserInfo(payload) }
        }
    #endif

    private func registerReceivedWatchSegment(
        segmentId: String,
        dayKey: String,
        fileName: String,
        startedAt: Date,
        endedAt: Date,
        duration: TimeInterval
    ) {
        if segments.contains(where: { $0.id == segmentId }) { sendAckToWatch(segmentId: segmentId); return }
        let now = Date()
        segments.insert(
            WatchDiarySegment(
                id: segmentId,
                dayKey: dayKey,
                fileName: fileName,
                startedAt: startedAt,
                endedAt: endedAt,
                duration: max(
                    1,
                    duration
                ),
                source: .watch,
                status: .pending,
                transcript: "",
                contextTag: LunaContextManager.shared.compactContextTag(),
                createdAt: now,
                updatedAt: now
            ),
            at: 0
        )
        lastReceivedAt = now; lastUpdatedAt =
            now; savePersistedState(); refreshLocalAudioStorageStats(); sendAckToWatch(segmentId: segmentId)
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
        var recent: [LunaWatchAlertRecord] = UserDefaults.standard.data(forKey: Self.recentWatchAlertsKey)
            .flatMap { try? LunaJSON.decoder.decode(
                [LunaWatchAlertRecord].self,
                from: $0
            ) } ?? []
        recent.removeAll { $0.id == record.id }; recent.insert(record, at: 0)
        if recent.count > 20 { recent = Array(recent.prefix(20)) }
        if let d = try? LunaJSON.encoder
            .encode(recent) { UserDefaults.standard.set(d, forKey: Self.recentWatchAlertsKey) }
        #if os(iOS)
            if let d = try? LunaJSON.encoder.encode(record),
               let j = String(data: d, encoding: .utf8) { sendToWatch(["watchNotification": j]) }
            if WCSession.isSupported(), WCSession.default.activationState == .activated,
               let d = try? LunaJSON.encoder.encode(recent), let j = String(
                   data: d,
                   encoding: .utf8
               )
            {
                try? WCSession.default.updateApplicationContext([
                    "recentWatchNotifications": j,
                    "syncedAt": Date().timeIntervalSince1970,
                ])
            }
        #endif
        LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
    }

    fileprivate func handleIncomingWatchPayload(_ payload: [String: Any]) {
        if let dict = payload["watchAction"] as? [String: Any], let action = dict["action"] as? String {
            let nid = (dict["notificationId"] as? String) ?? ""
            Task { @MainActor in
                let msg = await LunaNotificationManager.shared.handleErrorQuickAction(
                    action: action,
                    kind: (dict["kind"] as? String) ?? "automation",
                    targetId: (dict["targetId"] as? String) ?? "",
                    title: (dict["title"] as? String) ?? "手表报错处理",
                    body: (dict["body"] as? String) ?? ""
                )
                #if os(iOS)
                    self.sendToWatch(["watchActionAck": [
                        "notificationId": nid,
                        "action": action,
                        "statusText": msg,
                        "updatedAt": Date().timeIntervalSince1970,
                    ]])
                #endif
                LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
            }
        }
        if let prefs = payload["watchPreferences"] as? [String: Any] {
            applyWatchPreferencesFromWatch(prefs)
        }
        if let d = payload["watchHealthSnapshot"] as? Data { onReceiveWatchHealthPayload?(d) }
        else if let j = payload["watchHealthSnapshot"] as? String,
                let d = j.data(using: .utf8) { onReceiveWatchHealthPayload?(d) }
    }
}

#if os(iOS)
    extension LunaWatchDiaryManager: WCSessionDelegate {
        nonisolated func session(
            _ session: WCSession,
            activationDidCompleteWith activationState: WCSessionActivationState,
            error: Error?
        ) { Task { @MainActor [weak self] in self?.refreshWatchSessionState(session) } }
        nonisolated func sessionDidBecomeInactive(_ session: WCSession) { Task { @MainActor [weak self] in
            self?.isWatchSessionActivated = false
        } }
        nonisolated func sessionDidDeactivate(_ session: WCSession) {
            Task { @MainActor [weak self] in self?.isWatchSessionActivated = false }
            session.activate()
        }

        nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor [weak self] in
            self?.refreshWatchSessionState(session)
        } }
        nonisolated func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor [weak self] in
            self?.refreshWatchSessionState(session)
        } }
        nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
            let meta = file.metadata ?? [:], now = Date(),
                iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            let segId = (meta[
                "segmentId"
            ] as? String) ?? "wd-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(5).lowercased())"
            let startedAt = (meta["startedAt"] as? String).flatMap { try? iso.parse($0) } ?? now
            let endedAt = (meta["endedAt"] as? String).flatMap { try? iso.parse($0) } ?? now
            let duration = (meta["duration"] as? TimeInterval) ?? max(1, endedAt.timeIntervalSince(startedAt))
            let dayKey = (meta["dayKey"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? {
                let c = Calendar.current.dateComponents([.year, .month, .day], from: startedAt)
                return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
            }()
            let fileName = "\(segId).\(file.fileURL.pathExtension.isEmpty ? "m4a" : file.fileURL.pathExtension.lowercased())"
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(
                "WatchDiary",
                isDirectory: true
            ).appendingPathComponent(dayKey, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(fileName); try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.moveItem(at: file.fileURL, to: dest)) == nil,
               (try? FileManager.default.copyItem(
                   at: file.fileURL,
                   to: dest
               )) == nil { return }
            Task { @MainActor [weak self] in
                self?.markWatchTrafficReceived(session: session)
                self?.registerReceivedWatchSegment(
                    segmentId: segId,
                    dayKey: dayKey,
                    fileName: fileName,
                    startedAt: startedAt,
                    endedAt: endedAt,
                    duration: duration
                )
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
