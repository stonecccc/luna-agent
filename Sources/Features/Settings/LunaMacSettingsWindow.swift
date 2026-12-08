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
        .frame(minWidth: 640, idealWidth: 640, maxWidth: 640, minHeight: 480, idealHeight: 540, maxHeight: 680)
        .background(LunaColors.background)
    }
}

// MARK: - 页签 1：通用与连接

private struct LunaMacGeneralSettingsTab: View {
    @Environment(LunaStore.self) private var store
    private var mausBot = LunaMausBotStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var directConnectSettings = LunaDirectConnectSettingsStore.shared
    private var iCloudSync = LunaICloudSyncService.shared
    @Bindable private var router = AppRouter.shared

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String? = nil
    @State private var isRefreshing = false
    @State private var refreshFeedback: String? = nil
    @State private var showPairQRCode = false

    private var isUnifiedPaired: Bool { mausBot.isConfigured }

    private var connectionSubtitle: String {
        if mausBot.isConnected {
            let botCount = mausBot.bots.count
            return botCount > 0 ? "已连接 \(botCount) 位助手，实时同步中" : "已连接本机助手"
        }
        if isUnifiedPaired {
            return "正在尝试重新连上电脑端助手…"
        }
        return "尚未配对，点右侧按钮即可让手机 / iPad 扫码直连"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 我的电脑连接状态卡
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        LunaBrandMark(size: 42, showGlow: isUnifiedPaired)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(isUnifiedPaired ? "我的电脑已连接" : "尚未连接电脑")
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

                    HStack(spacing: 10) {
                        Button {
                            showPairQRCode = true
                        } label: {
                            Label("显示配对二维码", systemImage: "qrcode")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LunaColors.accent)
                        .accessibilityIdentifier("settings.generatePairQR")

                        Button {
                            Task { await runManualRefresh() }
                        } label: {
                            HStack(spacing: 6) {
                                if isRefreshing { ProgressView().controlSize(.small) }
                                else { Image(systemName: "arrow.clockwise") }
                                Text(isRefreshing ? "正在刷新…" : "刷新状态")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isRefreshing)

                        if let refreshFeedback, !refreshFeedback.isEmpty {
                            Text(refreshFeedback)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
                .padding(16)
                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))

                // 桌面习惯与同步
                VStack(alignment: .leading, spacing: 14) {
                    Text("桌面习惯")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)

                    Toggle(isOn: Binding(
                        get: { launchAtLogin },
                        set: { enable in setLaunchAtLogin(enable) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("登录 Mac 时自动启动")
                                .font(.subheadline)
                                .foregroundStyle(LunaColors.primaryText)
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

                    Divider()

                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("发送消息快捷键")
                                .font(.subheadline)
                                .foregroundStyle(LunaColors.primaryText)
                            Text("中文输入法选词按回车不会误发。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        Picker("", selection: $router.macReturnSendsMessage) {
                            Text("Return 发送 / ⇧Return 换行").tag(true)
                            Text("⌘Return 发送 / Return 换行").tag(false)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 220)
                    }

                    if isUnifiedPaired && directConnectSettings.isSupported {
                        Divider()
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
                                            .font(.subheadline)
                                            .foregroundStyle(LunaColors.primaryText)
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

                    Divider()

                    Toggle(isOn: Binding(
                        get: { iCloudSync.isSyncEnabled },
                        set: { iCloudSync.setSyncEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("iCloud 同步外观与偏好")
                                    .font(.subheadline)
                                    .foregroundStyle(LunaColors.primaryText)
                                LunaStatusBadge(text: iCloudSync.statusBadgeText, tone: iCloudSync.statusTone)
                            }
                            Text("只同步外观和常用偏好，账号密码仅保存在你的设备里。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
                .padding(16)
                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))

                // 常用文件夹
                VStack(alignment: .leading, spacing: 10) {
                    Text("常用文件夹")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    LunaWorkspaceDirectoriesEditor(showSyncAction: true)
                }
            }
            .padding(20)
        }
        .sheet(isPresented: $showPairQRCode) { LunaPairQRCodeSheet() }
        .task {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            if mausBot.isConfigured {
                await directConnectSettings.refreshIfNeeded()
            }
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
            await directConnectSettings.refreshIfNeeded(force: true)
        }
        refreshFeedback = mausBot.isConnected ? "已刷新最新状态" : "暂未连上本机助手，请确认服务已启动"
    }
}

// MARK: - 页签 2：助手与模型

private struct LunaMacAssistantSettingsTab: View {
    @Environment(LunaStore.self) private var store
    private var avatarSkinStore = BotAvatarSkinStore.shared
    private var modelTiers = LunaSystemModelTiersStore.shared
    @State private var showAvatarSkinPicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section("主助手形象") {
                    Button {
                        showAvatarSkinPicker = true
                    } label: {
                        HStack(spacing: 12) {
                            LunaLivePrimaryBotAvatar(size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("更换主助手形象")
                                    .foregroundStyle(LunaColors.primaryText)
                                Text("当前：\(avatarSkinStore.selectedSkin.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }

                Section("主力与备选模型") {
                    LunaSettingsNavRow(
                        title: "模型档位与切换",
                        subtitle: "当前主力：\(modelTiers.primaryPreviewText)",
                        icon: "square.stack.3d.up.fill"
                    ) {
                        LunaSystemModelTiersView()
                    }
                }

                Section("聊天专属工作台") {
                    LunaSettingsNavRow(
                        title: "自动识别场景工作台",
                        subtitle: LunaChatWorkspaceModeStore.shared.settingsSummaryText,
                        icon: "rectangle.3.group"
                    ) {
                        LunaChatWorkspacesSettingsView()
                    }
                }
            }
            .formStyle(.grouped)
            .sheet(isPresented: $showAvatarSkinPicker) { LunaAvatarSkinPickerSheet() }
            .task { await modelTiers.refreshIfNeeded() }
        }
    }
}

// MARK: - 页签 3：通知与提醒

private struct LunaMacNotificationsSettingsTab: View {
    private var notificationsStore = LunaUnifiedNotificationsStore.shared
    private var watchDiary = LunaWatchDiaryManager.shared
    private var archiveSync = LunaAssistantArchiveSyncService.shared

    var body: some View {
        NavigationStack {
            Form {
                Section("桌面通知与免打扰") {
                    LunaSettingsNavRow(
                        title: "任务完成与待拍板提醒",
                        subtitle: notificationsStore.settingsSummaryText,
                        icon: "bell.badge.fill"
                    ) {
                        LunaNotificationPreferencesView(isPresentedAsSheet: false)
                    }
                }

                Section("个人助理与录音") {
                    LunaSettingsNavRow(
                        title: "录音同步与保留策略",
                        subtitle: "录音保留：\(watchDiary.settings.audioRetentionPolicy.title) · \(archiveSync.isArchiveHealthyBadge ? "已同步备份" : watchDiary.localAudioStorageSummary)",
                        icon: "waveform"
                    ) {
                        LunaWatchDiarySettingsView()
                    }
                }
            }
            .formStyle(.grouped)
            .task { await notificationsStore.refreshIfNeeded() }
        }
    }
}

// MARK: - 页签 4：高级与关于

private struct LunaMacAdvancedSettingsTab: View {
    private var mausBot = LunaMausBotStore.shared
    private var configStore = AppConfigStore.shared
    private var diagnosticsBridge = LunaClientDiagnosticsBridge.shared
    @State private var showAdvancedDisclosure = false

    private var connectionSummaryText: String {
        let mode = configStore.config.api.deploymentMode
        return mode == .officialRelay ? "官方中转服务（默认）" : "私有化部署"
    }

    private var modelSourcesSummaryText: String {
        let count = mausBot.instances.count
        return count > 0 ? "已接入 \(count) 个模型来源" : "查看与管理 AI 账号来源"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(LunaColors.success)
                        Text("默认已自动配好，一般不用改动这里。")
                            .font(.subheadline)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.vertical, 2)

                    DisclosureGroup("展开高级连接与模型来源", isExpanded: $showAdvancedDisclosure) {
                        LunaSettingsNavRow(
                            title: "服务方式与连接地址",
                            subtitle: connectionSummaryText,
                            icon: "network"
                        ) {
                            LunaAPISettingsPage()
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("长对话自动精简")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                if mausBot.isSyncingContextMode {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("自动生效")
                                        .font(.caption2.weight(.medium))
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

                        LunaSettingsNavRow(
                            title: "AI 账号与模型来源",
                            subtitle: modelSourcesSummaryText,
                            icon: "person.2.badge.key"
                        ) {
                            LunaModelSourcesView()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { diagnosticsBridge.isEnabled },
                                set: { diagnosticsBridge.isEnabled = $0 }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("允许电脑端远程联调测试")
                                            .font(.subheadline)
                                            .foregroundStyle(LunaColors.primaryText)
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
                } header: {
                    Text("高级连接与策略")
                }

                Section("关于 Luna Agent") {
                    LunaSettingsNavRow(
                        title: "版本与更新记录",
                        subtitle: "当前版本 v\(LunaAnnouncementCenter.shared.currentAppVersion)",
                        icon: "info.circle"
                    ) {
                        LunaReleaseHistoryView()
                    }
                }
            }
            .formStyle(.grouped)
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
                        quickActionRow(title: "手机 / iPad 扫码连接", subtitle: "打开高清配对二维码", icon: "qrcode", shortcut: "⇧⌘P") {
                            dismiss()
                            router.showMacPairQRSheet = true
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
                                    .contentShape(Rectangle())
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
