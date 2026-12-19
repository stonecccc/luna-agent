import SwiftUI

// MARK: - 办公室合并与复用小组件

@MainActor
private func mergedOfficesList(store: LunaStore, groupBoard: LunaGroupBoardStore, maus: LunaMausBotStore) -> [LunaOffice] {
    var list = LunaOffice.deduplicated(store.offices)
    for dev in groupBoard.devices where !list.contains(where: { $0.matchesDevice(id: dev.id, name: dev.name, label: dev.subtitle) }) {
        let lower = "\(dev.id) \(dev.name) \(dev.subtitle)".lowercased()
        let appearance: OfficeAppearanceKind =
            (lower.contains("mac") || lower.contains("mini")) ? .macMini :
            (lower.contains("server") || lower.contains("ubuntu") || lower.contains("vps") || lower.contains("linux")) ? .server :
            (lower.contains("book") || lower.contains("laptop")) ? .laptop : .desktop
        list.append(LunaOffice(id: "board-\(dev.id)", name: dev.name, deviceLabel: dev.subtitle.isEmpty ? "已发现设备" : dev.subtitle,
                               appearance: appearance, isBound: true, lastSyncLabel: dev.onlineLabel, sourceTag: dev.online ? "在线" : "离线"))
    }
    list = LunaOffice.deduplicated(list)
    if list.isEmpty && maus.isConfigured {
        return [store.applyOfficeOverrides(to: LunaOffice(
            id: "office-primary-host", name: "我的 AI 电脑", deviceLabel: URL(string: maus.baseURL)?.host ?? "主工作站",
            appearance: .desktop, isBound: true, lastSyncLabel: maus.isConnected ? "在线" : "已配置", sourceTag: maus.isConnected ? "在线" : "本地"
        ))]
    }
    return list.map { store.applyOfficeOverrides(to: $0) }
}

private struct OfficeConnectBanner: View {
    let title, subtitle: String; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder").font(.title3).foregroundStyle(LunaColors.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
            }.padding(12).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain)
    }
}

