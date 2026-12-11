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
