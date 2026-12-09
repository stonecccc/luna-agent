#if os(macOS)
import SwiftUI

// MARK: - 出版级对话消息行（用户无描边气泡 + AI 全宽无蓝竖条文档流 + Hover 才现操作栏）

struct MacMessageRowView: View {
    let message: LunaMausMessage
    let attachedWidgets: [LunaMausMessage]
    let attachedMediaMessages: [LunaMausMessage]
    let bot: LunaMausBot
    let botDisplayName: String
    let threadId: String
    let allowPureEnglish: Bool
    let highlightedWidgetId: String?
    let supersededWidgetIds: Set<String>
    let isCopied: Bool
    let fontScale: Double
    let onCopy: () -> Void
    let onQuote: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var extractedAttachments: (cleanText: String, images: [LunaChatAttachmentItem], files: [LunaChatAttachmentItem]) {
        let base = LunaMessageAttachmentsExtractor.extract(from: message)
        guard !attachedMediaMessages.isEmpty else { return base }
        var images: [LunaChatAttachmentItem] = []
        var files: [LunaChatAttachmentItem] = []
        var seenImg = Set<String>()
        var seenFile = Set<String>()
        for mediaMsg in attachedMediaMessages {
            let ex = LunaMessageAttachmentsExtractor.extract(from: mediaMsg)
            for img in ex.images where seenImg.insert(img.id).inserted { images.append(img) }
            for f in ex.files where seenFile.insert(f.id).inserted { files.append(f) }
        }
        for img in base.images where seenImg.insert(img.id).inserted { images.append(img) }
        for f in base.files where seenFile.insert(f.id).inserted { files.append(f) }
        return (base.cleanText, images, files)
    }

    private var effectiveWidgets: [LunaMausMessage] {
        var raw = attachedWidgets
        if message.isWidget && !raw.contains(where: { $0.effectiveWidgetDeduplicationKey == message.effectiveWidgetDeduplicationKey }) {
            raw.insert(message, at: 0)
        }
        var seen = Set<String>()
        return raw.filter { seen.insert($0.effectiveWidgetDeduplicationKey).inserted }
    }

    private var isPureWidgetMessage: Bool {
        message.isWidget
            && imageAttachments.isEmpty
            && otherAttachments.isEmpty
            && ((message.kind ?? "").lowercased() == "widget" || !hasText)
    }

    private var cleanedText: String {
        let base = extractedAttachments.cleanText
        if message.isUser {
            return base
        }
        return LunaWorkNoiseFilter.cleanAssistantDisplayText(
            base,
            isStreaming: message.id.hasPrefix("stream-"),
            allowPureEnglish: allowPureEnglish
        )
    }

