import SwiftUI

// MARK: - 协作流转主视图（总管派单锚点 + 竖向波次轨道 + 5 态机器人态势卡 + 接力连接器）

struct CollabFlowTimelineSection: View {
    let plan: CollabFlowPlan
    let orchestratorBot: LunaMausBot?
    let selectedMemberId: String?
    let resolveBot: (LunaCollabMember) -> LunaMausBot?
    let onTapMember: (CollabMemberActivitySnapshot) -> Void
    let onOpenArtifact: (LunaCollabArtifactItem) -> Void
    let onJumpToDecision: (CollabPendingDecision) -> Void
    let onResumeSingleMember: (LunaCollabMember) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 总管拆单锚点（32pt 紧凑行）
            orchestratorDispatchAnchor

            // 各波次竖向流转
            ForEach(plan.waves) { wave in
                VStack(alignment: .leading, spacing: 10) {
                    if !plan.isSingleMember {
                        waveHeaderRow(wave)
                    }

                    // 左侧柔和竖轨道（2pt 宽 + 10pt 间距）+ 态势卡列
                    HStack(alignment: .top, spacing: plan.isSingleMember ? 0 : 10) {
                        if !plan.isSingleMember {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(LunaColors.separator.opacity(1.8))
                                .frame(width: 2)
                                .padding(.leading, 9)
                                .padding(.vertical, 4)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(wave.members) { snap in
                                CollabBotActivityCard(
                                    snapshot: snap,
                                    bot: resolveBot(snap.member),
                                    isSelected: selectedMemberId == snap.id,
                                    onTapCard: { onTapMember(snap) },
                                    onOpenArtifact: onOpenArtifact,
                                    onJumpToDecision: {
                                        if let dec = snap.pendingDecision {
                                            onJumpToDecision(dec)
                                        }
                                    },
                                    onResumeInterrupted: {
                                        onResumeSingleMember(snap.member)
                                    }
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // 接力交接连接器（仅当存在真实交接证据时渲染）
                    if !wave.outgoingHandoffs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(wave.outgoingHandoffs) { edge in
                                CollabHandoffConnector(
                                    edge: edge,
                                    onOpenArtifact: {
                                        if let art = edge.artifact {
                                            onOpenArtifact(art)
                                        }
                                    }
                                )
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private var orchestratorDispatchAnchor: some View {
        HStack(spacing: 8) {
            if let bot = orchestratorBot {
                LunaMausBotAvatar(bot: bot, size: 22)
            } else {
                Circle()
                    .fill(LunaColors.accentSoft)
                    .frame(width: 22, height: 22)
                    .overlay(
                        Text(String(plan.orchestratorShortName.prefix(1)))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(LunaColors.accent)
                    )
            }

            let count = max(plan.memberSnapshots.count, 1)
            Text("\(plan.orchestratorShortName)收到任务，分派给 \(count) 位同事")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            if let time = plan.dispatchTimeLabel {
                Text(time)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(LunaColors.tertiaryText)
            }
        }
        .frame(minHeight: 32)
    }

    private func waveHeaderRow(_ wave: CollabFlowWave) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(LunaColors.accent.opacity(0.65))
                .frame(width: 6, height: 6)
                .padding(.leading, 7)

            Text(wave.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            if let sub = wave.subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - 机器人态势动作卡（5 态精确定义 + 统一 22pt 圆角 + 独立 ≥44pt 子操作行）

struct CollabBotActivityCard: View {
    let snapshot: CollabMemberActivitySnapshot
    let bot: LunaMausBot?
    let isSelected: Bool
    let onTapCard: () -> Void
    let onOpenArtifact: (LunaCollabArtifactItem) -> Void
    let onJumpToDecision: () -> Void
    let onResumeInterrupted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseActive = false

    private var state: LunaCollabMemberState { snapshot.member.state }

    private var cardAccentTint: Color? {
        if isSelected { return LunaColors.accent }
        switch state {
        case .blocked: return LunaColors.warning
        case .interrupted: return LunaColors.danger
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 上半主体区域（整区点击打开半屏抽屉）
            Button {
                LunaHaptics.selection()
                onTapCard()
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    // 顶行：头像 + 机器人名 + 状态胶囊 + 极轻 chevron
                    HStack(alignment: .center, spacing: 8) {
                        memberAvatar

                        Text(snapshot.member.botName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        statePill

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }

                    // 分工标题（15pt Semibold）
                    Text(snapshot.cleanTaskTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    // 5 态差异化核心内容区
                    stateCoreContent

                    // 跨同事直联互审轻徽章
                    if let note = snapshot.consultNote, !note.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(LunaColors.accent)
                            Text(note)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(LunaColors.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 底部独立行动 / 产出行（高度 ≥ 44pt，与整卡点击严格隔离防误触）
            bottomActionRow
        }
        .padding(14)
        .lunaCardSurface(cornerRadius: 22, accentTint: cardAccentTint)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    state == .blocked
                        ? LunaColors.warning.opacity(0.40)
                        : (state == .interrupted ? LunaColors.danger.opacity(0.40) : Color.clear),
                    lineWidth: 1.0
                )
        )
        .onAppear {
            guard state == .working, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
        }
        .onChange(of: state) { _, newState in
            if newState == .working && !reduceMotion {
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                    pulseActive = true
                }
            } else {
                pulseActive = false
            }
        }
    }

    @ViewBuilder
    private var memberAvatar: some View {
        if let bot {
            LunaMausBotAvatar(bot: bot, size: 24)
        } else {
            Circle()
                .fill(state.color.opacity(0.15))
                .frame(width: 24, height: 24)
                .overlay(
                    Text(String(snapshot.member.shortName.prefix(1)))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(state.color)
                )
        }
    }

    private var statePill: some View {
        HStack(spacing: 4) {
            switch state {
            case .working:
                Circle()
                    .fill(LunaColors.accent)
                    .frame(width: 6, height: 6)
                    .scaleEffect(reduceMotion ? 1.0 : (pulseActive ? 1.12 : 0.88))
                Text(snapshot.elapsedLabel.map { "干活中 \($0)" } ?? "干活中")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.accent)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.success)
                Text("已完成")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.success)
            case .blocked:
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.warning)
                Text("待确认")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.warning)
            case .interrupted:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.danger)
                Text("停住了")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.danger)
            case .idle:
                Image(systemName: "clock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                Text(snapshot.waitingUpstreamShortName != nil ? "等交接" : "待开工")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LunaColors.secondaryText)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(pillBackground, in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    private var pillBackground: Color {
        switch state {
        case .working: return LunaColors.accentSoft
        case .done: return LunaColors.success.opacity(0.14)
        case .blocked: return LunaColors.warning.opacity(0.14)
        case .interrupted: return LunaColors.danger.opacity(0.14)
        case .idle: return LunaColors.surfaceElevated
        }
    }

    @ViewBuilder
    private var stateCoreContent: some View {
        switch state {
        case .working:
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    // 内缩 3pt × 22pt 蓝呼吸竖胶囊（绝不贴外缘裁剪）
                    Capsule(style: .continuous)
                        .fill(LunaColors.accent)
                        .opacity(reduceMotion ? 0.92 : (pulseActive ? 0.95 : 0.48))
                        .frame(width: 3, height: 22)
                        .padding(.top, 1)

                    Text(snapshot.liveActionText)
                        .font(.system(size: 14))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if let recentDone = snapshot.latestDoneStepText, !recentDone.isEmpty {
                    Text("刚完成：\(recentDone)")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                        .padding(.leading, 11)
                }
            }

        case .done:
            if let conclusion = snapshot.conclusionText, !conclusion.isEmpty {
                Text(conclusion)
                    .font(.system(size: 14))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

        case .idle:
            if let upstream = snapshot.waitingUpstreamShortName, !upstream.isEmpty {
                Text("等 \(upstream) 交接后开工")
                    .font(.system(size: 14))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            } else {
                Text("已领到任务，马上开始")
                    .font(.system(size: 14))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
            }

        case .blocked:
            Text(snapshot.pendingDecision?.summary ?? "有事项需要你确认后继续")
                .font(.system(size: 14))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

        case .interrupted:
            Text(snapshot.member.interruptionReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                 ? snapshot.member.interruptionReason!
                 : "刚才中断，前面进度已保存")
                .font(.system(size: 14))
                .foregroundStyle(LunaColors.secondaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var bottomActionRow: some View {
        switch state {
        case .blocked:
            if snapshot.pendingDecision != nil {
                Button {
                    LunaHaptics.light()
                    onJumpToDecision()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.tap.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("去拍板")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(LunaColors.warning, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
            }

        case .interrupted:
            Button {
                LunaHaptics.light()
                onResumeInterrupted()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text("继续干活")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background(LunaColors.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.98))

        case .done:
            if let artifact = snapshot.primaryDeliverable {
                let kind = CollabDeliverableKind.detect(from: artifact)
                Button {
                    LunaHaptics.selection()
                    onOpenArtifact(artifact)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbolName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LunaColors.accent)
                        Text(artifact.resolvedTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(LunaColors.surfaceElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
            }

        default:
            EmptyView()
        }
    }
}

// MARK: - 接力交接连接器（375pt 安全双行布局，带文档时整行 ≥44pt 可点）

struct CollabHandoffConnector: View {
    let edge: CollabHandoffEdge
    let onOpenArtifact: () -> Void

    private var hasArtifact: Bool { edge.artifact != nil }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(spacing: 2) {
                Rectangle()
                    .fill(LunaColors.accent.opacity(0.45))
                    .frame(width: 2, height: 14)
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(LunaColors.accent)
            }
            .padding(.leading, 6)

            Group {
                if hasArtifact {
                    Button {
                        LunaHaptics.selection()
                        onOpenArtifact()
                    } label: {
                        connectorBody
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                } else {
                    connectorBody
                }
            }
        }
    }

    private var connectorBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 第 1 行：谁交接给谁
            HStack(spacing: 5) {
                Text(edge.kind == .summary ? "\(edge.fromShortName)汇总" : edge.fromShortName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(LunaColors.accent)
                Text(edge.toShortName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }

            // 第 2 行：交接物（≥44pt 整体热区）
            HStack(spacing: 6) {
                Image(systemName: edge.artifact.map { CollabDeliverableKind.detect(from: $0).symbolName } ?? "doc.text.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LunaColors.accent)
                Text(edge.artifactTitle.map { "交接《\($0)》" } ?? (edge.summary ?? "交接上一阶段成果"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hasArtifact {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(LunaColors.surfaceElevated.opacity(0.68), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LunaColors.separator, lineWidth: 0.5)
        )
    }
}
