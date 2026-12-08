import SwiftUI
import OSLog

// MARK: - 1. 统一轻量级专属工作台会话模式 UI 扩展（核心枚举与意图引擎已迁入 LunaCore）

extension LunaChatWorkspaceMode {
    var accentColor: Color {
        switch self {
        case .standard, .videoStudio: return LunaColors.accent
        case .businessFinance: return Color(red: 0.16, green: 0.65, blue: 0.45)
        case .meetingMinutes: return Color(red: 0.90, green: 0.46, blue: 0.22)
        case .opsConsole: return Color(red: 0.16, green: 0.56, blue: 0.90)
        case .releaseDesk: return Color(red: 0.44, green: 0.42, blue: 0.92)
        }
    }
}

// MARK: - 2. 通用行业关键词与会话上下文自动识别（高门槛 + 元讨论屏蔽 + 防抖粘性）


enum LunaChatWorkspaceDetector {
    private static let botRoleRules: [(LunaChatWorkspaceMode, [String])] = [
        (.videoStudio, ["视频", "剪辑", "短片", "大片", "影视", "分镜", "成片", "制片", "导演", "video", "cinema", "film", "director", "remotion", "studio"]),
        (.businessFinance, ["财务", "经营", "erp", "账务", "认款", "对账", "毛利", "进销存", "销售", "开单", "订单", "账单", "应收", "应付", "营收", "利润", "finance", "accounting", "sales", "ledger", "revenue", "invoice"]),
        (.meetingMinutes, ["录音", "纪要", "会议", "转写", "访谈", "速记", "会议室", "meeting", "minutes", "transcript", "recording", "memo", "voice note"]),
        (.opsConsole, ["运维", "服务器", "网络", "中转站", "算力", "gpu", "隧道", "节点", "容器", "巡检", "模型运维", "网关", "ops", "devops", "server", "infra", "cluster", "proxy", "relay"]),
        (.releaseDesk, ["苹果", "ios", "macos", "testflight", "发版", "上架", "打包", "xcode", "app store", "swift", "客户端", "版本发布", "提审", "apple", "release", "ipa", "dmg"])
    ]

    static func recommendedMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        let combined = "\(bot.name) \(bot.title ?? "") \(bot.description ?? "")".lowercased()
        return botRoleRules.first { $0.1.contains(where: combined.contains) }?.0 ?? .standard
    }

    /// 综合「当前助手角色 + 会话标题 + 最近 6 条消息与附件 + 当前已处模式粘性」自动判定应浮现的专属界面（含命中标签与置信分差）
    static func detectDecision(
        for bot: LunaMausBot,
        threadTitle: String?,
        messages: [LunaMausMessage],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaWorkspaceIntentEngine.DetectionDecision {
        let roleMode = recommendedMode(for: bot)
        if roleMode != .standard {
            return LunaWorkspaceIntentEngine.DetectionDecision(
                mode: roleMode,
                reason: "bot_role",
                matchedTags: ["role:\(roleMode.rawValue)"],
                score: 100,
                scoreDelta: 100
            )
        }
        let inputs = messages.suffix(6).map { msg -> LunaWorkspaceIntentEngine.MessageInput in
            let ext = LunaMessageAttachmentsExtractor.extract(from: msg)
            let files = ext.files.map {
                LunaWorkspaceIntentEngine.AttachmentInput(name: $0.name, mimeType: $0.mimeType, isVideo: $0.isVideo)
            }
            return LunaWorkspaceIntentEngine.MessageInput(isUser: msg.isUser, text: ext.cleanText, files: files)
        }
        return LunaWorkspaceIntentEngine.detectDecision(
            threadTitle: threadTitle,
            messages: inputs,
            currentMode: currentMode
        )
    }

    static func detectMode(
        for bot: LunaMausBot,
        threadTitle: String?,
        messages: [LunaMausMessage],
        currentMode: LunaChatWorkspaceMode = .standard
    ) -> LunaChatWorkspaceMode {
        detectDecision(for: bot, threadTitle: threadTitle, messages: messages, currentMode: currentMode).mode
    }
}

