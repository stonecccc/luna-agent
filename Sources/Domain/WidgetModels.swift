import Foundation

// MARK: - OpenMausBot 聊天交互卡片（Widget）完整协议模型

public enum LunaWidgetJSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), array([LunaWidgetJSONValue]), object([String: LunaWidgetJSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([LunaWidgetJSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: LunaWidgetJSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n):
            if n.isFinite, n >= Double(Int.min), n <= Double(Int.max), n.rounded() == n { return String(Int(n)) }
            return String(n)
        case .bool(let b): return b ? "是" : "否"
        default: return nil
        }
    }
    public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
}

public struct LunaWidgetAction: Codable, Hashable, Sendable {
    public var type: String
    public var payload: [String: LunaWidgetJSONValue]?

    public init(type: String, payload: [String: LunaWidgetJSONValue]? = nil) {
        self.type = type; self.payload = payload
    }

    public var isOpenURL: Bool { type == "open_url" }
    public var isClientOnly: Bool { ["open_url", "open_thread", "open_phone_pairing"].contains(type) }
    public var openURLValue: URL? {
        guard isOpenURL, let raw = payload?["url"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return URL(string: raw)
    }
}

public struct LunaWidgetButtonSpec: Codable, Hashable, Sendable {
    public var label: String, action: LunaWidgetAction
    public init(label: String, action: LunaWidgetAction) { self.label = label; self.action = action }
}

public struct LunaWidgetOption: Codable, Hashable, Sendable, Identifiable {
    public var label: String, value: String, description: String?, disabled: Bool?
    public var id: String { "\(value)|\(label)" }
    enum CodingKeys: String, CodingKey { case label, value, description, disabled }

    public init(label: String, value: String, description: String? = nil, disabled: Bool? = nil) {
        self.label = label; self.value = value; self.description = description; self.disabled = disabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawVal = (try? c.decodeIfPresent(String.self, forKey: .value))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .value)).map(String.init) ?? ""
        let rawLbl = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? rawVal
        self.value = rawVal.isEmpty ? rawLbl : rawVal
        self.label = rawLbl.isEmpty ? rawVal : rawLbl
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
    }
}

public struct LunaWidgetStatus: Codable, Hashable, Sendable {
    public var text: String?, icon: String?
}

public enum LunaWidgetFieldValue: Hashable, Sendable {
    case text(String), bool(Bool)
    public var textValue: String { switch self { case .text(let s): return s; case .bool(let b): return b ? "true" : "false" } }
    public var boolValue: Bool { switch self { case .bool(let b): return b; case .text(let s): return s.lowercased() == "true" } }
    public var anyJSONValue: Any { switch self { case .text(let s): return s; case .bool(let b): return b } }
}

public struct LunaWidgetNode: Codable, Hashable, Sendable, Identifiable {
    public var type: String, nodeId: String?, title: String?, caption: String?, value: String?, numericValue: Double?
    public var label: String?, name: String?, fieldName: String?, placeholder: String?, defaultValue: String?
    public var defaultChecked: Bool?, required: Bool?, disabled: Bool?, allowOther: Bool?
    public var options: [LunaWidgetOption]?, direction: String?, style: String?, color: String?, variant: String?, size: String?, weight: String?
    public var submit: Bool?, block: Bool?, min: String?, max: String?, rows: Int?
    public var iconStart: String?, iconEnd: String?, src: String?, alt: String?
    public var status: LunaWidgetStatus?, confirm: LunaWidgetButtonSpec?, cancel: LunaWidgetButtonSpec?
    public var onClickAction: LunaWidgetAction?, onSubmitAction: LunaWidgetAction?, children: [LunaWidgetNode]?

    public var id: String {
        if let nodeId, !nodeId.isEmpty { return nodeId }
        return "\(type)-\(name ?? label ?? title ?? value ?? "node")"
    }

