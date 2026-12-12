#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI

// MARK: - macOS 原生侧栏式设置窗口（左侧 180pt 分类栏 + 右侧原生 Form(.grouped)，高频项直出零 iOS Sheet 套娃）

struct MacSettingsWindowView: View {
    @Environment(LunaStore.self) private var store
    @Bindable private var router = AppRouter.shared
    @State private var selectedCategory: SettingsCategory? = .general

    enum SettingsCategory: String, CaseIterable, Identifiable {
        case general = "通用与连接"
        case mesh = "我的主机节点"
        case models = "AI 模型与账号"
        case liveVoice = "实时语音对话"
        case notifications = "通知与提醒"
        case about = "关于"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "link.circle"
            case .mesh: return "desktopcomputer.and.macbook"
            case .models: return "cpu"
            case .liveVoice: return "waveform.circle"
            case .notifications: return "bell.badge"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsCategory.allCases, selection: $selectedCategory) { cat in
                Label {
                    Text(cat.rawValue)
                        .font(MacTypography.sidebarRow)
                } icon: {
                    Image(systemName: cat.icon)
                        .font(.system(size: MacIconSize.sidebar, weight: .medium))
                }
                .padding(.vertical, 3)
                .tag(cat)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 192, ideal: 206, max: 228)
        } detail: {
            Group {
                switch selectedCategory ?? .general {
                case .general:
                    MacSettingsGeneralPane()
                case .mesh:
                    LunaMeshNodesManagementView()
                case .models:
                    MacSettingsModelsPane()
                        .padding(.top, 4)
                case .liveVoice:
                    LunaLiveVoiceSettingsView()
                        .padding(.top, 4)
                case .notifications:
                    LunaNotificationPreferencesView()
                        .padding(.top, 4)
                case .about:
                    MacSettingsAboutPane()
                }
            }
            .environment(store)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 740, idealWidth: 800, minHeight: 560, idealHeight: 620)
        .onAppear { applyPendingSectionIfNeeded() }
        .onChange(of: router.pendingMacSettingsSection) { _, _ in
            applyPendingSectionIfNeeded()
        }
    }

    private func applyPendingSectionIfNeeded() {
        guard let target = router.pendingMacSettingsSection else { return }
        router.pendingMacSettingsSection = nil
        switch target {
        case "models": selectedCategory = .models
        case "mesh": selectedCategory = .mesh
        case "liveVoice": selectedCategory = .liveVoice
        case "notifications": selectedCategory = .notifications
        case "about": selectedCategory = .about
        default: selectedCategory = .general
        }
    }
}

// MARK: - 通用与连接（高频项全部直出，仅配对二维码与粘贴密钥用极简瞬时弹窗）

private struct MacSettingsGeneralPane: View {
    @Environment(LunaStore.self) private var store
    private var maus = LunaMausBotStore.shared
    private var configStore = AppConfigStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var iCloudSync = LunaICloudSyncService.shared
    private var engineSupervisor = LunaEngineSupervisor.shared
    @Bindable private var router = AppRouter.shared

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String? = nil
    @State private var isRefreshing = false
    @State private var isCheckingEngine = false
    @State private var showEngineDetails = false
    @State private var showPairQRCode = false
    @State private var showPastePairKey = false
    @State private var feedbackText: String? = nil

    private var hostRelation: LunaMacHostRelation {
        LunaMacConnectionModeResolver.resolveHostRelation(
            baseURL: maus.baseURL,
            isConfigured: maus.isConfigured,
            serverEnvironmentId: configStore.config.api.serverEnvironmentId,
            localServerEnvId: nil
        )
    }

    private var connectionStatusTitle: String {
        switch hostRelation {
        case .localHost: return maus.isConnected ? "我的电脑已连接" : "正在重连本机助手…"
        case .remoteClient: return maus.isConnected ? "已连接远端主控电脑" : "正在重连远端电脑…"
        case .unpaired: return "尚未连接主控电脑"
        }
    }

