import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - 1. 目录大纲条目、滚动指令与确定性块高度估算器（跨平台可单测）

public struct LunaMarkdownHeadingItem: Identifiable, Equatable, Sendable {
    public let id: Int      // 对应 LunaRichBlock.id
    public let level: Int   // 1...3
    public let title: String

    public init(id: Int, level: Int, title: String) {
        self.id = id
        self.level = level
        self.title = title
    }
}

public struct LunaMarkdownScrollCommand: Equatable, Sendable {
    public let nonce: Int
    public let blockId: Int

    public init(nonce: Int, blockId: Int) {
        self.nonce = nonce
        self.blockId = blockId
    }
}

public enum LunaMarkdownBlockHeightEstimator {
    /// 确定性快速预估单个 Markdown 块渲染高度，供 UICollectionView 布局与平滑跳转使用，彻底消除回弹。
    public nonisolated static func estimatedHeight(for block: LunaRichBlock, contentWidth: CGFloat) -> CGFloat {
        let usableWidth = max(240, contentWidth)
        let charsPerLine = max(14, Int(usableWidth / 15.0))
        switch block {
        case .heading(_, let level, let text):
            let lines = max(1, (text.count + max(10, charsPerLine - 4) - 1) / max(10, charsPerLine - 4))
            let base: CGFloat = level == 1 ? 30 : (level == 2 ? 26 : 22)
            return CGFloat(lines) * base + (level <= 2 ? 18 : 10)
        case .paragraph(_, let text):
            let lines = max(1, (text.count + charsPerLine - 1) / charsPerLine)
            return CGFloat(lines) * 23 + 8
        case .bullet(_, _, _, let text), .checklist(_, _, _, let text):
            let lines = max(1, (text.count + max(12, charsPerLine - 3) - 1) / max(12, charsPerLine - 3))
            return CGFloat(lines) * 22 + 6
        case .quote(_, let text):
            let rawLines = min(6, max(1, (text.count + charsPerLine - 1) / charsPerLine))
            return CGFloat(rawLines) * 20 + 44
        case .callout(_, _, _, let text):
            let lines = max(1, (text.count + max(12, charsPerLine - 4) - 1) / max(12, charsPerLine - 4))
            return CGFloat(lines) * 22 + 46
        case .divider:
            return 14
        case .table(_, _, _, let rows):
            let visibleRows = min(rows.count, LunaMarkdownTableView.defaultCollapsedRowLimit)
            let footer: CGFloat = rows.count > LunaMarkdownTableView.defaultCollapsedRowLimit ? 42 : 0
            return 36 + 38 + CGFloat(visibleRows) * 34 + footer
        case .code(_, _, let code, _):
            let lineCount = min(40, max(1, code.split(separator: "\n", omittingEmptySubsequences: false).count))
            return 34 + CGFloat(lineCount) * 18 + 24
        case .chart:
            return 250
        case .htmlView:
            return 76
        case .mermaid:
            return 260
        }
    }
}

// MARK: - 2. iOS 块级真虚拟化容器（UICollectionView + UIHostingConfiguration + 高度缓存 + 精准目录跳转）

#if os(iOS)
struct LunaMarkdownCollectionView: UIViewRepresentable {
    struct BlockItemKey: Hashable, Sendable {
        let documentId: UUID
        let blockId: Int
    }

