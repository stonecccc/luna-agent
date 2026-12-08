import Foundation
import Observation
import UserNotifications
import WatchConnectivity
/// 手表端同步自手机的通知记录
struct WatchAlertItem: Codable, Identifiable, Equatable {
    let id: String
    let kind: String
    let targetId: String
    let title: String
    let body: String
    let isError: Bool
    let createdAt: TimeInterval
    var isRead: Bool = false
    /// 已发送的一键回复状态（如「已发给手机修复」「已派给主助手」）
    var actionStatus: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, kind, targetId, title, body, isError, createdAt, isRead, actionStatus
    }
    init(
        id: String,
        kind: String,
        targetId: String,
        title: String,
        body: String,
        isError: Bool,
        createdAt: TimeInterval,
        isRead: Bool = false,
        actionStatus: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.targetId = targetId
        self.title = title
        self.body = body
        self.isError = isError
        self.createdAt = createdAt
        self.isRead = isRead
        self.actionStatus = actionStatus
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "automation"
        targetId = try c.decodeIfPresent(String.self, forKey: .targetId) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "新通知"
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? true
        createdAt = try c.decodeIfPresent(TimeInterval.self, forKey: .createdAt) ?? Date().timeIntervalSince1970
        isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
        actionStatus = try c.decodeIfPresent(String.self, forKey: .actionStatus)
    }
}
/// 手表端通知中心：接收手机端同步通知、弹手表本地通知、提供「一键修复 / 探明原因」快捷回复
@MainActor
@Observable
final class WatchNotificationStore: NSObject {
    static let shared = WatchNotificationStore()
    nonisolated static let errorCategoryId = "LUNA_ERROR_ACTION"
    nonisolated static let actionFixId = "LUNA_ACTION_FIX"
    nonisolated static let actionInvestigateId = "LUNA_ACTION_INVESTIGATE"
    private(set) var items: [WatchAlertItem] = []
    private(set) var statusBanner: String? = nil
    var unreadCount: Int {
        items.filter { !$0.isRead }.count
    }
    private let storageKey = "luna.watch.notifications.v1"
    private override init() {
        super.init()
        load()
        configureNotifications()
    }
    func configureNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let fixAction = UNNotificationAction(identifier: Self.actionFixId, title: "一键修复", options: [])
        let investigateAction = UNNotificationAction(identifier: Self.actionInvestigateId, title: "探明原因", options: [])
        let category = UNNotificationCategory(identifier: Self.errorCategoryId, actions: [fixAction, investigateAction], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }
    func handleIncomingSingleNotification(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let incoming = try? JSONDecoder().decode(WatchAlertItem.self, from: data) else {
            return
        }
        let isNew = !items.contains(where: { $0.id == incoming.id })
        if isNew {
            items.insert(incoming, at: 0)
            if items.count > 20 {
                items = Array(items.prefix(20))
            }
            save()
            postLocalWatchNotification(for: incoming)
        }
    }
    func handleSyncedNotificationList(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let list = try? JSONDecoder().decode([WatchAlertItem].self, from: data) else {
            return
        }
        var changed = false
        for incoming in list.reversed() {
            if let existingIdx = items.firstIndex(where: { $0.id == incoming.id }) {
                if incoming.isRead && !items[existingIdx].isRead {
                    items[existingIdx].isRead = true
                    changed = true
                }
            } else {
                items.insert(incoming, at: 0)
                changed = true
            }
        }
        if items.count > 20 {
            items = Array(items.prefix(20))
        }
        if changed {
            save()
        }
    }
    func handleReadAck(_ ids: [String]) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }
        var changed = false
        for idx in items.indices where idSet.contains(items[idx].id) && !items[idx].isRead {
            items[idx].isRead = true
            changed = true
        }
        if changed { save() }
    }
    func handleActionAck(_ ack: [String: Any]) {
        guard let notifId = ack["notificationId"] as? String else { return }
        let statusText = (ack["statusText"] as? String) ?? "手机已收到处理指令"
        if let idx = items.firstIndex(where: { $0.id == notifId }) {
            items[idx].actionStatus = statusText
            items[idx].isRead = true
            save()
        }
        statusBanner = statusText
    }
    func markAllRead() {
        var changed = false
        for idx in items.indices where !items[idx].isRead {
            items[idx].isRead = true
            changed = true
        }
        if changed { save() }
    }
    /// 一键回复手机端：action = "fix"（去修复）或 "investigate"（探明原因）
    func sendQuickAction(for item: WatchAlertItem, action: String) {
        let label = action == "fix" ? "已发给手机：一键修复" : "已发给手机：探明原因"
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].isRead = true
            items[idx].actionStatus = label
            save()
        }
        statusBanner = label
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let payload: [String: Any] = [
            "watchAction": [
                "notificationId": item.id,
                "action": action,
                "kind": item.kind,
                "targetId": item.targetId,
                "title": item.title,
                "body": item.body
            ]
        ]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { _ in
                session.transferUserInfo(payload)
            }
        } else {
            session.transferUserInfo(payload)
        }
    }
    private static func isBlockedEnglishLine(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let low = trimmed.lowercased()
        let blocked = [
            "nothing is running", "no active run", "no running task", "conversation is idle",
            "task completed", "job finished", "waiting for user", "error domain=",
            "nsurlerrordomain", "status code", "traceback", "exception"
        ]
        if blocked.contains(where: { low.contains($0) }) { return true }
        let hasCJK = trimmed.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        return !hasCJK
    }

    private func postLocalWatchNotification(for item: WatchAlertItem) {
        let content = UNMutableNotificationContent()
        let cleanTitle = Self.isBlockedEnglishLine(item.title)
            ? (item.isError ? "后台提醒 · 出错了" : "Luna 助手 · 已完成")
            : item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = Self.isBlockedEnglishLine(item.body)
            ? (item.isError ? "后台任务出错了，请在手机端查看原因" : "任务已完成，请在手机端查看结果")
            : item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = cleanTitle
        content.body = cleanBody
        content.sound = .default
        if item.isError {
            content.categoryIdentifier = Self.errorCategoryId
        }
        content.userInfo = [
            "notificationId": item.id,
            "kind": item.kind,
            "targetId": item.targetId,
            "title": cleanTitle,
            "body": cleanBody
        ]
        let req = UNNotificationRequest(identifier: "watch.\(item.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([WatchAlertItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }
    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
extension WatchNotificationStore: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionId = response.actionIdentifier
        guard actionId == WatchNotificationStore.actionFixId || actionId == WatchNotificationStore.actionInvestigateId else {
            return
        }
        let action = actionId == WatchNotificationStore.actionFixId ? "fix" : "investigate"
        let info = response.notification.request.content.userInfo
        let item = WatchAlertItem(
            id: (info["notificationId"] as? String) ?? response.notification.request.identifier,
            kind: (info["kind"] as? String) ?? "automation",
            targetId: (info["targetId"] as? String) ?? "",
            title: (info["title"] as? String) ?? response.notification.request.content.title,
            body: (info["body"] as? String) ?? response.notification.request.content.body,
            isError: true,
            createdAt: Date().timeIntervalSince1970
        )
        await MainActor.run {
            WatchNotificationStore.shared.sendQuickAction(for: item, action: action)
        }
    }
}
