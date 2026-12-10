import Foundation
import LunaCore

// MARK: - 构建器核心实现

public enum LunaTaskMindmapBuilder {
    /// 未标明项目来源的默认归类枝干（零硬编码个人项目名）
    public static let defaultProjectBucketTitle: String = "日常与零散"

    /// 静默超时判定阈值（分钟）：非已完成任务超过 30 分钟无推进判为有风险
    public static let silentTimeoutThresholdMinutes: Int = 30

    static let issueKeywords: [String] = [
        "风险", "未验证", "超时", "延期", "失败", "警告", "异常", "重试", "需观察", "部分完成", "待排查", "未通过",
    ]

    static let genericWorkspaceDirNames: Set<String> = [
        "", "/", "~", ".", "..",
        "tmp", "var", "etc", "usr", "opt", "home", "users", "root",
        "desktop", "documents", "downloads", "workspace", "workspaces",
        "default", "shared", "dev", "projects", "repos", "code",
    ]

    static let technicalTagPrefixes: [String] = [
        "thread:", "tool:", "id:", "err:", "code:", "api:", "bot:", "step ", "step:", "http",
    ]

    // MARK: - 通用项目归类规则（零硬编码个人项目名）

    /// 优先级：1) 标题 `[项目短名]` / `【项目短名】` 前缀 → 2) 协同黑板 `project` 字段 → 3) 关联工作区目录名 → 4) 「日常与零散」
    public static func extractProjectName(
        title: String,
        blackboardProject: String? = nil,
        workspacePath: String? = nil
    ) -> String {
        // 1. 读取标题前缀 [项目短名] 或 【项目短名】
        if let bracketName = extractBracketPrefix(from: title) {
            return bracketName
        }

        // 2. 读取协同黑板 project 字段
        if let bbProj = normalizeProjectCandidate(blackboardProject) {
            return bbProj
        }

        // 3. 读取关联工作区目录名（排除系统通用目录名与 UUID 哈希目录）
        if let wsName = extractWorkspaceName(from: workspacePath) {
            return wsName
        }

        // 4. 兜底归入「日常与零散」
        return defaultProjectBucketTitle
    }

    static func extractBracketPrefix(from rawTitle: String) -> String? {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pairs: [(Character, Character)] = [("[", "]"), ("【", "】")]
        for (open, close) in pairs {
            guard trimmed.first == open else { continue }
            let afterOpen = trimmed.index(after: trimmed.startIndex)
            guard let closeIdx = trimmed[afterOpen...].firstIndex(of: close) else { continue }
            let inner = String(trimmed[afterOpen ..< closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let valid = normalizeProjectCandidate(inner) {
                return valid
            }
        }
        return nil
    }

    static func extractWorkspaceName(from rawPath: String?) -> String? {
        guard let raw = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        guard !cleaned.isEmpty else { return nil }
        let lastComponent = (cleaned as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lastComponent.isEmpty else { return nil }
        if genericWorkspaceDirNames.contains(lastComponent.lowercased()) {
            return nil
        }
        if isUUIDOrHashLike(lastComponent) {
            return nil
        }
        return normalizeProjectCandidate(lastComponent)
    }

    static func normalizeProjectCandidate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let lower = cleaned.lowercased()
        if technicalTagPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return nil
        }
        if isUUIDOrHashLike(cleaned) {
            return nil
        }
        // 排除纯数字或纯符号
        let meaningful = cleaned.unicodeScalars
            .contains { CharacterSet.letters.contains($0) || (0x4E00 ... 0x9FFF).contains($0.value) }
        guard meaningful else { return nil }
        if cleaned.count > 18 {
            return String(cleaned.prefix(18))
        }
        return cleaned
    }

    static func isUUIDOrHashLike(_ value: String) -> Bool {
        let lower = value.lowercased()
        let hexAndDash = CharacterSet(charactersIn: "0123456789abcdef-")
        if lower.count >= 16, lower.unicodeScalars.allSatisfy({ hexAndDash.contains($0) }) {
            return true
        }
        return false
    }

    // MARK: - 按时间分组规则（今天 / 昨天 / 本周 / 更早）

    public static func classifyTimeBucket(
        updatedAtMs: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LunaMindmapTimeBucket {
        guard updatedAtMs > 0 else { return .earlier }
        let date = Date(timeIntervalSince1970: updatedAtMs / 1000.0)
        let startOfToday = calendar.startOfDay(for: now)
        if date >= startOfToday {
            return .today
        }
        if let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday),
           date >= startOfYesterday
        {
            return .yesterday
        }
        if let startOfWeekWindow = calendar.date(byAdding: .day, value: -6, to: startOfToday),
           date >= startOfWeekWindow
        {
            return .thisWeek
        }
        return .earlier
    }

    // MARK: - 去技术黑话大白话清洗器

    public static func sanitizePlainLanguage(_ raw: String, fallback: String, maxLength: Int = 28) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }

