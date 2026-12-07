import Foundation
import Observation
import SwiftUI

// MARK: - 主 Bot 动态头像 5 态枚举

/// 主 Bot 实时工作状态（纯 SwiftUI 矢量状态机统一驱动）
public enum BotAvatarState: String, CaseIterable, Identifiable, Codable, Sendable {
    case idle        // 待机眨眼呼吸
    case thinking    // 思考转脑筋
    case delegating  // 派活发纸飞机与信号波
    case working     // 干活忙碌
    case done        // 完成开心（自动庆祝 2.5s 后回落 idle）

    public var id: String { rawValue }

    /// 面向用户的纯大白话状态名
    public var displayName: String {
        switch self {
        case .idle: return "待机"
        case .thinking: return "思考"
        case .delegating: return "派活"
        case .working: return "干活"
        case .done: return "完成"
        }
    }

    /// 状态简短说明
    public var statusHint: String {
        switch self {
        case .idle: return "安静待命，随时响应"
        case .thinking: return "正在转脑筋想办法"
        case .delegating: return "正在把任务派给助手"
        case .working: return "正在专心推进任务"
        case .done: return "搞定啦，等你验收"
        }
    }

    /// 状态对应的主题微光色
    public var accentColor: Color {
        switch self {
        case .idle: return Color(red: 0.42, green: 0.68, blue: 0.98)
        case .thinking: return Color(red: 0.62, green: 0.50, blue: 0.98)
        case .delegating: return Color(red: 0.25, green: 0.78, blue: 0.88)
        case .working: return Color(red: 0.98, green: 0.62, blue: 0.28)
        case .done: return Color(red: 0.28, green: 0.82, blue: 0.54)
        }
    }
}

// MARK: - 4 套内置可爱皮肤枚举（预留未来扩展渲染器协议）

public enum BotAvatarSkin: String, CaseIterable, Identifiable, Codable, Sendable {
    case mochi      // 方案 A：软萌发光小团子（默认）
    case kitty      // 方案 B：萌系小猫管家
    case miniBot    // 方案 C：3D 软胶迷你机器人
    case crescent   // 方案 D：软萌小月牙萌宠

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mochi: return "软萌发光小团子"
        case .kitty: return "萌系小猫管家"
        case .miniBot: return "3D 软胶迷你机器人"
        case .crescent: return "软萌小月牙萌宠"
        }
    }

    public var shortTag: String {
        switch self {
        case .mochi: return "治愈默认"
        case .kitty: return "元气灵动"
        case .miniBot: return "软胶机甲"
        case .crescent: return "星月萌宠"
        }
    }

    public var subtitle: String {
        switch self {
        case .mochi: return "圆滚滚会呼吸的发光麻薯团子"
        case .kitty: return "会抖耳朵、带小领结的贴心猫管家"
        case .miniBot: return "软胶圆角机身配表情液晶屏小天线"
        case .crescent: return "暖金柔光弯月配星光点点的月牙宠"
        }
    }

    public var previewTint: Color {
        switch self {
        case .mochi: return Color(red: 0.46, green: 0.69, blue: 0.98)
        case .kitty: return Color(red: 0.98, green: 0.66, blue: 0.44)
        case .miniBot: return Color(red: 0.34, green: 0.74, blue: 0.95)
        case .crescent: return Color(red: 0.96, green: 0.74, blue: 0.34)
        }
    }
}

// MARK: - 皮肤持久化与主 Bot 真实实时状态桥接（零额外轮询）

@MainActor
@Observable
public final class BotAvatarSkinStore {
    public static let shared = BotAvatarSkinStore()

    private let skinDefaultsKey = "luna.primaryBotAvatarSkin.v1"

    public var selectedSkin: BotAvatarSkin {
        didSet {
            guard selectedSkin != oldValue else { return }
            UserDefaults.standard.set(selectedSkin.rawValue, forKey: skinDefaultsKey)
            LunaICloudSyncService.shared.markLocalSectionChanged("avatarSkin")
        }
    }

    public func applySyncedSkin(_ skin: BotAvatarSkin) {
        guard selectedSkin != skin else { return }
        selectedSkin = skin
    }

    /// 最近一次主 Bot 刚从忙碌平稳结束的时间（用于自动呈现 2.5s 的 .done 开心动效）
    public private(set) var recentCompletionAt: Date? = nil
    @ObservationIgnored private var lastObservedBusy = false
    @ObservationIgnored private var completionResetTask: Task<Void, Never>? = nil

    private init() {
        if let raw = UserDefaults.standard.string(forKey: skinDefaultsKey),
           let saved = BotAvatarSkin(rawValue: raw) {
            self.selectedSkin = saved
        } else {
            self.selectedSkin = .mochi
        }
    }

    public func selectSkin(_ skin: BotAvatarSkin) {
        selectedSkin = skin
    }

