import SwiftUI

// MARK: - OpenMausBot 交互卡片（Widget）原生渲染与一键提交

public enum LunaWidgetSupersedePolicy {
    /// 交互卡片绝不因后续出现新用户消息或新助手回复而自动作废/置灰。
    /// 仅当用户真正提交/取消该卡片（本地回执），或后端明确返回 `settled` / `status in ["submitted", "cancelled", "canceled"]` 时才锁定。
    public static func supersededWidgetIds(in messages: [LunaMausMessage]) -> Set<String> {
        let stubs = messages.map {
            LunaWidgetSettledPolicyCore.MessageStub(id: $0.id, isUser: $0.isUser, isWidget: $0.isWidget, turnId: $0.turnId)
        }
        return LunaWidgetSettledPolicyCore.supersededWidgetIds(in: stubs)
    }

    public static func isWidgetSettled(payload: LunaWidgetPayload?, hasLocalReceipt: Bool) -> Bool {
        LunaWidgetSettledPolicyCore.isWidgetSettled(
            hasServerSettled: payload?.settled != nil,
            serverStatus: payload?.status,
            hasLocalReceipt: hasLocalReceipt
        )
    }
}

public struct LunaWidgetCardView: View {
    public let message: LunaMausMessage
    public let bot: LunaMausBot
    public let threadId: String
    public var compact: Bool = false
    public var isHighlighted: Bool = false
    public var isSuperseded: Bool = false

    @Environment(\.openURL) private var openURL
    private var localReceiptStore = LunaWidgetLocalReceiptStore.shared

    @State private var fieldValues: [String: LunaWidgetFieldValue] = [:]
    @State private var otherValues: [String: String] = [:]
    @State private var extraNote = ""
    @State private var isSubmitting = false
    @State private var submittingRef: String? = nil
    @State private var errorNotice: String? = nil
    @State private var didInitializeFields = false
    @State private var isSettledExpanded = false
    @State private var highlightPulse = false
    @FocusState private var isNoteFocused: Bool

    public init(message: LunaMausMessage, bot: LunaMausBot, threadId: String, compact: Bool = false, isHighlighted: Bool = false, isSuperseded: Bool = false) {
        self.message = message; self.bot = bot; self.threadId = threadId; self.compact = compact; self.isHighlighted = isHighlighted; self.isSuperseded = isSuperseded
    }

    private var payload: LunaWidgetPayload? { message.widget }
    private var rootNode: LunaWidgetNode? { payload?.root }
    private var serverSettled: LunaWidgetSettled? { payload?.settled }
    private var localReceipt: LunaWidgetLocalReceipt? { localReceiptStore.receipt(for: message.id) }
    private var isExplicitlySettled: Bool {
        LunaWidgetSupersedePolicy.isWidgetSettled(payload: payload, hasLocalReceipt: localReceipt != nil)
    }
    private var isImplicitlySuperseded: Bool { false }
    private var isSettled: Bool { isExplicitlySettled }
    private var fieldLabelsMap: [String: String] { rootNode?.collectFieldLabels() ?? [:] }
    private var extractedNativeNoteNode: LunaWidgetNode? { rootNode?.primaryNativeNoteInputNode }
    private var companionNoteForm: LunaWidgetNode.CompanionNoteForm? { rootNode?.companionNoteForm }
    private var keepsNativeNoteInMultiFieldForm: Bool { rootNode?.isPrimaryNoteInsideMultiFieldForm == true }

    private var settledDisplayLabel: String {
        for cand in [serverSettled?.label, localReceipt?.label] {
            if let t = cand?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return payload?.isCancelledByServer == true ? "已取消" : "已提交"
    }

    private var extractedNativeNoteFieldName: String? {
        guard let node = extractedNativeNoteNode else { return nil }
        let name = node.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name?.isEmpty == false) ? name : node.id
    }

    private var shouldShowUnifiedNoteSection: Bool {
        guard let root = rootNode, !isSettled else { return false }
        if keepsNativeNoteInMultiFieldForm { return false }
        return extractedNativeNoteNode != nil || root.hasSubmittableAction
    }

    private func shouldSkipNodeInBody(_ node: LunaWidgetNode) -> Bool {
        if keepsNativeNoteInMultiFieldForm { return false }
        if let noteForm = companionNoteForm, node.type == "Form", (node.nodeId ?? node.id) == noteForm.formNodeId {
            return true
        }
        guard let nativeNote = extractedNativeNoteNode else { return false }
        if node.type == nativeNote.type && node.id == nativeNote.id && node.name == nativeNote.name { return true }
        if node.type == "Label",
           let fn = node.fieldName?.trimmingCharacters(in: .whitespacesAndNewlines),
           let nfn = nativeNote.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fn.isEmpty, fn == nfn { return true }
        return false
    }

    private var currentNoteBinding: Binding<String> {
        if let nativeNote = extractedNativeNoteNode, let fn = extractedNativeNoteFieldName {
            return Binding(get: { fieldValues[fn]?.textValue ?? nativeNote.defaultValue ?? "" }, set: { fieldValues[fn] = .text($0) })
        }
        return $extraNote
    }

    private var currentTrimmedNote: String {
        currentNoteBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        Group {
            if let root = rootNode { cardContainer(for: root) } else { fallbackTextCard }
        }
        .onAppear { initializeFieldsIfNeeded() }
        .onChange(of: payload?.rev) { _, _ in didInitializeFields = false; initializeFieldsIfNeeded() }
    }

    private func initializeFieldsIfNeeded() {
        guard !didInitializeFields, let root = rootNode else { return }
        didInitializeFields = true
        var initial = root.collectInitialFieldValues()
        for (k, v) in serverSettled?.values ?? [:] {
            if let b = v.boolValue { initial[k] = .bool(b) }
            else if let s = v.stringValue { initial[k] = .text(s) }
        }
        if let settledOther = serverSettled?.other { otherValues = settledOther }
        fieldValues = initial
    }

    // MARK: - 卡片主容器

