import SwiftUI

// MARK: - 自动规则极简列表、新建弹窗与详情时间轴（嵌入集团公告板，闹钟风极简交互）

struct LunaTriggersContentView: View {
    private var triggerStore = LunaTriggerStore.shared
    private var notificationsStore = LunaUnifiedNotificationsStore.shared
    @Binding var showCreateSheet: Bool
    @State private var selectedFilter: LunaTriggerFilter = .all
    @State private var ruleToDelete: LunaTriggerRuleCard? = nil

    private var displayedRules: [LunaTriggerRuleCard] { triggerStore.filteredRules(for: selectedFilter) }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    unifiedNotificationEntryBar
                    filterStrip
                    if let notice = triggerStore.actionNotice, !notice.isEmpty {
                        LunaStatusBanner(icon: "checkmark.circle.fill", text: notice, tint: LunaColors.success)
                    }
                    if let err = triggerStore.lastError, !err.isEmpty {
                        LunaStatusBanner(icon: "exclamationmark.triangle.fill", text: err, tint: LunaColors.warning, actionTitle: "重试") {
                            Task { await triggerStore.refresh(filter: .all, silent: false) }
                        }
                    }
                    if !triggerStore.isConfigured {
                        LunaEmptyStateCard(icon: "desktopcomputer.and.arrow.down", title: "先连接你的电脑端服务", subtitle: "连上后，就能像设闹钟一样管理每天的自动规则，到点或出片后自动帮你办好。", actionTitle: "立即去连接") {
                            LunaOnboardingState.shared.reopen()
                        }
                    } else if triggerStore.isLoading && displayedRules.isEmpty {
                        HStack(spacing: 10) { ProgressView(); Text("正在同步自动规则…").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }
                            .frame(maxWidth: .infinity).padding(28).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else if displayedRules.isEmpty {
                        LunaEmptyStateCard(
                            icon: selectedFilter == .attention ? "checkmark.seal.fill" : "alarm",
                            title: emptyTitle, subtitle: emptySubtitle,
                            tint: selectedFilter == .attention ? LunaColors.success : LunaColors.accent,
                            actionTitle: selectedFilter == .all ? "新建一条自动规则" : "查看全部规则"
                        ) { if selectedFilter == .all { showCreateSheet = true } else { selectedFilter = .all } }
                    } else {
                        ForEach(displayedRules) { rule in
                            LunaTriggerAlarmRow(rule: rule, isBusy: triggerStore.isRuleBusy(rule.id), onToggle: { nextActive in
                                LunaHaptics.selection(); Task { await triggerStore.toggleRule(rule, toActive: nextActive) }
                            }, onRequestDelete: { ruleToDelete = rule })
                        }
                    }
                    Color.clear.frame(height: triggerStore.undoBanner == nil ? 12 : 76)
                }
                .lunaReadableWidth(860).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 16)
            }
            .background(LunaColors.groupedBackground.ignoresSafeArea())
            .refreshable { await triggerStore.refresh(filter: .all, silent: false) }

            if let banner = triggerStore.undoBanner {
                undoToastBar(banner).transition(.move(edge: .bottom).combined(with: .opacity)).padding(.horizontal, 16).padding(.bottom, 14)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: triggerStore.undoBanner?.id)
        .task {
            async let tr: Void = triggerStore.refreshIfNeeded(force: false)
            async let nf: Void = notificationsStore.refreshIfNeeded(force: false)
            _ = await (tr, nf)
        }
        .sheet(isPresented: $showCreateSheet) { LunaTriggerCreateSheet() }
        .confirmationDialog("删除这条自动规则？", isPresented: Binding(get: { ruleToDelete != nil }, set: { if !$0 { ruleToDelete = nil } }), titleVisibility: .visible) {
            if let target = ruleToDelete {
                Button("删除「\(target.name)」", role: .destructive) {
                    ruleToDelete = nil; Task { _ = await triggerStore.deleteRule(target, hardDelete: true) }
                }
            }
            Button("取消", role: .cancel) { ruleToDelete = nil }
        } message: { Text("删除后可在 8 秒内点击底部「撤销」恢复。") }
    }

    private var unifiedNotificationEntryBar: some View {
        NavigationLink { LunaNotificationPreferencesView(isPresentedAsSheet: false) } label: {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .frame(width: 28, height: 28)
                    .background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("通知偏好（手机与飞书）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(notificationsStore.settingsSummaryText)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("triggers.unifiedNotifications")
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LunaTriggerFilter.allCases) { filter in
                    let isSelected = selectedFilter == filter, count = triggerStore.counts.count(for: filter)
                    let isAlert = filter == .attention && count > 0
                    Button { LunaHaptics.selection(); selectedFilter = filter } label: {
                        HStack(spacing: 5) {
                            if isAlert { Circle().fill(isSelected ? .white : LunaColors.danger).frame(width: 6, height: 6) }
                            Text(filter.title).font(.caption.weight(.semibold))
                            if count > 0 {
                                Text("\(count)").font(.caption2.weight(.bold).monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(isSelected ? Color.white.opacity(0.22) : (isAlert ? LunaColors.danger.opacity(0.15) : LunaColors.surfaceElevated), in: Capsule())
                            }
                        }
                        .foregroundStyle(isSelected ? .white : (isAlert ? LunaColors.danger : LunaColors.primaryText))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(isSelected ? (isAlert ? LunaColors.danger : LunaColors.accent) : LunaColors.elevatedCard, in: Capsule())
                        .overlay(Capsule().stroke(isSelected ? .clear : LunaColors.cardBorder, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }.padding(.vertical, 2)
        }
    }

    private func undoToastBar(_ banner: LunaTriggerUndoBanner) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(LunaColors.success).font(.body)
            Text(banner.message).font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
            Spacer(minLength: 4)
            Button { LunaHaptics.selection(); Task { await triggerStore.undoLastChange() } } label: {
                if triggerStore.isUndoing { ProgressView().controlSize(.mini) }
                else { Text("撤销").font(.subheadline.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 6).background(LunaColors.accent, in: Capsule()) }
            }.buttonStyle(.plain).disabled(triggerStore.isUndoing)
            Button { triggerStore.dismissUndoBanner() } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(LunaColors.secondaryText)
            }.buttonStyle(.plain).accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6).frame(maxWidth: 560)
    }

    private var emptyTitle: String {
        switch selectedFilter { case .all: return "还没有自动规则"; case .attention: return "一切顺畅，没有需要处理的规则"; case .active: return "当前没有运行中的规则"; case .paused: return "当前没有已暂停的规则" }
    }
    private var emptySubtitle: String {
        switch selectedFilter {
        case .all: return "点右上角「+ 新建」，选个现成场景，几秒钟就能让助手按规则自动干活。"
        case .attention: return "所有已开启的自动规则都运行正常。"
        case .active: return "拨动任意规则右侧的开关，就能立刻开启运行。"
        case .paused: return "你暂停的规则会安全停在这里，绝不会自己偷偷开启。"
        }
    }
}

