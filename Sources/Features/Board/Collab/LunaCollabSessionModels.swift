import Foundation
import Observation
import SwiftUI

// MARK: - 协同任务组共享会话 · 服务端单流聚合与交付物契约模型（Phase 2）

public struct LunaCollabOrchestratorInfo: Codable, Hashable, Sendable {
    public var botId: String?
    public var botName: String?
    public var threadId: String?
}

public struct LunaCollabSummaryDTO: Codable, Hashable, Sendable {
    public var totalMembers: Int?
    public var distinctSpecialists: Int?
    public var workingCount: Int?
    public var completedCount: Int?
    public var blockedCount: Int?
    public var interruptedCount: Int?
    public var idleCount: Int?
    public var overallState: String?
    public var statusText: String?
    public var mergedProgressText: String?
    public var filteredNoiseCount: Int?
}

public struct LunaCollabMemberDTO: Codable, Hashable, Sendable {
    public var threadId: String?
    public var botId: String?
    public var botName: String?
    public var shortName: String?
    public var avatarUrl: String?
    public var isOrchestrator: Bool?
    public var taskTitle: String?
    public var state: String?
    public var statusTone: String?
    public var statusLabel: String?
    public var activitySummary: String?
    public var isInterrupted: Bool?
    public var interruptionReason: String?
    public var hasPendingAction: Bool?
    public var unreadCount: Int?
    public var messageCount: Int?
    public var updatedAtMs: Double?
}

public struct LunaCollabInlineDocDTO: Codable, Hashable, Sendable, Identifiable {
    public var title: String?
    public var fileName: String?
    public var relativePath: String?
    public var summary: String?
    public var contentUrl: String?

    public var id: String {
        let key = contentUrl ?? relativePath ?? fileName ?? title ?? UUID().uuidString
        return key
    }

    public var resolvedTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let f = (fileName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return f.isEmpty ? "交付文档" : f
    }
}

public struct LunaCollabMessageDTO: Codable, Hashable, Sendable {
    public var id: String?
    public var threadId: String?
    public var botId: String?
    public var botName: String?
    public var shortName: String?
    public var isOrchestrator: Bool?
    public var senderType: String?
    public var role: String?
    public var kind: String?
    public var at: Double?
    public var stageBadge: String?
    public var collapsedStepsCount: Int?
    public var isPendingAction: Bool?
    public var inlineDocs: [LunaCollabInlineDocDTO]?
    public var message: LunaMausMessage?
}

public struct LunaCollabArtifactItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var source: String?
    public var title: String?
    public var fileName: String?
    public var ext: String?
    public var mimeType: String?
    public var sizeBytes: Int?
    public var updatedAt: String?
    public var updatedAtMs: Double?
    public var summary: String?
    public var relativePath: String?
    public var contentUrl: String?
    public var threadId: String?
    public var botName: String?

    public var resolvedTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let f = (fileName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return f.isEmpty ? "交付文档" : f
    }

    public var resolvedFileName: String {
        let f = (fileName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !f.isEmpty { return f }
        if let rel = relativePath, !rel.isEmpty {
            return (rel as NSString).lastPathComponent
        }
        return resolvedTitle
    }

    public var isMarkdownLike: Bool {
        let lowerExt = (ext ?? "").lowercased()
        if [".md", ".markdown", ".txt", ".json", "md", "markdown", "txt", "json"].contains(lowerExt) {
            return true
        }
        return LunaMarkdownDocumentDetector.isMarkdownFile(name: fileName ?? title, mimeType: mimeType, urlOrPath: contentUrl ?? relativePath)
    }

    public var isImageLike: Bool {
        if let mime = mimeType?.lowercased(), mime.hasPrefix("image/") { return true }
        let lowerExt = (ext ?? "").lowercased()
        if [".png", ".jpg", ".jpeg", ".webp", ".gif", ".heic", ".bmp", "png", "jpg", "jpeg", "webp", "gif", "heic", "bmp"].contains(lowerExt) {
            return true
        }
        let candidate = (fileName ?? contentUrl ?? relativePath ?? "").lowercased()
        return [".png", ".jpg", ".jpeg", ".webp", ".gif", ".heic"].contains { candidate.hasSuffix($0) }
    }

    public var isExternalWebLink: Bool {
        guard !isMarkdownLike && !isImageLike else { return false }
        guard let raw = contentUrl?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return (raw.hasPrefix("http://") || raw.hasPrefix("https://")) && !raw.contains("/api/collab-groups/")
    }

    public var sourceLabel: String {
        switch (source ?? "").lowercased() {
        case "blackboard": return "交付文档"
        case "message_attachment": return "会话附件"
        case "message_link": return "引用文档"
        default: return "产出文档"
        }
    }
}

