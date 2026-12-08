#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI

// MARK: - macOS 原生独立多页签设置窗口（⌘, 呼出，4 页签，零移动端下拉/完成残留）

struct LunaMacSettingsWindow: View {
    @Environment(LunaStore.self) private var store
    @State private var selectedTab: SettingsTab = .general

    enum SettingsTab: Hashable {
        case general
        case assistant
        case notifications
        case advanced
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            LunaMacGeneralSettingsTab()
                .environment(store)
                .tabItem {
                    Label("通用与连接", systemImage: "link.circle")
                }
                .tag(SettingsTab.general)

            LunaMacAssistantSettingsTab()
                .environment(store)
                .tabItem {
                    Label("助手与模型", systemImage: "sparkles")
                }
                .tag(SettingsTab.assistant)

            LunaMacNotificationsSettingsTab()
                .environment(store)
                .tabItem {
                    Label("通知与提醒", systemImage: "bell.badge")
                }
                .tag(SettingsTab.notifications)

            LunaMacAdvancedSettingsTab()
                .environment(store)
                .tabItem {
                    Label("高级与关于", systemImage: "slider.horizontal.3")
                }
                .tag(SettingsTab.advanced)
        }
        .frame(minWidth: 600, idealWidth: 620, maxWidth: 660, minHeight: 440, idealHeight: 520, maxHeight: 680)
    }
}

// MARK: - 页签 1：通用与连接（原生 grouped Form）

private struct LunaMacGeneralSettingsTab: View {
    @Environment(LunaStore.self) private var store
    private var mausBot = LunaMausBotStore.shared
    private var configStore = AppConfigStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var directConnectSettings = LunaDirectConnectSettingsStore.shared
    private var iCloudSync = LunaICloudSyncService.shared
    @Bindable private var router = AppRouter.shared

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String? = nil
    @State private var isRefreshing = false
    @State private var refreshFeedback: String? = nil
    @State private var showPairQRCode = false
    @State private var showPastePairKeySheet = false
    @State private var isCopyingKey = false
    @State private var copyKeyFeedback: String? = nil
    @State private var probedLocalServerEnvId: String? = nil
    @State private var probedLocalServerBaseURL: String? = nil
    @State private var isSwitchingToLocalHost = false

    private var isUnifiedPaired: Bool { mausBot.isConfigured }

