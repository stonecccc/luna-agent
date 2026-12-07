import SwiftUI

// MARK: - 行动导向通知中心主视图（4 级分区 + 3 段筛选 + 左滑归档 5 秒撤销 + 右滑标已读 + P3 页内详情）

public struct LunaNotificationCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var center = LunaNotificationCenterStore.shared
    private var maus = LunaMausBotStore.shared

    @State private var selectedFilter: LunaNotificationFilter
    @State private var showAllDeliverables = false
    @State private var showAllGeneral = false
    @State private var showPreferencesSheet = false
    @State private var inspectingPost: GroupBoardPost? = nil

    public init(initialFilter: LunaNotificationFilter = .all) {
        _selectedFilter = State(initialValue: initialFilter)
    }

    private var sections: [(priority: LunaNotificationPriority, items: [LunaNotificationItem])] {
        center.groupedSections(for: selectedFilter)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !maus.isConnected && maus.isConfigured {
                    offlineHintBanner
                }

                filterBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                    .background(LunaColors.groupedBackground)

                if sections.isEmpty {
                    emptyStateView
                } else {
                    notificationList
                }
            }
            .background(LunaColors.groupedBackground)
            .lunaReadableWidth(680)
            .navigationTitle("通知")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    if center.unreadCount > 0 {
                        Button("全部已读") {
                            LunaHaptics.success()
                            center.markAllRead()
                        }
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("notifications.markAllRead")
                    }

                    #if os(macOS)
                    Button {
                        Task { await center.refreshFromPullToRefresh() }
                    } label: {
                        if center.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(center.isRefreshing)
                    .accessibilityLabel("刷新通知")
                    #endif

                    Button {
                        LunaHaptics.selection()
                        showPreferencesSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("通知偏好")
                    .accessibilityIdentifier("notifications.openPreferences")
                }

                #if os(iOS)
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                #endif
            }
            .overlay(alignment: .bottom) {
                if let toast = center.activeUndoToast {
                    undoToastBar(toast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: center.activeUndoToast?.id)
            .sheet(isPresented: $showPreferencesSheet) {
                NavigationStack {
                    LunaNotificationPreferencesView(isPresentedAsSheet: true)
                }
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 540)
                #endif
            }
            .sheet(item: $inspectingPost) { post in
                LunaNotificationPostDetailSheet(post: post)
            }
            .task {
                center.rebuildFromLiveStoresNow()
                await center.warmUpPendingDecisionThreadsIfNeeded()
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 580)
        #endif
    }

    // MARK: - 顶部分段筛选（原生 .segmented，无列表位移动画）

    private var filterBar: some View {
        Picker("通知筛选", selection: $selectedFilter) {
            ForEach(LunaNotificationFilter.allCases) { filter in
                let cnt = center.count(for: filter)
                Text(cnt > 0 ? "\(filter.rawValue) (\(cnt))" : filter.rawValue)
                    .tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("notifications.filterPicker")
    }

    private var offlineHintBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.warning)
            Text("当前显示本地记录，联网后下拉刷新")
                .font(.caption.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("重试") {
                Task { await center.refreshFromPullToRefresh() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(LunaColors.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(LunaColors.warning.opacity(0.10))
    }

    // MARK: - 原生分组列表（跨平台编译安全）

    private var notificationList: some View {
        List {
            ForEach(sections, id: \.priority) { section in
                Section {
                    let displayItems = visibleItems(for: section.priority, allItems: section.items)
                    ForEach(displayItems) { item in
                        LunaNotificationRowView(
                            item: item,
                            isInFlight: center.inFlightItemIds.contains(item.id),
                            inlineFeedback: center.inlineFeedbackById[item.id],
                            onOpenDetail: { handleOpenDetail(item) },
                            onPrimaryAction: { handlePrimaryAction(item) }
                        )
                        .listRowBackground(
                            item.priority == .needsDecision
                                ? LunaColors.warning.opacity(0.08)
                                : LunaColors.surfacePrimary
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: item.priority != .needsDecision) {
                            Button {
                                LunaHaptics.selection()
                                center.toggleRead(item)
                            } label: {
                                Label(
                                    item.isRead ? "标为未读" : "标为已读",
                                    systemImage: item.isRead ? "envelope.badge.fill" : "envelope.open.fill"
                                )
                            }
                            .tint(LunaColors.accent)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if item.priority != .needsDecision {
                                Button {
                                    LunaHaptics.light()
                                    center.archive(item)
                                } label: {
                                    Label("归档", systemImage: "archivebox.fill")
                                }
                                .tint(LunaColors.secondaryText)
                            }
                        }
                        .contextMenu {
                            Button {
                                handleOpenDetail(item)
                            } label: {
                                Label("前往查看", systemImage: "arrow.up.right.square")
                            }
                            Button {
                                center.toggleRead(item)
                            } label: {
                                Label(
                                    item.isRead ? "标为未读" : "标为已读",
                                    systemImage: item.isRead ? "envelope.badge.fill" : "envelope.open.fill"
                                )
                            }
                            if item.priority != .needsDecision {
                                Divider()
                                Button {
                                    center.archive(item)
                                } label: {
                                    Label("归档", systemImage: "archivebox.fill")
                                }
                            }
                        }
                    }

                    if section.priority == .deliverable && !showAllDeliverables && section.items.count > 5 {
                        Button {
                            showAllDeliverables = true
                        } label: {
                            HStack {
                                Spacer()
                                Text("查看更早 \(section.items.count - 5) 条成果")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.accent)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(LunaColors.surfacePrimary)
                    }

                    if section.priority == .general && !showAllGeneral && section.items.count > 3 {
                        Button {
                            showAllGeneral = true
                        } label: {
                            HStack {
                                Spacer()
                                Text("展开其余 \(section.items.count - 3) 条动态")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(LunaColors.surfacePrimary)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Image(systemName: section.priority.badgeSymbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(section.priority.tintColor)
                        Text("\(section.priority.sectionTitle) · \(section.items.count)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LunaColors.secondaryText)
                            .textCase(nil)
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .scrollContentBackground(.hidden)
        .background(LunaColors.groupedBackground)
        .refreshable {
            await center.refreshFromPullToRefresh()
        }
    }

    private func visibleItems(for priority: LunaNotificationPriority, allItems: [LunaNotificationItem]) -> [LunaNotificationItem] {
        switch priority {
        case .deliverable:
            return showAllDeliverables ? allItems : Array(allItems.prefix(5))
        case .general:
            return showAllGeneral ? allItems : Array(allItems.prefix(3))
        case .needsDecision, .alert:
            return allItems
        }
    }

    // MARK: - 空态与底部 5 秒撤销浮条

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: selectedFilter == .actionable ? "checkmark.seal.fill" : "bell.slash")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(selectedFilter == .actionable ? LunaColors.success : LunaColors.tertiaryText)
            Text(emptyTitle)
                .font(.headline)
                .foregroundStyle(LunaColors.primaryText)
            Text(emptySubtitle)
                .font(.subheadline)
                .foregroundStyle(LunaColors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        switch selectedFilter {
        case .all: return "都处理完了"
        case .actionable: return "眼下没有等你拍板或处理的事项"
        case .unread: return "所有通知都看过了"
        }
    }

    private var emptySubtitle: String {
        switch selectedFilter {
        case .all: return "有需要你拍板或刚出炉的成果，会第一时间汇总在这里。"
        case .actionable: return "助手们正在平稳推进，有需要拍板或异常时会第一时间置顶提醒。"
        case .unread: return "切换到「全部」可以随时翻看近期成果和动态。"
        }
    }

    private func undoToastBar(_ toast: LunaNotificationCenterStore.UndoToast) -> some View {
        HStack(spacing: 12) {
            Text(toast.message)
                .font(.caption.weight(.medium))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            if toast.canUndo {
                Button("撤销") {
                    center.undoLastAction()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(LunaColors.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(LunaColors.separator, lineWidth: 0.7))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
    }

    // MARK: - 动作分发

    private func handleOpenDetail(_ item: LunaNotificationItem) {
        LunaHaptics.light()
        center.markRead(item)
        let action = item.secondaryOpenAction ?? item.primaryAction
        routeOrExecute(action: action, item: item)
    }

    private func handlePrimaryAction(_ item: LunaNotificationItem) {
        LunaHaptics.selection()
        Task {
            let handledInline = await center.executeInlineActionIfApplicable(for: item)
            if !handledInline {
                center.markRead(item)
                routeOrExecute(action: item.primaryAction, item: item)
            }
        }
    }

    private func routeOrExecute(action: LunaNotificationAction, item: LunaNotificationItem) {
        switch action {
        case .openPendingWidget(let botId, let threadId, let widgetMessageId, let isPrimary):
            dismiss()
            AppRouter.shared.openPendingWidget(
                botId: botId,
                threadId: threadId,
                widgetMessageId: widgetMessageId,
                isPrimary: isPrimary
            )
        case .openThread(let botId, let threadId, let isPrimary):
            dismiss()
            AppRouter.shared.openTaskRoute(botId: botId, threadId: threadId, isPrimary: isPrimary)
        case .inspectGroupBoardPost(let postId):
            if let post = LunaGroupBoardStore.shared.posts.first(where: { $0.id == postId }) {
                inspectingPost = post
            }
        case .openPreferences:
            showPreferencesSheet = true
        case .quickSubmitWidget, .resumeInterrupted, .retryTriggerRule, .dispatchAutomationFix:
            Task {
                _ = await center.executeInlineActionIfApplicable(for: item)
            }
        }
    }
}

// MARK: - P3 集团公告页内轻量详情 Sheet（零断链）

private struct LunaNotificationPostDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let post: GroupBoardPost

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        LunaStatusBadge(text: post.kindLabel, tone: .accent)
                        LunaStatusBadge(text: post.statusLabel, tone: post.statusTone)
                        Spacer()
                        if !post.updatedAt.isEmpty {
                            Text(post.updatedAt)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                    }

                    Text(post.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(LunaColors.primaryText)

                    if !post.senderName.isEmpty {
                        Text("来源：\(post.senderName)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }

                    Divider().overlay(LunaColors.separator)

                    let bodyText = !post.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? post.detail
                        : post.summary
                    Text(bodyText.isEmpty ? "暂无更多正文内容。" : bodyText)
                        .font(.body)
                        .foregroundStyle(LunaColors.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(20)
            }
            .background(LunaColors.groupedBackground)
            .navigationTitle("动态详情")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 380)
        #endif
    }
}
