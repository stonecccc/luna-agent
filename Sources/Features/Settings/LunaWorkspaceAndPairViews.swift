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

    // 二维码为纯黑白低分辨率网格，使用轻量软件渲染 + NSCache 缓存同一 CGImage 引用，
    // 避免 SwiftUI 倒计时/动效重绘时反复触发 Metal waitUntilCompleted 与 SwiftUI.prepare-image 纹理重建导致高 CPU。
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: true])
    private static let qrImageCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.name = "com.lunaagent.qr-cgimage-cache"
        cache.countLimit = 8
        return cache
    }()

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
        let apiCfg = cfgStore.config.api
        if !apiCfg.serverEnvironmentId.isEmpty { dict["envId"] = apiCfg.serverEnvironmentId }
        if !apiCfg.directConnectServerId.isEmpty { dict["serverId"] = apiCfg.directConnectServerId }
        if let validFP = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(apiCfg.directConnectCertFingerprint) {
            dict["certFp"] = validFP
        }
        let nonLoopbackEndpoints: [[String: Any]] = apiCfg.mausBotEndpoints.compactMap { ep in
            let clean = APIClient.trimBaseURL(ep.url)
            guard !clean.isEmpty, !LunaAPIConfig.isLoopbackURL(clean) else { return nil }
            var item: [String: Any] = ["kind": ep.kind.rawValue, "url": clean, "p": ep.priority]
            let pairKind = LunaPairEndpointKind(rawValue: ep.kind.rawValue) ?? .publicEndpoint
            if LunaPairPayloadParser.requiresDirectTLSPinning(urlString: clean, kind: pairKind),
               let fp = LunaSPKIFingerprintVerifier.normalizedValidFingerprint(ep.certFingerprint),
               fp != apiCfg.directConnectCertFingerprint.lowercased() {
                item["fp"] = fp
            }
            return item
        }
        if !nonLoopbackEndpoints.isEmpty { dict["endpoints"] = nonLoopbackEndpoints }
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
        let cacheKey = "\(Int(dimension.rounded()))|\(content)" as NSString
        if let cached = qrImageCache.object(forKey: cacheKey) {
            return cached
        }
        guard let data = content.data(using: .utf8), let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = max(1, floor(dimension / max(extent.width, extent.height)))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let image = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        qrImageCache.setObject(image, forKey: cacheKey)
        return image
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
    var preferredLocalBaseURL: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var overrideURL: String = ""
    @State private var includeRelay: Bool = true
    @State private var showAdvanced: Bool = false
    @State private var copiedFeedback: Bool = false
    @State private var v3Ticket: LunaLocalPairingTicket? = nil
    @State private var isLoadingTicket = true
    @State private var isPairedSuccess = false
    @State private var remainingSeconds: Int = 300
    @State private var repairHint: String? = nil
    @State private var repairedLocalBaseURL: String? = nil

    private var effectiveLocalBaseURL: String {
        if let repaired = repairedLocalBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !repaired.isEmpty {
            return repaired
        }
        if let preferred = preferredLocalBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty {
            return preferred
        }
        let current = LunaMausBotStore.shared.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return current.isEmpty ? "http://127.0.0.1:8799" : current
    }

    private var fallbackSummary: LunaPairQRCodeGenerator.PayloadSummary? {
        LunaPairQRCodeGenerator.buildPayload(overrideGatewayURL: overrideURL, includeRelay: includeRelay)
    }

    private var activeQRString: String? {
        if let ticket = v3Ticket { return ticket.qrURL }
        if isLoadingTicket { return nil }
        if let summary = fallbackSummary, !summary.isLocalLoopback { return summary.jsonString }
        return nil
    }

    private var activeFingerprint: String {
        v3Ticket?.e2eeFingerprint ?? fallbackSummary?.e2eeFingerprint ?? LunaE2EEIdentityStore.shared.localFingerprint
    }

    /// 仅放行 5 分钟一次性 v3 票据（LUNA-KEY-3），绝不把包含永久凭据的 v2 静态载荷编码成可复制连接密钥
    private var activeConnectionKey: String? {
        guard let ticket = v3Ticket else { return nil }
        return LunaPairPayloadParser.makeConnectionKey(from: ticket.qrURL)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if isPairedSuccess {
                        VStack(spacing: 14) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.largeTitle)
                                .foregroundStyle(LunaColors.success)
                            Text("已连上你的手机 / iPad！")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("现在手机 / iPad 和电脑已经建立端到端加密直连。")
                                .font(LunaTypography.cardBody)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(32)
                        .frame(maxWidth: .infinity)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else if isLoadingTicket && v3Ticket == nil {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在生成 5 分钟一次性安全二维码与连接密钥…").font(LunaTypography.cardBody).foregroundStyle(LunaColors.secondaryText)
                        }
                        .padding(36)
                    } else if let qrString = activeQRString, let cgImage = LunaPairQRCodeGenerator.renderCGImage(from: qrString, dimension: 560) {
                        #if os(macOS)
                        HStack(alignment: .top, spacing: 16) {
                            qrCodePanel(cgImage: cgImage)
                                .frame(maxWidth: .infinity)
                            connectionKeyPanel(connectionKey: activeConnectionKey)
                                .frame(width: 248)
                        }
                        #else
                        VStack(spacing: 14) {
                            qrCodePanel(cgImage: cgImage)
                            connectionKeyPanel(connectionKey: activeConnectionKey)
                        }
                        #endif

                        DisclosureGroup("高级连接", isExpanded: $showAdvanced) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("自定义手机访问地址（一般不用填）").font(.caption).foregroundStyle(LunaColors.secondaryText)
                                TextField("留空自动使用当前网络直连", text: $overrideURL).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                                HStack(spacing: 10) {
                                    Button { Task { await refreshPairingTicket() } } label: {
                                        Label("刷新二维码与密钥", systemImage: "arrow.clockwise").font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(.top, 8)
                        }
                        .font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                        .padding(12)
                        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(LunaColors.warning)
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
            #if !os(macOS)
            .background(LunaColors.background)
            #endif
            .navigationTitle("手机扫码或密钥直连")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await startPairingLifecycle() }
        }
        #if os(macOS)
        .lunaAdaptiveSheetFrame(minWidth: 620, minHeight: 460)
        #else
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 540)
        #endif
    }

    @ViewBuilder
    private func qrCodePanel(cgImage: CGImage) -> some View {
        let knowledgeCount = AppConfigStore.shared.knowledgeDirs.count
        let projectCount = AppConfigStore.shared.projectDirs.count
        VStack(spacing: 12) {
            if knowledgeCount > 0 || projectCount > 0 {
                Label("会自动带上 \(knowledgeCount) 个知识库、\(projectCount) 个项目文件夹", systemImage: "folder.fill")
                    .font(LunaTypography.meta).foregroundStyle(LunaColors.accent)
            }
            Image(decorative: cgImage, scale: 1.0).interpolation(.none).resizable().scaledToFit()
                .frame(width: 210, height: 210).padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
            Text("打开手机或 iPad 上的 Luna Agent 扫一扫，3 秒建立加密直连。")
                .font(LunaTypography.cardBody).foregroundStyle(LunaColors.primaryText).multilineTextAlignment(.center)
            HStack(spacing: 6) {
                Circle().fill(LunaColors.success).frame(width: 7, height: 7)
                Text(v3Ticket != nil ? "等待连接…（\(max(1, remainingSeconds)) 秒后自动换新）" : "等待手机 / iPad 连接…")
                    .font(LunaTypography.meta).foregroundStyle(LunaColors.secondaryText)
            }
            Label("端到端加密 · 安全码 \(activeFingerprint)", systemImage: "lock.shield.fill")
                .font(LunaTypography.metaMedium.monospaced()).foregroundStyle(LunaColors.success)
        }
        .padding(16).frame(maxWidth: .infinity)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
    }

    @ViewBuilder
    private func connectionKeyPanel(connectionKey: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "key.horizontal.fill")
                    .font(LunaTypography.sectionTitle)
                    .foregroundStyle(connectionKey != nil ? LunaColors.accent : LunaColors.warning)
                Text("连接密钥（一次性配对口令）")
                    .font(LunaTypography.sectionTitle)
                    .foregroundStyle(LunaColors.primaryText)
            }

            if let connectionKey {
                Text("5 分钟内有效，不方便扫码时复制到手机「设置 → 粘贴连接密钥」即可安全直连。")
                    .font(LunaTypography.cardBody)
                    .foregroundStyle(LunaColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(connectionKey)
                    .font(LunaTypography.meta.monospaced())
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
                    .accessibilityIdentifier("pair.connectionKeyValue")

                Button {
                    LunaClipboard.copy(connectionKey)
                    LunaHaptics.success()
                    copiedFeedback = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "已复制安全密钥" : "一键复制连接密钥", systemImage: copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(copiedFeedback ? LunaColors.success : LunaColors.accent)
                .disabled(isLoadingTicket)
                .accessibilityIdentifier("pair.copyConnectionKey")

                Button {
                    Task { await refreshPairingTicket() }
                } label: {
                    Label("换一组新码与密钥", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingTicket)
            } else {
                Text("暂未生成 5 分钟一次性动态密钥。为保护你的永久账号凭据，已禁止复制静态密钥，请先刷新或一键修复直连。")
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task { await refreshPairingTicket() }
                } label: {
                    Label("刷新一次性动态密钥", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(LunaColors.accent)
                .disabled(isLoadingTicket)

                Button {
                    Task { await autoRepairAndMint() }
                } label: {
                    Label("一键修复直连", systemImage: "wand.and.stars")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingTicket)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.5))
    }

    private func startPairingLifecycle() async {
        await refreshPairingTicket()
        while !Task.isCancelled && !isPairedSuccess {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !isPairedSuccess else { break }
            if let ticket = v3Ticket {
                let left = Int(ticket.expiresAt.timeIntervalSinceNow)
                remainingSeconds = max(0, left)
                let base = effectiveLocalBaseURL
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
        let base = effectiveLocalBaseURL
        let cleanOverride = overrideURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ticket = await LunaEndpointRouter.shared.mintLocalV3PairingTicket(
            localBaseURL: base,
            overrideRemoteURL: cleanOverride.isEmpty ? nil : cleanOverride,
            includeExtra: includeRelay
        ) {
            v3Ticket = ticket
            remainingSeconds = max(1, Int(ticket.expiresAt.timeIntervalSinceNow))
            repairHint = nil
        } else {
            v3Ticket = nil
            repairHint = LunaEndpointRouter.shared.lastPairingMintFailureHint
        }
    }

    private func autoRepairAndMint() async {
        isLoadingTicket = true; defer { isLoadingTicket = false }
        if let found = await LunaEndpointRouter.shared.discoverLocalMacServer(timeoutSeconds: 1.5) {
            repairedLocalBaseURL = found.baseURL
            LunaDirectTLSPinningStore.shared.replacePins(from: [])
            AppConfigStore.shared.updateAPI({ api in
                api.resetForLocalHost(baseURL: found.baseURL, envId: found.envId)
            }, message: "已自动连上本机助手")
            LunaMausBotStore.shared.applyConfig(baseURL: found.baseURL, token: nil, clearToken: true)
            await refreshPairingTicket()
            if v3Ticket == nil {
                repairHint = LunaEndpointRouter.shared.lastPairingMintFailureHint
                    ?? "已找到本机助手，但当前未检测到可供其他设备访问的局域网或远程入口。"
            }
        } else {
            repairHint = "本机助手尚未启动，请先在终端运行一键安装命令或启动电脑端。"
        }
    }
}

// MARK: - 6. 手机 / iPad 粘贴连接密钥一键直连弹窗

struct LunaPastePairKeySheet: View {
    @Environment(LunaStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onSwitchToScan: (() -> Void)? = nil
    var onConnected: (() -> Void)? = nil

    @State private var rawKeyText: String = ""
    @State private var isConnecting = false
    @State private var errorMessage: String? = nil
    @State private var clipboardHint: String? = nil
    @FocusState private var isInputFocused: Bool

    private var trimmedInput: String {
        rawKeyText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isParsedValid: Bool {
        !trimmedInput.isEmpty && LunaPairPayloadParser.parse(raw: trimmedInput) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let clip = clipboardHint, !clip.isEmpty {
                        Button {
                            rawKeyText = clip
                            errorMessage = nil
                            Task { await connectNow() }
                        } label: {
                            Label("检测到剪贴板里的连接密钥，点这里一键直连", systemImage: "doc.on.clipboard.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                        }
                        .disabled(isConnecting)
                        .accessibilityIdentifier("pair.pasteKey.clipboardOneTap")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("连接密钥")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            Button {
                                if let str = LunaClipboard.readString()?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                                    rawKeyText = str
                                    errorMessage = nil
                                } else {
                                    errorMessage = "剪贴板里暂时没有内容，请先在电脑端点击「一键复制连接密钥」。"
                                }
                            } label: {
                                Label("粘贴", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        TextEditor(text: $rawKeyText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 110, maxHeight: 160)
                            .padding(8)
                            .background(LunaColors.surfacePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isParsedValid ? LunaColors.success.opacity(0.6) : LunaColors.separator, lineWidth: 0.8)
                            )
                            .focused($isInputFocused)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .accessibilityIdentifier("pair.pasteKey.input")

                        if isParsedValid {
                            Label("已识别有效连接密钥，点下方按钮立即连接", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(LunaColors.success)
                        }
                    }
                    .padding(.vertical, 4)

                    if let errorMessage, !errorMessage.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(LunaColors.danger)
                            HStack(spacing: 10) {
                                Button("重试连接") {
                                    Task { await connectNow() }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                if let onSwitchToScan {
                                    Button("改用扫码配对") {
                                        dismiss()
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .milliseconds(250))
                                            onSwitchToScan()
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("用主控电脑生成的连接密钥配对")
                } footer: {
                    #if os(macOS)
                    Text("在主控电脑打开「设置 → 一键复制密钥」，粘贴到这里即可立即连上该主控电脑。")
                    #else
                    Text("在电脑端打开「设置 → 显示二维码与连接密钥」，点击「一键复制连接密钥」发到手机后粘贴即可。")
                    #endif
                }

                Section {
                    Button {
                        Task { await connectNow() }
                    } label: {
                        HStack {
                            Spacer()
                            if isConnecting {
                                ProgressView().controlSize(.small)
                                Text("正在建立加密直连…")
                            } else {
                                Image(systemName: "bolt.shield.fill")
                                #if os(macOS)
                                Text("立即连上主控电脑")
                                #else
                                Text("立即连接电脑")
                                #endif
                            }
                            Spacer()
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .disabled(trimmedInput.isEmpty || isConnecting)
                    .accessibilityIdentifier("pair.pasteKey.connectButton")

                    if let onSwitchToScan {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250))
                                onSwitchToScan()
                            }
                        } label: {
                            Label("电脑就在旁边？改为扫码配对", systemImage: "qrcode.viewfinder")
                                .font(.subheadline)
                        }
                    }
                }
            }
            .navigationTitle("粘贴连接密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if let clip = LunaClipboard.readString()?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !clip.isEmpty,
                   LunaPairPayloadParser.parse(raw: clip) != nil {
                    clipboardHint = clip
                }
            }
        }
        .lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 420)
    }

    private func connectNow() async {
        let candidate = trimmedInput
        guard !candidate.isEmpty else { return }
        guard LunaPairPayloadParser.parse(raw: candidate) != nil else {
            errorMessage = "这串内容不是有效的连接密钥。请回到电脑端重新点「一键复制连接密钥」后再粘贴。"
            return
        }
        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }
        let res = await store.applyUnifiedPairQRCodeDetailed(candidate)
        if res.ok {
            LunaHaptics.success()
            onConnected?()
            dismiss()
        } else {
            LunaHaptics.error()
            errorMessage = res.message.isEmpty ? "没连上电脑，请确认电脑端正在运行且网络畅通后重试。" : res.message
        }
    }
}
