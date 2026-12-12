import Foundation
import UserNotifications

/// 本地系统通知语义类别（脱离 UI 框架，便于纯逻辑单测与跨端复用）
public enum LunaLocalNotificationKind: String, Sendable {
    case completed
    case failed
    case needsInput
    case localTest
}

/// iOS / macOS 原生系统通知分级、折叠与相关性策略
public struct LunaLocalNotificationPolicy: Equatable, Sendable {
    public let interruptionLevel: UNNotificationInterruptionLevel
    public let relevanceScore: Double
    public let threadIdentifier: String
    public let usesSound: Bool

    public init(
        interruptionLevel: UNNotificationInterruptionLevel,
        relevanceScore: Double,
        threadIdentifier: String,
        usesSound: Bool
    ) {
        self.interruptionLevel = interruptionLevel
        self.relevanceScore = relevanceScore
        self.threadIdentifier = threadIdentifier
        self.usesSound = usesSound
    }

    /// 按机器人 ID 生成通知折叠分组标识，避免同机器人多条提醒刷屏
    public static func threadIdentifier(forBotId botId: String) -> String {
        let trimmed = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "luna-bot-general" }
        return "luna-bot-\(trimmed)"
    }

    /// 免打扰穿透边界：普通完成与常规失败/待拍板均尊重免打扰，仅真 P0（高危拍板或核心故障）允许穿透
    public static func shouldBypassQuietHours(kind: LunaLocalNotificationKind, isCritical: Bool) -> Bool {
        guard isCritical else { return false }
        switch kind {
        case .failed, .needsInput:
            return true
        case .completed, .localTest:
            return false
        }
    }

    /// 按语义类别与紧急度解析 iOS / macOS 原生通知分级策略
    public static func resolve(
        kind: LunaLocalNotificationKind,
        botId: String,
        isCritical: Bool = false
    ) -> LunaLocalNotificationPolicy {
        let threadId = threadIdentifier(forBotId: botId)
        switch kind {
        case .completed:
            // 普通完成：静默入通知中心（不亮屏、不响铃）
            return LunaLocalNotificationPolicy(
                interruptionLevel: .passive,
                relevanceScore: 0.3,
                threadIdentifier: threadId,
                usesSound: false
            )
        case .needsInput:
            // 待拍板：常规 .active (0.85)，高危/P0 升级为 .timeSensitive (1.0)
            return LunaLocalNotificationPolicy(
                interruptionLevel: isCritical ? .timeSensitive : .active,
                relevanceScore: isCritical ? 1.0 : 0.85,
                threadIdentifier: threadId,
                usesSound: true
            )
        case .failed:
            // 任务失败：常规 .active (0.75) 不默认穿透免打扰，仅真 P0 升级为 .timeSensitive (1.0)
            return LunaLocalNotificationPolicy(
                interruptionLevel: isCritical ? .timeSensitive : .active,
                relevanceScore: isCritical ? 1.0 : 0.75,
                threadIdentifier: threadId,
                usesSound: true
            )
        case .localTest:
            // 用户主动发起的通道测试：正常横幅 + 声音
            return LunaLocalNotificationPolicy(
                interruptionLevel: .active,
                relevanceScore: 0.5,
                threadIdentifier: "luna-bot-test",
                usesSound: true
            )
        }
    }

    /// 将解析后的原生分级、折叠与声音策略写入 UNMutableNotificationContent
    public static func apply(_ policy: LunaLocalNotificationPolicy, to content: UNMutableNotificationContent) {
        content.interruptionLevel = policy.interruptionLevel
        content.relevanceScore = policy.relevanceScore
        content.threadIdentifier = policy.threadIdentifier
        content.sound = policy.usesSound ? .default : nil
    }
}
