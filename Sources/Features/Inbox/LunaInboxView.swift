import SwiftUI

struct LunaInboxView: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.lunaLayoutClass) private var layoutClass
    #if os(macOS)
        @Environment(\.openSettings) private var openSettings
    #endif
    private var maus = LunaMausBotStore.shared
    private var mesh = LunaMeshStore.shared
    @State private var router = AppRouter.shared

    @State private var navPath = NavigationPath(); @State private var requestedThreadId: String? = nil
    @State private var activeInFlightBoardItem: LunaMausUnifiedBoardItem? =
        nil; @State private var selectedBotId: String? = nil
    @State private var showSettings = false; @State private var showMausConfig =
        false; @State private var showQRScanner = false
    @State private var showLocalHealthAssistant = false; @State private var sidebarQuickModelBot: LunaMausBot? = nil
    @State private var sidebarEditingBot: LunaMausBot? = nil; @State private var showSidebarCreateBot = false
    @State private var autoSyncHint: String?; @State private var hasTriedAutoSync = false

    private var mainBot: LunaMausBot? { maus.primaryBot }
    private var activeBot: LunaMausBot? {
        #if os(macOS)
            if let id = router.selectedMacBotId,
               let found = maus.visibleBots.first(where: { $0.id == id }) { return found }
            return mainBot
        #else
            if layoutClass.isRegular, let id = selectedBotId,
               let found = maus.visibleBots.first(where: { $0.id == id }) { return found }
            return mainBot
        #endif
    }

    private func handleOpenSettings() {
        #if os(macOS)
            openSettings()
        #else
            showSettings = true
        #endif
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                LunaMeshNodeSwitcherBar()
                if !maus.isConfigured {
                    fallbackTopBar; Divider()
                    ScrollView { unconfiguredCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                } else if let bot = activeBot {
                    #if os(macOS)
                        // macOS 彻底消灭双左侧栏套娃：团队助手折叠在原生侧边栏二级分组或通过 ⌘K 快速切换
                        LunaMausBotChatView(
                            bot: bot,
                            threadId: bot.id == mainBot?.id ? requestedThreadId : nil,
                            embedded: true,
                            onOpenSettings: handleOpenSettings,
                            onOpenBoardTask: { activeInFlightBoardItem = $0 }
                        )
                        .id(bot.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #else
                        if layoutClass.isRegular, maus.visibleBots.count > 1 || mesh.isMultiNode {
                            HStack(spacing: 0) {
                                botDirectorySidebar(selectedId: bot.id).frame(width: 228)
                                Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                                LunaMausBotChatView(
                                    bot: bot,
                                    threadId: bot.id == mainBot?.id ? requestedThreadId : nil,
                                    embedded: true,
                                    onOpenSettings: handleOpenSettings,
                                    onOpenBoardTask: { activeInFlightBoardItem = $0 }
                                )
                                .id(bot.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        } else {
                            LunaMausBotChatView(
                                bot: bot,
                                threadId: requestedThreadId,
                                embedded: true,
                                onOpenSettings: handleOpenSettings,
                                onOpenBoardTask: { activeInFlightBoardItem = $0 }
                            )
                            .id(bot.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    #endif
                } else {
                    #if !os(macOS)
                        if layoutClass.isRegular, mesh.isMultiNode {
                            HStack(spacing: 0) {
                                botDirectorySidebar(selectedId: "").frame(width: 228)
                                Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                                VStack(spacing: 0) {
                                    fallbackTopBar; Divider()
                                    ScrollView { emptyBotsCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                                        .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
                                }
                            }
                        } else {
                            fallbackTopBar; Divider()
                            ScrollView { emptyBotsCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                                .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
                        }
                    #else
                        fallbackTopBar; Divider()
                        ScrollView { emptyBotsCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                    #endif
                }
            }
            .background(LunaColors.background).lunaHideNavigationBar()
            .onChange(of: router.primaryNavigationNonce) { _, _ in
                if !navPath.isEmpty { navPath = NavigationPath() }
                activeInFlightBoardItem = nil; selectedBotId = mainBot?.id; requestedThreadId = router
                    .pendingPrimaryThreadId
            }
            .navigationDestination(item: $activeInFlightBoardItem) { LunaMausBoardTaskDetailView(item: $0) }
            .navigationDestination(isPresented: $showLocalHealthAssistant) { LunaPersonalAssistantView() }
            .sheet(isPresented: $showSettings) { LunaSettingsView() }
            .sheet(isPresented: $showMausConfig) {
                LunaMausBotConfigSheet(onSaved: {
                    LunaOnboardingState.shared.markCompleted()
                    Task { await maus.refreshBots(); await maus.refreshInstances(); maus.startEventStreamIfNeeded() }
                }, onScanQR: { showQRScanner = true })
            }
            .sheet(item: $sidebarQuickModelBot) { target in LunaQuickModelPickerSheet(
                bot: target,
                onModelChanged: { store.actionNotice = $0 },
                onOpenFullEditor: { sidebarEditingBot = target }
            ) }
            .sheet(item: $sidebarEditingBot) { LunaMausBotModelEditorSheet(bot: $0) { store.actionNotice = $0 } }
            .sheet(isPresented: $showSidebarCreateBot) { LunaMausCreateBotSheet { store.actionNotice = $0 } }
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    QRScanView(found: { code in
                        showQRScanner = false
                        Task {
                            let res = await store.applyUnifiedPairQRCode(code); autoSyncHint = res.message
                            if res
                                .ok
                            {
                                maus.reloadConfigFromPersistence(); await maus.refreshBots(); await maus
                                    .refreshInstances(); maus.startEventStreamIfNeeded()
                            }
                        }
                    }, manual: { showQRScanner = false; showMausConfig = true })
                        .navigationTitle("扫描电脑端配对码").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { showQRScanner = false } }
                        }
                }
            }
            .task { await ensureMausConnected() }
        }
    }

    private func botDirectorySidebar(selectedId: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("全部助手").font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                LunaNetworkTrafficLightButton()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            Divider().overlay(LunaColors.separator)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    let teamSnap = mesh.botTeamSnapshot()
                    if teamSnap.isMultiNode, let activeGroup = teamSnap.allGroups.first(where: \.isCurrentActive) {
                        HStack(spacing: 5) {
                            Image(systemName: activeGroup.deviceSymbolName).font(.caption2.weight(.semibold))
                            Text(activeGroup.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                            Circle()
                                .fill(activeGroup.isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.5))
                                .frame(width: 6, height: 6)
                            Spacer()
                            Text("当前").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.accent)
                        }
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(.horizontal, 10).padding(.vertical, 2)
                    }
                    ForEach(maus.visibleBots) { bot in
                        localSidebarBotRow(bot: bot, isSelected: bot.id == selectedId)
                    }
                    remoteSidebarGroupsView
                }.padding(8)
            }
            Divider().overlay(LunaColors.separator)
            Button { showSidebarCreateBot = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(LunaColors.accent)
                    Text("新建助手").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.background(LunaColors.surfacePrimary.opacity(0.45))
    }

    private func localSidebarBotRow(bot: LunaMausBot, isSelected: Bool) -> some View {
        Button { LunaHaptics.selection(); selectedBotId = bot.id } label: {
            HStack(spacing: 9) {
                LunaMausBotAvatar(bot: bot, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(bot.name).font(.footnote.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        if bot.id == mainBot?.id {
                            Text("主").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(LunaColors.accentSoft, in: Capsule())
                        }
                    }
                    Text(
                        bot.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty == false ? (bot.title ?? "标准聊天") : "标准聊天"
                    )
                    .font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 2)
                if bot.isWorking { Circle().fill(LunaColors.warning).frame(width: 7, height: 7) }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(
                isSelected ? LunaColors.accent.opacity(0.14) : .clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { sidebarQuickModelBot = bot } label: { Label("切换模型", systemImage: "cpu") }
            Button { sidebarEditingBot = bot } label: { Label("编辑助手", systemImage: "pencil") }
        }
    }

    @ViewBuilder
    private var remoteSidebarGroupsView: some View {
        let remoteGroups = mesh.botTeamSnapshot().allGroups.filter { !$0.isCurrentActive }
        ForEach(remoteGroups) { group in
            Divider().padding(.vertical, 6)
            HStack(spacing: 5) {
                Image(systemName: group.deviceSymbolName).font(.caption2.weight(.semibold))
                Text(group.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                Circle().fill(group.isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.5))
                    .frame(width: 6, height: 6)
                Spacer()
                if !group.isOnline, !group.isAuthError {
                    Button("重连") { Task { await mesh.refreshSingleNode(nodeId: group.nodeId) } }
                        .font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                }
            }
            .foregroundStyle(LunaColors.secondaryText)
            .padding(.horizontal, 10).padding(.vertical, 2)

            if !group.isOnline {
                Text(group.isAuthError ? "需重新配对" : "设备暂时离线")
                    .font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 4)
            } else {
                ForEach(group.items) { item in
                    Button {
                        LunaHaptics.selection()
                        Task {
                            let res = await mesh.switchActiveNodeAndWait(to: group.nodeId, selectBotId: item.bot.id)
                            if res.ok {
                                selectedBotId = res.selectedBot?.id ?? item.bot.id
                            } else if !res.message.isEmpty {
                                store.actionNotice = res.message
                            }
                        }
                    } label: {
                        HStack(spacing: 9) {
                            LunaMausBotAvatar(bot: item.bot, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.bot.name).font(.footnote.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                Text(item.bot.roleSummary).font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if item.bot.isWorking { Circle().fill(LunaColors.warning).frame(width: 7, height: 7) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var fallbackTopBar: some View {
        HStack(spacing: 10) {
            LunaLivePrimaryBotAvatar(size: 30)
            Text(mainBot?.name ?? maus.primaryBotName).font(.headline.weight(.bold))
                .foregroundStyle(LunaColors.primaryText); Spacer()
            LunaNetworkTrafficLightButton()
            Button { handleOpenSettings() } label: {
                Image(systemName: "slider.horizontal.3").font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 30, height: 30).background(LunaColors.secondaryBackground, in: Circle())
            }.accessibilityLabel("设置")
        }.padding(.horizontal, 14).padding(.vertical, 9).background(LunaColors.background)
    }

    private var emptyBotsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if maus
                .isLoadingBots
            {
                HStack(spacing: 8) {
                    ProgressView(); Text("正在连接主助手…").font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                }
            } else {
                Text("暂未找到主助手").font(.headline).foregroundStyle(LunaColors.primaryText)
                #if os(macOS)
                    Text(maus.lastError ?? "请点击下方按钮重新连接，或按 ⌘R 刷新本机助手状态。").font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                #else
                    Text(maus.lastError ?? "请下拉刷新或前往设置检查电脑端连接状态。").font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                #endif
                Button("重新连接") { Task { await maus.refreshBots(); await maus.refreshInstances() } }
                    .buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(
            LunaColors.secondaryBackground,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var unconfiguredCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let hint = autoSyncHint, !hint.isEmpty { LunaNoticeBanner(title: "连接提示", message: hint, tone: .accent) }
            #if os(macOS)
                LunaUnpairedHeroCard(
                    title: "亮出二维码，让手机 / iPad 3 秒连上这台电脑",
                    subtitle: "打开配对引导即可自动连上本机助手并生成高清二维码，无需手动填地址。",
                    showAdvancedEntry: true,
                    onPrimaryScan: { LunaOnboardingState.shared.reopen() },
                    onOpenAdvanced: { showMausConfig = true }
                )
            #else
                LunaUnpairedHeroCard(
                    title: "扫码直连电脑，马上开始聊天",
                    subtitle: "对准电脑屏幕二维码，3 秒建立加密直连，手机电脑同步对话。",
                    showAdvancedEntry: true,
                    onPrimaryScan: { showQRScanner = true },
                    onOpenAdvanced: { showMausConfig = true }
                )
            #endif
        }
    }

    private func ensureMausConnected() async {
        if !maus.isConfigured, !hasTriedAutoSync {
            hasTriedAutoSync = true
            _ = await LunaRemoteConfigSyncService.shared.syncIfNeeded(store: store, force: true)
            maus.reloadConfigFromPersistence()
        }
        maus.ensureGlobalConnection()
    }
}