private struct LunaTriggerAlarmRow: View {
    let rule: LunaTriggerRuleCard; let isBusy: Bool; let onToggle: (Bool) -> Void; let onRequestDelete: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            NavigationLink { LunaTriggerDetailView(ruleId: rule.id, initialRule: rule) } label: {
                HStack(alignment: .center, spacing: 11) {
                    Circle().fill(rule.dotColor).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.name).font(.headline).foregroundStyle(rule.active ? LunaColors.primaryText : LunaColors.secondaryText).lineLimit(1)
                        Text(rule.triggerPlain).font(.subheadline).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                        if rule.needsAttention || rule.statusDot == "yellow" || rule.statusDot == "blue" {
                            Text(rule.statusText).font(.caption.weight(.medium)).foregroundStyle(rule.dotColor).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if isBusy { ProgressView().controlSize(.small).frame(width: 51, height: 31) }
            else {
                Toggle("", isOn: Binding(get: { rule.active }, set: onToggle)).labelsHidden().tint(LunaColors.success)
                    .disabled(rule.isRetired).accessibilityLabel(rule.active ? "暂停「\(rule.name)」" : "开启「\(rule.name)」")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(rule.needsAttention ? LunaColors.danger.opacity(0.42) : LunaColors.cardBorder, lineWidth: rule.needsAttention ? 1.2 : 1))
        .contextMenu {
            Button { onToggle(!rule.active) } label: { Label(rule.active ? "暂停这条规则" : "开启这条规则", systemImage: rule.active ? "pause.circle" : "play.circle") }.disabled(rule.isRetired)
            Button(role: .destructive, action: onRequestDelete) { Label("删除规则", systemImage: "trash") }
        }
    }
}

// MARK: - 新建自动规则弹窗（4 类模板 + 更多设置折叠）

struct LunaTriggerCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var triggerStore = LunaTriggerStore.shared
    private var maus = LunaMausBotStore.shared

