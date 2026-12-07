import CoreImage
import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - 1. macOS 原生文件夹选择器

#if os(macOS)
@MainActor
enum LunaMacFolderPicker {
    static func pickDirectories(title: String, message: String, allowsMultiple: Bool = true) -> [String] {
        let panel = NSOpenPanel()
        panel.title = title; panel.message = message; panel.prompt = "就选这里"
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = allowsMultiple
        panel.resolvesAliases = true; panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        return panel.runModal() == .OK ? panel.urls.map { $0.standardizedFileURL.path } : []
    }
}
#endif

// MARK: - 2. 高清配对二维码生成器

enum LunaPairQRCodeGenerator {
    struct PayloadSummary {
        let jsonString: String
        let gatewayURL: String
        let hasToken: Bool
        let isLocalLoopback: Bool
        let knowledgeCount: Int
        let projectCount: Int
        let e2eeFingerprint: String
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    @MainActor
    static func buildPayload(overrideGatewayURL: String? = nil, includeRelay: Bool = true) -> PayloadSummary? {
        let cfgStore = AppConfigStore.shared
        let maus = LunaMausBotStore.shared
        let rawURL = [overrideGatewayURL, maus.baseURL, cfgStore.mausBotURL]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        let gatewayURL = LunaAPIConfig.normalizedHTTPURL(rawURL)
        guard !gatewayURL.isEmpty else { return nil }

        let token = [maus.resolvedToken, cfgStore.mausBotToken].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        var dict: [String: Any] = ["v": 2, "type": "luna-unified-pair", "mausBotURL": gatewayURL]
        if !token.isEmpty { dict["mausBotToken"] = token }
        if includeRelay {
            let relayURL = cfgStore.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let relayKey = cfgStore.relayAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !relayURL.isEmpty { dict["relayBaseURL"] = relayURL; dict["relayAPIFormat"] = cfgStore.relayAPIFormat }
            if !relayKey.isEmpty { dict["relayAPIKey"] = relayKey }
        }
        let rcURL = cfgStore.remoteConfigURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let rcTok = cfgStore.remoteConfigToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let annURL = cfgStore.config.api.announcementURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rcURL.isEmpty { dict["remoteConfigURL"] = rcURL }
        if !rcTok.isEmpty { dict["remoteConfigToken"] = rcTok }
        if !annURL.isEmpty { dict["announcementURL"] = annURL }

        // 轻量级 E2EE（方案 ②）：带出本机长期 X25519 公钥（Raw 32B Base64），向后兼容老版本扫码端
        let e2eeStore = LunaE2EEIdentityStore.shared
        let e2eePubKey = e2eeStore.localPublicKeyBase64
        let e2eeFingerprint = e2eeStore.localFingerprint
        dict["e2eeVersion"] = Int(LunaE2EEConstants.dataFrameVersion)
        dict["e2eeMacPubKey"] = e2eePubKey
        dict["e2eeRoomId"] = e2eeStore.loadOrCreateRelayRoomID()
        if let e2eeRelayWS = LunaKeychain.loadE2EERelayWSURL()?.trimmingCharacters(in: .whitespacesAndNewlines), !e2eeRelayWS.isEmpty {
            dict["e2eeRelayURL"] = e2eeRelayWS
        }

        let kDirs = cfgStore.knowledgeDirs; let pDirs = cfgStore.projectDirs
        if let first = kDirs.first { dict["vaultRoot"] = first }
        if !kDirs.isEmpty { dict["knowledgeDirs"] = kDirs }
        if !pDirs.isEmpty { dict["projectDirs"] = pDirs }

        #if os(macOS)
        if let host = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty { dict["host"] = host }
        #endif

        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let jsonStr = String(data: data, encoding: .utf8) else { return nil }
        let lowHost = URL(string: gatewayURL)?.host?.lowercased() ?? ""
        return PayloadSummary(jsonString: jsonStr, gatewayURL: gatewayURL, hasToken: !token.isEmpty,
                              isLocalLoopback: ["127.0.0.1", "localhost", "::1"].contains(lowHost),
                              knowledgeCount: kDirs.count, projectCount: pDirs.count,
                              e2eeFingerprint: e2eeFingerprint)
    }

