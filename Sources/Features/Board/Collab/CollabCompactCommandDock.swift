import SwiftUI

// MARK: - 唯一轻量底部指令条（默认 46pt 收起态毛玻璃胶囊 -> 点击平滑展开复用 LunaChatComposerBar）

struct CollabCompactCommandDock: View {
    let store: LunaCollabSessionStore
    let pendingDecisionCount: Int
    let isOrchestratorStreaming: Bool
    @Binding var isExpanded: Bool
    @Binding var showMentionPicker: Bool
    @Binding var explicitTargetMember: LunaCollabMember?
    @Binding var composerInjection: LunaComposerTextInjection?
    @Binding var pendingQuote: LunaChatQuoteDraft?
    let onTapJumpToDecisions: () -> Void
    let onSendSuccess: (String) -> Void
    let onSendFailure: (String) -> Void

    private var composerPlaceholder: String {
        if let target = explicitTargetMember {
            return "发给 \(target.shortName)…"
        }
        return "直接说，默认由\(store.orchestratorName)同步给团队…"
    }

    var body: some View {
        VStack(spacing: 0) {
            if isExpanded {
                expandedComposerView
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                collapsedCapsuleBar
                    .transition(.opacity)
            }
        }
        .animation(LunaMotion.snappy, value: isExpanded)
    }

    // MARK: - 收起态（46pt 轻胶囊）

    private var collapsedCapsuleBar: some View {
        HStack(spacing: 8) {
            Button {
                LunaHaptics.selection()
                withAnimation(LunaMotion.snappy) {
                    isExpanded = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                    Text("向团队补充要求或插话…")
                        .font(.system(size: 14))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if pendingDecisionCount > 0 {
                Button {
                    LunaHaptics.light()
                    onTapJumpToDecisions()
                } label: {
                    Text("去拍板 (\(pendingDecisionCount))")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 32)
                        .background(LunaColors.warning, in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            } else {
                Button {
                    LunaHaptics.selection()
                    withAnimation(LunaMotion.snappy) {
                        isExpanded = true
                        showMentionPicker = true
                    }
                } label: {
                    Text("@点名")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 32)
                        .background(LunaColors.accentSoft, in: Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(LunaColors.glassSurface, in: Capsule())
        .overlay(
            Capsule().strokeBorder(LunaColors.rimTop, lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 2)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: - 展开态（复用 LunaChatComposerBar + 成员快选条）

    private var expandedComposerView: some View {
        VStack(spacing: 0) {
            // 顶部收起把柄与定向路由提示
            HStack(spacing: 8) {
                if let explicit = explicitTargetMember {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LunaColors.accent)
                        Text("单独发给 \(explicit.botName)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                        Button {
                            LunaHaptics.light()
                            withAnimation(LunaMotion.snappy) {
                                explicitTargetMember = nil
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("默认发给\(store.orchestratorName)统一同步")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button {
                    LunaHaptics.light()
                    withAnimation(LunaMotion.snappy) {
                        showMentionPicker = false
                        isExpanded = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("收起")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .background(LunaColors.background)
            .overlay(alignment: .top) { Divider().opacity(0.45) }

            if showMentionPicker {
                ComposerMentionPicker(
                    candidates: store.mentionCandidates,
                    onPick: { candidate in
                        LunaHaptics.selection()
                        if candidate.isOrchestrator {
                            explicitTargetMember = nil
                            composerInjection = LunaComposerTextInjection(text: "@\(candidate.name) ", replaceTrailingAt: true)
                        } else {
                            explicitTargetMember = candidate.member
                            composerInjection = LunaComposerTextInjection(text: "@\(candidate.shortName) ", replaceTrailingAt: true)
                        }
                        withAnimation(LunaMotion.snappy) {
                            showMentionPicker = false
                        }
                    },
                    onDismiss: {
                        withAnimation(LunaMotion.snappy) { showMentionPicker = false }
                    }
                )
            }

            LunaChatComposerBar(
                placeholder: composerPlaceholder,
                isBusy: isOrchestratorStreaming,
                isSending: store.isSending,
                pendingQuote: $pendingQuote,
                textInjection: composerInjection,
                onDraftTextChanged: { text in
                    if text.hasSuffix("@") {
                        withAnimation(LunaMotion.snappy) { showMentionPicker = true }
                    } else if showMentionPicker && !text.contains("@") {
                        withAnimation(LunaMotion.snappy) { showMentionPicker = false }
                    }
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && explicitTargetMember != nil {
                        explicitTargetMember = nil
                    }
                },
                onMentionTriggerTap: {
                    withAnimation(LunaMotion.snappy) { showMentionPicker.toggle() }
                },
                onInterrupt: {
                    LunaHaptics.warning()
                    store.interruptActiveOrchestratorIfNeeded()
                },
                onSend: { text, images, files in
                    let targetMember = explicitTargetMember
                    let targetDisplay = targetMember?.shortName ?? store.orchestratorName
                    showMentionPicker = false
                    let err = await store.sendMessage(
                        text: text,
                        images: images,
                        files: files,
                        explicitTargetMember: targetMember,
                        quotedEntry: nil
                    )
                    if let err {
                        // 发送失败：保持展开态，保留老板原文与图片
                        onSendFailure(err)
                        return err
                    } else {
                        explicitTargetMember = nil
                        withAnimation(LunaMotion.snappy) {
                            isExpanded = false
                        }
                        let toast = targetMember == nil
                            ? "已转达给\(targetDisplay)，正在同步给团队"
                            : "已发给\(targetDisplay)，正在处理"
                        onSendSuccess(toast)
                        return nil
                    }
                }
            )
        }
    }
}

// MARK: - 独立化的成员快选条（internal，供底部轻指令条复用）

struct ComposerMentionPicker: View {
    let candidates: [(id: String, name: String, shortName: String, isOrchestrator: Bool, member: LunaCollabMember?)]
    let onPick: ((id: String, name: String, shortName: String, isOrchestrator: Bool, member: LunaCollabMember?)) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(candidates, id: \.id) { item in
                            Button {
                                onPick(item)
                            } label: {
                                HStack(spacing: 4) {
                                    Text("@\(item.shortName)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(item.isOrchestrator ? .white : LunaColors.primaryText)
                                    if item.isOrchestrator {
                                        Text("默认总管")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.85))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    item.isOrchestrator ? AnyShapeStyle(LunaGradients.accent) : AnyShapeStyle(LunaColors.secondaryBackground),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        item.isOrchestrator ? Color.white.opacity(0.25) : LunaColors.separator.opacity(0.55),
                                        lineWidth: 0.6
                                    )
                                )
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                        }
                    }
                    .padding(.vertical, 6)
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(LunaColors.tertiaryBackground, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起选人条")
            }
            .padding(.horizontal, 14)
        }
        .background(LunaColors.background)
        .overlay(alignment: .top) { Divider().opacity(0.4) }
    }
}
