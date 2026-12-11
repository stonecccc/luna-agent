#if os(macOS)
    import SwiftUI

    // MARK: - 原生通透检查器（上下文仪表 + 实时协同 + 会话产物速览，彻底告别重复展示最后一条回复）

    struct MacInspectorView: View {
        let bot: LunaMausBot
        let threadId: String
        let contextState: LunaContextDisplayState
        let messages: [LunaMausMessage]
        let onCompactContext: () -> Void
        var onStartFreshContext: (() -> Void)?
        var onOpenGitSheet: (() -> Void)?
        var onContextFeedback: ((LunaContextActionFeedback) -> Void)?
        let onOpenBoardTask: ((LunaMausUnifiedBoardItem) -> Void)?

        private var maus = LunaMausBotStore.shared
        @State private var copiedThreadId = false
        @State private var expandedArtifactId: String? = nil

        private struct SessionArtifact: Identifiable {
            enum Kind {
                case table(headers: [String], alignments: [LunaTableAlignment], rows: [[String]])
                case chart(LunaChartSpec)
                case code(language: String, code: String)
                case file(LunaMausAttachment)
            }

            let id: String
            let title: String
            let subtitle: String
            let icon: String
            let kind: Kind
        }

        private var inFlightTasks: [LunaMausUnifiedBoardItem] {
            maus.boardItems(includePrimaryBot: false).filter(\.isWorking)
        }

        private var artifacts: [SessionArtifact] {
            var result: [SessionArtifact] = []
            var counter = 0
            for msg in messages.reversed().prefix(30) {
                for file in (msg.attachments ?? []).filter({ $0.isImage != true }) {
                    counter += 1
                    let name = file.name ?? "会话附件"
                    result.append(
                        SessionArtifact(
                            id: "file-\(msg.id)-\(counter)",
                            title: name,
                            subtitle: file.size.map { LunaAttachmentFormatters.byteSize($0) } ?? "会话附件",
                            icon: LunaAttachmentFormatters.iconName(forFilename: name, mime: file.mimeType ?? ""),
                            kind: .file(file)
                        )
                    )
                }
                guard !msg.isUser else { continue }
                let blocks = RichMarkdownBlockCache.shared.blocks(
                    for: msg.displayText,
                    isStreaming: false,
                    parser: LunaMarkdownView.parseBlocks
                )
                for block in blocks {
                    switch block {
                    case let .table(_, headers, alignments, rows):
                        counter += 1
                        let firstCol = headers.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "数据表格"
                        result.append(
                            SessionArtifact(
                                id: "tbl-\(msg.id)-\(counter)",
                                title: firstCol.isEmpty ? "数据表格" : firstCol,
                                subtitle: "\(rows.count) 行 · \(max(headers.count, rows.first?.count ?? 0)) 列",
                                icon: "tablecells",
                                kind: .table(headers: headers, alignments: alignments, rows: rows)
                            )
                        )
                    case let .chart(_, _, spec, _) where spec != nil:
                        if let spec {
                            counter += 1
                            result.append(
                                SessionArtifact(
                                    id: "chart-\(msg.id)-\(counter)",
                                    title: spec.title?.isEmpty == false ? spec.title! : "数据图表",
                                    subtitle: "\(spec.data?.count ?? spec.metrics?.count ?? 0) 项数据",
                                    icon: "chart.bar.xaxis",
                                    kind: .chart(spec)
                                )
                            )
                        }
                    case let .code(_, lang, code, _) where code.count >= 40:
                        counter += 1
                        let lineCount = code.split(separator: "\n", omittingEmptySubsequences: false).count
                        result.append(
                            SessionArtifact(
                                id: "code-\(msg.id)-\(counter)",
                                title: lang.isEmpty ? "代码片段" : "\(lang.uppercased()) 片段",
                                subtitle: "\(lineCount) 行代码",
                                icon: "chevron.left.forwardslash.chevron.right",
                                kind: .code(language: lang, code: code)
                            )
                        )
                    default:
                        break
                    }
                    if result.count >= 16 { break }
                }
                if result.count >= 16 { break }
            }
            return result
        }

        var body: some View {
            let usage = min(max(contextState.usageFraction ?? 0, 0), 1)
            let usagePercent = Int((usage * 100).rounded())
            let ringColor: Color = usage >= 0.85 ? MacNativeColors
                .systemRed : (usage >= 0.65 ? MacNativeColors.systemOrange : Color.accentColor)

            List {
                Section("当前会话") {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(MacNativeColors.separator.opacity(0.45), lineWidth: 4.5)
                            Circle()
                                .trim(from: 0, to: max(0.03, usage))
                                .stroke(ringColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(usagePercent)%")
                                .font(MacTypography.badge)
                                .foregroundStyle(MacNativeColors.label)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("上下文占用")
                                .font(MacTypography.sidebarRowSelected)
                                .foregroundStyle(MacNativeColors.label)
                            Text(contextState.summaryText ?? "上下文状态良好")
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Picker("自动整理", selection: Binding(
                            get: { maus.contextAutoCompactMode },
                            set: { mode in
                                guard mode != maus.contextAutoCompactMode else { return }
                                Task {
                                    let res = await maus.setContextAutoCompactMode(mode)
                                    onContextFeedback?(.init(message: res.message, isError: !res.ok))
                                }
                            }
                        )) {
                            ForEach(LunaContextAutoCompactMode.allCases) { mode in
                                Text(mode.shortLabel).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.small)

                        HStack(spacing: 8) {
                            Button("整理上下文", action: onCompactContext)
                                .buttonStyle(.bordered)
                                .controlSize(.regular)

                            if let onStartFreshContext {
                                Button("清空重开", role: .destructive, action: onStartFreshContext)
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)
                            }
                        }

                        HStack(spacing: 8) {
                            if let onOpenGitSheet {
                                Button {
                                    onOpenGitSheet()
                                } label: {
                                    Label("代码仓库", systemImage: "arrow.triangle.branch")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }

                            if !threadId.isEmpty {
                                Button(copiedThreadId ? "已复制编号" : "复制编号") {
                                    LunaClipboard.copy(threadId)
                                    copiedThreadId = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(1400))
                                        copiedThreadId = false
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }
                        }
                    }
                }

                if !inFlightTasks.isEmpty {
                    Section("后台推进中 (\(inFlightTasks.count))") {
                        ForEach(inFlightTasks.prefix(6)) { item in
                            Button {
                                onOpenBoardTask?(item)
                            } label: {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .scaleEffect(0.75)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(MacTypography.controlLabel)
                                            .foregroundStyle(MacNativeColors.label)
                                            .lineLimit(1)
                                        Text(item.subtitle)
                                            .font(MacTypography.metadata)
                                            .foregroundStyle(MacNativeColors.secondaryLabel)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("会话产物") {
                    if artifacts.isEmpty {
                        Text("对话中生成的表格、图表、代码或附件会自动归集在这里，方便左聊右看。")
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(artifacts) { item in
                            artifactRow(item)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }

        @ViewBuilder
        private func artifactRow(_ item: SessionArtifact) -> some View {
            let isExpanded = expandedArtifactId == item.id
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    openArtifact(item, isExpanded: isExpanded)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon)
                            .font(.system(size: MacIconSize.sidebar))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(MacTypography.controlLabel)
                                .foregroundStyle(MacNativeColors.label)
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(MacTypography.metadata)
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded, case let .code(lang, code) = item.kind {
                    artifactCodePreview(lang: lang, code: code)
                }
            }
        }

        private func openArtifact(_ item: SessionArtifact, isExpanded: Bool) {
            switch item.kind {
            case let .table(headers, alignments, rows):
                LunaVisualFullScreenPresenter.shared.present(.table(
                    id: item.id,
                    headers: headers,
                    alignments: alignments,
                    rows: rows
                ))
            case let .chart(spec):
                LunaVisualFullScreenPresenter.shared.present(.chart(id: item.id, spec: spec))
            case .code:
                withAnimation(.easeOut(duration: 0.16)) {
                    expandedArtifactId = isExpanded ? nil : item.id
                }
            case let .file(file):
                if let rawURL = file.url, let url = URL(string: rawURL) {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        private func artifactCodePreview(lang: String, code: String) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(LunaFastCodeHighlighter.highlight(String(code.prefix(1500)), language: lang))
                        .font(MacTypography.code)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .background(
                    MacNativeColors.controlSurface,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                Button("复制全部代码") {
                    LunaClipboard.copy(code)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
#endif
