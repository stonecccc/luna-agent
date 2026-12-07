import SwiftUI

// MARK: - 运维控制台状态快照、快捷动作与工作台组件（复用共享工作台原子组件）

struct LunaOpsStatusSnapshot: Equatable {
    let greenCount: Int
    let yellowCount: Int
    let redCount: Int
    let hasActiveCloudGPU: Bool
    let activeGPUHint: String?

    var hasHealthCounts: Bool { greenCount > 0 || yellowCount > 0 || redCount > 0 }
    var hasAnyData: Bool { hasHealthCounts || hasActiveCloudGPU }

    static let empty = LunaOpsStatusSnapshot(greenCount: 0, yellowCount: 0, redCount: 0, hasActiveCloudGPU: false, activeGPUHint: nil)

    static func extract(from messages: [LunaMausMessage]) -> LunaOpsStatusSnapshot {
        let recent = messages.suffix(25)
        guard !recent.isEmpty else { return .empty }

        var green = 0, yellow = 0, red = 0
        for msg in recent.reversed() {
            let role = msg.role.lowercased()
            guard role == "assistant" || role == "bot" || role == "model" else { continue }
            let raw = (msg.displayTextOverride ?? msg.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let parsed = parseHealthCounts(from: raw)
            if parsed.green > 0 || parsed.yellow > 0 || parsed.red > 0 {
                (green, yellow, red) = parsed
                break
            }
        }

        var activeGPU = false
        var gpuHint: String?
        let gpuKeys = ["gpu", "算力", "云端显卡", "显卡实例", "a100", "h100", "4090", "3090", "l40", "v100", "comfyui"]
        let runKeys = ["运行中", "开机中", "已开机", "计费中", "正在计费", "活跃实例", "台运行", "个运行", "running", "active instance"]
        let stopKeys = ["已关机", "已停止", "已销毁", "已释放", "无运行中", "没有运行中", "0 台运行", "0台运行", "0 个运行", "0个运行", "全部关机", "均已关机", "stopped", "terminated", "no running"]

        for msg in recent.reversed() {
            let raw = (msg.displayTextOverride ?? msg.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let lower = raw.lowercased()
            guard gpuKeys.contains(where: { lower.contains($0) }) else { continue }
            if stopKeys.contains(where: { lower.contains($0) }) { break }
            if runKeys.contains(where: { lower.contains($0) }) {
                activeGPU = true
                if let cnt = LunaRegexHelper.firstInt(in: raw, patterns: [
                    #"(\d+)\s*[台个]\s*(?:云端\s*)?(?:GPU|gpu|算力|实例)?\s*(?:运行中|开机|计费中)"#,
                    #"(?:运行中|开机|计费中)[^0-9\n]{0,8}(\d+)\s*[台个]"#
                ]), cnt > 0 {
                    gpuHint = "\(cnt) 台云端 GPU 运行中"
                } else {
                    gpuHint = "云端 GPU 运行中"
                }
                break
            }
        }
        return LunaOpsStatusSnapshot(greenCount: green, yellowCount: yellow, redCount: red, hasActiveCloudGPU: activeGPU, activeGPUHint: gpuHint)
    }

    private static func parseHealthCounts(from text: String) -> (green: Int, yellow: Int, red: Int) {
        let g = LunaRegexHelper.firstInt(in: text, patterns: [#"(?:🟢|绿灯|绿项|正常项|正常)\s*[:：]?\s*(\d+)\s*(?:项|个|台)?"#, #"(\d+)\s*(?:项|个|台)\s*(?:🟢|绿灯|正常)"#]) ?? 0
        let y = LunaRegexHelper.firstInt(in: text, patterns: [#"(?:🟡|黄灯|黄项|告警|警告)\s*[:：]?\s*(\d+)\s*(?:项|个|台)?"#, #"(\d+)\s*(?:项|个|台)\s*(?:🟡|黄灯|告警|警告)"#]) ?? 0
        let r = LunaRegexHelper.firstInt(in: text, patterns: [#"(?:🔴|红灯|红项|异常|故障)\s*[:：]?\s*(\d+)\s*(?:项|个|台)?"#, #"(\d+)\s*(?:项|个|台)\s*(?:🔴|红灯|异常|故障)"#]) ?? 0
        if g > 0 || y > 0 || r > 0 { return (min(g, 99), min(y, 99), min(r, 99)) }

        let eg = text.components(separatedBy: "🟢").count - 1
        let ey = text.components(separatedBy: "🟡").count - 1
        let er = text.components(separatedBy: "🔴").count - 1
        if eg > 0 || ey > 0 || er > 0 { return (min(eg, 99), min(ey, 99), min(er, 99)) }

        let lower = text.lowercased()
        if ["全部正常", "全绿", "无红黄异常", "均在线", "巡检正常", "未发现异常", "all healthy"].contains(where: { lower.contains($0) }) {
            return (1, 0, 0)
        }
        return (0, 0, 0)
    }
}

enum LunaOpsQuickAction: String, CaseIterable, Identifiable {
    case inspectAlerts = "查红黄异常"
    case checkCloudGPU = "查云端 GPU"
    case checkServicesAndTunnels = "查服务与隧道"
    case relayQuotaAndTopUp = "中转站额度/充值"

    var id: String { rawValue }
    var symbolName: String {
        switch self {
        case .inspectAlerts: return "exclamationmark.triangle.fill"
        case .checkCloudGPU: return "cpu.fill"
        case .checkServicesAndTunnels: return "network"
        case .relayQuotaAndTopUp: return "creditcard.fill"
        }
    }
    var prompt: String {
        switch self {
        case .inspectAlerts: return "请快速巡检当前所有服务、节点与定时任务，优先列出红灯和黄灯异常项，说明原因并给出建议处理动作。"
        case .checkCloudGPU: return "请查询当前是否有仍在运行或计费中的云端 GPU 算力实例，列出运行状态、时长与防空挂建议。"
        case .checkServicesAndTunnels: return "请检查当前核心服务、网关与隧道连接状态，先给绿/黄/红总体结论再列关键明细。"
        case .relayQuotaAndTopUp: return "请查询当前中转站额度与账号余额状态；如需给指定账号充值，请告诉我当前余量并等我确认充值目标与金额。"
        }
    }
}

struct LunaOpsStatusHeaderBar: View {
    let snapshot: LunaOpsStatusSnapshot
    @Binding var isCollapsed: Bool
    let isBusy: Bool
    let onTapAlerts: () -> Void
    let onTapCloudGPU: () -> Void

    private let opsTint = LunaChatWorkspaceMode.opsConsole.accentColor
    private let greenColor = Color(red: 0.18, green: 0.72, blue: 0.42)

    var body: some View {
        if snapshot.hasAnyData {
            LunaWorkspaceCollapsibleBar(isCollapsed: $isCollapsed, collapseAccessibilityLabel: "收起巡检状态条") {
                Image(systemName: "server.rack").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(opsTint)
                if snapshot.hasHealthCounts { compactLightsRow }
                if snapshot.hasActiveCloudGPU {
                    Circle().fill(LunaColors.warning).frame(width: 6, height: 6)
                    Text("GPU 活跃").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.warning)
                }
            } expanded: {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        if snapshot.hasHealthCounts {
                            Button { LunaHaptics.selection(); onTapAlerts() } label: {
                                HStack(spacing: 8) {
                                    lightPill(color: greenColor, label: "正常", count: snapshot.greenCount)
                                    lightPill(color: LunaColors.warning, label: "告警", count: snapshot.yellowCount)
                                    lightPill(color: LunaColors.danger, label: "异常", count: snapshot.redCount)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(LunaColors.surfaceElevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(snapshot.redCount > 0 ? LunaColors.danger.opacity(0.45) : LunaColors.separator, lineWidth: 0.6))
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            .disabled(isBusy).opacity(isBusy ? 0.55 : 1)
                        }
                        if snapshot.hasActiveCloudGPU {
                            Button { LunaHaptics.selection(); onTapCloudGPU() } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "flame.fill").font(.system(size: 11, weight: .semibold))
                                    Text(snapshot.activeGPUHint ?? "云端 GPU 运行中").font(.caption.weight(.semibold)).lineLimit(1)
                                    Text("防空挂").font(.caption2.weight(.medium))
                                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                                        .background(LunaColors.warning.opacity(0.22), in: Capsule())
                                }
                                .foregroundStyle(LunaColors.warning)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(LunaColors.warning.opacity(0.12), in: Capsule())
                                .overlay(Capsule().strokeBorder(LunaColors.warning.opacity(0.4), lineWidth: 0.6))
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            .disabled(isBusy).opacity(isBusy ? 0.55 : 1)
                        }
                    }
                }
            }
        }
    }

    private var compactLightsRow: some View {
        HStack(spacing: 5) {
            ForEach([(greenColor, snapshot.greenCount, LunaColors.primaryText), (LunaColors.warning, snapshot.yellowCount, LunaColors.warning), (LunaColors.danger, snapshot.redCount, LunaColors.danger)], id: \.1) { item in
                if item.1 > 0 {
                    HStack(spacing: 2.5) {
                        Circle().fill(item.0).frame(width: 6, height: 6)
                        Text("\(item.1)").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(item.2)
                    }
                }
            }
        }
    }

    private func lightPill(color: Color, label: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(count > 0 ? color : color.opacity(0.28)).frame(width: 7, height: 7)
            Text("\(label) \(count)").font(.caption2.monospacedDigit().weight(count > 0 ? .semibold : .regular))
                .foregroundStyle(count > 0 ? LunaColors.primaryText : LunaColors.tertiaryText)
        }
    }
}

struct LunaOpsComposerAccessoryBar: View {
    let isBusy: Bool
    let onSendCommand: (String) -> Void
    private let opsTint = LunaChatWorkspaceMode.opsConsole.accentColor

    var body: some View {
        LunaWorkspaceAccessoryScroll {
            ForEach(LunaOpsQuickAction.allCases) { action in
                LunaWorkspaceChipButton(
                    title: action.rawValue,
                    symbol: action.symbolName,
                    iconTint: action == .inspectAlerts ? LunaColors.warning : opsTint,
                    isDisabled: isBusy
                ) { onSendCommand(action.prompt) }
            }
        }
    }
}

struct LunaOpsEmptyCard: View {
    let botName: String
    let onQuickPrompt: (String) -> Void
    private let opsTint = LunaChatWorkspaceMode.opsConsole.accentColor

    var body: some View {
        LunaWorkspaceEmptyShell(
            mode: .opsConsole,
            title: "\(botName) · 运维控制台",
            subtitle: "自动提炼红黄异常与云端 GPU 防空挂提醒，常用巡检一键直达"
        ) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(LunaOpsQuickAction.allCases) { action in
                    Button { LunaHaptics.selection(); onQuickPrompt(action.prompt) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: action.symbolName).font(.system(size: 12, weight: .semibold)).foregroundStyle(opsTint)
                            Text(action.rawValue).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
                }
            }
        }
    }
}