    let documentId: UUID
    let document: LunaPrecomputedMarkdownDocument
    let scrollCommand: LunaMarkdownScrollCommand?
    let highlightedBlockId: Int?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UICollectionView {
        var listConfig = UICollectionLayoutListConfiguration(appearance: .plain)
        listConfig.showsSeparators = false
        listConfig.backgroundColor = .clear

        let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
            let section = NSCollectionLayoutSection.list(using: listConfig, layoutEnvironment: layoutEnvironment)
            section.interGroupSpacing = 11
            let containerWidth = layoutEnvironment.container.effectiveContentSize.width
            let horizontalInset = max(18, floor((containerWidth - 760) / 2))
            section.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: horizontalInset, bottom: 36, trailing: horizontalInset)
            return section
        }

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.showsVerticalScrollIndicator = true
        collectionView.contentInsetAdjustmentBehavior = .automatic

        let coordinator = context.coordinator
        coordinator.collectionView = collectionView
        collectionView.delegate = coordinator

        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewCell, BlockItemKey> { [weak coordinator] cell, _, itemKey in
            guard let coordinator,
                  coordinator.documentId == itemKey.documentId,
                  let doc = coordinator.document,
                  let block = coordinator.blockById[itemKey.blockId] else {
                cell.contentConfiguration = nil
                return
            }
            let docId = itemKey.documentId
            let blockId = itemKey.blockId
            let preInline = doc.inlineAttributedByBlockId[blockId]
            let preCode = doc.codeHighlightedByBlockId[blockId]
            let preTable = doc.tableLayoutsByBlockId[blockId]
            let isHighlighted = (coordinator.highlightedBlockId == blockId)

            cell.backgroundConfiguration = UIBackgroundConfiguration.clear()
            cell.contentConfiguration = UIHostingConfiguration {
                LunaMarkdownBlockRow(
                    block: block,
                    isUser: false,
                    isStreamingTail: false,
                    precomputedInline: preInline,
                    precomputedCode: preCode,
                    precomputedTableLayout: preTable,
                    enableReaderTextSelection: true,
                    isHighlighted: isHighlighted
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("\(docId.uuidString)-\(blockId)")
            }
            .margins(.all, 0)
        }

        let dataSource = UICollectionViewDiffableDataSource<Int, BlockItemKey>(collectionView: collectionView) { collectionView, indexPath, itemKey in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: itemKey)
        }
        coordinator.dataSource = dataSource
        coordinator.apply(
            documentId: documentId,
            document: document,
            highlightedBlockId: highlightedBlockId,
            scrollCommand: scrollCommand
        )
        return collectionView
    }

    func updateUIView(_ uiView: UICollectionView, context: Context) {
        context.coordinator.apply(
            documentId: documentId,
            document: document,
            highlightedBlockId: highlightedBlockId,
            scrollCommand: scrollCommand
        )
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate {
        weak var collectionView: UICollectionView?
        var dataSource: UICollectionViewDiffableDataSource<Int, BlockItemKey>?
        var documentId: UUID = UUID()
        var document: LunaPrecomputedMarkdownDocument?
        var blockById: [Int: LunaRichBlock] = [:]
        var highlightedBlockId: Int?
        private var appliedItemKeys: [BlockItemKey] = []
        private var appliedRevision: Int = -1
        private var lastScrollNonce: Int = -1
        private var measuredHeights: [Int: CGFloat] = [:]
        private var pendingScrollRefineTask: Task<Void, Never>?
        private var isApplyingSnapshot: Bool = false
        private var pendingApply: (UUID, LunaPrecomputedMarkdownDocument, Int?, LunaMarkdownScrollCommand?)? = nil

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            guard let itemKey = dataSource?.itemIdentifier(for: indexPath),
                  itemKey.documentId == documentId,
                  cell.bounds.height > 1 else { return }
            measuredHeights[itemKey.blockId] = cell.bounds.height
        }

        func apply(
            documentId: UUID,
            document: LunaPrecomputedMarkdownDocument,
            highlightedBlockId: Int?,
            scrollCommand: LunaMarkdownScrollCommand?
        ) {
            if isApplyingSnapshot {
                pendingApply = (documentId, document, highlightedBlockId, scrollCommand)
                return
            }

            let docChanged = self.documentId != documentId
            let prevHighlight = self.highlightedBlockId
            let revisionChanged = self.appliedRevision != document.revision

            self.documentId = documentId
            self.document = document
            self.highlightedBlockId = highlightedBlockId

            let pendingCmd: LunaMarkdownScrollCommand? = {
                if let cmd = scrollCommand, cmd.nonce != lastScrollNonce {
                    lastScrollNonce = cmd.nonce
                    return cmd
                }
                return nil
            }()

            let finishApply: () -> Void = { [weak self] in
                guard let self else { return }
                self.isApplyingSnapshot = false
                if let cmd = pendingCmd {
                    self.performTwoPhaseScroll(toBlockId: cmd.blockId, inDocumentId: documentId)
                }
                if let next = self.pendingApply {
                    self.pendingApply = nil
                    DispatchQueue.main.async { [weak self] in
                        self?.apply(documentId: next.0, document: next.1, highlightedBlockId: next.2, scrollCommand: next.3)
                    }
                }
            }

            let newKeys = document.blocks.map { BlockItemKey(documentId: documentId, blockId: $0.id) }
            if docChanged || newKeys != appliedItemKeys {
                var map: [Int: LunaRichBlock] = [:]
                map.reserveCapacity(document.blocks.count)
                for b in document.blocks { map[b.id] = b }
                self.blockById = map
                self.appliedItemKeys = newKeys
                self.appliedRevision = document.revision
                if docChanged {
                    measuredHeights.removeAll(keepingCapacity: true)
                    pendingScrollRefineTask?.cancel()
                    pendingScrollRefineTask = nil
                }

                var snapshot = NSDiffableDataSourceSnapshot<Int, BlockItemKey>()
                snapshot.appendSections([0])
                snapshot.appendItems(newKeys, toSection: 0)
                isApplyingSnapshot = true
                dataSource?.apply(snapshot, animatingDifferences: false) { [weak self] in
                    if docChanged, let cv = self?.collectionView {
                        DispatchQueue.main.async {
                            let topOffset = CGPoint(x: 0, y: -cv.adjustedContentInset.top)
                            cv.setContentOffset(topOffset, animated: false)
                        }
                    }
                    finishApply()
                }
                return
            }

            var toReconfigure: [BlockItemKey] = []
            if revisionChanged, let cv = collectionView, let ds = dataSource {
                self.appliedRevision = document.revision
                toReconfigure.append(contentsOf: cv.indexPathsForVisibleItems.compactMap { ds.itemIdentifier(for: $0) })
            }
            if !docChanged, prevHighlight != highlightedBlockId, let ds = dataSource {
                let currentSnapshot = ds.snapshot()
                if let prev = prevHighlight {
                    let key = BlockItemKey(documentId: documentId, blockId: prev)
                    if currentSnapshot.indexOfItem(key) != nil && !toReconfigure.contains(key) { toReconfigure.append(key) }
                }
                if let next = highlightedBlockId, next != prevHighlight {
                    let key = BlockItemKey(documentId: documentId, blockId: next)
                    if currentSnapshot.indexOfItem(key) != nil && !toReconfigure.contains(key) { toReconfigure.append(key) }
                }
            }

            if !toReconfigure.isEmpty, let ds = dataSource {
                var snapshot = ds.snapshot()
                let valid = toReconfigure.filter { snapshot.indexOfItem($0) != nil }
                if !valid.isEmpty {
                    snapshot.reconfigureItems(valid)
                    isApplyingSnapshot = true
                    ds.apply(snapshot, animatingDifferences: false) {
                        finishApply()
                    }
                    return
                }
            }
            finishApply()
        }

        /// 先基于实测高度缓存 + 确定性高度估算器快速初定位，再在目录 Sheet 关闭与真实测高完成后二次对齐 `.top`，消除长文档跳转错位。
        private func performTwoPhaseScroll(toBlockId blockId: Int, inDocumentId targetDocId: UUID) {
            let targetKey = BlockItemKey(documentId: targetDocId, blockId: blockId)
            pendingScrollRefineTask?.cancel()
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.documentId == targetDocId,
                      let ds = self.dataSource,
                      let indexPath = ds.indexPath(for: targetKey),
                      let cv = self.collectionView,
                      cv.window != nil,
                      let doc = self.document else { return }

                let usableWidth = min(760, max(240, cv.bounds.width - 36))
                var estimatedY: CGFloat = 14 - cv.adjustedContentInset.top
                for block in doc.blocks {
                    if block.id == blockId { break }
                    let h = self.measuredHeights[block.id] ?? LunaMarkdownBlockHeightEstimator.estimatedHeight(for: block, contentWidth: usableWidth)
                    estimatedY += h + 11
                }
                let minOffsetY = -cv.adjustedContentInset.top
                let maxOffsetY = max(minOffsetY, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
                if maxOffsetY > minOffsetY {
                    let clampedY = min(max(minOffsetY, estimatedY), maxOffsetY)
                    cv.setContentOffset(CGPoint(x: 0, y: clampedY), animated: false)
                }

                cv.scrollToItem(at: indexPath, at: .top, animated: false)

                self.pendingScrollRefineTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled,
                          let self,
                          self.documentId == targetDocId,
                          let cv = self.collectionView,
                          cv.window != nil,
                          !cv.isTracking && !cv.isDragging,
                          let ds = self.dataSource,
                          let refinedIndexPath = ds.indexPath(for: targetKey) else { return }
                    cv.scrollToItem(at: refinedIndexPath, at: .top, animated: true)
                }
            }
        }
    }
}
#endif

