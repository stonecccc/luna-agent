import Foundation
import Observation

/// 全 App 唯一数据同步总管线（零后台定时轮询，Single-Flight 去重 + 回前台 15s 防抖 + 两波次并行）
public enum AppSyncTrigger: String, Sendable {
    case coldStart = "冷启动同步"
    case foreground = "回前台同步"
    case pullToRefresh = "下拉刷新"
    case manualReconnect = "手动重连同步"

    var isForced: Bool { self == .pullToRefresh || self == .manualReconnect }
}

@MainActor
@Observable
public final class AppSyncCoordinator {
    public static let shared = AppSyncCoordinator()

    public private(set) var isSyncing: Bool = false
    public private(set) var currentWaveLabel: String = ""
    public private(set) var lastFullSyncAt: Date? = nil
    public private(set) var lastTrigger: AppSyncTrigger? = nil
    public private(set) var lastWave1DurationMs: Int? = nil
    public private(set) var lastWave1RequestCount: Int = 0

    private var inFlightTask: Task<Void, Never>? = nil
    private var deferredWarmupTask: Task<Void, Never>? = nil
    private var loadedTabs: Set<LunaTab> = []
    private var lastSyncNetworkSignature: String = ""
    private let foregroundCooldownSeconds: TimeInterval = 15

    private init() {}

    /// T2 Tab 懒加载入口：首次切入看板或工作台时按需拉取对应模块数据，避免冷启动抢占首屏连接槽。
    func ensureTabDataLoaded(tab: LunaTab, store: LunaStore?) {
        guard loadedTabs.insert(tab).inserted else { return }
        let caps = ServerCapabilitiesStore.shared
        switch tab {
        case .board:
            Task(priority: .userInitiated) {
                let maus = LunaMausBotStore.shared
                async let mb: Void = maus.isConfigured ? maus.refreshBoard() : ()
                async let tq: Void = maus.isConfigured ? maus.refreshTaskQueue(force: false) : ()
                async let b: Void = caps.supportsGroupBoard ? LunaGroupBoardStore.shared.refreshIfNeeded(force: false) : ()
                async let a: Void = caps.supportsAutomationMonitor ? LunaAutomationMonitorStore.shared.refreshIfNeeded(force: false) : ()
                _ = await (mb, tq, b, a)
            }
        case .results:
            Task(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                async let w: Void = caps.supportsWorkbenchSnapshot ? self.syncWorkbenchSnapshotQuietly(store: store, force: false) : ()
                async let u: Void = caps.supportsTokenUsage ? LunaTokenUsageStore.shared.refreshIfNeeded(force: false) : ()
                async let t: Void = caps.supportsModelTiers ? LunaSystemModelTiersStore.shared.refreshIfNeeded(force: false) : ()
                async let tr: Void = caps.supportsTriggers ? LunaTriggerStore.shared.refreshIfNeeded(force: false) : ()
                async let gb: Void = caps.supportsGroupBoard ? LunaGroupBoardStore.shared.refreshIfNeeded(force: false) : ()
                async let am: Void = caps.supportsAutomationMonitor ? LunaAutomationMonitorStore.shared.refreshIfNeeded(force: false) : ()
                async let probe: Void = LunaICloudMeshCoordinator.shared.probeAllNodesHealth()
                async let inst: Void = LunaMausBotStore.shared.isConfigured ? LunaMausBotStore.shared.refreshInstances() : ()
                _ = await (w, u, t, tr, gb, am, probe, inst)
            }
        case .inbox:
            break
        }
    }