// MARK: - 2.5 工作台切换与手动纠偏日志埋点（零隐私：仅记场景/标签/分差/耗时，绝不记消息正文）

struct LunaWorkspaceSwitchEvent: Codable, Equatable, Sendable {
    let event: String
    let at: String
    let threadId: String
    let fromScene: String?
    let toScene: String?
    let autoScene: String?
    let userScene: String?
    let isCorrection: Bool?
    let elapsedSeconds: Double?
    let matchedTags: [String]?
    let reason: String?
    let score: Int?
    let scoreDelta: Int?
    let platform: String
    let appBuild: String
}

actor LunaWorkspaceSwitchLogger {
    static let shared = LunaWorkspaceSwitchLogger()

    private let maxStoredLines = 500
    private var isoFormatter: ISO8601DateFormatter { LunaFormatters.iso8601 }

    private lazy var logFileURL: URL? = {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("LunaWorkspaceLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workspace-switch.jsonl")
    }()

    private nonisolated var currentPlatform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    private nonisolated var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "unknown"
    }

    nonisolated func logAutoSwitch(
        threadId: String,
        fromScene: LunaChatWorkspaceMode,
        toScene: LunaChatWorkspaceMode,
        decision: LunaWorkspaceIntentEngine.DetectionDecision
    ) {
        guard !threadId.isEmpty, fromScene != toScene else { return }
        Task(priority: .utility) {
            await self.recordAutoSwitch(threadId: threadId, fromScene: fromScene, toScene: toScene, decision: decision)
        }
    }

    private func recordAutoSwitch(
        threadId: String,
        fromScene: LunaChatWorkspaceMode,
        toScene: LunaChatWorkspaceMode,
        decision: LunaWorkspaceIntentEngine.DetectionDecision
    ) {
        let event = LunaWorkspaceSwitchEvent(
            event: "scene_auto_switched",
            at: isoFormatter.string(from: Date()),
            threadId: threadId,
            fromScene: fromScene.rawValue,
            toScene: toScene.rawValue,
            autoScene: nil,
            userScene: nil,
            isCorrection: nil,
            elapsedSeconds: nil,
            matchedTags: decision.matchedTags,
            reason: decision.reason,
            score: decision.score,
            scoreDelta: decision.scoreDelta,
            platform: currentPlatform,
            appBuild: currentBuild
        )
        let tagsText = decision.matchedTags.joined(separator: ",")
        LunaLog.workspace.info("scene_auto_switched thread=\(threadId, privacy: .public) from=\(fromScene.rawValue, privacy: .public) to=\(toScene.rawValue, privacy: .public) reason=\(decision.reason, privacy: .public) score=\(decision.score) delta=\(decision.scoreDelta) tags=\(tagsText, privacy: .public)")
        persistAndUpload(event)
    }

    nonisolated func logManualOverride(
        threadId: String,
        autoScene: LunaChatWorkspaceMode,
        userScene: String,
        elapsedSeconds: Double?,
        lastAutoTags: [String],
        isCorrection: Bool
    ) {
        guard !threadId.isEmpty else { return }
        Task(priority: .utility) {
            await self.recordManualOverride(
                threadId: threadId,
                autoScene: autoScene,
                userScene: userScene,
                elapsedSeconds: elapsedSeconds,
                lastAutoTags: lastAutoTags,
                isCorrection: isCorrection
            )
        }
    }

    private func recordManualOverride(
        threadId: String,
        autoScene: LunaChatWorkspaceMode,
        userScene: String,
        elapsedSeconds: Double?,
        lastAutoTags: [String],
        isCorrection: Bool
    ) {
        let roundedElapsed = elapsedSeconds.map { ($0 * 10).rounded() / 10 }
        let event = LunaWorkspaceSwitchEvent(
            event: "scene_manual_override",
            at: isoFormatter.string(from: Date()),
            threadId: threadId,
            fromScene: nil,
            toScene: nil,
            autoScene: autoScene.rawValue,
            userScene: userScene,
            isCorrection: isCorrection,
            elapsedSeconds: roundedElapsed,
            matchedTags: lastAutoTags.isEmpty ? nil : lastAutoTags,
            reason: isCorrection ? "user_corrected_auto_scene" : "user_manual_toggle",
            score: nil,
            scoreDelta: nil,
            platform: currentPlatform,
            appBuild: currentBuild
        )
        let elapsedText = roundedElapsed.map { String(format: "%.1fs", $0) } ?? "n/a"
        LunaLog.workspace.notice("scene_manual_override thread=\(threadId, privacy: .public) auto=\(autoScene.rawValue, privacy: .public) user=\(userScene, privacy: .public) correction=\(isCorrection) elapsed=\(elapsedText, privacy: .public)")
        persistAndUpload(event)
    }

    /// 读取本地最近的切换/纠偏记录（用于排查或导出「自动识别搞错清单」）
    func recentEvents(limit: Int = 100, onlyCorrections: Bool = false) -> [LunaWorkspaceSwitchEvent] {
        guard let url = logFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var out: [LunaWorkspaceSwitchEvent] = []
        for line in lines.reversed() {
            guard let data = line.data(using: .utf8),
                  let ev = try? decoder.decode(LunaWorkspaceSwitchEvent.self, from: data) else { continue }
            if onlyCorrections && ev.isCorrection != true { continue }
            out.append(ev)
            if out.count >= limit { break }
        }
        return out
    }

    private func persistAndUpload(_ event: LunaWorkspaceSwitchEvent) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        appendLineToDisk(data)
        uploadSilently(eventData: data)
    }

    private func appendLineToDisk(_ jsonLineData: Data) {
        guard let url = logFileURL,
              let line = String(data: jsonLineData, encoding: .utf8) else { return }
        var lines: [String] = []
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            lines = existing.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        }
        lines.append(line)
        if lines.count > maxStoredLines {
            lines = Array(lines.suffix(maxStoredLines))
        }
        let content = lines.joined(separator: "\n") + "\n"
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func uploadSilently(eventData: Data) {
        Task { @MainActor in
            guard ServerCapabilitiesStore.shared.supportsClientLogs else { return }
            let baseURL = APIClient.trimBaseURL(LunaMausBotStore.shared.baseURL)
            let token = LunaMausBotStore.shared.resolvedToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !baseURL.isEmpty, !token.isEmpty else { return }
            _ = try? await APIClient.shared.sendRawJSON(
                baseURL: baseURL,
                token: token,
                path: "/api/system/client-logs",
                method: "POST",
                bodyData: eventData,
                timeout: 8
            )
        }
    }
}