    private enum NextActionMode: String, CaseIterable, Identifiable {
        case notify = "notify", dispatchBot = "dispatch_bot"
        var id: String { rawValue }
        var title: String { self == .notify ? "发消息提醒我" : "派给助手继续办" }
    }

    @State private var selectedType: LunaTriggerTemplateType = .schedule
    @State private var ruleName = ""
    @State private var scheduleTime: Date = {
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); c.hour = 9; c.minute = 0
        return Calendar.current.date(from: c) ?? Date()
    }()
    @State private var watchFolder = ""; @State private var fileGlob = "*.mp4"
    @State private var sourceBotId = ""; @State private var hookId = ""; @State private var secretRef = ""
    @State private var nextAction: NextActionMode = .notify
    @State private var targetBotId = ""; @State private var actionMessage = ""
    @State private var showMoreSettings = false; @State private var runOnceOnly = false; @State private var startActive = true
    @State private var stableSeconds = 5; @State private var customNotifyTitle = ""; @State private var formError: String? = nil

    private var availableBots: [LunaMausBot] { maus.bots }
    private var selectedTemplate: LunaTriggerTemplate? { triggerStore.templates.first { $0.kind == selectedType } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    templatePickerSection
                    coreFieldsCard
                    actionCard
                    moreSettingsSection
                    if let err = formError, !err.isEmpty { LunaStatusBanner(icon: "exclamationmark.circle.fill", text: err, tint: LunaColors.danger) }
                    Button { Task { await submit() } } label: {
                        HStack(spacing: 8) {
                            if triggerStore.isSaving { ProgressView().tint(.white) }
                            Text(startActive ? "创建并开启规则" : "创建规则（先暂停）").font(.headline)
                        }
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(canSubmit ? LunaColors.accent : LunaColors.secondaryText.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.985)).disabled(!canSubmit || triggerStore.isSaving)
                }.lunaReadableWidth(680).padding(16)
            }
            .background(LunaColors.groupedBackground.ignoresSafeArea())
            .navigationTitle("新建自动规则")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .task {
                await triggerStore.fetchTemplatesIfNeeded()
                if sourceBotId.isEmpty, let first = availableBots.first { sourceBotId = first.id }
                if targetBotId.isEmpty, let first = availableBots.first { targetBotId = first.id }
            }
        }
    }

    private func styledInput(_ label: String, placeholder: String, text: Binding<String>, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !label.isEmpty { Text(label).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText) }
            Group {
                if multiline { TextField(placeholder, text: text, axis: .vertical).lineLimit(2...4) }
                else { TextField(placeholder, text: text) }
            }
            .textFieldStyle(.plain).padding(.horizontal, 12).padding(.vertical, 10)
            .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func botMenuPicker(title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) { ForEach(availableBots) { Text($0.name).tag($0.id) } }
            .pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var templatePickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选一个场景").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(LunaTriggerTemplateType.allCases) { kind in
                    let isSelected = selectedType == kind, serverTpl = triggerStore.templates.first { $0.kind == kind }
                    Button { LunaHaptics.selection(); selectedType = kind; formError = nil } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: kind.icon).font(.subheadline.weight(.semibold)).foregroundStyle(isSelected ? .white : kind.tint)
                                    .frame(width: 28, height: 28).background(isSelected ? kind.tint : kind.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                Spacer(minLength: 0)
                                if isSelected { Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.accent) }
                            }
                            Text(serverTpl?.title ?? kind.title).font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Text(serverTpl?.subtitle ?? kind.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                        .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isSelected ? LunaColors.accent : LunaColors.cardBorder, lineWidth: isSelected ? 1.6 : 1))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var coreFieldsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            styledInput("给规则起个名字", placeholder: namePlaceholder, text: $ruleName)
            Divider().overlay(LunaColors.separator)
            switch selectedType {
            case .schedule:
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("每天几点自动办").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("按当前时区每天准时执行").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    DatePicker("", selection: $scheduleTime, displayedComponents: .hourAndMinute).labelsHidden()
                }
            case .fileReady:
                styledInput("盯着哪个文件夹", placeholder: "例如：output/videos", text: $watchFolder)
                styledInput("关注哪种文件", placeholder: "例如：*.mp4", text: $fileGlob)
            case .botEvent:
                if availableBots.isEmpty { styledInput("等哪位助手干完活", placeholder: "输入助手标识", text: $sourceBotId) }
                else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("等哪位助手干完活").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        botMenuPicker(title: "选择助手", selection: $sourceBotId)
                    }
                }
            case .webhook:
                styledInput("外部回调代号", placeholder: "例如：render-done（留空将自动生成）", text: $hookId)
            }
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("满足条件后做什么").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
            Picker("触发后动作", selection: $nextAction) { ForEach(NextActionMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            if nextAction == .dispatchBot && !availableBots.isEmpty { botMenuPicker(title: "交给哪位助手", selection: $targetBotId) }
            styledInput("", placeholder: nextAction == .dispatchBot ? "交代助手做什么（留空使用默认说明）" : "提醒内容（留空自动生成一句话提醒）", text: $actionMessage, multiline: true)
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
    }

    private var moreSettingsSection: some View {
        DisclosureGroup(isExpanded: $showMoreSettings) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("创建后立刻开启", isOn: $startActive).font(.subheadline)
                Toggle("只自动办这一次（办完自动暂停）", isOn: $runOnceOnly).font(.subheadline)
                if selectedType == .fileReady { Stepper("文件写完后再多等 \(stableSeconds) 秒确认", value: $stableSeconds, in: 2...30).font(.subheadline) }
                if selectedType == .webhook { styledInput("安全校验密钥名称（可选）", placeholder: "例如：HOOK_RENDER_SECRET", text: $secretRef) }
                if nextAction == .notify { styledInput("自定义提醒标题（可选）", placeholder: "默认使用规则名称", text: $customNotifyTitle) }
            }.padding(.top, 10)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                Text("更多设置").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                Text("已按推荐配好").font(.caption2).foregroundStyle(LunaColors.secondaryText)
            }
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
    }

    private var namePlaceholder: String {
        if let p = selectedTemplate?.fields.first(where: { $0.name == "name" })?.placeholder, !p.isEmpty { return p }
        switch selectedType {
        case .schedule: return "例如：每天早上汇总待办"; case .fileReady: return "例如：视频出片自动提醒我"
        case .botEvent: return "例如：整理完纪要后通知我"; case .webhook: return "例如：云端任务完成提醒我"
        }
    }

    private var canSubmit: Bool {
        guard !ruleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch selectedType {
        case .fileReady: return !watchFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .botEvent: return !sourceBotId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return true
        }
    }

    private func submit() async {
        formError = nil
        let trimmedName = ruleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { formError = "请先给这条规则起个名字。"; return }
        var payload: [String: Any] = ["templateType": selectedType.rawValue, "name": trimmedName, "intent": startActive ? "active" : "paused", "once": runOnceOnly, "action_type": nextAction.rawValue]
        switch selectedType {
        case .schedule:
            let c = Calendar.current.dateComponents([.hour, .minute], from: scheduleTime)
            payload["time"] = String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0)
        case .fileReady:
            let dir = watchFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dir.isEmpty else { formError = "请填写要盯着的文件夹路径。"; return }
            let g = fileGlob.trimmingCharacters(in: .whitespacesAndNewlines)
            payload["path"] = dir; payload["glob"] = g.isEmpty ? "*" : g; payload["stable_ms"] = stableSeconds * 1000
        case .botEvent:
            let bid = sourceBotId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bid.isEmpty else { formError = "请选择要等待哪位助手干完。"; return }
            payload["bot_id"] = bid; if let b = availableBots.first(where: { $0.id == bid }) { payload["bot_name"] = b.name }
        case .webhook:
            let hid = hookId.trimmingCharacters(in: .whitespacesAndNewlines); if !hid.isEmpty { payload["hook_id"] = hid }
            let sec = secretRef.trimmingCharacters(in: .whitespacesAndNewlines); if !sec.isEmpty { payload["secret_ref"] = sec }
        }
        let msg = actionMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if nextAction == .dispatchBot {
            if !targetBotId.isEmpty { payload["target_bot_id"] = targetBotId }
            if !msg.isEmpty { payload["action_message"] = msg }
        } else {
            let t = customNotifyTitle.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { payload["notify_title"] = t }
            if !msg.isEmpty { payload["notify_body"] = msg }
        }
        let res = await triggerStore.createRule(payload: payload)
        if res.ok { LunaHaptics.success(); dismiss() } else { formError = res.errorMessage ?? "创建没成功，请再试一次。" }
    }
}

