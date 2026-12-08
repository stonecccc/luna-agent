import SwiftUI

// MARK: - 工作台主入口（Luna 个人助理 + 唯一收拢的 Luna 总框架二级目录）

private enum WorkbenchLayer: String, CaseIterable, Identifiable {
    case runtime = "运行层", capability = "能力层", knowledge = "知识层", boundary = "边界层"
    var id: String { rawValue }
    var meta: (tag: String, subtitle: String, icon: String, tint: Color) {
        switch self {
        case .runtime: ("RUNTIME", "模型路由、供应渠道、助手团队与自动化流程", "cpu.fill", LunaColors.accent)
        case .capability: ("CAPABILITY", "AI 技能库与外部工具连接", "wand.and.stars", LunaColors.primaryText)
        case .knowledge: ("KNOWLEDGE", "知识笔记、常用词典与项目/话术/备忘", "brain.head.profile", LunaColors.warning)
        case .boundary: ("BOUNDARY", "安全红线、助手规范、密钥别名与设备台账", "shield.lefthalf.filled", LunaColors.success)
        }
    }
}

private struct WorkbenchSearchHit: Identifiable {
    enum Target { case models, teamBots, automations, skills, mcp, brainGlossary, projects, phrases, gotchas, safety, rules, devices, vaultwarden, configFiles }
    let id: String; let layer: WorkbenchLayer; let category, title, subtitle: String; let target: Target
}

private extension View {
    func wbSectionCard() -> some View {
        #if os(macOS)
        padding(16).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 0.75))
        #else
        padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
        #endif
    }
}

@MainActor
private struct WorkbenchMetrics {
    let visibleCustomSections: [LunaWBCustomSection]
    let runtimeCount, capabilityCount, knowledgeCount, boundaryCount: Int
    let defaultModelSummary: String

    init(store: LunaStore, maus: LunaMausBotStore, emptyModelHint: String) {
        let w = store.workbench
        visibleCustomSections = w.customSections.filter {
            let id = $0.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), title = $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return id != "sec-luna-framework-files" && !title.hasPrefix("Luna 总框架") && !id.contains("peopleos") && !title.lowercased().replacingOccurrences(of: " ", with: "").contains("peopleos")
        }
        runtimeCount = w.providerChannels.count + w.modelRoutes.count + max(maus.bots.count, w.bots.count) + w.automations.count
        capabilityCount = w.skills.count + w.mcpTools.count
        knowledgeCount = w.brainNotes.count + w.glossary.count + w.projects.count + w.phrases.count + w.gotchas.count
        boundaryCount = w.safetyRules.count + w.agentRules.count + w.devices.count + w.configFiles.count + w.vaultAliases.count
        let tp = LunaSystemModelTiersStore.shared.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        defaultModelSummary = !tp.isEmpty ? LunaSystemModelTiersStore.shared.option(for: tp).compactTitle : (maus.primaryBot?.modelDisplayText ?? emptyModelHint)
    }

    var totalCoreLedgerCount: Int { runtimeCount + capabilityCount + knowledgeCount + boundaryCount + visibleCustomSections.reduce(0) { $0 + $1.items.count } }
    func count(for layer: WorkbenchLayer) -> Int {
        switch layer { case .runtime: runtimeCount; case .capability: capabilityCount; case .knowledge: knowledgeCount; case .boundary: boundaryCount }
    }
}

