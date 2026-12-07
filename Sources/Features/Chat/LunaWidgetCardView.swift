import SwiftUI

// MARK: - OpenMausBot 交互卡片（Widget）原生渲染与一键提交

public struct LunaWidgetCardView: View {
    public let message: LunaMausMessage
    public let bot: LunaMausBot
    public let threadId: String
    public var compact: Bool = false
    public var isHighlighted: Bool = false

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

    public init(message: LunaMausMessage, bot: LunaMausBot, threadId: String, compact: Bool = false, isHighlighted: Bool = false) {
        self.message = message; self.bot = bot; self.threadId = threadId; self.compact = compact; self.isHighlighted = isHighlighted
    }

    private var payload: LunaWidgetPayload? { message.widget }
    private var rootNode: LunaWidgetNode? { payload?.root }
    private var serverSettled: LunaWidgetSettled? { payload?.settled }
    private var localReceipt: LunaWidgetLocalReceipt? { localReceiptStore.receipt(for: message.id) }
    private var isSettled: Bool { serverSettled != nil || localReceipt != nil }
    private var fieldLabelsMap: [String: String] { rootNode?.collectFieldLabels() ?? [:] }
    private var extractedNativeNoteNode: LunaWidgetNode? { rootNode?.primaryNativeNoteInputNode }
    private var companionNoteForm: LunaWidgetNode.CompanionNoteForm? { rootNode?.companionNoteForm }
    private var keepsNativeNoteInMultiFieldForm: Bool { rootNode?.isPrimaryNoteInsideMultiFieldForm == true }

    private var settledDisplayLabel: String {
        for cand in [serverSettled?.label, localReceipt?.label] {
            if let t = cand?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return "已提交"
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LunaColors.success)

                Text("已选：\(settledDisplayLabel)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if !inlineDetail.isEmpty {
                    Text("· \(inlineDetail)")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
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
                    isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.96 : 0.56) : LunaColors.success.opacity(0.28),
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
        .accessibilityLabel("已选 \(settledDisplayLabel)，点按展开详情")
    }

