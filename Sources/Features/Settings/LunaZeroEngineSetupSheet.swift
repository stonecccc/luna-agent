import LunaCore
import SwiftUI

// MARK: - 新装零引擎 1 屏极简引导（「选一个 AI 大脑」，仅 engines == 0 时弹出，老用户零打扰）

public struct LunaZeroEngineSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    public var onCompleted: () -> Void
    public var onSkip: () -> Void

    @State private var showAddKeySheet = false
    @State private var showAccountsSheet = false

    public init(onCompleted: @escaping () -> Void, onSkip: @escaping () -> Void) {
        self.onCompleted = onCompleted
        self.onSkip = onSkip
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer(minLength: 8)

                LunaBrandMark(size: 56, showGlow: true)

                VStack(spacing: 8) {
                    Text("选一个 AI 大脑")
                        .font(.title2.bold())
                        .foregroundStyle(LunaColors.primaryText)
                    Text("连上任意一个连接密钥或 AI 账号，就能立刻开始聊天。")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                VStack(spacing: 12) {
                    Button {
                        LunaHaptics.selection()
                        showAddKeySheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "key.horizontal.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("填一个连接密钥（推荐）").font(.subheadline.weight(.semibold))
                                Text("支持 LLMRelay 中转、DeepSeek、OpenAI、Anthropic 等").font(.caption2).opacity(0.85)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        LunaHaptics.selection()
                        showAccountsSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("登录我的 AI 账号").font(.subheadline.weight(.semibold))
                                Text("直接登录 Claude、ChatGPT 或 Google Gemini").font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.horizontal, 4)

                Button("稍后再说，先逛逛界面") {
                    onSkip()
                    dismiss()
                }
                .font(.footnote)
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.top, 4)

                Spacer(minLength: 12)
            }
            .padding(24)
            .navigationTitle("开始使用")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAddKeySheet) {
                LunaAddCustomAPISheet {
                    Task {
                        await maus.refreshInstances()
                        if let first = maus.instances.first(where: { $0.isAvailable }),
                           let model = maus.effectiveModelOptions(for: first.id)
                               .first ?? (first.defaultModel.isEmpty ? nil : first.defaultModel)
                        {
                            _ = await maus.updateDefaultModelSelection(instanceId: first.id, model: model)
                        }
                        onCompleted()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showAccountsSheet) {
                NavigationStack {
                    LunaModelSourcesView {
                        onCompleted()
                        dismiss()
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showAccountsSheet = false }
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 440)
        #endif
    }
}

// MARK: - 唯一统一的「我的助手团队」管理页与工作台入口卡片

public struct LunaTeamAssistantsEntryCard: View {
    private var maus = LunaMausBotStore.shared
    public init() {}
    public var body: some View {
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
                    Text("我的助手团队").font(.body.weight(.semibold)).foregroundStyle(LunaColors.primaryText); Spacer()
                    Text(maus.bots.isEmpty ? "管理助手" : "共 \(maus.bots.count) 位助手").font(.system(
                        .caption,
                        design: .monospaced
                    ).weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                }
                if maus.bots.isEmpty {
                    Text(maus.isConfigured ? "点这里查看、新建或调整你的 AI 助手" : "连上电脑后，你的助手团队会显示在这里").font(.caption)
                        .foregroundStyle(LunaColors.secondaryText).padding(
                            .vertical,
                            4
                        )
                } else {
                    VStack(spacing: 0) {
                        let preview = Array(maus.bots.prefix(3))
                        ForEach(Array(preview.enumerated()), id: \.element.id) { idx, bot in
                            HStack(spacing: 10) {
                                LunaMausBotAvatar(bot: bot, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(bot.name).font(.subheadline.weight(.medium))
                                            .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        if bot.chiefOfStaff == true {
                                            Text("主控").font(.caption2.weight(.bold)).foregroundStyle(LunaColors.accent)
                                                .padding(
                                                    .horizontal,
                                                    5
                                                ).padding(.vertical, 1).background(LunaColors.accentSoft, in: Capsule())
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
    @State private var query =
        ""; @State private var quickModelBot: LunaMausBot?; @State private var editingBot: LunaMausBot?
    @State private var showCreateBot = false; @State private var activeChatTarget: LunaMausBoardSessionItem?
    @State private var feedbackToast: String? = nil; @State private var toastDismissTask: Task<Void, Never>? = nil
    public init() {}

    private var filteredBots: [LunaMausBot] {
        let visible = maus.visibleBots
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty ? visible : visible
            .filter {
                $0.name.lowercased().contains(q) || $0.roleSummary.lowercased().contains(q) || $0.modelDisplayText
                    .lowercased().contains(q)
            }
    }

    public var body: some View {
        List {
            if let toast = feedbackToast, !toast.isEmpty {
                Section {
                    LunaStatusBanner(icon: "checkmark.circle.fill", text: toast, tint: LunaColors.success) {
                        feedbackToast = nil
                    }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }
            if !maus.isConfigured {
                Section {
                    LunaNoticeBanner(title: "还没连上电脑端", message: "请先在「设置」里扫码连接电脑，连接后即可查看和管理所有助手。", tone: .warning)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            } else if maus.visibleBots.isEmpty {
                Section {
                    if maus
                        .isLoadingBots
                    {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small); Text("正在加载助手团队…").font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("还没有创建助手").font(.subheadline.weight(.semibold))
                            Button { showCreateBot = true } label: { Label("新建第一位助手", systemImage: "plus.circle.fill") }
                                .buttonStyle(.borderedProminent)
                        }.padding(.vertical, 6)
                    }
                }
            } else if filteredBots.isEmpty {
                Section { Text("没有找到包含「\(query)」的助手").font(.footnote).foregroundStyle(.secondary) }
            } else {
                Section { ForEach(filteredBots, content: assistantRow) } header: { Text("全部助手（\(filteredBots.count)）") }
                    footer: { Text("点模型标签可秒切模型；点「编辑」可修改助手名称、职责与能力。") }
            }
        }
        .lunaReadableWidth(820).navigationTitle("我的助手团队").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索助手名称、职责或模型")
        .toolbar {
            if maus
                .isConfigured
            {
                ToolbarItem(placement: .topBarTrailing) { Button { showCreateBot = true } label: { Label(
                    "新建助手",
                    systemImage: "plus"
                ) } }
            }
        }
        .refreshable { await maus.refreshBots(); await maus.refreshInstances() }
        .task {
            if maus
                .isConfigured
            {
                if maus.bots.isEmpty { await maus.refreshBots() }; if maus.instances
                    .isEmpty { await maus.refreshInstances() }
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
        .onDisappear { toastDismissTask?.cancel() }
    }

    private func assistantRow(_ bot: LunaMausBot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                LunaMausBotAvatar(bot: bot, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(bot.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        if bot.chiefOfStaff == true {
                            Text("主控").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(
                                    LunaColors.accent.opacity(0.14),
                                    in: Capsule()
                                ).foregroundStyle(LunaColors.accent)
                        }
                        if bot.isWorking { LunaStatusBadge(text: "工作中", tone: .accent) }
                    }
                    Text(bot.roleSummary).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                }
                Spacer(minLength: 4)
            }
            assistantRowActions(bot)
        }.padding(.vertical, 4)
    }

    private func assistantRowActions(_ bot: LunaMausBot) -> some View {
        let instId = bot.modelSelection?.instanceId ?? ""
        let matched = maus.instances.first(where: { $0.id == instId })
        let effortRaw = bot.modelSelection?.thinkingLevelText ?? ""
        let effortLabel = effortRaw.isEmpty ? "" : " · \(LunaThinkingLevelFormatter.displayLabel(for: effortRaw))"
        return HStack(spacing: 8) {
            Button { LunaHaptics.selection(); quickModelBot = bot } label: {
                HStack(spacing: 5) {
                    LunaModelSourceTypeBadge(
                        sourceType: matched?.sourceType ?? LunaModelSourceType
                            .infer(provider: instId)
                    )
                    Text("\(bot.modelDisplayText)\(effortLabel)").font(.caption.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                }.padding(.horizontal, 8).padding(.vertical, 5).background(
                    LunaColors.secondaryBackground,
                    in: Capsule()
                )
            }.buttonStyle(.plain)
            Spacer()
            Button("编辑") { editingBot = bot }.buttonStyle(.bordered).controlSize(.small)
            Button("对话") {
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
            }.buttonStyle(.borderedProminent).controlSize(.small)
        }
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel(); withAnimation(.easeInOut(duration: 0.2)) { feedbackToast = message }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(3.2)); guard !Task.isCancelled
            else { return }; withAnimation(.easeOut(duration: 0.2)) { feedbackToast = nil }
        }
    }
}

// MARK: - AI 模型与账号一站式管理页（登录账号 / 连接密钥 / 默认模型 / 新建助手 100% App 内闭环）

public struct LunaModelSourcesView: View {
    private var maus = LunaMausBotStore.shared
    private var tiersStore = LunaSystemModelTiersStore.shared
    @State private var showAddAPI = false
    @State private var showAddAccount = false
    @State private var showCreateBot = false
    public var onConfiguredAnyEngine: (() -> Void)?

    public init(onConfiguredAnyEngine: (() -> Void)? = nil) {
        self.onConfiguredAnyEngine = onConfiguredAnyEngine
    }

    public var body: some View {
        Form {
            LunaModelSourcesSections(
                showAddAPI: $showAddAPI,
                showAddAccount: $showAddAccount,
                showCreateBot: $showCreateBot,
                onConfiguredAnyEngine: onConfiguredAnyEngine
            )
        }
        .lunaReadableWidth(780)
        .navigationTitle("AI 模型与账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showAddAPI = true } label: { Label("添加连接密钥", systemImage: "key.horizontal.fill") }
                    Button { showAddAccount = true } label: { Label("新增 AI 账号", systemImage: "person.badge.plus") }
                    if maus.isConfigured {
                        Button { showCreateBot = true } label: { Label("新建助手", systemImage: "sparkles") }
                    }
                } label: {
                    Label("添加", systemImage: "plus")
                }
            }
        }
        .refreshable {
            await maus.refreshInstances()
            await maus.refreshServerConfig()
            await tiersStore.refreshIfNeeded(force: true)
        }
        .task {
            if maus.isConfigured {
                async let i: Void = maus.refreshInstances()
                async let c: Void = maus.refreshServerConfig()
                async let t: Void = tiersStore.refreshIfNeeded()
                _ = await (i, c, t)
            }
        }
        .sheet(isPresented: $showAddAPI) {
            LunaAddCustomAPISheet {
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $showAddAccount) {
            LunaAddAccountSheet {
                onConfiguredAnyEngine?()
            }
        }
        .sheet(isPresented: $showCreateBot) {
            LunaMausCreateBotSheet()
        }
    }
}
