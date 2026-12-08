import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

// MARK: - 纯逻辑核心（供单测直接提取，零 UIKit/SwiftUI 依赖）


// MARK: - 生产环境 NSUbiquitousKeyValueStore 适配器与 App 级协调服务

private final class SystemUbiquitousKeyValueStoreAdapter: LunaKeyValueStoreProtocol {
    private let store: NSUbiquitousKeyValueStore

    init(store: NSUbiquitousKeyValueStore = .default) {
        self.store = store
    }

    func data(forKey key: String) -> Data? {
        store.data(forKey: key)
    }

    func set(_ data: Data?, forKey key: String) {
        if let data {
            store.set(data, forKey: key)
        } else {
            store.removeObject(forKey: key)
        }
    }

    @discardableResult
    func synchronize() -> Bool {
        store.synchronize()
    }
}

@MainActor
@Observable
public final class LunaICloudSyncService {
    public static let shared = LunaICloudSyncService()

    public private(set) var isSyncEnabled: Bool = true
    public private(set) var isICloudAvailable: Bool = false
    public private(set) var isSyncing: Bool = false
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var lastStatusNote: String = ""
    public private(set) var lastQuotaReport: LunaICloudSyncPayload.QuotaHealthReport? = nil

    @ObservationIgnored private let engine: LunaICloudSyncEngine
    @ObservationIgnored private var didStart = false
    @ObservationIgnored private var isApplyingRemote = false
    @ObservationIgnored private var pushDebounceTask: Task<Void, Never>? = nil
    @ObservationIgnored private var externalChangeObserver: NSObjectProtocol? = nil
    @ObservationIgnored private var identityChangeObserver: NSObjectProtocol? = nil
    @ObservationIgnored private weak var boundLunaStore: LunaStore? = nil

    private init() {
        self.engine = LunaICloudSyncEngine(
            kvStore: SystemUbiquitousKeyValueStoreAdapter(),
            localDefaults: .standard,
            accountAvailableProvider: { FileManager.default.ubiquityIdentityToken != nil }
        )
        self.isSyncEnabled = engine.isEnabled
        self.isICloudAvailable = (FileManager.default.ubiquityIdentityToken != nil)
    }

    /// 供设置页展示的大白话状态副标题（0 技术黑话）
    public var statusSubtitle: String {
        if !isSyncEnabled {
            return "已关闭，外观和偏好仅保存在这台设备"
        }
        if !isICloudAvailable {
            return "未登录 iCloud，已自动保存在本机"
        }
        if isSyncing {
            return "正在同步外观和常用偏好…"
        }
        if let syncedAt = lastSyncedAt {
            let elapsed = Date().timeIntervalSince(syncedAt)
            if elapsed < 60 {
                return "已开启 · 刚刚已同步 · 跨设备自动保留"
            }
            let mins = Int(elapsed / 60)
            if mins < 60 {
                return "已开启 · \(mins) 分钟前已同步"
            }
            return "已开启 · 外观与常用偏好自动跨设备同步"
        }
        return "已开启 · 外观与常用偏好自动跨设备同步"
    }

    /// 供设置页展示的简短状态标签
    public var statusBadgeText: String {
        if !isSyncEnabled { return "仅存本机" }
        if !isICloudAvailable { return "本地模式" }
        if isSyncing { return "同步中" }
        return "已同步"
    }

    var statusTone: LunaTone {
        if !isSyncEnabled { return .neutral }
        if !isICloudAvailable { return .neutral }
        return .success
    }

    func startIfNeeded(store: LunaStore? = nil) {
        if let store { boundLunaStore = store }
        refreshAvailability()
        guard !didStart else { return }
        didStart = true

        externalChangeObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            Task { @MainActor [weak self] in
                self?.handleExternalChange(reason: reason)
            }
        }

        identityChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAvailability()
                if self?.isICloudAvailable == true, self?.isSyncEnabled == true {
                    self?.syncNow(reason: "identity-changed")
                }
            }
        }

        if isSyncEnabled && isICloudAvailable {
            syncNow(reason: "cold-start")
        }
    }

    public func setSyncEnabled(_ enabled: Bool) {
        guard isSyncEnabled != enabled else { return }
        isSyncEnabled = enabled
        engine.isEnabled = enabled
        refreshAvailability()
        if enabled {
            if isICloudAvailable {
                syncNow(reason: "user-enabled")
            } else {
                lastStatusNote = "未登录 iCloud，已继续保存在本机"
            }
        } else {
            pushDebounceTask?.cancel()
            lastStatusNote = "已关闭同步，偏好仅保存在本机"
        }
    }

    public func refreshAvailability() {
        isICloudAvailable = (FileManager.default.ubiquityIdentityToken != nil)
    }

    /// 各本地 Store 发生非敏感偏好改动时调用（自动 400ms 防抖合并推送）
    public func markLocalSectionChanged(_ section: String) {
        guard !isApplyingRemote else { return }
        schedulePushFromLocal(changedSection: section)
    }

    public func syncNow(reason: String = "manual") {
        refreshAvailability()
        guard isSyncEnabled else { return }
        guard isICloudAvailable else {
            // 未登录 iCloud 时静默降级为本地存储，不弹窗、不报错
            engine.saveLocalSnapshot(captureLocalPayload(changedSection: nil))
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        let currentLocal = captureLocalPayload(changedSection: nil)
        let quota = checkQuotaBeforeWrite(payload: currentLocal)
        if quota.isOverLimit {
            engine.saveLocalSnapshot(currentLocal)
            return
        }
        let (mergeResult, didSyncCloud) = engine.pullAndMerge(currentLocal: currentLocal)
        if mergeResult.localChanged {
            applyMergedPayloadToLocalStores(mergeResult.merged, changedSections: mergeResult.changedSections)
        }
        if didSyncCloud {
            lastSyncedAt = Date()
            if !quota.isWarning {
                lastStatusNote = "已完成同步"
            }
            LunaLog.cache.info("iCloud sync finished (\(reason, privacy: .public)), localChanged=\(mergeResult.localChanged, privacy: .public), remoteChanged=\(mergeResult.remoteChanged, privacy: .public)")
        }
    }

    private func schedulePushFromLocal(changedSection: String) {
        guard !isApplyingRemote else { return }
        let payload = captureLocalPayload(changedSection: changedSection)
        engine.saveLocalSnapshot(payload)
        guard isSyncEnabled, isICloudAvailable else { return }

        pushDebounceTask?.cancel()
        pushDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.refreshAvailability()
            guard self.isSyncEnabled, self.isICloudAvailable else { return }
            let latest = self.captureLocalPayload(changedSection: nil)
            let quota = self.checkQuotaBeforeWrite(payload: latest)
            if quota.isOverLimit {
                self.engine.saveLocalSnapshot(latest)
                return
            }
            if self.engine.pushLocalSnapshot(latest) {
                self.lastSyncedAt = Date()
            }
        }
    }

    private func handleExternalChange(reason: Int?) {
        refreshAvailability()
        guard isSyncEnabled, isICloudAvailable else { return }
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            // 配额受限时先评估配额健康度，自动裁剪后静默继续，不打扰用户
            let latest = captureLocalPayload(changedSection: nil)
            let quota = checkQuotaBeforeWrite(payload: latest)
            if quota.isOverLimit {
                engine.saveLocalSnapshot(latest)
                return
            }
            _ = engine.pushLocalSnapshot(latest)
            return
        }
        syncNow(reason: "external-change")
    }

    /// 写入 iCloud KVStore 前检查总配额占用并生成预警状态（1 MB 上限 / 80% 预警）
    @discardableResult
    private func checkQuotaBeforeWrite(payload: LunaICloudSyncPayload) -> LunaICloudSyncPayload.QuotaHealthReport {
        let encodedPayloadBytes = LunaICloudSyncSanitizer.encodeBounded(payload)?.count ?? 0
        var existingOtherBytes = 0
        for (key, value) in NSUbiquitousKeyValueStore.default.dictionaryRepresentation {
            if key == LunaICloudSyncEngine.kvPayloadKey { continue }
            if let data = value as? Data {
                existingOtherBytes += data.count
            } else if let str = value as? String {
                existingOtherBytes += str.utf8.count
            } else if let plist = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) {
                existingOtherBytes += plist.count
            }
        }
        let report = LunaICloudSyncPayload.quotaHealthReport(usedBytes: existingOtherBytes + encodedPayloadBytes)
        lastQuotaReport = report
        if report.isOverLimit {
            lastStatusNote = "iCloud 同步空间已满，已自动改存本机"
            LunaLog.cache.warning("iCloud KVStore quota over limit: \(report.usedBytes, privacy: .public)/\(report.quotaBytes, privacy: .public) bytes")
        } else if report.isWarning {
            lastStatusNote = "iCloud 同步空间接近上限，建议精简偏好设置"
            LunaLog.cache.warning("iCloud KVStore quota warning: \(report.usedBytes, privacy: .public)/\(report.quotaBytes, privacy: .public) bytes")
        }
        return report
    }

    private static var safePlatformTag: String {
        #if os(macOS)
        return "Mac"
        #elseif os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "Apple"
        #endif
    }

    private func readCurrentLocalSnapshot() -> LunaICloudLocalPreferencesSnapshot {
        let officeSnap = boundLunaStore?.exportOfficeOverridesForSync()
        let wsStore = LunaChatWorkspaceModeStore.shared
        let maus = LunaMausBotStore.shared
        return LunaICloudLocalPreferencesSnapshot(
            deviceTag: Self.safePlatformTag,
            primaryBotAvatarSkin: BotAvatarSkinStore.shared.selectedSkin.rawValue,
            botAvatarOverrides: LunaBotAvatarStore.shared.overrides,
            officeNameOverrides: officeSnap?.names,
            officeAppearanceOverrides: officeSnap?.appearances,
            chatWorkspaceOverrides: wsStore.overrides,
            chatWorkspaceEnabledOverrides: wsStore.enabledOverrides,
            contextAutoCompactMode: maus.contextAutoCompactMode.rawValue,
            hiddenBoardThreadIds: Array(maus.hiddenBoardThreadIds).sorted()
        )
    }

    private func captureLocalPayload(changedSection: String?) -> LunaICloudSyncPayload {
        engine.captureLocalPayload(
            from: readCurrentLocalSnapshot(),
            changedSection: changedSection
        )
    }

    private func applyMergedPayloadToLocalStores(_ merged: LunaICloudSyncPayload, changedSections: Set<String>) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        if changedSections.contains("avatarSkin"),
           let raw = merged.primaryBotAvatarSkin,
           let skin = BotAvatarSkin(rawValue: raw) {
            BotAvatarSkinStore.shared.applySyncedSkin(skin)
        }

        if changedSections.contains("botAvatarOverrides") {
            LunaBotAvatarStore.shared.applySyncedOverrides(merged.botAvatarOverrides)
        }

        if changedSections.contains("officeOverrides"), let lunaStore = boundLunaStore {
            lunaStore.applySyncedOfficeOverrides(names: merged.officeNameOverrides, appearances: merged.officeAppearanceOverrides)
        }

        if changedSections.contains("chatWorkspace") {
            LunaChatWorkspaceModeStore.shared.applySyncedPreferences(
                overrides: merged.chatWorkspaceOverrides,
                enabledOverrides: merged.chatWorkspaceEnabledOverrides
            )
        }

        if changedSections.contains("contextAutoCompact"),
           let raw = merged.contextAutoCompactMode,
           let mode = LunaContextAutoCompactMode(rawValue: raw) {
            LunaMausBotStore.shared.applySyncedContextAutoCompactMode(mode)
        }

        if changedSections.contains("hiddenBoardThreads") {
            LunaMausBotStore.shared.applySyncedHiddenBoardThreadIds(Set(merged.hiddenBoardThreadIds))
        }
    }
}
