import SwiftUI

// MARK: - 多设备助理团队共用原生组件（iOS / iPadOS / macOS 共用，遵循 Apple PM UX v2）

/// 顶部设备筛选胶囊条（仅在多设备时显示；单设备自动隐藏，零视觉干扰）。
struct LunaDeviceFilterStrip: View {
    let snapshot: LunaMeshBotTeamSnapshot
    @Binding var selectedNodeId: String?

    var body: some View {
        if snapshot.isMultiNode {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(
                        title: "全部设备",
                        countText: "\(snapshot.totalBotCount)",
                        dotColor: snapshot.onlineNodeCount > 0 ? LunaColors.success : LunaColors.secondaryText,
                        isSelected: selectedNodeId == nil,
                        isOffline: false
                    ) {
                        LunaHaptics.selection()
                        selectedNodeId = nil
                    }

                    ForEach(snapshot.allGroups) { group in
                        filterChip(
                            title: group.displayName,
                            countText: group.isOnline ? "\(group.items.count)" : "离线",
                            dotColor: group.isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.6),
                            isSelected: selectedNodeId == group.nodeId,
                            isOffline: !group.isOnline
                        ) {
                            LunaHaptics.selection()
                            selectedNodeId = (selectedNodeId == group.nodeId) ? nil : group.nodeId
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func filterChip(
        title: String,
        countText: String,
        dotColor: Color,
        isSelected: Bool,
        isOffline: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected ? LunaColors
                            .accent : (isOffline ? LunaColors.secondaryText : LunaColors.primaryText)
                    )
                    .lineLimit(1)
                Text(countText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(
                        isOffline ? LunaColors
                            .secondaryText : (isSelected ? LunaColors.accent : LunaColors.secondaryText)
                    )
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        isSelected ? LunaColors.accent.opacity(0.14) : LunaColors.secondaryBackground,
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? LunaColors.accentSoft : LunaColors.surfaceSecondary, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? LunaColors.accent.opacity(0.45) : LunaColors.separator.opacity(0.55),
                    lineWidth: 0.75
                )
            )
            .opacity(isOffline && !isSelected ? 0.78 : 1.0)
        }
        .buttonStyle(.plain)
    }
}

/// 设备分组标题栏（设备图标 + 设备名 + 在线/离线状态 + 单节点重连按钮）。
struct LunaDeviceGroupHeaderView: View {
    let group: LunaMeshNodeBotGroup
    let onReconnect: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: group.deviceSymbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(group.isOnline ? LunaColors.accent : LunaColors.secondaryText)

            Text(group.displayName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(group.isOnline ? LunaColors.primaryText : LunaColors.secondaryText)
                .lineLimit(1)

            HStack(spacing: 4) {
                Circle()
                    .fill(group.isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.6))
                    .frame(width: 6, height: 6)
                Text(group.statusSummaryText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(group.isOnline ? LunaColors.secondaryText : LunaColors.secondaryText)
            }

            Spacer(minLength: 4)

            if group.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
            } else if !group.isOnline {
                Button("重连", action: onReconnect)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .buttonStyle(.plain)
            } else {
                Text("\(group.items.count) 位")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
            }
        }
        .textCase(nil)
    }
}

/// 紧凑设备归属徽章（在「全部设备」或预览卡片中清晰标注每个机器人所在设备与在线状态）。
struct LunaDeviceTagPill: View {
    let deviceName: String
    let deviceSymbol: String
    let isOnline: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.55))
                .frame(width: 5.5, height: 5.5)
            Image(systemName: deviceSymbol)
                .font(.system(size: 9.5, weight: .semibold))
            Text(deviceName)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(isOnline ? LunaColors.secondaryText : LunaColors.secondaryText.opacity(0.8))
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(LunaColors.secondaryBackground, in: Capsule())
    }
}

/// 离线或鉴权失效设备的优雅降级提示行（说人话 + 给一键退路，绝不阻塞主列表）。
struct LunaOfflineDeviceBannerRow: View {
    let group: LunaMeshNodeBotGroup
    let onReconnect: () -> Void

    private var titleText: String {
        group.isAuthError ? "「\(group.displayName)」需要重新配对" : "「\(group.displayName)」暂时离线"
    }