    func syncAll(
        trigger: AppSyncTrigger,
        store: LunaStore? = nil,
        vpnStateChanged: Bool = false
    ) async {
        let router = LunaEndpointRouter.shared
        let currentNetSig = router.currentNetworkSignature
        let networkChangedSinceLastSync = !lastSyncNetworkSignature.isEmpty && lastSyncNetworkSignature != currentNetSig
        let stuckOnLanUnderCellular = router.isCellularStuckOnLocalEndpoint

        if trigger == .foreground,
           !vpnStateChanged,
           !networkChangedSinceLastSync,
           !stuckOnLanUnderCellular,
           let last = lastFullSyncAt,
           Date().timeIntervalSince(last) < foregroundCooldownSeconds {
            let maus = LunaMausBotStore.shared
            maus.ensureGlobalConnection()
            maus.wakeSSEIfReconnectingOrStale()
            if maus.isConfigured, let tid = maus.currentLiveThreadId, !tid.isEmpty {
                maus.scheduleCoalescedMessageRefresh(threadId: tid, bypassETag: false)
            }
            // 中转态每次回前台均静默探活一次直连（不因冷却期跳过，连上即无感切回 IPv6/局域网直连）
            if !router.resolvedActiveEndpointKind.isDirectChannel && router.hasIPv6Candidate {
                Task { @MainActor in
                    await router.evaluateBestEndpointIfNeeded(reason: AppSyncTrigger.foreground.rawValue, force: true)
                }
            }
            return
        }

        if let existing = inFlightTask { await existing.value; return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let wave1Start = Date()
            self.isSyncing = true; self.lastTrigger = trigger
            defer { self.isSyncing = false; self.currentWaveLabel = ""; self.inFlightTask = nil }

            let maus = LunaMausBotStore.shared
            let caps = ServerCapabilitiesStore.shared
            let router = LunaEndpointRouter.shared
            maus.reloadConfigFromPersistence()
            LunaICloudSyncService.shared.syncNow(reason: trigger.rawValue)

            if trigger == .manualReconnect {
                await router.forceRetestDirectConnection()
            } else if trigger == .foreground {
                if vpnStateChanged {
                    // 后台开关 VPN 回前台：先串行完成 "vpn-state-change" 重选路由并强重启同端点半开 SSE，
                    // 再启动 Wave 1 业务同步，彻底消除与连接池复位的竞态
                    await router.evaluateBestEndpointIfNeeded(
                        reason: "vpn-state-change",
                        force: true,
                        bypassThrottle: true
                    )
                } else {
                    // P0-4 回前台「先连后探」零阻塞：若 5G 下仍绑 LAN 则 0ms 秒切中转，否则先连当前兼容通道，后台异步静默择优
                    _ = router.fastSwitchToRelayIfCellularOnLAN()
                    let shouldForceDirectProbe = networkChangedSinceLastSync
                        || stuckOnLanUnderCellular
                        || (!router.resolvedActiveEndpointKind.isDirectChannel && router.hasIPv6Candidate)
                    Task { @MainActor in
                        await router.evaluateBestEndpointIfNeeded(
                            reason: trigger.rawValue,
                            force: shouldForceDirectProbe
                        )
                    }
                }
            }

            // T1：首屏必选核心通道（仅 3-4 路并发：bots + activeThread messages/job + capabilities + 后台 SSE）
            self.currentWaveLabel = "同步核心会话与服务能力…"
            var wave1Reqs = 0
            if trigger == .manualReconnect {
                wave1Reqs = 3
                async let reconnect: Void = maus.reconnectNow()
                async let capRefresh: Void = caps.refreshIfNeeded(force: true)
                _ = await (reconnect, capRefresh)
            } else {
                maus.ensureGlobalConnection()
                maus.wakeSSEIfReconnectingOrStale()
                if maus.isConfigured {
                    async let capRefresh: Void = caps.refreshIfNeeded(force: trigger.isForced)
                    async let bots: Void = maus.refreshBots()
                    if let tid = maus.currentLiveThreadId, !tid.isEmpty {
                        wave1Reqs = 4
                        async let msgs: Void = maus.loadMessages(threadId: tid)
                        async let job: Void = maus.loadJob(threadId: tid)
                        _ = await (capRefresh, bots, msgs, job)
                    } else {
                        wave1Reqs = 2
                        _ = await (capRefresh, bots)
                        if let tid = maus.currentLiveThreadId, !tid.isEmpty {
                            wave1Reqs = 4
                            async let msgs: Void = maus.loadMessages(threadId: tid)
                            async let job: Void = maus.loadJob(threadId: tid)
                            _ = await (msgs, job)
                        }
                    }
                } else {
                    caps.resetToUnconfigured()
                }
            }
            self.lastWave1RequestCount = wave1Reqs
            self.lastWave1DurationMs = max(1, Int(Date().timeIntervalSince(wave1Start) * 1000))
            self.lastFullSyncAt = Date()
            self.lastSyncNetworkSignature = router.currentNetworkSignature
            LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()

            // T2：强制刷新（下拉刷新 / 手动重连）立即并行补齐全部辅助模块；冷启动 / 回前台延后 1.5s 以 .utility 错峰预热
            if trigger.isForced {
                self.currentWaveLabel = caps.isCompanionServer ? "同步工作台、设备与扩展服务…" : "同步本地个人助理…"
                await self.runWave2AuxiliarySync(store: store, forceAux: true)
            } else {
                self.scheduleDeferredWave2Warmup(store: store)
            }
        }
        inFlightTask = task
        await task.value
    }

