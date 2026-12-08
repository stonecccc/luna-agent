import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. 会议纪要台原生轻量录音器（iOS / macOS 跨平台）

@MainActor
@Observable
final class LunaMeetingAudioRecorder {
    private static var filenameFormatter: DateFormatter { LunaFormatters.fileTimestamp }

    private(set) var isRecording = false
    private(set) var elapsedSeconds = 0
    private(set) var level: Double = 0.08
    var errorMessage: String? = nil

    private var recorder: AVAudioRecorder?
    private var currentFileURL: URL?
    private var meterTask: Task<Void, Never>?

    var formattedDuration: String { String(format: "%02d:%02d", elapsedSeconds / 60, elapsedSeconds % 60) }

    func startRecording() async {
        guard !isRecording else { return }
        errorMessage = nil
        guard await requestMicrophonePermission() else {
            errorMessage = "还没打开麦克风权限，请到系统设置里允许访问麦克风后再点一键录音。"
            return
        }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            #endif
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("会议录音_\(Self.filenameFormatter.string(from: Date())).m4a")
            try? FileManager.default.removeItem(at: url)
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue, AVEncoderBitRateKey: 32_000
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.record() else { errorMessage = "麦克风暂时被其他应用占用，请关闭后再试一次。"; return }
            recorder = rec; currentFileURL = url; elapsedSeconds = 0; level = 0.12; isRecording = true
            meterTask?.cancel()
            meterTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self, !Task.isCancelled, self.isRecording else { break }
                    self.tick()
                }
            }
            LunaHaptics.light()
        } catch {
            errorMessage = "启动录音失败，请检查麦克风是否正常连接后重试。"
            cleanupSession()
        }
    }

    func cancelRecording() {
        stopInternal()
        if let url = currentFileURL { try? FileManager.default.removeItem(at: url) }
        currentFileURL = nil
    }

    func finishAndBuildFile() -> (file: LunaPendingChatFile, durationSeconds: Int)? {
        guard isRecording else { return nil }
        let duration = max(elapsedSeconds, Int(recorder?.currentTime ?? 0))
        stopInternal()
        guard let url = currentFileURL else { errorMessage = "录音文件未生成，请重新录制。"; return nil }
        defer { try? FileManager.default.removeItem(at: url); currentFileURL = nil }
        guard let data = try? Data(contentsOf: url), data.count > 256 else {
            errorMessage = "录音时间太短，没有录到有效声音，请重新录制。"; return nil
        }
        LunaHaptics.success()
        return (LunaPendingChatFile(filename: url.lastPathComponent, mimeType: "audio/mp4", data: data), max(1, duration))
    }

    private func stopInternal() {
        meterTask?.cancel(); meterTask = nil
        recorder?.stop(); recorder = nil
        isRecording = false; elapsedSeconds = 0; level = 0.08
        cleanupSession()
    }

    private func tick() {
        guard let recorder, recorder.isRecording else { return }
        elapsedSeconds = Int(recorder.currentTime)
        recorder.updateMeters()
        level = max(0.08, min(1.0, Double((recorder.averagePower(forChannel: 0) + 50.0) / 50.0)))
    }

    private func cleanupSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func requestMicrophonePermission() async -> Bool {
        #if os(iOS)
        return await withCheckedContinuation { cont in AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) } }
        #elseif os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #else
        return false
        #endif
    }
}

// MARK: - 2. 会议纪要台快捷指令

enum LunaMeetingQuickAction: String, CaseIterable, Identifiable {
    case onlyTodos = "只提待办", followUpDraft = "生成跟进草稿", rewriteDecisionsAndRisks = "按决策/风险重写"
    var id: String { rawValue }
    var symbolName: String {
        switch self { case .onlyTodos: return "checklist"; case .followUpDraft: return "paperplane"; case .rewriteDecisionsAndRisks: return "exclamationmark.triangle" }
    }
    var prompt: String {
        switch self {
        case .onlyTodos: return "请从上面的会议内容中只提炼出待办清单，逐条写明具体动作、负责人和截止时间。"
        case .followUpDraft: return "请基于这份会议纪要，帮我写一段简短清晰的会后跟进消息草稿，方便直接发给参会人确认。"
        case .rewriteDecisionsAndRisks: return "请把这份纪要按「核心结论」「已定决策」「潜在风险」「待办清单」四个板块重新精炼整理，去掉过程废话。"
        }
    }
}

