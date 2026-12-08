import Foundation
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - 灵动岛状态决策与节流纯函数核心（跨平台可单测，零 UI 依赖）


// MARK: - 系统级 iOS 灵动岛与锁屏实时活动协调器（单通道、节流、零僵尸、静默降级）

@MainActor
public final class LunaSystemLiveActivityCoordinator {
    public static let shared = LunaSystemLiveActivityCoordinator()

    private var lastEmittedSnapshot: LunaLiveActivitySnapshot?
    private var lastEmittedAt: Date?
    private var pendingSnapshot: LunaLiveActivitySnapshot?
    private var throttleTask: Task<Void, Never>?

    #if os(iOS) && canImport(ActivityKit)
    private var currentActivity: Activity<LunaTaskLiveActivityAttributes>?
    #endif

    private init() {}

    /// 启动时清理上次进程遗留的僵尸灵动岛
    public func reconcileOnLaunch(hasActiveTasks: Bool) {
        #if os(iOS) && canImport(ActivityKit)
        let existing = Activity<LunaTaskLiveActivityAttributes>.activities
        guard !existing.isEmpty else { return }
        if !hasActiveTasks {
            for activity in existing {
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
            }
            currentActivity = nil
            lastEmittedSnapshot = nil
            lastEmittedAt = nil
        } else {
            currentActivity = existing.first
            for extra in existing.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
        }
        #endif
    }

    /// 同步进行中的任务快照（自动节流、去重、按需上岛）
    public func syncActive(candidates: [LunaLiveActivityCandidate]) {
        guard let snapshot = LunaLiveActivityDecisionEngine.buildActiveSnapshot(from: candidates) else {
            return
        }
        scheduleOrEmit(snapshot: snapshot)
    }

    /// 终态退场：展示简短结果后由系统定时温和收起，绝不残留僵尸灵动岛
    public func finish(with terminalSnapshot: LunaLiveActivitySnapshot) {
        throttleTask?.cancel()
        throttleTask = nil
        pendingSnapshot = nil
        emitTerminal(terminalSnapshot)
    }

    /// 立即清空全部灵动岛（清空配置 / 切换账号 / 重置状态时调用）
    public func endAllImmediately() {
        throttleTask?.cancel()
        throttleTask = nil
        pendingSnapshot = nil
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        #if os(iOS) && canImport(ActivityKit)
        let all = Activity<LunaTaskLiveActivityAttributes>.activities
        currentActivity = nil
        for activity in all {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }

    private func scheduleOrEmit(snapshot: LunaLiveActivitySnapshot) {
        let now = Date()
        let action = LunaLiveActivityDecisionEngine.evaluateUpdateThrottle(
            previous: lastEmittedSnapshot,
            next: snapshot,
            lastEmittedAt: lastEmittedAt,
            now: now
        )
        switch action {
        case .skipDuplicate:
            return
        case .emitImmediately:
            throttleTask?.cancel()
            throttleTask = nil
            pendingSnapshot = nil
            emitActive(snapshot, now: now)
        case .deferUntil(let delaySeconds):
            pendingSnapshot = snapshot
            guard throttleTask == nil else { return }
            throttleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(delaySeconds * 1000.0)))
                guard let self, !Task.isCancelled else { return }
                self.throttleTask = nil
                if let queued = self.pendingSnapshot {
                    self.pendingSnapshot = nil
                    self.emitActive(queued, now: Date())
                }
            }
        }
    }

    private func emitActive(_ snapshot: LunaLiveActivitySnapshot, now: Date) {
        #if os(iOS) && canImport(ActivityKit)
        let authInfo = ActivityAuthorizationInfo()
        guard authInfo.areActivitiesEnabled else {
            return
        }
        let state = makeContentState(from: snapshot, now: now)
        let staleDate = now.addingTimeInterval(30 * 60)
        let content = ActivityContent(state: state, staleDate: staleDate)

        if let active = resolvedActiveActivity() {
            lastEmittedSnapshot = snapshot
            lastEmittedAt = now
            Task { await active.update(content) }
            return
        }

        do {
            let created = try Activity<LunaTaskLiveActivityAttributes>.request(
                attributes: LunaTaskLiveActivityAttributes(sessionKey: "luna-active-task"),
                content: content,
                pushType: nil
            )
            currentActivity = created
            lastEmittedSnapshot = snapshot
            lastEmittedAt = now
        } catch {
            // 后台受限或系统拒绝上岛时静默降级，绝不崩溃、绝不弹打扰窗
            LunaLog.ui.debug("live activity request skipped: \(error.localizedDescription, privacy: .public)")
        }
        #else
        lastEmittedSnapshot = snapshot
        lastEmittedAt = now
        #endif
    }

    private func emitTerminal(_ snapshot: LunaLiveActivitySnapshot) {
        #if os(iOS) && canImport(ActivityKit)
        guard let active = resolvedActiveActivity() else {
            lastEmittedSnapshot = nil
            lastEmittedAt = nil
            return
        }
        let now = Date()
        let state = makeContentState(from: snapshot, now: now)
        let delay = LunaLiveActivityDecisionEngine.dismissDelay(for: snapshot.phase)
        let content = ActivityContent(state: state, staleDate: nil)
        let policy: ActivityUIDismissalPolicy = delay > 0
            ? .after(now.addingTimeInterval(delay))
            : .immediate
        currentActivity = nil
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        Task { await active.end(content, dismissalPolicy: policy) }
        #else
        lastEmittedSnapshot = nil
        lastEmittedAt = nil
        #endif
    }

    #if os(iOS) && canImport(ActivityKit)
    private func resolvedActiveActivity() -> Activity<LunaTaskLiveActivityAttributes>? {
        if let cur = currentActivity, cur.activityState == .active {
            return cur
        }
        let existing = Activity<LunaTaskLiveActivityAttributes>.activities.filter { $0.activityState == .active }
        if let first = existing.first {
            currentActivity = first
            for extra in existing.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
            return first
        }
        currentActivity = nil
        return nil
    }

    private func makeContentState(from s: LunaLiveActivitySnapshot, now: Date) -> LunaTaskLiveActivityAttributes.ContentState {
        LunaTaskLiveActivityAttributes.ContentState(
            botId: s.botId,
            botName: s.botName,
            threadId: s.threadId,
            taskTitle: s.taskTitle,
            isPrimary: s.isPrimary,
            phase: s.phase,
            statusText: s.statusText,
            stepCount: s.stepCount,
            progress: s.progress,
            activeTaskCount: s.activeTaskCount,
            startedAt: s.startedAt,
            finishedElapsedSeconds: s.finishedElapsedSeconds,
            updatedAt: now
        )
    }
    #endif
}
