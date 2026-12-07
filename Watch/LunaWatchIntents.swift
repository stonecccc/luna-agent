import AppIntents

/// 快捷指令动作：开始手表语音日记录音。
struct StartVoiceDiaryIntent: AppIntent {
    static var title: LocalizedStringResource = "开始语音日记录音"
    static var description = IntentDescription("在 Luna 手表端一键开始语音日记录音；已在录音时不做任何事。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let recorder = WatchDiaryRecorder.shared
        if !recorder.isAllDayActive {
            await recorder.startAllDayRecording()
        }
        return .result()
    }
}

/// 快捷指令动作：停止手表语音日记录音并回传手机。
struct StopVoiceDiaryIntent: AppIntent {
    static var title: LocalizedStringResource = "停止语音日记录音"
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let recorder = WatchDiaryRecorder.shared
        if recorder.isAllDayActive {
            recorder.stopAllDayRecording()
        }
        return .result()
    }
}

struct LunaWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVoiceDiaryIntent(),
            phrases: ["用 \(.applicationName) 开始录音", "用 \(.applicationName) 开始语音日记"],
            shortTitle: "开始录音",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: StopVoiceDiaryIntent(),
            phrases: ["用 \(.applicationName) 停止录音", "用 \(.applicationName) 结束语音日记"],
            shortTitle: "停止录音",
            systemImageName: "stop.circle"
        )
    }
}
