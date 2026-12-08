import Foundation

/// 交互卡片（Widget）是否已终结/锁定的统一纯判定策略。
/// 规则：
/// 1. 只要用户尚未真正提交/取消该卡片，即使后续会话中发送了新文字消息或收到新回复，卡片仍保持可点击、可勾选、可提交；
/// 2. 仅当存在本地提交回执，或后端明确标记 `settled` 对象 / `status` 为 `submitted` / `cancelled` / `canceled` 时，卡片才置灰锁定。
public enum LunaWidgetSettledPolicyCore: Sendable {
    public struct MessageStub: Sendable, Hashable {
        public let id: String
        public let isUser: Bool
        public let isWidget: Bool
        public let turnId: String?

        public init(id: String, isUser: Bool, isWidget: Bool, turnId: String? = nil) {
            self.id = id
            self.isUser = isUser
            self.isWidget = isWidget
            self.turnId = turnId
        }
    }

    public static func isCancelled(serverStatus: String?) -> Bool {
        let normalized = (serverStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "cancelled" || normalized == "canceled"
    }

    public static func isExplicitlySettledByServer(hasServerSettled: Bool, serverStatus: String?) -> Bool {
        if hasServerSettled { return true }
        let normalized = (serverStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "submitted" || normalized == "cancelled" || normalized == "canceled"
    }

    public static func isWidgetSettled(
        hasServerSettled: Bool,
        serverStatus: String?,
        hasLocalReceipt: Bool
    ) -> Bool {
        if hasLocalReceipt { return true }
        return isExplicitlySettledByServer(hasServerSettled: hasServerSettled, serverStatus: serverStatus)
    }

    /// 后续新消息 / 新回复不再隐式作废未提交的交互卡片，恒返回空集合。
    public static func supersededWidgetIds(in messages: [MessageStub]) -> Set<String> {
        _ = messages
        return []
    }
}
