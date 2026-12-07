import Foundation
import Observation

// MARK: - 统一通知管理数据模型（兼容 100% 可选解码与老版本无缝兜底）

public struct LunaNotificationSceneItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var label: String
    public var description: String
    public var enabled: Bool

    public init(id: String, label: String, description: String, enabled: Bool) {
        self.id = id
        self.label = label
        self.description = description
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, description, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        label = (try? c.decode(String.self, forKey: .label)) ?? id
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
    }

    public static let defaultAppPushScenes: [LunaNotificationSceneItem] = [
        LunaNotificationSceneItem(id: "system_alerts", label: "系统故障告警", description: "后台服务异常、任务报错或异常熔断提醒", enabled: true),
        LunaNotificationSceneItem(id: "morning_card", label: "晨间一张卡", description: "每日早间待办、日程与昨夜汇总简报", enabled: true),
        LunaNotificationSceneItem(id: "daily_patrol", label: "日常巡检摘要", description: "定时巡检、自动规则执行结果与同步状态", enabled: true),
        LunaNotificationSceneItem(id: "todo_minutes", label: "待办与纪要提醒", description: "会议录音纪要整理完成、待办到期与跟进提醒", enabled: true)
    ]

    public static let defaultFeishuScenes: [LunaNotificationSceneItem] = [
        LunaNotificationSceneItem(id: "system_alerts", label: "系统故障告警", description: "后台服务异常、健康巡检红项与主动故障提醒", enabled: true),
        LunaNotificationSceneItem(id: "morning_card", label: "晨间一张卡", description: "早间一张卡、早晚报与夜间缓冲早间汇总", enabled: true),
        LunaNotificationSceneItem(id: "daily_patrol", label: "日常巡检摘要", description: "日常巡检、自动化结果与定时任务摘要", enabled: true),
        LunaNotificationSceneItem(id: "todo_minutes", label: "待办与纪要提醒", description: "录音纪要整理完成、待办提醒与跟进草稿", enabled: true)
    ]
}

public struct LunaQuietHoursConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var start: String
    public var end: String
    public var bypassCritical: Bool
    public var bypassLevels: [String]
    public var activeNow: Bool

    public init(
        enabled: Bool = true,
        start: String = "23:00",
        end: String = "07:30",
        bypassCritical: Bool = true,
        bypassLevels: [String] = ["critical"],
        activeNow: Bool = false
    ) {
        self.enabled = enabled
        self.start = start
        self.end = end
        self.bypassCritical = bypassCritical
        self.bypassLevels = bypassLevels
        self.activeNow = activeNow
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, start, end, bypassCritical, bypassLevels, activeNow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        start = Self.normalizedHHMM((try? c.decode(String.self, forKey: .start)) ?? "23:00", fallback: "23:00")
        end = Self.normalizedHHMM((try? c.decode(String.self, forKey: .end)) ?? "07:30", fallback: "07:30")
        bypassCritical = (try? c.decode(Bool.self, forKey: .bypassCritical)) ?? true
        bypassLevels = (try? c.decode([String].self, forKey: .bypassLevels)) ?? ["critical"]
        activeNow = (try? c.decode(Bool.self, forKey: .activeNow)) ?? false
    }

    public static func normalizedHHMM(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), (0...23).contains(h),
              let m = Int(parts[1]), (0...59).contains(m) else {
            return fallback
        }
        return String(format: "%02d:%02d", h, m)
    }

    public func isActive(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let startMins = Self.minutesSinceMidnight(start) ?? (23 * 60)
        let endMins = Self.minutesSinceMidnight(end) ?? (7 * 60 + 30)
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMins == endMins { return false }
        if startMins < endMins {
            return nowMins >= startMins && nowMins < endMins
        } else {
            return nowMins >= startMins || nowMins < endMins
        }
    }

    public static func minutesSinceMidnight(_ hhmm: String) -> Int? {
        let parts = hhmm.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), (0...23).contains(h),
              let m = Int(parts[1]), (0...59).contains(m) else {
            return nil
        }
        return h * 60 + m
    }

    public static func date(fromHHMM hhmm: String, fallbackHour: Int, fallbackMinute: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        let parts = hhmm.split(separator: ":")
        if parts.count == 2, let h = Int(parts[0]), (0...23).contains(h), let m = Int(parts[1]), (0...59).contains(m) {
            comps.hour = h
            comps.minute = m
        } else {
            comps.hour = fallbackHour
            comps.minute = fallbackMinute
        }
        return cal.date(from: comps) ?? Date()
    }

    public static func hhmm(from date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}

