import SwiftUI

// MARK: - 顶部固定待确认按钮条（常驻置顶 + 推荐主选项一键确认 + 展开全部选项 + 点击标题平滑定位）

public struct LunaPinnedWidgetOverlayBar: View {
    public let targets: [LunaPendingConfirmationTarget]
    public let bot: LunaMausBot?
    public let currentThreadId: String?
    public let onLocate: (LunaPendingConfirmationTarget) -> Void
    public var onDismissBanner: (() -> Void)? = nil

    @State private var selectedIndex: Int = 0
    @State private var lastLocatedTargetId: String? = nil
    @State private var isExpanded: Bool = false
    @State private var isQuickSubmitting: Bool = false
    @State private var quickErrorNotice: String? = nil

    public init(
        targets: [LunaPendingConfirmationTarget],
        bot: LunaMausBot? = nil,
        currentThreadId: String? = nil,
        onLocate: @escaping (LunaPendingConfirmationTarget) -> Void,
        onDismissBanner: (() -> Void)? = nil
    ) {
        self.targets = targets
        self.bot = bot
        self.currentThreadId = currentThreadId
        self.onLocate = onLocate
        self.onDismissBanner = onDismissBanner
    }

    public init(
        pendingWidgets: [LunaMausMessage],
        bot: LunaMausBot? = nil,
        currentThreadId: String? = nil,
        onLocate: @escaping (LunaMausMessage) -> Void,
        onDismissBanner: (() -> Void)? = nil
    ) {
        self.targets = pendingWidgets.map {
            LunaPendingConfirmationTarget(threadId: currentThreadId ?? "", threadTitle: nil, message: $0, isCurrentThread: true)
        }
        self.bot = bot
        self.currentThreadId = currentThreadId
        self.onLocate = { target in onLocate(target.message) }
        self.onDismissBanner = onDismissBanner
    }

    private var safeIndex: Int {
        guard !targets.isEmpty else { return 0 }
        return min(max(0, selectedIndex), targets.count - 1)
    }

    private var activeTarget: LunaPendingConfirmationTarget? {
        guard !targets.isEmpty else { return nil }
        return targets[safeIndex]
    }

    private func resolvedThreadId(for target: LunaPendingConfirmationTarget) -> String {
        if !target.threadId.isEmpty { return target.threadId }
        if let currentThreadId, !currentThreadId.isEmpty { return currentThreadId }
        return bot?.activeThreadId ?? ""
    }