// MARK: - 规则详情与最近 10 次步骤时间轴页

struct LunaTriggerDetailView: View {
    let ruleId: String; let initialRule: LunaTriggerRuleCard
    @Environment(\.dismiss) private var dismiss
    private var triggerStore = LunaTriggerStore.shared
    @State private var feedbackMessage: String? = nil; @State private var feedbackIsError = false; @State private var showDeleteConfirm = false

    private var rule: LunaTriggerRuleCard { triggerStore.rules.first { $0.id == ruleId } ?? initialRule }
    private var runs: [LunaTriggerRun] { triggerStore.runsByRuleId[ruleId] ?? (rule.lastRun.map { [$0] } ?? []) }
    private var isLoadingDetail: Bool { triggerStore.detailLoadingRuleId == ruleId }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                headerCard
                if let msg = feedbackMessage, !msg.isEmpty {
                    LunaStatusBanner(icon: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", text: msg, tint: feedbackIsError ? LunaColors.warning : LunaColors.success)
                }
                if let err = triggerStore.detailErrorByRuleId[ruleId], !err.isEmpty {
                    LunaStatusBanner(icon: "wifi.exclamationmark", text: err, tint: LunaColors.warning, actionTitle: "重试") {
                        Task { await triggerStore.fetchDetail(ruleId: ruleId, limit: 10) }
                    }
                }
                HStack {
                    Text("最近 10 次执行记录").font(.subheadline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    if isLoadingDetail { ProgressView().controlSize(.mini) }
                }.padding(.top, 2)
                if isLoadingDetail && runs.isEmpty {
                    HStack(spacing: 10) { ProgressView(); Text("正在读取最近执行记录…").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }
                        .frame(maxWidth: .infinity).padding(24).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if runs.isEmpty {
                    LunaEmptyStateCard(icon: "clock.arrow.circlepath", title: "还没有执行记录", subtitle: "点上方「立即试跑」，马上就能看到每一步的执行结果。", tint: LunaColors.secondaryText)
                } else {
                    ForEach(runs) { run in
                        LunaTriggerRunCard(run: run, isRetrying: triggerStore.isRunBusy(run.id)) {
                            LunaHaptics.selection()
                            Task { let r = await triggerStore.retryRun(runId: run.id, ruleId: ruleId); feedbackIsError = !r.ok; feedbackMessage = r.message }
                        }
                    }
                }
            }.lunaReadableWidth(860).padding(16)
        }
        .background(LunaColors.groupedBackground.ignoresSafeArea()).navigationTitle(rule.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { Task { await triggerStore.fetchDetail(ruleId: ruleId, limit: 10) } } label: { Label("刷新记录", systemImage: "arrow.clockwise") }
                    Button(role: .destructive) { showDeleteConfirm = true } label: { Label("删除规则", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .refreshable { await triggerStore.fetchDetail(ruleId: ruleId, limit: 10) }
        .task { await triggerStore.fetchDetail(ruleId: ruleId, limit: 10) }
        .confirmationDialog("删除这条自动规则？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除「\(rule.name)」", role: .destructive) { Task { if await triggerStore.deleteRule(rule, hardDelete: true) { dismiss() } } }
            Button("取消", role: .cancel) {}
        } message: { Text("删除后可在 8 秒内于列表底部点击「撤销」恢复。") }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: rule.templateKind.icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(rule.templateKind.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.name).font(.headline).foregroundStyle(LunaColors.primaryText)
                    Text(rule.triggerPlain).font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { rule.active }, set: { next in LunaHaptics.selection(); Task { await triggerStore.toggleRule(rule, toActive: next) } }))
                    .labelsHidden().tint(LunaColors.success).disabled(rule.isRetired || triggerStore.isRuleBusy(rule.id))
            }
            HStack(spacing: 6) {
                Circle().fill(rule.dotColor).frame(width: 8, height: 8)
                Text(rule.statusText).font(.caption.weight(.medium)).foregroundStyle(rule.needsAttention ? LunaColors.danger : LunaColors.secondaryText)
            }
            Button {
                LunaHaptics.selection()
                Task { let r = await triggerStore.testRun(ruleId: ruleId); feedbackIsError = !r.ok; feedbackMessage = r.message }
            } label: {
                HStack(spacing: 6) {
                    if triggerStore.isRuleBusy(ruleId) { ProgressView().tint(.white).controlSize(.small) } else { Image(systemName: "play.fill").font(.caption.weight(.bold)) }
                    Text("立即试跑").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 11).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }.buttonStyle(LunaTactileButtonStyle(scale: 0.985)).disabled(triggerStore.isRuleBusy(ruleId))
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
    }
}

