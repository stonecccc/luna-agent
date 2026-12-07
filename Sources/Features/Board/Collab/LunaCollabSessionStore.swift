import Foundation
import Observation
import SwiftUI

// MARK: - 协同任务组共享会话 Store（优先服务端单流聚合 + 本地多子线程兜底）

@MainActor
@Observable
public final class LunaCollabSessionStore {
    public private(set) var group: LunaBoardCollabGroup
    public private(set) var members: [LunaCollabMember] = []
    public private(set) var entries: [LunaCollabTimelineEntry] = []
    public private(set) var artifacts: [LunaCollabArtifactItem] = []
    public private(set) var collabDir: String? = nil
    public private(set) var orchestrator: LunaCollabOrchestratorInfo? = nil
    public private(set) var serverSummary: LunaCollabSummaryDTO? = nil
    public private(set) var serverFlowStages: [LunaCollabFlowStageDTO] = []
    public private(set) var serverHandoffs: [LunaCollabHandoffDTO] = []
    public private(set) var serverMemberExtras: [String: LunaCollabMemberExtraDTO] = [:]

    public private(set) var isLoading: Bool = false
    public private(set) var isRefreshingArtifacts: Bool = false
    public private(set) var isSending: Bool = false
    public private(set) var usingLocalFallback: Bool = false
    public private(set) var lastSyncFailed: Bool = false
    public private(set) var lastError: String? = nil
    public private(set) var artifactError: String? = nil
    public private(set) var openingArtifactId: String? = nil
    public var activeImagePreview: LunaCollabImagePreviewRequest? = nil

    public var selectedMemberFilterKey: String? = nil

    private var latestMessageAt: Double = 0
    private var hasLoadedOnce = false
    private var cachedMemberDTOs: [LunaCollabMemberDTO] = []
    private let maus = LunaMausBotStore.shared

    public init(group: LunaBoardCollabGroup) {
        self.group = group
        self.members = Self.buildLocalMembers(from: group, maus: maus)
        restoreFromLocalCacheSync()
    }

    /// 0ms 秒开：从内存热缓存或本地磁盘恢复上次拉取的群消息、成员状态摘要、合流进度与成果夹清单
    private func restoreFromLocalCacheSync() {
        guard let snap = ChatLocalCache.shared.loadCollabGroupSync(groupKey: group.id) else { return }
        if let dir = snap.collabDir, !dir.isEmpty { self.collabDir = dir }
        if let orch = snap.orchestrator { self.orchestrator = orch }
        if let summary = snap.serverSummary { self.serverSummary = summary }
        if !snap.members.isEmpty {
            self.cachedMemberDTOs = snap.members
            self.members = mapMemberDTOs(snap.members)
        }
        if !snap.entries.isEmpty {
            self.entries = snap.entries.sorted { a, b in
                if a.atMs != b.atMs { return a.atMs < b.atMs }
                return a.id < b.id
            }
        }
        if !snap.artifacts.isEmpty {
            self.artifacts = snap.artifacts
        }
        if snap.latestMessageAt > 0 {
            self.latestMessageAt = snap.latestMessageAt
        } else if let maxAt = self.entries.map(\.atMs).max(), maxAt > 0 {
            self.latestMessageAt = maxAt
        }
    }

    /// 将当前最新聚合消息流、成员状态摘要、合流进度与成果夹清单写入内存热缓存并防抖落盘
    private func persistToLocalCache() {
        let persistentEntries = entries.filter { !$0.id.hasPrefix("optimistic::") }
        guard !persistentEntries.isEmpty || !artifacts.isEmpty || serverSummary != nil else { return }
        let membersToSave = cachedMemberDTOs.isEmpty ? makeMemberDTOsFromCurrentMembers() : cachedMemberDTOs
        let snap = ChatLocalCache.CollabGroupSnapshot(
            groupKey: group.id,
            collabDir: collabDir,
            orchestrator: orchestrator,
            serverSummary: serverSummary,
            members: membersToSave,
            entries: persistentEntries,
            artifacts: artifacts,
            latestMessageAt: latestMessageAt,
            updatedAt: Date().timeIntervalSince1970
        )
        ChatLocalCache.shared.saveCollabGroupAsync(snap)
    }

