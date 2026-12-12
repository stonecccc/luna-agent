import Foundation
import SwiftUI

// MARK: - Obsidian JSON Canvas 1.0 Standard Models (100% Spec Compatible)

public enum LunaWhiteboardStickyTone: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case warm = "warm"       // 想法暖黄 (Obsidian color "3")
    case accent = "accent"   // 重点苹果蓝 (Obsidian color "5")
    case risk = "risk"       // 风险提醒红 (Obsidian color "1")

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .warm: return "想法"
        case .accent: return "重点"
        case .risk: return "提醒"
        }
    }

    public var obsidianColorCode: String {
        switch self {
        case .warm: return "3"
        case .accent: return "5"
        case .risk: return "1"
        }
    }

    public var background: Color {
        switch self {
        case .warm: return Color.lunaDynamic(light: 0xFFF6D6, dark: 0x352E18)
        case .accent: return Color.lunaDynamic(light: 0xE2F0FF, dark: 0x16293E)
        case .risk: return Color.lunaDynamic(light: 0xFFE5E3, dark: 0x3B1D1F)
        }
    }

    public var border: Color {
        switch self {
        case .warm: return Color.lunaDynamic(light: 0xE6C465, dark: 0x7D6726)
        case .accent: return Color.lunaDynamic(light: 0x6BB0F5, dark: 0x2F669E)
        case .risk: return Color.lunaDynamic(light: 0xF08B86, dark: 0x8F3A3A)
        }
    }

    public var dotColor: Color {
        switch self {
        case .warm: return Color.lunaDynamic(light: 0xD49A00, dark: 0xFFD60A)
        case .accent: return LunaColors.accent
        case .risk: return LunaColors.danger
        }
    }

    public static func from(obsidianColor: String?) -> LunaWhiteboardStickyTone {
        switch obsidianColor?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "1", "red": return .risk
        case "5", "4", "blue", "cyan": return .accent
        default: return .warm
        }
    }
}

public enum LunaWhiteboardNodeKind: String, Codable, Hashable, Sendable {
    case sticky = "sticky_note"
    case taskCard = "board_item"
    case collabGroup = "collab_group"
    case aiProgress = "ai_progress"

    public static func from(raw: String?) -> LunaWhiteboardNodeKind? {
        switch raw {
        case "sticky_note", "sticky": return .sticky
        case "board_item", "taskCard": return .taskCard
        case "collab_group", "collabGroup": return .collabGroup
        case "ai_progress", "aiProgress": return .aiProgress
        default: return nil
        }
    }
}

public enum LunaWhiteboardAIDispatchIntent: String, CaseIterable, Identifiable, Sendable {
    case splitAndAssign = "split_and_assign"
    case clarifyPlan = "clarify_plan"
    case summarizeProgress = "summarize_progress"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .splitAndAssign: return "拆成任务派下去"
        case .clarifyPlan: return "帮我理清方案"
        case .summarizeProgress: return "汇总当前进展"
        }
    }

    public var subtitle: String {
        switch self {
        case .splitAndAssign: return "按卡片与连线顺序拆解执行，直接派给合适专员"
        case .clarifyPlan: return "梳理因果与取舍，输出清晰可落地的行动方案"
        case .summarizeProgress: return "把选中任务和想法浓缩成一句话现状与下一步"
        }
    }

    public var systemImage: String {
        switch self {
        case .splitAndAssign: return "paperplane.fill"
        case .clarifyPlan: return "sparkles"
        case .summarizeProgress: return "text.badge.checkmark"
        }
    }

    public var isRecommended: Bool { self == .splitAndAssign }
}