    private func cardContainer(for root: LunaWidgetNode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if isSettled && !isSettledExpanded {
                collapsedSettledRow
            } else {
                expandedCardContainer(for: root)
            }
        }
        .onAppear {
            if isHighlighted { startHighlightPulse() }
        }
        .onChange(of: isHighlighted) { _, active in
            if active {
                startHighlightPulse()
            } else {
                withAnimation(.easeOut(duration: 0.24)) {
                    highlightPulse = false
                }
            }
        }
    }

    private func startHighlightPulse() {
        highlightPulse = false
        withAnimation(.easeInOut(duration: 0.42).repeatForever(autoreverses: true)) {
            highlightPulse = true
        }
    }

    private var collapsedSettledRow: some View {
        let details = buildSettledSummaryLines()
        let inlineDetail = details.joined(separator: " · ")
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            LunaHaptics.light()
            withAnimation(.easeInOut(duration: 0.18)) { isSettledExpanded = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(LunaTypography.metaSemibold)
                    .foregroundStyle(isImplicitlySuperseded ? LunaColors.secondaryText : LunaColors.success)

                Text(isImplicitlySuperseded ? "已处理" : "已选：\(settledDisplayLabel)")
                    .font(LunaTypography.metaMedium)
                    .foregroundStyle(isImplicitlySuperseded ? LunaColors.secondaryText : LunaColors.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if isImplicitlySuperseded {
                    let cardTitle = rootNode?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Text(cardTitle.isEmpty ? "· 后续已继续对话" : "· \(cardTitle)")
                        .font(LunaTypography.meta)
                        .foregroundStyle(LunaColors.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if !inlineDetail.isEmpty {
                    Text("· \(inlineDetail)")
                        .font(LunaTypography.meta)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LunaColors.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LunaColors.surfacePrimary, in: shape)
            .overlay(
                shape.fill(isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.10 : 0.04) : .clear)
                    .allowsHitTesting(false)
            )
            .overlay(
                shape.strokeBorder(
                    isHighlighted
                        ? LunaColors.accent.opacity(highlightPulse ? 0.96 : 0.56)
                        : (isImplicitlySuperseded ? LunaColors.separator : LunaColors.success.opacity(0.28)),
                    lineWidth: isHighlighted ? 2.0 : 0.7
                )
            )
            .shadow(
                color: isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.34 : 0.14) : .clear,
                radius: isHighlighted ? (highlightPulse ? 12 : 6) : 0,
                y: 1
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isImplicitlySuperseded ? "旧操作已处理，点按展开只读记录" : "已选 \(settledDisplayLabel)，点按展开详情")
    }

    private func expandedCardContainer(for root: LunaWidgetNode) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 12 : 14, style: .continuous)
        return VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            if hasHeaderContent(root) { headerSection(for: root) }

            if root.type == "ListView" {
                renderListView(root)
            } else if let children = root.children, !children.isEmpty {
                let checkboxFields = Self.collectEditableCheckboxFields(in: root)
                if !isSettled && checkboxFields.count >= 2 {
                    checkboxBatchToggleRow(fields: checkboxFields)
                }
                renderChildrenList(children, spacing: compact ? 6 : 8, formSubmitAction: root.onSubmitAction)
            } else if !message.displayText.isEmpty {
                LunaMarkdownView(text: message.displayText, isUser: false, isStreaming: false).equatable()
            }

            if shouldShowUnifiedNoteSection { unifiedNoteInputSection }
            if root.confirm != nil || root.cancel != nil { rootActionFooter(confirm: root.confirm, cancel: root.cancel) }

            if let errorNotice, !errorNotice.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(LunaColors.danger)
                    Text(errorNotice).font(.caption2).foregroundStyle(LunaColors.danger).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                .background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if isSettled { settledSummaryBanner }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 9 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.surfacePrimary, in: shape)
        .overlay(
            shape.fill(isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.10 : 0.03) : .clear)
                .allowsHitTesting(false)
        )
        .overlay(
            shape.strokeBorder(
                isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.96 : 0.56) : (isSettled ? LunaColors.success.opacity(0.32) : LunaColors.rimTop),
                lineWidth: isHighlighted ? 2.2 : (isSettled ? 0.8 : 0.65)
            )
        )
        .shadow(
            color: isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.36 : 0.14) : .clear,
            radius: isHighlighted ? (highlightPulse ? 14 : 6) : 0,
            y: 1
        )
        .animation(.easeInOut(duration: 0.22), value: isHighlighted)
    }

    private func hasHeaderContent(_ root: LunaWidgetNode) -> Bool {
        ![root.title, root.caption, root.status?.text].allSatisfy { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } || isSettled
    }

    private func headerSection(for root: LunaWidgetNode) -> some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                if let title = root.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    Text(title)
                        .font(LunaTypography.sectionTitle)
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let statusText = root.status?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !statusText.isEmpty {
                    HStack(spacing: 4) {
                        if let icon = root.status?.icon { Image(systemName: Self.sfSymbol(for: icon)).font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.accent) }
                        Text(statusText).font(LunaTypography.metaSemibold).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                }
                if let caption = root.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
                    Text(caption)
                        .font(LunaTypography.meta)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 4)
            if isSettled {
                Button {
                    LunaHaptics.light()
                    withAnimation(.easeInOut(duration: 0.18)) { isSettledExpanded = false }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill").font(.caption2.weight(.semibold))
                        Text("收起").font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.up").font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(LunaColors.success)
                    .padding(.horizontal, 6.5).padding(.vertical, 2.5)
                    .background(LunaColors.success.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 递归节点渲染与按钮组规整

    private enum ChildRenderSegment { case single(LunaWidgetNode), buttonGroup([LunaWidgetNode]) }

    private func renderChildrenList(_ children: [LunaWidgetNode], spacing: CGFloat, formSubmitAction: LunaWidgetAction?) -> some View {
        var segments: [ChildRenderSegment] = [], buf: [LunaWidgetNode] = []
        func flush() { if !buf.isEmpty { segments.append(.buttonGroup(buf)); buf.removeAll() } }
        for child in children where !shouldSkipNodeInBody(child) {
            if child.type == "Button" { buf.append(child) } else { flush(); segments.append(.single(child)) }
        }
        flush()

        return VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                switch seg {
                case .single(let node): renderNode(node, formSubmitAction: formSubmitAction)
                case .buttonGroup(let buttons): renderButtonGroup(buttons, formSubmitAction: formSubmitAction)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct RecursiveNodeHost: View {
        let card: LunaWidgetCardView
        let node: LunaWidgetNode
        let formSubmitAction: LunaWidgetAction?
        var body: some View {
            card.renderNodeBody(node, formSubmitAction: formSubmitAction)
        }
    }

    private func renderNode(_ node: LunaWidgetNode, formSubmitAction: LunaWidgetAction?) -> RecursiveNodeHost {
        RecursiveNodeHost(card: self, node: node, formSubmitAction: formSubmitAction)
    }

    @ViewBuilder
    private func renderNodeBody(_ node: LunaWidgetNode, formSubmitAction: LunaWidgetAction?) -> some View {
        if shouldSkipNodeInBody(node) {
            EmptyView()
        } else {
            switch node.type {
            case "Col", "Box", "Transition":
                renderChildrenList(node.children ?? [], spacing: 8, formSubmitAction: formSubmitAction)
            case "Form":
                renderChildrenList(node.children ?? [], spacing: 10, formSubmitAction: node.onSubmitAction ?? formSubmitAction)
            case "Row":
                let visible = (node.children ?? []).filter { !shouldSkipNodeInBody($0) }
                if !visible.isEmpty && visible.allSatisfy({ $0.type == "Button" }) {
                    renderButtonGroup(visible, formSubmitAction: formSubmitAction)
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        ForEach(Array(visible.enumerated()), id: \.offset) { _, child in renderNode(child, formSubmitAction: formSubmitAction) }
                    }
                }
            case "ListView":
                renderListView(node)
            case "Title":
                Text(node.value ?? node.title ?? "").font(titleFont(for: node.size))
                    .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.primaryText)).fixedSize(horizontal: false, vertical: true)
            case "Text":
                Text(node.value ?? "").font(bodyFont(for: node.size, weight: node.weight))
                    .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.primaryText)).fixedSize(horizontal: false, vertical: true)
            case "Caption":
                Text(node.value ?? "").font(.caption)
                    .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.secondaryText)).fixedSize(horizontal: false, vertical: true)
            case "Label":
                Text(node.value ?? "").font(.caption.weight(.semibold))
                    .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.secondaryText)).fixedSize(horizontal: false, vertical: true)
            case "Markdown":
                LunaMarkdownView(text: node.value ?? "", isUser: false, isStreaming: false).equatable()
            case "Badge":
                renderBadge(node)
            case "Progress":
                renderProgress(node)
            case "Divider":
                Rectangle().fill(LunaColors.separator).frame(height: 0.5).padding(.vertical, 2)
            case "Spacer":
                Spacer(minLength: 4)
            case "Icon":
                Image(systemName: Self.sfSymbol(for: node.name ?? "dot")).font(.subheadline.weight(.medium))
                    .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.accent))
            case "Image":
                renderImage(node)
            case "Button":
                renderButton(node, formSubmitAction: formSubmitAction)
            case "Input":
                renderTextInput(node, multiline: false)
            case "Textarea":
                renderTextInput(node, multiline: true)
            case "RadioGroup":
                renderRadioGroup(node)
            case "Select":
                renderSelect(node)
            case "Checkbox":
                renderCheckbox(node)
            case "DatePicker":
                renderDateTimePicker(node, components: .date, formatter: LunaFormatters.ymd)
            case "TimePicker":
                renderDateTimePicker(node, components: .hourAndMinute, formatter: Self.timeFormatter)
            case "DayPicker":
                renderDayPicker(node)
            default:
                if let children = node.children, !children.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(children.enumerated()), id: \.offset) { _, child in renderNode(child, formSubmitAction: formSubmitAction) }
                    }
                } else if let text = node.firstReadableText, !text.isEmpty {
                    Text(text).font(.subheadline).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                } else {
                    EmptyView()
                }
            }
        }
    }

    // MARK: - 苹果原生选项视觉令牌与勾选指示器

    private func optionSurfaceFill(selected: Bool) -> Color {
        selected
            ? LunaColors.accentSoft
            : Color.lunaDynamicRGBA(light: (1, 1, 1, 0.95), dark: (1, 1, 1, 0.055))
    }

    private func optionBorderColor(selected: Bool) -> Color {
        selected
            ? LunaColors.accent.opacity(0.55)
            : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.09), dark: (1, 1, 1, 0.11))
    }

    private func optionShadowColor(selected: Bool) -> Color {
        selected
            ? LunaColors.accent.opacity(0.08)
            : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.03), dark: (0, 0, 0, 0.0))
    }

    private func checkboxIndicator(checked: Bool) -> some View {
        let boxShape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        return ZStack {
            boxShape
                .fill(
                    checked
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (1, 1, 1, 0.85), dark: (1, 1, 1, 0.04))
                )
            boxShape
                .strokeBorder(
                    checked
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.24), dark: (1, 1, 1, 0.28)),
                    lineWidth: checked ? 0 : 1.4
                )
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: 19, height: 19)
        .animation(.easeOut(duration: 0.15), value: checked)
    }

    private func radioIndicator(selected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(
                    selected
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (1, 1, 1, 0.85), dark: (1, 1, 1, 0.04))
                )
            Circle()
                .strokeBorder(
                    selected
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.24), dark: (1, 1, 1, 0.28)),
                    lineWidth: selected ? 0 : 1.4
                )
            if selected {
                Circle()
                    .fill(.white)
                    .frame(width: 7, height: 7)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: 19, height: 19)
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    private func listCheckIndicator(selected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(
                    selected
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (1, 1, 1, 0.85), dark: (1, 1, 1, 0.04))
                )
            Circle()
                .strokeBorder(
                    selected
                        ? LunaColors.accent
                        : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.24), dark: (1, 1, 1, 0.28)),
                    lineWidth: selected ? 0 : 1.4
                )
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: 19, height: 19)
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    // MARK: - ListView

    private func renderListView(_ node: LunaWidgetNode) -> some View {
        let items = node.children ?? [], selectableFn = node.name
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                let val = item.value ?? item.firstReadableText ?? String(idx + 1)
                let isSelected: Bool = selectableFn.map { fn in
                    (otherValues[fn] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (fieldValues[fn]?.textValue ?? "") == val
                } ?? false
                let rowShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                let isRowDisabled = (selectableFn == nil && item.onClickAction == nil) || (isSettled && item.onClickAction?.isOpenURL != true)
                Button {
                    guard !isSubmitting else { return }
                    if let fn = selectableFn {
                        guard !isSettled else { return }
                        LunaHaptics.selection(); fieldValues[fn] = .text(val); otherValues[fn] = ""
                    } else if let action = item.onClickAction {
                        handleActionTap(ref: item.nodeId ?? item.id, label: item.firstReadableText ?? val, action: action)
                    }
                } label: {
                    HStack(alignment: .center, spacing: 11) {
                        if selectableFn != nil {
                            listCheckIndicator(selected: isSelected)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            if let subs = item.children, !subs.isEmpty {
                                ForEach(Array(subs.enumerated()), id: \.offset) { _, sub in renderNode(sub, formSubmitAction: nil) }
                            } else {
                                Text(item.firstReadableText ?? val)
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if selectableFn == nil, let action = item.onClickAction {
                            Image(systemName: action.isOpenURL ? "arrow.up.right" : "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(minHeight: 42)
                    .background(optionSurfaceFill(selected: isSelected), in: rowShape)
                    .overlay(rowShape.strokeBorder(optionBorderColor(selected: isSelected), lineWidth: isSelected ? 1.15 : 0.75))
                    .shadow(color: optionShadowColor(selected: isSelected), radius: isSelected ? 3 : 1.5, y: 1)
                    .contentShape(rowShape)
                    .opacity(isRowDisabled && !isSelected ? 0.56 : 1)
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.985))
                .animation(.easeOut(duration: 0.16), value: isSelected)
                .disabled(isRowDisabled)
            }
            if node.allowOther == true, let fn = selectableFn { otherOptionInput(for: fn, disabled: isSettled || node.disabled == true) }
        }
    }

    // MARK: - 统一 Button 组与样式

    private enum WidgetButtonVisualRole { case primary, secondary, cancel, danger }
    private static let cancelKeywords = ["取消", "暂不", "跳过", "不了", "稍后", "算了", "忽略", "放弃", "关闭", "不用了", "不需要", "先不", "cancel", "skip", "dismiss"]

    private func cleanedButtonTitle(_ node: LunaWidgetNode) -> String {
        let raw = node.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "确认" : raw
    }

    private func isCancelLikeButton(_ node: LunaWidgetNode, action: LunaWidgetAction?) -> Bool {
        let style = (node.style ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if style == "quiet" || style == "cancel" || action?.type.lowercased() == "cancel" { return true }
        let title = cleanedButtonTitle(node).lowercased()
        return Self.cancelKeywords.contains(where: title.contains)
    }

    private func isRecommendedButton(_ node: LunaWidgetNode) -> Bool {
        let t = cleanedButtonTitle(node).lowercased()
        return t.contains("推荐") || t.contains("recommended")
    }

    private func resolveButtonRoles(for buttons: [LunaWidgetNode], formSubmitAction: LunaWidgetAction?) -> [WidgetButtonVisualRole] {
        var roles: [WidgetButtonVisualRole] = buttons.map { node in
            let act = node.resolvedButtonAction(formSubmitAction: formSubmitAction)
            let style = (node.style ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if style == "danger" { return .danger }
            if style == "primary" || node.submit == true { return .primary }
            return isCancelLikeButton(node, action: act) ? .cancel : .secondary
        }
        if !roles.contains(.primary) {
            if let idx = buttons.indices.first(where: { roles[$0] == .secondary && isRecommendedButton(buttons[$0]) }) ?? roles.firstIndex(of: .secondary) {
                roles[idx] = .primary
            }
        }
        return roles
    }

    private func renderButtonGroup(_ buttons: [LunaWidgetNode], formSubmitAction: LunaWidgetAction?) -> some View {
        let roles = resolveButtonRoles(for: buttons, formSubmitAction: formSubmitAction)
        let maxLen = buttons.map { cleanedButtonTitle($0).count }.max() ?? 0
        let useFlowCapsules = buttons.count >= 2 && maxLen <= 14
        let useTwoColGrid = !useFlowCapsules && buttons.count >= 2 && buttons.count <= 6 && maxLen <= 22

        return Group {
            if useFlowCapsules {
                LunaCompactFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { idx, child in
                        renderButton(child, formSubmitAction: formSubmitAction, visualRole: roles[idx], fullWidth: false, isCapsule: true)
                    }
                }
            } else if useTwoColGrid {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { idx, child in
                        renderButton(child, formSubmitAction: formSubmitAction, visualRole: roles[idx], fullWidth: true, isCapsule: false)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { idx, child in
                        renderButton(child, formSubmitAction: formSubmitAction, visualRole: roles[idx], fullWidth: true, isCapsule: false)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func renderButton(_ node: LunaWidgetNode, formSubmitAction: LunaWidgetAction?, visualRole: WidgetButtonVisualRole? = nil, fullWidth: Bool = true, isCapsule: Bool = false) -> some View {
        let action = node.resolvedButtonAction(formSubmitAction: formSubmitAction)
        let role: WidgetButtonVisualRole = visualRole ?? {
            let s = (node.style ?? "").lowercased()
            if s == "danger" { return .danger }
            if s == "primary" || node.submit == true || isRecommendedButton(node) { return .primary }
            return isCancelLikeButton(node, action: action) ? .cancel : .secondary
        }()
        return styledActionButton(
            ref: node.nodeId ?? node.id, label: cleanedButtonTitle(node), action: action, role: role,
            startIcon: node.iconStart, endIcon: node.iconEnd, isNodeDisabled: node.disabled == true,
            fullWidth: fullWidth, isCapsule: isCapsule
        )
    }

    private func styledActionButton(
        ref: String, label: String, action: LunaWidgetAction?, role: WidgetButtonVisualRole,
        startIcon: String? = nil, endIcon: String? = nil, isNodeDisabled: Bool = false,
        fullWidth: Bool = true, isCapsule: Bool = false, compactHeight: CGFloat? = nil
    ) -> some View {
        let isOpenURL = action?.isOpenURL == true
        let isThisSubmitting = isSubmitting && submittingRef == ref
        let isPicked = isSettled && (serverSettled?.ref == ref || localReceipt?.label == label)
        let isDisabled = LunaWidgetSettledPolicyCore.shouldDisableButton(
            isNodeDisabled: isNodeDisabled,
            isSubmitting: isSubmitting,
            isSettled: isSettled,
            isOpenURL: isOpenURL,
            hasExplicitAction: action != nil,
            hasNonEmptyLabel: !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )

        let fg: Color = isPicked
            ? LunaColors.success
            : (role == .primary || role == .danger ? .white : (role == .secondary ? LunaColors.primaryText : LunaColors.secondaryText))
        let bg: Color = isPicked
            ? LunaColors.success.opacity(0.13)
            : (role == .primary
                ? LunaColors.accent
                : (role == .danger
                    ? LunaColors.danger
                    : (role == .secondary
                        ? Color.lunaDynamicRGBA(light: (1, 1, 1, 0.96), dark: (1, 1, 1, 0.08))
                        : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.035), dark: (1, 1, 1, 0.035)))))
        let border: Color = isPicked
            ? LunaColors.success.opacity(0.48)
            : (role == .primary || role == .danger
                ? Color.white.opacity(0.14)
                : (role == .secondary
                    ? Color.lunaDynamicRGBA(light: (0, 0, 0, 0.10), dark: (1, 1, 1, 0.13))
                    : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.08), dark: (1, 1, 1, 0.09))))
        let borderW: CGFloat = isPicked ? 1.05 : (role == .secondary ? 0.8 : (role == .cancel ? 0.65 : 0.5))
        let radius: CGFloat = isCapsule ? 999 : 11
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let targetMinHeight: CGFloat = compactHeight ?? (compact ? 35 : 38)
        let labelFont: Font = (compact ? Font.footnote : Font.subheadline).weight(
            role == .primary || role == .danger ? .semibold : (role == .cancel ? .regular : .medium)
        )

        return Button {
            if let action { handleActionTap(ref: ref, label: label, action: action) }
        } label: {
            HStack(spacing: 5) {
                if isThisSubmitting { ProgressView().controlSize(.mini).tint(fg) }
                else if isPicked { Image(systemName: "checkmark.circle.fill").font(.caption.weight(.semibold)) }
                else if let startIcon { Image(systemName: Self.sfSymbol(for: startIcon)).font(.caption.weight(.semibold)) }
                Text(label)
                    .font(labelFont)
                    .lineLimit(isCapsule ? 1 : 2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.88)
                    .fixedSize(horizontal: isCapsule, vertical: false)
                if isOpenURL { Image(systemName: "arrow.up.right").font(.caption2.weight(.semibold)).opacity(0.85) }
                else if let endIcon { Image(systemName: Self.sfSymbol(for: endIcon)).font(.caption.weight(.semibold)) }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, isCapsule ? 15 : 14)
            .padding(.vertical, compact ? 7.5 : 8.5)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: targetMinHeight)
            .fixedSize(horizontal: isCapsule, vertical: false)
            .background(bg, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: borderW))
            .shadow(
                color: role == .primary
                    ? LunaColors.accent.opacity(0.18)
                    : (role == .secondary ? Color.lunaDynamicRGBA(light: (0, 0, 0, 0.04), dark: (0, 0, 0, 0.0)) : .clear),
                radius: role == .primary ? 4 : 2,
                y: 1
            )
            .contentShape(shape)
            .opacity(isDisabled && !isPicked && !isOpenURL ? 0.44 : 1)
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
        .disabled(isDisabled)
    }

    // MARK: - 表单输入控件

    private func renderTextInput(_ node: LunaWidgetNode, multiline: Bool) -> some View {
        let fn = node.name ?? node.id, disabled = isSettled || (node.disabled == true)
        let binding = Binding(get: { fieldValues[fn]?.textValue ?? node.defaultValue ?? "" }, set: { fieldValues[fn] = .text($0) })
        let placeholder = node.placeholder ?? (multiline ? "请输入内容（可选）…" : "请输入…")
        return VStack(alignment: .leading, spacing: 5) {
            if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            Group {
                if multiline { TextField(placeholder, text: binding, axis: .vertical).lineLimit(max(2, min(node.rows ?? 3, 6))...6) }
                else { TextField(placeholder, text: binding) }
            }
            .font(.subheadline).foregroundStyle(LunaColors.primaryText).padding(.horizontal, 12).padding(.vertical, 9)
            .frame(minHeight: 38)
            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.lunaDynamicRGBA(light: (0, 0, 0, 0.14), dark: (1, 1, 1, 0.16)), lineWidth: 0.8)
            )
            .disabled(disabled).opacity(disabled ? 0.72 : 1)
        }
    }

    private func renderRadioGroup(_ node: LunaWidgetNode) -> some View {
        let fn = node.name ?? node.id, options = node.options ?? [], disabled = isSettled || (node.disabled == true)
        let selectedVal = fieldValues[fn]?.textValue ?? ""
        let hasOther = !(otherValues[fn] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            if node.direction == "row" {
                renderOptionButtonGroup(options: options, selectedValue: selectedVal, hasOtherText: hasOther, disabled: disabled) {
                    LunaHaptics.selection(); fieldValues[fn] = .text($0.value); otherValues[fn] = ""
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(options) { opt in
                        let isSelected = !hasOther && selectedVal == opt.value
                        let isOptionDisabled = disabled || opt.disabled == true
                        let rowShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                        Button { LunaHaptics.selection(); fieldValues[fn] = .text(opt.value); otherValues[fn] = "" } label: {
                            HStack(alignment: .center, spacing: 11) {
                                radioIndicator(selected: isSelected)
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(opt.label)
                                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(LunaColors.primaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let desc = opt.description, !desc.isEmpty {
                                        Text(desc)
                                            .font(.caption)
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(minHeight: 42)
                            .background(optionSurfaceFill(selected: isSelected), in: rowShape)
                            .overlay(rowShape.strokeBorder(optionBorderColor(selected: isSelected), lineWidth: isSelected ? 1.15 : 0.75))
                            .shadow(color: optionShadowColor(selected: isSelected), radius: isSelected ? 3 : 1.5, y: 1)
                            .contentShape(rowShape)
                            .opacity(isOptionDisabled && !isSelected ? 0.56 : 1)
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.985))
                        .animation(.easeOut(duration: 0.16), value: isSelected)
                        .disabled(isOptionDisabled)
                    }
                }
            }
            if node.allowOther == true { otherOptionInput(for: fn, disabled: disabled) }
        }
    }

    private func renderSelect(_ node: LunaWidgetNode) -> some View {
        let fn = node.name ?? node.id, options = node.options ?? [], disabled = isSettled || (node.disabled == true)
        let selectedVal = fieldValues[fn]?.textValue ?? ""
        let hasOther = !(otherValues[fn] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let selectedLabel = options.first { $0.value == selectedVal }?.label

        return VStack(alignment: .leading, spacing: 6) {
            if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            if options.count <= 4 && !options.isEmpty {
                renderOptionButtonGroup(options: options, selectedValue: selectedVal, hasOtherText: hasOther, disabled: disabled) {
                    LunaHaptics.selection(); fieldValues[fn] = .text($0.value); otherValues[fn] = ""
                }
            } else {
                Menu {
                    ForEach(options) { opt in
                        Button { LunaHaptics.selection(); fieldValues[fn] = .text(opt.value); otherValues[fn] = "" } label: {
                            if !hasOther && selectedVal == opt.value { Label(opt.label, systemImage: "checkmark") } else { Text(opt.label) }
                        }.disabled(opt.disabled == true)
                    }
                } label: {
                    HStack {
                        Text(hasOther ? "已填写自定义内容" : (selectedLabel ?? node.placeholder ?? "请选择…")).font(.subheadline)
                            .foregroundStyle((selectedLabel != nil || hasOther) ? LunaColors.primaryText : LunaColors.tertiaryText)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                }.disabled(disabled)
            }
            if node.allowOther == true { otherOptionInput(for: fn, disabled: disabled) }
        }
    }

    /// 递归收集卡片内所有可编辑的 Checkbox 字段，供 ≥2 项时自动提供「全选 / 取消全选」快捷栏
    private static func collectEditableCheckboxFields(in node: LunaWidgetNode) -> [(fieldName: String, defaultChecked: Bool)] {
        var result: [(String, Bool)] = []
        var seen = Set<String>()
        func walk(_ cur: LunaWidgetNode) {
            if cur.type == "Checkbox", cur.disabled != true {
                let fn = cur.name ?? cur.id
                if seen.insert(fn).inserted {
                    result.append((fn, cur.defaultChecked == true))
                }
            }
            for child in cur.children ?? [] {
                walk(child)
            }
        }
        walk(node)
        return result
    }

    private func checkboxBatchToggleRow(fields: [(fieldName: String, defaultChecked: Bool)]) -> some View {
        let checkedCount = fields.filter { fieldValues[$0.fieldName]?.boolValue ?? $0.defaultChecked }.count
        let allChecked = checkedCount == fields.count
        return HStack(spacing: 8) {
            Text("已选 \(checkedCount) / \(fields.count) 项")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(LunaColors.secondaryText)
            Spacer(minLength: 4)
            Button {
                LunaHaptics.selection()
                let nextValue = !allChecked
                for f in fields {
                    fieldValues[f.fieldName] = .bool(nextValue)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: allChecked ? "checkmark.square.fill" : "checklist")
                        .font(.caption2.weight(.semibold))
                    Text(allChecked ? "取消全选" : "全选")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(allChecked ? LunaColors.secondaryText : LunaColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    allChecked
                        ? Color.lunaDynamicRGBA(light: (0, 0, 0, 0.05), dark: (1, 1, 1, 0.07))
                        : LunaColors.accentSoft,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        allChecked ? LunaColors.separator : LunaColors.accent.opacity(0.32),
                        lineWidth: 0.7
                    )
                )
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            .accessibilityIdentifier("widget.checkboxSelectAll")
        }
        .padding(.bottom, 2)
    }

    private func renderCheckbox(_ node: LunaWidgetNode) -> some View {
        let fn = node.name ?? node.id, disabled = isSettled || (node.disabled == true)
        let checked = fieldValues[fn]?.boolValue ?? (node.defaultChecked == true)
        let rowShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button {
            guard !disabled else { return }
            LunaHaptics.selection()
            fieldValues[fn] = .bool(!checked)
        } label: {
            HStack(alignment: .center, spacing: 11) {
                checkboxIndicator(checked: checked)
                Text(node.label ?? fn)
                    .font(.subheadline.weight(checked ? .medium : .regular))
                    .foregroundStyle(LunaColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .background(optionSurfaceFill(selected: checked), in: rowShape)
            .overlay(rowShape.strokeBorder(optionBorderColor(selected: checked), lineWidth: checked ? 1.15 : 0.75))
            .shadow(color: optionShadowColor(selected: checked), radius: checked ? 3 : 1.5, y: 1)
            .contentShape(rowShape)
            .opacity(disabled && !checked ? 0.56 : 1)
        }
        .buttonStyle(LunaTactileButtonStyle(scale: 0.985))
        .animation(.easeOut(duration: 0.16), value: checked)
        .disabled(disabled)
    }

    private func renderDateTimePicker(_ node: LunaWidgetNode, components: DatePickerComponents, formatter: DateFormatter) -> some View {
        let fn = node.name ?? node.id, disabled = isSettled || (node.disabled == true)
        let binding = Binding<Date>(
            get: { formatter.date(from: fieldValues[fn]?.textValue ?? node.defaultValue ?? "") ?? Date() },
            set: { fieldValues[fn] = .text(formatter.string(from: $0)) }
        )
        return HStack {
            if let label = node.label, !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            Spacer()
            DatePicker("", selection: binding, displayedComponents: components).labelsHidden().disabled(disabled)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
    }

    private func renderDayPicker(_ node: LunaWidgetNode) -> some View {
        let fn = node.name ?? node.id, disabled = isSettled || (node.disabled == true)
        let selectedSet = Set((fieldValues[fn]?.textValue ?? node.defaultValue ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let days = [("mon", "一"), ("tue", "二"), ("wed", "三"), ("thu", "四"), ("fri", "五"), ("sat", "六"), ("sun", "日")]
        return VStack(alignment: .leading, spacing: 6) {
            if let label = node.label, !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            HStack(spacing: 6) {
                ForEach(days, id: \.0) { code, lbl in
                    let isOn = selectedSet.contains(code)
                    Button {
                        guard !disabled else { return }
                        LunaHaptics.selection()
                        var next = selectedSet
                        if isOn { next.remove(code) } else { next.insert(code) }
                        fieldValues[fn] = .text(days.map(\.0).filter(next.contains).joined(separator: ","))
                    } label: {
                        Text(lbl).font(.caption.weight(.semibold)).foregroundStyle(isOn ? .white : LunaColors.primaryText)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(isOn ? LunaColors.accent : LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isOn ? .clear : LunaColors.separator, lineWidth: 0.5))
                    }.buttonStyle(.plain).disabled(disabled)
                }
            }
        }
    }

    // MARK: - 展示辅助组件

    private func renderBadge(_ node: LunaWidgetNode) -> some View {
        let tint: Color = {
            switch (node.color ?? "secondary").lowercased() {
            case "success": return LunaColors.success; case "danger": return LunaColors.danger
            case "warning": return LunaColors.warning; case "info", "discovery": return LunaColors.accent
            default: return LunaColors.secondaryText
            }
        }()
        return Text(node.label ?? node.value ?? "").font(.caption2.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 8).padding(.vertical, 3.5).background(tint.opacity(0.12), in: Capsule())
    }

    private func renderProgress(_ node: LunaWidgetNode) -> some View {
        let frac = min(max(node.numericValue ?? 0, 0), 1)
        return VStack(alignment: .leading, spacing: 4) {
            if let label = node.label, !label.isEmpty {
                HStack {
                    Text(label).font(.caption).foregroundStyle(LunaColors.secondaryText)
                    Spacer()
                    Text("\(Int((frac * 100).rounded()))%").font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(LunaColors.primaryText)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(LunaColors.separator)
                    Capsule().fill(LunaColors.accent).frame(width: max(geo.size.width * frac, frac > 0 ? 6 : 0))
                }
            }.frame(height: 6)
        }
    }

    @ViewBuilder
    private func renderImage(_ node: LunaWidgetNode) -> some View {
        if let src = node.src, let url = URL(string: src) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit().frame(maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                case .failure: if let alt = node.alt, !alt.isEmpty { Text(alt).font(.caption).foregroundStyle(LunaColors.secondaryText) }
                default: ProgressView().frame(height: 60)
                }
            }
        }
    }

    private func renderOptionButtonGroup(options: [LunaWidgetOption], selectedValue: String, hasOtherText: Bool, disabled: Bool, onSelect: @escaping (LunaWidgetOption) -> Void) -> some View {
        let maxLen = options.map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).count }.max() ?? 0
        let useFlow = options.count >= 2 && maxLen <= 12
        let useTwoCol = !useFlow && options.count >= 2 && options.count <= 6 && maxLen <= 18
        let radius: CGFloat = useFlow ? 999 : 11
        let chipShape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let chips = ForEach(options) { opt in
            let isSelected = !hasOtherText && selectedValue == opt.value
            let isOptDisabled = disabled || opt.disabled == true
            Button { onSelect(opt) } label: {
                HStack(spacing: 5) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                    Text(opt.label)
                        .font(.footnote.weight(isSelected ? .semibold : .medium))
                        .lineLimit(useFlow ? 1 : 2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.86)
                }
                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.primaryText)
                .padding(.horizontal, useFlow ? 13 : 12)
                .padding(.vertical, 8)
                .frame(maxWidth: useFlow ? nil : .infinity, minHeight: 36)
                .background(optionSurfaceFill(selected: isSelected), in: chipShape)
                .overlay(chipShape.strokeBorder(optionBorderColor(selected: isSelected), lineWidth: isSelected ? 1.15 : 0.75))
                .shadow(color: optionShadowColor(selected: isSelected), radius: isSelected ? 3 : 1.5, y: 1)
                .contentShape(chipShape)
                .opacity(isOptDisabled && !isSelected ? 0.52 : 1)
            }
            .buttonStyle(LunaTactileButtonStyle(scale: 0.97))
            .animation(.easeOut(duration: 0.16), value: isSelected)
            .disabled(isOptDisabled)
        }
        return Group {
            if useFlow {
                LunaCompactFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) { chips }
            } else if useTwoCol {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) { chips }
            } else {
                VStack(spacing: 7) { chips }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func otherOptionInput(for fieldName: String, disabled: Bool) -> some View {
        let binding = Binding(
            get: { otherValues[fieldName] ?? "" },
            set: { newVal in otherValues[fieldName] = newVal; if !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fieldValues[fieldName] = .text("") } }
        )
        return TextField("其他（自定义输入，可选）…", text: binding).font(.caption).foregroundStyle(LunaColors.primaryText)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
            .disabled(disabled).opacity(disabled ? 0.72 : 1)
    }

    private var unifiedNoteInputSection: some View {
        let rawPlaceholder = extractedNativeNoteNode?.placeholder?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLabel = extractedNativeNoteNode?.label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholderText: String = {
            if let p = rawPlaceholder, !p.isEmpty { return p }
            if let l = rawLabel, !l.isEmpty { return "\(l)…" }
            return "补充备注（可选），点选项一并提交…"
        }()
        let isNoteDisabled = isSubmitting || isSettled || (extractedNativeNoteNode?.disabled == true)
        let hasText = !currentTrimmedNote.isEmpty
        let companionBtn = companionNoteForm?.submitButton
        let isCompanionBtnServerActionable = companionNoteForm?.isButtonServerActionable == true
        let companionAction = isCompanionBtnServerActionable ? companionNoteForm?.submitAction : nil
        let companionCompactTitle: String? = companionBtn.map { btn in
            let t = cleanedButtonTitle(btn)
            return t.count <= 5 ? t : "提交"
        }

        return HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "note.text")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isNoteFocused || hasText ? LunaColors.accent : LunaColors.tertiaryText)

                TextField(placeholderText, text: currentNoteBinding)
                    .font(.footnote)
                    .foregroundStyle(LunaColors.primaryText)
                    .focused($isNoteFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        if let btn = companionBtn, let act = companionAction {
                            handleActionTap(ref: btn.nodeId ?? btn.id, label: cleanedButtonTitle(btn), action: act)
                        } else if !currentTrimmedNote.isEmpty {
                            handleActionTap(ref: "note-submit", label: companionBtn.map(cleanedButtonTitle) ?? "补充备注", action: LunaWidgetAction(type: "submit_note"))
                        }
                    }

                if !currentNoteBinding.wrappedValue.isEmpty && !isNoteDisabled {
                    Button {
                        LunaHaptics.light()
                        currentNoteBinding.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空备注")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isNoteFocused
                            ? LunaColors.accent.opacity(0.65)
                            : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.13), dark: (1, 1, 1, 0.15)),
                        lineWidth: isNoteFocused ? 1.15 : 0.75
                    )
            )
            .disabled(isNoteDisabled)
            .opacity(isNoteDisabled ? 0.72 : 1)

            if let btn = companionBtn, let act = companionAction, let title = companionCompactTitle {
                styledActionButton(
                    ref: btn.nodeId ?? btn.id,
                    label: title,
                    action: act,
                    role: hasText ? .primary : .secondary,
                    isNodeDisabled: btn.disabled == true,
                    fullWidth: false,
                    isCapsule: false,
                    compactHeight: 36
                )
            } else if let btn = companionBtn, let title = companionCompactTitle, hasText {
                styledActionButton(
                    ref: "note-submit",
                    label: title,
                    action: LunaWidgetAction(type: "submit_note"),
                    role: .primary,
                    isNodeDisabled: btn.disabled == true,
                    fullWidth: false,
                    isCapsule: false,
                    compactHeight: 36
                )
            } else if hasText {
                styledActionButton(
                    ref: "note-submit",
                    label: "发送",
                    action: LunaWidgetAction(type: "submit_note"),
                    role: .primary,
                    startIcon: "send",
                    fullWidth: false,
                    isCapsule: false,
                    compactHeight: 36
                )
            }
        }
        .padding(.top, 2)
    }

    private func rootActionFooter(confirm: LunaWidgetButtonSpec?, cancel: LunaWidgetButtonSpec?) -> some View {
        let twoCol: Bool = {
            guard let confirm, let cancel else { return false }
            return confirm.label.trimmingCharacters(in: .whitespacesAndNewlines).count <= 10
                && cancel.label.trimmingCharacters(in: .whitespacesAndNewlines).count <= 10
        }()
        return Group {
            if twoCol, let cancel, let confirm {
                HStack(spacing: 7) {
                    styledActionButton(ref: "cancel", label: cancel.label, action: cancel.action, role: .cancel)
                    styledActionButton(ref: "confirm", label: confirm.label, action: confirm.action, role: .primary)
                }
            } else {
                VStack(spacing: 6) {
                    if let confirm { styledActionButton(ref: "confirm", label: confirm.label, action: confirm.action, role: .primary) }
                    if let cancel { styledActionButton(ref: "cancel", label: cancel.label, action: cancel.action, role: .cancel) }
                }
            }
        }
    }

    private var settledSummaryBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isImplicitlySuperseded {
                Label("已在后续对话中处理，旧操作按钮已锁定", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
            } else {
                Label("已选：\(settledDisplayLabel)", systemImage: "checkmark.seal.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                ForEach(buildSettledSummaryLines(), id: \.self) { line in
                    Text(line).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private static let noteKeys: Set<String> = ["note", "notes", "remark", "remarks", "comment", "comments", "memo", "extra_note", "extranote"]

    private func buildSettledSummaryLines() -> [String] {
        var lines: [String] = [], capturedNotes = Set<String>()
        let labels = fieldLabelsMap
        func appendPair(_ k: String, _ s: String) {
            if Self.noteKeys.contains(k.lowercased()) || k == extractedNativeNoteFieldName {
                if capturedNotes.insert(s).inserted { lines.append("备注：\(s)") }
            } else { lines.append("\(labels[k] ?? k)：\(s)") }
        }
        for (k, v) in (serverSettled?.values ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != "否" { appendPair(k, s) }
        }
        for (k, v) in (serverSettled?.other ?? [:]).sorted(by: { $0.key < $1.key }) {
            let s = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { appendPair(k, s) }
        }
        if let localNote = localReceipt?.note?.trimmingCharacters(in: .whitespacesAndNewlines), !localNote.isEmpty, capturedNotes.insert(localNote).inserted {
            lines.append("备注：\(localNote)")
        }
        return lines
    }

    private var fallbackTextCard: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            if !message.displayText.isEmpty { LunaMarkdownView(text: message.displayText, isUser: false, isStreaming: false).equatable() }
            else { Text("交互卡片暂不支持预览").font(.subheadline).foregroundStyle(LunaColors.secondaryText) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.surfacePrimary, in: shape)
        .overlay(shape.strokeBorder(LunaColors.rimTop, lineWidth: 0.6))
    }

    private func fieldHeader(label: String, required: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
            if required { Text("*").font(.caption.weight(.bold)).foregroundStyle(LunaColors.danger) }
        }
    }

    // MARK: - 动作提交处理

    private func handleActionTap(ref: String, label: String, action: LunaWidgetAction) {
        if action.isOpenURL {
            if let url = action.openURLValue { LunaHaptics.light(); openURL(url) }
            return
        }
        guard !isSettled, !isSubmitting else { return }
        isNoteFocused = false
        errorNotice = nil; LunaHaptics.selection()

        let trimmedNote = currentTrimmedNote
        if ref == "note-submit" {
            guard !trimmedNote.isEmpty else {
                errorNotice = "请先填写备注内容后再发送。"
                return
            }
            isSubmitting = true; submittingRef = ref
            Task {
                let result = await LunaMausBotStore.shared.submitWidgetAction(
                    to: bot, threadId: threadId, messageId: message.id, ref: ref, label: label,
                    rev: payload?.rev, values: [:], other: [:],
                    extraNote: trimmedNote, recordedNote: trimmedNote
                )
                isSubmitting = false; submittingRef = nil
                if result.ok { LunaHaptics.success(); errorNotice = nil }
                else { errorNotice = result.errorMessage ?? "发送失败，请重试。" }
            }
            return
        }

        let allowed = rootNode?.fieldNamesInScope(for: ref) ?? []
        var scopedValues: [String: LunaWidgetFieldValue] = [:], scopedOther: [String: String] = [:]
        for name in allowed {
            let otherText = (otherValues[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !otherText.isEmpty { scopedValues[name] = .text(""); scopedOther[name] = otherText }
            else if let val = fieldValues[name] { scopedValues[name] = val }
        }

        var extraNoteToSend: String? = nil
        if let nativeNoteFn = extractedNativeNoteFieldName, allowed.contains(nativeNoteFn), ref != "cancel" {
            scopedValues[nativeNoteFn] = .text(trimmedNote)
        } else if !trimmedNote.isEmpty {
            extraNoteToSend = trimmedNote
        }

        isSubmitting = true; submittingRef = ref
        Task {
            let result = await LunaMausBotStore.shared.submitWidgetAction(
                to: bot, threadId: threadId, messageId: message.id, ref: ref, label: label,
                rev: payload?.rev, values: scopedValues, other: scopedOther,
                extraNote: extraNoteToSend, recordedNote: trimmedNote.isEmpty ? nil : trimmedNote,
                forceTextReply: action.isClientFallbackTextReply
            )
            isSubmitting = false; submittingRef = nil
            if result.ok { LunaHaptics.success(); errorNotice = nil }
            else { errorNotice = result.errorMessage ?? "提交失败，请重试。" }
        }
    }

    // MARK: - 样式与格式工具

    private func titleFont(for size: String?) -> Font {
        switch (size ?? "md").lowercased() {
        case "lg", "xl": return .headline.weight(.semibold)
        case "sm", "xs": return .footnote.weight(.semibold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func bodyFont(for size: String?, weight: String?) -> Font {
        let w: Font.Weight = {
            switch (weight ?? "").lowercased() {
            case "bold": return .bold; case "semibold": return .semibold; case "medium": return .medium; default: return .regular
            }
        }()
        switch (size ?? "md").lowercased() {
        case "xs": return .caption2.weight(w); case "sm": return .caption.weight(w); case "lg": return .body.weight(w); default: return .subheadline.weight(w)
        }
    }

    private func inkColor(for color: String?, defaultColor: Color) -> Color {
        switch (color ?? "").lowercased() {
        case "secondary", "muted", "subtle": return LunaColors.secondaryText
        case "tertiary": return LunaColors.tertiaryText; case "success": return LunaColors.success
        case "danger": return LunaColors.danger; case "warning": return LunaColors.warning
        case "accent", "info", "emphasis": return LunaColors.accent; default: return defaultColor
        }
    }

    private static let symbolMap: [String: String] = [
        "check": "checkmark.circle.fill", "check-circle": "checkmark.circle.fill", "check-circle-filled": "checkmark.circle.fill",
        "warning": "exclamationmark.triangle.fill", "info": "info.circle.fill", "external-link": "arrow.up.right", "link": "arrow.up.right",
        "calendar": "calendar", "clock": "clock", "bell": "bell.fill", "sparkle": "sparkles", "sparkle-double": "sparkles",
        "search": "magnifyingglass", "plus": "plus", "close": "xmark", "arrow-right": "arrow.right", "chevron-right": "arrow.right",
        "chevron-left": "chevron.left", "file": "doc.text", "document": "doc.text", "folder": "folder", "mail": "envelope",
        "phone": "iphone", "mobile": "iphone", "globe": "globe", "lock": "lock.fill", "keys": "lock.fill",
        "chart": "chart.bar.fill", "analytics": "chart.bar.fill", "bolt": "bolt.fill", "star": "star.fill", "star-filled": "star.fill",
        "user": "person.circle", "profile": "person.circle", "settings-slider": "slider.horizontal.3", "reload": "arrow.clockwise",
        "play": "play.fill", "download": "arrow.down.circle", "upload": "arrow.up.circle", "send": "paperplane.fill"
    ]
    private static func sfSymbol(for name: String) -> String { symbolMap[name.lowercased()] ?? "circle.fill" }

    private static var timeFormatter: DateFormatter { LunaFormatters.hmPOSIX }
}
