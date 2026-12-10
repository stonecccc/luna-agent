#if os(macOS)
    import SwiftUI

    // MARK: - Mac 任务详情面板：思考条目、历史任务轮次与补充记录拆分子视图

    extension MacBoardTaskDetailPanel {
        func thinkingRow(_ entry: LunaBoardThinkingEntry, isLatestActive: Bool) -> some View {
            let expanded = expandedThinkingIds.contains(entry.id)
            let canExpand = entry.hasExpandableContent

            return VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    thinkingRowStatusIcon(entry: entry, isLatestActive: isLatestActive).padding(.top, 2)
                    thinkingRowText(entry: entry, isLatestActive: isLatestActive, expanded: expanded)
                    Spacer(minLength: 4)
                    if let d = entry.formattedDuration {
                        Text(d)
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard canExpand else { return }
                    withAnimation(.easeOut(duration: 0.14)) {
                        if expanded { expandedThinkingIds.remove(entry.id) }
                        else { expandedThinkingIds.insert(entry.id) }
                    }
                }

                if expanded, let d = entry.detail, !d.isEmpty, d != entry.title {
                    Text(d)
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 20)
                }
            }
            .padding(.vertical, 6)
        }

        @ViewBuilder
        private func thinkingRowStatusIcon(entry: LunaBoardThinkingEntry, isLatestActive: Bool) -> some View {
            if entry.isFailed {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.systemRed)
            } else if isLatestActive {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).padding(2)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MacNativeColors.systemGreen)
            }
        }

        private func thinkingRowText(
            entry: LunaBoardThinkingEntry,
            isLatestActive: Bool,
            expanded: Bool
        ) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 12.5, weight: isLatestActive ? .semibold : .regular))
                    .foregroundStyle(entry.isFailed ? MacNativeColors.systemRed : MacNativeColors.label)
                    .lineLimit(expanded ? nil : 2)
                if !expanded, let brief = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !brief.isEmpty, brief != entry.title
                {
                    Text(brief)
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .lineLimit(1)
                }
            }
        }

        func historicalRoundsSection(rounds: [LunaBoardTaskRoundRecord]) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("历史任务记录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MacNativeColors.label)
                    Spacer()
                    Text("保留 \(rounds.count) 轮")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                }

                ForEach(rounds) { round in
                    historicalRoundCard(round)
                }
            }
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(MacNativeColors.separator.opacity(0.4)).frame(height: 0.5)
            }
        }

        private func historicalRoundCard(_ round: LunaBoardTaskRoundRecord) -> some View {
            let isExpanded = expandedHistoricalRoundIds.contains(round.id)
            return VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if isExpanded { expandedHistoricalRoundIds.remove(round.id) }
                        else { expandedHistoricalRoundIds.insert(round.id) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("第 \(round.roundNumber) 轮")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(round.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(MacNativeColors.label)
                                .lineLimit(isExpanded ? nil : 1)
                            Text(
                                "计划 \(round.donePlanCount)/\(round.activePlanSteps.count) · 思考 \(round.totalThinkingSteps) 步" +
                                    (round.planRevisions.isEmpty ? "" : " · \(round.planRevisions.count) 处改动")
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    historicalRoundDetailBody(round)
                        .padding(.top, 4)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(MacNativeColors.codeSurfaceFill(scheme))
            )
        }

        private func historicalRoundDetailBody(_ round: LunaBoardTaskRoundRecord) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                if let instr = round.userInstruction,
                   !instr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    historicalTextBlock(title: "原文", content: instr, isPrimary: true)
                }
                if !round.planSteps.isEmpty {
                    historicalPlanStepsList(round.planSteps)
                }
                if !round.planRevisions.isEmpty {
                    historicalPlanRevisionsList(round.planRevisions)
                }
                if !round.thinkingEntries.isEmpty {
                    historicalThinkingList(round.thinkingEntries)
                }
                if let deliv = round.deliverableText,
                   !deliv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    historicalTextBlock(title: "交付成果", content: deliv, isPrimary: true)
                }
            }
        }

        private func historicalTextBlock(title: String, content: String, isPrimary: Bool) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                Text(LunaBoardInlineTextRenderer.plainText(for: content))
                    .font(.system(size: 12))
                    .foregroundStyle(isPrimary ? MacNativeColors.label : MacNativeColors.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func historicalPlanStepsList(_ steps: [LunaBoardTrackedPlanStep]) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("计划")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(
                                systemName: step.isRemoved
                                    ? "minus.circle"
                                    : (step.isDone ? "checkmark.circle.fill" : "circle")
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(
                                step.isRemoved
                                    ? MacNativeColors.tertiaryLabel
                                    : (step.isDone ? MacNativeColors.systemGreen : MacNativeColors.tertiaryLabel)
                            )
                            Text("\(idx + 1). \(LunaBoardInlineTextRenderer.plainText(for: step.title))")
                                .font(.system(size: 12))
                                .foregroundStyle(step.isRemoved ? MacNativeColors.tertiaryLabel : MacNativeColors.label)
                                .strikethrough(step.isRemoved, color: MacNativeColors.tertiaryLabel)
                            if let kind = step.changeKind, kind != .statusChanged {
                                macPlanChangeBadge(kind)
                            }
                        }
                        ForEach(Array(step.fullPreviousTitles.enumerated()), id: \.offset) { _, prev in
                            Text("原：\(LunaBoardInlineTextRenderer.plainText(for: prev))")
                                .font(.system(size: 11))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                                .strikethrough(true, color: MacNativeColors.tertiaryLabel)
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }

        private func historicalPlanRevisionsList(_ revisions: [LunaBoardPlanRevisionRecord]) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text("计划变更过程（\(revisions.count) 处）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                ForEach(revisions) { rev in
                    HStack(alignment: .top, spacing: 5) {
                        macPlanChangeBadge(rev.kind)
                        Text(rev.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        private func historicalThinkingList(_ entries: [LunaBoardThinkingSnapshotEntry]) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text("思考与追踪（\(entries.count) 条）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                ForEach(entries) { entry in
                    Text("• \(entry.title)")
                        .font(.system(size: 12))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        func followUpSummarySection(rows: [LunaInlineWidgetRow], excludedWidgetIds: Set<String>) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("后续补充记录（\(rows.count)）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacNativeColors.secondaryLabel)

                ForEach(rows) { row in
                    let msg = row.message
                    if !(msg.isWidget && excludedWidgetIds.contains(msg.id)) {
                        followUpRowCard(msg)
                    }
                }
            }
        }

        @ViewBuilder
        private func followUpRowCard(_ msg: LunaMausMessage) -> some View {
            let extracted = LunaMessageAttachmentsExtractor.extract(from: msg)
            let allowEnglish = derivedSnapshot.allowEnglishByMessageId[msg.id] ?? false
            let text = msg.isUser
                ? extracted.cleanText
                : LunaWorkNoiseFilter.cleanAssistantDisplayText(
                    extracted.cleanText,
                    isStreaming: false,
                    allowPureEnglish: allowEnglish
                )
            if !text.isEmpty || !extracted.images.isEmpty || !extracted.files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(msg.isUser ? "我" : (bot?.name ?? "助手"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(msg.isUser ? Color.accentColor : MacNativeColors.secondaryLabel)
                        Text(msg.createdDate.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                        Spacer()
                    }
                    if !extracted.images.isEmpty { LunaChatBubbleImagesView(images: extracted.images) }
                    if !extracted.files.isEmpty { LunaChatBubbleFilesView(files: extracted.files) }
                    if !text.isEmpty {
                        LunaMarkdownView(text: text, isUser: msg.isUser, isStreaming: false).equatable()
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            msg.isUser
                                ? MacNativeColors.userBubbleFill(scheme)
                                : MacNativeColors.codeSurfaceFill(scheme)
                        )
                )
            }
        }
    }
#endif
