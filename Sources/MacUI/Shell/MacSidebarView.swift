#if os(macOS)
import SwiftUI

// MARK: - 单一焦点侧边栏路由（彻底消灭「智能助理」与「当前助手」双蓝条冲突）

enum MacSidebarDestination: Hashable {
    case bot(String)
    case board
    case workbench
}

// MARK: - 纯原生通透侧边栏（List(selection:) + .listStyle(.sidebar)，零手绘选中条，零发光绿点）

struct MacSidebarView: View {
    @Binding var selection: MacSidebarDestination?
    let onCreateBot: () -> Void
    let onQuickSwitchModel: (LunaMausBot) -> Void
    let onEditBot: (LunaMausBot) -> Void
    let onCreateNewThread: (LunaMausBot) -> Void

    @Environment(\.openSettings) private var openSettings
    private var maus = LunaMausBotStore.shared

    @State private var showAllBots = false
    @State private var showConnectionPopover = false

    private var primaryBotId: String? { maus.primaryBot?.id }

    private var boardBadgeCount: Int {
        let items = maus.boardItems(includePrimaryBot: false)
        return items.filter { $0.isWorking || $0.needsAttention || $0.column == .inProgress || $0.column == .inReview }.count
    }

    private var sortedBots: [LunaMausBot] {
        let primaryId = primaryBotId
        return maus.bots.sorted { lhs, rhs in
            let lPrimary = lhs.id == primaryId
            let rPrimary = rhs.id == primaryId
            if lPrimary != rPrimary { return lPrimary }
            if lhs.isWorking != rhs.isWorking { return lhs.isWorking }
            return false
        }
    }

    private var trafficLightState: LunaNetworkTrafficLightPresentation {
        LunaNetworkTrafficLightEvaluator.currentPresentation(maus: maus)
    }

    private var statusText: String {
        if !maus.isConfigured { return "未连接电脑" }
        let state = trafficLightState
        if state.tone == .red { return "已断开连接" }
        if state.tone == .yellow {
            if maus.isServerBusy { return "电脑忙" }
            if maus.isReconnecting { return "正在重连…" }
            return state.routeTitle
        }
        let relation = LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: maus.baseURL,
            isConfigured: maus.isConfigured,
            serverEnvironmentId: AppConfigStore.shared.config.api.serverEnvironmentId,
            localServerEnvId: nil
        )
        return relation == .remoteClient ? "远端在线" : "已连本机"
    }

    var body: some View {
        let allBots = sortedBots
        let visibleBots = (showAllBots || allBots.count <= 8) ? allBots : Array(allBots.prefix(8))

        List(selection: $selection) {
            Section("全局") {
                Label("任务看板", systemImage: "rectangle.3.group.fill")
                    .font(MacTypography.sidebarRow)
                    .badge(boardBadgeCount)
                    .tag(MacSidebarDestination.board)

                Label("工作台", systemImage: "square.grid.2x2")
                    .font(MacTypography.sidebarRow)
                    .tag(MacSidebarDestination.workbench)
            }

            if !allBots.isEmpty {
                Section {
                    ForEach(visibleBots) { bot in
                        botRow(bot)
                            .tag(MacSidebarDestination.bot(bot.id))
                    }

                    if allBots.count > 8 {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                showAllBots.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(showAllBots ? "收起部分助手" : "展开其余 \(allBots.count - 8) 位")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                                Spacer()
                                Image(systemName: showAllBots ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack(spacing: 4) {
                        Text("助手")
                            .font(MacTypography.sidebarSection)
                        Spacer()
                        Button(action: onCreateBot) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("新建助手")
                        .accessibilityLabel("新建助手")
                    }
                }
            } else {
                Section("助手") {
                    Label("智能助理", systemImage: "bubble.left.and.bubble.right")
                        .font(MacTypography.sidebarRow)
                        .tag(MacSidebarDestination.bot(""))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomStatusBar
        }
    }

    @ViewBuilder
    private func botRow(_ bot: LunaMausBot) -> some View {
        let isPrimary = (bot.id == primaryBotId)
        let hasUnread = (bot.tasks ?? []).contains { $0.unread == true }

        HStack(spacing: 8) {
            MacCleanBotAvatar(bot: bot, size: 20)

            Text(bot.name)
                .font(MacTypography.sidebarRow)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if bot.isWorking {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
            } else if hasUnread {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
            } else if isPrimary {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
            }
        }
        .help(bot.roleSummary.isEmpty ? bot.name : "\(bot.name) · \(bot.roleSummary)")
        .contextMenu {
            Button { onQuickSwitchModel(bot) } label: {
                Label("快速切换模型", systemImage: "cpu")
            }
            Button { onEditBot(bot) } label: {
                Label("编辑助手", systemImage: "pencil")
            }
            Button { onCreateNewThread(bot) } label: {
                Label("新建独立话题", systemImage: "square.and.pencil")
            }
        }
    }

    private var bottomStatusBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.45))
                .frame(height: 0.5)
                .padding(.horizontal, 12)

            HStack(spacing: 8) {
                Button {
                    showConnectionPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        LunaTrafficLightOrb(
                            tone: trafficLightState.tone,
                            shouldPulse: trafficLightState.shouldPulse,
                            size: .mini
                        )
                        Text(statusText)
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .macNativeHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("查看当前连接线路")
                .popover(isPresented: $showConnectionPopover, arrowEdge: .top) {
                    MacConnectionStatusPopover(isPresented: $showConnectionPopover)
                }

                Spacer(minLength: 4)

                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                        .macNativeHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("打开设置 (⌘,)")
                .accessibilityLabel("打开设置")
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
        }
    }
}
#endif
