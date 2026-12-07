import Foundation
import Observation
import SwiftUI

// MARK: - 白板独立状态仓（隔离高频画布手势，不触发全局 LunaMausBotStore 刷新风暴）

public enum LunaWhiteboardSyncState: Equatable {
    case idle
    case syncing
    case synced(Date)
    case offlineLocal
}

public struct LunaWhiteboardUndoToast: Identifiable, Equatable {
    public let id = UUID()
    public let message: String
}

// BEGIN_WHITEBOARD_SYNC_POLICY_CORE
public enum LunaWhiteboardSyncPolicy {
    public static func parseServerTimestampMs(updatedAtMs: Double?, updatedAtISO: String?) -> Double {
        if let ms = updatedAtMs, ms > 0 { return ms }
        guard let raw = updatedAtISO?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        return 0
    }

    public static func shouldAcceptRemoteDocument(
        localNodesCount: Int,
        localUpdatedAtMs: Double,
        lastServerRevision: String?,
        remoteNodesCount: Int,
        remoteUpdatedAtMs: Double,
        remoteRevision: String?,
        hasPendingLocalSave: Bool
    ) -> Bool {
        guard !hasPendingLocalSave else { return false }
        if localNodesCount == 0 && remoteNodesCount > 0 { return true }
        guard remoteNodesCount > 0 else { return false }
        if remoteUpdatedAtMs > localUpdatedAtMs { return true }
        if let rev = remoteRevision?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rev.isEmpty,
           rev != lastServerRevision,
           (remoteUpdatedAtMs == 0 || remoteUpdatedAtMs >= localUpdatedAtMs - 1000.0) {
            return true
        }
        return false
    }
}
// END_WHITEBOARD_SYNC_POLICY_CORE

private struct WhiteboardServerEnvelope: Decodable, Sendable {
    let ok: Bool?
    let id: String?
    let title: String?
    let name: String?
    let updatedAt: String?
    let updatedAtMs: Double?
    let revision: String?
    let canvas: JSONCanvasDocument?
    let document: JSONCanvasDocument?
    let data: JSONCanvasDocument?
    let nodes: [JSONCanvasNode]?
    let edges: [JSONCanvasEdge]?

    var resolvedUpdatedAtMs: Double {
        LunaWhiteboardSyncPolicy.parseServerTimestampMs(updatedAtMs: updatedAtMs, updatedAtISO: updatedAt)
    }

    var resolvedDocument: JSONCanvasDocument? {
        if let canvas { return canvas }
        if let document { return document }
        if let data { return data }
        if nodes != nil || edges != nil {
            return JSONCanvasDocument(nodes: nodes ?? [], edges: edges ?? [])
        }
        return nil
    }
}

@MainActor
@Observable
public final class LunaWhiteboardStore {
    public static let shared = LunaWhiteboardStore()

    public var boardId: String = "default"
    public var document: JSONCanvasDocument = JSONCanvasDocument()
    public var syncState: LunaWhiteboardSyncState = .idle
    public var hideCompletedCards: Bool = false
    public var undoToast: LunaWhiteboardUndoToast? = nil
    public var statusBanner: (text: String, isWarning: Bool)? = nil
    public var hasLoadedLocal: Bool = false
    public var canUndo: Bool { !undoStack.isEmpty }

    @ObservationIgnored private var undoStack: [JSONCanvasDocument] = []
    @ObservationIgnored private var debouncedSaveTask: Task<Void, Never>?
    @ObservationIgnored private var persistGeneration: UInt64 = 0
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var bannerDismissTask: Task<Void, Never>?
    @ObservationIgnored private var lastServerSyncAt: Date = .distantPast
    @ObservationIgnored private var localUpdatedAtMs: Double = 0
    @ObservationIgnored private var lastServerRevision: String? = nil
    @ObservationIgnored private var dismissedBoardRefs: Set<String> = []
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let seededKey = "luna.whiteboard.hasSeeded.v1"
    @ObservationIgnored private let updatedAtKey = "luna.whiteboard.updatedAtMs.v1"
    @ObservationIgnored private let serverRevisionKey = "luna.whiteboard.serverRevision.v1"
    @ObservationIgnored private let dismissedRefsKey = "luna.whiteboard.dismissedRefs.v1"
    @ObservationIgnored private static let starterStickyText = "写个想法，或按住语音说句话，选中就能直接交给 AI 开干"

    private init() {
        localUpdatedAtMs = defaults.double(forKey: updatedAtKey)
        lastServerRevision = defaults.string(forKey: serverRevisionKey)
        if let saved = defaults.stringArray(forKey: dismissedRefsKey) {
            dismissedBoardRefs = Set(saved)
        }
    }

    private var localCanvasURL: URL {
        let fm = FileManager.default
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return appSup
            .appendingPathComponent("LunaAgent/Whiteboards", isDirectory: true)
            .appendingPathComponent("\(boardId).canvas")
    }

    // MARK: - Load, Seed & Incremental Board Sync

