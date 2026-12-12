#if os(macOS)
    import SwiftUI

    // MARK: - Mac 任务看板响应式右侧抽屉、紧凑清单与顶部排队/中断横幅

    extension MacBoardWorkspaceView {
        func drawerSplitContainer(
            showsDrawer: Bool,
            @ViewBuilder primary: @escaping () -> some View
        ) -> some View {
            GeometryReader { proxy in
                let layout = LunaBoardDrawerLayout.resolve(
                    availableWidth: Double(proxy.size.width),
                    isDetailPresented: showsDrawer
                )
                let height = proxy.size.height
                if showsDrawer, layout.style == .overlay {
                    overlayDrawerLayout(
                        layout: layout,
                        height: height,
                        primary: primary
                    )
                } else {
                    sideBySideDrawerLayout(
                        showsDrawer: showsDrawer,
                        layout: layout,
                        height: height,
                        primary: primary
                    )
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }

        private func overlayDrawerLayout(
            layout: LunaBoardDrawerLayout,
            height: CGFloat,
            @ViewBuilder primary: () -> some View
        ) -> some View {
            ZStack(alignment: .trailing) {
                primary()
                    .frame(width: layout.primaryWidth, height: height)
                    .clipped()

                Color.black.opacity(scheme == .dark ? 0.28 : 0.14)
                    .contentShape(Rectangle())
                    .onTapGesture { closeDetailPanel() }
                    .transition(.opacity)

                HStack(spacing: 0) {
                    Rectangle().fill(MacNativeColors.separator.opacity(0.65)).frame(width: 0.5)
                    structuredDetailDrawer(compactHeaderActions: layout.showsCompactHeaderActions)
                }
                .frame(width: layout.drawerWidth, height: height)
                .background(MacNativeColors.canvasBackground)
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.36 : 0.16), radius: 16, x: -4, y: 0)
                .clipped()
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }

        private func sideBySideDrawerLayout(
            showsDrawer: Bool,
            layout: LunaBoardDrawerLayout,
            height: CGFloat,
            @ViewBuilder primary: () -> some View
        ) -> some View {
            HStack(spacing: 0) {
                primary()
                    .frame(width: layout.primaryWidth, height: height)
                    .clipped()

                if showsDrawer, layout.drawerWidth > 0 {
                    Rectangle().fill(MacNativeColors.separator.opacity(0.6)).frame(width: 0.5)
                    structuredDetailDrawer(compactHeaderActions: layout.showsCompactHeaderActions)
                        .frame(width: layout.drawerWidth, height: height)
                        .clipped()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }

        // MARK: - 紧凑清单模式（响应式左列表 + 右常驻结构化详情）

        var compactListWorkspace: some View {
            let displayedColumns: [LunaMausBoardColumn] = selectedColumnFilter.map { [$0] }
                ?? [.inProgress, .inReview, .todo, .done]
            let nonEmptyBuckets: [(column: LunaMausBoardColumn, entries: [MacBoardColumnEntry])] = displayedColumns
                .compactMap { col in
                    guard let list = entriesByColumn[col], !list.isEmpty else { return nil }
                    return (col, list)
                }

            return GeometryReader { proxy in
                let widths = LunaBoardDrawerLayout.resolveCompactListWidths(availableWidth: Double(proxy.size.width))
                HStack(spacing: 0) {
                    compactListSidebar(nonEmptyBuckets: nonEmptyBuckets)
                        .frame(width: widths.listWidth, height: proxy.size.height)
                        .clipped()
                        .background(MacNativeColors.windowBackground)

                    Rectangle().fill(MacNativeColors.separator.opacity(0.6)).frame(width: 0.5)

                    structuredDetailDrawer(compactHeaderActions: widths.detailWidth < 400)
                        .frame(width: widths.detailWidth, height: proxy.size.height)
                        .clipped()
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }

        @ViewBuilder
        private func compactListSidebar(
            nonEmptyBuckets: [(column: LunaMausBoardColumn, entries: [MacBoardColumnEntry])]
        ) -> some View {
            if nonEmptyBuckets.isEmpty {
                emptyBoardStateView
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(nonEmptyBuckets, id: \.column) { bucket in
                            compactListBucketSection(column: bucket.column, entries: bucket.entries)
                        }
                    }
                    .padding(12)
                }
            }
        }

        private func compactListBucketSection(
            column: LunaMausBoardColumn,
            entries: [MacBoardColumnEntry]
        ) -> some View {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Circle().fill(MacBoardFormatters.columnTint(for: column)).frame(width: 6.5, height: 6.5)
                    Text(column.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                    Text("\(entries.count)")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                    Spacer()
                }
                .padding(.horizontal, 4)

                ForEach(entries) { entry in
                    compactListEntryRow(entry)
                }
            }
        }

        @ViewBuilder
        private func compactListEntryRow(_ entry: MacBoardColumnEntry) -> some View {
            switch entry {
            case let .collabGroup(group):
                MacBoardCollabGroupCard(
                    group: group,
                    isExpanded: expandedGroupIds.contains(group.id),
                    isSelected: detailTarget?.entryId == entry.id,
                    isResuming: maus.resumingCollabGroupIds.contains(group.id) || maus.isResumingInterruptedTasks,
                    selectedItemId: currentSelectedItemId,
                    onOpenGroup: {
                        if group.isMultiBotCollab {
                            openDetail(.group(group))
                        } else if let first = group.items.first {
                            openDetail(.item(first))
                        }
                    },
                    onToggleExpand: { toggleGroupExpand(group.id) },
                    onSelectMemberItem: { openDetail(.item($0)) },
                    onResumeGroup: {
                        triggerResume(items: group.interruptedItems, groupId: group.id, groupTitle: group.title)
                    },
                    onSendToWhiteboard: {
                        LunaWhiteboardStore.shared.addCollabGroup(group)
                        displayMode = .whiteboard
                    }
                )
            case let .singleItem(item):
                MacBoardTaskCard(
                    item: item,
                    isSelected: detailTarget?.entryId == entry.id,
                    interruptionReason: maus.boardItemInterruptionReason(item),
                    onOpen: { openDetail(.item(item)) },
                    onOpenInChat: item.bot != nil ? { openItemInStandardChat(item) } : nil,
                    onMoveToColumn: { moveItem(item, to: $0) },
                    onSendToWhiteboard: {
                        LunaWhiteboardStore.shared.addTaskCard(item)
                        displayMode = .whiteboard
                    },
                    onDeleteOrHide: { deleteOrHideItem(item) }
                )
            }
        }

        // MARK: - 中断恢复横幅 & 水平排队条

        func interruptedRecoveryBanner(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
            let distinctBots = Set(items.compactMap { $0.bot?.name }).count
            let subtitle = distinctBots > 1
                ? "刚才服务重启导致 \(distinctBots) 位助手停在中途，点一下即可全组从断点继续。"
                : "刚才服务重启导致任务停在中途，点一下即可从断点继续推进。"

            return HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.systemOrange)

                HStack(spacing: 6) {
                    Text("检测到 \(items.count) 项任务意外中断")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
                interruptedBannerActions(items: items, signature: signature)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(MacNativeColors.systemOrange.opacity(0.10))
        }

        @ViewBuilder
        private func interruptedBannerActions(items: [LunaMausUnifiedBoardItem], signature: String) -> some View {
            let isBusy = maus.isResumingInterruptedTasks
            Button {
                triggerResume(items: items)
            } label: {
                HStack(spacing: 5) {
                    if isBusy {
                        ProgressView().controlSize(.small).scaleEffect(0.75)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                    }
                    Text(isBusy ? "正在续跑…" : "一键全组续跑（\(items.count) 项）")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(MacNativeColors.systemOrange)
            .controlSize(.small)
            .disabled(isBusy)

            Button {
                withAnimation(.easeOut(duration: 0.16)) { dismissedInterruptedSignature = signature }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .macNativeHover(cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .help("暂时收起中断提醒")
            .accessibilityLabel("暂时收起中断提醒")
        }

        func queuedTasksStrip(items: [LunaTaskQueueItem]) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                queuedTasksStripHeader(count: items.count)
                if isQueueExpanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(items) { task in
                                queuedTaskCardView(task)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                    }
                }
            }
            .background(MacNativeColors.windowBackground)
        }

        private func queuedTasksStripHeader(count: Int) -> some View {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.systemOrange)
                Text("排队中")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)
                Text("\(count)")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(MacNativeColors.systemOrange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(MacNativeColors.systemOrange.opacity(0.12), in: Capsule())
                Text("· 按优先级自动接力")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { isQueueExpanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(isQueueExpanded ? "收起" : "展开").font(.system(size: 12.5, weight: .medium))
                        Image(systemName: isQueueExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .macNativeHover(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isQueueExpanded ? "收起排队列表" : "展开排队列表")
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
        }

        private func queuedTaskCardView(_ task: LunaTaskQueueItem) -> some View {
            let bot = maus.bots.first(where: { $0.id == task.targetBotId })
            let isMutating = maus.mutatingQueueTaskIds.contains(task.id)
            let reason = task.waitingReasonText(
                botIsWorking: bot?.isWorking == true,
                locks: maus.taskQueueLocks
            )
            return MacBoardQueuedTaskCard(
                task: task,
                bot: bot,
                waitingReason: reason,
                isMutating: isMutating,
                onPinToTop: { performUpdateQueuePriority(task, to: .urgent) },
                onChangePriority: { performUpdateQueuePriority(task, to: $0) },
                onRequestCancel: { pendingCancelQueueTask = task }
            )
        }

        func actionFeedbackBannerView(_ banner: ActionFeedbackBanner) -> some View {
            let tint = banner.isError ? MacNativeColors.systemOrange : MacNativeColors.systemGreen
            return HStack(spacing: 8) {
                Image(systemName: banner.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)

                Text(banner.text)
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.label)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if banner.isError, let retry = banner.retryAction {
                    Button("重试") {
                        feedbackBanner = nil
                        retry()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { feedbackBanner = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(tint.opacity(0.09))
        }
    }
#endif
