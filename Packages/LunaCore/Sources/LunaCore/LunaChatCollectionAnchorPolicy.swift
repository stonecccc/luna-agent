import Foundation
import CoreGraphics

public enum LunaChatCollectionAnchorPolicy {
    public static let nearBottomThreshold: CGFloat = 80
    public static let loadOlderTopThreshold: CGFloat = 120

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
