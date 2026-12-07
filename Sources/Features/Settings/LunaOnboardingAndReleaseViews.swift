import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. 远程配置更新轻提示条 & 更新公告弹窗 & 版本历史

struct LunaConfigSyncBanner: View {
    var syncService: LunaRemoteConfigSyncService
    var body: some View {
        if let msg = syncService.bannerMessage, !msg.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(.white)
                Text(msg).font(.footnote.weight(.medium)).foregroundStyle(.white).lineLimit(2); Spacer(minLength: 4)
                Button { syncService.dismissBanner() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.85)) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 8, y: 4).padding(.horizontal, 12).padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct LunaAnnouncementSheet: View {
    let announcement: LunaAnnouncement; let onDismiss: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "megaphone.fill").font(.title2).foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(announcement.title).font(.title3.bold())
                            let meta = [announcement.version.isEmpty ? nil : "版本 \(announcement.version)", announcement.publishedAt.isEmpty ? nil : String(announcement.publishedAt.prefix(10))].compactMap { $0 }.joined(separator: " · ")
                            if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(announcement.highlights.enumerated()), id: \.offset) { idx, line in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(idx + 1)").font(.caption.bold()).foregroundStyle(.white).frame(width: 20, height: 20).background(LunaColors.accent, in: Circle())
                                Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if !announcement.actionHint.isEmpty { Label(announcement.actionHint, systemImage: "lightbulb.fill").font(.footnote).foregroundStyle(.secondary) }
                    Button(action: onDismiss) { Text("我知道了").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12) }.buttonStyle(.borderedProminent).tint(LunaColors.accent)
                }.padding(20)
            }.navigationTitle("更新公告").navigationBarTitleDisplayMode(.inline)
        }.lunaAdaptiveSheetFrame(minWidth: 440, minHeight: 340)
    }
}

struct LunaReleaseHistoryView: View {
    private var center = LunaAnnouncementCenter.shared; private let configStore = AppConfigStore.shared
    @State private var didCheckRemote = false

    private var versionStatusBadge: (text: String, tone: LunaTone) {
        if didCheckRemote && !center.isChecking { return ("已是最新", .success) }
        let b = center.currentAppBuild
        return b.count >= 8 ? ("\(b.prefix(4))-\(b.dropFirst(4).prefix(2))-\(b.dropFirst(6).prefix(2))", .neutral) : ("当前版本", .neutral)
    }

    var body: some View {
        List {
            Section("当前版本") {
                HStack(spacing: 12) {
                    LunaBrandMark(size: 48, showGlow: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Luna Agent").font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("v\(center.currentAppVersion)\(center.currentAppBuild.isEmpty ? "" : " (Build \(center.currentAppBuild))")").font(.caption.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer(); LunaStatusBadge(text: versionStatusBadge.text, tone: versionStatusBadge.tone)
                }.padding(.vertical, 4)
                Button { Task { await center.fetchRemoteAnnouncements(api: configStore.config.api, force: true); didCheckRemote = true } } label: {
                    HStack { Label(center.isChecking ? "正在检查更新记录…" : "检查最新更新公告", systemImage: "arrow.clockwise"); Spacer(); if center.isChecking { ProgressView().controlSize(.small) } }
                }.disabled(center.isChecking)
            }
            Section("历史更新记录") {
                ForEach(center.allAnnouncements) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(item.title).font(.subheadline.weight(.semibold)); Spacer(); if !item.version.isEmpty { Text("v\(item.version)").font(.caption).foregroundStyle(.secondary) } }
                        if !item.publishedAt.isEmpty { Text(String(item.publishedAt.prefix(10))).font(.caption2).foregroundStyle(.secondary) }
                        ForEach(item.highlights, id: \.self) { Text("· \($0)").font(.footnote).foregroundStyle(.secondary) }
                    }.padding(.vertical, 4)
                }
            }
        }.lunaReadableWidth(780).navigationTitle("关于与更新公告").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 2. 新用户极简开箱引导