// MARK: - 3. 自动浮现优先 + 按会话临时切换 + 顶部条折叠记忆存储

@MainActor
@Observable
final class LunaChatWorkspaceModeStore {
    static let shared = LunaChatWorkspaceModeStore()

    private let overridesKeyV2 = "luna.chatWorkspaceModeOverrides.v2"
    private let enabledOverridesKey = "luna.chatWorkspaceEnabledOverrides.v1"
    private let legacyVideoOverridesKey = "luna.videoStudioModeOverrides.v1"
    private let legacyVideoCollapsedKey = "luna.videoStudioPipelineCollapsed.v1"
    private let topStripCollapsedPrefix = "luna.workspaceTopStripCollapsed."

    private(set) var overrides: [String: String] = [:]
    /// 用户在设置页手动开启/关闭各专属工作台的覆盖项（未设置时自动遵循服务端能力清单或默认分级策略）
    private(set) var enabledOverrides: [String: Bool] = [:]
    /// 仅当前会话临时手动选择（退出或切回「自动跟随」即恢复按场景自动浮现，不再锁死整个助手）
    private(set) var sessionOverrides: [String: LunaChatWorkspaceMode] = [:]
    private(set) var collapsedByMode: [String: Bool] = [:]
    @ObservationIgnored private var autoModeCache: [String: (fingerprint: Int, mode: LunaChatWorkspaceMode)] = [:]
    @ObservationIgnored private var lastAutoSwitchByThread: [String: (toMode: LunaChatWorkspaceMode, at: Date, tags: [String], scoreDelta: Int)] = [:]