private struct LayerStatTile: View {
    let layer: WorkbenchLayer; let count: Int; var selected = false
    var body: some View {
        let m = layer.meta
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: m.icon).font(.caption2.weight(.bold)).foregroundStyle(selected ? .white : m.tint); Spacer(minLength: 0)
                Text("\(count)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(selected ? .white : LunaColors.primaryText)
            }
            Text(layer.rawValue).font(.caption2.weight(.semibold)).foregroundStyle(selected ? .white.opacity(0.95) : LunaColors.secondaryText).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? m.tint : LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct LunaResultsView: View {
    @Environment(LunaStore.self) private var store
    private var maus = LunaMausBotStore.shared
    private var caps = ServerCapabilitiesStore.shared
    @State private var isSyncingSnapshot = false; @State private var showAvatarSkinPicker = false

    private func headerSubtitle(_ m: WorkbenchMetrics) -> String {
        if !maus.isConfigured {
            return "本地个人助理立即可用 · 扫码连电脑解锁 AI 团队"
        }
        if caps.supportsWorkbenchSnapshot || m.totalCoreLedgerCount > 0 {
            return "个人助理与\(caps.frameworkTitle) · 随时调节并同步"
        }
        return "个人助理与助手团队 · 已连上电脑端"
    }

    var body: some View {
        let m = WorkbenchMetrics(store: store, maus: maus, emptyModelHint: "点击进入二级目录调节")
        let liveState = BotAvatarSkinStore.shared.resolveLiveState(maus: maus)
        NavigationStack {
            ScrollView {
                #if os(macOS)
                let stackSpacing: CGFloat = 16
                #else
                let stackSpacing: CGFloat = 14
                #endif
                LazyVStack(alignment: .leading, spacing: stackSpacing) {
                    #if os(macOS)
                    Text(headerSubtitle(m))
                        .font(LunaTypography.cardBody)
                        .foregroundStyle(LunaColors.secondaryText)
                    #else
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("工作台").font(.largeTitle.bold()).foregroundStyle(LunaColors.primaryText)
                            Text(headerSubtitle(m))
                                .font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 8)
                        LunaNotificationBellButton()
                        Button { LunaHaptics.selection(); store.selectedTab = .inbox } label: {
                            HStack(spacing: 8) {
                                LunaLivePrimaryBotAvatar(size: 38)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(maus.primaryBot?.name ?? "主助手").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                    Text(liveState.displayName).font(.caption2.weight(.medium)).foregroundStyle(liveState.accentColor).lineLimit(1)
                                }
                            }
                            .padding(.leading, 6).padding(.trailing, 11).padding(.vertical, 5)
                            .background(LunaColors.elevatedCard, in: Capsule()).overlay(Capsule().strokeBorder(LunaColors.cardBorder, lineWidth: 1))
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .contextMenu { Button { showAvatarSkinPicker = true } label: { Label("切换主助手形象", systemImage: "sparkles") } }
                        .accessibilityLabel("前往智能助理，长按可切换主助手形象")
                    }
                    #endif

                    if let notice = store.actionNotice, !notice.isEmpty {
                        LunaStatusBanner(icon: "checkmark.circle.fill", text: notice, tint: LunaColors.success, actionTitle: "去智能助理", onAction: { store.actionNotice = nil; store.selectedTab = .inbox }, onDismiss: { store.actionNotice = nil })
                    }

                    if caps.supportsTokenUsage {
                        LunaTokenUsageEntryCard()
                    }

                    if caps.supportsVault {
                        HStack(alignment: .top, spacing: 12) {
                            LunaPersonalAssistantEntryCard().containerRelativeFrame(.horizontal) { w, _ in max(150, (w - 12) * 0.58) }
                            LunaVaultwardenEntryCard().frame(maxWidth: .infinity)
                        }
                    } else {
                        LunaPersonalAssistantEntryCard()
                    }

                    if !maus.isConfigured {
                        workbenchEmptyGuideCard
                    } else if caps.supportsWorkbenchSnapshot {
                        LunaAdaptiveGrid(regularColumns: 2, spacing: 14) {
                            LunaTeamAssistantsEntryCard()
                            if m.totalCoreLedgerCount == 0 { workbenchEmptyGuideCard } else { lunaFrameworkEntryCard(m) }
                        }
                    } else {
                        LunaTeamAssistantsEntryCard()
                    }

                    if caps.supportsAutomationMonitor || caps.supportsGroupBoard {
                        LunaAdaptiveGrid(regularColumns: 2, spacing: 14) {
                            if caps.supportsAutomationMonitor { LunaAutomationSummaryCard() }
                            if caps.supportsGroupBoard { LunaGroupBoardSummaryCard() }
                        }
                    }

                    if caps.supportsDevices {
                        LunaWorkbenchDevicesSection()
                    }
                }
                #if os(macOS)
                .lunaReadableWidth(1040).padding(24)
                #else
                .lunaReadableWidth(1080).padding(16)
                #endif
            }
            .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationBarTitleDisplayMode(.inline)
            #if os(macOS)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Text("工作台")
                        .font(LunaTypography.pageTitle)
                        .foregroundStyle(LunaColors.primaryText)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    LunaNotificationBellButton(bindGlobalPopover: AppRouter.shared.selectedTab == .results)
                    Button { store.selectedTab = .inbox } label: {
                        HStack(spacing: 6) {
                            LunaLivePrimaryBotAvatar(size: 22)
                            Text(maus.primaryBot?.name ?? "主助手")
                                .font(LunaTypography.metaSemibold)
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("回到智能助理")
                }
            }
            #endif
            .refreshable { await AppSyncCoordinator.shared.syncAll(trigger: .pullToRefresh, store: store) }
            .sheet(isPresented: $showAvatarSkinPicker) { LunaAvatarSkinPickerSheet() }
        }
    }

    private func lunaFrameworkEntryCard(_ m: WorkbenchMetrics) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                NavigationLink { LunaFrameworkHubView(initialLayer: nil) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 38, height: 38)
                            .background(LinearGradient(colors: [LunaColors.accent, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(caps.frameworkTitle).font(.headline).foregroundStyle(LunaColors.primaryText)
                                Text("可调节").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.accent.opacity(0.12), in: Capsule())
                                if store.totalPendingWorkbenchAdvices > 0 {
                                    Text("待审 \(store.totalPendingWorkbenchAdvices)").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(LunaColors.warning, in: Capsule())
                                }
                            }
                            Text("共 \(m.totalCoreLedgerCount) 项 · 快照 \(store.workbenchLastSyncedDisplay)").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)

                Button {
                    Task {
                        isSyncingSnapshot = true
                        async let s: Void = store.requestWorkbenchSnapshotSync()
                        async let b: Void = maus.refreshBots()
                        async let i: Void = maus.refreshInstances()
                        async let u: Void = LunaTokenUsageStore.shared.refresh(force: true)
                        _ = await (s, b, i, u)
                        isSyncingSnapshot = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isSyncingSnapshot { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.triangle.2.circlepath").font(.caption.weight(.semibold)) }
                        Text("同步").font(.caption.weight(.semibold))
                    }.foregroundStyle(LunaColors.accent).padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.accent.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).disabled(isSyncingSnapshot).accessibilityLabel("一键刷新 Luna 总框架配置")
            }

            HStack(spacing: 8) {
                ForEach(WorkbenchLayer.allCases) { layer in
                    NavigationLink { LunaFrameworkHubView(initialLayer: layer) } label: { LayerStatTile(layer: layer, count: m.count(for: layer)) }.buttonStyle(.plain)
                }
            }

            NavigationLink { LunaFrameworkHubView(initialLayer: nil) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Text("默认模型：\(m.defaultModelSummary)").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Spacer(minLength: 4)
                    Text("展开全部").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.buttonStyle(.plain)
        }.wbSectionCard()
    }

    @ViewBuilder
    private var workbenchEmptyGuideCard: some View {
        if !maus.isConfigured {
            LunaUnpairedHeroCard(
                title: "扫码直连电脑，管理你的工作区",
                subtitle: "连上后，自动同步你的电脑状态、常用文件夹和助手设置。",
                showAdvancedEntry: false,
                onPrimaryScan: { LunaOnboardingState.shared.reopen() }
            )
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title2).foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("正在同步电脑工作区").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("如果刚刚连上电脑，点下方按钮立即刷新一次，或直接去「智能助理」开始聊天。")
                            .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    Task { isSyncingSnapshot = true; _ = await store.fetchWorkbenchSnapshotFromServer(force: true); await maus.refreshBots(); isSyncingSnapshot = false }
                } label: {
                    Label(isSyncingSnapshot ? "正在刷新…" : "立即同步工作区", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                }.buttonStyle(.borderedProminent).tint(LunaColors.accent).disabled(isSyncingSnapshot)
            }
            .padding(14).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.separator.opacity(0.6), lineWidth: 0.75))
        }
    }
}

