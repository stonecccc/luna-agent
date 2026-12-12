import LunaCore
import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension LunaVideoStudioCanvasView {
    // MARK: 顶部导演栏（看板并列分段切换 / 返回聊天 + 项目切换 + 片子设定折叠菜单）

    var topDirectorBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let boardDisplayMode, !hideTopModeSwitch {
                    LunaBoardModeSegmentedSwitch(mode: boardDisplayMode)
                } else if boardDisplayMode == nil {
                    Button {
                        LunaHaptics.selection()
                        onBackToChat()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.footnote.weight(.semibold))
                            Text("返回聊天").font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if activeProject != nil {
                    projectTitleOrPicker
                }

                Spacer(minLength: 4)

                if boardDisplayMode == nil {
                    projectTitleOrPicker
                    Spacer(minLength: 4)
                    canvasModeToggleButton
                } else if hideTopModeSwitch, activeProject != nil {
                    canvasModeToggleButton
                }

                directorSettingsMenu
                directorRefreshButton
            }

            if boardDisplayMode != nil, !hideTopModeSwitch, activeProject != nil {
                HStack(spacing: 8) {
                    projectTitleOrPicker
                    Spacer(minLength: 6)
                    canvasModeToggleButton
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LunaColors.surfacePrimary.opacity(0.94))
    }

    @ViewBuilder
    var projectTitleOrPicker: some View {
        if projectStore.projects.count > 1 {
            Menu {
                ForEach(projectStore.projects) { proj in
                    Button {
                        LunaHaptics.selection()
                        projectStore.selectProject(proj.projectId)
                        selectedSegmentId = nil
                    } label: {
                        Label(
                            proj.title,
                            systemImage: proj.projectId == activeProject?.projectId ? "checkmark" : "film"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activeProject?.title ?? "视频工坊")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
        } else {
            Text(activeProject?.title ?? "视频工坊")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    var canvasModeToggleButton: some View {
        if activeProject != nil {
            let current = effectiveViewMode
            HStack(spacing: 3) {
                ForEach(LunaVideoCanvasViewMode.allCases) { mode in
                    let active = current == mode
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewMode = mode
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: mode.symbolName)
                                .font(.caption2.weight(.semibold))
                            Text(mode.shortTitle)
                                .font(.caption.weight(active ? .semibold : .medium))
                                .lineLimit(1)
                            if mode == .lookbook, activeProject?.isCastingStage == true, !active {
                                Circle()
                                    .fill(LunaColors.warning)
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .foregroundStyle(active ? .white : LunaColors.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(active ? LunaColors.accent : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换到\(mode.rawValue)")
                }
            }
            .padding(2)
            .background(LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
        }
    }

    var directorSettingsMenu: some View {
        Menu {
            Section("制作节奏") {
                ForEach(LunaVideoExecutionMode.allCases) { mode in
                    Button {
                        LunaHaptics.selection()
                        executionMode = mode
                    } label: {
                        Label(mode.shortTitle, systemImage: executionMode == mode ? "checkmark" : mode.symbolName)
                    }
                }
            }
            Section("画幅比例") {
                ForEach(LunaVideoAspectOption.allCases) { opt in
                    Button {
                        LunaHaptics.selection()
                        creativeParams.aspect = opt
                    } label: {
                        Label(opt.rawValue, systemImage: creativeParams.aspect == opt ? "checkmark" : "aspectratio")
                    }
                }
            }
            Section("画面风格") {
                Button {
                    creativeParams.style = nil
                } label: {
                    Label("默认不限", systemImage: creativeParams.style == nil ? "checkmark" : "circle")
                }
                ForEach(LunaVideoStyleOption.allCases) { opt in
                    Button {
                        creativeParams.style = opt
                    } label: {
                        Label(opt.rawValue, systemImage: creativeParams.style == opt ? "checkmark" : "paintpalette")
                    }
                }
            }
            Section("单集时长") {
                Button {
                    creativeParams.duration = nil
                } label: {
                    Label("自动适配", systemImage: creativeParams.duration == nil ? "checkmark" : "circle")
                }
                ForEach(LunaVideoDurationOption.allCases) { opt in
                    Button {
                        creativeParams.duration = opt
                    } label: {
                        Label(opt.rawValue, systemImage: creativeParams.duration == opt ? "checkmark" : "clock")
                    }
                }
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LunaColors.secondaryText)
                .frame(width: 32, height: 32)
                .background(LunaColors.surfaceElevated, in: Circle())
                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
        }
        .accessibilityLabel("片子设定")
    }

    var directorRefreshButton: some View {
        Button {
            LunaHaptics.selection()
            Task { await refreshProjectAndMedia(force: true) }
        } label: {
            Group {
                if projectStore.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold))
                }
            }
            .foregroundStyle(LunaColors.secondaryText)
            .frame(width: 32, height: 32)
            .background(LunaColors.surfaceElevated, in: Circle())
            .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("刷新项目进度")
    }

    // MARK: 真实关卡进度条（纯真值驱动，最多 4 关）

    @ViewBuilder
    private func stageStatusDot(for st: LunaVideoProjectStage) -> some View {
        if st.isDone {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(LunaColors.success)
        } else if st.isWaitingApproval {
            Circle().fill(LunaColors.warning).frame(width: 7, height: 7)
        } else if st.isRunning {
            Circle().fill(LunaColors.accent).frame(width: 7, height: 7)
        } else {
            Circle().stroke(LunaColors.tertiaryText, lineWidth: 1.2).frame(width: 7, height: 7)
        }
    }

    func realStageStrip(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Array(project.stages.prefix(4).enumerated()), id: \.element.id) { idx, st in
                    let mappedStage = LunaVideoStageHubModel.stageKey(forRawStageId: st.id, title: st.title)
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            activeStageKey = mappedStage
                            showNodeCanvasOverlay = false
                            viewMode = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            stageStatusDot(for: st)
                            Text(st.title)
                                .font(.caption.weight(st.isWaitingApproval || st.isRunning ? .semibold : .medium))
                                .foregroundStyle(
                                    st.isDone || st.isWaitingApproval || st.isRunning ? LunaColors
                                        .primaryText : LunaColors.secondaryText
                                )
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx < min(project.stages.count, 4) - 1 {
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.tertiaryText.opacity(0.7))
                        Spacer(minLength: 2)
                    }
                }
            }
            if let line = project.statusLine, !line.isEmpty {
                Text(line)
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LunaColors.surfaceSecondary.opacity(0.55))
    }

    // MARK: 主画布区域（iPhone 默认原生分镜墙 / 大屏默认离线 xyflow 节点画布，支持一键互切）

    @ViewBuilder
    var canvasStageViewport: some View {
        if let project = activeProject {
            if showNodeCanvasOverlay || viewMode == .nodeCanvas {
                LunaVideoXYFlowCanvasContainer(
                    project: project,
                    showMiniMap: isLargeScreen,
                    refreshNonce: mediaRefreshNonce
                ) { event in
                    switch event {
                    case let .inspectScript(scriptId, _):
                        focusedScriptTarget = FocusedScriptTarget(
                            projectId: project.projectId,
                            scripts: project.scripts,
                            initialScriptId: scriptId,
                            segments: project.segments
                        )
                    case let .inspectFrame(shotId, frameRole):
                        if let shot = project.segments.flatMap(\.shots).first(where: { $0.id == shotId }) {
                            let ref = frameRole == "start" ? shot.effectiveStartFrame : shot.effectiveEndFrame
                            let backup = frameRole == "start" ? shot.effectiveStartBackup : shot.effectiveEndBackup
                            if let ref {
                                focusedFrameTarget = FocusedFrameTarget(
                                    projectId: project.projectId,
                                    shot: shot,
                                    frameRole: frameRole,
                                    assetRef: ref,
                                    backupRef: backup
                                )
                            }
                        }
                    case let .playVideo(mediaRef, title):
                        activeVideoPlayTarget = VideoPlayTarget(
                            projectId: project.projectId,
                            mediaRef: mediaRef,
                            title: title
                        )
                    case let .selectCast(castId, label):
                        let matchedOption = project.castOptions.first(where: { $0.id == castId })
                        selectCastOption(
                            project: project,
                            castId: castId,
                            label: label,
                            assetPath: matchedOption?.effectiveMediaRef
                        )
                    }
                }
            } else if let stage = activeStageKey {
                switch stage {
                case .scriptAndStoryboard:
                    scriptAndStoryboardStageView(project: project)
                case .lookbookAndScenes:
                    LunaVideoLookbookModuleView(
                        project: project,
                        isLargeScreen: isLargeScreen,
                        mediaRefreshNonce: mediaRefreshNonce,
                        selectingCastId: selectingCastId,
                        selectingSceneId: selectingSceneId,
                        onSelectCharacter: { option in
                            selectCastOption(
                                project: project,
                                castId: option.id,
                                label: option.label,
                                assetPath: option.effectiveMediaRef,
                                role: option.effectiveRole
                            )
                        },
                        onSelectScene: { scene in
                            selectSceneOption(project: project, scene: scene)
                        },
                        onInspectItem: { inspectItem, focusRedraw in
                            focusedLookbookTarget = FocusedLookbookTarget(
                                projectId: project.projectId,
                                item: inspectItem,
                                focusRedraw: focusRedraw
                            )
                        },
                        onRequestGenerateCharacters: {
                            composerText = "帮我生成主角和配角的人物定妆照："
                            isComposerFocused = true
                            showToast("已填入底部指令条，直接发送或补充要求即可")
                        },
                        onRequestGenerateScenes: {
                            composerText = "帮我补充主要场景的多角度动态背景参考（不要做成固定底图）："
                            isComposerFocused = true
                            showToast("已填入底部指令条，直接发送或补充要求即可")
                        },
                        onRefresh: {
                            await refreshProjectAndMedia(force: true)
                        }
                    )
                case .keyframesAndMusic:
                    keyframesAndMusicStageView(project: project)
                case .clipsAndFinalCut:
                    clipsAndFinalCutStageView(project: project)
                }
            } else if viewMode == .lookbook {
                LunaVideoLookbookModuleView(
                    project: project,
                    isLargeScreen: isLargeScreen,
                    mediaRefreshNonce: mediaRefreshNonce,
                    selectingCastId: selectingCastId,
                    selectingSceneId: selectingSceneId,
                    onSelectCharacter: { option in
                        selectCastOption(
                            project: project,
                            castId: option.id,
                            label: option.label,
                            assetPath: option.effectiveMediaRef,
                            role: option.effectiveRole
                        )
                    },
                    onSelectScene: { scene in
                        selectSceneOption(project: project, scene: scene)
                    },
                    onInspectItem: { inspectItem, focusRedraw in
                        focusedLookbookTarget = FocusedLookbookTarget(
                            projectId: project.projectId,
                            item: inspectItem,
                            focusRedraw: focusRedraw
                        )
                    },
                    onRequestGenerateCharacters: {
                        composerText = "帮我生成主角和配角的人物定妆照："
                        isComposerFocused = true
                        showToast("已填入底部指令条，直接发送或补充要求即可")
                    },
                    onRequestGenerateScenes: {
                        composerText = "帮我补充主要场景的多角度动态背景参考（不要做成固定底图）："
                        isComposerFocused = true
                        showToast("已填入底部指令条，直接发送或补充要求即可")
                    },
                    onRefresh: {
                        await refreshProjectAndMedia(force: true)
                    }
                )
            } else if viewMode == .storyboardWall {
                nativeStoryboardScrollView(project: project)
            } else {
                LunaVideoStudioOverviewHubView(
                    project: project,
                    isLargeScreen: isLargeScreen,
                    onEnterStage: { stage in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            viewMode = nil
                            showNodeCanvasOverlay = false
                            activeStageKey = stage
                        }
                    },
                    onOpenNodeCanvas: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            activeStageKey = nil
                            showNodeCanvasOverlay = true
                        }
                    },
                    onRefresh: {
                        await refreshProjectAndMedia(force: true)
                    }
                )
            }
        } else {
            emptyCanvasGuide
        }
    }
}