public struct JSONCanvasNode: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var type: String // "text" | "file" | "link" | "group"
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var color: String?
    public var text: String?
    public var file: String?
    public var subpath: String?
    public var url: String?
    public var label: String?
    public var background: String?
    public var backgroundStyle: String?

    // Luna optional metadata (aligned with /api/whiteboards contract & ignored safely by Obsidian)
    public var lunaKind: String?
    public var lunaTaskId: String?
    public var threadId: String?
    public var cardId: String?
    public var botId: String?
    public var collabGroupId: String?
    public var lunaThreadId: String?
    public var lunaCardId: String?
    public var lunaBotId: String?
    public var lunaCollabGroupId: String?
    public var lunaStickyTone: String?
    public var lunaUpdatedAtMs: Double?

    public init(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased(),
        type: String = "text",
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        color: String? = nil,
        text: String? = nil,
        file: String? = nil,
        subpath: String? = nil,
        url: String? = nil,
        label: String? = nil,
        background: String? = nil,
        backgroundStyle: String? = nil,
        lunaKind: String? = nil,
        lunaTaskId: String? = nil,
        threadId: String? = nil,
        cardId: String? = nil,
        botId: String? = nil,
        collabGroupId: String? = nil,
        lunaThreadId: String? = nil,
        lunaCardId: String? = nil,
        lunaBotId: String? = nil,
        lunaCollabGroupId: String? = nil,
        lunaStickyTone: String? = nil,
        lunaUpdatedAtMs: Double? = nil
    ) {
        self.id = id
        self.type = type
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.color = color
        self.text = type == "text" ? (text ?? "") : text
        self.file = file
        self.subpath = subpath
        self.url = url
        self.label = label
        self.background = background
        self.backgroundStyle = backgroundStyle
        self.lunaKind = lunaKind
        self.lunaTaskId = lunaTaskId
        self.threadId = threadId ?? lunaThreadId
        self.cardId = cardId ?? lunaCardId
        self.botId = botId ?? lunaBotId
        self.collabGroupId = collabGroupId ?? lunaCollabGroupId
        self.lunaThreadId = lunaThreadId
        self.lunaCardId = lunaCardId
        self.lunaBotId = lunaBotId
        self.lunaCollabGroupId = lunaCollabGroupId
        self.lunaStickyTone = lunaStickyTone
        self.lunaUpdatedAtMs = lunaUpdatedAtMs
    }

    public var resolvedThreadId: String? { threadId ?? lunaThreadId }
    public var resolvedCardId: String? { cardId ?? lunaCardId }
    public var resolvedBotId: String? { botId ?? lunaBotId }
    public var resolvedCollabGroupId: String? { collabGroupId ?? lunaCollabGroupId }

    public var resolvedKind: LunaWhiteboardNodeKind {
        if let kind = LunaWhiteboardNodeKind.from(raw: lunaKind) {
            return kind
        }
        if let gid = resolvedCollabGroupId, !gid.isEmpty { return .collabGroup }
        if (lunaTaskId?.isEmpty == false) || (resolvedThreadId?.isEmpty == false) || (resolvedCardId?.isEmpty == false) {
            return .taskCard
        }
        return .sticky
    }

    public var resolvedStickyTone: LunaWhiteboardStickyTone {
        if let raw = lunaStickyTone, let tone = LunaWhiteboardStickyTone(rawValue: raw) {
            return tone
        }
        return LunaWhiteboardStickyTone.from(obsidianColor: color)
    }

    public var rect: CGRect {
        CGRect(x: x, y: y, width: max(120, width), height: max(80, height))
    }

    public var center: CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    public mutating func clampCoordinates() {
        let limit: Double = 20000
        x = min(max(x, -limit), limit)
        y = min(max(y, -limit), limit)
        width = min(max(width, 140), 1200)
        height = min(max(height, 84), 900)
    }
}

public struct JSONCanvasEdge: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var fromNode: String
    public var fromSide: String?
    public var fromEnd: String?
    public var toNode: String
    public var toSide: String?
    public var toEnd: String?
    public var color: String?
    public var label: String?

    public init(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased(),
        fromNode: String,
        fromSide: String? = nil,
        fromEnd: String? = "none",
        toNode: String,
        toSide: String? = nil,
        toEnd: String? = "arrow",
        color: String? = nil,
        label: String? = nil
    ) {
        self.id = id
        self.fromNode = fromNode
        self.fromSide = fromSide
        self.fromEnd = fromEnd
        self.toNode = toNode
        self.toSide = toSide
        self.toEnd = toEnd
        self.color = color
        self.label = label
    }
}

public struct JSONCanvasDocument: Codable, Hashable, Sendable {
    public static var maxNodes: Int { LunaUIConfigStore.shared.current.board.maxNodes }
    public static var maxEdges: Int { LunaUIConfigStore.shared.current.board.maxEdges }

