import AVFoundation
import Speech
import SwiftUI

// MARK: - 原生语音转文字助手（用于便签与交 AI 补充说明，0 第三方依赖）

@MainActor
@Observable
final class LunaWhiteboardVoiceDictation {
    var isRecording = false
    var liveTranscript = ""
    var errorMessage: String? = nil

    @ObservationIgnored private var audioEngine = AVAudioEngine()
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))

    func toggle(onAppend: @escaping (String) -> Void) {
        if isRecording {
            stop(onFinal: onAppend)
        } else {
            start(onAppend: onAppend)
        }
    }

    func start(onAppend: @escaping (String) -> Void) {
        errorMessage = nil
        Task { @MainActor in
            let authStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
            }
            guard authStatus == .authorized else {
                errorMessage = "尚未开启语音识别权限，可在系统设置中开启，或直接打字输入"
                return
            }

            #if os(iOS)
            let micGranted = await AVAudioApplication.requestRecordPermission()
            guard micGranted else {
                errorMessage = "尚未开启麦克风权限，可直接打字输入"
                return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .measurement, options: .duckOthers)
                try session.setActive(true, options: .notifyOthersOnDeactivation)
            } catch {
                errorMessage = "暂时无法启动麦克风，请重试或直接打字"
                return
            }
            #endif

            guard let recognizer = speechRecognizer ?? SFSpeechRecognizer(), recognizer.isAvailable else {
                errorMessage = "当前设备语音识别暂不可用，请直接打字输入"
                return
            }

            stopAudioOnly()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            recognitionRequest = request
            liveTranscript = ""

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }

            do {
                audioEngine.prepare()
                try audioEngine.start()
                isRecording = true
                LunaHaptics.light()
            } catch {
                stopAudioOnly()
                errorMessage = "麦克风启动失败，请重试或直接打字"
                return
            }

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        self.liveTranscript = result.bestTranscription.formattedString
                        if result.isFinal {
                            let finalText = self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.stopAudioOnly()
                            self.isRecording = false
                            if !finalText.isEmpty { onAppend(finalText) }
                        }
                    } else if error != nil {
                        let partial = self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.stopAudioOnly()
                        self.isRecording = false
                        if !partial.isEmpty { onAppend(partial) }
                    }
                }
            }
        }
    }

    func stop(onFinal: ((String) -> Void)? = nil) {
        let captured = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        recognitionRequest?.endAudio()
        stopAudioOnly()
        isRecording = false
        liveTranscript = ""
        if !captured.isEmpty {
            onFinal?(captured)
        }
    }

    private func stopAudioOnly() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

// MARK: - 1. 便签新建与编辑弹窗（3 语义色 + 文字/语音输入）

struct LunaWhiteboardStickyEditorSheet: View {
    let existingNode: JSONCanvasNode?
    let onSave: (String, LunaWhiteboardStickyTone) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var tone: LunaWhiteboardStickyTone
    @State private var voice = LunaWhiteboardVoiceDictation()
    @FocusState private var isFocused: Bool