    private var hostRelation: LunaMacHostRelation {
        LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: mausBot.baseURL,
            isConfigured: isUnifiedPaired,
            serverEnvironmentId: configStore.config.api.serverEnvironmentId,
            localServerEnvId: probedLocalServerEnvId
        )
    }

    private var connectionTitle: String {
        switch hostRelation {
        case .localHost:
            return "我的电脑已连接"
        case .remoteClient:
            return "已连接远端主控电脑"
        case .unpaired:
            return "尚未连接主控电脑"
        }
    }

    private var connectionSubtitle: String {
        if mausBot.isConnected {
            let botCount = mausBot.bots.count
            if botCount > 0 {
                return "已连接 \(botCount) 位助手，实时同步中"
            }
            return hostRelation == .remoteClient ? "已连接远端主控电脑" : "已连接本机助手"
        }
        switch hostRelation {
        case .localHost:
            return "正在尝试重新连上本机助手…"
        case .remoteClient:
            return "正在尝试重新连上远端主控电脑…"
        case .unpaired:
            return "粘贴主控电脑的连接密钥即可直连，或让手机扫码连上本机"
        }
    }

    var body: some View {
        Form {
            Section(hostRelation == .remoteClient ? "主控电脑连接" : "本机连接与设备配对") {
                HStack(spacing: 12) {
                    LunaBrandMark(size: 38, showGlow: isUnifiedPaired)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(connectionTitle)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            LunaStatusBadge(
                                text: mausBot.isConnected ? endpointRouter.activeChannelBadgeText : (isUnifiedPaired ? "重连中" : "未连接"),
                                tone: mausBot.isConnected ? (endpointRouter.resolvedActiveEndpointKind.isDirectChannel ? .success : .neutral) : (isUnifiedPaired ? .warning : .neutral)
                            )
                        }
                        Text(connectionSubtitle)
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)

                HStack(spacing: 10) {
                    if hostRelation == .localHost {
                        Button {
                            showPairQRCode = true
                        } label: {
                            Label("手机 / iPad 扫码配对", systemImage: "qrcode")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LunaColors.accent)
                        .accessibilityIdentifier("settings.generatePairQR")

                        Button {
                            Task { await copyQuickConnectionKey() }
                        } label: {
                            HStack(spacing: 5) {
                                if isCopyingKey {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: copyKeyFeedback != nil ? "checkmark.circle.fill" : "key.horizontal")
                                        .foregroundStyle(copyKeyFeedback != nil ? LunaColors.success : Color.primary)
                                }
                                Text(copyKeyFeedback ?? "一键复制连接密钥")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isCopyingKey)
                        .accessibilityIdentifier("settings.copyPairKey")
                    } else {
                        Button {
                            showPastePairKeySheet = true
                        } label: {
                            Label(hostRelation == .remoteClient ? "切换主控电脑" : "粘贴连接密钥", systemImage: "key.horizontal.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LunaColors.accent)
                        .accessibilityIdentifier("settings.pastePairKey")

                        if hostRelation == .unpaired {
                            Button {
                                showPairQRCode = true
                            } label: {
                                Label("显示本机配对码", systemImage: "qrcode")
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("settings.generatePairQR")
                        }
                    }

                    Button {
                        Task { await runManualRefresh() }
                    } label: {
                        HStack(spacing: 5) {
                            if isRefreshing { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "arrow.clockwise") }
                            Text(isRefreshing ? "刷新中…" : "刷新状态")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRefreshing)

                    Spacer()
                }

                Text("让手机、iPad 或另一台电脑连上这台 Mac，随时扫码或复制连接密钥即可配对。")
                    .font(LunaTypography.meta)
                    .foregroundStyle(LunaColors.secondaryText)

                if hostRelation == .localHost {
                    Button {
                        showPastePairKeySheet = true
                    } label: {
                        Label("粘贴新的连接密钥，改连其他主控电脑", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("settings.pastePairKey")
                } else if hostRelation == .remoteClient {
                    Button {
                        Task { await switchToLocalMacServer() }
                    } label: {
                        HStack(spacing: 5) {
                            if isSwitchingToLocalHost {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "desktopcomputer")
                            }
                            Text(isSwitchingToLocalHost ? "正在连接本机助手…" : "改连本机助手")
                        }
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.link)
                    .disabled(isSwitchingToLocalHost)
                    .accessibilityIdentifier("settings.switchToLocalHost")
                }

                if let refreshFeedback, !refreshFeedback.isEmpty {
                    Text(refreshFeedback)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }

            Section("桌面习惯与同步") {
                Toggle(isOn: Binding(
                    get: { launchAtLogin },
                    set: { enable in setLaunchAtLogin(enable) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("登录 Mac 时自动启动")
                        Text("开机后自动常驻顶部菜单栏，手机随时扫码或对话不断线。")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }

                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(LunaColors.warning)
                }

                Picker("发送消息快捷键", selection: $router.macReturnSendsMessage) {
                    Text("Return 发送 / ⇧Return 换行").tag(true)
                    Text("⌘Return 发送 / Return 换行").tag(false)
                }
                .pickerStyle(.menu)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("阅读字号大小")
                        Spacer()
                        Picker("", selection: Binding(
                            get: {
                                if router.macFontScale <= 0.95 { return 0.92 }
                                if router.macFontScale >= 1.07 { return 1.12 }
                                return 1.0
                            },
                            set: { router.macFontScale = $0 }
                        )) {
                            Text("紧凑").tag(0.92)
                            Text("标准").tag(1.0)
                            Text("舒适").tag(1.12)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    Text("当前缩放 \(Int((router.macFontScale * 100).rounded()))%，随时可用 ⌘+ 放大、⌘- 缩小、⌘0 还原。")
                        .font(LunaTypography.meta)
                        .foregroundStyle(LunaColors.secondaryText)
                }

                if isUnifiedPaired && directConnectSettings.isSupported {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { directConnectSettings.ipv6DirectEnabled },
                            set: { nextVal in
                                Task { await directConnectSettings.setIPv6DirectEnabled(nextVal) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("外出自动直连保护")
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
                        }
                        .disabled(directConnectSettings.isUpdating)

                        if !directConnectSettings.hasGlobalIpv6 {
                            Text("提示：当前网络未检测到公网直连地址，开启后需家里宽带支持才会生效。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }

                Toggle(isOn: Binding(
                    get: { iCloudSync.isSyncEnabled },
                    set: { iCloudSync.setSyncEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("iCloud 同步外观与偏好")
                            LunaStatusBadge(text: iCloudSync.statusBadgeText, tone: iCloudSync.statusTone)
                        }
                        Text("只同步外观和常用偏好，账号密码仅保存在你的设备里。")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }

            Section("常用文件夹") {
                LunaWorkspaceDirectoriesEditor(showSyncAction: true)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPairQRCode) {
            LunaPairQRCodeSheet(preferredLocalBaseURL: probedLocalServerBaseURL)
        }
        .sheet(isPresented: $showPastePairKeySheet) {
            LunaPastePairKeySheet(onConnected: {
                refreshFeedback = "已连上新的主控电脑，正在同步最新状态"
                Task { await refreshLocalServerProbe() }
            })
            .environment(store)
        }
        .task {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            if mausBot.isConfigured {
                async let dc: Void = directConnectSettings.refreshIfNeeded()
                async let probe: Void = refreshLocalServerProbe()
                _ = await (dc, probe)
            }
        }
    }

    private func refreshLocalServerProbe() async {
        let found = await endpointRouter.discoverLocalMacServer(timeoutSeconds: 1.0)
        probedLocalServerEnvId = found?.envId
        probedLocalServerBaseURL = found?.baseURL
    }

    private func switchToLocalMacServer() async {
        isSwitchingToLocalHost = true
        defer { isSwitchingToLocalHost = false }
        if let found = await endpointRouter.discoverLocalMacServer(timeoutSeconds: 1.5) {
            probedLocalServerEnvId = found.envId
            probedLocalServerBaseURL = found.baseURL
            // 先彻底清空旧远端主控机状态（TLS 证书指纹、端点列表、Token、直连身份与旧 envId）再写入本机配置
            LunaDirectTLSPinningStore.shared.replacePins(from: [])
            configStore.updateAPI({ api in
                api.resetForLocalHost(baseURL: found.baseURL, envId: found.envId)
            }, message: "已切回本机助手")
            mausBot.applyConfig(baseURL: found.baseURL, token: nil, clearToken: true)
            await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
            await directConnectSettings.refreshIfNeeded(force: true)
            refreshFeedback = "已改连本机助手，正在同步最新状态"
        } else {
            probedLocalServerEnvId = nil
            probedLocalServerBaseURL = nil
            refreshFeedback = "这台电脑还没启动本机助手，请先启动后再试，或继续使用远端主控电脑。"
        }
    }

    private func copyQuickConnectionKey() async {
        isCopyingKey = true
        defer { isCopyingKey = false }
        let base: String
        if let localBase = probedLocalServerBaseURL, !localBase.isEmpty {
            base = localBase
        } else {
            base = mausBot.baseURL.isEmpty ? "http://127.0.0.1:8799" : mausBot.baseURL
        }
        // 严禁静默降级复制含永久凭据的 v2 静态载荷，默认仅放行 5 分钟一次性 v3 票据（LUNA-KEY-3）
        guard let ticket = await endpointRouter.mintLocalV3PairingTicket(localBaseURL: base, overrideRemoteURL: nil, includeExtra: true),
              let key = LunaPairPayloadParser.makeConnectionKey(from: ticket.qrURL) else {
            refreshFeedback = endpointRouter.lastPairingMintFailureHint
                ?? "暂时没生成 5 分钟一次性安全密钥，请点「显示二维码与连接密钥」刷新或一键修复直连。"
            return
        }
        LunaClipboard.copy(key)
        copyKeyFeedback = "已复制安全密钥"
        refreshFeedback = "已复制 5 分钟一次性连接密钥，在另一台 Mac、手机或 iPad 的设置里点「粘贴连接密钥」即可直连。"
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            copyKeyFeedback = nil
        }
    }

    private func setLaunchAtLogin(_ enable: Bool) {
        launchAtLoginError = nil
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = "暂未能更改开机自启状态，请在「系统设置 → 通用 → 登录项」中调整。"
        }
    }

    private func runManualRefresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
        if mausBot.isConfigured {
            async let dc: Void = directConnectSettings.refreshIfNeeded(force: true)
            async let probe: Void = refreshLocalServerProbe()
            _ = await (dc, probe)
        }
        refreshFeedback = mausBot.isConnected
            ? "已刷新最新状态"
            : (hostRelation == .remoteClient ? "暂未连上主控电脑，请检查网络或重新粘贴连接密钥" : "暂未连上本机助手，请确认服务已启动")
    }
}

// MARK: - 页签 2：助手与模型（零手机推栈，行内操作 + 轻量弹窗）

private struct LunaMacAssistantSettingsTab: View {
    @Environment(LunaStore.self) private var store
    private var avatarSkinStore = BotAvatarSkinStore.shared
    private var modelTiers = LunaSystemModelTiersStore.shared
    private var workspaceModeStore = LunaChatWorkspaceModeStore.shared
    @State private var showAvatarSkinPicker = false
    @State private var showModelTiersSheet = false
    @State private var showChatWorkspacesSheet = false

    var body: some View {
        Form {
            Section("主助手形象") {
                HStack(spacing: 12) {
                    LunaLivePrimaryBotAvatar(size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("主助手外观形象")
                            .foregroundStyle(LunaColors.primaryText)
                        Text("当前：\(avatarSkinStore.selectedSkin.displayName)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button("更换…") {
                        showAvatarSkinPicker = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }

            Section("主力与备选模型") {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("模型档位与切换")
                        Text("当前主力：\(modelTiers.primaryPreviewText)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button("管理模型…") {
                        showModelTiersSheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }

            Section("聊天专属工作台") {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.3.group")
                        .foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动识别场景工作台")
                        Text(workspaceModeStore.settingsSummaryText)
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button("详细设置…") {
                        showChatWorkspacesSheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAvatarSkinPicker) { LunaAvatarSkinPickerSheet() }
        .sheet(isPresented: $showModelTiersSheet) {
            NavigationStack {
                LunaSystemModelTiersView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showModelTiersSheet = false } } }
            }
            .environment(store)
            .lunaAdaptiveSheetFrame(minWidth: 520, minHeight: 520)
        }
        .sheet(isPresented: $showChatWorkspacesSheet) {
            NavigationStack {
                LunaChatWorkspacesSettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showChatWorkspacesSheet = false } } }
            }
            .environment(store)
            .lunaAdaptiveSheetFrame(minWidth: 500, minHeight: 460)
        }
        .task { await modelTiers.refreshIfNeeded() }
    }
}

// MARK: - 页签 3：通知与提醒（高频开关行内平铺 + 详细弹窗）

private struct LunaMacNotificationsSettingsTab: View {
    private var notificationsStore = LunaUnifiedNotificationsStore.shared
    @Bindable private var watchDiary = LunaWatchDiaryManager.shared
    private var archiveSync = LunaAssistantArchiveSyncService.shared
    @State private var showNotificationDetailSheet = false
    @State private var showWatchDiaryDetailSheet = false

    var body: some View {
        Form {
            Section("桌面通知与免打扰") {
                Toggle(isOn: Binding(
                    get: { notificationsStore.config.routing.enabled },
                    set: { next in
                        let level = notificationsStore.config.routing.minLevel
                        Task { await notificationsStore.setRouting(enabled: next, minLevel: level) }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启任务完成与待拍板提醒")
                        Text(notificationsStore.settingsSummaryText)
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }

                Toggle(isOn: Binding(
                    get: { notificationsStore.config.quietHours.enabled },
                    set: { next in
                        let q = notificationsStore.config.quietHours
                        Task { await notificationsStore.setQuietHours(enabled: next, start: q.start, end: q.end, bypassCritical: q.bypassCritical) }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启免打扰时段")
                        Text("当前时段：\(notificationsStore.config.quietHours.start)–\(notificationsStore.config.quietHours.end)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }

                HStack {
                    Text("通知渠道、场景与测试")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Button("详细设置…") {
                        showNotificationDetailSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section("个人助理与录音") {
                Picker("录音原文件保留时长", selection: $watchDiary.settings.audioRetentionPolicy) {
                    ForEach(WatchDiaryAudioRetentionPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .onChange(of: watchDiary.settings.audioRetentionPolicy) { _, _ in
                    watchDiary.saveSettings()
                }

                HStack {
                    Text(archiveSync.isArchiveHealthyBadge ? "已同步备份" : watchDiary.localAudioStorageSummary)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Button("录音管理…") {
                        showWatchDiaryDetailSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showNotificationDetailSheet) {
            NavigationStack {
                LunaNotificationPreferencesView(isPresentedAsSheet: true)
            }
            .lunaAdaptiveSheetFrame(minWidth: 520, minHeight: 540)
        }
        .sheet(isPresented: $showWatchDiaryDetailSheet) {
            NavigationStack {
                LunaWatchDiarySettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showWatchDiaryDetailSheet = false } } }
            }
            .lunaAdaptiveSheetFrame(minWidth: 500, minHeight: 500)
        }
        .task { await notificationsStore.refreshIfNeeded() }
    }
}

// MARK: - 页签 4：高级与关于（远程联调独立分区直出，绝不折叠）

private struct LunaMacAdvancedSettingsTab: View {
    @Environment(LunaStore.self) private var store
    private var mausBot = LunaMausBotStore.shared
    private var configStore = AppConfigStore.shared
    private var diagnosticsBridge = LunaClientDiagnosticsBridge.shared
    @State private var showAdvancedDisclosure = false
    @State private var showAPISettingsSheet = false
    @State private var showModelSourcesSheet = false
    @State private var showReleaseHistorySheet = false

    private var connectionSummaryText: String {
        let mode = configStore.config.api.deploymentMode
        return mode == .officialRelay ? "官方中转服务（默认）" : "私有化部署"
    }

    private var modelSourcesSummaryText: String {
        let count = mausBot.instances.count
        return count > 0 ? "已接入 \(count) 个模型来源" : "查看与管理 AI 账号来源"
    }

    var body: some View {
        Form {
            Section("连接与对话高级策略") {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(LunaColors.success)
                    Text("默认已自动配好，一般不用改动。")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                }

                DisclosureGroup("服务方式、模型来源与长对话策略", isExpanded: $showAdvancedDisclosure) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("服务方式与连接地址")
                            Text(connectionSummaryText)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        Button("配置…") { showAPISettingsSheet = true }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("长对话自动精简")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if mausBot.isSyncingContextMode {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("自动生效")
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                        }
                        LunaContextModeCardsView(
                            selectedMode: mausBot.contextAutoCompactMode,
                            isDisabled: mausBot.isSyncingContextMode
                        ) { mode in
                            Task { _ = await mausBot.setContextAutoCompactMode(mode) }
                        }
                    }
                    .padding(.vertical, 4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI 账号与模型来源")
                            Text(modelSourcesSummaryText)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        Button("管理…") { showModelSourcesSheet = true }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("诊断与远程联调") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(
                        get: { diagnosticsBridge.isEnabled },
                        set: { diagnosticsBridge.isEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("允许电脑端远程联调测试")
                                    .font(.subheadline.weight(.medium))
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
                    }
                    .accessibilityIdentifier("settings.macRemoteDiagnosticsToggle")

                    if diagnosticsBridge.isEnabled, let summary = diagnosticsBridge.lastCommandSummary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption2)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("关于 Luna Agent") {
                HStack(spacing: 12) {
                    LunaBrandMark(size: 32, showGlow: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Luna Agent")
                            .font(.subheadline.weight(.semibold))
                        Text("当前版本 v\(LunaAnnouncementCenter.shared.currentAppVersion)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    Button("查看更新记录…") {
                        showReleaseHistorySheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAPISettingsSheet) {
            NavigationStack {
                LunaAPISettingsPage()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showAPISettingsSheet = false } } }
            }
            .environment(store)
            .lunaAdaptiveSheetFrame(minWidth: 520, minHeight: 520)
        }
        .sheet(isPresented: $showModelSourcesSheet) {
            NavigationStack {
                LunaModelSourcesView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showModelSourcesSheet = false } } }
            }
            .environment(store)
            .lunaAdaptiveSheetFrame(minWidth: 520, minHeight: 520)
        }
        .sheet(isPresented: $showReleaseHistorySheet) {
            NavigationStack {
                LunaReleaseHistoryView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showReleaseHistorySheet = false } } }
            }
            .lunaAdaptiveSheetFrame(minWidth: 480, minHeight: 460)
        }
    }
}

// MARK: - ⌘K 全局快速跳转浮层（秒搜助手 / 页面 / 配对码）

struct LunaMacQuickSwitcherSheet: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    private var router = AppRouter.shared

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    private var filteredBots: [LunaMausBot] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(maus.bots.prefix(8)) }
        return maus.bots.filter { bot in
            bot.name.lowercased().contains(q) || (bot.title?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                TextField("搜索助手、切换页面，或直接输入一句新问题…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($isSearchFocused)
                    .onSubmit { handleSubmit() }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            handleSubmit()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.turn.down.left.circle.fill")
                                    .foregroundStyle(LunaColors.accent)
                                Text("直接问主助手：「\(query.trimmingCharacters(in: .whitespacesAndNewlines))」")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("快捷入口")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                            .padding(.horizontal, 6)

                        quickActionRow(title: "智能助理", subtitle: "回到主会话", icon: "bubble.left.and.bubble.right.fill", shortcut: "⌘1") {
                            store.selectedTab = .inbox
                            dismiss()
                        }
                        quickActionRow(title: "任务看板", subtitle: "查看所有进行中的任务", icon: "rectangle.3.group.fill", shortcut: "⌘2") {
                            store.selectedTab = .board
                            dismiss()
                        }
                        quickActionRow(title: "工作台", subtitle: "个人助理、用量与设备", icon: "square.grid.2x2.fill", shortcut: "⌘3") {
                            store.selectedTab = .results
                            dismiss()
                        }
                        if matchesPairKeyword {
                            quickActionRow(title: "手机 / iPad 扫码配对", subtitle: "打开高清配对二维码与连接密钥", icon: "qrcode", shortcut: "⇧⌘P") {
                                dismiss()
                                router.showMacPairQRSheet = true
                            }
                        }
                    }

                    if !filteredBots.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("团队助手")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.tertiaryText)
                                .padding(.horizontal, 6)

                            ForEach(filteredBots) { bot in
                                Button {
                                    router.selectMacBot(bot.id, store: store)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        LunaMausBotAvatar(bot: bot, size: 26)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(bot.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(LunaColors.primaryText)
                                            if let title = bot.title, !title.isEmpty {
                                                Text(title)
                                                    .font(.caption)
                                                    .foregroundStyle(LunaColors.secondaryText)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if bot.isWorking {
                                            LunaStatusBadge(text: "在忙", tone: .warning)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .lunaMacHover(cornerRadius: 7)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 520, height: 390)
        .background(LunaColors.surfacePrimary)
        .onAppear { isSearchFocused = true }
        .onExitCommand { dismiss() }
    }

    private func quickActionRow(title: String, subtitle: String, icon: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
                Spacer()
                Text(shortcut)
                    .font(.caption.monospaced())
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .lunaMacHover(cornerRadius: 7)
        }
        .buttonStyle(.plain)
    }

    private var matchesPairKeyword: Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return false }
        let keywords = ["扫码", "配对", "二维码", "密钥", "qr", "pair"]
        return keywords.contains { q.contains($0) }
    }

    private func handleSubmit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let exact = filteredBots.first, filteredBots.count == 1 {
            router.selectMacBot(exact.id, store: store)
            dismiss()
            return
        }
        router.selectedMacBotId = maus.primaryBot?.id
        router.pendingComposerPrefillText = trimmed
        router.openPrimarySession(threadId: nil, store: store)
        router.pendingComposerFocusNonce &+= 1
        dismiss()
    }
}
#endif