    private func expandedCardContainer(for root: LunaWidgetNode) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 11 : 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 5) {
            if hasHeaderContent(root) { headerSection(for: root) }

            if root.type == "ListView" {
                renderListView(root)
            } else if let children = root.children, !children.isEmpty {
                renderChildrenList(children, spacing: 5, formSubmitAction: root.onSubmitAction)
            } else if !message.displayText.isEmpty {
                LunaMarkdownView(text: message.displayText, isUser: false, isStreaming: false).equatable()
            }

            if shouldShowUnifiedNoteSection { unifiedNoteInputSection }
            if root.confirm != nil || root.cancel != nil { rootActionFooter(confirm: root.confirm, cancel: root.cancel) }

            if let errorNotice, !errorNotice.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(LunaColors.danger)
                    Text(errorNotice).font(.caption2).foregroundStyle(LunaColors.danger).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 7).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                .background(LunaColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if isSettled { settledSummaryBanner }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.surfacePrimary, in: shape)
        .overlay(
            shape.fill(isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.10 : 0.03) : .clear)
                .allowsHitTesting(false)
        )
        .overlay(
            shape.strokeBorder(
                isHighlighted ? LunaColors.accent.opacity(highlightPulse ? 0.96 : 0.56) : (isSettled ? LunaColors.success.opacity(0.32) : LunaColors.rimTop),
                lineWidth: isHighlighted ? 2.2 : (isSettled ? 0.8 : 0.6)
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let statusText = root.status?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !statusText.isEmpty {
                    HStack(spacing: 4) {
                        if let icon = root.status?.icon { Image(systemName: Self.sfSymbol(for: icon)).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.accent) }
                        Text(statusText).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText).lineLimit(1)
                    }
                }
                if let caption = root.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
                    Text(caption)
                        .font(.caption2)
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
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 10, weight: .semibold))
                        Text("收起").font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.up").font(.system(size: 8.5, weight: .bold))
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

    private func renderNode(_ node: LunaWidgetNode, formSubmitAction: LunaWidgetAction?) -> AnyView {
        guard !shouldSkipNodeInBody(node) else { return AnyView(EmptyView()) }
        switch node.type {
        case "Col", "Box", "Transition":
            return AnyView(renderChildrenList(node.children ?? [], spacing: 8, formSubmitAction: formSubmitAction))
        case "Form":
            return AnyView(renderChildrenList(node.children ?? [], spacing: 10, formSubmitAction: node.onSubmitAction ?? formSubmitAction))
        case "Row":
            let visible = (node.children ?? []).filter { !shouldSkipNodeInBody($0) }
            if !visible.isEmpty && visible.allSatisfy({ $0.type == "Button" }) {
                return AnyView(renderButtonGroup(visible, formSubmitAction: formSubmitAction))
            }
            return AnyView(HStack(alignment: .center, spacing: 8) {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, child in renderNode(child, formSubmitAction: formSubmitAction) }
            })
        case "ListView": return AnyView(renderListView(node))
        case "Title":
            return AnyView(Text(node.value ?? node.title ?? "").font(titleFont(for: node.size))
                .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.primaryText)).fixedSize(horizontal: false, vertical: true))
        case "Text":
            return AnyView(Text(node.value ?? "").font(bodyFont(for: node.size, weight: node.weight))
                .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.primaryText)).fixedSize(horizontal: false, vertical: true))
        case "Caption":
            return AnyView(Text(node.value ?? "").font(.caption)
                .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.secondaryText)).fixedSize(horizontal: false, vertical: true))
        case "Label":
            return AnyView(Text(node.value ?? "").font(.caption.weight(.semibold))
                .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.secondaryText)).fixedSize(horizontal: false, vertical: true))
        case "Markdown": return AnyView(LunaMarkdownView(text: node.value ?? "", isUser: false, isStreaming: false).equatable())
        case "Badge": return AnyView(renderBadge(node))
        case "Progress": return AnyView(renderProgress(node))
        case "Divider": return AnyView(Rectangle().fill(LunaColors.separator).frame(height: 0.5).padding(.vertical, 2))
        case "Spacer": return AnyView(Spacer(minLength: 4))
        case "Icon":
            return AnyView(Image(systemName: Self.sfSymbol(for: node.name ?? "dot")).font(.subheadline.weight(.medium))
                .foregroundStyle(inkColor(for: node.color, defaultColor: LunaColors.accent)))
        case "Image": return AnyView(renderImage(node))
        case "Button": return AnyView(renderButton(node, formSubmitAction: formSubmitAction))
        case "Input": return AnyView(renderTextInput(node, multiline: false))
        case "Textarea": return AnyView(renderTextInput(node, multiline: true))
        case "RadioGroup": return AnyView(renderRadioGroup(node))
        case "Select": return AnyView(renderSelect(node))
        case "Checkbox": return AnyView(renderCheckbox(node))
        case "DatePicker": return AnyView(renderDateTimePicker(node, components: .date, formatter: LunaFormatters.ymd))
        case "TimePicker": return AnyView(renderDateTimePicker(node, components: .hourAndMinute, formatter: Self.timeFormatter))
        case "DayPicker": return AnyView(renderDayPicker(node))
        default:
            if let children = node.children, !children.isEmpty {
                return AnyView(VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in renderNode(child, formSubmitAction: formSubmitAction) }
                })
            }
            if let text = node.firstReadableText, !text.isEmpty {
                return AnyView(Text(text).font(.subheadline).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true))
            }
            return AnyView(EmptyView())
        }
    }

    // MARK: - ListView

    private func renderListView(_ node: LunaWidgetNode) -> some View {
        let items = node.children ?? [], selectableFn = node.name
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                let val = item.value ?? item.firstReadableText ?? String(idx + 1)
                let isSelected: Bool = selectableFn.map { fn in
                    (otherValues[fn] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (fieldValues[fn]?.textValue ?? "") == val
                } ?? false
                Button {
                    guard !isSubmitting else { return }
                    if let fn = selectableFn {
                        guard !isSettled else { return }
                        LunaHaptics.selection(); fieldValues[fn] = .text(val); otherValues[fn] = ""
                    } else if let action = item.onClickAction {
                        handleActionTap(ref: item.nodeId ?? item.id, label: item.firstReadableText ?? val, action: action)
                    }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        if selectableFn != nil {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.system(size: 17, weight: .medium))
                                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.tertiaryText)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            if let subs = item.children, !subs.isEmpty {
                                ForEach(Array(subs.enumerated()), id: \.offset) { _, sub in renderNode(sub, formSubmitAction: nil) }
                            } else {
                                Text(item.firstReadableText ?? val).font(.subheadline).foregroundStyle(LunaColors.primaryText)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if selectableFn == nil, let action = item.onClickAction {
                            Image(systemName: action.isOpenURL ? "arrow.up.right" : "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.tertiaryText)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(isSelected ? LunaColors.accentSoft : LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isSelected ? LunaColors.accent.opacity(0.45) : LunaColors.separator, lineWidth: isSelected ? 1 : 0.5))
                }
                .buttonStyle(.plain)
                .disabled((selectableFn == nil && item.onClickAction == nil) || (isSettled && item.onClickAction?.isOpenURL != true))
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
            let act = node.onClickAction ?? (node.submit == true ? formSubmitAction : nil)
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
        let action = node.onClickAction ?? (node.submit == true ? formSubmitAction : nil)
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
        fullWidth: Bool = true, isCapsule: Bool = false
    ) -> some View {
        let isOpenURL = action?.isOpenURL == true
        let isThisSubmitting = isSubmitting && submittingRef == ref
        let isPicked = isSettled && (serverSettled?.ref == ref || localReceipt?.label == label)
        let isDisabled = isNodeDisabled || isSubmitting || (isSettled && !isOpenURL) || action == nil

        let fg: Color = isPicked ? LunaColors.success : (role == .primary || role == .danger ? .white : (role == .secondary ? LunaColors.primaryText : LunaColors.secondaryText))
        let bg: Color = isPicked ? LunaColors.success.opacity(0.14) : (role == .primary ? LunaColors.accent : (role == .danger ? LunaColors.danger : (role == .secondary ? LunaColors.surfaceElevated : LunaColors.surfaceRecessed.opacity(0.72))))
        let border: Color = isPicked ? LunaColors.success.opacity(0.45) : (role == .secondary ? Color.lunaDynamicRGBA(light: (0, 0, 0, 0.09), dark: (1, 1, 1, 0.12)) : (role == .cancel ? LunaColors.separator : .clear))
        let borderW: CGFloat = isPicked ? 0.9 : (role == .secondary ? 0.7 : (role == .cancel ? 0.55 : 0))
        let radius: CGFloat = isCapsule ? 999 : 10

        return Button {
            if let action { handleActionTap(ref: ref, label: label, action: action) }
        } label: {
            HStack(spacing: 4.5) {
                if isThisSubmitting { ProgressView().controlSize(.mini).tint(fg) }
                else if isPicked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                else if let startIcon { Image(systemName: Self.sfSymbol(for: startIcon)).font(.system(size: 10.5, weight: .semibold)) }
                Text(label)
                    .font(.system(size: 13, weight: role == .cancel ? .regular : .medium))
                    .lineLimit(isCapsule ? 1 : 2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.88)
                    .fixedSize(horizontal: isCapsule, vertical: false)
                if isOpenURL { Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).opacity(0.85) }
                else if let endIcon { Image(systemName: Self.sfSymbol(for: endIcon)).font(.system(size: 10, weight: .semibold)) }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, isCapsule ? 13 : 12)
            .padding(.vertical, isCapsule ? 7.5 : 8)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 34)
            .fixedSize(horizontal: isCapsule, vertical: false)
            .background(bg, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: borderW))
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

        return VStack(alignment: .leading, spacing: 7) {
            if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { fieldHeader(label: label, required: node.required == true) }
            if node.direction == "row" {
                renderOptionButtonGroup(options: options, selectedValue: selectedVal, hasOtherText: hasOther, disabled: disabled) {
                    LunaHaptics.selection(); fieldValues[fn] = .text($0.value); otherValues[fn] = ""
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(options) { opt in
                        let isSelected = !hasOther && selectedVal == opt.value
                        Button { LunaHaptics.selection(); fieldValues[fn] = .text(opt.value); otherValues[fn] = "" } label: {
                            HStack(spacing: 9) {
                                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.tertiaryText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(opt.label).font(.subheadline.weight(isSelected ? .semibold : .regular)).foregroundStyle(LunaColors.primaryText)
                                    if let desc = opt.description, !desc.isEmpty { Text(desc).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 9)
                            .background(isSelected ? LunaColors.accentSoft : LunaColors.surfaceSecondary, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(isSelected ? LunaColors.accent.opacity(0.42) : LunaColors.separator, lineWidth: isSelected ? 0.9 : 0.5))
                        }.buttonStyle(.plain).disabled(disabled || opt.disabled == true)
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

    private func renderCheckbox(_ node: LunaWidgetNode) -> some View {
        let fn = node.name ?? node.id, disabled = isSettled || (node.disabled == true)
        let checked = fieldValues[fn]?.boolValue ?? (node.defaultChecked == true)
        return Button {
            guard !disabled else { return }
            LunaHaptics.selection(); fieldValues[fn] = .bool(!checked)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: checked ? "checkmark.square.fill" : "square").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(checked ? LunaColors.accent : LunaColors.tertiaryText)
                Text(node.label ?? fn).font(.subheadline).foregroundStyle(LunaColors.primaryText)
                Spacer(minLength: 4)
            }.padding(.vertical, 4)
        }.buttonStyle(.plain).disabled(disabled)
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

    private func renderImage(_ node: LunaWidgetNode) -> some View {
        guard let src = node.src, let url = URL(string: src) else { return AnyView(EmptyView()) }
        return AnyView(AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFit().frame(maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            case .failure: if let alt = node.alt, !alt.isEmpty { Text(alt).font(.caption).foregroundStyle(LunaColors.secondaryText) }
            default: ProgressView().frame(height: 60)
            }
        })
    }

    private func renderOptionButtonGroup(options: [LunaWidgetOption], selectedValue: String, hasOtherText: Bool, disabled: Bool, onSelect: @escaping (LunaWidgetOption) -> Void) -> some View {
        let maxLen = options.map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).count }.max() ?? 0
        let useFlow = options.count >= 2 && maxLen <= 12
        let useTwoCol = !useFlow && options.count >= 2 && options.count <= 6 && maxLen <= 18
        let radius: CGFloat = useFlow ? 999 : 8
        let chips = ForEach(options) { opt in
            let isSelected = !hasOtherText && selectedValue == opt.value
            Button { onSelect(opt) } label: {
                HStack(spacing: 4) {
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)) }
                    Text(opt.label).font(.caption.weight(isSelected ? .semibold : .medium))
                        .lineLimit(useFlow ? 1 : 2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                }
                .foregroundStyle(isSelected ? LunaColors.accent : LunaColors.primaryText)
                .padding(.horizontal, useFlow ? 10 : 9).padding(.vertical, 5)
                .frame(maxWidth: useFlow ? nil : .infinity, minHeight: 28)
                .background(isSelected ? LunaColors.accentSoft : LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(isSelected ? LunaColors.accent.opacity(0.5) : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.09), dark: (1, 1, 1, 0.12)), lineWidth: isSelected ? 0.9 : 0.7))
            }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).disabled(disabled || opt.disabled == true)
        }
        return Group {
            if useFlow {
                LunaCompactFlowLayout(horizontalSpacing: 6, verticalSpacing: 5) { chips }
            } else if useTwoCol {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) { chips }
            } else {
                VStack(spacing: 4.5) { chips }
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
        let companionAction = companionBtn.flatMap { $0.onClickAction ?? ($0.submit == true ? companionNoteForm?.submitAction : nil) } ?? companionNoteForm?.submitAction
        let companionCompactTitle: String? = companionBtn.map { btn in
            let t = cleanedButtonTitle(btn)
            return t.count <= 5 ? t : "提交"
        }

        return HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "note.text")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isNoteFocused || hasText ? LunaColors.accent : LunaColors.tertiaryText)

                TextField(placeholderText, text: currentNoteBinding)
                    .font(.caption)
                    .foregroundStyle(LunaColors.primaryText)
                    .focused($isNoteFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        if let btn = companionBtn, let act = companionAction {
                            handleActionTap(ref: btn.nodeId ?? btn.id, label: cleanedButtonTitle(btn), action: act)
                        } else if !currentTrimmedNote.isEmpty {
                            handleActionTap(ref: "note-submit", label: "补充备注", action: LunaWidgetAction(type: "submit_note"))
                        }
                    }

                if !currentNoteBinding.wrappedValue.isEmpty && !isNoteDisabled {
                    Button {
                        LunaHaptics.light()
                        currentNoteBinding.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LunaColors.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空备注")
                }
            }
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5.5)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(
                        isNoteFocused
                            ? LunaColors.accent.opacity(0.65)
                            : Color.lunaDynamicRGBA(light: (0, 0, 0, 0.13), dark: (1, 1, 1, 0.15)),
                        lineWidth: isNoteFocused ? 1.1 : 0.75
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
                    isCapsule: false
                )
            } else if hasText {
                styledActionButton(
                    ref: "note-submit",
                    label: "发送",
                    action: LunaWidgetAction(type: "submit_note"),
                    role: .primary,
                    startIcon: "send",
                    fullWidth: false,
                    isCapsule: false
                )
            }
        }
        .padding(.top, 1)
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
            Label("已选：\(settledDisplayLabel)", systemImage: "checkmark.seal.fill").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            ForEach(buildSettledSummaryLines(), id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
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
                extraNote: extraNoteToSend, recordedNote: trimmedNote.isEmpty ? nil : trimmedNote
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

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "HH:mm"; return df
    }()
}