enum LunaMeetingPrompts {
    static let transcribeAndSummarize = "请帮我把这段音频转写并整理成结构化会议纪要，按「核心结论」「已定决策」「待办清单」三个部分清晰输出，待办标明负责人与时间。"
}

// MARK: - 3. 顶部极简状态条

struct LunaMeetingStatusHeaderBar: View {
    let recorder: LunaMeetingAudioRecorder
    @Binding var isCollapsed: Bool
    let isBusy: Bool
    let onFinishRecording: () -> Void
    private let meetingTint = LunaChatWorkspaceMode.meetingMinutes.accentColor

    var body: some View {
        if recorder.isRecording {
            HStack(spacing: 10) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Text("正在录音").font(.caption.weight(.semibold)).foregroundStyle(Color.red)
                Text(recorder.formattedDuration).font(.caption.monospacedDigit().weight(.bold)).foregroundStyle(LunaColors.primaryText)
                GeometryReader { geo in
                    Capsule().fill(Color.red.opacity(0.18)).overlay(alignment: .leading) {
                        Capsule().fill(Color.red).frame(width: max(8, geo.size.width * recorder.level)).animation(.linear(duration: 0.18), value: recorder.level)
                    }
                }.frame(height: 5).frame(maxWidth: 90)
                Spacer()
                Button("取消") { recorder.cancelRecording() }.font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).buttonStyle(.plain)
                Button(action: onFinishRecording) {
                    Text("结束并整理").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Color.red, in: Capsule())
                }.buttonStyle(.plain).disabled(isBusy)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Color.red.opacity(0.08))
            .overlay(alignment: .bottom) { Divider().overlay(Color.red.opacity(0.25)) }
        } else if !isCollapsed {
            HStack(spacing: 8) {
                Image(systemName: "waveform.and.mic").font(.system(size: 12, weight: .semibold)).foregroundStyle(meetingTint)
                Text("下方点「一键录音」或「传音频」，自动拆出结论、决策与可勾选待办").font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    LunaHaptics.selection(); withAnimation(.easeInOut(duration: 0.18)) { isCollapsed = true }
                } label: {
                    Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).foregroundStyle(LunaColors.tertiaryText)
                        .frame(width: 24, height: 24).background(LunaColors.surfaceElevated, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("收起提示条")
            }
            .padding(.horizontal, 14).padding(.vertical, 7).background(LunaColors.surfacePrimary.opacity(0.94))
            .overlay(alignment: .bottom) { Divider().overlay(LunaColors.separator.opacity(0.6)) }
        }
    }
}

// MARK: - 4. 底部常驻大号「一键录音 / 传音频」+ 快捷提炼胶囊栏

struct LunaMeetingComposerAccessoryBar: View {
    let recorder: LunaMeetingAudioRecorder
    let isBusy: Bool
    let onSendCommand: (String) -> Void
    let onSendAudioFile: (LunaPendingChatFile, String) -> Void

    @State private var showAudioImporter = false
    private let meetingTint = LunaChatWorkspaceMode.meetingMinutes.accentColor

