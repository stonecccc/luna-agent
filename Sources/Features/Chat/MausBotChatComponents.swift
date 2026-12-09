import Observation
import SwiftUI

// MARK: - 跨平台 SwiftUI 原生触感反馈中枢（iOS 17+ / macOS 14+ .sensoryFeedback）

@MainActor
@Observable
final class LunaHapticHub {
    static let shared = LunaHapticHub()
    private(set) var lightTick: Int = 0
    private(set) var selectionTick: Int = 0
    private(set) var successTick: Int = 0
    private(set) var warningTick: Int = 0
    private(set) var errorTick: Int = 0

    func triggerLight() { lightTick &+= 1 }
    func triggerSelection() { selectionTick &+= 1 }
    func triggerSuccess() { successTick &+= 1 }
    func triggerWarning() { warningTick &+= 1 }
    func triggerError() { errorTick &+= 1 }
}

enum LunaHaptics {
    static func light() { Task { @MainActor in LunaHapticHub.shared.triggerLight() } }
    static func selection() { Task { @MainActor in LunaHapticHub.shared.triggerSelection() } }
    static func success() { Task { @MainActor in LunaHapticHub.shared.triggerSuccess() } }
    static func warning() { Task { @MainActor in LunaHapticHub.shared.triggerWarning() } }
    static func error() { Task { @MainActor in LunaHapticHub.shared.triggerError() } }
}

// MARK: - 助手头像圆标

public struct LunaMausBotAvatar: View {
    let bot: LunaMausBot
    var size: CGFloat = 38
    var previewOverride: String? = nil
    private var avatarStore = LunaBotAvatarStore.shared

    public init(bot: LunaMausBot, size: CGFloat = 38, previewOverride: String? = nil) {
        self.bot = bot; self.size = size; self.previewOverride = previewOverride
    }

    private var effectiveAssetName: String? {
        if let o = previewOverride {
            if o.hasPrefix("asset:") { return "BotAvatar_\(o.dropFirst(6))" }
            if o.hasPrefix("sf:") || o.hasPrefix("emoji:") { return nil }
        }
        return avatarStore.resolvedAssetName(for: bot)
    }

    private var effectiveEmoji: String? {
        if let o = previewOverride {
            if o.hasPrefix("emoji:") { let e = String(o.dropFirst(6)); return e.isEmpty ? nil : e }
            if o.hasPrefix("asset:") || o.hasPrefix("sf:") { return nil }
        }
        return avatarStore.resolvedEmoji(for: bot)
    }

    private var effectiveSymbol: String {
        if let o = previewOverride, o.hasPrefix("sf:") { let s = String(o.dropFirst(3)); if !s.isEmpty { return s } }
        return avatarStore.resolvedSymbol(for: bot)
    }

    private var useLivePrimaryAvatar: Bool {
        previewOverride == nil
            && avatarStore.overrideValue(for: bot.id) == nil
            && LunaMausBotStore.shared.isPrimaryBot(bot)
    }

