import AVFoundation
import Foundation
import Observation
import WatchConnectivity
/// 手表端待回传分段元数据（持久化在本地，断连或重启后自动补传）
struct WatchPendingSegment: Codable, Identifiable, Equatable {
    let segmentId: String
    let fileName: String
    let startedAt: Date
    let endedAt: Date
    let duration: TimeInterval
    let dayKey: String
    /// "sleep" = 睡眠模式分段；旧队列无此字段按日常处理
    var mode: String? = nil
    var id: String { segmentId }
}
enum WatchRecordingPhase: Equatable {
    case idle
    case recording
    case waitingTransfer
    case permissionDenied
    case error(String)
    var label: String {
        switch self {
        case .idle: return "已停止"
        case .recording: return "录音中"
        case .waitingTransfer: return "等待回传"
        case .permissionDenied: return "需要麦克风权限"
        case .error(let msg): return msg
        }
    }
}
/// Apple Watch 单一核心职责：全天候分段循环录音 + 自动后台回传 iPhone + 中断恢复 + 传完清理
@MainActor
@Observable
final class WatchDiaryRecorder: NSObject {
    static let shared = WatchDiaryRecorder()
    /// 单段自动切分时长（默认 5 分钟 = 300 秒，避免巨型单文件导致传输失败或全量丢失）
    let segmentDurationSeconds: TimeInterval = 300
    private(set) var isAllDayActive: Bool = false
    private(set) var phase: WatchRecordingPhase = .idle
    private(set) var currentSegmentElapsed: TimeInterval = 0
    private(set) var todaySegmentCount: Int = 0
    private(set) var pendingTransferCount: Int = 0
    private(set) var isPhoneReachable: Bool = false
    private(set) var lastNotice: String = ""
    private var currentSegmentMode: String = "daily"
    private var recorder: AVAudioRecorder?
    private var currentSegmentId: String?
    private var currentFileURL: URL?
    private var currentStartedAt: Date?
    private var tickTimer: Timer?
    private var pendingQueue: [WatchPendingSegment] = []
    private var inFlightSegmentIds: Set<String> = []
    private var isRotatingSegment: Bool = false
    private let defaults = UserDefaults.standard
    private let todayDayKeyDefaultsKey = "luna.watch.diary.todayDayKey"
    private let todayCountDefaultsKey = "luna.watch.diary.todayCount"
    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private var queueDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("WatchPendingQueue", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    private var queueManifestURL: URL {
        queueDirectoryURL.appendingPathComponent("queue.json")
    }
    override init() {
        super.init()
        loadTodayCount()
        loadPendingQueue()
        registerAudioSessionNotifications()
        activateWatchConnectivity()
        refreshPhase()
    }
    // MARK: - Public Controls
    func toggleAllDayRecording() {
        if isAllDayActive {
            stopAllDayRecording()
        } else {
            Task { await startAllDayRecording() }
        }
    }
    func startAllDayRecording() async {
        let granted = await requestMicrophonePermission()
        guard granted else {
            isAllDayActive = false
            phase = .permissionDenied
            lastNotice = "请在手表设置里允许麦克风权限"
            return
        }
        do {
            try configureAudioSession()
            isAllDayActive = true
            lastNotice = "已开启全天候分段录音"
            try beginNewSegment()
            startTickTimer()
            refreshPhase()
        } catch {
            isAllDayActive = false
            phase = .error("启动录音失败")
            lastNotice = "麦克风启动失败，请重试"
        }
    }
    func stopAllDayRecording() {
        isAllDayActive = false
        stopTickTimer()
        finalizeCurrentSegment(enqueueTransfer: true)
        deactivateAudioSessionIfIdle()
        lastNotice = pendingQueue.isEmpty ? "已停止录音" : "已停止，正在回传手机"
        refreshPhase()
    }
    /// 手动立刻封存当前段并继续录下一段，方便随时把刚说完的话传回手机
    func splitAndTransferNow() {
        guard isAllDayActive else {
            retryPendingTransfers()
            return
        }
        rotateToNextSegment()
    }
    func retryPendingTransfers() {
        activateWatchConnectivity()
        flushPendingQueue()
        if pendingQueue.isEmpty {
            lastNotice = "已全部回传手机"
        } else {
            lastNotice = "已重新排队回传 \(pendingQueue.count) 段"
        }
        refreshPhase()
    }
    // MARK: - Audio Session & Recording
    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }
    }
    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio)
        try session.setActive(true)
    }
    private func deactivateAudioSessionIfIdle() {
        guard !isAllDayActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    private func beginNewSegment() throws {
        let now = Date()
        let dayKey = dayFormatter.string(from: now)
        let segmentId = "wd-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(6).lowercased())"
        let fileName = "\(segmentId).m4a"
        let fileURL = queueDirectoryURL.appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        let audioRecorder = try AVAudioRecorder(url: fileURL, settings: settings)
        audioRecorder.delegate = self
        audioRecorder.isMeteringEnabled = false
        guard audioRecorder.prepareToRecord(), audioRecorder.record() else {
            throw NSError(domain: "WatchDiaryRecorder", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法开始录音"])
        }
        recorder = audioRecorder
        currentSegmentId = segmentId
        currentFileURL = fileURL
        currentStartedAt = now
        currentSegmentMode = "daily"
        currentSegmentElapsed = 0
        syncTodayRollover(for: dayKey)
    }
    private func finalizeCurrentSegment(enqueueTransfer: Bool) {
        guard let activeRecorder = recorder else { return }
        let segmentId = currentSegmentId
        let fileURL = currentFileURL
        let startedAt = currentStartedAt ?? Date()
        let endedAt = Date()
        activeRecorder.stop()
        recorder = nil
        currentSegmentId = nil
        currentFileURL = nil
        currentStartedAt = nil
        currentSegmentElapsed = 0
        guard enqueueTransfer, let segmentId, let fileURL else { return }
        let duration = max(1, endedAt.timeIntervalSince(startedAt))
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
        guard fileSize > 1024 else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let dayKey = dayFormatter.string(from: startedAt)
        let pending = WatchPendingSegment(segmentId: segmentId, fileName: fileURL.lastPathComponent, startedAt: startedAt, endedAt: endedAt, duration: duration, dayKey: dayKey, mode: currentSegmentMode)
        incrementTodayCount(for: dayKey)
        pendingQueue.append(pending)
        savePendingQueue()
        flushPendingQueue()
    }
    private func rotateToNextSegment() {
        guard isAllDayActive, !isRotatingSegment else { return }
        isRotatingSegment = true
        defer { isRotatingSegment = false }
        finalizeCurrentSegment(enqueueTransfer: true)
        do {
            try configureAudioSession()
            try beginNewSegment()
            lastNotice = "已切段并自动回传手机"
            refreshPhase()
        } catch {
            isAllDayActive = false
            stopTickTimer()
            phase = .error("续录失败")
            lastNotice = "切段续录失败，请点按钮重试"
        }
    }
    // MARK: - Timer
    private func startTickTimer() {
        stopTickTimer()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }
    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }
    private func handleTick() {
        guard isAllDayActive, let startedAt = currentStartedAt else { return }
        let elapsed = Date().timeIntervalSince(startedAt)
        currentSegmentElapsed = elapsed
        if elapsed >= segmentDurationSeconds {
            rotateToNextSegment()
        }
    }
    // MARK: - Interruption & Reset Recovery
    private func registerAudioSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            let rawType = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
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
                self?.handleMediaServicesReset()
            }
        }
    }
    private func handleAudioInterruption(rawType: UInt?, rawOptions: UInt) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            if isAllDayActive {
                finalizeCurrentSegment(enqueueTransfer: true)
                lastNotice = "录音被打断，结束后自动恢复"
                refreshPhase()
            }
        case .ended:
            guard isAllDayActive else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if options.contains(.shouldResume) || recorder == nil {
                do {
                    try configureAudioSession()
                    try beginNewSegment()
                    startTickTimer()
                    lastNotice = "已自动恢复录音"
                    refreshPhase()
                } catch {
                    lastNotice = "中断恢复失败，请点按钮继续"
                    phase = .error("恢复失败")
                }
            }
        @unknown default:
            break
        }
    }
    private func handleMediaServicesReset() {
        guard isAllDayActive else { return }
        finalizeCurrentSegment(enqueueTransfer: true)
        do {
            try configureAudioSession()
            try beginNewSegment()
            startTickTimer()
            lastNotice = "音频服务重置后已自动续录"
            refreshPhase()
        } catch {
            isAllDayActive = false
            stopTickTimer()
            phase = .error("音频重置失败")
        }
    }
    // MARK: - WatchConnectivity Transfer & Cleanup
    private func activateWatchConnectivity() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        } else {
            isPhoneReachable = session.isReachable
            flushPendingQueue()
        }
    }
    private func flushPendingQueue() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        // 与系统仍在排队的传输任务对齐，避免重复提交同一段
        let activeIds: Set<String> = Set(
            session.outstandingFileTransfers.compactMap { $0.file.metadata?["segmentId"] as? String }
        )
        inFlightSegmentIds = activeIds
        var cleanedQueue: [WatchPendingSegment] = []
        for item in pendingQueue {
            let fileURL = queueDirectoryURL.appendingPathComponent(item.fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            cleanedQueue.append(item)
            if !inFlightSegmentIds.contains(item.segmentId) {
                let metadata: [String: Any] = [
                    "segmentId": item.segmentId,
                    "fileName": item.fileName,
                    "startedAt": isoFormatter.string(from: item.startedAt),
                    "endedAt": isoFormatter.string(from: item.endedAt),
                    "duration": item.duration,
                    "dayKey": item.dayKey,
                    "source": "watch",
                    "mode": item.mode ?? "daily"
                ]
                session.transferFile(fileURL, metadata: metadata)
                inFlightSegmentIds.insert(item.segmentId)
            }
        }
        if cleanedQueue != pendingQueue {
            pendingQueue = cleanedQueue
            savePendingQueue()
        } else {
            pendingTransferCount = pendingQueue.count
        }
        refreshPhase()
    }
    private func markSegmentTransferred(segmentId: String) {
        inFlightSegmentIds.remove(segmentId)
        if let idx = pendingQueue.firstIndex(where: { $0.segmentId == segmentId }) {
            let item = pendingQueue.remove(at: idx)
            let fileURL = queueDirectoryURL.appendingPathComponent(item.fileName)
            try? FileManager.default.removeItem(at: fileURL)
            savePendingQueue()
            if pendingQueue.isEmpty {
                lastNotice = "录音已传回手机并清理手表缓存"
            }
        }
        refreshPhase()
    }
    // MARK: - Persistence & Counters
    private func loadPendingQueue() {
        guard let data = try? Data(contentsOf: queueManifestURL),
              let decoded = try? JSONDecoder().decode([WatchPendingSegment].self, from: data) else {
            pendingQueue = []
            pendingTransferCount = 0
            return
        }
        pendingQueue = decoded.filter {
            FileManager.default.fileExists(atPath: queueDirectoryURL.appendingPathComponent($0.fileName).path)
        }
        pendingTransferCount = pendingQueue.count
    }
    private func savePendingQueue() {
        pendingTransferCount = pendingQueue.count
        if let data = try? JSONEncoder().encode(pendingQueue) {
            try? data.write(to: queueManifestURL, options: .atomic)
        }
    }
    private func loadTodayCount() {
        let today = dayFormatter.string(from: Date())
        let savedDay = defaults.string(forKey: todayDayKeyDefaultsKey)
        if savedDay == today {
            todaySegmentCount = defaults.integer(forKey: todayCountDefaultsKey)
        } else {
            defaults.set(today, forKey: todayDayKeyDefaultsKey)
            defaults.set(0, forKey: todayCountDefaultsKey)
            todaySegmentCount = 0
        }
    }
    private func syncTodayRollover(for dayKey: String) {
        if defaults.string(forKey: todayDayKeyDefaultsKey) != dayKey {
            defaults.set(dayKey, forKey: todayDayKeyDefaultsKey)
            defaults.set(0, forKey: todayCountDefaultsKey)
            todaySegmentCount = 0
        }
    }
    private func incrementTodayCount(for dayKey: String) {
        syncTodayRollover(for: dayKey)
        todaySegmentCount += 1
        defaults.set(todaySegmentCount, forKey: todayCountDefaultsKey)
    }
    private func refreshPhase() {
        if isAllDayActive {
            phase = .recording
        } else if !pendingQueue.isEmpty {
            phase = .waitingTransfer
        } else if case .permissionDenied = phase {
            // 保持权限提示
        } else {
            phase = .idle
        }
    }
}
// MARK: - AVAudioRecorderDelegate
extension WatchDiaryRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.isAllDayActive else { return }
            self.rotateToNextSegment()
        }
    }
}
// MARK: - WCSessionDelegate
extension WatchDiaryRecorder: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPhoneReachable = session.isReachable
            if activationState == .activated {
                self.flushPendingQueue()
                if let listJSON = context["recentWatchNotifications"] as? String {
                    WatchNotificationStore.shared.handleSyncedNotificationList(jsonString: listJSON)
                }
            }
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPhoneReachable = session.isReachable
            if session.isReachable {
                self.flushPendingQueue()
            }
        }
    }
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let segmentId = fileTransfer.file.metadata?["segmentId"] as? String
        Task { @MainActor [weak self] in
            guard let self, let segmentId else { return }
            if error == nil {
                self.markSegmentTransferred(segmentId: segmentId)
            } else {
                self.inFlightSegmentIds.remove(segmentId)
                self.lastNotice = "等待手机靠近后自动续传"
                self.refreshPhase()
            }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.dispatchIncomingPhonePayload(message)
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            self?.dispatchIncomingPhonePayload(userInfo)
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.dispatchIncomingPhonePayload(applicationContext)
        }
    }
    @MainActor
    private func dispatchIncomingPhonePayload(_ payload: [String: Any]) {
        if let ackId = payload["ackSegmentId"] as? String {
            markSegmentTransferred(segmentId: ackId)
        }
        if let singleJSON = payload["watchNotification"] as? String {
            WatchNotificationStore.shared.handleIncomingSingleNotification(jsonString: singleJSON)
        }
        if let listJSON = payload["recentWatchNotifications"] as? String {
            WatchNotificationStore.shared.handleSyncedNotificationList(jsonString: listJSON)
        }
        if let ack = payload["watchActionAck"] as? [String: Any] {
            WatchNotificationStore.shared.handleActionAck(ack)
        }
        if let readIds = payload["watchReadAck"] as? [String] {
            WatchNotificationStore.shared.handleReadAck(readIds)
        }
    }
}