// MARK: - Phase B 可选协作流转契约模型（服务端扩展后优先采用，缺省自动降级本地推导）

public struct LunaCollabFlowStageDTO: Codable, Hashable, Sendable {
    public var stageIndex: Int?
    public var label: String?
    public var mode: String?
    public var memberThreadIds: [String]?
}

public struct LunaCollabHandoffDTO: Codable, Hashable, Sendable {
    public var id: String?
    public var kind: String?
    public var fromBotName: String?
    public var toBotName: String?
    public var artifactTitle: String?
    public var artifactId: String?
    public var summary: String?
    public var atMs: Double?
}

public struct LunaCollabMemberStepDTO: Codable, Hashable, Sendable {
    public var title: String?
    public var isDone: Bool?
    public var atMs: Double?
}

public struct LunaCollabMemberExtraDTO: Codable, Hashable, Sendable {
    public var liveActionText: String?
    public var recentSteps: [LunaCollabMemberStepDTO]?
    public var consultNote: String?
}

public struct LunaCollabImagePreviewRequest: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let botName: String?
}

public struct LunaCollabArtifactsEnvelope: Codable, Hashable, Sendable {
    public var ok: Bool?
    public var groupKey: String?
    public var title: String?
    public var generatedAt: String?
    public var collabDir: String?
    public var collabPath: String?
    public var totalCount: Int?
    public var items: [LunaCollabArtifactItem]?
}

public struct LunaCollabFeedResponse: Codable, Hashable, Sendable {
    public var ok: Bool?
    public var groupKey: String?
    public var title: String?
    public var mode: String?
    public var generatedAt: String?
    public var generatedAtMs: Double?
    public var latestMessageAt: Double?
    public var hasMore: Bool?
    public var orchestrator: LunaCollabOrchestratorInfo?
    public var summary: LunaCollabSummaryDTO?
    public var members: [LunaCollabMemberDTO]?
    public var messages: [LunaCollabMessageDTO]?
    public var artifacts: LunaCollabArtifactsEnvelope?
    public var flowStages: [LunaCollabFlowStageDTO]?
    public var handoffs: [LunaCollabHandoffDTO]?
    public var memberExtras: [String: LunaCollabMemberExtraDTO]?
}

struct LunaCollabArtifactDetailBody: Codable, Sendable {
    let id: String?
    let title: String?
    let fileName: String?
    let content: String?
}

struct LunaCollabArtifactDetailEnvelope: Codable, Sendable {
    let ok: Bool?
    let collabDir: String?
    let artifact: LunaCollabArtifactDetailBody?
}

// MARK: - 全局协同黑板契约模型（GET /api/collab/blackboards & /file，100% 向后兼容）

public struct LunaCollabBlackboardFileDTO: Codable, Hashable, Sendable, Identifiable {
    public var name: String?
    public var relPath: String?
    public var size: Int?
    public var ext: String?
    public var previewable: Bool?
    public var updatedAt: String?
    public var previewUrl: String?

    public var id: String {
        relPath ?? name ?? UUID().uuidString
    }

    public var resolvedName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        return (relPath ?? "黑板文档")
    }
}

public struct LunaCollabBlackboardStepDTO: Codable, Hashable, Sendable, Identifiable {
    public var id: String?
    public var title: String?
    public var owner: String?
    public var status: String?
    public var statusLabel: String?
    public var dependsOn: [String]?
    public var artifactRelPath: String?
    public var artifactPreviewUrl: String?
    public var blocker: String?
    public var summary: String?
    public var updatedAt: String?

    public var resolvedId: String {
        id ?? title ?? UUID().uuidString
    }
}

public struct LunaCollabBlackboardBlockerDTO: Codable, Hashable, Sendable {
    public var id: String?
    public var title: String?
    public var owner: String?
    public var status: String?
    public var statusLabel: String?
    public var blocker: String?
}

public struct LunaCollabBlackboardCountsDTO: Codable, Hashable, Sendable {
    public var pending: Int?
    public var running: Int?
    public var blocked: Int?
    public var waiting_decision: Int?
    public var done: Int?
}

public struct LunaCollabBlackboardDTO: Codable, Hashable, Sendable, Identifiable {
    public var taskId: String?
    public var dirName: String?
    public var project: String?
    public var goal: String?
    public var owner: String?
    public var status: String?
    public var statusLabel: String?
    public var hasStateJson: Bool?
    public var updatedAt: String?
    public var totalSteps: Int?
    public var doneSteps: Int?
    public var blockedCount: Int?
    public var waitingDecisionCount: Int?
    public var counts: LunaCollabBlackboardCountsDTO?
    public var readySteps: [String]?
    public var activeBlockers: [LunaCollabBlackboardBlockerDTO]?
    public var steps: [LunaCollabBlackboardStepDTO]?
    public var fileCount: Int?
    public var files: [LunaCollabBlackboardFileDTO]?
    public var detailUrl: String?

