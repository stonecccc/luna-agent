import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - 会话列表项标识、滚动指令与纯逻辑锚点策略（跨平台可单测）

public enum LunaChatCollectionItemID: Hashable, Sendable {
    case banner(String)
    case loadOlderHeader
    case emptyState
    case message(String)
    case activeStream(String)
    case pendingUpload(String)
    case pendingMediaPlaceholder
    case liveActivity
}

public struct LunaChatScrollCommand: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case bottom(animated: Bool)
        case item(id: LunaChatCollectionItemID, animated: Bool)
    }

    public let nonce: Int
    public let target: Target

    public init(nonce: Int, target: Target) {
        self.nonce = nonce
        self.target = target
    }
}

// BEGIN_CHAT_COLLECTION_ANCHOR_CORE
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
// END_CHAT_COLLECTION_ANCHOR_CORE

/// 流式气泡直连 UIKit 容器的轻量桥接器：流式吐字时直接触达 UICollectionView 贴底，绝不唤醒外层 SwiftUI 视图。
@MainActor
public final class LunaChatCollectionBridge {
    fileprivate var pinToBottomHandler: ((Bool) -> Void)?

    public init() {}

    public func pinToBottomIfPinned(animated: Bool = false) {
        pinToBottomHandler?(animated)
    }
}

#if os(iOS)

/// 列表项描述符：携带稳定 ID、内容变更签名与懒渲染闭包（仅在 Cell 首次配置或签名变化时调用）。
struct LunaChatCollectionEntry {
    let id: LunaChatCollectionItemID
    let signature: Int
    let makeView: () -> AnyView
}

/// 底部锚定自撑高 UICollectionView：键盘避让/流式增高时自动保持贴底，用户上滑时绝不抢手势。
final class LunaBottomAnchoredCollectionView: UICollectionView {
    var isPinnedToBottom: Bool = true
    var isApplyingPrependAdjustment: Bool = false
    private(set) var isAdjustingBottomOffset: Bool = false
    var onLayoutSizeStabilized: (() -> Void)?

    private var lastBoundsHeight: CGFloat = 0
    private var lastContentHeight: CGFloat = 0

    override func layoutSubviews() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let oldHeight = lastBoundsHeight
        let oldContentHeight = lastContentHeight
        super.layoutSubviews()
        let newHeight = bounds.height
        let newContentHeight = contentSize.height
        lastBoundsHeight = newHeight
        lastContentHeight = newContentHeight

        guard !isApplyingPrependAdjustment, !isAdjustingBottomOffset, !isTracking, !isDragging, !isDecelerating else { return }

        if oldHeight > 0,
           let targetY = LunaChatCollectionAnchorPolicy.bottomPinnedOffsetAfterBoundsChange(
               oldBoundsHeight: oldHeight,
               newBoundsHeight: newHeight,
               contentHeight: newContentHeight,
               topInset: adjustedContentInset.top,
               bottomInset: adjustedContentInset.bottom,
               wasPinnedToBottom: isPinnedToBottom
           ) {
            if abs(contentOffset.y - targetY) > 0.5 {
                applyZeroAnimationBottomOffset(targetY)
            }
        } else if isPinnedToBottom,
                  newHeight > 0,
                  (abs(newContentHeight - oldContentHeight) > 0.5 || abs(newHeight - oldHeight) > 0.5) {
            let targetY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                contentHeight: newContentHeight,
                viewportHeight: newHeight,
                topInset: adjustedContentInset.top,
                bottomInset: adjustedContentInset.bottom
            )
            if abs(contentOffset.y - targetY) > 0.5 {
                applyZeroAnimationBottomOffset(targetY)
            }
        }
        onLayoutSizeStabilized?()
    }

    func applyZeroAnimationBottomOffset(_ targetY: CGFloat) {
        guard !isAdjustingBottomOffset else { return }
        isAdjustingBottomOffset = true
        defer { isAdjustingBottomOffset = false }
        UIView.performWithoutAnimation {
            self.contentOffset = CGPoint(x: self.contentOffset.x, y: targetY)
        }
    }
}