    var body: some View {
        VStack(spacing: 6) {
            if let err = recorder.errorMessage, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.orange)
                    Text(err).font(.caption2).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    #if os(iOS)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("去设置") { UIApplication.shared.open(url) }.font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent).buttonStyle(.plain)
                    }
                    #endif
                    Button { recorder.errorMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(LunaColors.tertiaryText)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14)
            }

            LunaWorkspaceAccessoryScroll {
                ForEach(LunaMeetingQuickAction.allCases) { action in
                    LunaWorkspaceChipButton(title: action.rawValue, symbol: action.symbolName, iconTint: meetingTint, isDisabled: isBusy || recorder.isRecording) {
                        onSendCommand(action.prompt)
                    }
                }
            }

            if recorder.isRecording {
                HStack(spacing: 10) {
                    Button { LunaHaptics.light(); recorder.cancelRecording() } label: {
                        Text("取消录音").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(.plain)
                    Button(action: finishAndSend) {
                        HStack(spacing: 8) {
                            Circle().fill(.white).frame(width: 8, height: 8)
                            Text("结束并发送整理 · \(recorder.formattedDuration)").font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.98)).disabled(isBusy)
                }.padding(.horizontal, 14)
            } else {
                HStack(spacing: 8) {
                    Button { Task { await recorder.startRecording() } } label: {
                        Label("一键录音", systemImage: "mic.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(isBusy ? meetingTint.opacity(0.45) : meetingTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.98)).disabled(isBusy)

                    Button { LunaHaptics.light(); showAudioImporter = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform.badge.plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(meetingTint)
                            Text("传音频").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(meetingTint.opacity(0.35), lineWidth: 0.7))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.98)).disabled(isBusy).opacity(isBusy ? 0.5 : 1)
                }.padding(.horizontal, 14)
            }
        }
        .padding(.top, 2).padding(.bottom, 2).background(LunaColors.background)
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                if let file = LunaPendingChatFile.from(securityScopedURL: url) {
                    onSendAudioFile(file, LunaMeetingPrompts.transcribeAndSummarize)
                } else {
                    recorder.errorMessage = "没能读取这个音频文件，请确认文件完整后再试。"
                }
            }
        }
    }

    private func finishAndSend() {
        guard let result = recorder.finishAndBuildFile() else { return }
        onSendAudioFile(result.file, LunaMeetingPrompts.transcribeAndSummarize)
    }
}

// MARK: - 5. 空态极简起手卡（复用 LunaWorkspaceEmptyShell）

struct LunaMeetingEmptyCard: View {
    let botName: String, isBusy: Bool
    let onStartRecording: () -> Void
    let onQuickPrompt: (String) -> Void
    private let meetingTint = LunaChatWorkspaceMode.meetingMinutes.accentColor

