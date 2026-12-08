import SwiftUI

// MARK: - 看板任务一体化视图数据模型与提取器

struct LunaBoardPlanStep: Identifiable {
    let id: Int
    let title: String
    let isDone: Bool
}

struct LunaBoardThinkingEntry: Identifiable, Equatable {
    let id: String
    let timestamp: Date
    let title: String
    let detail: String?
    let tools: [LunaMausDigestTool]
    let changedFiles: [String]
    let durationMs: Double?
    let repeatCount: Int
    let isFailed: Bool

    init(
        id: String, timestamp: Date, title: String, detail: String? = nil,
        tools: [LunaMausDigestTool] = [], changedFiles: [String] = [],
        durationMs: Double? = nil, repeatCount: Int = 1, isFailed: Bool = false
    ) {
        self.id = id; self.timestamp = timestamp; self.title = title; self.detail = detail
        self.tools = tools; self.changedFiles = changedFiles; self.durationMs = durationMs
        self.repeatCount = max(repeatCount, 1); self.isFailed = isFailed
    }

    var formattedDuration: String? { Self.formatDuration(ms: durationMs) }

    var hasExpandableContent: Bool {
        if let d = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty, d != title { return true }
        return !changedFiles.isEmpty || tools.count > 1
    }

    static func formatDuration(ms: Double?) -> String? {
        guard let ms, ms.isFinite, ms >= 1000 else { return nil }
        let secs = Int((ms / 1000.0).rounded())
        guard secs > 0 else { return nil }
        if secs < 60 { return "\(secs)秒" }
        let mins = secs / 60, remSecs = secs % 60
        if mins < 60 { return remSecs == 0 ? "\(mins)分钟" : "\(mins)分\(String(format: "%02d", remSecs))秒" }
        let hours = mins / 60, remMins = mins % 60
        return remMins == 0 ? "\(hours)小时" : "\(hours)小时\(remMins)分"
    }
}

struct LunaBoardThinkingOverview {
    let entries: [LunaBoardThinkingEntry]
    let totalStepCount: Int
    let totalDurationMs: Double?

    var collapsedSummaryText: String {
        var parts: [String] = []
        if totalStepCount > 0 { parts.append("共 \(totalStepCount) 步") }
        else if !entries.isEmpty { parts.append("共 \(entries.count) 条记录") }
        if let dur = LunaBoardThinkingEntry.formatDuration(ms: totalDurationMs) { parts.append("总耗时 \(dur)") }
        return parts.joined(separator: "，")
    }
}

struct LunaStructuredDeliverable {
    let headline: String
    let highlights: [String]
    let fullCleanedMarkdown: String
    let hasExpandableDetails: Bool

    private final class CacheBox: NSObject {
        let value: LunaStructuredDeliverable
        init(_ value: LunaStructuredDeliverable) { self.value = value }
    }

