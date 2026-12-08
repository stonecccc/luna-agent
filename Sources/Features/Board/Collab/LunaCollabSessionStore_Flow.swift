import Foundation
import SwiftUI

// MARK: - 多人协作态势沙盘 · 流程推导模型（Phase A 本地真实推导 + Phase B 服务端优先）

public enum CollabDeliverableKind: String, Hashable, Sendable {
    case document
    case image
    case link
    case package

    public var symbolName: String {
        switch self {
        case .document: return "doc.text.fill"
        case .image: return "photo.fill"
        case .link: return "link"
        case .package: return "shippingbox.fill"
        }
    }

    public static func detect(from item: LunaCollabArtifactItem) -> CollabDeliverableKind {
        if item.isImageLike { return .image }
        if item.isMarkdownLike { return .document }
        if item.isExternalWebLink { return .link }
        let ext = (item.ext ?? "").lowercased()
        if [".zip", ".ipa", ".dmg", ".pkg", ".tar", ".gz"].contains(ext) {
            return .package
        }
        return .document
    }
}

public struct CollabStepRecord: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let isDone: Bool
    public let timeLabel: String?
    public let atMs: Double?

    public init(id: String, title: String, isDone: Bool = true, timeLabel: String? = nil, atMs: Double? = nil) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.timeLabel = timeLabel
        self.atMs = atMs
    }
}

public struct CollabHandoffEdge: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case handoff
        case consult
        case summary
    }

    public let id: String
    public let kind: Kind
    public let fromThreadId: String?
    public let toThreadId: String?
    public let fromShortName: String
    public let toShortName: String
    public let artifactTitle: String?
    public let artifact: LunaCollabArtifactItem?
    public let summary: String?
    public let atMs: Double
}

public struct CollabPendingDecision: Identifiable, Hashable {
    public let id: String
    public let entry: LunaCollabTimelineEntry
    public let member: LunaCollabMember?
    public let bot: LunaMausBot
    public let threadId: String
    public let summary: String
}

public struct CollabMemberActivitySnapshot: Identifiable, Hashable {
    public let id: String
    public let member: LunaCollabMember
    public let cleanTaskTitle: String
    public let liveActionText: String
    public let latestDoneStepText: String?
    public let conclusionText: String?
    public let waitingUpstreamShortName: String?
    public let consultNote: String?
    public let elapsedLabel: String?
    public let recentSteps: [CollabStepRecord]
    public let primaryDeliverable: LunaCollabArtifactItem?
    public let deliverables: [LunaCollabArtifactItem]
    public let pendingDecision: CollabPendingDecision?
}

public struct CollabFlowWave: Identifiable, Hashable {
    public let id: String
    public let index: Int
    public let title: String
    public let subtitle: String?
    public let isParallel: Bool
    public let members: [CollabMemberActivitySnapshot]
    public let outgoingHandoffs: [CollabHandoffEdge]
}

struct CollabFlowPlan {
    let cleanGroupTitle: String
    let orchestratorShortName: String
    let dispatchTimeLabel: String?
    let originalRequestText: String
    let summaryHeadline: String
    let summaryBadgeText: String
    let summaryBadgeTone: LunaTone
    let progressSegments: [LunaCollabMemberState]
    let waves: [CollabFlowWave]
    let memberSnapshots: [CollabMemberActivitySnapshot]
    let deliverables: [LunaCollabArtifactItem]
    let pendingDecisions: [CollabPendingDecision]
    let interruptedMembers: [LunaCollabMember]
    let isAllCompletedCleanly: Bool

    var isSingleMember: Bool { memberSnapshots.count <= 1 }
    var hasMultipleWaves: Bool { waves.count >= 2 }
}

// MARK: - 纯函数态势构建器（严守无真凭据不伪造箭头）

public enum CollabFlowBuilder {

