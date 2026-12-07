import SwiftUI

struct LunaInboxView: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.lunaLayoutClass) private var layoutClass
    private var maus = LunaMausBotStore.shared
    @State private var router = AppRouter.shared

    @State private var navPath = NavigationPath(); @State private var requestedThreadId: String? = nil
    @State private var activeInFlightBoardItem: LunaMausUnifiedBoardItem? = nil; @State private var selectedBotId: String? = nil
    @State private var showSettings = false; @State private var showMausConfig = false; @State private var showQRScanner = false
    @State private var showLocalHealthAssistant = false; @State private var sidebarQuickModelBot: LunaMausBot? = nil
    @State private var sidebarEditingBot: LunaMausBot? = nil; @State private var showSidebarCreateBot = false
    @State private var autoSyncHint: String?; @State private var hasTriedAutoSync = false

    private var mainBot: LunaMausBot? { maus.primaryBot }
    private var activeBot: LunaMausBot? {
        if layoutClass.isRegular, let id = selectedBotId, let found = maus.bots.first(where: { $0.id == id }) { return found }
        return mainBot
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                if !maus.isConfigured {
                    fallbackTopBar; Divider()
                    ScrollView { unconfiguredCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                } else if let bot = activeBot {
                    if layoutClass.isRegular && maus.bots.count > 1 {
                        HStack(spacing: 0) {
                            botDirectorySidebar(selectedId: bot.id).frame(width: 228)
                            Rectangle().fill(LunaColors.separator.opacity(0.65)).frame(width: 1)
                            LunaMausBotChatView(bot: bot, threadId: bot.id == mainBot?.id ? requestedThreadId : nil, embedded: true, onOpenSettings: { showSettings = true }, onOpenBoardTask: { activeInFlightBoardItem = $0 })
                                .id(bot.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        LunaMausBotChatView(bot: bot, threadId: requestedThreadId, embedded: true, onOpenSettings: { showSettings = true }, onOpenBoardTask: { activeInFlightBoardItem = $0 })
                            .id(bot.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    fallbackTopBar; Divider()
                    ScrollView { emptyBotsCard.lunaReadableWidth(540).padding(16) }.background(LunaColors.background)
                        .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
                }
            }
            .background(LunaColors.background).lunaHideNavigationBar()
            .onChange(of: router.primaryNavigationNonce) { _, _ in
                if !navPath.isEmpty { navPath = NavigationPath() }
                activeInFlightBoardItem = nil; selectedBotId = mainBot?.id; requestedThreadId = router.pendingPrimaryThreadId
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
            .sheet(item: $sidebarQuickModelBot) { target in LunaQuickModelPickerSheet(bot: target, onModelChanged: { store.actionNotice = $0 }, onOpenFullEditor: { sidebarEditingBot = target }) }
            .sheet(item: $sidebarEditingBot) { LunaMausBotModelEditorSheet(bot: $0) { store.actionNotice = $0 } }
            .sheet(isPresented: $showSidebarCreateBot) { LunaMausCreateBotSheet { store.actionNotice = $0 } }
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    QRScanView(found: { code in
                        showQRScanner = false
                        Task {
                            let res = await store.applyUnifiedPairQRCode(code); autoSyncHint = res.message
                            if res.ok { maus.reloadConfigFromPersistence(); await maus.refreshBots(); await maus.refreshInstances(); maus.startEventStreamIfNeeded() }
                        }
                    }, manual: { showQRScanner = false; showMausConfig = true })
                    .navigationTitle("扫描电脑端配对码").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showQRScanner = false } } }
                }
            }
            .task { await ensureMausConnected() }
        }
    }

    private func botDirectorySidebar(selectedId: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("全部助手").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer(); LunaConnectionStatusLight() }
                .padding(.horizontal, 14).padding(.vertical, 12)
            Divider().overlay(LunaColors.separator)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(maus.bots) { bot in
                        let isSelected = (bot.id == selectedId), mode = LunaChatWorkspaceModeStore.shared.effectiveMode(for: bot)
                        Button { LunaHaptics.selection(); selectedBotId = bot.id } label: {
                            HStack(spacing: 9) {
                                LunaMausBotAvatar(bot: bot, size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(bot.name).font(.system(size: 13, weight: isSelected ? .semibold : .medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        if bot.id == mainBot?.id {
                                            Text("主").font(.system(size: 9, weight: .bold)).foregroundStyle(LunaColors.accent).padding(.horizontal, 4).padding(.vertical, 1).background(LunaColors.accentSoft, in: Capsule())
                                        }
                                    }
                                    Text(mode.compactBadgeTitle ?? (bot.title ?? "标准聊天")).font(.system(size: 11)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                if bot.isWorking { Circle().fill(LunaColors.warning).frame(width: 7, height: 7) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(isSelected ? LunaColors.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .contextMenu {
                            Button { sidebarQuickModelBot = bot } label: { Label("切换模型", systemImage: "cpu") }
                            Button { sidebarEditingBot = bot } label: { Label("编辑助手", systemImage: "pencil") }
                        }
                    }
                }.padding(8)
            }
            Divider().overlay(LunaColors.separator)
            Button { showSidebarCreateBot = true } label: {
                HStack(spacing: 6) { Image(systemName: "plus.circle.fill").foregroundStyle(LunaColors.accent); Text("新建助手").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer() }
                    .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.background(LunaColors.surfacePrimary.opacity(0.45))
    }

    private var fallbackTopBar: some View {
        HStack(spacing: 10) {
            LunaLivePrimaryBotAvatar(size: 30)
            Text(mainBot?.name ?? maus.primaryBotName).font(.headline.weight(.bold)).foregroundStyle(LunaColors.primaryText); Spacer()
            LunaConnectionStatusLight()
            LunaNotificationBellButton()
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    .frame(width: 30, height: 30).background(LunaColors.secondaryBackground, in: Circle())
            }.accessibilityLabel("设置")
        }.padding(.horizontal, 14).padding(.vertical, 9).background(LunaColors.background)
    }

    private var emptyBotsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if maus.isLoadingBots { HStack(spacing: 8) { ProgressView(); Text("正在连接主助手…").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText) } }
            else {
                Text("暂未找到主助手").font(.headline).foregroundStyle(LunaColors.primaryText)
                Text(maus.lastError ?? "请下拉刷新或前往设置检查电脑端连接状态。").font(.caption).foregroundStyle(LunaColors.secondaryText)
                Button("重新连接") { Task { await maus.refreshBots(); await maus.refreshInstances() } }.buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var unconfiguredCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let hint = autoSyncHint, !hint.isEmpty { LunaNoticeBanner(title: "连接提示", message: hint, tone: .accent) }
            LunaUnpairedHeroCard(
                title: "扫码直连电脑，马上开始聊天",
                subtitle: "对准电脑屏幕二维码，3 秒建立加密直连，手机电脑同步对话。",
                showAdvancedEntry: true,
                onPrimaryScan: {
                    #if os(macOS)
                    LunaOnboardingState.shared.reopen()
                    #else
                    showQRScanner = true
                    #endif
                },
                onOpenAdvanced: { showMausConfig = true }
            )
        }
    }

    private func ensureMausConnected() async {
        if !maus.isConfigured && !hasTriedAutoSync {
            hasTriedAutoSync = true
            _ = await LunaRemoteConfigSyncService.shared.syncIfNeeded(store: store, force: true)
            maus.reloadConfigFromPersistence()
        }
        maus.ensureGlobalConnection()
    }
}
