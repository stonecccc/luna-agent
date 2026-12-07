import SwiftUI

// MARK: - 工作台唯一融合入口卡：Luna 个人助理

struct LunaPersonalAssistantEntryCard: View {
    private var assistant = PersonalAssistantStore.shared
    private var overview: PersonalAssistantOverview { assistant.overview }

    private var recoveryProgress: Double {
        overview.healthScore.map { min(max(Double($0) / 100.0, 0.06), 1.0) } ?? 0.0
    }

    private var ringColor: Color {
        guard let score = overview.healthScore else { return LunaColors.tertiaryText }
        return score >= 80 ? LunaColors.success : (score >= 60 ? LunaColors.accent : LunaColors.warning)
    }

    private var nextFocusTitle: String {
        if let travel = overview.nextTravelSummary, !travel.isEmpty { return travel }
        if overview.pendingTranscribeCount > 0 { return "待转写语音日记 \(overview.pendingTranscribeCount) 段" }
        return "睡眠 \(overview.sleepText) · 日程 \(overview.todayEventsCount) 项"
    }

    var body: some View {
        NavigationLink { LunaPersonalAssistantView() } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        Circle().stroke(LunaColors.surfaceElevated, lineWidth: 5)
                        Circle().trim(from: 0, to: max(recoveryProgress, 0.08))
                            .stroke(ringColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(overview.healthScore.map { "\($0)" } ?? "--")
                            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(LunaColors.primaryText)
                    }
                    .frame(width: 48, height: 48)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.accent)
                        Text(overview.locationText).font(.system(size: 11, weight: .medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(LunaColors.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("个人助理").font(.system(size: 11.5, weight: .medium)).foregroundStyle(LunaColors.secondaryText)
                        Text(nextFocusTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(LunaColors.primaryText)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText).padding(.bottom, 2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
            .padding(16)
            .lunaCardSurface(cornerRadius: 22)
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
    }
}

// MARK: - PersonalAssistant 模块共享 UI 组件

extension View {
    func paSectionCard(padding: CGFloat = 13, radius: CGFloat = 14) -> some View {
        self.padding(padding).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func paInnerBox(padding: CGFloat = 9, radius: CGFloat = 10) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct PACardHeader: View {
    let title: String
    let icon: String
    var updatedAt: Date? = nil
    var countPrefix: String? = nil

    var body: some View {
        HStack {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            Spacer()
            let ts = PersonalAssistantRefreshTimeFormatter.label(for: updatedAt)
            Text(countPrefix.map { "\($0) · \(ts)" } ?? ts).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
        }
    }
}

struct PAStatTile: View {
    var icon: String? = nil
    var tint: Color = LunaColors.accent
    let title: String
    let value: String
    var updatedAt: Date? = nil
    var showChevron: Bool = false
    var background: Color = LunaColors.secondaryBackground

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.caption2.weight(.semibold)).foregroundStyle(tint) }
                Text(title).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                if showChevron {
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                }
            }
            Text(value).font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(value == "暂无" ? LunaColors.secondaryText : LunaColors.primaryText)
                .lineLimit(updatedAt != nil ? 2 : 1).minimumScaleFactor(0.8)
            if let updatedAt {
                Text(PersonalAssistantRefreshTimeFormatter.label(for: updatedAt))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText.opacity(0.85)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(updatedAt != nil ? 9 : 12)
        .background(background, in: RoundedRectangle(cornerRadius: updatedAt != nil ? 10 : 12, style: .continuous))
    }
}

struct PADatePickerSheet: View {
    let title: String
    let pickerLabel: String
    let hintText: String
    @Binding var selection: Date
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                DatePicker(pickerLabel, selection: $selection, in: ...Calendar.current.startOfDay(for: Date()), displayedComponents: [.date])
                    .datePickerStyle(.graphical).padding(.horizontal)
                Text(hintText).font(.caption).foregroundStyle(LunaColors.secondaryText).padding(.horizontal)
                Spacer()
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { isPresented = false } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct PABotSwitchMenu: View {
    let autoMatchLabel: String
    @Binding var overrideId: String

    var body: some View {
        Menu {
            Button { overrideId = "" } label: {
                Label(autoMatchLabel, systemImage: overrideId.isEmpty ? "checkmark" : "sparkles")
            }
            Divider()
            ForEach(LunaMausBotStore.shared.bots) { bot in
                Button { overrideId = bot.id } label: {
                    Label(bot.name, systemImage: overrideId == bot.id ? "checkmark" : "person.crop.circle")
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("切换助手").font(.caption2.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(LunaColors.accent)
        }
    }
}
