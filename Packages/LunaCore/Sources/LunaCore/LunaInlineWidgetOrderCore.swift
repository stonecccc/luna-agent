import Foundation

/// 跨平台可单测的内联交互卡片与正文锚定布局模型（纯算法核心，零 SwiftUI/UIKit 依赖）。
/// 目标：保证交互卡片（Widget）在流式输出、封口过渡、以及历史拉取合并全周期内，
/// 始终稳定锚定在对应助手回复正文的「正下方」，绝不出现「先在文字上方、再跳到下方」的上下翻转。
public struct LunaInlineWidgetMessageStub: Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let isCompaction: Bool
    public let isWidget: Bool
    public let isAttachableWidget: Bool
    public let isPureAttachment: Bool
    public let turnId: String
    public let atMs: Double?
    public let widgetDeduplicationKey: String
    public let widgetRevision: Int

    public init(
        id: String,
        isUser: Bool = false,
        isCompaction: Bool = false,
        isWidget: Bool = false,
        isAttachableWidget: Bool = false,
        isPureAttachment: Bool = false,
        turnId: String = "",
        atMs: Double? = nil,
        widgetDeduplicationKey: String = "",
        widgetRevision: Int = -1
    ) {
        self.id = id
        self.isUser = isUser
        self.isCompaction = isCompaction
        self.isWidget = isWidget
        self.isAttachableWidget = isAttachableWidget
        self.isPureAttachment = isPureAttachment
        self.turnId = turnId
        self.atMs = atMs
        self.widgetDeduplicationKey = widgetDeduplicationKey.isEmpty ? id : widgetDeduplicationKey
        self.widgetRevision = widgetRevision
    }
}

public struct LunaInlineWidgetRowPlan: Equatable, Sendable {
    public let messageIndex: Int
    public var attachedWidgetIndices: [Int]
    public var attachedMediaIndices: [Int]
    public let includeSelfWidget: Bool

    public init(
        messageIndex: Int,
        attachedWidgetIndices: [Int] = [],
        attachedMediaIndices: [Int] = [],
        includeSelfWidget: Bool = false
    ) {
        self.messageIndex = messageIndex
        self.attachedWidgetIndices = attachedWidgetIndices
        self.attachedMediaIndices = attachedMediaIndices
        self.includeSelfWidget = includeSelfWidget
    }
}

public struct LunaActiveStreamWidgetPartitionPlan: Equatable, Sendable {
    public let rows: [LunaInlineWidgetRowPlan]
    public let trailingWidgetIndices: [Int]

    public init(rows: [LunaInlineWidgetRowPlan], trailingWidgetIndices: [Int]) {
        self.rows = rows
        self.trailingWidgetIndices = trailingWidgetIndices
    }
}

