import AppIntents
import Foundation

// MARK: - 速记/待办类型（AppEnum）

public enum LunaQuickCaptureIntentKind: String, AppEnum, Sendable {
    case todo
    case note

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "记录类型")
    }

    public static var caseDisplayRepresentations: [LunaQuickCaptureIntentKind: DisplayRepresentation] {
        [
            .todo: DisplayRepresentation(title: "待办", subtitle: "记进任务清单，方便后续跟进"),
            .note: DisplayRepresentation(title: "速记", subtitle: "随手记下灵感或备忘")
        ]
    }

    var routingKind: LunaQuickCaptureKind {
        switch self {
        case .todo: return .todo
        case .note: return .note
        }
    }
}

// MARK: - 动作 1：给 Luna 发一句话（支持侧面操作按钮、控制中心、锁屏按钮、快捷指令与 Siri）

public struct AskLunaAppIntent: AppIntent {
    public static var title: LocalizedStringResource = "给 Luna 发一句话"
    public static var description = IntentDescription(
        "一键打开 Luna 开始对话；可直接说出想问的事，或直接拉起语音输入。"
    )
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "想说的话", description: "留空时会直接打开对话框准备输入")
    public var message: String?

    @Parameter(title: "直接用语音说", default: false)
    public var useVoice: Bool

    public init() {
        self.message = nil
        self.useVoice = false
    }

    public init(message: String? = nil, useVoice: Bool = false) {
        self.message = message
        self.useVoice = useVoice
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("给 Luna 发一句话 \(\.$message)") {
            \.$useVoice
        }
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let maus = LunaMausBotStore.shared
        maus.reloadConfigFromPersistence()

        if let text = LunaAppIntentFormatter.cleanedText(message) {
            if maus.isConfigured {
                if maus.primaryBot == nil {
                    await maus.refreshBots()
                }
                if let primary = maus.primaryBot {
                    let sent = await maus.sendMessage(to: primary, threadId: nil, text: text)
                    AppRouter.shared.applyIntentRoute(.askLuna(message: sent ? nil : text, startVoice: false))
                    if sent {
                        return .result(dialog: "已发给 Luna，正在帮你处理。")
                    }
                    return .result(dialog: "刚才没发出去，已帮你存为待发草稿并填在输入框里，打开点一下就能重发。")
                }
            }
            AppRouter.shared.applyIntentRoute(.askLuna(message: text, startVoice: false))
            if !maus.isConfigured {
                return .result(dialog: "还没连上电脑，已把这句话存为本地待发草稿；打开 Luna 扫码连上后会自动填回输入框。")
            }
            return .result(dialog: "暂时没连上电脑，已把这句话存为本地待发草稿；恢复连接后会自动填回输入框。")
        }

        AppRouter.shared.applyIntentRoute(.askLuna(message: nil, startVoice: useVoice))
        if useVoice {
            return .result(dialog: "已为你打开 Luna 语音对话。")
        }
        return .result(dialog: "已打开 Luna 对话，可以直接说或输入。")
    }
}

// MARK: - 动作 2：查看 Luna 当前进度（支持 Siri 直接播报与一键查看在跑/待拍板任务）

