#if os(macOS)
    import SwiftUI

    // MARK: - Spotlight 级 ⌘K 居中悬浮玻璃命令面板（支持 ↑/↓/↩/Esc 全键盘导航）

    struct MacCommandPaletteView: View {
        @Binding var isPresented: Bool
        let onSelectDestination: (MacSidebarDestination) -> Void
        var onSelectRemoteBot: ((String, LunaMausBot) -> Void)?
        let onOpenSettings: () -> Void
        let onAskPrimaryBot: (String) -> Void

        private var maus = LunaMausBotStore.shared
        private var mesh = LunaMeshStore.shared
        @Bindable private var router = AppRouter.shared

        @State private var query = ""
        @State private var highlightedIndex = 0
        @FocusState private var isSearchFocused: Bool

        private struct CommandItem: Identifiable {
            enum Action {
                case destination(MacSidebarDestination)
                case remoteBot(String, LunaMausBot)
                case notifications
                case settings
                case newConversation
                case askPrimary(String)
            }

            let id: String
            let title: String
            let subtitle: String
            let icon: String
            let bot: LunaMausBot?
            let shortcut: String?
            let action: Action
        }

        private var filteredItems: [CommandItem] {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var list: [CommandItem] = []

            // 1. 跨设备全量在线助手列表（含按设备名搜索）
            let snapshot = mesh.botTeamSnapshot(searchQuery: q)
            for item in snapshot.filteredItems where item.isNodeOnline {
                let bot = item.bot
                let role = bot.roleSummary.isEmpty ? "开始对话" : bot.roleSummary
                let subtitle = snapshot.isMultiNode ? "\(item.nodeDisplayName) · \(role)" : role
                let action: CommandItem.Action = item.isCurrentActiveNode
                    ? .destination(.bot(bot.id))
                    : .remoteBot(item.nodeId, bot)
                list.append(
                    CommandItem(
                        id: "bot:\(item.id)",
                        title: bot.name,
                        subtitle: subtitle,
                        icon: "bubble.left.and.bubble.right",
                        bot: bot,
                        shortcut: (item.isCurrentActiveNode && maus.isPrimaryBot(bot)) ? "⌘1" : nil,
                        action: action
                    )
                )
            }

            // 2. 工作区与快捷动作
            let builtins: [CommandItem] = [
                CommandItem(
                    id: "nav:board",
                    title: "任务看板",
                    subtitle: "查看正在推进与待确认任务",
                    icon: "rectangle.3.group",
                    bot: nil,
                    shortcut: "⌘2",
                    action: .destination(.board)
                ),
                CommandItem(
                    id: "nav:workbench",
                    title: "工作台",
                    subtitle: "用量、个人助理、安全库与助手团队",
                    icon: "square.grid.2x2",
                    bot: nil,
                    shortcut: "⌘3",
                    action: .destination(.workbench)
                ),
                CommandItem(
                    id: "nav:notifications",
                    title: "通知中心",
                    subtitle: "查看待处理事项与新交付成果",
                    icon: "bell",
                    bot: nil,
                    shortcut: "⌘4",
                    action: .notifications
                ),
                CommandItem(
                    id: "act:new",
                    title: "新建对话 / 任务",
                    subtitle: "开启一条全新的主会话或任务",
                    icon: "square.and.pencil",
                    bot: nil,
                    shortcut: "⌘N",
                    action: .newConversation
                ),
                CommandItem(
                    id: "nav:settings",
                    title: "偏好设置",
                    subtitle: "连接电脑、模型档位、快捷键与通知",
                    icon: "gearshape",
                    bot: nil,
                    shortcut: "⌘,",
                    action: .settings
                ),
            ]

            for item in builtins {
                if q.isEmpty || item.title.lowercased().contains(q) || item.subtitle.lowercased().contains(q) {
                    list.append(item)
                }
            }

            // 3. 若用户输入了搜索词，附带「直接发给主助手」快捷项
            let rawTrimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawTrimmed.isEmpty {
                list.append(
                    CommandItem(
                        id: "ask:\(rawTrimmed)",
                        title: "直接发给 \(maus.primaryBotName)：\(rawTrimmed)",
                        subtitle: "按回车立即发送给主助手",
                        icon: "arrow.up.circle",
                        bot: nil,
                        shortcut: "↩",
                        action: .askPrimary(rawTrimmed)
                    )
                )
            }

            return Array(list.prefix(12))
        }

        var body: some View {
            ZStack(alignment: .top) {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture {
                        dismiss()
                    }

                VStack(spacing: 0) {
                    // 顶部 54pt 大号无边框搜索栏
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(MacNativeColors.secondaryLabel)

                        TextField("搜索助手、页面，或直接输入问题…", text: $query)
                            .textFieldStyle(.plain)
                            .font(MacTypography.scaled(17))
                            .foregroundStyle(MacNativeColors.label)
                            .focused($isSearchFocused)
                            .onSubmit {
                                executeHighlighted()
                            }

                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(MacNativeColors.tertiaryLabel)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 54)

                    Rectangle()
                        .fill(MacNativeColors.separator.opacity(0.55))
                        .frame(height: 0.5)

                    let items = filteredItems
                    if items.isEmpty {
                        Text("没有匹配的结果")
                            .font(MacTypography.cardSubtitle)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 3) {
                                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                        let isSelected = (index == highlightedIndex)
                                        Button {
                                            execute(item)
                                        } label: {
                                            HStack(spacing: 12) {
                                                if let bot = item.bot {
                                                    MacCleanBotAvatar(bot: bot, size: 26)
                                                } else {
                                                    Image(systemName: item.icon)
                                                        .font(.system(size: 15, weight: .medium))
                                                        .foregroundStyle(
                                                            isSelected ? .white : MacNativeColors
                                                                .secondaryLabel
                                                        )
                                                        .frame(width: 26, height: 26)
                                                }

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(MacTypography.cardTitle.weight(.medium))
                                                        .foregroundStyle(isSelected ? .white : MacNativeColors.label)
                                                        .lineLimit(1)
                                                    Text(item.subtitle)
                                                        .font(MacTypography.metadata)
                                                        .foregroundStyle(
                                                            isSelected ? .white
                                                                .opacity(0.84) : MacNativeColors.secondaryLabel
                                                        )
                                                        .lineLimit(1)
                                                }

                                                Spacer(minLength: 8)

                                                if let shortcut = item.shortcut {
                                                    Text(shortcut)
                                                        .font(MacTypography.badgeRounded)
                                                        .foregroundStyle(
                                                            isSelected ? .white
                                                                .opacity(0.88) : MacNativeColors.tertiaryLabel
                                                        )
                                                }
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(
                                                isSelected ? Color.accentColor : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            )
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .id(index)
                                        .onHover { hovering in
                                            if hovering { highlightedIndex = index }
                                        }
                                    }
                                }
                                .padding(8)
                            }
                            .frame(maxHeight: 380)
                            .onChange(of: highlightedIndex) { _, idx in
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
                .frame(width: 580)
                .macFloatingControlSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 96)
            }
            .onAppear {
                highlightedIndex = 0
                isSearchFocused = true
            }
            .onChange(of: query) { _, _ in
                highlightedIndex = 0
            }
            .onKeyPress(.upArrow) {
                let count = filteredItems.count
                guard count > 0 else { return .handled }
                highlightedIndex = (highlightedIndex - 1 + count) % count
                return .handled
            }
            .onKeyPress(.downArrow) {
                let count = filteredItems.count
                guard count > 0 else { return .handled }
                highlightedIndex = (highlightedIndex + 1) % count
                return .handled
            }
            .onKeyPress(.escape) {
                dismiss()
                return .handled
            }
        }

        private func executeHighlighted() {
            let items = filteredItems
            guard !items.isEmpty else { return }
            let safeIndex = min(max(0, highlightedIndex), items.count - 1)
            execute(items[safeIndex])
        }

        private func execute(_ item: CommandItem) {
            dismiss()
            switch item.action {
            case let .destination(dest):
                onSelectDestination(dest)
            case let .remoteBot(nodeId, bot):
                onSelectRemoteBot?(nodeId, bot)
            case .notifications:
                router.openNotificationCenter()
            case .settings:
                onOpenSettings()
            case .newConversation:
                router.openNewConversationOrTask()
            case let .askPrimary(text):
                onAskPrimaryBot(text)
            }
        }

        private func dismiss() {
            withAnimation(.easeOut(duration: 0.14)) {
                isPresented = false
            }
        }
    }
#endif