        text = text.replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "\r", with: " ")

        let replacements: [(String, String)] = [
            ("pending_approval", "等你拍板"),
            ("awaiting_confirmation", "等你确认"),
            ("interrupted", "任务受阻待续"),
            ("blocked", "已受阻"),
            ("timeout", "等待超时"),
            ("timed out", "等待超时"),
            ("HTTP 500", "服务暂时开小差"),
            ("HTTP 502", "服务暂时连不上"),
            ("HTTP 503", "服务正忙"),
            ("HTTP 504", "响应超时"),
            ("HTTP 401", "登录已过期"),
            ("HTTP 403", "暂无访问权限"),
            ("HTTP 404", "找不到内容"),
            ("WebView Error", "画布加载慢了"),
            ("threadId", "对应会话"),
            ("assignmentId", "任务单"),
            ("payload", "数据"),
            ("JSON", "数据"),
        ]
        for (tech, plain) in replacements {
            text = text.replacingOccurrences(of: tech, with: plain, options: .caseInsensitive)
        }

        if let regex = try? NSRegularExpression(
            pattern: "\\[(?:thread|tool|id|err|code|api)[^\\]]*\\]",
            options: .caseInsensitive
        ) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }

        if let pathRegex = try? NSRegularExpression(pattern: "(?:/[A-Za-z0-9._-]+){2,}", options: []) {
            let range = NSRange(text.startIndex..., in: text)
            text = pathRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "相关文件")
        }

        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }

        if text.count > maxLength {
            let idx = text.index(text.startIndex, offsetBy: maxLength)
            return String(text[..<idx]) + "…"
        }
        return text
    }

    /// 格式化卡点/静默滞留时长（大白话）
    public static func formatDurationText(
        silentMinutes: Int,
        updatedAtMs: Double,
        now: Date,
        prefix: String
    ) -> String? {
        let elapsedMin: Int
        if silentMinutes > 0 {
            elapsedMin = silentMinutes
        } else if updatedAtMs > 0 {
            let deltaSec = max(0, now.timeIntervalSince1970 - updatedAtMs / 1000.0)
            elapsedMin = Int(deltaSec / 60.0)
        } else {
            return nil
        }

        if elapsedMin < 1 {
            return "\(prefix)刚刚"
        } else if elapsedMin < 60 {
            return "\(prefix) \(elapsedMin) 分钟"
        } else if elapsedMin < 24 * 60 {
            let hours = elapsedMin / 60
            return "\(prefix) \(hours) 小时"
        } else {
            let days = elapsedMin / (24 * 60)
            return "\(prefix) \(days) 天"
        }
    }

    // MARK: - 节点语义状态判定（状态落在节点色点/徽章，不再当一级主干）

    public static func classifyNodeStatus(
        item: LunaMausUnifiedBoardItem,
        isInterrupted: Bool,
        isStalled: Bool,
        silentMinutes: Int,
        interruptionReason: String?
    ) -> LunaMindmapNodeStatus {
        if isInterrupted { return .interrupted }
        if item.needsAttention || item.column == .inReview { return .decision }

        let combinedText = "\(item.subtitle) \(interruptionReason ?? "")"
        let hasIssueKeyword = issueKeywords.contains { combinedText.localizedCaseInsensitiveContains($0) }

        if item.column == .done {
            return hasIssueKeyword ? .issue : .done
        }
        if isStalled || silentMinutes >= silentTimeoutThresholdMinutes || hasIssueKeyword {
            return .issue
        }
        if item.isWorking || item.column == .inProgress {
            return .working
        }
        return .todo
    }

    // MARK: - 构建老板视角业务维导图树（默认按项目，一键切按时间 + 只看等我拍板）

    public static func buildTree(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        collabContexts: [String: LunaTaskNetworkCollabContext] = [:],
        blackboards: [LunaCollabBlackboardDTO] = [],
        projectsOverview: LunaProjectsOverviewResponse? = nil,
        groupingMode: LunaMindmapGroupingMode = .byProject,
        onlyBlocked: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LunaMindmapTree {
        if groupingMode == .byProject, let overview = projectsOverview, overview.hasConfiguredProjects {
            return buildProjectOverviewTree(
                overview: overview,
                blackboards: blackboards,
                onlyBlocked: onlyBlocked,
                now: now,
                calendar: calendar
            )
        }

        let allTasks = collectAndSortMindmapTasks(
            boardItems: boardItems,
            collabGroups: collabGroups,
            collabContexts: collabContexts,
            blackboards: blackboards,
            now: now,
            calendar: calendar
        )
        let blockedCount = allTasks.filter(\.status.isBlockedGroup).count
        let inProgressCount = allTasks.filter { $0.status == .working || $0.status == .todo }.count
        let issuesCount = allTasks.filter { $0.status == .issue }.count
        let completedCount = allTasks.filter { $0.status == .done }.count
        let visibleTasks = onlyBlocked ? allTasks.filter(\.status.isBlockedGroup) : allTasks
        let branches: [LunaMindmapBranch] = groupingMode == .byProject
            ? buildProjectBranches(from: visibleTasks, onlyBlocked: onlyBlocked)
            : buildTimeBranches(from: visibleTasks, onlyBlocked: onlyBlocked)

        return LunaMindmapTree(
            groupingMode: groupingMode,
            onlyBlocked: onlyBlocked,
            rootTitle: onlyBlocked ? "等你拍板与受阻" : groupingMode.overviewTitle,
            rootSummary: makeMindmapRootSummary(
                totalCount: allTasks.count,
                blockedCount: blockedCount,
                inProgressCount: inProgressCount,
                completedCount: completedCount,
                onlyBlocked: onlyBlocked
            ),
            totalTaskCount: allTasks.count,
            visibleTaskCount: visibleTasks.count,
            blockedCount: blockedCount,
            inProgressCount: inProgressCount,
            issuesCount: issuesCount,
            completedCount: completedCount,
            branches: branches
        )
    }

    private static func collectAndSortMindmapTasks(
        boardItems: [LunaMausUnifiedBoardItem],
        collabGroups: [LunaBoardCollabGroup],
        collabContexts: [String: LunaTaskNetworkCollabContext],
        blackboards: [LunaCollabBlackboardDTO],
        now: Date,
        calendar: Calendar
    ) -> [LunaMindmapTaskNode] {
        var groupedItemIds = Set<String>()
        var allTasks: [LunaMindmapTaskNode] = []
        var representedCollabDirs = Set<String>()

        for group in collabGroups {
            for m in group.members { groupedItemIds.insert(m.item.id) }
            let context = collabContexts[group.id] ?? LunaTaskNetworkCollabContext()
            if let dir = context.collabDir?.trimmingCharacters(in: .whitespacesAndNewlines), !dir.isEmpty {
                representedCollabDirs.insert(dir.lowercased())
            }
            allTasks.append(buildTaskNode(from: group, context: context, now: now, calendar: calendar))
        }
        for item in boardItems where !groupedItemIds.contains(item.id) {
            allTasks.append(buildTaskNode(from: item, now: now, calendar: calendar))
        }
        allTasks.append(contentsOf: buildBlackboardTaskNodes(
            from: blackboards,
            representedDirs: representedCollabDirs,
            now: now,
            calendar: calendar
        ))
        allTasks.sort { a, b in
            let pa = sortPriority(for: a.status)
            let pb = sortPriority(for: b.status)
            if pa != pb { return pa < pb }
            if a.updatedAtMs != b.updatedAtMs { return a.updatedAtMs > b.updatedAtMs }
            return a.id < b.id
        }
        return allTasks
    }

    private static func makeMindmapRootSummary(
        totalCount: Int,
        blockedCount: Int,
        inProgressCount: Int,
        completedCount: Int,
        onlyBlocked: Bool
    ) -> String {
        if totalCount == 0 { return "暂时还没派任务" }
        if onlyBlocked {
            return blockedCount == 0 ? "当前没有需要拍板或受阻的任务" : "\(blockedCount) 项需要你拍板或处理"
        }
        var parts = ["共 \(totalCount) 项"]
        if blockedCount > 0 { parts.append("\(blockedCount) 项等你拍板") }
        if inProgressCount > 0 { parts.append("\(inProgressCount) 项进行中") }
        if completedCount > 0 { parts.append("已完成 \(completedCount)") }
        return parts.joined(separator: " · ")
    }

    static func buildProjectBranches(
        from tasks: [LunaMindmapTaskNode],
        onlyBlocked: Bool
    ) -> [LunaMindmapBranch] {
        guard !tasks.isEmpty else { return [] }
        let grouped = Dictionary(grouping: tasks, by: \.projectName)

        let sortedKeys = grouped.keys.sorted { lhs, rhs in
            let lt = grouped[lhs] ?? []
            let rt = grouped[rhs] ?? []
            let lPending = lt.filter(\.status.isBlockedGroup).count
            let rPending = rt.filter(\.status.isBlockedGroup).count
            if lPending != rPending { return lPending > rPending }

            let lAllDone = !lt.isEmpty && lt.allSatisfy { $0.status == .done }
            let rAllDone = !rt.isEmpty && rt.allSatisfy { $0.status == .done }
            if lAllDone != rAllDone { return !lAllDone }

            // 同级活跃度下，具名项目排在「日常与零散」前面
            let lIsDefault = (lhs == defaultProjectBucketTitle)
            let rIsDefault = (rhs == defaultProjectBucketTitle)
            if lIsDefault != rIsDefault { return !lIsDefault }

            let lLatest = lt.map(\.updatedAtMs).max() ?? 0
            let rLatest = rt.map(\.updatedAtMs).max() ?? 0
            if lLatest != rLatest { return lLatest > rLatest }
            return lhs < rhs
        }

        return sortedKeys.map { projectName in
            let list = grouped[projectName] ?? []
            let doneCount = list.filter { $0.status == .done }.count
            let pendingCount = list.filter(\.status.isBlockedGroup).count
            let activeCount = list.count - doneCount - pendingCount
            let allDone = !list.isEmpty && doneCount == list.count

            let subtitle: String = {
                if onlyBlocked {
                    return "\(pendingCount) 项等你拍板或受阻"
                }
                if pendingCount > 0 {
                    return "进度 \(doneCount)/\(list.count) · \(pendingCount) 项待拍板"
                }
                if allDone {
                    return "全部完成 · \(doneCount)/\(list.count)"
                }
                return "进度 \(doneCount)/\(list.count) · \(max(activeCount, 0)) 项进行中"
            }()

            let kind: LunaMindmapBranchKind = pendingCount > 0 ? .blocked : (allDone ? .completed : .project)
            return LunaMindmapBranch(
                id: "proj-\(projectName)",
                kind: kind,
                title: projectName,
                subtitle: subtitle,
                completedCount: doneCount,
                pendingDecisionCount: pendingCount,
                activeCount: activeCount,
                defaultExpanded: onlyBlocked ? true : !allDone,
                tasks: list
            )
        }
    }

    static func buildTimeBranches(
        from tasks: [LunaMindmapTaskNode],
        onlyBlocked: Bool
    ) -> [LunaMindmapBranch] {
        guard !tasks.isEmpty else { return [] }
        let grouped = Dictionary(grouping: tasks, by: \.timeBucket)

        var branches: [LunaMindmapBranch] = []
        for bucket in LunaMindmapTimeBucket.allCases {
            guard let list = grouped[bucket], !list.isEmpty else { continue }
            let doneCount = list.filter { $0.status == .done }.count
            let pendingCount = list.filter(\.status.isBlockedGroup).count
            let activeCount = list.count - doneCount - pendingCount
            let allDone = doneCount == list.count

            let subtitle: String = {
                if onlyBlocked {
                    return "\(pendingCount) 项等你拍板或受阻"
                }
                if pendingCount > 0 {
                    return "进度 \(doneCount)/\(list.count) · \(pendingCount) 项待拍板"
                }
                if allDone {
                    return "全部完成 · \(doneCount)/\(list.count)"
                }
                return "进度 \(doneCount)/\(list.count) · \(max(activeCount, 0)) 项进行中"
            }()

            let kind: LunaMindmapBranchKind = pendingCount > 0 ? .blocked : (allDone ? .completed : .timeBucket)
            branches.append(LunaMindmapBranch(
                id: "time-\(bucket.rawValue)",
                kind: kind,
                title: bucket.title,
                subtitle: subtitle,
                completedCount: doneCount,
                pendingDecisionCount: pendingCount,
                activeCount: activeCount,
                defaultExpanded: onlyBlocked ? true : !allDone,
                tasks: list
            ))
        }
        return branches
    }
}
