import Foundation
import Observation
import SwiftUI
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct LunaWatchAlertRecord: Codable, Identifiable, Equatable, Sendable {
    let id: String; let kind: String; let targetId: String; let title: String
    let body: String; let isError: Bool; let createdAt: TimeInterval
}

public enum LunaTaskCompletionOutcome: String, Sendable {
    case completed, failed, needsInput

    public var notificationStage: LunaNotificationStage {
        switch self {
        case .completed: return .completed
        case .failed: return .failed
        case .needsInput: return .needsConfirmation
        }
    }

    public var localNotificationKind: LunaLocalNotificationKind {
        switch self {
        case .completed: return .completed
        case .failed: return .failed
        case .needsInput: return .needsInput
        }
    }

    public var badgeTitle: String {
        notificationStage.label
    }

    public var iconName: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .needsInput: return "hand.raised.fill"
        }
    }

    public var actionButtonTitle: String {
        switch self {
        case .completed: return "看成果"
        case .failed: return "去重试"
        case .needsInput: return "去拍板"
        }
    }

    public var tintColor: Color {
        switch self {
        case .completed: return LunaColors.success
        case .failed: return LunaColors.danger
        case .needsInput: return LunaColors.warning
        }
    }
}

public struct LunaTaskCompletionBannerItem: Identifiable, Equatable, Sendable {
    public let id: String; public let botId: String; public let botName: String
    public let threadId: String; public let taskTitle: String
    public let outcome: LunaTaskCompletionOutcome; public let isPrimary: Bool
    public let summary: String
    public let batchCount: Int
    public let batchPendingDecisionCount: Int

    public init(
        id: String,
        botId: String,
        botName: String,
        threadId: String,
        taskTitle: String,
        outcome: LunaTaskCompletionOutcome,
        isPrimary: Bool,
        summary: String = "",
        batchCount: Int = 1,
        batchPendingDecisionCount: Int = 0
    ) {
        self.id = id; self.botId = botId; self.botName = botName
        self.threadId = threadId; self.taskTitle = taskTitle
        self.outcome = outcome; self.isPrimary = isPrimary
        self.summary = summary
        self.batchCount = batchCount
        self.batchPendingDecisionCount = batchPendingDecisionCount
    }

    public var isAggregatedBatch: Bool { batchCount >= 2 }
}

@MainActor
@Observable
final class LunaNotificationManager: NSObject, @unchecked Sendable {
    static let shared = LunaNotificationManager()

    nonisolated static let userInfoKindKey = "lunaAlertKind"
    nonisolated static let userInfoTargetIdKey = "lunaAlertTargetId"
    nonisolated static let userInfoTitleKey = "lunaAlertTitle"
    nonisolated static let userInfoBodyKey = "lunaAlertBody"
    nonisolated static let userInfoTaskBotIdKey = "lunaTaskBotId"
    nonisolated static let userInfoTaskThreadIdKey = "lunaTaskThreadId"
    nonisolated static let userInfoTaskIsPrimaryKey = "lunaTaskIsPrimary"
    nonisolated static let errorCategoryIdentifier = "LUNA_ERROR_ACTION"
    nonisolated static let actionFixIdentifier = "LUNA_ACTION_FIX"
    nonisolated static let actionInvestigateIdentifier = "LUNA_ACTION_INVESTIGATE"
    nonisolated static let decisionCategoryIdentifier = "LUNA_DECISION_ACTION"
    nonisolated static let actionDecisionApproveIdentifier = "LUNA_DECISION_APPROVE"
    nonisolated static let actionDecisionPauseIdentifier = "LUNA_DECISION_PAUSE"
    nonisolated static let actionDecisionReplyIdentifier = "LUNA_DECISION_REPLY"

    var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var activeCompletionBanner: LunaTaskCompletionBannerItem? = nil

    var onErrorQuickAction: ((_ action: String, _ kind: String, _ targetId: String, _ title: String, _ body: String) async -> String)?
    var onDecisionQuickAction: ((_ action: String, _ replyText: String?, _ botId: String, _ threadId: String) async -> Bool)?
    var onOpenTaskNotification: ((_ botId: String, _ threadId: String, _ isPrimary: Bool) -> Void)?

    private var hasRequestedAuthThisSession = false
    private var deliveredDedupKeys: Set<String> = []
    private var bannerDismissTask: Task<Void, Never>? = nil
    private var lastBannerShownAt: Date? = nil

