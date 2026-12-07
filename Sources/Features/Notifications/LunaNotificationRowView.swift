import SwiftUI

// MARK: - 单条通知行（严格 4 要素 + 平级双 .borderless 按钮防点击冲突 + Dynamic Type AX 自适应）

struct LunaNotificationRowView: View {
    let item: LunaNotificationItem
    let isInFlight: Bool
    let inlineFeedback: LunaNotificationCenterStore.InlineActionFeedback?
    let onOpenDetail: () -> Void
    let onPrimaryAction: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var maus = LunaMausBotStore.shared

    private var matchedBot: LunaMausBot? {
        guard let botId = item.sourceBotId, !botId.isEmpty else { return nil }
        return maus.bots.first(where: { $0.id == botId })
    }

    private var showsLeadingPriorityBar: Bool {
        item.priority == .needsDecision || item.priority == .alert
    }

    private var relativeTimeText: String {
        let diff = max(0, Date().timeIntervalSince(item.updatedAt))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
        return "\(Int(diff / 86400)) 天前"
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    leftDetailButton
                    primaryActionButton
                        .padding(.leading, 36)
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    leftDetailButton
                    primaryActionButton
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, showsLeadingPriorityBar ? 10 : 2)
        .padding(.trailing, 2)
        .overlay(alignment: .leading) {
            if showsLeadingPriorityBar {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(item.priority.tintColor)
                    .frame(width: 2.5)
                    .padding(.vertical, 4)
            }
        }
    }

    private var leftDetailButton: some View {
        Button(action: onOpenDetail) {
            HStack(alignment: .top, spacing: 10) {
                avatarView
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(item.isRead ? Color.clear : item.priority.tintColor)
                            .frame(width: 7, height: 7)

                        Text(item.sourceName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(1)

                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.tertiaryText)

                        Text(relativeTimeText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(LunaColors.tertiaryText)
                            .lineLimit(1)

                        if item.mergedCount > 1 {
                            Text("合并 \(item.mergedCount) 条")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(LunaColors.secondaryText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(LunaColors.surfaceElevated, in: Capsule())
                                .lineLimit(1)
                        }
                    }

                    Text(item.summary)
                        .font(item.isRead ? .subheadline : .subheadline.weight(.semibold))
                        .foregroundStyle(item.isRead ? LunaColors.secondaryText : LunaColors.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let fb = inlineFeedback {
                        HStack(spacing: 5) {
                            Image(systemName: fb.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(fb.isError ? LunaColors.danger : LunaColors.success)
                            Text(fb.message)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(fb.isError ? LunaColors.danger : LunaColors.success)
                                .lineLimit(2)
                        }
                        .padding(.top, 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private var avatarView: some View {
        if let bot = matchedBot {
            LunaMausBotAvatar(bot: bot, size: 28)
        } else {
            Image(systemName: item.sourceSymbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.priority.tintColor)
                .frame(width: 28, height: 28)
                .background(item.priority.tintColor.opacity(0.14), in: Circle())
        }
    }

    private var primaryActionButton: some View {
        let isProminent = (item.priority == .needsDecision || item.priority == .alert)
        let tint: Color = {
            switch item.priority {
            case .needsDecision: return LunaColors.accent
            case .alert: return LunaColors.danger
            case .deliverable: return LunaColors.accent
            case .general: return LunaColors.secondaryText
            }
        }()
        let buttonLabel: String = {
            if isInFlight { return "处理中…" }
            if let fb = inlineFeedback, fb.isError { return "重试" }
            return item.primaryActionTitle
        }()

        return Button(action: onPrimaryAction) {
            HStack(spacing: 4) {
                if isInFlight {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(isProminent ? .white : tint)
                }
                Text(buttonLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isProminent ? .white : tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .background(
                isProminent ? tint : tint.opacity(0.12),
                in: Capsule()
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isInFlight)
        .frame(minHeight: 44)
        .accessibilityLabel("\(item.sourceName)：\(buttonLabel)")
    }
}