    private init() {
        var loaded: [String: String] = [:]
        if let legacy = UserDefaults.standard.dictionary(forKey: legacyVideoOverridesKey) as? [String: Bool] {
            for (botId, enabled) in legacy {
                loaded[botId] = enabled ? LunaChatWorkspaceMode.videoStudio.rawValue : LunaChatWorkspaceMode.standard.rawValue
            }
        }
        if let savedV2 = UserDefaults.standard.dictionary(forKey: overridesKeyV2) as? [String: String] {
            for (botId, raw) in savedV2 where LunaChatWorkspaceMode(rawValue: raw) != nil { loaded[botId] = raw }
        }
        overrides = loaded

        if let savedEnabled = UserDefaults.standard.dictionary(forKey: enabledOverridesKey) as? [String: Bool] {
            var valid: [String: Bool] = [:]
            for (raw, flag) in savedEnabled where LunaChatWorkspaceMode(rawValue: raw) != nil {
                valid[raw] = flag
            }
            enabledOverrides = valid
        }

        var collapsed: [String: Bool] = [LunaChatWorkspaceMode.videoStudio.rawValue: UserDefaults.standard.bool(forKey: legacyVideoCollapsedKey)]
        for mode in LunaChatWorkspaceMode.allCases where mode != .standard && mode != .videoStudio {
            let key = "\(topStripCollapsedPrefix)\(mode.rawValue).v1"
            collapsed[mode.rawValue] = UserDefaults.standard.object(forKey: key) != nil
                ? UserDefaults.standard.bool(forKey: key) : (mode == .meetingMinutes)
        }
        collapsedByMode = collapsed
    }

    // MARK: - 分级开关：通用版默认开，专业版按服务端能力或设置页手动开

    func isModeEnabled(_ mode: LunaChatWorkspaceMode) -> Bool {
        if mode == .standard { return true }
        if let manual = enabledOverrides[mode.rawValue] {
            return manual
        }
        if let serverModes = ServerCapabilitiesStore.shared.serverEnabledChatWorkspaceModes {
            return serverModes.contains(mode.rawValue)
        }
        return mode.isGeneralConsumerMode
    }

    func enabledSourceLabel(for mode: LunaChatWorkspaceMode) -> String {
        if let manual = enabledOverrides[mode.rawValue] {
            return manual ? "已手动开启" : "已手动关闭"
        }
        if let serverModes = ServerCapabilitiesStore.shared.serverEnabledChatWorkspaceModes {
            return serverModes.contains(mode.rawValue) ? "服务端自动开启" : "服务端未开启"
        }
        return mode.isGeneralConsumerMode ? "默认开启" : "默认关闭"
    }

