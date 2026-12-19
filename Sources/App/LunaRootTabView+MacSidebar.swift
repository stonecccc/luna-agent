import SwiftUI

#if os(macOS)
    extension LunaRootTabView {
        private var sortedMacBots: [LunaMausBot] {
            let primaryId = maus.primaryBot?.id
            return maus.visibleBots.sorted { lhs, rhs in
                let lPrimary = lhs.id == primaryId
                let rPrimary = rhs.id == primaryId
                if lPrimary != rPrimary { return lPrimary }
                if lhs.isWorking != rhs.isWorking { return lhs.isWorking }
                return false
            }
        }

        private var macMultiDeviceNames: [String] {
            let meshNodes = AppConfigStore.shared.config.mesh.nodes
            if meshNodes.count >= 2 {
                return meshNodes.map { node in
                    let trimmed = node.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? "已配对电脑" : trimmed
                }
            }
            let onlineDevices = LunaGroupBoardStore.shared.devices.filter(\.online)
            if onlineDevices.count >= 2 {
                return onlineDevices.map(\.name)
            }
            return []
        }

        private var macSidebarTrafficLight: LunaNetworkTrafficLightPresentation {
            LunaNetworkTrafficLightEvaluator.currentPresentation(maus: maus)
        }

        private var macSidebarHostLabel: String {
            if !maus.isConfigured { return "尚未连接电脑" }
            if !maus.isConnected {
                return maus.isReconnecting ? "正在重新连接…" : "已断开连接"
            }
            let relation = LunaMacConnectionModeResolver.resolveHostRelation(
                baseURL: maus.baseURL,
                isConfigured: maus.isConfigured,
                serverEnvironmentId: AppConfigStore.shared.config.api.serverEnvironmentId,
                localServerEnvId: nil
            )
            return relation == .remoteClient ? "远端主控在线" : "我的电脑已在线"
        }

        private func macSidebarShortcut(for tab: LunaTab) -> String {
            switch tab {
            case .inbox: "⌘1"
            case .board: "⌘2"
            case .results: "⌘3"
            }
        }

        @ViewBuilder
        func macNativeSidebar(selectedTab: Binding<LunaTab>) -> some View {
            let allBots = sortedMacBots
            let visibleBots = (showAllMacBots || allBots.count <= 8) ? allBots : Array(allBots.prefix(8))
            let multiDevices = macMultiDeviceNames
            let primaryId = maus.primaryBot?.id

            List {
                macSidebarTabsSection(selectedTab: selectedTab)
                if !allBots.isEmpty {
                    Section {
                        if multiDevices.count >= 2 {
                            macSidebarMultiDevicesRow(multiDevices)
                        }
                        ForEach(visibleBots) { bot in
                            macSidebarBotRow(bot: bot, selectedTab: selectedTab, primaryId: primaryId)
                        }
                        if allBots.count > 8 {
                            macSidebarExpandBotsButton(totalCount: allBots.count)
                        }
                    } header: {
                        macSidebarBotsHeader(totalCount: allBots.count)
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                macSidebarFooter
            }
        }

        @ViewBuilder
        private func macSidebarTabsSection(selectedTab: Binding<LunaTab>) -> some View {
            let macOrderedTabs: [LunaTab] = [.inbox, .board, .results]
            Section {
                ForEach(macOrderedTabs) { tab in
                    let isSelected = (selectedTab.wrappedValue == tab)
                    let badgeCount = (tab == .board) ? maus.workingSubBotsCount : 0
                    Button {
                        selectedTab.wrappedValue = tab
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                                .frame(width: 20)
                            Text(tab.title)
                                .font(LunaTypography.sidebarNav(isSelected: isSelected))
                                .foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if badgeCount > 0 {
                                Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                    .font(LunaTypography.microSemibold.monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(LunaColors.warning, in: Capsule())
                            } else {
                                Text(macSidebarShortcut(for: tab))
                                    .font(LunaTypography.microMono)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            isSelected ? LunaColors.accent.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(Rectangle())
                        .lunaMacHover(cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }

        private func macSidebarMultiDevicesRow(_ multiDevices: [String]) -> some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(multiDevices.enumerated()), id: \.offset) { idx, devName in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(idx == 0 ? LunaColors.success : LunaColors.secondaryText.opacity(0.5))
                                .frame(width: 5, height: 5)
                            Text(devName)
                                .font(LunaTypography.microMedium)
                                .foregroundStyle(idx == 0 ? LunaColors.primaryText : LunaColors.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            idx == 0 ? LunaColors.accent.opacity(0.10) : LunaColors.surfaceElevated.opacity(0.65),
                            in: Capsule()
                        )
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 4, trailing: 10))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        private func macSidebarBotRow(
            bot: LunaMausBot,
            selectedTab: Binding<LunaTab>,
            primaryId: String?
        ) -> some View {
            let isSelected = (selectedTab.wrappedValue == .inbox && (router.selectedMacBotId ?? primaryId) == bot.id)
            let isPrimary = (bot.id == primaryId)
            let hasUnread = (bot.tasks ?? []).contains { $0.unread == true }
            return Button {
                router.selectMacBot(bot.id, store: store)
            } label: {
                HStack(spacing: 9) {
                    LunaMausBotAvatar(bot: bot, size: 26)
                    Text(bot.name)
                        .font(LunaTypography.sidebarItem(isSelected: isSelected))
                        .foregroundStyle(isSelected ? LunaColors.primaryText : LunaColors.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isPrimary {
                        Text("主")
                            .font(LunaTypography.microSemibold)
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(LunaColors.accentSoft, in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if bot.isWorking {
                        Circle().fill(LunaColors.warning).frame(width: 6, height: 6)
                    } else if hasUnread {
                        Circle().fill(LunaColors.accent).frame(width: 6, height: 6)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(
                    isSelected ? LunaColors.accent.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(Rectangle())
                .lunaMacHover(cornerRadius: 8)
            }
            .buttonStyle(.plain)
            .help(bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)")
            .contextMenu {
                Button { macSidebarQuickModelBot = bot } label: { Label("快速切换模型", systemImage: "cpu") }
                Button { macSidebarEditingBot = bot } label: { Label("编辑机器人", systemImage: "pencil") }
                Button { macSidebarNewTaskBot = bot } label: { Label("新建独立话题", systemImage: "square.and.pencil") }
            }
            .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        private func macSidebarExpandBotsButton(totalCount: Int) -> some View {
            Button {
                withAnimation(LunaMotion.snappy) { showAllMacBots.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(showAllMacBots ? "收起部分机器人" : "查看全部 \(totalCount) 位")
                        .font(LunaTypography.metaMedium)
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Image(systemName: showAllMacBots ? "chevron.up" : "chevron.right")
                        .font(LunaTypography.microSemibold)
                        .foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(Rectangle())
                .lunaMacHover(cornerRadius: 7)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        private func macSidebarBotsHeader(totalCount: Int) -> some View {
            HStack(spacing: 6) {
                Text("机器人")
                    .font(LunaTypography.sidebarSection)
                    .foregroundStyle(LunaColors.secondaryText)
                Text("\(totalCount)")
                    .font(LunaTypography.microMedium.monospacedDigit())
                    .foregroundStyle(LunaColors.tertiaryText)
                Spacer()
                Button {
                    showMacCreateBotSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                        .lunaMacHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("新建机器人")
                .accessibilityLabel("新建机器人")
            }
            .padding(.horizontal, 4)
            .padding(.top, 6)
        }

        private var macSidebarFooter: some View {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    LunaTrafficLightOrb(
                        tone: macSidebarTrafficLight.tone,
                        shouldPulse: macSidebarTrafficLight.shouldPulse,
                        size: .mini
                    )
                    Text(macSidebarHostLabel)
                        .font(LunaTypography.metaMedium)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                            .lunaMacHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("打开设置 (⌘,)")
                    .accessibilityLabel("打开设置")
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
            }
        }
    }
#endif
