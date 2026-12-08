import Foundation

// MARK: - 工作会话噪音过滤、多段英文推理剥离与指令提取器（服务端 + 客户端双保险）

public enum LunaWorkNoiseFilter {
    private static let bareToolNames: Set<String> = [
        "shell", "bash", "zsh", "sh", "exec", "run_command", "terminal",
        "read_file", "write_file", "edit_file", "grep", "find", "ls"
    ]
    private static let explicitProcessKinds: Set<String> = [
        "thinking", "reasoning", "thought", "analysis",
        "tool", "tool_call", "tool_use", "tool_result", "tool_output",
        "progress", "status", "step", "system", "digest", "log", "trace", "debug"
    ]
    private static let streamingPartialThinkPrefixes: Set<String> = [
        "<", "<t", "<th", "<thi", "<thin", "<think", "<thinki", "<thinkin", "<thinking",
        "<r", "<re", "<rea", "<reas", "<reaso", "<reason", "<a", "<an", "<ana", "<anal"
    ]

    // 预编译静态正则（零重复编译）
    private static let askedMeRegex = try? NSRegularExpression(pattern: #"\basked me \d+ times?:"#)
    private static let embeddedThinkBlockRegex = try? NSRegularExpression(
        pattern: #"<(think|thinking|thought|reasoning|analysis|internal)>[\s\S]*?</\1>"#, options: [.caseInsensitive]
    )
    private static let unclosedThinkBlockRegex = try? NSRegularExpression(
        pattern: #"<(think|thinking|thought|reasoning|analysis|internal)>[\s\S]*$"#, options: [.caseInsensitive]
    )
    private static let thinkTagStripRegex = try? NSRegularExpression(
        pattern: #"</?(think|thinking|thought|reasoning|analysis|internal)>"#, options: [.caseInsensitive]
    )
    private static let actionPlanRegex = try? NSRegularExpression(
        pattern: #"(?:^|\n)\s*(?:let me|let's|i(?:'ll| will| need to| should|'m going to| am going to)|we(?:'ll| will| need to| should)|now let(?:'s| me)|now i(?:'ll| will)|next,?\s+(?:i|let)|first,?\s+(?:i|let))\s+(?:check|inspect|read|look|search|verify|measure|run|execute|fetch|query|examine|analyze|investigate|trace|update|edit|fix|build|compile|deploy|upload|test|review|list|find|open|scan|start)\b"#
    )
    private static let imperativeActionRegex = try? NSRegularExpression(
        pattern: #"^(?:verify|verifying|measure|measuring|check|checking|inspect|inspecting|read|reading|search|searching|scan|scanning|analyze|analyzing|investigate|investigating|review|reviewing|update|updating|edit|editing|fix|fixing|build|building|compile|compiling|run|running|execute|executing|upload|uploading|deploy|deploying|fetch|fetching|list|listing)\s+[a-z0-9_\-./]+"#
    )
    private static let userAskedRegex = try? NSRegularExpression(pattern: #"the user asked:\s*"([^"]+)""#)
    private static let briefFromRegex = try? NSRegularExpression(pattern: #"Brief from @[^:\n]+:"#)
    private static let delegatedZhRegex = try? NSRegularExpression(pattern: #"【主 Bot[^】]*派发指令】"#)
    private static let doneWhenRegex = try? NSRegularExpression(pattern: #"Done when:\s*"([^"]+)""#)
    private static let attachedTagRegex = try? NSRegularExpression(pattern: #"<attached-(?:image|file)[^>]*/?>"#)

    private static let englishProcessLeadPrefixes: [String] = [
        "payload ", "let me ", "let's ", "i'll ", "i will ", "i'm going to", "i am going to",
        "i'm checking", "i'm looking", "i'm inspecting", "i need to ", "i should ", "i see ",
        "i found ", "i noticed ", "i have ", "i've ", "we need to", "we should ", "we can ",
        "we'll ", "we will ", "now ", "first, let me", "first, let's", "first, i",
        "next, let me", "next, let's", "next, i", "then, let me", "then i'll",
        "okay, ", "ok, ", "alright, ", "wait, ", "hmm, ", "actually, ", "good, now",
        "great, now", "done! now", "the user asked", "the user wants", "the user is asking",
        "user asked", "user wants", "to fix this", "to solve this", "to address this",
        "to handle this", "to make sure", "based on ", "from the logs", "from the output",
        "looking at ", "looking into", "inspecting ", "checking ", "reading ", "searching ",
        "analyzing ", "investigating ", "verifying ", "measuring ", "examining ", "reviewing ",
        "running ", "executing ", "calling ", "invoking ", "fetching ", "starting with",
        "proceeding to", "it looks like", "it seems ", "this means ", "this shows ",
        "note that ", "notice that ", "here is what ", "here's what ", "both ",
        "thinking:", "reasoning:", "thought:", "internal thought", "tool call:", "plan:",
        "step 1:", "[thinking]", "[reasoning]", "[tool]"
    ]

    private static let englishProcessBodySignals: [String] = [
        "payload inspection", "json bloat", "tool_call", "tool call", "tool_use", "function_call",
        "invoking tool", "calling tool", "coordinate_bots", "mcp_agents_", "mcp_browser_", "mcp_data_",
        "toolsummary", "fetching endpoint", "grepping ", "running command", "exit code 0",
        "command output:", "stdout:", "stderr:", "xcodebuild", "git status"
    ]

    private static let englishCommonProseTokens: [String] = [
        " the ", " is ", " are ", " was ", " were ", " will ", " would ", " should ",
        " can ", " to ", " for ", " that ", " this ", " with ", " from ", " into ",
        " have ", " has ", " had ", " now ", " let ", " check ", " inspect ", " update ",
        " fixed ", " verified ", " ready ", " already ", " because ", " before ", " after "
    ]

    private final class CleanResultBox: NSObject {
        let cleanText: String
        let extractedReasoning: [String]
        init(cleanText: String, extractedReasoning: [String]) {
            self.cleanText = cleanText
            self.extractedReasoning = extractedReasoning
        }
    }

    private static let cleanCache: NSCache<NSString, CleanResultBox> = {
        let c = NSCache<NSString, CleanResultBox>()
        c.countLimit = 400
        c.totalCostLimit = 6 * 1024 * 1024
        LunaCacheRegistry.shared.register(id: "domain.workNoiseFilter", cache: c)
        return c
    }()

    private static func hasMatch(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }

    private static func replaceMatches(_ regex: NSRegularExpression?, in text: String, with template: String = "") -> String {
        guard let regex else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: template)
    }

    private static func firstCapture(_ regex: NSRegularExpression?, in text: String, group: Int = 1) -> String? {
        guard let regex,
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              m.numberOfRanges > group,
              let r = Range(m.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    private static func isCJKScalar(_ v: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v)
    }

    // MARK: - 噪音消息识别

    public static func isDefaultGreeting(_ raw: String?) -> Bool {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return (lower.contains("what would you like me to do?") && lower.count <= 140)
            || ((lower.hasPrefix("hi, i'm ") || lower.hasPrefix("hello, i'm ")) && lower.count <= 120)
            || lower == "what would you like me to do?"
            || lower == "how can i help you today?"
    }

    public static func isInternalDispatchNoise(_ raw: String?) -> Bool {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return true }
        return bareToolNames.contains(lower)
            || hasMatch(askedMeRegex, in: lower)
            || ((lower.hasPrefix("shell:") || lower.hasPrefix("已执行")) && lower.contains("asked me "))
    }

    public static func cleanDisplayText(_ raw: String?) -> String? {
        let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty || isDefaultGreeting(t) || isInternalDispatchNoise(t)) ? nil : t
    }

    public static func isNoiseMessage(_ msg: LunaMausMessage) -> Bool {
        if msg.isCompaction || msg.isWidget || !(msg.attachments ?? []).isEmpty { return false }
        let text = msg.displayText
        if text.isEmpty { return true }
        return (!msg.isUser && isDefaultGreeting(text)) || (isInternalDispatchNoise(text) && text.count < 180)
    }

    public static func isEmptyGreetingOnlyThread(messages: [LunaMausMessage]) -> Bool {
        !messages.isEmpty && messages.allSatisfy(isNoiseMessage)
    }

    public static func filterWorkMessages(_ messages: [LunaMausMessage]) -> [LunaMausMessage] {
        messages.filter { !isNoiseMessage($0) }
    }

    // MARK: - 文字语种统计

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { isCJKScalar($0.value) }
    }

    public static func scriptCounts(_ text: String) -> (cjk: Int, asciiLetters: Int) {
        var cjk = 0, ascii = 0
        for s in text.unicodeScalars {
            if isCJKScalar(s.value) { cjk += 1 }
            else if (65...90).contains(s.value) || (97...122).contains(s.value) { ascii += 1 }
        }
        return (cjk, ascii)
    }

    private static func englishWordCount(_ text: String) -> Int {
        var count = 0, cur = 0
        for s in text.unicodeScalars {
            let v = s.value
            if (65...90).contains(v) || (97...122).contains(v) || v == 39 { cur += 1 }
            else { if cur >= 2 { count += 1 }; cur = 0 }
        }
        return cur >= 2 ? count + 1 : count
    }

    public static func isPredominantlyEnglish(_ text: String) -> Bool {
        let c = scriptCounts(text)
        guard c.asciiLetters > 0 else { return false }
        if c.cjk == 0 || (c.cjk <= 2 && c.asciiLetters >= 14) { return true }
        return c.asciiLetters >= 24 && Double(c.asciiLetters) / Double(max(c.cjk + c.asciiLetters, 1)) >= 0.85
    }

    // MARK: - 内嵌思考块与英文推理段落剥离

    public static func stripEmbeddedThinkingBlocks(_ text: String, isStreaming: Bool = false) -> String {
        stripEmbeddedThinkingBlocksWithExtracted(text, isStreaming: isStreaming).cleaned
    }

    private static func stripEmbeddedThinkingBlocksWithExtracted(_ text: String, isStreaming: Bool = false) -> (cleaned: String, extracted: [String]) {
        guard text.contains("<") else { return (text, []) }
        var result = text
        var extracted: [String] = []

        for regex in [embeddedThinkBlockRegex, unclosedThinkBlockRegex].compactMap({ $0 }) where result.contains("<") {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            for m in matches {
                let inner = replaceMatches(thinkTagStripRegex, in: ns.substring(with: m.range)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { extracted.append(inner) }
            }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }

        if isStreaming, streamingPartialThinkPrefixes.contains(result.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            return ("", extracted)
        }
        return (result.trimmingCharacters(in: .whitespacesAndNewlines), extracted)
    }

    private static func isProtectedTechnicalLine(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            || (trimmed.hasPrefix("|") && trimmed.contains("|"))
            || trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("file://") {
            return true
        }
        return englishWordCount(trimmed) <= 4 && scriptCounts(trimmed).asciiLetters < 28
    }

    private static func isEnglishReasoningParagraph(_ rawPara: String, hasChineseElsewhere: Bool, isStreaming: Bool) -> Bool {
        let trimmed = rawPara.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isProtectedTechnicalLine(trimmed) else { return false }
        if isEnglishInternalReasoningText(trimmed, isStreaming: isStreaming) { return true }
        guard hasChineseElsewhere else { return false }

        let counts = scriptCounts(trimmed)
        let words = englishWordCount(trimmed)
        if counts.cjk == 0 && words >= 6 && counts.asciiLetters >= 25 { return true }
        if counts.cjk > 0 && words >= 8 && counts.asciiLetters >= 36,
           Double(counts.asciiLetters) / Double(counts.asciiLetters + counts.cjk * 3) >= 0.80 {
            let lower = " " + trimmed.lowercased() + " "
            return englishCommonProseTokens.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) } >= 2
        }
        return false
    }

    public static func stripEnglishReasoningParagraphs(
        _ text: String,
        allowPureEnglish: Bool = false,
        isStreaming: Bool = false
    ) -> (cleaned: String, extracted: [String]) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !allowPureEnglish else { return (normalized, []) }

        let hasChineseElsewhere = containsCJK(normalized)
        let lines = normalized.components(separatedBy: "\n")
        var outputParts: [String] = []
        var extracted: [String] = []
        var proseLines: [String] = []
        var idx = 0

        func flushProse() {
            guard !proseLines.isEmpty else { return }
            var paragraphs: [[String]] = []
            var cur: [String] = []
            for line in proseLines {
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !cur.isEmpty { paragraphs.append(cur); cur.removeAll(keepingCapacity: true) }
                } else {
                    cur.append(line)
                }
            }
            if !cur.isEmpty { paragraphs.append(cur) }
            proseLines.removeAll(keepingCapacity: true)

            for paraLines in paragraphs {
                let paraText = paraLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !paraText.isEmpty else { continue }
                if isEnglishReasoningParagraph(paraText, hasChineseElsewhere: hasChineseElsewhere, isStreaming: isStreaming) {
                    extracted.append(paraText)
                    continue
                }
                if paraLines.count > 1 && hasChineseElsewhere {
                    var kept: [String] = [], removed: [String] = []
                    for single in paraLines {
                        let st = single.trimmingCharacters(in: .whitespaces)
                        if isEnglishReasoningParagraph(st, hasChineseElsewhere: true, isStreaming: isStreaming) {
                            removed.append(st)
                        } else {
                            kept.append(single)
                        }
                    }
                    if !removed.isEmpty {
                        extracted.append(removed.joined(separator: "\n"))
                        let rem = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rem.isEmpty { outputParts.append(rem) }
                        continue
                    }
                }
                outputParts.append(paraText)
            }
        }

        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushProse()
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                var block = [lines[idx]]
                idx += 1
                while idx < lines.count {
                    block.append(lines[idx])
                    let done = lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(fence)
                    idx += 1
                    if done { break }
                }
                outputParts.append(block.joined(separator: "\n"))
                continue
            }
            proseLines.append(lines[idx])
            idx += 1
        }
        flushProse()

        let cleaned = outputParts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (cleaned, extracted)
    }

    public static func stripLeadingEnglishReasoningParagraphs(_ text: String, allowPureEnglish: Bool = false) -> String {
        stripEnglishReasoningParagraphs(text, allowPureEnglish: allowPureEnglish, isStreaming: false).cleaned
    }

    public static func extractReasoningAndCleanAssistantText(
        _ raw: String,
        isStreaming: Bool = false,
        allowPureEnglish: Bool = false
    ) -> (cleanText: String, extractedReasoning: [String]) {
        if !isStreaming {
            let key = "\(allowPureEnglish ? "1" : "0")|\(raw.count)|\(raw.hashValue)|\(raw.prefix(24))|\(raw.suffix(24))" as NSString
            if let hit = cleanCache.object(forKey: key) { return (hit.cleanText, hit.extractedReasoning) }
            let computed = computeCleanAssistantText(raw, isStreaming: false, allowPureEnglish: allowPureEnglish)
            cleanCache.setObject(CleanResultBox(cleanText: computed.cleanText, extractedReasoning: computed.extractedReasoning), forKey: key, cost: max(64, raw.utf8.count))
            return computed
        }
        return computeCleanAssistantText(raw, isStreaming: true, allowPureEnglish: allowPureEnglish)
    }

    private static func computeCleanAssistantText(_ raw: String, isStreaming: Bool, allowPureEnglish: Bool) -> (cleanText: String, extractedReasoning: [String]) {
        let think = stripEmbeddedThinkingBlocksWithExtracted(raw, isStreaming: isStreaming)
        var extracted = think.extracted
        guard !think.cleaned.isEmpty else { return ("", extracted) }
        if !allowPureEnglish {
            if (isStreaming && !containsCJK(think.cleaned) && !think.cleaned.hasPrefix("```"))
                || isEnglishInternalReasoningText(think.cleaned, isStreaming: isStreaming) {
                extracted.append(think.cleaned)
                return ("", extracted)
            }
        }
        let para = stripEnglishReasoningParagraphs(think.cleaned, allowPureEnglish: allowPureEnglish, isStreaming: isStreaming)
        extracted.append(contentsOf: para.extracted)
        return (para.cleaned, extracted)
    }

    public static func cleanAssistantDisplayText(_ raw: String, isStreaming: Bool = false, allowPureEnglish: Bool = false) -> String {
        extractReasoningAndCleanAssistantText(raw, isStreaming: isStreaming, allowPureEnglish: allowPureEnglish).cleanText
    }

    public static func isExplicitProcessKind(_ kind: String?) -> Bool {
        let k = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !k.isEmpty && explicitProcessKinds.contains(k)
    }

    public static func isEnglishInternalReasoningText(_ raw: String, isStreaming: Bool = false) -> Bool {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return true }
        if cleaned.hasPrefix("```") || cleaned.hasPrefix("~~~") { return false }

        let c = scriptCounts(cleaned)
        if c.cjk > 0 {
            let ratio = Double(c.asciiLetters) / Double(max(c.asciiLetters + c.cjk * 3, 1))
            if c.asciiLetters < 28 || ratio < 0.78 { return false }
        }

        let lower = cleaned.lowercased()
        if englishProcessLeadPrefixes.contains(where: lower.hasPrefix)
            || englishProcessBodySignals.contains(where: lower.contains)
            || hasMatch(actionPlanRegex, in: lower)
            || hasMatch(imperativeActionRegex, in: lower) {
            return true
        }
        return isStreaming && c.asciiLetters > 0 && c.cjk == 0
    }

    // MARK: - 主聊天流展示过滤

    public static func filterChatDisplayMessages(_ messages: [LunaMausMessage]) -> (visible: [LunaMausMessage], hiddenProcess: [LunaMausMessage]) {
        guard !messages.isEmpty else { return ([], []) }

        var turnHasFinalReply: Set<String> = []
        for msg in messages where !msg.isUser {
            guard let tid = msg.turnId, !tid.isEmpty else { continue }
            let isStream = msg.id.hasPrefix("stream-")
            let stripped = stripEmbeddedThinkingBlocks(msg.displayText, isStreaming: isStream)
            if !isExplicitProcessKind(msg.kind)
                && (containsCJK(stripped) || msg.turnTerminal == true)
                && !isEnglishInternalReasoningText(stripped, isStreaming: isStream) {
                turnHasFinalReply.insert(tid)
            }
        }

        func isChineseReply(_ m: LunaMausMessage) -> Bool {
            let s = stripEmbeddedThinkingBlocks(m.displayText, isStreaming: m.id.hasPrefix("stream-"))
            return !isExplicitProcessKind(m.kind) && containsCJK(s) && !isPredominantlyEnglish(s)
        }

        var visible: [LunaMausMessage] = []
        var hidden: [LunaMausMessage] = []
        visible.reserveCapacity(messages.count)
        var lastUserWasPureEnglish = false

        for (idx, msg) in messages.enumerated() {
            if msg.isCompaction || msg.isWidget { visible.append(msg); continue }
            if msg.isUser {
                let c = scriptCounts(msg.displayText)
                lastUserWasPureEnglish = c.asciiLetters > 0 && c.cjk == 0
                visible.append(msg)
                continue
            }

            let rawText = msg.text ?? ""
            if !(msg.attachments ?? []).isEmpty || rawText.contains("<attached-image") || rawText.contains("<attached-file") {
                visible.append(msg)
                continue
            }
            if isExplicitProcessKind(msg.kind) || isNoiseMessage(msg) {
                hidden.append(msg)
                continue
            }

            let isStream = msg.id.hasPrefix("stream-")
            let stripped = stripEmbeddedThinkingBlocks(msg.displayText, isStreaming: isStream)
            if stripped.isEmpty { hidden.append(msg); continue }

            if !containsCJK(stripped) || isPredominantlyEnglish(stripped) {
                let isCodeOnly = stripped.hasPrefix("```") || stripped.hasPrefix("~~~")
                let isReasoning = isEnglishInternalReasoningText(stripped, isStreaming: isStream)
                let hasSiblingChinese: Bool = {
                    if isStream || msg.turnTerminal == false { return true }
                    if let tid = msg.turnId, !tid.isEmpty, turnHasFinalReply.contains(tid) { return true }
                    for j in (idx + 1)..<messages.count {
                        if messages[j].isUser { break }
                        if isChineseReply(messages[j]) { return true }
                    }
                    for k in stride(from: idx - 1, through: 0, by: -1) {
                        if messages[k].isUser { break }
                        if isChineseReply(messages[k]) { return true }
                    }
                    return false
                }()
                if !isCodeOnly && (isReasoning || (!lastUserWasPureEnglish && hasSiblingChinese)) {
                    hidden.append(msg)
                    continue
                }
            }

            if !isStream && cleanAssistantDisplayText(stripped, isStreaming: false, allowPureEnglish: lastUserWasPureEnglish).isEmpty {
                hidden.append(msg)
                continue
            }
            visible.append(msg)
        }

        if visible.isEmpty && !messages.isEmpty {
            let fallback = messages.filter(\.hasVisibleContent)
            return (fallback.isEmpty ? messages : fallback, [])
        }
        return (visible, hidden)
    }

    public static func latestProcessSummary(from hidden: [LunaMausMessage]) -> String? {
        for msg in hidden.reversed() {
            let firstLine = replaceMatches(thinkTagStripRegex, in: msg.thinkingText ?? msg.displayText)
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && !isDefaultGreeting($0) && !isInternalDispatchNoise($0) }
            if let firstLine, !firstLine.isEmpty {
                return LunaFriendlyActionTranslator.sanitizeProcessText(firstLine, fallback: nil).map { String($0.prefix(60)) } ?? "正在整理思路…"
            }
        }
        return nil
    }

    // MARK: - 指令提取

    public static func extractInstructions(
        summary: LunaMausBoardSummary?,
        task: LunaMausTask?,
        messages: [LunaMausMessage]
    ) -> (userInstruction: String?, delegatedInstruction: String?) {
        func nonEmpty(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        var userInst = nonEmpty(summary?.userInstruction) ?? nonEmpty(task?.userInstruction)
        var delInst = nonEmpty(summary?.delegatedInstruction) ?? nonEmpty(task?.delegatedInstruction)

        if (userInst == nil || delInst == nil), let firstUser = messages.first(where: { $0.isUser && !isNoiseMessage($0) }) {
            let raw = firstUser.displayText
            let parsed = parseInstructionsFromDispatchText(raw)
            userInst = userInst ?? parsed.user
            delInst = delInst ?? parsed.delegated
            if userInst == nil && delInst == nil && !raw.isEmpty {
                userInst = stripSystemHeader(raw)
            }
        }
        return (userInst, delInst)
    }

    private static func slice(_ raw: String, after range: Range<String.Index>, until markers: [String]) -> String? {
        let tail = String(raw[range.upperBound...])
        let end = markers.compactMap { tail.range(of: $0)?.lowerBound }.min() ?? tail.endIndex
        let cleaned = stripAttachedImageTags(String(tail[..<end])).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func parseInstructionsFromDispatchText(_ raw: String) -> (user: String?, delegated: String?) {
        var userText = firstCapture(userAskedRegex, in: raw).map(stripAttachedImageTags).flatMap { $0.isEmpty ? nil : $0 }
        if userText == nil, let r = raw.range(of: "【老板原指令】") {
            userText = slice(raw, after: r, until: ["【主 Bot", "【派发指令", "Done when:"])
        }

        var delegatedText: String?
        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        if let m = briefFromRegex?.firstMatch(in: raw, range: nsRange), let r = Range(m.range, in: raw) {
            delegatedText = slice(raw, after: r, until: ["\n[From @", "\n[LIVE TEAMMATES]", "\n<attached-file"])
        } else if let m = delegatedZhRegex?.firstMatch(in: raw, range: nsRange), let r = Range(m.range, in: raw) {
            delegatedText = slice(raw, after: r, until: ["\n[From @", "\n[LIVE TEAMMATES]"])
        } else if let done = firstCapture(doneWhenRegex, in: raw)?.trimmingCharacters(in: .whitespacesAndNewlines), !done.isEmpty {
            delegatedText = done
        }
        return (userText, delegatedText)
    }

    private static func stripAttachedImageTags(_ text: String) -> String {
        replaceMatches(attachedTagRegex, in: text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripSystemHeader(_ text: String) -> String {
        let filtered = text.components(separatedBy: .newlines).filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.hasPrefix("[From @") && !t.hasPrefix("Current time when this message was sent:")
        }
        return stripAttachedImageTags(filtered.joined(separator: "\n"))
    }
}