    enum CodingKeys: String, CodingKey {
        case type, nodeId = "id", title, caption, value, label, name, fieldName, placeholder
        case defaultValue, defaultChecked, required, disabled, allowOther, options, direction, style, color, variant, size, weight
        case submit, block, min, max, rows, iconStart, iconEnd, src, alt, status, confirm, cancel, onClickAction, onSubmitAction, children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "Text"
        nodeId = try? c.decodeIfPresent(String.self, forKey: .nodeId)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        caption = try? c.decodeIfPresent(String.self, forKey: .caption)
        if let s = try? c.decodeIfPresent(String.self, forKey: .value) {
            value = s; numericValue = Double(s)
        } else if let n = try? c.decodeIfPresent(Double.self, forKey: .value) {
            numericValue = n
            if n.isFinite, n >= Double(Int.min), n <= Double(Int.max), n.rounded() == n {
                value = String(Int(n))
            } else {
                value = String(n)
            }
        }
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        fieldName = try? c.decodeIfPresent(String.self, forKey: .fieldName)
        placeholder = try? c.decodeIfPresent(String.self, forKey: .placeholder)
        defaultValue = (try? c.decodeIfPresent(String.self, forKey: .defaultValue))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .defaultValue)).map(String.init)
        defaultChecked = try? c.decodeIfPresent(Bool.self, forKey: .defaultChecked)
        required = try? c.decodeIfPresent(Bool.self, forKey: .required)
        disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
        allowOther = try? c.decodeIfPresent(Bool.self, forKey: .allowOther)
        options = try? c.decodeIfPresent([LunaWidgetOption].self, forKey: .options)
        direction = try? c.decodeIfPresent(String.self, forKey: .direction)
        style = try? c.decodeIfPresent(String.self, forKey: .style)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        variant = try? c.decodeIfPresent(String.self, forKey: .variant)
        size = try? c.decodeIfPresent(String.self, forKey: .size)
        weight = try? c.decodeIfPresent(String.self, forKey: .weight)
        submit = try? c.decodeIfPresent(Bool.self, forKey: .submit)
        block = try? c.decodeIfPresent(Bool.self, forKey: .block)
        min = try? c.decodeIfPresent(String.self, forKey: .min)
        max = try? c.decodeIfPresent(String.self, forKey: .max)
        rows = try? c.decodeIfPresent(Int.self, forKey: .rows)
        iconStart = try? c.decodeIfPresent(String.self, forKey: .iconStart)
        iconEnd = try? c.decodeIfPresent(String.self, forKey: .iconEnd)
        src = try? c.decodeIfPresent(String.self, forKey: .src)
        alt = try? c.decodeIfPresent(String.self, forKey: .alt)
        status = try? c.decodeIfPresent(LunaWidgetStatus.self, forKey: .status)
        confirm = try? c.decodeIfPresent(LunaWidgetButtonSpec.self, forKey: .confirm)
        cancel = try? c.decodeIfPresent(LunaWidgetButtonSpec.self, forKey: .cancel)
        onClickAction = try? c.decodeIfPresent(LunaWidgetAction.self, forKey: .onClickAction)
        onSubmitAction = try? c.decodeIfPresent(LunaWidgetAction.self, forKey: .onSubmitAction)
        children = try? c.decodeIfPresent([LunaWidgetNode].self, forKey: .children)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(nodeId, forKey: .nodeId); try c.encodeIfPresent(title, forKey: .title); try c.encodeIfPresent(caption, forKey: .caption)
        if type == "Progress", let num = numericValue { try c.encode(num, forKey: .value) } else { try c.encodeIfPresent(value, forKey: .value) }
        try c.encodeIfPresent(label, forKey: .label); try c.encodeIfPresent(name, forKey: .name); try c.encodeIfPresent(fieldName, forKey: .fieldName)
        try c.encodeIfPresent(placeholder, forKey: .placeholder); try c.encodeIfPresent(defaultValue, forKey: .defaultValue); try c.encodeIfPresent(defaultChecked, forKey: .defaultChecked)
        try c.encodeIfPresent(required, forKey: .required); try c.encodeIfPresent(disabled, forKey: .disabled); try c.encodeIfPresent(allowOther, forKey: .allowOther)
        try c.encodeIfPresent(options, forKey: .options); try c.encodeIfPresent(direction, forKey: .direction); try c.encodeIfPresent(style, forKey: .style)
        try c.encodeIfPresent(color, forKey: .color); try c.encodeIfPresent(variant, forKey: .variant); try c.encodeIfPresent(size, forKey: .size); try c.encodeIfPresent(weight, forKey: .weight)
        try c.encodeIfPresent(submit, forKey: .submit); try c.encodeIfPresent(block, forKey: .block); try c.encodeIfPresent(min, forKey: .min); try c.encodeIfPresent(max, forKey: .max)
        try c.encodeIfPresent(rows, forKey: .rows); try c.encodeIfPresent(iconStart, forKey: .iconStart); try c.encodeIfPresent(iconEnd, forKey: .iconEnd)
        try c.encodeIfPresent(src, forKey: .src); try c.encodeIfPresent(alt, forKey: .alt); try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(confirm, forKey: .confirm); try c.encodeIfPresent(cancel, forKey: .cancel)
        try c.encodeIfPresent(onClickAction, forKey: .onClickAction); try c.encodeIfPresent(onSubmitAction, forKey: .onSubmitAction); try c.encodeIfPresent(children, forKey: .children)
    }

    // MARK: - 树遍历辅助

    public static let fieldTypes: Set<String> = ["Select", "DatePicker", "TimePicker", "DayPicker", "Checkbox", "RadioGroup", "Input", "Textarea"]
    private static let noteFieldNames: Set<String> = ["note", "notes", "remark", "remarks", "comment", "comments", "memo", "extra_note", "extranote"]

    public func collectInitialFieldValues() -> [String: LunaWidgetFieldValue] {
        var result: [String: LunaWidgetFieldValue] = [:]
        walk { n in
            guard let fn = n.name, !fn.isEmpty, Self.fieldTypes.contains(n.type) || n.type == "ListView" else { return }
            result[fn] = n.type == "Checkbox" ? .bool(n.defaultChecked == true) : .text(n.defaultValue ?? "")
        }
        return result
    }

    public func collectFieldLabels() -> [String: String] {
        var labels: [String: String] = [:]
        walk { n in
            if n.type == "Label", let fn = n.fieldName, !fn.isEmpty, let v = n.value, !v.isEmpty { labels[fn] = v }
        }
        walk { n in
            guard let fn = n.name, !fn.isEmpty, labels[fn] == nil else { return }
            if n.type == "ListView", let t = n.title, !t.isEmpty { labels[fn] = t }
            else if let l = n.label, !l.isEmpty { labels[fn] = l }
            else { labels[fn] = fn }
        }
        return labels
    }

    public func fieldNamesInScope(for ref: String) -> Set<String> {
        var scopeNode: LunaWidgetNode = self
        walkWithAncestors { n, anc in
            if n.nodeId == ref { scopeNode = anc.last(where: { $0.type == "Form" }) ?? self }
        }
        var names = Set<String>()
        scopeNode.walk { n in
            if let fn = n.name, !fn.isEmpty, Self.fieldTypes.contains(n.type) || n.type == "ListView" { names.insert(fn) }
        }
        return names
    }

    public var isNoteTextInputNode: Bool {
        guard type == "Input" || type == "Textarea" else { return false }
        if Self.noteFieldNames.contains((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) { return true }
        let combined = "\(label ?? "") \(placeholder ?? "")".lowercased()
        return combined.contains("备注") || combined.contains("补充说明") || combined.contains("可选说明")
    }

    public var primaryNativeNoteInputNode: LunaWidgetNode? {
        var found: LunaWidgetNode?
        walk { if found == nil && $0.isNoteTextInputNode { found = $0 } }
        return found
    }

    /// 识别「仅用于补充备注」的 Form（不含其他非备注输入字段，最多含 1 个提交按钮），便于把备注输入框与其专属提交按钮成组展示在卡片底部
    public struct CompanionNoteForm: Sendable {
        public let formNodeId: String
        public let noteInput: LunaWidgetNode
        public let submitButton: LunaWidgetNode?
        public let submitAction: LunaWidgetAction?
        /// 按钮本身是否满足服务端 widgetAction 协议（具备 onClickAction，或 submit == true 且所在 Form 具备 onSubmitAction）
        public let isButtonServerActionable: Bool
    }

    public var companionNoteForm: CompanionNoteForm? {
        guard let noteNode = primaryNativeNoteInputNode else { return nil }
        var matchedForm: LunaWidgetNode?
        walkWithAncestors { n, anc in
            guard matchedForm == nil,
                  n.type == noteNode.type,
                  n.id == noteNode.id,
                  n.name == noteNode.name else { return }
            matchedForm = anc.last(where: { $0.type == "Form" })
        }
        guard let form = matchedForm else { return nil }

        var hasOtherFields = false
        var buttons: [LunaWidgetNode] = []
        form.walk { n in
            if n.type == "Button" {
                buttons.append(n)
            } else if Self.fieldTypes.contains(n.type) || (n.type == "ListView" && n.name != nil) {
                let isSameNote = (n.type == noteNode.type && n.id == noteNode.id && n.name == noteNode.name)
                if !isSameNote { hasOtherFields = true }
            }
        }
        guard !hasOtherFields, buttons.count <= 1 else { return nil }

        let btn = buttons.first
        let btnAction = btn.flatMap { $0.onClickAction ?? ($0.submit == true ? form.onSubmitAction : nil) }
        let isButtonServerActionable = btnAction != nil
        return CompanionNoteForm(
            formNodeId: form.nodeId ?? form.id,
            noteInput: noteNode,
            submitButton: btn,
            submitAction: btnAction ?? form.onSubmitAction,
            isButtonServerActionable: isButtonServerActionable
        )
    }

    /// 判断主备注输入框是否位于多字段表单内（若是则保留在原表单中按字段顺序渲染，避免破坏表单结构或重复渲染）
    public var isPrimaryNoteInsideMultiFieldForm: Bool {
        guard let noteNode = primaryNativeNoteInputNode else { return false }
        var matchedForm: LunaWidgetNode?
        walkWithAncestors { n, anc in
            guard matchedForm == nil,
                  n.type == noteNode.type,
                  n.id == noteNode.id,
                  n.name == noteNode.name else { return }
            matchedForm = anc.last(where: { $0.type == "Form" })
        }
        guard let form = matchedForm else { return false }
        var hasOtherFields = false
        form.walk { n in
            if Self.fieldTypes.contains(n.type) || (n.type == "ListView" && n.name != nil) {
                let isSameNote = (n.type == noteNode.type && n.id == noteNode.id && n.name == noteNode.name)
                if !isSameNote { hasOtherFields = true }
            }
        }
        return hasOtherFields
    }

    public var hasNativeTextInput: Bool {
        var found = false
        walk { if $0.type == "Input" || $0.type == "Textarea" { found = true } }
        return found
    }

    public var hasSubmittableAction: Bool {
        if let confirm, !confirm.action.isClientOnly { return true }
        var found = false
        walkWithAncestors { n, anc in
            if n.type == "Button", n.disabled != true {
                if let act = n.onClickAction, !act.isClientOnly { found = true }
                else if n.submit == true, let act = anc.last(where: { $0.type == "Form" })?.onSubmitAction, !act.isClientOnly { found = true }
            } else if n.type == "ListViewItem", let act = n.onClickAction, !act.isClientOnly {
                found = true
            }
        }
        return found
    }

    public var firstReadableText: String? {
        var found: String?
        walk { n in
            guard found == nil else { return }
            found = [n.value, n.title, n.label, n.caption]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        return found
    }

    /// 提取收起态单行栏最推荐的一键提交动作（优先带推荐标识，其次主按钮/确认按钮，再次首个非取消按钮）
    public struct RecommendedQuickAction: Hashable, Sendable {
        public let ref: String
        public let label: String
        public let action: LunaWidgetAction
        public let requiresUserInputFirst: Bool
    }

    private static let quickCancelKeywords = [
        "取消", "暂不", "跳过", "不了", "稍后", "算了", "忽略", "放弃", "关闭", "不用了", "不需要", "先不",
        "cancel", "skip", "dismiss"
    ]

    public var recommendedQuickAction: RecommendedQuickAction? {
        struct Candidate {
            let ref: String
            let label: String
            let action: LunaWidgetAction
            let isRecommended: Bool
            let isPrimary: Bool
            let isCancel: Bool
            let isDanger: Bool
        }

        var candidates: [Candidate] = []
        walkWithAncestors { n, anc in
            guard n.disabled != true else { return }
            if n.type == "Button" {
                let act = n.onClickAction ?? (n.submit == true ? anc.last(where: { $0.type == "Form" })?.onSubmitAction : nil)
                guard let act, !act.isClientOnly else { return }
                let rawLabel = n.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let label = rawLabel.isEmpty ? "确认" : rawLabel
                let lowerLabel = label.lowercased()
                let style = (n.style ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isCancel = style == "quiet" || style == "cancel" || act.type.lowercased() == "cancel"
                    || Self.quickCancelKeywords.contains(where: lowerLabel.contains)
                let isDanger = style == "danger"
                let isRecommended = lowerLabel.contains("推荐") || lowerLabel.contains("recommended")
                let isPrimary = style == "primary" || n.submit == true
                candidates.append(Candidate(
                    ref: n.nodeId ?? n.id,
                    label: label,
                    action: act,
                    isRecommended: isRecommended,
                    isPrimary: isPrimary,
                    isCancel: isCancel,
                    isDanger: isDanger
                ))
            } else if n.type == "ListViewItem", let act = n.onClickAction, !act.isClientOnly {
                let rawLabel = n.firstReadableText ?? n.value ?? ""
                let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalLabel = label.isEmpty ? "确认" : label
                let lowerLabel = finalLabel.lowercased()
                candidates.append(Candidate(
                    ref: n.nodeId ?? n.id,
                    label: finalLabel,
                    action: act,
                    isRecommended: lowerLabel.contains("推荐") || lowerLabel.contains("recommended"),
                    isPrimary: false,
                    isCancel: Self.quickCancelKeywords.contains(where: lowerLabel.contains),
                    isDanger: false
                ))
            }
        }

        if let confirm, !confirm.action.isClientOnly {
            let raw = confirm.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = raw.isEmpty ? "确认" : raw
            let lower = label.lowercased()
            candidates.append(Candidate(
                ref: "confirm",
                label: label,
                action: confirm.action,
                isRecommended: lower.contains("推荐") || lower.contains("recommended"),
                isPrimary: true,
                isCancel: false,
                isDanger: false
            ))
        }

        guard !candidates.isEmpty else { return nil }
        let picked = candidates.first(where: { $0.isRecommended && !$0.isCancel })
            ?? candidates.first(where: { $0.isPrimary && !$0.isCancel && !$0.isDanger })
            ?? candidates.first(where: { !$0.isCancel && !$0.isDanger })
            ?? candidates.first(where: { !$0.isCancel })
            ?? candidates[0]

        let allowedFields = fieldNamesInScope(for: picked.ref)
        let initialValues = collectInitialFieldValues()
        var needsInput = false
        walk { n in
            guard !needsInput,
                  n.required == true,
                  !n.isNoteTextInputNode,
                  let fn = n.name, !fn.isEmpty,
                  allowedFields.contains(fn),
                  n.type != "Checkbox" else { return }
            let val = initialValues[fn]?.textValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if val.isEmpty { needsInput = true }
        }

        return RecommendedQuickAction(
            ref: picked.ref,
            label: picked.label,
            action: picked.action,
            requiresUserInputFirst: needsInput
        )
    }

    public func walk(_ visit: (LunaWidgetNode) -> Void) {
        visit(self)
        children?.forEach { $0.walk(visit) }
    }

    public func walkWithAncestors(_ visit: (LunaWidgetNode, [LunaWidgetNode]) -> Void, ancestors: [LunaWidgetNode] = []) {
        visit(self, ancestors)
        let next = ancestors + [self]
        children?.forEach { $0.walkWithAncestors(visit, ancestors: next) }
    }
}

public struct LunaWidgetSettled: Codable, Hashable, Sendable {
    public var ref: String?, label: String?, tone: String?, at: Double?, sendId: String?
    public var values: [String: LunaWidgetJSONValue]?, other: [String: String]?

    public init(ref: String? = nil, label: String? = nil, tone: String? = nil, at: Double? = nil, sendId: String? = nil, values: [String: LunaWidgetJSONValue]? = nil, other: [String: String]? = nil) {
        self.ref = ref; self.label = label; self.tone = tone; self.at = at; self.sendId = sendId; self.values = values; self.other = other
    }
}

public struct LunaWidgetPayload: Codable, Hashable, Sendable {
    public var v: Int?, rev: Int?, widgetId: String?, root: LunaWidgetNode?, settled: LunaWidgetSettled?, status: String?

    enum CodingKeys: String, CodingKey {
        case v, rev, widgetId, root, settled, status
        case widgetIdSnake = "widget_id"
        case id
    }

    public init(v: Int? = 1, rev: Int? = nil, widgetId: String? = nil, root: LunaWidgetNode? = nil, settled: LunaWidgetSettled? = nil, status: String? = nil) {
        self.v = v; self.rev = rev; self.widgetId = widgetId; self.root = root; self.settled = settled; self.status = status
    }

    public var isCancelledByServer: Bool {
        LunaWidgetSettledPolicyCore.isCancelled(serverStatus: status)
    }

    public var isExplicitlySettledByServer: Bool {
        LunaWidgetSettledPolicyCore.isExplicitlySettledByServer(
            hasServerSettled: settled != nil,
            serverStatus: status
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v)
        rev = try c.decodeIfPresent(Int.self, forKey: .rev)
        let camelWidgetId = try c.decodeIfPresent(String.self, forKey: .widgetId)
        let snakeWidgetId = try c.decodeIfPresent(String.self, forKey: .widgetIdSnake)
        let fallbackId = try c.decodeIfPresent(String.self, forKey: .id)
        widgetId = camelWidgetId ?? snakeWidgetId ?? fallbackId
        root = try c.decodeIfPresent(LunaWidgetNode.self, forKey: .root)
        settled = try c.decodeIfPresent(LunaWidgetSettled.self, forKey: .settled)
        status = try c.decodeIfPresent(String.self, forKey: .status)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(v, forKey: .v)
        try c.encodeIfPresent(rev, forKey: .rev)
        try c.encodeIfPresent(widgetId, forKey: .widgetId)
        try c.encodeIfPresent(root, forKey: .root)
        try c.encodeIfPresent(settled, forKey: .settled)
        try c.encodeIfPresent(status, forKey: .status)
    }
}

// MARK: - 客户端本地已提交态兜底记录

public struct LunaWidgetLocalReceipt: Codable, Hashable, Sendable {
    public var messageId: String, label: String, note: String?, at: Double
    public init(messageId: String, label: String, note: String? = nil, at: Double = Date().timeIntervalSince1970 * 1000.0) {
        self.messageId = messageId; self.label = label; self.note = note; self.at = at
    }
}

@MainActor
@Observable
public final class LunaWidgetLocalReceiptStore {
    public static let shared = LunaWidgetLocalReceiptStore()
    private let storageKey = "luna.widget.localReceipts.v1"
    private let dismissedStorageKey = "luna.widget.dismissedIds.v1"
    public private(set) var receipts: [String: LunaWidgetLocalReceipt] = [:]
    public private(set) var dismissedIds: Set<String> = []
    public private(set) var mutationVersion: Int = 0

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? LunaJSON.decoder.decode([String: LunaWidgetLocalReceipt].self, from: data) {
            receipts = decoded
        }
        if let savedDismissed = UserDefaults.standard.stringArray(forKey: dismissedStorageKey) {
            dismissedIds = Set(savedDismissed)
        }
    }

    public func receipt(for messageId: String) -> LunaWidgetLocalReceipt? { receipts[messageId] }

    public func dismissKey(for message: LunaMausMessage) -> String {
        let rootId = message.widget?.root?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rootId, !rootId.isEmpty { return "\(message.id)::\(rootId)" }
        return message.id
    }

    public func isDismissed(_ message: LunaMausMessage) -> Bool {
        dismissedIds.contains(dismissKey(for: message)) || dismissedIds.contains(message.id)
    }

    public func dismiss(_ message: LunaMausMessage) {
        dismissedIds.insert(dismissKey(for: message))
        dismissedIds.insert(message.id)
        var arr = Array(dismissedIds)
        if arr.count > 300 { arr = Array(arr.suffix(250)); dismissedIds = Set(arr) }
        mutationVersion &+= 1
        UserDefaults.standard.set(arr, forKey: dismissedStorageKey)
    }

    public func isPendingActionable(_ message: LunaMausMessage) -> Bool {
        guard message.isWidget,
              message.widget?.isExplicitlySettledByServer != true,
              receipt(for: message.id) == nil,
              !isDismissed(message),
              message.widget?.root?.hasSubmittableAction == true else { return false }
        return true
    }

    public func record(messageId: String, label: String, note: String? = nil) {
        let clean = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        receipts[messageId] = LunaWidgetLocalReceipt(messageId: messageId, label: label, note: clean?.isEmpty == false ? clean : nil)
        mutationVersion &+= 1
        pruneAndPersist()
    }

    public func remove(messageId: String) {
        receipts.removeValue(forKey: messageId)
        mutationVersion &+= 1
        pruneAndPersist()
    }

    private func pruneAndPersist() {
        if receipts.count > 200 {
            let keep = Set(receipts.values.sorted { $0.at > $1.at }.prefix(150).map(\.messageId))
            receipts = receipts.filter { keep.contains($0.key) }
        }
        if let data = try? LunaJSON.encoder.encode(receipts) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

// MARK: - 内联交互卡片与原文消息绑定排布（所见即所选，卡片紧贴对应原文正下方）

public struct LunaInlineWidgetRow: Identifiable, Hashable, Sendable {
    public let message: LunaMausMessage
    public let attachedWidgets: [LunaMausMessage]
    public let attachedMediaMessages: [LunaMausMessage]
    public var id: String { message.id }

    public init(message: LunaMausMessage, attachedWidgets: [LunaMausMessage] = [], attachedMediaMessages: [LunaMausMessage] = []) {
        self.message = message
        self.attachedWidgets = attachedWidgets
        self.attachedMediaMessages = attachedMediaMessages
    }
}

public enum LunaInlineWidgetLayout {
    public static func widgetAnchorId(for widgetMessageId: String) -> String {
        "widget-anchor-\(widgetMessageId)"
    }

    /// 将同一回合或同一段连续机器人回复中的交互卡片绑定到宿主正文气泡正下方，
    /// 同时将同回合由 attach_file 产生的独立无正文附件消息归并到同回合正文宿主上方，确保图+文+卡片完整聚合且不丢失。
    public static func arrange(_ messages: [LunaMausMessage]) -> [LunaInlineWidgetRow] {
        arrange(messages[...])
    }

    public static func arrange(_ slice: ArraySlice<LunaMausMessage>) -> [LunaInlineWidgetRow] {
        let msgs = Array(slice)
        guard !msgs.isEmpty else { return [] }

        func hasAnyAttachment(_ msg: LunaMausMessage) -> Bool {
            !(msg.attachments ?? []).isEmpty
                || (msg.text ?? "").contains("<attached-image")
                || (msg.text ?? "").contains("<attached-file")
        }

        /// 判断是否为可归并到正文结果正下方的纯交互卡片消息：
        /// OpenMausBot 服务端 show_widget 写入 kind=="widget" 时会自动把 fallback_text 填入 text，
        /// 因此 kind=="widget" 且无独立附件的消息属于纯卡片（其 text 仅作兜底文本，不应阻止归并或独立前置）。
        func isAttachableWidgetMessage(_ msg: LunaMausMessage) -> Bool {
            guard msg.isWidget, !hasAnyAttachment(msg) else { return false }
            if (msg.kind ?? "").lowercased() == "widget" { return true }
            return msg.displayText.isEmpty
        }

        func isPureAttachmentMessage(_ msg: LunaMausMessage) -> Bool {
            guard !msg.isUser && !msg.isCompaction && !msg.isWidget else { return false }
            return msg.displayText.isEmpty && hasAnyAttachment(msg)
        }

        // 先按 widget 去重键扫描整段消息：同一 widget_id 多次出现时，仅保留最新/最高 rev 的那一条，彻底杜绝会话内重复渲染
        var winningWidgetIndexByKey: [String: Int] = [:]
        for i in msgs.indices where msgs[i].isWidget {
            let key = msgs[i].effectiveWidgetDeduplicationKey
            if let prevIdx = winningWidgetIndexByKey[key] {
                let prevRev = msgs[prevIdx].effectiveWidgetRevision
                let curRev = msgs[i].effectiveWidgetRevision
                if curRev >= prevRev {
                    winningWidgetIndexByKey[key] = i
                }
            } else {
                winningWidgetIndexByKey[key] = i
            }
        }

        var duplicateWidgetIndices = Set<Int>()
        for i in msgs.indices where msgs[i].isWidget {
            let key = msgs[i].effectiveWidgetDeduplicationKey
            if let winner = winningWidgetIndexByKey[key], winner != i {
                duplicateWidgetIndices.insert(i)
            }
        }

        var attachedWidgetsByHostIndex: [Int: [LunaMausMessage]] = [:]
        var attachedMediaByHostIndex: [Int: [LunaMausMessage]] = [:]
        var consumedIndices = Set<Int>()
        // 纯重复的 widget 消息直接消费掉；复合消息若仅 widget 重复则保留其正文气泡但不再挂出重复 widget
        for dupIdx in duplicateWidgetIndices where isAttachableWidgetMessage(msgs[dupIdx]) {
            consumedIndices.insert(dupIdx)
        }

        var idx = 0
        while idx < msgs.count {
            if msgs[idx].isUser || msgs[idx].isCompaction {
                idx += 1
                continue
            }

            // 找出一整段连续的非用户、非压缩分隔的助手消息块
            let blockStart = idx
            while idx < msgs.count && !msgs[idx].isUser && !msgs[idx].isCompaction {
                idx += 1
            }
            let blockEnd = idx

            // 优先将有正文的助手消息作为宿主气泡（同轮纯 attach_file 图片归并到正文气泡顶部，确保与“图已附在上方”严丝合缝）
            let textHostIndices = (blockStart..<blockEnd).filter {
                !consumedIndices.contains($0) && !isAttachableWidgetMessage(msgs[$0]) && !isPureAttachmentMessage(msgs[$0])
            }

            for mIdx in blockStart..<blockEnd where !consumedIndices.contains(mIdx) && isPureAttachmentMessage(msgs[mIdx]) {
                let mediaMsg = msgs[mIdx]
                let mediaTurn = mediaMsg.effectiveTurnId ?? ""
                let targetHost: Int? = {
                    if !mediaTurn.isEmpty,
                       let sameTurnHost = textHostIndices.last(where: { (msgs[$0].effectiveTurnId ?? "") == mediaTurn }) {
                        return sameTurnHost
                    }
                    if mediaTurn.isEmpty,
                       let afterHost = textHostIndices.first(where: { $0 > mIdx }) {
                        return afterHost
                    }
                    return nil
                }()
                if let hostIdx = targetHost {
                    attachedMediaByHostIndex[hostIdx, default: []].append(mediaMsg)
                    consumedIndices.insert(mIdx)
                }
            }

            // 剩余非纯卡片、未被归并的助手消息均可作为交互卡片宿主气泡
            let widgetHostIndices = (blockStart..<blockEnd).filter { !isAttachableWidgetMessage(msgs[$0]) && !consumedIndices.contains($0) }
            guard !widgetHostIndices.isEmpty else { continue }

            for wIdx in blockStart..<blockEnd where !consumedIndices.contains(wIdx) && isAttachableWidgetMessage(msgs[wIdx]) {
                let widgetMsg = msgs[wIdx]
                let widgetTurn = widgetMsg.effectiveTurnId ?? ""
                func turnCompatible(_ hostIdx: Int) -> Bool {
                    let hostTurn = msgs[hostIdx].effectiveTurnId ?? ""
                    return widgetTurn.isEmpty || hostTurn.isEmpty || widgetTurn == hostTurn
                }

                let targetHostIndex: Int? = {
                    // 1. 优先匹配同 turnId 的最后一条机器人原文消息（确保结果在上 -> 按钮紧跟在下）
                    if !widgetTurn.isEmpty,
                       let sameTurnHost = widgetHostIndices.last(where: { (msgs[$0].effectiveTurnId ?? "") == widgetTurn }) {
                        return sameTurnHost
                    }
                    // 2. 其次匹配紧随其后的第一条兼容原文消息（常见：先调 show_widget，再输出本轮正文；不跨越到下一轮）
                    if let afterHost = widgetHostIndices.first(where: { $0 > wIdx && turnCompatible($0) }) {
                        return afterHost
                    }
                    // 3. 再次匹配紧挨在前面的最近一条兼容原文消息
                    if let beforeHost = widgetHostIndices.last(where: { $0 < wIdx && turnCompatible($0) }) {
                        return beforeHost
                    }
                    return nil
                }()

                if let hostIdx = targetHostIndex {
                    let dedupKey = widgetMsg.effectiveWidgetDeduplicationKey
                    var list = attachedWidgetsByHostIndex[hostIdx, default: []]
                    list.removeAll { $0.effectiveWidgetDeduplicationKey == dedupKey }
                    list.append(widgetMsg)
                    attachedWidgetsByHostIndex[hostIdx] = list
                    consumedIndices.insert(wIdx)
                }
            }
        }

        var rows: [LunaInlineWidgetRow] = []
        rows.reserveCapacity(msgs.count - consumedIndices.count)
        var emittedWidgetKeys = Set<String>()
        for i in msgs.indices {
            if consumedIndices.contains(i) { continue }
            var attached: [LunaMausMessage] = []
            for w in (attachedWidgetsByHostIndex[i] ?? []) {
                let key = w.effectiveWidgetDeduplicationKey
                if emittedWidgetKeys.insert(key).inserted {
                    attached.append(w)
                }
            }
            let media = attachedMediaByHostIndex[i] ?? []
            // 复合消息（正文/附件 + 自身携带 widget）：保留正文气泡，同时将其自身 widget 稳妥挂载在正下方（同样受全局去重保护）
            if msgs[i].isWidget && !isAttachableWidgetMessage(msgs[i]) && !duplicateWidgetIndices.contains(i) {
                let selfKey = msgs[i].effectiveWidgetDeduplicationKey
                if emittedWidgetKeys.insert(selfKey).inserted {
                    attached.insert(msgs[i], at: 0)
                }
            } else if msgs[i].isWidget && isAttachableWidgetMessage(msgs[i]) {
                // 独立纯卡片行（无宿主文字）也纳入全局去重集合，防止后续行再次输出
                let selfKey = msgs[i].effectiveWidgetDeduplicationKey
                guard emittedWidgetKeys.insert(selfKey).inserted else { continue }
            }
            rows.append(LunaInlineWidgetRow(message: msgs[i], attachedWidgets: attached, attachedMediaMessages: media))
        }
        return rows
    }

    /// 查找某个交互卡片在当前排布中的宿主消息 ID（若为独立卡片则返回其自身 ID）
    public static func hostMessageId(forWidgetId widgetId: String, in rows: [LunaInlineWidgetRow]) -> String? {
        for row in rows {
            if row.message.id == widgetId || row.attachedWidgets.contains(where: { $0.id == widgetId }) {
                return row.message.id
            }
        }
        return nil
    }
}

/// 顶部待确认定位条的目标项（支持当前线程及同助手其他子线程的待确认卡片）
public struct LunaPendingConfirmationTarget: Identifiable, Equatable {
    public let threadId: String
    public let threadTitle: String?
    public let message: LunaMausMessage
    public let isCurrentThread: Bool

    public var id: String { "\(threadId)::\(message.id)" }

    public init(
        threadId: String,
        threadTitle: String? = nil,
        message: LunaMausMessage,
        isCurrentThread: Bool = true
    ) {
        self.threadId = threadId
        self.threadTitle = threadTitle
        self.message = message
        self.isCurrentThread = isCurrentThread
    }
}
