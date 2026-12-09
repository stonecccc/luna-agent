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

    init<V: View>(
        id: LunaChatCollectionItemID,
        signature: Int,
        @ViewBuilder makeView: @escaping () -> V
    ) {
        self.id = id
        self.signature = signature
        self.makeView = { AnyView(makeView()) }
    }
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

        guard window != nil,
              bounds.width > 0,
              bounds.height > 0,
              !isApplyingPrependAdjustment,
              !isAdjustingBottomOffset,
              !isTracking,
              !isDragging,
              !isDecelerating else { return }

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
        if let stabilized = onLayoutSizeStabilized {
            DispatchQueue.main.async {
                stabilized()
            }
        }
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
    let onUnreadBelowDetected: (Int) -> Void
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
        private var focusState: LunaChatScrollFocusState = .followingBottom
        private var dragStartOffsetY: CGFloat = 0
        private var isTrackingUserDrag: Bool = false
        private var isApplyingSnapshot: Bool = false
        private var pendingApplyView: LunaChatCollectionView? = nil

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

            if isApplyingSnapshot {
                pendingApplyView = view
                return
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
            let appendedTailCount = threadSwitched
                ? 0
                : LunaChatCollectionAnchorPolicy.appendedTailMessageCount(oldMessageIds: oldMessageIds, newMessageIds: newMessageIds)
            let appendedNewTail = appendedTailCount > 0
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
                focusState = .followingBottom
                isTrackingUserDrag = false
                cv.isPinnedToBottom = true
                reportedNearBottom = true
            }

            let shouldScrollInitialBottom = (threadSwitched || initialHydration || !hasPerformedInitialPin) && !newMessageIds.isEmpty
            let pendingCmd: LunaChatScrollCommand? = {
                if let cmd = view.scrollCommand, cmd.nonce != lastCommandNonce {
                    lastCommandNonce = cmd.nonce
                    return cmd
                }
                return nil
            }()

            let finishPostApply: () -> Void = { [weak self, weak cv] in
                guard let self else { return }
                self.isApplyingSnapshot = false
                if let cv {
                    if shouldScrollInitialBottom {
                        self.hasPerformedInitialPin = true
                        self.focusState = .followingBottom
                        cv.isPinnedToBottom = true
                        self.scrollToBottomDeferred(cv)
                    } else if appendedNewTail {
                        let userInteracting = cv.isTracking || cv.isDragging || cv.isDecelerating
                        if LunaChatCollectionAnchorPolicy.shouldAutoFollowOnTailEvent(
                            focusState: self.focusState,
                            isUserInteracting: userInteracting
                        ), cv.isPinnedToBottom {
                            self.scrollToBottomDeferred(cv)
                        } else {
                            let cb = self.parent.onUnreadBelowDetected
                            DispatchQueue.main.async {
                                cb(appendedTailCount)
                            }
                        }
                    }
                    if let cmd = pendingCmd {
                        self.executeScrollCommand(cmd, on: cv)
                    }
                }
                if let nextView = self.pendingApplyView, let cv = self.collectionView {
                    self.pendingApplyView = nil
                    DispatchQueue.main.async { [weak self, weak cv] in
                        guard let self, let cv else { return }
                        self.applyUpdate(from: nextView, collectionView: cv, isInitialMake: false)
                    }
                }
            }

            // 仅在结构或内容签名确实变化时提交 DiffableDataSource 快照（严禁在 updateUIView 同步调用 layoutIfNeeded）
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

                isApplyingSnapshot = true
                if let anchorId = prependAnchorId {
                    // 只要命中顶部插入更早历史（含 oldAttrs 缺失回退分支），立刻解除贴底锁，防止 layoutSubviews 把视口拽回底部
                    hasPerformedInitialPin = true
                    cv.isPinnedToBottom = false
                    updateNearBottomIfNeeded(false)
                    focusState = .readingHistory
                    let relativeTop: CGFloat? = {
                        if let anchorIndexPath = dataSource?.indexPath(for: .message(anchorId)),
                           let oldAttrs = cv.layoutAttributesForItem(at: anchorIndexPath) {
                            return oldAttrs.frame.minY - cv.contentOffset.y
                        }
                        return nil
                    }()
                    cv.isApplyingPrependAdjustment = true
                    UIView.performWithoutAnimation {
                        dataSource?.apply(snapshot, animatingDifferences: false) { [weak self, weak cv] in
                            DispatchQueue.main.async {
                                defer {
                                    cv?.isApplyingPrependAdjustment = false
                                    finishPostApply()
                                }
                                guard let self, let cv, cv.window != nil else { return }
                                if let relativeTop,
                                   let newIndexPath = self.dataSource?.indexPath(for: .message(anchorId)),
                                   let newAttrs = cv.layoutAttributesForItem(at: newIndexPath) {
                                    let compensatedY = max(-cv.adjustedContentInset.top, newAttrs.frame.minY - relativeTop)
                                    cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: compensatedY), animated: false)
                                } else if let newIndexPath = self.dataSource?.indexPath(for: .message(anchorId)) {
                                    cv.scrollToItem(at: newIndexPath, at: .top, animated: false)
                                }
                            }
                        }
                    }
                } else {
                    UIView.performWithoutAnimation {
                        dataSource?.apply(snapshot, animatingDifferences: false) {
                            finishPostApply()
                        }
                    }
                }
            } else {
                finishPostApply()
            }
        }

        private func executeScrollCommand(_ cmd: LunaChatScrollCommand, on cv: LunaBottomAnchoredCollectionView) {
            switch cmd.target {
            case .bottom(let animated):
                focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserSendOrJumpBottom()
                cv.isPinnedToBottom = true
                updateNearBottomIfNeeded(true)
                scrollToBottom(cv, animated: animated)
            case .item(let targetId, let animated):
                focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnLocateAnchor()
                cv.isPinnedToBottom = false
                updateNearBottomIfNeeded(false)
                DispatchQueue.main.async { [weak self, weak cv] in
                    guard let self, let cv, cv.window != nil,
                          let ip = self.dataSource?.indexPath(for: targetId) else { return }
                    cv.scrollToItem(at: ip, at: .centeredVertically, animated: animated)
                }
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
                guard let cv, cv.window != nil, cv.isPinnedToBottom, !cv.isTracking, !cv.isDragging, !cv.isDecelerating else { return }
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

        private func scrollToBottomDeferred(_ cv: LunaBottomAnchoredCollectionView) {
            // 严禁在 updateUIView 周期内同步调用 cv.layoutIfNeeded()，统一推迟到下一 RunLoop 零动画校准
            DispatchQueue.main.async { [weak self, weak cv] in
                guard let self, let cv,
                      cv.window != nil,
                      cv.bounds.height > 0,
                      self.focusState == .followingBottom,
                      cv.isPinnedToBottom,
                      !cv.isTracking, !cv.isDragging, !cv.isDecelerating else { return }
                let settledY = LunaChatCollectionAnchorPolicy.maxBottomOffsetY(
                    contentHeight: cv.contentSize.height,
                    viewportHeight: cv.bounds.height,
                    topInset: cv.adjustedContentInset.top,
                    bottomInset: cv.adjustedContentInset.bottom
                )
                if abs(cv.contentOffset.y - settledY) > 0.5 {
                    cv.applyZeroAnimationBottomOffset(settledY)
                }
                self.updateNearBottomIfNeeded(true)
            }
        }

        private func scrollToBottom(_ cv: LunaBottomAnchoredCollectionView, animated: Bool) {
            DispatchQueue.main.async { [weak cv] in
                guard let cv, cv.window != nil, cv.bounds.height > 0 else { return }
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
            dragStartOffsetY = cv.contentOffset.y
            isTrackingUserDrag = true
            let distance = LunaChatCollectionAnchorPolicy.distanceFromBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )
            if distance > LunaChatCollectionAnchorPolicy.leaveBottomDistance {
                focusState = .readingHistory
                cv.isPinnedToBottom = false
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return }
            guard !cv.isApplyingPrependAdjustment, !cv.isAdjustingBottomOffset else { return }

            let userActive = cv.isTracking || cv.isDragging || cv.isDecelerating
            let distance = LunaChatCollectionAnchorPolicy.distanceFromBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )

            if userActive {
                let upwardDelta = isTrackingUserDrag ? max(0, dragStartOffsetY - cv.contentOffset.y) : 0
                let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                    current: focusState,
                    distanceFromBottom: distance,
                    upwardDelta: upwardDelta,
                    isUserInteracting: true,
                    isSettled: false
                )
                if next != focusState {
                    focusState = next
                    cv.isPinnedToBottom = next.isPinnedToBottom
                    if !next.isPinnedToBottom {
                        let cb = parent.onUserScrolledUp
                        DispatchQueue.main.async { cb() }
                        updateNearBottomIfNeeded(false)
                    } else {
                        updateNearBottomIfNeeded(true)
                    }
                } else if !focusState.isPinnedToBottom {
                    cv.isPinnedToBottom = false
                    updateNearBottomIfNeeded(false)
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

        func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return true }
            focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnStatusBarScrollToTop()
            cv.isPinnedToBottom = false
            updateNearBottomIfNeeded(false)
            let cb = parent.onUserScrolledUp
            DispatchQueue.main.async { cb() }
            return true
        }

        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            guard let cv = scrollView as? LunaBottomAnchoredCollectionView else { return }
            focusState = LunaChatCollectionAnchorPolicy.nextFocusStateOnStatusBarScrollToTop()
            cv.isPinnedToBottom = false
            updateNearBottomIfNeeded(false)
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
            isTrackingUserDrag = false
            let distance = LunaChatCollectionAnchorPolicy.distanceFromBottom(
                contentHeight: cv.contentSize.height,
                contentOffsetY: cv.contentOffset.y,
                viewportHeight: cv.bounds.height,
                bottomInset: cv.adjustedContentInset.bottom
            )
            let next = LunaChatCollectionAnchorPolicy.nextFocusStateOnUserScroll(
                current: focusState,
                distanceFromBottom: distance,
                upwardDelta: 0,
                isUserInteracting: false,
                isSettled: true
            )
            focusState = next
            cv.isPinnedToBottom = next.isPinnedToBottom
            updateNearBottomIfNeeded(next.isPinnedToBottom)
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