    func setModeEnabled(_ enabled: Bool, for mode: LunaChatWorkspaceMode) {
        guard mode != .standard else { return }
        enabledOverrides[mode.rawValue] = enabled
        UserDefaults.standard.set(enabledOverrides, forKey: enabledOverridesKey)
        autoModeCache.removeAll(keepingCapacity: true)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    func resetModeEnableOverrides() {
        enabledOverrides.removeAll()
        UserDefaults.standard.removeObject(forKey: enabledOverridesKey)
        autoModeCache.removeAll(keepingCapacity: true)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    var settingsSummaryText: String {
        let count = LunaChatWorkspaceMode.specializedModes.filter { isModeEnabled($0) }.count
        return "已开启 \(count)/\(LunaChatWorkspaceMode.specializedModes.count) 个专属台"
    }

    func recommendedMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        let raw = LunaChatWorkspaceDetector.recommendedMode(for: bot)
        return isModeEnabled(raw) ? raw : .standard
    }

    /// 供助手列表侧栏展示每个专职助手的自动匹配专属界面
    func effectiveMode(for bot: LunaMausBot) -> LunaChatWorkspaceMode {
        recommendedMode(for: bot)
    }

    /// 会话内实时解析（带指纹缓存，避免同消息集合反复扫描关键词造成卡顿，并记录自动切换日志）
    func resolvedMode(
        for bot: LunaMausBot,
        threadId: String,
        threadTitle: String?,
        messages: [LunaMausMessage]
    ) -> (mode: LunaChatWorkspaceMode, isAuto: Bool) {
        if !threadId.isEmpty, let manual = sessionOverrides[threadId] {
            return (manual, false)
        }
        let roleMode = recommendedMode(for: bot)
        if roleMode != .standard {
            return (roleMode, true)
        }
        let cacheKey = "\(bot.id)|\(threadId)"
        var h = Hasher()
        h.combine(threadTitle ?? "")
        for m in LunaChatWorkspaceMode.specializedModes {
            h.combine(isModeEnabled(m))
        }
        let tail = messages.suffix(6)
        h.combine(tail.count)
        for m in tail {
            h.combine(m.id)
            h.combine(m.isUser)
            h.combine((m.displayTextOverride ?? m.text ?? "").count)
            h.combine(m.attachments?.count ?? 0)
        }
        let fp = h.finalize()
        let previousAutoMode = autoModeCache[cacheKey]?.mode ?? .standard
        if let hit = autoModeCache[cacheKey], hit.fingerprint == fp {
            return (hit.mode, true)
        }
        let decision = LunaChatWorkspaceDetector.detectDecision(
            for: bot,
            threadTitle: threadTitle,
            messages: messages,
            currentMode: previousAutoMode
        )
        let detected = isModeEnabled(decision.mode) ? decision.mode : .standard
        if autoModeCache.count > 64 { autoModeCache.removeAll(keepingCapacity: true) }
        autoModeCache[cacheKey] = (fp, detected)

        if !threadId.isEmpty && detected != previousAutoMode {
            if lastAutoSwitchByThread.count > 128 { lastAutoSwitchByThread.removeAll(keepingCapacity: true) }
            lastAutoSwitchByThread[threadId] = (detected, Date(), decision.matchedTags, decision.scoreDelta)
            LunaWorkspaceSwitchLogger.shared.logAutoSwitch(
                threadId: threadId,
                fromScene: previousAutoMode,
                toScene: detected,
                decision: decision
            )
        }
        return (detected, true)
    }

    func setSessionOverride(
        _ mode: LunaChatWorkspaceMode?,
        for threadId: String,
        previousMode: LunaChatWorkspaceMode? = nil
    ) {
        guard !threadId.isEmpty else { return }
        let lastAuto = lastAutoSwitchByThread[threadId]
        let guessedAutoScene = lastAuto?.toMode
            ?? autoModeCache.first(where: { $0.key.hasSuffix("|\(threadId)") })?.value.mode
            ?? previousMode
            ?? .standard
        let elapsedSeconds = lastAuto.map { max(0, Date().timeIntervalSince($0.at)) }
        let targetLabel = mode?.rawValue ?? "auto"
        let isCorrection: Bool = {
            guard let mode else { return false }
            return guessedAutoScene != .standard && mode != guessedAutoScene
        }()

        if let mode {
            sessionOverrides[threadId] = mode
        } else {
            sessionOverrides.removeValue(forKey: threadId)
        }

        LunaWorkspaceSwitchLogger.shared.logManualOverride(
            threadId: threadId,
            autoScene: guessedAutoScene,
            userScene: targetLabel,
            elapsedSeconds: elapsedSeconds,
            lastAutoTags: lastAuto?.tags ?? [],
            isCorrection: isCorrection
        )
    }

    func setMode(_ mode: LunaChatWorkspaceMode, for bot: LunaMausBot) {
        overrides[bot.id] = mode.rawValue
        UserDefaults.standard.set(overrides, forKey: overridesKeyV2)
        LunaICloudSyncService.shared.markLocalSectionChanged("chatWorkspace")
    }

    func applySyncedPreferences(overrides nextOverrides: [String: String], enabledOverrides nextEnabled: [String: Bool]) {
        let validOverrides = nextOverrides.filter { LunaChatWorkspaceMode(rawValue: $0.value) != nil }
        let validEnabled = nextEnabled.filter { LunaChatWorkspaceMode(rawValue: $0.key) != nil }
        if overrides != validOverrides {
            overrides = validOverrides
            UserDefaults.standard.set(overrides, forKey: overridesKeyV2)
        }
        if enabledOverrides != validEnabled {
            enabledOverrides = validEnabled
            UserDefaults.standard.set(enabledOverrides, forKey: enabledOverridesKey)
            autoModeCache.removeAll(keepingCapacity: true)
        }
    }
    func isTopStripCollapsed(for mode: LunaChatWorkspaceMode) -> Bool { collapsedByMode[mode.rawValue] ?? false }
    func setTopStripCollapsed(_ collapsed: Bool, for mode: LunaChatWorkspaceMode) {
        collapsedByMode[mode.rawValue] = collapsed
        if mode == .videoStudio { UserDefaults.standard.set(collapsed, forKey: legacyVideoCollapsedKey) }
        else if mode != .standard { UserDefaults.standard.set(collapsed, forKey: "\(topStripCollapsedPrefix)\(mode.rawValue).v1") }
    }
}

// MARK: - 4. 统一工作台共享原子组件与缓存正则辅助

enum LunaRegexHelper {
    private static let cache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 128
        LunaCacheRegistry.shared.register(id: "chat.regexHelper", cache: c)
        return c
    }()

