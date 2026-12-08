import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 内部复用样式原语

private extension View {
    func vwRecessedBox(cornerRadius: CGFloat = 12, stroke: Bool = true) -> some View {
        self.background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay { if stroke { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6) } }
    }
}

private struct VWPrimaryButton: View {
    let isBusy: Bool; let busyText, icon, title: String; var height: CGFloat = 44; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy { ProgressView().controlSize(.small).tint(.white) } else { Image(systemName: icon) }
                Text(isBusy ? busyText : title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: height)
            .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.98))
    }
}

// MARK: - 工作台入口卡片：密钥与中转

struct LunaVaultwardenEntryCard: View {
    private var vault = LunaVaultwardenStore.shared; private var maus = LunaMausBotStore.shared

    private var badgeInfo: (text: String, tone: LunaTone) {
        if vault.isTesting || vault.isLoadingVWItems || vault.isLoadingGrants { return ("同步中…", .accent) }
        if maus.isConfigured && maus.isConnected { return ("已就绪", .success) }
        if vault.isConfigured && vault.lastReachable == true { return ("自建已连", .success) }
        return (vault.isConfigured || maus.isConfigured) ? ("待连接", .warning) : ("未配置", .neutral)
    }

    var body: some View {
        NavigationLink { LunaVaultwardenDetailView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ZStack {
                        Circle().fill(LunaColors.surfaceElevated).frame(width: 36, height: 36)
                        Image(systemName: "key.viewfinder").font(.body.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: vault.isSessionValid ? "lock.open.fill" : "faceid")
                        .font(.footnote.weight(.medium)).foregroundStyle(vault.isSessionValid ? LunaColors.success : LunaColors.tertiaryText)
                }
                HStack(spacing: 5) {
                    Circle().fill(badgeInfo.tone.foreground).frame(width: 6, height: 6)
                    Text("密钥与中转 · \(badgeInfo.text)").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(LunaColors.surfaceElevated, in: Capsule()).overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                Spacer(minLength: 0)
                Text(maus.isConfigured || vault.isConfigured ? "管理与授权" : "配置密钥库")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 9).background(LunaColors.accent, in: Capsule())
            }
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading).padding(16).lunaCardSurface(cornerRadius: 22, isElevated: false)
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.98))
    }
}

// MARK: - 主页：密钥与中转控制中心

struct LunaVaultwardenDetailView: View {
    private enum HubTab: String, CaseIterable, Identifiable { case vault = "密钥库", relay = "中转授权", server = "服务器"; var id: String { rawValue } }

    @Environment(LunaStore.self) private var store
    private var vault = LunaVaultwardenStore.shared; private var maus = LunaMausBotStore.shared; private var configStore = AppConfigStore.shared

    @State private var selectedTab: HubTab = .vault; @State private var inlineNotice: (text: String, tone: LunaTone)? = nil
    @State private var searchQuery = ""; @State private var selectedItem: LunaVWItem? = nil; @State private var showCreateItemSheet = false
    @State private var grantTarget: LunaRelayGrantTarget = .agent; @State private var grantLabel = ""
    @State private var selectedScopes: Set<LunaRelayGrantScope> = [.lifeosRead, .vwRead]; @State private var selectedTTL: LunaRelayGrantTTL = .sevenDays
    @State private var pendingRevokeGrant: LunaRelayGrant? = nil
    @State private var serverURLInput = ""; @State private var clientIDInput = ""; @State private var clientSecretInput = ""
    @State private var showOptionalCredentials = false; @State private var showQRScanner = false; @State private var showClearConfirm = false

