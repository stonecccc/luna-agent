import LunaCore
import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension LunaVideoStudioCanvasView {
    func selectCastOption(
        project: LunaVideoProjectSnapshot,
        castId: String,
        label: String,
        assetPath: String?,
        role: LunaVideoLookbookRole = .unspecified
    ) {
        guard selectingCastId == nil else { return }
        LunaHaptics.selection()
        selectingCastId = castId
        let previousSnapshot = projectStore.applyOptimisticCastSelection(projectId: project.projectId, castId: castId)
        let roleRaw: String? = (role == .unspecified) ? nil : role.rawValue
        let action = LunaVideoActionPayload(
            projectId: project.projectId,
            action: .selectCast,
            assetPath: assetPath,
            castOptionId: castId,
            lookbookKind: "character",
            characterRole: roleRaw
        )
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: action
        )
        Task { @MainActor in
            defer { selectingCastId = nil }
            let roleText = role == .supporting ? "配角" : (role == .lead ? "主角" : "人物")
            let ok = await onSendCommand("确认\(roleText)定妆「\(label)」，保持该造型一致", [], ctx)
            if ok {
                LunaHaptics.success()
                showToast("已确认造型「\(label)」")
                await projectStore.refresh(threadId: threadId, force: true)
            } else {
                if let previousSnapshot {
                    projectStore.restoreProjectSnapshot(previousSnapshot)
                }
                showToast("切换造型没发出去，请再点一次重试")
            }
        }
    }

    func selectSceneOption(
        project: LunaVideoProjectSnapshot,
        scene: LunaVideoSceneLookbookItem
    ) {
        guard selectingSceneId == nil else { return }
        LunaHaptics.selection()
        selectingSceneId = scene.id
        let previousSnapshot = projectStore.applyOptimisticSceneSelection(
            projectId: project.projectId,
            sceneId: scene.id
        )
        let action = LunaVideoActionPayload(
            projectId: project.projectId,
            action: .selectScene,
            assetPath: scene.effectiveMediaRef,
            sceneId: scene.id,
            lookbookKind: "scene"
        )
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: action
        )
        Task { @MainActor in
            defer { selectingSceneId = nil }
            let ok = await onSendCommand("确认场景参考「\(scene.label)」，按这套多角度动态光影保持背景连贯", [], ctx)
            if ok {
                LunaHaptics.success()
                showToast("已确认场景「\(scene.label)」")
                await projectStore.refresh(threadId: threadId, force: true)
            } else {
                if let previousSnapshot {
                    projectStore.restoreProjectSnapshot(previousSnapshot)
                }
                showToast("确认场景没发出去，请再点一次重试")
            }
        }
    }

    func redrawLookbookItem(
        project: LunaVideoProjectSnapshot,
        item: LunaVideoLookbookInspectItem,
        note: String,
        referenceImages: [LunaPendingChatImage]
    ) {
        let clean = LunaVideoStudioComposerPolicy.trimmedDraft(note)
        guard !clean.isEmpty || !referenceImages.isEmpty else { return }
        switch item {
        case let .character(cast):
            let roleRaw: String? = (cast.effectiveRole == .unspecified) ? nil : cast.effectiveRole.rawValue
            let action = LunaVideoActionPayload(
                projectId: project.projectId,
                action: .redrawCast,
                assetPath: cast.effectiveMediaRef,
                castOptionId: cast.id,
                lookbookKind: "character",
                characterRole: roleRaw,
                preserveOthers: true
            )
            let ctx = LunaVideoClientContextBuilder.build(
                preferences: creativeParams,
                executionMode: executionMode,
                action: action
            )
            let roleText = cast.effectiveRole == .supporting ? "配角" : (cast.effectiveRole == .lead ? "主角" : "人物")
            let msg = "只重画\(roleText)定妆「\(cast.label)」：\(clean)，其他人物与场景保持不变"
            dispatchStudioCommand(
                actionLabel: "重画定妆照「\(cast.label)」",
                message: msg,
                images: referenceImages,
                context: ctx
            )
        case let .scene(scene, _):
            let action = LunaVideoActionPayload(
                projectId: project.projectId,
                action: .redrawScene,
                assetPath: scene.effectiveMediaRef,
                sceneId: scene.id,
                lookbookKind: "scene",
                preserveOthers: true
            )
            let ctx = LunaVideoClientContextBuilder.build(
                preferences: creativeParams,
                executionMode: executionMode,
                action: action
            )
            let msg = "只重画场景「\(scene.label)」的多角度动态背景参考：\(clean)，不要做成固定底图，其他定妆保持不变"
            dispatchStudioCommand(
                actionLabel: "重画场景「\(scene.label)」",
                message: msg,
                images: referenceImages,
                context: ctx
            )
        }
    }

    func segmentStoryboardWall(project: LunaVideoProjectSnapshot, segment: LunaVideoSegmentItem) -> some View {
        let segmentStaleCount = segment.shots.filter(\.isStale).count
        return VStack(alignment: .leading, spacing: 14) {
            if let finalRef = segment.effectiveFinalVideo {
                segmentFinalVideoBanner(
                    project: project,
                    segment: segment,
                    finalRef: finalRef,
                    segmentStaleCount: segmentStaleCount
                )
            }
            if segment.effectiveFinalVideo != nil || segment.bgmStyle != nil || project.bgm != nil {
                segmentBgmPickerSection(project: project, segment: segment)
            }
            ForEach(segment.shots) { shot in
                storyboardShotCard(project: project, segment: segment, shot: shot)
            }
        }
    }

    private func segmentFinalVideoBanner(
        project: LunaVideoProjectSnapshot,
        segment: LunaVideoSegmentItem,
        finalRef: String,
        segmentStaleCount: Int
    ) -> some View {
        Button {
            LunaHaptics.light()
            activeVideoPlayTarget = VideoPlayTarget(
                projectId: project.projectId,
                mediaRef: finalRef,
                title: segment.displayName
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text("播放本段成片（\(segment.displayName)）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(segmentStaleCount > 0 ? "含 \(segmentStaleCount) 镜文案已改，建议点上方只重跑受影响镜头" : "原生全屏播放 · 支持一键存相册")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                Spacer()
                if segmentStaleCount > 0 {
                    Text("待更新")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(LunaColors.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white, in: Capsule())
                }
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                segmentStaleCount > 0 ? LunaColors.warning : LunaColors.accent,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
    }

    private func segmentBgmPickerSection(
        project: LunaVideoProjectSnapshot,
        segment: LunaVideoSegmentItem
    ) -> some View {
        let fromApi = project.bgm?.availableStyles.map(\.label) ?? []
        let bgmChoices = fromApi.isEmpty ? ["保持原声", "国风燃", "轻快搞笑", "大气史诗"] : fromApi
        return VStack(alignment: .leading, spacing: 8) {
            Text("背景音乐")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LunaColors.secondaryText)
                .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(bgmChoices, id: \.self) { style in
                        let isSelected = segment.bgmStyle == style
                        Button {
                            LunaHaptics.selection()
                            let action = LunaVideoActionPayload(
                                projectId: project.projectId,
                                action: .changeBgm,
                                segmentId: segment.id,
                                bgmStyle: style
                            )
                            let ctx = LunaVideoClientContextBuilder.build(
                                preferences: creativeParams,
                                executionMode: executionMode,
                                action: action
                            )
                            Task {
                                let ok = await onSendCommand("把「\(segment.displayName)」的背景音乐换成：\(style)", [], ctx)
                                showToast(ok ? "已通知切换背景音乐" : "发送没成功，请稍后重试")
                            }
                        } label: {
                            Text(style)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .white : LunaColors.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(isSelected ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(
                                    isSelected ? .clear : LunaColors.separator,
                                    lineWidth: 0.6
                                ))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func storyboardShotCard(
        project: LunaVideoProjectSnapshot,
        segment: LunaVideoSegmentItem,
        shot: LunaVideoShotItem
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            storyboardShotHeader(project: project, segment: segment, shot: shot)
            if (shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) || shot
                .effectiveVisualSummary != nil
            {
                storyboardShotScriptSummary(project: project, segment: segment, shot: shot)
            }
            HStack(spacing: 10) {
                frameCard(
                    projectId: project.projectId,
                    shot: shot,
                    role: "start",
                    title: "首帧",
                    ref: shot.effectiveStartFrame,
                    backup: shot.effectiveStartBackup
                )
                Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
                frameCard(
                    projectId: project.projectId,
                    shot: shot,
                    role: "end",
                    title: "尾帧",
                    ref: shot.effectiveEndFrame,
                    backup: shot.effectiveEndBackup
                )
            }
        }
        .padding(12)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    shot.isStale ? LunaColors.warning.opacity(0.65) : LunaColors.separator,
                    lineWidth: shot.isStale ? 1.2 : 0.6
                )
        )
        .padding(.horizontal, 14)
    }

    private func storyboardShotHeader(
        project: LunaVideoProjectSnapshot,
        segment: LunaVideoSegmentItem,
        shot: LunaVideoShotItem
    ) -> some View {
        HStack(spacing: 6) {
            Text(shot.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let staleBadge = shot.effectiveStaleBadge {
                Text(staleBadge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(LunaColors.warning.opacity(0.15), in: Capsule())
            }
            Button {
                LunaHaptics.selection()
                focusedShotScriptTarget = FocusedShotScriptTarget(
                    projectId: project.projectId,
                    segmentId: segment.id,
                    shot: shot
                )
            } label: {
                Label("改文案", systemImage: "pencil")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LunaColors.accentSoft, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            storyboardShotPlaybackAndStatus(projectId: project.projectId, shot: shot)
        }
    }

    @ViewBuilder
    private func storyboardShotPlaybackAndStatus(projectId: String, shot: LunaVideoShotItem) -> some View {
        if let clipRef = shot.effectiveClip {
            Button {
                LunaHaptics.light()
                activeVideoPlayTarget = VideoPlayTarget(
                    projectId: projectId,
                    mediaRef: clipRef,
                    title: shot.displayName
                )
            } label: {
                Label("试看本镜", systemImage: "play.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        if shot.isRevised {
            Text("已重修")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(LunaColors.accentSoft, in: Capsule())
        } else if shot.isApproved, !shot.isStale {
            Text("已确认").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.success)
        }
    }

    private func storyboardShotScriptSummary(
        project: LunaVideoProjectSnapshot,
        segment: LunaVideoSegmentItem,
        shot: LunaVideoShotItem
    ) -> some View {
        Button {
            LunaHaptics.selection()
            focusedShotScriptTarget = FocusedShotScriptTarget(
                projectId: project.projectId,
                segmentId: segment.id,
                shot: shot
            )
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                if let dlg = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !dlg.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        if let spk = shot.speaker?.trimmingCharacters(in: .whitespacesAndNewlines), !spk.isEmpty {
                            Text("\(spk)：").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        }
                        inlineScriptText(dlg)
                            .font(.caption)
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let summary = shot.effectiveVisualSummary {
                    Text("画面：\(summary)").font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                }
                if shot.canShowScriptDiff {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.arrow.right").font(.caption2.weight(.semibold))
                        Text("已改版 · 点此看红绿对比或退回上一版").font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(LunaColors.success)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                LunaColors.surfaceRecessed.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func frameCard(
        projectId: String,
        shot: LunaVideoShotItem,
        role: String,
        title: String,
        ref: String?,
        backup: String?
    ) -> some View {
        if let ref {
            Button {
                LunaHaptics.selection()
                focusedFrameTarget = FocusedFrameTarget(
                    projectId: projectId,
                    shot: shot,
                    frameRole: role,
                    assetRef: ref,
                    backupRef: backup
                )
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    LunaVideoAssetImageView(
                        projectId: projectId,
                        assetRef: ref,
                        aspectRatio: 9.0 / 16.0,
                        cornerRadius: 10,
                        allowsRetryButton: false,
                        refreshNonce: mediaRefreshNonce
                    )
                    .id("\(projectId)|\(ref)|\(mediaRefreshNonce)")
                    .allowsHitTesting(false)
                    HStack {
                        Text(title).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text("点图精修").font(.caption2).foregroundStyle(LunaColors.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LunaColors.surfaceRecessed)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .overlay {
                        Text("待生成\(title)")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                Text(title).font(.caption2).foregroundStyle(LunaColors.tertiaryText)
            }
            .frame(maxWidth: .infinity)
        }
    }

    var emptyCanvasGuide: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "film.stack.fill")
                .font(.largeTitle)
                .foregroundStyle(LunaColors.accent)
                .padding(16)
                .background(LunaColors.accentSoft, in: Circle())
            Text("视频工坊已就绪")
                .font(.headline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(
                projectStore.lastLoadError ?? (boardDisplayMode != nil
                    ? "当前还没有进行中的视频项目。你可以直接在下方说出想拍的故事，或切回列表查看其他任务。"
                    : "当前还没有进行中的视频项目。你可以直接在下方说出想拍的故事，或先返回聊天继续其他工作。")
            )
            .font(.caption)
            .foregroundStyle(LunaColors.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            Button {
                LunaHaptics.selection()
                if let boardDisplayMode {
                    withAnimation(LunaMotion.snappy) {
                        boardDisplayMode.wrappedValue = .list
                    }
                } else {
                    onBackToChat()
                }
            } label: {
                Text(boardDisplayMode != nil ? "回到看板列表" : "返回聊天")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 24)
    }
}
