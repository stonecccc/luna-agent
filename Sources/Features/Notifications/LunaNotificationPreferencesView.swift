import SwiftUI
import UserNotifications

// MARK: - 瘦身版「通知偏好」页（首屏 3 块核心控制 + 默认折叠高级矩阵与测试发送）

public struct LunaNotificationPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    private var notifStore = LunaUnifiedNotificationsStore.shared
    private var localManager = LunaNotificationManager.shared

    public let isPresentedAsSheet: Bool

    @State private var quietStartDate: Date = LunaQuietHoursConfig.date(fromHHMM: "23:00", fallbackHour: 23, fallbackMinute: 0)
    @State private var quietEndDate: Date = LunaQuietHoursConfig.date(fromHHMM: "07:30", fallbackHour: 7, fallbackMinute: 30)
    @State private var showQuietTimePickers = false
    @State private var showAdvancedMatrix = false
    @State private var didSeedTimePickers = false

    public init(isPresentedAsSheet: Bool = false) {
        self.isPresentedAsSheet = isPresentedAsSheet
    }

    private var routing: LunaNotificationRoutingConfig { notifStore.config.routing }
    private var appChannel: LunaNotificationChannelConfig { notifStore.config.channels.appPush }
    private var feishuChannel: LunaNotificationChannelConfig { notifStore.config.channels.feishu }
    private var quietHours: LunaQuietHoursConfig { notifStore.config.quietHours }

    private var isSystemPushDenied: Bool {
        localManager.authorizationStatus == .denied
    }

    private var isSystemPushNotDetermined: Bool {
        localManager.authorizationStatus == .notDetermined
    }

    private var minLevelOptions: [(id: String, title: String, subtitle: String)] {
        [
            ("info", "重要事项与日常动态", "待拍板、成果交付和普通动态都会提醒"),
            ("warn", "只提醒待拍板与异常（推荐）", "屏蔽琐碎动态，有事叫你"),
            ("critical", "只提醒紧急故障", "仅在重要服务异常时叫我")
        ]
    }

    private func isMinLevelSelected(_ optionId: String) -> Bool {
        let current = routing.minLevel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch current {
        case "error":
            return optionId == "critical"
        case "all":
            return optionId == "info"
        case "important":
            return optionId == "warn"
        default:
            return current == optionId
        }
    }

    public var body: some View {
        Form {
            feedbackSection
            coreToggleSection
            deliveryChannelsSection
            advancedDisclosureSection
        }
        .lunaReadableWidth(720)
        .navigationTitle("通知偏好")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if isPresentedAsSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task {
            await localManager.refreshAuthorizationStatus()
            syncPickersFromStore()
            await notifStore.refreshIfNeeded(force: false)
            syncPickersFromStore()
        }
        .onChange(of: notifStore.config.quietHours) { _, _ in
            syncPickersFromStore()
        }
    }

    // MARK: - 顶部轻反馈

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
                        Button { notifStore.clearBanner() } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 核心块 1 & 2：接收通知总开关 + 夜间免打扰

    private var coreToggleSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { routing.enabled },
                set: { enabled in
                    LunaHaptics.selection()
                    Task { await notifStore.setRouting(enabled: enabled, minLevel: routing.minLevel) }
                }
            )) {
                HStack(spacing: 10) {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(LunaColors.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("接收通知")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Text("重要进展与异常会第一时间提醒你")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { quietHours.enabled },
                set: { enabled in
                    LunaHaptics.selection()
                    Task {
                        await notifStore.setQuietHours(
                            enabled: enabled,
                            start: quietHours.start,
                            end: quietHours.end,
                            bypassCritical: quietHours.bypassCritical
                        )
                    }
                }
            )) {
                HStack(spacing: 10) {
                    Image(systemName: "moon.fill")
                        .foregroundStyle(LunaColors.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("夜间免打扰")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Text("\(quietHours.start)–\(quietHours.end) 自动静音，普通动态明早统一汇报，急事照常叫你。")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
            }

            if quietHours.enabled {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showQuietTimePickers.toggle() }
                } label: {
                    HStack {
                        Text("静音时段")
                            .font(.subheadline)
                            .foregroundStyle(LunaColors.primaryText)
                        Spacer()
                        Text("\(quietHours.start) – \(quietHours.end)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(LunaColors.secondaryText)
                        Image(systemName: showQuietTimePickers ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                }
                .buttonStyle(.plain)

                if showQuietTimePickers {
                    DatePicker("开始时间", selection: $quietStartDate, displayedComponents: .hourAndMinute)
                        .onChange(of: quietStartDate) { _, newVal in
                            guard didSeedTimePickers else { return }
                            let hhmm = LunaQuietHoursConfig.hhmm(from: newVal)
                            guard hhmm != quietHours.start else { return }
                            Task {
                                await notifStore.setQuietHours(
                                    enabled: quietHours.enabled,
                                    start: hhmm,
                                    end: quietHours.end,
                                    bypassCritical: quietHours.bypassCritical
                                )
                            }
                        }
                    DatePicker("结束时间", selection: $quietEndDate, displayedComponents: .hourAndMinute)
                        .onChange(of: quietEndDate) { _, newVal in
                            guard didSeedTimePickers else { return }
                            let hhmm = LunaQuietHoursConfig.hhmm(from: newVal)
                            guard hhmm != quietHours.end else { return }
                            Task {
                                await notifStore.setQuietHours(
                                    enabled: quietHours.enabled,
                                    start: quietHours.start,
                                    end: hhmm,
                                    bypassCritical: quietHours.bypassCritical
                                )
                            }
                        }
                }
            }
        }
    }

    // MARK: - 核心块 3：提醒方式（手机推送 / 飞书私信）

    private var deliveryChannelsSection: some View {
        Section("提醒方式") {
            HStack(spacing: 10) {
                Image(systemName: "iphone")
                    .foregroundStyle(LunaColors.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("手机推送")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    if isSystemPushDenied {
                        Text("系统通知权限已关闭，打开后才能收到弹窗提醒")
                            .font(.caption)
                            .foregroundStyle(LunaColors.warning)
                    } else if isSystemPushNotDetermined {
                        Text("尚未开启手机系统推送权限")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    } else {
                        Text("已开启系统推送权限")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                Spacer(minLength: 6)
                if isSystemPushDenied {
                    Button("去开启") {
                        localManager.openSystemNotificationSettings()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else if isSystemPushNotDetermined {
                    Button("开启权限") {
                        localManager.requestAuthorizationIfNeeded()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { appChannel.enabled },
                        set: { enabled in
                            LunaHaptics.selection()
                            Task { await notifStore.setChannelEnabled(channelKey: "app_push", enabled: enabled) }
                        }
                    ))
                    .labelsHidden()
                }
            }

            if notifStore.serverAvailable {
                Toggle(isOn: Binding(
                    get: { feishuChannel.enabled },
                    set: { enabled in
                        LunaHaptics.selection()
                        Task { await notifStore.setChannelEnabled(channelKey: "feishu", enabled: enabled) }
                    }
                )) {
                    HStack(spacing: 10) {
                        Image(systemName: "paperplane.fill")
                            .foregroundStyle(LunaColors.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("飞书私信")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("已连通电脑端，重要提醒同步发飞书")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 默认折叠高级区：提醒范围 + 4 场景双渠道细调 + 测试发送

    private var advancedDisclosureSection: some View {
        Section {
            DisclosureGroup("按场景细调与测试", isExpanded: $showAdvancedMatrix) {
                VStack(alignment: .leading, spacing: 14) {
                    // 提醒范围
                    VStack(alignment: .leading, spacing: 6) {
                        Text("提醒范围")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        ForEach(minLevelOptions, id: \.id) { opt in
                            let selected = isMinLevelSelected(opt.id)
                            Button {
                                LunaHaptics.selection()
                                Task { await notifStore.setRouting(enabled: routing.enabled, minLevel: opt.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? LunaColors.accent : LunaColors.tertiaryText)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(opt.title)
                                            .font(.subheadline.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(LunaColors.primaryText)
                                        Text(opt.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(LunaColors.secondaryText)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().overlay(LunaColors.separator)

                    // 4 场景细调
                    VStack(alignment: .leading, spacing: 10) {
                        Text("按场景选择渠道")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        ForEach(appChannel.scenes) { scene in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(scene.label)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(LunaColors.primaryText)
                                    Text(scene.description)
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                scenePill(
                                    title: "手机",
                                    isOn: appChannel.sceneEnabled(scene.id)
                                ) {
                                    LunaHaptics.selection()
                                    Task {
                                        await notifStore.setSceneEnabled(
                                            channelKey: "app_push",
                                            sceneId: scene.id,
                                            enabled: !appChannel.sceneEnabled(scene.id)
                                        )
                                    }
                                }
                                if notifStore.serverAvailable {
                                    scenePill(
                                        title: "飞书",
                                        isOn: feishuChannel.sceneEnabled(scene.id)
                                    ) {
                                        LunaHaptics.selection()
                                        Task {
                                            await notifStore.setSceneEnabled(
                                                channelKey: "feishu",
                                                sceneId: scene.id,
                                                enabled: !feishuChannel.sceneEnabled(scene.id)
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Divider().overlay(LunaColors.separator)

                    // 发送测试提醒
                    VStack(alignment: .leading, spacing: 8) {
                        Text("发送测试提醒")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        HStack(spacing: 10) {
                            Button {
                                LunaHaptics.selection()
                                Task { await notifStore.sendAppPushTestNotification() }
                            } label: {
                                Label("测试手机推送", systemImage: "iphone")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if notifStore.serverAvailable {
                                Button {
                                    LunaHaptics.selection()
                                    Task { await notifStore.sendFeishuTestNotification() }
                                } label: {
                                    Label("测试飞书私信", systemImage: "paperplane.fill")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        } footer: {
            Text("默认已为你配到最省心状态，一般不用调这里。")
        }
    }

    private func scenePill(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isOn ? .white : LunaColors.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(isOn ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func syncPickersFromStore() {
        didSeedTimePickers = false
        quietStartDate = LunaQuietHoursConfig.date(fromHHMM: quietHours.start, fallbackHour: 23, fallbackMinute: 0)
        quietEndDate = LunaQuietHoursConfig.date(fromHHMM: quietHours.end, fallbackHour: 7, fallbackMinute: 30)
        DispatchQueue.main.async {
            didSeedTimePickers = true
        }
    }
}
