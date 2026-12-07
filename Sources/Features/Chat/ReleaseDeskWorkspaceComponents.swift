import SwiftUI

// MARK: - 发版工作台最新 Build 状态快照、快捷动作与工作台组件（复用共享工作台原子组件）

enum LunaReleaseDeliveryState: Equatable {
    case uploadedTestFlight, processingTestFlight, building, localOnly, failed, unknown

    var label: String {
        switch self {
        case .uploadedTestFlight: return "已传 TestFlight"
        case .processingTestFlight: return "TF 处理中"
        case .building: return "打包上传中"
        case .localOnly: return "本地已改未推"
        case .failed: return "发版异常"
        case .unknown: return "最近构建"
        }
    }

    var color: Color {
        switch self {
        case .uploadedTestFlight: return Color(red: 0.18, green: 0.72, blue: 0.42)
        case .processingTestFlight: return LunaColors.warning
        case .building: return LunaColors.accent
        case .localOnly: return LunaColors.secondaryText
        case .failed: return LunaColors.danger
        case .unknown: return LunaChatWorkspaceMode.releaseDesk.accentColor
        }
    }
}

struct LunaReleaseStatusSnapshot: Equatable {
    let versionText: String?
    let buildNumber: String?
    let state: LunaReleaseDeliveryState

    var hasAnyData: Bool { versionText != nil || buildNumber != nil }
    var compactVersionLabel: String {
        switch (versionText, buildNumber) {
        case let (v?, b?): return "\(v) · Build \(b)"
        case let (nil, b?): return "Build \(b)"
        case let (v?, nil): return v
        case (nil, nil): return "暂无发版记录"
        }
    }

    static let empty = LunaReleaseStatusSnapshot(versionText: nil, buildNumber: nil, state: .unknown)

    static func extract(from messages: [LunaMausMessage]) -> LunaReleaseStatusSnapshot {
        for msg in messages.suffix(10).reversed() {
            let raw = (msg.displayTextOverride ?? msg.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let build = LunaRegexHelper.firstGroup(in: raw, patterns: [
                #"Build\s*[`#]?\s*([0-9]{4,14})[`]?"#,
                #"构建号\s*[:：]?\s*[`#]?\s*([0-9]{4,14})[`]?"#,
                #"\(\s*#?([0-9]{6,14})\s*\)"#
            ])
            let version = LunaRegexHelper.firstGroup(in: raw, patterns: [
                #"\b(v\d+\.\d+(?:\.\d+)?)\b"#,
                #"版本(?:号)?\s*[:：]?\s*v?(\d+\.\d+(?:\.\d+)?)"#
            ]).map { $0.lowercased().hasPrefix("v") ? $0 : "v\($0)" }
            guard build != nil || version != nil else { continue }
            return LunaReleaseStatusSnapshot(versionText: version, buildNumber: build, state: inferState(from: raw))
        }
        return .empty
    }

    private static func inferState(from text: String) -> LunaReleaseDeliveryState {
        let lower = text.lowercased()
        if lower.contains("失败") || lower.contains("报错") || lower.contains("rejected") || lower.contains("审核被拒") { return .failed }
        if lower.contains("处理中") || lower.contains("processing") || lower.contains("等待苹果处理") || lower.contains("正在处理") { return .processingTestFlight }
        if lower.contains("正在打包") || lower.contains("上传中") || lower.contains("打包中") { return .building }
        if lower.contains("已上传") || lower.contains("上传成功") || lower.contains("可供测试") || (lower.contains("testflight") && (lower.contains("已") || lower.contains("成功") || lower.contains("ready"))) { return .uploadedTestFlight }
        if lower.contains("先不推") || lower.contains("未推") || lower.contains("仅本地") { return .localOnly }
        return .unknown
    }
}

enum LunaReleasePrompts {
    static let checkTestFlightStatus = "请查一下最新 TestFlight 构建版本的处理状态、Build 号与可供测试进度。"
    static let buildMacPackage = "请把当前最新代码同步编译打包 Mac 版客户端（.dmg），并告诉我版本号、Build 号与安装包位置。"
    static let skipTestFlightSuffix = "（本次先不推 TestFlight）"

    static func decorate(_ text: String, skipTestFlightPush: Bool) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard skipTestFlightPush, !trimmed.isEmpty else { return text }
        let lower = trimmed.lowercased()
        if lower.contains("不推") || lower.contains("别推") || lower.contains("暂不上传") { return text }
        return "\(trimmed)\n\(skipTestFlightSuffix)"
    }
}

