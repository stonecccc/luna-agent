import Foundation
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

    public var badgeTitle: String {
        switch self {
        case .completed: return "任务已完成"
        case .failed: return "任务执行失败"
        case .needsInput: return "等待确认"
        }
    }

    public var iconName: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .needsInput: return "hand.raised.fill"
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
}

@MainActor
final class LunaNotificationManager: NSObject, ObservableObject, @unchecked Sendable {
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

    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var activeCompletionBanner: LunaTaskCompletionBannerItem? = nil

    var onErrorQuickAction: ((_ action: String, _ kind: String, _ targetId: String, _ title: String, _ body: String) async -> String)?
    var onOpenTaskNotification: ((_ botId: String, _ threadId: String, _ isPrimary: Bool) -> Void)?

    private var hasRequestedAuthThisSession = false
    private var deliveredDedupKeys: Set<String> = []
    private var bannerDismissTask: Task<Void, Never>? = nil

    private override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.errorCategoryIdentifier,
            actions: [
                UNNotificationAction(identifier: Self.actionFixIdentifier, title: "一键修复", options: []),
                UNNotificationAction(identifier: Self.actionInvestigateIdentifier, title: "探明原因", options: [])
            ],
            intentIdentifiers: [], options: []
        )])
        Task { await refreshAuthorizationStatus() }
    }

    func handleErrorQuickAction(action: String, kind: String, targetId: String, title: String, body: String) async -> String {
        if let handler = onErrorQuickAction { return await handler(action, kind, targetId, title, body) }
        return "手机端尚未就绪，请打开 Luna Agent 后重试"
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
        content.title = "Luna 统一通知测试"
        content.body = "如果您看到这条通知，说明手机推送通道已正常连通。"
        content.sound = .default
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
        outcome: LunaTaskCompletionOutcome, isPrimary: Bool, summary: String? = nil
    ) {
        guard LunaUnifiedNotificationsStore.shared.shouldDeliverLocalNotification(isCritical: outcome == .failed) else { return }
        guard deliveredDedupKeys.insert(dedupKey).inserted else { return }
        if deliveredDedupKeys.count > 200 { deliveredDedupKeys = Set(deliveredDedupKeys.suffix(120)) }

        let cleanBot = botName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AI 助手" : botName
        let cleanTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? "\(cleanBot) 后台任务" : cleanTitle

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
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                activeCompletionBanner = LunaTaskCompletionBannerItem(
                    id: dedupKey, botId: botId, botName: cleanBot, threadId: threadId,
                    taskTitle: displayTitle, outcome: outcome, isPrimary: isPrimary
                )
            }
            bannerDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5.5))
                if !Task.isCancelled { self?.dismissCompletionBanner() }
            }
        } else {
            scheduleLocalTaskNotification(
                identifier: "luna-task-\(dedupKey)", botId: botId, botName: cleanBot,
                threadId: threadId, taskTitle: displayTitle, outcome: outcome, isPrimary: isPrimary, summary: summary
            )
        }
    }

    private func scheduleLocalTaskNotification(
        identifier: String, botId: String, botName: String, threadId: String, taskTitle: String,
        outcome: LunaTaskCompletionOutcome, isPrimary: Bool, summary: String?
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
            content.title = "\(botName) · \(outcome.badgeTitle)"
            let cleanSummary = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            content.body = (!cleanSummary.isEmpty && cleanSummary != taskTitle) ? "\(taskTitle)：\(String(cleanSummary.prefix(80)))" : taskTitle
            content.sound = .default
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
        [.banner, .sound, .list]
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
    @ObservedObject var manager: LunaNotificationManager
    let onTap: (LunaTaskCompletionBannerItem) -> Void

    var body: some View {
        if let item = manager.activeCompletionBanner {
            HStack(spacing: 10) {
                Image(systemName: item.outcome.iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item.outcome.tintColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.botName) · \(item.outcome.badgeTitle)")
                        .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    Text(item.taskTitle).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("查看").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                Button { manager.dismissCompletionBanner() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.secondaryText).padding(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(item.outcome.tintColor.opacity(0.32), lineWidth: 0.9))
            .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
            .padding(.horizontal, 14).padding(.top, 8)
            .contentShape(Rectangle())
            .onTapGesture { manager.dismissCompletionBanner(); onTap(item) }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
