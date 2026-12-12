import LunaCore
import SwiftUI

// MARK: - 多说话人对话展示与一键改名

struct LunaWatchDiarySpeakerTurnsView: View {
    let segment: WatchDiarySegment
    var manager = LunaWatchDiaryManager.shared

    @State private var renamingSpeaker: String?
    @State private var renameDraft = ""

    private var turns: [WatchDiarySpeakerTurn] { segment.speakerTurns ?? [] }
    private var aliases: [String: String] { segment.speakerAliases ?? [:] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(turns) { turn in
                let displayName = WatchDiaryDiarizationParser.resolvedName(turn.speaker, aliases: aliases)
                let color = speakerColor(for: turn.speaker)
                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        renamingSpeaker = turn.speaker
                        renameDraft = displayName
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(color)
                                .frame(width: 7, height: 7)
                            Text(displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(color)
                            Image(systemName: "pencil")
                                .font(.system(size: 9))
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                    }
                    .buttonStyle(.plain)

                    Text(turn.text)
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.primaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        }
        .alert(
            "修改说话人名称",
            isPresented: Binding(
                get: { renamingSpeaker != nil },
                set: { if !$0 { renamingSpeaker = nil } }
            )
        ) {
            TextField("例如：我、客户、同事", text: $renameDraft)
            Button("取消", role: .cancel) { renamingSpeaker = nil }
            Button("保存") {
                if let raw = renamingSpeaker {
                    manager.renameSpeaker(segmentId: segment.id, rawSpeaker: raw, newName: renameDraft)
                }
                renamingSpeaker = nil
            }
        } message: {
            Text("修改后会自动替换这段录音里该说话人的全部发言。")
        }
    }

    private func speakerColor(for rawSpeaker: String) -> Color {
        let palette: [Color] = [
            LunaColors.accent,
            LunaColors.success,
            LunaColors.warning,
            Color(red: 0.90, green: 0.42, blue: 0.30),
        ]
        let order = turns.reduce(into: [String]()) { list, item in
            if !list.contains(item.speaker) { list.append(item.speaker) }
        }
        let idx = order.firstIndex(of: rawSpeaker) ?? 0
        return palette[idx % palette.count]
    }
}

// MARK: - iPhone 端配套「手表心情与检测频率」设置区块（与手表双向同步）

struct LunaWatchMoodSettingsSection: View {
    @Bindable private var manager = LunaWatchDiaryManager.shared

    private var intervalBinding: Binding<WatchMoodCheckInterval> {
        Binding(
            get: { WatchMoodCheckInterval(rawValue: manager.settings.watchMoodCheckIntervalMinutes) ?? .minutes30 },
            set: { newValue in
                manager.settings.watchMoodCheckIntervalMinutes = newValue.rawValue
                manager.saveSettings()
                manager.syncWatchPreferencesToWatch()
            }
        )
    }

    var body: some View {
        Section {
            Toggle("手表用心情显示状态", isOn: $manager.settings.watchMoodDisplayEnabled)
            Picker("表盘自动检测频率", selection: intervalBinding) {
                ForEach(WatchMoodCheckInterval.allCases) { interval in
                    Text(interval.title).tag(interval)
                }
            }
        } header: {
            Text("手表心情与表盘")
        } footer: {
            Text(
                "开启后手表与表盘会显示「状态满格 / 平静舒适 / 略显疲惫」等温和心情；关闭则显示原始数值。想让手表约每 15 分钟自动出新数据，可在苹果「健康 → 心脏」打开高密监测（房颤历史），或随时在手表「正念 · 呼吸」测 1 分钟立刻更新。"
            )
        }
        .onChange(of: manager.settings.watchMoodDisplayEnabled) { _, _ in
            manager.saveSettings()
            manager.syncWatchPreferencesToWatch()
        }
    }
}
