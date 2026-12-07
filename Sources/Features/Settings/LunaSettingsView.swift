import SwiftUI

// MARK: - 设置页公共行组件 & 主设置页

struct LunaSettingsNavRow<Destination: View>: View {
    let title, subtitle, icon: String; @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
            } icon: { Image(systemName: icon) }
        }
    }
}

struct LunaSettingsStatusRow: View {
    let title, badgeText: String; let tone: LunaTone
    var body: some View { HStack { Text(title); Spacer(); LunaStatusBadge(text: badgeText, tone: tone) } }
}

struct LunaSettingsView: View {
    @EnvironmentObject private var store: LunaStore
    @Environment(\.dismiss) private var dismiss
    private var mausBot = LunaMausBotStore.shared, remoteSync = LunaRemoteConfigSyncService.shared
    private var archiveSync = LunaAssistantArchiveSyncService.shared, modelTiers = LunaSystemModelTiersStore.shared
    private var configStore = AppConfigStore.shared, avatarSkinStore = BotAvatarSkinStore.shared
    private var notificationsStore = LunaUnifiedNotificationsStore.shared
    @ObservedObject private var watchDiary = LunaWatchDiaryManager.shared

    @State private var showAvatarSkinPicker = false; @State private var showQRScanner = false; @State private var showManualConnectSheet = false; @State private var showPairQRCode = false
    @State private var showAdvancedOptions = false; @State private var isManualSyncing = false
    @State private var syncResultMessage: String? = nil; @State private var syncResultIsError = false

    private var isUnifiedPaired: Bool { mausBot.isConfigured }
    private var isAnySyncing: Bool { isManualSyncing || remoteSync.isSyncing || archiveSync.isSyncing }

