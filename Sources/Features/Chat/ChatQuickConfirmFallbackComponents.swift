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
// END_QUICK_CONFIRM_FALLBACK_CORE

// MARK: - 气泡下方轻量兜底快捷确认胶囊条

struct LunaQuickConfirmFallbackBar: View {
    let isDisabled: Bool
    let onApproveContinue: () -> Void
    let onDefer: () -> Void
    let onFocusSupplement: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                LunaHaptics.light()
                onApproveContinue()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                    Text("没问题，继续")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(LunaColors.accent, in: Capsule())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            .disabled(isDisabled)
            .accessibilityLabel("没问题，继续")

            Button {
                LunaHaptics.selection()
                onDefer()
            } label: {
                Text("暂缓")
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(LunaColors.surfaceSecondary, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(LunaColors.rimTop.opacity(0.65), lineWidth: 0.5)
                    )
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            .disabled(isDisabled)
            .accessibilityLabel("暂缓处理")

            Button {
                LunaHaptics.selection()
                onFocusSupplement()
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("补充说明")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(LunaColors.surfaceSecondary.opacity(0.55), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(LunaColors.separator.opacity(0.85), lineWidth: 0.5)
                )
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            .disabled(isDisabled)
            .accessibilityLabel("聚焦输入框并补充说明")

            Spacer(minLength: 0)
        }
        .opacity(isDisabled ? 0.5 : 1.0)
    }
}