    static func renderCGImage(from content: String, dimension: CGFloat = 512) -> CGImage? {
        guard let data = content.data(using: .utf8), let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = max(1, floor(dimension / max(extent.width, extent.height)))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaled, from: scaled.extent)
    }
}

// MARK: - 3. 常用文件夹选择组件

struct LunaWorkspaceDirectoriesEditor: View {
    var configStore: AppConfigStore = .shared
    var showSyncAction: Bool = true
    @State private var syncFeedback: String? = nil
    @State private var isSyncingRemote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            directoryBlock(title: "你的知识库在哪？", subtitle: "平时记笔记、存资料的文件夹，选好后助手就能直接帮你查和写。", icon: "books.vertical.fill", tint: LunaColors.accent, paths: configStore.knowledgeDirs, addLabel: "选择知识库文件夹", isKnowledge: true)
            directoryBlock(title: "你的项目在哪？", subtitle: "平时做事情、放工作项目的文件夹，可多选。", icon: "folder.fill", tint: .indigo, paths: configStore.projectDirs, addLabel: "选择项目文件夹", isKnowledge: false)

            if showSyncAction {
                #if os(macOS)
                HStack(spacing: 10) {
                    Button { Task { await syncPathsToRemoteIfConfigured() } } label: {
                        HStack(spacing: 6) {
                            if isSyncingRemote { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.triangle.2.circlepath") }
                            Text(isSyncingRemote ? "正在同步…" : "同步到手机")
                        }
                    }
                    .buttonStyle(.bordered).disabled(isSyncingRemote)
                    if let feedback = syncFeedback, !feedback.isEmpty {
                        Text(feedback).font(.caption).foregroundStyle(LunaColors.secondaryText).lineLimit(2)
                    }
                }
                #else
                Text("在电脑上选好文件夹后，手机扫码连上就会自动同步到这里。").font(.caption).foregroundStyle(LunaColors.secondaryText)
                #endif
            }
        }
    }

    @ViewBuilder
    private func directoryBlock(title: String, subtitle: String, icon: String, tint: Color, paths: [String], addLabel: String, isKnowledge: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            if paths.isEmpty {
                Text("还没选，点下方按钮选一个").font(.caption).foregroundStyle(LunaColors.tertiaryText).padding(.vertical, 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(paths, id: \.self) { path in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill").font(.caption).foregroundStyle(tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(URL(fileURLWithPath: path).lastPathComponent).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                Text(path).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            #if os(macOS)
                            Button { removeDir(path, isKnowledge: isKnowledge) } label: {
                                Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(LunaColors.tertiaryText)
                            }
                            .buttonStyle(.plain).help("移除")
                            #endif
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            #if os(macOS)
            Button { pickDirs(isKnowledge: isKnowledge) } label: {
                Label(addLabel, systemImage: "folder.badge.plus").font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            #endif
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    #if os(macOS)
    private func pickDirs(isKnowledge: Bool) {
        let picked = LunaMacFolderPicker.pickDirectories(
            title: isKnowledge ? "你的知识库在哪？" : "你的项目在哪？",
            message: isKnowledge ? "选好平时记笔记、存资料的文件夹，随时可以再改。" : "选好平时工作的项目文件夹，随时可以再改。"
        )
        guard !picked.isEmpty else { return }
        if isKnowledge {
            configStore.updateWorkspacePaths(knowledgeDirs: configStore.knowledgeDirs + picked, message: "已保存知识库文件夹")
            syncFeedback = "已记下 \(configStore.knowledgeDirs.count) 个知识库文件夹"
        } else {
            configStore.updateWorkspacePaths(projectDirs: configStore.projectDirs + picked, message: "已保存项目文件夹")
            syncFeedback = "已记下 \(configStore.projectDirs.count) 个项目文件夹"
        }
        Task { await syncPathsToRemoteIfConfigured(silent: true) }
    }
    #endif

    private func removeDir(_ path: String, isKnowledge: Bool) {
        if isKnowledge {
            configStore.updateWorkspacePaths(knowledgeDirs: configStore.knowledgeDirs.filter { $0 != path }, message: "已移除知识库文件夹")
        } else {
            configStore.updateWorkspacePaths(projectDirs: configStore.projectDirs.filter { $0 != path }, message: "已移除项目文件夹")
        }
        syncFeedback = "已更新"
        Task { await syncPathsToRemoteIfConfigured(silent: true) }
    }

    private func syncPathsToRemoteIfConfigured(silent: Bool = false) async {
        isSyncingRemote = true; defer { isSyncingRemote = false }
        let res = await LunaRemoteConfigSyncService.shared.pushCurrentConfig(configStore: configStore, summary: "更新常用文件夹")
        if res.ok { syncFeedback = "已同步，手机端会自动更新" }
        else if !silent { syncFeedback = "已保存在电脑上，手机扫码配对时会自动带过去" }
    }
}

// MARK: - 4. 设置页二级页面：常用文件夹

struct LunaWorkspaceDirectoriesPage: View {
    var body: some View {
        ScrollView {
            LunaWorkspaceDirectoriesEditor(showSyncAction: true).padding(16).lunaReadableWidth(780)
        }
        .background(LunaColors.background)
        .navigationTitle("常用文件夹")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 极简高清手机配对二维码弹窗（优先 v3 一次性动态安全码，零 127.0.0.1 死码）

struct LunaPairQRCodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var overrideURL: String = ""
    @State private var includeRelay: Bool = true
    @State private var showAdvanced: Bool = false
    @State private var copiedFeedback: Bool = false
    @State private var v3Ticket: LunaLocalPairingTicket? = nil
    @State private var isLoadingTicket = false
    @State private var isPairedSuccess = false
    @State private var remainingSeconds: Int = 300
    @State private var repairHint: String? = nil

    private var fallbackSummary: LunaPairQRCodeGenerator.PayloadSummary? {
        LunaPairQRCodeGenerator.buildPayload(overrideGatewayURL: overrideURL, includeRelay: includeRelay)
    }

    private var activeQRString: String? {
        if let ticket = v3Ticket { return ticket.qrURL }
        if let summary = fallbackSummary, !summary.isLocalLoopback { return summary.jsonString }
        return nil
    }

    private var activeFingerprint: String {
        v3Ticket?.e2eeFingerprint ?? fallbackSummary?.e2eeFingerprint ?? LunaE2EEIdentityStore.shared.localFingerprint
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if isPairedSuccess {
                        VStack(spacing: 14) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 56))
                                .foregroundStyle(LunaColors.success)
                            Text("已连上你的 iPhone！")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("现在手机和电脑已经建立端到端加密直连。")
                                .font(.subheadline)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(32)
                        .frame(maxWidth: .infinity)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else if let qrString = activeQRString, let cgImage = LunaPairQRCodeGenerator.renderCGImage(from: qrString, dimension: 560) {
                        VStack(spacing: 14) {
                            Image(uiImage: UIImage(cgImage: cgImage)).interpolation(.none).resizable().scaledToFit()
                                .frame(width: 248, height: 248).padding(16)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
                            Text("打开手机上的 Luna，对准下方二维码，3 秒建立加密直连。")
                                .font(.subheadline).foregroundStyle(LunaColors.primaryText).multilineTextAlignment(.center)
                            HStack(spacing: 8) {
                                Circle().fill(LunaColors.success).frame(width: 8, height: 8)
                                Text(v3Ticket != nil ? "等待手机扫码直连…（\(max(1, remainingSeconds)) 秒后自动换新码）" : "等待手机扫码直连…")
                                    .font(.caption).foregroundStyle(LunaColors.secondaryText)
                            }
                            Label("端到端加密 · 安全码 \(activeFingerprint)", systemImage: "lock.shield.fill")
                                .font(.caption2.monospaced()).foregroundStyle(LunaColors.success)
                            if let summary = fallbackSummary, summary.knowledgeCount > 0 || summary.projectCount > 0 {
                                Label("扫码会自动带上你选好的 \(summary.knowledgeCount) 个知识库、\(summary.projectCount) 个项目", systemImage: "folder.fill")
                                    .font(.caption).foregroundStyle(LunaColors.accent)
                            }
                        }
                        .padding(20).frame(maxWidth: .infinity)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                        DisclosureGroup("高级连接", isExpanded: $showAdvanced) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("自定义手机访问地址（一般不用填）").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                TextField("留空自动使用当前网络直连", text: $overrideURL).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                                Toggle("一并同步快速对话线路", isOn: $includeRelay).font(.caption)
                                HStack(spacing: 10) {
                                    Button {
                                        UIPasteboard.general.string = qrString; copiedFeedback = true
                                        Task { try? await Task.sleep(for: .seconds(2)); copiedFeedback = false }
                                    } label: {
                                        Label(copiedFeedback ? "已复制" : "复制配对码备用", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc").font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                    Button { Task { await refreshPairingTicket() } } label: {
                                        Label("刷新二维码", systemImage: "arrow.clockwise").font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(.top, 8)
                        }
                        .font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                        .padding(14).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else if isLoadingTicket {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在生成安全直连二维码…").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(36)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark").font(.system(size: 40)).foregroundStyle(LunaColors.warning)
                            Text("暂时没检测到可供手机直连的网络").font(.headline)
                            Text(repairHint ?? "请确认这台电脑已连上 Wi-Fi，且 Luna 电脑端正在运行。")
                                .font(.caption).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center)
                            Button { Task { await autoRepairAndMint() } } label: {
                                Label("一键修复直连", systemImage: "wand.and.stars").font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent).tint(LunaColors.accent)
                        }
                        .padding(28)
                    }
                }
                .padding(20)
            }
            .background(LunaColors.background)
            .navigationTitle("手机扫码直连")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await startPairingLifecycle() }
        }
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 520)
    }

    private func startPairingLifecycle() async {
        await refreshPairingTicket()
        while !Task.isCancelled && !isPairedSuccess {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !isPairedSuccess else { break }
            if let ticket = v3Ticket {
                let left = Int(ticket.expiresAt.timeIntervalSinceNow)
                remainingSeconds = max(0, left)
                let base = LunaMausBotStore.shared.baseURL.isEmpty ? "http://127.0.0.1:8799" : LunaMausBotStore.shared.baseURL
                if await LunaEndpointRouter.shared.checkLocalPairingRedeemed(localBaseURL: base, pairingId: ticket.pairingId) {
                    LunaHaptics.success()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { isPairedSuccess = true }
                    try? await Task.sleep(for: .milliseconds(900))
                    dismiss()
                    return
                }
                if left <= 5 {
                    await refreshPairingTicket()
                }
            }
        }
    }

    private func refreshPairingTicket() async {
        isLoadingTicket = true; defer { isLoadingTicket = false }
        let base = LunaMausBotStore.shared.baseURL.isEmpty ? "http://127.0.0.1:8799" : LunaMausBotStore.shared.baseURL
        let cleanOverride = overrideURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ticket = await LunaEndpointRouter.shared.mintLocalV3PairingTicket(
            localBaseURL: base,
            overrideRemoteURL: cleanOverride.isEmpty ? nil : cleanOverride,
            includeExtra: includeRelay
        ) {
            v3Ticket = ticket
            remainingSeconds = max(1, Int(ticket.expiresAt.timeIntervalSinceNow))
            repairHint = nil
        }
    }

    private func autoRepairAndMint() async {
        isLoadingTicket = true; defer { isLoadingTicket = false }
        if let found = await LunaEndpointRouter.shared.discoverLocalMacServer(timeoutSeconds: 1.5) {
            AppConfigStore.shared.updateAPI({ api in
                api.mausBotURL = found.baseURL
                if let envId = found.envId, !envId.isEmpty { api.serverEnvironmentId = envId }
            }, message: "已自动连上本机助手")
            LunaMausBotStore.shared.applyConfig(baseURL: found.baseURL, token: nil)
            await refreshPairingTicket()
            if v3Ticket == nil {
                repairHint = "已找到本机助手，但当前未连上局域网 Wi-Fi。连上 Wi-Fi 后再点一次即可。"
            }
        } else {
            repairHint = "本机助手尚未启动，请先在终端运行一键安装命令或启动电脑端。"
        }
    }
}