// MARK: - Luna 总框架二级目录

private struct LunaFrameworkHubView: View {
    @Environment(LunaStore.self) private var store
    private var maus = LunaMausBotStore.shared
    private var caps = ServerCapabilitiesStore.shared

    @State private var searchQuery = ""; @State private var selectedLayerFilter: WorkbenchLayer?
    @State private var showSyncSheet = false; @State private var isSyncingSnapshot = false
    @State private var showGlobalAdviceSheet = false; @State private var globalAdviceGenerateTemplate = false
    @State private var showAllAdvicesSheet = false; @State private var showAddCustomSectionSheet = false; @State private var showQuickAddGlossary = false
    @State private var newSecTitle = ""; @State private var newSecSubtitle = ""; @State private var newSecIcon = "tray.full"

    private let gridColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    init(initialLayer: WorkbenchLayer? = nil) { _selectedLayerFilter = State(initialValue: initialLayer) }

    private var searchHits: [WorkbenchSearchHit] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let w = store.workbench; var hits: [WorkbenchSearchHit] = []
        func scan<T>(_ list: [T], _ prefix: String, _ layer: WorkbenchLayer, _ cat: String, _ target: WorkbenchSearchHit.Target, _ id: (T) -> String, _ title: (T) -> String, _ sub: (T) -> String, _ keys: (T) -> [String]) {
            for item in list where keys(item).contains(where: { $0.lowercased().contains(q) }) {
                hits.append(.init(id: "\(prefix)-\(id(item))", layer: layer, category: cat, title: title(item), subtitle: sub(item), target: target))
            }
        }
        scan(w.providerChannels, "ch", .runtime, "供应通道", .models, \.id, \.name, { $0.models.joined(separator: " · ") }, { [$0.name, $0.endpoint, $0.models.joined(separator: " ")] })
        scan(w.modelRoutes, "rt", .runtime, "模型路由", .models, \.id, \.target, { "\($0.tier) · \($0.channel)" }, { [$0.target, $0.channel, $0.tier] })
        scan(maus.bots, "mbot", .runtime, "在线 Bot", .teamBots, \.id, \.name, \.modelDisplayText, { [$0.name, $0.modelDisplayText] })
        scan(w.bots, "wbot", .runtime, "Bot 台账", .teamBots, \.id, \.name, \.role, { [$0.name, $0.role] })
        scan(w.automations, "auto", .runtime, "自动化流程", .automations, \.id, \.name, { [$0.statusDisplayText, $0.schedule, $0.summary].filter { !$0.isEmpty }.joined(separator: " · ") }, { [$0.name, $0.schedule, $0.statusDisplayText, $0.summary, $0.category] })
        if w.automations.isEmpty && ["自动", "定时", "cron", "automation"].contains(where: q.contains) { hits.append(.init(id: "entry-automations", layer: .runtime, category: "入口", title: "自动化流程", subtitle: "查看定时任务名称、周期与启停状态", target: .automations)) }
        scan(w.skills, "sk", .capability, "AI 技能", .skills, \.id, \.name, \.description, { [$0.name, $0.description] })
        scan(w.mcpTools, "mcp", .capability, "MCP 工具", .mcp, \.id, { $0.displayName.isEmpty ? $0.name : $0.displayName }, \.purpose, { [$0.name, $0.displayName, $0.purpose] })
        scan(w.brainNotes, "bn", .knowledge, "脑笔记", .brainGlossary, \.id, \.title, \.summary, { [$0.title, $0.summary, $0.section] })
        scan(w.glossary, "gl", .knowledge, "叫法表", .brainGlossary, \.id, \.name, \.means, { [$0.name, $0.means, $0.aliases.joined(separator: " ")] })
        scan(w.projects, "prj", .knowledge, "项目", .projects, \.id, \.name, \.goal, { [$0.name, $0.goal] })
        scan(w.phrases, "ph", .knowledge, "常用话术", .phrases, \.id, \.trigger, \.instruction, { [$0.trigger, $0.instruction] })
        scan(w.gotchas, "gt", .knowledge, "踩坑经验", .gotchas, \.id, \.title, \.detail, { [$0.title, $0.detail] })
        scan(w.safetyRules, "sr", .boundary, "安全红线", .safety, \.id, \.title, \.summary, { [$0.title, $0.summary] })
        scan(w.agentRules, "ar", .boundary, "Bot 规范", .rules, \.id, \.title, \.summary, { [$0.title, $0.summary] })
        scan(w.devices, "dv", .boundary, "设备台账", .devices, \.id, \.name, { "\($0.role) · \($0.location)" }, { [$0.name, $0.role, $0.location] })
        scan(w.configFiles, "cf", .boundary, "核心配置", .configFiles, \.id, \.title, { $0.path.isEmpty ? $0.summary : $0.path }, { [$0.title, $0.path, $0.summary] })
        if caps.supportsVault {
            scan(w.vaultAliases, "va", .boundary, "密钥别名", .vaultwarden, \.id, \.alias, { [$0.category, $0.summary].filter { !$0.isEmpty }.joined(separator: " · ") }, { [$0.alias, $0.category, $0.summary] })
            if ["vw", "vault", "密钥", "密码", "保险箱"].contains(where: q.contains) { hits.append(.init(id: "entry-vaultwarden", layer: .boundary, category: "入口", title: caps.vaultLabel, subtitle: w.vaultAliases.isEmpty ? "Face ID 保护" : "已收录 \(w.vaultAliases.count) 个别名 · Face ID 保护", target: .vaultwarden)) }
        }
        return Array(hits.prefix(30))
    }

    var body: some View {
        let m = WorkbenchMetrics(store: store, maus: maus, emptyModelHint: "点击调节默认模型")
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                frameworkHeaderControlCard(m)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                    TextField("搜索\(caps.frameworkTitle)：模型、助手、自动化、技能、规则…", text: $searchQuery).font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !searchQuery.isEmpty { Button { searchQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }.buttonStyle(.plain) }
                }.padding(.horizontal, 12).padding(.vertical, 9).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 0.8))

                if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { searchResultsSection }
                else {
                    ForEach(selectedLayerFilter.map { [$0] } ?? WorkbenchLayer.allCases) { layerSection($0, metrics: m) }
                    if !m.visibleCustomSections.isEmpty && selectedLayerFilter == nil { customSectionsCard(m.visibleCustomSections) }
                    bottomActionStrip
                }
            }.padding(16).lunaReadableWidth(960)
        }
        .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationTitle(caps.frameworkTitle).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        isSyncingSnapshot = true
                        async let s: Void = store.requestWorkbenchSnapshotSync(); async let b: Void = maus.refreshBots()
                        async let i: Void = maus.refreshInstances(); async let u: Void = LunaTokenUsageStore.shared.refresh(force: true)
                        _ = await (s, b, i, u); isSyncingSnapshot = false
                    }
                } label: { if isSyncingSnapshot { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.triangle.2.circlepath") } }
                    .disabled(isSyncingSnapshot).accessibilityLabel("刷新 Luna 总框架配置")
            }
        }
        .refreshable { async let wb: Bool = store.fetchWorkbenchSnapshotFromServer(force: true); async let u: Void = LunaTokenUsageStore.shared.refresh(force: true); _ = await (wb, u) }
        .sheet(isPresented: $showSyncSheet) { syncSheet(m) }
        .sheet(isPresented: $showQuickAddGlossary) { LunaWBQuickGlossaryAddSheet() }
        .sheet(isPresented: $showGlobalAdviceSheet) {
            LunaWBAskAdviceSheet(moduleKey: "global", moduleTitle: "Luna 总框架", itemKey: "all", itemTitle: "全部 Luna 总框架配置", sourcePath: store.workbench.sourceVault,
                                 currentContent: "运行层 \(m.runtimeCount) · 能力层 \(m.capabilityCount) · 知识层 \(m.knowledgeCount) · 边界层 \(m.boundaryCount)", generateNewVaultTemplate: globalAdviceGenerateTemplate)
        }
        .sheet(isPresented: $showAllAdvicesSheet) { LunaWBAdviceCenterSheet(moduleKey: nil, title: "全部 AI 优化建议") }
        .sheet(isPresented: $showAddCustomSectionSheet) {
            LunaWBFormScaffold(title: "新增自定义板块", canSave: !newSecTitle.trimmingCharacters(in: .whitespaces).isEmpty, onSave: {
                store.workbench.customSections.append(.init(id: "sec-\(UUID().uuidString.prefix(8))", title: newSecTitle.trimmingCharacters(in: .whitespaces), subtitle: newSecSubtitle.trimmingCharacters(in: .whitespaces), icon: newSecIcon, items: []))
                store.saveWorkbench(); newSecTitle = ""; newSecSubtitle = ""
            }) { TextField("板块名称（如：家庭事务）", text: $newSecTitle); TextField("一句话说明", text: $newSecSubtitle); TextField("SF Symbol 图标名", text: $newSecIcon) }
        }
    }

    private func frameworkHeaderControlCard(_ m: WorkbenchMetrics) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("共 \(m.totalCoreLedgerCount) 项 · 快照 \(store.workbenchLastSyncedDisplay)").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1); Spacer(minLength: 4)
                if selectedLayerFilter != nil { Button("显示全部") { withAnimation(.easeInOut(duration: 0.18)) { selectedLayerFilter = nil } }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent) }
            }
            HStack(spacing: 8) {
                ForEach(WorkbenchLayer.allCases) { layer in
                    Button { withAnimation(.easeInOut(duration: 0.18)) { selectedLayerFilter = (selectedLayerFilter == layer) ? nil : layer } } label: {
                        LayerStatTile(layer: layer, count: m.count(for: layer), selected: selectedLayerFilter == layer)
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                NavigationLink { LunaSystemModelTiersView() } label: {
                    Label("主力模型：\(m.defaultModelSummary)", systemImage: "slider.horizontal.3").font(.caption2.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(.cyan).padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(Color.cyan.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }.buttonStyle(.plain)
                Button { showQuickAddGlossary = true } label: {
                    Label("加词条", systemImage: "plus.bubble").font(.caption2.weight(.semibold)).foregroundStyle(.orange).padding(.horizontal, 9).padding(.vertical, 6).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }.buttonStyle(.plain)
                Button { showSyncSheet = true } label: {
                    Image(systemName: "ellipsis").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText).frame(width: 28, height: 26).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }.buttonStyle(.plain).accessibilityLabel("快照选项")
            }
        }.wbSectionCard()
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("搜索结果（\(searchHits.count)）").font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText); Spacer(); Button("清除") { searchQuery = "" }.font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent) }
            if searchHits.isEmpty {
                Text("未找到与「\(searchQuery)」匹配的 Luna 总框架配置项。").font(.caption).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(searchHits) { hit in
                        let tint = hit.layer.meta.tint
                        NavigationLink { destinationView(for: hit.target) } label: {
                            HStack(spacing: 10) {
                                Text(hit.layer.rawValue).font(.caption2.weight(.bold)).foregroundStyle(tint).padding(.horizontal, 7).padding(.vertical, 3).background(tint.opacity(0.12), in: Capsule())
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) { Text(hit.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1); Text("· \(hit.category)").font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                                    if !hit.subtitle.isEmpty { Text(hit.subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                                }
                                Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                            }.padding(11).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private func destinationView(for target: WorkbenchSearchHit.Target) -> some View {
        switch target {
        case .models: LunaWBModelsAndProvidersView(); case .teamBots: LunaWBTeamBotsMatrixView(); case .automations: LunaWBAutomationsView()
        case .skills: LunaWBSkillsView(); case .mcp: LunaWBMCPToolsView(); case .brainGlossary: LunaWBBrainAndGlossaryView()
        case .projects: LunaWBProjectsView(); case .phrases: LunaWBPhrasesView(); case .gotchas: LunaWBGotchasView()
        case .safety: LunaWBSafetyAndBotsView(); case .rules: LunaWBAgentRulesView(); case .devices: LunaWBDevicesView()
        case .vaultwarden: LunaVaultwardenDetailView(); case .configFiles: LunaWBConfigFilesView()
        }
    }

    private func layerSection(_ layer: WorkbenchLayer, metrics m: WorkbenchMetrics) -> some View {
        let w = store.workbench, meta = layer.meta
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: meta.icon).font(.caption.weight(.bold)).foregroundStyle(meta.tint).frame(width: 24, height: 24).background(meta.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) { Text(layer.rawValue).font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText); Text(meta.tag).font(.system(.caption2, design: .monospaced).weight(.bold)).foregroundStyle(meta.tint) }
                    Text(meta.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                }
                Spacer(); Text("\(m.count(for: layer)) 项").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(meta.tint)
            }
            LazyVGrid(columns: gridColumns, spacing: 10) {
                switch layer {
                case .runtime:
                    navCard("cpu", .cyan, "模型与供应", "\(w.providerChannels.count) 通道", "调主力梯队与模型来源", "可调策略") { LunaWBModelsAndProvidersView() }
                    navCard("person.3.sequence.fill", .blue, "助手团队矩阵", "\(max(maus.bots.count, w.bots.count)) 位", "统一管理助手模型与职责", "实时切换") { LunaWBTeamBotsMatrixView() }
                    navCard("clock.arrow.2.circlepath", .indigo, "自动化流程", w.automations.isEmpty ? "0 项" : "\(w.automations.filter(\.isRunning).count)/\(w.automations.count) 运行", "定时任务、周期与启停状态", "可查状态") { LunaWBAutomationsView() }
                case .capability:
                    navCard("wand.and.stars", .purple, "AI 技能库", "\(w.skills.filter(\.enabled).count)/\(w.skills.count) 启用", "行内启停开关与全部技能", "可开关") { LunaWBSkillsView() }
                    if caps.supportsMCPHub || !w.mcpTools.isEmpty {
                        navCard("puzzlepiece.extension", .teal, "外部工具连接", "\(w.mcpTools.count) 个", "外部工具与连接器分组维护", "可编辑") { LunaWBMCPToolsView() }
                    }
                case .knowledge:
                    navCard("brain.head.profile", .orange, "知识笔记与\(caps.glossaryLabel)", "\(w.brainNotes.count) 笔记 · \(w.glossary.count) 词", "核心笔记与自定义术语词典", "可增改") { LunaWBBrainAndGlossaryView() }
                    navCard("folder.badge.gearshape", LunaColors.accent, "项目配置", "\(w.projects.count) 项", "目标、仓库路径与负责人", "可编辑") { LunaWBProjectsView() }
                    navCard("text.bubble", LunaColors.warning, "常用话术", "\(w.phrases.count) 条", "口令触发与默认执行动作", "可编辑") { LunaWBPhrasesView() }
                    navCard("exclamationmark.triangle", .red, "经验备忘", "\(w.gotchas.count) 条", "高频故障与防复发备忘", "可增改") { LunaWBGotchasView() }
                case .boundary:
                    if caps.supportsVault {
                        let vwMetric = !w.vaultAliases.isEmpty ? "\(w.vaultAliases.count) 别名" : (LunaVaultwardenStore.shared.vwItems.isEmpty ? "Face ID 保护" : "\(LunaVaultwardenStore.shared.vwItems.count) 项")
                        navCard("key.viewfinder", .orange, caps.vaultLabel, vwMetric, "密钥库读写、别名台账与授权", "Face ID") { LunaVaultwardenDetailView() }
                    }
                    navCard("shield.lefthalf.filled", .mint, "安全红线与审批", "\(w.safetyRules.count) 条", "权限边界与红线规则维护", "可调节") { LunaWBSafetyAndBotsView() }
                    navCard("doc.text.magnifyingglass", .indigo, "助手规范", "\(w.agentRules.filter(\.enabled).count)/\(w.agentRules.count) 生效", "常驻原则与行内启停", "可开关") { LunaWBAgentRulesView() }
                    navCard("desktopcomputer", .blue, "设备与节点", "\(w.devices.count) 台", "主机与服务器定位台账", "可编辑") { LunaWBDevicesView() }
                    navCard("doc.badge.gearshape", LunaColors.accent, "核心配置文件", "\(w.configFiles.count) 份", "系统配置文件归拢清单", "可查核") { LunaWBConfigFilesView() }
                }
            }
        }.wbSectionCard()
    }

    private func customSectionsCard(_ sections: [LunaWBCustomSection]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义板块（\(sections.count)）").font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
            LazyVGrid(columns: gridColumns, spacing: 10) {
                ForEach(sections) { sec in navCard(sec.icon.isEmpty ? "tray.full" : sec.icon, .pink, sec.title, "\(sec.items.count) 条", sec.subtitle.isEmpty ? "自定义配置板块" : sec.subtitle, "可编辑") { LunaWBCustomSectionView(sectionId: sec.id) } }
            }
        }.wbSectionCard()
    }

    private var bottomActionStrip: some View {
        HStack(spacing: 8) {
            Button { globalAdviceGenerateTemplate = false; showGlobalAdviceSheet = true } label: {
                Label("AI 全局诊断", systemImage: "sparkles").font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 10).background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).foregroundStyle(LunaColors.accent)
            }.buttonStyle(.plain)
            Button { showAddCustomSectionSheet = true } label: {
                Label("新增板块", systemImage: "plus").font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 10).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).foregroundStyle(LunaColors.primaryText)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 0.8))
            }.buttonStyle(.plain)
            if store.totalPendingWorkbenchAdvices > 0 {
                Button { showAllAdvicesSheet = true } label: { Text("待审 \(store.totalPendingWorkbenchAdvices)").font(.caption.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 10).background(LunaColors.warning, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).foregroundStyle(.white) }.buttonStyle(.plain)
            }
        }
    }

    private func navCard<Dest: View>(_ icon: String, _ tint: Color, _ title: String, _ count: String, _ subtitle: String, _ actionHint: String, @ViewBuilder dest: () -> Dest) -> some View {
        NavigationLink(destination: dest) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(tint).frame(width: 26, height: 26).background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Spacer(minLength: 2); Text(actionHint).font(.caption2.weight(.semibold)).foregroundStyle(tint).padding(.horizontal, 5).padding(.vertical, 2).background(tint.opacity(0.10), in: Capsule())
                }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                Text(count).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(tint).lineLimit(1)
                Text(subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(.plain)
    }

    private func syncSheet(_ m: WorkbenchMetrics) -> some View {
        NavigationStack {
            List {
                Section("工作台快照状态") {
                    LabeledContent("来源", value: store.workbench.sourceVault.isEmpty ? "已连接的电脑端服务" : store.workbench.sourceVault)
                    LabeledContent("上次同步", value: store.workbenchLastSyncedDisplay)
                    LabeledContent("运行层 / 能力层", value: "\(m.runtimeCount) / \(m.capabilityCount) 项")
                    LabeledContent("知识层 / 边界层", value: "\(m.knowledgeCount) / \(m.boundaryCount) 项")
                }
                Section {
                    Button("立即从电脑端拉取最新快照") { Task { isSyncingSnapshot = true; _ = await store.fetchWorkbenchSnapshotFromServer(force: true); isSyncingSnapshot = false }; showSyncSheet = false }
                    Button("让主助手刷新并生成新快照") { Task { await store.requestWorkbenchSnapshotSync() }; showSyncSheet = false }
                }
            }.navigationTitle("工作台配置快照").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showSyncSheet = false } } }
        }
    }
}
