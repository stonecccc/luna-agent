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

    private var inFlightTask: Task<Void, Never>? = nil
    private let foregroundCooldownSeconds: TimeInterval = 15

    private init() {}

    func syncAll(trigger: AppSyncTrigger, store: LunaStore? = nil) async {
        if trigger == .foreground, let last = lastFullSyncAt, Date().timeIntervalSince(last) < foregroundCooldownSeconds {
            let maus = LunaMausBotStore.shared
            let caps = ServerCapabilitiesStore.shared
            maus.ensureGlobalConnection()
            if maus.isConfigured, let tid = maus.currentLiveThreadId, !tid.isEmpty { Task { await maus.loadMessages(threadId: tid) } }
            if caps.supportsGroupBoard, LunaGroupBoardStore.shared.isConfigured, LunaGroupBoardStore.shared.lastUpdatedAt == nil {
                Task { await LunaGroupBoardStore.shared.refreshIfNeeded() }
            }
            if caps.supportsAutomationMonitor, LunaGroupBoardStore.shared.isConfigured, LunaAutomationMonitorStore.shared.lastUpdatedAt == nil {
                Task { await LunaAutomationMonitorStore.shared.refreshIfNeeded() }
            }
            if caps.supportsTriggers, LunaTriggerStore.shared.isConfigured, LunaTriggerStore.shared.lastUpdatedAt == nil {
                Task { await LunaTriggerStore.shared.refreshIfNeeded() }
            }
            return
        }

        if let existing = inFlightTask { await existing.value; return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isSyncing = true; self.lastTrigger = trigger
            defer { self.isSyncing = false; self.currentWaveLabel = ""; self.inFlightTask = nil }

            let maus = LunaMausBotStore.shared
            let caps = ServerCapabilitiesStore.shared
            maus.reloadConfigFromPersistence()
            if trigger == .foreground || trigger == .manualReconnect {
                await LunaEndpointRouter.shared.evaluateBestEndpointIfNeeded(reason: trigger.rawValue, force: trigger == .manualReconnect)
            }
            self.currentWaveLabel = "同步核心会话与服务能力…"
            if trigger == .manualReconnect {
                async let reconnect: Void = maus.reconnectNow()
                async let capRefresh: Void = caps.refreshIfNeeded(force: true)
                _ = await (reconnect, capRefresh)
            } else {
                maus.ensureGlobalConnection()
                if maus.isConfigured {
                    async let capRefresh: Void = caps.refreshIfNeeded(force: trigger.isForced)
                    async let bots: Void = maus.refreshBots()
                    async let insts: Void = maus.refreshInstances()
                    if let tid = maus.currentLiveThreadId, !tid.isEmpty {
                        async let msgs: Void = maus.loadMessages(threadId: tid)
                        async let job: Void = maus.loadJob(threadId: tid)
                        _ = await (capRefresh, bots, insts, msgs, job)
                    } else {
                        _ = await (capRefresh, bots, insts)
                    }
                } else {
                    caps.resetToUnconfigured()
                }
            }

            self.currentWaveLabel = caps.isCompanionServer ? "同步工作台、设备与扩展服务…" : "同步本地个人助理…"
            let forceAux = trigger.isForced
            async let boardTask: Void = caps.supportsGroupBoard ? LunaGroupBoardStore.shared.refreshIfNeeded(force: forceAux) : ()
            async let autoTask: Void = caps.supportsAutomationMonitor ? LunaAutomationMonitorStore.shared.refreshIfNeeded(force: forceAux) : ()
            async let assistantTask: Void = self.syncPersonalAssistantQuietly(force: forceAux, syncArchive: caps.supportsAssistantArchive)
            async let configTask: Void = self.syncRemoteConfigAndAnnouncements(store: store, force: forceAux, syncRemoteConfig: caps.isCompanionServer)
            async let workbenchTask: Void = caps.supportsWorkbenchSnapshot ? self.syncWorkbenchSnapshotQuietly(store: store, force: forceAux) : ()
            async let usageTask: Void = caps.supportsTokenUsage ? LunaTokenUsageStore.shared.refreshIfNeeded(force: forceAux) : ()
            async let tiersTask: Void = caps.supportsModelTiers ? LunaSystemModelTiersStore.shared.refreshIfNeeded(force: forceAux) : ()
            async let triggersTask: Void = caps.supportsTriggers ? LunaTriggerStore.shared.refreshIfNeeded(force: forceAux) : ()
            _ = await (boardTask, autoTask, assistantTask, configTask, workbenchTask, usageTask, tiersTask, triggersTask)
            self.lastFullSyncAt = Date()
        }
        inFlightTask = task
        await task.value
    }

    private func syncPersonalAssistantQuietly(force: Bool, syncArchive: Bool) async {
        _ = LunaWatchDiaryManager.shared.cleanupExpiredAudioFilesIfNeeded()
        if force || LunaHealthManager.shared.hasRequestedAuthorization { await LunaHealthManager.shared.refreshAll() }
        if LunaContextManager.shared.hasAnyAuthorizedSource { await LunaContextManager.shared.refreshAll() }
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
