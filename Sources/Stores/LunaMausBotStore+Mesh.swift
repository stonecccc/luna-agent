import Foundation

public extension LunaMausBotStore {
    /// 当前会话绑定的活跃 Mesh 节点 ID（非空时 `reloadConfigFromPersistence()` 必须保留该节点连接，绝不回滚到单机默认配置）。
    var activeMeshNodeId: String? { connection.activeMeshNodeId }

    /// 跨节点安全重载：若已切换到指定 Mesh 节点，则继续加载该节点的优选地址与节点级 Keychain Token；仅单机模式走旧持久化配置。
    func reloadConfigFromPersistenceWithMeshAwareness() {
        let cfg = AppConfigStore.shared.config
        let envAPI = cfg.api
        let stored = defaults.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let legacyURL = LunaAPIConfig.migrateLegacyCloudServerURL(!envAPI.mausBotURL.isEmpty ? envAPI.mausBotURL : stored)
        let legacyToken: String = {
            if !envAPI.mausBotToken.isEmpty {
                if LunaKeychain.loadMausBotToken()?.isEmpty ?? true { LunaKeychain.saveMausBotToken(envAPI.mausBotToken) }
                return envAPI.mausBotToken
            }
            return LunaKeychain.loadMausBotToken()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }()

        let resolved = LunaMeshPersistenceReloadResolver.resolve(
            activeMeshNodeId: connection.activeMeshNodeId,
            activeMeshBaseURL: connection.activeMeshBaseURL,
            enabledNodes: cfg.mesh.enabledNodes,
            loadNodeToken: { nodeId, fallbackToLegacy in
                LunaKeychain.loadNodeToken(nodeId: nodeId, fallbackToLegacy: fallbackToLegacy)
            },
            legacyBaseURL: legacyURL,
            legacyToken: legacyToken
        )

        if !resolved.isMeshOverride {
            connection.activeMeshNodeId = nil
            connection.activeMeshBaseURL = nil
        }
        if !resolved.baseURL.isEmpty && baseURL != resolved.baseURL {
            baseURL = resolved.baseURL
        }
        if !resolved.token.isEmpty && cachedMausBotToken != resolved.token {
            cachedMausBotToken = resolved.token
        }
    }

    /// 多节点对等切换：将当前活跃会话直连到指定节点的优选三套端点与该节点专属 Token（绝不覆写单机默认 Keychain，也不经由主控机转发）。
    func applyMeshNodeConnection(
        nodeId: String,
        baseURL rawURL: String,
        token rawToken: String,
        selectBotId: String? = nil
    ) {
        let cleanURL = APIClient.trimBaseURL(rawURL)
        guard !cleanURL.isEmpty else { return }
        connection.activeMeshNodeId = nodeId
        connection.activeMeshBaseURL = cleanURL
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
            _ = await self?.finishMeshNodeSwitch(
                baseURLChanged: baseURLChanged,
                switchEpoch: switchEpoch,
                selectBotId: selectBotId
            )
        }
    }

    /// 同步等待多节点切换与机器人列表刷新完成（防并发抢跑，供跨设备点击机器人直达对话使用）。
    @discardableResult
    func applyMeshNodeConnectionAndWait(
        nodeId: String,
        baseURL rawURL: String,
        token rawToken: String,
        selectBotId: String? = nil
    ) async -> Bool {
        let cleanURL = APIClient.trimBaseURL(rawURL)
        guard !cleanURL.isEmpty else { return false }
        connection.activeMeshNodeId = nodeId
        connection.activeMeshBaseURL = cleanURL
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
        return await finishMeshNodeSwitch(
            baseURLChanged: baseURLChanged,
            switchEpoch: switchEpoch,
            selectBotId: selectBotId
        )
    }

    private func finishMeshNodeSwitch(
        baseURLChanged: Bool,
        switchEpoch: UInt64,
        selectBotId: String?
    ) async -> Bool {
        if baseURLChanged {
            await APIClient.shared.resetConnectionsForRouteSwitch()
        }
        guard routeEpoch == switchEpoch, isConfigured else { return false }
        startEventStreamIfNeeded(forceRestartIfStale: true)
        await refreshBots()
        guard routeEpoch == switchEpoch else { return false }
        #if os(macOS)
            if let bid = selectBotId, !bid.isEmpty {
                AppRouter.shared.selectedMacBotId = bid
            } else if let firstId = primaryBot?.id ?? bots.first?.id {
                AppRouter.shared.selectedMacBotId = firstId
            }
        #endif
        return isConnected && !isAuthExpiredError
    }
}