private struct LunaTriggerRunCard: View {
    let run: LunaTriggerRun; let isRetrying: Bool; let onRetry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(run.statusLabel).font(.caption.weight(.bold)).foregroundStyle(run.badgeColor)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(run.badgeColor.opacity(0.14), in: Capsule())
                Text(run.timeDisplayText).font(.caption.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                Spacer(minLength: 4)
                if run.canRetry {
                    Button(action: onRetry) {
                        HStack(spacing: 4) {
                            if isRetrying { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: "arrow.clockwise").font(.caption2.weight(.bold)) }
                            Text("立即重试").font(.caption.weight(.bold))
                        }.foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 5).background(LunaColors.danger, in: Capsule())
                    }.buttonStyle(.plain).disabled(isRetrying)
                }
            }
            if !run.plainError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                LunaStatusBanner(icon: "exclamationmark.circle.fill", text: run.plainError, tint: LunaColors.danger)
            } else if !run.plainSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(run.plainSummary).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if !run.steps.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(run.steps.enumerated()), id: \.element.id) { idx, step in
                        let isLast = idx == run.steps.count - 1
                        HStack(alignment: .top, spacing: 10) {
                            VStack(spacing: 0) {
                                Circle().fill(step.statusColor).frame(width: 8, height: 8).padding(.top, 4)
                                if !isLast { Rectangle().fill(LunaColors.separator).frame(width: 1.5).frame(minHeight: 20) }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(step.name).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                    Spacer(minLength: 4)
                                    if let dur = step.durationText { Text(dur).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.tertiaryText) }
                                    Text(step.statusLabel).font(.caption2.weight(.semibold)).foregroundStyle(step.statusColor)
                                }
                                if !step.plainError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(step.plainError).font(.caption2).foregroundStyle(LunaColors.danger).fixedSize(horizontal: false, vertical: true)
                                }
                            }.padding(.bottom, isLast ? 0 : 10)
                        }
                    }
                }.padding(.top, 2)
            }
        }
        .padding(14).background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(run.isFailed ? LunaColors.danger.opacity(0.35) : LunaColors.cardBorder, lineWidth: 1))
    }
}
