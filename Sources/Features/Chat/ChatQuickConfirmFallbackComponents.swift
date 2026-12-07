import SwiftUI

// MARK: - 客户端兜底快捷确认胶囊（纯本地、0 延迟、防漏弹选择按钮）

// BEGIN_QUICK_CONFIRM_FALLBACK_CORE
public enum LunaQuickConfirmFallbackDetector {
    /// 明确的确认 / 拍板 / 询问 / 看图关键词（命中任一即触发）
    private static let strongSignalKeywords: [String] = [
        // 拍板与确认
        "需拍板", "请拍板", "待拍板", "等你拍板", "拍板一下", "拍板吧", "拍板吗",
        "请确认", "待确认", "等你确认", "确认一下", "确认下", "确认吗", "确认是否",
        "请核对", "请验收", "请过目", "请审阅", "请决定", "请指示",
        // 同意 / 满意 / 继续
        "满意的话", "没问题的话", "如果没问题", "没问题我就", "没问题就", "没问题吧",
        "可以的话", "可以吗", "行吗", "好吗", "同意吗", "认可吗", "通过吗",
        "要继续吗", "继续吗", "下一步吗", "直接发吗", "直接上吗", "现在执行吗", "现在发吗", "上线吗",
        // 选择与提问
        "要不要", "是否需要", "是否继续", "是否执行", "是否确认", "是否同意", "是否现在", "是否先", "是否按",
        "选哪", "选第", "哪一个", "哪一种", "哪个方案", "哪种方案", "倾向哪", "优先哪", "二选一",
        // 看图与预览
        "预览", "效果图", "设计稿", "示意图", "看下图", "看看图", "看下效果", "看看效果", "您看看", "你看看"
    ]

    /// 判断一条已完成的机器人消息是否需要显示兜底快捷确认胶囊
    public static func shouldTrigger(
        text: String,
        hasImagePreview: Bool,
        isUser: Bool = false,
        isWidget: Bool = false,
        isStreaming: Bool = false,
        hasAttachedWidget: Bool = false,
        isLatestMeaningfulMessage: Bool = true
    ) -> Bool {
        guard !isUser, !isWidget, !isStreaming, !hasAttachedWidget, isLatestMeaningfulMessage else {
            return false
        }

        // 附带图片预览时，直接触发看图确认兜底
        if hasImagePreview {
            return true
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // 去掉 Markdown 代码块后再做语义判断，避免代码里的问号或字面量误触发
        let withoutCodeBlocks = stripFencedCodeBlocks(trimmed)
        let candidate = withoutCodeBlocks.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return false }

        let lowered = candidate.lowercased()

        // 1. 命中强信号关键词
        for keyword in strongSignalKeywords where lowered.contains(keyword) {
            return true
        }

        // 2. 方案对比组合信号（如同时出现 方案A/方案B 或 方案一/方案二 或 方案1/方案2）
        if (lowered.contains("方案a") && lowered.contains("方案b"))
            || (lowered.contains("方案一") && lowered.contains("方案二"))
            || (lowered.contains("方案1") && lowered.contains("方案2"))
            || (lowered.contains("选项a") && lowered.contains("选项b"))
            || (lowered.contains("选项1") && lowered.contains("选项2")) {
            return true
        }

        // 3. 问句结尾信号：检查最后一条非空自然语言行（剔除末尾括号附注、引号、星号等装饰符）是否以 ？/? 结尾
        if endsWithQuestionSignal(candidate) {
            return true
        }

        return false
    }

