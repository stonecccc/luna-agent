import SwiftUI

// MARK: - 唯一统一的「我的助手团队」管理页与工作台入口卡片（支持全设备聚合与一键跨设备对话）

public struct LunaTeamAssistantsEntryCard: View {
    private var maus = LunaMausBotStore.shared
    private var mesh = LunaMeshStore.shared
    public init() {}

    private var snapshot: LunaMeshBotTeamSnapshot {
        mesh.botTeamSnapshot()
    }

    private var summaryCountText: String {
        let snap = snapshot
        if snap.totalBotCount == 0 { return "管理助手" }
        if snap.isMultiNode {
            return "共 \(snap.totalBotCount) 位 · \(snap.totalNodeCount) 台设备"
        }
        return "共 \(snap.totalBotCount) 位助手"
    }

    public var body: some View {
        let snap = snapshot
        NavigationLink { LunaTeamAssistantsView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "person.3.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(
                            LinearGradient(
                                colors: [LunaColors.accent, .blue],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                    Text("我的助手团队").font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    Text(summaryCountText).font(.system(
                        .caption,
                        design: .monospaced
                    ).weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                }
                if snap.allItems.isEmpty {
                    Text(maus.isConfigured || snap.totalNodeCount > 0 ? "点这里查看、新建或调整你的 AI 助手" : "连上电脑后，你的助手团队会显示在这里")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 0) {
                        let preview = Array(snap.allItems.prefix(3))
                        ForEach(Array(preview.enumerated()), id: \.element.id) { idx, item in
                            let bot = item.bot
                            HStack(spacing: 10) {
                                LunaMausBotAvatar(bot: bot, size: 28)
                                    .opacity(item.isNodeOnline ? 1.0 : 0.55)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(bot.name).font(.subheadline.weight(.medium))
                                            .foregroundStyle(
                                                item.isNodeOnline ? LunaColors.primaryText : LunaColors
                                                    .secondaryText
                                            )
                                            .lineLimit(1)
                                        if bot.chiefOfStaff == true {
                                            Text("主控").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent)
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(LunaColors.accentSoft, in: Capsule())
                                        }
                                        if !item.nodeDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            LunaDeviceTagPill(
                                                deviceName: item.nodeDisplayName,
                                                deviceSymbol: LunaMeshNodeBotGroup.inferDeviceSymbol(
                                                    platform: item.nodePlatform,
                                                    displayName: item.nodeDisplayName
                                                ),
                                                isOnline: item.isNodeOnline
                                            )
                                        }
                                    }
                                    Text(bot.roleSummary).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(bot.modelDisplayText).font(.system(.caption, design: .monospaced).weight(.medium))
                                    .foregroundStyle(LunaColors.accent)
                                    .padding(.horizontal, 8).padding(.vertical, 3.5).background(
                                        LunaColors.surfaceElevated,
                                        in: Capsule()
                                    )
                                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5)).lineLimit(1)
                            }.padding(.vertical, 8)
                            if idx < preview.count - 1 { Rectangle().fill(LunaColors.separator).frame(height: 0.5) }
                        }
                    }
                }
            }.padding(18).lunaCardSurface(cornerRadius: 22)
        }.buttonStyle(LunaTactileButtonStyle(scale: 0.985)).accessibilityIdentifier("workbench.teamAssistants.entry")
    }
}

public struct LunaTeamAssistantsView: View {
    private var maus = LunaMausBotStore.shared
    private var mesh = LunaMeshStore.shared
    @State private var query = ""
    @State private var selectedNodeIdFilter: String? = nil
    @State private var quickModelBot: LunaMausBot?
    @State private var editingBot: LunaMausBot?
    @State private var showCreateBot = false
    @State private var activeChatTarget: LunaMausBoardSessionItem?
    @State private var feedbackToast: LunaToastItem? = nil
    @State private var switchErrorMessage: String? = nil
    @State private var retrySwitchItem: LunaMeshNodeBotItem? = nil
    @State private var switchingItemId: String? = nil
    public init() {}

    private var snapshot: LunaMeshBotTeamSnapshot {
        mesh.botTeamSnapshot(searchQuery: query, selectedNodeIdFilter: selectedNodeIdFilter)
    }