struct LunaReleaseStatusHeaderBar: View {
    let snapshot: LunaReleaseStatusSnapshot
    @Binding var isCollapsed: Bool
    let isBusy: Bool
    let onCheckTestFlight: () -> Void
    private let releaseTint = LunaChatWorkspaceMode.releaseDesk.accentColor

    var body: some View {
        if snapshot.hasAnyData {
            LunaWorkspaceCollapsibleBar(isCollapsed: $isCollapsed, collapseAccessibilityLabel: "收起发版状态条") {
                Image(systemName: "shippingbox.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(releaseTint)
                Text(snapshot.compactVersionLabel).font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
            } expanded: {
                Button { LunaHaptics.selection(); onCheckTestFlight() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(releaseTint)
                        Text(snapshot.compactVersionLabel).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                        HStack(spacing: 4) {
                            Circle().fill(snapshot.state.color).frame(width: 6, height: 6)
                            Text(snapshot.state.label).font(.caption2.weight(.semibold)).foregroundStyle(snapshot.state.color).lineLimit(1)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(snapshot.state.color.opacity(0.14), in: Capsule())
                        Spacer(minLength: 4)
                        HStack(spacing: 3) {
                            Text("查 TF 进度").font(.caption2.weight(.semibold))
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(releaseTint)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 6.5)
                    .background(LunaColors.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(releaseTint.opacity(0.32), lineWidth: 0.6))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                .disabled(isBusy).opacity(isBusy ? 0.55 : 1)
            }
        }
    }
}

struct LunaReleaseComposerAccessoryBar: View {
    @Binding var skipTestFlightPush: Bool
    let isBusy: Bool
    let onPickScreenshot: () -> Void
    let onCheckTestFlight: () -> Void
    let onBuildMacPackage: () -> Void
    private let releaseTint = LunaChatWorkspaceMode.releaseDesk.accentColor

    var body: some View {
        LunaWorkspaceAccessoryScroll {
            LunaWorkspaceChipButton(title: "传截图提需求", symbol: "photo.badge.plus", iconTint: releaseTint, highlightTint: releaseTint, isBold: true, action: onPickScreenshot)
            LunaWorkspaceChipButton(title: "查 TestFlight 状态", symbol: "airplane.departure", iconTint: releaseTint, isDisabled: isBusy, action: onCheckTestFlight)
            LunaWorkspaceChipButton(title: "同步打 Mac 包", symbol: "desktopcomputer", iconTint: releaseTint, isDisabled: isBusy, action: onBuildMacPackage)
            LunaWorkspaceChipButton(
                title: "本次先改不推",
                symbol: skipTestFlightPush ? "checkmark.circle.fill" : "circle",
                iconTint: skipTestFlightPush ? LunaColors.warning : LunaColors.tertiaryText,
                textTint: skipTestFlightPush ? LunaColors.warning : LunaColors.secondaryText,
                highlightTint: skipTestFlightPush ? LunaColors.warning : nil,
                isBold: skipTestFlightPush
            ) {
                withAnimation(.easeInOut(duration: 0.16)) { skipTestFlightPush.toggle() }
            }
            .help("开启后发送消息自动附带「本次先不推 TestFlight」")
        }
    }
}

struct LunaReleaseEmptyCard: View {
    let botName: String
    let onPickScreenshot: () -> Void
    let onQuickPrompt: (String) -> Void
    private let releaseTint = LunaChatWorkspaceMode.releaseDesk.accentColor

    var body: some View {
        LunaWorkspaceEmptyShell(
            mode: .releaseDesk,
            title: "\(botName) · 发版工作台",
            subtitle: "自动跟踪最新版本号与 Build 进度，支持传截图提需求与先改不推开关"
        ) {
            HStack(spacing: 8) {
                Button { LunaHaptics.selection(); onPickScreenshot() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 12, weight: .semibold))
                        Text("传截图提需求").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 9.5)
                    .background(releaseTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.97))

                Button { LunaHaptics.selection(); onQuickPrompt(LunaReleasePrompts.checkTestFlightStatus) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "airplane.departure").font(.system(size: 12, weight: .semibold)).foregroundStyle(releaseTint)
                        Text("查 TF 状态").font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 9.5)
                    .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
            }

            Button { LunaHaptics.selection(); onQuickPrompt(LunaReleasePrompts.buildMacPackage) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer").font(.system(size: 12, weight: .semibold)).foregroundStyle(releaseTint)
                    Text("同步打 Mac 版安装包（.dmg）").font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
        }
    }
}
