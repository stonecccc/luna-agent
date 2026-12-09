#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI

// MARK: - macOS 原生侧栏式设置窗口（左侧 180pt 分类栏 + 右侧原生 Form(.grouped)，高频项直出零 iOS Sheet 套娃）

struct MacSettingsWindowView: View {
    @Environment(LunaStore.self) private var store
    @State private var selectedCategory: SettingsCategory? = .general

    enum SettingsCategory: String, CaseIterable, Identifiable {
        case general = "通用与连接"
        case models = "AI 模型与账号"
        case notifications = "通知与提醒"
        case about = "关于"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "link.circle"
            case .models: return "cpu"
            case .notifications: return "bell.badge"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsCategory.allCases, selection: $selectedCategory) { cat in
                Label(cat.rawValue, systemImage: cat.icon)
                    .font(.system(size: 13))
                    .tag(cat)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 184, max: 200)
        } detail: {
            Group {
                switch selectedCategory ?? .general {
                case .general:
                    MacSettingsGeneralPane()
                case .models:
                    MacSettingsModelsPane()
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
        .frame(minWidth: 680, idealWidth: 720, minHeight: 500, idealHeight: 540)
    }
}

// MARK: - 通用与连接（高频项全部直出，仅配对二维码与粘贴密钥用极简瞬时弹窗）

private struct MacSettingsGeneralPane: View {
    @Environment(LunaStore.self) private var store
    private var maus = LunaMausBotStore.shared
    private var configStore = AppConfigStore.shared
    private var endpointRouter = LunaEndpointRouter.shared
    private var iCloudSync = LunaICloudSyncService.shared
    @Bindable private var router = AppRouter.shared

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String? = nil
    @State private var isRefreshing = false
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
                HStack(spacing: 12) {
                    Image(systemName: maus.isConnected ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(maus.isConnected ? MacNativeColors.systemGreen : MacNativeColors.systemOrange)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(connectionStatusTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(maus.isConnected ? "当前线路：\(endpointRouter.activeChannelBadgeText) · \(maus.bots.count) 位助手在线" : "粘贴主控电脑密钥或显示本机配对码即可连接")
                            .font(.system(size: 12))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)

                HStack(spacing: 8) {
                    Button("显示本机配对码") {
                        showPairQRCode = true
                    }
                    .buttonStyle(.borderedProminent)

                    Button("粘贴连接密钥") {
                        showPastePairKey = true
                    }
                    .buttonStyle(.bordered)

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
                    .disabled(isRefreshing)
                }

                if let feedbackText {
                    Text(feedbackText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
            }

            Section("桌面习惯") {
                Toggle("登录 Mac 时自动启动", isOn: Binding(
                    get: { launchAtLogin },
                    set: { enable in setLaunchAtLogin(enable) }
                ))
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MacNativeColors.systemOrange)
                }

                Picker("发送消息快捷键", selection: $router.macReturnSendsMessage) {
                    Text("回车 (↩) 发送 · Shift+回车 换行").tag(true)
                    Text("Command+回车 (⌘↩) 发送 · 回车换行").tag(false)
                }

                HStack {
                    Text("对话阅读字号")
                    Spacer()
                    Text("\(Int((router.macFontScale * 100).rounded()))%")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                    Button("缩小") { router.zoomOutMacFont() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("还原") { router.resetMacFontScale() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("放大") { router.zoomInMacFont() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            Section("多设备同步") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iCloud 跨设备配置同步")
                        Text("已开启跨设备配置自动同步")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    Spacer()
                    Button("立即同步") {
                        Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPairQRCode) {
            LunaPairQRCodeSheet()
                .frame(width: 420, height: 480)
        }
        .sheet(isPresented: $showPastePairKey) {
            LunaPastePairKeySheet(onConnected: {
                showPastePairKey = false
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
            })
            .frame(width: 420, height: 320)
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
            LunaMausCreateBotSheet()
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
                    .font(.system(size: 12))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
            }
        }
        .formStyle(.grouped)
    }
}
#endif
