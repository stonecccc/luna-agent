import SwiftUI

// MARK: - Luna 个人助理统一主页（单层清爽切换：健康与情境 / 语音日记 / 病历归档）

struct LunaPersonalAssistantView: View {
    @Bindable private var assistant = PersonalAssistantStore.shared
    @State private var showDiarySettings = false
    @State private var showPromptManager = false

    private var overview: PersonalAssistantOverview { assistant.overview }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionSwitcherBar

                if let notice = assistant.unifiedBriefNotice, !notice.isEmpty {
                    LunaNoticeBanner(title: "已发给「\(assistant.resolvedHealthBotName)」", message: notice, tone: .accent)
                }

                if overview.hasAnyDeniedContextPermission {
                    HStack(spacing: 10) {
                        Image(systemName: "location.slash.fill").foregroundStyle(LunaColors.warning)
                        Text("部分定位或日历权限在系统里被关闭，可一键前往系统设置开启。").font(.caption).foregroundStyle(LunaColors.primaryText)
                        Spacer(minLength: 4)
                        Button("去设置") { assistant.openSystemSettings() }
                            .font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                    }
                    .padding(11)
                    .background(LunaColors.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                switch assistant.selectedSection {
                case .health: LunaHealthScoreSectionView()
                case .diary: LunaWatchDiaryHomeView(embedded: true)
                case .medical: LunaMedicalUploadContentView()
                }
            }
            .lunaReadableWidth(1040)
            .padding(16)
        }
        #if os(iOS)
        .safeAreaPadding(.bottom, 96)
        #else
        .safeAreaPadding(.bottom, 24)
        #endif
        .background(LunaColors.background)
        .navigationTitle("Luna 个人助理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showPromptManager = true } label: { Image(systemName: "text.bubble") }.accessibilityLabel("语音提示词模板")
                Button { showDiarySettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("转写与模型设置")
                Button { Task { await assistant.refreshOnAppear() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新健康与情境")
            }
        }
        .task { await assistant.refreshOnAppear() }
        .sheet(isPresented: $showDiarySettings) { NavigationStack { LunaWatchDiarySettingsView() } }
        .sheet(isPresented: $showPromptManager) { NavigationStack { LunaWatchDiaryPromptManagerView() } }
    }

    private var sectionSwitcherBar: some View {
        HStack(spacing: 8) {
            quickPillButton(
                section: .health, icon: "heart.fill", title: "今日状态",
                value: overview.healthScore.map { "\($0)分 · \(overview.locationText)" } ?? overview.locationText,
                updatedAt: [overview.healthUpdatedAt, overview.aiAnalysisUpdatedAt, overview.contextUpdatedAt].compactMap { $0 }.max(),
                tint: overview.recoveryTone == "green" ? LunaColors.success : (overview.recoveryTone == "yellow" ? LunaColors.warning : (overview.recoveryTone == "red" ? LunaColors.danger : LunaColors.accent))
            )
            quickPillButton(
                section: .diary, icon: "waveform", title: "语音日记",
                value: overview.pendingTranscribeCount > 0 ? "\(overview.todayDiaryCount)段·待转\(overview.pendingTranscribeCount)" : "今日 \(overview.todayDiaryCount) 段",
                updatedAt: overview.watchDiaryUpdatedAt,
                tint: overview.pendingTranscribeCount > 0 ? LunaColors.warning : LunaColors.accent
            )
            quickPillButton(
                section: .medical, icon: "doc.text.fill", title: "病历记忆",
                value: overview.healthMemoryCount > 0 ? "\(overview.healthMemoryCount)要点·\(overview.medicalRecordsCount)份" : "\(overview.medicalRecordsCount) 份归档",
                updatedAt: overview.medicalUpdatedAt,
                tint: LunaColors.success
            )
        }
    }

    private func quickPillButton(section: PersonalAssistantSection, icon: String, title: String, value: String, updatedAt: Date?, tint: Color) -> some View {
        let active = assistant.selectedSection == section
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { assistant.selectedSection = section }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.caption2.weight(.semibold)).foregroundStyle(tint)
                    Text(title).font(.caption2.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? LunaColors.primaryText : LunaColors.secondaryText)
                }
                Text(value).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(PersonalAssistantRefreshTimeFormatter.label(for: updatedAt))
                    .font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 8)
            .background(active ? tint.opacity(0.15) : LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active ? tint.opacity(0.55) : LunaColors.separator.opacity(0.45), lineWidth: active ? 0.9 : 0.5))
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
    }
}