    private var filteredVWItems: [LunaVWItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return vault.vwItems }
        return vault.vwItems.filter { $0.name.lowercased().contains(q) || $0.folder.lowercased().contains(q) || $0.username.lowercased().contains(q) || $0.uri.lowercased().contains(q) }
    }
    private var hasCloudEmergencyConfigured: Bool {
        !configStore.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !configStore.relayAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var primaryHostOnline: Bool { maus.isConfigured && maus.isConnected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                titaniumHeaderCard
                if let notice = inlineNotice { LunaNoticeBanner(message: notice.text, tone: notice.tone) }
                segmentedTabBar
                switch selectedTab { case .vault: vwVaultSection; case .relay: relayHubSection; case .server: selfHostedServerSection }
                LunaFooterCaption(text: "所有敏感查看、写入与授权操作均受本机\(vault.biometricLabel)保护；密钥与配置不写明文日志、不入公测缓存。")
            }.padding(16).lunaReadableWidth(960)
        }
        .background(LunaColors.groupedBackground.ignoresSafeArea())
        .navigationTitle("密钥与中转").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if vault.isSessionValid {
                        vault.lockVault(); LunaHaptics.light(); inlineNotice = ("已锁定密钥视图，下次查看需重新验证\(vault.biometricLabel)。", .neutral)
                    } else {
                        Task {
                            let res = await vault.ensureBiometricUnlocked(reason: "验证身份以解锁密钥与中转控制")
                            if res.ok { LunaHaptics.success(); inlineNotice = ("\(vault.biometricLabel)验证通过，已解锁敏感操作。", .success) }
                            else if let err = res.error { inlineNotice = (err, .warning) }
                        }
                    }
                } label: {
                    Image(systemName: vault.isSessionValid ? "lock.open.fill" : vault.biometricSystemImage)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(vault.isSessionValid ? LunaColors.success : LunaColors.accent)
                }.accessibilityLabel(vault.isSessionValid ? "锁定密钥库" : "解锁密钥库")
            }
        }
        .onAppear {
            vault.reloadFromKeychain()
            if serverURLInput.isEmpty { serverURLInput = vault.serverURL }
            Task {
                guard maus.isConfigured else { return }
                if vault.vwItems.isEmpty { await vault.fetchVWItems() }
                if vault.relayGrants.isEmpty { await vault.fetchRelayGrants() }
            }
        }
        .onDisappear { vault.lockVault() }
        .sheet(item: $selectedItem) { LunaVWItemDetailSheet(item: $0) { inlineNotice = ($0, $1) } }
        .sheet(isPresented: $showCreateItemSheet) { LunaVWItemEditorSheet(mode: .create) { inlineNotice = ($0, $1) } }
        .sheet(isPresented: $showQRScanner) {
            NavigationStack {
                QRScanView(found: { showQRScanner = false; handleScannedPayload($0) }, manual: { showQRScanner = false })
                    .navigationTitle("扫码填入密码库地址").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showQRScanner = false } } }
            }
        }
        .alert("吊销此授权？", isPresented: Binding(get: { pendingRevokeGrant != nil }, set: { if !$0 { pendingRevokeGrant = nil } })) {
            Button("取消", role: .cancel) { pendingRevokeGrant = nil }
            Button("立即吊销", role: .destructive) {
                guard let target = pendingRevokeGrant else { return }; pendingRevokeGrant = nil
                Task { await performRevoke(grant: target) }
            }
        } message: {
            if let g = pendingRevokeGrant { Text("吊销「\(g.label)」后，该外部 Agent 链接或设备配置将立即失效，无法再访问你的工作区与密钥保险箱。") }
        }
        .alert("清除自建密码库配置？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                vault.clearAllConfiguration(); serverURLInput = ""; clientIDInput = ""; clientSecretInput = ""
                inlineNotice = ("已从本机加密保险箱安全清除自建密码库配置。", .neutral)
            }
        } message: { Text("将从本机加密保险箱删除已保存的自建服务器地址与可选密钥，不影响云端数据。") }
    }

    private var titaniumHeaderCard: some View {
        let aliasCount = store.workbench.vaultAliases.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [LunaColors.accent.opacity(0.24), LunaColors.surfaceElevated], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 46, height: 46).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.rimTop, lineWidth: 0.7))
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark").font(.title3.weight(.semibold)).foregroundStyle(LunaColors.accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("密钥与中转控制站").font(.headline).foregroundStyle(LunaColors.primaryText)
                        LunaStatusBadge(text: vault.isSessionValid ? "已验证" : vault.biometricLabel, tone: vault.isSessionValid ? .success : .accent)
                    }
                    Text(primaryHostOnline ? "主控网关在线 · 支持密钥保险箱读写与跨设备授权" : "连接主控网关后可读写密钥保险箱并生成外部 Agent 授权链接")
                        .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }; Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                statPill(aliasCount > 0 ? (vault.vwItems.isEmpty ? "别名台账" : "密钥 / 别名") : "密钥条目",
                         aliasCount > 0 ? (vault.vwItems.isEmpty ? "\(aliasCount)" : "\(vault.vwItems.count) / \(aliasCount)") : "\(vault.vwItems.count)", LunaColors.accent)
                statPill("生效授权", "\(vault.activeGrantCount)", LunaColors.success)
                statPill("自建 VW", vault.isConfigured ? (vault.lastReachable == true ? "已连通" : "已配置") : "未绑定",
                         vault.lastReachable == true ? LunaColors.success : LunaColors.secondaryText)
            }
        }.padding(16).lunaCardSurface(cornerRadius: 20)
    }

    private func statPill(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(LunaColors.secondaryText)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(tint).lineLimit(1)
        }.padding(.horizontal, 11).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).vwRecessedBox(cornerRadius: 12)
    }

    private var segmentedTabBar: some View {
        HStack(spacing: 6) {
            ForEach(HubTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { selectedTab = tab } } label: {
                    Text(tab.rawValue).font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : LunaColors.secondaryText).frame(maxWidth: .infinity).frame(height: 38)
                        .background(isSelected ? LunaColors.accent : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }.buttonStyle(.plain)
            }
        }.padding(4).background(LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
    }

    // MARK: - Tab 1: VW 密钥库读写

    private var vwVaultSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    TextField("搜索密钥名称、账号或分组…", text: $searchQuery)
                        .font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { Task { await vault.fetchVWItems(query: searchQuery) } }
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(LunaColors.tertiaryText) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11).frame(height: 40)
                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))

                Button {
                    Task {
                        let auth = await vault.ensureBiometricUnlocked(reason: "验证身份以新增 VW 密钥")
                        if auth.ok { showCreateItemSheet = true } else if let err = auth.error { inlineNotice = (err, .warning) }
                    }
                } label: {
                    Image(systemName: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).accessibilityLabel("新增密钥")

                Button { Task { await vault.fetchVWItems(query: searchQuery) } } label: {
                    Group {
                        if vault.isLoadingVWItems { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText) }
                    }
                    .frame(width: 40, height: 40).background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.95)).disabled(vault.isLoadingVWItems).accessibilityLabel("刷新密钥列表")
            }

            if let err = vault.vwErrorMessage, !err.isEmpty { LunaNoticeBanner(message: err, tone: .warning) }

            if vault.isLoadingVWItems && vault.vwItems.isEmpty {
                VStack(spacing: 10) { ProgressView(); Text("正在从主控网关同步密钥目录…").font(.caption).foregroundStyle(LunaColors.secondaryText) }
                    .frame(maxWidth: .infinity).padding(.vertical, 36).lunaCardSurface(cornerRadius: 18)
            } else if filteredVWItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "key.slash").font(.title2).foregroundStyle(LunaColors.tertiaryText)
                    Text(vault.vwItems.isEmpty ? "暂无可展示的密钥条目" : "未找到匹配的密钥").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text(maus.isConfigured ? "点击右上角「+」可新增一条密钥，或下拉刷新同步最新目录。" : "请先在「设置」中配对主控网关，即可直接读写你的 VW 密钥库。")
                        .font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 16).lunaCardSurface(cornerRadius: 18)
            } else {
                VStack(spacing: 10) {
                    ForEach(filteredVWItems) { item in
                        Button { LunaHaptics.selection(); selectedItem = item } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LunaColors.surfaceElevated).frame(width: 38, height: 38)
                                    Image(systemName: "key.fill").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        Text(item.folder).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                            .padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.surfaceElevated, in: Capsule())
                                    }
                                    Text(!item.username.isEmpty ? item.username : (!item.uri.isEmpty ? item.uri : "点击验证后按需查看或复制"))
                                        .font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: vault.isSessionValid ? "chevron.right" : "lock.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                            }.padding(13).lunaCardSurface(cornerRadius: 16)
                        }.buttonStyle(LunaTactileButtonStyle(scale: 0.985))
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: 跨设备 / 外部 Agent 中转站

    private var relayHubSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let err = vault.relayErrorMessage, !err.isEmpty { LunaNoticeBanner(message: err, tone: .warning) }

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("生成授权链接与一键接入").font(.headline).foregroundStyle(LunaColors.primaryText)
                    Text("按需勾选工作区与密钥权限范围，随时给外部 Agent 或常用设备放行并可一键吊销").font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    ForEach(LunaRelayGrantTarget.allCases) { target in
                        let active = grantTarget == target
                        Button { LunaHaptics.selection(); grantTarget = target } label: {
                            Label(target.title, systemImage: target.icon).font(.caption.weight(.semibold))
                                .foregroundStyle(active ? .white : LunaColors.primaryText).frame(maxWidth: .infinity).frame(height: 40)
                                .background(active ? LunaColors.accent : LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                        }.buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("设备或外部 Agent 备注名称").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    TextField(grantTarget.defaultLabelPlaceholder, text: $grantLabel).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 10).vwRecessedBox()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("授权范围（可多选）").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    ForEach(LunaRelayGrantScope.allCases) { scope in
                        let checked = selectedScopes.contains(scope)
                        Button {
                            LunaHaptics.selection(); if checked { selectedScopes.remove(scope) } else { selectedScopes.insert(scope) }
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title3.weight(.semibold)).foregroundStyle(checked ? LunaColors.accent : LunaColors.tertiaryText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(scope.title).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                                    Text(scope.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                }; Spacer(minLength: 4)
                                Image(systemName: scope.icon).font(.caption).foregroundStyle(checked ? LunaColors.accent : LunaColors.tertiaryText)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(checked ? LunaColors.accentSoft : LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(checked ? LunaColors.accent.opacity(0.45) : LunaColors.separator, lineWidth: checked ? 0.9 : 0.5))
                        }.buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("有效期").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LunaRelayGrantTTL.allCases) { ttl in
                                let active = selectedTTL == ttl
                                Button { LunaHaptics.selection(); selectedTTL = ttl } label: {
                                    Text(ttl.label).font(.caption.weight(.semibold)).foregroundStyle(active ? .white : LunaColors.primaryText)
                                        .padding(.horizontal, 13).padding(.vertical, 8)
                                        .background(active ? LunaColors.accent : LunaColors.surfaceRecessed, in: Capsule())
                                        .overlay(Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }

                VWPrimaryButton(isBusy: vault.isMutatingGrant, busyText: "正在生成授权…",
                                icon: grantTarget == .agent ? "link.badge.plus" : "desktopcomputer.and.arrow.down",
                                title: grantTarget == .agent ? "生成外部 Agent 授权链接" : "生成常用设备一键接入配置") {
                    Task { await performCreateGrant() }
                }.disabled(vault.isMutatingGrant || selectedScopes.isEmpty || !maus.isConfigured)
            }.padding(16).lunaCardSurface(cornerRadius: 20)

            if let latest = vault.latestCreatedGrant, !latest.revoked { generatedGrantResultCard(latest) }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("已授权设备与链接（\(vault.relayGrants.count)）").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                    Button { Task { await vault.fetchRelayGrants() } } label: {
                        HStack(spacing: 4) {
                            if vault.isLoadingGrants { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold)) }
                            Text("刷新").font(.caption.weight(.semibold))
                        }.foregroundStyle(LunaColors.accent)
                    }.buttonStyle(.plain).disabled(vault.isLoadingGrants)
                }
                if vault.relayGrants.isEmpty {
                    Text("当前还没有已生成的授权记录。可在上方一键创建外部 Agent 链接或常用设备配置。")
                        .font(.caption).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(14).lunaCardSurface(cornerRadius: 16)
                } else { ForEach(vault.relayGrants) { grantRowCard($0) } }
            }
        }
    }

    private func generatedGrantResultCard(_ grant: LunaRelayGrant) -> some View {
        let agentLink = grant.resolvedAgentLink(gatewayBaseURL: maus.baseURL)
        let deviceSetup = grant.resolvedDeviceSetupText(gatewayBaseURL: maus.baseURL)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(LunaColors.success)
                Text("已生成：\(grant.label)").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                LunaStatusBadge(text: "立即可用", tone: .success)
            }
            if let agentLink {
                VStack(alignment: .leading, spacing: 4) {
                    Text("外部 Agent 访问链接").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    Text(agentLink).font(.caption.monospaced()).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading).vwRecessedBox(cornerRadius: 10, stroke: false)
                }
            }
            HStack(spacing: 10) {
                if let agentLink {
                    Button { copyToClipboard(agentLink, notice: "已复制外部 Agent 授权链接") } label: {
                        Label("复制链接", systemImage: "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 40).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                }
                if let deviceSetup {
                    Button { copyToClipboard(deviceSetup, notice: "已复制常用设备一键接入配置") } label: {
                        Label("复制设备配置", systemImage: "laptopcomputer").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            .frame(maxWidth: .infinity).frame(height: 40).background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                }
            }
            if let shareText = agentLink ?? deviceSetup {
                ShareLink(item: shareText) {
                    Label("发送到其他常用设备", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        .frame(maxWidth: .infinity).frame(height: 36).background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
        .padding(14).lunaCardSurface(cornerRadius: 18)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LunaColors.success.opacity(0.45), lineWidth: 0.9))
    }

    private func grantRowCard(_ grant: LunaRelayGrant) -> some View {
        let agentLink = grant.resolvedAgentLink(gatewayBaseURL: maus.baseURL), deviceSetup = grant.resolvedDeviceSetupText(gatewayBaseURL: maus.baseURL)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: grant.isDeviceTarget ? "laptopcomputer.and.iphone" : "sparkles").font(.caption.weight(.semibold)).foregroundStyle(grant.revoked ? LunaColors.tertiaryText : LunaColors.accent)
                Text(grant.label).font(.subheadline.weight(.semibold)).foregroundStyle(grant.revoked ? LunaColors.secondaryText : LunaColors.primaryText).lineLimit(1); Spacer()
                LunaStatusBadge(text: grant.statusText, tone: grant.revoked ? .neutral : .success)
            }
            if !grant.scopes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(grant.scopes, id: \.self) { raw in
                            Text(LunaRelayGrantScope.displayLabel(for: raw)).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                .padding(.horizontal, 8).padding(.vertical, 4).background(LunaColors.surfaceRecessed, in: Capsule())
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Text(grant.expiresAt.flatMap { $0.isEmpty ? nil : "到期：\($0)" } ?? "长期有效").font(.caption2).foregroundStyle(LunaColors.secondaryText); Spacer()
                if !grant.revoked {
                    if let link = agentLink {
                        Button("复制链接") { copyToClipboard(link, notice: "已复制「\(grant.label)」授权链接") }.font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                    } else if let cfg = deviceSetup {
                        Button("复制配置") { copyToClipboard(cfg, notice: "已复制「\(grant.label)」接入配置") }.font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                    }
                    Button { pendingRevokeGrant = grant } label: {
                        Text("一键吊销").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.danger).padding(.horizontal, 10).padding(.vertical, 5).background(LunaColors.danger.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(14).lunaCardSurface(cornerRadius: 16).opacity(grant.revoked ? 0.65 : 1.0)
    }

    // MARK: - Tab 3: 自建 VW 服务器配置与应急保底

    private var selfHostedServerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自建 Vaultwarden 服务器配置").font(.headline).foregroundStyle(LunaColors.primaryText)
                    Text("兼容自定义自建密码库地址与可选服务密钥（仅存本机加密保险箱）").font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("密码库服务器地址").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText); Spacer()
                        Button { showQRScanner = true } label: { Label("扫码填入", systemImage: "qrcode.viewfinder").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent) }.buttonStyle(.plain)
                    }
                    TextField("https://vault.example.com", text: $serverURLInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .padding(.horizontal, 12).padding(.vertical, 10).vwRecessedBox(cornerRadius: 11)
                }
                DisclosureGroup(isExpanded: $showOptionalCredentials) {
                    VStack(alignment: .leading, spacing: 10) {
                        SecureField(vault.hasStoredClientID ? "Client ID 已安全保存（留空不变）" : "Client ID（可选）", text: $clientIDInput)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal, 12).padding(.vertical, 9).vwRecessedBox(cornerRadius: 10, stroke: false)
                        SecureField(vault.hasStoredClientSecret ? "Client Secret 已安全保存（留空不变）" : "Client Secret（可选）", text: $clientSecretInput)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal, 12).padding(.vertical, 9).vwRecessedBox(cornerRadius: 10, stroke: false)
                        if vault.hasStoredClientID || vault.hasStoredClientSecret {
                            Button(role: .destructive) {
                                vault.clearAPICredentialsOnly(); clientIDInput = ""; clientSecretInput = ""
                                inlineNotice = ("已清除本机保存的 API 凭据。", .neutral)
                            } label: { Label("仅清除已保存的 API 凭据", systemImage: "key.slash").font(.caption.weight(.medium)) }
                        }
                    }.padding(.top, 8)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(LunaColors.accent)
                        Text("可选服务密钥（本机加密保险箱）").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText); Spacer()
                        if vault.hasAPICredentials { LunaStatusBadge(text: "已保存", tone: .success) }
                    }
                }
                HStack(spacing: 10) {
                    VWPrimaryButton(isBusy: vault.isTesting, busyText: "正在检测…", icon: "bolt.shield.fill", title: "保存并检测连通") {
                        Task { await saveAndTestServer() }
                    }.disabled(vault.isTesting || serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if vault.isConfigured {
                        Button { showClearConfirm = true } label: {
                            Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.danger)
                                .frame(width: 44, height: 44).background(LunaColors.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain).accessibilityLabel("清除自建密码库配置")
                    }
                }
                if let probe = vault.lastProbeResult {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: probe.isReachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(probe.isReachable ? LunaColors.success : LunaColors.danger)
                            Text(probe.headline).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        }
                        ForEach(probe.details) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: item.ok ? "checkmark.circle" : "xmark.circle").font(.caption.weight(.semibold)).foregroundStyle(item.ok ? LunaColors.success : LunaColors.danger).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                    Text(item.summary).font(.caption).foregroundStyle(LunaColors.secondaryText)
                                }
                            }
                        }
                        if let advice = probe.advice, !advice.isEmpty { Text(advice).font(.caption).foregroundStyle(LunaColors.warning) }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).vwRecessedBox(cornerRadius: 12, stroke: false)
                }
            }.padding(16).lunaCardSurface(cornerRadius: 20)

            VStack(alignment: .leading, spacing: 10) {
                Text("主机离线应急保底").font(.headline).foregroundStyle(LunaColors.primaryText)
                Text("主力主机关机或断网时，可切换到云端应急模型继续对话。").font(.caption).foregroundStyle(LunaColors.secondaryText)
                HStack {
                    Text("云端应急模型").font(.subheadline).foregroundStyle(LunaColors.primaryText); Spacer()
                    LunaStatusBadge(text: hasCloudEmergencyConfigured ? "已就绪" : "未配置", tone: hasCloudEmergencyConfigured ? .success : .neutral)
                }.padding(.horizontal, 12).padding(.vertical, 9).vwRecessedBox(cornerRadius: 10, stroke: false)
                NavigationLink { LunaAPISettingsPage() } label: {
                    Label("配置 / 切换云端应急模型", systemImage: "arrow.triangle.branch").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 42).background(primaryHostOnline ? LunaColors.accent : LunaColors.warning, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain)
            }.padding(16).lunaCardSurface(cornerRadius: 20)
        }
    }

    // MARK: - 交互动作

    private func performCreateGrant() async {
        inlineNotice = nil
        let auth = await vault.ensureBiometricUnlocked(reason: "验证身份以生成跨设备/外部 Agent 授权链接")
        guard auth.ok else { if let err = auth.error { inlineNotice = (err, .warning) }; return }
        switch await vault.createRelayGrant(label: grantLabel, target: grantTarget, scopes: selectedScopes, ttl: selectedTTL) {
        case .success(let grant): LunaHaptics.success(); grantLabel = ""; inlineNotice = ("已生成授权「\(grant.label)」，可立即复制链接或一键接入配置。", .success)
        case .failure(let err): inlineNotice = (APIClient.friendlyErrorMessage(err, fallback: "操作失败，请稍后重试。"), .danger)
        }
    }

    private func performRevoke(grant: LunaRelayGrant) async {
        inlineNotice = nil
        let auth = await vault.ensureBiometricUnlocked(reason: "验证身份以吊销设备授权")
        guard auth.ok else { if let err = auth.error { inlineNotice = (err, .warning) }; return }
        switch await vault.revokeRelayGrant(id: grant.id) {
        case .success: LunaHaptics.success(); inlineNotice = ("已吊销授权「\(grant.label)」，链接与设备接入已即时失效。", .success)
        case .failure(let err): inlineNotice = (APIClient.friendlyErrorMessage(err, fallback: "操作失败，请稍后重试。"), .danger)
        }
    }

    private func saveAndTestServer() async {
        inlineNotice = nil
        switch vault.saveConfiguration(rawServerURL: serverURLInput, clientID: clientIDInput, clientSecret: clientSecretInput) {
        case .success(let normalized):
            serverURLInput = normalized; clientIDInput = ""; clientSecretInput = ""
            let result = await vault.testConnection(overrideRawURL: normalized)
            inlineNotice = result.isReachable ? ("自建密码库已存入本机加密保险箱，连通测试通过。", .success) : ("地址已保存，但连通测试未通过，请查看诊断信息。", .warning)
        case .failure(let err): inlineNotice = (APIClient.friendlyErrorMessage(err, fallback: "操作失败，请稍后重试。"), .danger)
        }
    }

    private func handleScannedPayload(_ raw: String) {
        guard let parsed = LunaVaultwardenStore.parseScannedQR(raw), let url = parsed.serverURL else {
            inlineNotice = ("未能从二维码识别出有效的密码库地址，请手动输入。", .warning); return
        }
        serverURLInput = url
        if let cid = parsed.clientID, !cid.isEmpty { clientIDInput = cid; showOptionalCredentials = true }
        if let csec = parsed.clientSecret, !csec.isEmpty { clientSecretInput = csec; showOptionalCredentials = true }
        inlineNotice = ("已扫码填入自建密码库地址，点击「保存并检测连通」即可验证。", .accent)
    }

    private func copyToClipboard(_ text: String, notice: String) {
        LunaAppServices.shared.copyToClipboard(text, successHaptic: true); inlineNotice = (notice, .success)
    }
}

