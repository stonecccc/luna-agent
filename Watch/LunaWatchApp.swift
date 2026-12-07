import SwiftUI
@main
struct LunaWatchApp: App {
    @StateObject private var recorder = WatchDiaryRecorder.shared
    @StateObject private var notifications = WatchNotificationStore.shared
    var body: some Scene {
        WindowGroup {
            WatchRecorderHomeView(recorder: recorder, notifications: notifications)
                .onOpenURL { url in
                    if url.host == "toggle" {
                        recorder.toggleAllDayRecording()
                    } else if url.host == "start", !recorder.isAllDayActive {
                        Task { await recorder.startAllDayRecording() }
                    }
                }
        }
    }
}
