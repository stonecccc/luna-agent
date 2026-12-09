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
    @Environment(LunaStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private var mausBot = LunaMausBotStore.shared, remoteSync = LunaRemoteConfigSyncService.shared
    private var archiveSync = LunaAssistantArchiveSyncService.shared, modelTiers = LunaSystemModelTiersStore.shared
    private var configStore = AppConfigStore.shared, avatarSkinStore = BotAvatarSkinStore.shared
    private var notificationsStore = LunaUnifiedNotificationsStore.shared
    private var watchDiary = LunaWatchDiaryManager.shared
    private var iCloudSync = LunaICloudSyncService.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var diagnosticsBridge = LunaClientDiagnosticsBridge.shared
    #if os(macOS)
    private var directConnectSettings = LunaDirectConnectSettingsStore.shared
    #endif

    @State private var showAvatarSkinPicker = false; @State private var showQRScanner = false; @State private var showManualConnectSheet = false; @State private var showPairQRCode = false; @State private var showPastePairKeySheet = false
    @State private var showAdvancedOptions = false; @State private var isManualSyncing = false
    @State private var syncResultMessage: String? = nil; @State private var syncResultIsError = false
    @State private var showDirectVoiceKeySheet = false
    @State private var directVoiceKeyDraft = ""
    @State private var hasDirectVoiceKey = LunaKeychain.hasGoogleLiveAPIKey

    private var isUnifiedPaired: Bool { mausBot.isConfigured }
    private var isAnySyncing: Bool { isManualSyncing || remoteSync.isSyncing || archiveSync.isSyncing }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        LunaBrandMark(size: 38, showGlow: isUnifiedPaired)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isUnifiedPaired ? "我的电脑已连接" : "尚未连接电脑").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            Text(connectionSubtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                        Spacer()
                        LunaStatusBadge(
                            text: mausBot.isConnected ? endpointRouter.activeChannelBadgeText : (isUnifiedPaired ? "重连中" : "未连接"),
                            tone: mausBot.isConnected ? (endpointRouter.resolvedActiveEndpointKind.isDirectChannel ? .success : .neutral) : (isUnifiedPaired ? .warning : .neutral)
                        )
                    }.padding(.vertical, 4)

                    #if os(macOS)
                    Button { showPairQRCode = true } label: { Label("手机扫码直连", systemImage: "qrcode") }.accessibilityIdentifier("settings.generatePairQR")

                    Button { showPastePairKeySheet = true } label: {
                        Label("粘贴连接密钥", systemImage: "key.horizontal")
                    }
                    .accessibilityIdentifier("settings.pastePairKey")

                    if isUnifiedPaired && directConnectSettings.isSupported {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("实时语音直连密钥")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(LunaColors.primaryText)
                                        Text(ServerCapabilitiesStore.shared.supportsGeminiLive
                                             ? "当前已由电脑端自动接通，无需额外填写。"
                                             : (hasDirectVoiceKey ? "已保存在本机钥匙串，可在任意会话一键开启实时语音。" : "无电脑端语音通道时，可填入你自己的 Google 语音密钥直接通话。"))
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                } icon: {
                                    Image(systemName: "waveform.circle")
                                        .foregroundStyle(LunaGeminiLiveSession.isVoiceCallAvailable ? LunaColors.accent : LunaColors.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Button(hasDirectVoiceKey ? "更换" : "填写") {
                                    directVoiceKeyDraft = ""
                                    showDirectVoiceKeySheet = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            if hasDirectVoiceKey {
                                Button(role: .destructive) {
                                    LunaKeychain.deleteGoogleLiveAPIKey()
                                    hasDirectVoiceKey = false
                                } label: {
                                    Text("清除本机语音密钥")
                                        .font(.caption)
                                }
                                .padding(.leading, 28)
                            }
                        }
                        .padding(.vertical, 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { directConnectSettings.ipv6DirectEnabled },
                                set: { nextVal in
                                    LunaHaptics.selection()
                                    Task { await directConnectSettings.setIPv6DirectEnabled(nextVal) }
                                }
                            )) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("外出 IPv6 直连")
                                            if directConnectSettings.isUpdating {
                                                ProgressView().controlSize(.mini)
                                            } else {
                                                LunaStatusBadge(
                                                    text: directConnectSettings.ipv6DirectEnabled ? "已开启" : "默认关闭",
                                                    tone: directConnectSettings.ipv6DirectEnabled ? .success : .neutral
                                                )
                                            }
                                        }
                                        Text(directConnectSettings.ipv6DirectEnabled
                                             ? "外出用流量时优先直连家里电脑，回复更快，已开启自动防骚扰保护。"
                                             : "默认关闭，不向外部开放直连入口；外出时自动走安全云端通道，在家仍享极速直连。")
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                } icon: {
                                    Image(systemName: directConnectSettings.ipv6DirectEnabled ? "bolt.shield.fill" : "shield.fill")
                                        .foregroundStyle(directConnectSettings.ipv6DirectEnabled ? LunaColors.success : LunaColors.secondaryText)
                                }
                            }
                            .disabled(directConnectSettings.isUpdating)
                            .accessibilityIdentifier("settings.macIPv6DirectToggle")

                            if !directConnectSettings.hasGlobalIpv6 {
                                HStack(spacing: 6) {
                                    Image(systemName: "info.circle").font(.caption).foregroundStyle(LunaColors.warning)
                                    Text("当前网络未检测到公网 IPv6 地址，开启后需家里宽带支持才会生效。")
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                .padding(.leading, 28)
                            }

                            if let err = directConnectSettings.errorMessage, !err.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(LunaColors.danger)
                                    Text(err).font(.caption).foregroundStyle(LunaColors.danger)
                                    Spacer(minLength: 4)
                                    Button("重试") {
                                        Task { await directConnectSettings.refreshIfNeeded(force: true) }
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                                .padding(.leading, 28)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    #else
                    Button { showQRScanner = true } label: {
                        Label(isUnifiedPaired ? "重新扫码配对" : "扫码配对", systemImage: "qrcode.viewfinder")
                    }
                    .accessibilityIdentifier("settings.scanQR")

                    Button { showPastePairKeySheet = true } label: {
                        Label("粘贴连接密钥", systemImage: "key.horizontal")
                    }
                    .accessibilityIdentifier("settings.pastePairKey")
                    #endif

                    LunaSettingsNavRow(title: "连接与中转服务", subtitle: connectionSummaryText, icon: "network") { LunaAPISettingsPage() }
                        .accessibilityIdentifier("settings.apiAndRelay")

                    if let msg = syncResultMessage, !msg.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: syncResultIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(syncResultIsError ? LunaColors.danger : LunaColors.success)
                            Text(msg).font(.caption).foregroundStyle(syncResultIsError ? LunaColors.danger : LunaColors.secondaryText)
                            Spacer(minLength: 4)
                            if syncResultIsError { Button("重试") { Task { await runManualSync() } }.font(.caption.weight(.semibold)) }
                        }
                    }
                } header: { Text("我的电脑连接") } footer: {
                    #if os(macOS)
                    Text("按 ⌘R 或点连接状态按钮可随时刷新助手、模型与通知状态。")
                    #else
                    Text("下拉页面即可随时刷新助手、模型与通知状态。")
                    #endif
                }

                Section {
                    LunaSettingsNavRow(title: "AI 模型与账号", subtitle: modelSourcesSummaryText, icon: "brain.head.profile") { LunaModelSourcesView() }
                        .accessibilityIdentifier("settings.modelSources")

                    LunaSettingsNavRow(title: "主力与备选模型", subtitle: "当前主力：\(modelTiers.primaryPreviewText)", icon: "square.stack.3d.up.fill") { LunaSystemModelTiersView() }
                        .accessibilityIdentifier("settings.systemModelTiers")

                    LunaSettingsNavRow(title: "通知偏好", subtitle: notificationsStore.settingsSummaryText, icon: "bell.badge.fill") { LunaNotificationPreferencesView(isPresentedAsSheet: false) }
                        .accessibilityIdentifier("settings.unifiedNotifications")

                    LunaSettingsNavRow(
                        title: "个人助理与录音",
                        subtitle: "录音保留：\(watchDiary.settings.audioRetentionPolicy.title) · \(archiveSync.isArchiveHealthyBadge ? "已同步备份" : watchDiary.localAudioStorageSummary)",
                        icon: "waveform"
                    ) { LunaWatchDiarySettingsView() }
                        .accessibilityIdentifier("settings.watchDiary")

                    Button { LunaHaptics.selection(); showAvatarSkinPicker = true } label: {
                        HStack(spacing: 12) {
                            LunaLivePrimaryBotAvatar(size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("主助手形象").foregroundStyle(LunaColors.primaryText)
                                Text("当前：\(avatarSkinStore.selectedSkin.displayName)").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }.padding(.vertical, 2)
                    }.buttonStyle(.plain).accessibilityIdentifier("settings.primaryBotAvatarSkin")

                    #if os(macOS)
                    LunaSettingsNavRow(title: "常用文件夹", subtitle: workspaceDirectoriesSummaryText, icon: "folder.fill") { LunaWorkspaceDirectoriesPage() }
                        .accessibilityIdentifier("settings.workspaceDirectories")
                    #endif

                    Toggle(isOn: Binding(
                        get: { iCloudSync.isSyncEnabled },
                        set: { enabled in
                            LunaHaptics.selection()
                            iCloudSync.setSyncEnabled(enabled)
                        }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("iCloud 同步")
                                    LunaStatusBadge(text: iCloudSync.statusBadgeText, tone: iCloudSync.statusTone)
                                }
                                Text(iCloudSync.statusSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(2)
                            }
                        } icon: {
                            Image(systemName: iCloudSync.isSyncEnabled && iCloudSync.isICloudAvailable ? "icloud.fill" : "icloud")
                                .foregroundStyle(iCloudSync.isSyncEnabled && iCloudSync.isICloudAvailable ? LunaColors.accent : LunaColors.secondaryText)
                        }
                    }
                    .accessibilityIdentifier("settings.iCloudSyncToggle")

                    LunaSettingsNavRow(
                        title: "我的主机节点",
                        subtitle: LunaICloudMeshCoordinator.shared.syncedNodes.isEmpty
                            ? "同 Apple 账号自动发现名下主机与动态 IPv6"
                            : "已同步 \(LunaICloudMeshCoordinator.shared.syncedNodes.count) 台主机 · 一键切换与查看全部机器人",
                        icon: "desktopcomputer.and.macbook"
                    ) {
                        LunaMeshNodesManagementView()
                    }
                    .accessibilityIdentifier("settings.meshNodes")
                } footer: {
                    Text("通过你的 Apple 账号自动同步外观、偏好、名下主机与动态 IPv6 地址，连接密钥经 iCloud 钥匙串端到端加密同步。")
                }

                Section {
                    DisclosureGroup("高级设置", isExpanded: $showAdvancedOptions) {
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

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("实时语音直连密钥")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(LunaColors.primaryText)
                                        Text(ServerCapabilitiesStore.shared.supportsGeminiLive
                                             ? "当前已由电脑端自动接通，无需额外填写。"
                                             : (hasDirectVoiceKey ? "已保存在本机钥匙串，可在任意会话一键开启实时语音。" : "无电脑端语音通道时，可填入你自己的 Google 语音密钥直接通话。"))
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                } icon: {
                                    Image(systemName: "waveform.circle")
                                        .foregroundStyle(LunaGeminiLiveSession.isVoiceCallAvailable ? LunaColors.accent : LunaColors.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Button(hasDirectVoiceKey ? "更换" : "填写") {
                                    directVoiceKeyDraft = ""
                                    showDirectVoiceKeySheet = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            if hasDirectVoiceKey {
                                Button(role: .destructive) {
                                    LunaKeychain.deleteGoogleLiveAPIKey()
                                    hasDirectVoiceKey = false
                                } label: {
                                    Text("清除本机语音密钥")
                                        .font(.caption)
                                }
                                .padding(.leading, 28)
                            }
                        }
                        .padding(.vertical, 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { diagnosticsBridge.isEnabled },
                                set: { next in
                                    LunaHaptics.selection()
                                    diagnosticsBridge.isEnabled = next
                                }
                            )) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("允许电脑端远程联调测试")
                                            if diagnosticsBridge.isEnabled {
                                                LunaStatusBadge(
                                                    text: diagnosticsBridge.isStreamConnected ? "已连接" : "等待连接",
                                                    tone: diagnosticsBridge.isStreamConnected ? .success : .neutral
                                                )
                                            }
                                        }
                                        Text("默认关闭。开启后仅向已配对本机网关上报网络诊断状态，绝不上传任何聊天内容。")
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                } icon: {
                                    Image(systemName: "antenna.radiowaves.left.and.right")
                                        .foregroundStyle(diagnosticsBridge.isEnabled ? LunaColors.accent : LunaColors.secondaryText)
                                }
                            }
                            .accessibilityIdentifier("settings.remoteDiagnosticsToggle")

                            if diagnosticsBridge.isEnabled, let summary = diagnosticsBridge.lastCommandSummary, !summary.isEmpty {
                                Text(summary)
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .padding(.leading, 28)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } footer: { Text("默认已自动配好，一般不用动这里。") }

                Section {
                    NavigationLink { LunaReleaseHistoryView() } label: {
                        HStack { Label("关于与版本", systemImage: "info.circle"); Spacer(); Text("v\(LunaAnnouncementCenter.shared.currentAppVersion)").font(.caption).foregroundStyle(LunaColors.secondaryText) }
                    }
                }
            }
            .sheet(isPresented: $showDirectVoiceKeySheet) {
                NavigationStack {
                    Form {
                        Section {
                            SecureField("粘贴你的 Google 语音密钥", text: $directVoiceKeyDraft)
                                .textContentType(.password)
                                #if os(iOS)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                #endif
                        } header: {
                            Text("Google 实时语音密钥")
                        } footer: {
                            Text("仅加密保存在本机钥匙串，不上传服务器，随时可清除。")
                        }
                        Section {
                            Button {
                                let cleaned = directVoiceKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !cleaned.isEmpty else { return }
                                LunaKeychain.saveGoogleLiveAPIKey(cleaned)
                                hasDirectVoiceKey = LunaKeychain.hasGoogleLiveAPIKey
                                showDirectVoiceKeySheet = false
                            } label: {
                                Text("保存密钥")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .disabled(directVoiceKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .navigationTitle("实时语音密钥")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showDirectVoiceKeySheet = false }
                        }
                    }
                }
                #if os(macOS)
                .frame(minWidth: 360, idealWidth: 400, minHeight: 240, idealHeight: 260)
                #endif
            }
            .refreshable { await runManualSync() }
            .lunaReadableWidth(780).navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .task {
                async let t: Void = modelTiers.refreshIfNeeded()
                async let n: Void = notificationsStore.refreshIfNeeded()
                if mausBot.isConfigured {
                    async let b: Void = mausBot.bots.isEmpty ? mausBot.refreshBots() : ()
                    async let i: Void = mausBot.instances.isEmpty ? mausBot.refreshInstances() : ()
                    #if os(macOS)
                    async let dc: Void = directConnectSettings.refreshIfNeeded()
                    _ = await (t, n, b, i, dc)
                    #else
                    _ = await (t, n, b, i)
                    #endif
                } else { _ = await (t, n) }
            }
            #if !os(macOS)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            #endif
            #if os(macOS)
            .sheet(isPresented: $showPairQRCode) { LunaPairQRCodeSheet() }
            #endif
            .sheet(isPresented: $showPastePairKeySheet) {
                #if os(macOS)
                LunaPastePairKeySheet(
                    onSwitchToScan: nil,
                    onConnected: { dismiss() }
                )
                .environment(store)
                #else
                LunaPastePairKeySheet(
                    onSwitchToScan: { showQRScanner = true },
                    onConnected: { dismiss() }
                )
                .environment(store)
                #endif
            }
            .sheet(isPresented: $showAvatarSkinPicker) { LunaAvatarSkinPickerSheet() }
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    QRScanView(
                        found: { raw in showQRScanner = false; Task { if (await store.applyUnifiedPairQRCode(raw)).ok { dismiss() } } },
                        manual: {
                            showQRScanner = false
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250))
                                showManualConnectSheet = true
                            }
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
        iCloudSync.refreshAvailability()
        if iCloudSync.isSyncEnabled && iCloudSync.isICloudAvailable {
            iCloudSync.syncNow(reason: "settings-refresh")
        }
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
        #if os(macOS)
        async let dc: Void = directConnectSettings.refreshIfNeeded(force: true)
        _ = await (b, i, t, n, a, dc)
        #else
        _ = await (b, i, t, n, a)
        #endif
        if let err = modelTiers.lastError, !err.isEmpty, !mausBot.isConnected {
            syncResultIsError = true; syncResultMessage = "同步未完全成功，请检查网络后点重试。"
        } else { LunaHaptics.success(); syncResultIsError = false; syncResultMessage = "同步完成，助手与模型都已是最新状态。" }
    }

    private var connectionSubtitle: String {
        if !isUnifiedPaired {
            #if os(macOS)
            return "连好后生成二维码与连接密钥，手机一扫或粘贴即用"
            #else
            return "扫电脑二维码或粘贴连接密钥即可连上"
            #endif
        }
        return mausBot.bots.isEmpty ? "可以直接开始聊天" : "已同步 \(mausBot.bots.count) 位助手，手机电脑通用"
    }

    private var modelSourcesSummaryText: String {
        let active = mausBot.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
        let readyCount = active.filter(\.isAvailable).count
        var accounts = Set(active.filter { $0.sourceType == .account }.map { $0.cleanSourceName.lowercased() })
        var apis = Set(active.filter { $0.sourceType == .api }.map { $0.cleanSourceName.lowercased() })
        for opt in modelTiers.availableModels { if opt.sourceType == .account { accounts.insert(opt.sourceName.lowercased()) } else { apis.insert(opt.sourceName.lowercased()) } }
        if mausBot.isConfigured && !active.isEmpty && readyCount == 0 {
            return "还没配模型，点这里 10 秒配好"
        }
        return (accounts.isEmpty && apis.isEmpty) ? "点这里登录账号或填密钥" : "\(accounts.count) 个账号 · \(apis.count) 项密钥服务"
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
        LunaAppServices.shared.unifiedConnectionSnapshot().summaryText
    }
}