public enum LunaInlineWidgetOrderCore {
    /// 将同一回合或同一段连续机器人回复中的纯交互卡片锚定到对应助手正文气泡正下方，
    /// 并将同回合纯附件消息归并到正文宿主上方；同时按 widgetDeduplicationKey 全局去重（保留最高 rev）。
    public static func arrange(_ items: [LunaInlineWidgetMessageStub]) -> [LunaInlineWidgetRowPlan] {
        guard !items.isEmpty else { return [] }

        var winningWidgetIndexByKey: [String: Int] = [:]
        for i in items.indices where items[i].isWidget {
            let key = items[i].widgetDeduplicationKey
            if let prevIdx = winningWidgetIndexByKey[key] {
                if items[i].widgetRevision >= items[prevIdx].widgetRevision {
                    winningWidgetIndexByKey[key] = i
                }
            } else {
                winningWidgetIndexByKey[key] = i
            }
        }

        var duplicateWidgetIndices = Set<Int>()
        for i in items.indices where items[i].isWidget {
            let key = items[i].widgetDeduplicationKey
            if let winner = winningWidgetIndexByKey[key], winner != i {
                duplicateWidgetIndices.insert(i)
            }
        }

        var attachedWidgetsByHostIndex: [Int: [Int]] = [:]
        var attachedMediaByHostIndex: [Int: [Int]] = [:]
        var consumedIndices = Set<Int>()

        for dupIdx in duplicateWidgetIndices where items[dupIdx].isAttachableWidget {
            consumedIndices.insert(dupIdx)
        }

        var idx = 0
        while idx < items.count {
            if items[idx].isUser || items[idx].isCompaction {
                idx += 1
                continue
            }

            let blockStart = idx
            while idx < items.count && !items[idx].isUser && !items[idx].isCompaction {
                idx += 1
            }
            let blockEnd = idx

            let textHostIndices = (blockStart..<blockEnd).filter {
                !consumedIndices.contains($0) && !items[$0].isAttachableWidget && !items[$0].isPureAttachment
            }

            for mIdx in blockStart..<blockEnd where !consumedIndices.contains(mIdx) && items[mIdx].isPureAttachment {
                let mediaTurn = items[mIdx].turnId
                let targetHost: Int? = {
                    if !mediaTurn.isEmpty,
                       let sameTurnHost = textHostIndices.last(where: { items[$0].turnId == mediaTurn }) {
                        return sameTurnHost
                    }
                    if mediaTurn.isEmpty,
                       let afterHost = textHostIndices.first(where: { $0 > mIdx }) {
                        return afterHost
                    }
                    return nil
                }()
                if let hostIdx = targetHost {
                    attachedMediaByHostIndex[hostIdx, default: []].append(mIdx)
                    consumedIndices.insert(mIdx)
                }
            }

            let widgetHostIndices = (blockStart..<blockEnd).filter {
                !items[$0].isAttachableWidget && !consumedIndices.contains($0)
            }
            guard !widgetHostIndices.isEmpty else { continue }

            for wIdx in blockStart..<blockEnd where !consumedIndices.contains(wIdx) && items[wIdx].isAttachableWidget {
                let widgetTurn = items[wIdx].turnId
                func turnCompatible(_ hostIdx: Int) -> Bool {
                    let hostTurn = items[hostIdx].turnId
                    return widgetTurn.isEmpty || hostTurn.isEmpty || widgetTurn == hostTurn
                }

                let targetHostIndex: Int? = {
                    // 1. 优先匹配同 turnId 的最后一条机器人原文消息（确保结果在上 -> 按钮紧跟在下）
                    if !widgetTurn.isEmpty,
                       let sameTurnHost = widgetHostIndices.last(where: { items[$0].turnId == widgetTurn }) {
                        return sameTurnHost
                    }
                    // 2. 其次匹配紧随其后的第一条兼容原文消息（先调 show_widget，再输出本轮正文）
                    if let afterHost = widgetHostIndices.first(where: { $0 > wIdx && turnCompatible($0) }) {
                        return afterHost
                    }
                    // 3. 再次匹配紧挨在前面的最近一条兼容原文消息
                    if let beforeHost = widgetHostIndices.last(where: { $0 < wIdx && turnCompatible($0) }) {
                        return beforeHost
                    }
                    return nil
                }()

                if let hostIdx = targetHostIndex {
                    let dedupKey = items[wIdx].widgetDeduplicationKey
                    var list = attachedWidgetsByHostIndex[hostIdx, default: []]
                    list.removeAll { items[$0].widgetDeduplicationKey == dedupKey }
                    list.append(wIdx)
                    attachedWidgetsByHostIndex[hostIdx] = list
                    consumedIndices.insert(wIdx)
                }
            }
        }

        var rows: [LunaInlineWidgetRowPlan] = []
        rows.reserveCapacity(items.count - consumedIndices.count)
        var emittedWidgetKeys = Set<String>()

        for i in items.indices {
            if consumedIndices.contains(i) { continue }
            var attached: [Int] = []
            for wIdx in (attachedWidgetsByHostIndex[i] ?? []) {
                let key = items[wIdx].widgetDeduplicationKey
                if emittedWidgetKeys.insert(key).inserted {
                    attached.append(wIdx)
                }
            }
            let media = attachedMediaByHostIndex[i] ?? []
            var includeSelfWidget = false
            if items[i].isWidget && !items[i].isAttachableWidget && !duplicateWidgetIndices.contains(i) {
                let selfKey = items[i].widgetDeduplicationKey
                if emittedWidgetKeys.insert(selfKey).inserted {
                    includeSelfWidget = true
                }
            } else if items[i].isWidget && items[i].isAttachableWidget {
                let selfKey = items[i].widgetDeduplicationKey
                guard emittedWidgetKeys.insert(selfKey).inserted else { continue }
            }
            rows.append(
                LunaInlineWidgetRowPlan(
                    messageIndex: i,
                    attachedWidgetIndices: attached,
                    attachedMediaIndices: media,
                    includeSelfWidget: includeSelfWidget
                )
            )
        }
        return rows
    }