public struct LunaNotificationChannelConfig: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var description: String
    public var enabled: Bool
    public var respectQuietHours: Bool
    public var configured: Bool
    public var targetSummary: String
    public var canTest: Bool
    public var scenes: [LunaNotificationSceneItem]

    public init(
        id: String,
        label: String,
        description: String,
        enabled: Bool = true,
        respectQuietHours: Bool = true,
        configured: Bool = true,
        targetSummary: String = "",
        canTest: Bool = true,
        scenes: [LunaNotificationSceneItem]
    ) {
        self.id = id
        self.label = label
        self.description = description
        self.enabled = enabled
        self.respectQuietHours = respectQuietHours
        self.configured = configured
        self.targetSummary = targetSummary
        self.canTest = canTest
        self.scenes = scenes
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, description, enabled, respectQuietHours, configured, targetSummary, canTest, scenes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        respectQuietHours = (try? c.decode(Bool.self, forKey: .respectQuietHours)) ?? true
        configured = (try? c.decode(Bool.self, forKey: .configured)) ?? true
        targetSummary = (try? c.decode(String.self, forKey: .targetSummary)) ?? ""
        canTest = (try? c.decode(Bool.self, forKey: .canTest)) ?? true
        scenes = (try? c.decode([LunaNotificationSceneItem].self, forKey: .scenes)) ?? []
    }

    public func sceneEnabled(_ sceneId: String) -> Bool {
        scenes.first(where: { $0.id == sceneId })?.enabled ?? true
    }

    public mutating func setSceneEnabled(_ sceneId: String, enabled: Bool) {
        if let idx = scenes.firstIndex(where: { $0.id == sceneId }) {
            scenes[idx].enabled = enabled
        }
    }
}

public struct LunaNotificationLevelOption: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var label: String
    public var description: String

    public init(id: String, label: String, description: String) {
        self.id = id
        self.label = label
        self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, description
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "info"
        label = (try? c.decode(String.self, forKey: .label)) ?? id
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
    }

    public static let defaults: [LunaNotificationLevelOption] = [
        LunaNotificationLevelOption(id: "info", label: "全部提醒", description: "包含日常动态、进度与异常"),
        LunaNotificationLevelOption(id: "warn", label: "仅警告及以上", description: "过滤普通动态，仅提醒警告、报错与紧急故障"),
        LunaNotificationLevelOption(id: "error", label: "仅报错与紧急", description: "仅提醒任务失败与严重异常"),
        LunaNotificationLevelOption(id: "critical", label: "仅紧急故障", description: "仅提醒核心服务异常等紧急故障")
    ]
}

public struct LunaNotificationRoutingConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minLevel: String
    public var availableLevels: [LunaNotificationLevelOption]

    public init(
        enabled: Bool = true,
        minLevel: String = "info",
        availableLevels: [LunaNotificationLevelOption] = LunaNotificationLevelOption.defaults
    ) {
        self.enabled = enabled
        self.minLevel = minLevel
        self.availableLevels = availableLevels
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, minLevel, availableLevels
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        let rawLevel = (try? c.decode(String.self, forKey: .minLevel))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "info"
        minLevel = rawLevel.isEmpty ? "info" : rawLevel
        let decodedLevels = (try? c.decode([LunaNotificationLevelOption].self, forKey: .availableLevels)) ?? []
        availableLevels = decodedLevels.isEmpty ? LunaNotificationLevelOption.defaults : decodedLevels
    }

    public var currentLevelOption: LunaNotificationLevelOption {
        availableLevels.first(where: { $0.id == minLevel }) ?? LunaNotificationLevelOption.defaults.first(where: { $0.id == minLevel }) ?? LunaNotificationLevelOption.defaults[0]
    }
}

