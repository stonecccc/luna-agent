import LunaCore
import SwiftUI
#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

extension LunaVideoStudioCanvasView {
    // MARK: 底部浮层：真关卡放行 + 3.5 秒真可取消缓冲 + 极简指令条

    var bottomOverlayDock: some View {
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
                        dispatchStudioCommand(
                            actionLabel: act.label,
                            message: act.message,
                            context: act.context
                        )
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
                        let ctx = LunaVideoClientContextBuilder.build(
                            preferences: creativeParams,
                            executionMode: executionMode,
                            action: action
                        )
                        if labels.isHighCost {
                            startHighCostCountdown(label: "开始拍片", message: labels.primary, context: ctx)
                        } else {
                            dispatchStudioCommand(
                                actionLabel: labels.primary,
                                message: labels.primary,
                                context: ctx
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isSending {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                                Text("已派发・处理中")
                                    .font(.subheadline.weight(.semibold))
                            } else {
                                Text(labels.primary)
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            canTriggerGateAction ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45),
                            in: Capsule()
                        )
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
                    .lineLimit(1 ... 3)
                    .font(.subheadline)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                isComposerFocused ? LunaColors.accent.opacity(0.6) : LunaColors.separator,
                                lineWidth: isComposerFocused ? 0.9 : 0.6
                            )
                    )

                Button(action: sendComposerDraft) {
                    Group {
                        if isSending {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "arrow.up").font(.subheadline.weight(.bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(
                        canSendComposer ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45),
                        in: Circle()
                    )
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

    func sendComposerDraft() {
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

    func startHighCostCountdown(label: String, message: String, context: [String: Any]?) {
        highCostCountdownTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            pendingHighCostAction = PendingHighCostAction(
                label: label,
                message: message,
                context: context,
                secondsLeft: 3.5
            )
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
            await MainActor.run {
                dispatchStudioCommand(
                    actionLabel: act.label,
                    message: act.message,
                    context: act.context
                )
            }
        }
    }

    /// 视频工坊统一即时反馈派发入口（0.1s 按钮加载态 + 顶部人话提示条 + 查看进度直达会话 + 失败一键重试）
    func dispatchStudioCommand(
        actionLabel: String,
        message: String,
        images: [LunaPendingChatImage] = [],
        context: [String: Any]?,
        onSuccess: (() async -> Void)? = nil,
        onFailure: (() -> Void)? = nil
    ) {
        guard !isSending else { return }
        LunaHaptics.light()
        isSending = true
        dispatchBannerTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            dispatchBanner = VideoDispatchBannerState(
                kind: .dispatching,
                text: "正在派给\(botDisplayName)：\(actionLabel)…",
                showViewProgress: false,
                retryAction: nil
            )
        }
        Task { @MainActor in
            defer { isSending = false }
            let ok = await onSendCommand(message, images, context)
            if ok {
                await handleStudioCommandSuccess(actionLabel: actionLabel, onSuccess: onSuccess)
            } else {
                handleStudioCommandFailure(
                    actionLabel: actionLabel,
                    message: message,
                    images: images,
                    context: context,
                    onSuccess: onSuccess,
                    onFailure: onFailure
                )
            }
        }
    }

    @MainActor
    private func handleStudioCommandSuccess(actionLabel: String, onSuccess: (() async -> Void)?) async {
        LunaHaptics.success()
        let successBanner = VideoDispatchBannerState(
            kind: .dispatched,
            text: "已派给\(botDisplayName)，正在\(actionLabel)…",
            showViewProgress: true,
            retryAction: nil
        )
        withAnimation(.easeInOut(duration: 0.18)) {
            dispatchBanner = successBanner
        }
        scheduleBannerDismiss(id: successBanner.id, seconds: 8.0)
        if let onSuccess {
            await onSuccess()
        }
    }

    @MainActor
    private func handleStudioCommandFailure(
        actionLabel: String,
        message: String,
        images: [LunaPendingChatImage],
        context: [String: Any]?,
        onSuccess: (() async -> Void)?,
        onFailure: (() -> Void)?
    ) {
        LunaHaptics.error()
        onFailure?()
        let failedBanner = VideoDispatchBannerState(
            kind: .failed,
            text: "「\(actionLabel)」没发出去，请检查网络后重试",
            showViewProgress: false,
            retryAction: { [actionLabel, message, images, context, onSuccess, onFailure] in
                dispatchStudioCommand(
                    actionLabel: actionLabel,
                    message: message,
                    images: images,
                    context: context,
                    onSuccess: onSuccess,
                    onFailure: onFailure
                )
            }
        )
        withAnimation(.easeInOut(duration: 0.18)) {
            dispatchBanner = failedBanner
        }
    }

    func scheduleBannerDismiss(id: UUID, seconds: Double) {
        dispatchBannerTask?.cancel()
        dispatchBannerTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if dispatchBanner?.id == id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        dispatchBanner = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dispatchBannerLeadingIcon(_ kind: VideoDispatchBannerKind) -> some View {
        switch kind {
        case .dispatching:
            ProgressView().controlSize(.small).tint(LunaColors.accent)
        case .dispatched:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LunaColors.success)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LunaColors.warning)
        }
    }

    @ViewBuilder
    private func dispatchBannerActionButton(_ banner: VideoDispatchBannerState) -> some View {
        if banner.showViewProgress {
            Button("查看进度") {
                LunaHaptics.selection()
                dispatchBanner = nil
                onBackToChat()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(LunaColors.accent, in: Capsule())
            .buttonStyle(.plain)
        } else if let retry = banner.retryAction {
            Button("重试") {
                LunaHaptics.light()
                retry()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(LunaColors.warning, in: Capsule())
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    func videoDispatchFeedbackBanner(_ banner: VideoDispatchBannerState) -> some View {
        let borderColor = banner.kind == .failed
            ? LunaColors.warning.opacity(0.65)
            : (banner.kind == .dispatched ? LunaColors.success.opacity(0.55) : LunaColors.accent.opacity(0.45))
        HStack(spacing: 10) {
            dispatchBannerLeadingIcon(banner.kind)
            Text(banner.text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LunaColors.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            dispatchBannerActionButton(banner)
            Button {
                dispatchBannerTask?.cancel()
                withAnimation(.easeOut(duration: 0.16)) { dispatchBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
    }

    func cancelHighCostCountdown() {
        highCostCountdownTask?.cancel()
        highCostCountdownTask = nil
        withAnimation(.easeOut(duration: 0.18)) {
            pendingHighCostAction = nil
        }
    }

    func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }
}