    public var id: String {
        let raw = (taskId ?? dirName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? UUID().uuidString : raw
    }

    public var resolvedTaskId: String {
        let raw = (taskId ?? dirName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw
    }

    public var resolvedTitle: String {
        let g = (goal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !g.isEmpty { return g }
        return resolvedTaskId.isEmpty ? "协同项目" : resolvedTaskId
    }

    public var resolvedDoneSteps: Int {
        if let d = doneSteps { return d }
        if let c = counts?.done { return c }
        return (steps ?? []).filter { ($0.status ?? "").lowercased() == "done" }.count
    }

    public var resolvedTotalSteps: Int {
        if let t = totalSteps, t > 0 { return t }
        return steps?.count ?? 0
    }

    public var resolvedFileCount: Int {
        if let fc = fileCount { return fc }
        return files?.count ?? 0
    }

    public var updatedAtMs: Double {
        guard let raw = updatedAt?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) {
            return d.timeIntervalSince1970 * 1000.0
        }
        return 0
    }

    /// 转换为通用交付物数组，便于抽屉一键预览
    public func toArtifactItems() -> [LunaCollabArtifactItem] {
        let tid = resolvedTaskId
        return (files ?? []).map { file in
            let fileName = file.resolvedName
            let relPath = file.relPath ?? fileName
            let fallbackUrl: String? = {
                guard file.previewable != false, !tid.isEmpty else { return nil }
                let encId = tid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tid
                let encPath = relPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? relPath
                return "/api/collab/blackboards/\(encId)/file?path=\(encPath)"
            }()
            return LunaCollabArtifactItem(
                id: "bb-file:\(tid)/\(relPath)",
                source: "blackboard_file",
                title: fileName.replacingOccurrences(of: ".md", with: ""),
                fileName: fileName,
                ext: file.ext,
                mimeType: file.ext == ".md" ? "text/markdown" : "text/plain",
                sizeBytes: file.size,
                updatedAt: file.updatedAt,
                updatedAtMs: nil,
                summary: nil,
                relativePath: relPath,
                contentUrl: file.previewUrl ?? fallbackUrl,
                threadId: nil,
                botName: nil
            )
        }
    }
}

public struct LunaCollabBlackboardsListResponse: Codable, Sendable {
    public var ok: Bool?
    public var updatedAt: String?
    public var count: Int?
    public var total: Int?
    public var blackboards: [LunaCollabBlackboardDTO]?
}

public struct LunaCollabBlackboardDetailResponse: Codable, Sendable {
    public var ok: Bool?
    public var updatedAt: String?
    public var blackboard: LunaCollabBlackboardDTO?
}

public struct LunaCollabBlackboardFileContentResponse: Codable, Sendable {
    public var ok: Bool?
    public var taskId: String?
    public var relPath: String?
    public var name: String?
    public var size: Int?
    public var truncated: Bool?
    public var updatedAt: String?
    public var content: String?
}

// MARK: - 统一展示模型

public enum LunaCollabMemberState: String, Hashable, Sendable {
    case interrupted
    case blocked
    case working
    case idle
    case done

    public var sortRank: Int {
        switch self {
        case .interrupted: return 0
        case .blocked: return 1
        case .working: return 2
        case .idle: return 3
        case .done: return 4
        }
    }

    public var color: Color {
        switch self {
        case .interrupted: return LunaColors.danger
        case .blocked: return LunaColors.warning
        case .working: return LunaColors.accent
        case .idle: return LunaColors.secondaryText
        case .done: return LunaColors.success
        }
    }

    public var defaultLabel: String {
        switch self {
        case .interrupted: return "已中断"
        case .blocked: return "待确认"
        case .working: return "干活中"
        case .idle: return "待命"
        case .done: return "已完成"
        }
    }

    public var isAlert: Bool { self == .interrupted || self == .blocked }
    public var isWorking: Bool { self == .working }

    public static func from(rawState: String?, isInterrupted: Bool) -> LunaCollabMemberState {
        if isInterrupted { return .interrupted }
        switch (rawState ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "interrupted", "stuck", "failed", "error": return .interrupted
        case "blocked", "attention", "waiting_review", "waiting_user": return .blocked
        case "working", "running", "in_progress", "waiting_delegate", "queued": return .working
        case "done", "completed": return .done
        default: return .idle
        }
    }

    public static func from(activityState: LunaSessionActivityState, isInterrupted: Bool) -> LunaCollabMemberState {
        if isInterrupted { return .interrupted }
        switch activityState {
        case .failed, .stuck: return .interrupted
        case .blocked, .waitingReview: return .blocked
        case .working, .waitingDelegate, .queued: return .working
        case .completed: return .done
        case .idle, .paused: return .idle
        }
    }
}

public struct LunaCollabMember: Identifiable, Hashable {
    public let id: String
    public let threadId: String
    public let botId: String?
    public let botName: String
    public let shortName: String
    public let isOrchestrator: Bool
    public let taskTitle: String
    public let state: LunaCollabMemberState
    public let statusLabel: String
    public let activitySummary: String
    public let isInterrupted: Bool
    public let interruptionReason: String?
    public let hasPendingAction: Bool
    public let updatedAtMs: Double
    public let boardItem: LunaMausUnifiedBoardItem?

    public var filterKey: String {
        if let bid = botId, !bid.isEmpty { return "bot:\(bid)" }
        return "name:\(botName)"
    }

    public static func makeShortName(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 4 else { return clean.isEmpty ? "专员" : clean }
        let suffixes = ["助手", "专员", "专家", "管家"]
        for suffix in suffixes where clean.hasSuffix(suffix) && clean.count > suffix.count + 1 {
            let trimmed = String(clean.dropLast(suffix.count))
            return trimmed.count <= 4 ? trimmed : String(trimmed.prefix(4))
        }
        return String(clean.prefix(4))
    }
}

public struct LunaCollabTimelineEntry: Identifiable, Hashable, Codable {
    public enum SenderType: String, Hashable, Codable {
        case user
        case orchestrator
        case specialist
        case dispatch
    }

    public let id: String
    public let threadId: String
    public let botId: String?
    public let botName: String
    public let shortName: String
    public let isOrchestrator: Bool
    public let senderType: SenderType
    public let atMs: Double
    public let stageBadge: String?
    public let collapsedStepsCount: Int
    public let isPendingAction: Bool
    public let inlineDocs: [LunaCollabInlineDocDTO]
    public let message: LunaMausMessage

    public init(
        id: String,
        threadId: String,
        botId: String?,
        botName: String,
        shortName: String,
        isOrchestrator: Bool,
        senderType: SenderType,
        atMs: Double,
        stageBadge: String?,
        collapsedStepsCount: Int,
        isPendingAction: Bool,
        inlineDocs: [LunaCollabInlineDocDTO],
        message: LunaMausMessage
    ) {
        self.id = id
        self.threadId = threadId
        self.botId = botId
        self.botName = botName
        self.shortName = shortName
        self.isOrchestrator = isOrchestrator
        self.senderType = senderType
        self.atMs = atMs
        self.stageBadge = stageBadge
        self.collapsedStepsCount = collapsedStepsCount
        self.isPendingAction = isPendingAction
        self.inlineDocs = inlineDocs
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let msg = try c.decode(LunaMausMessage.self, forKey: .message)
        self.message = msg
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? msg.id
        self.threadId = try c.decodeIfPresent(String.self, forKey: .threadId) ?? ""
        self.botId = try c.decodeIfPresent(String.self, forKey: .botId)
        let resolvedName = try c.decodeIfPresent(String.self, forKey: .botName) ?? "协作成员"
        self.botName = resolvedName
        self.shortName = try c.decodeIfPresent(String.self, forKey: .shortName) ?? LunaCollabMember.makeShortName(resolvedName)
        self.isOrchestrator = try c.decodeIfPresent(Bool.self, forKey: .isOrchestrator) ?? false
        self.senderType = try c.decodeIfPresent(SenderType.self, forKey: .senderType) ?? (msg.isUser ? .user : .specialist)
        self.atMs = try c.decodeIfPresent(Double.self, forKey: .atMs) ?? msg.at ?? 0
        self.stageBadge = try c.decodeIfPresent(String.self, forKey: .stageBadge)
        self.collapsedStepsCount = try c.decodeIfPresent(Int.self, forKey: .collapsedStepsCount) ?? 0
        self.isPendingAction = try c.decodeIfPresent(Bool.self, forKey: .isPendingAction) ?? msg.isWidget
        self.inlineDocs = try c.decodeIfPresent([LunaCollabInlineDocDTO].self, forKey: .inlineDocs) ?? []
    }

    public var isUser: Bool { senderType == .user || message.isUser }

    public var createdDate: Date {
        if atMs > 0 { return Date(timeIntervalSince1970: atMs / 1000.0) }
        return message.createdDate
    }

    public var memberFilterKey: String {
        if let bid = botId, !bid.isEmpty { return "bot:\(bid)" }
        return "name:\(botName)"
    }
}

public struct LunaCollabSendRoute: Equatable {
    public let bot: LunaMausBot
    public let threadId: String
    public let displayName: String
    public let isOrchestrator: Bool
}
