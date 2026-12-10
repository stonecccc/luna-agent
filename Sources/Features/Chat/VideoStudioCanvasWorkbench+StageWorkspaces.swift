import LunaCore
import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension LunaVideoStudioCanvasView {
    // MARK: 4 大确认环节专属工作区（剧本分镜 / 首帧配乐 / 成片终片验收）

    func scriptAndStoryboardStageView(project: LunaVideoProjectSnapshot) -> some View {
        let allShots = project.segments.flatMap(\.shots)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                scriptSection(project: project)
                scriptStoryboardShotListCard(allShots: allShots)
            }
            .padding(16)
        }
        .refreshable { await refreshProjectAndMedia(force: true) }
    }

    private func scriptStoryboardShotListCard(allShots: [LunaVideoShotItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("分镜台词与镜号清单", systemImage: "list.number")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text("共 \(allShots.count) 镜")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
            }
            if allShots.isEmpty {
                Text("剧本确认后将自动拆解分镜与台词，也可以直接在下方补充故事方向。")
                    .font(.system(size: 13))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(allShots) { shot in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(shot.displayName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            if let dur = shot.durationSec, dur > 0 {
                                Text("\(Int(dur)) 秒")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                        }
                        if let line = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
                            Text(line)
                                .font(.system(size: 13))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LunaColors.secondaryBackground,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                }
            }
        }
        .padding(14)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    func keyframesAndMusicStageView(project: LunaVideoProjectSnapshot) -> some View {
        let bgmLabel = project.bgm?.label ?? project.segments.compactMap(\.bgmStyle).first ?? "尚未选定配乐风格"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LunaColors.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("配乐方案：\(bgmLabel)")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Text("点下方任意首帧可放大微调构图或附多张参考图重画")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                }
                Spacer()
                Button("换配乐") {
                    LunaHaptics.light()
                    composerText = "帮我调整这条片子的配乐风格："
                    isComposerFocused = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(LunaColors.secondaryBackground.opacity(0.75))

            nativeStoryboardScrollView(project: project)
        }
    }

    func clipsAndFinalCutStageView(project: LunaVideoProjectSnapshot) -> some View {
        let allShots = project.segments.flatMap(\.shots)
        let clips = allShots.filter { $0.effectiveClip != nil }
        let finals = project.segments.filter { $0.effectiveFinalVideo != nil }

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                finalCutQualityCard(clipsCount: clips.count, totalShots: allShots.count, hasFinals: !finals.isEmpty)
                finalCutPlaybackCards(project: project, finals: finals)
                finalCutShotReworkSection(project: project, allShots: allShots)
            }
            .padding(16)
        }
        .refreshable { await refreshProjectAndMedia(force: true) }
    }

    private func finalCutQualityCard(clipsCount: Int, totalShots: Int, hasFinals: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("终片质检与交付状态", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Text(hasFinals ? "终片已就绪" : "待合成终片")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hasFinals ? LunaColors.success : LunaColors.warning)
            }
            Text("• 锁脸 / 口型质检：已出分镜视频 \(clipsCount)/\(totalShots) 镜，发现不满意镜头可直接点「单镜返工」")
                .font(.system(size: 13))
                .foregroundStyle(LunaColors.secondaryText)
            Text("• iCloud 同步状态：成片定稿后将自动同步至你的 iCloud 云盘根目录，避免占满聊天存储")
                .font(.system(size: 13))
                .foregroundStyle(LunaColors.secondaryText)
        }
        .padding(14)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func finalCutPlaybackCards(project: LunaVideoProjectSnapshot, finals: [LunaVideoSegmentItem]) -> some View {
        if !finals.isEmpty {
            ForEach(finals) { seg in
                if let finalRef = seg.effectiveFinalVideo {
                    Button {
                        LunaHaptics.light()
                        activeVideoPlayTarget = VideoPlayTarget(
                            projectId: project.projectId,
                            mediaRef: finalRef,
                            title: seg.displayName
                        )
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("播放主成片 · \(seg.displayName)")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("点击全屏试看 · 确认无误点右上角「确认本环节」定稿")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            Spacer()
                        }
                        .padding(14)
                        .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func finalCutShotReworkSection(
        project: LunaVideoProjectSnapshot,
        allShots: [LunaVideoShotItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("分镜视频与单镜定向返工")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(LunaColors.primaryText)

            if allShots.isEmpty {
                Text("暂无分镜数据，请先完成前序环节。")
                    .font(.system(size: 13))
                    .foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(allShots) { shot in
                    finalCutShotReworkRow(project: project, shot: shot)
                }
            }
        }
        .padding(14)
        .background(LunaColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func finalCutShotReworkRow(project: LunaVideoProjectSnapshot, shot: LunaVideoShotItem) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(shot.displayName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Text(shot.effectiveClip != nil ? "视频已生成 · 可试看或定向返工" : "等待生成本镜视频")
                    .font(.system(size: 12))
                    .foregroundStyle(LunaColors.secondaryText)
            }
            Spacer()
            if let clipRef = shot.effectiveClip {
                Button("试看") {
                    LunaHaptics.light()
                    activeVideoPlayTarget = VideoPlayTarget(
                        projectId: project.projectId,
                        mediaRef: clipRef,
                        title: shot.displayName
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("单镜返工") {
                let action = LunaVideoActionPayload(
                    projectId: project.projectId,
                    action: .fixFrame,
                    shotId: shot.id,
                    preserveOthers: true
                )
                let ctx = LunaVideoClientContextBuilder.build(
                    preferences: creativeParams,
                    executionMode: executionMode,
                    action: action
                )
                dispatchStudioCommand(
                    actionLabel: "单镜返工「\(shot.displayName)」",
                    message: "请单独重做「\(shot.displayName)」这一镜视频，保持人物锁脸与前后镜连贯，其他镜头不变",
                    context: ctx
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isSending)
        }
        .padding(12)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func nativeStoryboardScrollView(project: LunaVideoProjectSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if project.effectiveStaleShotCount > 0 {
                    staleShotsSummaryBanner(project: project)
                }
                scriptSection(project: project)
                if !project.castOptions.isEmpty {
                    castingSection(project: project)
                }
                if !project.segments.isEmpty {
                    if project.segments.count > 1 {
                        storyboardSegmentPickerRow(segments: project.segments)
                    }
                    if let seg = currentSegment {
                        segmentStoryboardWall(project: project, segment: seg)
                    }
                } else if project.castOptions.isEmpty {
                    storyboardEmptyWaitingView(project: project)
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 32)
            .geometryGroup()
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.visible)
        .refreshable {
            await refreshProjectAndMedia(force: true)
        }
    }

    private func storyboardSegmentPickerRow(segments: [LunaVideoSegmentItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(segments) { seg in
                    let active = seg.id == currentSegment?.id
                    let segStaleCount = seg.shots.filter(\.isStale).count
                    Button {
                        LunaHaptics.selection()
                        selectedSegmentId = seg.id
                    } label: {
                        HStack(spacing: 5) {
                            Text(seg.displayName)
                                .font(.caption.weight(active ? .semibold : .medium))
                            if segStaleCount > 0 {
                                Circle()
                                    .fill(active ? Color.white : LunaColors.warning)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .foregroundStyle(active ? .white : LunaColors.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            active ? .clear :
                                (segStaleCount > 0 ? LunaColors.warning.opacity(0.6) : LunaColors.separator),
                            lineWidth: segStaleCount > 0 ? 0.9 : 0.6
                        ))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func storyboardEmptyWaitingView(project: LunaVideoProjectSnapshot) -> some View {
        VStack(spacing: 10) {
            Image(systemName: project.scripts.isEmpty ? "film.stack" : "sparkles.rectangle.stack")
                .font(.title)
                .foregroundStyle(LunaColors.accent)
            Text(project.scripts.isEmpty ? "正在准备文案与分镜" : "文案已就绪，等待进入定妆与分镜")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(
                project
                    .statusLine ??
                    (project.scripts.isEmpty ? "写好文案或画好首尾帧后，会自动铺开在这里供你单指把关。" : "确认上方文案满意后，定妆照和首尾帧会自动铺开在这里。")
            )
            .font(.caption)
            .foregroundStyle(LunaColors.secondaryText)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, project.scripts.isEmpty ? 36 : 24)
        .padding(.horizontal, 24)
    }

    func refreshProjectAndMedia(force: Bool = true) async {
        await projectStore.refresh(threadId: threadId, force: force)
        mediaRefreshNonce += 1
    }

    private func triggerSyncAffectedShots(project: LunaVideoProjectSnapshot, count: Int, ids: [String]) {
        guard canTriggerGateAction else { return }
        LunaHaptics.light()
        let action = LunaVideoActionPayload(
            projectId: project.projectId,
            action: .syncAffectedShots,
            preserveOthers: true,
            scope: "shot",
            staleShotIds: ids
        )
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: action
        )
        let idListText = ids.isEmpty ? "\(count) 个受影响镜头" : ids.joined(separator: "、")
        let message = "只重跑受文案改动影响的 \(count) 个镜头（\(idListText)），其他镜头保持不变"
        startHighCostCountdown(label: "只重跑这 \(count) 镜", message: message, context: ctx)
    }

    @ViewBuilder
    func staleShotsSummaryBanner(project: LunaVideoProjectSnapshot) -> some View {
        let count = project.effectiveStaleShotCount
        let ids = project.effectiveStaleShotIds
        let staleShots = project.segments.flatMap(\.shots).filter(\.isStale)
        let anyReframe = staleShots.contains(where: \.needsReframe)
        let anyRevoice = staleShots.contains(where: \.needsRevoice)
        let reasonHint: String = {
            if anyReframe, anyRevoice { return "需重绘受影响画面并重配音，不会重跑整部片子" }
            if anyReframe { return "需重绘受影响首尾帧，其余镜头保持不动" }
            return "需为受影响镜头重新配音，其余画面保持不动"
        }()

        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(LunaColors.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("有 \(count) 个镜头文案已更新")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.primaryText)
                Text(reasonHint)
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            Button {
                triggerSyncAffectedShots(project: project, count: count, ids: ids)
            } label: {
                Text("只重跑这 \(count) 镜")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(LunaColors.warning, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            .disabled(!canTriggerGateAction)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(LunaColors.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LunaColors.warning.opacity(0.45), lineWidth: 0.8)
        )
        .padding(.horizontal, 14)
    }
}
