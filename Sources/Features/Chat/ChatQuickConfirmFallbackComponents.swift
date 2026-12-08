import SwiftUI

// MARK: - 客户端兜底快捷确认胶囊（纯本地、0 延迟、防漏弹选择按钮）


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