public struct LunaNotificationChannelsConfig: Codable, Equatable, Sendable {
    public var appPush: LunaNotificationChannelConfig
    public var feishu: LunaNotificationChannelConfig
    public var board: LunaNotificationChannelConfig

    public static var fallback: LunaNotificationChannelsConfig {
        LunaNotificationChannelsConfig(
            appPush: LunaNotificationChannelConfig(
                id: "app_push",
                label: "手机推送",
                description: "本机顶部提醒与后台推送通知",
                enabled: true,
                respectQuietHours: true,
                configured: true,
                targetSummary: "本机推送",
                canTest: true,
                scenes: LunaNotificationSceneItem.defaultAppPushScenes
            ),
            feishu: LunaNotificationChannelConfig(
                id: "feishu",
                label: "飞书通知",
                description: "通过飞书机器人发送私信提醒",
                enabled: true,
                respectQuietHours: true,
                configured: false,
                targetSummary: "飞书私信",
                canTest: true,
                scenes: LunaNotificationSceneItem.defaultFeishuScenes
            ),
            board: LunaNotificationChannelConfig(
                id: "board",
                label: "看板事件流",
                description: "静默记录到集团公告板与面板，不打扰手机",
                enabled: true,
                respectQuietHours: false,
                configured: true,
                targetSummary: "集团看板",
                canTest: false,
                scenes: LunaNotificationSceneItem.defaultAppPushScenes
            )
        )
    }

    private enum CodingKeys: String, CodingKey {
        case appPush, feishu, board
    }

    public init(
        appPush: LunaNotificationChannelConfig,
        feishu: LunaNotificationChannelConfig,
        board: LunaNotificationChannelConfig = LunaNotificationChannelsConfig.fallback.board
    ) {
        self.appPush = appPush
        self.feishu = feishu
        self.board = board
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fb = Self.fallback
        var decodedApp = (try? c.decode(LunaNotificationChannelConfig.self, forKey: .appPush)) ?? fb.appPush
        var decodedFeishu = (try? c.decode(LunaNotificationChannelConfig.self, forKey: .feishu)) ?? fb.feishu
        var decodedBoard = (try? c.decode(LunaNotificationChannelConfig.self, forKey: .board)) ?? fb.board
        if decodedApp.scenes.isEmpty { decodedApp.scenes = LunaNotificationSceneItem.defaultAppPushScenes }
        if decodedFeishu.scenes.isEmpty { decodedFeishu.scenes = LunaNotificationSceneItem.defaultFeishuScenes }
        if decodedBoard.scenes.isEmpty { decodedBoard.scenes = LunaNotificationSceneItem.defaultAppPushScenes }
        if decodedApp.label.isEmpty { decodedApp.label = fb.appPush.label }
        if decodedFeishu.label.isEmpty { decodedFeishu.label = fb.feishu.label }
        if decodedBoard.label.isEmpty { decodedBoard.label = fb.board.label }
        appPush = decodedApp
        feishu = decodedFeishu
        board = decodedBoard
    }
}

public struct LunaNotificationRuntimeInfo: Codable, Equatable, Sendable {
    public var quietQueueCount: Int
    public var quietHoursActive: Bool
    public var checkedAt: String

    public init(quietQueueCount: Int = 0, quietHoursActive: Bool = false, checkedAt: String = "") {
        self.quietQueueCount = quietQueueCount
        self.quietHoursActive = quietHoursActive
        self.checkedAt = checkedAt
    }

    private enum CodingKeys: String, CodingKey {
        case quietQueueCount, quietHoursActive, checkedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quietQueueCount = (try? c.decode(Int.self, forKey: .quietQueueCount)) ?? 0
        quietHoursActive = (try? c.decode(Bool.self, forKey: .quietHoursActive)) ?? false
        checkedAt = (try? c.decode(String.self, forKey: .checkedAt)) ?? ""
    }
}