    private static let cache: NSCache<NSString, CacheBox> = {
        let c = NSCache<NSString, CacheBox>()
        c.countLimit = 80; c.totalCostLimit = 2 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "board.structuredDeliverable", cache: c)
        return c
    }()

    private static let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#)
    private static let fileParenRegex = try? NSRegularExpression(pattern: #"[（\(][^）\)]*\.(swift|pbxproj|sh|json|mjs|md)[^）\)]*[）\)]"#, options: .caseInsensitive)
    private static let numberedListRegex = try? NSRegularExpression(pattern: #"^\d+[\.\)、]\s+"#)
    private static let listMarkerRegex = try? NSRegularExpression(pattern: #"^(\-\s+|\*\s+|•\s+|\d+[\.\)、]\s+)"#)
    private static let headingPrefixRegex = try? NSRegularExpression(pattern: #"^#{1,6}\s*"#)
    private static let multiSpaceRegex = try? NSRegularExpression(pattern: #"\s{2,}"#)
    private static let noisePrefixes = [
        "upload id", "file id", "git 提交", "git commit", "源码隐私自检",
        "安装包隐私自检", "grep ", "unzip -l", "archive ", "file:///users/"
    ]

    private static func replace(_ regex: NSRegularExpression?, in s: String, with template: String) -> String {
        guard let regex else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: template)
    }

    static func parse(from raw: String) -> LunaStructuredDeliverable {
        let key = "\(raw.count)|\(raw.hashValue)" as NSString
        if let hit = cache.object(forKey: key) { return hit.value }

        let cleanedFull = LunaRichMessageView.simplifyLocalFileLinks(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var headline = ""
        var bullets: [String] = []
        var nonEmptyLineCount = 0

        for line in cleanedFull.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "---", trimmed != "***", !trimmed.hasPrefix("```") else { continue }
            nonEmptyLineCount += 1
            if trimmed.hasPrefix("#") { continue }

            let isBullet = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ")
                || (numberedListRegex?.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)) != nil)
            let plain = stripInlineMarkdown(trimmed)
            guard !plain.isEmpty else { continue }

            if headline.isEmpty && !isBullet {
                headline = plain
            } else if isBullet {
                let cleanItem = stripInlineMarkdown(replace(listMarkerRegex, in: trimmed, with: "").trimmingCharacters(in: .whitespaces))
                if !cleanItem.isEmpty, !isPureTechnicalNoiseLine(cleanItem), bullets.count < 5 {
                    bullets.append(shortenBullet(cleanItem))
                }
            } else if headline.isEmpty {
                headline = plain
            }
        }

        if headline.isEmpty {
            if let first = bullets.first { headline = first; bullets.removeFirst() }
            else { headline = stripInlineMarkdown(String(cleanedFull.prefix(160))) }
        }

        let hasMore = cleanedFull.count > (headline.count + bullets.joined().count + 36) || nonEmptyLineCount > (bullets.count + 2)
        let result = LunaStructuredDeliverable(headline: headline, highlights: bullets, fullCleanedMarkdown: cleanedFull, hasExpandableDetails: hasMore)
        cache.setObject(CacheBox(result), forKey: key, cost: cleanedFull.utf8.count + 256)
        return result
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        var s = replace(linkRegex, in: LunaRichMessageView.simplifyLocalFileLinks(text), with: "$1")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        s = replace(headingPrefixRegex, in: s, with: "")
        s = replace(fileParenRegex, in: s, with: "")
        s = replace(multiSpaceRegex, in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isPureTechnicalNoiseLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        return noisePrefixes.contains { lower.hasPrefix($0) } || lower.contains("uploadid") || lower.contains("fileid")
    }

    private static func shortenBullet(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 96 else { return clean }
        let prefixStr = String(clean.prefix(96))
        if let idx = prefixStr.lastIndex(where: { $0 == "。" || $0 == "；" }),
           prefixStr.distance(from: prefixStr.startIndex, to: idx) >= 24 {
            return String(prefixStr[...idx])
        }
        return prefixStr + "…"
    }
}

extension LunaMausBoardTaskDetailView {
    private static let planPrefixRegex = try? NSRegularExpression(pattern: #"^(\[[xX ]\]|✓|○)\s*"#)
    private static let aggregateNoiseRegex = try? NSRegularExpression(pattern: #"^(完成了|执行了)\s*\d+\s*步操作"#)

    // MARK: - 双层保障静态提取器

    static func extractPlanSteps(
        summary: LunaMausBoardSummary?,
        card: LunaMausBoardCard?,
        task: LunaMausTask?,
        messages: [LunaMausMessage],
        fallbackTitle: String,
        isDoneColumn: Bool
    ) -> [LunaBoardPlanStep] {
        let structuredPlan = summary?.plan ?? task?.plan ?? []
        if !structuredPlan.isEmpty {
            return structuredPlan.enumerated().map { idx, item in
                let title = LunaFriendlyActionTranslator.sanitizeProcessText(item.title, fallback: "步骤 \(idx + 1)") ?? "步骤 \(idx + 1)"
                return LunaBoardPlanStep(id: idx, title: title, isDone: item.isDone)
            }
        }

        let explicit = summary?.planSteps ?? card?.planSteps ?? task?.planSteps ?? []
        if !explicit.isEmpty {
            return explicit.enumerated().map { idx, raw in
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let done = t.hasPrefix("[x]") || t.hasPrefix("[X]") || t.hasPrefix("✓")
                let stripped = planPrefixRegex?.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..<t.endIndex, in: t), withTemplate: "") ?? t
                let title = LunaFriendlyActionTranslator.sanitizeProcessText(stripped, fallback: "步骤 \(idx + 1)") ?? "步骤 \(idx + 1)"
                return LunaBoardPlanStep(id: idx, title: title, isDone: done)
            }
        }

        var sources: [String] = []
        if let desc = card?.description, !desc.isEmpty { sources.append(desc) }
        sources.append(contentsOf: messages.reversed().filter { !$0.isUser }.map(\.displayText))
        if let firstUser = messages.first(where: { $0.isUser && !$0.displayText.isEmpty }) { sources.append(firstUser.displayText) }

        for src in sources {
            var checklist: [LunaBoardPlanStep] = []
            for line in src.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- [x] ") || t.hasPrefix("- [X] ") || t.hasPrefix("* [x] ") {
                    checklist.append(LunaBoardPlanStep(id: checklist.count, title: String(t.dropFirst(6)), isDone: true))
                } else if t.hasPrefix("- [ ] ") || t.hasPrefix("* [ ] ") {
                    checklist.append(LunaBoardPlanStep(id: checklist.count, title: String(t.dropFirst(6)), isDone: false))
                }
            }
            if !checklist.isEmpty { return Array(checklist.prefix(10)) }
        }

        for src in sources {
            var numbered: [LunaBoardPlanStep] = []
            for line in src.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if let dot = t.firstIndex(of: "."), dot > t.startIndex, t[t.startIndex..<dot].allSatisfy(\.isNumber) {
                    let after = t.index(after: dot)
                    if after < t.endIndex {
                        let body = String(t[after...]).trimmingCharacters(in: .whitespaces)
                        if body.count >= 4 { numbered.append(LunaBoardPlanStep(id: numbered.count, title: body, isDone: isDoneColumn)) }
                    }
                }
            }
            if numbered.count >= 2 { return Array(numbered.prefix(8)) }
        }

        let cleanMessages = LunaWorkNoiseFilter.filterWorkMessages(messages)
        if let firstUser = cleanMessages.first(where: { $0.isUser && !$0.displayText.isEmpty }) {
            let goal = String(firstUser.displayText.replacingOccurrences(of: "\n", with: " ").prefix(80))
            let hasReply = cleanMessages.contains { !$0.isUser && !$0.displayText.isEmpty }
            return [
                LunaBoardPlanStep(id: 0, title: "任务目标：\(goal)", isDone: true),
                LunaBoardPlanStep(id: 1, title: hasReply ? "执行分析并产出结果" : "等待助手执行响应", isDone: hasReply || isDoneColumn)
            ]
        }
        let cleanedFallback = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedFallback.isEmpty && !cleanedFallback.hasSuffix("· 主对话") {
            return [LunaBoardPlanStep(id: 0, title: cleanedFallback, isDone: isDoneColumn)]
        }
        return []
    }

    static func extractThinkingEntries(
        summary: LunaMausBoardSummary?, card: LunaMausBoardCard?, task: LunaMausTask?,
        messages: [LunaMausMessage], digests: [String: LunaMausDigest]
    ) -> [LunaBoardThinkingEntry] {
        extractThinkingOverview(summary: summary, card: card, task: task, messages: messages, digests: digests).entries
    }

    private static func makeThoughtEntry(id: String, timestamp: Date, rawThought: String, seenTitles: inout Set<String>) -> LunaBoardThinkingEntry? {
        let firstLine = rawThought.components(separatedBy: .newlines).compactMap { LunaWorkNoiseFilter.cleanDisplayText($0) }.first
        guard let safeTitle = LunaFriendlyActionTranslator.sanitizeProcessText(firstLine, fallback: nil),
              !isAggregateNoiseTitle(safeTitle) else { return nil }
        let title = String(safeTitle.prefix(64))
        guard seenTitles.insert(title).inserted else { return nil }
        let detail = (LunaWorkNoiseFilter.containsCJK(rawThought) && !LunaWorkNoiseFilter.isPredominantlyEnglish(rawThought) && rawThought != title)
            ? String(rawThought.prefix(240)) : nil
        return LunaBoardThinkingEntry(id: id, timestamp: timestamp, title: title, detail: detail)
    }

    private static func safeCJKDetail(_ text: String, excluding displayLine: String, limit: Int) -> String? {
        guard !text.isEmpty, LunaWorkNoiseFilter.containsCJK(text), !LunaWorkNoiseFilter.isPredominantlyEnglish(text),
              text != displayLine, !displayLine.contains(text) else { return nil }
        return String(text.prefix(limit))
    }

    static func extractThinkingOverview(
        summary: LunaMausBoardSummary?, card: LunaMausBoardCard?, task: LunaMausTask?,
        messages: [LunaMausMessage], digests: [String: LunaMausDigest]
    ) -> LunaBoardThinkingOverview {
        var entries: [LunaBoardThinkingEntry] = []
        let cleanMessages = LunaWorkNoiseFilter.filterWorkMessages(messages)

        // 0. 统计整轮真实总步数与总耗时
        var seenStatKeys: Set<String> = []
        var digestTotalSteps = 0
        var digestTotalDurationMs: Double = 0
        var hasDigestDuration = false

        for msg in cleanMessages where !msg.isUser {
            guard let digest = msg.turnId.flatMap({ digests[$0] }) ?? msg.digest else { continue }
            let statKey = digest.turnId ?? msg.turnId ?? "msg-\(msg.id)"
            guard seenStatKeys.insert(statKey).inserted else { continue }
            digestTotalSteps += max(digest.toolCalls ?? 0, digest.tools?.reduce(0) { $0 + max($1.count ?? 1, 1) } ?? 0)
            if let ms = digest.durationMs, ms.isFinite, ms > 0 { digestTotalDurationMs += ms; hasDigestDuration = true }
        }

        // 1. 后端结构化思考摘要
        var seenThoughtTitles: Set<String> = []
        if let topThought = [
            summary?.thinkingSummary, summary?.thinking, summary?.reasoning,
            task?.thinkingSummary, task?.thinking, task?.reasoning, card?.thinkingSummary
        ].compactMap({ LunaWorkNoiseFilter.cleanDisplayText($0) }).first,
           let entry = makeThoughtEntry(id: "backend-thinking-summary", timestamp: Date(), rawThought: topThought, seenTitles: &seenThoughtTitles) {
            entries.append(entry)
        }

        // 2. 后端结构化 toolSteps
        let toolSteps = summary?.toolSteps ?? task?.toolSteps ?? []
        var toolStepTurnIds: Set<String> = []
        var lastTimestampByTurn: [String: Double] = [:]

        for (idx, step) in toolSteps.enumerated() {
            if let tid = step.turnId, !tid.isEmpty { toolStepTurnIds.insert(tid) }
            let name = (step.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSum = step.resolvedSummary
            if (!rawSum.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(rawSum))
                || (rawSum.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(name)) { continue }

            let friendly = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: name, summary: rawSum)
            let displayLine = LunaLiveActivityStep(title: friendly.title, detail: friendly.detail).displayLine
            guard !displayLine.isEmpty, !isAggregateNoiseTitle(displayLine) else { continue }

            let turnBucket = step.turnId ?? "__default__"
            let stepDurationMs: Double? = {
                if let explicit = step.durationMs, explicit.isFinite, explicit >= 1000, explicit <= 3_600_000 { return explicit }
                if let at = step.at, at > 0, let prevAt = lastTimestampByTurn[turnBucket], at > prevAt {
                    let delta = at - prevAt
                    if delta >= 1000 && delta <= 1_800_000 { return delta }
                }
                return nil
            }()
            if let at = step.at, at > 0 { lastTimestampByTurn[turnBucket] = at }

            let detailSource = (step.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let safeDetail = safeCJKDetail(detailSource.isEmpty ? rawSum : detailSource, excluding: displayLine, limit: 200)
            entries.append(LunaBoardThinkingEntry(
                id: "toolstep-\(idx)-\(step.id)",
                timestamp: step.at.map { Date(timeIntervalSince1970: $0 / 1000.0) } ?? Date(),
                title: displayLine, detail: safeDetail,
                tools: [LunaMausDigestTool(name: name.isEmpty ? "处理相关操作" : name, count: 1, failed: step.ok == false ? 1 : 0, sample: safeDetail)],
                durationMs: stepDurationMs, isFailed: step.ok == false
            ))
        }

        // 3. 消息级 thinking 与 digest.tools 拆解
        var processedDigestTurnIds: Set<String> = []
        for msg in cleanMessages where !msg.isUser {
            if let thought = LunaWorkNoiseFilter.cleanDisplayText(msg.thinkingText),
               let entry = makeThoughtEntry(id: "thought-\(msg.id)", timestamp: msg.createdDate, rawThought: thought, seenTitles: &seenThoughtTitles) {
                entries.append(entry)
            }

            guard let digest = msg.turnId.flatMap({ digests[$0] }) ?? msg.digest else { continue }
            let digestKey = digest.turnId ?? msg.turnId ?? "msg-\(msg.id)"
            if let tid = msg.turnId, toolStepTurnIds.contains(tid) { continue }
            guard processedDigestTurnIds.insert(digestKey).inserted else { continue }

            for (tIdx, tool) in (digest.tools ?? []).enumerated() {
                let sample = tool.sample?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if (!sample.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(sample))
                    || (sample.isEmpty && LunaWorkNoiseFilter.isInternalDispatchNoise(tool.name)) { continue }
                let friendly = LunaFriendlyActionTranslator.makeFriendlyStep(toolName: tool.name, summary: tool.sample)
                let displayLine = LunaLiveActivityStep(title: friendly.title, detail: friendly.detail).displayLine
                guard !displayLine.isEmpty, !isAggregateNoiseTitle(displayLine) else { continue }
                let sampleDetail = LunaWorkNoiseFilter.cleanDisplayText(tool.sample)
                    .flatMap { safeCJKDetail($0, excluding: displayLine, limit: 180) }
                entries.append(LunaBoardThinkingEntry(
                    id: "digest-\(digestKey)-\(tIdx)-\(tool.name)", timestamp: msg.createdDate,
                    title: displayLine, detail: sampleDetail, tools: [tool],
                    repeatCount: max(tool.count ?? 1, 1), isFailed: (tool.failed ?? 0) > 0
                ))
            }

            let changed = ((digest.files?.changed ?? []) + (digest.files?.added ?? []))
                .map { ($0 as NSString).lastPathComponent }.filter { !$0.isEmpty }
            if !changed.isEmpty {
                let unique = Array(NSOrderedSet(array: changed).compactMap { $0 as? String })
                let suffix = unique.count > 3 ? " 等 \(unique.count) 个文件" : ""
                entries.append(LunaBoardThinkingEntry(
                    id: "digest-files-\(digestKey)", timestamp: msg.createdDate,
                    title: "更新文件 · \(unique.prefix(3).joined(separator: "、"))\(suffix)",
                    changedFiles: unique
                ))
            }
        }

        // 4. 兜底：非噪音助手回复阶段结论
        if entries.isEmpty {
            for msg in cleanMessages where !msg.isUser && !msg.displayText.isEmpty {
                let firstLine = msg.displayText.components(separatedBy: .newlines).compactMap { LunaWorkNoiseFilter.cleanDisplayText($0) }.first
                if let safeTitle = LunaFriendlyActionTranslator.sanitizeProcessText(firstLine, fallback: nil), !isAggregateNoiseTitle(safeTitle) {
                    entries.append(LunaBoardThinkingEntry(id: "fallback-msg-\(msg.id)", timestamp: msg.createdDate, title: String(safeTitle.prefix(56))))
                }
            }
        }

        let merged = mergeConsecutiveEntries(entries)
        let finalTotalSteps = max(digestTotalSteps, toolSteps.count, merged.reduce(0) { $0 + $1.repeatCount })
        return LunaBoardThinkingOverview(entries: merged, totalStepCount: finalTotalSteps, totalDurationMs: hasDigestDuration ? digestTotalDurationMs : nil)
    }

    private static func isAggregateNoiseTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "已完成处理", trimmed != "处理相关操作", trimmed != "推理思考" else { return true }
        return aggregateNoiseRegex?.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)) != nil
    }

    private static func mergeConsecutiveEntries(_ raw: [LunaBoardThinkingEntry]) -> [LunaBoardThinkingEntry] {
        var result: [LunaBoardThinkingEntry] = []
        for entry in raw {
            let cleanTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty, !isAggregateNoiseTitle(cleanTitle) else { continue }
            if let last = result.last, last.title == cleanTitle, last.isFailed == entry.isFailed {
                let a = last.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let b = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let mergedDetail: String? = a.isEmpty ? (b.isEmpty ? nil : b) : (b.isEmpty || a == b || a.contains(b) ? a : (b.contains(a) ? b : "\(a)\n\(b)"))
                let mergedDuration = (last.durationMs != nil || entry.durationMs != nil) ? (last.durationMs ?? 0) + (entry.durationMs ?? 0) : nil
                let mergedFiles = Array(NSOrderedSet(array: last.changedFiles + entry.changedFiles).compactMap { $0 as? String })
                result[result.count - 1] = LunaBoardThinkingEntry(
                    id: last.id, timestamp: entry.timestamp, title: last.title, detail: mergedDetail,
                    tools: last.tools + entry.tools, changedFiles: mergedFiles, durationMs: mergedDuration,
                    repeatCount: last.repeatCount + entry.repeatCount, isFailed: last.isFailed
                )
            } else {
                result.append(entry)
            }
        }
        return result
    }

    static func extractDeliverableText(
        summary: LunaMausBoardSummary?, card: LunaMausBoardCard?, task: LunaMausTask?, messages: [LunaMausMessage]
    ) -> String? {
        if let explicit = [
            summary?.deliverableSummary, summary?.resultSummary, task?.deliverableSummary, task?.resultSummary, card?.resultSummary
        ].compactMap({ LunaWorkNoiseFilter.cleanDisplayText($0) }).first { return explicit }

        let cleanMessages = LunaWorkNoiseFilter.filterWorkMessages(messages)
        return cleanMessages.last(where: { !$0.isUser && $0.turnTerminal == true && LunaWorkNoiseFilter.cleanDisplayText($0.displayText) != nil })?.displayText
            ?? cleanMessages.last(where: { !$0.isUser && LunaWorkNoiseFilter.cleanDisplayText($0.displayText) != nil })?.displayText
    }
}

