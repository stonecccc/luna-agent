#if os(macOS)
import SwiftUI

// MARK: - macOS 原生「新建视频项目」大窗体（560×540 · 独立新线程隔离 · 零黑话）

struct MacCreateVideoProjectSheet: View {
    private var maus = LunaMausBotStore.shared
    private var videoProjectStore = LunaVideoProjectStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var onCreated: ((String) -> Void)? = nil

    enum AspectOption: String, CaseIterable, Identifiable {
        case portrait = "9:16"
        case landscape = "16:9"
        case square = "1:1"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .portrait: return "9:16 竖屏"
            case .landscape: return "16:9 横屏"
            case .square: return "1:1 方形"
            }
        }
    }

    enum ProductionStyle: String, CaseIterable, Identifiable {
        case confirmEachStep = "step"
        case fullyAuto = "auto"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .confirmEachStep: return "每步给我确认（推荐）"
            case .fullyAuto: return "全自动出片"
            }
        }
    }

    private static let inspirationChips: [(title: String, idea: String)] = [
        ("产品开箱竖版短视频", "拍一条 30 秒的产品开箱竖版短视频：开头 3 秒直击亮点，中间展示使用细节，结尾给出明确行动引导。"),
        ("品牌故事宣传片", "制作一条 45 秒有电影感的品牌故事宣传片：节奏克制、画面精致，突出信任感与品质细节。"),
        ("口播知识科普", "做一条 60 秒快节奏口播科普短视频：开头抛一个反常识问题，中间拆成 3 个清晰要点配画面提示，结尾一句金句总结。")
    ]

    @State private var ideaText: String = ""
    @State private var projectName: String = ""
    @State private var aspect: AspectOption = .portrait
    @State private var productionStyle: ProductionStyle = .confirmEachStep
    @State private var selectedVideoBotId: String? = nil
    @State private var isCreating: Bool = false
    @State private var errorMessage: String? = nil

    private var targetVideoBot: LunaMausBot? {
        if let selectedVideoBotId, let manual = maus.bots.first(where: { $0.id == selectedVideoBotId }) {
            return manual
        }
        return LunaStudioBotMatcher.bestBot(for: .video, from: maus.bots, primaryBot: maus.primaryBot)
    }

    private var canSubmit: Bool {
        !isCreating && !ideaText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && targetVideoBot != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(scheme == .dark ? 0.20 : 0.12))
                    Image(systemName: "film.stack")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text("新建视频项目")
                        .font(MacTypography.pageTitle)
                        .foregroundStyle(MacNativeColors.label)
                    Text("独立新线程创作，自动与手机端同步进度和成片")
                        .font(MacTypography.cardSubtitle)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }
                Spacer()
            }
            .padding(.horizontal, MacSpacing.windowPadding)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("你想拍什么片子？")
                            .font(MacTypography.sectionTitle)
                            .foregroundStyle(MacNativeColors.label)

                        TextEditor(text: $ideaText)
                            .font(MacTypography.body)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 112, maxHeight: 150)
                            .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(MacNativeColors.separator.opacity(0.65), lineWidth: 0.75)
                            )

                        HStack(spacing: 8) {
                            ForEach(Self.inspirationChips, id: \.title) { chip in
                                Button {
                                    ideaText = chip.idea
                                    if projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        projectName = chip.title
                                    }
                                } label: {
                                    Text(chip.title)
                                        .font(MacTypography.metadataMedium)
                                        .foregroundStyle(MacNativeColors.secondaryLabel)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(MacNativeColors.controlSurface, in: Capsule())
                                        .overlay(Capsule().strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .macNativeHover(cornerRadius: 12)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("项目名称（可选）")
                                .font(MacTypography.controlLabel)
                                .foregroundStyle(MacNativeColors.label)
                            TextField("留空将根据你的创意自动起名", text: $projectName)
                                .textFieldStyle(.roundedBorder)
                                .font(MacTypography.body)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("画面比例")
                                .font(MacTypography.controlLabel)
                                .foregroundStyle(MacNativeColors.label)
                            Picker("画面比例", selection: $aspect) {
                                ForEach(AspectOption.allCases) { opt in
                                    Text(opt.label).tag(opt)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("制作方式")
                                .font(MacTypography.controlLabel)
                                .foregroundStyle(MacNativeColors.label)
                            Picker("制作方式", selection: $productionStyle) {
                                ForEach(ProductionStyle.allCases) { style in
                                    Text(style.label).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }
                    .padding(MacSpacing.cardPadding)
                    .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                            .strokeBorder(MacNativeColors.separator.opacity(0.55), lineWidth: 0.5)
                    )
                }
                .padding(.horizontal, MacSpacing.windowPadding)
                .padding(.vertical, 18)
            }

            if let errorMessage, !errorMessage.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(MacNativeColors.systemRed)
                    Text(errorMessage)
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.label)
                    Spacer()
                    Button("重试") {
                        Task { await submitProject() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, MacSpacing.windowPadding)
                .padding(.vertical, 10)
                .background(MacNativeColors.systemRed.opacity(scheme == .dark ? 0.16 : 0.08))
            }

            Divider()

            HStack(spacing: 10) {
                if let bot = targetVideoBot {
                    Menu {
                        ForEach(maus.bots) { item in
                            Button {
                                selectedVideoBotId = item.id
                            } label: {
                                HStack {
                                    Text(item.name)
                                    if item.id == bot.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("执行助手：\(bot.name)")
                                .font(MacTypography.metadata)
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("切换负责制作视频的执行助手")
                } else {
                    Text("请先连接主控电脑后再新建视频项目")
                        .font(MacTypography.metadata)
                        .foregroundStyle(MacNativeColors.systemOrange)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)

                Button {
                    Task { await submitProject() }
                } label: {
                    HStack(spacing: 6) {
                        if isCreating { ProgressView().controlSize(.small) }
                        Text(isCreating ? "正在发起…" : "开始制作")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canSubmit)
                .keyboardShortcut(.return, modifiers: [.command])
            }
            .padding(.horizontal, MacSpacing.windowPadding)
            .frame(height: 60)
        }
        .background(MacNativeColors.windowBackground)
        .frame(width: 560, height: 550)
    }

    private func submitProject() async {
        guard let bot = targetVideoBot else {
            errorMessage = "当前还没连上主控电脑，请检查网络后再试。"
            return
        }
        let cleanIdea = ideaText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIdea.isEmpty else { return }

        isCreating = true
        errorMessage = nil
        let cleanTitle = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let threadTitle = cleanTitle.isEmpty ? String(cleanIdea.prefix(22)) : cleanTitle
        let modeLine = productionStyle == .confirmEachStep
            ? "每一步先给我看结果确认后再继续下一步"
            : "全自动推进直到合成成片"
        let prompt = """
        【新建视频项目】
        项目名称：\(threadTitle)
        画面比例：\(aspect.label)
        制作方式：\(modeLine)

        创作需求：
        \(cleanIdea)
        """

        if let newThreadId = await maus.createTaskAndSend(botId: bot.id, title: threadTitle, text: prompt) {
            await videoProjectStore.refresh(threadId: newThreadId, force: true)
            isCreating = false
            LunaHaptics.success()
            onCreated?("已创建新视频项目「\(threadTitle)」，助手正在起草脚本…")
            dismiss()
        } else {
            isCreating = false
            errorMessage = "没能发起新视频项目，请检查主控电脑连接后重试。"
        }
    }
}
#endif