private struct OfficeFormSheet: View {
    @Environment(\.dismiss) private var dismiss
    let navTitle, nameSection, namePlaceholder, appearanceSection, submitLabel: String
    var showDeviceLabel = false
    @Binding var name: String; @Binding var deviceLabel: String; @Binding var appearance: OfficeAppearanceKind
    let onSubmit: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section(nameSection) {
                    TextField(namePlaceholder, text: $name)
                    if showDeviceLabel { TextField("设备说明（可选，例如：便携电脑）", text: $deviceLabel) }
                }
                Section(appearanceSection) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                        ForEach(OfficeAppearanceKind.allCases) { kind in
                            let selected = appearance == kind
                            Button { appearance = kind } label: {
                                VStack(spacing: 6) {
                                    LunaOfficeIllustration(appearance: kind, compact: true)
                                    Text(kind.label).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(selected ? LunaColors.accent.opacity(0.14) : LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? LunaColors.accent : .clear, lineWidth: 1.5))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 6)
                }
            }
            .navigationTitle(navTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitLabel) { onSubmit(); dismiss() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - 工作台直出「我的设备」平铺区块（原办公室与设备中间层已拆平）

struct LunaWorkbenchDevicesSection: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.lunaLayoutClass) private var layoutClass
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    private var maus = LunaMausBotStore.shared
    private var groupBoard = LunaGroupBoardStore.shared
    @State private var showAddOffice = false
    @State private var editingOffice: LunaOffice?
    @State private var showSettings = false

    private var displayOffices: [LunaOffice] { mergedOfficesList(store: store, groupBoard: groupBoard, maus: maus) }

    private var deviceColumns: [GridItem] {
        let count = layoutClass.isRegular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var selectedOfficeBinding: Binding<String?> {
        Binding(
            get: {
                guard let id = store.selectedOfficeId else { return nil }
                if displayOffices.contains(where: { $0.id == id }) { return id }
                if let stored = store.office(for: id),
                   let merged = displayOffices.first(where: { $0.matchesDevice(id: stored.id, name: stored.name, label: stored.deviceLabel) }) { return merged.id }
                return store.currentOffice?.id
            },
            set: { store.selectedOfficeId = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LunaMeshNodesSection()
            HStack(alignment: .center, spacing: 8) {
                Text("我的设备")
                    .font(.headline)
                    .foregroundStyle(LunaColors.primaryText)
                Text("\(displayOffices.count) 台")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(LunaColors.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                Spacer()
                Button { showAddOffice = true } label: {
                    Label("添加设备", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(LunaColors.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workbench.devices.add")
            }

            if displayOffices.isEmpty {
                Button { showAddOffice = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(LunaColors.accent)
                            .frame(width: 38, height: 38)
                            .background(LunaColors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("还没有添加电脑设备")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("点这里添加常用的 Mac、台式机或服务器")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(LunaColors.accent)
                    }
                    .padding(14)
                    .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workbench.devices.emptyAdd")
            } else {
                LazyVGrid(columns: deviceColumns, spacing: 12) {
                    ForEach(displayOffices) { office in
                        Button { store.selectedOfficeId = office.id } label: { officeCard(office) }
                            .buttonStyle(LunaTactileButtonStyle(scale: 0.98))
                            .contextMenu {
                                Button { editingOffice = office } label: { Label("修改名称与外观", systemImage: "pencil") }
                            }
                            .accessibilityIdentifier("office.card.\(office.id)")
                    }
                }
            }
        }
        .navigationDestination(item: selectedOfficeBinding) { officeId in
            LunaSingleOfficeDetailView(
                officeId: officeId,
                fallbackOffice: displayOffices.first { $0.id == officeId },
                onEditOffice: { editingOffice = $0 },
                onOpenSettings: {
                    #if os(macOS)
                    openSettings()
                    #else
                    showSettings = true
                    #endif
                }
            )
        }
        .sheet(isPresented: $showAddOffice) { LunaAddOfficeSheet() }
        .sheet(item: $editingOffice) { LunaEditOfficeSheet(office: $0) }
        #if !os(macOS)
        .sheet(isPresented: $showSettings) { LunaSettingsView() }
        #endif
    }

    private func matchedBoardDevice(for office: LunaOffice) -> GroupBoardDevice? {
        if let exact = groupBoard.devices.first(where: { office.matchesDevice(id: $0.id, name: $0.name, label: $0.subtitle) }) { return exact }
        let key = "\(office.id) \(office.name) \(office.deviceLabel)".lowercased()
        return groupBoard.devices.first { key.contains($0.name.lowercased()) || "\($0.id) \($0.name) \($0.subtitle)".lowercased().contains(office.name.lowercased()) }
    }

    private func officeCard(_ office: LunaOffice) -> some View {
        let isPrimary = office.id == displayOffices.first?.id, dev = matchedBoardDevice(for: office)
        let isOnline = (maus.isConnected && isPrimary) || dev?.online == true || office.sourceTag == "在线"
        let meshNode = LunaICloudMeshCoordinator.shared.syncedNodes.first {
            $0.displayName.localizedCaseInsensitiveCompare(office.name) == .orderedSame || office.id.contains($0.nodeId)
        }
        let rolePresentation = LunaDeviceRolePresentation.resolve(
            name: office.name,
            subtitle: dev?.subtitle ?? office.deviceLabel,
            explicitController: dev?.isController ?? meshNode?.isController,
            explicitControlled: dev?.isControlled ?? meshNode?.isControlled,
            rawRoles: dev?.roles ?? [],
            explicitBotCount: dev?.onlineBotCount ?? meshNode?.onlineBotCount,
            isCurrentPrimaryHost: isPrimary || (meshNode?.nodeId == LunaICloudMeshCoordinator.shared.activeNodeId),
            currentHostOnlineBots: (isPrimary && maus.isConnected) ? maus.bots.count : nil
        )
        let statusLabel: String = {
            if isOnline {
                return (dev?.openTasks ?? 0) > 0 ? "在线 · \(dev!.openTasks) 任务" : "在线"
            }
            if let dev { return dev.onlineLabel }
            return office.isBound ? office.lastSyncLabel : "未绑定 · 待配置"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle().fill(isOnline ? LunaColors.success : LunaColors.secondaryText.opacity(0.45)).frame(width: 6, height: 6)
                Text(statusLabel).font(.caption2).foregroundStyle(isOnline ? LunaColors.success : LunaColors.secondaryText).lineLimit(1)
                Spacer()
                Button { editingOffice = office } label: {
                    Image(systemName: "pencil").font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText).padding(6).background(LunaColors.secondaryBackground, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("修改\(office.name)名称")
            }
            HStack {
                Spacer()
                if isPrimary {
                    Image("office_hq").resizable().scaledToFill().frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.rimTop, lineWidth: 0.75))
                } else { LunaOfficeIllustration(appearance: office.appearance) }
                Spacer()
            }.padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(office.name).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                LunaDeviceRoleBadgesView(
                    presentation: rolePresentation,
                    botNames: isPrimary && maus.isConnected ? maus.bots.map(\.name) : [],
                    compact: true
                )
            }
        }
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .topLeading).padding(14)
        .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.cardBorder, lineWidth: 1))
    }
}

// MARK: - Single Office Detail View

private struct LunaSingleOfficeDetailView: View {
    @Environment(LunaStore.self) private var store; @Environment(\.dismiss) private var dismiss
    private var maus = LunaMausBotStore.shared
    let officeId: String; var fallbackOffice: LunaOffice? = nil; let onEditOffice: (LunaOffice) -> Void; let onOpenSettings: () -> Void
    private var office: LunaOffice? { (store.office(for: officeId) ?? fallbackOffice).map { store.applyOfficeOverrides(to: $0) } }