// MARK: - 顶部固定待确认按钮条（常驻置顶 + 推荐主选项一键确认 + 展开全部选项 + 点击标题平滑定位）

public struct LunaPinnedWidgetOverlayBar: View {
    public let targets: [LunaPendingConfirmationTarget]
    public let bot: LunaMausBot?
    public let currentThreadId: String?
    public let onLocate: (LunaPendingConfirmationTarget) -> Void
    public var onDismissBanner: (() -> Void)? = nil

    @State private var selectedIndex: Int = 0
    @State private var lastLocatedTargetId: String? = nil
    @State private var isExpanded: Bool = false
    @State private var isQuickSubmitting: Bool = false
    @State private var quickErrorNotice: String? = nil

    public init(
        targets: [LunaPendingConfirmationTarget],
        bot: LunaMausBot? = nil,
        currentThreadId: String? = nil,
        onLocate: @escaping (LunaPendingConfirmationTarget) -> Void,
        onDismissBanner: (() -> Void)? = nil
    ) {
        self.targets = targets
        self.bot = bot
        self.currentThreadId = currentThreadId
        self.onLocate = onLocate
        self.onDismissBanner = onDismissBanner
    }

    public init(
        pendingWidgets: [LunaMausMessage],
        bot: LunaMausBot? = nil,
        currentThreadId: String? = nil,
        onLocate: @escaping (LunaMausMessage) -> Void,
        onDismissBanner: (() -> Void)? = nil
    ) {
        self.targets = pendingWidgets.map {
            LunaPendingConfirmationTarget(threadId: currentThreadId ?? "", threadTitle: nil, message: $0, isCurrentThread: true)
        }
        self.bot = bot
        self.currentThreadId = currentThreadId
        self.onLocate = { target in onLocate(target.message) }
        self.onDismissBanner = onDismissBanner
    }