public struct LunaUnifiedNotificationsSnapshot: Codable, Equatable, Sendable {
    public var revision: String
    public var updatedAt: String
    public var timezone: String
    public var routing: LunaNotificationRoutingConfig
    public var quietHours: LunaQuietHoursConfig
    public var channels: LunaNotificationChannelsConfig
    public var runtime: LunaNotificationRuntimeInfo

    private enum CodingKeys: String, CodingKey {
        case revision, updatedAt, timezone, routing, quietHours, channels, runtime
    }

    public init(
        revision: String,
        updatedAt: String,
        timezone: String,
        routing: LunaNotificationRoutingConfig = LunaNotificationRoutingConfig(),
        quietHours: LunaQuietHoursConfig,
        channels: LunaNotificationChannelsConfig,
        runtime: LunaNotificationRuntimeInfo
    ) {
        self.revision = revision
        self.updatedAt = updatedAt
        self.timezone = timezone
        self.routing = routing
        self.quietHours = quietHours
        self.channels = channels
        self.runtime = runtime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = (try? c.decode(String.self, forKey: .revision)) ?? ""
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        timezone = (try? c.decode(String.self, forKey: .timezone)) ?? TimeZone.current.identifier
        routing = (try? c.decode(LunaNotificationRoutingConfig.self, forKey: .routing)) ?? LunaNotificationRoutingConfig()
        quietHours = (try? c.decode(LunaQuietHoursConfig.self, forKey: .quietHours)) ?? LunaQuietHoursConfig()
        channels = (try? c.decode(LunaNotificationChannelsConfig.self, forKey: .channels)) ?? .fallback
        runtime = (try? c.decode(LunaNotificationRuntimeInfo.self, forKey: .runtime)) ?? LunaNotificationRuntimeInfo()
    }

    public static var fallback: LunaUnifiedNotificationsSnapshot {
        LunaUnifiedNotificationsSnapshot(
            revision: "",
            updatedAt: "",
            timezone: TimeZone.current.identifier,
            routing: LunaNotificationRoutingConfig(),
            quietHours: LunaQuietHoursConfig(),
            channels: .fallback,
            runtime: LunaNotificationRuntimeInfo()
        )
    }
}

private struct LunaUnifiedNotificationsResponseDTO: Decodable, Sendable {
    let ok: Bool?
    let revision: String?
    let updatedAt: String?
    let timezone: String?
    let routing: LunaNotificationRoutingConfig?
    let quietHours: LunaQuietHoursConfig?
    let channels: LunaNotificationChannelsConfig?
    let runtime: LunaNotificationRuntimeInfo?
    let code: String?
    let error: String?
    let message: String?
}

private struct LunaNotificationTestResponseDTO: Decodable, Sendable {
    let ok: Bool?
    let channel: String?
    let delivered: Bool?
    let dryRun: Bool?
    let action: String?
    let clientAction: String?
    let feishuEnabled: Bool?
    let quietHoursActive: Bool?
    let sentAt: String?
    let previewText: String?
    let message: String?
    let note: String?
    let code: String?
    let error: String?
}

// MARK: - 统一通知管理 Store

@MainActor
@Observable
public final class LunaUnifiedNotificationsStore {
    public static let shared = LunaUnifiedNotificationsStore()

    private static let cacheDefaultsKey = "luna.unified.notifications.cache.v1"

    public var config: LunaUnifiedNotificationsSnapshot = .fallback
    public var isLoading: Bool = false
    public var isSaving: Bool = false
    public var isTestingFeishu: Bool = false
    public var isTestingAppPush: Bool = false
    public var serverAvailable: Bool = true
    public var lastError: String? = nil
    public var statusMessage: String? = nil
    public var statusIsError: Bool = false
    public var lastLoadedAt: Date? = nil