    var body: some View {
        Group {
            if let office {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let notice = store.actionNotice, !notice.isEmpty {
                            LunaStatusBanner(icon: "checkmark.circle.fill", text: notice, tint: LunaColors.success) { store.actionNotice = nil }
                        }
                        if !maus.isConfigured {
                            OfficeConnectBanner(title: "扫码连接你的 AI 电脑，查看设备状态", subtitle: "暂未连接电脑端 · 扫码后自动同步所有设备与助手", action: onOpenSettings)
                        }
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(office.name).font(.largeTitle.bold()).foregroundStyle(LunaColors.primaryText)
                                Text("\(office.deviceLabel) · \(maus.isConnected ? "已连接在线" : office.lastSyncLabel)").font(.footnote).foregroundStyle(LunaColors.secondaryText)
                            }; Spacer()
                            Button { onEditOffice(office) } label: {
                                Label("改名", systemImage: "pencil").font(.subheadline.weight(.medium)).foregroundStyle(LunaColors.accent).padding(.horizontal, 12).frame(minHeight: 36).background(LunaColors.secondaryBackground, in: Capsule())
                            }.accessibilityIdentifier("office.edit")
                        }
                        HStack(spacing: 10) {
                            Button { store.selectedOfficeId = nil; dismiss() } label: {
                                Label("返回工作台", systemImage: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.accent).padding(.horizontal, 12).frame(minHeight: 36).background(LunaColors.secondaryBackground, in: Capsule())
                            }.accessibilityIdentifier("office.backToAll")
                            Spacer()
                            LunaStatusBadge(text: maus.isConnected ? "在线运行中" : "已配置", tone: maus.isConnected ? .success : .neutral)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                LunaOfficeIllustration(appearance: office.appearance)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("设备状态").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                    Text(office.deviceLabel.isEmpty ? "主控电脑节点" : office.deviceLabel).font(.caption).foregroundStyle(LunaColors.secondaryText)
                                    Text("最近同步：\(office.lastSyncLabel.isEmpty ? "刚刚" : office.lastSyncLabel)").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer()
                            }
                            if maus.isConfigured && !maus.instances.isEmpty {
                                let activeSources = maus.instances.filter { !LunaDeprecatedProviderFilter.isDeprecated(id: $0.id, label: $0.label, provider: $0.provider) }
                                if !activeSources.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(activeSources) { inst in
                                                HStack(spacing: 5) {
                                                    Circle().fill(inst.isAvailable ? LunaColors.success : Color.orange).frame(width: 7, height: 7)
                                                    Text(inst.cleanSourceName).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                                }.padding(.horizontal, 10).padding(.vertical, 6).background(LunaColors.background, in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                        NavigationLink { LunaTeamAssistantsView() } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.3.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                    .frame(width: 36, height: 36).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("管理我的助手团队").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                                    Text(maus.bots.isEmpty ? "查看、新建或切换助手模型" : "共 \(maus.bots.count) 位助手 · 一键切模型与编辑资料").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                            }
                            .padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }.buttonStyle(.plain)

                        LunaFooterCaption(text: store.footerCaption)
                    }
                    .padding(16).lunaReadableWidth(960)
                    .frame(maxWidth: .infinity, alignment: .leading).containerRelativeFrame(.horizontal, alignment: .topLeading)
                }
                .background(LunaColors.background).refreshable { await refreshMausData() }
                .navigationTitle(office.name).navigationBarTitleDisplayMode(.inline)
                #if os(iOS)
                .toolbar(.visible, for: .navigationBar)
                #endif
                .task { if maus.bots.isEmpty { await refreshMausData() } }
            } else {
                ContentUnavailableView("未找到该办公室", systemImage: "building.2").navigationTitle("办公室").navigationBarTitleDisplayMode(.inline)
                    #if os(iOS)
                    .toolbar(.visible, for: .navigationBar)
                    #endif
            }
        }
    }

    private func refreshMausData() async {
        guard maus.isConfigured else { return }
        async let bots: Void = maus.refreshBots(); async let insts: Void = maus.refreshInstances(); _ = await (bots, insts)
    }
}

// MARK: - Add & Edit Office Sheets

struct LunaAddOfficeSheet: View {
    @Environment(LunaStore.self) private var store
    @State private var name = ""; @State private var deviceLabel = ""; @State private var appearance: OfficeAppearanceKind = .macbook
    var body: some View {
        OfficeFormSheet(navTitle: "添加设备", nameSection: "设备名称", namePlaceholder: "例如：书房 Mac / 便携笔记本", appearanceSection: "设备外观", submitLabel: "添加", showDeviceLabel: true, name: $name, deviceLabel: $deviceLabel, appearance: $appearance) {
            store.selectedOfficeId = store.addOffice(name: name, deviceLabel: deviceLabel, appearance: appearance).id
        }
    }
}

struct LunaEditOfficeSheet: View {
    @Environment(LunaStore.self) private var store
    let office: LunaOffice
    @State private var name = ""; @State private var deviceLabel = ""; @State private var appearance: OfficeAppearanceKind = .macMini
    var body: some View {
        OfficeFormSheet(navTitle: "编辑设备", nameSection: "设备名称", namePlaceholder: "设备名称", appearanceSection: "更换设备外观", submitLabel: "保存", name: $name, deviceLabel: $deviceLabel, appearance: $appearance) {
            store.updateOffice(id: office.id, name: name, appearance: appearance, fallbackOffice: office); LunaHaptics.success()
        }
        .onAppear { name = office.name; appearance = office.appearance }
    }
}
