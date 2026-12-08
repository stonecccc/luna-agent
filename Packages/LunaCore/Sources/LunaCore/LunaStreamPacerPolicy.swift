import Foundation

/// 60/120Hz 自适应匀速吐字策略与安全增量清洗边界切分（纯函数，无 UI 依赖）
public enum LunaStreamPacerPolicy {
    /// 根据剩余积压字数与帧间隔计算本帧应释放的字符数（支持 60Hz / 120Hz ProMotion 无感自适应）
    public static func computeRevealStep(
        backlog: Int,
        dt: TimeInterval,
        fractionalCarry: inout Double,
        isFinishing: Bool = false
    ) -> Int {
        guard backlog > 0 else {
            fractionalCarry = 0
            return 0
        }
        if isFinishing {
            fractionalCarry = 0
            return backlog
        }
        let safeDt = min(max(dt, 1.0 / 120.0), 0.10)
        let frameScale = safeDt * 60.0
        let ratePer60HzFrame = max(1.5, Double(backlog) / 6.0)
        let budget = ratePer60HzFrame * frameScale + fractionalCarry
        let step = min(backlog, Int(floor(budget)))
        fractionalCarry = max(0, budget - Double(step))
        return step
    }

    private static let thinkingTags = ["think", "thinking", "thought", "reasoning", "analysis", "internal"]

    /// 判断文本前缀是否存在未闭合的思考标签（若存在则不可在当前位置冻结前缀）
    public static func hasUnclosedThinkingTag(_ text: String) -> Bool {
        guard text.contains("<") else { return false }
        let lower = text.lowercased()
        for tag in thinkingTags {
            let openToken = "<\(tag)>"
            let closeToken = "</\(tag)>"
            guard let lastOpen = lower.range(of: openToken, options: .backwards) else { continue }
            if let lastClose = lower.range(of: closeToken, options: .backwards),
               lastClose.lowerBound > lastOpen.lowerBound {
                continue
            }
            return true
        }
        return false
    }

    /// 在不在代码块内、且无未闭合思考标签的最后一个空行（\n\n）处切分稳定前缀与活跃尾部
    public static func safeStableCleaningSplit(_ text: String) -> (stablePrefix: String, tail: String)? {
        guard text.contains("\n\n") else { return nil }
        var inFence = false
        var fenceChar: Character = "`"
        var lastSafeSplit: String.Index? = nil
        var lineStart = text.startIndex

        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let ch = trimmed.first ?? "`"
                if !inFence { inFence = true; fenceChar = ch }
                else if ch == fenceChar { inFence = false }
            } else if !inFence, trimmed.isEmpty, lineEnd < text.endIndex {
                let nextStart = text.index(after: lineEnd)
                if nextStart < text.endIndex {
                    lastSafeSplit = nextStart
                }
            }
            if lineEnd == text.endIndex { break }
            lineStart = text.index(after: lineEnd)
        }

        guard let splitIdx = lastSafeSplit, splitIdx > text.startIndex, splitIdx < text.endIndex else { return nil }
        let prefix = String(text[..<splitIdx])
        guard !hasUnclosedThinkingTag(prefix) else { return nil }
        return (prefix, String(text[splitIdx...]))
    }
}