    public func loadIfNeeded(boardItems: [LunaMausUnifiedBoardItem], collabGroups: [LunaBoardCollabGroup]) async {
        if !hasLoadedLocal {
            hasLoadedLocal = true
            if let loaded = await DiskCache.shared.load(JSONCanvasDocument.self, from: localCanvasURL) {
                var clean = loaded
                clean.sanitize()
                document = clean
            }
        }
        await pullFromServerIfPossible()
        seedIfFirstOpen(boardItems: boardItems, collabGroups: collabGroups)
        _ = syncWithBoard(boardItems: boardItems, collabGroups: collabGroups)
    }

    private func isStarterOnlyDocument() -> Bool {
        document.nodes.count == 1 &&
        document.edges.isEmpty &&
        document.nodes[0].resolvedKind == .sticky &&
        document.nodes[0].text == Self.starterStickyText
    }

    private func persistDismissedRefs() {
        let trimmed = Array(dismissedBoardRefs.prefix(200))
        if trimmed.count != dismissedBoardRefs.count {
            dismissedBoardRefs = Set(trimmed)
        }
        defaults.set(trimmed, forKey: dismissedRefsKey)
    }

    private func boardRefKeys(for node: JSONCanvasNode) -> [String] {
        var keys: [String] = []
        if let gid = node.resolvedCollabGroupId, !gid.isEmpty { keys.append("group:\(gid)") }
        if let tid = node.lunaTaskId, !tid.isEmpty { keys.append("task:\(tid)") }
        if let th = node.resolvedThreadId, !th.isEmpty { keys.append("thread:\(th)") }
        if let cid = node.resolvedCardId, !cid.isEmpty { keys.append("card:\(cid)") }
        return keys
    }

    private func boardRefKeys(for item: LunaMausUnifiedBoardItem) -> [String] {
        var keys = ["task:\(item.id)"]
        if let th = item.threadId, !th.isEmpty { keys.append("thread:\(th)") }
        if let cid = item.customCardId, !cid.isEmpty { keys.append("card:\(cid)") }
        return keys
    }

    private func isItemDismissed(_ item: LunaMausUnifiedBoardItem) -> Bool {
        boardRefKeys(for: item).contains(where: { dismissedBoardRefs.contains($0) })
    }

    private func isGroupDismissed(_ group: LunaBoardCollabGroup) -> Bool {
        dismissedBoardRefs.contains("group:\(group.id)")
    }

    private func isActiveCollabGroup(_ group: LunaBoardCollabGroup) -> Bool {
        group.resolvedColumn == .inProgress ||
        group.resolvedColumn == .inReview ||
        !group.interruptedItems.isEmpty ||
        group.items.contains(where: { $0.isWorking || $0.needsAttention })
    }

    private func isActiveBoardItem(_ item: LunaMausUnifiedBoardItem) -> Bool {
        item.column == .inProgress || item.column == .inReview || item.isWorking || item.needsAttention
    }

