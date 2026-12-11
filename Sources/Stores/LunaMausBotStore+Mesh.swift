import Foundation

extension LunaMausBotStore {
    /// 多节点对等切换：将当前活跃会话直连到指定节点的优选三套端点与该节点专属 Token（绝不覆写单机默认 Keychain，也不经由主控机转发）。
    public func applyMeshNodeConnection(
        nodeId: String,
        baseURL rawURL: String,
        token rawToken: String,
        selectBotId: String? = nil
    ) {
        let cleanURL = APIClient.trimBaseURL(rawURL)
        guard !cleanURL.isEmpty else { return }
        let oldBaseURL = APIClient.trimBaseURL(baseURL)
        let baseURLChanged = oldBaseURL.caseInsensitiveCompare(cleanURL) != .orderedSame

        baseURL = cleanURL
        let trimmedTok = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTok.isEmpty {
            cachedMausBotToken = trimmedTok
            isAuthExpiredError = false
        }
        lastError = nil

        if baseURLChanged {
            routeEpoch &+= 1
            consecutiveFailures = 0
            lastFailureBucketAt = .distantPast
            lastLatencyMs = nil
            isAuthExpiredError = false
            clearServerBusyState()
            cancelAllCoalescedMessageRefreshes()
            stopEventStream()
            bots = []
            resetAllThreadStates()
            queuedTasks = []
            taskQueueSummary = nil
            taskQueueLocks = .empty
            taskQueueUnsupportedBaseURL = nil
        }

        let switchEpoch = routeEpoch
        Task { @MainActor [weak self] in
            if baseURLChanged {
                await APIClient.shared.resetConnectionsForRouteSwitch()
            }
            guard let self, self.routeEpoch == switchEpoch, self.isConfigured else { return }
            self.startEventStreamIfNeeded(forceRestartIfStale: true)
            await self.refreshBots()
            #if os(macOS)
            if let bid = selectBotId, !bid.isEmpty {
                AppRouter.shared.selectedMacBotId = bid
            } else if let firstId = self.primaryBot?.id ?? self.bots.first?.id {
                AppRouter.shared.selectedMacBotId = firstId
            }
            #endif
        }
    }
}
