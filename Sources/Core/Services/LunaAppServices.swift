import Foundation

/// Luna Agent 常用功能唯一归口管理中枢
///
/// 将分散在各模块的 7 类高频基础能力统一收口，业务页面与 Store 统一经此调用，
/// 杜绝多处散落实现与重复胶水代码：
/// 1. 同步调度（AppSyncCoordinator）
/// 2. 配对与通道选路（LunaEndpointRouter + AppConfigStore）
/// 3. 服务端能力探测（ServerCapabilitiesStore）
/// 4. 通知管理（LunaNotificationManager + LunaUnifiedNotificationsStore）
/// 5. 缓存清理（ChatLocalCache + LunaMediaCacheService）
/// 6. 人话报错翻译（LunaErrorCatalog）
/// 7. 剪贴板 / 触觉反馈 / 原生日志（LunaClipboard / LunaHaptics / LunaLog）
@MainActor
final class LunaAppServices {
    static let shared = LunaAppServices()

    let sync = AppSyncCoordinator.shared
    let router = LunaEndpointRouter.shared
    let config = AppConfigStore.shared
    let capabilities = ServerCapabilitiesStore.shared
    let notifications = LunaNotificationManager.shared
    let unifiedNotifications = LunaUnifiedNotificationsStore.shared
    let chatCache = ChatLocalCache.shared
    let mediaCache = LunaMediaCacheService.shared

    private init() {}

    /// 统一触发全量同步（收敛各页面散落的同步入口）
    func syncAll(trigger: AppSyncTrigger, store: LunaStore? = nil) async {
        await sync.syncAll(trigger: trigger, store: store)
    }

    /// 统一触发服务端能力探测（支持防抖静默刷新）
    func refreshCapabilities(force: Bool = false) async {
        await capabilities.refreshIfNeeded(force: force)
    }

    /// 统一清理全部本地内存与可重建磁盘缓存（绝不触碰 Keychain、配对配置与 UserDefaults 键名）
    func clearAllLocalCaches() async {
        let purgedCount = LunaCacheRegistry.shared.purgeAllMemoryCaches()
        await APIClient.shared.clearAllETagCache()
        chatCache.clearAllAsync()
        await mediaCache.clearAllMediaCache()
        LunaHaptics.success()
        LunaLog.cache.info("unified local cache clear completed (memoryCaches=\(purgedCount))")
    }

    /// 统一将底层网络/接口异常转为人话错误模型
    func friendlyError(for error: Error, isMidChat: Bool = false) -> LunaUserFacingError {
        LunaErrorCatalog.map(error: error, isMidChat: isMidChat)
    }

    /// 统一写入剪贴板并附带轻触觉反馈
    func copyToClipboard(_ text: String, successHaptic: Bool = false) {
        LunaClipboard.copy(text)
        if successHaptic {
            LunaHaptics.success()
        } else {
            LunaHaptics.light()
        }
    }

    // MARK: - 统一连接真值快照（将电脑连接与对话线路收口为单一连接概念，100% 兼容老用户 Keychain 与配置）

    struct UnifiedConnectionSnapshot: Equatable {
        let isConnected: Bool
        let isConfigured: Bool
        let primaryURL: String
        let deploymentMode: LunaDeploymentMode
        let effectiveRelayURL: String
        let hasCustomDirectRelay: Bool
        let statusLabel: String
        let summaryText: String
    }

    func unifiedConnectionSnapshot() -> UnifiedConnectionSnapshot {
        let maus = LunaMausBotStore.shared
        let api = config.config.api
        let primaryURL = maus.baseURL.isEmpty ? api.mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines) : maus.baseURL
        let mode = api.deploymentMode
        let effectiveRelay = api.effectiveRelayBaseURL
        let hasRelay = !api.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isConfigured = maus.isConfigured || !primaryURL.isEmpty
        let isConnected = maus.isConnected
        let statusLabel = isConnected ? "已连接" : (isConfigured ? "重连中" : "未连接")
        let summaryText: String
        if isConnected {
            summaryText = "\(router.activeChannelBadgeText) · \(mode.badgeText)"
        } else if isConfigured {
            summaryText = "\(mode.badgeText) · 正在重连"
        } else {
            summaryText = "\(mode.badgeText) · 尚未连接电脑"
        }
        return UnifiedConnectionSnapshot(
            isConnected: isConnected,
            isConfigured: isConfigured,
            primaryURL: primaryURL,
            deploymentMode: mode,
            effectiveRelayURL: effectiveRelay,
            hasCustomDirectRelay: hasRelay,
            statusLabel: statusLabel,
            summaryText: summaryText
        )
    }
}
