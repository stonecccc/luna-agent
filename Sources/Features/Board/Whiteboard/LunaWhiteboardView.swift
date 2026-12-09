import SwiftUI

// MARK: - 四合一工坊显示模式（白板与任务[列表/白板] | 视频工坊 | 苹果 App 工坊 | 网页工坊）

public enum LunaBoardDisplayMode: String, CaseIterable, Identifiable {
    case list = "list"
    case whiteboard = "whiteboard"
    case videoStudio = "videoStudio"
    case appleAppStudio = "appleAppStudio"
    case webStudio = "webStudio"

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .list: return "白板与任务"
        case .whiteboard: return "白板与任务"
        case .videoStudio: return "视频工坊"
        case .appleAppStudio: return "苹果 App 工坊"
        case .webStudio: return "网页工坊"
        }
    }

    public var shortLabel: String {
        switch self {
        case .list: return "任务线"
        case .whiteboard: return "白板"
        case .videoStudio: return "视频工坊"
        case .appleAppStudio: return "App 工坊"
        case .webStudio: return "网页工坊"
        }
    }

    public var symbolName: String {
        switch self {
        case .list, .whiteboard: return "rectangle.3.group"
        case .videoStudio: return "film.stack"
        case .appleAppStudio: return "iphone.gen3"
        case .webStudio: return "macbook.and.iphone"
        }
    }

    public var unifiedGroup: LunaUnifiedStudioGroup {
        switch self {
        case .list, .whiteboard: return .whiteboardAndTasks
        case .videoStudio: return .videoStudio
        case .appleAppStudio: return .appleAppStudio
        case .webStudio: return .webStudio
        }
    }
}

public enum LunaUnifiedStudioGroup: String, CaseIterable, Identifiable {
    case whiteboardAndTasks
    case videoStudio
    case appleAppStudio
    case webStudio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .whiteboardAndTasks: return "白板与任务"
        case .videoStudio: return "视频工坊"
        case .appleAppStudio: return "苹果 App 工坊"
        case .webStudio: return "网页工坊"
        }
    }

    public var symbolName: String {
        switch self {
        case .whiteboardAndTasks: return "rectangle.3.group"
        case .videoStudio: return "film.stack"
        case .appleAppStudio: return "iphone.gen3"
        case .webStudio: return "macbook.and.iphone"
        }
    }

    public func defaultDisplayMode(preferWhiteboard: Bool = false) -> LunaBoardDisplayMode {
        switch self {
        case .whiteboardAndTasks: return preferWhiteboard ? .whiteboard : .list
        case .videoStudio: return .videoStudio
        case .appleAppStudio: return .appleAppStudio
        case .webStudio: return .webStudio
        }
    }
}

/// 苹果原生四合一胶囊单选菜单（替代旧横排分段器，首屏仅占 1 个胶囊按钮）
struct LunaBoardModeSegmentedSwitch: View {
    @Binding var mode: LunaBoardDisplayMode
    var showWhiteboardSubToggle: Bool = true
    private var videoProjectStore = LunaVideoProjectStore.shared

    private var activeGroup: LunaUnifiedStudioGroup {
        mode.unifiedGroup
    }

    private var groupBinding: Binding<LunaUnifiedStudioGroup> {
        Binding(
            get: { mode.unifiedGroup },
            set: { next in
                guard next != mode.unifiedGroup else { return }
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    mode = next.defaultDisplayMode(preferWhiteboard: false)
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("切换工坊", selection: groupBinding) {
                    ForEach(LunaUnifiedStudioGroup.allCases) { group in
                        Label(group.title, systemImage: group.symbolName)
                            .tag(group)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: activeGroup.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                    Text(activeGroup.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    if activeGroup != .videoStudio && videoProjectStore.hasWaitingApprovalProject {
                        Circle()
                            .fill(LunaColors.warning)
                            .frame(width: 6, height: 6)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.6))
                .contentShape(Capsule())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
            .accessibilityLabel("切换工坊，当前为\(activeGroup.title)")

            if showWhiteboardSubToggle && activeGroup == .whiteboardAndTasks {
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        mode = (mode == .whiteboard) ? .list : .whiteboard
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode == .whiteboard ? "list.bullet.rectangle" : "rectangle.on.rectangle.angled")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(mode == .whiteboard ? "任务线" : "白板")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.55), lineWidth: 0.6))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(mode == .whiteboard ? "切回任务线列表" : "切到自由白板")
            }
        }
    }
}