    init(
        existingNode: JSONCanvasNode? = nil,
        onSave: @escaping (String, LunaWhiteboardStickyTone) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.existingNode = existingNode
        self.onSave = onSave
        self.onDelete = onDelete
        _text = State(initialValue: existingNode?.text ?? "")
        _tone = State(initialValue: existingNode?.resolvedStickyTone ?? .warm)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(LunaWhiteboardStickyTone.allCases) { option in
                        let selected = option == tone
                        Button {
                            LunaHaptics.light()
                            withAnimation(LunaMotion.snappy) { tone = option }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(option.dotColor).frame(width: 9, height: 9)
                                Text(option.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selected ? option.background : LunaColors.tertiaryBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? option.border : LunaColors.separator, lineWidth: selected ? 1.4 : 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(minHeight: 150)
                    .background(tone.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tone.border.opacity(0.75), lineWidth: 1))
                    .focused($isFocused)

                if voice.isRecording {
                    HStack(spacing: 8) {
                        Circle().fill(LunaColors.danger).frame(width: 8, height: 8)
                        Text(voice.liveTranscript.isEmpty ? "正在听你说话，说完再点一次停止…" : voice.liveTranscript)
                            .font(.caption)
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let err = voice.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(LunaColors.warning)
                }

                HStack(spacing: 10) {
                    Button {
                        voice.toggle { spoken in
                            let clean = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                text = clean
                            } else {
                                text += "\n" + clean
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: voice.isRecording ? "stop.circle.fill" : "mic.fill")
                                .font(.subheadline.weight(.semibold))
                            Text(voice.isRecording ? "停止转写" : "语音输入")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(voice.isRecording ? .white : LunaColors.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(voice.isRecording ? LunaColors.danger : LunaColors.tertiaryBackground, in: Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))

                    Spacer()

                    if existingNode != nil, let onDelete {
                        Button(role: .destructive) {
                            voice.stop()
                            onDelete()
                            dismiss()
                        } label: {
                            Label("移除", systemImage: "trash")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .background(LunaColors.background)
            .navigationTitle(existingNode == nil ? "新增便签" : "编辑便签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        voice.stop()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("贴到白板") {
                        voice.stop { spoken in
                            if !spoken.isEmpty {
                                text = text.isEmpty ? spoken : (text + "\n" + spoken)
                            }
                        }
                        onSave(text, tone)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && voice.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { isFocused = true }
            .onDisappear { voice.stop() }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 2. 连线标签编辑与删除弹窗

struct LunaWhiteboardEdgeEditorSheet: View {
    let edge: JSONCanvasEdge
    let onSaveLabel: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var labelText: String
    private var quickPresets: [String] { LunaUIConfigStore.shared.current.quickPresets.whiteboardEdgeLabels }

    init(edge: JSONCanvasEdge, onSaveLabel: @escaping (String) -> Void, onDelete: @escaping () -> Void) {
        self.edge = edge
        self.onSaveLabel = onSaveLabel
        self.onDelete = onDelete
        _labelText = State(initialValue: edge.label ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("给这条连线加个简短说明（可选）")
                    .font(.subheadline)
                    .foregroundStyle(LunaColors.secondaryText)

                TextField("例如：先做这个、等它结果", text: $labelText)
                    .textFieldStyle(.roundedBorder)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickPresets, id: \.self) { preset in
                            Button {
                                LunaHaptics.light()
                                labelText = preset
                            } label: {
                                Text(preset)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(labelText == preset ? .white : LunaColors.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(labelText == preset ? LunaColors.accent : LunaColors.tertiaryBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer(minLength: 0)

                Button(role: .destructive) {
                    onDelete()
                    dismiss()
                } label: {
                    Label("移除这条连线", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
            }
            .padding(18)
            .background(LunaColors.background)
            .navigationTitle("连线说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存说明") {
                        onSaveLabel(labelText)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(290)])
    }
}

// MARK: - 3. 引入看板任务到白板弹窗

struct LunaWhiteboardImportTaskSheet: View {
    let boardItems: [LunaMausUnifiedBoardItem]
    let collabGroups: [LunaBoardCollabGroup]
    let existingTaskIds: Set<String>
    let existingGroupIds: Set<String>
    let onAddItem: (LunaMausUnifiedBoardItem) -> Void
    let onAddGroup: (LunaBoardCollabGroup) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !collabGroups.isEmpty {
                    Section("多人协作任务") {
                        ForEach(collabGroups) { group in
                            let alreadyOnBoard = existingGroupIds.contains(group.id)
                            HStack(spacing: 10) {
                                Image(systemName: group.overallTone.icon)
                                    .foregroundStyle(group.overallTone.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(group.summaryLine).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                                }
                                Spacer()
                                if alreadyOnBoard {
                                    Text("已在白板").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                } else {
                                    Button("放到白板") {
                                        onAddGroup(group)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                Section("看板任务卡") {
                    if boardItems.isEmpty {
                        Text("看板里还没有任务，可以直接在白板上贴便签。")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                    } else {
                        ForEach(boardItems.prefix(40)) { item in
                            let alreadyOnBoard = existingTaskIds.contains(item.id)
                            HStack(spacing: 10) {
                                Image(systemName: item.column.systemImage)
                                    .foregroundStyle(item.column.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text("\(item.bot?.name ?? "未指派") · \(item.column.label)")
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer()
                                if alreadyOnBoard {
                                    Text("已在白板").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                } else {
                                    Button("放到白板") {
                                        onAddItem(item)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("引入看板任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 4. 「交 AI」极简 3 选 1 派单弹窗

struct LunaWhiteboardAIDispatchSheet: View {
    let primaryBotName: String
    let selectedTaskCount: Int
    let selectedStickyCount: Int
    let selectedEdgeCount: Int
    let isDispatching: Bool
    let errorNotice: String?
    let onDispatch: (LunaWhiteboardAIDispatchIntent, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var extraNote = ""

    private var selectionSummary: String {
        var parts: [String] = []
        if selectedTaskCount > 0 { parts.append("\(selectedTaskCount) 张任务卡") }
        if selectedStickyCount > 0 { parts.append("\(selectedStickyCount) 张便签") }
        if selectedEdgeCount > 0 { parts.append("\(selectedEdgeCount) 条连线") }
        return parts.isEmpty ? "已选中白板内容" : "已圈中：" + parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(LunaColors.accent)
                    Text(selectionSummary)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if let errorNotice {
                    LunaNoticeBanner(title: "暂未发出", message: errorNotice, tone: .warning)
                }

                VStack(spacing: 10) {
                    ForEach(LunaWhiteboardAIDispatchIntent.allCases) { intent in
                        Button {
                            LunaHaptics.selection()
                            onDispatch(intent, extraNote)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: intent.systemImage)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(intent.isRecommended ? .white : LunaColors.accent)
                                    .frame(width: 36, height: 36)
                                    .background(intent.isRecommended ? LunaColors.accent : LunaColors.accentSoft, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(intent.title)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(LunaColors.primaryText)
                                        if intent.isRecommended {
                                            Text("推荐")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(LunaColors.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(LunaColors.accentSoft, in: Capsule())
                                        }
                                    }
                                    Text(intent.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .padding(13)
                            .lunaCardSurface(cornerRadius: 16, accentTint: intent.isRecommended ? LunaColors.accent : nil)
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                        .disabled(isDispatching)
                    }
                }

                TextField("补充一句话要求（可选）", text: $extraNote)
                    .textFieldStyle(.roundedBorder)

                Spacer(minLength: 0)
            }
            .padding(18)
            .background(LunaColors.background)
            .navigationTitle("交给\(primaryBotName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("先不发") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(430), .large])
    }
}
