#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - macOS 全局快捷键 (⌥ Space) + Spotlight 风格悬浮极简派活框（沙盒兼容，无需辅助功能权限）

@MainActor
final class LunaMacQuickDispatchController {
    static let shared = LunaMacQuickDispatchController()

    private var panel: NSPanel?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var isRegistered = false

    private init() {}

    func registerGlobalHotKeyIfNeeded() {
        guard !isRegistered else { return }
        isRegistered = true

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr && hotKeyID.id == 1 {
                Task { @MainActor in
                    LunaMacQuickDispatchController.shared.togglePanel()
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x4C554E41), id: 1) // 'LUNA'
        // ⌥ Space（Option + Space），沙盒与 App Store 全兼容
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func togglePanel() {
        if let panel, panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        let panel = ensurePanel()
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let width: CGFloat = 560
            let height: CGFloat = 156
            let x = visible.midX - width / 2
            let y = visible.maxY - height - 130
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hidePanel() {
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 156),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true

        let host = NSHostingView(rootView: LunaMacQuickDispatchPanelView(onClose: { [weak self] in
            self?.hidePanel()
        }))
        p.contentView = host
        self.panel = p
        return p
    }
}

private struct LunaMacQuickDispatchPanelView: View {
    let onClose: () -> Void

    private var maus = LunaMausBotStore.shared
    @State private var draftText: String = ""
    @State private var selectedBotId: String = ""
    @State private var includeClipboard: Bool = false
    @State private var isSending: Bool = false
    @State private var feedbackText: String? = nil
    @FocusState private var isInputFocused: Bool

    private var activeBot: LunaMausBot? {
        if !selectedBotId.isEmpty, let hit = maus.bots.first(where: { $0.id == selectedBotId }) {
            return hit
        }
        return maus.primaryBot ?? maus.bots.first
    }

    private var clipboardSnippet: String {
        let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "" : String(raw.prefix(600))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LunaColors.accent)

                Menu {
                    ForEach(maus.bots) { bot in
                        Button {
                            selectedBotId = bot.id
                        } label: {
                            Label(bot.name, systemImage: bot.id == activeBot?.id ? "checkmark" : "sparkles")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeBot?.name ?? "主助手")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                if !clipboardSnippet.isEmpty {
                    Toggle(isOn: $includeClipboard) {
                        Label("附剪贴板", systemImage: "doc.on.clipboard")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                }

                Spacer()

                if let feedbackText {
                    Text(feedbackText)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(LunaColors.success)
                } else {
                    Text("⌥ Space 呼出 · ↩ 发送 · Esc 收起")
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }

            HStack(spacing: 10) {
                TextField("一句话派活，回车立刻发给\(activeBot?.name ?? "主助手")…", text: $draftText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .medium))
                    .focused($isInputFocused)
                    .onSubmit { sendQuickTask() }

                Button {
                    sendQuickTask()
                } label: {
                    Group {
                        if isSending {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 13.5, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(canSend ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LunaColors.separator.opacity(0.7), lineWidth: 0.8)
        )
        .onAppear {
            isInputFocused = true
        }
        .onExitCommand {
            onClose()
        }
    }

    private var canSend: Bool {
        !isSending && activeBot != nil && (!draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (includeClipboard && !clipboardSnippet.isEmpty))
    }

    private func sendQuickTask() {
        guard canSend, let bot = activeBot else { return }
        let userText = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullText: String = {
            if includeClipboard && !clipboardSnippet.isEmpty {
                return userText.isEmpty ? clipboardSnippet : "\(userText)\n\n【剪贴板内容】\n\(clipboardSnippet)"
            }
            return userText
        }()
        isSending = true
        feedbackText = nil
        Task { @MainActor in
            defer { isSending = false }
            let ok = await maus.sendMessage(to: bot, threadId: nil, text: fullText)
            if ok {
                draftText = ""
                includeClipboard = false
                feedbackText = "已派给 \(bot.name)"
                try? await Task.sleep(for: .milliseconds(450))
                feedbackText = nil
                onClose()
            } else {
                feedbackText = "发送失败，请检查连接"
            }
        }
    }
}
#endif
