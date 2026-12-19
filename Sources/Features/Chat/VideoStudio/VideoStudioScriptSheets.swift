import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif


// MARK: - 7. 文案 / 剧本原生详情与改文案 Sheet（供分镜墙与 xyflow 文案节点共用，严格壳原画网分离）

func inlineScriptText(_ raw: String) -> Text {
    let cleaned = LunaMarkdownView.simplifyLocalFileLinks(raw)
    if let attr = InlineMarkdownCache.shared.attributedString(for: cleaned, highlightStatusKeywords: false) {
        return Text(attr)
    }
    return Text(InlineMarkdownCache.stripResidualMarkers(cleaned))
}

struct LunaVideoScriptDetailSheet: View {
    let projectId: String
    let scripts: [LunaVideoScriptItem]
    let initialScriptId: String?
    let segments: [LunaVideoSegmentItem]
    let canDirectSave: Bool
    let onSelectShot: (_ segmentId: String, _ shot: LunaVideoShotItem) -> Void
    let onEditScript: (_ script: LunaVideoScriptItem?, _ instruction: String) -> Void
    let onPrefillComposer: (_ script: LunaVideoScriptItem?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedScriptId: String?
    @State private var editNote: String = ""
    @State private var didCopyScript = false
    @State private var showFullRawScript: Bool

    init(
        projectId: String,
        scripts: [LunaVideoScriptItem],
        initialScriptId: String?,
        segments: [LunaVideoSegmentItem],
        canDirectSave: Bool,
        onSelectShot: @escaping (_ segmentId: String, _ shot: LunaVideoShotItem) -> Void,
        onEditScript: @escaping (_ script: LunaVideoScriptItem?, _ instruction: String) -> Void,
        onPrefillComposer: @escaping (_ script: LunaVideoScriptItem?) -> Void
    ) {
        self.projectId = projectId
        self.scripts = scripts
        self.initialScriptId = initialScriptId
        self.segments = segments
        self.canDirectSave = canDirectSave
        self.onSelectShot = onSelectShot
        self.onEditScript = onEditScript
        self.onPrefillComposer = onPrefillComposer
        self._selectedScriptId = State(initialValue: initialScriptId ?? scripts.first?.id)
        let hasShots = segments.contains { !$0.shots.isEmpty }
        self._showFullRawScript = State(initialValue: !hasShots)
    }

    private var currentScript: LunaVideoScriptItem? {
        if let id = selectedScriptId, let hit = scripts.first(where: { $0.id == id }) {
            return hit
        }
        return scripts.first
    }

    private var shotCards: [(segmentId: String, segmentName: String, shot: LunaVideoShotItem)] {
        segments.flatMap { seg in
            seg.shots.map { shot in
                (seg.id, seg.displayName, shot)
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if scripts.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(scripts) { item in
                                let active = item.id == currentScript?.id
                                Button {
                                    LunaHaptics.selection()
                                    selectedScriptId = item.id
                                } label: {
                                    Text(item.title)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? .white : LunaColors.primaryText)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                        .overlay(Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    Divider().overlay(LunaColors.separator)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // 分镜台词卡片流（一镜一卡，点击直接进入单镜双轨改文案）
                        if !shotCards.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("分镜台词卡片（\(shotCards.count) 镜）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                    Spacer()
                                    Text(canDirectSave ? "点任意镜可手改或让助手改" : "点任意镜可让助手改单镜")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                ForEach(shotCards, id: \.shot.id) { item in
                                    Button {
                                        LunaHaptics.selection()
                                        onSelectShot(item.segmentId, item.shot)
                                    } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            if let startRef = item.shot.effectiveStartFrame {
                                                LunaVideoAssetImageView(
                                                    projectId: projectId,
                                                    assetRef: startRef,
                                                    aspectRatio: 9.0 / 16.0,
                                                    cornerRadius: 8,
                                                    allowsRetryButton: false
                                                )
                                                .id("\(projectId)|\(startRef)")
                                                .allowsHitTesting(false)
                                                .frame(width: 40)
                                            }
                                            VStack(alignment: .leading, spacing: 5) {
                                                HStack(spacing: 6) {
                                                    Text("\(item.segmentName) · \(item.shot.displayName)")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(LunaColors.accent)
                                                        .lineLimit(1)
                                                    Spacer(minLength: 4)
                                                    if let dur = item.shot.durationSec, dur > 0 {
                                                        Text(String(format: "%.0fs", dur))
                                                            .font(.caption2)
                                                            .foregroundStyle(LunaColors.tertiaryText)
                                                    }
                                                    if let staleBadge = item.shot.effectiveStaleBadge {
                                                        Text(staleBadge)
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(LunaColors.warning)
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 2)
                                                            .background(LunaColors.warning.opacity(0.14), in: Capsule())
                                                    }
                                                    Image(systemName: "chevron.right")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(LunaColors.tertiaryText)
                                                }
                                                if let dlg = item.shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines), !dlg.isEmpty {
                                                    HStack(alignment: .top, spacing: 4) {
                                                        if let speaker = item.shot.speaker, !speaker.isEmpty {
                                                            Text("\(speaker)：")
                                                                .font(.caption.weight(.semibold))
                                                                .foregroundStyle(LunaColors.primaryText)
                                                        }
                                                        inlineScriptText(dlg)
                                                            .font(.caption)
                                                            .foregroundStyle(LunaColors.primaryText)
                                                            .frame(maxWidth: .infinity, alignment: .leading)
                                                    }
                                                } else {
                                                    Text("暂无台词，点此补充")
                                                        .font(.caption2)
                                                        .foregroundStyle(LunaColors.tertiaryText)
                                                }
                                                if let summary = item.shot.effectiveVisualSummary {
                                                    Text("画面：\(summary)")
                                                        .font(.caption2)
                                                        .foregroundStyle(LunaColors.secondaryText)
                                                        .lineLimit(2)
                                                }
                                                if item.shot.canShowScriptDiff {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: "arrow.left.arrow.right")
                                                            .font(.caption2.weight(.semibold))
                                                        Text("有上一版对比 · 点此查看或一键退回")
                                                            .font(.caption2.weight(.medium))
                                                    }
                                                    .foregroundStyle(LunaColors.success)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(11)
                                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(item.shot.isStale ? LunaColors.warning.opacity(0.6) : LunaColors.separator, lineWidth: item.shot.isStale ? 1.0 : 0.5)
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // 完整原稿区（可展开阅读，解决截断焦虑）
                        if let script = currentScript {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center, spacing: 8) {
                                    Button {
                                        LunaHaptics.selection()
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showFullRawScript.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text(shotCards.isEmpty ? script.title : "查看完整原稿（\(script.title)）")
                                                .font(shotCards.isEmpty ? .headline.weight(.semibold) : .subheadline.weight(.semibold))
                                                .foregroundStyle(LunaColors.primaryText)
                                                .lineLimit(1)
                                            if !shotCards.isEmpty {
                                                Image(systemName: showFullRawScript ? "chevron.up" : "chevron.down")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(LunaColors.secondaryText)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer(minLength: 8)
                                    LunaCopyActionButton(
                                        "复制全文",
                                        copiedTitle: "已复制",
                                        tint: LunaColors.accent,
                                        background: LunaColors.accentSoft,
                                        font: .caption2.weight(.semibold),
                                        payload: {
                                            script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? script.displaySummary : script.content
                                        }
                                    )
                                }
                                if showFullRawScript {
                                    if !script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        LunaMarkdownView(text: script.content, isUser: false)
                                            .equatable()
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(14)
                                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                        if script.truncated {
                                            Text("原稿已展示前 \(script.content.count) 字（全文共 \(script.totalLength) 字，上方分镜卡片已完整拆出每一镜）")
                                                .font(.caption2)
                                                .foregroundStyle(LunaColors.tertiaryText)
                                        }
                                    } else {
                                        Text(script.displaySummary)
                                            .font(.subheadline)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            #if os(macOS)
                                            .textSelection(.enabled)
                                            #endif
                                            .padding(12)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                }
                            }
                        } else if shotCards.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "doc.badge.clock")
                                    .font(.title)
                                    .foregroundStyle(LunaColors.accent)
                                Text("等待生成文案")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Text("在下方直接告诉我想拍的主题或修改要求，我会先产出完整文案与分镜。")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 36)
                    .geometryGroup()
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.visible)

                Divider().overlay(LunaColors.separator)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("整体修改文案要求")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Button("带回底部指令条") {
                            LunaHaptics.selection()
                            onPrefillComposer(currentScript)
                            dismiss()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 8) {
                        TextField("例如：开头更有冲击力，台词更口语化…", text: $editNote, axis: .vertical)
                            .lineLimit(1...3)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        let canEdit = LunaVideoStudioComposerPolicy.canSendScriptEdit(note: editNote)
                        Button {
                            let clean = LunaVideoStudioComposerPolicy.trimmedDraft(editNote)
                            guard !clean.isEmpty else { return }
                            LunaHaptics.light()
                            onEditScript(currentScript, clean)
                            dismiss()
                        } label: {
                            Text("发送改文案")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(canEdit ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .disabled(!canEdit)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(LunaColors.surfacePrimary)
            }
            .background(LunaColors.background)
            .navigationTitle("01 文案 / 剧本")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 540)
        #endif
    }
}

// MARK: - 8. 纵向红绿 Inline Diff 卡片（适配手机竖屏）

struct LunaScriptVerticalDiffCard: View {
    let fieldLabel: String
    let beforeText: String
    let afterText: String

    private var diffPair: (beforeSpans: [LunaScriptDiffSpan], afterSpans: [LunaScriptDiffSpan]) {
        LunaScriptInlineDiffEngine.diffSpans(before: beforeText, after: afterText)
    }

    var body: some View {
        let pair = diffPair
        VStack(alignment: .leading, spacing: 6) {
            Text(fieldLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(LunaColors.secondaryText)

            // 旧版红删行
            HStack(alignment: .top, spacing: 6) {
                Rectangle()
                    .fill(LunaColors.danger)
                    .frame(width: 3)
                    .clipShape(Capsule())
                Text("−")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.danger)
                renderedSpans(pair.beforeSpans, highlightColor: LunaColors.danger, isRemoval: true)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(LunaColors.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            // 新版绿增行
            HStack(alignment: .top, spacing: 6) {
                Rectangle()
                    .fill(LunaColors.success)
                    .frame(width: 3)
                    .clipShape(Capsule())
                Text("+")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LunaColors.success)
                renderedSpans(pair.afterSpans, highlightColor: LunaColors.success, isRemoval: false)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(LunaColors.success.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func renderedSpans(_ spans: [LunaScriptDiffSpan], highlightColor: Color, isRemoval: Bool) -> Text {
        if spans.isEmpty {
            return Text("（空）").foregroundStyle(LunaColors.tertiaryText)
        }
        return spans.reduce(Text("")) { acc, span in
            let seg: Text
            switch span.kind {
            case .unchanged:
                seg = Text(span.text)
                    .foregroundStyle(LunaColors.secondaryText)
            case .removed:
                seg = Text(span.text)
                    .foregroundStyle(highlightColor)
                    .bold()
                    .strikethrough(true, color: highlightColor)
            case .added:
                seg = Text(span.text)
                    .foregroundStyle(highlightColor)
                    .bold()
            }
            return acc + seg
        }
    }
}

// MARK: - 9. 单镜双轨改文案 Sheet（手改秒存 + 4 个快捷胶囊 AI 定向改单镜 + 纵向红绿 Diff + 一键回退）

enum LunaVideoShotQuickPreset: String, CaseIterable, Identifiable, Sendable {
    case conversational = "更口语"
    case concise = "更精炼"
    case emotional = "加情绪"
    case visual = "改镜头画面"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .conversational: return "bubble.left.fill"
        case .concise: return "scissors"
        case .emotional: return "flame.fill"
        case .visual: return "camera.viewfinder"
        }
    }

    var instructionText: String {
        switch self {
        case .conversational: return "把这一镜的台词改得更口语自然、好上口"
        case .concise: return "把这一镜的台词改得更精炼有力，控制时长不拖沓"
        case .emotional: return "给这一镜的台词增加情绪张力和记忆点"
        case .visual: return "优化这一镜的画面描述和镜头动作，让画面更有冲击力"
        }
    }
}

struct LunaVideoShotScriptEditSheet: View {
    let projectId: String
    let segmentId: String?
    let shot: LunaVideoShotItem
    let canDirectSave: Bool
    let onSendAIShotEdit: (_ instruction: String, _ preset: String?) -> Void
    let onToast: (_ message: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentShot: LunaVideoShotItem
    @State private var draftDialogue: String
    @State private var draftSpeaker: String
    @State private var draftTitle: String
    @State private var draftVisualPrompt: String
    @State private var isVisualExpanded: Bool
    @State private var aiCustomInstruction: String = ""
    @State private var isSaving = false
    @State private var isReverting = false
    @State private var hideDiffBanner = false
    @State private var inlineError: String? = nil
    @State private var lastFailedOperation: FailedOp? = nil

    private enum FailedOp {
        case save
        case revert
    }

    init(
        projectId: String,
        segmentId: String?,
        shot: LunaVideoShotItem,
        canDirectSave: Bool,
        onSendAIShotEdit: @escaping (_ instruction: String, _ preset: String?) -> Void,
        onToast: @escaping (_ message: String) -> Void
    ) {
        self.projectId = projectId
        self.segmentId = segmentId
        self.shot = shot
        self.canDirectSave = canDirectSave
        self.onSendAIShotEdit = onSendAIShotEdit
        self.onToast = onToast
        self._currentShot = State(initialValue: shot)
        self._draftDialogue = State(initialValue: shot.dialogue ?? "")
        self._draftSpeaker = State(initialValue: shot.speaker ?? "")
        self._draftTitle = State(initialValue: shot.editableTitle)
        self._draftVisualPrompt = State(initialValue: shot.visualPrompt ?? "")
        self._isVisualExpanded = State(initialValue: false)
    }

    private var hasManualChanges: Bool {
        let origDialogue = (currentShot.dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let origSpeaker = (currentShot.speaker ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let origTitle = currentShot.editableTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let origVisual = (currentShot.visualPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return draftDialogue.trimmingCharacters(in: .whitespacesAndNewlines) != origDialogue
            || draftSpeaker.trimmingCharacters(in: .whitespacesAndNewlines) != origSpeaker
            || draftTitle.trimmingCharacters(in: .whitespacesAndNewlines) != origTitle
            || draftVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines) != origVisual
    }

    private var dialogueCharCount: Int {
        draftDialogue.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private var estimatedDurationSec: Double {
        LunaVideoShotItem.estimatedSpeechSeconds(for: draftDialogue)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部镜号 + 缩略图 + 当前受影响状态提示
                    HStack(alignment: .center, spacing: 10) {
                        if let startRef = currentShot.effectiveStartFrame {
                            LunaVideoAssetImageView(
                                projectId: projectId,
                                assetRef: startRef,
                                aspectRatio: 9.0 / 16.0,
                                cornerRadius: 8,
                                allowsRetryButton: false
                            )
                            .id("\(projectId)|\(startRef)")
                            .frame(width: 44)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(currentShot.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(2)
                                if let staleBadge = currentShot.effectiveStaleBadge {
                                    Text(staleBadge)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.warning)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(LunaColors.warning.opacity(0.15), in: Capsule())
                                }
                            }
                            Text(currentShot.isStale
                                 ? "改完后可一键只重跑受影响镜头，不会重跑整部片子。"
                                 : "只修改这一镜的台词与画面，不影响其他镜头。")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(currentShot.isStale ? LunaColors.warning.opacity(0.55) : LunaColors.separator, lineWidth: currentShot.isStale ? 1.0 : 0.6)
                    )

                    // 报错提示条（大白话 + 一键重试退路）
                    if let errorText = inlineError {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(LunaColors.danger)
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(LunaColors.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let op = lastFailedOperation {
                                Button("重试") {
                                    LunaHaptics.selection()
                                    switch op {
                                    case .save:
                                        Task { await performDirectSave() }
                                    case .revert:
                                        Task { await performRevert() }
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(LunaColors.danger, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.danger.opacity(0.35), lineWidth: 0.7))
                    }

                    // 纵向红绿 Inline Diff 对比与一键退回上一版
                    if currentShot.canShowScriptDiff && !hideDiffBanner {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("与上一版对比", systemImage: "arrow.left.arrow.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                Text("第 \(currentShot.scriptRevision) 版")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(LunaColors.secondaryText)
                            }

                            if let prevDlg = currentShot.previousDialogue, prevDlg != (currentShot.dialogue ?? "") {
                                LunaScriptVerticalDiffCard(
                                    fieldLabel: "台词变化",
                                    beforeText: prevDlg,
                                    afterText: currentShot.dialogue ?? ""
                                )
                            }
                            if let prevSpk = currentShot.previousSpeaker, prevSpk != (currentShot.speaker ?? "") {
                                LunaScriptVerticalDiffCard(
                                    fieldLabel: "说话人变化",
                                    beforeText: prevSpk,
                                    afterText: currentShot.speaker ?? ""
                                )
                            }
                            if let prevVis = currentShot.previousVisualPrompt, prevVis != (currentShot.visualPrompt ?? "") {
                                LunaScriptVerticalDiffCard(
                                    fieldLabel: "画面描述变化",
                                    beforeText: prevVis,
                                    afterText: currentShot.visualPrompt ?? ""
                                )
                            }

                            HStack(spacing: 10) {
                                Button {
                                    LunaHaptics.selection()
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        hideDiffBanner = true
                                    }
                                } label: {
                                    Text("采用当前版")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(LunaColors.success, in: Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                if canDirectSave {
                                    Button {
                                        LunaHaptics.light()
                                        Task { await performRevert() }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if isReverting {
                                                ProgressView().controlSize(.mini)
                                            } else {
                                                Image(systemName: "arrow.uturn.backward")
                                                    .font(.caption2.weight(.semibold))
                                            }
                                            Text(isReverting ? "正在退回…" : "退回上一版")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .foregroundStyle(LunaColors.primaryText)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(LunaColors.surfacePrimary, in: Capsule())
                                        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.8))
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isReverting || isSaving)
                                }
                            }
                        }
                        .padding(12)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.7))
                    }

                    // 轨道 ①：直接手改秒存（仅当服务端支持 scriptEdit 时开放编辑，否则优雅降级为只读展示）
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(canDirectSave ? "直接手改这一镜（保存立刻生效）" : "本镜文案内容")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            if dialogueCharCount > 0 {
                                let isLong = estimatedDurationSec > 6.0
                                Text("\(dialogueCharCount) 字 · 约 \(String(format: "%.1f", estimatedDurationSec)) 秒")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(isLong ? LunaColors.warning : LunaColors.secondaryText)
                            }
                        }

                        if canDirectSave {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("台词")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                TextEditor(text: $draftDialogue)
                                    .font(.subheadline)
                                    .frame(minHeight: 84, maxHeight: 150)
                                    .padding(8)
                                    .scrollContentBackground(.hidden)
                                    .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                if estimatedDurationSec > 6.0 {
                                    Text("台词偏长，单镜建议控制在 25 字（约 6 秒）以内更紧凑")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.warning)
                                }
                            }

                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("说话人")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                    TextField("例如：旁白 / 主角", text: $draftSpeaker)
                                        .font(.subheadline)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("本镜标题")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                    TextField("简短标题", text: $draftTitle)
                                        .font(.subheadline)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                }
                            }

                            // 画面描述折叠区（遵循渐进式披露，避免首屏过载）
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    LunaHaptics.selection()
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        isVisualExpanded.toggle()
                                    }
                                } label: {
                                    HStack {
                                        Text("画面描述（改此处会提示重绘本镜首尾帧）")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(LunaColors.secondaryText)
                                        Spacer()
                                        Image(systemName: isVisualExpanded ? "chevron.up" : "chevron.down")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(LunaColors.tertiaryText)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isVisualExpanded {
                                    TextEditor(text: $draftVisualPrompt)
                                        .font(.caption)
                                        .frame(minHeight: 76, maxHeight: 140)
                                        .padding(8)
                                        .scrollContentBackground(.hidden)
                                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                                } else if !draftVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(draftVisualPrompt)
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .lineLimit(2)
                                }
                            }

                            Button {
                                LunaHaptics.light()
                                Task { await performDirectSave() }
                            } label: {
                                HStack(spacing: 6) {
                                    if isSaving {
                                        ProgressView().controlSize(.mini).tint(.white)
                                    }
                                    Text(isSaving ? "正在保存…" : "保存本镜修改")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(hasManualChanges && !isSaving ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                            .disabled(!hasManualChanges || isSaving || isReverting)
                        } else {
                            // 旧版后端优雅降级：展示只读内容，引导使用下方让助手改这一镜
                            VStack(alignment: .leading, spacing: 6) {
                                if !draftDialogue.isEmpty {
                                    Text((draftSpeaker.isEmpty ? "" : "\(draftSpeaker)：") + draftDialogue)
                                        .font(.subheadline)
                                        .foregroundStyle(LunaColors.primaryText)
                                }
                                if !draftVisualPrompt.isEmpty {
                                    Text("画面：\(draftVisualPrompt)")
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                Text("当前电脑端暂未开启手改秒存，可直接点下方让助手定向改这一镜。")
                                    .font(.caption2)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(12)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))

                    // 轨道 ②：让助手定向只改这一镜（4 个快捷胶囊 + 自定义一句话）
                    VStack(alignment: .leading, spacing: 10) {
                        Text("让助手定向改这一镜（不碰其他镜头）")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LunaColors.primaryText)

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(LunaUIConfigStore.shared.current.quickPresets.videoShotEdits) { preset in
                                Button {
                                    LunaHaptics.light()
                                    onSendAIShotEdit(preset.instruction, preset.title)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: preset.symbolName)
                                            .font(.caption.weight(.semibold))
                                        Text(preset.title)
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(LunaColors.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(LunaColors.accentSoft, in: Capsule())
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("或者直接说怎么改这一镜…", text: $aiCustomInstruction, axis: .vertical)
                                .lineLimit(1...3)
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))

                            let canSendAI = LunaVideoStudioComposerPolicy.canSendScriptEdit(note: aiCustomInstruction)
                            Button {
                                let clean = LunaVideoStudioComposerPolicy.trimmedDraft(aiCustomInstruction)
                                guard !clean.isEmpty else { return }
                                LunaHaptics.light()
                                onSendAIShotEdit(clean, nil)
                                dismiss()
                            } label: {
                                Text("改这一镜")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(canSendAI ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            .disabled(!canSendAI)
                        }
                    }
                    .padding(12)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .geometryGroup()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LunaColors.background)
            .navigationTitle("单镜改文案")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if canDirectSave {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSaving ? "保存中…" : "保存") {
                            Task { await performDirectSave() }
                        }
                        .disabled(!hasManualChanges || isSaving || isReverting)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 560)
        #endif
    }

    private func performDirectSave() async {
        guard canDirectSave, hasManualChanges, !isSaving else { return }
        isSaving = true
        inlineError = nil
        lastFailedOperation = nil
        defer { isSaving = false }

        var patch = LunaVideoShotScriptPatchRequest(source: "manual")
        let trimmedDialogue = draftDialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origDialogue = (currentShot.dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDialogue != origDialogue { patch.dialogue = trimmedDialogue }

        let trimmedSpeaker = draftSpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let origSpeaker = (currentShot.speaker ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSpeaker != origSpeaker { patch.speaker = trimmedSpeaker }

        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let origTitle = currentShot.editableTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle != origTitle { patch.title = trimmedTitle }

        let trimmedVisual = draftVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let origVisual = (currentShot.visualPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedVisual != origVisual { patch.visualPrompt = trimmedVisual }

        do {
            let res = try await LunaVideoProjectStore.shared.patchShotScript(
                projectId: projectId,
                shotId: currentShot.id,
                payload: patch
            )
            if let updated = res.shot {
                let merged = currentShot.merged(with: updated)
                currentShot = merged
                draftDialogue = merged.dialogue ?? ""
                draftSpeaker = merged.speaker ?? ""
                draftTitle = merged.editableTitle
                draftVisualPrompt = merged.visualPrompt ?? ""
                hideDiffBanner = false
            }
            if res.changed {
                onToast(currentShot.isStale ? "已保存本镜文案，可按需只重跑受影响镜头" : "已保存本镜文案")
            } else {
                onToast("内容未变化，无需重复保存")
            }
        } catch {
            inlineError = APIClient.friendlyErrorMessage(error, fallback: "操作未能完成，请稍后重试。")
            lastFailedOperation = .save
        }
    }

    private func performRevert() async {
        guard canDirectSave, !isReverting else { return }
        isReverting = true
        inlineError = nil
        lastFailedOperation = nil
        defer { isReverting = false }

        do {
            let res = try await LunaVideoProjectStore.shared.revertShotScript(
                projectId: projectId,
                shotId: currentShot.id
            )
            if let reverted = res.shot {
                let merged = currentShot.merged(with: reverted)
                currentShot = merged
                draftDialogue = merged.dialogue ?? ""
                draftSpeaker = merged.speaker ?? ""
                draftTitle = merged.editableTitle
                draftVisualPrompt = merged.visualPrompt ?? ""
                hideDiffBanner = false
            }
            onToast("已退回上一版文案")
        } catch {
            inlineError = APIClient.friendlyErrorMessage(error, fallback: "操作未能完成，请稍后重试。")
            lastFailedOperation = .revert
        }
    }
}