    private var detailText: String {
        if group.isAuthError {
            return "登录状态已失效，请前往「设置 → 多设备管理」重新配对这台设备。"
        }
        return "目前连不上这台设备，不影响其他在线设备上的助手正常使用。"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: group.isAuthError ? "key.slash" : "wifi.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.secondaryText)
                .frame(width: 28, height: 28)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                Text(detailText)
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if group.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else if !group.isAuthError {
                Button("重新连接", action: onReconnect)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .opacity(0.88)
    }
}

/// 工作台「助手团队矩阵」复用的其他设备在线机器人分组（含一键切过去聊与离线重连）。
struct LunaWBRemoteDeviceBotsSections: View {
    let groups: [LunaMeshNodeBotGroup]
    let onSwitchAndChat: (LunaMeshNodeBotItem) -> Void
    let onReconnect: (String) -> Void

    var body: some View {
        ForEach(groups) { group in
            Section {
                if !group.isOnline {
                    LunaOfflineDeviceBannerRow(group: group) { onReconnect(group.nodeId) }
                } else if group.items.isEmpty {
                    Text("这台设备目前还没有创建助手")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                } else {
                    ForEach(group.items) { item in
                        let bot = item.bot
                        HStack(spacing: 10) {
                            LunaMausBotAvatar(bot: bot, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(bot.name).font(.subheadline.weight(.semibold))
                                    if bot.chiefOfStaff == true {
                                        Text("主控").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent)
                                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                                            .background(LunaColors.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                                Text("\(bot.modelDisplayText) · \(bot.roleSummary)")
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button("切过去聊") { onSwitchAndChat(item) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                LunaDeviceGroupHeaderView(group: group) { onReconnect(group.nodeId) }
            }
        }
    }
}

#if os(macOS)
    /// macOS 侧边栏「其他设备上的助手」分组（点击直接切节点并打开对话，离线设备独立重连不阻塞主列表）。
    struct MacSidebarRemoteDeviceSections: View {
        let groups: [LunaMeshNodeBotGroup]
        let onSelectRemoteBot: ((String, LunaMausBot) -> Void)?
        private var meshStore = LunaMeshStore.shared

        var body: some View {
            ForEach(groups) { group in
                Section {
                    if !group.isOnline {
                        HStack(spacing: 6) {
                            Image(systemName: group.isAuthError ? "key.slash" : "wifi.slash")
                                .font(.system(size: 11))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                            Text(group.isAuthError ? "需重新配对" : "暂时离线")
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                            Spacer(minLength: 4)
                            if group.isRefreshing {
                                ProgressView().controlSize(.mini)
                            } else if !group.isAuthError {
                                Button("重连") {
                                    Task { await meshStore.refreshSingleNode(nodeId: group.nodeId) }
                                }
                                .font(MacTypography.badge)
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.vertical, 2)
                    } else if group.items.isEmpty {
                        Text("暂无助手")
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    } else {
                        ForEach(group.items) { item in
                            Button {
                                onSelectRemoteBot?(group.nodeId, item.bot)
                            } label: {
                                HStack(spacing: 8) {
                                    MacCleanBotAvatar(bot: item.bot, size: 22)
                                    Text(item.bot.name)
                                        .font(MacTypography.sidebarRow)
                                        .foregroundStyle(MacNativeColors.label)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    if item.bot.isWorking {
                                        ProgressView()
                                            .controlSize(.small)
                                            .scaleEffect(0.75)
                                    }
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("切换到「\(group.displayName)」并与 \(item.bot.name) 对话")
                        }
                    }
                } header: {
                    HStack(spacing: 5) {
                        Image(systemName: group.deviceSymbolName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(
                                group.isOnline ? MacNativeColors.secondaryLabel : MacNativeColors
                                    .tertiaryLabel
                            )
                        Text(group.displayName)
                            .font(MacTypography.sidebarSection)
                            .lineLimit(1)
                        Circle()
                            .fill(
                                group.isOnline ? MacNativeColors.systemGreen : MacNativeColors.tertiaryLabel
                                    .opacity(0.6)
                            )
                            .frame(width: 6, height: 6)
                        Spacer(minLength: 2)
                        if group.isOnline {
                            Text("\(group.items.count)")
                                .font(MacTypography.badge)
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                        }
                    }
                }
            }
        }
    }
#endif