// MARK: - 密钥条目详情 Sheet & 新增/编辑 Sheet

private struct LunaVWItemDetailSheet: View {
    @Environment(\.dismiss) private var dismiss; private var vault = LunaVaultwardenStore.shared
    let item: LunaVWItem; let onNotice: (String, LunaTone) -> Void
    @State private var loadedItem: LunaVWItem? = nil; @State private var isRevealing = false
    @State private var isSecretVisible = false; @State private var showEditSheet = false; @State private var localNotice: String? = nil
    private var activeItem: LunaVWItem { loadedItem ?? item }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let localNotice { LunaNoticeBanner(message: localNotice, tone: .accent) }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(activeItem.name).font(.title3.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                            Text(activeItem.folder).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                .padding(.horizontal, 9).padding(.vertical, 4).background(LunaColors.surfaceElevated, in: Capsule())
                        }
                        if !activeItem.username.isEmpty { detailFieldRow("账号 / 标识", activeItem.username) }
                        if !activeItem.uri.isEmpty { detailFieldRow("关联地址", activeItem.uri) }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("密钥 / 密码").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText); Spacer()
                                if isSecretVisible, let secret = activeItem.primarySecretText {
                                    Button { LunaAppServices.shared.copyToClipboard(secret, successHaptic: true); localNotice = "已复制密钥到剪贴板" } label: {
                                        Label("一键复制", systemImage: "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                                    }.buttonStyle(.plain)
                                }
                            }
                            if isSecretVisible {
                                Text(activeItem.primarySecretText ?? "（此条目未设置密码）").font(.subheadline.monospaced()).foregroundStyle(LunaColors.primaryText)
                                    .textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).vwRecessedBox(cornerRadius: 11, stroke: false)
                            } else {
                                VWPrimaryButton(isBusy: isRevealing, busyText: "正在读取密钥…", icon: vault.biometricSystemImage, title: "验证\(vault.biometricLabel)以查看 / 复制密钥") {
                                    Task { await revealSecretWithBiometrics() }
                                }.disabled(isRevealing)
                            }
                        }
                        if isSecretVisible, let notes = activeItem.notes, !notes.isEmpty { detailFieldRow("备注说明", notes) }
                    }.padding(16).lunaCardSurface(cornerRadius: 18)
                }.padding(16)
            }
            .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationTitle("密钥详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") {
                        Task {
                            let auth = await vault.ensureBiometricUnlocked(reason: "验证身份以修改密钥条目")
                            if auth.ok { showEditSheet = true } else if let err = auth.error { localNotice = err }
                        }
                    }
                }
            }
            .sheet(isPresented: $showEditSheet) { LunaVWItemEditorSheet(mode: .edit(activeItem)) { onNotice($0, $1); dismiss() } }
        }
    }

    private func detailFieldRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText); Spacer()
                Button("复制") { LunaAppServices.shared.copyToClipboard(value, successHaptic: true); localNotice = "已复制\(title)" }
                    .font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
            }
            Text(value).font(.subheadline).foregroundStyle(LunaColors.primaryText).textSelection(.enabled)
                .padding(11).frame(maxWidth: .infinity, alignment: .leading).vwRecessedBox(cornerRadius: 10, stroke: false)
        }
    }

    private func revealSecretWithBiometrics() async {
        localNotice = nil
        let auth = await vault.ensureBiometricUnlocked(reason: "验证身份以查看密钥「\(item.name)」")
        guard auth.ok else { localNotice = auth.error; return }
        if let existing = activeItem.primarySecretText, !existing.isEmpty { isSecretVisible = true; return }
        isRevealing = true; defer { isRevealing = false }
        switch await vault.revealVWItem(id: item.id) {
        case .success(let full): loadedItem = full; isSecretVisible = true
        case .failure(let err): localNotice = APIClient.friendlyErrorMessage(err, fallback: "加载失败，请稍后重试。")
        }
    }
}