struct LunaOnboardingView: View {
    @ObservedObject var store: LunaStore; var configStore: AppConfigStore; let onOpenQRScanner: (() -> Void)?; let onFinish: () -> Void
    @State private var step = 0; @State private var showAdvancedSetup = false; @State private var mausBotURL = ""; @State private var mausBotToken = ""
    @State private var showQRScanner = false; @State private var isPairingQR = false; @State private var showFileImporter = false
    @State private var statusMessage: String?; @State private var isError = false; @State private var isTesting = false

    @MainActor init(store: LunaStore, configStore: AppConfigStore? = nil, onOpenQRScanner: (() -> Void)? = nil, onFinish: @escaping () -> Void) {
        self.store = store; self.configStore = configStore ?? .shared; self.onOpenQRScanner = onOpenQRScanner; self.onFinish = onFinish
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    #if os(macOS)
                    if step == 0 { macDirectoriesStep } else { macQRAndFinishStep }
                    #else
                    iosSimpleScanView
                    #endif
                    if isPairingQR || isTesting {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在连接，请稍候…").font(.footnote).foregroundStyle(.secondary) }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if let msg = statusMessage, !msg.isEmpty {
                        LunaStatusBanner(icon: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", text: msg, tint: isError ? LunaColors.danger : LunaColors.success)
                    }
                }.padding(20).lunaReadableWidth(680)
            }
            .navigationTitle(onboardingNavTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("先逛逛") { onFinish() } } }
            #if os(iOS)
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    QRScanView(found: { raw in showQRScanner = false; Task { await handleScannedQRCode(raw) } }, manual: { showQRScanner = false; showAdvancedSetup = true })
                        .navigationTitle("扫码连接电脑").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showQRScanner = false } } }
                }
            }
            #endif
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.json]) { res in
                if case .success(let url) = res {
                    if configStore.importFromFile(url) {
                        store.applyImportedConfigFile(configStore.config); loadDraft(); statusMessage = "已读取配置文件，正在连接…"; isError = false
                        Task { await verifyAndEnterIfReady() }
                    } else { statusMessage = "这个文件没能打开，请确认选对了配置文件。"; isError = true }
                }
            }.onAppear(perform: loadDraft)
        }.lunaAdaptiveSheetFrame(minWidth: 500, minHeight: 500)
    }

    private var onboardingNavTitle: String {
        #if os(macOS)
        return step == 0 ? "选一下常用文件夹" : "手机扫码即连"
        #else
        return "开始使用 Luna"
        #endif
    }

    #if os(macOS)
    private var macDirectoriesStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                LunaBrandMark(size: 56, showGlow: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("欢迎使用 Luna").font(.title2.bold()).foregroundStyle(LunaColors.primaryText)
                    Text("先确认常用的知识库和项目文件夹，之后电脑和手机就能一起用。").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).lunaCardSurface(cornerRadius: 18, accentTint: LunaColors.accent)
            LunaWorkspaceDirectoriesEditor(configStore: configStore, showSyncAction: false)
            HStack { Spacer(); Button { step = 1 } label: { Label("下一步，连接手机", systemImage: "qrcode").font(.subheadline.weight(.semibold)).padding(.horizontal, 8) }.buttonStyle(.borderedProminent).tint(LunaColors.accent) }.padding(.top, 4)
        }
    }

    private var macQRAndFinishStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let qrSummary = LunaPairQRCodeGenerator.buildPayload(), let qrCG = LunaPairQRCodeGenerator.renderCGImage(from: qrSummary.jsonString, dimension: 440) {
                VStack(spacing: 12) {
                    Image(uiImage: UIImage(cgImage: qrCG)).interpolation(.none).resizable().scaledToFit().frame(width: 210, height: 210).padding(12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                    Text("打开手机上的 Luna，点「扫码连接电脑」对准这里，扫完就能直接聊天。").font(.subheadline).foregroundStyle(LunaColors.primaryText).multilineTextAlignment(.center)
                }.padding(18).frame(maxWidth: .infinity).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("还差一步：填上你的服务地址和口令").font(.subheadline.weight(.semibold))
                    TextField("服务地址", text: $mausBotURL).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    SecureField("连接口令", text: $mausBotToken).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    Button { Task { await saveManualAndVerify() } } label: { Text("连接并生成手机二维码").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(LunaColors.accent).disabled(mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)
                }.padding(16).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            advancedFoldout
            HStack {
                Button("返回改文件夹") { step = 0 }.buttonStyle(.bordered); Spacer()
                Button("开始聊天") { Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }; store.selectedTab = .inbox; onFinish() }.buttonStyle(.borderedProminent).tint(LunaColors.accent)
            }.padding(.top, 4)
        }
    }
    #endif

    private var iosSimpleScanView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                LunaBrandMark(size: 72, showGlow: true)
                Text("Luna Agent").font(.title2.bold()).foregroundStyle(LunaColors.primaryText)
                Text("扫一下电脑上的二维码，就能在手机上和助手直接聊天。").font(.subheadline).foregroundStyle(LunaColors.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 12)
            }.padding(.top, 12)
            VStack(spacing: 12) {
                Button { if let ext = onOpenQRScanner { ext() } else { showQRScanner = true } } label: {
                    Label("扫码连接电脑", systemImage: "qrcode.viewfinder").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                }.buttonStyle(.borderedProminent).tint(LunaColors.accent).disabled(isPairingQR)
                Button { LunaOnboardingState.shared.markCompleted(); store.selectedTab = .results; onFinish() } label: {
                    Text("先看看本地健康助理").font(.subheadline).foregroundStyle(LunaColors.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.plain)
            }
            advancedFoldout
        }
    }

    private var advancedFoldout: some View {
        DisclosureGroup("高级选项（手动填写或导入）", isExpanded: $showAdvancedSetup) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("服务地址", text: $mausBotURL).textFieldStyle(.roundedBorder).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("连接口令", text: $mausBotToken).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack(spacing: 10) {
                    Button("导入配置文件") { showFileImporter = true }.buttonStyle(.bordered); Spacer()
                    Button("保存并连接") { Task { await saveManualAndVerify() } }.buttonStyle(.borderedProminent).disabled(mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)
                }
            }.padding(.top, 8)
        }.font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).padding(12).background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func handleScannedQRCode(_ raw: String) async {
        isPairingQR = true; statusMessage = nil
        let res = await store.applyUnifiedPairQRCode(raw); isPairingQR = false; loadDraft()
        statusMessage = res.message; isError = !res.ok; if res.ok { onFinish() }
    }

    private func loadDraft() {
        let api = configStore.config.api
        mausBotURL = api.mausBotURL; mausBotToken = api.mausBotToken.isEmpty ? (LunaKeychain.loadMausBotToken() ?? "") : api.mausBotToken
    }

    private func saveManualAndVerify() async {
        var api = configStore.config.api; api.mausBotURL = mausBotURL; api.mausBotToken = mausBotToken; api.normalize()
        store.saveUnifiedAPIConfig(api); await verifyAndEnterIfReady()
    }

    private func verifyAndEnterIfReady() async {
        isTesting = true; defer { isTesting = false }
        let api = configStore.config.api, tok = api.mausBotToken.isEmpty ? (LunaKeychain.loadMausBotToken() ?? "") : api.mausBotToken
        if (await LunaMausBotStore.shared.testConnection(baseURL: api.mausBotURL, token: tok)).ok {
            await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
            statusMessage = "已连上！现在可以直接聊天了。"; isError = false
            #if os(iOS)
            store.selectedTab = .inbox; onFinish()
            #endif
        } else { statusMessage = "暂时没连上，请检查地址和口令是否正确后重试。"; isError = true }
    }
}