// MARK: - 计划卡片与任务指令轻量行内 Markdown 渲染器（零符号裸露）

enum LunaBoardInlineTextRenderer {
    private static let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#)
    private static let headingPrefixRegex = try? NSRegularExpression(pattern: #"^#{1,6}\s+"#)

    /// 将计划项或任务指令中的行内 Markdown（**加粗**、`代码`、[链接](url) 等）转为安全 AttributedString；
    /// 任何解析失败或存在残余符号时优雅降级剥离原始标记，绝不向用户裸露 `**`、`__`、`~~` 或 `` ` ``。
    static func attributedString(for raw: String) -> AttributedString {
        let normalized = normalizeInput(raw)
        guard !normalized.isEmpty else { return AttributedString("") }

        if let parsed = InlineMarkdownCache.shared.attributedString(
            for: normalized,
            highlightStatusKeywords: false,
            cacheResult: true,
            isStreamingTail: false
        ) {
            let plain = String(parsed.characters)
            if !hasResidualSyntax(plain) {
                return parsed
            }
        }
        return AttributedString(plainText(for: normalized))
    }

    /// 组合计划序号（等宽半粗体）与行内富文本标题
    static func formattedPlanStepText(index: Int, title: String) -> AttributedString {
        var prefix = AttributedString(String(format: "%02d. ", index))
        prefix.font = .system(size: 13.5, weight: .semibold, design: .monospaced)
        let body = attributedString(for: title)
        var combined = prefix
        combined.append(body)
        return combined
    }

    /// 净化后的纯文本兜底（无任何 Markdown 原始符号）
    static func plainText(for raw: String) -> String {
        var s = normalizeInput(raw)
        if let linkRegex {
            s = linkRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "$1")
        }
        s = InlineMarkdownCache.stripResidualMarkers(s)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeInput(_ raw: String) -> String {
        var s = raw.contains("file://") ? LunaRichMessageView.simplifyLocalFileLinks(raw) : raw
        s = s.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#"), let headingPrefixRegex {
            s = headingPrefixRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "")
        }
        return s
    }

    private static func hasResidualSyntax(_ plain: String) -> Bool {
        plain.contains("**") || plain.contains("__") || plain.contains("~~") || plain.contains("```") || plain.contains("`") || plain.contains("](")
    }
}

