import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif


// MARK: - 4. 鉴权媒体加载视图（报错说人话 + 原位一键重试）

private enum LunaVideoCanvasImageCache {
    static let shared = LunaChatImageMemoryCache.shared
}

struct LunaVideoAssetImageView: View {
    let projectId: String
    let assetRef: String
    var aspectRatio: CGFloat = 9.0 / 16.0
    var cornerRadius: CGFloat = 12
    var highResolution: Bool = false
    var allowsRetryButton: Bool = true
    var refreshNonce: Int = 0

    @State private var image: UIImage? = nil
    @State private var loadedCacheKey: String? = nil
    @State private var isLoading = false
    @State private var loadFailed = false
    @State private var reloadToken = 0

    private static func makeCacheKey(projectId: String, assetRef: String, highResolution: Bool) -> String {
        let resolved = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: assetRef)?.absoluteString ?? assetRef
        return "\(projectId)|\(resolved)|\(highResolution ? "hd" : "thumb")"
    }

    private var cacheKey: String { Self.makeCacheKey(projectId: projectId, assetRef: assetRef, highResolution: highResolution) }

    init(
        projectId: String,
        assetRef: String,
        aspectRatio: CGFloat = 9.0 / 16.0,
        cornerRadius: CGFloat = 12,
        highResolution: Bool = false,
        allowsRetryButton: Bool = true,
        refreshNonce: Int = 0
    ) {
        self.projectId = projectId
        self.assetRef = assetRef
        self.aspectRatio = aspectRatio
        self.cornerRadius = cornerRadius
        self.highResolution = highResolution
        self.allowsRetryButton = allowsRetryButton
        self.refreshNonce = refreshNonce
        let key = Self.makeCacheKey(projectId: projectId, assetRef: assetRef, highResolution: highResolution)
        let hit = refreshNonce == 0 ? LunaVideoCanvasImageCache.shared.image(for: key) : nil
        self._image = State(initialValue: hit)
        self._loadedCacheKey = State(initialValue: hit != nil ? key : nil)
        self._isLoading = State(initialValue: hit == nil)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if loadFailed {
                    shape
                        .fill(LunaColors.surfaceRecessed)
                        .overlay {
                            VStack(spacing: 8) {
                                Image(systemName: "photo.badge.exclamationmark")
                                    .font(.system(size: 18))
                                    .foregroundStyle(LunaColors.secondaryText)
                                Text("这张画面暂时没刷出来")
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .multilineTextAlignment(.center)
                                if allowsRetryButton {
                                    Button("重新加载") {
                                        LunaHaptics.selection()
                                        reloadToken += 1
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(LunaColors.accentSoft, in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(8)
                        }
                } else {
                    LunaImageSkeletonPlaceholder(caption: "加载画面…", cornerRadius: cornerRadius)
                }
            }
            .clipped()
            .clipShape(shape)
            .contentShape(shape)
            .overlay(shape.strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .task(id: "\(cacheKey)#\(refreshNonce)#\(reloadToken)") {
                await loadImage(forceRefresh: reloadToken > 0 || refreshNonce > 0)
            }
    }

    private func loadImage(forceRefresh: Bool) async {
        let key = cacheKey
        if loadedCacheKey != key {
            if !forceRefresh, let hit = LunaVideoCanvasImageCache.shared.image(for: key) {
                image = hit
                loadedCacheKey = key
                loadFailed = false
                isLoading = false
                return
            }
            // URL 版本戳 (?v=...) 变化时立即清掉旧图引用，防止加载期间继续展示过期预览图
            image = nil
            loadedCacheKey = nil
        } else if !forceRefresh, image != nil {
            loadFailed = false
            isLoading = false
            return
        }
        guard let url = LunaVideoProjectStore.shared.resolvedAssetURL(projectId: projectId, rawRef: assetRef) else {
            loadFailed = true
            isLoading = false
            return
        }
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        let maus = LunaMausBotStore.shared
        let safeToken = LunaMediaCacheService.isSameOrigin(url: url, gatewayBaseURL: maus.baseURL) ? maus.resolvedToken : ""
        let maxPx: CGFloat = highResolution ? 1800 : 520
        do {
            let res = try await LunaMediaCacheService.shared.fetchThumbnailData(
                urlOrPath: url.absoluteString,
                thumbUrl: nil,
                filename: (assetRef as NSString).lastPathComponent,
                baseURL: maus.baseURL,
                token: safeToken,
                width: highResolution ? 1600 : 480,
                forceRefresh: forceRefresh
            )
            let decoded = await Task.detached(priority: .userInitiated) {
                LunaChatImageMemoryCache.downsampledThumbnail(from: res.data, maxPixelSize: maxPx)
            }.value
            guard !Task.isCancelled else { return }
            guard let decoded else {
                loadFailed = true
                return
            }
            LunaVideoCanvasImageCache.shared.set(decoded, for: key)
            withAnimation(.easeInOut(duration: 0.16)) {
                image = decoded
                loadedCacheKey = key
            }
        } catch {
            if !Task.isCancelled {
                loadFailed = true
            }
        }
    }
}

// MARK: - 5. 方案 B：双层差异化全屏画布视频工坊（iPhone 原生分镜墙 + 大屏/可选 xyflow 节点画布）

enum LunaVideoCanvasViewMode: String, CaseIterable, Identifiable {
    case storyboardWall = "分镜墙"
    case nodeCanvas = "节点画布"
    var id: String { rawValue }
    var symbolName: String { self == .storyboardWall ? "rectangle.grid.1x2.fill" : "point.3.connected.trianglepath.dotted" }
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
    var boardDisplayMode: Binding<LunaBoardDisplayMode>? = nil
    let onBackToChat: () -> Void
    let onSendCommand: (_ text: String, _ images: [LunaPendingChatImage], _ clientContext: [String: Any]?) async -> Bool

    private var projectStore = LunaVideoProjectStore.shared
    private var capabilitiesStore = ServerCapabilitiesStore.shared
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var viewMode: LunaVideoCanvasViewMode? = nil
    @State private var selectedSegmentId: String? = nil
    @State private var composerText: String = ""
    @State private var isSending = false
    @FocusState private var isComposerFocused: Bool
    @State private var toastMessage: String? = nil
    @State private var focusedFrameTarget: FocusedFrameTarget? = nil
    @State private var focusedScriptTarget: FocusedScriptTarget? = nil
    @State private var focusedShotScriptTarget: FocusedShotScriptTarget? = nil
    @State private var isScriptCardExpanded = false
    @State private var activeVideoPlayTarget: VideoPlayTarget? = nil
    @State private var pendingHighCostAction: PendingHighCostAction? = nil
    @State private var highCostCountdownTask: Task<Void, Never>? = nil
    @State private var selectingCastId: String? = nil
    @State private var mediaRefreshNonce = 0

    private var canDirectEditShotScript: Bool {
        capabilitiesStore.supportsVideoStudioScriptEdit
    }

    private struct FocusedShotScriptTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let segmentId: String?
        let shot: LunaVideoShotItem
    }

    private struct FocusedScriptTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let scripts: [LunaVideoScriptItem]
        let initialScriptId: String?
        let segments: [LunaVideoSegmentItem]
    }

    private struct VideoPlayTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let mediaRef: String
        let title: String
    }

    private var isLargeScreen: Bool {
        #if os(macOS)
        return true
        #else
        return horizontalSizeClass == .regular
        #endif
    }

    private var effectiveViewMode: LunaVideoCanvasViewMode {
        viewMode ?? (isLargeScreen ? .nodeCanvas : .storyboardWall)
    }

    private struct FocusedFrameTarget: Identifiable {
        let id = UUID()
        let projectId: String
        let shot: LunaVideoShotItem
        let frameRole: String // "start" | "end"
        let assetRef: String
        let backupRef: String?
        var roleLabel: String { frameRole == "start" ? "首帧" : "尾帧" }
    }

    private struct PendingHighCostAction {
        let label: String
        let message: String
        let context: [String: Any]?
        var secondsLeft: Double
    }

    private var canSendComposer: Bool {
        LunaVideoStudioComposerPolicy.canSendComposer(text: composerText, isSending: isSending, isBusy: isBusy)
    }

    private var canTriggerGateAction: Bool {
        LunaVideoStudioComposerPolicy.canTriggerGateAction(isSending: isSending, isBusy: isBusy)
    }

    private var activeProject: LunaVideoProjectSnapshot? { projectStore.activeProject }

    private var currentSegment: LunaVideoSegmentItem? {
        guard let project = activeProject, !project.segments.isEmpty else { return nil }
        if let id = selectedSegmentId, let hit = project.segments.first(where: { $0.id == id }) {
            return hit
        }
        return project.segments.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topDirectorBar
            if let project = activeProject, !project.stages.isEmpty {
                realStageStrip(project: project)
            }
            Divider().overlay(LunaColors.separator)

            // 主画布容器区（后续可无缝替换为 GitHub 选定的成熟无限画布/分镜墙实现）
            ZStack(alignment: .top) {
                canvasStageViewport
                if let toast = toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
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
                    Task {
                        let ok = await onSendCommand(cleanText, refImages, ctx)
                        showToast(ok ? "已发送定点重修要求" : "发送没成功，请稍后重试")
                    }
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
                    Task {
                        let ok = await onSendCommand("把「\(target.shot.displayName) \(target.roleLabel)」退回上一版画面", [], ctx)
                        showToast(ok ? "已通知退回上一版" : "发送没成功，请稍后重试")
                    }
                }
            )
        }
        .sheet(item: $focusedScriptTarget) { target in
            let liveSegments = (activeProject?.projectId == target.projectId ? activeProject?.segments : nil) ?? target.segments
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
            let liveShot = activeProject?.segments.flatMap(\.shots).first(where: { $0.id == target.shot.id }) ?? target.shot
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
        #if os(iOS)
        .fullScreenCover(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(projectId: target.projectId, mediaRef: target.mediaRef, title: target.title)
        }
        #else
        .sheet(item: $activeVideoPlayTarget) { target in
            LunaVideoStudioNativePlayerSheet(projectId: target.projectId, mediaRef: target.mediaRef, title: target.title)
                .frame(minWidth: 760, minHeight: 520)
        }
        #endif
    }

    // MARK: 顶部导演栏（看板并列分段切换 / 返回聊天 + 项目切换 + 片子设定折叠菜单）

    private var topDirectorBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let boardDisplayMode {
                    LunaBoardModeSegmentedSwitch(mode: boardDisplayMode)
                } else {
                    Button {
                        LunaHaptics.selection()
                        onBackToChat()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                            Text("返回聊天").font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LunaColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if boardDisplayMode == nil {
                    projectTitleOrPicker
                    Spacer(minLength: 4)
                    canvasModeToggleButton
                }

                directorSettingsMenu
                directorRefreshButton
            }

            if boardDisplayMode != nil, activeProject != nil {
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
    private var projectTitleOrPicker: some View {
        if projectStore.projects.count > 1 {
            Menu {
                ForEach(projectStore.projects) { proj in
                    Button {
                        LunaHaptics.selection()
                        projectStore.selectProject(proj.projectId)
                        selectedSegmentId = nil
                    } label: {
                        Label(proj.title, systemImage: proj.projectId == activeProject?.projectId ? "checkmark" : "film")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activeProject?.title ?? "视频工坊")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
        } else {
            Text(activeProject?.title ?? "视频工坊")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var canvasModeToggleButton: some View {
        if activeProject != nil {
            Button {
                LunaHaptics.selection()
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewMode = (effectiveViewMode == .storyboardWall) ? .nodeCanvas : .storyboardWall
                }
            } label: {
                let nextMode: LunaVideoCanvasViewMode = (effectiveViewMode == .storyboardWall) ? .nodeCanvas : .storyboardWall
                HStack(spacing: 4) {
                    Image(systemName: nextMode.symbolName).font(.system(size: 11, weight: .semibold))
                    Text(nextMode.rawValue).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换分镜墙与节点画布")
        }
    }

    private var directorSettingsMenu: some View {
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
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(LunaColors.secondaryText)
                .frame(width: 32, height: 32)
                .background(LunaColors.surfaceElevated, in: Circle())
                .overlay(Circle().strokeBorder(LunaColors.separator, lineWidth: 0.5))
        }
        .accessibilityLabel("片子设定")
    }

    private var directorRefreshButton: some View {
        Button {
            LunaHaptics.selection()
            Task { await refreshProjectAndMedia(force: true) }
        } label: {
            Group {
                if projectStore.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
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

    private func realStageStrip(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Array(project.stages.prefix(4).enumerated()), id: \.element.id) { idx, st in
                    HStack(spacing: 4) {
                        if st.isDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(LunaColors.success)
                        } else if st.isWaitingApproval {
                            Circle().fill(LunaColors.warning).frame(width: 7, height: 7)
                        } else if st.isRunning {
                            Circle().fill(LunaColors.accent).frame(width: 7, height: 7)
                        } else {
                            Circle().stroke(LunaColors.tertiaryText, lineWidth: 1.2).frame(width: 7, height: 7)
                        }
                        Text(st.title)
                            .font(.caption.weight(st.isWaitingApproval || st.isRunning ? .semibold : .medium))
                            .foregroundStyle(st.isDone || st.isWaitingApproval || st.isRunning ? LunaColors.primaryText : LunaColors.secondaryText)
                            .lineLimit(1)
                    }
                    if idx < min(project.stages.count, 4) - 1 {
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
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
    private var canvasStageViewport: some View {
        if let project = activeProject {
            if effectiveViewMode == .nodeCanvas {
                LunaVideoXYFlowCanvasContainer(
                    project: project,
                    showMiniMap: isLargeScreen,
                    refreshNonce: mediaRefreshNonce
                ) { event in
                    switch event {
                    case .inspectScript(let scriptId, _):
                        focusedScriptTarget = FocusedScriptTarget(
                            projectId: project.projectId,
                            scripts: project.scripts,
                            initialScriptId: scriptId,
                            segments: project.segments
                        )
                    case .inspectFrame(let shotId, let frameRole):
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
                    case .playVideo(let mediaRef, let title):
                        activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: mediaRef, title: title)
                    case .selectCast(let castId, let label):
                        let matchedOption = project.castOptions.first(where: { $0.id == castId })
                        selectCastOption(
                            project: project,
                            castId: castId,
                            label: label,
                            assetPath: matchedOption?.effectiveMediaRef
                        )
                    }
                }
            } else {
                nativeStoryboardScrollView(project: project)
            }
        } else {
            emptyCanvasGuide
        }
    }

    private func nativeStoryboardScrollView(project: LunaVideoProjectSnapshot) -> some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 下游受影响镜头标黄汇总浮条（文案变动且已有下游素材时出现，一键只重跑受影响镜头）
                    if project.effectiveStaleShotCount > 0 {
                        staleShotsSummaryBanner(project: project)
                    }

                    // 01 文案 / 剧本起步卡（支持折叠展开、查看全文与分镜台词、一键改文案；旧版无文案且已推进到后续阶段时平滑隐藏）
                    scriptSection(project: project)

                    // 定妆选角区（若当前处于定妆关或有候选造型）
                    if !project.castOptions.isEmpty {
                        castingSection(project: project)
                    }

                    // 分段切换 + 首尾帧分镜画布墙
                    if !project.segments.isEmpty {
                        if project.segments.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(project.segments) { seg in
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
                                            .overlay(Capsule().strokeBorder(active ? .clear : (segStaleCount > 0 ? LunaColors.warning.opacity(0.6) : LunaColors.separator), lineWidth: segStaleCount > 0 ? 0.9 : 0.6))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                            }
                        }

                        if let seg = currentSegment {
                            segmentStoryboardWall(project: project, segment: seg)
                        }
                    } else if project.castOptions.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: project.scripts.isEmpty ? "film.stack" : "sparkles.rectangle.stack")
                                .font(.system(size: 28))
                                .foregroundStyle(LunaColors.accent)
                            Text(project.scripts.isEmpty ? "正在准备文案与分镜" : "文案已就绪，等待进入定妆与分镜")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text(project.statusLine ?? (project.scripts.isEmpty ? "写好文案或画好首尾帧后，会自动铺开在这里供你单指把关。" : "确认上方文案满意后，定妆照和首尾帧会自动铺开在这里。"))
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, project.scripts.isEmpty ? 36 : 24)
                        .padding(.horizontal, 24)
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

    private func refreshProjectAndMedia(force: Bool = true) async {
        await projectStore.refresh(threadId: threadId, force: force)
        mediaRefreshNonce += 1
    }

    @ViewBuilder
    private func staleShotsSummaryBanner(project: LunaVideoProjectSnapshot) -> some View {
        let count = project.effectiveStaleShotCount
        let ids = project.effectiveStaleShotIds
        let staleShots = project.segments.flatMap(\.shots).filter(\.isStale)
        let anyReframe = staleShots.contains(where: \.needsReframe)
        let anyRevoice = staleShots.contains(where: \.needsRevoice)
        let reasonHint: String = {
            if anyReframe && anyRevoice { return "需重绘受影响画面并重配音，不会重跑整部片子" }
            if anyReframe { return "需重绘受影响首尾帧，其余镜头保持不动" }
            return "需为受影响镜头重新配音，其余画面保持不动"
        }()

        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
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

    @ViewBuilder
    private func scriptSection(project: LunaVideoProjectSnapshot) -> some View {
        let shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)] = project.segments.flatMap { seg in
            seg.shots.compactMap { shot in
                guard let d = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return nil }
                return (seg.id, shot, d)
            }
        }
        let primaryScript = project.scripts.first
        let isScriptStage = project.currentStageId == "script" || (project.castOptions.isEmpty && project.segments.isEmpty)

        if let script = primaryScript {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("01 文案 / 剧本")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LunaColors.accent)
                            if project.scripts.count > 1 {
                                Text("共 \(project.scripts.count) 份")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(LunaColors.surfaceRecessed, in: Capsule())
                            }
                        }
                        Text(script.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(isScriptCardExpanded ? 3 : 1)
                    }
                    Spacer(minLength: 6)
                    Button {
                        LunaHaptics.selection()
                        composerText = "修改文案（\(script.title)）："
                        isComposerFocused = true
                        showToast("已填入底部指令条，直接写怎么改即可")
                    } label: {
                        Label("改文案", systemImage: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LunaColors.accentSoft, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isScriptCardExpanded {
                    if !script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        LunaMarkdownView(text: script.content, isUser: false)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(LunaColors.surfaceRecessed.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                        if script.truncated {
                            Text("已展示前 \(script.content.count) 字预览（全文共 \(script.totalLength) 字）")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                    }

                    if !shotDialogues.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("分镜台词速览（点任意一句改单镜）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                Spacer()
                            }
                            ForEach(Array(shotDialogues.prefix(12).enumerated()), id: \.element.shot.id) { _, item in
                                Button {
                                    LunaHaptics.selection()
                                    focusedShotScriptTarget = FocusedShotScriptTarget(
                                        projectId: project.projectId,
                                        segmentId: item.segmentId,
                                        shot: item.shot
                                    )
                                } label: {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(item.shot.speaker?.isEmpty == false ? "\(item.shot.speaker!)：" : "\(item.shot.displayName)：")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(LunaColors.accent)
                                        inlineScriptText(item.dialogue)
                                            .font(.caption2)
                                            .foregroundStyle(LunaColors.primaryText)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if let badge = item.shot.effectiveStaleBadge {
                                            Text(badge)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(LunaColors.warning)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(LunaColors.warning.opacity(0.14), in: Capsule())
                                        }
                                        Image(systemName: "pencil")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(LunaColors.tertiaryText)
                                            .padding(.top, 2)
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(LunaColors.surfaceSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else {
                    Text(script.displaySummary)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(3)
                }

                HStack(spacing: 12) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isScriptCardExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isScriptCardExpanded ? "收起文案" : "展开全文与台词")
                                .font(.caption.weight(.semibold))
                            Image(systemName: isScriptCardExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(LunaColors.accent)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        LunaHaptics.selection()
                        let copyPayload = script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? script.displaySummary : script.content
                        LunaClipboard.copy(copyPayload)
                        showToast("已复制文案全文")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaHaptics.selection()
                        focusedScriptTarget = FocusedScriptTarget(
                            projectId: project.projectId,
                            scripts: project.scripts,
                            initialScriptId: script.id,
                            segments: project.segments
                        )
                    } label: {
                        Label("全屏看剧本", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        } else if !shotDialogues.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("01 文案 / 分镜台词", systemImage: "doc.text")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LunaColors.accent)
                    Spacer()
                    Button {
                        LunaHaptics.selection()
                        composerText = "修改文案台词："
                        isComposerFocused = true
                        showToast("已填入底部指令条")
                    } label: {
                        Label("改文案", systemImage: "pencil")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LunaColors.accentSoft, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                let shown = isScriptCardExpanded ? shotDialogues : Array(shotDialogues.prefix(2))
                ForEach(Array(shown.enumerated()), id: \.element.shot.id) { _, item in
                    Button {
                        LunaHaptics.selection()
                        focusedShotScriptTarget = FocusedShotScriptTarget(
                            projectId: project.projectId,
                            segmentId: item.segmentId,
                            shot: item.shot
                        )
                    } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Text(item.shot.speaker?.isEmpty == false ? "\(item.shot.speaker!)：" : "\(item.shot.displayName)：")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.secondaryText)
                            inlineScriptText(item.dialogue)
                                .font(.caption2)
                                .foregroundStyle(LunaColors.primaryText)
                                .lineLimit(isScriptCardExpanded ? nil : 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let badge = item.shot.effectiveStaleBadge {
                                Text(badge)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(LunaColors.warning)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(LunaColors.warning.opacity(0.14), in: Capsule())
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if shotDialogues.count > 2 {
                    Button(isScriptCardExpanded ? "收起台词" : "展开全部 \(shotDialogues.count) 条台词") {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) { isScriptCardExpanded.toggle() }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        } else if isScriptStage {
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.clock")
                    .font(.system(size: 18))
                    .foregroundStyle(LunaColors.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("01 文案 / 剧本 · 等待生成文案")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text("在下方说出故事主题，写好文案后会第一时间展示在这里。")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                Spacer(minLength: 4)
                Button {
                    LunaHaptics.selection()
                    composerText = "帮我写一版短视频文案："
                    isComposerFocused = true
                    showToast("已填入底部指令条")
                } label: {
                    Text("写文案")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accentSoft, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
            .padding(.horizontal, 14)
        }
    }

    private func castingSection(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("人物定妆候选")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                if project.castOptions.count > 1 {
                    Text("共 \(project.castOptions.count) 套 · 左右滑动点选")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                } else {
                    Text("点选锁定")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                if project.effectiveStaleShotCount > 0 {
                    Text("有 \(project.effectiveStaleShotCount) 镜文案已更新")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(LunaColors.warning.opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(project.castOptions) { option in
                        let isSubmitting = selectingCastId == option.id
                        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        Button {
                            selectCastOption(
                                project: project,
                                castId: option.id,
                                label: option.label,
                                assetPath: option.effectiveMediaRef
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .topTrailing) {
                                    if let ref = option.effectiveMediaRef {
                                        LunaVideoAssetImageView(
                                            projectId: project.projectId,
                                            assetRef: ref,
                                            aspectRatio: 3.0 / 4.0,
                                            cornerRadius: 10,
                                            allowsRetryButton: false,
                                            refreshNonce: mediaRefreshNonce
                                        )
                                        .id("\(project.projectId)|\(ref)|\(mediaRefreshNonce)")
                                        .allowsHitTesting(false)
                                    } else {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(LunaColors.surfaceRecessed)
                                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                                            .overlay {
                                                Image(systemName: "person.crop.rectangle")
                                                    .font(.system(size: 24))
                                                    .foregroundStyle(LunaColors.tertiaryText)
                                            }
                                            .allowsHitTesting(false)
                                    }

                                    if isSubmitting {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .tint(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color.black.opacity(0.62), in: Capsule())
                                            .padding(6)
                                    } else if option.selected {
                                        HStack(spacing: 3) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9.5, weight: .bold))
                                            Text("已选")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(LunaColors.success, in: Capsule())
                                        .padding(6)
                                    }
                                }

                                HStack(spacing: 5) {
                                    Image(systemName: option.selected ? "checkmark.circle.fill" : "circle")
                                        .font(.caption)
                                        .foregroundStyle(option.selected ? LunaColors.success : LunaColors.tertiaryText)
                                    Text(option.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                            .frame(width: 148)
                            .padding(8)
                            .background(
                                option.selected ? LunaColors.success.opacity(0.08) : LunaColors.surfaceElevated,
                                in: cardShape
                            )
                            .overlay(
                                cardShape
                                    .strokeBorder(option.selected ? LunaColors.success : LunaColors.separator, lineWidth: option.selected ? 1.6 : 0.6)
                            )
                            .contentShape(cardShape)
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                        .disabled(selectingCastId != nil)
                        .accessibilityLabel("\(option.label)，\(option.selected ? "已选中" : "点按选择这套人物造型")")
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .automatic))
        }
    }

    private func selectCastOption(
        project: LunaVideoProjectSnapshot,
        castId: String,
        label: String,
        assetPath: String?
    ) {
        guard selectingCastId == nil else { return }
        LunaHaptics.selection()
        selectingCastId = castId
        let previousSnapshot = projectStore.applyOptimisticCastSelection(projectId: project.projectId, castId: castId)
        let action = LunaVideoActionPayload(
            projectId: project.projectId,
            action: .selectCast,
            assetPath: assetPath,
            castOptionId: castId
        )
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: action
        )
        Task { @MainActor in
            defer { selectingCastId = nil }
            let ok = await onSendCommand("就用「\(label)」这套人物造型，继续出首尾帧", [], ctx)
            if ok {
                LunaHaptics.success()
                showToast("已锁定造型「\(label)」")
                await projectStore.refresh(threadId: threadId, force: true)
            } else {
                if let previousSnapshot {
                    projectStore.restoreProjectSnapshot(previousSnapshot)
                }
                showToast("切换造型没发出去，请再点一次重试")
            }
        }
    }

    private func segmentStoryboardWall(project: LunaVideoProjectSnapshot, segment: LunaVideoSegmentItem) -> some View {
        let segmentStaleCount = segment.shots.filter(\.isStale).count
        return VStack(alignment: .leading, spacing: 14) {
            if let finalRef = segment.effectiveFinalVideo {
                Button {
                    LunaHaptics.light()
                    activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: finalRef, title: segment.displayName)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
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
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(segmentStaleCount > 0 ? LunaColors.warning : LunaColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
            }

            // 若该段已有背景音乐设定或成片，提供一键换背景音乐胶囊（优先使用后端 bgm.availableStyles）
            if segment.effectiveFinalVideo != nil || segment.bgmStyle != nil || project.bgm != nil {
                let bgmChoices: [String] = {
                    let fromApi = project.bgm?.availableStyles.map(\.label) ?? []
                    return fromApi.isEmpty ? ["保持原声", "国风燃", "轻快搞笑", "大气史诗"] : fromApi
                }()
                VStack(alignment: .leading, spacing: 8) {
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
                                        .overlay(Capsule().strokeBorder(isSelected ? .clear : LunaColors.separator, lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
            }

            // 分镜首尾帧画布墙
            ForEach(segment.shots) { shot in
                VStack(alignment: .leading, spacing: 8) {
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
                        if let clipRef = shot.effectiveClip {
                            Button {
                                LunaHaptics.light()
                                activeVideoPlayTarget = VideoPlayTarget(projectId: project.projectId, mediaRef: clipRef, title: shot.displayName)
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
                        } else if shot.isApproved && !shot.isStale {
                            Text("已确认")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LunaColors.success)
                        }
                    }

                    // 单镜台词与画面摘要条（点击直接进入双轨改文案 + 红绿 Diff）
                    if (shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) || shot.effectiveVisualSummary != nil {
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
                                            Text("\(spk)：")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(LunaColors.accent)
                                        }
                                        inlineScriptText(dlg)
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.primaryText)
                                            .lineLimit(2)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                if let summary = shot.effectiveVisualSummary {
                                    Text("画面：\(summary)")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .lineLimit(1)
                                }
                                if shot.canShowScriptDiff {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.left.arrow.right")
                                            .font(.system(size: 9.5, weight: .semibold))
                                        Text("已改版 · 点此看红绿对比或退回上一版")
                                            .font(.caption2.weight(.medium))
                                    }
                                    .foregroundStyle(LunaColors.success)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(LunaColors.surfaceRecessed.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 10) {
                        frameCard(projectId: project.projectId, shot: shot, role: "start", title: "首帧", ref: shot.effectiveStartFrame, backup: shot.effectiveStartBackup)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                        frameCard(projectId: project.projectId, shot: shot, role: "end", title: "尾帧", ref: shot.effectiveEndFrame, backup: shot.effectiveEndBackup)
                    }
                }
                .padding(12)
                .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(shot.isStale ? LunaColors.warning.opacity(0.65) : LunaColors.separator, lineWidth: shot.isStale ? 1.2 : 0.6)
                )
                .padding(.horizontal, 14)
            }
        }
    }

    @ViewBuilder
    private func frameCard(projectId: String, shot: LunaVideoShotItem, role: String, title: String, ref: String?, backup: String?) -> some View {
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

    private var emptyCanvasGuide: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "film.stack.fill")
                .font(.system(size: 36))
                .foregroundStyle(LunaColors.accent)
                .padding(16)
                .background(LunaColors.accentSoft, in: Circle())
            Text("视频工坊已就绪")
                .font(.headline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(projectStore.lastLoadError ?? (boardDisplayMode != nil
                ? "当前还没有进行中的视频项目。你可以直接在下方说出想拍的故事，或切回列表查看其他任务。"
                : "当前还没有进行中的视频项目。你可以直接在下方说出想拍的故事，或先返回聊天继续其他工作。"))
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

    // MARK: 底部浮层：真关卡放行 + 3.5 秒真可取消缓冲 + 极简指令条

    private var bottomOverlayDock: some View {
        VStack(spacing: 8) {
            if let pending = pendingHighCostAction {
                HStack(spacing: 10) {
                    Text("\(Int(ceil(pending.secondsLeft))) 秒后\(pending.label)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        let act = pending
                        cancelHighCostCountdown()
                        Task { @MainActor in
                            isSending = true
                            defer { isSending = false }
                            let ok = await onSendCommand(act.message, [], act.context)
                            showToast(ok ? "已通知开始执行" : "发送没成功，请稍后重试")
                        }
                    } label: {
                        Text("立即开始")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaHaptics.selection()
                        cancelHighCostCountdown()
                        showToast("已取消，未消耗任何额度")
                    } label: {
                        Text("取消")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LunaColors.warning)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.16), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let project = activeProject, project.isWaitingApproval {
                let labels = project.gateActionLabels
                HStack(spacing: 10) {
                    Button {
                        guard canTriggerGateAction else { return }
                        LunaHaptics.light()
                        let action = LunaVideoActionPayload(projectId: project.projectId, action: .approveGate)
                        let ctx = LunaVideoClientContextBuilder.build(preferences: creativeParams, executionMode: executionMode, action: action)
                        if labels.isHighCost {
                            startHighCostCountdown(label: "开始拍片", message: labels.primary, context: ctx)
                        } else {
                            Task { @MainActor in
                                isSending = true
                                defer { isSending = false }
                                let ok = await onSendCommand(labels.primary, [], ctx)
                                showToast(ok ? "已放行进入下一步" : "发送没成功，请稍后重试")
                            }
                        }
                    } label: {
                        Text(labels.primary)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(canTriggerGateAction ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                    .disabled(!canTriggerGateAction)

                    Button {
                        LunaHaptics.selection()
                        isComposerFocused = true
                        showToast("点上方任意画面即可单独微调，或在下方直接说")
                    } label: {
                        Text(labels.secondary)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(LunaColors.surfaceElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                }
                .padding(.horizontal, 14)
            }

            // 底部极简指令条
            HStack(alignment: .bottom, spacing: 8) {
                TextField("给 \(botDisplayName) 补充文案、画面或配乐要求…", text: $composerText, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.subheadline)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isComposerFocused ? LunaColors.accent.opacity(0.6) : LunaColors.separator, lineWidth: isComposerFocused ? 0.9 : 0.6)
                    )

                Button(action: sendComposerDraft) {
                    Group {
                        if isSending {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(canSendComposer ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.92))
                .disabled(!canSendComposer)
                .accessibilityLabel("发送要求")
                #if os(macOS)
                .keyboardShortcut(.return, modifiers: .command)
                #endif
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .padding(.top, 4)
        }
        .background(LunaColors.surfacePrimary.opacity(0.96))
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Divider().overlay(LunaColors.separator) }
    }

    private func sendComposerDraft() {
        let text = LunaVideoStudioComposerPolicy.trimmedDraft(composerText)
        guard !text.isEmpty, !isSending else { return }
        LunaHaptics.light()
        isComposerFocused = false
        isSending = true
        let ctx = LunaVideoClientContextBuilder.build(
            preferences: creativeParams,
            executionMode: executionMode,
            action: nil
        )
        Task { @MainActor in
            defer { isSending = false }
            let ok = await onSendCommand(text, [], ctx)
            if ok {
                composerText = ""
                showToast("已发送给 \(botDisplayName)")
            } else {
                showToast("没发出去，请稍后重试")
            }
        }
    }

    private func startHighCostCountdown(label: String, message: String, context: [String: Any]?) {
        highCostCountdownTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            pendingHighCostAction = PendingHighCostAction(label: label, message: message, context: context, secondsLeft: 3.5)
        }
        highCostCountdownTask = Task {
            var remaining = 3.5
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                remaining = max(0, remaining - 0.5)
                pendingHighCostAction?.secondsLeft = remaining
            }
            guard !Task.isCancelled, let act = pendingHighCostAction else { return }
            pendingHighCostAction = nil
            let ok = await onSendCommand(act.message, [], act.context)
            showToast(ok ? "已通知开始拍片" : "发送没成功，请稍后重试")
        }
    }

    private func cancelHighCostCountdown() {
        highCostCountdownTask?.cancel()
        highCostCountdownTask = nil
        withAnimation(.easeOut(duration: 0.18)) {
            pendingHighCostAction = nil
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }
}