// MARK: - 看板白板主工作区（路线 C：原生画布 + Obsidian .canvas）

struct LunaWhiteboardView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    var includePrimaryBot: Bool = false
    let boardItems: [LunaMausUnifiedBoardItem]
    let collabGroups: [LunaBoardCollabGroup]
    let onOpenTaskDetail: (LunaMausUnifiedBoardItem) -> Void
    var onOpenCollabGroup: ((LunaBoardCollabGroup) -> Void)? = nil
    let onResumeGroup: (LunaBoardCollabGroup) -> Void
    var onRefresh: (() async -> Void)? = nil

    private var maus = LunaMausBotStore.shared
    private var whiteboard = LunaWhiteboardStore.shared

    private enum InteractionMode: Equatable {
        case browse
        case connect
        case selectForAI
    }

    private enum CanvasFlavor: Equatable {
        case taskNetwork
        case freeformSticky
    }

    @State private var canvasFlavor: CanvasFlavor = .taskNetwork
    @State private var interactionMode: InteractionMode = .browse
    @State private var connectSourceId: String? = nil
    @State private var selectedNodeIds: Set<String> = []
    @State private var viewport = LunaWhiteboardViewportSnapshot()
    @State private var fitRequestToken = 0

    // 高频拖拽状态仅存本地 @State，绝不回写全局 Store
    @State private var draggingNodeId: String? = nil
    @State private var draggingOffset: CGSize = .zero

    // 框选交 AI 矩形（画布视口坐标系）
    @State private var marqueeStart: CGPoint? = nil
    @State private var marqueeCurrent: CGPoint? = nil

    // 偏离内容超过 1.5s 显示「回到内容居中」
    @State private var showReturnToCenterPill = false
    @State private var offContentTimerTask: Task<Void, Never>? = nil

    // Sheets
    @State private var showNewStickySheet = false
    @State private var editingStickyNode: JSONCanvasNode? = nil
    @State private var editingEdge: JSONCanvasEdge? = nil
    @State private var showImportTaskSheet = false
    @State private var showAIDispatchSheet = false
    @State private var isDispatchingAI = false
    @State private var isManualRefreshing = false
    @State private var aiDispatchError: String? = nil
    @State private var lastFailedDispatch: (selectedIds: Set<String>, intent: LunaWhiteboardAIDispatchIntent, note: String)? = nil

    private var itemById: [String: LunaMausUnifiedBoardItem] {
        Dictionary(uniqueKeysWithValues: boardItems.map { ($0.id, $0) })
    }

    private var groupById: [String: LunaBoardCollabGroup] {
        Dictionary(uniqueKeysWithValues: collabGroups.map { ($0.id, $0) })
    }

    private func resolveBoardItem(for node: JSONCanvasNode, itemsMap: [String: LunaMausUnifiedBoardItem]) -> LunaMausUnifiedBoardItem? {
        if let tid = node.lunaTaskId, let exact = itemsMap[tid] { return exact }
        if let cid = node.resolvedCardId, !cid.isEmpty, let byCard = boardItems.first(where: { $0.customCardId == cid }) { return byCard }
        if let th = node.resolvedThreadId, !th.isEmpty, let byThread = boardItems.first(where: { $0.threadId == th }) { return byThread }
        return nil
    }

    private var visibleNodes: [JSONCanvasNode] {
        if !whiteboard.hideCompletedCards {
            return whiteboard.document.nodes
        }
        let map = itemById
        return whiteboard.document.nodes.filter { node in
            if node.resolvedKind == .taskCard, let item = resolveBoardItem(for: node, itemsMap: map) {
                return item.column != .done
            }
            return true
        }
    }

    private var visibleNodeIdSet: Set<String> {
        Set(visibleNodes.map(\.id))
    }

    private var visibleEdges: [JSONCanvasEdge] {
        let ids = visibleNodeIdSet
        return whiteboard.document.edges.filter { ids.contains($0.fromNode) && ids.contains($0.toNode) }
    }

    private var visibleBoundingRect: CGRect? {
        guard let first = visibleNodes.first else { return nil }
        return visibleNodes.dropFirst().reduce(first.rect) { $0.union($1.rect) }
    }

    private var isCompactSemanticZoom: Bool {
        viewport.zoomScale < 0.60
    }

    private var boardSyncSignature: String {
        let itemSig = boardItems.map { "\($0.id)|\($0.column.rawValue)|\($0.isWorking ? 1 : 0)|\($0.needsAttention ? 1 : 0)|\(Int($0.updatedAtMs))" }.joined(separator: ";")
        let groupSig = collabGroups.map { "\($0.id)|\($0.resolvedColumn.rawValue)|\($0.completedCount)/\($0.totalCount)|\($0.interruptedItems.count)" }.joined(separator: ";")
        return "\(itemSig)#\(groupSig)"
    }

    var body: some View {
        Group {
            if canvasFlavor == .taskNetwork {
                LunaTaskNetworkCanvasView(
                    displayMode: $displayMode,
                    boardItems: boardItems,
                    collabGroups: collabGroups,
                    onOpenTaskDetail: onOpenTaskDetail,
                    onOpenCollabGroup: onOpenCollabGroup,
                    onResumeGroup: onResumeGroup,
                    onRefresh: onRefresh,
                    onSwitchToFreeformSticky: {
                        withAnimation(LunaMotion.snappy) {
                            canvasFlavor = .freeformSticky
                        }
                    }
                )
            } else {
                freeformWhiteboardBody
            }
        }
    }

    private var freeformWhiteboardBody: some View {
        ZStack {
            // 1. 原生 120Hz 缩放漫游画布
            GeometryReader { geo in
                ZStack {
                    LunaWhiteboardScrollCanvas(
                        surfaceSize: CGSize(width: LunaWhiteboardGeometry.surfaceWidth, height: LunaWhiteboardGeometry.surfaceHeight),
                        fitTargetWorldRect: visibleBoundingRect,
                        fitRequestToken: fitRequestToken,
                        isScrollDisabled: interactionMode == .selectForAI,
                        onViewportChanged: { next in
                            viewport = next
                            evaluateOffContentState(visibleWorldRect: next.visibleWorldRect)
                        },
                        onTwoFingerTapUndo: {
                            if whiteboard.canUndo {
                                whiteboard.undo()
                            }
                        }
                    ) {
                        canvasSurfaceContent
                    }
                    .ignoresSafeArea(edges: .bottom)

                    // 框选交 AI 拖框层（仅在 selectForAI 模式下启用）
                    if interactionMode == .selectForAI {
                        marqueeOverlay(containerSize: geo.size)
                    }
                }
            }

            // 2. 顶部极简悬浮条（左：列表|白板，右：一键居中 + ···）
            VStack(spacing: 8) {
                topFloatingBar
                modeHintBanner
                if let banner = whiteboard.statusBanner {
                    floatingStatusPill(text: banner.text, isWarning: banner.isWarning)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let failed = lastFailedDispatch {
                    offlineDispatchRetryBanner(failed: failed)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            // 3. 底部悬浮控制区（撤销 / 回到居中 / 5 秒可撤销提示 / 4 按钮极简胶囊）
            VStack(spacing: 10) {
                Spacer()

                if let toast = whiteboard.undoToast {
                    undoToastPill(toast)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if showReturnToCenterPill && interactionMode == .browse {
                    Button {
                        LunaHaptics.selection()
                        showReturnToCenterPill = false
                        fitRequestToken &+= 1
                    } label: {
                        Label("回到内容居中", systemImage: "scope")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(LunaColors.accent, in: Capsule())
                            .shadow(color: LunaColors.accent.opacity(0.32), radius: 8, y: 3)
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    .transition(.scale.combined(with: .opacity))
                }

                if interactionMode == .selectForAI {
                    selectionConfirmBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                HStack(alignment: .center, spacing: 10) {
                    if whiteboard.canUndo {
                        Button {
                            whiteboard.undo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                                .frame(width: 42, height: 42)
                                .background(LunaColors.glassSurface, in: Circle())
                                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
                        .accessibilityLabel("撤销上一步")
                    }

                    bottomFourButtonCapsule
                }
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 14)
        }
        .background(Color.lunaDynamic(light: 0xF8F8FA, dark: 0x0B0B0D))
        .task {
            await whiteboard.loadIfNeeded(boardItems: boardItems, collabGroups: collabGroups)
            fitRequestToken &+= 1
            if let onRefresh {
                await onRefresh()
            }
        }
        .onChange(of: boardSyncSignature) { _, _ in
            guard whiteboard.hasLoadedLocal else { return }
            let hadOnlyStarter = whiteboard.document.nodes.count <= 1
            let changed = whiteboard.syncWithBoard(boardItems: boardItems, collabGroups: collabGroups)
            if changed && hadOnlyStarter {
                fitRequestToken &+= 1
            }
        }
        .onDisappear {
            offContentTimerTask?.cancel()
        }
        .sheet(isPresented: $showNewStickySheet) {
            LunaWhiteboardStickyEditorSheet(existingNode: nil) { text, tone in
                let center = CGPoint(x: viewport.visibleWorldRect.midX - 125, y: viewport.visibleWorldRect.midY - 78)
                whiteboard.addStickyNote(text: text, tone: tone, near: center)
            }
        }
        .sheet(item: $editingStickyNode) { node in
            LunaWhiteboardStickyEditorSheet(
                existingNode: node,
                onSave: { text, tone in
                    whiteboard.updateStickyNote(id: node.id, text: text, tone: tone)
                },
                onDelete: {
                    whiteboard.removeNode(id: node.id)
                }
            )
        }
        .sheet(item: $editingEdge) { edge in
            LunaWhiteboardEdgeEditorSheet(
                edge: edge,
                onSaveLabel: { label in
                    whiteboard.updateEdgeLabel(id: edge.id, label: label)
                },
                onDelete: {
                    whiteboard.removeEdge(id: edge.id)
                }
            )
        }
        .sheet(isPresented: $showImportTaskSheet) {
            LunaWhiteboardImportTaskSheet(
                boardItems: boardItems,
                collabGroups: collabGroups,
                existingTaskIds: Set(whiteboard.document.nodes.compactMap(\.lunaTaskId)),
                existingGroupIds: Set(whiteboard.document.nodes.compactMap(\.resolvedCollabGroupId)),
                onAddItem: { item in
                    let center = CGPoint(x: viewport.visibleWorldRect.midX - 140, y: viewport.visibleWorldRect.midY - 78)
                    whiteboard.addTaskCard(item, near: center)
                },
                onAddGroup: { group in
                    let center = CGPoint(x: viewport.visibleWorldRect.midX - 160, y: viewport.visibleWorldRect.midY - 84)
                    whiteboard.addCollabGroup(group, near: center)
                }
            )
        }
        .sheet(isPresented: $showAIDispatchSheet) {
            let selectedNodes = whiteboard.document.nodes.filter { selectedNodeIds.contains($0.id) }
            let taskCount = selectedNodes.filter { $0.resolvedKind == .taskCard || $0.resolvedKind == .collabGroup }.count
            let stickyCount = selectedNodes.filter { $0.resolvedKind == .sticky }.count
            let edgeCount = whiteboard.document.edges.filter { selectedNodeIds.contains($0.fromNode) && selectedNodeIds.contains($0.toNode) }.count
            LunaWhiteboardAIDispatchSheet(
                primaryBotName: maus.primaryBotName,
                selectedTaskCount: taskCount,
                selectedStickyCount: stickyCount,
                selectedEdgeCount: edgeCount,
                isDispatching: isDispatchingAI,
                errorNotice: aiDispatchError
            ) { intent, note in
                dispatchSelectedToAI(selectedIds: selectedNodeIds, intent: intent, extraNote: note)
            }
        }
    }

    // MARK: - Canvas Surface Content

    private var canvasSurfaceContent: some View {
        let itemsMap = itemById
        let groupsMap = groupById
        let nodes = visibleNodes
        let edges = visibleEdges

        return ZStack(alignment: .topLeading) {
            LunaWhiteboardDotGrid(zoomScale: viewport.zoomScale)

            LunaWhiteboardEdgesLayer(
                nodes: nodes,
                edges: edges,
                draggingNodeId: draggingNodeId,
                draggingOffset: draggingOffset,
                selectedNodeIds: selectedNodeIds,
                onTapEdge: { edge in
                    LunaHaptics.light()
                    editingEdge = edge
                }
            )

            ForEach(nodes) { node in
                let isDraggingThis = draggingNodeId == node.id
                let baseCenter = LunaWhiteboardGeometry.surfacePoint(fromWorld: node.center)
                let liveCenter = CGPoint(
                    x: baseCenter.x + (isDraggingThis ? draggingOffset.width : 0),
                    y: baseCenter.y + (isDraggingThis ? draggingOffset.height : 0)
                )

                LunaWhiteboardNodeCardView(
                    node: node,
                    boardItem: resolveBoardItem(for: node, itemsMap: itemsMap),
                    collabGroup: node.resolvedCollabGroupId.flatMap { groupsMap[$0] },
                    isCompactSemanticZoom: isCompactSemanticZoom,
                    isSelected: selectedNodeIds.contains(node.id),
                    isConnectSource: connectSourceId == node.id,
                    isDragging: isDraggingThis,
                    onTap: { handleTap(node: node, itemsMap: itemsMap, groupsMap: groupsMap) },
                    onRemoveFromBoard: { whiteboard.removeNode(id: node.id) },
                    onStartConnect: {
                        LunaHaptics.selection()
                        interactionMode = .connect
                        connectSourceId = node.id
                    },
                    onResumeGroup: onResumeGroup
                )
                .position(liveCenter)
                .zIndex(isDraggingThis ? 10 : (selectedNodeIds.contains(node.id) ? 5 : 1))
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard interactionMode == .browse else { return }
                            if draggingNodeId == nil {
                                draggingNodeId = node.id
                                LunaHaptics.light()
                            }
                            if draggingNodeId == node.id {
                                draggingOffset = value.translation
                            }
                        }
                        .onEnded { value in
                            guard interactionMode == .browse, draggingNodeId == node.id else { return }
                            let finalOrigin = CGPoint(
                                x: node.x + value.translation.width,
                                y: node.y + value.translation.height
                            )
                            draggingNodeId = nil
                            draggingOffset = .zero
                            whiteboard.moveNode(id: node.id, to: finalOrigin)
                            LunaHaptics.light()
                        }
                )
            }
        }
        .frame(width: LunaWhiteboardGeometry.surfaceWidth, height: LunaWhiteboardGeometry.surfaceHeight)
    }

    // MARK: - Marquee Box-Select Overlay

    private func marqueeOverlay(containerSize: CGSize) -> some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            if marqueeStart == nil {
                                marqueeStart = value.startLocation
                            }
                            marqueeCurrent = value.location
                            if let start = marqueeStart, let cur = marqueeCurrent {
                                let screenRect = CGRect(
                                    x: min(start.x, cur.x),
                                    y: min(start.y, cur.y),
                                    width: abs(cur.x - start.x),
                                    height: abs(cur.y - start.y)
                                )
                                updateSelectionFromMarquee(screenRect: screenRect, containerSize: containerSize)
                            }
                        }
                        .onEnded { _ in
                            marqueeStart = nil
                            marqueeCurrent = nil
                            if !selectedNodeIds.isEmpty {
                                LunaHaptics.selection()
                                aiDispatchError = nil
                                showAIDispatchSheet = true
                            }
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { event in
                            if let tappedNode = hitTestNode(atScreenPoint: event.location, containerSize: containerSize) {
                                LunaHaptics.light()
                                if selectedNodeIds.contains(tappedNode.id) {
                                    selectedNodeIds.remove(tappedNode.id)
                                } else {
                                    selectedNodeIds.insert(tappedNode.id)
                                }
                            }
                        }
                )

            if let start = marqueeStart, let cur = marqueeCurrent {
                let rect = CGRect(
                    x: min(start.x, cur.x),
                    y: min(start.y, cur.y),
                    width: abs(cur.x - start.x),
                    height: abs(cur.y - start.y)
                )
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LunaColors.accent.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(LunaColors.accent, style: StrokeStyle(lineWidth: 1.8, dash: [6, 4]))
                    )
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
        }
    }

    private func screenRectToWorldRect(_ screenRect: CGRect, containerSize: CGSize) -> CGRect {
        let w = max(containerSize.width, 1)
        let h = max(containerSize.height, 1)
        let vis = viewport.visibleWorldRect
        let rx = vis.width / w
        let ry = vis.height / h
        return CGRect(
            x: vis.origin.x + screenRect.origin.x * rx,
            y: vis.origin.y + screenRect.origin.y * ry,
            width: screenRect.width * rx,
            height: screenRect.height * ry
        )
    }

    private func updateSelectionFromMarquee(screenRect: CGRect, containerSize: CGSize) {
        let worldRect = screenRectToWorldRect(screenRect, containerSize: containerSize)
        let matched = Set(visibleNodes.filter { $0.rect.intersects(worldRect) }.map(\.id))
        if matched != selectedNodeIds {
            selectedNodeIds = matched
        }
    }

    private func hitTestNode(atScreenPoint pt: CGPoint, containerSize: CGSize) -> JSONCanvasNode? {
        let worldRect = screenRectToWorldRect(CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8), containerSize: containerSize)
        return visibleNodes.reversed().first { $0.rect.intersects(worldRect) }
    }

    // MARK: - Top & Bottom Chrome

    private var topFloatingBar: some View {
        HStack(spacing: 10) {
            LunaBoardModeSegmentedSwitch(mode: $displayMode)

            if case .offlineLocal = whiteboard.syncState {
                Text("本地已存")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LunaColors.glassSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
            }

            Spacer()

            Button {
                triggerManualRefresh(forceIncludeDismissed: false)
            } label: {
                Group {
                    if isManualRefreshing || whiteboard.syncState == .syncing {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .foregroundStyle(LunaColors.primaryText)
                .frame(width: 34, height: 34)
                .background(LunaColors.glassSurface, in: Circle())
                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.6))
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
            .disabled(isManualRefreshing)
            .accessibilityLabel("刷新白板")

            Button {
                LunaHaptics.selection()
                showReturnToCenterPill = false
                fitRequestToken &+= 1
            } label: {
                Image(systemName: "scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 34, height: 34)
                    .background(LunaColors.glassSurface, in: Circle())
                    .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.6))
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.94))
            .accessibilityLabel("一键居中")

            Menu {
                Button {
                    withAnimation(LunaMotion.snappy) {
                        canvasFlavor = .taskNetwork
                    }
                } label: {
                    Label("切回全局任务网络画布", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Divider()
                Button {
                    triggerManualRefresh(forceIncludeDismissed: true)
                } label: {
                    Label("同步最新任务", systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    showImportTaskSheet = true
                } label: {
                    Label("引入看板任务", systemImage: "plus.rectangle.on.rectangle")
                }
                Button {
                    whiteboard.autoArrange(boardItems: boardItems)
                    fitRequestToken &+= 1
                } label: {
                    Label("自动整理排布", systemImage: "square.grid.2x2")
                }
                Button {
                    withAnimation(LunaMotion.snappy) {
                        whiteboard.hideCompletedCards.toggle()
                    }
                } label: {
                    Label(whiteboard.hideCompletedCards ? "显示已完成卡片" : "隐藏已完成卡片", systemImage: whiteboard.hideCompletedCards ? "eye" : "eye.slash")
                }
                Divider()
                Button(role: .destructive) {
                    whiteboard.clearCanvas()
                } label: {
                    Label("清空画布", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 34, height: 34)
                    .background(LunaColors.glassSurface, in: Circle())
                    .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.6))
            }
            .accessibilityLabel("更多白板操作")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(LunaColors.glassSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
    }

    @ViewBuilder
    private var modeHintBanner: some View {
        if interactionMode == .connect {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(LunaColors.warning)
                Text(connectSourceId == nil ? "点一下起点卡片，再点目标卡片连线" : "已选起点，请点下一张卡片完成连线")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer(minLength: 4)
                Button("取消") {
                    withAnimation(LunaMotion.snappy) {
                        interactionMode = .browse
                        connectSourceId = nil
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(LunaColors.glassSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(LunaColors.warning.opacity(0.45), lineWidth: 0.8))
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if interactionMode == .selectForAI {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(LunaColors.accent)
                Text("在画布上拖框或轻点卡片多选，选好后交给\(maus.primaryBotName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("退出") {
                    withAnimation(LunaMotion.snappy) {
                        interactionMode = .browse
                        selectedNodeIds.removeAll()
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(LunaColors.glassSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(LunaColors.accent.opacity(0.45), lineWidth: 0.8))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var selectionConfirmBar: some View {
        HStack(spacing: 10) {
            Button {
                LunaHaptics.light()
                selectedNodeIds = Set(visibleNodes.map(\.id))
            } label: {
                Text("全选(\(visibleNodes.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.glassSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
            }
            .buttonStyle(.plain)

            Button {
                aiDispatchError = nil
                showAIDispatchSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "paperplane.fill").font(.caption.weight(.bold))
                    Text(selectedNodeIds.isEmpty ? "请先圈选卡片" : "已选 \(selectedNodeIds.count) 项 · 下一步")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(selectedNodeIds.isEmpty ? Color.gray.opacity(0.55) : LunaColors.accent, in: Capsule())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            .disabled(selectedNodeIds.isEmpty)
        }
    }

    /// 底部极简悬浮胶囊：严格只留 4 个高频按钮（便签 / 连线 / 居中 / 交 AI）
    private var bottomFourButtonCapsule: some View {
        HStack(spacing: 4) {
            // 1. 便签（轻点加便签，长按菜单可引入任务/自动排版）
            Button {
                LunaHaptics.light()
                showNewStickySheet = true
            } label: {
                capsuleButtonLabel(icon: "note.text.badge.plus", title: "便签", isActive: false, isPrimary: false)
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            .contextMenu {
                Button { showNewStickySheet = true } label: { Label("新增便签", systemImage: "note.text.badge.plus") }
                Button { showImportTaskSheet = true } label: { Label("引入看板任务", systemImage: "plus.rectangle.on.rectangle") }
                Button { whiteboard.autoArrange(boardItems: boardItems); fitRequestToken &+= 1 } label: { Label("自动整理排布", systemImage: "square.grid.2x2") }
            }

            // 2. 连线
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    if interactionMode == .connect {
                        interactionMode = .browse
                        connectSourceId = nil
                    } else {
                        interactionMode = .connect
                        connectSourceId = nil
                        selectedNodeIds.removeAll()
                    }
                }
            } label: {
                capsuleButtonLabel(icon: "arrow.triangle.branch", title: "连线", isActive: interactionMode == .connect, isPrimary: false)
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))

            // 3. 居中
            Button {
                LunaHaptics.selection()
                showReturnToCenterPill = false
                fitRequestToken &+= 1
            } label: {
                capsuleButtonLabel(icon: "viewfinder", title: "居中", isActive: false, isPrimary: false)
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))

            // 4. 交 AI（主色高亮）
            Button {
                LunaHaptics.selection()
                if interactionMode == .selectForAI {
                    if !selectedNodeIds.isEmpty {
                        aiDispatchError = nil
                        showAIDispatchSheet = true
                    } else {
                        withAnimation(LunaMotion.snappy) { interactionMode = .browse }
                    }
                } else {
                    withAnimation(LunaMotion.snappy) {
                        connectSourceId = nil
                        interactionMode = .selectForAI
                    }
                }
            } label: {
                capsuleButtonLabel(icon: "sparkles", title: "交 AI", isActive: interactionMode == .selectForAI, isPrimary: true)
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(LunaColors.glassSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.7), lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.12), radius: 14, y: 5)
    }

    private func capsuleButtonLabel(icon: String, title: String, isActive: Bool, isPrimary: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(isPrimary || isActive ? .white : LunaColors.primaryText)
        .padding(.horizontal, isPrimary ? 14 : 11)
        .padding(.vertical, 9)
        .background(
            Group {
                if isPrimary {
                    Capsule().fill(LunaGradients.accent)
                } else if isActive {
                    Capsule().fill(LunaColors.warning)
                } else {
                    Capsule().fill(Color.clear)
                }
            }
        )
    }

    private func undoToastPill(_ toast: LunaWhiteboardUndoToast) -> some View {
        HStack(spacing: 10) {
            Text(toast.message)
                .font(.caption.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
            Button("点此撤销") {
                whiteboard.undo()
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(LunaColors.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LunaColors.glassSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
    }

    private func floatingStatusPill(text: String, isWarning: Bool) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(isWarning ? LunaColors.warning : LunaColors.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(LunaColors.glassSurface, in: Capsule())
            .overlay(Capsule().strokeBorder((isWarning ? LunaColors.warning : LunaColors.separator).opacity(0.6), lineWidth: 0.6))
    }

    private func offlineDispatchRetryBanner(failed: (selectedIds: Set<String>, intent: LunaWhiteboardAIDispatchIntent, note: String)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(LunaColors.warning)
            Text("现在没连上网，圈好的内容已帮你留着")
                .font(.caption.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
            Spacer(minLength: 4)
            Button("重试交 AI") {
                dispatchSelectedToAI(selectedIds: failed.selectedIds, intent: failed.intent, extraNote: failed.note)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(LunaColors.accent, in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LunaColors.glassSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.warning.opacity(0.45), lineWidth: 0.8))
    }

    // MARK: - Actions

    private func triggerManualRefresh(forceIncludeDismissed: Bool) {
        guard !isManualRefreshing else { return }
        LunaHaptics.selection()
        isManualRefreshing = true
        Task {
            if let onRefresh {
                await onRefresh()
            } else {
                await whiteboard.pullFromServerIfPossible()
            }
            let latestItems = maus.boardItems(includePrimaryBot: includePrimaryBot)
            let latestGroups = maus.buildCollabGroups(from: latestItems).groups
            let added = whiteboard.syncWithBoard(
                boardItems: latestItems,
                collabGroups: latestGroups,
                forceIncludeDismissed: forceIncludeDismissed
            )
            isManualRefreshing = false
            if added {
                fitRequestToken &+= 1
                whiteboard.showBanner("白板已同步最新任务")
            } else {
                whiteboard.showBanner("白板已是最新状态")
            }
        }
    }

    private func handleTap(
        node: JSONCanvasNode,
        itemsMap: [String: LunaMausUnifiedBoardItem],
        groupsMap: [String: LunaBoardCollabGroup]
    ) {
        switch interactionMode {
        case .browse:
            switch node.resolvedKind {
            case .taskCard:
                if let item = resolveBoardItem(for: node, itemsMap: itemsMap) {
                    LunaHaptics.light()
                    onOpenTaskDetail(item)
                }
            case .collabGroup:
                if let gid = node.resolvedCollabGroupId, let group = groupsMap[gid] {
                    LunaHaptics.light()
                    if let onOpenCollabGroup {
                        onOpenCollabGroup(group)
                    } else if let target = group.interruptedItems.first ?? group.items.first {
                        onOpenTaskDetail(target)
                    }
                }
            case .sticky, .aiProgress:
                LunaHaptics.light()
                editingStickyNode = node
            }

        case .connect:
            if let sourceId = connectSourceId {
                if sourceId == node.id {
                    connectSourceId = nil
                } else {
                    whiteboard.addEdge(from: sourceId, to: node.id)
                    connectSourceId = nil
                    withAnimation(LunaMotion.snappy) {
                        interactionMode = .browse
                    }
                }
            } else {
                LunaHaptics.light()
                connectSourceId = node.id
            }

        case .selectForAI:
            LunaHaptics.light()
            if selectedNodeIds.contains(node.id) {
                selectedNodeIds.remove(node.id)
            } else {
                selectedNodeIds.insert(node.id)
            }
        }
    }

    private func evaluateOffContentState(visibleWorldRect: CGRect) {
        guard let contentRect = visibleBoundingRect else {
            showReturnToCenterPill = false
            return
        }
        let isOff = !visibleWorldRect.intersects(contentRect.insetBy(dx: -40, dy: -40))
        offContentTimerTask?.cancel()
        if !isOff {
            if showReturnToCenterPill {
                withAnimation(LunaMotion.snappy) { showReturnToCenterPill = false }
            }
            return
        }
        offContentTimerTask = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(LunaMotion.snappy) {
                    showReturnToCenterPill = true
                }
            }
        }
    }

    private func dispatchSelectedToAI(
        selectedIds: Set<String>,
        intent: LunaWhiteboardAIDispatchIntent,
        extraNote: String
    ) {
        guard !selectedIds.isEmpty else { return }
        guard let primaryBot = maus.primaryBot, maus.isConfigured else {
            aiDispatchError = "现在没连上网，圈好的内容已帮你留着，连上网后点下方即可重试。"
            lastFailedDispatch = (selectedIds, intent, extraNote)
            showAIDispatchSheet = false
            interactionMode = .browse
            return
        }

        let prompt = whiteboard.buildAIDispatchPrompt(
            selectedIds: selectedIds,
            intent: intent,
            extraNote: extraNote,
            boardItems: boardItems,
            collabGroups: collabGroups
        )
        let progressNode = whiteboard.spawnAIProgressCard(
            nearSelectedIds: selectedIds,
            botName: maus.primaryBotName,
            intent: intent
        )

        isDispatchingAI = true
        aiDispatchError = nil
        lastFailedDispatch = nil
        showAIDispatchSheet = false
        withAnimation(LunaMotion.snappy) {
            interactionMode = .browse
            selectedNodeIds.removeAll()
        }

        Task {
            let targetThreadId = primaryBot.activeThreadId
            let ok = await maus.sendMessage(to: primaryBot, threadId: targetThreadId, text: prompt)
            await MainActor.run {
                isDispatchingAI = false
                if ok {
                    whiteboard.updateAIProgressCard(
                        id: progressNode.id,
                        text: "已交给\(maus.primaryBotName)：\(intent.title)\n正在推进中，稍后可在看板或对话查看结果。",
                        convertToSticky: true
                    )
                    whiteboard.showBanner("已交给\(maus.primaryBotName)开始处理")
                } else {
                    whiteboard.removeNode(id: progressNode.id)
                    lastFailedDispatch = (selectedIds, intent, extraNote)
                    whiteboard.showBanner("发送未成功，圈好的内容已保留，可点上方重试", isWarning: true)
                }
            }
        }
    }
}