    var body: some View {
        LunaWorkspaceEmptyShell(
            mode: .meetingMinutes,
            title: "\(botName) · 会议纪要台",
            subtitle: "直接录音或上传音频，自动拆出结论、决策与可勾选待办"
        ) {
            HStack(spacing: 8) {
                Button { LunaHaptics.light(); onStartRecording() } label: {
                    Label("立刻开始录音", systemImage: "mic.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(meetingTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain).disabled(isBusy)

                Button { LunaHaptics.light(); onQuickPrompt("请把最近一条会议录音或纪要按「核心结论」「已定决策」「待办清单」整理给我。") } label: {
                    Text("整理最近会议").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.primaryText)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                }.buttonStyle(.plain).disabled(isBusy)
            }
        }
    }
}

// MARK: - 6. 结构化纪要解析器与可勾选待办卡片

struct LunaMeetingTodoItem: Identifiable, Equatable { let id: String, text: String, initiallyChecked: Bool }

struct LunaMeetingMinutesData: Equatable {
    let conclusions: [String], decisions: [String], todos: [LunaMeetingTodoItem]
    var sectionCount: Int { (conclusions.isEmpty ? 0 : 1) + (decisions.isEmpty ? 0 : 1) + (todos.isEmpty ? 0 : 1) }
    var shouldDisplay: Bool { !todos.isEmpty || sectionCount >= 2 }
}

enum LunaMeetingMinutesParser {
    private final class CacheEntry: NSObject { let data: LunaMeetingMinutesData?; init(_ d: LunaMeetingMinutesData?) { data = d } }
    private static let cache: NSCache<NSString, CacheEntry> = { let c = NSCache<NSString, CacheEntry>(); c.countLimit = 200; LunaCacheRegistry.shared.register(id: "chat.meetingMinutes", cache: c); return c }()
    private enum SectionKind { case conclusion, decision, todo, other }
    private static let leadingIndexRegex = try? NSRegularExpression(pattern: #"^(?:[0-9]{1,2}[\.\、\)\s]+|[一二三四五六七八九十]+[\、\.\s]+)"#)
    private static let bulletPrefixRegex = try? NSRegularExpression(pattern: #"^(?:[-*•·]\s+|[0-9]{1,2}[\.\、\)]\s+)"#)
    private static let sectionRules: [(SectionKind, [String])] = [
        (.conclusion, ["核心结论", "会议结论", "核心总结", "一句话结论", "主要结论", "结论", "总结", "摘要", "summary", "conclusion"]),
        (.decision, ["已定决策", "核心决策", "达成决策", "会议决策", "已拍板", "拍板", "决策", "决议", "decision"]),
        (.todo, ["待办清单", "待办事项", "下一步待办", "行动项", "跟进事项", "后续待办", "待办", "action item", "todo", "to-do"])
    ]

    static func parse(messageId: String, text: String) -> LunaMeetingMinutesData? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16 else { return nil }
        let cacheKey = "\(messageId)|\(trimmed.count)|\(trimmed.hashValue)" as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit.data }
        var conclusions: [String] = [], decisions: [String] = [], todos: [LunaMeetingTodoItem] = []
        var current: SectionKind = .other

        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if let (sec, rem) = detectSectionHeader(line) {
                current = sec
                if let rem, !rem.isEmpty { appendItem(rem, to: sec, messageId: messageId, conclusions: &conclusions, decisions: &decisions, todos: &todos) }
                continue
            }
            if line.hasPrefix("#") || (line.hasPrefix("**") && line.hasSuffix("**") && line.count <= 24) { current = .other; continue }
            let lower = line.lowercased()
            let isChecklist = ["- [ ] ", "- [x] ", "* [ ] ", "* [x] "].contains(where: lower.hasPrefix)
            if current != .other {
                appendItem(line, to: current, messageId: messageId, conclusions: &conclusions, decisions: &decisions, todos: &todos)
            } else if isChecklist {
                appendItem(line, to: .todo, messageId: messageId, conclusions: &conclusions, decisions: &decisions, todos: &todos)
            }
        }
        let data = LunaMeetingMinutesData(conclusions: Array(conclusions.prefix(6)), decisions: Array(decisions.prefix(6)), todos: Array(todos.prefix(12)))
        let result = data.shouldDisplay ? data : nil
        cache.setObject(CacheEntry(result), forKey: cacheKey)
        return result
    }

    private static func stripPrefix(_ regex: NSRegularExpression?, in text: String) -> String {
        guard let regex, let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let r = Range(m.range, in: text) else { return text }
        var copy = text; copy.removeSubrange(r); return copy
    }