public struct CheckLunaProgressAppIntent: AppIntent {
    public static var title: LocalizedStringResource = "查看 Luna 当前进度"
    public static var description = IntentDescription(
        "快速查看正在推进的任务和等你拍板的事项。"
    )
    public static var openAppWhenRun: Bool = false
    public static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "同时打开进度看板", default: false)
    public var openBoard: Bool

    public init() {
        self.openBoard = false
    }

    public init(openBoard: Bool = false) {
        self.openBoard = openBoard
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("查看 Luna 当前进度") {
            \.$openBoard
        }
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let maus = LunaMausBotStore.shared
        maus.reloadConfigFromPersistence()

        if maus.isConfigured {
            async let botsTask: Void = maus.refreshBots()
            async let boardTask: Void = maus.refreshBoard()
            _ = await (botsTask, boardTask)
        }

        let items = maus.boardItems(includePrimaryBot: true)
        let activeTitles = items
            .filter { $0.isWorking || $0.column == .inProgress }
            .map(\.title)
        let attentionTitles = items
            .filter { $0.needsAttention || $0.column == .inReview || maus.boardItemInterruptionReason($0) != nil }
            .map(\.title)

        let snapshot = LunaProgressSummarySnapshot(
            isConfigured: maus.isConfigured,
            isConnected: maus.isConnected || !maus.bots.isEmpty,
            activeTaskTitles: activeTitles,
            attentionTaskTitles: attentionTitles
        )
        let summary = LunaAppIntentFormatter.formatProgressSummary(snapshot)

        if openBoard {
            AppRouter.shared.applyIntentRoute(.checkProgress(filterNeedsAttention: !attentionTitles.isEmpty))
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

// MARK: - 动作 3：新建一条速记或待办

public struct CreateLunaQuickNoteAppIntent: AppIntent {
    public static var title: LocalizedStringResource = "新建一条速记或待办"
    public static var description = IntentDescription(
        "快速把想法或待办记进 Luna；留空时会直接打开新建窗口。"
    )
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "内容", description: "写下要记的事或待办，留空时打开新建窗口")
    public var content: String?

    @Parameter(title: "类型", default: .todo)
    public var kind: LunaQuickCaptureIntentKind

    public init() {
        self.content = nil
        self.kind = .todo
    }

    public init(content: String? = nil, kind: LunaQuickCaptureIntentKind = .todo) {
        self.content = content
        self.kind = kind
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("新建一条\(\.$kind)：\(\.$content)")
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let maus = LunaMausBotStore.shared
        maus.reloadConfigFromPersistence()
        let routingKind = kind.routingKind

        guard let payload = LunaAppIntentFormatter.buildQuickNotePayload(rawContent: content, kind: routingKind) else {
            AppRouter.shared.applyIntentRoute(.createQuickNote(content: nil, kind: routingKind))
            return .result(dialog: "已为你打开新建\(routingKind.displayTitle)窗口。")
        }

        if maus.isConfigured {
            let res = await maus.createBoardCard(
                title: payload.title,
                description: payload.detail,
                column: .todo,
                priority: .medium,
                botId: nil,
                dispatchNow: false
            )
            if res.ok {
                AppRouter.shared.applyIntentRoute(.checkProgress(filterNeedsAttention: false))
                return .result(dialog: "已记入\(routingKind.displayTitle)：\(payload.title)")
            }
        }

        // 未连接或暂存失败时打开新建表单并带入内容，给用户清晰退路
        AppRouter.shared.applyIntentRoute(.createQuickNote(content: content, kind: routingKind))
        if !maus.isConfigured {
            return .result(dialog: "还没连上电脑，打开 Luna 扫码连上后点一下保存即可。")
        }
        return .result(dialog: "暂时没保存成功，已帮你把内容留好，打开 Luna 点一下就能重试。")
    }
}

// MARK: - 系统快捷指令与 Siri 注册（侧面操作按钮 / 控制中心 / 锁屏 / Spotlight）

public struct LunaAppShortcutsProvider: AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor { .blue }

    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskLunaAppIntent(),
            phrases: [
                "给 \(.applicationName) 发一句话",
                "用 \(.applicationName) 发一句话",
                "向 \(.applicationName) 提问"
            ],
            shortTitle: "给 Luna 发一句话",
            systemImageName: "bubble.left.and.text.bubble.right.fill"
        )
        AppShortcut(
            intent: CheckLunaProgressAppIntent(),
            phrases: [
                "查看 \(.applicationName) 当前进度",
                "用 \(.applicationName) 查看进度",
                "问 \(.applicationName) 现在忙什么"
            ],
            shortTitle: "查看当前进度",
            systemImageName: "checklist.checked"
        )
        AppShortcut(
            intent: CreateLunaQuickNoteAppIntent(),
            phrases: [
                "用 \(.applicationName) 新建速记",
                "用 \(.applicationName) 新建待办",
                "让 \(.applicationName) 记一件事"
            ],
            shortTitle: "新建速记/待办",
            systemImageName: "square.and.pencil"
        )
    }
}