    /// 剥离任务标题开头的方括号任务组前缀（如 `[看板优化] 做 xxx` -> `做 xxx`）
    public static func stripBracketPrefix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var result = trimmed
        for regex in Self.bracketPrefixRegexes {
            if let match = regex.firstMatch(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result)),
               let range = Range(match.range, in: result) {
                let candidate = String(result[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    result = candidate
                }
            }
        }
        return result
    }

    private static let bracketPrefixRegexes: [NSRegularExpression] = [
        #"^\[[^\]]{1,24}\]\s*"#,
        #"^【[^】]{1,24}】\s*"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// 清理分工标题，确保大白话且绝不只显示机器人名
    public static func cleanMemberTaskTitle(
        rawTitle: String,
        botName: String,
        shortName: String,
        fallbackGroupTitle: String
    ) -> String {
        let stripped = stripBracketPrefix(rawTitle)
        let normBot = botName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normShort = shortName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normStripped = stripped.lowercased()
        if stripped.isEmpty
            || normStripped == normBot
            || normStripped == normShort
            || normStripped == "协同共享会话"
            || normStripped == "多人协作" {
            let groupClean = stripBracketPrefix(fallbackGroupTitle)
            return groupClean.isEmpty ? "协助推进本项任务" : "负责「\(groupClean)」相关事项"
        }
        return stripped
    }

    /// 计算耗时短文本（如 `2分`、`刚刚`）
    public static func formatElapsed(sinceMs: Double?, now: Date = Date()) -> String? {
        guard let ms = sinceMs, ms > 0 else { return nil }
        let sec = max(0, Int(now.timeIntervalSince1970 - ms / 1000.0))
        if sec < 60 { return "刚更新" }
        let mins = sec / 60
        if mins < 60 { return "\(mins)分" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)小时" }
        return "\(hours / 24)天"
    }

    public static func formatClockTime(ms: Double?) -> String? {
        guard let ms, ms > 0 else { return nil }
        let date = Date(timeIntervalSince1970: ms / 1000.0)
        return Self.clockFormatter.string(from: date)
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// 从任意消息正文中提取 1–2 行干净大白话首句摘要
    public static func extractFirstFriendlySentence(from text: String, maxLength: Int = 68) -> String? {
        guard let cleaned = LunaWorkNoiseFilter.cleanDisplayText(text), !cleaned.isEmpty else {
            return nil
        }
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty else { return false }
                if line.hasPrefix("```") || line.hasPrefix("---") || line.hasPrefix("|") { return false }
                if line.hasPrefix("[From @") || line.hasPrefix("Done when:") { return false }
                return true
            }
        guard var first = lines.first else { return nil }
        // 去掉 Markdown 标题井号与加粗星号
        first = first.replacingOccurrences(of: #"^#{1,6}\s*"#, with: "", options: .regularExpression)
        first = first.replacingOccurrences(of: "**", with: "")
        first = first.replacingOccurrences(of: "__", with: "")
        first = first.replacingOccurrences(of: "`", with: "")
        first = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !first.isEmpty else { return nil }
        if first.count > maxLength {
            return String(first.prefix(maxLength)) + "…"
        }
        return first
    }

    /// 核心入口：由 `LunaCollabSessionStore` 当前快照纯函数构建完整态势模型
    @MainActor
    static func build(
        group: LunaBoardCollabGroup,
        members: [LunaCollabMember],
        entries: [LunaCollabTimelineEntry],
        artifacts: [LunaCollabArtifactItem],
        orchestratorName: String,
        serverFlowStages: [LunaCollabFlowStageDTO],
        serverHandoffs: [LunaCollabHandoffDTO],
        serverMemberExtras: [String: LunaCollabMemberExtraDTO],
        resolveBotForEntry: (LunaCollabTimelineEntry) -> LunaMausBot?,
        maus: LunaMausBotStore,
        now: Date = Date()
    ) -> CollabFlowPlan {
        let cleanTitle = stripBracketPrefix(group.title)
        let resolvedTitle = cleanTitle.isEmpty ? "协作任务" : cleanTitle
        let orchShort = LunaCollabMember.makeShortName(orchestratorName.isEmpty ? "总管" : orchestratorName)

        // 只将非总管专员作为执行卡片（如果全部都是总管则保底展示全部）
        let specialistMembers: [LunaCollabMember] = {
            let nonOrch = members.filter { !$0.isOrchestrator }
            return nonOrch.isEmpty ? members : nonOrch
        }()

        // 1. 统一归集并去重全部交付物（黑板成果 + 消息内联文档）
        let unifiedDeliverables = mergeDeliverables(artifacts: artifacts, entries: entries)

        // 2. 提取所有未解决的待拍板卡片（按时间升序，先来先拍）
        let pendingDecisions = extractPendingDecisions(
            entries: entries,
            members: specialistMembers,
            resolveBotForEntry: resolveBotForEntry
        )
        let pendingByThread = Dictionary(
            pendingDecisions.map { ($0.threadId, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // 3. 推导成员间真实接力边（Phase B 优先，否则 Phase A 依据 1 + 依据 2）
        let memberByThread = Dictionary(
            specialistMembers.filter { !$0.threadId.isEmpty }.map { ($0.threadId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let (handoffEdges, consultNotesByThread) = resolveHandoffsAndConsults(
            members: specialistMembers,
            memberByThread: memberByThread,
            entries: entries,
            deliverables: unifiedDeliverables,
            serverHandoffs: serverHandoffs,
            serverMemberExtras: serverMemberExtras,
            maus: maus
        )

        // 4. 构建每位成员的态势动作卡快照
        let deliverablesByThread = groupDeliverablesByMember(deliverables: unifiedDeliverables, members: specialistMembers)
        let entriesByThread = Dictionary(grouping: entries, by: \.threadId)

        let memberSnapshots: [CollabMemberActivitySnapshot] = specialistMembers.map { member in
            let threadEntries = entriesByThread[member.threadId] ?? []
            let memberDeliverables = deliverablesByThread[member.id] ?? []
            let extra = serverMemberExtras[member.threadId]
            let cleanTask = cleanMemberTaskTitle(
                rawTitle: member.taskTitle,
                botName: member.botName,
                shortName: member.shortName,
                fallbackGroupTitle: resolvedTitle
            )

            // 实时动作 + 最近步骤
            let (liveAction, recentSteps) = resolveLiveActionAndSteps(
                member: member,
                threadEntries: threadEntries,
                extra: extra,
                maus: maus
            )

            // 已完成结论
            let conclusion: String? = {
                if let lastSpecialist = threadEntries.last(where: { !$0.isUser && $0.senderType != .dispatch }),
                   let sentence = extractFirstFriendlySentence(from: lastSpecialist.message.displayText) {
                    return sentence
                }
                let fallback = member.activitySummary.trimmingCharacters(in: .whitespacesAndNewlines)
                if !fallback.isEmpty && fallback != cleanTask {
                    return fallback
                }
                return nil
            }()

            // 诚实的上游等待检测（仅当存在真实未完成上游边时）
            let waitingUpstream: String? = {
                guard member.state == .idle else { return nil }
                for edge in handoffEdges where edge.kind == .handoff && edge.toThreadId == member.threadId {
                    if let fromTid = edge.fromThreadId,
                       let upstream = memberByThread[fromTid],
                       upstream.state != .done {
                        return upstream.shortName
                    }
                }
                return nil
            }()

            let elapsed: String? = {
                if member.state == .working {
                    let refMs = member.updatedAtMs > 0 ? member.updatedAtMs : (threadEntries.last?.atMs ?? 0)
                    return formatElapsed(sinceMs: refMs, now: now)
                }
                return nil
            }()

            return CollabMemberActivitySnapshot(
                id: member.id,
                member: member,
                cleanTaskTitle: cleanTask,
                liveActionText: liveAction,
                latestDoneStepText: recentSteps.last(where: \.isDone)?.title,
                conclusionText: conclusion,
                waitingUpstreamShortName: waitingUpstream,
                consultNote: consultNotesByThread[member.threadId] ?? extra?.consultNote,
                elapsedLabel: elapsed,
                recentSteps: Array(recentSteps.suffix(12)),
                primaryDeliverable: memberDeliverables.first,
                deliverables: memberDeliverables,
                pendingDecision: pendingByThread[member.threadId]
            )
        }

        // 5. 构建竖向波次（Phase B 优先，否则按真实接力边拓扑分层；无依赖全归同一并行波次）
        let waves = buildWaves(
            snapshots: memberSnapshots,
            handoffEdges: handoffEdges,
            serverFlowStages: serverFlowStages
        )

        // 6. 总览带主句、右侧极简胶囊与分段能量条
        let interrupted = specialistMembers.filter(\.isInterrupted)
        let workingCount = specialistMembers.filter { $0.state == .working }.count
        let doneCount = specialistMembers.filter { $0.state == .done }.count
        let totalCount = max(specialistMembers.count, 1)

        let (headline, badgeText, badgeTone): (String, String, LunaTone) = {
            if !interrupted.isEmpty {
                return ("\(interrupted.count) 位同事中途停了", "待继续", .danger)
            }
            if !pendingDecisions.isEmpty {
                return ("有 \(pendingDecisions.count) 件事等你拍板", "待确认", .warning)
            }
            if workingCount > 0 {
                let text = doneCount > 0
                    ? "\(workingCount) 位干活中 · \(doneCount) 位已完成"
                    : (workingCount == 1 ? "正在推进中" : "\(workingCount) 位同事正在推进")
                return (text, "\(doneCount)/\(totalCount)", .accent)
            }
            if !specialistMembers.isEmpty && doneCount == specialistMembers.count {
                let text = unifiedDeliverables.isEmpty
                    ? "已全部完成"
                    : "已全部完成 · 共 \(unifiedDeliverables.count) 份成果"
                return (text, "已完成", .success)
            }
            return ("已分派，准备开工", "0/\(totalCount)", .neutral)
        }()

        // 分段进度条排序：已完成(绿) → 干活中(蓝) → 待确认(琥珀) → 中断(红) → 待开工(灰)
        let segmentOrder: [LunaCollabMemberState: Int] = [.done: 0, .working: 1, .blocked: 2, .interrupted: 3, .idle: 4]
        let progressSegments = specialistMembers
            .map(\.state)
            .sorted { (segmentOrder[$0] ?? 9) < (segmentOrder[$1] ?? 9) }

        // 原始需求一句话
        let originalRequest: String = {
            if let firstUser = entries.first(where: { $0.senderType == .user && !$0.message.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
               let clean = extractFirstFriendlySentence(from: firstUser.message.displayText, maxLength: 140) {
                return clean
            }
            if let firstDispatch = entries.first(where: { $0.senderType == .dispatch }),
               let clean = extractFirstFriendlySentence(from: firstDispatch.message.displayText, maxLength: 140) {
                return clean
            }
            return resolvedTitle
        }()

        let dispatchTime = formatClockTime(ms: entries.map(\.atMs).filter { $0 > 0 }.min() ?? specialistMembers.map(\.updatedAtMs).filter { $0 > 0 }.min())
        let isAllDoneClean = !specialistMembers.isEmpty
            && doneCount == specialistMembers.count
            && interrupted.isEmpty
            && pendingDecisions.isEmpty

        return CollabFlowPlan(
            cleanGroupTitle: resolvedTitle,
            orchestratorShortName: orchShort,
            dispatchTimeLabel: dispatchTime,
            originalRequestText: originalRequest,
            summaryHeadline: headline,
            summaryBadgeText: badgeText,
            summaryBadgeTone: badgeTone,
            progressSegments: progressSegments,
            waves: waves,
            memberSnapshots: memberSnapshots,
            deliverables: unifiedDeliverables,
            pendingDecisions: pendingDecisions,
            interruptedMembers: interrupted,
            isAllCompletedCleanly: isAllDoneClean
        )
    }

    // MARK: - 私有辅助：交付物归集、待拍板提取、真实依赖推断与波次分层

    private static func mergeDeliverables(
        artifacts: [LunaCollabArtifactItem],
        entries: [LunaCollabTimelineEntry]
    ) -> [LunaCollabArtifactItem] {
        var result: [LunaCollabArtifactItem] = []
        var seenKeys = Set<String>()

        func normalizeKey(_ item: LunaCollabArtifactItem) -> String {
            let url = (item.contentUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !url.isEmpty { return "url:\(url)" }
            let path = (item.relativePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !path.isEmpty { return "path:\(path)" }
            return "name:\(item.resolvedFileName.lowercased())"
        }

        for art in artifacts {
            let key = normalizeKey(art)
            if seenKeys.insert(key).inserted {
                result.append(art)
            }
        }

        for entry in entries {
            for doc in entry.inlineDocs {
                let synthetic = LunaCollabArtifactItem(
                    id: "inline:\(doc.id)",
                    source: "blackboard",
                    title: doc.resolvedTitle,
                    fileName: doc.fileName,
                    ext: ".md",
                    mimeType: "text/markdown",
                    sizeBytes: nil,
                    updatedAt: nil,
                    updatedAtMs: entry.atMs,
                    summary: doc.summary,
                    relativePath: doc.relativePath,
                    contentUrl: doc.contentUrl,
                    threadId: entry.threadId,
                    botName: entry.botName
                )
                let key = normalizeKey(synthetic)
                if seenKeys.insert(key).inserted {
                    result.append(synthetic)
                }
            }
        }

        return result.sorted { ($0.updatedAtMs ?? 0) > ($1.updatedAtMs ?? 0) }
    }

    private static func groupDeliverablesByMember(
        deliverables: [LunaCollabArtifactItem],
        members: [LunaCollabMember]
    ) -> [String: [LunaCollabArtifactItem]] {
        var map: [String: [LunaCollabArtifactItem]] = [:]
        for art in deliverables {
            if let tid = art.threadId, !tid.isEmpty,
               let m = members.first(where: { $0.threadId == tid }) {
                map[m.id, default: []].append(art)
                continue
            }
            if let bname = art.botName?.trimmingCharacters(in: .whitespacesAndNewlines), !bname.isEmpty,
               let m = members.first(where: { $0.botName == bname || $0.shortName == bname }) {
                map[m.id, default: []].append(art)
            }
        }
        return map
    }

    @MainActor
    private static func extractPendingDecisions(
        entries: [LunaCollabTimelineEntry],
        members: [LunaCollabMember],
        resolveBotForEntry: (LunaCollabTimelineEntry) -> LunaMausBot?
    ) -> [CollabPendingDecision] {
        let receipts = LunaWidgetLocalReceiptStore.shared
        // 按线程分组筛选「最新轮次仍有效」的待处理卡片，避免历史旧轮次未点卡片拖累待拍板列表
        let groupedByThread = Dictionary(grouping: entries, by: \.threadId)
        var activeWidgetIdsByThread: [String: Set<String>] = [:]
        for (tid, threadEntries) in groupedByThread {
            let activeIds = LunaLatestRoundInteractionResolver.activePendingWidgets(
                in: threadEntries.map(\.message),
                receiptStore: receipts
            ).map(\.id)
            activeWidgetIdsByThread[tid] = Set(activeIds)
        }

        var list: [CollabPendingDecision] = []
        var seenMsgIds = Set<String>()

        for entry in entries where entry.message.isWidget {
            guard activeWidgetIdsByThread[entry.threadId]?.contains(entry.message.id) == true,
                  seenMsgIds.insert(entry.message.id).inserted,
                  let bot = resolveBotForEntry(entry) else {
                continue
            }
            let member = members.first(where: { $0.threadId == entry.threadId })
            let summary = entry.message.widget?.root?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? extractFirstFriendlySentence(from: entry.message.displayText, maxLength: 42)
                ?? "需要你确认下一步方案"
            list.append(CollabPendingDecision(
                id: entry.id,
                entry: entry,
                member: member,
                bot: bot,
                threadId: entry.threadId.isEmpty ? bot.activeThreadId : entry.threadId,
                summary: summary
            ))
        }
        return list
    }

    @MainActor
    private static func resolveLiveActionAndSteps(
        member: LunaCollabMember,
        threadEntries: [LunaCollabTimelineEntry],
        extra: LunaCollabMemberExtraDTO?,
        maus: LunaMausBotStore
    ) -> (liveAction: String, steps: [CollabStepRecord]) {
        var steps: [CollabStepRecord] = []

        // 优先使用 Phase B 服务端下发的步骤
        if let serverSteps = extra?.recentSteps, !serverSteps.isEmpty {
            steps = serverSteps.enumerated().compactMap { idx, s in
                guard let t = s.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
                return CollabStepRecord(
                    id: "srv-\(member.id)-\(idx)",
                    title: t,
                    isDone: s.isDone ?? true,
                    timeLabel: formatClockTime(ms: s.atMs),
                    atMs: s.atMs
                )
            }
        } else {
            // Phase A：从 digestsByTurnId 提取人话历史步骤
            let cachedMsgs = maus.messagesByThread[member.threadId] ?? threadEntries.map(\.message)
            var seenTitles = Set<String>()
            for msg in cachedMsgs {
                guard let turnId = msg.turnId, let digest = maus.digestsByTurnId[turnId] else { continue }
                let record = LunaCompletedProcessRecord.fromDigest(digest)
                for (idx, step) in record.steps.enumerated() {
                    let line = step.displayLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !line.isEmpty, seenTitles.insert(line).inserted else { continue }
                    steps.append(CollabStepRecord(
                        id: "dig-\(turnId)-\(idx)",
                        title: line,
                        isDone: step.isDone,
                        timeLabel: formatClockTime(ms: msg.at),
                        atMs: msg.at
                    ))
                }
            }
            // 兜底：从 entries 的 collapsedStepsCount 补充
            if steps.isEmpty {
                let totalCollapsed = threadEntries.reduce(0) { $0 + $1.collapsedStepsCount }
                if totalCollapsed > 0 {
                    steps.append(CollabStepRecord(
                        id: "collapsed-\(member.id)",
                        title: "已完成 \(totalCollapsed) 步操作",
                        isDone: true,
                        timeLabel: formatClockTime(ms: threadEntries.last?.atMs),
                        atMs: threadEntries.last?.atMs
                    ))
                }
            }
        }

        // 实时动作文本
        let liveAction: String = {
            if let srvLive = extra?.liveActionText?.trimmingCharacters(in: .whitespacesAndNewlines), !srvLive.isEmpty {
                return srvLive
            }
            if member.state == .working && !member.threadId.isEmpty {
                let tState = maus.threadState(for: member.threadId)
                let snap = LunaChatProgressSnapshot.build(
                    botName: member.botName,
                    isBusy: true,
                    job: tState.job,
                    summary: nil,
                    task: nil,
                    column: nil,
                    messages: maus.messagesByThread[member.threadId] ?? []
                )
                let focus = snap.focusDetailText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !focus.isEmpty && focus != "收到，正在处理…" {
                    return focus
                }
            }
            let summary = member.activitySummary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty && summary != member.taskTitle {
                return summary
            }
            switch member.state {
            case .working: return "正在推进当前任务…"
            case .done: return "已完成本阶段工作"
            case .blocked: return "等待你拍板确认"
            case .interrupted: return "刚才中断，前面进度已保存"
            case .idle: return "已领到任务，马上开始"
            }
        }()

        return (liveAction, steps)
    }

    /// 严格依据 Phase B 或 Phase A（真实父子委派链 + 真实文档引用链）推导交接边，绝不伪造依赖
    @MainActor
    private static func resolveHandoffsAndConsults(
        members: [LunaCollabMember],
        memberByThread: [String: LunaCollabMember],
        entries: [LunaCollabTimelineEntry],
        deliverables: [LunaCollabArtifactItem],
        serverHandoffs: [LunaCollabHandoffDTO],
        serverMemberExtras: [String: LunaCollabMemberExtraDTO],
        maus: LunaMausBotStore
    ) -> (edges: [CollabHandoffEdge], consultNotes: [String: String]) {
        var edges: [CollabHandoffEdge] = []
        var consultNotes: [String: String] = [:]

        // Phase B：服务端直接下发交接边时优先采用
        if !serverHandoffs.isEmpty {
            for (idx, dto) in serverHandoffs.enumerated() {
                let kind: CollabHandoffEdge.Kind = {
                    switch (dto.kind ?? "").lowercased() {
                    case "consult": return .consult
                    case "summary": return .summary
                    default: return .handoff
                    }
                }()
                let fromName = LunaCollabMember.makeShortName(dto.fromBotName ?? "上游")
                let toName = LunaCollabMember.makeShortName(dto.toBotName ?? "下游")
                let fromMember = members.first { $0.botName == dto.fromBotName || $0.shortName == fromName }
                let toMember = members.first { $0.botName == dto.toBotName || $0.shortName == toName }
                let matchedArt = dto.artifactId.flatMap { aid in deliverables.first { $0.id == aid } }
                    ?? dto.artifactTitle.flatMap { title in deliverables.first { $0.resolvedTitle == title || $0.resolvedFileName == title } }
                if kind == .consult, let toTid = toMember?.threadId, let note = dto.summary {
                    consultNotes[toTid] = note
                } else {
                    edges.append(CollabHandoffEdge(
                        id: dto.id ?? "srv-edge-\(idx)",
                        kind: kind,
                        fromThreadId: fromMember?.threadId,
                        toThreadId: toMember?.threadId,
                        fromShortName: fromName,
                        toShortName: toName,
                        artifactTitle: dto.artifactTitle ?? matchedArt?.resolvedTitle,
                        artifact: matchedArt,
                        summary: dto.summary,
                        atMs: dto.atMs ?? 0
                    ))
                }
            }
            return (edges, consultNotes)
        }

        // Phase A 依据 1：真实父子委派链（仅当父线程指向同组内另一非总管专员）
        var seenPairs = Set<String>()
        for member in members where !member.threadId.isEmpty {
            var parentTid: String? = nil
            if case .customCard(let card) = member.boardItem?.source {
                parentTid = card.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if parentTid == nil || parentTid?.isEmpty == true {
                if let bot = member.boardItem?.bot.map({ b in maus.bots.first(where: { $0.id == b.id }) ?? b }),
                   let task = bot.tasks?.first(where: { $0.threadId == member.threadId }) {
                    parentTid = task.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if let pid = parentTid, !pid.isEmpty, pid != member.threadId,
               let upstream = memberByThread[pid], !upstream.isOrchestrator {
                let pairKey = "\(upstream.threadId)->\(member.threadId)"
                if seenPairs.insert(pairKey).inserted {
                    let upDoc = deliverables.first { $0.threadId == upstream.threadId || $0.botName == upstream.botName }
                    edges.append(CollabHandoffEdge(
                        id: "parent-\(pairKey)",
                        kind: .handoff,
                        fromThreadId: upstream.threadId,
                        toThreadId: member.threadId,
                        fromShortName: upstream.shortName,
                        toShortName: member.shortName,
                        artifactTitle: upDoc?.resolvedTitle,
                        artifact: upDoc,
                        summary: nil,
                        atMs: member.updatedAtMs
                    ))
                }
            }
        }

        // Phase A 依据 2：真实文档引用链（成员 B 消息显式提及成员 A 的交付文件名，且 B 活跃晚于 A 文档时间）
        let entriesByThread = Dictionary(grouping: entries, by: \.threadId)
        for art in deliverables {
            let fileName = art.resolvedFileName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard fileName.count >= 4 else { continue }
            guard let producer = members.first(where: {
                (!($0.threadId.isEmpty) && $0.threadId == art.threadId)
                || ($0.botName == art.botName)
            }) else { continue }

            let artAt = art.updatedAtMs ?? 0
            for consumer in members where consumer.threadId != producer.threadId && !consumer.threadId.isEmpty {
                let pairKey = "\(producer.threadId)->\(consumer.threadId)"
                guard !seenPairs.contains(pairKey) else { continue }
                let consumerEntries = entriesByThread[consumer.threadId] ?? []
                let consumerLatestAt = max(consumer.updatedAtMs, consumerEntries.map(\.atMs).max() ?? 0)
                if artAt > 0 && consumerLatestAt > 0 && consumerLatestAt < artAt {
                    continue
                }
                let mentionsFile = consumerEntries.contains { entry in
                    entry.message.displayText.localizedCaseInsensitiveContains(fileName)
                }
                if mentionsFile, seenPairs.insert(pairKey).inserted {
                    edges.append(CollabHandoffEdge(
                        id: "docref-\(pairKey)-\(art.id)",
                        kind: .handoff,
                        fromThreadId: producer.threadId,
                        toThreadId: consumer.threadId,
                        fromShortName: producer.shortName,
                        toShortName: consumer.shortName,
                        artifactTitle: art.resolvedTitle,
                        artifact: art,
                        summary: nil,
                        atMs: max(artAt, consumerLatestAt)
                    ))
                }
            }
        }

        return (edges, consultNotes)
    }

    private static func buildWaves(
        snapshots: [CollabMemberActivitySnapshot],
        handoffEdges: [CollabHandoffEdge],
        serverFlowStages: [LunaCollabFlowStageDTO]
    ) -> [CollabFlowWave] {
        guard !snapshots.isEmpty else { return [] }

        let snapByThread = Dictionary(
            snapshots.filter { !$0.member.threadId.isEmpty }.map { ($0.member.threadId, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Phase B：服务端下发了明确波次时优先采用
        if !serverFlowStages.isEmpty {
            var assignedIds = Set<String>()
            var waves: [CollabFlowWave] = []
            let sortedStages = serverFlowStages.sorted { ($0.stageIndex ?? 0) < ($1.stageIndex ?? 0) }
            for (idx, stage) in sortedStages.enumerated() {
                let tids = stage.memberThreadIds ?? []
                let stageSnaps = tids.compactMap { snapByThread[$0] }.filter { assignedIds.insert($0.id).inserted }
                guard !stageSnaps.isEmpty else { continue }
                let isParallel = (stage.mode ?? "").lowercased() != "serial" && stageSnaps.count >= 2
                let stageThreadSet = Set(stageSnaps.map(\.member.threadId))
                let outgoing = handoffEdges.filter { edge in
                    guard let from = edge.fromThreadId, let to = edge.toThreadId else { return false }
                    return stageThreadSet.contains(from) && !stageThreadSet.contains(to)
                }
                let label = (stage.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                waves.append(CollabFlowWave(
                    id: "srv-wave-\(idx)",
                    index: idx + 1,
                    title: label.isEmpty ? "第 \(idx + 1) 步 · \(isParallel ? "并行推进" : "接力落地")" : label,
                    subtitle: isParallel ? "\(stageSnaps.count) 人同时开工" : nil,
                    isParallel: isParallel,
                    members: stageSnaps,
                    outgoingHandoffs: outgoing
                ))
            }
            let remaining = snapshots.filter { !assignedIds.contains($0.id) }
            if !remaining.isEmpty {
                let idx = waves.count + 1
                waves.append(CollabFlowWave(
                    id: "srv-wave-rest",
                    index: idx,
                    title: waves.isEmpty ? "并行推进 · \(remaining.count) 位同事同时处理" : "第 \(idx) 步 · 并行推进",
                    subtitle: remaining.count >= 2 ? "\(remaining.count) 人同时开工" : nil,
                    isParallel: remaining.count >= 2,
                    members: remaining,
                    outgoingHandoffs: []
                ))
            }
            if !waves.isEmpty { return waves }
        }

        // Phase A：依据真实接力边做有向无环拓扑分层（无依赖则全部归入同一并行波次）
        var levelByThread: [String: Int] = [:]
        for snap in snapshots where !snap.member.threadId.isEmpty {
            levelByThread[snap.member.threadId] = 0
        }

        let validEdges = handoffEdges.filter { edge in
            edge.kind == .handoff
            && edge.fromThreadId != nil
            && edge.toThreadId != nil
            && edge.fromThreadId != edge.toThreadId
        }

        // 松弛最多 N 次防止环路死循环
        for _ in 0..<max(snapshots.count, 1) {
            var changed = false
            for edge in validEdges {
                guard let from = edge.fromThreadId, let to = edge.toThreadId,
                      let fromLv = levelByThread[from], let toLv = levelByThread[to] else { continue }
                if toLv <= fromLv && fromLv + 1 < snapshots.count {
                    levelByThread[to] = fromLv + 1
                    changed = true
                }
            }
            if !changed { break }
        }

        let groupedByLevel = Dictionary(grouping: snapshots) { snap -> Int in
            levelByThread[snap.member.threadId] ?? 0
        }
        let sortedLevels = groupedByLevel.keys.sorted()

        if sortedLevels.count <= 1 {
            return [
                CollabFlowWave(
                    id: "wave-parallel-all",
                    index: 1,
                    title: "并行推进 · \(snapshots.count) 位同事同时处理",
                    subtitle: nil,
                    isParallel: snapshots.count >= 2,
                    members: snapshots,
                    outgoingHandoffs: []
                )
            ]
        }

        return sortedLevels.enumerated().map { idx, level in
            let waveMembers = groupedByLevel[level] ?? []
            let waveThreadSet = Set(waveMembers.map(\.member.threadId))
            let nextLevelThreads = Set((idx + 1 < sortedLevels.count ? (groupedByLevel[sortedLevels[idx + 1]] ?? []) : []).map(\.member.threadId))
            let outgoing = validEdges.filter { edge in
                guard let from = edge.fromThreadId, let to = edge.toThreadId else { return false }
                return waveThreadSet.contains(from) && (nextLevelThreads.contains(to) || !waveThreadSet.contains(to))
            }
            let isParallel = waveMembers.count >= 2
            let stepNum = idx + 1
            let title = stepNum == 1
                ? (isParallel ? "第 1 步 · 并行推进" : "第 1 步 · 先行准备")
                : (isParallel ? "第 \(stepNum) 步 · 并行接力" : "第 \(stepNum) 步 · 接力落地")
            return CollabFlowWave(
                id: "wave-\(stepNum)",
                index: stepNum,
                title: title,
                subtitle: isParallel ? "\(waveMembers.count) 人同时开工" : nil,
                isParallel: isParallel,
                members: waveMembers,
                outgoingHandoffs: outgoing
            )
        }
    }
}

// MARK: - Store 便捷态势输出

extension LunaCollabSessionStore {
    func buildFlowPlan() -> CollabFlowPlan {
        CollabFlowBuilder.build(
            group: group,
            members: members,
            entries: entries,
            artifacts: artifacts,
            orchestratorName: orchestratorName,
            serverFlowStages: serverFlowStages,
            serverHandoffs: serverHandoffs,
            serverMemberExtras: serverMemberExtras,
            resolveBotForEntry: { [weak self] entry in self?.resolveBot(for: entry) },
            maus: LunaMausBotStore.shared
        )
    }
}