    private func mapMemberDTOs(_ rawMembers: [LunaCollabMemberDTO]) -> [LunaCollabMember] {
        let itemByThread = Dictionary(group.items.compactMap { item -> (String, LunaMausUnifiedBoardItem)? in
            guard let tid = item.threadId, !tid.isEmpty else { return nil }
            return (tid, item)
        }, uniquingKeysWith: { first, _ in first })

        return rawMembers.enumerated().map { idx, dto in
            let tid = dto.threadId ?? ""
            let name = (dto.botName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = name.isEmpty ? "协作成员" : name
            let short = (dto.shortName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isInt = dto.isInterrupted == true
            let state = LunaCollabMemberState.from(rawState: dto.state, isInterrupted: isInt)
            let label = (dto.statusLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return LunaCollabMember(
                id: tid.isEmpty ? "m-\(idx)-\(dto.botId ?? resolvedName)" : tid,
                threadId: tid,
                botId: dto.botId,
                botName: resolvedName,
                shortName: short.isEmpty ? LunaCollabMember.makeShortName(resolvedName) : short,
                isOrchestrator: dto.isOrchestrator == true,
                taskTitle: (dto.taskTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                state: state,
                statusLabel: label.isEmpty ? state.defaultLabel : label,
                activitySummary: (dto.activitySummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                isInterrupted: isInt,
                interruptionReason: dto.interruptionReason,
                hasPendingAction: dto.hasPendingAction == true,
                updatedAtMs: dto.updatedAtMs ?? 0,
                boardItem: tid.isEmpty ? nil : itemByThread[tid]
            )
        }
        .sorted { a, b in
            if a.state.sortRank != b.state.sortRank { return a.state.sortRank < b.state.sortRank }
            return a.updatedAtMs > b.updatedAtMs
        }
    }

    private func makeMemberDTOsFromCurrentMembers() -> [LunaCollabMemberDTO] {
        members.map { m in
            LunaCollabMemberDTO(
                threadId: m.threadId,
                botId: m.botId,
                botName: m.botName,
                shortName: m.shortName,
                avatarUrl: nil,
                isOrchestrator: m.isOrchestrator,
                taskTitle: m.taskTitle,
                state: m.state.rawValue,
                statusTone: nil,
                statusLabel: m.statusLabel,
                activitySummary: m.activitySummary,
                isInterrupted: m.isInterrupted,
                interruptionReason: m.interruptionReason,
                hasPendingAction: m.hasPendingAction,
                unreadCount: nil,
                messageCount: nil,
                updatedAtMs: m.updatedAtMs
            )
        }
    }

    public func syncGroupSnapshot(_ latest: LunaBoardCollabGroup) {
        guard latest.id == group.id else { return }
        self.group = latest
        if usingLocalFallback || members.isEmpty {
            self.members = Self.buildLocalMembers(from: latest, maus: maus)
        }
    }

    // MARK: - 派生状态（给 UI 直接展示，0 技术黑话）

    public var orchestratorBot: LunaMausBot? {
        if let bid = orchestrator?.botId, !bid.isEmpty,
           let matched = maus.bots.first(where: { $0.id == bid }) {
            return matched
        }
        return maus.primaryBot
    }

    public var orchestratorName: String {
        let serverName = (orchestrator?.botName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !serverName.isEmpty { return serverName }
        return maus.primaryBotName
    }

    public var parentThreadId: String? {
        if let tid = orchestrator?.threadId?.trimmingCharacters(in: .whitespacesAndNewlines), !tid.isEmpty {
            return tid
        }
        for item in group.items {
            if case .customCard(let card) = item.source,
               let pid = card.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
                return pid
            }
            if let tid = item.threadId,
               let bot = item.bot.map({ b in maus.bots.first(where: { $0.id == b.id }) ?? b }),
               let task = bot.tasks?.first(where: { $0.threadId == tid }),
               let pid = task.parentThreadId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
                return pid
            }
        }
        if group.id.hasPrefix("parent:") {
            let pid = String(group.id.dropFirst("parent:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !pid.isEmpty { return pid }
        }
        return nil
    }

    public var headerSubtitle: String {
        if let s = serverSummary?.statusText?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        let specialistCount = max(Set(members.map(\.filterKey)).count, group.distinctSpecialistCount)
        let working = members.filter(\.state.isWorking).count
        let alert = members.filter(\.state.isAlert).count
        if alert > 0 {
            return "\(specialistCount) 人协作 · \(alert) 项需要关注"
        }
        if working > 0 {
            return "\(specialistCount) 人协作 · \(working) 位处理中"
        }
        if !members.isEmpty && members.allSatisfy({ $0.state == .done }) {
            return "\(specialistCount) 人协作 · 全部已完成"
        }
        return "\(specialistCount) 人协作 · 随时可补充要求"
    }

    public var workingMembers: [LunaCollabMember] {
        members.filter { $0.state == .working }
    }

    public var interruptedMembers: [LunaCollabMember] {
        members.filter { $0.isInterrupted }
    }

    public var interruptedBoardItems: [LunaMausUnifiedBoardItem] {
        let localItems = group.interruptedItems
        if !localItems.isEmpty { return localItems }
        return interruptedMembers.compactMap(\.boardItem)
    }

    public var mergedProgressText: String? {
        let active = workingMembers
        guard !active.isEmpty else { return nil }
        if let serverText = serverSummary?.mergedProgressText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !serverText.isEmpty {
            return serverText
        }
        let snippets = active.prefix(2).map { m -> String in
            let summary = m.activitySummary.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = summary.isEmpty ? "正在推进中" : summary
            return "\(m.shortName)\(safe)"
        }
        let tail = active.count > 2 ? " 等" : ""
        return "\(active.count) 人干活中：\(snippets.joined(separator: " · "))\(tail)"
    }

    public var filteredEntries: [LunaCollabTimelineEntry] {
        guard let filterKey = selectedMemberFilterKey else { return entries }
        return entries.filter { entry in
            if entry.isUser { return true }
            return entry.memberFilterKey == filterKey
        }
    }

    public var selectedFilterMember: LunaCollabMember? {
        guard let key = selectedMemberFilterKey else { return nil }
        return members.first { $0.filterKey == key }
    }

    /// 可用于 `@` 快选的成员（去重，首位为总管，其后为组内专员）
    public var mentionCandidates: [(id: String, name: String, shortName: String, isOrchestrator: Bool, member: LunaCollabMember?)] {
        var result: [(id: String, name: String, shortName: String, isOrchestrator: Bool, member: LunaCollabMember?)] = []
        var seen = Set<String>()
        let chiefId = orchestratorBot?.id ?? "orchestrator"
        let chiefName = orchestratorName
        result.append((id: chiefId, name: chiefName, shortName: chiefName, isOrchestrator: true, member: nil))
        seen.insert(chiefId)
        seen.insert(chiefName.lowercased())

        for m in members where !m.isOrchestrator {
            let key = m.botId ?? m.botName.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append((id: m.id, name: m.botName, shortName: m.shortName, isOrchestrator: false, member: m))
        }
        return result
    }

    public func resolveBot(for entry: LunaCollabTimelineEntry) -> LunaMausBot? {
        if let bid = entry.botId, !bid.isEmpty,
           let matched = maus.bots.first(where: { $0.id == bid }) {
            return matched
        }
        if let matched = maus.bots.first(where: { $0.name == entry.botName }) {
            return matched
        }
        if entry.isOrchestrator { return orchestratorBot }
        return group.items.first(where: { $0.threadId == entry.threadId })?.bot ?? orchestratorBot
    }

    public func resolveBot(for member: LunaCollabMember) -> LunaMausBot? {
        if let bid = member.botId, !bid.isEmpty,
           let matched = maus.bots.first(where: { $0.id == bid }) {
            return matched
        }
        if let matched = maus.bots.first(where: { $0.name == member.botName }) {
            return matched
        }
        return member.boardItem?.bot
    }

    public func resolveBoardItem(for entry: LunaCollabTimelineEntry) -> LunaMausUnifiedBoardItem? {
        if let exact = group.items.first(where: { $0.threadId == entry.threadId }) {
            return exact
        }
        if let bid = entry.botId, let byBot = group.items.first(where: { $0.bot?.id == bid }) {
            return byBot
        }
        return nil
    }

    // MARK: - 加载与增量刷新（服务端单流聚合优先 + 本地多子线程兜底）

    public func loadInitial() async {
        guard !hasLoadedOnce else {
            await refresh(incremental: true)
            return
        }
        hasLoadedOnce = true
        await refresh(incremental: false)
    }

    public func refresh(incremental: Bool) async {
        guard maus.isConfigured else {
            lastError = "尚未连接服务，请先在右上角完成配对后再试。"
            return
        }
        if !incremental && entries.isEmpty {
            isLoading = true
        }
        defer { isLoading = false }

        let usedServer = await fetchServerFeed(incremental: incremental)
        if usedServer {
            usingLocalFallback = false
            lastSyncFailed = false
            lastError = nil
            return
        }

        // 服务端单流接口不可用（例如老版网关或临时断网）时，无感降级到本地并发拉取子线程并合并
        usingLocalFallback = true
        await loadLocalFallbackFeed()
    }

    private func fetchServerFeed(incremental: Bool) async -> Bool {
        let threadIds = Array(Set(group.items.compactMap(\.threadId).filter { !$0.isEmpty })).prefix(24)
        var payload: [String: Any] = [
            "groupKey": group.id,
            "title": group.title,
            "threadIds": Array(threadIds),
            "mode": "digest",
            "limit": 80,
            "perThreadLimit": 30
        ]
        if let pid = parentThreadId, !pid.isEmpty {
            payload["parentThreadId"] = pid
        }
        if incremental, latestMessageAt > 0 {
            payload["sinceAt"] = Int64(latestMessageAt)
        }
        if let dir = collabDir, !dir.isEmpty {
            payload["collabDir"] = dir
        }

        let memberHints: [[String: Any]] = group.members.compactMap { m in
            guard let tid = m.item.threadId, !tid.isEmpty else { return nil }
            var dict: [String: Any] = [
                "threadId": tid,
                "botName": m.botName,
                "taskTitle": m.cleanTaskTitle,
                "isInterrupted": m.isInterrupted
            ]
            if let bid = m.item.bot?.id { dict["botId"] = bid }
            if let reason = m.interruptionReason { dict["interruptionReason"] = reason }
            return dict
        }
        if !memberHints.isEmpty {
            payload["members"] = memberHints
        }

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: maus.baseURL,
                token: maus.resolvedToken,
                path: "/api/collab-groups/feed",
                method: "POST",
                jsonBody: payload,
                timeout: 18
            )
            guard (200...299).contains(http.statusCode) else { return false }
            let decoded = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaCollabFeedResponse.self, from: data)
            }.value
            guard let feed = decoded, feed.ok != false else { return false }

            applyServerFeed(feed, incremental: incremental)
            return true
        } catch {
            return false
        }
    }

    private func applyServerFeed(_ feed: LunaCollabFeedResponse, incremental: Bool) {
        if let orch = feed.orchestrator {
            self.orchestrator = orch
        }
        if let summary = feed.summary {
            self.serverSummary = summary
        }
        if let rawMembers = feed.members, !rawMembers.isEmpty {
            self.cachedMemberDTOs = rawMembers
            self.members = mapMemberDTOs(rawMembers)
        }

        if let rawMsgs = feed.messages {
            let incoming: [LunaCollabTimelineEntry] = rawMsgs.compactMap { dto in
                guard let msg = dto.message else { return nil }
                let entryId = (dto.id?.isEmpty == false ? dto.id! : msg.id)
                let tid = dto.threadId ?? ""
                let name = (dto.botName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedName = name.isEmpty ? (dto.isOrchestrator == true ? orchestratorName : "协作成员") : name
                let short = (dto.shortName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sType: LunaCollabTimelineEntry.SenderType = {
                    switch (dto.senderType ?? "").lowercased() {
                    case "user": return .user
                    case "orchestrator": return .orchestrator
                    case "dispatch": return .dispatch
                    default:
                        if msg.isUser || (dto.role ?? "").lowercased() == "user" { return .user }
                        return dto.isOrchestrator == true ? .orchestrator : .specialist
                    }
                }()
                let ts = dto.at ?? msg.at ?? 0
                return LunaCollabTimelineEntry(
                    id: "\(tid)::\(entryId)",
                    threadId: tid,
                    botId: dto.botId,
                    botName: resolvedName,
                    shortName: short.isEmpty ? LunaCollabMember.makeShortName(resolvedName) : short,
                    isOrchestrator: dto.isOrchestrator == true || sType == .orchestrator,
                    senderType: sType,
                    atMs: ts,
                    stageBadge: dto.stageBadge,
                    collapsedStepsCount: dto.collapsedStepsCount ?? 0,
                    isPendingAction: dto.isPendingAction == true || msg.isWidget,
                    inlineDocs: dto.inlineDocs ?? [],
                    message: msg
                )
            }

            if incremental && !self.entries.isEmpty {
                var byId: [String: LunaCollabTimelineEntry] = [:]
                for old in self.entries where !old.id.hasPrefix("optimistic::") {
                    byId[old.id] = old
                }
                for item in incoming {
                    byId[item.id] = item
                }
                // 保留 30 秒内未落盘的乐观发送消息
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                for old in self.entries where old.id.hasPrefix("optimistic::") {
                    guard nowMs - old.atMs < 35_000 else { continue }
                    let norm = old.message.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let exists = byId.values.contains {
                        $0.isUser && $0.message.displayText.trimmingCharacters(in: .whitespacesAndNewlines) == norm
                    }
                    if !exists { byId[old.id] = old }
                }
                self.entries = byId.values.sorted { a, b in
                    if a.atMs != b.atMs { return a.atMs < b.atMs }
                    return a.id < b.id
                }
            } else if !incoming.isEmpty || self.entries.isEmpty {
                var byId: [String: LunaCollabTimelineEntry] = [:]
                for item in incoming {
                    byId[item.id] = item
                }
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                for old in self.entries where old.id.hasPrefix("optimistic::") {
                    guard nowMs - old.atMs < 35_000 else { continue }
                    let norm = old.message.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let exists = byId.values.contains {
                        $0.isUser && $0.message.displayText.trimmingCharacters(in: .whitespacesAndNewlines) == norm
                    }
                    if !exists { byId[old.id] = old }
                }
                self.entries = byId.values.sorted { a, b in
                    if a.atMs != b.atMs { return a.atMs < b.atMs }
                    return a.id < b.id
                }
            }
        }

        if let maxAt = feed.latestMessageAt, maxAt > latestMessageAt {
            latestMessageAt = maxAt
        } else if let maxEntry = entries.map(\.atMs).max(), maxEntry > latestMessageAt {
            latestMessageAt = maxEntry
        }

        if let stages = feed.flowStages {
            self.serverFlowStages = stages
        }
        if let handoffs = feed.handoffs {
            self.serverHandoffs = handoffs
        }
        if let extras = feed.memberExtras {
            self.serverMemberExtras = extras
        }
        if let art = feed.artifacts {
            if let dir = art.collabDir, !dir.isEmpty { self.collabDir = dir }
            if let list = art.items {
                self.artifacts = list
            }
        }

        persistToLocalCache()
    }

    // MARK: - 本地多子线程并发聚合兜底（Phase 1 兜底）

    private func loadLocalFallbackFeed() async {
        let tids = Array(Set(group.items.compactMap(\.threadId).filter { !$0.isEmpty })).prefix(12)
        await withTaskGroup(of: Void.self) { tg in
            for tid in tids {
                tg.addTask {
                    await self.maus.loadMessages(threadId: tid, limit: 25)
                    await self.maus.loadJob(threadId: tid)
                }
            }
        }

        self.members = Self.buildLocalMembers(from: group, maus: maus)

        var merged: [LunaCollabTimelineEntry] = []
        var localArtifacts: [LunaCollabArtifactItem] = []
        var seenArtifactKeys = Set<String>()

        for member in members where !member.threadId.isEmpty {
            let rawMsgs = maus.messagesByThread[member.threadId] ?? []
            let cleaned = LunaWorkNoiseFilter.filterChatDisplayMessages(rawMsgs).visible
            for msg in cleaned.suffix(20) {
                let text = msg.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                let isDispatch = msg.isUser && (text.contains("[From @") || text.contains("【主 Bot") || text.contains("Done when:"))
                let sType: LunaCollabTimelineEntry.SenderType = isDispatch ? .dispatch : (msg.isUser ? .user : .specialist)

                // 提取本地消息附件作为交付物兜底
                let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
                let mdSplit = LunaMarkdownLinkExtractor.extract(fromText: extracted.cleanText, files: extracted.files)
                for doc in mdSplit.markdownDocs {
                    let key = doc.urlOrPath.isEmpty ? doc.title : doc.urlOrPath
                    if seenArtifactKeys.insert(key).inserted {
                        localArtifacts.append(LunaCollabArtifactItem(
                            id: "local-doc:\(key)",
                            source: "message_link",
                            title: doc.title,
                            fileName: doc.title,
                            ext: ".md",
                            mimeType: "text/markdown",
                            sizeBytes: nil,
                            updatedAt: nil,
                            updatedAtMs: msg.at,
                            summary: nil,
                            relativePath: nil,
                            contentUrl: doc.urlOrPath.isEmpty ? nil : doc.urlOrPath,
                            threadId: member.threadId,
                            botName: member.botName
                        ))
                    }
                }

                merged.append(LunaCollabTimelineEntry(
                    id: "\(member.threadId)::\(msg.id)",
                    threadId: member.threadId,
                    botId: member.botId,
                    botName: member.botName,
                    shortName: member.shortName,
                    isOrchestrator: member.isOrchestrator,
                    senderType: sType,
                    atMs: msg.at ?? 0,
                    stageBadge: msg.isWidget ? "待确认" : (msg.isUser ? nil : (member.state == .done ? "已交稿" : "进展更新")),
                    collapsedStepsCount: 0,
                    isPendingAction: msg.isWidget,
                    inlineDocs: [],
                    message: msg
                ))
            }
        }

        if !merged.isEmpty || self.entries.isEmpty {
            self.entries = merged.sorted { a, b in
                if a.atMs != b.atMs { return a.atMs < b.atMs }
                return a.id < b.id
            }
        }
        if !localArtifacts.isEmpty {
            self.artifacts = localArtifacts
        }
        if let maxEntry = entries.map(\.atMs).max(), maxEntry > latestMessageAt {
            latestMessageAt = maxEntry
        }
        self.lastSyncFailed = (maus.lastError != nil && !maus.isConnected)
        self.lastError = nil
        persistToLocalCache()
    }

    private static func buildLocalMembers(from group: LunaBoardCollabGroup, maus: LunaMausBotStore) -> [LunaCollabMember] {
        group.members.map { m in
            let state = LunaCollabMemberState.from(activityState: m.state, isInterrupted: m.isInterrupted)
            let tid = m.item.threadId ?? ""
            let liveBot = m.item.bot.map { b in maus.bots.first(where: { $0.id == b.id }) ?? b }
            let name = liveBot?.name ?? m.botName
            return LunaCollabMember(
                id: m.id,
                threadId: tid,
                botId: liveBot?.id,
                botName: name,
                shortName: LunaCollabMember.makeShortName(name),
                isOrchestrator: maus.isPrimaryBot(liveBot),
                taskTitle: m.cleanTaskTitle,
                state: state,
                statusLabel: state.defaultLabel,
                activitySummary: m.cleanTaskTitle,
                isInterrupted: m.isInterrupted,
                interruptionReason: m.interruptionReason,
                hasPendingAction: m.item.needsAttention || m.state == .blocked,
                updatedAtMs: m.item.updatedAtMs,
                boardItem: m.item
            )
        }
        .sorted { a, b in
            if a.state.sortRank != b.state.sortRank { return a.state.sortRank < b.state.sortRank }
            return a.updatedAtMs > b.updatedAtMs
        }
    }

    // MARK: - 成果夹抽屉刷新与全文精读

    public func refreshArtifacts() async {
        guard maus.isConfigured else { return }
        isRefreshingArtifacts = true
        artifactError = nil
        defer { isRefreshingArtifacts = false }

        let encodedGroup = group.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? group.id
        var queryItems: [String] = []
        let tids = Array(Set(group.items.compactMap(\.threadId).filter { !$0.isEmpty })).prefix(24)
        if !tids.isEmpty {
            queryItems.append("threadIds=\(tids.joined(separator: ","))")
        }
        if let encodedTitle = group.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            queryItems.append("title=\(encodedTitle)")
        }
        if let dir = collabDir, !dir.isEmpty,
           let encodedDir = dir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            queryItems.append("collabDir=\(encodedDir)")
        }
        let query = queryItems.isEmpty ? "" : "?\(queryItems.joined(separator: "&"))"

        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: maus.baseURL,
                token: maus.resolvedToken,
                path: "/api/collab-groups/\(encodedGroup)/artifacts\(query)",
                method: "GET",
                timeout: 15
            )
            guard (200...299).contains(http.statusCode) else { return }
            let env = await Task.detached(priority: .userInitiated) {
                try? APIClient.decoder.decode(LunaCollabArtifactsEnvelope.self, from: data)
            }.value
            if let env, env.ok != false {
                if let dir = env.collabDir, !dir.isEmpty { self.collabDir = dir }
                if let items = env.items { self.artifacts = items }
                persistToLocalCache()
            }
        } catch {
            if artifacts.isEmpty {
                artifactError = "暂时无法刷新成果夹，请稍后重试。"
            }
        }
    }