    private func scheduleDeferredWave2Warmup(store: LunaStore?) {
        deferredWarmupTask?.cancel()
        deferredWarmupTask = Task(priority: .utility) { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, !Task.isCancelled else { return }
            await self.runWave2AuxiliarySync(store: store, forceAux: false)
        }
    }

    private func runWave2AuxiliarySync(store: LunaStore?, forceAux: Bool) async {
        let caps = ServerCapabilitiesStore.shared
        let maus = LunaMausBotStore.shared
        let shouldPullWhiteboard = maus.isConfigured && LunaWhiteboardStore.shared.hasLoadedLocal
        async let instsTask: Void = maus.isConfigured ? maus.refreshInstances() : ()
        async let mausBoardTask: Void = maus.isConfigured ? maus.refreshBoard() : ()
        async let taskQueueTask: Void = maus.isConfigured ? maus.refreshTaskQueue(force: forceAux) : ()
        async let whiteboardTask: Void = shouldPullWhiteboard ? LunaWhiteboardStore.shared.pullFromServerIfPossible() : ()
        async let boardTask: Void = caps.supportsGroupBoard ? LunaGroupBoardStore.shared.refreshIfNeeded(force: forceAux) : ()
        async let autoTask: Void = caps.supportsAutomationMonitor ? LunaAutomationMonitorStore.shared.refreshIfNeeded(force: forceAux) : ()
        async let assistantTask: Void = self.syncPersonalAssistantQuietly(force: forceAux, syncArchive: caps.supportsAssistantArchive)
        async let configTask: Void = self.syncRemoteConfigAndAnnouncements(store: store, force: forceAux, syncRemoteConfig: caps.isCompanionServer)
        async let workbenchTask: Void = caps.supportsWorkbenchSnapshot ? self.syncWorkbenchSnapshotQuietly(store: store, force: forceAux) : ()
        async let usageTask: Void = caps.supportsTokenUsage ? LunaTokenUsageStore.shared.refreshIfNeeded(force: forceAux) : ()
        async let tiersTask: Void = caps.supportsModelTiers ? LunaSystemModelTiersStore.shared.refreshIfNeeded(force: forceAux) : ()
        async let triggersTask: Void = caps.supportsTriggers ? LunaTriggerStore.shared.refreshIfNeeded(force: forceAux) : ()
        _ = await (instsTask, mausBoardTask, taskQueueTask, whiteboardTask, boardTask, autoTask, assistantTask, configTask, workbenchTask, usageTask, tiersTask, triggersTask)
        loadedTabs.formUnion([.inbox, .board, .results])
        LunaNotificationCenterStore.shared.scheduleRebuildFromLiveStores()
    }

    private func syncPersonalAssistantQuietly(force: Bool, syncArchive: Bool) async {
        _ = LunaWatchDiaryManager.shared.cleanupExpiredAudioFilesIfNeeded()
        if force || LunaHealthManager.shared.hasRequestedAuthorization || !LunaHealthManager.shared.isAvailable {
            await LunaHealthManager.shared.refreshAll()
        }
        if LunaContextManager.shared.hasAnyAuthorizedSource || LunaContextManager.shared.usesPhoneAsSingleSource {
            await LunaContextManager.shared.refreshAll()
        }
        PersonalAssistantStore.shared.syncOverviewFromManagers()
        if syncArchive {
            await LunaAssistantArchiveSyncService.shared.syncAndPruneIfNeeded(force: force)
        }
    }

    private func syncRemoteConfigAndAnnouncements(store: LunaStore?, force: Bool, syncRemoteConfig: Bool) async {
        let envCfg = AppConfigStore.shared.config
        if let store, syncRemoteConfig {
            _ = await LunaRemoteConfigSyncService.shared.syncIfNeeded(store: store, force: force || !LunaMausBotStore.shared.isConfigured)
        }
        await LunaAnnouncementCenter.shared.checkForUpdates(api: envCfg.api)
    }

    private func syncWorkbenchSnapshotQuietly(store: LunaStore?, force: Bool) async {
        guard let store, LunaMausBotStore.shared.isConfigured else { return }
        _ = await store.fetchWorkbenchSnapshotFromServer(force: force)
    }
}