/// iOS 底部锚定真复用会话列表容器（UICollectionView + DiffableDataSource + UIHostingConfiguration）
struct LunaChatCollectionView: UIViewRepresentable {
    let threadId: String
    let entries: [LunaChatCollectionEntry]
    let messageIds: [String]
    let canLoadMoreOlder: Bool
    let isLoadingOlder: Bool
    let scrollCommand: LunaChatScrollCommand?
    let bridge: LunaChatCollectionBridge
    let onNearBottomChanged: (Bool) -> Void
    let onUserScrolledUp: () -> Void
    let onUnreadBelowDetected: () -> Void
    let onLoadOlder: () -> Void
    let onRefresh: () async -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> LunaBottomAnchoredCollectionView {
        let layout = Self.makeCompositionalLayout(coordinator: context.coordinator)
        let cv = LunaBottomAnchoredCollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .clear
        cv.alwaysBounceVertical = true
        cv.keyboardDismissMode = .interactive
        cv.selfSizingInvalidation = .enabledIncludingConstraints
        cv.contentInsetAdjustmentBehavior = .automatic
        cv.delegate = context.coordinator

        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(context.coordinator, action: #selector(Coordinator.handlePullToRefresh(_:)), for: .valueChanged)
        cv.refreshControl = refreshControl

        context.coordinator.attach(to: cv)
        context.coordinator.applyUpdate(from: self, collectionView: cv, isInitialMake: true)
        return cv
    }

    func updateUIView(_ uiView: LunaBottomAnchoredCollectionView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyUpdate(from: self, collectionView: uiView, isInitialMake: false)
    }

    private static func makeCompositionalLayout(coordinator: Coordinator) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak coordinator] _, env in
            let containerWidth = env.container.effectiveContentSize.width
            let defaultEstimate = coordinator?.averageMeasuredHeight(forWidth: containerWidth) ?? 88
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(defaultEstimate)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(defaultEstimate)
            )
            let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 14
            let horizontalInset: CGFloat = containerWidth > 860 ? floor((containerWidth - 860) / 2.0) : 0
            section.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: horizontalInset, bottom: 14, trailing: horizontalInset)
            return section
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate {
        var parent: LunaChatCollectionView
        private weak var collectionView: LunaBottomAnchoredCollectionView?
        private var dataSource: UICollectionViewDiffableDataSource<Int, LunaChatCollectionItemID>?
        private var renderers: [LunaChatCollectionItemID: () -> AnyView] = [:]
        private var signatures: [LunaChatCollectionItemID: Int] = [:]
        private var measuredHeights: [LunaChatCollectionItemID: CGFloat] = [:]
        private var lastMeasuredWidth: CGFloat = 0
        private var pendingBottomPinScheduled: Bool = false
        private var currentThreadId: String = ""
        private var lastMessageIds: [String] = []
        private var lastCommandNonce: Int = -1
        private var reportedNearBottom: Bool = true
        private var hasPerformedInitialPin: Bool = false
        private var lastLoadOlderTriggerAt: Date = .distantPast

        init(parent: LunaChatCollectionView) {
            self.parent = parent
        }

        func averageMeasuredHeight(forWidth width: CGFloat) -> CGFloat {
            if abs(width - lastMeasuredWidth) > 2 {
                measuredHeights.removeAll(keepingCapacity: true)
                lastMeasuredWidth = width
                return 88
            }
            guard !measuredHeights.isEmpty else { return 88 }
            let sum = measuredHeights.values.reduce(0, +)
            return min(max(sum / CGFloat(measuredHeights.count), 64), 320)
        }

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            guard let itemId = dataSource?.itemIdentifier(for: indexPath) else { return }
            let h = cell.bounds.height
            if h >= 20 {
                measuredHeights[itemId] = h
            }
        }

        func attach(to cv: LunaBottomAnchoredCollectionView) {
            self.collectionView = cv
            let registration = UICollectionView.CellRegistration<UICollectionViewCell, LunaChatCollectionItemID> { [weak self] cell, _, itemId in
                guard let self, let builder = self.renderers[itemId] else { return }
                cell.backgroundConfiguration = .clear()
                cell.contentConfiguration = UIHostingConfiguration {
                    builder()
                        .id(itemId)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .transaction { tx in
                            tx.animation = nil
                            tx.disablesAnimations = true
                        }
                }
                .margins(.all, 0)
                .background(.clear)
            }

            let ds = UICollectionViewDiffableDataSource<Int, LunaChatCollectionItemID>(collectionView: cv) { collectionView, indexPath, itemId in
                collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: itemId)
            }
            self.dataSource = ds

            parent.bridge.pinToBottomHandler = { [weak self] animated in
                self?.pinToBottomIfPinned(animated: animated)
            }
        }

        func applyUpdate(from view: LunaChatCollectionView, collectionView cv: LunaBottomAnchoredCollectionView, isInitialMake: Bool) {
            view.bridge.pinToBottomHandler = { [weak self] animated in
                self?.pinToBottomIfPinned(animated: animated)
            }

            let threadSwitched = (currentThreadId != view.threadId)
            if threadSwitched {
                measuredHeights.removeAll(keepingCapacity: true)
            }
            let oldMessageIds = threadSwitched ? [] : lastMessageIds
            let newMessageIds = view.messageIds

            let prependAnchorId = threadSwitched
                ? nil
                : LunaChatCollectionAnchorPolicy.detectPrependAnchor(oldMessageIds: oldMessageIds, newMessageIds: newMessageIds)
            let appendedNewTail = !threadSwitched
                && LunaChatCollectionAnchorPolicy.didAppendNewTailMessage(oldMessageIds: oldMessageIds, newMessageIds: newMessageIds)
            let initialHydration = !threadSwitched && oldMessageIds.isEmpty && !newMessageIds.isEmpty

            // 构建新渲染表并计算真正需要 reconfigure 的条目（未变行 0 重绘）
            var nextRenderers: [LunaChatCollectionItemID: () -> AnyView] = [:]
            var nextSignatures: [LunaChatCollectionItemID: Int] = [:]
            var orderedIds: [LunaChatCollectionItemID] = []
            orderedIds.reserveCapacity(view.entries.count)
            var changedIds: [LunaChatCollectionItemID] = []

            for entry in view.entries {
                guard nextRenderers[entry.id] == nil else { continue }
                orderedIds.append(entry.id)
                nextRenderers[entry.id] = entry.makeView
                nextSignatures[entry.id] = entry.signature
                if let prevSig = signatures[entry.id], prevSig != entry.signature {
                    // 仅在同会话内的活跃流式气泡跳过 reconfigure，避免父级刷新打断其 TimelineView；
                    // 跨会话时因 itemId = .activeStream(threadId) 不同，会作为新条目重建而不串台。
                    let isSameThreadActiveStream: Bool = {
                        if case .activeStream(let streamTid) = entry.id {
                            return !threadSwitched && streamTid == currentThreadId
                        }
                        return false
                    }()
                    if !isSameThreadActiveStream {
                        changedIds.append(entry.id)
                    }
                }
            }

            renderers = nextRenderers
            let previousIds = dataSource?.snapshot().itemIdentifiers ?? []
            let structureChanged = (previousIds != orderedIds)
            signatures = nextSignatures
            currentThreadId = view.threadId
            lastMessageIds = newMessageIds

            if threadSwitched {
                hasPerformedInitialPin = false
                cv.isPinnedToBottom = true
                reportedNearBottom = true
            }

            // 仅在结构或内容签名确实变化时提交 DiffableDataSource 快照
            if structureChanged || !changedIds.isEmpty || isInitialMake {
                var snapshot = NSDiffableDataSourceSnapshot<Int, LunaChatCollectionItemID>()
                snapshot.appendSections([0])
                snapshot.appendItems(orderedIds, toSection: 0)
                if !structureChanged, !changedIds.isEmpty {
                    let validChanged = changedIds.filter { snapshot.indexOfItem($0) != nil }
                    if !validChanged.isEmpty {
                        snapshot.reconfigureItems(validChanged)
                    }
                } else if !changedIds.isEmpty {
                    let existingSet = Set(previousIds)
                    let validChanged = changedIds.filter { existingSet.contains($0) && snapshot.indexOfItem($0) != nil }
                    if !validChanged.isEmpty {
                        snapshot.reconfigureItems(validChanged)
                    }
                }

                if let anchorId = prependAnchorId {
                    // 只要命中顶部插入更早历史（含 oldAttrs 缺失回退分支），立刻解除贴底锁，防止 layoutSubviews 把视口拽回底部
                    hasPerformedInitialPin = true
                    cv.isPinnedToBottom = false
                    updateNearBottomIfNeeded(false)
                    if let anchorIndexPath = dataSource?.indexPath(for: .message(anchorId)),
                       let oldAttrs = cv.layoutAttributesForItem(at: anchorIndexPath) {
                        // 上滑加载更早历史：锁定原首条消息相对视口顶部的距离，插入后瞬间补偿偏移，画面纹丝不动
                        let relativeTop = oldAttrs.frame.minY - cv.contentOffset.y
                        cv.isApplyingPrependAdjustment = true
                        UIView.performWithoutAnimation {
                            dataSource?.apply(snapshot, animatingDifferences: false)
                            cv.layoutIfNeeded()
                            if let newIndexPath = dataSource?.indexPath(for: .message(anchorId)),
                               let newAttrs = cv.layoutAttributesForItem(at: newIndexPath) {
                                let compensatedY = max(-cv.adjustedContentInset.top, newAttrs.frame.minY - relativeTop)
                                cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: compensatedY), animated: false)
                            }
                        }
                        cv.isApplyingPrependAdjustment = false
                    } else {
                        cv.isApplyingPrependAdjustment = true
                        UIView.performWithoutAnimation {
                            dataSource?.apply(snapshot, animatingDifferences: false)
                            cv.layoutIfNeeded()
                            if let newIndexPath = dataSource?.indexPath(for: .message(anchorId)) {
                                cv.scrollToItem(at: newIndexPath, at: .top, animated: false)
                            }
                        }
                        cv.isApplyingPrependAdjustment = false
                    }
                } else {
                    UIView.performWithoutAnimation {
                        dataSource?.apply(snapshot, animatingDifferences: false)
                    }
                }
            }

            // 首次进入会话或首屏历史落盘：0ms 立即落底
            if (threadSwitched || initialHydration || !hasPerformedInitialPin), !newMessageIds.isEmpty {
                hasPerformedInitialPin = true
                cv.isPinnedToBottom = true
                scrollToBottomImmediate(cv)
            } else if appendedNewTail {
                if cv.isPinnedToBottom {
                    scrollToBottomImmediate(cv)
                } else {
                    parent.onUnreadBelowDetected()
                }
            }

            // 响应外部显式滚动指令（如点击「回到底部」或顶部待确认卡片一键跳转定位）
            if let cmd = view.scrollCommand, cmd.nonce != lastCommandNonce {
                lastCommandNonce = cmd.nonce
                executeScrollCommand(cmd, on: cv)
            }
        }

        private func executeScrollCommand(_ cmd: LunaChatScrollCommand, on cv: LunaBottomAnchoredCollectionView) {
            switch cmd.target {
            case .bottom(let animated):
                cv.isPinnedToBottom = true
                updateNearBottomIfNeeded(true)
                scrollToBottom(cv, animated: animated)
            case .item(let targetId, let animated):
                cv.isPinnedToBottom = false
                updateNearBottomIfNeeded(false)
                cv.layoutIfNeeded()
                guard let ip = dataSource?.indexPath(for: targetId) else { return }
                cv.scrollToItem(at: ip, at: .centeredVertically, animated: animated)
            }
        }

        private func pinToBottomIfPinned(animated: Bool) {
            guard let cv = collectionView, cv.isPinnedToBottom, !cv.isTracking, !cv.isDragging, !cv.isDecelerating else { return }
            if animated {
                scrollToBottom(cv, animated: true)
                return
            }
            // P0-1：严禁在 UIHostingConfiguration 回调里同步重入 cv.layoutIfNeeded()，合并到当前 RunLoop 尾零动画校准
            guard !pendingBottomPinScheduled else { return }
            pendingBottomPinScheduled = true
            DispatchQueue.main.async { [weak self, weak cv] in
                guard let self else { return }
                self.pendingBottomPinScheduled = false
                guard let cv, cv.isPinnedToBottom, !cv.isTracking, !cv.isDragging, !cv.isDecelerating else { return }
                let targetY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                    contentHeight: cv.contentSize.height,
                    viewportHeight: cv.bounds.height,
                    topInset: cv.adjustedContentInset.top,
                    bottomInset: cv.adjustedContentInset.bottom
                )
                if abs(cv.contentOffset.y - targetY) > 0.5 {
                    cv.applyZeroAnimationBottomOffset(targetY)
                }
            }
        }

        private func scrollToBottomImmediate(_ cv: LunaBottomAnchoredCollectionView) {
            cv.layoutIfNeeded()
            let targetY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                contentHeight: cv.contentSize.height,
                viewportHeight: cv.bounds.height,
                topInset: cv.adjustedContentInset.top,
                bottomInset: cv.adjustedContentInset.bottom
            )
            if abs(cv.contentOffset.y - targetY) > 0.5 {
                cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: targetY), animated: false)
            }
            // 首帧自撑高 Cell 测完高度后做一次静默零动画校准（仅在仍贴底且未触屏时生效）
            DispatchQueue.main.async { [weak self, weak cv] in
                guard let self, let cv, cv.isPinnedToBottom, !cv.isTracking, !cv.isDragging else { return }
                cv.layoutIfNeeded()
                let settledY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                    contentHeight: cv.contentSize.height,
                    viewportHeight: cv.bounds.height,
                    topInset: cv.adjustedContentInset.top,
                    bottomInset: cv.adjustedContentInset.bottom
                )
                if settledY - cv.contentOffset.y > 1 {
                    cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: settledY), animated: false)
                }
                self.updateNearBottomIfNeeded(true)
            }
        }

        private func scrollToBottom(_ cv: LunaBottomAnchoredCollectionView, animated: Bool) {
            cv.layoutIfNeeded()
            let targetY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                contentHeight: cv.contentSize.height,
                viewportHeight: cv.bounds.height,
                topInset: cv.adjustedContentInset.top,
                bottomInset: cv.adjustedContentInset.bottom
            )
            if abs(cv.contentOffset.y - targetY) > 0.5 {
                cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: targetY), animated: animated)
            }
        }

        private func updateNearBottomIfNeeded(_ nearBottom: Bool) {
            guard reportedNearBottom != nearBottom else { return }
            reportedNearBottom = nearBottom
            let callback = parent.onNearBottomChanged
            DispatchQueue.main.async {
                callback(nearBottom)
            }
        }

        // MARK: - UIScrollViewDelegate

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return }
            let near = LunaChatCollectionAnchorPolicy.isNearBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )
            if !near {
                cv.isPinnedToBottom = false
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return }
            guard !cv.isApplyingPrependAdjustment, !cv.isAdjustingBottomOffset else { return }

            let userActive = cv.isTracking || cv.isDragging || cv.isDecelerating
            let near = LunaChatCollectionAnchorPolicy.isNearBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )

            if userActive {
                if !near {
                    if cv.isPinnedToBottom {
                        cv.isPinnedToBottom = false
                        let cb = parent.onUserScrolledUp
                        DispatchQueue.main.async { cb() }
                    }
                    updateNearBottomIfNeeded(false)
                } else {
                    cv.isPinnedToBottom = true
                    updateNearBottomIfNeeded(true)
                }

                // 上滑接近顶部时静默触发游标分页拉取更早 40 条
                if LunaChatCollectionAnchorPolicy.shouldTriggerLoadOlder(
                    contentOffsetY: cv.contentOffset.y,
                    topInset: cv.adjustedContentInset.top,
                    isUserScrolling: true,
                    canLoadMore: parent.canLoadMoreOlder,
                    isLoadingOlder: parent.isLoadingOlder
                ) {
                    let now = Date()
                    if now.timeIntervalSince(lastLoadOlderTriggerAt) >= 0.45 {
                        lastLoadOlderTriggerAt = now
                        let loadCb = parent.onLoadOlder
                        DispatchQueue.main.async { loadCb() }
                    }
                }
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            syncSettledBottomState(scrollView)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                syncSettledBottomState(scrollView)
            }
        }

        private func syncSettledBottomState(_ scrollView: UIScrollView) {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return }
            let near = LunaChatCollectionAnchorPolicy.isNearBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )
            cv.isPinnedToBottom = near
            updateNearBottomIfNeeded(near)
        }

        @objc func handlePullToRefresh(_ sender: UIRefreshControl) {
            let refreshAction = parent.onRefresh
            Task { @MainActor in
                await refreshAction()
                sender.endRefreshing()
            }
        }
    }
}

#endif
