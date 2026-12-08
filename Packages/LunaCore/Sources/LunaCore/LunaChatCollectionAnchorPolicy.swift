import Foundation
import CoreGraphics

/// 三端共享的会话滚动关注点三态状态机：
/// - `followingBottom`：停在最底，轻柔跟随流式吐字与新消息
/// - `readingHistory`：用户主动上滑 / 点状态栏回顶 / 加载更早历史，100% 锁死当前阅读位置
/// - `inspectingAnchor`：点击顶部「待确认定位」或通知锚定历史消息，同样锁死不跳底
public enum LunaChatScrollFocusState: Equatable, Sendable {
    case followingBottom
    case readingHistory
    case inspectingAnchor

    public var isPinnedToBottom: Bool {
        self == .followingBottom
    }
}

public enum LunaChatCollectionAnchorPolicy {
    public static let nearBottomThreshold: CGFloat = 80
    public static let loadOlderTopThreshold: CGFloat = 120

    /// 主动上滑超过 16pt 立即脱锁进入阅读态（消灭磁吸拔河）
    public static let leaveBottomUpwardDelta: CGFloat = 16
    /// 离底超过 60pt 强制脱锁进入阅读态
    public static let leaveBottomDistance: CGFloat = 60
    /// 仅当主动滚回紧贴底部 ≤24pt 且静止时，才允许重新进入跟随态（与 60pt 形成非对称滞回带）
    public static let reattachBottomDistance: CGFloat = 24

    public static func distanceFromBottom(
        contentHeight: CGFloat,
        contentOffsetY: CGFloat,
        viewportHeight: CGFloat,
        bottomInset: CGFloat
    ) -> CGFloat {
        max(0, (contentHeight + bottomInset) - (contentOffsetY + viewportHeight))
    }

    public static func isNearBottom(
        contentHeight: CGFloat,
        contentOffsetY: CGFloat,
        viewportHeight: CGFloat,
        bottomInset: CGFloat,
        threshold: CGFloat = nearBottomThreshold
    ) -> Bool {
        distanceFromBottom(
            contentHeight: contentHeight,
            contentOffsetY: contentOffsetY,
            viewportHeight: viewportHeight,
            bottomInset: bottomInset
        ) <= threshold
    }

    /// 根据真实滚动几何与方向位移推进三态状态机（非对称滞回 + 上滑瞬间脱锁）。
    /// - Parameters:
    ///   - current: 当前关注点状态
    ///   - distanceFromBottom: 距离最底部的距离（>= 0）
    ///   - upwardDelta: 本次手势/滚动相对起点的向上位移（> 0 表示用户往上翻读历史）
    ///   - isUserInteracting: 用户是否正在拖拽 / 滚轮 / 惯性滚动
    ///   - isSettled: 滚动是否已静止结束（例如 didEndDragging(decelerate: false) / didEndDecelerating / scrollPhase == .idle）
    public static func nextFocusStateOnUserScroll(
        current: LunaChatScrollFocusState,
        distanceFromBottom: CGFloat,
        upwardDelta: CGFloat,
        isUserInteracting: Bool,
        isSettled: Bool
    ) -> LunaChatScrollFocusState {
        if isUserInteracting {
            // 只要主动上滑超过 16pt 或离底超过 60pt，瞬间锁死阅读态
            if upwardDelta > leaveBottomUpwardDelta || distanceFromBottom > leaveBottomDistance {
                return .readingHistory
            }
            // 用户从锚定态开始自由滚动时转为普通阅读态
            if current == .inspectingAnchor && abs(upwardDelta) > 4 {
                return .readingHistory
            }
            // 仅在滚回紧贴底部 ≤24pt 且已静止（非上滑）时才重新吸附
            if isSettled && distanceFromBottom <= reattachBottomDistance && upwardDelta <= 0 {
                return .followingBottom
            }
            return current
        }

        if isSettled {
            if distanceFromBottom <= reattachBottomDistance {
                return .followingBottom
            }
            if current == .followingBottom && distanceFromBottom > leaveBottomDistance {
                return .readingHistory
            }
        }
        return current
    }

    public static func nextFocusStateOnStatusBarScrollToTop() -> LunaChatScrollFocusState {
        .readingHistory
    }

    public static func nextFocusStateOnLocateAnchor() -> LunaChatScrollFocusState {
        .inspectingAnchor
    }

    public static func nextFocusStateOnUserSendOrJumpBottom() -> LunaChatScrollFocusState {
        .followingBottom
    }

    /// 尾部事件（AI 流式吐字、新消息落库、LiveActivity 出现）是否允许自动跟底。
    public static func shouldAutoFollowOnTailEvent(
        focusState: LunaChatScrollFocusState,
        isUserInteracting: Bool
    ) -> Bool {
        focusState == .followingBottom && !isUserInteracting
    }

