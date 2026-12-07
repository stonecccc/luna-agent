import SwiftUI

// MARK: - 态势总览带（扁平不套娃：短主句 + 紧凑进度胶囊 + 分段能量条 + 折叠式原始需求）

struct CollabOverviewHeroBar: View {
    let plan: CollabFlowPlan
    @Binding var isOriginalRequestExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 首行：左侧短主句 + 右侧紧凑进度比胶囊（375pt 严格不挤爆）
            HStack(alignment: .center, spacing: 8) {
                Text(plan.summaryHeadline)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                Spacer(minLength: 6)

                Text(plan.summaryBadgeText)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(plan.summaryBadgeTone.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(plan.summaryBadgeTone.background, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(plan.summaryBadgeTone.border, lineWidth: 0.5)
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }

            // 分段能量进度条（6pt 高度，3pt 段间距）
            CollabSegmentedProgressBar(segments: plan.progressSegments)

            // 老板原始需求折叠行
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        isOriginalRequestExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        let waveHint = plan.hasMultipleWaves
                            ? " · \(plan.memberSnapshots.count) 位同事分 \(plan.waves.count) 步"
                            : " · 共 \(plan.memberSnapshots.count) 位同事"
                        Text("\(plan.orchestratorShortName)拆分派单\(waveHint)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        HStack(spacing: 3) {
                            Text("原始需求")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: isOriginalRequestExpanded ? "chevron.up" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOriginalRequestExpanded ? "收起原始需求" : "展开查看原始需求")

                if isOriginalRequestExpanded {
                    Text(plan.originalRequestText)
                        .font(.system(size: 13))
                        .foregroundStyle(LunaColors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            LunaColors.surfaceElevated.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(14)
        .lunaCardSurface(cornerRadius: 22)
    }
}

// MARK: - 分段能量进度条（支持减弱动态效果自动降级）

struct CollabSegmentedProgressBar: View {
    let segments: [LunaCollabMemberState]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseActive = false

    private var doneCount: Int { segments.filter { $0 == .done }.count }
    private var workingCount: Int { segments.filter { $0 == .working }.count }

    var body: some View {
        let displaySegments = segments.isEmpty ? [LunaCollabMemberState.idle] : segments
        HStack(spacing: 3) {
            ForEach(Array(displaySegments.enumerated()), id: \.offset) { _, state in
                Capsule(style: .continuous)
                    .fill(segmentColor(for: state))
                    .opacity(segmentOpacity(for: state))
                    .frame(height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("团队进度条")
        .accessibilityValue("共 \(displaySegments.count) 位同事，\(doneCount) 位已完成，\(workingCount) 位干活中")
        .onAppear {
            guard !reduceMotion, workingCount > 0 else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
        }
        .onChange(of: workingCount) { _, newCount in
            if reduceMotion || newCount == 0 {
                pulseActive = false
            } else {
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                    pulseActive = true
                }
            }
        }
    }

    private func segmentColor(for state: LunaCollabMemberState) -> Color {
        switch state {
        case .done: return LunaColors.success
        case .working: return LunaColors.accent
        case .blocked: return LunaColors.warning
        case .interrupted: return LunaColors.danger
        case .idle: return LunaColors.surfaceElevated
        }
    }

    private func segmentOpacity(for state: LunaCollabMemberState) -> Double {
        guard state == .working, !reduceMotion else { return 1.0 }
        return pulseActive ? 0.52 : 1.0
    }
}

// MARK: - 置顶行动区（优先级 1：合并中断恢复条；优先级 2：单卡分页待拍板区）

struct CollabPinnedActionArea: View {
    let interruptedCount: Int
    let isResumingInterrupted: Bool
    let pendingDecisions: [CollabPendingDecision]
    @Binding var currentDecisionIndex: Int
    let onResumeAllInterrupted: () -> Void

    private var clampedIndex: Int {
        guard !pendingDecisions.isEmpty else { return 0 }
        return min(max(currentDecisionIndex, 0), pendingDecisions.count - 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 优先级 1：无论几位中断，始终合并为 1 条紧凑恢复卡（按钮独占 ≥44pt 行）
            if interruptedCount > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(LunaColors.danger)
                        Text("有 \(interruptedCount) 位同事中途停了，前面进度已保留")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: onResumeAllInterrupted) {
                        HStack(spacing: 6) {
                            if isResumingInterrupted {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            Text(isResumingInterrupted ? "正在恢复继续…" : "一键全部继续")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(LunaColors.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                    .disabled(isResumingInterrupted)
                }
                .padding(14)
                .background(LunaColors.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(LunaColors.danger.opacity(0.35), lineWidth: 0.8)
                )
            }

            // 优先级 2：同时最多显示 1 张待拍板卡，≥2 项时提供顶部紧凑分页切换
            if !pendingDecisions.isEmpty {
                let current = pendingDecisions[clampedIndex]
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.bubble.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(LunaColors.warning)
                            if pendingDecisions.count > 1 {
                                Text("等你拍板 \(clampedIndex + 1)/\(pendingDecisions.count)")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(LunaColors.warning)
                            } else {
                                Text("等你拍板")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(LunaColors.warning)
                            }
                            if let shortName = current.member?.shortName, !shortName.isEmpty {
                                Text("· \(shortName)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                        }

                        Spacer(minLength: 6)

                        if pendingDecisions.count > 1 {
                            Button {
                                LunaHaptics.selection()
                                withAnimation(LunaMotion.snappy) {
                                    currentDecisionIndex = (clampedIndex + 1) % pendingDecisions.count
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("下一项")
                                        .font(.system(size: 12, weight: .semibold))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(LunaColors.warning)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 36)
                                .background(LunaColors.warning.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                            .accessibilityLabel("切换到下一项待拍板")
                        }
                    }
                    .padding(.horizontal, 4)

                    LunaWidgetCardView(
                        message: current.entry.message,
                        bot: current.bot,
                        threadId: current.threadId,
                        compact: false,
                        isHighlighted: true
                    )
                    .id(current.id)
                }
            }
        }
    }
}