    var body: some View {
        NavigationStack {
            Form {
                Section("连接与同步") {
                    HStack(spacing: 12) {
                        LunaBrandMark(size: 38, showGlow: isUnifiedPaired)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isUnifiedPaired ? "已连好" : "还没连接").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text(connectionSubtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        LunaStatusBadge(text: mausBot.isConnected ? "在线" : (isUnifiedPaired ? "重连中" : "未连接"), tone: mausBot.isConnected ? .success : (isUnifiedPaired ? .warning : .neutral))
                    }.padding(.vertical, 4)

                    #if os(macOS)
                    Button { showPairQRCode = true } label: { Label("手机扫码直连", systemImage: "qrcode") }.accessibilityIdentifier("settings.generatePairQR")
                    #else
                    Button { showQRScanner = true } label: { Label("扫码直连电脑", systemImage: "qrcode.viewfinder") }.accessibilityIdentifier("settings.scanQR")
                    if isUnifiedPaired { Button { showPairQRCode = true } label: { Label("给另一台设备扫码", systemImage: "qrcode") }.accessibilityIdentifier("settings.showPairQR") }
                    #endif

                    Button { Task { await runManualSync() } } label: {
                        HStack {
                            Label(isAnySyncing ? "正在同步…" : "立即同步", systemImage: "arrow.triangle.2.circlepath"); Spacer()
                            if isAnySyncing { ProgressView().controlSize(.small) }
                        }
                    }.disabled(isAnySyncing)

                    if let msg = syncResultMessage, !msg.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: syncResultIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(syncResultIsError ? LunaColors.danger : LunaColors.success)
                            Text(msg).font(.caption).foregroundStyle(syncResultIsError ? LunaColors.danger : LunaColors.secondaryText)
                            Spacer(minLength: 4)
                            if syncResultIsError { Button("重试") { Task { await runManualSync() } }.font(.caption.weight(.semibold)) }
                        }
                    }
                }

                Section {
                    Button { LunaHaptics.selection(); showAvatarSkinPicker = true } label: {
                        HStack(spacing: 12) {
                            LunaLivePrimaryBotAvatar(size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("主助手形象").foregroundStyle(LunaColors.primaryText)
                                Text("当前：\(avatarSkinStore.selectedSkin.displayName) · 4 套可选").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }.padding(.vertical, 2)
                    }.buttonStyle(.plain).accessibilityIdentifier("settings.primaryBotAvatarSkin")

                    LunaSettingsNavRow(title: "主力与备选模型", subtitle: "当前主力：\(modelTiers.primaryPreviewText)", icon: "square.stack.3d.up.fill") { LunaSystemModelTiersView() }
                        .accessibilityIdentifier("settings.systemModelTiers")

                    LunaSettingsNavRow(title: "聊天工作台", subtitle: LunaChatWorkspaceModeStore.shared.settingsSummaryText, icon: "rectangle.3.group") { LunaChatWorkspacesSettingsView() }
                        .accessibilityIdentifier("settings.chatWorkspaces")

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("长对话自动精简").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                            if mausBot.isSyncingContextMode { ProgressView().controlSize(.mini) }
                            else { Text("自动生效").font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText) }
                        }
                        LunaContextModeCardsView(selectedMode: mausBot.contextAutoCompactMode, isDisabled: mausBot.isSyncingContextMode) { mode in
                            Task { _ = await mausBot.setContextAutoCompactMode(mode) }
                        }
                    }.padding(.vertical, 4)
                } header: { Text("模型与对话") } footer: { Text("聊得太长时自动整理重点，不用手动清理。") }

                Section("通知与资料") {
                    LunaSettingsNavRow(title: "通知管理", subtitle: notificationsStore.settingsSummaryText, icon: "bell.badge.fill") { LunaUnifiedNotificationsView() }
                        .accessibilityIdentifier("settings.unifiedNotifications")
                    LunaSettingsNavRow(title: "常用文件夹", subtitle: workspaceDirectoriesSummaryText, icon: "folder.fill") { LunaWorkspaceDirectoriesPage() }
                        .accessibilityIdentifier("settings.workspaceDirectories")
                    LunaSettingsNavRow(title: "语音日记设置", subtitle: "原文件：\(watchDiary.settings.audioRetentionPolicy.title) · \(watchDiary.localAudioStorageSummary)", icon: "waveform") { LunaWatchDiarySettingsView() }
                        .accessibilityIdentifier("settings.watchDiary")
                    NavigationLink { LunaArchiveBackupDetailView() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: archiveSync.isArchiveHealthyBadge ? "checkmark.icloud.fill" : "externaldrive.badge.timemachine").foregroundStyle(archiveSync.isArchiveHealthyBadge ? .green : LunaColors.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("个人助理数据保存").foregroundStyle(LunaColors.primaryText)
                                Text(archiveSync.settingsStatusHeadline).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            if archiveSync.isSyncing { ProgressView().controlSize(.small) }
                        }
                    }
                }

                Section {
                    DisclosureGroup("高级连接（一般不用动）", isExpanded: $showAdvancedOptions) {
                        LunaSettingsNavRow(title: "AI 账号与模型来源", subtitle: modelSourcesSummaryText, icon: "person.2.badge.key") { LunaModelSourcesView() }.accessibilityIdentifier("settings.modelSources")
                        LunaSettingsNavRow(title: "手动填写连接信息", subtitle: connectionSummaryText, icon: "network") { LunaAPISettingsPage() }.accessibilityIdentifier("settings.apiAndRelay")
                    }
                } footer: { Text("默认已自动配好，一般不需要动这里。") }

                Section {
                    NavigationLink { LunaReleaseHistoryView() } label: {
                        HStack { Label("关于与版本", systemImage: "info.circle"); Spacer(); Text("v\(LunaAnnouncementCenter.shared.currentAppVersion)").font(.caption).foregroundStyle(LunaColors.secondaryText) }
                    }
                }
            }
            .lunaReadableWidth(780).navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .task {
                async let t: Void = modelTiers.refreshIfNeeded()
                async let n: Void = notificationsStore.refreshIfNeeded()
                if mausBot.isConfigured {
                    async let b: Void = mausBot.bots.isEmpty ? mausBot.refreshBots() : ()
                    async let i: Void = mausBot.instances.isEmpty ? mausBot.refreshInstances() : ()
                    _ = await (t, n, b, i)
                } else { _ = await (t, n) }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showPairQRCode) { LunaPairQRCodeSheet() }
            .sheet(isPresented: $showAvatarSkinPicker) { LunaAvatarSkinPickerSheet() }
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    QRScanView(
                        found: { raw in showQRScanner = false; Task { if (await store.applyUnifiedPairQRCode(raw)).ok { dismiss() } } },
                        manual: {
                            showQRScanner = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showManualConnectSheet = true }
                        }
                    )
                        .navigationTitle("扫码直连电脑").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showQRScanner = false } } }
                }
            }
            .sheet(isPresented: $showManualConnectSheet) {
                LunaMausBotConfigSheet(onSaved: {
                    Task { await runManualSync() }
                }, onScanQR: {
                    showQRScanner = true
                })
            }
        }
    }

    private func runManualSync() async {
        guard isUnifiedPaired else { syncResultIsError = true; syncResultMessage = "还没连上电脑端，请先扫码连接后再同步。"; return }
        isManualSyncing = true; syncResultMessage = nil; syncResultIsError = false; defer { isManualSyncing = false }
        async let cap: Void = ServerCapabilitiesStore.shared.refreshIfNeeded(force: true)
        _ = await remoteSync.syncIfNeeded(store: store, force: true)
        await cap
        let caps = ServerCapabilitiesStore.shared
        async let b: Void = mausBot.refreshBots()
        async let i: Void = mausBot.refreshInstances()
        async let t: Void = caps.supportsModelTiers ? modelTiers.refreshIfNeeded(force: true) : ()
        async let n: Void = caps.supportsUnifiedNotifications ? notificationsStore.refreshIfNeeded(force: true) : ()
        async let a: Void = caps.supportsAssistantArchive ? archiveSync.syncAndPruneIfNeeded(force: true) : ()
        _ = await (b, i, t, n, a)
        if let err = modelTiers.lastError, !err.isEmpty, !mausBot.isConnected {
            syncResultIsError = true; syncResultMessage = "同步未完全成功，请检查网络后点重试。"
        } else { LunaHaptics.success(); syncResultIsError = false; syncResultMessage = "同步完成，助手与模型都已是最新状态。" }
    }

    private var connectionSubtitle: String {
        if !isUnifiedPaired {
            #if os(macOS)
            return "连好后生成二维码，手机一扫即用"
            #else
            return "扫一下电脑上的二维码就能连上"
            #endif
        }
        return mausBot.bots.isEmpty ? "可以直接开始聊天" : "已同步 \(mausBot.bots.count) 位助手，手机电脑通用"
    }

    private var modelSourcesSummaryText: String {
        let active = mausBot.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
        var accounts = Set(active.filter { $0.sourceType == .account }.map { $0.cleanSourceName.lowercased() })
        var apis = Set(active.filter { $0.sourceType == .api }.map { $0.cleanSourceName.lowercased() })
        for opt in modelTiers.availableModels { if opt.sourceType == .account { accounts.insert(opt.sourceName.lowercased()) } else { apis.insert(opt.sourceName.lowercased()) } }
        return (accounts.isEmpty && apis.isEmpty) ? "已自动配置" : "\(accounts.count) 个登录账号 · \(apis.count) 条 API 线路"
    }

    private var workspaceDirectoriesSummaryText: String {
        let k = configStore.knowledgeDirs.count, p = configStore.projectDirs.count
        if k == 0 && p == 0 {
            #if os(macOS)
            return "还没选，点这里选知识库和项目"
            #else
            return "在电脑上选好后扫码自动同步"
            #endif
        }
        return "知识库 \(k) 个 · 项目 \(p) 个"
    }

    private var connectionSummaryText: String {
        let hasRelay = !AppConfigStore.shared.config.api.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return isUnifiedPaired ? (hasRelay ? "均已连好" : "主服务已连好") : "尚未设置"
    }
}