    /// 首屏网络回包后是否允许二次校准回底（一旦用户已上滑/回顶/定位，绝不抢拉）。
    public static func shouldFollowAfterThreadHydration(
        focusState: LunaChatScrollFocusState,
        hasUserScrolledUp: Bool
    ) -> Bool {
        focusState == .followingBottom && !hasUserScrolledUp
    }

    /// 冻结非贴底态的 40 条滑窗：读前面时每来 k 条新消息，同步把可见窗口扩大 k，严禁从头部裁掉已渲染旧消息。
    public static func reconcileVisibleWindow(
        currentWindow: Int,
        defaultPageSize: Int,
        oldTotal: Int,
        newTotal: Int,
        focusState: LunaChatScrollFocusState
    ) -> Int {
        let base = max(currentWindow, defaultPageSize)
        guard focusState != .followingBottom else { return base }
        let delta = max(0, newTotal - oldTotal)
        return base + delta
    }

    /// 精准计算本次列表刷新在尾部新增了多少条新消息（首屏空转非空返回 0，避免把历史当未读）。
    public static func appendedTailMessageCount(oldMessageIds: [String], newMessageIds: [String]) -> Int {
        guard !oldMessageIds.isEmpty, !newMessageIds.isEmpty else { return 0 }
        if let oldLast = oldMessageIds.last,
           let idx = newMessageIds.lastIndex(of: oldLast) {
            return max(0, (newMessageIds.count - 1) - idx)
        }
        let oldSet = Set(oldMessageIds)
        var trailingNew = 0
        for id in newMessageIds.reversed() {
            if oldSet.contains(id) { break }
            trailingNew += 1
        }
        return trailingNew
    }

    /// 右下角悬浮胶囊文案（严格零技术黑话）：有未读优先报条数，否则正在流式/处理时报「正在回复…」，其余返回 nil 显示纯箭头。
    public static func scrollToBottomPillText(
        unreadCount: Int,
        isStreamingOrWorking: Bool
    ) -> String? {
        if unreadCount > 0 {
            return unreadCount >= 99 ? "99+ 条新消息" : "\(unreadCount) 条新消息"
        }
        if isStreamingOrWorking {
            return "正在回复…"
        }
        return nil
    }

    public static func maxBottomOffsetY(
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> CGFloat {
        let minOffsetY = -topInset
        let targetY = contentHeight + bottomInset - viewportHeight
        return max(minOffsetY, targetY)
    }

    /// 检测列表顶部是否插入了更早历史消息；若是则返回原首条消息 ID 作为锚点，便于无跳动补偿偏移。
    public static func detectPrependAnchor(oldMessageIds: [String], newMessageIds: [String]) -> String? {
        guard let oldFirst = oldMessageIds.first,
              newMessageIds.count > oldMessageIds.count,
              let newIdx = newMessageIds.firstIndex(of: oldFirst),
              newIdx > 0 else {
            return nil
        }
        return oldFirst
    }

    /// 检测列表尾部是否追加了新消息（用于贴底跟随或未读角标提示）。
    public static func didAppendNewTailMessage(oldMessageIds: [String], newMessageIds: [String]) -> Bool {
        guard let newLast = newMessageIds.last else { return false }
        guard let oldLast = oldMessageIds.last else { return !newMessageIds.isEmpty }
        return newLast != oldLast && !oldMessageIds.contains(newLast)
    }

    /// 判断上滑接近顶部时是否应静默触发游标分页加载更早 40 条。
    public static func shouldTriggerLoadOlder(
        contentOffsetY: CGFloat,
        topInset: CGFloat,
        isUserScrolling: Bool,
        canLoadMore: Bool,
        isLoadingOlder: Bool,
        threshold: CGFloat = loadOlderTopThreshold
    ) -> Bool {
        guard canLoadMore, !isLoadingOlder, isUserScrolling else { return false }
        return (contentOffsetY + topInset) <= threshold
    }

    /// 当键盘弹起/收起或顶部横幅高度变化导致容器高度改变时，若此前处于贴底态则计算补偿后的目标偏移。
    public static func bottomPinnedOffsetAfterBoundsChange(
        oldBoundsHeight: CGFloat,
        newBoundsHeight: CGFloat,
        contentHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat,
        wasPinnedToBottom: Bool
    ) -> CGFloat? {
        guard wasPinnedToBottom, abs(newBoundsHeight - oldBoundsHeight) > 0.5 else { return nil }
        return maxBottomOffsetY(
            contentHeight: contentHeight,
            viewportHeight: newBoundsHeight,
            topInset: topInset,
            bottomInset: bottomInset
        )
    }
}