    private var statusDismissTask: Task<Void, Never>? = nil
    private var retryAction: (() async -> Void)? = nil

    private init() {
        if let raw = UserDefaults.standard.data(forKey: Self.cacheDefaultsKey),
           let cached = try? LunaJSON.decoder.decode(LunaUnifiedNotificationsSnapshot.self, from: raw) {
            config = cached
        }
    }

    public var resolvedBaseURL: String {
        [LunaMausBotStore.shared.baseURL, AppConfigStore.shared.mausBotURL, AppConfigStore.shared.announcementURL]
            .map(APIClient.trimBaseURL)
            .first { !$0.isEmpty } ?? ""
    }

    public var resolvedToken: String {
        [LunaMausBotStore.shared.resolvedToken, AppConfigStore.shared.mausBotToken]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }

    public var isConfigured: Bool { !resolvedBaseURL.isEmpty }

    public var hasRetryAction: Bool { retryAction != nil }

    /// 供「设置」与「自动规则」入口展示的一行大白话摘要
    public var settingsSummaryText: String {
        guard config.routing.enabled else { return "全局通知总开关已暂停" }
        let appOn = config.channels.appPush.enabled
        let feishuOn = config.channels.feishu.enabled && (isConfigured ? serverAvailable : false)
        let channelPart: String
        if appOn && feishuOn {
            channelPart = "手机与飞书已开"
        } else if appOn {
            channelPart = "仅手机推送已开"
        } else if feishuOn {
            channelPart = "仅飞书通知已开"
        } else {
            channelPart = "全部通知已暂停"
        }
        if config.quietHours.enabled {
            return "\(channelPart) · 免打扰 \(config.quietHours.start)–\(config.quietHours.end)"
        }
        return "\(channelPart) · \(config.routing.currentLevelOption.label)"
    }

    /// 统一场景矩阵（按顺序合并 App 推送与飞书通知的场景清单）
    public var unifiedScenes: [LunaNotificationSceneItem] {
        let base = config.channels.feishu.scenes.isEmpty ? config.channels.appPush.scenes : config.channels.feishu.scenes
        return base.isEmpty ? LunaNotificationSceneItem.defaultFeishuScenes : base
    }

    /// 供本机 LunaNotificationManager 调用：判断是否应投递本机提醒
    public func shouldDeliverLocalNotification(isCritical: Bool) -> Bool {
        guard config.routing.enabled else { return false }
        guard config.channels.appPush.enabled else { return false }
        if !isCritical && (config.routing.minLevel == "error" || config.routing.minLevel == "critical") {
            return false
        }
        if config.channels.appPush.respectQuietHours && config.quietHours.isActive() {
            if isCritical && config.quietHours.bypassCritical {
                return true
            }
            return false
        }
        return true
    }

    private func saveCache() {
        if let data = try? LunaJSON.encoder.encode(config) {
            UserDefaults.standard.set(data, forKey: Self.cacheDefaultsKey)
        }
    }

