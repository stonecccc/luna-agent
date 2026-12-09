import SwiftUI

// MARK: - 视频工坊 4 大核心确认关模型（顶层总览 ↔ 随时自由进出任意环节）

public enum LunaVideoStudioStageKey: String, CaseIterable, Identifiable, Sendable {
    case scriptAndStoryboard
    case lookbookAndScenes
    case keyframesAndMusic
    case clipsAndFinalCut

    public var id: String { rawValue }

    public var stepBadge: String {
        switch self {
        case .scriptAndStoryboard: return "01"
        case .lookbookAndScenes: return "02"
        case .keyframesAndMusic: return "03"
        case .clipsAndFinalCut: return "04"
        }
    }

    public var title: String {
        switch self {
        case .scriptAndStoryboard: return "剧本与分镜"
        case .lookbookAndScenes: return "人物定妆与场景"
        case .keyframesAndMusic: return "首帧与配乐"
        case .clipsAndFinalCut: return "分镜成片与终片验收"
        }
    }

    public var shortTitle: String {
        switch self {
        case .scriptAndStoryboard: return "剧本分镜"
        case .lookbookAndScenes: return "定妆场景"
        case .keyframesAndMusic: return "首帧配乐"
        case .clipsAndFinalCut: return "成片验收"
        }
    }

    public var symbolName: String {
        switch self {
        case .scriptAndStoryboard: return "doc.text.fill"
        case .lookbookAndScenes: return "person.2.crop.square.stack.fill"
        case .keyframesAndMusic: return "photo.on.rectangle.angled"
        case .clipsAndFinalCut: return "film.stack.fill"
        }
    }

    public var checkpointTitle: String {
        switch self {
        case .scriptAndStoryboard: return "确认故事线、镜号、台词与节奏"
        case .lookbookAndScenes: return "确认主角/配角锁脸定妆照与动态场景空景"
        case .keyframesAndMusic: return "确认各镜首帧构图与配乐风格"
        case .clipsAndFinalCut: return "核对锁脸/口型质检、试看成片与 iCloud 同步定稿"
        }
    }

    public var confirmCommandText: String {
        switch self {
        case .scriptAndStoryboard: return "确认当前剧本与分镜安排，进入人物定妆与场景环节"
        case .lookbookAndScenes: return "确认当前人物定妆与场景参考，进入首帧与配乐环节"
        case .keyframesAndMusic: return "确认当前各镜首帧构图与配乐方案，开始生成分镜视频"
        case .clipsAndFinalCut: return "确认当前主成片验收通过并定稿，请同步成片至 iCloud"
        }
    }

    public var confirmActionLabel: String {
        switch self {
        case .scriptAndStoryboard: return "确认剧本与分镜"
        case .lookbookAndScenes: return "确认定妆与场景"
        case .keyframesAndMusic: return "确认首帧与配乐"
        case .clipsAndFinalCut: return "确认定稿并同步 iCloud"
        }
    }
}

public enum LunaVideoStageCardStatus: String, Sendable {
    case waitingApproval
    case running
    case done
    case pending

    public var label: String {
        switch self {
        case .waitingApproval: return "待确认"
        case .running: return "处理中"
        case .done: return "已通过"
        case .pending: return "未开始"
        }
    }

    public var color: Color {
        switch self {
        case .waitingApproval: return LunaColors.warning
        case .running: return LunaColors.accent
        case .done: return LunaColors.success
        case .pending: return LunaColors.secondaryText
        }
    }
}

public struct LunaVideoStageOverviewCard: Identifiable, Sendable {
    public let key: LunaVideoStudioStageKey
    public let status: LunaVideoStageCardStatus
    public let metricSummary: String
    public let actionHint: String
    public var id: String { key.rawValue }
}

public enum LunaVideoStageHubModel {
    public static func stageKey(forRawStageId rawId: String, title: String = "") -> LunaVideoStudioStageKey {
        let lower = (rawId + " " + title).lowercased()
        if lower.contains("script") || lower.contains("文案") || lower.contains("剧本") || lower.contains("故事") {
            return .scriptAndStoryboard
        }
        if lower.contains("cast") || lower.contains("lookbook") || lower.contains("定妆") || lower.contains("选角") || lower.contains("场景") {
            return .lookbookAndScenes
        }
        if lower.contains("frame") || lower.contains("keyframe") || lower.contains("首帧") || lower.contains("配乐") || lower.contains("bgm") {
            return .keyframesAndMusic
        }
        if lower.contains("clip") || lower.contains("final") || lower.contains("video") || lower.contains("成片") || lower.contains("拍片") || lower.contains("终片") || lower.contains("验收") {
            return .clipsAndFinalCut
        }
        return .scriptAndStoryboard
    }

