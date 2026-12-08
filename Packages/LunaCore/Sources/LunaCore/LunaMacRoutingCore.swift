import Foundation

/// macOS 原生侧边栏/快捷键跨助手路由纯状态机：
/// 1) 严格按 botId 绑定待切会话与快速切换模型弹窗，消费后立即清空，杜绝跨助手串会话或切助手丢弹窗；
/// 2) 维护工作台活跃搜索框注册表，有搜索框时 ⌘F 聚焦搜索，无搜索框时统一回退快速跳转。
public struct LunaMacRoutingState: Sendable, Equatable {
    public enum FindAction: Sendable, Equatable {
        case focusSearch
        case openQuickSwitcher
    }

    public var pendingThreadBotId: String? = nil
    public var pendingThreadId: String? = nil
    public var pendingModelPickerBotId: String? = nil
    public private(set) var activeSearchableTokens: Set<UUID> = []

    public init() {}

    public var hasActiveSearchableView: Bool {
        !activeSearchableTokens.isEmpty
    }

    public mutating func clearPendingThreadIfBotChanged(to botId: String?) {
        if pendingThreadBotId != botId {
            pendingThreadBotId = nil
            pendingThreadId = nil
        }
    }

    public mutating func clearPendingThread() {
        pendingThreadBotId = nil
        pendingThreadId = nil
    }

    @discardableResult
    public mutating func selectBotThread(botId: String, threadId: String?) -> Bool {
        let cleanedBotId = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBotId.isEmpty else { return false }
        let cleanedThread = threadId?.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingThreadBotId = cleanedBotId
        pendingThreadId = (cleanedThread?.isEmpty == false) ? cleanedThread : nil
        return true
    }

    public func peekPendingThreadId(for botId: String) -> String? {
        guard pendingThreadBotId == botId else { return nil }
        return pendingThreadId
    }

    public mutating func consumePendingThread(for botId: String) -> (matched: Bool, threadId: String?) {
        guard let targetBotId = pendingThreadBotId, targetBotId == botId else {
            return (false, nil)
        }
        let targetThreadId = pendingThreadId
        pendingThreadBotId = nil
        pendingThreadId = nil
        return (true, targetThreadId)
    }

    /// 响应聊天视图 `initialThreadId` 外部参数变化时的防回弹决策：
    /// 仅当新传入的 `newInitialThreadId` 非空时切换目标会话；
    /// 当它被清空为 `nil`（例如上层瞬态路由被消费置空）时，保持当前会话不变，绝不错误弹回主会话。
    public static func resolveThreadIdAfterInitialThreadChange(
        currentThreadId: String,
        newInitialThreadId: String?,
        activeThreadId: String
    ) -> String? {
        if let cleaned = newInitialThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty {
            return cleaned
        }
        let currentCleaned = currentThreadId.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentCleaned.isEmpty {
            let fallback = activeThreadId.trimmingCharacters(in: .whitespacesAndNewlines)
            return fallback.isEmpty ? nil : fallback
        }
        return nil
    }

    public mutating func requestQuickModelPicker(for botId: String) {
        let cleaned = botId.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingModelPickerBotId = cleaned.isEmpty ? nil : cleaned
    }

    public mutating func consumePendingModelPicker(for botId: String) -> Bool {
        guard let targetBotId = pendingModelPickerBotId, targetBotId == botId else {
            return false
        }
        pendingModelPickerBotId = nil
        return true
    }

    public mutating func registerSearchableView(_ token: UUID) {
        activeSearchableTokens.insert(token)
    }

    public mutating func unregisterSearchableView(_ token: UUID) {
        activeSearchableTokens.remove(token)
    }

    public func resolveFindAction(isResultsTab: Bool) -> FindAction {
        if isResultsTab && hasActiveSearchableView {
            return .focusSearch
        }
        return .openQuickSwitcher
    }
}
