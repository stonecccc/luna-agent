import SwiftUI
import UserNotifications

// MARK: - 统一通知管理页面（手机推送 + 飞书通知统一总控，遵循苹果 PM 8 条原则）

struct LunaUnifiedNotificationsView: View {
    private var notifStore = LunaUnifiedNotificationsStore.shared
    @ObservedObject private var localManager = LunaNotificationManager.shared

    @State private var quietStartDate: Date = LunaQuietHoursConfig.date(fromHHMM: "23:00", fallbackHour: 23, fallbackMinute: 0)
    @State private var quietEndDate: Date = LunaQuietHoursConfig.date(fromHHMM: "07:30", fallbackHour: 7, fallbackMinute: 30)
    @State private var didSeedTimePickers = false

    private var routing: LunaNotificationRoutingConfig { notifStore.config.routing }
    private var appChannel: LunaNotificationChannelConfig { notifStore.config.channels.appPush }
    private var feishuChannel: LunaNotificationChannelConfig { notifStore.config.channels.feishu }
    private var boardChannel: LunaNotificationChannelConfig { notifStore.config.channels.board }
    private var quietHours: LunaQuietHoursConfig { notifStore.config.quietHours }
    private var runtime: LunaNotificationRuntimeInfo { notifStore.config.runtime }

    private var isSystemPushDenied: Bool {
        localManager.authorizationStatus == .denied
    }

    private var isSystemPushNotDetermined: Bool {
        localManager.authorizationStatus == .notDetermined
    }