    public func openArtifact(_ item: LunaCollabArtifactItem) async -> String? {
        openingArtifactId = item.id
        defer { openingArtifactId = nil }

        // 1. 黑板文本类文档：优先走 /api/collab-groups/:groupKey/artifacts/:fileName 拉取正文并在原生阅读器打开
        if (item.source ?? "").lowercased() == "blackboard" || (item.contentUrl ?? "").contains("/api/collab-groups/") {
            let path: String
            if let rawUrl = item.contentUrl, rawUrl.hasPrefix("/") {
                path = rawUrl
            } else {
                let groupSeg = (collabDir ?? group.id).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? group.id
                let fileSeg = item.resolvedFileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.resolvedFileName
                var qs: [String] = []
                if let dir = collabDir, !dir.isEmpty,
                   let enc = dir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    qs.append("collabDir=\(enc)")
                }
                if let encTitle = group.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    qs.append("title=\(encTitle)")
                }
                path = "/api/collab-groups/\(groupSeg)/artifacts/\(fileSeg)" + (qs.isEmpty ? "" : "?\(qs.joined(separator: "&"))")
            }

            do {
                let (data, http) = try await APIClient.shared.send(
                    baseURL: maus.baseURL,
                    token: maus.resolvedToken,
                    path: path,
                    method: "GET",
                    timeout: 18
                )
                guard (200...299).contains(http.statusCode) else {
                    return "这份文档暂时打不开，点一下重试加载。"
                }
                let detail = await Task.detached(priority: .userInitiated) {
                    try? APIClient.decoder.decode(LunaCollabArtifactDetailEnvelope.self, from: data)
                }.value
                if let content = detail?.artifact?.content, !content.isEmpty {
                    let title = detail?.artifact?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                    LunaMarkdownReaderPresenter.shared.openInlineMarkdown(content, title: (title?.isEmpty == false ? title! : item.resolvedTitle))
                    return nil
                }
                return "这份文档内容为空，暂时无法阅读。"
            } catch {
                return "这份文档暂时打不开，请检查网络后重试。"
            }
        }

        // 2. 消息附件、图片或外部网页链接：按类型分流到全屏图片预览 / 内置浏览器 / Markdown 阅读器
        if let raw = item.contentUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let fullURL: URL?
            if raw.hasPrefix("/") {
                let base = APIClient.trimBaseURL(maus.baseURL)
                fullURL = URL(string: base + raw)
            } else {
                fullURL = URL(string: raw)
            }
            if let fullURL {
                if item.isImageLike {
                    activeImagePreview = LunaCollabImagePreviewRequest(
                        id: item.id,
                        title: item.resolvedTitle,
                        url: fullURL,
                        botName: item.botName
                    )
                    return nil
                }
                if item.isMarkdownLike || LunaMarkdownDocumentDetector.isMarkdownURL(fullURL) {
                    LunaMarkdownReaderPresenter.shared.openRemoteURL(fullURL, title: item.resolvedTitle)
                    return nil
                }
                #if os(iOS)
                if LunaInAppBrowserPresenter.shared.openRawWebURL(fullURL) {
                    return nil
                }
                #elseif os(macOS)
                if NSWorkspace.shared.open(fullURL) {
                    return nil
                }
                #endif
                LunaMarkdownReaderPresenter.shared.openRemoteURL(fullURL, title: item.resolvedTitle)
                return nil
            }
        }
        return "这份内容暂时打不开，可能是网络波动，点一下重新加载。"
    }

    public func openInlineDoc(_ doc: LunaCollabInlineDocDTO) async -> String? {
        let synthetic = LunaCollabArtifactItem(
            id: doc.id,
            source: "blackboard",
            title: doc.resolvedTitle,
            fileName: doc.fileName,
            ext: ".md",
            mimeType: "text/markdown",
            sizeBytes: nil,
            updatedAt: nil,
            updatedAtMs: nil,
            summary: doc.summary,
            relativePath: doc.relativePath,
            contentUrl: doc.contentUrl,
            threadId: nil,
            botName: nil
        )
        return await openArtifact(synthetic)
    }

    // MARK: - 智能路由发送（默认总管 / @专员直达 / 引用直达）

    public func resolveSendRoute(
        rawText: String,
        explicitTargetMember: LunaCollabMember? = nil,
        quotedEntry: LunaCollabTimelineEntry? = nil
    ) -> (route: LunaCollabSendRoute?, cleanedText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. 优先识别文本前缀的 @专员名 / @短名
        if trimmed.hasPrefix("@") {
            let afterAt = String(trimmed.dropFirst())
            for m in members where !m.isOrchestrator {
                for alias in [m.botName, m.shortName] where !alias.isEmpty {
                    if afterAt.hasPrefix(alias) {
                        let rest = String(afterAt.dropFirst(alias.count))
                        if rest.isEmpty || rest.first?.isWhitespace == true || rest.first == ":" || rest.first == "：" {
                            if let bot = resolveBot(for: m) {
                                let tid = m.threadId.isEmpty ? bot.activeThreadId : m.threadId
                                return (
                                    LunaCollabSendRoute(bot: bot, threadId: tid, displayName: m.botName, isOrchestrator: false),
                                    trimmed
                                )
                            }
                        }
                    }
                }
            }
            // 若显式 @ 了总管
            if afterAt.hasPrefix(orchestratorName), let chief = orchestratorBot {
                let tid = parentThreadId ?? chief.activeThreadId
                return (
                    LunaCollabSendRoute(bot: chief, threadId: tid, displayName: orchestratorName, isOrchestrator: true),
                    trimmed
                )
            }
        }

        // 2. 显式点选的目标专员
        if let explicit = explicitTargetMember, let bot = resolveBot(for: explicit) {
            let tid = explicit.threadId.isEmpty ? bot.activeThreadId : explicit.threadId
            return (
                LunaCollabSendRoute(bot: bot, threadId: tid, displayName: explicit.botName, isOrchestrator: explicit.isOrchestrator),
                trimmed
            )
        }

        // 3. 引用回复某位专员的消息 → 自动路由回该专员独立线程
        if let quoted = quotedEntry, !quoted.isUser, !quoted.isOrchestrator,
           let bot = resolveBot(for: quoted) {
            let tid = quoted.threadId.isEmpty ? bot.activeThreadId : quoted.threadId
            return (
                LunaCollabSendRoute(bot: bot, threadId: tid, displayName: quoted.botName, isOrchestrator: false),
                trimmed
            )
        }

        // 4. 默认路由给总管统筹
        if let chief = orchestratorBot {
            let tid = parentThreadId ?? chief.activeThreadId
            return (
                LunaCollabSendRoute(bot: chief, threadId: tid, displayName: orchestratorName, isOrchestrator: true),
                trimmed
            )
        }

        // 兜底：若无总管，发给组内第一位可用成员
        if let first = members.first, let bot = resolveBot(for: first) {
            let tid = first.threadId.isEmpty ? bot.activeThreadId : first.threadId
            return (
                LunaCollabSendRoute(bot: bot, threadId: tid, displayName: first.botName, isOrchestrator: first.isOrchestrator),
                trimmed
            )
        }
        return (nil, trimmed)
    }

    public func sendMessage(
        text: String,
        images: [LunaPendingChatImage],
        files: [LunaPendingChatFile],
        explicitTargetMember: LunaCollabMember? = nil,
        quotedEntry: LunaCollabTimelineEntry? = nil
    ) async -> String? {
        let resolved = resolveSendRoute(rawText: text, explicitTargetMember: explicitTargetMember, quotedEntry: quotedEntry)
        guard let route = resolved.route else {
            return "当前找不到可接收消息的同事，请下拉刷新后重试。"
        }

        isSending = true
        defer { isSending = false }

        // 若路由到总管且当前发送的是总管主线程（非专属父线程），自动附带简短任务组标识，确保总管理解上下文
        var outgoingText = resolved.cleanedText
        if route.isOrchestrator,
           let chief = orchestratorBot,
           route.threadId == chief.activeThreadId,
           !outgoingText.isEmpty,
           !outgoingText.contains(group.title) {
            outgoingText = "【任务：\(group.title)】\n\(outgoingText)"
        }

        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let optimisticMsg = LunaMausMessage(
            id: "local-collab-\(UUID().uuidString)",
            at: nowMs,
            role: "user",
            kind: "text",
            text: text,
            displayTextOverride: text
        )
        let optimisticEntry = LunaCollabTimelineEntry(
            id: "optimistic::\(optimisticMsg.id)",
            threadId: route.threadId,
            botId: route.bot.id,
            botName: route.displayName,
            shortName: LunaCollabMember.makeShortName(route.displayName),
            isOrchestrator: route.isOrchestrator,
            senderType: .user,
            atMs: nowMs,
            stageBadge: route.isOrchestrator ? nil : "直发 \(LunaCollabMember.makeShortName(route.displayName))",
            collapsedStepsCount: 0,
            isPendingAction: false,
            inlineDocs: [],
            message: optimisticMsg
        )
        entries.append(optimisticEntry)

        let ok = await maus.sendMessage(
            to: route.bot,
            threadId: route.threadId,
            text: outgoingText,
            images: images,
            files: files
        )

        if ok {
            lastError = nil
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                await self?.refresh(incremental: true)
            }
            return nil
        } else {
            entries.removeAll { $0.id == optimisticEntry.id }
            let friendly = maus.lastError ?? "没连上网，消息还留着，点一下重新发送。"
            lastError = friendly
            return friendly
        }
    }

    public func interruptActiveOrchestratorIfNeeded() {
        guard let chief = orchestratorBot else { return }
        let tid = parentThreadId ?? chief.activeThreadId
        Task {
            await maus.interrupt(bot: chief, threadId: tid)
            await refresh(incremental: true)
        }
    }
}