    /// 当尾流式气泡（activeStreamBubble）正在输出可见文字时，将当前末尾助手块中属于本轮流式回合的纯交互卡片
    /// 从 `rows` 中剥离到 `trailingWidgetIndices`，固定锚定在活跃流式气泡的正下方。
    /// 这样流式期间（文字在上 -> 按钮在下）、封口瞬间（文字在上 -> 按钮在下）、历史合并后（文字在上 -> 按钮在下）
    /// 三阶段位置完全一致，彻底杜绝按钮在文字上下反复跳动。
    public static func partitionForActiveStream(
        items: [LunaInlineWidgetMessageStub],
        rows: [LunaInlineWidgetRowPlan],
        activeStreamTurnId: String?,
        activeStreamStartedAtMs: Double?,
        isActiveStreamVisible: Bool
    ) -> LunaActiveStreamWidgetPartitionPlan {
        guard isActiveStreamVisible, !rows.isEmpty else {
            return LunaActiveStreamWidgetPartitionPlan(rows: rows, trailingWidgetIndices: [])
        }

        let cleanStreamTurn = activeStreamTurnId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let streamStartMs = (activeStreamStartedAtMs ?? 0) > 0 ? activeStreamStartedAtMs! : nil

        // 仅检视最后一条用户/压缩分隔之后的当前连续助手回复块，绝不误动更早历史回合的卡片
        let tailBlockRowStart: Int = {
            if let lastBoundary = rows.lastIndex(where: {
                let item = items[$0.messageIndex]
                return item.isUser || item.isCompaction
            }) {
                return lastBoundary + 1
            }
            return 0
        }()
        guard tailBlockRowStart < rows.count else {
            return LunaActiveStreamWidgetPartitionPlan(rows: rows, trailingWidgetIndices: [])
        }

        // 记录尾块中最后一条非纯卡片正文消息的 row 位置（用于无 turnId 时判断纯卡片是否位于块尾）
        let lastNonPureWidgetRowIndex = (tailBlockRowStart..<rows.count).last { rIdx in
            !items[rows[rIdx].messageIndex].isAttachableWidget
        }

        func shouldMoveWidgetToActiveStream(
            widgetIndex: Int,
            rowIndex: Int,
            isStandaloneWidgetRow: Bool,
            hostMessageIndex: Int?
        ) -> Bool {
            let widget = items[widgetIndex]
            guard widget.isAttachableWidget else { return false }

            // 规则 1：有明确 turnId 且与当前活跃流式回合一致 -> 必然归属到流式正文下方
            if !cleanStreamTurn.isEmpty, !widget.turnId.isEmpty {
                return widget.turnId == cleanStreamTurn
            }

            // 规则 2：独立纯卡片行（尚无宿主正文），且位于尾块中最后一条正文之后 -> 紧跟其后的正文正是当前流式气泡
            if isStandaloneWidgetRow {
                if let lastHostRow = lastNonPureWidgetRowIndex {
                    return rowIndex > lastHostRow
                }
                return true
            }

            // 规则 3：卡片已暂挂在某个宿主行下方，但流式气泡或卡片缺少 turnId：
            // 仅当卡片时间非常贴近流式发起时间（±15s 内），且宿主消息明显更早（跨轮前一条消息）时才迁到流式正文下方
            if let hostIdx = hostMessageIndex,
               let streamStartMs,
               let wAt = widget.atMs,
               wAt >= streamStartMs - 15_000 {
                let host = items[hostIdx]
                if !cleanStreamTurn.isEmpty && !host.turnId.isEmpty && host.turnId != cleanStreamTurn {
                    return true
                }
                if let hAt = host.atMs, hAt < wAt - 15_000 {
                    return true
                }
            }

            return false
        }

        var nextRows: [LunaInlineWidgetRowPlan] = []
        nextRows.reserveCapacity(rows.count)
        var trailing: [Int] = []
        var seenTrailingKeys = Set<String>()

        for rIdx in rows.indices {
            if rIdx < tailBlockRowStart {
                nextRows.append(rows[rIdx])
                continue
            }
            var row = rows[rIdx]
            let msgItem = items[row.messageIndex]

            if msgItem.isAttachableWidget {
                if shouldMoveWidgetToActiveStream(
                    widgetIndex: row.messageIndex,
                    rowIndex: rIdx,
                    isStandaloneWidgetRow: true,
                    hostMessageIndex: nil
                ) {
                    let key = msgItem.widgetDeduplicationKey
                    if seenTrailingKeys.insert(key).inserted {
                        trailing.append(row.messageIndex)
                    }
                    continue
                }
                nextRows.append(row)
                continue
            }

            if !row.attachedWidgetIndices.isEmpty {
                var keptAttached: [Int] = []
                keptAttached.reserveCapacity(row.attachedWidgetIndices.count)
                for wIdx in row.attachedWidgetIndices {
                    if shouldMoveWidgetToActiveStream(
                        widgetIndex: wIdx,
                        rowIndex: rIdx,
                        isStandaloneWidgetRow: false,
                        hostMessageIndex: row.messageIndex
                    ) {
                        let key = items[wIdx].widgetDeduplicationKey
                        if seenTrailingKeys.insert(key).inserted {
                            trailing.append(wIdx)
                        }
                    } else {
                        keptAttached.append(wIdx)
                    }
                }
                row.attachedWidgetIndices = keptAttached
            }
            nextRows.append(row)
        }

        return LunaActiveStreamWidgetPartitionPlan(rows: nextRows, trailingWidgetIndices: trailing)
    }
}
