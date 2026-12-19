import Foundation
import LunaCore

extension LunaTaskMindmapBuilder {
    // MARK: - 内部辅助方法

    static func sortPriority(for status: LunaMindmapNodeStatus) -> Int {
        switch status {
        case .interrupted: 0
        case .decision: 1
        case .working: 2
        case .todo: 3
        case .issue: 4
        case .done: 5
        }
    }

    static func buildTaskNode(
        from group: LunaBoardCollabGroup,
        context: LunaTaskNetworkCollabContext,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        let leadMember = resolveLeadMember(in: group)
        let overallStatus = resolveGroupOverallStatus(group: group, leadMember: leadMember)
        let fallbackSummary = makeGroupFallbackSummary(status: overallStatus, group: group)
        let plainSummary = sanitizePlainLanguage(
            resolveGroupRawReason(group: group, context: context, leadMember: leadMember),
            fallback: fallbackSummary
        )
        let latestMs = max(group.updatedAtMs, group.members.map(\.item.updatedAtMs).max() ?? 0)
        let leaves = buildGroupLeaves(group: group, now: now)
        let workspacePath = leadMember?.item.bot?.cwd ?? group.members.compactMap { $0.item.bot?.cwd }
            .first(where: { !$0.isEmpty })
        let leadBotName = leadMember?.botName ?? "协同助手"

        return LunaMindmapTaskNode(
            id: "grp-\(group.id)",
            itemId: leadMember?.item.id ?? "",
            groupId: group.id,
            threadId: leadMember?.item.threadId ?? "",
            botId: leadMember?.item.bot?.id ?? "",
            title: sanitizePlainLanguage(group.title, fallback: "协同任务", maxLength: 32),
            projectName: extractProjectName(
                title: group.title,
                blackboardProject: context.projectName,
                workspacePath: workspacePath
            ),
            timeBucket: classifyTimeBucket(updatedAtMs: latestMs, now: now, calendar: calendar),
            botName: leadBotName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: leadBotName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: leadBotName),
            status: overallStatus,
            statusLabel: overallStatus.label,
            plainSummary: plainSummary,
            durationText: makeGroupDurationText(
                status: overallStatus,
                leadMember: leadMember,
                latestMs: latestMs,
                now: now
            ),
            actionLabel: overallStatus.actionLabel,
            artifactCount: context.artifacts.count,
            hasBlackboard: context.hasBlackboard,
            blackboardTaskId: nil,
            blackboardDocCount: context.artifacts.count,
            blackboardSummary: resolveGroupBlackboardSummary(context: context, fallback: fallbackSummary),
            blackboardMembers: buildGroupBlackboardMembers(context: context, leaves: leaves),
            isMultiBotCollab: group.isMultiBotCollab,
            specialistCount: group.distinctSpecialistCount,
            isInterrupted: group.interruptedCount > 0,
            updatedAtMs: latestMs,
            leaves: leaves
        )
    }

    private static func resolveLeadMember(in group: LunaBoardCollabGroup) -> LunaBoardCollabMemberStatus? {
        group.members.sorted { a, b in
            let sa = sortPriority(for: classifyNodeStatus(
                item: a.item,
                isInterrupted: a.isInterrupted,
                isStalled: a.isStalled,
                silentMinutes: a.silentMinutes,
                interruptionReason: a.interruptionReason
            ))
            let sb = sortPriority(for: classifyNodeStatus(
                item: b.item,
                isInterrupted: b.isInterrupted,
                isStalled: b.isStalled,
                silentMinutes: b.silentMinutes,
                interruptionReason: b.interruptionReason
            ))
            if sa != sb { return sa < sb }
            return a.item.updatedAtMs > b.item.updatedAtMs
        }.first
    }

    private static func resolveGroupOverallStatus(
        group: LunaBoardCollabGroup,
        leadMember: LunaBoardCollabMemberStatus?
    ) -> LunaMindmapNodeStatus {
        if group.interruptedCount > 0 { return .interrupted }
        if group.attentionCount > 0 { return .decision }
        if group.workingCount > 0 { return .working }
        if group.stalledCount > 0 { return .issue }
        if let lm = leadMember {
            return classifyNodeStatus(
                item: lm.item,
                isInterrupted: lm.isInterrupted,
                isStalled: lm.isStalled,
                silentMinutes: lm.silentMinutes,
                interruptionReason: lm.interruptionReason
            )
        }
        return group.completedCount == group.totalCount && group.totalCount > 0 ? .done : .todo
    }

    private static func resolveGroupRawReason(
        group: LunaBoardCollabGroup,
        context: LunaTaskNetworkCollabContext,
        leadMember: LunaBoardCollabMemberStatus?
    ) -> String {
        let candidates: [String?] = [
            context.blockerReason,
            leadMember?.interruptionReason,
            context.summaryText,
            leadMember?.item.subtitle,
        ]
        for raw in candidates {
            if let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return group.summaryLine
    }

    private static func makeGroupFallbackSummary(status: LunaMindmapNodeStatus, group: LunaBoardCollabGroup) -> String {
        switch status {
        case .decision: "等你确认下一步方案"
        case .interrupted: "任务受阻暂停，点此一键续跑"
        case .working: "\(group.distinctSpecialistCount) 位专员正在协作推进"
        case .issue: "长时间无更新，建议查看"
        case .todo: "已排入队列等待启动"
        case .done: "已完成 \(group.completedCount)/\(group.totalCount) 项任务"
        }
    }

    private static func makeGroupDurationText(
        status: LunaMindmapNodeStatus,
        leadMember: LunaBoardCollabMemberStatus?,
        latestMs: Double,
        now: Date
    ) -> String? {
        guard status.isBlockedGroup || status == .issue else { return nil }
        let prefix = status == .decision ? "已等" : (status == .interrupted ? "已受阻" : "已静默")
        return formatDurationText(
            silentMinutes: leadMember?.silentMinutes ?? 0,
            updatedAtMs: leadMember?.item.updatedAtMs ?? latestMs,
            now: now,
            prefix: prefix
        )
    }

    private static func buildGroupLeaves(group: LunaBoardCollabGroup, now: Date) -> [LunaMindmapLeafNode] {
        group.members.map { member in
            let st = classifyNodeStatus(
                item: member.item,
                isInterrupted: member.isInterrupted,
                isStalled: member.isStalled,
                silentMinutes: member.silentMinutes,
                interruptionReason: member.interruptionReason
            )
            let rawLeaf = (member.interruptionReason?.isEmpty == false ? member.interruptionReason! : member.item
                .subtitle)
            let leafText = sanitizePlainLanguage(rawLeaf, fallback: st.label, maxLength: 24)
            let leafDur = (st.isBlockedGroup || st == .issue)
                ? formatDurationText(
                    silentMinutes: member.silentMinutes,
                    updatedAtMs: member.item.updatedAtMs,
                    now: now,
                    prefix: st == .decision ? "已等" : "已受阻"
                )
                : nil
            return LunaMindmapLeafNode(
                id: "leaf-\(member.item.id)",
                itemId: member.item.id,
                groupId: group.id,
                botName: member.botName,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: member.botName),
                avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: member.botName),
                text: "\(member.botName)：\(leafText)",
                status: st,
                durationText: leafDur,
                isInterrupted: member.isInterrupted
            )
        }
    }

    private static func resolveGroupBlackboardSummary(
        context: LunaTaskNetworkCollabContext,
        fallback: String
    ) -> String? {
        guard context.hasBlackboard else { return nil }
        let candidate = (context.blockerReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? context.blockerReason!
            : (context.summaryText ?? "")
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return sanitizePlainLanguage(trimmed, fallback: fallback, maxLength: 64)
    }

    private static func buildGroupBlackboardMembers(
        context: LunaTaskNetworkCollabContext,
        leaves: [LunaMindmapLeafNode]
    ) -> [LunaMindmapBlackboardMember] {
        if !context.members.isEmpty {
            return context.members.enumerated().map { idx, m in
                let name = (m.shortName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? m
                    .shortName! : (m.botName ?? "专员"))
                let mappedStatus = mapContextMemberStatus(m)
                let label = (m.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? sanitizePlainLanguage(m.statusLabel!, fallback: mappedStatus.label, maxLength: 10)
                    : mappedStatus.label
                let rawAct = (m.interruptionReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? m.interruptionReason!
                    : (m.activitySummary ?? m.taskTitle ?? "")
                return LunaMindmapBlackboardMember(
                    id: m.threadId ?? m.botId ?? "bb-m-\(idx)-\(name)",
                    botName: name,
                    botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: name),
                    status: mappedStatus,
                    statusLabel: label,
                    summary: sanitizePlainLanguage(rawAct, fallback: label, maxLength: 42),
                    isOrchestrator: m.isOrchestrator == true
                )
            }
        }
        return leaves.map { leaf in
            LunaMindmapBlackboardMember(
                id: leaf.id,
                botName: leaf.botName,
                botInitial: leaf.botInitial,
                status: leaf.status,
                statusLabel: leaf.status.label,
                summary: leaf.text,
                isOrchestrator: false
            )
        }
    }

    private static func mapContextMemberStatus(_ member: LunaCollabMemberDTO) -> LunaMindmapNodeStatus {
        let stateRaw = (member.state ?? "").lowercased()
        if member.isInterrupted == true || stateRaw == "interrupted" { return .interrupted }
        if member.hasPendingAction == true || stateRaw == "blocked" { return .decision }
        if stateRaw == "working" { return .working }
        if stateRaw == "done" { return .done }
        return .todo
    }

    static func buildTaskNode(
        from item: LunaMausUnifiedBoardItem,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        let elapsedMin = item.updatedAtMs > 0
            ? max(0, Int((now.timeIntervalSince1970 - item.updatedAtMs / 1000.0) / 60.0)) : 0
        let effectiveSilent = (item.column == .inProgress && !item.isWorking && !item.needsAttention) ? elapsedMin : 0
        let status = classifyNodeStatus(
            item: item,
            isInterrupted: false,
            isStalled: false,
            silentMinutes: effectiveSilent,
            interruptionReason: nil
        )
        let plainSummary = sanitizePlainLanguage(item.subtitle, fallback: makeSingleItemFallbackSummary(status: status))
        let durationText = makeSingleItemDurationText(
            status: status,
            effectiveSilent: effectiveSilent,
            updatedAtMs: item.updatedAtMs,
            now: now
        )
        let botName = item.bot?.name ?? "助手"
        let singleLeaf = makeSingleItemLeaf(
            itemId: item.id,
            botName: botName,
            plainSummary: plainSummary,
            status: status,
            durationText: durationText
        )
        return assembleSingleItemTaskNode(
            item: item,
            botName: botName,
            status: status,
            plainSummary: plainSummary,
            durationText: durationText,
            singleLeaf: singleLeaf,
            now: now,
            calendar: calendar
        )
    }

    private static func makeSingleItemDurationText(
        status: LunaMindmapNodeStatus,
        effectiveSilent: Int,
        updatedAtMs: Double,
        now: Date
    ) -> String? {
        guard status.isBlockedGroup || status == .issue else { return nil }
        let prefix = status == .decision ? "已等" : (status == .interrupted ? "已受阻" : "已静默")
        return formatDurationText(silentMinutes: effectiveSilent, updatedAtMs: updatedAtMs, now: now, prefix: prefix)
    }

    private static func makeSingleItemLeaf(
        itemId: String,
        botName: String,
        plainSummary: String,
        status: LunaMindmapNodeStatus,
        durationText: String?
    ) -> LunaMindmapLeafNode {
        LunaMindmapLeafNode(
            id: "leaf-\(itemId)",
            itemId: itemId,
            groupId: "",
            botName: botName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: botName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: botName),
            text: plainSummary,
            status: status,
            durationText: durationText,
            isInterrupted: false
        )
    }

    private static func assembleSingleItemTaskNode(
        item: LunaMausUnifiedBoardItem,
        botName: String,
        status: LunaMindmapNodeStatus,
        plainSummary: String,
        durationText: String?,
        singleLeaf: LunaMindmapLeafNode,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        LunaMindmapTaskNode(
            id: "item-\(item.id)",
            itemId: item.id,
            groupId: "",
            threadId: item.threadId ?? "",
            botId: item.bot?.id ?? "",
            title: sanitizePlainLanguage(item.title, fallback: "未命名任务", maxLength: 32),
            projectName: extractProjectName(title: item.title, blackboardProject: nil, workspacePath: item.bot?.cwd),
            timeBucket: classifyTimeBucket(updatedAtMs: item.updatedAtMs, now: now, calendar: calendar),
            botName: botName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: botName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: botName),
            status: status,
            statusLabel: status.label,
            plainSummary: plainSummary,
            durationText: durationText,
            actionLabel: status.actionLabel,
            artifactCount: 0,
            hasBlackboard: false,
            blackboardTaskId: nil,
            blackboardDocCount: 0,
            blackboardSummary: nil,
            blackboardMembers: [],
            isMultiBotCollab: false,
            specialistCount: 1,
            isInterrupted: false,
            updatedAtMs: item.updatedAtMs,
            leaves: [singleLeaf]
        )
    }

    private static func makeSingleItemFallbackSummary(status: LunaMindmapNodeStatus) -> String {
        switch status {
        case .decision: "等你确认后继续"
        case .interrupted: "任务受阻，点击查看处理"
        case .working: "正在后台稳步推进"
        case .issue: "较长时间未更新，建议看一眼"
        case .todo: "已排入待办队列"
        case .done: "已完成并交付"
        }
    }

    static func buildBlackboardTaskNodes(
        from blackboards: [LunaCollabBlackboardDTO],
        representedDirs: Set<String>,
        now: Date,
        calendar: Calendar
    ) -> [LunaMindmapTaskNode] {
        guard !blackboards.isEmpty else { return [] }
        var nodes = blackboards.compactMap { bb in
            buildSingleBlackboardTaskNode(bb: bb, representedDirs: representedDirs, now: now, calendar: calendar)
        }
        nodes.sort { a, b in
            let pa = sortPriority(for: a.status)
            let pb = sortPriority(for: b.status)
            if pa != pb { return pa < pb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }
        return Array(nodes.prefix(LunaUIConfigStore.shared.current.board.blackboardNodesLimit))
    }

    private static func mapBlackboardStatus(_ raw: String?) -> LunaMindmapNodeStatus {
        switch (raw ?? "").lowercased() {
        case "waiting_decision", "needs_decision", "pending_approval": .decision
        case "blocked", "interrupted": .interrupted
        case "running", "in_progress", "working": .working
        case "done", "completed": .done
        default: .todo
        }
    }

    private static func resolveBlackboardRawSummary(
        bb: LunaCollabBlackboardDTO,
        status: LunaMindmapNodeStatus
    ) -> String {
        if let firstBlocker = bb.activeBlockers?.first,
           let b = firstBlocker.blocker?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty
        {
            let who = firstBlocker.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return who.isEmpty ? b : "\(who)：\(b)"
        }
        if bb.resolvedTotalSteps > 0 { return "已完成 \(bb.resolvedDoneSteps)/\(bb.resolvedTotalSteps) 步" }
        if bb.resolvedFileCount > 0 { return "已沉淀 \(bb.resolvedFileCount) 份协作报告" }
        return bb.statusLabel ?? status.label
    }

    private static func buildBlackboardMembers(
        tid: String,
        steps: [LunaCollabBlackboardStepDTO]
    ) -> [LunaMindmapBlackboardMember] {
        steps.enumerated().map { idx, step in
            let ownerName = (step.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? step
                .owner! : "专员"
            let stepStatus = mapBlackboardStatus(step.status)
            let label = (step.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? sanitizePlainLanguage(step.statusLabel!, fallback: stepStatus.label, maxLength: 10)
                : stepStatus.label
            let detailRaw = (step.blocker?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? step.blocker!
                :
                ((step.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? step
                    .summary! : (step.title ?? label))
            return LunaMindmapBlackboardMember(
                id: "bb-\(tid)-step-\(idx)-\(step.resolvedId)",
                botName: ownerName,
                botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
                status: stepStatus,
                statusLabel: label,
                summary: sanitizePlainLanguage(detailRaw, fallback: label, maxLength: 42),
                isOrchestrator: false
            )
        }
    }

    private static func buildBlackboardLeaves(
        tid: String,
        members: [LunaMindmapBlackboardMember]
    ) -> [LunaMindmapLeafNode] {
        members.map { m in
            LunaMindmapLeafNode(
                id: "leaf-\(m.id)",
                itemId: "bb:\(tid)",
                groupId: "",
                botName: m.botName,
                botInitial: m.botInitial,
                avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: m.botName),
                text: "\(m.botName)：\(m.summary)",
                status: m.status,
                durationText: nil,
                isInterrupted: m.status == .interrupted
            )
        }
    }

    private static func buildSingleBlackboardTaskNode(
        bb: LunaCollabBlackboardDTO,
        representedDirs: Set<String>,
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode? {
        let tid = bb.resolvedTaskId
        guard !tid.isEmpty else { return nil }
        if let dir = bb.dirName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dir.isEmpty, representedDirs.contains(dir.lowercased())
        {
            return nil
        }

        let st = mapBlackboardStatus(bb.status)
        let rawSummary = resolveBlackboardRawSummary(bb: bb, status: st)
        let members = buildBlackboardMembers(tid: tid, steps: bb.steps ?? [])
        return assembleBlackboardTaskNode(
            bb: bb,
            tid: tid,
            status: st,
            rawSummary: rawSummary,
            members: members,
            now: now,
            calendar: calendar
        )
    }

    private static func assembleBlackboardTaskNode(
        bb: LunaCollabBlackboardDTO,
        tid: String,
        status st: LunaMindmapNodeStatus,
        rawSummary: String,
        members: [LunaMindmapBlackboardMember],
        now: Date,
        calendar: Calendar
    ) -> LunaMindmapTaskNode {
        let ownerName = (bb.owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? bb.owner! : "总控"
        let distinctSpecialists = max(1, Set(members.map(\.botName)).count)
        let durationText = (st.isBlockedGroup && bb.updatedAtMs > 0)
            ? formatDurationText(
                silentMinutes: 0,
                updatedAtMs: bb.updatedAtMs,
                now: now,
                prefix: st == .decision ? "已等" : "已受阻"
            )
            : nil
        let statusLabel = (bb.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? sanitizePlainLanguage(bb.statusLabel!, fallback: st.label, maxLength: 10)
            : st.label

        return LunaMindmapTaskNode(
            id: "bb-\(tid)",
            itemId: "bb:\(tid)",
            groupId: "",
            threadId: "",
            botId: "",
            title: sanitizePlainLanguage(bb.resolvedTitle, fallback: "协同黑板", maxLength: 32),
            projectName: extractProjectName(title: bb.resolvedTitle, blackboardProject: bb.project, workspacePath: nil),
            timeBucket: classifyTimeBucket(updatedAtMs: bb.updatedAtMs, now: now, calendar: calendar),
            botName: ownerName,
            botInitial: LunaTaskNetworkGraphBuilder.botInitial(for: ownerName),
            avatarColorHex: LunaTaskNetworkGraphBuilder.avatarColorHex(for: ownerName),
            status: st,
            statusLabel: statusLabel,
            plainSummary: sanitizePlainLanguage(rawSummary, fallback: st.label, maxLength: 36),
            durationText: durationText,
            actionLabel: "看黑板",
            artifactCount: bb.resolvedFileCount,
            hasBlackboard: true,
            blackboardTaskId: tid,
            blackboardDocCount: bb.resolvedFileCount,
            blackboardSummary: sanitizePlainLanguage(rawSummary, fallback: st.label, maxLength: 72),
            blackboardMembers: members,
            isMultiBotCollab: distinctSpecialists >= 2,
            specialistCount: distinctSpecialists,
            isInterrupted: st == .interrupted,
            updatedAtMs: bb.updatedAtMs,
            leaves: buildBlackboardLeaves(tid: tid, members: members)
        )
    }
}
