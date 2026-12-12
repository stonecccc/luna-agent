import LunaWatchCore
import SwiftUI

// MARK: - 第 3 屏「快捷设置」（严格 ≤ 3 项高频大白话开关 + 折叠提醒入口）

struct WatchQuickSettingsView: View {
    @Bindable var recorder: WatchDiaryRecorder
    @Bindable var mood: WatchMoodManager
    var notifications: WatchNotificationStore

    @State private var showNotificationsSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("用心情显示状态", isOn: displayAsMoodBinding)
                        .tint(WatchMoodPalette.appleBlue)

                    Picker("自动检测频率", selection: checkIntervalBinding) {
                        ForEach(WatchMoodCheckInterval.allCases) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                } header: {
                    Text("心情与状态")
                } footer: {
                    Text("开启后显示「平静/略累」等心情；按设定间隔读取最新健康状态，越频繁越耗电。")
                }

                Section {
                    Toggle("重要录音自动精修", isOn: $recorder.autoRefineImportantEnabled)
                        .tint(WatchMoodPalette.appleBlue)
                } header: {
                    Text("语音整理")
                } footer: {
                    Text("平时先秒出文字草稿；遇到开会、长聊等重要内容，自动整理得更准并分清是谁说的。")
                }

                if !notifications.items.isEmpty {
                    Section {
                        Button {
                            showNotificationsSheet = true
                        } label: {
                            HStack {
                                Label("手机提醒", systemImage: "bell.badge")
                                Spacer()
                                if notifications.unreadCount > 0 {
                                    Text("\(notifications.unreadCount)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(WatchMoodPalette.appleBlue)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("快捷设置")
        }
        .sheet(isPresented: $showNotificationsSheet) {
            WatchAlertsCompactSheet(notifications: notifications)
        }
    }

    private var displayAsMoodBinding: Binding<Bool> {
        Binding(
            get: { mood.displayAsMood },
            set: { mood.setDisplayAsMood($0) }
        )
    }

    private var checkIntervalBinding: Binding<WatchMoodCheckInterval> {
        Binding(
            get: { mood.checkInterval },
            set: { mood.setCheckInterval($0) }
        )
    }
}

private struct WatchAlertsCompactSheet: View {
    var notifications: WatchNotificationStore

    var body: some View {
        NavigationStack {
            List(notifications.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text(item.body)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    if let status = item.actionStatus, !status.isEmpty {
                        Text(status)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(WatchMoodPalette.safeGreen)
                    } else if item.isError {
                        HStack(spacing: 6) {
                            Button("一键修复") {
                                notifications.sendQuickAction(for: item, action: "fix")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(WatchMoodPalette.appleBlue)
                            .controlSize(.mini)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.vertical, 2)
            }
            .navigationTitle("手机提醒")
            .onAppear {
                notifications.markAllRead()
            }
        }
    }
}