    private func showStatus(_ message: String, isError: Bool = false, autoDismiss: Bool = true) {
        statusDismissTask?.cancel()
        statusMessage = message
        statusIsError = isError
        if autoDismiss && !isError {
            statusDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4.0))
                if !Task.isCancelled {
                    self?.statusMessage = nil
                }
            }
        }
    }

    public func clearBanner() {
        statusDismissTask?.cancel()
        statusMessage = nil
        statusIsError = false
        lastError = nil
        retryAction = nil
    }

    public func performRetry() async {
        guard let action = retryAction else {
            await refresh(silent: false)
            return
        }
        retryAction = nil
        await action()
    }

    public func refreshIfNeeded(force: Bool = false) async {
        guard isConfigured else { return }
        if !force, let last = lastLoadedAt, Date().timeIntervalSince(last) < 20, !config.revision.isEmpty {
            return
        }
        await refresh(silent: !force)
    }

    public func refresh(silent: Bool = false) async {
        guard isConfigured else {
            if !silent {
                lastError = "还没连上电脑端，连好后就能统一管理飞书和手机通知。"
            }
            return
        }
        guard !isLoading else { return }
        isLoading = true
        if !silent { lastError = nil }
        defer { isLoading = false }
        do {
            let data = try await APIClient.shared.getData(
                baseURL: resolvedBaseURL,
                token: resolvedToken,
                path: "/api/notifications/config",
                timeout: 18,
                coalesce: true
            )
            let dto = try LunaJSON.decoder.decode(LunaUnifiedNotificationsResponseDTO.self, from: data)
            if dto.ok == false {
                let msg = Self.pickFriendlyMessage(dto.error, dto.message, fallback: "暂时读不到通知设置，请稍后重试。")
                lastError = msg
                return
            }
            apply(dto)
            serverAvailable = true
            lastLoadedAt = Date()
            lastError = nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            if case let APIClient.ClientError.httpStatus(code, _) = error, code == 404 {
                serverAvailable = false
                if !silent {
                    lastError = "电脑端暂未开启统一通知接口，更新电脑端后即可联动管理飞书通知。"
                }
                return
            }
            if !silent {
                lastError = APIClient.friendlyErrorMessage(error, fallback: "没能读取通知设置，请检查网络后点重试。")
            }
        }
    }

    public func setRouting(enabled: Bool, minLevel: String) async {
        let cleanLevel = minLevel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "info" : minLevel
        let levelTitle = config.routing.availableLevels.first(where: { $0.id == cleanLevel })?.label ?? "全部提醒"
        await patchConfig(
            payload: ["routing": ["enabled": enabled, "minLevel": cleanLevel]],
            optimisticUpdate: {
                self.config.routing.enabled = enabled
                self.config.routing.minLevel = cleanLevel
            },
            successMessage: enabled ? "通知总控已更新（\(levelTitle)）。" : "已暂停全部通知提醒。"
        )
    }

    public func setChannelEnabled(channelKey: String, enabled: Bool) async {
        let label: String
        switch channelKey {
        case "feishu": label = "飞书通知"
        case "board": label = "看板事件流"
        default: label = "手机推送通知"
        }
        await patchConfig(
            payload: ["channels": [channelKey: ["enabled": enabled]]],
            optimisticUpdate: {
                if channelKey == "feishu" {
                    self.config.channels.feishu.enabled = enabled
                } else if channelKey == "board" {
                    self.config.channels.board.enabled = enabled
                } else {
                    self.config.channels.appPush.enabled = enabled
                }
            },
            successMessage: enabled ? "已开启\(label)。" : "已暂停\(label)。"
        )
    }

    public func setQuietHours(enabled: Bool, start: String, end: String, bypassCritical: Bool) async {
        let cleanStart = LunaQuietHoursConfig.normalizedHHMM(start, fallback: "23:00")
        let cleanEnd = LunaQuietHoursConfig.normalizedHHMM(end, fallback: "07:30")
        let payload: [String: Any] = [
            "quietHours": [
                "enabled": enabled,
                "start": cleanStart,
                "end": cleanEnd,
                "bypassCritical": bypassCritical
            ]
        ]
        await patchConfig(
            payload: payload,
            optimisticUpdate: {
                self.config.quietHours.enabled = enabled
                self.config.quietHours.start = cleanStart
                self.config.quietHours.end = cleanEnd
                self.config.quietHours.bypassCritical = bypassCritical
            },
            successMessage: enabled ? "免打扰时段已更新（\(cleanStart)–\(cleanEnd)）。" : "已关闭夜间免打扰。"
        )
    }

    public func setSceneEnabled(channelKey: String, sceneId: String, enabled: Bool) async {
        let sceneTitle = unifiedScenes.first(where: { $0.id == sceneId })?.label ?? "该场景"
        let channelTitle = channelKey == "feishu" ? "飞书" : "手机"
        let payload: [String: Any] = [
            "channels": [
                channelKey: [
                    "scenes": [sceneId: enabled]
                ]
            ]
        ]
        await patchConfig(
            payload: payload,
            optimisticUpdate: {
                if channelKey == "feishu" {
                    self.config.channels.feishu.setSceneEnabled(sceneId, enabled: enabled)
                } else {
                    self.config.channels.appPush.setSceneEnabled(sceneId, enabled: enabled)
                }
            },
            successMessage: enabled ? "「\(sceneTitle)」已开启\(channelTitle)提醒。" : "「\(sceneTitle)」已关闭\(channelTitle)提醒。"
        )
    }

    private func patchConfig(
        payload: [String: Any],
        optimisticUpdate: @escaping () -> Void,
        successMessage: String
    ) async {
        let previous = config
        optimisticUpdate()
        saveCache()

        guard isConfigured else {
            showStatus("已先保存在本机，连上电脑端后会自动同步。", isError: false)
            return
        }

        isSaving = true
        lastError = nil
        retryAction = nil
        defer { isSaving = false }

        do {
            let (data, http) = try await sendConfigPatch(payload: payload, revision: config.revision)
            if http.statusCode == 409 {
                // 并发冲突：静默刷新最新 revision 后自动重试一次，不打扰用户
                await refresh(silent: true)
                let (retryData, retryHttp) = try await sendConfigPatch(payload: payload, revision: config.revision)
                try handlePatchResponse(data: retryData, http: retryHttp, previous: previous, payload: payload, optimisticUpdate: optimisticUpdate, successMessage: successMessage)
                return
            }
            try handlePatchResponse(data: data, http: http, previous: previous, payload: payload, optimisticUpdate: optimisticUpdate, successMessage: successMessage)
        } catch {
            config = previous
            saveCache()
            let msg = APIClient.friendlyErrorMessage(error, fallback: "没能保存通知设置，请检查网络后点重试。")
            lastError = msg
            showStatus(msg, isError: true, autoDismiss: false)
            retryAction = { [weak self] in
                await self?.patchConfig(payload: payload, optimisticUpdate: optimisticUpdate, successMessage: successMessage)
            }
        }
    }

    private func sendConfigPatch(payload: [String: Any], revision: String) async throws -> (Data, HTTPURLResponse) {
        var extraHeaders: [String: String] = [:]
        if !revision.isEmpty {
            extraHeaders["If-Match"] = "\"\(revision)\""
        }
        return try await APIClient.shared.send(
            baseURL: resolvedBaseURL,
            token: resolvedToken,
            path: "/api/notifications/config",
            method: "PUT",
            jsonBody: payload,
            extraHeaders: extraHeaders,
            timeout: 20
        )
    }

    private func handlePatchResponse(
        data: Data,
        http: HTTPURLResponse,
        previous: LunaUnifiedNotificationsSnapshot,
        payload: [String: Any],
        optimisticUpdate: @escaping () -> Void,
        successMessage: String
    ) throws {
        guard (200...299).contains(http.statusCode) else {
            config = previous
            saveCache()
            let serverMsg = extractServerError(from: data)
            let fallback: String
            if http.statusCode == 404 {
                serverAvailable = false
                fallback = "电脑端暂未开启统一通知接口，更新电脑端后再试。"
            } else {
                fallback = APIClient.friendlyErrorMessage(APIClient.ClientError.httpStatus(http.statusCode, ""), fallback: "没能保存通知设置，请稍后重试。")
            }
            let msg = Self.pickFriendlyMessage(serverMsg, fallback: fallback)
            lastError = msg
            showStatus(msg, isError: true, autoDismiss: false)
            retryAction = { [weak self] in
                await self?.patchConfig(payload: payload, optimisticUpdate: optimisticUpdate, successMessage: successMessage)
            }
            return
        }
        if let dto = try? LunaJSON.decoder.decode(LunaUnifiedNotificationsResponseDTO.self, from: data) {
            if dto.ok == false {
                config = previous
                saveCache()
                let msg = Self.pickFriendlyMessage(dto.error, dto.message, fallback: "没能保存成功，请稍后再试。")
                lastError = msg
                showStatus(msg, isError: true, autoDismiss: false)
                return
            }
            apply(dto)
        }
        serverAvailable = true
        lastLoadedAt = Date()
        lastError = nil
        retryAction = nil
        LunaHaptics.selection()
        showStatus(successMessage, isError: false)
    }

    public func sendFeishuTestNotification() async {
        guard isConfigured else {
            showStatus("还没连上电脑端，先扫码连好电脑后再测飞书通知。", isError: true, autoDismiss: false)
            return
        }
        guard !isTestingFeishu else { return }
        isTestingFeishu = true
        lastError = nil
        retryAction = nil
        defer { isTestingFeishu = false }

        let body: [String: Any] = [
            "channel": "feishu",
            "title": "Luna 统一通知测试",
            "body": "如果您收到这条消息，说明飞书通知通道已正常连通。",
            "dryRun": false
        ]
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: resolvedBaseURL,
                token: resolvedToken,
                path: "/api/notifications/test",
                method: "POST",
                jsonBody: body,
                timeout: 25
            )
            let dto = try? LunaJSON.decoder.decode(LunaNotificationTestResponseDTO.self, from: data)
            if (200...299).contains(http.statusCode), dto?.ok != false {
                LunaHaptics.success()
                let mainMsg = Self.pickFriendlyMessage(dto?.message, fallback: "测试消息已发到飞书，请打开飞书查收。")
                let note = (dto?.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                showStatus(note.isEmpty ? mainMsg : "\(mainMsg) \(note)", isError: false, autoDismiss: false)
            } else {
                LunaHaptics.error()
                let serverMsg = Self.pickFriendlyMessage(dto?.error, extractServerError(from: data), fallback: "飞书测试消息没能发出去，请确认电脑端飞书配置正常后重试。")
                showStatus(serverMsg, isError: true, autoDismiss: false)
                retryAction = { [weak self] in await self?.sendFeishuTestNotification() }
            }
        } catch {
            LunaHaptics.error()
            let msg = APIClient.friendlyErrorMessage(error, fallback: "没连上电脑端，飞书测试消息没能发出，请检查网络后重试。")
            showStatus(msg, isError: true, autoDismiss: false)
            retryAction = { [weak self] in await self?.sendFeishuTestNotification() }
        }
    }

    public func sendAppPushTestNotification() async {
        guard !isTestingAppPush else { return }
        isTestingAppPush = true
        lastError = nil
        retryAction = nil
        defer { isTestingAppPush = false }

        let localResult = await LunaNotificationManager.shared.sendLocalTestNotification()
        if localResult.ok {
            LunaHaptics.success()
            showStatus(localResult.message, isError: false)
        } else {
            LunaHaptics.error()
            showStatus(localResult.message, isError: true, autoDismiss: false)
        }
    }

    private func apply(_ dto: LunaUnifiedNotificationsResponseDTO) {
        var next = config
        if let rev = dto.revision?.trimmingCharacters(in: .whitespacesAndNewlines), !rev.isEmpty { next.revision = rev }
        if let updated = dto.updatedAt?.trimmingCharacters(in: .whitespacesAndNewlines), !updated.isEmpty { next.updatedAt = updated }
        if let tz = dto.timezone?.trimmingCharacters(in: .whitespacesAndNewlines), !tz.isEmpty { next.timezone = tz }
        if let rt = dto.routing { next.routing = rt }
        if let qh = dto.quietHours { next.quietHours = qh }
        if let ch = dto.channels { next.channels = ch }
        if let rt = dto.runtime { next.runtime = rt }
        config = next
        saveCache()
    }

    private func extractServerError(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? String, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return err }
            if let msg = obj["message"] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return msg }
        }
        return nil
    }

    private static func pickFriendlyMessage(_ candidates: String?..., fallback: String) -> String {
        for raw in candidates {
            if let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
               !t.isEmpty,
               t.range(of: #"\p{Han}"#, options: .regularExpression) != nil,
               !t.contains("HTTP ") {
                return t
            }
        }
        return fallback
    }
}