    /// 供主会话/状态同步点通知忙碌态变化，在「忙碌 -> 结束且无失败」时触发 2.5 秒完成庆祝态
    public func notifyPrimaryBusyTransition(isBusy: Bool, failed: Bool = false) {
        defer { lastObservedBusy = isBusy }
        if lastObservedBusy && !isBusy && !failed {
            triggerCompletionCelebration()
        } else if isBusy {
            completionResetTask?.cancel()
            recentCompletionAt = nil
        }
    }

    public func triggerCompletionCelebration() {
        completionResetTask?.cancel()
        let now = Date()
        recentCompletionAt = now
        completionResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2600))
            guard !Task.isCancelled, let self else { return }
            if self.recentCompletionAt == now {
                self.recentCompletionAt = nil
            }
        }
    }

    /// 从现有 LunaMausBotStore 真实状态直接推导主 Bot 当前 5 态（零额外后台轮询）
    public func resolveLiveState(
        for bot: LunaMausBot? = nil,
        threadId: String? = nil,
        progressSnapshot: LunaChatProgressSnapshot? = nil,
        isSending: Bool = false,
        maus: LunaMausBotStore = .shared
    ) -> BotAvatarState {
        let targetBot = bot ?? maus.primaryBot
        let resolvedThreadId = (threadId?.isEmpty == false ? threadId! : targetBot?.activeThreadId) ?? ""
        let threadState = resolvedThreadId.isEmpty ? nil : maus.threadState(for: resolvedThreadId)
        let job = threadState?.job
        let task = targetBot?.tasks?.first { $0.threadId == resolvedThreadId } ?? targetBot?.sortedTasks.first

        // 1. 优先识别显式派活 / 等待协同态
        let activeTool = (progressSnapshot?.activeToolName ?? threadState?.boardSummary?.toolSteps?.last?.name ?? "").lowercased()
        let rawActivity = (job?.conversation?.activity ?? targetBot?.activity ?? task?.activity ?? "").lowercased()
        let handoff = (task?.handoffState ?? "").lowercased()
        let liveStatusText = (threadState?.liveActivity?.currentStatusText ?? progressSnapshot?.currentPhaseLabel ?? "").lowercased()

        let isDelegatingTool = activeTool.contains("coordinate_bots")
            || activeTool.contains("subagent")
            || activeTool.contains("dispatch")
            || activeTool.contains("handoff")
            || activeTool.contains("swarm")
        let isWaitingDelegate = progressSnapshot?.state == .waitingDelegate
            || (job?.counts?.waiting ?? 0) > 0
            || handoff.contains("wait")
            || handoff.contains("delegat")
            || rawActivity.contains("delegat")
            || rawActivity.contains("dispatch")
            || liveStatusText.contains("派")
            || liveStatusText.contains("协同")
            || liveStatusText.contains("同事")

        if isDelegatingTool || isWaitingDelegate {
            return .delegating
        }

        // 2. 判断是否正在忙碌（发送中 / 思考中 / 执行干活）
        let sendingNow = isSending || (threadState?.isSending == true)
        let jobActive = job?.isActive == true
        let botBusy = targetBot?.isBusy == true
        let liveBusy = threadState?.liveActivity != nil && threadState?.liveActivity?.isFailed != true
        let isBusyNow = sendingNow || jobActive || botBusy || liveBusy || (progressSnapshot?.state.isWorking == true)

        if isBusyNow {
            // 如果有明确活跃工具或正在流式吐字/执行，进入 working；否则优先 thinking
            let hasStreamingText: Bool = {
                guard let last = threadState?.chatDisplayMessages.last, !last.isUser, last.id.hasPrefix("stream-") else { return false }
                return !last.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }()
            let hasActiveToolSteps = !(threadState?.liveActivity?.steps.isEmpty ?? true)
                || (progressSnapshot?.toolCallCount ?? 0) > 0
                || !activeTool.isEmpty

            let isThinkingExplicit = sendingNow
                || rawActivity.contains("think")
                || rawActivity.contains("reason")
                || rawActivity.contains("plan")
                || liveStatusText.contains("思考")
                || liveStatusText.contains("收到")

            if hasActiveToolSteps || hasStreamingText {
                return .working
            }
            if isThinkingExplicit {
                return .thinking
            }
            // 若主 Bot 忙碌且同时有子助手在干活，表现为派活协同
            if maus.isPrimaryBot(targetBot) && maus.workingSubBotsCount > 0 {
                return .delegating
            }
            return .thinking
        }

        // 3. 若刚平稳结束，短暂展示完成开心态
        if let completedAt = recentCompletionAt, Date().timeIntervalSince(completedAt) < 2.6 {
            return .done
        }
        if progressSnapshot?.state == .completed,
           let updated = task?.updatedDate, Date().timeIntervalSince(updated) < 4.0 {
            return .done
        }

        return .idle
    }
}