    var body: some View {
        Form {
            feedbackSection
            routingMasterSection
            channelsSection
            quietHoursSection
            scenesMatrixSection
            testSection
        }
        .lunaReadableWidth(780)
        .navigationTitle("通知管理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task {
                        await localManager.refreshAuthorizationStatus()
                        await notifStore.refresh(silent: false)
                        syncPickersFromStore()
                    }
                } label: {
                    if notifStore.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(notifStore.isLoading)
                .accessibilityLabel("刷新通知设置")
            }
        }
        .task {
            await localManager.refreshAuthorizationStatus()
            syncPickersFromStore()
            await notifStore.refreshIfNeeded(force: true)
            syncPickersFromStore()
        }
        .onChange(of: notifStore.config.quietHours) { _, _ in
            syncPickersFromStore()
        }
    }

    // MARK: - 顶部即时反馈与运行状态提示

    @ViewBuilder
    private var feedbackSection: some View {
        if let msg = notifStore.statusMessage, !msg.isEmpty {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: notifStore.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notifStore.statusIsError ? LunaColors.danger : LunaColors.success)
                        .padding(.top, 2)
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(notifStore.statusIsError ? LunaColors.danger : LunaColors.primaryText)
                    Spacer(minLength: 4)
                    if notifStore.statusIsError && notifStore.hasRetryAction {
                        Button("重试") {
                            Task { await notifStore.performRetry() }
                        }
                        .font(.caption.weight(.semibold))
                    } else {
                        Button {
                            notifStore.clearBanner()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        } else if let err = notifStore.lastError, !err.isEmpty {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(LunaColors.warning)
                        .padding(.top, 2)
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer(minLength: 4)
                    Button("重试") {
                        Task { await notifStore.refresh(silent: false) }
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.vertical, 2)
            }
        }

        if runtime.quietHoursActive || runtime.quietQueueCount > 0 {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(LunaColors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(runtime.quietHoursActive ? "当前正处于夜间免打扰时段" : "有待汇总的夜间消息")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.primaryText)
                        if runtime.quietQueueCount > 0 {
                            Text("已暂存 \(runtime.quietQueueCount) 条普通提醒，次日早间自动汇总发送。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        } else {
                            Text("普通消息会自动暂存，严重故障仍会立即提醒。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 0. 全局通知总控与分级门槛

    private var routingMasterSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { routing.enabled },
                set: { next in
                    Task {
                        await notifStore.setRouting(enabled: next, minLevel: routing.minLevel)
                    }
                }
            )) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("接收所有通知")
                            .font(.body.weight(.semibold))
                        Text(routing.enabled ? "总开关已开启，按下方渠道与场景分发" : "已一键静音所有手机推送与飞书通知")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                } icon: {
                    Image(systemName: routing.enabled ? "bell.badge.fill" : "bell.slash.fill")
                        .foregroundStyle(routing.enabled ? LunaColors.accent : LunaColors.secondaryText)
                }
            }
            .tint(LunaColors.success)
            .disabled(notifStore.isSaving)

            if routing.enabled {
                Picker("提醒级别", selection: Binding(
                    get: { routing.minLevel },
                    set: { next in
                        guard next != routing.minLevel else { return }
                        Task {
                            await notifStore.setRouting(enabled: routing.enabled, minLevel: next)
                        }
                    }
                )) {
                    ForEach(routing.availableLevels) { level in
                        Text(level.label).tag(level.id)
                    }
                }
                .disabled(notifStore.isSaving)

                if !routing.currentLevelOption.description.isEmpty {
                    Text(routing.currentLevelOption.description)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
        } header: {
            Text("总控与提醒级别")
        }
    }

    // MARK: - 1. 统一通知渠道总开关

    private var channelsSection: some View {
        Section {
            // 手机推送渠道
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { appChannel.enabled },
                    set: { next in
                        Task {
                            if next && isSystemPushNotDetermined {
                                localManager.requestAuthorizationIfNeeded()
                            }
                            await notifStore.setChannelEnabled(channelKey: "appPush", enabled: next)
                        }
                    }
                )) {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .foregroundStyle(appChannel.enabled ? LunaColors.accent : LunaColors.secondaryText)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("手机推送通知")
                                .font(.body.weight(.medium))
                            Text(appPushSubtitle)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
                .tint(LunaColors.success)
                .disabled(notifStore.isSaving)

                if isSystemPushDenied {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption)
                            .foregroundStyle(LunaColors.warning)
                        Text("系统通知权限未开启，手机收不到提醒")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer(minLength: 4)
                        Button("去开启") {
                            localManager.openSystemNotificationSettings()
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.leading, 34)
                }
            }
            .padding(.vertical, 2)

            // 飞书通知渠道（与手机推送并列统一管理）
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { feishuChannel.enabled },
                    set: { next in
                        Task {
                            await notifStore.setChannelEnabled(channelKey: "feishu", enabled: next)
                        }
                    }
                )) {
                    HStack(spacing: 10) {
                        Image(systemName: "paperplane.fill")
                            .foregroundStyle(feishuChannel.enabled ? LunaColors.accent : LunaColors.secondaryText)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("飞书通知")
                                    .font(.body.weight(.medium))
                                if notifStore.isConfigured && notifStore.serverAvailable {
                                    LunaStatusBadge(
                                        text: feishuChannel.configured ? "已连通" : "未配置",
                                        tone: feishuChannel.configured ? .success : .warning
                                    )
                                }
                            }
                            Text(feishuSubtitle)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
                .tint(LunaColors.success)
                .disabled(notifStore.isSaving || !notifStore.isConfigured || !notifStore.serverAvailable)
            }
            .padding(.vertical, 2)

            // 看板事件流渠道（与手机、飞书同级）
            Toggle(isOn: Binding(
                get: { boardChannel.enabled },
                set: { next in
                    Task {
                        await notifStore.setChannelEnabled(channelKey: "board", enabled: next)
                    }
                }
            )) {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.play.fill")
                        .foregroundStyle(boardChannel.enabled ? LunaColors.accent : LunaColors.secondaryText)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(boardChannel.label.isEmpty ? "看板事件流" : boardChannel.label)
                            .font(.body.weight(.medium))
                        Text("静默写入看板记录，不打扰手机与飞书")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }
            .tint(LunaColors.success)
            .disabled(notifStore.isSaving || !notifStore.isConfigured || !notifStore.serverAvailable)
            .padding(.vertical, 2)
        } header: {
            Text("通知渠道")
        } footer: {
            Text("手机推送与飞书通知在此统一开关，修改后立即同步生效。")
        }
    }

    // MARK: - 2. 夜间免打扰（全渠道共用）

    private var quietHoursSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { quietHours.enabled },
                set: { next in
                    Task {
                        await notifStore.setQuietHours(
                            enabled: next,
                            start: quietHours.start,
                            end: quietHours.end,
                            bypassCritical: quietHours.bypassCritical
                        )
                    }
                }
            )) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("夜间免打扰")
                        Text(quietHours.enabled ? "每天 \(quietHours.start) 至次日 \(quietHours.end) 自动静音" : "已关闭，全天实时提醒")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                } icon: {
                    Image(systemName: "moon.fill")
                        .foregroundStyle(quietHours.enabled ? LunaColors.accent : LunaColors.secondaryText)
                }
            }
            .tint(LunaColors.success)
            .disabled(notifStore.isSaving)

            if quietHours.enabled {
                DatePicker("开始时间", selection: $quietStartDate, displayedComponents: .hourAndMinute)
                    .onChange(of: quietStartDate) { _, newValue in
                        guard didSeedTimePickers else { return }
                        let hhmm = LunaQuietHoursConfig.hhmm(from: newValue)
                        guard hhmm != quietHours.start else { return }
                        Task {
                            await notifStore.setQuietHours(
                                enabled: true,
                                start: hhmm,
                                end: quietHours.end,
                                bypassCritical: quietHours.bypassCritical
                            )
                        }
                    }

                DatePicker("结束时间", selection: $quietEndDate, displayedComponents: .hourAndMinute)
                    .onChange(of: quietEndDate) { _, newValue in
                        guard didSeedTimePickers else { return }
                        let hhmm = LunaQuietHoursConfig.hhmm(from: newValue)
                        guard hhmm != quietHours.end else { return }
                        Task {
                            await notifStore.setQuietHours(
                                enabled: true,
                                start: quietHours.start,
                                end: hhmm,
                                bypassCritical: quietHours.bypassCritical
                            )
                        }
                    }

                Toggle(isOn: Binding(
                    get: { quietHours.bypassCritical },
                    set: { next in
                        Task {
                            await notifStore.setQuietHours(
                                enabled: quietHours.enabled,
                                start: quietHours.start,
                                end: quietHours.end,
                                bypassCritical: next
                            )
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("严重故障仍立即提醒")
                        Text("后台服务掉线等紧急问题不受免打扰限制")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .tint(LunaColors.success)
                .disabled(notifStore.isSaving)
            }
        } header: {
            Text("免打扰时段（手机与飞书共用）")
        } footer: {
            Text("免打扰期间，普通消息会自动暂存，次日早间统一汇总发送。")
        }
    }

    // MARK: - 3. 分场景通知开关矩阵（一眼全管手机与飞书）

    private var scenesMatrixSection: some View {
        Section {
            ForEach(notifStore.unifiedScenes) { scene in
                let appOn = appChannel.sceneEnabled(scene.id)
                let feishuOn = feishuChannel.sceneEnabled(scene.id)
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scene.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        if !scene.description.isEmpty {
                            Text(scene.description)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                    HStack(spacing: 10) {
                        channelChip(
                            title: "手机推送",
                            icon: "bell.fill",
                            isOn: appOn,
                            masterEnabled: appChannel.enabled,
                            disabled: notifStore.isSaving
                        ) {
                            Task {
                                await notifStore.setSceneEnabled(channelKey: "appPush", sceneId: scene.id, enabled: !appOn)
                            }
                        }

                        channelChip(
                            title: "飞书通知",
                            icon: "paperplane.fill",
                            isOn: feishuOn,
                            masterEnabled: feishuChannel.enabled && notifStore.isConfigured && notifStore.serverAvailable,
                            disabled: notifStore.isSaving || !notifStore.isConfigured || !notifStore.serverAvailable
                        ) {
                            Task {
                                await notifStore.setSceneEnabled(channelKey: "feishu", sceneId: scene.id, enabled: !feishuOn)
                            }
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("按场景选择通知方式")
        } footer: {
            Text("点按对应按钮即可开关该场景的手机或飞书提醒，改完立即生效。")
        }
    }

    private func channelChip(
        title: String,
        icon: String,
        isOn: Bool,
        masterEnabled: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let visuallyActive = isOn && masterEnabled
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: visuallyActive ? icon : "bell.slash")
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                Image(systemName: isOn ? "checkmark" : "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(visuallyActive ? .white : (isOn ? LunaColors.accent : LunaColors.secondaryText))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                visuallyActive
                    ? LunaColors.accent
                    : (isOn ? LunaColors.accent.opacity(0.12) : LunaColors.surfaceRecessed),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    visuallyActive ? Color.clear : (isOn ? LunaColors.accent.opacity(0.35) : LunaColors.cardBorder),
                    lineWidth: 0.9
                )
            )
            .opacity(masterEnabled ? 1.0 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("\(title)，当前\(isOn ? "已开启" : "已关闭")")
    }

    // MARK: - 4. 发一条测试通知

    private var testSection: some View {
        Section {
            Button {
                Task { await notifStore.sendFeishuTestNotification() }
            } label: {
                HStack {
                    Label(
                        notifStore.isTestingFeishu ? "正在发送飞书测试…" : "发一条飞书测试通知",
                        systemImage: "paperplane.circle.fill"
                    )
                    Spacer()
                    if notifStore.isTestingFeishu {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(notifStore.isTestingFeishu || !notifStore.isConfigured || !notifStore.serverAvailable)
            .accessibilityIdentifier("notifications.testFeishu")

            Button {
                Task { await notifStore.sendAppPushTestNotification() }
            } label: {
                HStack {
                    Label(
                        notifStore.isTestingAppPush ? "正在发送手机测试…" : "发一条手机测试通知",
                        systemImage: "bell.badge.circle.fill"
                    )
                    Spacer()
                    if notifStore.isTestingAppPush {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(notifStore.isTestingAppPush)
            .accessibilityIdentifier("notifications.testAppPush")
        } header: {
            Text("连通性测试")
        } footer: {
            Text("测试消息会自动穿透免打扰时段，用来确认通道是否正常。")
        }
    }

    // MARK: - Helpers

    private var appPushSubtitle: String {
        if isSystemPushDenied { return "系统权限未开启" }
        return appChannel.enabled ? "已开启 · 任务完成与告警时提醒" : "已暂停本机提醒"
    }

    private var feishuSubtitle: String {
        if !notifStore.isConfigured { return "连上电脑端后即可统一管理" }
        if !notifStore.serverAvailable { return "等待电脑端开启统一通知接口" }
        let target = feishuChannel.targetSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLabel = target.isEmpty ? "飞书私信" : target
        return feishuChannel.enabled ? "接收端：\(targetLabel)" : "已暂停发送至\(targetLabel)"
    }

    private func syncPickersFromStore() {
        didSeedTimePickers = false
        quietStartDate = LunaQuietHoursConfig.date(fromHHMM: quietHours.start, fallbackHour: 23, fallbackMinute: 0)
        quietEndDate = LunaQuietHoursConfig.date(fromHHMM: quietHours.end, fallbackHour: 7, fallbackMinute: 30)
        didSeedTimePickers = true
    }
}