    private var safeIndex: Int {
        guard !targets.isEmpty else { return 0 }
        return min(max(0, selectedIndex), targets.count - 1)
    }

    private var activeTarget: LunaPendingConfirmationTarget? {
        guard !targets.isEmpty else { return nil }
        return targets[safeIndex]
    }

    private func resolvedThreadId(for target: LunaPendingConfirmationTarget) -> String {
        if !target.threadId.isEmpty { return target.threadId }
        if let currentThreadId, !currentThreadId.isEmpty { return currentThreadId }
        return bot?.activeThreadId ?? ""
    }

    private func summaryTitle(for target: LunaPendingConfirmationTarget) -> String {
        let cardTitle = target.message.widget?.root?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? target.message.widget?.root?.firstReadableText?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        if !target.isCurrentThread {
            let threadName = (target.threadTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !threadName.isEmpty {
                return cardTitle.isEmpty ? "「\(threadName)」有待确认" : "「\(threadName)」\(cardTitle)"
            }
            return cardTitle.isEmpty ? "其他话题有待确认" : "其他话题 · \(cardTitle)"
        }
        if !cardTitle.isEmpty { return cardTitle }
        return targets.count > 1 ? "有 \(targets.count) 项待确认" : "有一项需要你确认"
    }

    private func submitQuickAction(_ quick: LunaWidgetNode.RecommendedQuickAction, for target: LunaPendingConfirmationTarget) {
        guard !isQuickSubmitting, let bot else { return }
        if quick.requiresUserInputFirst {
            LunaHaptics.selection()
            withAnimation(LunaMotion.snappy) { isExpanded = true }
            return
        }
        quickErrorNotice = nil
        LunaHaptics.selection()

        let msg = target.message
        let root = msg.widget?.root
        let allowed = root?.fieldNamesInScope(for: quick.ref) ?? []
        let initial = root?.collectInitialFieldValues() ?? [:]
        var scopedValues: [String: LunaWidgetFieldValue] = [:]
        for name in allowed {
            if let val = initial[name] { scopedValues[name] = val }
        }

        let targetTid = resolvedThreadId(for: target)
        isQuickSubmitting = true
        Task {
            let result = await LunaMausBotStore.shared.submitWidgetAction(
                to: bot,
                threadId: targetTid,
                messageId: msg.id,
                ref: quick.ref,
                label: quick.label,
                rev: msg.widget?.rev,
                values: scopedValues,
                other: [:],
                extraNote: nil,
                recordedNote: nil
            )
            isQuickSubmitting = false
            if result.ok {
                LunaHaptics.success()
                quickErrorNotice = nil
                withAnimation(LunaMotion.snappy) { isExpanded = false }
            } else {
                quickErrorNotice = result.errorMessage ?? "提交失败，点「⋯」可展开重试"
            }
        }
    }

    private func triggerLocateTap() {
        guard !targets.isEmpty else { return }
        LunaHaptics.selection()
        let chosen = targets[safeIndex]
        lastLocatedTargetId = chosen.id
        onLocate(chosen)
    }

    private func stepTarget(delta: Int) {
        guard targets.count > 1 else { return }
        LunaHaptics.selection()
        quickErrorNotice = nil
        let nextIdx = (safeIndex + delta + targets.count) % targets.count
        selectedIndex = nextIdx
        let chosen = targets[nextIdx]
        lastLocatedTargetId = chosen.id
        if !isExpanded {
            onLocate(chosen)
        }
    }

    @ViewBuilder
    private var multiCardSwitcher: some View {
        if targets.count > 1 {
            HStack(spacing: 0) {
                Button {
                    stepTarget(delta: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一项待确认")

                Text("\(safeIndex + 1)/\(targets.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 2)

                Button {
                    stepTarget(delta: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一项待确认")
            }
            .padding(.horizontal, 2)
            .background(LunaColors.surfaceElevated, in: Capsule())
        }
    }

    public var body: some View {
        if let active = activeTarget {
            let quickAction = active.message.widget?.root?.recommendedQuickAction
            let canDirectConfirm = active.isCurrentThread && bot != nil
            VStack(spacing: 0) {
                VStack(spacing: isExpanded ? 8 : 4) {
                    HStack(spacing: 6) {
                        Button {
                            triggerLocateTap()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(LunaColors.accent)
                                    .frame(width: 7, height: 7)

                                Text(summaryTitle(for: active))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("定位到待确认的选择卡片：\(summaryTitle(for: active))")

                        multiCardSwitcher

                        if canDirectConfirm, let quick = quickAction, !isExpanded {
                            Button {
                                submitQuickAction(quick, for: active)
                            } label: {
                                HStack(spacing: 4) {
                                    if isQuickSubmitting {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    Text(quick.label)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(minHeight: 28)
                                .frame(maxWidth: 148)
                                .background(LunaColors.accent, in: Capsule())
                            }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                            .disabled(isQuickSubmitting)
                            .layoutPriority(1)
                            .accessibilityLabel("一键确认：\(quick.label)")
                        } else if !canDirectConfirm {
                            Button {
                                triggerLocateTap()
                            } label: {
                                HStack(spacing: 3) {
                                    Text(active.isCurrentThread ? "去选择" : "去切换")
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: active.isCurrentThread ? "arrow.down.circle.fill" : "arrow.right.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(LunaColors.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .layoutPriority(1)
                        }

                        if canDirectConfirm {
                            Button {
                                LunaHaptics.selection()
                                withAnimation(LunaMotion.snappy) { isExpanded.toggle() }
                            } label: {
                                Group {
                                    if isExpanded {
                                        HStack(spacing: 3) {
                                            Text("收起").font(.caption2.weight(.semibold))
                                            Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                                        }
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(LunaColors.surfaceElevated, in: Capsule())
                                    } else {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(LunaColors.secondaryText)
                                            .frame(width: 28, height: 28)
                                            .background(LunaColors.surfaceElevated, in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isExpanded ? "收起选择卡片" : "展开全部选项")
                            .help(isExpanded ? "收起为单行确认栏" : "展开查看全部选项与备注")
                        }

                        if let onDismissBanner {
                            Button {
                                LunaHaptics.light()
                                quickErrorNotice = nil
                                withAnimation(LunaMotion.snappy) {
                                    isExpanded = false
                                    onDismissBanner()
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(LunaColors.secondaryText)
                                    .frame(width: 26, height: 26)
                                    .background(LunaColors.surfaceElevated, in: Circle())
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("暂时隐藏顶部确认条")
                            .help("暂时隐藏顶部确认条（原文下方的选择框仍会保留）")
                        }
                    }

                    if !isExpanded, let quickErrorNotice, !quickErrorNotice.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(LunaColors.danger)
                            Text(quickErrorNotice)
                                .font(.caption2)
                                .foregroundStyle(LunaColors.danger)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                    }

                    if isExpanded, let bot {
                        ScrollView(.vertical, showsIndicators: true) {
                            LunaWidgetCardView(
                                message: active.message,
                                bot: bot,
                                threadId: resolvedThreadId(for: active),
                                compact: true
                            )
                            .id(active.message.id)
                        }
                        .frame(maxHeight: 200)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .lunaReadableWidth(860)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Divider().overlay(LunaColors.separator)
            }
            .background(LunaColors.surfacePrimary.opacity(0.96))
            .onAppear {
                selectedIndex = max(0, targets.count - 1)
                lastLocatedTargetId = nil
                isExpanded = false
                quickErrorNotice = nil
            }
            .onChange(of: targets.map(\.id)) { oldIds, newIds in
                quickErrorNotice = nil
                if newIds.count > oldIds.count {
                    selectedIndex = newIds.count - 1
                    lastLocatedTargetId = nil
                    isExpanded = false
                } else if selectedIndex >= newIds.count {
                    selectedIndex = max(0, newIds.count - 1)
                    if newIds.isEmpty { isExpanded = false }
                }
                if let lastId = lastLocatedTargetId, !newIds.contains(lastId) {
                    lastLocatedTargetId = nil
                }
            }
        }
    }
}

// MARK: - 紧凑流式自动换行布局（胶囊选项按钮专用）

struct LunaCompactFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
            if currentX > 0 && currentX + horizontalSpacing + size.width > maxWidth {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            if currentX > 0 { currentX += horizontalSpacing }
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, currentX)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > 0 && currentX + horizontalSpacing + size.width > maxWidth {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            if currentX > 0 { currentX += horizontalSpacing }
            subview.place(
                at: CGPoint(x: bounds.minX + currentX, y: bounds.minY + currentY),
                proposal: ProposedViewSize(width: min(size.width, maxWidth), height: size.height)
            )
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}