    private static func regex(for pattern: String) -> NSRegularExpression? {
        let key = pattern as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        cache.setObject(compiled, forKey: key)
        return compiled
    }

    static func firstGroup(in text: String, patterns: [String]) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for p in patterns {
            guard let re = regex(for: p),
                  let m = re.firstMatch(in: text, range: range),
                  m.numberOfRanges >= 2,
                  let r = Range(m.range(at: 1), in: text) else { continue }
            return String(text[r])
        }
        return nil
    }

    static func firstInt(in text: String, patterns: [String]) -> Int? {
        firstGroup(in: text, patterns: patterns).flatMap(Int.init)
    }
}

struct LunaWorkspaceCollapsibleBar<Collapsed: View, Expanded: View>: View {
    @Binding var isCollapsed: Bool
    let collapseAccessibilityLabel: String
    @ViewBuilder let collapsed: () -> Collapsed
    @ViewBuilder let expanded: () -> Expanded

    var body: some View {
        VStack(spacing: 0) {
            if isCollapsed {
                HStack(spacing: 8) {
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = false }
                    } label: {
                        HStack(spacing: 6) {
                            collapsed()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(LunaColors.surfaceElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    expanded()
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = true }
                    } label: {
                        Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                            .frame(width: 24, height: 24).background(LunaColors.surfaceElevated, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel(collapseAccessibilityLabel)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            }
            Divider().overlay(LunaColors.separator)
        }
        .background(LunaColors.background.opacity(0.96))
    }
}

struct LunaWorkspaceChipButton: View {
    let title: String, symbol: String
    var iconTint: Color = LunaColors.accent, textTint: Color = LunaColors.primaryText, highlightTint: Color? = nil
    var isBold: Bool = false, isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button { LunaHaptics.selection(); action() } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(iconTint)
                Text(title).font(.caption.weight(isBold ? .semibold : .medium)).foregroundStyle(textTint).lineLimit(1)
            }
            .padding(.horizontal, 11).padding(.vertical, 6.5)
            .background(highlightTint?.opacity(0.13) ?? LunaColors.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(highlightTint?.opacity(0.42) ?? LunaColors.separator, lineWidth: highlightTint != nil ? 0.7 : 0.5))
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
        .disabled(isDisabled).opacity(isDisabled ? 0.5 : 1)
    }
}

struct LunaWorkspaceAccessoryScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
        }.background(LunaColors.background)
    }
}

struct LunaWorkspaceEmptyShell<Actions: View>: View {
    let mode: LunaChatWorkspaceMode, title: String, subtitle: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: mode.symbolName).font(.system(size: 18, weight: .semibold)).foregroundStyle(mode.accentColor)
                    .frame(width: 38, height: 38).background(mode.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
            }
            actions()
        }
        .padding(16)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
    }
}