    private override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.errorCategoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: Self.actionFixIdentifier, title: "一键修复", options: []),
                    UNNotificationAction(identifier: Self.actionInvestigateIdentifier, title: "探明原因", options: [])
                ],
                intentIdentifiers: [], options: []
            ),
            UNNotificationCategory(
                identifier: Self.decisionCategoryIdentifier,
                actions: [
                    UNNotificationAction(identifier: Self.actionDecisionApproveIdentifier, title: "按推荐执行", options: []),
                    UNNotificationAction(identifier: Self.actionDecisionPauseIdentifier, title: "先暂停", options: []),
                    UNTextInputNotificationAction(
                        identifier: Self.actionDecisionReplyIdentifier,
                        title: "直接回复…",
                        options: [],
                        textInputButtonTitle: "发送",
                        textInputPlaceholder: "输入你的指示…"
                    )
                ],
                intentIdentifiers: [], options: []
            )
        ])
        Task { await refreshAuthorizationStatus() }
    }

    func handleErrorQuickAction(action: String, kind: String, targetId: String, title: String, body: String) async -> String {
        if let handler = onErrorQuickAction { return await handler(action, kind, targetId, title, body) }
        return "手机端尚未就绪，请打开 Luna Agent 后重试"
    }

    func handleDecisionQuickAction(action: String, replyText: String?, botId: String, threadId: String) async -> Bool {
        if let handler = onDecisionQuickAction {
            return await handler(action, replyText, botId, threadId)
        }
        return false
    }

    func refreshAuthorizationStatus() async {
        authorizationStatus = (await UNUserNotificationCenter.current().notificationSettings()).authorizationStatus
    }

    func requestAuthorizationIfNeeded() {
        guard !hasRequestedAuthThisSession else { return }
        hasRequestedAuthThisSession = true
        Task {
            let center = UNUserNotificationCenter.current()
            authorizationStatus = (await center.notificationSettings()).authorizationStatus
            guard authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
        }
    }

    func dismissCompletionBanner() {
        bannerDismissTask?.cancel(); bannerDismissTask = nil
        withAnimation(.easeOut(duration: 0.2)) { activeCompletionBanner = nil }
    }

    func openSystemNotificationSettings() {
        #if os(iOS)
        let urlStr = UIApplication.openNotificationSettingsURLString
        if let url = URL(string: urlStr) {
            UIApplication.shared.open(url)
        } else if let fallback = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(fallback)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    func sendLocalTestNotification() async -> (ok: Bool, message: String) {
        let center = UNUserNotificationCenter.current()
        var st = (await center.notificationSettings()).authorizationStatus
        if st == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            st = (await center.notificationSettings()).authorizationStatus
        }
        authorizationStatus = st
        #if os(iOS)
        let allowed = (st == .authorized || st == .provisional || st == .ephemeral)
        #else
        let allowed = (st == .authorized || st == .provisional)
        #endif
        guard allowed else {
            return (false, "系统通知权限未开启，请先点上方「去开启」允许通知。")
        }
        let content = UNMutableNotificationContent()
        let formatted = LunaNotificationTextFormatter.formatNotification(
            botName: "Luna 助手",
            stage: .completed,
            taskTitle: nil,
            summary: "通知通道测试成功，任务有进展时会第一时间提醒你"
        )
        content.title = formatted.title
        content.body = formatted.body
        let testPolicy = LunaLocalNotificationPolicy.resolve(kind: .localTest, botId: "test", isCritical: false)
        LunaLocalNotificationPolicy.apply(testPolicy, to: content)
        do {
            try await center.add(UNNotificationRequest(
                identifier: "luna-local-test-\(Int(Date().timeIntervalSince1970))",
                content: content,
                trigger: nil
            ))
            return (true, "手机测试通知已发出，请留意屏幕顶部横幅。")
        } catch {
            return (false, "手机测试通知发送失败，请稍后重试。")
        }
    }

    func notifyTaskTransition(
        dedupKey: String, botId: String, botName: String, threadId: String, taskTitle: String,
        outcome: LunaTaskCompletionOutcome, isPrimary: Bool, summary: String? = nil,
        isCritical: Bool = false
    ) {
        let centerStore = LunaNotificationCenterStore.shared
        guard !deliveredDedupKeys.contains(dedupKey), !centerStore.hasDeliveredDedupKey(dedupKey) else { return }
        deliveredDedupKeys.insert(dedupKey)
        if deliveredDedupKeys.count > 200 { deliveredDedupKeys = Set(deliveredDedupKeys.suffix(120)) }
        centerStore.markDeliveredDedupKey(dedupKey)

        let cleanBot = LunaNotificationTextFormatter.sanitizeBotName(botName, fallback: "Luna 助手", maxLength: 14)
        let cleanTaskTitle = LunaNotificationTextFormatter.sanitizeTaskTitle(taskTitle, fallback: "", maxLength: 22)
        let strippedSummary = summary.map { LunaWorkNoiseFilter.stripEmbeddedThinkingBlocks($0) }
        let formatted = LunaNotificationTextFormatter.formatNotification(
            botName: cleanBot,
            stage: outcome.notificationStage,
            taskTitle: cleanTaskTitle,
            summary: strippedSummary,
            maxBodyLength: 60
        )
        let displayTitle = cleanTaskTitle.isEmpty ? "\(cleanBot) · \(outcome.badgeTitle)" : cleanTaskTitle
        let cleanSummary = formatted.body

        // 先落盘入通知中心，再判定免打扰，杜绝免打扰期间丢单
        centerStore.recordTaskTransition(
            dedupKey: dedupKey,
            botId: botId,
            botName: cleanBot,
            threadId: threadId,
            taskTitle: displayTitle,
            outcome: outcome,
            isPrimary: isPrimary,
            summary: cleanSummary
        )

        let bypassQuietHours = LunaLocalNotificationPolicy.shouldBypassQuietHours(
            kind: outcome.localNotificationKind,
            isCritical: isCritical
        )
        guard LunaUnifiedNotificationsStore.shared.shouldDeliverLocalNotification(isCritical: bypassQuietHours) else { return }

        #if canImport(UIKit)
        let isForeground = UIApplication.shared.applicationState == .active
        #else
        let isForeground = true
        #endif

        if isForeground {
            switch outcome {
            case .completed: LunaHaptics.success()
            case .failed: LunaHaptics.error()
            default: LunaHaptics.warning()
            }
            bannerDismissTask?.cancel()
            let now = Date()
            let nextBanner: LunaTaskCompletionBannerItem
            if let existing = activeCompletionBanner,
               let lastAt = lastBannerShownAt,
               now.timeIntervalSince(lastAt) <= 3.0 {
                let nextCount = existing.batchCount + 1
                let nextPending = existing.batchPendingDecisionCount + (outcome == .needsInput ? 1 : 0)
                let batchSummary = nextPending > 0
                    ? "收到 \(nextCount) 条新通知（\(nextPending) 项等你拍板）"
                    : "收到 \(nextCount) 条新通知，点这里统一查看"
                nextBanner = LunaTaskCompletionBannerItem(
                    id: "batch-\(Int(now.timeIntervalSince1970))-\(nextCount)",
                    botId: botId,
                    botName: "通知中心",
                    threadId: threadId,
                    taskTitle: batchSummary,
                    outcome: nextPending > 0 ? .needsInput : (outcome == .failed ? .failed : existing.outcome),
                    isPrimary: isPrimary,
                    summary: batchSummary,
                    batchCount: nextCount,
                    batchPendingDecisionCount: nextPending
                )
            } else {
                nextBanner = LunaTaskCompletionBannerItem(
                    id: dedupKey,
                    botId: botId,
                    botName: cleanBot,
                    threadId: threadId,
                    taskTitle: displayTitle,
                    outcome: outcome,
                    isPrimary: isPrimary,
                    summary: cleanSummary,
                    batchCount: 1,
                    batchPendingDecisionCount: outcome == .needsInput ? 1 : 0
                )
            }
            lastBannerShownAt = now
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                activeCompletionBanner = nextBanner
            }
            bannerDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5.5))
                if !Task.isCancelled { self?.dismissCompletionBanner() }
            }
        } else {
            scheduleLocalTaskNotification(
                identifier: "luna-task-\(dedupKey)", botId: botId, botName: cleanBot,
                threadId: threadId, taskTitle: displayTitle, outcome: outcome, isPrimary: isPrimary,
                summary: cleanSummary, isCritical: isCritical
            )
        }
    }

    private func scheduleLocalTaskNotification(
        identifier: String, botId: String, botName: String, threadId: String, taskTitle: String,
        outcome: LunaTaskCompletionOutcome, isPrimary: Bool, summary: String?, isCritical: Bool
    ) {
        Task {
            let center = UNUserNotificationCenter.current()
            let st = (await center.notificationSettings()).authorizationStatus
            authorizationStatus = st
            #if os(iOS)
            guard st == .authorized || st == .provisional || st == .ephemeral else { return }
            #else
            guard st == .authorized || st == .provisional else { return }
            #endif
            let content = UNMutableNotificationContent()
            let formatted = LunaNotificationTextFormatter.formatNotification(
                botName: botName,
                stage: outcome.notificationStage,
                taskTitle: taskTitle,
                summary: summary,
                maxBodyLength: 60
            )
            content.title = formatted.title
            if !formatted.subtitle.isEmpty {
                content.subtitle = formatted.subtitle
            }
            content.body = formatted.body
            let policy = LunaLocalNotificationPolicy.resolve(
                kind: outcome.localNotificationKind,
                botId: botId,
                isCritical: isCritical
            )
            LunaLocalNotificationPolicy.apply(policy, to: content)
            if outcome == .needsInput {
                content.categoryIdentifier = Self.decisionCategoryIdentifier
            }
            content.userInfo = [
                Self.userInfoKindKey: "task_transition", Self.userInfoTaskBotIdKey: botId,
                Self.userInfoTaskThreadIdKey: threadId, Self.userInfoTaskIsPrimaryKey: isPrimary
            ]
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}

extension LunaNotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.interruptionLevel == .passive {
            return [.list]
        }
        return [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo, actionId = response.actionIdentifier
        if actionId == Self.actionFixIdentifier || actionId == Self.actionInvestigateIdentifier {
            _ = await LunaNotificationManager.shared.handleErrorQuickAction(
                action: actionId == Self.actionFixIdentifier ? "fix" : "investigate",
                kind: (info[Self.userInfoKindKey] as? String) ?? "alert",
                targetId: (info[Self.userInfoTargetIdKey] as? String) ?? "",
                title: (info[Self.userInfoTitleKey] as? String) ?? response.notification.request.content.title,
                body: (info[Self.userInfoBodyKey] as? String) ?? response.notification.request.content.body
            )
            return
        }
        if actionId == Self.actionDecisionApproveIdentifier || actionId == Self.actionDecisionPauseIdentifier || actionId == Self.actionDecisionReplyIdentifier {
            let botId = (info[Self.userInfoTaskBotIdKey] as? String) ?? ""
            let threadId = (info[Self.userInfoTaskThreadIdKey] as? String) ?? ""
            let replyText = (response as? UNTextInputNotificationResponse)?.userText
            let decisionKind: String = {
                switch actionId {
                case Self.actionDecisionApproveIdentifier: return "approve"
                case Self.actionDecisionPauseIdentifier: return "pause"
                default: return "reply"
                }
            }()
            _ = await LunaNotificationManager.shared.handleDecisionQuickAction(
                action: decisionKind,
                replyText: replyText,
                botId: botId,
                threadId: threadId
            )
            return
        }
        if actionId == UNNotificationDefaultActionIdentifier, (info[Self.userInfoKindKey] as? String) == "task_transition" {
            let botId = (info[Self.userInfoTaskBotIdKey] as? String) ?? ""
            let threadId = (info[Self.userInfoTaskThreadIdKey] as? String) ?? ""
            let isPrimary = (info[Self.userInfoTaskIsPrimaryKey] as? Bool) ?? false
            await MainActor.run { LunaNotificationManager.shared.onOpenTaskNotification?(botId, threadId, isPrimary) }
        }
    }
}

