@preconcurrency import AVFoundation
import Foundation
import LunaWatchCore
import Observation
import WatchConnectivity
import WatchKit

// MARK: - 手表待传录音段模型与状态

struct WatchPendingSegment: Codable, Identifiable, Equatable {
    let segmentId: String
    let fileName: String
    let startedAt: Date
    let endedAt: Date
    let duration: TimeInterval
    let dayKey: String
    let mode: String
    var id: String { segmentId }
}

enum WatchRecorderPhase: Equatable {
    case idle
    case recording
    case savedOnline
    case savedOffline
    case interrupted(savedDuration: TimeInterval)
    case storageNearLimit
    case permissionDenied
}

// MARK: - 手表稳录总管（AVAudioEngine 单流无缝切盘 + WKExtendedRuntimeSession 保活）

@MainActor
@Observable
final class WatchDiaryRecorder: NSObject {
    static let shared = WatchDiaryRecorder()

    var phase: WatchRecorderPhase = .idle
    var isAllDayActive = false
    var currentSegmentElapsed: TimeInterval = 0
    var meterLevel: Double = 0.08
    var isSilenceSkipping = false
    var isPhoneReachable = false
    var todayRecordedCount = 0
    var pendingQueue: [WatchPendingSegment] = []
    var lastSavedBanner: String?
    var autoRefineImportantEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(autoRefineImportantEnabled, forKey: Self.autoRefineKey)
            pushPreferencesToPhoneIfPossible()
        }
    }

    @ObservationIgnored var inFlightTransfers: [String: WCSessionFileTransfer] = [:]
    @ObservationIgnored private var streamEngine: WatchAudioStreamEngine?
    @ObservationIgnored private var extendedSession: WKExtendedRuntimeSession?
    @ObservationIgnored private var waitingForegroundResume = false
    @ObservationIgnored private var lastInterruptedElapsed: TimeInterval = 0
    @ObservationIgnored private var bannerResetTask: Task<Void, Never>?

    let queueFileName = "pending_segments.json"
    private static let todayCountKey = "luna.watch.todayRecordedCount"
    private static let todayDayKeyKey = "luna.watch.todayDayKey"
    private static let autoRefineKey = "luna.watch.autoRefineImportant.v1"

    let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var queueDirectoryURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("WatchPendingQueue", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var isSegmentProtected: Bool {
        currentSegmentElapsed >= 60
    }

    override private init() {
        super.init()
        if UserDefaults.standard.object(forKey: Self.autoRefineKey) != nil {
            autoRefineImportantEnabled = UserDefaults.standard.bool(forKey: Self.autoRefineKey)
        }
        loadTodayCounter()
        loadPendingQueue()
        setupStreamEngine()
        activateWatchConnectivity()
        registerAudioSessionNotifications()
        evaluateStorageHealth()
        syncWidgetState()
    }

    // MARK: - 录音控制

    func toggleAllDayRecording() {
        if isAllDayActive {
            stopAllDayRecording()
        } else {
            Task { await startAllDayRecording() }
        }
    }

    func startAllDayRecording() async {
        guard !isAllDayActive else { return }
        if checkStorageBlockedBeforeStart() {
            phase = .storageNearLimit
            WKInterfaceDevice.current().play(.failure)
            return
        }
        let granted = await requestMicrophonePermission()
        guard granted else {
            phase = .permissionDenied
            WKInterfaceDevice.current().play(.failure)
            return
        }
        do {
            try configureAudioSession()
            startExtendedSessionIfNeeded()
            try streamEngine?.startStreaming(resetSessionClock: true)
            isAllDayActive = true
            waitingForegroundResume = false
            currentSegmentElapsed = 0
            isSilenceSkipping = false
            lastSavedBanner = nil
            phase = .recording
            WKInterfaceDevice.current().play(.start)
            syncWidgetState()
        } catch {
            stopExtendedSession()
            deactivateAudioSessionIfIdle()
            phase = .interrupted(savedDuration: lastInterruptedElapsed)
            WKInterfaceDevice.current().play(.failure)
        }
    }

    func stopAllDayRecording() {
        guard isAllDayActive else { return }
        isAllDayActive = false
        waitingForegroundResume = false
        let sealed = streamEngine?.stopStreaming(sealCurrentChunk: true)
        stopExtendedSession()
        deactivateAudioSessionIfIdle()
        currentSegmentElapsed = 0
        meterLevel = 0.08
        isSilenceSkipping = false

        if let sealed {
            enqueueSealedChunk(sealed)
        }
        WKInterfaceDevice.current().play(.success)
        presentSavedConfirmation()
        syncWidgetState()
    }

    func cancelCurrentRecording() {
        guard isAllDayActive else { return }
        isAllDayActive = false
        waitingForegroundResume = false
        _ = streamEngine?.stopStreaming(sealCurrentChunk: false)
        stopExtendedSession()
        deactivateAudioSessionIfIdle()
        currentSegmentElapsed = 0
        meterLevel = 0.08
        isSilenceSkipping = false
        phase = .idle
        WKInterfaceDevice.current().play(.click)
        syncWidgetState()
    }

    func resumeAfterInterruption() {
        Task { await startAllDayRecording() }
    }

    func keepInterruptedRecordingAndReturnIdle() {
        waitingForegroundResume = false
        lastInterruptedElapsed = 0
        phase = .idle
        flushPendingQueue()
    }

    func dismissTransientBanner() {
        bannerResetTask?.cancel()
        if !isAllDayActive {
            phase = .idle
        }
    }

    func handleSceneBecameActive() {
        flushPendingQueue()
        evaluateStorageHealth()
        if waitingForegroundResume, !isAllDayActive {
            waitingForegroundResume = false
            Task { await startAllDayRecording() }
        }
    }

    func cleanDeliveredAudioFiles() {
        let fm = FileManager.default
        let pendingNames = Set(pendingQueue.map(\.fileName))
        let files = (try? fm.contentsOfDirectory(at: queueDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        for file in files
            where file.pathExtension.lowercased() == "m4a" && !pendingNames.contains(file.lastPathComponent)
        {
            try? fm.removeItem(at: file)
        }
        if !isAllDayActive {
            phase = .idle
        }
        WKInterfaceDevice.current().play(.success)
    }

    // MARK: - 音频引擎与后台会话保活

    private func setupStreamEngine() {
        let engine = WatchAudioStreamEngine(storageDirectory: queueDirectoryURL)
        engine.onSegmentSealed = { [weak self] chunk in
            Task { @MainActor [weak self] in
                self?.enqueueSealedChunk(chunk)
            }
        }
        engine.onProgressUpdated = { [weak self] level, elapsed, silenceSkip in
            Task { @MainActor [weak self] in
                guard let self, isAllDayActive else { return }
                meterLevel = level
                currentSegmentElapsed = elapsed
                isSilenceSkipping = silenceSkip
            }
        }
        engine.onUnexpectedStop = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleUnexpectedEngineStop()
            }
        }
        streamEngine = engine
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.mixWithOthers])
        try session.setActive(true)
    }

    private func deactivateAudioSessionIfIdle() {
        guard !isAllDayActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startExtendedSessionIfNeeded() {
        if let existing = extendedSession, existing.state == .running || existing.state == .scheduled {
            return
        }
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        extendedSession = session
    }

    private func stopExtendedSession() {
        if let session = extendedSession, session.state == .running || session.state == .scheduled {
            session.invalidate()
        }
        extendedSession = nil
    }

    private func enqueueSealedChunk(_ chunk: SealedWatchAudioChunk) {
        guard chunk.hasVoiceContent else {
            try? FileManager.default.removeItem(at: chunk.fileURL)
            return
        }
        let dayKey = dayFormatter.string(from: chunk.startedAt)
        let pending = WatchPendingSegment(
            segmentId: chunk.segmentId,
            fileName: chunk.fileURL.lastPathComponent,
            startedAt: chunk.startedAt,
            endedAt: chunk.endedAt,
            duration: chunk.duration,
            dayKey: dayKey,
            mode: "daily"
        )
        incrementTodayCount(for: dayKey)
        pendingQueue.append(pending)
        savePendingQueue()
        flushPendingQueue()
        evaluateStorageHealth()
        syncWidgetState()
    }

    private func presentSavedConfirmation() {
        bannerResetTask?.cancel()
        if isPhoneReachable {
            phase = .savedOnline
            bannerResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1400))
                guard let self, !Task.isCancelled, case .savedOnline = self.phase else { return }
                phase = .idle
            }
        } else {
            phase = .savedOffline
        }
    }

    private func handleUnexpectedEngineStop() {
        guard isAllDayActive else { return }
        lastInterruptedElapsed = max(lastInterruptedElapsed, currentSegmentElapsed)
        isAllDayActive = false
        waitingForegroundResume = true
        stopExtendedSession()
        deactivateAudioSessionIfIdle()
        phase = .interrupted(savedDuration: lastInterruptedElapsed)
        syncWidgetState()
    }

    // MARK: - 音频中断平滑兜底

    private func registerAudioSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(rawType: rawType, rawOptions: rawOptions)
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleUnexpectedEngineStop()
            }
        }
    }

    private func handleAudioInterruption(rawType: UInt?, rawOptions: UInt) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            guard isAllDayActive else { return }
            lastInterruptedElapsed = currentSegmentElapsed
            isAllDayActive = false
            waitingForegroundResume = true
            if let sealed = streamEngine?.stopStreaming(sealCurrentChunk: true) {
                enqueueSealedChunk(sealed)
            }
            phase = .interrupted(savedDuration: lastInterruptedElapsed)
            syncWidgetState()
        case .ended:
            guard waitingForegroundResume else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if options.contains(.shouldResume) {
                Task { await attemptSilentResume() }
            }
        @unknown default:
            break
        }
    }

    private func attemptSilentResume() async {
        do {
            try configureAudioSession()
            startExtendedSessionIfNeeded()
            try streamEngine?.startStreaming(resetSessionClock: false)
            isAllDayActive = true
            waitingForegroundResume = false
            phase = .recording
            syncWidgetState()
        } catch {
            // 仍在后台无法拉起麦克风时保持柔和待续状态，抬腕回前台自动恢复
            phase = .interrupted(savedDuration: lastInterruptedElapsed)
        }
    }

    // MARK: - 存储守护与计数

    private func evaluateStorageHealth() {
        let infos = collectStorageFileInfos()
        let result = WatchRecordingStorageGuard.evaluate(files: infos)
        for segId in result.evictableDeliveredIds {
            try? FileManager.default.removeItem(at: queueDirectoryURL.appendingPathComponent("\(segId).m4a"))
        }
    }

    private func checkStorageBlockedBeforeStart() -> Bool {
        evaluateStorageHealth()
        return WatchRecordingStorageGuard.evaluate(files: collectStorageFileInfos()).isNearLimit
    }

    private func collectStorageFileInfos() -> [WatchQueuedFileInfo] {
        let fm = FileManager.default
        let pendingIds = Set(pendingQueue.map(\.segmentId))
        let urls = (try? fm.contentsOfDirectory(
            at: queueDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey]
        )) ?? []
        return urls.compactMap { url in
            guard url.pathExtension.lowercased() == "m4a" else { return nil }
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            let segId = url.deletingPathExtension().lastPathComponent
            return WatchQueuedFileInfo(
                segmentId: segId,
                byteSize: Int64(max(0, vals?.fileSize ?? 0)),
                createdAt: vals?.creationDate ?? Date(),
                isDelivered: !pendingIds.contains(segId)
            )
        }
    }

    func syncWidgetState() {
        WatchMoodSharedStore.updateRecordingState(isRecording: isAllDayActive, pendingCount: pendingQueue.count)
    }

    private func loadTodayCounter() {
        let today = dayFormatter.string(from: Date())
        if UserDefaults.standard.string(forKey: Self.todayDayKeyKey) == today {
            todayRecordedCount = UserDefaults.standard.integer(forKey: Self.todayCountKey)
        } else {
            todayRecordedCount = 0
            UserDefaults.standard.set(today, forKey: Self.todayDayKeyKey)
            UserDefaults.standard.set(0, forKey: Self.todayCountKey)
        }
    }

    private func incrementTodayCount(for dayKey: String) {
        if UserDefaults.standard.string(forKey: Self.todayDayKeyKey) != dayKey {
            todayRecordedCount = 0
            UserDefaults.standard.set(dayKey, forKey: Self.todayDayKeyKey)
        }
        todayRecordedCount += 1
        UserDefaults.standard.set(todayRecordedCount, forKey: Self.todayCountKey)
    }
}

// MARK: - WKExtendedRuntimeSessionDelegate

extension WatchDiaryRecorder: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor [weak self] in
            guard let self, isAllDayActive else { return }
            streamEngine?.forceRotateNow()
            WKInterfaceDevice.current().play(.notification)
        }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            extendedSession = nil
            if isAllDayActive, reason == .expired {
                streamEngine?.forceRotateNow()
            }
        }
    }
}