private struct LunaVWItemEditorSheet: View {
    enum Mode { case create, edit(LunaVWItem) }
    @Environment(\.dismiss) private var dismiss; private var vault = LunaVaultwardenStore.shared
    let mode: Mode; let onSaved: (String, LunaTone) -> Void
    @State private var draft = LunaVWItemDraft(); @State private var errorText: String? = nil
    private var isEditing: Bool { if case .edit = mode { return true }; return false }

    var body: some View {
        NavigationStack {
            Form {
                if let errorText { Section { Text(errorText).font(.caption).foregroundStyle(LunaColors.danger) } }
                Section("基本信息") {
                    TextField("名称（必填，如：云端接口密钥）", text: $draft.name)
                    TextField("分组（可选，如：常用服务）", text: $draft.folder)
                    TextField("账号 / 用户名（可选）", text: $draft.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("关联网址（可选）", text: $draft.uri).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("密钥内容") {
                    SecureField(isEditing ? "新密钥 / 密码（留空保持不变）" : "密钥 / API Key / 密码", text: $draft.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("备注说明（可选）", text: $draft.notes, axis: .vertical).lineLimit(3...6)
                }
            }
            .navigationTitle(isEditing ? "编辑密钥" : "新增密钥").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(vault.isMutatingVWItem ? "保存中…" : "保存") { Task { await submit() } }
                        .disabled(vault.isMutatingVWItem || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if case .edit(let e) = mode {
                    draft = LunaVWItemDraft(name: e.name, folder: e.folder == "默认分组" ? "" : e.folder, username: e.username, password: e.password ?? "", uri: e.uri, notes: e.notes ?? "")
                }
            }
        }
    }

    private func submit() async {
        errorText = nil
        let actual: Result<LunaVWItem, Error>
        switch mode {
        case .create: actual = await vault.createVWItem(draft)
        case .edit(let existing): actual = await vault.updateVWItem(id: existing.id, draft: draft)
        }
        switch actual {
        case .success(let saved): LunaHaptics.success(); onSaved(isEditing ? "已更新密钥「\(saved.name)」。" : "已新增密钥「\(saved.name)」。", .success); dismiss()
        case .failure(let err): errorText = APIClient.friendlyErrorMessage(err, fallback: "保存失败，请检查内容后重试。")
        }
    }
}