// MARK: - 前台任务完成/待拍板顶部轻提示条

struct LunaTaskCompletionBannerView: View {
    var manager: LunaNotificationManager
    let onPrimaryAction: (LunaTaskCompletionBannerItem) -> Void
    var onOpenCenter: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffsetY: CGFloat = 0

    var body: some View {
        if let item = manager.activeCompletionBanner {
            HStack(spacing: 10) {
                Button {
                    manager.dismissCompletionBanner()
                    if item.isAggregatedBatch, let onOpenCenter {
                        onOpenCenter()
                    } else if let onOpenCenter {
                        onOpenCenter()
                    } else {
                        onPrimaryAction(item)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.outcome.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(item.outcome.tintColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.isAggregatedBatch ? item.taskTitle : "\(item.botName) · \(item.outcome.badgeTitle)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                            if !item.isAggregatedBatch {
                                Text(item.summary.isEmpty ? item.taskTitle : item.summary)
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    manager.dismissCompletionBanner()
                    if item.isAggregatedBatch, let onOpenCenter {
                        onOpenCenter()
                    } else {
                        onPrimaryAction(item)
                    }
                } label: {
                    Text(item.isAggregatedBatch ? "打开通知" : item.outcome.actionButtonTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(item.outcome.tintColor, in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))

                Button { manager.dismissCompletionBanner() } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                        .foregroundStyle(LunaColors.secondaryText).padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提醒横幅")
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(item.outcome.tintColor.opacity(0.32), lineWidth: 0.9))
            .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
            .padding(.horizontal, 14).padding(.top, 8)
            .offset(y: min(0, dragOffsetY))
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if value.translation.height < 0 {
                            dragOffsetY = value.translation.height
                        }
                    }
                    .onEnded { value in
                        if value.translation.height < -24 {
                            dragOffsetY = 0
                            manager.dismissCompletionBanner()
                        } else {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                dragOffsetY = 0
                            }
                        }
                    }
            )
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        }
    }
}
