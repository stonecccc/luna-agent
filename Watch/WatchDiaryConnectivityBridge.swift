import Foundation
import WatchConnectivity

// MARK: - 手表端 WatchConnectivity 队列传输与双向偏好同步

extension WatchDiaryRecorder {
    private var queueIndexURL: URL {
        queueDirectoryURL.appendingPathComponent(queueFileName)
    }

    func activateWatchConnectivity() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func flushPendingQueue() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        isPhoneReachable = session.isReachable

        var validQueue: [WatchPendingSegment] = []
        for seg in pendingQueue {
            let fileURL = queueDirectoryURL.appendingPathComponent(seg.fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            validQueue.append(seg)
            if inFlightTransfers[seg.segmentId] != nil { continue }
            let metadata: [String: Any] = [
                "segmentId": seg.segmentId,
                "startedAt": isoFormatter.string(from: seg.startedAt),
                "endedAt": isoFormatter.string(from: seg.endedAt),
                "duration": seg.duration,
                "dayKey": seg.dayKey,
                "mode": seg.mode,
            ]
            inFlightTransfers[seg.segmentId] = session.transferFile(fileURL, metadata: metadata)
        }
        if validQueue.count != pendingQueue.count {
            pendingQueue = validQueue
            savePendingQueue()
            syncWidgetState()
        }
    }

    func loadPendingQueue() {
        guard let data = try? Data(contentsOf: queueIndexURL),
              let items = try? JSONDecoder().decode([WatchPendingSegment].self, from: data)
        else {
            pendingQueue = []
            return
        }
        pendingQueue = items.filter {
            FileManager.default.fileExists(atPath: queueDirectoryURL.appendingPathComponent($0.fileName).path)
        }
    }

    func savePendingQueue() {
        if let data = try? JSONEncoder().encode(pendingQueue) {
            try? data.write(to: queueIndexURL, options: .atomic)
        }
    }

    func markSegmentAcknowledged(_ segmentId: String) {
        inFlightTransfers.removeValue(forKey: segmentId)
        guard let idx = pendingQueue.firstIndex(where: { $0.segmentId == segmentId }) else { return }
        let removed = pendingQueue.remove(at: idx)
        try? FileManager.default.removeItem(at: queueDirectoryURL.appendingPathComponent(removed.fileName))
        savePendingQueue()
        syncWidgetState()
    }

    func pushPreferencesToPhoneIfPossible() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let mood = WatchMoodManager.shared
        let payload: [String: Any] = [
            "watchPreferences": [
                "autoRefineImportant": autoRefineImportantEnabled,
                "displayAsMood": mood.displayAsMood,
                "checkIntervalMinutes": mood.checkInterval.rawValue,
                "updatedAt": Date().timeIntervalSince1970,
            ],
        ]
        WCSession.default.transferUserInfo(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func sendHealthSnapshotToPhone(data: Data) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let payload: [String: Any] = ["watchHealthSnapshot": data]
        WCSession.default.transferUserInfo(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func applyIncomingPayload(_ payload: [String: Any]) {
        if let ackId = payload["ackSegmentId"] as? String {
            markSegmentAcknowledged(ackId)
        }
        if let prefs = payload["watchPreferences"] as? [String: Any] {
            applyRemotePreferences(prefs)
        }
        if let notifJson = payload["watchNotification"] as? String {
            WatchNotificationStore.shared.handleIncomingSingleNotification(jsonString: notifJson)
        }
        if let recentJson = payload["recentWatchNotifications"] as? String {
            WatchNotificationStore.shared.handleSyncedNotificationList(jsonString: recentJson)
        }
        if let ackDict = payload["watchActionAck"] as? [String: Any] {
            WatchNotificationStore.shared.handleActionAck(ackDict)
        }
        if let readIds = payload["watchReadAck"] as? [String] {
            WatchNotificationStore.shared.handleReadAck(readIds)
        }
    }

    private func applyRemotePreferences(_ prefs: [String: Any]) {
        if let refine = prefs["autoRefineImportant"] as? Bool, refine != autoRefineImportantEnabled {
            autoRefineImportantEnabled = refine
        }
        WatchMoodManager.shared.applyRemotePreferences(
            displayAsMood: prefs["displayAsMood"] as? Bool,
            checkIntervalMinutes: prefs["checkIntervalMinutes"] as? Int
        )
    }
}

extension WatchDiaryRecorder: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            isPhoneReachable = reachable
            if !context.isEmpty {
                applyIncomingPayload(context)
            }
            if activationState == .activated {
                flushPendingQueue()
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            isPhoneReachable = reachable
            if reachable {
                flushPendingQueue()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let segId = fileTransfer.file.metadata?["segmentId"] as? String
        let succeeded = (error == nil)
        Task { @MainActor [weak self] in
            guard let self, let segId else { return }
            inFlightTransfers.removeValue(forKey: segId)
            if succeeded {
                markSegmentAcknowledged(segId)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.applyIncomingPayload(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor [weak self] in
            self?.applyIncomingPayload(userInfo)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in
            self?.applyIncomingPayload(applicationContext)
        }
    }
}
