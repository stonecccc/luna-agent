import SwiftUI

// MARK: - 成员钻取抽屉 / 宽屏右栏面板（「工作进展」与「完整对话」双分段切换，零重复输入框）

struct CollabMemberDrilldownSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case progress = "工作进展"
        case fullChat = "完整对话"
        var id: String { rawValue }
    }

    let snapshot: CollabMemberActivitySnapshot
    let store: LunaCollabSessionStore
    let isEmbeddedInSplitPane: Bool
    let onOpenSingleChat: (LunaMausUnifiedBoardItem) -> Void
    let onOpenArtifact: (LunaCollabArtifactItem) -> Void
    let onSendDirectMessage: (LunaCollabMember) -> Void

    private var maus = LunaMausBotStore.shared

    @State private var selectedTab: Tab = .progress
    @State private var isLoadingFullChat = false
    @State private var fullChatLoadedOnce = false

    private var member: LunaCollabMember { snapshot.member }
    private var resolvedBot: LunaMausBot? { store.resolveBot(for: member) }

    /// 完整对话数据源：优先展示该 threadId 全量加载的消息，未拉完时 0ms 兜底展示缓存中的该成员摘要消息
    private var fullChatMessages: [LunaMausMessage] {
        if !member.threadId.isEmpty,
           let cached = maus.messagesByThread[member.threadId],
           !cached.isEmpty {
            return LunaWorkNoiseFilter.filterChatDisplayMessages(cached).visible
        }
        return store.entries
            .filter { $0.threadId == member.threadId || $0.memberFilterKey == member.filterKey }
            .map(\.message)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Picker("查看方式", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .onChange(of: selectedTab) { _, next in
                LunaHaptics.selection()
                if next == .fullChat && !fullChatLoadedOnce {
                    Task { await loadFullConversation() }
                }
            }

            Divider().opacity(0.45)

            ScrollView(.vertical) {
                if selectedTab == .progress {
                    progressContent
                        .padding(16)
                } else {
                    fullChatContent
                        .padding(16)
                }
            }

            // 底部单一轻按钮（非输入框，点击收起抽屉并自动展开主屏 @对应成员 输入栏）
            VStack(spacing: 0) {
                Divider().opacity(0.45)
                Button {
                    LunaHaptics.selection()
                    onSendDirectMessage(member)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left.and.text.bubble.right.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("单独给 \(member.shortName) 传句话")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(LunaColors.accent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(LunaColors.background)
        }
        .background(LunaColors.background)
        .onChange(of: snapshot.id) { _, _ in
            fullChatLoadedOnce = false
            if selectedTab == .fullChat {
                Task { await loadFullConversation() }
            }
        }
    }

    // MARK: - 顶栏（头像 + 名称 + 完整分工 + 右上角进入单聊）

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                if let bot = resolvedBot {
                    LunaMausBotAvatar(bot: bot, size: 30)
                } else {
                    Circle()
                        .fill(member.state.color.opacity(0.16))
                        .frame(width: 30, height: 30)
                        .overlay(
                            Text(String(member.shortName.prefix(1)))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(member.state.color)
                        )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(member.botName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Text(statusSubtitle)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let item = member.boardItem {
                    Button {
                        LunaHaptics.selection()
                        onOpenSingleChat(item)
                    } label: {
                        HStack(spacing: 3) {
                            Text("进入单聊")
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("进入\(member.botName)独立单聊页")
                }
            }

            Text(snapshot.cleanTaskTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, isEmbeddedInSplitPane ? 14 : 18)
        .padding(.bottom, 10)
    }

    private var statusSubtitle: String {
        switch member.state {
        case .working:
            return snapshot.elapsedLabel.map { "干活中 · \($0)" } ?? "干活中"
        case .done:
            return "已完成"
        case .blocked:
            return "等你拍板"
        case .interrupted:
            return "中途停了"
        case .idle:
            return snapshot.waitingUpstreamShortName.map { "等 \($0) 交接" } ?? "待开工"
        }
    }

    // MARK: - 分段 1：工作进展（人话步骤轴 + 结论 + 产出文件）

    private var progressContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 当前实时动作块
            VStack(alignment: .leading, spacing: 6) {
                Text(member.state == .working ? "正在做" : "当前状态")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LunaColors.secondaryText)

                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(member.state.color)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                    Text(snapshot.liveActionText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(LunaColors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lunaCardSurface(cornerRadius: 16, isElevated: false)
            }

            // 结论摘要（若已有）
            if let conclusion = snapshot.conclusionText, !conclusion.isEmpty, conclusion != snapshot.liveActionText {
                VStack(alignment: .leading, spacing: 6) {
                    Text("阶段结论")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                    Text(conclusion)
                        .font(.system(size: 14))
                        .foregroundStyle(LunaColors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lunaCardSurface(cornerRadius: 16, isElevated: false)
                }
            }

            // 最近人话步骤时间轴（最多 12 步）
            if !snapshot.recentSteps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最近步骤")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(snapshot.recentSteps) { step in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle.inset.filled")
                                    .font(.system(size: 13))
                                    .foregroundStyle(step.isDone ? LunaColors.success : LunaColors.accent)
                                    .padding(.top, 2)

                                if let time = step.timeLabel, !time.isEmpty {
                                    Text(time)
                                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                                        .foregroundStyle(LunaColors.tertiaryText)
                                        .padding(.top, 1)
                                }

                                Text(step.title)
                                    .font(.system(size: 13))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lunaCardSurface(cornerRadius: 16, isElevated: false)
                }
            }

            // 该成员产出的交付物
            if !snapshot.deliverables.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("已产出成果")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)

                    VStack(spacing: 8) {
                        ForEach(snapshot.deliverables) { item in
                            let kind = CollabDeliverableKind.detect(from: item)
                            Button {
                                LunaHaptics.selection()
                                onOpenArtifact(item)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: kind.symbolName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(LunaColors.accent)
                                    Text(item.resolvedTitle)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(LunaColors.tertiaryText)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .lunaCardSurface(cornerRadius: 14, isElevated: false)
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                        }
                    }
                }
            }
        }
    }

    // MARK: - 分段 2：完整对话（0ms 即显缓存 + 异步补拉全量消息）

    private var fullChatContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isLoadingFullChat && fullChatMessages.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在拉取完整对话记录…")
                        .font(.system(size: 13))
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 28)
            } else if fullChatMessages.isEmpty {
                Text("这位同事还没有对外发言记录")
                    .font(.system(size: 13))
                    .foregroundStyle(LunaColors.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
            } else {
                if isLoadingFullChat {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在同步最新对话…")
                            .font(.system(size: 11))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                }

                ForEach(fullChatMessages) { msg in
                    drilldownMessageRow(msg)
                }
            }
        }
    }

    @ViewBuilder
    private func drilldownMessageRow(_ msg: LunaMausMessage) -> some View {
        let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
        let mdSplit = LunaMarkdownLinkExtractor.extract(fromText: extracted.cleanText, files: extracted.files)
        let renderedText = extracted.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
            if msg.isWidget, let bot = resolvedBot {
                LunaWidgetCardView(
                    message: msg,
                    bot: bot,
                    threadId: member.threadId.isEmpty ? bot.activeThreadId : member.threadId,
                    compact: true,
                    isHighlighted: false
                )
            } else {
                if !extracted.images.isEmpty {
                    LunaChatBubbleImagesView(images: extracted.images)
                }
                if !mdSplit.otherFiles.isEmpty {
                    LunaChatBubbleFilesView(files: mdSplit.otherFiles).equatable()
                }
                if !renderedText.isEmpty {
                    let segments = LunaMarkdownView.parseSegments(renderedText, isStreaming: false)
                    let allTextBlocks: [LunaRichBlock] = segments.flatMap { seg -> [LunaRichBlock] in
                        if case .text(_, let blocks) = seg { return blocks }
                        return []
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        if !allTextBlocks.isEmpty {
                            LunaMarkdownView(blocks: allTextBlocks, isUser: msg.isUser, isStreaming: false)
                        } else {
                            Text(renderedText)
                                .font(.system(size: 14))
                                .foregroundStyle(msg.isUser ? .white : LunaColors.primaryText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        msg.isUser ? AnyShapeStyle(LunaColors.accent) : AnyShapeStyle(LunaColors.surfacePrimary),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(msg.isUser ? Color.clear : LunaColors.separator, lineWidth: 0.5)
                    )
                }
                if !mdSplit.markdownDocs.isEmpty {
                    LunaInlineMarkdownPreviewStrip(documents: mdSplit.markdownDocs, isStreamingParent: false).equatable()
                }
            }
            let copyText = LunaMessageShareableContentBuilder.build(
                renderedText: renderedText,
                images: extracted.images,
                markdownDocs: mdSplit.markdownDocs,
                files: mdSplit.otherFiles,
                widgetSummary: msg.widget?.root?.firstReadableText
            )
            if !copyText.isEmpty {
                HStack(spacing: 8) {
                    if msg.isUser { Spacer(minLength: 12) }
                    Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(LunaColors.tertiaryText)
                    LunaMessageQuickCopyButton(textToCopy: copyText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: msg.isUser ? .trailing : .leading)
    }

    private func loadFullConversation() async {
        guard !member.threadId.isEmpty else { return }
        isLoadingFullChat = true
        defer {
            isLoadingFullChat = false
            fullChatLoadedOnce = true
        }
        await maus.loadMessages(threadId: member.threadId, limit: 80)
        await maus.loadJob(threadId: member.threadId)
    }
}
