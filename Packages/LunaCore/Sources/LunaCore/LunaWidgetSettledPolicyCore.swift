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
        return normalized == "submitted"
            || normalized == "answered"
            || normalized == "expired"
            || normalized == "cancelled"
            || normalized == "canceled"
    }

    public static func isWidgetSettled(
        hasServerSettled: Bool,
        serverStatus: String?,
        hasLocalReceipt: Bool
    ) -> Bool {
        if hasLocalReceipt { return true }
        return isExplicitlySettledByServer(hasServerSettled: hasServerSettled, serverStatus: serverStatus)
    }

    /// 交互卡片按钮是否应置灰禁用的统一判定：
    /// 仅当节点自身被显式禁用、正在提交、卡片已真正终态（非外链）、或既无动作又无文案时才禁用；
    /// 若按钮省略了 onClickAction 但有文案且卡片未终态，客户端会走兜底文字回复，绝不提前置灰不可点。
    public static func shouldDisableButton(
        isNodeDisabled: Bool,
        isSubmitting: Bool,
        isSettled: Bool,
        isOpenURL: Bool,
        hasExplicitAction: Bool,
        hasNonEmptyLabel: Bool
    ) -> Bool {
        if isNodeDisabled || isSubmitting { return true }
        if isSettled && !isOpenURL { return true }
        if !hasExplicitAction && !hasNonEmptyLabel { return true }
        return false
    }

    /// 后续新消息 / 新回复不再隐式作废未提交的交互卡片，恒返回空集合。
    public static func supersededWidgetIds(in messages: [MessageStub]) -> Set<String> {
        _ = messages
        return []
    }
}