// MARK: - 看板详情页后台预计算快照（消除首帧与状态更新时的主线程卡顿）

struct LunaBoardDetailDerivedSnapshot {
    let taskInstructions: (userInstruction: String?, delegatedInstruction: String?)
    let planSteps: [LunaBoardPlanStep]
    let thinkingOverview: LunaBoardThinkingOverview
    let deliverableText: String?
    let structuredDeliverable: LunaStructuredDeliverable?
    let deliverableMedia: (images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem])
    let followUpMessages: [LunaMausMessage]
    let followUpRows: [LunaInlineWidgetRow]
    let allowEnglishByMessageId: [String: Bool]
    let latestRoundWidgetIds: [String]
    let activePendingWidgetIdSet: Set<String>
    let fallbackConfirmResolution: LunaQuickConfirmFallbackResolver.Resolution
    let progressSnapshot: LunaChatProgressSnapshot
    let isReady: Bool

    static let placeholder = placeholder(isWorking: false, column: nil, title: "")

    static func placeholder(
        isWorking: Bool,
        column: LunaMausBoardColumn?,
        title: String
    ) -> LunaBoardDetailDerivedSnapshot {
        LunaBoardDetailDerivedSnapshot(
            taskInstructions: (nil, nil),
            planSteps: [],
            thinkingOverview: LunaBoardThinkingOverview(entries: [], totalStepCount: 0, totalDurationMs: nil),
            deliverableText: nil,
            structuredDeliverable: nil,
            deliverableMedia: ([], []),
            followUpMessages: [],
            followUpRows: [],
            allowEnglishByMessageId: [:],
            latestRoundWidgetIds: [],
            activePendingWidgetIdSet: [],
            fallbackConfirmResolution: .init(activeMessageId: nil, nextLatch: .init()),
            progressSnapshot: LunaChatProgressSnapshot.lightweightPlaceholder(
                isWorking: isWorking,
                column: column,
                title: title
            ),
            isReady: false
        )
    }

    static func compute(
        messages: [LunaMausMessage],
        visibleMessages: [LunaMausMessage],
        boardSummary: LunaMausBoardSummary?,
        card: LunaMausBoardCard?,
        task: LunaMausTask?,
        job: LunaMausJobSnapshot?,
        digests: [String: LunaMausDigest],
        botName: String,
        fallbackTitle: String,
        column: LunaMausBoardColumn,
        isWorking: Bool,
        startedAt: Date?,
        widgetLocalStates: [String: LunaWidgetLocalStateSnapshot],
        fallbackConfirmLatch: LunaQuickConfirmFallbackLatch
    ) -> LunaBoardDetailDerivedSnapshot {
        let isDoneColumn = column == .done
        let taskInstructions = LunaWorkNoiseFilter.extractInstructions(summary: boardSummary, task: task, messages: messages)
        let planSteps = LunaMausBoardTaskDetailView.extractPlanSteps(
            summary: boardSummary,
            card: card,
            task: task,
            messages: messages,
            fallbackTitle: fallbackTitle,
            isDoneColumn: isDoneColumn
        )
        let doneStepsCount = planSteps.filter(\.isDone).count
        let serverClaimsAwaiting = job?.isAwaitingUserConfirmation == true || task?.isAwaitingUserConfirmation == true
        let interactionEval = LunaLatestRoundInteractionResolver.evaluate(
            messages: messages,
            widgetLocalStates: widgetLocalStates,
            serverClaimsAwaitingUser: serverClaimsAwaiting,
            isArchivedOrClosed: task?.isArchivedOrClosed == true,
            isBusy: isWorking,
            doneSteps: doneStepsCount,
            totalSteps: planSteps.count,
            isDoneColumn: isDoneColumn
        )
        let progressSnapshot = LunaChatProgressSnapshot.buildDetached(
            botName: botName,
            isBusy: isWorking,
            job: job,
            summary: boardSummary,
            task: task,
            column: column,
            messages: messages,
            startedAt: startedAt,
            precomputedInteractionEval: interactionEval,
            widgetLocalStates: widgetLocalStates
        )
        let latestRoundWidgetIds = interactionEval.latestRoundWidgetIds
        let activePendingWidgetIds = interactionEval.activePendingWidgetIds

        let thinkingOverview = LunaMausBoardTaskDetailView.extractThinkingOverview(
            summary: boardSummary,
            card: card,
            task: task,
            messages: messages,
            digests: digests
        )
        let deliverableText = LunaMausBoardTaskDetailView.extractDeliverableText(
            summary: boardSummary,
            card: card,
            task: task,
            messages: messages
        )
        let structuredDeliverable = deliverableText.flatMap { $0.isEmpty ? nil : LunaStructuredDeliverable.parse(from: $0) }

        // 追问消息与行内组件排布
        let followUpMessages: [LunaMausMessage] = {
            guard let first = visibleMessages.firstIndex(where: { $0.isUser }) else { return [] }
            let after = visibleMessages.index(after: first)
            guard after < visibleMessages.endIndex,
                  let second = visibleMessages[after...].firstIndex(where: { $0.isUser }) else { return [] }
            return Array(visibleMessages[second...])
        }()
        let followUpRows = LunaInlineWidgetLayout.arrange(followUpMessages)

        // O(N) 一次性预计算每条追问助手消息是否允许纯英文显示，消除列表逐行 O(N^2) 回溯
        var allowEnglishByMessageId: [String: Bool] = [:]
        allowEnglishByMessageId.reserveCapacity(followUpMessages.count)
        var curPureEnglish = false
        for msg in followUpMessages {
            if msg.isUser {
                let c = LunaWorkNoiseFilter.scriptCounts(msg.displayText)
                curPureEnglish = c.asciiLetters > 0 && c.cjk == 0
            } else {
                allowEnglishByMessageId[msg.id] = curPureEnglish
            }
        }

        // 交付成果媒体附件提取
        let deliverableMedia = extractDeliverableMedia(visibleMessages: visibleMessages, followUpMessages: followUpMessages)

        // 兜底快捷确认解析（仅扫描尾部窗口 + 最新轮次，且在后台线程执行）
        let fallbackConfirm = computeFallbackConfirm(
            visibleMessages: visibleMessages,
            hasLatestRoundWidgets: !latestRoundWidgetIds.isEmpty,
            isBlockedState: progressSnapshot.state == .blocked,
            latch: fallbackConfirmLatch
        )

        // 顺带在后台预热计划项与任务指令的行内 Markdown 缓存，确保主线程渲染零耗时
        for step in planSteps.prefix(8) {
            _ = LunaBoardInlineTextRenderer.attributedString(for: step.title)
        }
        if let u = taskInstructions.userInstruction, !u.isEmpty {
            _ = LunaBoardInlineTextRenderer.attributedString(for: u)
        }
        if let d = taskInstructions.delegatedInstruction, !d.isEmpty {
            _ = LunaBoardInlineTextRenderer.attributedString(for: d)
        }

        return LunaBoardDetailDerivedSnapshot(
            taskInstructions: taskInstructions,
            planSteps: planSteps,
            thinkingOverview: thinkingOverview,
            deliverableText: deliverableText,
            structuredDeliverable: structuredDeliverable,
            deliverableMedia: deliverableMedia,
            followUpMessages: followUpMessages,
            followUpRows: followUpRows,
            allowEnglishByMessageId: allowEnglishByMessageId,
            latestRoundWidgetIds: latestRoundWidgetIds,
            activePendingWidgetIdSet: Set(activePendingWidgetIds),
            fallbackConfirmResolution: fallbackConfirm,
            progressSnapshot: progressSnapshot,
            isReady: true
        )
    }

    private static func extractDeliverableMedia(
        visibleMessages: [LunaMausMessage],
        followUpMessages: [LunaMausMessage]
    ) -> (images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
        let assistantMsgs = visibleMessages.filter { !$0.isUser && !$0.isCompaction }
        guard !assistantMsgs.isEmpty else { return ([], []) }
        let latestTurnId = assistantMsgs.last(where: { $0.effectiveTurnId != nil })?.effectiveTurnId
        var images: [LunaChatAttachmentItem] = []
        var files: [LunaChatAttachmentItem] = []
        var seen = Set<String>()
        func collect(from list: [LunaMausMessage]) {
            for msg in list {
                let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
                for img in ext.images {
                    if seen.insert("img:\(img.cacheKey.lowercased())").inserted { images.append(img) }
                }
                for file in ext.files {
                    if seen.insert("file:\(file.cacheKey.lowercased())").inserted { files.append(file) }
                }
            }
        }
        if let latestTurnId {
            collect(from: assistantMsgs.filter { $0.effectiveTurnId == latestTurnId })
        }
        if images.isEmpty && files.isEmpty {
            let followUpIds = Set(followUpMessages.map(\.id))
            let primaryAssistant = assistantMsgs.filter { !followUpIds.contains($0.id) }
            collect(from: primaryAssistant.isEmpty ? assistantMsgs : primaryAssistant)
        }
        return (images, files)
    }

    private static func computeFallbackConfirm(
        visibleMessages: [LunaMausMessage],
        hasLatestRoundWidgets: Bool,
        isBlockedState: Bool,
        latch: LunaQuickConfirmFallbackLatch
    ) -> LunaQuickConfirmFallbackResolver.Resolution {
        guard !hasLatestRoundWidgets else {
            return .init(activeMessageId: nil, nextLatch: latch)
        }
        // 仅需扫描最近 24 条可见消息即可判定末轮是否需要快捷确认，避免 200 条历史消息全量跑正则
        let tailWindow = visibleMessages.count > 24 ? Array(visibleMessages.suffix(24)) : visibleMessages
        let arranged = LunaInlineWidgetLayout.arrange(tailWindow)
        let snapshots: [LunaQuickConfirmRowSnapshot] = arranged.map { row in
            let msg = row.message
            let isStream = msg.id.hasPrefix("stream-")
            let hasAttachedWidget = !row.attachedWidgets.isEmpty
            if msg.isUser || msg.isWidget || msg.isCompaction {
                return LunaQuickConfirmRowSnapshot(
                    id: msg.id,
                    isUser: msg.isUser,
                    isWidget: msg.isWidget,
                    isCompaction: msg.isCompaction,
                    isStreamingPlaceholder: isStream,
                    hasVisibleContent: msg.hasVisibleContent || hasAttachedWidget,
                    renderedText: "",
                    hasImagePreview: false,
                    hasAttachedWidget: hasAttachedWidget
                )
            }
            let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
            let cleaned = LunaWorkNoiseFilter.extractReasoningAndCleanAssistantText(
                extracted.cleanText,
                isStreaming: isStream,
                allowPureEnglish: false
            )
            let renderedText = cleaned.0
            let hasVisible = hasAttachedWidget || !renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty
            return LunaQuickConfirmRowSnapshot(
                id: msg.id,
                isUser: false,
                isWidget: false,
                isCompaction: false,
                isStreamingPlaceholder: isStream,
                hasVisibleContent: hasVisible,
                renderedText: renderedText,
                hasImagePreview: !extracted.images.isEmpty,
                hasAttachedWidget: hasAttachedWidget
            )
        }
        let base = LunaQuickConfirmFallbackResolver.resolve(rows: snapshots, latch: latch)
        if base.activeMessageId != nil {
            return base
        }
        if isBlockedState,
           let latestAssistant = snapshots.last(where: { !$0.isUser && !$0.isWidget && !$0.isCompaction && !$0.isStreamingPlaceholder && $0.hasVisibleContent }),
           !base.nextLatch.dismissedMessageIds.contains(latestAssistant.id) {
            var nextLatch = base.nextLatch
            nextLatch.latchedMessageId = latestAssistant.id
            return .init(activeMessageId: latestAssistant.id, nextLatch: nextLatch)
        }
        return base
    }
}

final class LunaBoardDetailSnapshotCache: @unchecked Sendable {
    static let shared = LunaBoardDetailSnapshotCache()
    private final class Box: NSObject {
        let snapshot: LunaBoardDetailDerivedSnapshot
        init(_ snapshot: LunaBoardDetailDerivedSnapshot) { self.snapshot = snapshot }
    }
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 40
        LunaCacheRegistry.shared.register(id: "board.detailSnapshot", cache: c)
        return c
    }()

    func snapshot(forKey key: String) -> LunaBoardDetailDerivedSnapshot? {
        cache.object(forKey: key as NSString)?.snapshot
    }

    func store(_ snapshot: LunaBoardDetailDerivedSnapshot, forKey key: String) {
        cache.setObject(Box(snapshot), forKey: key as NSString)
    }

    func purgeAll() {
        cache.removeAllObjects()
    }
}
