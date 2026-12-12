import Foundation
import LunaWatchCore
#if canImport(WidgetKit)
    import WidgetKit
#endif

// MARK: - 手表 App 与表盘小组件共享快照仓库

enum WatchMoodSharedStore {
    static let appGroupIdentifier = "group.ai.llmrelay.pilink.watch"
    static let moodWidgetKind = "LunaWatchMoodWidget"
    static let quickRecordWidgetKind = "LunaWatchQuickRecordWidget"

    private static let snapshotKey = "luna.watch.mood.snapshot.v1"
    private static let budgetKey = "luna.watch.widget.reloadBudget.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static func loadSnapshot() -> WatchMoodSharedSnapshot {
        guard let data = defaults.data(forKey: snapshotKey),
              let decoded = try? JSONDecoder().decode(WatchMoodSharedSnapshot.self, from: data)
        else {
            return WatchMoodSharedSnapshot()
        }
        return decoded
    }

    static func saveSnapshot(
        _ snapshot: WatchMoodSharedSnapshot,
        requestWidgetReload: Bool = true,
        forceReload: Bool = false
    ) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: snapshotKey)
        }
        guard requestWidgetReload else { return }
        reloadWidgetsIfAllowed(force: forceReload)
    }

    static func updateRecordingState(isRecording: Bool, pendingCount: Int) {
        var current = loadSnapshot()
        guard current.isRecordingActive != isRecording || current.pendingUploadCount != pendingCount else {
            return
        }
        current.isRecordingActive = isRecording
        current.pendingUploadCount = pendingCount
        current.updatedAt = Date()
        saveSnapshot(current, requestWidgetReload: true, forceReload: false)
    }

    static func reloadWidgetsIfAllowed(force: Bool = false) {
        #if canImport(WidgetKit)
            let todayKey = currentDayKey()
            var budget = loadBudget(defaultDayKey: todayKey)
            guard force || budget.consumeIfAllowed(forDayKey: todayKey) else { return }
            if force {
                _ = budget.consumeIfAllowed(forDayKey: todayKey)
            }
            saveBudget(budget)
            WidgetCenter.shared.reloadTimelines(ofKind: moodWidgetKind)
            WidgetCenter.shared.reloadTimelines(ofKind: quickRecordWidgetKind)
        #endif
    }

    private static func loadBudget(defaultDayKey: String) -> WatchWidgetReloadBudget {
        guard let data = defaults.data(forKey: budgetKey),
              let decoded = try? JSONDecoder().decode(WatchWidgetReloadBudget.self, from: data)
        else {
            return WatchWidgetReloadBudget(dayKey: defaultDayKey, usedCount: 0)
        }
        return decoded
    }

    private static func saveBudget(_ budget: WatchWidgetReloadBudget) {
        if let data = try? JSONEncoder().encode(budget) {
            defaults.set(data, forKey: budgetKey)
        }
    }

    private static func currentDayKey() -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }
}
