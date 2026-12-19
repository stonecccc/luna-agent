import SwiftUI

// MARK: - iCloud 隐形账号多节点自动发现、一键切换与机器人聚合管理视图（iOS / iPadOS / macOS 通用）

struct LunaMeshNodesManagementView: View {
    @Environment(LunaStore.self) private var store
    private var mesh = LunaICloudMeshCoordinator.shared
    private var maus = LunaMausBotStore.shared

    @State private var isSwitchingNodeId: String? = nil
    @State private var feedbackMessage: String? = nil
    @State private var feedbackIsError: Bool = false
    @State private var showPastePairKey: Bool = false

    var body: some View {
        Form {
            Section("Apple 账号多节点自动发现") {
                HStack(spacing: 12) {
                    Image(systemName: mesh.isICloudReady ? "icloud.and.arrow.up.fill" : "icloud.slash")
                        .font(.system(size: 22))
                        .foregroundStyle(mesh.isICloudReady ? LunaColors.accent : LunaColors.secondaryText)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(mesh.isICloudReady ? "已开启 iCloud 隐形多节点与动态 IPv6 同步" : "当前未登录 iCloud，仅使用本机配置")
                            .font(.system(size: 14, weight: .semibold))
                        Text("同 Apple ID 下无需注册账号，Mac 端自动上报最新局域网与动态 IPv6 地址；Linux 服务器在任意一端扫码添加一次即可同步全端。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LunaColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("立即同步") {
                        mesh.registerCurrentNodeIfConfigured(publishToCloud: true)
                        mesh.pullFromICloud()
                        feedbackIsError = false
                        feedbackMessage = "已刷新 iCloud 多节点与最新动态 IPv6 地址。"
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)

                if let ipv6 = mesh.detectedGlobalIPv6, !ipv6.isEmpty {
                    LabeledContent("本机已上报动态 IPv6") {
                        Text(ipv6)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            Section("已登录的客户端设备") {
                HStack(spacing: 10) {
                    Image(systemName: currentClientSymbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(LunaColors.accent)
                        .frame(width: 32, height: 32)
                        .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(currentClientName)
                                .font(.system(size: 14.5, weight: .semibold))
                            Text("本机")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LunaColors.accent, in: Capsule())
                        }
                        Text(mesh.isICloudReady ? "已登录当前 Apple 账号 · 自动同步名下全部机器人主机" : "本机客户端 · 开启 iCloud 后可多端自动同步")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("机器人所在主机（\(mesh.syncedNodes.count) 台）") {
                if mesh.syncedNodes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("还没有发现其他主机")
                            .font(.system(size: 14, weight: .medium))
                        Text("在你的其他 Mac 上打开 Luna Agent，或点下方按钮添加一台 Linux 主机，即可自动同步到所有苹果设备。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.vertical, 6)
                } else {
                    ForEach(mesh.syncedNodes) { node in
                        nodeRow(node)
                    }
                }

                Button {
                    showPastePairKey = true
                } label: {
                    Label("添加新主机（Linux 服务器 / 其他电脑）", systemImage: "plus.circle.fill")
                        .font(.system(size: 13.5, weight: .medium))
                }
                .buttonStyle(.bordered)
            }

            Section("当前主机的全部机器人（\(maus.visibleBots.count) 位）") {
                if maus.visibleBots.isEmpty {
                    Text("当前主机尚未加载到助手，切换主机或连接后即可在这里统一查看。")
                        .font(.system(size: 13))
                        .foregroundStyle(LunaColors.secondaryText)
                } else {
                    let currentHostName = mesh.syncedNodes.first(where: { $0.nodeId == mesh.activeNodeId })?.displayName ?? "当前机器人主机"
                    ForEach(maus.visibleBots) { bot in
                        HStack(spacing: 10) {
                            Image(systemName: bot.avatarSymbol)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 26, height: 26)
                                .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(bot.name)
                                    .font(.system(size: 14, weight: .medium))
                                Text(bot.roleSummary.isEmpty ? "归属：\(currentHostName)" : "\(currentHostName) · \(bot.roleSummary)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if bot.isWorking {
                                Text("运行中")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(LunaColors.warning)
                            } else {
                                Text("就绪")
                                    .font(.system(size: 12))
                                    .foregroundStyle(LunaColors.success)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if let feedbackMessage, !feedbackMessage.isEmpty {
                Section {
                    Text(feedbackMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(feedbackIsError ? LunaColors.danger : LunaColors.success)
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("我的设备")
        .onAppear {
            mesh.pullFromICloud()
            mesh.registerCurrentNodeIfConfigured(publishToCloud: false)
        }
        .sheet(isPresented: $showPastePairKey) {
            LunaPastePairKeySheet(onConnected: {
                showPastePairKey = false
                mesh.registerCurrentNodeIfConfigured(publishToCloud: true)
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
            })
            #if os(macOS)
            .frame(width: 480, height: 360)
            #endif
        }
    }

    private func nodeRow(_ node: LunaICloudMeshNodeRecord) -> some View {
        let isActive = (node.nodeId == mesh.activeNodeId)
        let hasIPv6 = !node.dynamicIPv6Endpoints.isEmpty
        let hasLAN = !node.lanEndpoints.isEmpty
        let hasKey = (LunaKeychain.loadNodeToken(nodeId: node.nodeId, fallbackToLegacy: node.isPrimary)?.isEmpty == false)
        let rolePresentation = LunaDeviceRolePresentation.resolve(
            name: node.displayName,
            subtitle: node.platform,
            explicitController: node.isController,
            explicitControlled: node.isControlled,
            rawRoles: [],
            explicitBotCount: node.onlineBotCount,
            isCurrentPrimaryHost: isActive,
            currentHostOnlineBots: (isActive && maus.isConnected) ? maus.bots.count : nil
        )

        return HStack(spacing: 12) {
            Image(systemName: node.platform == "macos" ? "desktopcomputer" : "server.rack")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isActive ? LunaColors.accent : LunaColors.secondaryText)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? LunaColors.accentSoft : LunaColors.secondaryBackground)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(node.displayName)
                        .font(.system(size: 14.5, weight: .semibold))
                    if isActive {
                        Text("当前连接")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(LunaColors.accentSoft, in: Capsule())
                    }
                }

                LunaDeviceRoleBadgesView(
                    presentation: rolePresentation,
                    botNames: isActive && maus.isConnected ? maus.bots.map(\.name) : [],
                    compact: false
                )

                HStack(spacing: 8) {
                    Text(hasLAN ? "局域网直连" : "远程线路")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                    if hasIPv6 {
                        Text("· IPv6 实时同步")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LunaColors.success)
                    }
                    Text(hasKey ? "· 密钥就绪" : "· 待同步密钥")
                        .font(.system(size: 12))
                        .foregroundStyle(hasKey ? LunaColors.secondaryText : LunaColors.warning)
                }
            }

            Spacer(minLength: 8)

            if !isActive {
                Button {
                    guard isSwitchingNodeId == nil else { return }
                    isSwitchingNodeId = node.nodeId
                    Task {
                        let res = await mesh.switchToNode(node, store: store)
                        isSwitchingNodeId = nil
                        feedbackIsError = !res.ok
                        feedbackMessage = res.message
                    }
                } label: {
                    if isSwitchingNodeId == node.nodeId {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("切换至此主机")
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if !isActive {
                Button(role: .destructive) {
                    mesh.removeNode(node.nodeId)
                } label: {
                    Label("从多节点列表移除", systemImage: "trash")
                }
            }
        }
    }

    private var currentClientName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "我的 Mac"
        #else
        return UIDevice.current.name
        #endif
    }

    private var currentClientSymbol: String {
        #if os(macOS)
        return "laptopcomputer"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #endif
    }
}