    private func summaryTitle(for target: LunaPendingConfirmationTarget) -> String {
        let cardTitle = target.message.widget?.root?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? target.message.widget?.root?.firstReadableText?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        if !target.isCurrentThread {
            let threadName = (target.threadTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !threadName.isEmpty {
                return cardTitle.isEmpty ? "「\(threadName)」有待确认" : "「\(threadName)」\(cardTitle)"
            }
            return cardTitle.isEmpty ? "其他话题有待确认" : "其他话题 · \(cardTitle)"
        }
        if !cardTitle.isEmpty { return cardTitle }
        return targets.count > 1 ? "有 \(targets.count) 项待确认" : "有一项需要你确认"
    }

    private func submitQuickAction(_ quick: LunaWidgetNode.RecommendedQuickAction, for target: LunaPendingConfirmationTarget) {
        guard !isQuickSubmitting, let bot else { return }
        if quick.requiresUserInputFirst {
            LunaHaptics.selection()
            withAnimation(LunaMotion.snappy) { isExpanded = true }
            return
        }
        quickErrorNotice = nil
        LunaHaptics.selection()

        let msg = target.message
        let root = msg.widget?.root
        let allowed = root?.fieldNamesInScope(for: quick.ref) ?? []
        let initial = root?.collectInitialFieldValues() ?? [:]
        var scopedValues: [String: LunaWidgetFieldValue] = [:]
        for name in allowed {
            if let val = initial[name] { scopedValues[name] = val }
        }

        let targetTid = resolvedThreadId(for: target)
        isQuickSubmitting = true
        Task {
            let result = await LunaMausBotStore.shared.submitWidgetAction(
                to: bot,
                threadId: targetTid,
                messageId: msg.id,
                ref: quick.ref,
                label: quick.label,
                rev: msg.widget?.rev,
                values: scopedValues,
                other: [:],
                extraNote: nil,
                recordedNote: nil
            )
            isQuickSubmitting = false
            if result.ok {
                LunaHaptics.success()
                quickErrorNotice = nil
                withAnimation(LunaMotion.snappy) { isExpanded = false }
            } else {
                quickErrorNotice = result.errorMessage ?? "提交失败，点「⋯」可展开重试"
            }
        }
    }

    private func triggerLocateTap() {
        guard !targets.isEmpty else { return }
        LunaHaptics.selection()
        let chosen = targets[safeIndex]
        lastLocatedTargetId = chosen.id
        onLocate(chosen)
    }

    private func stepTarget(delta: Int) {
        guard targets.count > 1 else { return }
        LunaHaptics.selection()
        quickErrorNotice = nil
        let nextIdx = (safeIndex + delta + targets.count) % targets.count
        selectedIndex = nextIdx
        let chosen = targets[nextIdx]
        lastLocatedTargetId = chosen.id
        if !isExpanded {
            onLocate(chosen)
        }
    }

    @ViewBuilder
    private var multiCardSwitcher: some View {
        if targets.count > 1 {
            HStack(spacing: 0) {
                Button {
                    stepTarget(delta: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一项待确认")

                Text("\(safeIndex + 1)/\(targets.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 2)

                Button {
                    stepTarget(delta: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一项待确认")
            }
            .padding(.horizontal, 2)
            .background(LunaColors.surfaceElevated, in: Capsule())
        }
    }

    public var body: some View {
        if let active = activeTarget {
            let quickAction = active.message.widget?.root?.recommendedQuickAction
            let canDirectConfirm = active.isCurrentThread && bot != nil
            VStack(spacing: 0) {
                VStack(spacing: isExpanded ? 8 : 4) {
                    HStack(spacing: 6) {
                        Button {
                            triggerLocateTap()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(LunaColors.accent)
                                    .frame(width: 7, height: 7)

                                Text(summaryTitle(for: active))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("定位到待确认的选择卡片：\(summaryTitle(for: active))")

                        multiCardSwitcher

                        if canDirectConfirm, let quick = quickAction, !isExpanded {
                            Button {
                                submitQuickAction(quick, for: active)
                            } label: {
                                HStack(spacing: 4) {
                                    if isQuickSubmitting {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    Text(quick.label)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(minHeight: 28)
                                .frame(maxWidth: 148)
                                .background(LunaColors.accent, in: Capsule())
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            .disabled(isQuickSubmitting)
                            .layoutPriority(1)
                            .accessibilityLabel("一键确认：\(quick.label)")
                        } else if !canDirectConfirm {
                            Button {
                                triggerLocateTap()
                            } label: {
                                HStack(spacing: 3) {
                                    Text(active.isCurrentThread ? "去选择" : "去切换")
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: active.isCurrentThread ? "arrow.down.circle.fill" : "arrow.right.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(LunaColors.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .layoutPriority(1)
                        }

                        if canDirectConfirm {
                            Button {
                                LunaHaptics.selection()
                                withAnimation(LunaMotion.snappy) { isExpanded.toggle() }
                            } label: {
                                Group {
                                    if isExpanded {
                                        HStack(spacing: 3) {
                                            Text("收起").font(.caption2.weight(.semibold))
                                            Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                                        }
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(LunaColors.surfaceElevated, in: Capsule())
                                    } else {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .frame(width: 28, height: 28)
                                            .background(LunaColors.surfaceElevated, in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isExpanded ? "收起选择卡片" : "展开全部选项")
                            .help(isExpanded ? "收起为单行确认栏" : "展开查看全部选项与备注")
                        }

                        if let onDismissBanner {
                            Button {
                                LunaHaptics.light()
                                quickErrorNotice = nil
                                withAnimation(LunaMotion.snappy) {
                                    isExpanded = false
                                    onDismissBanner()
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .frame(width: 26, height: 26)
                                    .background(LunaColors.surfaceElevated, in: Circle())
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("暂时隐藏顶部确认条")
                            .help("暂时隐藏顶部确认条（原文下方的选择框仍会保留）")
                        }
                    }

                    if !isExpanded, let quickErrorNotice, !quickErrorNotice.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.danger)
                            Text(quickErrorNotice)
                                .font(.caption2)
                                .foregroundStyle(LunaColors.danger)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                    }

                    if isExpanded, let bot {
                        ScrollView(.vertical, showsIndicators: true) {
                            LunaWidgetCardView(
                                message: active.message,
                                bot: bot,
                                threadId: resolvedThreadId(for: active),
                                compact: true
                            )
                            .id(active.message.id)
                        }
                        .frame(maxHeight: 200)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .lunaReadableWidth(860)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Divider().overlay(LunaColors.separator)
            }
            .background(LunaColors.surfacePrimary.opacity(0.96))
            .onAppear {
                selectedIndex = max(0, targets.count - 1)
                lastLocatedTargetId = nil
                isExpanded = false
                quickErrorNotice = nil
            }
            .onChange(of: targets.map(\.id)) { oldIds, newIds in
                quickErrorNotice = nil
                if newIds.count > oldIds.count {
                    selectedIndex = newIds.count - 1
                    lastLocatedTargetId = nil
                    isExpanded = false
                } else if selectedIndex >= newIds.count {
                    selectedIndex = max(0, newIds.count - 1)
                    if newIds.isEmpty { isExpanded = false }
                }
                if let lastId = lastLocatedTargetId, !newIds.contains(lastId) {
                    lastLocatedTargetId = nil
                }
            }
        }
    }
}

// MARK: - 紧凑流式自动换行布局（胶囊选项按钮专用）

struct LunaCompactFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
            if currentX > 0 && currentX + horizontalSpacing + size.width > maxWidth {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            if currentX > 0 { currentX += horizontalSpacing }
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, currentX)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > 0 && currentX + horizontalSpacing + size.width > maxWidth {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            if currentX > 0 { currentX += horizontalSpacing }
            subview.place(
                at: CGPoint(x: bounds.minX + currentX, y: bounds.minY + currentY),
                proposal: ProposedViewSize(width: min(size.width, maxWidth), height: size.height)
            )
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}