private struct LunaArchiveBackupDetailView: View {
    private var archiveSync = LunaAssistantArchiveSyncService.shared
    var body: some View {
        Form {
            Section("当前备份状态") {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: archiveSync.isArchiveHealthyBadge ? "checkmark.icloud.fill" : "externaldrive.badge.timemachine").font(.title2).foregroundStyle(archiveSync.isArchiveHealthyBadge ? .green : LunaColors.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(archiveSync.settingsStatusHeadline).font(.subheadline.weight(.semibold))
                        Text(archiveSync.settingsStatusDetail).font(.caption).foregroundStyle(LunaColors.secondaryText)
                    }
                }.padding(.vertical, 4)
                Button { Task { await archiveSync.syncAndPruneIfNeeded(force: true) } } label: {
                    HStack { Label(archiveSync.isSyncing ? "正在备份…" : "立即备份到电脑端", systemImage: "arrow.clockwise.icloud"); Spacer(); if archiveSync.isSyncing { ProgressView().controlSize(.small) } }
                }.disabled(archiveSync.isSyncing)
            }
            Section("保存规则") {
                Text("轨迹、健康与语音日记会先同步到已连接的电脑端并收到保存确认，超过 60 天后才会清理本机缓存；未确认同步的数据绝不会被删除。").font(.footnote).foregroundStyle(LunaColors.secondaryText)
            }
        }.lunaReadableWidth(780).navigationTitle("个人助理数据保存").navigationBarTitleDisplayMode(.inline)
    }
}
