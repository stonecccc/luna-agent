import SwiftUI

// MARK: - 1. 统一复制按钮（内置剪贴板 + 轻触反馈 + 1.5 秒「已复制」状态自动回弹）

struct LunaCopyActionButton: View {
    let title: String
    let copiedTitle: String
    let icon: String
    let tint: Color
    let background: Color?
    let strokeColor: Color?
    let font: Font
    let payload: () -> String
    var onCopied: (() -> Void)? = nil

    @State private var didCopy = false
    @State private var resetTask: Task<Void, Never>? = nil

    init(
        _ title: String = "复制",
        copiedTitle: String = "已复制",
        icon: String = "doc.on.doc",
        tint: Color = LunaColors.accent,
        background: Color? = nil,
        strokeColor: Color? = nil,
        font: Font = .caption.weight(.semibold),
        payload: @escaping () -> String,
        onCopied: (() -> Void)? = nil
    ) {
        self.title = title
        self.copiedTitle = copiedTitle
        self.icon = icon
        self.tint = tint
        self.background = background
        self.strokeColor = strokeColor
        self.font = font
        self.payload = payload
        self.onCopied = onCopied
    }

    var body: some View {
        Button {
            LunaClipboard.copy(payload())
            LunaHaptics.light()
            didCopy = true
            onCopied?()
            resetTask?.cancel()
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                didCopy = false
            }
        } label: {
            let label = Label(didCopy ? copiedTitle : title, systemImage: didCopy ? "checkmark" : icon)
                .font(font)
                .foregroundStyle(didCopy ? LunaColors.success : tint)
            if let background {
                label
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(background, in: Capsule())
                    .overlay {
                        if let strokeColor {
                            Capsule().strokeBorder(strokeColor, lineWidth: 0.5)
                        }
                    }
            } else {
                label
            }
        }
        .buttonStyle(.plain)
        .onDisappear { resetTask?.cancel() }
    }
}

// MARK: - 2. 统一语义状态胶囊

struct LunaStatusCapsule: View {
    let text: String
    let systemImage: String?
    let tint: Color

    init(_ text: String, systemImage: String? = nil, tint: Color = LunaColors.accent) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage, !systemImage.isEmpty {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

// MARK: - 3. 统一内联提示条（报错 / 警告 / 信息 / 成功，支持一键重试与关闭）

enum LunaInlineNoticeTone {
    case info, success, warning, danger

    var tint: Color {
        switch self {
        case .info: return LunaColors.accent
        case .success: return LunaColors.success
        case .warning: return LunaColors.warning
        case .danger: return LunaColors.danger
        }
    }

    var defaultIcon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.octagon.fill"
        }
    }
}

struct LunaInlineNoticeBanner: View {
    let message: String
    let tone: LunaInlineNoticeTone
    var icon: String? = nil
    var retryTitle: String? = nil
    var onRetry: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: icon ?? tone.defaultIcon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tone.tint)
            Text(message)
                .font(.footnote)
                .foregroundStyle(LunaColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let onRetry {
                Button(retryTitle ?? "重试", action: onRetry)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tone.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tone.tint.opacity(0.24), lineWidth: 0.6)
        )
    }
}

// MARK: - 4. 统一原生空态页（基于苹果原生 ContentUnavailableView）

struct LunaEmptyStateView: View {
    let title: String
    let systemImage: String
    var description: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let description, !description.isEmpty {
                Text(description)
            }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - 5. 统一轻量加载态

struct LunaLoadingStateView: View {
    let message: String

    init(_ message: String = "正在加载…") {
        self.message = message
    }

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text(message)
                .font(.footnote)
                .foregroundStyle(LunaColors.secondaryText)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }
}
