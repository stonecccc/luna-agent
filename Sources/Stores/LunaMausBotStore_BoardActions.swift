import Foundation

/// 双端看板动作的统一返回结果，屏蔽 iOS / Mac 视图层重复拼装错误与重试逻辑。
struct LunaBoardActionOutcome: Sendable {
    let ok: Bool
    let message: String
    let retryable: Bool
}

extension LunaMausBotStore {
    /// 统一调整排队任务优先级（iOS / Mac 双端共用）。
    func performUpdateQueuePriorityAction(
        _ task: LunaTaskQueueItem,
        to priority: LunaMausBoardPriority
    ) async -> LunaBoardActionOutcome {
        let res = await updateQueueTaskPriority(id: task.id, to: priority)
        return LunaBoardActionOutcome(ok: res.ok, message: res.message, retryable: res.retryable)
    }

    /// 统一取消排队任务（iOS / Mac 双端共用）。
    func performCancelQueueTaskAction(_ task: LunaTaskQueueItem) async -> LunaBoardActionOutcome {
        let res = await cancelQueueTask(id: task.id)
        return LunaBoardActionOutcome(ok: res.ok, message: res.message, retryable: res.retryable)
    }

    /// 统一从断点恢复中断任务（iOS / Mac 双端共用）。
    func performResumeInterruptedAction(
        items: [LunaMausUnifiedBoardItem],
        groupId: String? = nil,
        groupTitle: String? = nil
    ) async -> LunaBoardActionOutcome {
        let res = await resumeInterruptedItems(items, groupId: groupId, groupTitle: groupTitle)
        let ok = res.succeeded > 0
        return LunaBoardActionOutcome(ok: ok, message: res.message, retryable: !ok)
    }

    /// 统一发送看板详情页快捷确认回复（iOS / Mac 双端共用）。
    func performQuickConfirmReply(
        _ text: String,
        dismissing messageId: String,
        threadState: LunaMausThreadState?,
        to targetBot: LunaMausBot?,
        threadId: String?,
        clearLatchOnSend: Bool = false,
        fallbackErrorMessage: String? = nil
    ) async -> LunaBoardActionOutcome {
        threadState?.dismissFallbackConfirm(messageId: messageId)
        let payload = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let targetBot, !payload.isEmpty else {
            return LunaBoardActionOutcome(ok: true, message: "", retryable: false)
        }
        if clearLatchOnSend {
            threadState?.fallbackConfirmLatch.clearLatchOnUserSend()
        }
        let ok = await sendMessage(to: targetBot, threadId: threadId, text: payload)
        if ok {
            return LunaBoardActionOutcome(ok: true, message: "", retryable: false)
        }
        let message = fallbackErrorMessage ?? lastError ?? "发送失败，请检查网络连接"
        return LunaBoardActionOutcome(ok: false, message: message, retryable: true)
    }
}
