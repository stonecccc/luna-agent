import PhotosUI
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif
#if canImport(AppKit)
    import AppKit
#endif

// MARK: - 5. 方案 B：双层差异化全屏画布视频工坊（iPhone 原生分镜墙 + 大屏/可选 xyflow 节点画布）

enum LunaVideoCanvasViewMode: String, CaseIterable, Identifiable {
    case lookbook = "定妆"
    case storyboardWall = "分镜墙"
    case nodeCanvas = "节点画布"
    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .lookbook: "定妆"
        case .storyboardWall: "分镜"
        case .nodeCanvas: "画布"
        }
    }

    var symbolName: String {
        switch self {
        case .lookbook: "person.2.crop.square.stack"
        case .storyboardWall: "rectangle.grid.1x2.fill"
        case .nodeCanvas: "point.3.connected.trianglepath.dotted"
        }
    }
}

enum LunaVideoStudioComposerPolicy {
    static func trimmedDraft(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 与主聊天输入栏保持一致：只要有非空内容且不在当前发送中就允许发送，不被外部 isBusy 静默锁死。
    static func canSendComposer(text: String, isSending: Bool, isBusy: Bool) -> Bool {
        let _ = isBusy
        return !trimmedDraft(text).isEmpty && !isSending
    }

    /// 关卡放行按钮仅防当前并发发送，不被外部 isBusy 静默锁死。
    static func canTriggerGateAction(isSending: Bool, isBusy: Bool) -> Bool {
        let _ = isBusy
        return !isSending
    }

    static func canSendFrameFix(note: String, referenceImageCount: Int) -> Bool {
        !trimmedDraft(note).isEmpty || referenceImageCount > 0
    }

    static func canSendScriptEdit(note: String) -> Bool {
        !trimmedDraft(note).isEmpty
    }
}

struct LunaVideoStudioCanvasView: View {
    let bot: LunaMausBot?
    let threadId: String
    let botDisplayName: String
    let isBusy: Bool
    @Binding var executionMode: LunaVideoExecutionMode
    @Binding var creativeParams: LunaVideoCreativeParams
    var boardDisplayMode: Binding<LunaBoardDisplayMode>?
    var hideTopModeSwitch: Bool = false
    let onBackToChat: () -> Void
    let onSendCommand: (_ text: String, _ images: [LunaPendingChatImage], _ clientContext: [String: Any]?) async -> Bool

    var projectStore = LunaVideoProjectStore.shared
    var capabilitiesStore = ServerCapabilitiesStore.shared
    #if os(iOS)
        @Environment(\.horizontalSizeClass) var horizontalSizeClass
    #endif
    @State var viewMode: LunaVideoCanvasViewMode? = nil
    @State var activeStageKey: LunaVideoStudioStageKey? = nil
    @State var showNodeCanvasOverlay: Bool = false
    @State var selectedSegmentId: String? = nil
    @State var composerText: String = ""
    @State var isSending = false
    @FocusState var isComposerFocused: Bool
    @State var toastItem: LunaToastItem? = nil
    @State var dispatchBanner: VideoDispatchBannerState? = nil
    @State var dispatchBannerTask: Task<Void, Never>? = nil
    @State var focusedFrameTarget: FocusedFrameTarget? = nil

    enum VideoDispatchBannerKind {
        case dispatching
        case dispatched
        case failed
    }

    struct VideoDispatchBannerState: Identifiable {
        let id = UUID()
        let kind: VideoDispatchBannerKind
        let text: String
        let showViewProgress: Bool
        let retryAction: (() -> Void)?
    }

    @State var focusedScriptTarget: FocusedScriptTarget? = nil
    @State var focusedShotScriptTarget: FocusedShotScriptTarget? = nil
    @State var focusedLookbookTarget: FocusedLookbookTarget? = nil
    @State var isScriptCardExpanded = false
    @State var activeVideoPlayTarget: VideoPlayTarget? = nil
    @State var pendingHighCostAction: PendingHighCostAction? = nil
    @State var highCostCountdownTask: Task<Void, Never>? = nil
    @State var selectingCastId: String? = nil
    @State var selectingSceneId: String? = nil
    @State var mediaRefreshNonce = 0

    struct FocusedLookbookTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let item: LunaVideoLookbookInspectItem
        let focusRedraw: Bool
    }

    var canDirectEditShotScript: Bool {
        capabilitiesStore.supportsVideoStudioScriptEdit
    }