    /// 将最新看板的活跃协同组/活跃任务增量对齐到白板，保留用户手动排布、便签、连线与手动移出偏好。
    /// 返回值表示画布节点结构是否发生变化（新增卡片或替换初始占位便签）。
    @discardableResult
    public func syncWithBoard(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        forceIncludeDismissed: Bool = false
    ) -> Bool {
        if forceIncludeDismissed && !dismissedBoardRefs.isEmpty {
            dismissedBoardRefs.removeAll()
            persistDismissedRefs()
        }

        // 若当前仅有首次空看板自动生成的占位便签，且真实看板任务已到达，直接替换为真实看板卡片
        if isStarterOnlyDocument(), (!boardItems.isEmpty || !collabGroups.isEmpty) {
            document = JSONCanvasDocument()
            defaults.set(false, forKey: seededKey)
            seedIfFirstOpen(boardItems: boardItems, collabGroups: collabGroups)
            return true
        }

        guard !boardItems.isEmpty || !collabGroups.isEmpty else { return false }

        let itemById = Dictionary(boardItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groupById = Dictionary(collabGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var metadataChanged = false
        var coveredTaskIds = Set<String>()
        var coveredThreadIds = Set<String>()
        var coveredCardIds = Set<String>()
        var coveredGroupIds = Set<String>()

        for idx in document.nodes.indices {
            let node = document.nodes[idx]
            switch node.resolvedKind {
            case .collabGroup:
                if let gid = node.resolvedCollabGroupId, !gid.isEmpty {
                    coveredGroupIds.insert(gid)
                    if let grp = groupById[gid] {
                        for m in grp.items {
                            coveredTaskIds.insert(m.id)
                            if let th = m.threadId, !th.isEmpty { coveredThreadIds.insert(th) }
                            if let cid = m.customCardId, !cid.isEmpty { coveredCardIds.insert(cid) }
                        }
                        let freshFallback = "### \(grp.title)\n\(grp.summaryLine)"
                        if document.nodes[idx].text != freshFallback {
                            document.nodes[idx].text = freshFallback
                            document.nodes[idx].lunaUpdatedAtMs = Date().timeIntervalSince1970 * 1000
                            metadataChanged = true
                        }
                    }
                }
            case .taskCard:
                if let tid = node.lunaTaskId, !tid.isEmpty { coveredTaskIds.insert(tid) }
                if let th = node.resolvedThreadId, !th.isEmpty { coveredThreadIds.insert(th) }
                if let cid = node.resolvedCardId, !cid.isEmpty { coveredCardIds.insert(cid) }

                let matched: LunaMausUnifiedBoardItem? = {
                    if let tid = node.lunaTaskId, let exact = itemById[tid] { return exact }
                    if let cid = node.resolvedCardId, !cid.isEmpty, let byCard = boardItems.first(where: { $0.customCardId == cid }) { return byCard }
                    if let th = node.resolvedThreadId, !th.isEmpty, let byThread = boardItems.first(where: { $0.threadId == th }) { return byThread }
                    return nil
                }()
                if let item = matched {
                    coveredTaskIds.insert(item.id)
                    if let th = item.threadId, !th.isEmpty { coveredThreadIds.insert(th) }
                    if let cid = item.customCardId, !cid.isEmpty { coveredCardIds.insert(cid) }

                    let fresh = makeTaskCardNode(item: item, at: CGPoint(x: node.x, y: node.y))
                    if document.nodes[idx].text != fresh.text ||
                       document.nodes[idx].color != fresh.color ||
                       document.nodes[idx].lunaTaskId != item.id ||
                       document.nodes[idx].threadId != item.threadId ||
                       document.nodes[idx].cardId != item.customCardId ||
                       document.nodes[idx].botId != item.bot?.id {
                        document.nodes[idx].text = fresh.text
                        document.nodes[idx].color = fresh.color
                        document.nodes[idx].lunaTaskId = item.id
                        document.nodes[idx].threadId = item.threadId
                        document.nodes[idx].cardId = item.customCardId
                        document.nodes[idx].botId = item.bot?.id
                        document.nodes[idx].lunaUpdatedAtMs = Date().timeIntervalSince1970 * 1000
                        metadataChanged = true
                    }
                }
            case .sticky, .aiProgress:
                break
            }
        }

        var addedAny = false

        // 1. 增量补上新出现的活跃协同任务组
        for group in collabGroups where isActiveCollabGroup(group) {
            guard document.nodes.count < JSONCanvasDocument.maxNodes else { break }
            guard !coveredGroupIds.contains(group.id), !isGroupDismissed(group) else { continue }
            let pos = findOpenPosition(near: defaultInsertOrigin(), width: 320, height: 168)
            document.nodes.append(makeCollabGroupNode(group: group, at: pos))
            coveredGroupIds.insert(group.id)
            for m in group.items {
                coveredTaskIds.insert(m.id)
                if let th = m.threadId, !th.isEmpty { coveredThreadIds.insert(th) }
                if let cid = m.customCardId, !cid.isEmpty { coveredCardIds.insert(cid) }
            }
            addedAny = true
        }

        // 2. 增量补上新出现的活跃单任务卡（不重复已纳入协同组的子项，不重新加回用户主动移出的卡片）
        for item in boardItems where isActiveBoardItem(item) {
            guard document.nodes.count < JSONCanvasDocument.maxNodes else { break }
            let alreadyOnBoard =
                coveredTaskIds.contains(item.id) ||
                (item.threadId.map { !$0.isEmpty && coveredThreadIds.contains($0) } ?? false) ||
                (item.customCardId.map { !$0.isEmpty && coveredCardIds.contains($0) } ?? false)
            guard !alreadyOnBoard, !isItemDismissed(item) else { continue }
            let pos = findOpenPosition(near: defaultInsertOrigin(), width: 280, height: 156)
            document.nodes.append(makeTaskCardNode(item: item, at: pos))
            coveredTaskIds.insert(item.id)
            if let th = item.threadId, !th.isEmpty { coveredThreadIds.insert(th) }
            if let cid = item.customCardId, !cid.isEmpty { coveredCardIds.insert(cid) }
            addedAny = true
        }

        if addedAny {
            defaults.set(true, forKey: seededKey)
            schedulePersist(syncRemote: true)
            return true
        }
        if metadataChanged {
            schedulePersist(syncRemote: false)
        }
        return false
    }

    public func seedIfFirstOpen(boardItems: [LunaMausUnifiedBoardItem], collabGroups: [LunaBoardCollabGroup]) {
        guard document.nodes.isEmpty else {
            if !isStarterOnlyDocument() {
                defaults.set(true, forKey: seededKey)
            }
            return
        }
        let hasSeededBefore = defaults.bool(forKey: seededKey)
        if hasSeededBefore {
            return
        }

        var nodes: [JSONCanvasNode] = []
        var edges: [JSONCanvasEdge] = []

        // 优先把最新的 1 组协同任务组 + 前 4 张活跃任务卡整齐摆在画布中央
        let activeGroups = Array(collabGroups.prefix(1))
        let groupedItemIds = Set(activeGroups.flatMap { $0.items.map(\.id) })
        let activeItems = boardItems
            .filter { !groupedItemIds.contains($0.id) && ($0.column == .inProgress || $0.column == .inReview || $0.isWorking || $0.needsAttention) }
            .prefix(4)
        let fallbackItems = activeItems.isEmpty
            ? Array(boardItems.filter { !groupedItemIds.contains($0.id) && $0.column != .done }.prefix(4))
            : Array(activeItems)

        if let group = activeGroups.first {
            defaults.set(true, forKey: seededKey)
            let groupNode = makeCollabGroupNode(group: group, at: CGPoint(x: -160, y: -180))
            nodes.append(groupNode)
            for (idx, item) in fallbackItems.enumerated() {
                let col = idx % 2
                let row = idx / 2
                let pt = CGPoint(x: -310 + Double(col) * 320, y: 20 + Double(row) * 185)
                let itemNode = makeTaskCardNode(item: item, at: pt)
                nodes.append(itemNode)
                if idx == 0 {
                    edges.append(JSONCanvasEdge(fromNode: groupNode.id, toNode: itemNode.id))
                }
            }
        } else if !fallbackItems.isEmpty {
            defaults.set(true, forKey: seededKey)
            let count = fallbackItems.count
            let cols = count <= 2 ? count : 2
            let cardW: Double = 280
            let gapX: Double = 36
            let gapY: Double = 32
            let totalW = Double(cols) * cardW + Double(max(0, cols - 1)) * gapX
            for (idx, item) in fallbackItems.enumerated() {
                let col = idx % cols
                let row = idx / cols
                let x = -totalW / 2 + Double(col) * (cardW + gapX)
                let y = -130 + Double(row) * (156 + gapY)
                nodes.append(makeTaskCardNode(item: item, at: CGPoint(x: x, y: y)))
            }
        } else {
            // 看板为空时放 1 张可点按的暖黄便签，不永久锁死 seededKey，待真实任务到达后自动替换
            let starter = JSONCanvasNode(
                type: "text",
                x: -145,
                y: -85,
                width: 290,
                height: 160,
                color: LunaWhiteboardStickyTone.warm.obsidianColorCode,
                text: Self.starterStickyText,
                lunaKind: LunaWhiteboardNodeKind.sticky.rawValue,
                lunaStickyTone: LunaWhiteboardStickyTone.warm.rawValue,
                lunaUpdatedAtMs: Date().timeIntervalSince1970 * 1000
            )
            nodes.append(starter)
        }

        document = JSONCanvasDocument(nodes: nodes, edges: edges)
        schedulePersist(syncRemote: !isStarterOnlyDocument())
    }

    // MARK: - Mutations (All Undoable & Debounced)

    private func pushUndoSnapshot() {
        undoStack.append(document)
        if undoStack.count > 20 {
            undoStack.removeFirst(undoStack.count - 20)
        }
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        LunaHaptics.light()
        document = previous
        undoToast = nil
        schedulePersist(syncRemote: true)
    }

    @discardableResult
    public func addTaskCard(_ item: LunaMausUnifiedBoardItem, near center: CGPoint? = nil) -> JSONCanvasNode {
        if let existing = document.nodes.first(where: {
            $0.lunaTaskId == item.id ||
            (item.threadId?.isEmpty == false && $0.resolvedThreadId == item.threadId) ||
            (item.customCardId?.isEmpty == false && $0.resolvedCardId == item.customCardId)
        }) {
            showBanner("该任务卡已在白板上")
            return existing
        }
        guard document.nodes.count < JSONCanvasDocument.maxNodes else {
            showBanner("当前白板卡片已达上限（150 张），建议先整理或移除部分卡片", isWarning: true)
            return makeTaskCardNode(item: item, at: center ?? .zero)
        }
        pushUndoSnapshot()
        for key in boardRefKeys(for: item) { dismissedBoardRefs.remove(key) }
        persistDismissedRefs()
        let pos = findOpenPosition(near: center ?? defaultInsertOrigin(), width: 280, height: 156)
        let node = makeTaskCardNode(item: item, at: pos)
        document.nodes.append(node)
        LunaHaptics.light()
        schedulePersist(syncRemote: true)
        return node
    }

    @discardableResult
    public func addCollabGroup(_ group: LunaBoardCollabGroup, near center: CGPoint? = nil) -> JSONCanvasNode {
        if let existing = document.nodes.first(where: { $0.resolvedCollabGroupId == group.id }) {
            showBanner("该任务卡已在白板上")
            return existing
        }
        guard document.nodes.count < JSONCanvasDocument.maxNodes else {
            showBanner("当前白板卡片已达上限（150 张），建议先整理或移除部分卡片", isWarning: true)
            return makeCollabGroupNode(group: group, at: center ?? .zero)
        }
        pushUndoSnapshot()
        dismissedBoardRefs.remove("group:\(group.id)")
        persistDismissedRefs()
        let pos = findOpenPosition(near: center ?? defaultInsertOrigin(), width: 320, height: 168)
        let node = makeCollabGroupNode(group: group, at: pos)
        document.nodes.append(node)
        LunaHaptics.light()
        schedulePersist(syncRemote: true)
        return node
    }

    @discardableResult
    public func addStickyNote(text: String, tone: LunaWhiteboardStickyTone, near center: CGPoint? = nil) -> JSONCanvasNode {
        pushUndoSnapshot()
        let pos = findOpenPosition(near: center ?? defaultInsertOrigin(), width: 250, height: 156)
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let node = JSONCanvasNode(
            type: "text",
            x: pos.x,
            y: pos.y,
            width: 250,
            height: 156,
            color: tone.obsidianColorCode,
            text: clean.isEmpty ? "新想法" : clean,
            lunaKind: LunaWhiteboardNodeKind.sticky.rawValue,
            lunaStickyTone: tone.rawValue,
            lunaUpdatedAtMs: Date().timeIntervalSince1970 * 1000
        )
        document.nodes.append(node)
        LunaHaptics.light()
        schedulePersist(syncRemote: true)
        return node
    }

    public func updateStickyNote(id: String, text: String, tone: LunaWhiteboardStickyTone) {
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        document.nodes[idx].text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        document.nodes[idx].lunaStickyTone = tone.rawValue
        document.nodes[idx].color = tone.obsidianColorCode
        document.nodes[idx].lunaUpdatedAtMs = Date().timeIntervalSince1970 * 1000
        schedulePersist(syncRemote: true)
    }

    public func moveNode(id: String, to origin: CGPoint) {
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        let oldX = document.nodes[idx].x
        let oldY = document.nodes[idx].y
        guard abs(oldX - origin.x) > 1 || abs(oldY - origin.y) > 1 else { return }
        pushUndoSnapshot()
        document.nodes[idx].x = origin.x.rounded()
        document.nodes[idx].y = origin.y.rounded()
        document.nodes[idx].clampCoordinates()
        document.nodes[idx].lunaUpdatedAtMs = Date().timeIntervalSince1970 * 1000
        schedulePersist(syncRemote: true)
    }

    /// 仅移出白板，绝不误删看板里的真实任务
    public func removeNode(id: String) {
        guard let node = document.nodes.first(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        let refs = boardRefKeys(for: node)
        if !refs.isEmpty {
            dismissedBoardRefs.formUnion(refs)
            persistDismissedRefs()
        }
        document.nodes.removeAll { $0.id == id }
        document.edges.removeAll { $0.fromNode == id || $0.toNode == id }
        let msg = node.resolvedKind == .sticky ? "已移除便签" : "已移出白板（原任务保留）"
        showUndoToast(msg)
        schedulePersist(syncRemote: true)
    }

    public func addEdge(from sourceId: String, to targetId: String, label: String? = nil) {
        guard sourceId != targetId else { return }
        guard document.nodes.contains(where: { $0.id == sourceId }),
              document.nodes.contains(where: { $0.id == targetId }) else { return }
        if document.edges.contains(where: { $0.fromNode == sourceId && $0.toNode == targetId }) {
            showBanner("这两张卡片已经连好了")
            return
        }
        guard document.edges.count < JSONCanvasDocument.maxEdges else {
            showBanner("连线数量已达上限", isWarning: true)
            return
        }
        pushUndoSnapshot()
        let edge = JSONCanvasEdge(
            fromNode: sourceId,
            fromEnd: "none",
            toNode: targetId,
            toEnd: "arrow",
            label: label?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        document.edges.append(edge)
        LunaHaptics.selection()
        schedulePersist(syncRemote: true)
    }

    public func updateEdgeLabel(id: String, label: String) {
        guard let idx = document.edges.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        document.edges[idx].label = clean.isEmpty ? nil : String(clean.prefix(16))
        schedulePersist(syncRemote: true)
    }

    public func removeEdge(id: String) {
        guard document.edges.contains(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        document.edges.removeAll { $0.id == id }
        showUndoToast("已移除连线")
        schedulePersist(syncRemote: true)
    }

    public func clearCanvas() {
        guard !document.nodes.isEmpty else { return }
        pushUndoSnapshot()
        for node in document.nodes {
            dismissedBoardRefs.formUnion(boardRefKeys(for: node))
        }
        persistDismissedRefs()
        document = JSONCanvasDocument()
        showUndoToast("已清空画布")
        schedulePersist(syncRemote: true)
    }

    /// 一键自动整理排版（按协同总卡 -> 任务卡 -> 便签分排整齐排列，零重叠）
    public func autoArrange(boardItems: [LunaMausUnifiedBoardItem]) {
        guard !document.nodes.isEmpty else { return }
        pushUndoSnapshot()
        let itemMap = Dictionary(uniqueKeysWithValues: boardItems.map { ($0.id, $0) })

        let groups = document.nodes.filter { $0.resolvedKind == .collabGroup }
        let tasks = document.nodes.filter { $0.resolvedKind == .taskCard }.sorted { a, b in
            let ca = a.lunaTaskId.flatMap { itemMap[$0]?.column } ?? .todo
            let cb = b.lunaTaskId.flatMap { itemMap[$0]?.column } ?? .todo
            let order: [LunaMausBoardColumn: Int] = [.inProgress: 0, .inReview: 1, .todo: 2, .done: 3]
            return (order[ca] ?? 9) < (order[cb] ?? 9)
        }
        let stickies = document.nodes.filter { $0.resolvedKind == .sticky || $0.resolvedKind == .aiProgress }

        var cursorY: Double = -260
        let gapX: Double = 36
        let gapY: Double = 32

        func layoutRow(_ list: [JSONCanvasNode], maxPerRow: Int) {
            guard !list.isEmpty else { return }
            var idx = 0
            while idx < list.count {
                let slice = Array(list[idx..<min(idx + maxPerRow, list.count)])
                let totalW = slice.reduce(0.0) { $0 + $1.width } + Double(max(0, slice.count - 1)) * gapX
                var x = -totalW / 2
                var maxH: Double = 0
                for node in slice {
                    if let targetIdx = document.nodes.firstIndex(where: { $0.id == node.id }) {
                        document.nodes[targetIdx].x = x.rounded()
                        document.nodes[targetIdx].y = cursorY.rounded()
                    }
                    x += node.width + gapX
                    maxH = max(maxH, node.height)
                }
                cursorY += maxH + gapY
                idx += maxPerRow
            }
        }

        layoutRow(groups, maxPerRow: 2)
        layoutRow(tasks, maxPerRow: 3)
        layoutRow(stickies, maxPerRow: 3)

        LunaHaptics.selection()
        showBanner("已按类型自动整理排布")
        schedulePersist(syncRemote: true)
    }

    // MARK: - AI Dispatch Live Card

    @discardableResult
    public func spawnAIProgressCard(
        nearSelectedIds selectedIds: Set<String>,
        botName: String,
        intent: LunaWhiteboardAIDispatchIntent
    ) -> JSONCanvasNode {
        let selectedNodes = document.nodes.filter { selectedIds.contains($0.id) }
        let anchorRect: CGRect = {
            guard let first = selectedNodes.first else { return CGRect(x: -140, y: -80, width: 280, height: 160) }
            return selectedNodes.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        }()
        let pos = CGPoint(x: anchorRect.maxX + 48, y: anchorRect.minY)
        let statusLine = "\(botName)正在\(intent == .splitAndAssign ? "整理并派单" : (intent == .clarifyPlan ? "理清方案" : "汇总进展"))…"
        let node = JSONCanvasNode(
            type: "text",
            x: pos.x,
            y: pos.y,
            width: 272,
            height: 126,
            color: "5",
            text: statusLine,
            lunaKind: LunaWhiteboardNodeKind.aiProgress.rawValue,
            lunaStickyTone: LunaWhiteboardStickyTone.accent.rawValue,
            lunaUpdatedAtMs: Date().timeIntervalSince1970 * 1000
        )
        document.nodes.append(node)
        if let anchorNode = selectedNodes.max(by: { $0.x < $1.x }) {
            document.edges.append(JSONCanvasEdge(
                fromNode: anchorNode.id,
                fromEnd: "none",
                toNode: node.id,
                toEnd: "arrow",
                label: intent.title
            ))
        }
        schedulePersist(syncRemote: true)
        return node
    }

    public func updateAIProgressCard(id: String, text: String, convertToSticky: Bool = false) {
        guard let idx = document.nodes.firstIndex(where: { $0.id == id }) else { return }
        document.nodes[idx].text = text
        if convertToSticky {
            document.nodes[idx].lunaKind = LunaWhiteboardNodeKind.sticky.rawValue
            document.nodes[idx].lunaStickyTone = LunaWhiteboardStickyTone.accent.rawValue
        }
        document.nodes[idx].lunaUpdatedAtMs = Date().timeIntervalSince1970 * 1000
        schedulePersist(syncRemote: true)
    }

    // MARK: - Dispatch Prompt Builder

    public func buildAIDispatchPrompt(
        selectedIds: Set<String>,
        intent: LunaWhiteboardAIDispatchIntent,
        extraNote: String,
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup]
    ) -> String {
        let itemMap = Dictionary(uniqueKeysWithValues: boardItems.map { ($0.id, $0) })
        let groupMap = Dictionary(uniqueKeysWithValues: collabGroups.map { ($0.id, $0) })
        let selectedNodes = document.nodes.filter { selectedIds.contains($0.id) }
        let nodeById = Dictionary(uniqueKeysWithValues: selectedNodes.map { ($0.id, $0) })
        let relevantEdges = document.edges.filter { selectedIds.contains($0.fromNode) && selectedIds.contains($0.toNode) }

        var lines: [String] = []
        lines.append("【白板圈选指令 · \(intent.title)】")
        let cleanExtra = extraNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanExtra.isEmpty {
            lines.append("补充要求：\(cleanExtra)")
        }
        lines.append("")
        lines.append("已圈选内容（共 \(selectedNodes.count) 项）：")
        for (idx, node) in selectedNodes.enumerated() {
            switch node.resolvedKind {
            case .taskCard:
                if let tid = node.lunaTaskId, let item = itemMap[tid] {
                    let botLabel = item.bot?.name ?? "未指派"
                    lines.append("\(idx + 1). [任务卡] \(item.title)（状态：\(item.column.label)，负责：\(botLabel)）")
                } else {
                    lines.append("\(idx + 1). [任务卡] \(node.text ?? "任务")")
                }
            case .collabGroup:
                if let gid = node.resolvedCollabGroupId, let grp = groupMap[gid] {
                    lines.append("\(idx + 1). [多人协作] \(grp.title)（\(grp.summaryLine)）")
                } else {
                    lines.append("\(idx + 1). [多人协作] \(node.text ?? "进行中的任务")")
                }
            case .sticky, .aiProgress:
                let tone = node.resolvedStickyTone.label
                lines.append("\(idx + 1). [便签·\(tone)] \(node.text ?? "")")
            }
        }
        if !relevantEdges.isEmpty {
            lines.append("")
            lines.append("卡片连线关系：")
            for edge in relevantEdges {
                let fromTitle = shortNodeTitle(nodeById[edge.fromNode], itemMap: itemMap, groupMap: groupMap)
                let toTitle = shortNodeTitle(nodeById[edge.toNode], itemMap: itemMap, groupMap: groupMap)
                if let lbl = edge.label, !lbl.isEmpty {
                    lines.append("- \(fromTitle) --(\(lbl))--> \(toTitle)")
                } else {
                    lines.append("- \(fromTitle) --> \(toTitle)")
                }
            }
        }
        lines.append("")
        switch intent {
        case .splitAndAssign:
            lines.append("请结合以上卡片和先后关系，直接拆成清晰可执行的子任务并派给合适专员开始推进，完成后汇报分工与结果。")
        case .clarifyPlan:
            lines.append("请结合以上卡片和先后关系，帮我理清整体方案、关键取舍和下一步行动清单，用简洁大白话输出。")
        case .summarizeProgress:
            lines.append("请把以上任务的最新进展、卡点和下一步浓缩成极简摘要汇报给我。")
        }
        return lines.joined(separator: "\n")
    }

    private func shortNodeTitle(
        _ node: JSONCanvasNode?,
        itemMap: [String: LunaMausUnifiedBoardItem],
        groupMap: [String: LunaBoardCollabGroup]
    ) -> String {
        guard let node else { return "卡片" }
        if let tid = node.lunaTaskId, let item = itemMap[tid] { return item.title }
        if let gid = node.resolvedCollabGroupId, let grp = groupMap[gid] { return grp.title }
        let raw = (node.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "便签" : String(raw.prefix(24))
    }

    // MARK: - Persistence & Server Sync (/api/whiteboards)

    private func schedulePersist(syncRemote: Bool) {
        localUpdatedAtMs = Date().timeIntervalSince1970 * 1000
        defaults.set(localUpdatedAtMs, forKey: updatedAtKey)
        let snapshot = document
        let targetURL = localCanvasURL
        persistGeneration &+= 1
        let gen = persistGeneration
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { [weak self] in
            defer {
                if let self, self.persistGeneration == gen {
                    self.debouncedSaveTask = nil
                }
            }
            // Local save quickly so app backgrounding never loses edits
            try? await DiskCache.shared.save(snapshot, to: targetURL)
            guard syncRemote else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.pushToServer(snapshot)
        }
    }

    public func pullFromServerIfPossible() async {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured else {
            syncState = .offlineLocal
            return
        }
        syncState = .syncing
        do {
            let res = try await APIClient.shared.getDataWithCache(
                baseURL: maus.baseURL,
                token: maus.resolvedToken,
                path: "/api/whiteboards/\(boardId)",
                timeout: 10,
                coalesce: true,
                useETagCache: false
            )
            if let env = try? LunaJSON.decoder.decode(WhiteboardServerEnvelope.self, from: res.data),
               var remoteDoc = env.resolvedDocument {
                remoteDoc.sanitize()
                let remoteTs = env.resolvedUpdatedAtMs
                let shouldAccept = LunaWhiteboardSyncPolicy.shouldAcceptRemoteDocument(
                    localNodesCount: document.nodes.count,
                    localUpdatedAtMs: localUpdatedAtMs,
                    lastServerRevision: lastServerRevision,
                    remoteNodesCount: remoteDoc.nodes.count,
                    remoteUpdatedAtMs: remoteTs,
                    remoteRevision: env.revision,
                    hasPendingLocalSave: debouncedSaveTask != nil
                )
                if shouldAccept {
                    document = remoteDoc
                    localUpdatedAtMs = max(localUpdatedAtMs, remoteTs)
                    defaults.set(localUpdatedAtMs, forKey: updatedAtKey)
                    if let rev = env.revision, !rev.isEmpty {
                        lastServerRevision = rev
                        defaults.set(rev, forKey: serverRevisionKey)
                    }
                    try? await DiskCache.shared.save(remoteDoc, to: localCanvasURL)
                }
                lastServerSyncAt = Date()
                syncState = .synced(lastServerSyncAt)
            } else {
                syncState = .offlineLocal
            }
        } catch {
            syncState = .offlineLocal
        }
    }

    private func pushToServer(_ doc: JSONCanvasDocument) async {
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured else {
            syncState = .offlineLocal
            return
        }
        syncState = .syncing
        struct Payload: Encodable {
            let canvas: JSONCanvasDocument
        }
        do {
            let payload = Payload(canvas: doc)
            let body = try LunaJSON.compactSortedEncoder.encode(payload)
            let (respData, resp) = try await APIClient.shared.sendRawJSON(
                baseURL: maus.baseURL,
                token: maus.resolvedToken,
                path: "/api/whiteboards/\(boardId)",
                method: "PUT",
                bodyData: body,
                timeout: 12
            )
            if (200...299).contains(resp.statusCode) {
                if let env = try? LunaJSON.decoder.decode(WhiteboardServerEnvelope.self, from: respData) {
                    let serverMs = env.resolvedUpdatedAtMs
                    if serverMs > localUpdatedAtMs {
                        localUpdatedAtMs = serverMs
                        defaults.set(localUpdatedAtMs, forKey: updatedAtKey)
                    }
                    if let rev = env.revision, !rev.isEmpty {
                        lastServerRevision = rev
                        defaults.set(rev, forKey: serverRevisionKey)
                    }
                }
                lastServerSyncAt = Date()
                syncState = .synced(lastServerSyncAt)
            } else {
                syncState = .offlineLocal
            }
        } catch {
            syncState = .offlineLocal
        }
    }

    // MARK: - Node Factories & Helpers

    private func makeTaskCardNode(item: LunaMausUnifiedBoardItem, at origin: CGPoint) -> JSONCanvasNode {
        let botName = item.bot?.name ?? "未指派"
        let mdFallback = "### \(item.title)\n- 状态：\(item.column.label)\n- 负责：\(botName)"
        let colorCode: String? = {
            switch item.column {
            case .inProgress: return "5"
            case .inReview: return "2"
            case .done: return "4"
            case .todo: return nil
            }
        }()
        return JSONCanvasNode(
            type: "text",
            x: origin.x.rounded(),
            y: origin.y.rounded(),
            width: 280,
            height: 156,
            color: colorCode,
            text: mdFallback,
            lunaKind: LunaWhiteboardNodeKind.taskCard.rawValue,
            lunaTaskId: item.id,
            threadId: item.threadId,
            cardId: item.customCardId,
            botId: item.bot?.id,
            lunaUpdatedAtMs: Date().timeIntervalSince1970 * 1000
        )
    }

    private func makeCollabGroupNode(group: LunaBoardCollabGroup, at origin: CGPoint) -> JSONCanvasNode {
        let mdFallback = "### \(group.title)\n\(group.summaryLine)"
        return JSONCanvasNode(
            type: "text",
            x: origin.x.rounded(),
            y: origin.y.rounded(),
            width: 320,
            height: 168,
            color: "6",
            text: mdFallback,
            lunaKind: LunaWhiteboardNodeKind.collabGroup.rawValue,
            collabGroupId: group.id,
            lunaUpdatedAtMs: Date().timeIntervalSince1970 * 1000
        )
    }

    private func defaultInsertOrigin() -> CGPoint {
        if let bounds = document.contentBoundingRect {
            return CGPoint(x: bounds.midX - 130, y: bounds.maxY + 36)
        }
        return CGPoint(x: -130, y: -80)
    }

    private func findOpenPosition(near target: CGPoint, width: Double, height: Double) -> CGPoint {
        var candidate = CGPoint(x: target.x.rounded(), y: target.y.rounded())
        for _ in 0..<18 {
            let candidateRect = CGRect(x: candidate.x, y: candidate.y, width: width, height: height).insetBy(dx: -12, dy: -12)
            let overlaps = document.nodes.contains { $0.rect.intersects(candidateRect) }
            if !overlaps { return candidate }
            candidate.x += 36
            candidate.y += 32
        }
        return candidate
    }

    private func showUndoToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(LunaMotion.snappy) {
            undoToast = LunaWhiteboardUndoToast(message: message)
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.undoToast = nil
                }
            }
        }
    }

    public func showBanner(_ text: String, isWarning: Bool = false) {
        bannerDismissTask?.cancel()
        withAnimation(LunaMotion.snappy) {
            statusBanner = (text, isWarning)
        }
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.statusBanner = nil
                }
            }
        }
    }
}