    public static func buildCards(project: LunaVideoProjectSnapshot) -> [LunaVideoStageOverviewCard] {
        let allShots = project.segments.flatMap(\.shots)
        let dialogueCount = allShots.filter { ($0.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }.count
        let startFrameReady = allShots.filter { $0.effectiveStartFrame != nil }.count
        let clipReady = allShots.filter { $0.effectiveClip != nil }.count
        let finalReady = project.segments.filter { $0.effectiveFinalVideo != nil }.count
        let charCount = project.effectiveCharacterLookbookItems.count
        let sceneCount = project.effectiveSceneLookbookItems.count
        let bgmLabel = project.bgm?.label ?? project.segments.compactMap(\.bgmStyle).first

        let currentKey: LunaVideoStudioStageKey = stageKey(forRawStageId: project.currentStageId ?? "")

        func statusFor(_ key: LunaVideoStudioStageKey, hasData: Bool, isCompletedData: Bool) -> LunaVideoStageCardStatus {
            if let matched = project.stages.first(where: { stageKey(forRawStageId: $0.id, title: $0.title) == key }) {
                if matched.isWaitingApproval { return .waitingApproval }
                if matched.isRunning { return .running }
                if matched.isDone { return .done }
            }
            if currentKey == key {
                return project.isWaitingApproval ? .waitingApproval : .running
            }
            if isCompletedData { return .done }
            if hasData { return .waitingApproval }
            return .pending
        }

        let scriptStatus = statusFor(
            .scriptAndStoryboard,
            hasData: !project.scripts.isEmpty || dialogueCount > 0,
            isCompletedData: (!project.scripts.isEmpty || dialogueCount > 0) && currentKey != .scriptAndStoryboard
        )
        let lookbookStatus = statusFor(
            .lookbookAndScenes,
            hasData: charCount > 0 || sceneCount > 0,
            isCompletedData: project.castOptions.contains(where: \.selected) && currentKey != .scriptAndStoryboard && currentKey != .lookbookAndScenes
        )
        let keyframeStatus = statusFor(
            .keyframesAndMusic,
            hasData: startFrameReady > 0 || (bgmLabel?.isEmpty == false),
            isCompletedData: startFrameReady > 0 && startFrameReady == allShots.count && currentKey == .clipsAndFinalCut
        )
        let finalStatus = statusFor(
            .clipsAndFinalCut,
            hasData: clipReady > 0 || finalReady > 0,
            isCompletedData: finalReady > 0 && finalReady == max(1, project.segments.count) && !project.isWaitingApproval
        )

        return [
            LunaVideoStageOverviewCard(
                key: .scriptAndStoryboard,
                status: scriptStatus,
                metricSummary: project.scripts.isEmpty && dialogueCount == 0
                    ? "等待生成故事线与分镜台词"
                    : "文案 \(max(1, project.scripts.count)) 份 · \(allShots.count) 镜 · \(dialogueCount) 句台词",
                actionHint: scriptStatus == .waitingApproval ? "去确认剧本" : "进入查看与微调"
            ),
            LunaVideoStageOverviewCard(
                key: .lookbookAndScenes,
                status: lookbookStatus,
                metricSummary: (charCount == 0 && sceneCount == 0)
                    ? "等待生成主角/配角定妆照与动态场景"
                    : "人物定妆 \(charCount) 张 · 动态场景 \(sceneCount) 处",
                actionHint: lookbookStatus == .waitingApproval ? "去选定 / 重画" : "进入定妆与场景"
            ),
            LunaVideoStageOverviewCard(
                key: .keyframesAndMusic,
                status: keyframeStatus,
                metricSummary: "首帧就绪 \(startFrameReady)/\(allShots.count) 镜 · 配乐：\(bgmLabel ?? "待确认")",
                actionHint: keyframeStatus == .waitingApproval ? "去确认构图配乐" : "进入首帧与配乐"
            ),
            LunaVideoStageOverviewCard(
                key: .clipsAndFinalCut,
                status: finalStatus,
                metricSummary: finalReady > 0
                    ? "主成片就绪 \(finalReady)/\(project.segments.count) 段 · 分镜视频 \(clipReady) 镜"
                    : (clipReady > 0 ? "分镜视频已出 \(clipReady)/\(allShots.count) 镜，待合成终片" : "等待分镜拍片与终片质检"),
                actionHint: finalReady > 0 ? "试看与定稿" : "进入成片验收"
            )
        ]
    }
}

// MARK: - 顶层项目总览视图（一眼看清 4 大环节状态与待确认点，点任意卡片随时进入）

struct LunaVideoStudioOverviewHubView: View {
    let project: LunaVideoProjectSnapshot
    let isLargeScreen: Bool
    let onEnterStage: (LunaVideoStudioStageKey) -> Void
    let onOpenNodeCanvas: () -> Void
    let onRefresh: () async -> Void