    var body: some View {
        Form {
            Section("电脑连接与配对") {
                HStack(spacing: 14) {
                    Image(systemName: maus.isConnected ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(maus.isConnected ? MacNativeColors.systemGreen : MacNativeColors.systemOrange)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(connectionStatusTitle)
                            .font(MacTypography.sectionTitle)
                        Text(maus.isConnected ? "当前线路：\(endpointRouter.activeChannelBadgeText) · \(maus.bots.count) 位助手在线" : "粘贴主控电脑密钥或显示本机配对码即可连接")
                            .font(MacTypography.cardSubtitle)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)

                HStack(spacing: 10) {
                    Button("显示本机配对码") {
                        showPairQRCode = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    Button("粘贴连接密钥") {
                        showPastePairKey = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Button {
                        guard !isRefreshing else { return }
                        isRefreshing = true
                        Task {
                            await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
                            isRefreshing = false
                            feedbackText = maus.isConnected ? "连接状态已刷新，一切正常。" : (maus.lastError ?? "暂时未能连上，请稍后再试。")
                        }
                    } label: {
                        Text(isRefreshing ? "刷新中…" : "刷新状态")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isRefreshing)
                }

                if let feedbackText {
                    Text(feedbackText)
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }

            if !LunaStandaloneZoneLayout.isRunningInAppSandbox() {
                Section("本机助手服务") {
                    HStack(spacing: 14) {
                        Image(systemName: engineSupervisor.state.needsAttentionBanner ? "exclamationmark.triangle.fill" : (engineSupervisor.state.isHealthyRunning ? "checkmark.shield.fill" : "clock.badge.checkmark"))
                            .font(.system(size: 22))
                            .foregroundStyle(
                                engineSupervisor.state.needsAttentionBanner
                                    ? MacNativeColors.systemOrange
                                    : (engineSupervisor.state.isHealthyRunning ? MacNativeColors.systemGreen : MacNativeColors.secondaryLabel)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(engineSupervisor.state.isHealthyRunning ? "本机助手运行中" : "本机助手状态")
                                .font(MacTypography.sectionTitle)
                            Text(engineSupervisor.state.humanSummary)
                                .font(MacTypography.cardSubtitle)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)

                    HStack(spacing: 10) {
                        if engineSupervisor.state.needsAttentionBanner {
                            Button {
                                guard !engineSupervisor.isRecovering, !engineSupervisor.isSwitchingSlot else { return }
                                Task {
                                    let res = await engineSupervisor.recoverEngine()
                                    if res.isHealthyRunning {
                                        await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
                                    }
                                }
                            } label: {
                                Text(engineSupervisor.isRecovering ? "正在恢复…" : "一键恢复")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .disabled(engineSupervisor.isRecovering || engineSupervisor.isSwitchingSlot)
                        }

                        Button {
                            guard !isCheckingEngine, !engineSupervisor.isSwitchingSlot else { return }
                            isCheckingEngine = true
                            Task {
                                _ = await engineSupervisor.bootOrTakeOver()
                                isCheckingEngine = false
                            }
                        } label: {
                            Text(isCheckingEngine ? "体检中…" : "重新体检")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(isCheckingEngine || engineSupervisor.isRecovering || engineSupervisor.isSwitchingSlot)
                    }

                    DisclosureGroup("查看体检与版本详情", isExpanded: $showEngineDetails) {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent("数据保护方式", value: engineSupervisor.activeDataMode.humanLabel)

                            let slotState = engineSupervisor.slotManager.loadState()
                            if let activeVer = slotState.activeVersion {
                                LabeledContent("当前运行版本", value: activeVer)
                            }
                            if let prevVer = slotState.previousStableVersion, prevVer != slotState.activeVersion {
                                HStack {
                                    Text("上一稳定版本：\(prevVer)")
                                        .font(MacTypography.metadata)
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                    Spacer()
                                    if engineSupervisor.state.isObservingExternal {
                                        Text("外部服务运行中，暂不可切换")
                                            .font(MacTypography.metadata)
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                    } else {
                                        Button(engineSupervisor.isSwitchingSlot ? "切换中…" : "切回稳定版") {
                                            guard !engineSupervisor.isSwitchingSlot else { return }
                                            Task {
                                                _ = await engineSupervisor.switchToSlotWithAutoRollback(targetVersion: prevVer)
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(engineSupervisor.isSwitchingSlot || engineSupervisor.isRecovering || isCheckingEngine)
                                    }
                                }
                            }

                            if let report = engineSupervisor.lastHealthReport {
                                Divider()
                                ForEach(report.items) { item in
                                    HStack(spacing: 8) {
                                        Image(systemName: item.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                            .foregroundStyle(item.passed ? MacNativeColors.systemGreen : MacNativeColors.systemOrange)
                                            .font(.system(size: 13))
                                        Text(item.kind.humanTitle)
                                            .font(MacTypography.metadata)
                                        Spacer()
                                        Text(item.detail)
                                            .font(MacTypography.metadata)
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                    }
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(MacTypography.controlLabel)
                }
            }

            Section("界面与阅读字号") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("阅读字号档位")
                            .font(MacTypography.controlLabel)
                        Spacer()
                        Text("\(Int((router.macFontScale * 100).rounded()))%")
                            .font(MacTypography.badge)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }

                    Picker("阅读字号", selection: Binding(
                        get: { router.macFontSizePreset },
                        set: { router.macFontSizePreset = $0 }
                    )) {
                        ForEach(MacFontSizePreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text("也可随时按 ⌘+ / ⌘- 微调，⌘0 恢复标准")
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.secondaryLabel)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("这是实时阅读字号预览：全站对话、侧栏与看板都会一起舒适放大。")
                            .font(MacTypography.body)
                            .lineSpacing(MacSpacing.bodyLineSpacing)
                            .foregroundStyle(MacNativeColors.label)
                        Text("辅助说明与时间标签预览 · 始终保持清晰易读")
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
                    )
                }
                .padding(.vertical, 4)
            }

            Section("桌面习惯") {
                Toggle("登录 Mac 时自动启动", isOn: Binding(
                    get: { launchAtLogin },
                    set: { enable in setLaunchAtLogin(enable) }
                ))
                .font(MacTypography.controlLabel)

                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.systemOrange)
                }

                Picker("发送消息快捷键", selection: $router.macReturnSendsMessage) {
                    Text("回车 (↩) 发送 · Shift+回车 换行").tag(true)
                    Text("Command+回车 (⌘↩) 发送 · 回车换行").tag(false)
                }
            }

            Section("多设备同步（iCloud 隐形账号）") {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("iCloud 跨设备配置与主机节点自动同步")
                            .font(MacTypography.controlLabel)
                        Text(iCloudSync.statusSubtitle)
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    Spacer()
                    Button("立即同步") {
                        iCloudSync.syncNow(reason: "mac-settings-manual")
                        Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPairQRCode) {
            LunaPairQRCodeSheet()
                .frame(width: 640, height: 460)
        }
        .sheet(isPresented: $showPastePairKey) {
            LunaPastePairKeySheet(onConnected: {
                showPastePairKey = false
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
            })
            .frame(width: 480, height: 360)
        }
    }

    private func setLaunchAtLogin(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchAtLoginError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchAtLoginError = "未能修改开机自启设置，可在系统设置 → 通用 → 登录项中手动开启。"
        }
    }
}

private struct MacSettingsModelsPane: View {
    private enum SubTab: String, CaseIterable, Identifiable {
        case accountsAndKeys = "账号与密钥"
        case modelTiers = "主力与备选模型"
        var id: String { rawValue }
    }

    private var maus = LunaMausBotStore.shared
    private var tiersStore = LunaSystemModelTiersStore.shared
    @State private var activeTab: SubTab = .accountsAndKeys
    @State private var showAddAPI = false
    @State private var showAddAccount = false
    @State private var showCreateBot = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("模块", selection: $activeTab) {
                    ForEach(SubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)

                Spacer()

                if activeTab == .accountsAndKeys {
                    Button { showAddAPI = true } label: {
                        Label("添加密钥", systemImage: "key.horizontal.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button { showAddAccount = true } label: {
                        Label("新增账号", systemImage: "person.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if activeTab == .accountsAndKeys {
                Form {
                    LunaModelSourcesSections(
                        showAddAPI: $showAddAPI,
                        showAddAccount: $showAddAccount,
                        showCreateBot: $showCreateBot,
                        showPrimaryTiersLink: false
                    )
                }
                .formStyle(.grouped)
                .task {
                    if maus.isConfigured {
                        async let i: Void = maus.refreshInstances()
                        async let c: Void = maus.refreshServerConfig()
                        async let t: Void = tiersStore.refreshIfNeeded()
                        _ = await (i, c, t)
                    }
                }
            } else {
                LunaSystemModelTiersView()
            }
        }
        .sheet(isPresented: $showAddAPI) {
            LunaAddCustomAPISheet()
        }
        .sheet(isPresented: $showAddAccount) {
            LunaAddAccountSheet()
        }
        .sheet(isPresented: $showCreateBot) {
            MacCreateBotSheet()
        }
    }
}

private struct MacSettingsAboutPane: View {
    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section("关于 Luna Agent") {
                LabeledContent("应用版本", value: appVersion)
                LabeledContent("系统平台", value: "macOS 原生桌面端")
                Text("关闭主窗口后会自动常驻顶部菜单栏，随时通过 ⌘K 快速唤起对话或任务。")
                    .font(MacTypography.metadata)
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
        }
        .formStyle(.grouped)
    }
}
#endif