    public var body: some View {
        let snap = snapshot
        List {
            if let toast = feedbackToast, !toast.message.isEmpty {
                Section {
                    LunaStatusBanner(icon: "checkmark.circle.fill", text: toast.message, tint: LunaColors.success) {
                        feedbackToast = nil
                    }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }
            if let err = switchErrorMessage, !err.isEmpty {
                Section {
                    LunaStatusBanner(
                        icon: "exclamationmark.triangle.fill",
                        text: err,
                        tint: LunaColors.warning,
                        actionTitle: retrySwitchItem != nil ? "重试" : nil,
                        onAction: {
                            if let item = retrySwitchItem {
                                Task { await openChat(for: item) }
                            }
                        },
                        onDismiss: {
                            switchErrorMessage = nil
                            retrySwitchItem = nil
                        }
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            if snap.isMultiNode {
                Section {
                    LunaDeviceFilterStrip(snapshot: snap, selectedNodeId: $selectedNodeIdFilter)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .listRowBackground(Color.clear)
                }
            }

            if !maus.isConfigured, snap.totalNodeCount == 0 {
                Section {
                    LunaNoticeBanner(title: "还没连上电脑端", message: "请先在「设置」里扫码连接电脑，连接后即可查看和管理所有助手。", tone: .warning)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            } else if snap.totalBotCount == 0, snap.onlineNodeCount == 0, maus.isLoadingBots || mesh.isRefreshingAll {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在同步各设备的助手团队…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if snap.filteredGroups.isEmpty {
                Section {
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("没有找到包含「\(query)」的助手或设备").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("还没有创建助手").font(.subheadline.weight(.semibold))
                            Button { showCreateBot = true } label: { Label("新建第一位助手", systemImage: "plus.circle.fill") }
                                .buttonStyle(.borderedProminent)
                        }.padding(.vertical, 6)
                    }
                }
            } else {
                ForEach(snap.filteredGroups) { group in
                    Section {
                        if !group.isOnline {
                            LunaOfflineDeviceBannerRow(group: group) {
                                Task { await mesh.refreshSingleNode(nodeId: group.nodeId) }
                            }
                        }
                        if group.items.isEmpty, group.isOnline {
                            Text("这台设备目前还没有创建助手")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        } else {
                            ForEach(group.items) { item in
                                assistantRow(item, showDeviceTag: !item.nodeDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    } header: {
                        if snap.isMultiNode {
                            LunaDeviceGroupHeaderView(group: group) {
                                Task { await mesh.refreshSingleNode(nodeId: group.nodeId) }
                            }
                        } else {
                            Text("全部助手（\(group.items.count)）")
                        }
                    } footer: {
                        if group.id == snap.filteredGroups.last?.id {
                            Text(
                                snap.isMultiNode
                                    ? "点击任意设备上的「对话」会自动切到该设备直连沟通；单台设备离线不影响其他设备。"
                                    : "点模型标签可秒切模型；点「编辑」可修改助手名称、职责与能力。"
                            )
                        }
                    }
                }
            }
        }
        .lunaReadableWidth(820).navigationTitle("我的助手团队").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索助手名称、职责、模型或设备")
        .toolbar {
            if maus.isConfigured || snap.totalNodeCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCreateBot = true } label: { Label("新建助手", systemImage: "plus") }
                }
            }
        }
        .refreshable {
            async let allNodes: Void = mesh.refreshAllNodes()
            async let bots: Void = maus.refreshBots()
            async let insts: Void = maus.refreshInstances()
            _ = await (allNodes, bots, insts)
        }
        .task {
            mesh.startIfNeeded()
            if maus.isConfigured || !mesh.nodes.isEmpty {
                async let allNodes: Void = mesh.refreshAllNodes()
                if maus.isConfigured, maus.bots.isEmpty { await maus.refreshBots() }
                if maus.isConfigured, maus.instances.isEmpty { await maus.refreshInstances() }
                _ = await allNodes
            }
        }
        .navigationDestination(item: $activeChatTarget) { LunaMausBotChatView(bot: $0.bot, threadId: $0.threadId) }
        .sheet(item: $quickModelBot) { target in LunaQuickModelPickerSheet(
            bot: target,
            onModelChanged: showToast,
            onOpenFullEditor: { editingBot = target }
        ) }
        .sheet(item: $editingBot) { LunaMausBotModelEditorSheet(bot: $0, onSaved: showToast) }
        .sheet(isPresented: $showCreateBot) { LunaMausCreateBotSheet(onCreated: showToast) }
        .lunaToastAutoDismiss(item: $feedbackToast, dismissAnimation: .easeOut(duration: 0.2))
    }

    private func assistantRow(_ item: LunaMeshNodeBotItem, showDeviceTag: Bool) -> some View {
        let bot = item.bot
        let isSwitching = switchingItemId == item.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                LunaMausBotAvatar(bot: bot, size: 42)
                    .opacity(item.isNodeOnline ? 1.0 : 0.5)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(bot.name).font(.subheadline.weight(.semibold))
                            .foregroundStyle(item.isNodeOnline ? LunaColors.primaryText : LunaColors.secondaryText)
                            .lineLimit(1)
                        if bot.chiefOfStaff == true {
                            Text("主控").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(LunaColors.accent.opacity(0.14), in: Capsule())
                                .foregroundStyle(LunaColors.accent)
                        }
                        if item.isNodeOnline, bot.isWorking {
                            LunaStatusBadge(text: "工作中", tone: .accent)
                        }
                        if showDeviceTag {
                            LunaDeviceTagPill(
                                deviceName: item.nodeDisplayName,
                                deviceSymbol: LunaMeshNodeBotGroup.inferDeviceSymbol(
                                    platform: item.nodePlatform,
                                    displayName: item.nodeDisplayName
                                ),
                                isOnline: item.isNodeOnline
                            )
                        }
                    }
                    Text(isSwitching ? "正在切换到「\(item.nodeDisplayName)」…" : bot.roleSummary)
                        .font(.caption)
                        .foregroundStyle(isSwitching ? LunaColors.accent : LunaColors.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            }
            assistantRowActions(item)
        }
        .padding(.vertical, 4)
        .opacity(item.isNodeOnline ? 1.0 : 0.72)
    }

    private func assistantRowActions(_ item: LunaMeshNodeBotItem) -> some View {
        let isSwitching = switchingItemId == item.id
        return HStack(spacing: 8) {
            modelPickerButton(for: item)
            Spacer()
            if item.isNodeOnline {
                Button("编辑") {
                    Task { await prepareNodeAndRun(item) { editingBot = $0 } }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(switchingItemId != nil)

                Button {
                    Task { await openChat(for: item) }
                } label: {
                    if isSwitching {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(item.isCurrentActiveNode ? "对话" : "切过去聊")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(switchingItemId != nil)
            } else {
                Button("重连设备") {
                    Task { await mesh.refreshSingleNode(nodeId: item.nodeId) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func modelPickerButton(for item: LunaMeshNodeBotItem) -> some View {
        let bot = item.bot
        let instId = bot.modelSelection?.instanceId ?? ""
        let matched = item.isCurrentActiveNode ? maus.instances.first(where: { $0.id == instId }) : nil
        let effortRaw = bot.modelSelection?.thinkingLevelText ?? ""
        let effortLabel = effortRaw.isEmpty ? "" : " · \(LunaThinkingLevelFormatter.displayLabel(for: effortRaw))"
        return Button {
            LunaHaptics.selection()
            Task { await prepareNodeAndRun(item) { quickModelBot = $0 } }
        } label: {
            HStack(spacing: 5) {
                LunaModelSourceTypeBadge(
                    sourceType: matched?.sourceType ?? LunaModelSourceType.infer(provider: instId)
                )
                Text("\(bot.modelDisplayText)\(effortLabel)").font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.secondaryText)
            }.padding(.horizontal, 8).padding(.vertical, 5).background(
                LunaColors.secondaryBackground,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(!item.isNodeOnline || switchingItemId != nil)
    }

    private func openChat(for item: LunaMeshNodeBotItem) async {
        switchErrorMessage = nil
        retrySwitchItem = nil
        if item.isCurrentActiveNode {
            presentChat(for: item.bot)
            return
        }
        switchingItemId = item.id
        defer { switchingItemId = nil }
        let res = await mesh.switchActiveNodeAndWait(to: item.nodeId, selectBotId: item.bot.id)
        if res.ok {
            let targetBot = res.selectedBot ?? item.bot
            presentChat(for: targetBot)
        } else {
            switchErrorMessage = res.message
            retrySwitchItem = item
        }
    }

    private func prepareNodeAndRun(_ item: LunaMeshNodeBotItem, action: @escaping (LunaMausBot) -> Void) async {
        switchErrorMessage = nil
        retrySwitchItem = nil
        if item.isCurrentActiveNode {
            action(item.bot)
            return
        }
        switchingItemId = item.id
        defer { switchingItemId = nil }
        let res = await mesh.switchActiveNodeAndWait(to: item.nodeId, selectBotId: item.bot.id)
        if res.ok {
            await maus.refreshInstances()
            action(res.selectedBot ?? item.bot)
        } else {
            switchErrorMessage = res.message
            retrySwitchItem = item
        }
    }

    private func presentChat(for bot: LunaMausBot) {
        activeChatTarget = .init(
            id: "\(bot.id):\(bot.activeThreadId)",
            bot: bot,
            threadId: bot.activeThreadId,
            title: "\(bot.name) · 主对话",
            isSubThread: false,
            isBusy: bot.isWorking,
            updatedDate: Date(),
            contextSummary: nil
        )
    }

    private func showToast(_ message: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            feedbackToast = LunaToastItem(message: message, duration: .seconds(3.2))
        }
    }
}