    private static func stripFencedCodeBlocks(_ text: String) -> String {
        var resultLines: [String] = []
        var inFence = false
        for line in text.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if !inFence {
                resultLines.append(line)
            }
        }
        return resultLines.joined(separator: "\n")
    }

    private static func endsWithQuestionSignal(_ text: String) -> Bool {
        let nonEmptyLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let lastLine = nonEmptyLines.last else { return false }

        // 排除纯 URL 行（防止 query string 里的 ? 误触）
        let lowerLine = lastLine.lowercased()
        if lowerLine.hasPrefix("http://") || lowerLine.hasPrefix("https://") {
            return false
        }

        let cleaned = stripTrailingWrappersAndParenthetical(lastLine)
        guard cleaned.count >= 2 else { return false }
        guard cleaned.hasSuffix("？") || cleaned.hasSuffix("?") else { return false }

        // 防止 URL 内嵌在末尾（如 "链接：https://a.com/x?"）
        if let lastToken = cleaned.split(whereSeparator: \.isWhitespace).last {
            let tokenLower = lastToken.lowercased()
            if tokenLower.hasPrefix("http://") || tokenLower.hasPrefix("https://") {
                return false
            }
        }
        return true
    }

    /// 剥离行尾装饰符号（引号、星号、括号附注如「（推荐）」等），暴露真实句末标点
    private static func stripTrailingWrappersAndParenthetical(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let trailingDecorators = CharacterSet(charactersIn: " \t\"'”’`*_~")
        func trimDecorators() {
            while let last = s.unicodeScalars.last, trailingDecorators.contains(last) {
                s.unicodeScalars.removeLast()
            }
        }

        trimDecorators()

        // 剥离末尾短括号附注，如 "直接上线吗？（推荐）" -> "直接上线吗？"
        let pairs: [(Character, Character)] = [("（", "）"), ("(", ")")]
        var strippedAny = true
        while strippedAny {
            strippedAny = false
            for (open, close) in pairs {
                if s.hasSuffix(String(close)),
                   let openIdx = s.lastIndex(of: open),
                   s.distance(from: openIdx, to: s.endIndex) <= 24 {
                    let prefix = String(s[..<openIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !prefix.isEmpty {
                        s = prefix
                        trimDecorators()
                        strippedAny = true
                        break
                    }
                }
            }
        }
        return s
    }

    /// 兜底多选可选项模型（从 2–6 个编号并列项中自动提取）
    public struct MultiSelectOption: Identifiable, Equatable, Sendable {
        public let index: Int
        public let label: String
        public var id: Int { index }

        public init(index: Int, label: String) {
            self.index = index
            self.label = label
        }
    }

    private static let multiSelectIntentKeywords: [String] = [
        "选哪", "哪几个", "哪些", "先上哪", "先做哪", "先改哪", "勾哪", "挑哪", "要哪",
        "全选", "全部", "都做", "一起上", "分批", "先选", "想先", "需要哪"
    ]

    /// 当助手列出 2–6 个编号并列可选项且在询问用户挑选哪几个时，提取简洁可勾选选项列表
    public static func extractMultiSelectOptions(from text: String) -> [MultiSelectOption] {
        let candidate = stripFencedCodeBlocks(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return [] }

        let lowered = candidate.lowercased()
        let hasSelectIntent = multiSelectIntentKeywords.contains { lowered.contains($0) }
            || endsWithQuestionSignal(candidate)
        guard hasSelectIntent else { return [] }

        let circledMap: [Character: Int] = ["①": 1, "②": 2, "③": 3, "④": 4, "⑤": 5, "⑥": 6]
        var extracted: [MultiSelectOption] = []
        var seenIndices = Set<Int>()

        for rawLine in candidate.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            var parsedIndex: Int?
            var rest = ""

            if let first = trimmed.first, let num = circledMap[first] {
                parsedIndex = num
                rest = String(trimmed.dropFirst())
            } else {
                // 匹配 1. / 1、 / 1) / (1) / （1） 开头（允许前导 - / * / **）
                let cleanedPrefix = trimmed
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-*• "))
                    .replacingOccurrences(of: "**", with: "")
                if let match = cleanedPrefix.range(of: #"^(?:[\(（]?([1-6])[\)）\.\、\s]+)"#, options: .regularExpression) {
                    let prefixStr = String(cleanedPrefix[match])
                    if let digitChar = prefixStr.first(where: { $0.isNumber }),
                       let num = Int(String(digitChar)), (1...6).contains(num) {
                        parsedIndex = num
                        rest = String(cleanedPrefix[match.upperBound...])
                    }
                }
            }

            guard let idx = parsedIndex, seenIndices.insert(idx).inserted else { continue }
            let cleanLabel = summarizeOptionLabel(rest)
            if !cleanLabel.isEmpty {
                extracted.append(MultiSelectOption(index: idx, label: cleanLabel))
            }
        }

        // 严格限定 2–6 项且编号基本连续，避免长报告/清单误触发
        guard (2...6).contains(extracted.count) else { return [] }
        let sorted = extracted.sorted { $0.index < $1.index }
        guard sorted.first?.index == 1 else { return [] }
        return sorted
    }

    private static func summarizeOptionLabel(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in ["：", ":", "——", " — ", " - "] {
            if let r = s.range(of: sep) {
                let head = String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if head.count >= 2 { s = head; break }
            }
        }
        if let open = s.firstIndex(of: "（"), s.distance(from: s.startIndex, to: open) >= 2 {
            s = String(s[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.count > 18 {
            s = String(s.prefix(17)) + "…"
        }
        return s
    }

    /// 根据用户勾选的编号集合生成简洁明确的回复指令
    public static func buildMultiSelectCommand(
        options: [MultiSelectOption],
        selectedIndices: Set<Int>
    ) -> String {
        let chosen = options.filter { selectedIndices.contains($0.index) }.sorted { $0.index < $1.index }
        if chosen.isEmpty || chosen.count == options.count {
            let nums = options.map { "\($0.index)" }.joined(separator: "、")
            return "全选执行（第 \(nums) 项全部推进）"
        }
        let nums = chosen.map { "\($0.index)" }.joined(separator: "、")
        let names = chosen.map(\.label).joined(separator: "、")
        return "执行第 \(nums) 项（\(names)）"
    }
}

/// 单条聊天展示行的轻量快照（供兜底快捷确认胶囊状态机纯函数判定与单测复用）
public struct LunaQuickConfirmRowSnapshot: Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let isWidget: Bool
    public let isCompaction: Bool
    public let isStreamingPlaceholder: Bool
    public let hasVisibleContent: Bool
    public let renderedText: String
    public let hasImagePreview: Bool
    public let hasAttachedWidget: Bool
    public let suppressedBySpecializedBar: Bool

    public init(
        id: String,
        isUser: Bool,
        isWidget: Bool = false,
        isCompaction: Bool = false,
        isStreamingPlaceholder: Bool = false,
        hasVisibleContent: Bool = true,
        renderedText: String = "",
        hasImagePreview: Bool = false,
        hasAttachedWidget: Bool = false,
        suppressedBySpecializedBar: Bool = false
    ) {
        self.id = id
        self.isUser = isUser
        self.isWidget = isWidget
        self.isCompaction = isCompaction
        self.isStreamingPlaceholder = isStreamingPlaceholder
        self.hasVisibleContent = hasVisibleContent
        self.renderedText = renderedText
        self.hasImagePreview = hasImagePreview
        self.hasAttachedWidget = hasAttachedWidget
        self.suppressedBySpecializedBar = suppressedBySpecializedBar
    }
}

/// 按线程持久持有的兜底快捷确认胶囊锁存状态（防止后台忙碌抖动、历史旧卡片、空消息或视图重建导致胶囊闪退）
public struct LunaQuickConfirmFallbackLatch: Equatable, Sendable {
    public var latchedMessageId: String?
    public var dismissedMessageIds: Set<String>

    public init(latchedMessageId: String? = nil, dismissedMessageIds: Set<String> = []) {
        self.latchedMessageId = latchedMessageId
        self.dismissedMessageIds = dismissedMessageIds
    }

    public mutating func dismiss(messageId: String) {
        dismissedMessageIds.insert(messageId)
        if latchedMessageId == messageId {
            latchedMessageId = nil
        }
        if dismissedMessageIds.count > 120 {
            dismissedMessageIds = Set(dismissedMessageIds.suffix(80))
        }
    }

    public mutating func clearLatchOnUserSend() {
        latchedMessageId = nil
    }
}

/// 纯函数兜底胶囊归属解析器：一旦在最新已完成机器人消息下触发，稳定锁存常驻，仅在用户点击、发送新消息、服务端卡片接管或更新的已完成回复接棒时解除
public enum LunaQuickConfirmFallbackResolver {
    public struct Resolution: Equatable, Sendable {
        public let activeMessageId: String?
        public let nextLatch: LunaQuickConfirmFallbackLatch

        public init(activeMessageId: String?, nextLatch: LunaQuickConfirmFallbackLatch) {
            self.activeMessageId = activeMessageId
            self.nextLatch = nextLatch
        }
    }

    public static func resolve(
        rows: [LunaQuickConfirmRowSnapshot],
        latch: LunaQuickConfirmFallbackLatch,
        suppressAllForSpecializedGate: Bool = false
    ) -> Resolution {
        var updatedLatch = latch
        if suppressAllForSpecializedGate {
            return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
        }

        // 只保留真正对用户可见的非压缩行；彻底屏蔽幽灵空消息与压缩分隔干扰
        let meaningful = rows.filter { !$0.isCompaction && ($0.hasVisibleContent || $0.isWidget || $0.isUser) }
        guard !meaningful.isEmpty else {
            return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
        }

        // 最新轮次（最后一条用户消息之后）若已存在任何服务端交互卡片（含独立 widget 或已附着 widget），
        // 立刻让位，彻底杜绝「同一个事在会话里同时出服务端确认卡片 + 客户端兜底确认胶囊」两次按钮的问题。
        // 历史旧轮次（最后一条用户消息之前）的旧卡片仍不干扰当前轮次。
        let latestRoundMeaningful: ArraySlice<LunaQuickConfirmRowSnapshot> = {
            if let lastUserIdx = meaningful.lastIndex(where: { $0.isUser }) {
                let nextIdx = meaningful.index(after: lastUserIdx)
                return nextIdx < meaningful.endIndex ? meaningful[nextIdx...] : []
            }
            return meaningful[...]
        }()
        if latestRoundMeaningful.contains(where: { $0.isWidget || $0.hasAttachedWidget }) {
            updatedLatch.latchedMessageId = nil
            return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
        }

        // 1. 先检查当前已锁存的消息是否仍应稳态常驻
        if let latchedId = updatedLatch.latchedMessageId {
            if updatedLatch.dismissedMessageIds.contains(latchedId) {
                updatedLatch.latchedMessageId = nil
            } else if let idx = meaningful.firstIndex(where: { $0.id == latchedId }) {
                let row = meaningful[idx]
                let trailing = meaningful.suffix(from: meaningful.index(after: idx))
                let hasNewerUserMessage = trailing.contains(where: { $0.isUser })
                let hasNewerWidget = trailing.contains(where: { $0.isWidget || $0.hasAttachedWidget })
                let hasNewerCompletedAssistant = trailing.contains(where: {
                    !$0.isUser && !$0.isWidget && !$0.isStreamingPlaceholder && $0.hasVisibleContent
                })

                if hasNewerUserMessage || hasNewerWidget || row.hasAttachedWidget || row.suppressedBySpecializedBar {
                    updatedLatch.latchedMessageId = nil
                } else if !hasNewerCompletedAssistant {
                    // 即使后面出现后台忙碌抖动、临时未完成流式消息、或列表刷新，已锁存胶囊依然稳态常驻
                    return Resolution(activeMessageId: latchedId, nextLatch: updatedLatch)
                } else {
                    // 已有更新的已完成机器人回复接棒，先释放旧锁存，交由步骤 2 评估最新回复
                    updatedLatch.latchedMessageId = nil
                }
            }
            // 若因分页/瞬态合并暂未出现在当前窗口，不急于清空 latch，继续向下检查最新已完成消息
        }

        // 2. 定位最后一条已完成的有意义消息（忽略尾部尚未落库的流式占位）
        let completedMeaningful = meaningful.filter { !$0.isStreamingPlaceholder }
        guard let latestCompleted = completedMeaningful.last else {
            return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
        }

        guard !latestCompleted.isUser,
              !latestCompleted.isWidget,
              !latestCompleted.hasAttachedWidget,
              !latestCompleted.suppressedBySpecializedBar,
              !updatedLatch.dismissedMessageIds.contains(latestCompleted.id) else {
            return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
        }

        let triggered = LunaQuickConfirmFallbackDetector.shouldTrigger(
            text: latestCompleted.renderedText,
            hasImagePreview: latestCompleted.hasImagePreview,
            isUser: false,
            isWidget: false,
            isStreaming: false,
            hasAttachedWidget: false,
            isLatestMeaningfulMessage: true
        )

        if triggered {
            updatedLatch.latchedMessageId = latestCompleted.id
            return Resolution(activeMessageId: latestCompleted.id, nextLatch: updatedLatch)
        }

        return Resolution(activeMessageId: nil, nextLatch: updatedLatch)
    }
}

/// 单条消息的轻量交互快照（用于最新轮次待确认卡片过滤与「等待回复」防误标判定）
public struct LunaTaskMessageInteractionSnapshot: Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let isWidget: Bool
    public let isCompaction: Bool
    public let isStreaming: Bool
    public let turnId: String?
    public let renderedText: String
    public let hasImagePreview: Bool
    public let isPendingActionableWidget: Bool
    public let isLocallyResolvedWidget: Bool

    public init(
        id: String,
        isUser: Bool,
        isWidget: Bool = false,
        isCompaction: Bool = false,
        isStreaming: Bool = false,
        turnId: String? = nil,
        renderedText: String = "",
        hasImagePreview: Bool = false,
        isPendingActionableWidget: Bool = false,
        isLocallyResolvedWidget: Bool = false
    ) {
        self.id = id
        self.isUser = isUser
        self.isWidget = isWidget
        self.isCompaction = isCompaction
        self.isStreaming = isStreaming
        self.turnId = turnId
        self.renderedText = renderedText
        self.hasImagePreview = hasImagePreview
        self.isPendingActionableWidget = isPendingActionableWidget
        self.isLocallyResolvedWidget = isLocallyResolvedWidget
    }
}

/// 最新轮次交互卡片与「等待回复」状态判定器（防历史旧卡片拖累、防已完成任务误挂红标）
public enum LunaLatestRoundInteractionResolver {
    public struct Evaluation: Equatable, Sendable {
        /// 最新轮次仍有效的待处理交互卡片 ID（排除已被用户回复或更新轮次覆盖的旧卡片）
        public let activePendingWidgetIds: [String]
        /// 最新轮次内所有应展示的交互卡片 ID（包含刚点完的已提交卡片，方便原位展示回执）
        public let latestRoundWidgetIds: [String]
        /// 结合服务端标志与最新轮次消息，最终是否真的在「等待用户回复」
        public let isAwaitingUserReply: Bool
        /// 服务端声明等待回复但已被判定为历史陈旧残留（最新轮次已交付完成且无待确认信号）
        public let clearedStaleServerAwaiting: Bool

        public init(
            activePendingWidgetIds: [String],
            latestRoundWidgetIds: [String],
            isAwaitingUserReply: Bool,
            clearedStaleServerAwaiting: Bool = false
        ) {
            self.activePendingWidgetIds = activePendingWidgetIds
            self.latestRoundWidgetIds = latestRoundWidgetIds
            self.isAwaitingUserReply = isAwaitingUserReply
            self.clearedStaleServerAwaiting = clearedStaleServerAwaiting
        }
    }

    private static let completionConclusionPrefixes: [String] = [
        "已办成", "已完成", "全部完成", "已上线", "已修复", "已解决",
        "已上传", "已提交", "已部署", "已关闭", "已取消", "已处理",
        "结论：已办成", "结论：已完成", "结论: 已办成", "结论: 已完成"
    ]

    public static func evaluate(
        messages: [LunaTaskMessageInteractionSnapshot],
        serverClaimsAwaitingUser: Bool,
        isArchivedOrClosed: Bool = false,
        isBusy: Bool = false,
        doneSteps: Int = 0,
        totalSteps: Int = 0,
        isDoneColumn: Bool = false
    ) -> Evaluation {
        guard !isArchivedOrClosed else {
            return Evaluation(activePendingWidgetIds: [], latestRoundWidgetIds: [], isAwaitingUserReply: false)
        }

        let nonCompaction = messages.filter { !$0.isCompaction }
        let lastUserIdx = nonCompaction.lastIndex(where: { $0.isUser })
        let latestRoundSlice: ArraySlice<LunaTaskMessageInteractionSnapshot> = {
            if let lastUserIdx {
                let nextIdx = nonCompaction.index(after: lastUserIdx)
                return nextIdx < nonCompaction.endIndex ? nonCompaction[nextIdx...] : []
            }
            return nonCompaction[...]
        }()

        // 1. 筛出最新轮次（最后一条用户消息之后）中仍有效的交互卡片
        var latestRoundWidgetIds: [String] = []
        var activePendingWidgetIds: [String] = []
        var hasLocallyResolvedWidgetInLatestRound = false

        for idx in latestRoundSlice.indices {
            let msg = latestRoundSlice[idx]
            guard msg.isWidget else { continue }

            // 如果该卡片带有非空 turnId，且后面有「不同 turnId」的已完成助手回复，则视为旧轮次残留卡片
            let widgetTurn = (msg.turnId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !widgetTurn.isEmpty {
                let trailing = latestRoundSlice[latestRoundSlice.index(after: idx)...]
                let supersededByNewerTurn = trailing.contains { later in
                    guard !later.isUser, !later.isWidget, !later.isStreaming else { return false }
                    let laterTurn = (later.turnId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let hasText = !later.renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    return !laterTurn.isEmpty && laterTurn != widgetTurn && hasText
                }
                if supersededByNewerTurn {
                    continue
                }
            }

            latestRoundWidgetIds.append(msg.id)
            if msg.isPendingActionableWidget {
                activePendingWidgetIds.append(msg.id)
            } else if msg.isLocallyResolvedWidget {
                hasLocallyResolvedWidgetInLatestRound = true
            }
        }

        // 2. 最新轮次存在未处理的交互卡片 -> 明确等待用户回复
        if !activePendingWidgetIds.isEmpty {
            return Evaluation(
                activePendingWidgetIds: activePendingWidgetIds,
                latestRoundWidgetIds: latestRoundWidgetIds,
                isAwaitingUserReply: true
            )
        }

        // 3. 正在执行中且最新轮次无待处理卡片 -> 不标等待回复
        if isBusy {
            return Evaluation(
                activePendingWidgetIds: [],
                latestRoundWidgetIds: latestRoundWidgetIds,
                isAwaitingUserReply: false
            )
        }

        // 4. 服务端未声明等待回复 -> 直接返回 false
        guard serverClaimsAwaitingUser else {
            return Evaluation(
                activePendingWidgetIds: [],
                latestRoundWidgetIds: latestRoundWidgetIds,
                isAwaitingUserReply: false
            )
        }

        // 5. 服务端声明等待回复，但最新轮次卡片已在本地被用户提交或忽略 -> 立即解除红标
        if hasLocallyResolvedWidgetInLatestRound {
            return Evaluation(
                activePendingWidgetIds: [],
                latestRoundWidgetIds: latestRoundWidgetIds,
                isAwaitingUserReply: false,
                clearedStaleServerAwaiting: true
            )
        }

        // 6. 排查「已被用户回复或新一轮已交付完成，但服务端残留旧 waiting-on-you / needsInput」的误标
        if !nonCompaction.isEmpty {
            if let lastMsg = nonCompaction.last, lastMsg.isUser {
                return Evaluation(
                    activePendingWidgetIds: [],
                    latestRoundWidgetIds: latestRoundWidgetIds,
                    isAwaitingUserReply: false,
                    clearedStaleServerAwaiting: true
                )
            }

            if let latestAssistant = latestRoundSlice.last(where: {
                !$0.isUser && !$0.isWidget && !$0.isStreaming
                    && (!$0.renderedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.hasImagePreview)
            }) {
                let asksForConfirmation = LunaQuickConfirmFallbackDetector.shouldTrigger(
                    text: latestAssistant.renderedText,
                    hasImagePreview: latestAssistant.hasImagePreview,
                    isUser: false,
                    isWidget: false,
                    isStreaming: false,
                    hasAttachedWidget: false,
                    isLatestMeaningfulMessage: true
                )

                if !asksForConfirmation {
                    let allPlanStepsDone = totalSteps > 0 && doneSteps >= totalSteps
                    let hasCompletionConclusion = hasExplicitCompletionConclusion(latestAssistant.renderedText)
                    let hadSupersededOlderWidget: Bool = {
                        guard let lastUserIdx else { return false }
                        return nonCompaction[..<lastUserIdx].contains(where: { $0.isWidget })
                    }()
                    if allPlanStepsDone || hasCompletionConclusion || isDoneColumn || hadSupersededOlderWidget {
                        return Evaluation(
                            activePendingWidgetIds: [],
                            latestRoundWidgetIds: latestRoundWidgetIds,
                            isAwaitingUserReply: false,
                            clearedStaleServerAwaiting: true
                        )
                    }
                }
            }
        }

        return Evaluation(
            activePendingWidgetIds: [],
            latestRoundWidgetIds: latestRoundWidgetIds,
            isAwaitingUserReply: true
        )
    }

    private static func hasExplicitCompletionConclusion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let firstNonEmptyLines = trimmed
            .components(separatedBy: .newlines)
            .map { line in
                line.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "__", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: ">#*-• "))
            }
            .filter { !$0.isEmpty }
            .prefix(3)
        for line in firstNonEmptyLines {
            for prefix in completionConclusionPrefixes where line.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }
}
// END_QUICK_CONFIRM_FALLBACK_CORE

// MARK: - 真实消息列表适配器（MainActor 轻量提取 + 后台纯值计算）

public struct LunaWidgetLocalStateSnapshot: Sendable, Hashable {
    public let isPendingActionable: Bool
    public let isLocallyResolved: Bool

    public init(isPendingActionable: Bool, isLocallyResolved: Bool) {
        self.isPendingActionable = isPendingActionable
        self.isLocallyResolved = isLocallyResolved
    }
}

extension LunaLatestRoundInteractionResolver {
    /// 仅在主线程提取少量 widget 消息的本地回执/忽略布尔状态（O(widget数)），避免在主线程全量扫描所有消息正文与附件
    @MainActor
    public static func extractWidgetLocalStates(
        from messages: [LunaMausMessage],
        receiptStore: LunaWidgetLocalReceiptStore? = nil
    ) -> [String: LunaWidgetLocalStateSnapshot] {
        let store = receiptStore ?? .shared
        var map: [String: LunaWidgetLocalStateSnapshot] = [:]
        for msg in messages where msg.isWidget {
            let isPending = store.isPendingActionable(msg)
            let isResolved = !isPending && (
                msg.widget?.settled != nil || store.receipt(for: msg.id) != nil || store.isDismissed(msg)
            )
            map[msg.id] = LunaWidgetLocalStateSnapshot(
                isPendingActionable: isPending,
                isLocallyResolved: isResolved
            )
        }
        return map
    }

    /// 非 MainActor 纯计算入口：可在 Task.detached 后台线程一次性完成全量消息交互判定
    public static func evaluate(
        messages: [LunaMausMessage],
        widgetLocalStates: [String: LunaWidgetLocalStateSnapshot],
        serverClaimsAwaitingUser: Bool,
        isArchivedOrClosed: Bool = false,
        isBusy: Bool = false,
        doneSteps: Int = 0,
        totalSteps: Int = 0,
        isDoneColumn: Bool = false
    ) -> Evaluation {
        let snapshots: [LunaTaskMessageInteractionSnapshot] = messages.map { msg in
            let isStream = msg.id.hasPrefix("stream-")
            let localState = msg.isWidget ? widgetLocalStates[msg.id] : nil
            let isPending = localState?.isPendingActionable ?? false
            let isLocallyResolved = localState?.isLocallyResolved ?? (msg.isWidget && msg.widget?.settled != nil)
            let extracted = msg.isWidget || msg.isCompaction || msg.isUser
                ? nil
                : LunaMessageAttachmentsExtractor.extract(from: msg)
            let renderedText: String = {
                if msg.isWidget || msg.isCompaction { return "" }
                if msg.isUser { return msg.displayText }
                let raw = extracted?.cleanText ?? msg.displayText
                return LunaWorkNoiseFilter.cleanAssistantDisplayText(raw, isStreaming: isStream, allowPureEnglish: false)
            }()
            return LunaTaskMessageInteractionSnapshot(
                id: msg.id,
                isUser: msg.isUser,
                isWidget: msg.isWidget,
                isCompaction: msg.isCompaction,
                isStreaming: isStream,
                turnId: msg.turnId,
                renderedText: renderedText,
                hasImagePreview: !(extracted?.images.isEmpty ?? true),
                isPendingActionableWidget: isPending,
                isLocallyResolvedWidget: isLocallyResolved
            )
        }
        return evaluate(
            messages: snapshots,
            serverClaimsAwaitingUser: serverClaimsAwaitingUser,
            isArchivedOrClosed: isArchivedOrClosed,
            isBusy: isBusy,
            doneSteps: doneSteps,
            totalSteps: totalSteps,
            isDoneColumn: isDoneColumn
        )
    }

    @MainActor
    public static func evaluate(
        messages: [LunaMausMessage],
        serverClaimsAwaitingUser: Bool,
        isArchivedOrClosed: Bool = false,
        isBusy: Bool = false,
        doneSteps: Int = 0,
        totalSteps: Int = 0,
        isDoneColumn: Bool = false,
        receiptStore: LunaWidgetLocalReceiptStore? = nil
    ) -> Evaluation {
        let widgetStates = extractWidgetLocalStates(from: messages, receiptStore: receiptStore)
        return evaluate(
            messages: messages,
            widgetLocalStates: widgetStates,
            serverClaimsAwaitingUser: serverClaimsAwaitingUser,
            isArchivedOrClosed: isArchivedOrClosed,
            isBusy: isBusy,
            doneSteps: doneSteps,
            totalSteps: totalSteps,
            isDoneColumn: isDoneColumn
        )
    }

    @MainActor
    public static func activePendingWidgets(
        in messages: [LunaMausMessage],
        receiptStore: LunaWidgetLocalReceiptStore? = nil
    ) -> [LunaMausMessage] {
        let eval = evaluate(
            messages: messages,
            serverClaimsAwaitingUser: false,
            receiptStore: receiptStore
        )
        guard !eval.activePendingWidgetIds.isEmpty else { return [] }
        let idSet = Set(eval.activePendingWidgetIds)
        let matched = messages.filter { idSet.contains($0.id) }
        // 同 widget_id 严格去重，仅保留最新/最高 rev 的那一条
        var winnerByKey: [String: Int] = [:]
        for (idx, msg) in matched.enumerated() {
            let key = msg.effectiveWidgetDeduplicationKey
            if let prevIdx = winnerByKey[key] {
                if msg.effectiveWidgetRevision >= matched[prevIdx].effectiveWidgetRevision {
                    winnerByKey[key] = idx
                }
            } else {
                winnerByKey[key] = idx
            }
        }
        let winningIndices = Set(winnerByKey.values)
        return matched.enumerated().compactMap { winningIndices.contains($0.offset) ? $0.element : nil }
    }
}

// MARK: - 气泡下方轻量兜底快捷确认胶囊条

struct LunaQuickConfirmFallbackBar: View {
    let isDisabled: Bool
    var sourceText: String = ""
    let onApproveContinue: () -> Void
    let onDefer: () -> Void
    let onFocusSupplement: () -> Void
    var onSendCustomReply: ((String) -> Void)? = nil

    @State private var selectedOptionIndices: Set<Int> = []

    private var multiOptions: [LunaQuickConfirmFallbackDetector.MultiSelectOption] {
        guard onSendCustomReply != nil, !sourceText.isEmpty else { return [] }
        return LunaQuickConfirmFallbackDetector.extractMultiSelectOptions(from: sourceText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if multiOptions.count >= 2, let onSendCustomReply {
                multiSelectSection(options: multiOptions, onSend: onSendCustomReply)
            } else {
                standardConfirmRow
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isDisabled ? 0.5 : 1.0)
    }

    private func multiSelectSection(
        options: [LunaQuickConfirmFallbackDetector.MultiSelectOption],
        onSend: @escaping (String) -> Void
    ) -> some View {
        let allSelected = selectedOptionIndices.count == options.count
        return VStack(alignment: .leading, spacing: 8) {
            LunaCompactFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                ForEach(options) { opt in
                    let isOn = selectedOptionIndices.contains(opt.index)
                    Button {
                        LunaHaptics.selection()
                        if isOn { selectedOptionIndices.remove(opt.index) }
                        else { selectedOptionIndices.insert(opt.index) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isOn ? LunaColors.accent : LunaColors.tertiaryText)
                            Text("\(opt.index). \(opt.label)")
                                .font(.system(size: 12.5, weight: isOn ? .semibold : .medium))
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isOn ? LunaColors.accentSoft : LunaColors.surfaceSecondary, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                isOn ? LunaColors.accent.opacity(0.6) : LunaColors.separator,
                                lineWidth: isOn ? 0.9 : 0.5
                            )
                        )
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                    .disabled(isDisabled)
                }
            }

            LunaCompactFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    LunaHaptics.light()
                    let indicesToSend = selectedOptionIndices.isEmpty
                        ? Set(options.map(\.index))
                        : selectedOptionIndices
                    let cmd = LunaQuickConfirmFallbackDetector.buildMultiSelectCommand(
                        options: options,
                        selectedIndices: indicesToSend
                    )
                    onSend(cmd)
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: selectedOptionIndices.isEmpty ? "checklist.checked" : "checkmark")
                            .font(.system(size: 11, weight: .bold))
                        Text(selectedOptionIndices.isEmpty ? "全选执行" : "执行已选（\(selectedOptionIndices.count) 项）")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 34)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(LunaColors.accent, in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                .disabled(isDisabled)

                Button {
                    LunaHaptics.selection()
                    if allSelected {
                        selectedOptionIndices.removeAll()
                    } else {
                        selectedOptionIndices = Set(options.map(\.index))
                    }
                } label: {
                    Text(allSelected ? "取消全选" : "全选")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 34)
                        .background(LunaColors.accentSoft, in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                .disabled(isDisabled)

                deferButton
                supplementButton
            }
        }
    }

    private var standardConfirmRow: some View {
        LunaCompactFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
            Button {
                LunaHaptics.light()
                onApproveContinue()
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                    Text("没问题，继续")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 34)
                .fixedSize(horizontal: true, vertical: false)
                .background(LunaColors.accent, in: Capsule())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            .disabled(isDisabled)
            .accessibilityLabel("没问题，继续")

            deferButton
            supplementButton
        }
    }

    private var deferButton: some View {
        Button {
            LunaHaptics.selection()
            onDefer()
        } label: {
            Text("暂缓")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(LunaColors.primaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 34)
                .fixedSize(horizontal: true, vertical: false)
                .background(LunaColors.surfaceSecondary, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(LunaColors.rimTop.opacity(0.65), lineWidth: 0.5)
                )
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
        .disabled(isDisabled)
        .accessibilityLabel("暂缓处理")
    }

    private var supplementButton: some View {
        Button {
            LunaHaptics.selection()
            onFocusSupplement()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                Text("补充说明")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(LunaColors.secondaryText)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .frame(minHeight: 34)
            .fixedSize(horizontal: true, vertical: false)
            .background(LunaColors.surfaceSecondary.opacity(0.55), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(LunaColors.separator.opacity(0.85), lineWidth: 0.5)
            )
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
        .disabled(isDisabled)
        .accessibilityLabel("聚焦输入框并补充说明")
    }
}