    private var hasText: Bool {
        !cleanedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var formattedTime: String {
        guard let ts = message.at, ts > 0 else { return "" }
        let seconds = ts > 10_000_000_000 ? ts / 1000.0 : ts
        let date = Date(timeIntervalSince1970: seconds)
        return Self.timeFormatter.string(from: date)
    }

    private var imageAttachments: [LunaChatAttachmentItem] {
        extractedAttachments.images
    }

    private var otherAttachments: [LunaChatAttachmentItem] {
        extractedAttachments.files
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        Group {
            if message.isUser {
                userMessageRow
            } else {
                assistantMessageRow
            }
        }
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.1)) {
                    isHovered = hovering
                }
            }
        }
    }

    // MARK: - 用户消息（右对齐，极净无描边气泡）

    private var userMessageRow: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !imageAttachments.isEmpty {
                LunaChatBubbleImagesView(images: imageAttachments)
                    .equatable()
            }
            if !otherAttachments.isEmpty {
                LunaChatBubbleFilesView(files: otherAttachments)
                    .equatable()
            }
            if hasText {
                Text(cleanedText)
                    .font(MacTypography.body)
                    .lineSpacing(5.5)
                    .foregroundStyle(MacNativeColors.label)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)
                    .background(
                        MacNativeColors.userBubbleFill(scheme),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .frame(maxWidth: 520, alignment: .trailing)
            }

            LunaOutboundStatusBadgeView(botId: bot.id, threadId: threadId, messageId: message.id)

            hoverActionBar(alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - AI 回复（左对齐，全宽 720pt 出版文档流，零蓝竖条）

    private var assistantMessageRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 18)
                Text(botDisplayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }

            if !imageAttachments.isEmpty {
                LunaChatBubbleImagesView(images: imageAttachments)
                    .equatable()
            }
            if !otherAttachments.isEmpty {
                LunaChatBubbleFilesView(files: otherAttachments)
                    .equatable()
            }

            if !isPureWidgetMessage && hasText {
                MacMarkdownView(
                    text: cleanedText,
                    isUser: false,
                    isStreaming: message.id.hasPrefix("stream-"),
                    fontScale: fontScale
                )
                .equatable()
            }

            if !effectiveWidgets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(effectiveWidgets) { widgetMsg in
                        LunaWidgetCardView(
                            message: widgetMsg,
                            bot: bot,
                            threadId: threadId,
                            compact: false,
                            isHighlighted: highlightedWidgetId == widgetMsg.id,
                            isSuperseded: supersededWidgetIds.contains(widgetMsg.id)
                        )
                        .id(LunaInlineWidgetLayout.widgetAnchorId(for: widgetMsg.id))
                    }
                }
                .padding(.top, 2)
            }

            hoverActionBar(alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 静默 Hover 操作栏（默认完全隐身，悬停 100ms 浮现）

    private func hoverActionBar(alignment: HorizontalAlignment) -> some View {
        HStack(spacing: 6) {
            if alignment == .trailing { Spacer(minLength: 0) }

            if hasText {
                Button(action: onCopy) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isCopied ? MacNativeColors.systemGreen : MacNativeColors.secondaryLabel)
                        .frame(width: 22, height: 22)
                        .macNativeHover(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .help(isCopied ? "已复制" : "复制内容")

                Button(action: onQuote) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .frame(width: 22, height: 22)
                        .macNativeHover(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .help("引用此消息")
            }

            if !formattedTime.isEmpty {
                Text(formattedTime)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
            }

            if alignment == .leading { Spacer(minLength: 0) }
        }
        .frame(height: 22)
        .opacity(isHovered || isCopied ? 1 : 0)
        .allowsHitTesting(isHovered || isCopied)
    }
}

// MARK: - 极简无框内联 AI 思考与进度行（彻底替代大圆角灰框卡片）

struct MacLiveActivityInlineView: View {
    let activity: LunaLiveTurnActivity
    let bot: LunaMausBot
    let botDisplayName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var isPulsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                MacCleanBotAvatar(bot: bot, fallbackName: botDisplayName, size: 18)
                Text(botDisplayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }

            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let elapsed = max(1, Int(context.date.timeIntervalSince(activity.startedAt)))
                HStack(spacing: 8) {
                    Circle()
                        .fill(activity.isFailed ? MacNativeColors.systemRed : Color.accentColor)
                        .frame(width: 7, height: 7)
                        .opacity(reduceMotion || activity.isFailed ? 1.0 : (isPulsing ? 0.35 : 1.0))
                        .animation(
                            reduceMotion || activity.isFailed
                                ? nil
                                : .easeInOut(duration: 1.1).repeatForever(autoreverses: true),
                            value: isPulsing
                        )

                    Text(activity.currentStatusText)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(activity.isFailed ? MacNativeColors.systemRed : MacNativeColors.secondaryLabel)
                        .lineLimit(1)

                    if !activity.isFailed {
                        Text("\(elapsed)s")
                            .font(MacTypography.metadata.monospacedDigit())
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }

                    if !activity.steps.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(isExpanded ? "收起步骤" : "查看进展步骤")
                    }

                    Spacer(minLength: 0)
                }
            }
            .onAppear { isPulsing = true }

            if isExpanded && !activity.steps.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.6))
                        .frame(width: 1.5)
                        .padding(.leading, 3)

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(activity.steps) { step in
                            HStack(spacing: 6) {
                                Image(systemName: step.isFailed ? "xmark.circle.fill" : (step.isDone ? "checkmark.circle.fill" : "circle.dotted"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(step.isFailed ? MacNativeColors.systemRed : (step.isDone ? MacNativeColors.systemGreen : MacNativeColors.tertiaryLabel))
                                Text(step.title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.leading, 4)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
