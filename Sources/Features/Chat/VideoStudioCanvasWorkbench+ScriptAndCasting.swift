import LunaCore
import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension LunaVideoStudioCanvasView {
    @ViewBuilder
    func scriptSection(project: LunaVideoProjectSnapshot) -> some View {
        let shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)] = project.segments
            .flatMap { seg in
                seg.shots.compactMap { shot in
                    guard let d = shot.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !d.isEmpty else { return nil }
                    return (seg.id, shot, d)
                }
            }
        let isScriptStage = project
            .currentStageId == "script" || (project.castOptions.isEmpty && project.segments.isEmpty)

        if let script = project.scripts.first {
            primaryScriptCard(project: project, script: script, shotDialogues: shotDialogues)
        } else if !shotDialogues.isEmpty {
            dialogueOnlyScriptCard(project: project, shotDialogues: shotDialogues)
        } else if isScriptStage {
            waitingScriptCard
        }
    }

    private func primaryScriptCard(
        project: LunaVideoProjectSnapshot,
        script: LunaVideoScriptItem,
        shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            primaryScriptHeader(project: project, script: script)
            if isScriptCardExpanded {
                primaryScriptExpandedContent(project: project, script: script, shotDialogues: shotDialogues)
            } else {
                Text(script.displaySummary)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(3)
            }
            primaryScriptFooter(project: project, script: script)
        }
        .padding(12)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            LunaColors.separator,
            lineWidth: 0.6
        ))
        .padding(.horizontal, 14)
    }

    private func primaryScriptHeader(project: LunaVideoProjectSnapshot, script: LunaVideoScriptItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "doc.text.fill")
                .font(.subheadline.weight(.semibold))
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
    }

    @ViewBuilder
    private func primaryScriptExpandedContent(
        project: LunaVideoProjectSnapshot,
        script: LunaVideoScriptItem,
        shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)]
    ) -> some View {
        if !script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            LunaMarkdownView(text: script.content, isUser: false)
                .equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    LunaColors.surfaceRecessed.opacity(0.75),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                    LunaColors.separator.opacity(0.6),
                    lineWidth: 0.6
                ))
            if script.truncated {
                Text("已展示前 \(script.content.count) 字预览（全文共 \(script.totalLength) 字）")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.tertiaryText)
            }
        }
        if !shotDialogues.isEmpty {
            scriptDialoguePreviewList(project: project, shotDialogues: shotDialogues)
        }
    }

    private func scriptDialoguePreviewList(
        project: LunaVideoProjectSnapshot,
        shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("分镜台词速览（点任意一句改单镜）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
            }
            ForEach(Array(shotDialogues.prefix(12).enumerated()), id: \.element.shot.id) { _, item in
                scriptDialoguePreviewRow(projectId: project.projectId, item: item)
            }
        }
        .padding(10)
        .background(
            LunaColors.surfaceSecondary.opacity(0.6),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func scriptDialoguePreviewRow(
        projectId: String,
        item: (segmentId: String, shot: LunaVideoShotItem, dialogue: String)
    ) -> some View {
        Button {
            LunaHaptics.selection()
            focusedShotScriptTarget = FocusedShotScriptTarget(
                projectId: projectId,
                segmentId: item.segmentId,
                shot: item.shot
            )
        } label: {
            HStack(alignment: .top, spacing: 6) {
                Text(
                    item.shot.speaker?
                        .isEmpty == false ? "\(item.shot.speaker!)：" : "\(item.shot.displayName)："
                )
                .font(.caption2.weight(.semibold))
                .foregroundStyle(LunaColors.accent)
                inlineScriptText(item.dialogue)
                    .font(.caption2)
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let badge = item.shot.effectiveStaleBadge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(LunaColors.warning.opacity(0.14), in: Capsule())
                }
                Image(systemName: "pencil")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
                    .padding(.top, 2)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func primaryScriptFooter(project: LunaVideoProjectSnapshot, script: LunaVideoScriptItem) -> some View {
        HStack(spacing: 12) {
            Button {
                LunaHaptics.selection()
                withAnimation(.easeInOut(duration: 0.2)) { isScriptCardExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(isScriptCardExpanded ? "收起文案" : "展开全文与台词")
                        .font(.caption.weight(.semibold))
                    Image(systemName: isScriptCardExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(LunaColors.accent)
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                LunaHaptics.selection()
                let copyPayload = script.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? script
                    .displaySummary : script.content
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

    private func dialogueOnlyScriptCard(
        project: LunaVideoProjectSnapshot,
        shotDialogues: [(segmentId: String, shot: LunaVideoShotItem, dialogue: String)]
    ) -> some View {
        let shown = isScriptCardExpanded ? shotDialogues : Array(shotDialogues.prefix(2))
        return VStack(alignment: .leading, spacing: 8) {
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
            ForEach(Array(shown.enumerated()), id: \.element.shot.id) { _, item in
                dialogueOnlyRow(projectId: project.projectId, item: item)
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
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            LunaColors.separator,
            lineWidth: 0.6
        ))
        .padding(.horizontal, 14)
    }

    private func dialogueOnlyRow(
        projectId: String,
        item: (segmentId: String, shot: LunaVideoShotItem, dialogue: String)
    ) -> some View {
        Button {
            LunaHaptics.selection()
            focusedShotScriptTarget = FocusedShotScriptTarget(
                projectId: projectId,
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
                        .font(.caption2.weight(.semibold))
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

    private var waitingScriptCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.badge.clock")
                .font(.title3)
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
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            LunaColors.separator,
            lineWidth: 0.6
        ))
        .padding(.horizontal, 14)
    }

    func castingSection(project: LunaVideoProjectSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            castingSectionHeader(project: project)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(project.castOptions) { option in
                        castingOptionCard(project: project, option: option)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .automatic))
        }
    }

    private func castingSectionHeader(project: LunaVideoProjectSnapshot) -> some View {
        HStack(spacing: 8) {
            Text("人物定妆候选")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LunaColors.primaryText)
            Text(project.castOptions.count > 1 ? "共 \(project.castOptions.count) 套 · 左右滑动点选" : "点选锁定")
                .font(.caption2)
                .foregroundStyle(LunaColors.secondaryText)
            if project.effectiveStaleShotCount > 0 {
                Text("有 \(project.effectiveStaleShotCount) 镜文案已更新")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(LunaColors.warning.opacity(0.14), in: Capsule())
            }
            Spacer(minLength: 4)
            Button {
                LunaHaptics.selection()
                withAnimation(.easeInOut(duration: 0.2)) { viewMode = .lookbook }
            } label: {
                HStack(spacing: 3) {
                    Text("进入定妆").font(.caption2.weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .foregroundStyle(LunaColors.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(LunaColors.accentSoft, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
    }

    private func castingOptionCard(project: LunaVideoProjectSnapshot, option: LunaVideoCastOption) -> some View {
        let isSubmitting = selectingCastId == option.id
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            selectCastOption(
                project: project,
                castId: option.id,
                label: option.label,
                assetPath: option.effectiveMediaRef
            )
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                castingOptionThumbnail(projectId: project.projectId, option: option, isSubmitting: isSubmitting)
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
            .background(option.selected ? LunaColors.success.opacity(0.08) : LunaColors.surfaceElevated, in: cardShape)
            .overlay(cardShape.strokeBorder(
                option.selected ? LunaColors.success : LunaColors.separator,
                lineWidth: option.selected ? 1.6 : 0.6
            ))
            .contentShape(cardShape)
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
        .disabled(selectingCastId != nil)
        .accessibilityLabel("\(option.label)，\(option.selected ? "已选中" : "点按选择这套人物造型")")
    }

    private func castingOptionThumbnail(
        projectId: String,
        option: LunaVideoCastOption,
        isSubmitting: Bool
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            if let ref = option.effectiveMediaRef {
                LunaVideoAssetImageView(
                    projectId: projectId,
                    assetRef: ref,
                    aspectRatio: 3.0 / 4.0,
                    cornerRadius: 10,
                    allowsRetryButton: false,
                    refreshNonce: mediaRefreshNonce
                )
                .id("\(projectId)|\(ref)|\(mediaRefreshNonce)")
                .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LunaColors.surfaceRecessed)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay {
                        Image(systemName: "person.crop.rectangle")
                            .font(.title2)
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
                    Image(systemName: "checkmark").font(.caption2.weight(.bold))
                    Text("已选").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(LunaColors.success, in: Capsule())
                .padding(6)
            }
        }
    }
}
