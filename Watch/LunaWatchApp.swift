import SwiftUI
import WatchKit

final class LunaWatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refreshTask = task as? WKApplicationRefreshBackgroundTask {
                Task { @MainActor in
                    await WatchMoodManager.shared.refreshNow(userInitiated: false)
                    WatchDiaryRecorder.shared.flushPendingQueue()
                    refreshTask.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

@main
struct LunaWatchApp: App {
    @WKApplicationDelegateAdaptor(LunaWatchAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    private var recorder = WatchDiaryRecorder.shared
    private var mood = WatchMoodManager.shared
    private var notifications = WatchNotificationStore.shared
    @State private var selectedTab: WatchRootTab = .record

    var body: some Scene {
        WindowGroup {
            WatchRecorderHomeView(
                recorder: recorder,
                mood: mood,
                notifications: notifications,
                selectedTab: $selectedTab
            )
            .onOpenURL { url in
                switch url.host {
                case "toggle":
                    selectedTab = .record
                    recorder.toggleAllDayRecording()
                case "start":
                    selectedTab = .record
                    if !recorder.isAllDayActive {
                        Task { await recorder.startAllDayRecording() }
                    }
                case "mood":
                    selectedTab = .mood
                    Task { await mood.refreshNow(userInitiated: false) }
                default:
                    break
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    recorder.handleSceneBecameActive()
                }
            }
        }
    }
}