    public var nodes: [JSONCanvasNode]
    public var edges: [JSONCanvasEdge]

    public init(nodes: [JSONCanvasNode] = [], edges: [JSONCanvasEdge] = []) {
        self.nodes = nodes
        self.edges = edges
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decodeIfPresent([JSONCanvasNode].self, forKey: .nodes) ?? []
        edges = try c.decodeIfPresent([JSONCanvasEdge].self, forKey: .edges) ?? []
    }

    public var contentBoundingRect: CGRect? {
        guard let first = nodes.first else { return nil }
        var union = first.rect
        for node in nodes.dropFirst() {
            union = union.union(node.rect)
        }
        return union
    }

    public mutating func sanitize() {
        if nodes.count > Self.maxNodes {
            nodes = Array(nodes.prefix(Self.maxNodes))
        }
        for idx in nodes.indices {
            nodes[idx].clampCoordinates()
        }
        let validIds = Set(nodes.map(\.id))
        edges = edges.filter { validIds.contains($0.fromNode) && validIds.contains($0.toNode) && $0.fromNode != $0.toNode }
        if edges.count > Self.maxEdges {
            edges = Array(edges.prefix(Self.maxEdges))
        }
    }
}

// MARK: - Canvas Geometry Helpers

public enum LunaWhiteboardGeometry {
    /// Logical world origin offset inside the scrollable surface (4400 x 3200)
    public static let surfaceWidth: CGFloat = 4400
    public static let surfaceHeight: CGFloat = 3200
    public static let worldOrigin = CGPoint(x: surfaceWidth / 2, y: surfaceHeight / 2)

    public static func surfacePoint(fromWorld pt: CGPoint) -> CGPoint {
        CGPoint(x: pt.x + worldOrigin.x, y: pt.y + worldOrigin.y)
    }

    public static func worldPoint(fromSurface pt: CGPoint) -> CGPoint {
        CGPoint(x: pt.x - worldOrigin.x, y: pt.y - worldOrigin.y)
    }

    public static func surfaceRect(fromWorld rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x + worldOrigin.x,
            y: rect.origin.y + worldOrigin.y,
            width: rect.width,
            height: rect.height
        )
    }

    /// Picks the cleanest edge anchor points on source & target card perimeters.
    public static func bestAnchors(from source: CGRect, to target: CGRect) -> (start: CGPoint, end: CGPoint, startSide: String, endSide: String) {
        let dx = target.midX - source.midX
        let dy = target.midY - source.midY
        if abs(dx) >= abs(dy) {
            if dx >= 0 {
                return (
                    CGPoint(x: source.maxX, y: source.midY),
                    CGPoint(x: target.minX, y: target.midY),
                    "right", "left"
                )
            } else {
                return (
                    CGPoint(x: source.minX, y: source.midY),
                    CGPoint(x: target.maxX, y: target.midY),
                    "left", "right"
                )
            }
        } else {
            if dy >= 0 {
                return (
                    CGPoint(x: source.midX, y: source.maxY),
                    CGPoint(x: target.midX, y: target.minY),
                    "bottom", "top"
                )
            } else {
                return (
                    CGPoint(x: source.midX, y: source.minY),
                    CGPoint(x: target.midX, y: target.maxY),
                    "top", "bottom"
                )
            }
        }
    }

    public static func bezierControlPoints(start: CGPoint, end: CGPoint, startSide: String, endSide: String) -> (c1: CGPoint, c2: CGPoint) {
        let dist = hypot(end.x - start.x, end.y - start.y)
        let offset = min(max(dist * 0.34, 36), 140)
        func offsetPoint(_ p: CGPoint, side: String) -> CGPoint {
            switch side {
            case "right": return CGPoint(x: p.x + offset, y: p.y)
            case "left": return CGPoint(x: p.x - offset, y: p.y)
            case "bottom": return CGPoint(x: p.x, y: p.y + offset)
            default: return CGPoint(x: p.x, y: p.y - offset)
            }
        }
        return (offsetPoint(start, side: startSide), offsetPoint(end, side: endSide))
    }
}
