import SwiftUI

/// 设置页「聊天工作台」分级开关视图（通用版默认开，专业版按服务端能力清单或手动开）
struct LunaChatWorkspacesSettingsView: View {
    private var modeStore = LunaChatWorkspaceModeStore.shared
    private var caps = ServerCapabilitiesStore.shared

    private var generalModes: [LunaChatWorkspaceMode] {
        LunaChatWorkspaceMode.specializedModes.filter(\.isGeneralConsumerMode)
    }

    private var proModes: [LunaChatWorkspaceMode] {
        LunaChatWorkspaceMode.specializedModes.filter(\.isProMode)
    }

    var body: some View {
        Form {
            Section {
                ForEach(generalModes) { mode in
                    workspaceToggleRow(mode)
                }
            } header: {
                Text("通用工作台（默认开启）")
            } footer: {
                Text("聊到会议录音或视频制作时，会自动浮现对应的快捷操作栏，也可在聊天右上角随时收起。")
            }

            Section {
                ForEach(proModes) { mode in
                    workspaceToggleRow(mode)
                }
            } header: {
                Text("专业工作台（按需开启）")
            } footer: {
                Text("连上完整电脑端时会自动按已配能力开启；若只需日常聊天，保持关闭即可，避免无关场景误跳。")
            }

            if !modeStore.enabledOverrides.isEmpty {
                Section {
                    Button("恢复跟随服务端默认") {
                        LunaHaptics.selection()
                        modeStore.resetModeEnableOverrides()
                    }
                }
            }
        }
        .lunaReadableWidth(780)
        .navigationTitle("聊天工作台")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func workspaceToggleRow(_ mode: LunaChatWorkspaceMode) -> some View {
        Toggle(isOn: Binding(
            get: { modeStore.isModeEnabled(mode) },
            set: { newValue in
                LunaHaptics.selection()
                modeStore.setModeEnabled(newValue, for: mode)
            }
        )) {
            HStack(spacing: 11) {
                Image(systemName: mode.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(mode.accentColor)
                    .frame(width: 30, height: 30)
                    .background(mode.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(mode.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Text(modeStore.enabledSourceLabel(for: mode))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(LunaColors.secondaryBackground, in: Capsule())
                    }
                    Text(mode.settingsSubtitle)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("settings.chatWorkspace.\(mode.rawValue)")
    }
}