    struct FocusedShotScriptTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let segmentId: String?
        let shot: LunaVideoShotItem
    }

    struct FocusedScriptTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let scripts: [LunaVideoScriptItem]
        let initialScriptId: String?
        let segments: [LunaVideoSegmentItem]
    }

    struct VideoPlayTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let mediaRef: String
        let title: String
    }

    var isLargeScreen: Bool {
        #if os(macOS)
            true
        #else
            horizontalSizeClass == .regular
        #endif
    }

    var effectiveViewMode: LunaVideoCanvasViewMode {
        if let viewMode { return viewMode }
        if activeProject?.isCastingStage == true { return .lookbook }
        return isLargeScreen ? .nodeCanvas : .storyboardWall
    }

    struct FocusedFrameTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let shot: LunaVideoShotItem
        let frameRole: String // "start" | "end"
        let assetRef: String
        let backupRef: String?
        var roleLabel: String { frameRole == "start" ? "首帧" : "尾帧" }
    }

    struct PendingHighCostAction {
        let label: String
        let message: String
        let context: [String: Any]?
        var secondsLeft: Double
    }

    var canSendComposer: Bool {
        LunaVideoStudioComposerPolicy.canSendComposer(text: composerText, isSending: isSending, isBusy: isBusy)
    }

    var canTriggerGateAction: Bool {
        LunaVideoStudioComposerPolicy.canTriggerGateAction(isSending: isSending, isBusy: isBusy)
    }

    var activeProject: LunaVideoProjectSnapshot? { projectStore.activeProject }

    var currentSegment: LunaVideoSegmentItem? {
        guard let project = activeProject, !project.segments.isEmpty else { return nil }
        if let id = selectedSegmentId, let hit = project.segments.first(where: { $0.id == id }) {
            return hit
        }
        return project.segments.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topDirectorBar
            if let stage = activeStageKey, !showNodeCanvasOverlay {
                LunaVideoStageSubHeaderBar(
                    activeStage: stage,
                    isSending: isSending,
                    onReturnToOverview: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            activeStageKey = nil
                            showNodeCanvasOverlay = false
                            viewMode = nil
                        }
                    },
                    onSwitchStage: { next in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            activeStageKey = next
                            showNodeCanvasOverlay = false
                            viewMode = nil
                        }
                    },
                    onConfirmCurrentStage: {
                        guard let project = activeProject else { return }
                        let action = LunaVideoActionPayload(projectId: project.projectId, action: .approveGate)
                        let ctx = LunaVideoClientContextBuilder.build(
                            preferences: creativeParams,
                            executionMode: executionMode,
                            action: action
                        )
                        dispatchStudioCommand(
                            actionLabel: stage.confirmActionLabel,
                            message: stage.confirmCommandText,
                            context: ctx
                        )
                    }
                )
            } else if showNodeCanvasOverlay || viewMode != nil {
                HStack(spacing: 10) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showNodeCanvasOverlay = false
                            viewMode = nil
                            activeStageKey = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 12.5, weight: .bold))
                            Text("返回总览").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Text(showNodeCanvasOverlay || viewMode == .nodeCanvas ? "全景流程节点画布" : (viewMode?.rawValue ?? "视频工坊"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(LunaColors.surfaceSecondary.opacity(0.75))
            } else if let project = activeProject, !project.stages.isEmpty {
                realStageStrip(project: project)
            }
            Divider().overlay(LunaColors.separator)

            // 主画布容器区（后续可无缝替换为 GitHub 选定的成熟无限画布/分镜墙实现）
            ZStack(alignment: .top) {
                canvasStageViewport
                if let banner = dispatchBanner {
                    videoDispatchFeedbackBanner(banner)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(20)
                } else if let toast = toastItem {
                    Text(toast.message)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .lunaToastAutoDismiss(item: $toastItem, dismissAnimation: .easeOut(duration: 0.2))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomOverlayDock
                .zIndex(10)
        }
        .background(LunaColors.background)
        .task(id: threadId) {
            await capabilitiesStore.refreshIfNeeded(force: false)
            await projectStore.refresh(threadId: threadId, force: true)
        }
        .onDisappear {
            highCostCountdownTask?.cancel()
            dispatchBannerTask?.cancel()
        }
        .sheet(item: $focusedFrameTarget) { target in
            LunaVideoFrameFocusSheet(
                projectId: target.projectId,
                shot: target.shot,
                frameRole: target.frameRole,
                assetRef: target.assetRef,
                backupRef: target.backupRef,
                onFixFrame: { note, refImages in
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .fixFrame,
                        shotId: target.shot.id,
                        frame: target.frameRole,
                        assetPath: target.assetRef,
                        preserveOthers: true
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    let cleanText = "只修这一张（\(target.shot.displayName) \(target.roleLabel)）：\(note)"
                    dispatchStudioCommand(
                        actionLabel: "重做分镜「\(target.shot.displayName)」",
                        message: cleanText,
                        images: refImages,
                        context: ctx
                    )
                },
                onRevertFrame: target.backupRef == nil ? nil : {
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .revertFrame,
                        shotId: target.shot.id,
                        frame: target.frameRole,
                        assetPath: target.backupRef,
                        preserveOthers: true
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    dispatchStudioCommand(
                        actionLabel: "退回「\(target.shot.displayName)」上一版",
                        message: "把「\(target.shot.displayName) \(target.roleLabel)」退回上一版画面",
                        context: ctx
                    )
                }
            )
        }
        .sheet(item: $focusedScriptTarget) { target in
            let liveSegments = (activeProject?.projectId == target.projectId ? activeProject?.segments : nil) ?? target
                .segments
            LunaVideoScriptDetailSheet(
                projectId: target.projectId,
                scripts: target.scripts,
                initialScriptId: target.initialScriptId,
                segments: liveSegments,
                canDirectSave: canDirectEditShotScript,
                onSelectShot: { segmentId, shot in
                    focusedScriptTarget = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        focusedShotScriptTarget = FocusedShotScriptTarget(
                            projectId: target.projectId,
                            segmentId: segmentId,
                            shot: shot
                        )
                    }
                },
                onEditScript: { script, instruction in
                    let cleanInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanInstruction.isEmpty else { return }
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .editScript,
                        scriptId: script?.id,
                        preserveOthers: true,
                        scope: "all"
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    let prefix = script.map { "修改文案（\($0.title)）：" } ?? "修改文案："
                    Task {
                        let ok = await onSendCommand("\(prefix)\(cleanInstruction)", [], ctx)
                        showToast(ok ? "已发送改文案要求" : "发送没成功，请稍后重试")
                    }
                },
                onPrefillComposer: { script in
                    if let script {
                        composerText = "修改文案（\(script.title)）："
                    } else {
                        composerText = "修改文案："
                    }
                    showToast("已填入底部指令条，继续补充修改要求即可")
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        isComposerFocused = true
                    }
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
        }
        .sheet(item: $focusedShotScriptTarget) { target in
            let liveShot = activeProject?.segments.flatMap(\.shots).first(where: { $0.id == target.shot.id }) ?? target
                .shot
            LunaVideoShotScriptEditSheet(
                projectId: target.projectId,
                segmentId: target.segmentId,
                shot: liveShot,
                canDirectSave: canDirectEditShotScript,
                onSendAIShotEdit: { instruction, preset in
                    let clean = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    let action = LunaVideoActionPayload(
                        projectId: target.projectId,
                        action: .editScript,
                        shotId: liveShot.id,
                        segmentId: target.segmentId,
                        preserveOthers: true,
                        scope: "shot",
                        quickPreset: preset
                    )
                    let ctx = LunaVideoClientContextBuilder.build(
                        preferences: creativeParams,
                        executionMode: executionMode,
                        action: action
                    )
                    let message = "只改这一镜（\(liveShot.displayName)）：\(clean)，保持其他镜头不变"
                    Task {
                        let ok = await onSendCommand(message, [], ctx)
                        showToast(ok ? "已让助手定向修改这一镜" : "发送没成功，请稍后重试")
                    }
                },
                onToast: { msg in
                    showToast(msg)
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
        }
        .sheet(item: $focusedLookbookTarget) { target in
            LunaVideoLookbookInspectSheet(
                projectId: target.projectId,
                item: target.item,
                focusRedrawOnAppear: target.focusRedraw,
                onConfirm: {
                    guard let proj = activeProject, proj.projectId == target.projectId else { return }
                    switch target.item {
                    case let .character(cast):
                        selectCastOption(
                            project: proj,
                            castId: cast.id,
                            label: cast.label,
                            assetPath: cast.effectiveMediaRef,
                            role: cast.effectiveRole
                        )
                    case let .scene(scene, _):
                        selectSceneOption(project: proj, scene: scene)
                    }
                },
                onRedraw: { note, refImages in
                    guard let proj = activeProject, proj.projectId == target.projectId else { return }
                    redrawLookbookItem(project: proj, item: target.item, note: note, referenceImages: refImages)
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #else
            .frame(minWidth: 620, minHeight: 540)
            #endif
        }
        #if os(iOS)
        .fullScreenCover(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(
                projectId: target.projectId,
                mediaRef: target.mediaRef,
                title: target.title
            )
        }
        #else
        .sheet(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(
                projectId: target.projectId,
                mediaRef: target.mediaRef,
                title: target.title
            )
            .frame(minWidth: 760, minHeight: 520)
        }
        #endif
    }
}