// MARK: - 3. 原生 TextKit 2 原文视图（iOS UITextView + 文档查词 / macOS NSTextView，556KB 秒开）

#if os(iOS)
struct LunaNativeRawTextView: UIViewRepresentable {
    let text: String
    let findTriggerNonce: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView(usingTextLayoutManager: true)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 14, left: 16, bottom: 36, right: 16)
        tv.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        tv.textColor = .label
        tv.isFindInteractionEnabled = true
        tv.keyboardDismissMode = .interactive
        tv.text = text
        context.coordinator.lastText = text
        context.coordinator.lastFindNonce = findTriggerNonce
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if context.coordinator.lastText != text {
            context.coordinator.lastText = text
            uiView.text = text
        }
        if context.coordinator.lastFindNonce != findTriggerNonce {
            context.coordinator.lastFindNonce = findTriggerNonce
            uiView.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    final class Coordinator {
        var lastText: String = ""
        var lastFindNonce: Int = 0
    }
}
#elseif os(macOS)
struct LunaNativeRawTextView: NSViewRepresentable {
    let text: String
    let findTriggerNonce: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 18, height: 14)
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = .labelColor
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastText = text
        context.coordinator.lastFindNonce = findTriggerNonce
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = context.coordinator.textView else { return }
        if context.coordinator.lastText != text {
            context.coordinator.lastText = text
            tv.string = text
        }
        if context.coordinator.lastFindNonce != findTriggerNonce {
            context.coordinator.lastFindNonce = findTriggerNonce
            let item = NSMenuItem()
            item.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            tv.performTextFinderAction(item)
        }
    }

    final class Coordinator {
        weak var textView: NSTextView?
        var lastText: String = ""
        var lastFindNonce: Int = 0
    }
}
#endif