    private static func detectSectionHeader(_ rawLine: String) -> (SectionKind, String?)? {
        var cleaned = String(rawLine.trimmingCharacters(in: .whitespacesAndNewlines).drop { "#*-• ".contains($0) })
            .replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = stripPrefix(leadingIndexRegex, in: cleaned).trimmingCharacters(in: .whitespacesAndNewlines)

        let headerPart: String, remainderPart: String?
        if let colonIdx = cleaned.firstIndex(where: { $0 == "：" || $0 == ":" }) {
            let left = String(cleaned[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(cleaned[cleaned.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard left.count <= 14 else { return nil }
            headerPart = left; remainderPart = right.isEmpty ? nil : right
        } else {
            guard cleaned.count <= 18 else { return nil }
            headerPart = cleaned; remainderPart = nil
        }
        let lower = headerPart.lowercased()
        return sectionRules.first { $0.1.contains(where: lower.contains) }.map { ($0.0, remainderPart) }
    }

    private static func appendItem(_ rawLine: String, to section: SectionKind, messageId: String, conclusions: inout [String], decisions: inout [String], todos: inout [LunaMeetingTodoItem]) {
        var text = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        var checked = false
        let lower = text.lowercased()
        if lower.hasPrefix("- [x] ") || lower.hasPrefix("* [x] ") { checked = true; text = String(text.dropFirst(6)) }
        else if lower.hasPrefix("- [ ] ") || lower.hasPrefix("* [ ] ") { text = String(text.dropFirst(6)) }
        else { text = stripPrefix(bulletPrefixRegex, in: text) }
        text = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "无", text != "暂无" else { return }
        switch section {
        case .conclusion: if !conclusions.contains(text) { conclusions.append(text) }
        case .decision: if !decisions.contains(text) { decisions.append(text) }
        case .todo: if !todos.contains(where: { $0.text == text }) { todos.append(.init(id: "\(messageId)-todo-\(todos.count)", text: text, initiallyChecked: checked)) }
        case .other: break
        }
    }
}

@MainActor
@Observable
final class LunaMeetingTodoCheckStore {
    static let shared = LunaMeetingTodoCheckStore()
    private let storageKey = "luna.meetingTodoCheckedIds.v1"
    private(set) var checkedIds: Set<String> = []

    private init() {
        if let saved = UserDefaults.standard.array(forKey: storageKey) as? [String] { checkedIds = Set(saved) }
    }
    func isChecked(_ item: LunaMeetingTodoItem) -> Bool { checkedIds.contains(item.id) || item.initiallyChecked }
    func toggle(_ item: LunaMeetingTodoItem) {
        if checkedIds.contains(item.id) { checkedIds.remove(item.id) } else { checkedIds.insert(item.id) }
        UserDefaults.standard.set(Array(checkedIds.prefix(400)), forKey: storageKey)
    }
}

struct LunaMeetingStructuredCard: View {
    let data: LunaMeetingMinutesData, isBusy: Bool
    let onSyncTodos: ([String]) -> Void

    private var checkStore = LunaMeetingTodoCheckStore.shared
    private let meetingTint = LunaChatWorkspaceMode.meetingMinutes.accentColor
    private var selectedTodoTexts: [String] { data.todos.filter { checkStore.isChecked($0) }.map(\.text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(meetingTint)
                Text("结构化纪要卡片").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                Spacer()
                if !data.todos.isEmpty {
                    Text("\(selectedTodoTexts.count)/\(data.todos.count) 已选").font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(LunaColors.tertiaryText)
                }
            }
            if !data.conclusions.isEmpty { sectionBlock(title: "核心结论", icon: "sparkles", tint: LunaColors.accent, items: data.conclusions) }
            if !data.decisions.isEmpty { sectionBlock(title: "已定决策", icon: "checkmark.seal.fill", tint: .orange, items: data.decisions) }
            if !data.todos.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("待办清单", systemImage: "checklist").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.success)
                    ForEach(data.todos) { item in
                        let checked = checkStore.isChecked(item)
                        Button { LunaHaptics.selection(); checkStore.toggle(item) } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(checked ? LunaColors.success : LunaColors.tertiaryText).padding(.top, 1)
                                Text(item.text).font(.caption).foregroundStyle(checked ? LunaColors.primaryText : LunaColors.primaryText.opacity(0.92))
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(checked ? LunaColors.success.opacity(0.10) : LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(checked ? LunaColors.success.opacity(0.35) : LunaColors.separator.opacity(0.6), lineWidth: 0.5))
                        }.buttonStyle(.plain)
                    }
                    let targets = selectedTodoTexts.isEmpty ? data.todos.map(\.text) : selectedTodoTexts
                    Button { LunaHaptics.light(); onSyncTodos(targets) } label: {
                        Label(selectedTodoTexts.isEmpty ? "一键同步全部 \(data.todos.count) 项待办到任务中心" : "一键同步已选 \(selectedTodoTexts.count) 项待办到任务中心", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(isBusy ? LunaColors.success.opacity(0.45) : LunaColors.success, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }.buttonStyle(LunaTactileButtonStyle(scale: 0.98)).disabled(isBusy).padding(.top, 3)
                }
            }
        }
        .padding(12)
        .background(LunaColors.surfaceElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(meetingTint.opacity(0.26), lineWidth: 0.65))
    }

    private func sectionBlock(title: String, icon: String, tint: Color, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•").font(.caption.weight(.bold)).foregroundStyle(tint)
                        Text(line).font(.caption).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}