    public var body: some View {
        if useLivePrimaryAvatar {
            LunaLivePrimaryBotAvatar(bot: bot, size: size)
        } else {
            let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            let dotColor = bot.isBusy ? LunaColors.warning : LunaColors.success
            ZStack(alignment: .bottomTrailing) {
                if let assetName = effectiveAssetName {
                    Image(assetName).resizable().scaledToFill().frame(width: size, height: size).clipShape(shape)
                        .overlay(shape.strokeBorder(LunaColors.separator.opacity(0.65), lineWidth: 0.75))
                } else {
                    shape.fill(LinearGradient(colors: [bot.badgeColor.opacity(0.22), bot.badgeColor.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: size, height: size)
                        .overlay {
                            if let emoji = effectiveEmoji { Text(emoji).font(.system(size: size * 0.5)) }
                            else { Image(systemName: effectiveSymbol).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(bot.badgeColor) }
                        }
                        .overlay(shape.strokeBorder(bot.badgeColor.opacity(0.32), lineWidth: 0.5))
                }
                Circle().fill(dotColor).frame(width: max(8, size * 0.25), height: max(8, size * 0.25))
                    .overlay(Circle().stroke(LunaColors.background, lineWidth: 1.5))
                    .shadow(color: dotColor.opacity(0.55), radius: 2.5).offset(x: 2, y: 2)
            }
        }
    }
}

// MARK: - 悬浮「回到底部」与「新话题」快捷胶囊

struct LunaChatScrollToBottomButton: View {
    let hasUnreadBelow: Bool
    let unreadCount: Int
    let isStreamingOrWorking: Bool
    let customLabel: String?
    let action: () -> Void

    init(
        hasUnreadBelow: Bool,
        unreadCount: Int = 0,
        isStreamingOrWorking: Bool = false,
        customLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.hasUnreadBelow = hasUnreadBelow
        self.unreadCount = unreadCount
        self.isStreamingOrWorking = isStreamingOrWorking
        self.customLabel = customLabel
        self.action = action
    }

    private var pillLabel: String? {
        if let customLabel, !customLabel.isEmpty { return customLabel }
        let effectiveUnread = unreadCount > 0 ? unreadCount : (hasUnreadBelow ? 1 : 0)
        return LunaChatCollectionAnchorPolicy.scrollToBottomPillText(
            unreadCount: effectiveUnread,
            isStreamingOrWorking: isStreamingOrWorking
        )
    }

    var body: some View {
        Button { LunaHaptics.light(); action() } label: {
            if let label = pillLabel {
                HStack(spacing: 6) {
                    Circle()
                        .fill((unreadCount > 0 || hasUnreadBelow) ? LunaColors.accent : Color.blue)
                        .frame(width: 7, height: 7)
                    Image(systemName: "arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(LunaColors.separator.opacity(0.65), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            } else {
                Image(systemName: "arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(LunaColors.separator.opacity(0.65), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pillLabel.map { "\($0)，回到底部" } ?? "回到底部")
    }
}

struct LunaChatFreshTopicPill: View {
    let botId: String, threadId: String, onFeedback: (LunaContextActionFeedback) -> Void
    @State private var isResetting = false
    @State private var showConfirm = false

    var body: some View {
        Button { LunaHaptics.selection(); showConfirm = true } label: {
            HStack(spacing: 3) {
                if isResetting { ProgressView().controlSize(.mini) }
                else { Image(systemName: "sparkles").font(.caption2.weight(.semibold)) }
                Text(isResetting ? "重置中" : "新话题").font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(LunaColors.accent).padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(LunaColors.accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain).disabled(isResetting)
        .alert("开启清爽新话题？", isPresented: $showConfirm) {
            Button("开启新话题", role: .destructive) {
                guard !isResetting else { return }
                isResetting = true
                Task {
                    let res = await LunaMausBotStore.shared.startFreshContext(botId: botId, threadId: threadId)
                    isResetting = false
                    if res.ok { LunaHaptics.success() }
                    onFeedback(.init(message: res.message, isError: !res.ok))
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("当前会话上下文较长，开启新话题会清空上下文包袱、保留历史记录，响应更快也更省额度。") }
    }
}

// MARK: - 上下文管理与反馈胶囊

public struct LunaContextActionFeedback: Equatable {
    public let message: String, isError: Bool
    public init(message: String, isError: Bool) { self.message = message; self.isError = isError }
}

public struct LunaContextModeCardsView: View {
    let selectedMode: LunaContextAutoCompactMode, isDisabled: Bool, onSelect: (LunaContextAutoCompactMode) -> Void
    public init(selectedMode: LunaContextAutoCompactMode, isDisabled: Bool = false, onSelect: @escaping (LunaContextAutoCompactMode) -> Void) {
        self.selectedMode = selectedMode; self.isDisabled = isDisabled; self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 10) {
            ForEach(LunaContextAutoCompactMode.allCases) { mode in
                let isSelected = mode == selectedMode
                Button {
                    guard !isDisabled, !isSelected else { return }
                    LunaHaptics.selection(); onSelect(mode)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: mode.symbolName).font(.footnote.weight(.semibold)).foregroundStyle(isSelected ? LunaColors.accent : LunaColors.secondaryText)
                            Text(mode.title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            Spacer(minLength: 2)
                            if isSelected { Image(systemName: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.accent) }
                        }
                        Text(mode.subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? LunaColors.accent.opacity(0.11) : LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isSelected ? LunaColors.accent.opacity(0.75) : LunaColors.separator, lineWidth: isSelected ? 1.25 : 0.6))
                }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(isDisabled)
            }
        }
    }
}

public struct LunaContextActionMenu: View {
    let botId: String, threadId: String, summaryText: String?, usageFraction: Double
    let isExternalRunning: Bool, isFreshlyCompacted: Bool, onFeedback: (LunaContextActionFeedback) -> Void

    @State private var maus = LunaMausBotStore.shared
    @State private var isRunning = false
    @State private var runningLabel = ""
    @State private var showControlSheet = false
    @State private var showStartFreshConfirm = false

    public init(botId: String, threadId: String, summaryText: String?, usageFraction: Double = 0, isExternalRunning: Bool = false, isFreshlyCompacted: Bool = false, onFeedback: @escaping (LunaContextActionFeedback) -> Void) {
        self.botId = botId; self.threadId = threadId; self.summaryText = summaryText; self.usageFraction = usageFraction
        self.isExternalRunning = isExternalRunning; self.isFreshlyCompacted = isFreshlyCompacted; self.onFeedback = onFeedback
    }

    private var effectiveRunning: Bool { isRunning || isExternalRunning }
    private var chipTitleText: String {
        let tag = maus.contextAutoCompactMode.shortLabel
        return (summaryText?.isEmpty == false) ? "上下文 \(summaryText!) · \(tag)" : "上下文 · \(tag)"
    }

    public var body: some View {
        Group {
            if effectiveRunning {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(runningLabel.isEmpty ? "压缩中…" : runningLabel).font(.caption2.weight(.medium)).foregroundStyle(LunaColors.accent).lineLimit(1)
                }
            } else {
                Button { LunaHaptics.selection(); showControlSheet = true } label: {
                    HStack(spacing: 3) {
                        if isFreshlyCompacted { Image(systemName: "checkmark.circle.fill").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.success) }
                        Text(chipTitleText).font(.caption2.weight(.medium)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }.foregroundStyle(isFreshlyCompacted ? LunaColors.primaryText : LunaColors.secondaryText)
                }.buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showControlSheet) {
            LunaContextControlSheet(
                summaryText: summaryText, usageFraction: usageFraction, isFreshlyCompacted: isFreshlyCompacted,
                selectedMode: maus.contextAutoCompactMode, isSyncingMode: maus.isSyncingContextMode, isRunning: effectiveRunning,
                onSelectMode: switchAutoMode,
                onCompactNow: { showControlSheet = false; runContextAction(label: "压缩中…") { await LunaMausBotStore.shared.compactContext(botId: botId, threadId: threadId) } },
                onStartFresh: { showControlSheet = false; Task { @MainActor in try? await Task.sleep(for: .milliseconds(200)); showStartFreshConfirm = true } }
            ).presentationDetents([.height(365), .medium]).presentationDragIndicator(.visible)
        }
        .alert("清空上下文重新开始？", isPresented: $showStartFreshConfirm) {
            Button("清空重开", role: .destructive) {
                runContextAction(label: "清空中…") { await LunaMausBotStore.shared.startFreshContext(botId: botId, threadId: threadId) }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("聊天记录会保留，但助手会忘记之前的对话上下文，下一条消息将从 0 重新开始。") }
    }

    private func switchAutoMode(to mode: LunaContextAutoCompactMode) {
        Task {
            let res = await LunaMausBotStore.shared.setContextAutoCompactMode(mode)
            if res.ok { LunaHaptics.success() }
            onFeedback(.init(message: res.message, isError: !res.ok))
            let bot = LunaMausBotStore.shared.bots.first { $0.id == botId }
            let task = bot?.tasks?.first { $0.threadId == threadId }
            let busy = (bot?.isBusy ?? false) || (LunaMausBotStore.shared.threadState(for: threadId).job?.isActive ?? false)
            _ = await LunaMausBotStore.shared.evaluateAutoCompactIfNeeded(botId: botId, threadId: threadId, task: task, isBusy: busy)
        }
    }

    private func runContextAction(label: String, work: @escaping () async -> (ok: Bool, message: String)) {
        guard !isRunning else { return }
        isRunning = true; runningLabel = label
        Task {
            let res = await work()
            isRunning = false; runningLabel = ""
            if res.ok { LunaHaptics.success() }
            onFeedback(.init(message: res.message, isError: !res.ok))
        }
    }
}

private struct LunaContextControlSheet: View {
    let summaryText: String?, usageFraction: Double, isFreshlyCompacted: Bool
    let selectedMode: LunaContextAutoCompactMode, isSyncingMode: Bool, isRunning: Bool
    let onSelectMode: (LunaContextAutoCompactMode) -> Void, onCompactNow: () -> Void, onStartFresh: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("当前上下文占用").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Spacer()
                        Text(summaryText ?? "待统计").font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(isFreshlyCompacted ? LunaColors.success : LunaColors.secondaryText)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(LunaColors.separator.opacity(0.6))
                            Capsule().fill(isFreshlyCompacted ? LunaColors.success : LunaColors.accent)
                                .frame(width: max(geo.size.width * min(max(usageFraction, 0), 1), usageFraction > 0 ? 6 : 0))
                        }
                    }.frame(height: 6)
                }
                .padding(14).background(LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("自动压缩模式").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        if isSyncingMode { ProgressView().controlSize(.mini) }
                        Spacer()
                        Text("达到阈值自动执行").font(.caption2).foregroundStyle(LunaColors.tertiaryText)
                    }
                    LunaContextModeCardsView(selectedMode: selectedMode, isDisabled: isRunning, onSelect: onSelectMode)
                }

                HStack(spacing: 10) {
                    Button { LunaHaptics.light(); onCompactNow() } label: {
                        Label(isFreshlyCompacted ? "重新压缩" : "立即压缩", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(isRunning)

                    Button(role: .destructive) { LunaHaptics.light(); onStartFresh() } label: {
                        Label("清空重开", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.danger)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.danger.opacity(0.28), lineWidth: 0.6))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(isRunning)
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 16)
            .navigationTitle("上下文管理").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

public struct LunaContextToastPill: View {
    let feedback: LunaContextActionFeedback, onDismiss: () -> Void
    public init(feedback: LunaContextActionFeedback, onDismiss: @escaping () -> Void) { self.feedback = feedback; self.onDismiss = onDismiss }

    public var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 6) {
                Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.caption.weight(.semibold))
                    .foregroundStyle(feedback.isError ? LunaColors.warning : LunaColors.success)
                Text(feedback.message).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(3).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke((feedback.isError ? LunaColors.warning : LunaColors.success).opacity(0.35), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        }.buttonStyle(.plain)
    }
}

public struct LunaCompactionDividerRow: View {
    let message: LunaMausMessage
    @State private var isExpanded = false
    public init(message: LunaMausMessage) { self.message = message }

    private var isFresh: Bool { message.compaction?.fresh == true }
    private var summaryText: String { (message.compaction?.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var titleText: String {
        if isFresh { return "已清空上下文，以下为全新对话" }
        if let before = message.compaction?.tokensBefore, before > 0 {
            let bStr = LunaMausTask.formatContextTokens(before, window: nil)
            let after = message.compaction?.estimatedTokensAfter ?? 0
            return (after > 0 && after < before) ? "上下文已压缩（\(bStr) → \(LunaMausTask.formatContextTokens(after, window: nil, approximate: true))）" : "上下文已压缩（原 \(bStr)）"
        }
        return "上下文已压缩（关键要点已保留）"
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Rectangle().fill(LunaColors.separator.opacity(0.7)).frame(height: 0.5)
                Button {
                    guard !summaryText.isEmpty else { return }
                    LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isFresh ? "arrow.counterclockwise" : "arrow.down.right.and.arrow.up.left")
                            .font(.caption2.weight(.semibold)).foregroundStyle(isFresh ? LunaColors.secondaryText : LunaColors.success)
                        Text(titleText).font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                        if !summaryText.isEmpty { Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5).background(LunaColors.surfaceSecondary.opacity(0.9), in: Capsule())
                    .overlay(Capsule().strokeBorder(isFresh ? LunaColors.separator : LunaColors.success.opacity(0.32), lineWidth: 0.6))
                }.buttonStyle(.plain)
                Rectangle().fill(LunaColors.separator.opacity(0.7)).frame(height: 0.5)
            }
            if isExpanded && !summaryText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("压缩后保留的对话要点", systemImage: "doc.text").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    Text(summaryText).font(.caption).foregroundStyle(LunaColors.primaryText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(LunaColors.surfaceSecondary.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
            }
        }.padding(.vertical, 6)
    }
}

// MARK: - 会话 ID 短码复制胶囊

public struct LunaSessionIdCopyChip: View {
    public let threadId: String
    public var usesCardInnerFill: Bool = false
    public var onCopied: ((LunaContextActionFeedback) -> Void)? = nil
    @State private var justCopied = false
    @State private var resetTask: Task<Void, Never>? = nil

    public init(threadId: String, usesCardInnerFill: Bool = false, onCopied: ((LunaContextActionFeedback) -> Void)? = nil) {
        self.threadId = threadId; self.usesCardInnerFill = usesCardInnerFill; self.onCopied = onCopied
    }

    public static func shortId(for rawId: String) -> String {
        let t = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= 8 ? t : String(t.prefix(8))
    }

    private var cleanFullId: String { threadId.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shortCode: String { Self.shortId(for: cleanFullId) }

    public var body: some View {
        if !cleanFullId.isEmpty {
            Button(action: copyFullThreadId) {
                HStack(spacing: 4) {
                    Text("ID: \(shortCode)").font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(justCopied ? LunaColors.success : LunaColors.secondaryText).lineLimit(1)
                    Image(systemName: justCopied ? "checkmark" : "doc.on.doc").font(.caption2.weight(.semibold))
                        .foregroundStyle(justCopied ? LunaColors.success : LunaColors.accent)
                }
                .padding(.horizontal, 8.5).padding(.vertical, 4.5)
                .background(Capsule(style: .continuous).fill(justCopied ? LunaColors.success.opacity(0.12) : (usesCardInnerFill ? LunaColors.background.opacity(0.85) : LunaColors.secondaryBackground)))
                .overlay(Capsule(style: .continuous).stroke(justCopied ? LunaColors.success.opacity(0.4) : LunaColors.separator.opacity(0.65), lineWidth: 0.8))
                .fixedSize(horizontal: true, vertical: false)
            }.buttonStyle(.plain).accessibilityLabel("复制完整会话 ID \(shortCode)").onDisappear { resetTask?.cancel() }
        }
    }

    private func copyFullThreadId() {
        LunaClipboard.copy(cleanFullId); LunaHaptics.light()
        withAnimation(.easeInOut(duration: 0.16)) { justCopied = true }
        onCopied?(.init(message: "已复制会话 ID", isError: false))
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { justCopied = false }
        }
    }
}

// MARK: - 思考过程 / 新建会话 / 切换会话 Sheet

struct LunaChatHiddenProcessSheet: View {
    let items: [LunaMausMessage], onClose: () -> Void
    var body: some View {
        NavigationStack {
            List(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(LunaFriendlyActionTranslator.translateProcessKind(item.kind)).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent)
                        Spacer()
                        Text(item.createdDate.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                    }
                    Text(item.thinkingText ?? item.displayText).font(.caption).foregroundStyle(LunaColors.secondaryText).textSelection(.enabled)
                }.padding(.vertical, 4)
            }
            .navigationTitle("已收起的思考与过程").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭", action: onClose) } }
        }.presentationDetents([.medium, .large])
    }
}

struct LunaChatNewTaskSheet: View {
    let botId: String, botDisplayName: String, onCreated: (String) -> Void, onCancel: () -> Void
    @State private var title = ""
    @State private var prompt = ""
    @State private var isCreating = false
    @State private var createErrorMessage: String? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("新会话信息") {
                    TextField("会话标题（如：排查服务器日志）", text: $title)
                    TextField("第一条指令（可选，填了会立刻发送）", text: $prompt, axis: .vertical).lineLimit(2...5)
                }
                if let createErrorMessage {
                    Section {
                        Label(createErrorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(LunaColors.danger)
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("给 \(botDisplayName) 新建会话").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isCreating ? "创建中…" : "创建") {
                        Task {
                            isCreating = true
                            createErrorMessage = nil
                            let ct = title.trimmingCharacters(in: .whitespacesAndNewlines), cp = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let tid = await LunaMausBotStore.shared.createTaskAndSend(botId: botId, title: ct.isEmpty ? String(cp.prefix(24)) : ct, text: cp.isEmpty ? ct : cp) {
                                LunaHaptics.success(); onCreated(tid)
                            } else {
                                createErrorMessage = LunaMausBotStore.shared.lastError ?? "没能建好新会话，请检查网络连接后再试一次。"
                            }
                            isCreating = false
                        }
                    }.disabled(isCreating || (title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 420, minHeight: 280)
    }
}

struct LunaChatThreadSwitcherSheet: View {
    let bot: LunaMausBot, botDisplayName: String, currentThreadId: String
    let activeTasks: [LunaMausTask], closedTasks: [LunaMausTask], hiddenProcessCount: Int
    let onSelectThread: (String) -> Void, onCloseTask: (LunaMausTask) -> Void, onReopenTask: (LunaMausTask) -> Void
    let onCreateNew: () -> Void, onInspectHiddenProcess: (() -> Void)?, onDismiss: () -> Void

    @State private var showClosedSection = false
    @State private var copiedThreadId: String? = nil
    @State private var copyToastTask: Task<Void, Never>? = nil

    private func copyThreadId(_ rawId: String) {
        let clean = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        LunaClipboard.copy(clean); LunaHaptics.light()
        withAnimation(.easeInOut(duration: 0.16)) { copiedThreadId = clean }
        copyToastTask?.cancel()
        copyToastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { copiedThreadId = nil }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Button { LunaHaptics.selection(); onSelectThread(bot.activeThreadId) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right.fill").font(.subheadline)
                                    .foregroundStyle(currentThreadId == bot.activeThreadId ? LunaColors.accent : LunaColors.secondaryText).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text("\(botDisplayName) · 主会话").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                        if currentThreadId == bot.activeThreadId { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(LunaColors.accent) }
                                    }
                                    HStack(spacing: 5) {
                                        Text(bot.isBusy ? "正在回复中…" : "默认主对话").font(.caption2).foregroundStyle(bot.isBusy ? LunaColors.warning : LunaColors.secondaryText).lineLimit(1)
                                        let shortMain = LunaSessionIdCopyChip.shortId(for: bot.activeThreadId)
                                        if !shortMain.isEmpty { Text("· ID: \(shortMain)").font(.caption2.monospaced()).foregroundStyle(LunaColors.secondaryText.opacity(0.85)).lineLimit(1) }
                                    }
                                }
                                Spacer(minLength: 4)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)

                        if !bot.activeThreadId.isEmpty {
                            let isCopied = copiedThreadId == bot.activeThreadId
                            Button { copyThreadId(bot.activeThreadId) } label: {
                                Label(isCopied ? "已复制" : "复制ID", systemImage: isCopied ? "checkmark" : "doc.on.doc").font(.caption2.weight(.medium))
                                    .foregroundStyle(isCopied ? LunaColors.success : LunaColors.accent).padding(.horizontal, 8).padding(.vertical, 5)
                                    .background((isCopied ? LunaColors.success : LunaColors.accent).opacity(0.11), in: Capsule())
                            }.buttonStyle(.borderless).accessibilityLabel("复制主会话 ID")
                        }
                    }.padding(.vertical, 2)
                }

                Section {
                    if activeTasks.isEmpty {
                        Label("暂无其他活跃会话，点右上角可新建", systemImage: "sparkles").font(.caption).foregroundStyle(LunaColors.secondaryText).padding(.vertical, 4)
                    } else {
                        ForEach(activeTasks) { task in
                            activeTaskRow(task).swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { LunaHaptics.light(); onCloseTask(task) } label: { Label("关闭", systemImage: "xmark.circle") }
                            }
                        }
                    }
                } header: { Text(activeTasks.isEmpty ? "其他会话" : "活跃会话（\(activeTasks.count)）") }

                if hiddenProcessCount > 0, let onInspectHiddenProcess {
                    Section {
                        Button { LunaHaptics.light(); onInspectHiddenProcess() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "text.magnifyingglass").font(.subheadline).foregroundStyle(LunaColors.accent)
                                Text("查看已收起的思考过程（\(hiddenProcessCount)）").font(.subheadline).foregroundStyle(LunaColors.primaryText)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                            }
                        }.buttonStyle(.plain)
                    }
                }

                if !closedTasks.isEmpty {
                    Section {
                        Button { LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.2)) { showClosedSection.toggle() } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "archivebox").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                                Text("已关闭会话（\(closedTasks.count)）").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                                Spacer()
                                Image(systemName: showClosedSection ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText.opacity(0.8))
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if showClosedSection {
                            ForEach(closedTasks) { task in
                                closedTaskRow(task).swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button { LunaHaptics.light(); onReopenTask(task) } label: { Label("恢复", systemImage: "arrow.uturn.backward") }.tint(LunaColors.accent)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped).navigationTitle("切换会话").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成", action: onDismiss) }
                ToolbarItem(placement: .confirmationAction) { Button { LunaHaptics.light(); onCreateNew() } label: { Label("新建会话", systemImage: "plus.bubble") } }
            }
            .overlay(alignment: .top) {
                if copiedThreadId != nil {
                    LunaContextToastPill(feedback: .init(message: "已复制会话 ID", isError: false)) { withAnimation(.easeOut(duration: 0.16)) { copiedThreadId = nil } }
                        .padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .onDisappear { copyToastTask?.cancel() }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func activeTaskRow(_ task: LunaMausTask) -> some View {
        let isCurrent = task.threadId == currentThreadId, isCopied = copiedThreadId == task.threadId
        return HStack(spacing: 10) {
            Button { LunaHaptics.selection(); onSelectThread(task.threadId) } label: {
                HStack(spacing: 10) {
                    Image(systemName: isCurrent ? "checkmark.circle.fill" : "text.bubble").font(.subheadline)
                        .foregroundStyle(isCurrent ? LunaColors.accent : LunaColors.secondaryText).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(task.displayTitle).font(.subheadline.weight(isCurrent ? .semibold : .medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                            if task.unread == true && !isCurrent { Circle().fill(LunaColors.accent).frame(width: 6, height: 6) }
                        }
                        HStack(spacing: 5) {
                            if let u = task.updatedDate { Text(u.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                            if let ctx = task.contextSummaryText { Text("· 上下文 \(ctx)").font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1) }
                            let sid = LunaSessionIdCopyChip.shortId(for: task.threadId)
                            if !sid.isEmpty { Text("· \(sid)").font(.caption2.monospaced()).foregroundStyle(LunaColors.secondaryText.opacity(0.8)).lineLimit(1) }
                        }
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)

            Button { copyThreadId(task.threadId) } label: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold))
                    .foregroundStyle(isCopied ? LunaColors.success : LunaColors.accent).frame(width: 28, height: 26)
                    .background((isCopied ? LunaColors.success : LunaColors.accent).opacity(0.1), in: Capsule())
            }.buttonStyle(.borderless).accessibilityLabel("复制会话 ID \(LunaSessionIdCopyChip.shortId(for: task.threadId))")

            Button { LunaHaptics.light(); onCloseTask(task) } label: {
                Label("关闭", systemImage: "xmark").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(LunaColors.secondaryBackground, in: Capsule())
                    .overlay(Capsule().stroke(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
            }.buttonStyle(.borderless).accessibilityLabel("关闭会话 \(task.displayTitle)")
        }.padding(.vertical, 2)
    }

    private func closedTaskRow(_ task: LunaMausTask) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.displayTitle).font(.subheadline).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                if let u = task.updatedDate { Text(u.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(LunaColors.secondaryText.opacity(0.75)) }
            }
            Spacer(minLength: 8)
            Button { LunaHaptics.light(); onReopenTask(task) } label: {
                Text("恢复").font(.caption.weight(.medium)).foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(LunaColors.accent.opacity(0.1), in: Capsule())
            }.buttonStyle(.borderless).accessibilityLabel("恢复会话 \(task.displayTitle)")
        }.padding(.vertical, 2)
    }
}
