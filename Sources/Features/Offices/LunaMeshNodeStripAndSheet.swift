import SwiftUI

/// 顶部紧凑多节点切换胶囊栏（对齐 OpenMausBot `allPlaces` 多地共管视图）。
/// 单机用户（节点数 <= 1）自动隐藏，零视觉干扰；多节点时一屏切换直连任意节点，单节点离线不影响其他节点。
struct LunaMeshNodeSwitcherBar: View {
    private var mesh = LunaMeshStore.shared
    @State private var showAddNodeSheet = false

    var body: some View {
        if mesh.isMultiNode {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(mesh.nodes) { node in
                        let st = mesh.state(for: node.nodeId)
                        let isActive = (mesh.activeNode?.nodeId == node.nodeId)
                        Button {
                            LunaHaptics.selection()
                            Task { await mesh.switchActiveNode(to: node.nodeId) }
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(st.isOnline ? LunaColors.success : LunaColors.danger.opacity(0.85))
                                    .frame(width: 7, height: 7)
                                Text(node.displayName)
                                    .font(.caption.weight(isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? LunaColors.accent : LunaColors.primaryText)
                                    .lineLimit(1)
                                if st.isOnline && !st.bots.isEmpty {
                                    Text("\(st.bots.count)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LunaColors.secondaryText)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(LunaColors.secondaryBackground, in: Capsule())
                                } else if !st.isOnline {
                                    Text("离线")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.danger)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isActive ? LunaColors.accentSoft : LunaColors.surfaceSecondary,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isActive ? LunaColors.accent.opacity(0.45) : LunaColors.separator.opacity(0.5),
                                    lineWidth: 0.75
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        showAddNodeSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                            .frame(width: 26, height: 26)
                            .background(LunaColors.surfaceSecondary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加远程服务器节点")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
            .background(LunaColors.background)
            .overlay(alignment: .bottom) {
                Divider().overlay(LunaColors.separator.opacity(0.5))
            }
            .sheet(isPresented: $showAddNodeSheet) {
                LunaAddRemoteNodeSheet()
            }
        }
    }
}

/// 办公室/设备页的「多设备对等节点」管理区（查看三套链路、在线机器人、切节点、新增/移除节点）。
struct LunaMeshNodesSection: View {
    private var mesh = LunaMeshStore.shared
    @State private var showAddNodeSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("多设备服务器节点", systemImage: "server.rack")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Spacer()
                Button {
                    Task { await mesh.refreshAllNodes() }
                } label: {
                    if mesh.isRefreshingAll {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    showAddNodeSheet = true
                } label: {
                    Label("添加节点", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.accent)
                }
                .buttonStyle(.plain)
            }

            if mesh.nodes.isEmpty {
                Text("当前尚未配置节点，点击「添加节点」即可接入家庭服务器、测试服务器或任意远程主机。")
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
            } else {
                ForEach(mesh.nodes) { node in
                    let st = mesh.state(for: node.nodeId)
                    let isActive = (mesh.activeNode?.nodeId == node.nodeId)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(st.isOnline ? LunaColors.success : LunaColors.danger)
                                .frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(node.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(LunaColors.primaryText)
                                    if isActive {
                                        Text("当前直连")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(LunaColors.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(LunaColors.accentSoft, in: Capsule())
                                    }
                                }
                                HStack(spacing: 8) {
                                    Label(st.routeBadgeText, systemImage: st.routeSymbolName)
                                        .font(.caption)
                                        .foregroundStyle(st.isOnline ? LunaColors.secondaryText : LunaColors.danger)
                                    if let ms = st.latencyMs, st.isOnline {
                                        Text("\(ms)ms")
                                            .font(.caption2)
                                            .foregroundStyle(LunaColors.secondaryText)
                                    }
                                    Text("· \(node.endpoints.count) 条链路")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.secondaryText)
                                }
                            }
                            Spacer()
                            if !isActive {
                                Button("直连切换") {
                                    Task { await mesh.switchActiveNode(to: node.nodeId) }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(LunaColors.accentSoft, in: Capsule())
                                .buttonStyle(.plain)
                            }
                            if !node.isPrimary {
                                Button(role: .destructive) {
                                    mesh.removeNode(nodeId: node.nodeId)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(LunaColors.danger.opacity(0.85))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !st.bots.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(st.bots) { bot in
                                        Button {
                                            Task { await mesh.switchActiveNode(to: node.nodeId, selectBotId: bot.id) }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(bot.isWorking ? LunaColors.warning : LunaColors.success)
                                                    .frame(width: 6, height: 6)
                                                Text(bot.name)
                                                    .font(.caption)
                                                    .foregroundStyle(LunaColors.primaryText)
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(LunaColors.surfaceSecondary, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isActive ? LunaColors.accent.opacity(0.4) : LunaColors.separator.opacity(0.5), lineWidth: 0.75)
                    )
                }
            }
        }
        .sheet(isPresented: $showAddNodeSheet) {
            LunaAddRemoteNodeSheet()
        }
    }
}

/// 通用添加远程服务器节点弹窗（适用于任何用户、任意部署节点，自动发现三套链路并经 iCloud 同步全苹果设备）。
struct LunaAddRemoteNodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var mesh = LunaMeshStore.shared

    @State private var pairLinkInput = ""
    @State private var endpointURL = ""
    @State private var token = ""
    @State private var displayName = ""
    @State private var isSubmitting = false
    @State private var feedbackMessage: String? = nil
    @State private var isSuccess = false

    var body: some View {
        NavigationStack {
            Form {
                Section("方式一：一键粘贴配对链接（推荐，全平台通用）") {
                    TextField("粘贴 luna://pair?v=2&payload=...", text: $pairLinkInput)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    Button(isSubmitting ? "解析接入中…" : "用配对链接一键接入") {
                        Task { await submitPairLink() }
                    }
                    .disabled(isSubmitting || pairLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("方式二：手动填写地址与口令") {
                    TextField("节点入口地址（如 https://relay.example/n/节点ID）", text: $endpointURL)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("节点连接口令（Token）", text: $token)
                    TextField("节点名称（可选，留空自动识别）", text: $displayName)
                }

                Section {
                    Text("接入后会自动获取该节点的局域网直连、IPv6 直连与通用中继三套链路，并通过 Apple 原生 iCloud 同步到你的其他苹果设备。任一设备离线均不影响其他节点工作。")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }

                if let msg = feedbackMessage {
                    Section {
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(isSuccess ? LunaColors.success : LunaColors.danger)
                    }
                }
            }
            .navigationTitle("添加服务器节点")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSubmitting ? "连接中…" : "测试并接入") {
                        Task { await submit() }
                    }
                    .disabled(isSubmitting || endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submitPairLink() async {
        isSubmitting = true
        feedbackMessage = nil
        let result = await mesh.importPairLink(pairLinkInput)
        isSubmitting = false
        isSuccess = result.ok
        feedbackMessage = result.message
        if result.ok {
            try? await Task.sleep(for: .milliseconds(700))
            dismiss()
        }
    }

    private func submit() async {
        isSubmitting = true
        feedbackMessage = nil
        let result = await mesh.addOrUpdateRemoteNode(
            endpointURL: endpointURL,
            token: token,
            displayName: displayName
        )
        isSubmitting = false
        isSuccess = result.ok
        feedbackMessage = result.message
        if result.ok {
            try? await Task.sleep(for: .milliseconds(700))
            dismiss()
        }
    }
}