    private var cards: [LunaVideoStageOverviewCard] {
        LunaVideoStageHubModel.buildCards(project: project)
    }

    private var doneCount: Int {
        cards.filter { $0.status == .done }.count
    }

    private var waitingCard: LunaVideoStageOverviewCard? {
        cards.first(where: { $0.status == .waitingApproval })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 顶部项目进展总览卡
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Label("项目总览", systemImage: "square.grid.2x2.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LunaColors.accent)
                        Spacer()
                        Text("已完成 \(doneCount)/4 个环节")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(doneCount == 4 ? LunaColors.success : LunaColors.secondaryText)
                    }

                    Text(project.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)

                    if let statusLine = project.statusLine, !statusLine.isEmpty {
                        Text(statusLine)
                            .font(.system(size: 13.5))
                            .foregroundStyle(LunaColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let waiting = waitingCard {
                        Button {
                            LunaHaptics.light()
                            onEnterStage(waiting.key)
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(LunaColors.warning)
                                    .frame(width: 8, height: 8)
                                Text("当前待你确认：\(waiting.key.title)")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                Text("立刻去确认 ›")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(LunaColors.warning)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(LunaColors.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6)
                )

                // 4 大核心确认关卡片（随时自由点进，不锁死顺序）
                let columns = isLargeScreen
                    ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                    : [GridItem(.flexible(), spacing: 12)]

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(cards) { card in
                        stageCardButton(card)
                    }
                }

                // 底部轻量扩展入口：查看全景流程图
                HStack {
                    Spacer()
                    Button {
                        LunaHaptics.selection()
                        onOpenNodeCanvas()
                    } label: {
                        Label("查看全景流程节点画布", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(LunaColors.secondaryBackground, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .refreshable {
            await onRefresh()
        }
    }

    private func stageCardButton(_ card: LunaVideoStageOverviewCard) -> some View {
        let isWaiting = card.status == .waitingApproval
        return Button {
            LunaHaptics.light()
            onEnterStage(card.key)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(card.key.stepBadge)
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(card.status.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(card.status.color.opacity(0.14), in: Capsule())

                    Image(systemName: card.key.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(card.status.color)

                    Text(card.key.title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(card.status.color)
                            .frame(width: 6.5, height: 6.5)
                        Text(card.status.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(card.status.color)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(card.status.color.opacity(0.12), in: Capsule())
                }

                Text(card.key.checkpointTitle)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(LunaColors.primaryText.opacity(0.9))
                    .lineLimit(2)

                Text(card.metricSummary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)

                HStack {
                    Spacer()
                    Text("\(card.actionHint) ›")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isWaiting ? LunaColors.warning : LunaColors.accent)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        isWaiting ? LunaColors.warning.opacity(0.75) : LunaColors.separator.opacity(0.65),
                        lineWidth: isWaiting ? 1.3 : 0.7
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.985))
    }
}

// MARK: - 子环节顶部导航条（醒目「返回总览」+ 4 环节自由直跳菜单 + 一键确认本环节）

struct LunaVideoStageSubHeaderBar: View {
    let activeStage: LunaVideoStudioStageKey
    let isSending: Bool
    let onReturnToOverview: () -> Void
    let onSwitchStage: (LunaVideoStudioStageKey) -> Void
    let onConfirmCurrentStage: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                LunaHaptics.selection()
                onReturnToOverview()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12.5, weight: .bold))
                    Text("返回总览")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回项目总览")

            Menu {
                ForEach(LunaVideoStudioStageKey.allCases) { stage in
                    Button {
                        LunaHaptics.selection()
                        onSwitchStage(stage)
                    } label: {
                        Label("\(stage.stepBadge) \(stage.title)", systemImage: stage == activeStage ? "checkmark" : stage.symbolName)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(activeStage.stepBadge) \(activeStage.title)")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .fixedSize()
            #endif

            Spacer(minLength: 4)

            Button {
                onConfirmCurrentStage()
            } label: {
                HStack(spacing: 5) {
                    if isSending {
                        ProgressView().controlSize(.mini).tint(.white)
                        Text("已派发")
                            .font(.system(size: 12.5, weight: .semibold))
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("确认本环节")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(isSending ? LunaColors.tertiaryText : LunaColors.success, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isSending)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LunaColors.surfaceSecondary.opacity(0.75))
    }
}
