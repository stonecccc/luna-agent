#if os(macOS)
    import SwiftUI

    // MARK: - 苹果系统级克制工作台（顶部单卡指标汇总带 + 双列单色系清爽分组，零卡套卡、零彩虹 9 色）

    struct MacWorkbenchView: View {
        @Environment(LunaStore.self) private var store
        @Environment(\.openSettings) private var openSettings
        private var maus = LunaMausBotStore.shared
        private var caps = ServerCapabilitiesStore.shared
        private var usageStore = LunaTokenUsageStore.shared
        private var groupBoard = LunaGroupBoardStore.shared
        private var automationStore = LunaAutomationMonitorStore.shared
        private var router = AppRouter.shared
        @State private var isSyncing = false
        @State private var showAvatarSkinPicker = false

        private var todayTokensText: String {
            guard let u = usageStore.usage else { return "—" }
            let net = LunaUsageFormat.tokens(u.summary.today.resolvedNetTotalTokens)
            if let rate = u.summary.today.cacheHitRate {
                return "\(net) · 缓存 \(LunaUsageFormat.percent(rate))"
            }
            return net
        }

        private var officialQuotaInfo: (text: String, fraction: Double?) {
            guard let scheme = usageStore.usage?.primaryModel?.officialScheme,
                  usageStore.usage?.primaryModel?.isOfficial == true,
                  scheme.supported
            else {
                if usageStore.usage?.shouldHideEstimatedCost == true {
                    return ("订阅制", nil)
                }
                if let cost = usageStore.usage?.summary.today.costUsd {
                    return (LunaUsageFormat.usd(cost), nil)
                }
                return ("—", nil)
            }
            if let rem = scheme.tightestWindow?.resolvedRemainingPercent {
                return (LunaUsageFormat.percent(rem), min(max(rem / 100.0, 0), 1))
            }
            if let bal = scheme.balance?.formattedDisplay {
                return (bal, nil)
            }
            return ("正常", nil)
        }

        private var onlineDevicesText: String {
            let mesh = LunaICloudMeshCoordinator.shared
            let meshNodes = mesh.syncedNodes
            let meshTotal = meshNodes.count
            let meshRealOnline = meshNodes.filter { node in
                if node.nodeId == mesh.activeNodeId { return maus.isConnected }
                return mesh.probedOnlineByNodeId[node.nodeId] == true
            }.count
            let boardTotal = groupBoard.devices.count
            let boardOnline = groupBoard.devices.filter(\.online).count
            let total = max(boardTotal, meshTotal)
            let online = max(boardOnline, meshRealOnline, maus.isConnected ? 1 : 0)
            if total == 0 { return maus.isConnected ? "1 / 1 台" : "未连接" }
            return "\(min(online, total)) / \(total) 台"
        }

        private var teamSummaryText: String {
            let snap = LunaMeshStore.shared.botTeamSnapshot()
            if snap.totalBotCount == 0 { return "尚未加载" }
            if snap.isMultiNode {
                return snap.workingBotCount > 0
                    ? "\(snap.totalBotCount) 位 · \(snap.totalNodeCount) 台设备 · \(snap.workingBotCount) 运行中"
                    : "\(snap.totalBotCount) 位 · \(snap.totalNodeCount) 台设备"
            }
            return snap.workingBotCount > 0 ? "\(snap.totalBotCount) 位 · \(snap.workingBotCount) 位运行中" : "\(snap.totalBotCount) 位就绪"
        }

        private var frameworkCountsLine: String {
            let w = store.workbench
            let runtime = w.providerChannels.count + w.modelRoutes.count + max(maus.bots.count, w.bots.count) + w
                .automations.count
            let capability = w.skills.count + w.mcpTools.count
            let knowledge = w.brainNotes.count + w.glossary.count + w.projects.count + w.phrases.count + w.gotchas.count
            let boundary = w.safetyRules.count + w.agentRules.count + w.devices.count + w.configFiles.count + w
                .vaultAliases.count
            return "运行 \(runtime) · 能力 \(capability) · 知识 \(knowledge) · 边界 \(boundary)"
        }

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let notice = store.actionNotice, !notice.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(MacNativeColors.systemGreen)
                                Text(notice)
                                    .font(MacTypography.cardSubtitle)
                                    .foregroundStyle(MacNativeColors.label)
                                Spacer()
                                Button("关闭") { store.actionNotice = nil }
                                    .buttonStyle(.plain)
                                    .font(MacTypography.metadataMedium)
                                    .foregroundStyle(MacNativeColors.secondaryLabel)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                MacNativeColors.controlSurface,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
                            )
                        }

                        // 1. 顶部单张极简指标汇总带（0.5pt 竖线均分 4 格，零嵌套卡）
                        metricsStripCard

                        // 2. 核心功能双列清爽卡片（单色/强调色 .hierarchical SF Symbols，零彩虹 9 色）
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(minimum: 280), spacing: 14),
                                GridItem(.flexible(minimum: 280), spacing: 14),
                            ],
                            spacing: 14
                        ) {
                            NavigationLink {
                                LunaPersonalAssistantView()
                            } label: {
                                workbenchTile(
                                    icon: "heart.text.square",
                                    title: "个人助理",
                                    subtitle: "健康趋势、每日评分与个人生活记录",
                                    footer: "本地与同步数据随时查看"
                                )
                            }
                            .buttonStyle(.plain)

                            if caps.supportsVault {
                                NavigationLink {
                                    LunaVaultwardenDetailView()
                                } label: {
                                    workbenchTile(
                                        icon: "lock.shield",
                                        title: "密钥安全库",
                                        subtitle: "集中管理账号、令牌与密钥别名",
                                        footer: "零明文落盘 · 安全读取"
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if maus.isConfigured || LunaMeshStore.shared.isMultiNode {
                                NavigationLink {
                                    LunaTeamAssistantsView()
                                } label: {
                                    workbenchTile(
                                        icon: "person.2",
                                        title: "助手团队",
                                        subtitle: "查看全部设备上的可控助手、在线状态与模型",
                                        footer: teamSummaryText
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if maus.isConfigured, caps.supportsWorkbenchSnapshot {
                                NavigationLink {
                                    LunaFrameworkHubView(initialLayer: nil)
                                } label: {
                                    workbenchTile(
                                        icon: "square.stack.3d.up",
                                        title: caps.frameworkTitle,
                                        subtitle: "模型路由、技能库、知识笔记与安全规则",
                                        footer: frameworkCountsLine
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if caps.supportsTokenUsage {
                                NavigationLink {
                                    LunaTokenUsageDetailView()
                                } label: {
                                    workbenchTile(
                                        icon: "chart.bar",
                                        title: "用量与额度",
                                        subtitle: "按模型与周期查看消耗趋势与官方配额",
                                        footer: "今日用量 \(todayTokensText)"
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if caps.supportsAutomationMonitor {
                                NavigationLink {
                                    LunaAutomationMonitorView()
                                } label: {
                                    workbenchTile(
                                        icon: "clock.arrow.2.circlepath",
                                        title: "自动化监控",
                                        subtitle: "定时巡检、后台例行任务与最近执行记录",
                                        footer: "\(automationStore.items.count) 项例行任务"
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if caps.supportsTriggers {
                                NavigationLink {
                                    LunaGroupBoardDetailView(initialTab: .triggers)
                                } label: {
                                    workbenchTile(
                                        icon: "bolt.badge.clock",
                                        title: "自动规则",
                                        subtitle: "按时间与事件自动执行日常规则与提醒",
                                        footer: "\(LunaTriggerStore.shared.rules.count) 条自动规则"
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if caps.supportsGroupBoard {
                                NavigationLink {
                                    LunaGroupBoardDetailView()
                                } label: {
                                    workbenchTile(
                                        icon: "desktopcomputer",
                                        title: "在线机器人主机",
                                        subtitle: "查看每台在线主机与上面运行的在线机器人",
                                        footer: "\(onlineDevicesText) · \(maus.bots.count) 个机器人在线"
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: 1020)
                    .padding(28)
                    .frame(maxWidth: .infinity)
                }
                .background(MacNativeColors.windowBackground)
                .toolbar { workbenchToolbar }
                .sheet(isPresented: $showAvatarSkinPicker) {
                    LunaAvatarSkinPickerSheet()
                }
            }
        }

        // MARK: - 顶部单张指标汇总带

        private var metricsStripCard: some View {
            let quota = officialQuotaInfo
            return HStack(spacing: 0) {
                metricCell(title: "今日用量", value: todayTokensText, progress: nil)
                verticalHairline
                metricCell(title: "官方额度", value: quota.text, progress: quota.fraction)
                verticalHairline
                metricCell(title: "在线设备", value: onlineDevicesText, progress: nil)
                verticalHairline
                metricCell(title: "助手团队", value: teamSummaryText, progress: nil)
            }
            .padding(.vertical, 16)
            .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
            )
        }

        private func metricCell(title: String, value: String, progress: Double?) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(MacTypography.controlLabel)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                Text(value)
                    .font(MacTypography.scaled(22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(MacNativeColors.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MacNativeColors.separator.opacity(0.4))
                            Capsule()
                                .fill(progress < 0.2 ? MacNativeColors.systemRed : Color.accentColor)
                                .frame(width: max(4, geo.size.width * progress))
                        }
                    }
                    .frame(height: 5)
                }
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var verticalHairline: some View {
            Rectangle()
                .fill(MacNativeColors.separator.opacity(0.45))
                .frame(width: 0.5, height: 42)
        }

        // MARK: - 双列清爽卡片（统一 12pt 圆角、18pt 内边距、单色系 SF Symbols）

        private func workbenchTile(icon: String, title: String, subtitle: String, footer: String) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: MacIconSize.tile, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28, height: 28)

                    Text(title)
                        .font(MacTypography.scaled(15.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                }

                Text(subtitle)
                    .font(MacTypography.cardSubtitle)
                    .lineSpacing(MacSpacing.cardLineSpacing)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)

                Text(footer)
                    .font(MacTypography.metadata.monospacedDigit())
                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                    .lineLimit(1)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
            .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
            )
            .macNativeHover(cornerRadius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        @ToolbarContentBuilder
        private var workbenchToolbar: some ToolbarContent {
            ToolbarItem(placement: .navigation) {
                Text("工作台")
                    .font(MacTypography.toolbarTitle)
                    .foregroundStyle(MacNativeColors.label)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    guard !isSyncing else { return }
                    isSyncing = true
                    Task {
                        await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
                        isSyncing = false
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isSyncing)
                .help("立即同步工作台数据 (⌘R)")

                Menu {
                    Button {
                        store.selectedTab = .inbox
                        router.selectedTab = .inbox
                    } label: {
                        Label("回到主助手对话", systemImage: "bubble.left.and.bubble.right")
                    }

                    Button {
                        router.showMacPairQRSheet = true
                    } label: {
                        Label("手机 / iPad 扫码配对…", systemImage: "qrcode")
                    }

                    Button {
                        showAvatarSkinPicker = true
                    } label: {
                        Label("切换主助手形象", systemImage: "sparkles")
                    }

                    Divider()

                    Button {
                        openSettings()
                    } label: {
                        Label("打开偏好设置…", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("更多工作台快捷入口")
                .accessibilityLabel("更多工作台快捷入口")

                MacNetworkAlertToolbarButton()
                MacNativeBellToolbarButton()
            }
        }
    }
#endif
