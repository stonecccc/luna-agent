import SwiftUI
import UniformTypeIdentifiers
#if canImport(PhotosUI)
import PhotosUI
#endif
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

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
    private var center = LunaAnnouncementCenter.shared

    var body: some View {
        List {
            Section("当前版本") {
                HStack(spacing: 12) {
                    LunaBrandMark(size: 48, showGlow: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Luna Agent").font(.headline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                        Text("v\(center.currentAppVersion)").font(.caption.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer()
                    LunaStatusBadge(text: "当前版本", tone: .neutral)
                }.padding(.vertical, 4)
            }
            Section("更新记录") {
                ForEach(center.allAnnouncements) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(item.title).font(.subheadline.weight(.semibold)); Spacer(); if !item.version.isEmpty { Text("v\(item.version)").font(.caption).foregroundStyle(.secondary) } }
                        if !item.publishedAt.isEmpty { Text(String(item.publishedAt.prefix(10))).font(.caption2).foregroundStyle(.secondary) }
                        ForEach(item.highlights, id: \.self) { Text("· \($0)").font(.footnote).foregroundStyle(.secondary) }
                    }.padding(.vertical, 4)
                }
            }
        }.lunaReadableWidth(780).navigationTitle("关于与版本").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 2. 公共组件：人话退路卡、1 步发安装口令卡、全站统一未连接空态卡

enum LunaInstallCommandConstants {
    static let macOneLiner = "curl -fsSL https://raw.githubusercontent.com/stonecccc/luna-agent/main/Scripts/install-mac.sh | sh"
}

struct LunaFriendlyErrorCard: View {
    let error: LunaUserFacingError
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(LunaColors.warning)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(error.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(error.detail)
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Button(action: onPrimary) {
                    Text(error.primaryButtonTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onSecondary) {
                    Text(error.secondaryButtonTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(LunaColors.tertiaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(LunaColors.warning.opacity(0.28), lineWidth: 1))
    }
}

struct LunaMacInstallCommandSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("在电脑上装好只需 30 秒")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text("把这行口令发给你的 Mac，在电脑打开「终端」粘贴回车，屏幕就会自动弹出二维码。")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(LunaInstallCommandConstants.macOneLiner)
                    .font(.caption.monospaced())
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .textSelection(.enabled)

                VStack(spacing: 10) {
                    ShareLink(item: LunaInstallCommandConstants.macOneLiner) {
                        Label("隔空投送 / 发给我的电脑", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        LunaAppServices.shared.copyToClipboard(LunaInstallCommandConstants.macOneLiner, successHaptic: true)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    } label: {
                        Label(copied ? "已复制" : "复制安装口令", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("安装电脑端")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        #if os(iOS)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #else
        .lunaAdaptiveSheetFrame(minWidth: 460, minHeight: 340)
        #endif
    }
}

/// 全 App 未连接空态统一组件（智能助理 / 看板 / 工作台共用，唯一主按钮「扫码直连电脑」）
struct LunaUnpairedHeroCard: View {
    let title: String
    let subtitle: String
    var showAdvancedEntry: Bool = false
    var onPrimaryScan: (() -> Void)? = nil
    var onOpenAdvanced: (() -> Void)? = nil

    @State private var showMacGuide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                LunaBrandMark(size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
                    Text(subtitle).font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                if let onPrimaryScan { onPrimaryScan() } else { LunaOnboardingState.shared.reopen() }
            } label: {
                let buttonTitle: String = {
                    #if os(macOS)
                    return "连接主控电脑"
                    #else
                    return "扫码直连电脑"
                    #endif
                }()
                let buttonIcon: String = {
                    #if os(macOS)
                    return "link.circle.fill"
                    #else
                    return "qrcode.viewfinder"
                    #endif
                }()
                Label(buttonTitle, systemImage: buttonIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 14) {
                Button { showMacGuide = true } label: {
                    Text("电脑还没装？").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                }
                .buttonStyle(.plain)

                if showAdvancedEntry, let onOpenAdvanced {
                    Text("·").font(.caption).foregroundStyle(LunaColors.tertiaryText)
                    Button(action: onOpenAdvanced) {
                        Text("高级连接").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .sheet(isPresented: $showMacGuide) { LunaMacInstallCommandSheet() }
    }
}

// MARK: - 3. 新用户极简开箱引导（Mac 自动亮码 · iOS 首屏即扫码直连）

struct LunaOnboardingView: View {
    var store: LunaStore
    var configStore: AppConfigStore
    let onOpenQRScanner: (() -> Void)?
    let onFinish: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var deploymentMode: LunaDeploymentMode = .officialRelay
    @State private var showAdvancedSetup = false
    @State private var showMacGuideSheet = false
    @State private var mausBotURL = ""
    @State private var mausBotToken = ""
    @State private var privateRelayURL = ""
    @State private var showFileImporter = false
    @State private var isTesting = false
    @State private var activeError: LunaUserFacingError? = nil
    @State private var statusBanner: String? = nil

    // iOS 内嵌扫码状态
    @State private var isTorchOn = false
    @State private var scanPhase: ScanPhase = .idle
    @State private var recognizedHostName: String? = nil
    @State private var pairedFingerprint: String? = nil
    @State private var lastRawQRCode: String? = nil
    @State private var clipboardPairCode: String? = nil
    #if os(iOS)
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var showPhotoPicker = false
    #endif

    // macOS 自动探测与主控/远端客户端引导状态
    #if os(macOS)
    @State private var macDiscoveryState: LunaMacOnboardingMode = .probing
    @State private var macTicket: LunaLocalPairingTicket? = nil
    @State private var macRemainingSeconds: Int = 300
    @State private var macCopiedCommand = false
    @State private var macPairedSuccess = false
    @State private var macPairedViaRemoteKey = false
    @State private var macBreath = false
    @State private var showMacLocalHostFoldout = false
    @State private var macRemoteKeyInput = ""
    @State private var macIsConnectingRemoteKey = false
    @State private var macRemoteConnectError: String? = nil
    #endif

    private enum ScanPhase: Equatable {
        case idle
        case recognized
        case handshaking
        case succeeded
        case failed
    }

    @MainActor init(store: LunaStore, configStore: AppConfigStore? = nil, onOpenQRScanner: (() -> Void)? = nil, onFinish: @escaping () -> Void) {
        self.store = store; self.configStore = configStore ?? .shared; self.onOpenQRScanner = onOpenQRScanner; self.onFinish = onFinish
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    #if os(macOS)
                    macZeroFrictionView
                    #else
                    iosDirectScanView
                    #endif
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .lunaReadableWidth(640)
            }
            .background(LunaColors.background)
            #if os(macOS)
            .navigationTitle("Luna Agent")
            #else
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isTorchOn.toggle() } label: {
                        Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isTorchOn ? LunaColors.accent : LunaColors.primaryText)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("手电筒")
                }
            }
            #endif
            .sheet(isPresented: $showMacGuideSheet) { LunaMacInstallCommandSheet() }
            #if os(iOS)
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let raw = LunaPhotoQRCodeDetector.detectQRCode(in: data) {
                        await handleScannedQRCode(raw)
                    } else {
                        activeError = LunaErrorCatalog.error(for: .unrecognizedQR)
                        scanPhase = .failed
                    }
                    selectedPhotoItem = nil
                }
            }
            #endif
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.json]) { res in
                if case .success(let url) = res {
                    if configStore.importFromFile(url) {
                        store.applyImportedConfigFile(configStore.config)
                        loadDraft()
                        statusBanner = "已读取配置文件，正在直连…"
                        activeError = nil
                        Task { await verifyAndEnterIfReady() }
                    } else {
                        activeError = LunaErrorCatalog.error(for: .unrecognizedQR)
                    }
                }
            }
            .onAppear {
                loadDraft()
                checkClipboardForPairCode()
            }
            #if os(macOS)
            .task { await runMacAutoDiscoveryLifecycle() }
            #endif
        }
        .lunaAdaptiveSheetFrame(minWidth: 520, minHeight: 560)
    }

    // MARK: - macOS 首次打开：自动识别主控机亮码 / 非主控机首屏粘贴连接密钥连远端

    #if os(macOS)
    private var macFormattedCountdown: String {
        let sec = max(1, macRemainingSeconds)
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }

    private var macTrimmedRemoteKey: String {
        macRemoteKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var macIsRemoteKeyValid: Bool {
        !macTrimmedRemoteKey.isEmpty && LunaPairPayloadParser.parse(raw: macTrimmedRemoteKey) != nil
    }

    private var macHeaderTitle: String {
        switch macDiscoveryState {
        case .localHostReady:
            return "手机扫一扫，3 秒连上这台电脑"
        case .probing:
            return "连接你的主控电脑"
        case .remoteClient:
            return "连上你的主控电脑"
        }
    }

    private var macHeaderSubtitle: String {
        switch macDiscoveryState {
        case .localHostReady:
            return "连上后，手机、iPad 和电脑的对话与任务实时同步"
        case .probing:
            return "正在自动检测这台电脑的连接方式…"
        case .remoteClient:
            return "粘贴主控电脑的连接密钥，3 秒同步全部对话与任务"
        }
    }

    private var macZeroFrictionView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                LunaBrandMark(size: 56, showGlow: true)
                Text(macHeaderTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(LunaColors.primaryText)
                Text(macHeaderSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(LunaColors.secondaryText)
            }
            .padding(.top, 8)

            if macPairedSuccess {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(LunaColors.success)
                    Text(macPairedViaRemoteKey ? (recognizedHostName.map { "已连上「\($0)」！" } ?? "已连上你的主控电脑！") : "已连上你的手机 / iPad！")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text("正在为你打开主会话…")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(36)
                .frame(maxWidth: .infinity)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .transition(.scale.combined(with: .opacity))
            } else if macDiscoveryState == .probing {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在检测这台电脑是否运行着助手服务…")
                        .font(.subheadline)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(40)
                .frame(maxWidth: .infinity)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if macDiscoveryState == .localHostReady, let ticket = macTicket, let qrCG = LunaPairQRCodeGenerator.renderCGImage(from: ticket.qrURL, dimension: 560) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(spacing: 12) {
                        Image(decorative: qrCG, scale: 1.0)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 240, height: 240)
                            .padding(20)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: .black.opacity(0.10), radius: 10, y: 4)

                        HStack(spacing: 7) {
                            Circle()
                                .fill(LunaColors.success)
                                .frame(width: 8, height: 8)
                                .scaleEffect(macBreath ? 1.25 : 0.85)
                                .opacity(macBreath ? 1.0 : 0.45)
                                .onAppear {
                                    withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { macBreath = true }
                                }
                            Text("等待扫码…（\(macFormattedCountdown) 换新）")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }

                        Label("已加密 · 安全码 \(ticket.e2eeFingerprint)", systemImage: "lock.shield.fill")
                            .font(.caption2.monospaced())
                            .foregroundStyle(LunaColors.success)
                    }

                    Divider().frame(height: 220)

                    VStack(alignment: .leading, spacing: 18) {
                        Text("只需 3 步，马上连通")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)

                        macGuideStepRow(number: "1", text: "打开手机或 iPad 上的 Luna Agent")
                        macGuideStepRow(number: "2", text: "点首页「扫一扫」对准左侧二维码")
                        macGuideStepRow(number: "3", text: "滴一声立即连通，无需填任何地址和密码")
                    }
                    .frame(maxWidth: 240, alignment: .leading)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "key.horizontal.fill")
                            .font(.title2)
                            .foregroundStyle(LunaColors.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("连上我的主控电脑（粘贴连接密钥）")
                                .font(.headline)
                                .foregroundStyle(LunaColors.primaryText)
                            Text("在主控电脑打开「设置 → 一键复制密钥」，粘贴到下方即可立即连上。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                        }
                    }

                    if let clip = clipboardPairCode, !clip.isEmpty, macTrimmedRemoteKey.isEmpty {
                        Button {
                            macRemoteKeyInput = clip
                            macRemoteConnectError = nil
                            Task { await connectMacRemoteKey(clip) }
                        } label: {
                            Label("检测到剪贴板里的连接密钥，点此一键连接", systemImage: "doc.on.clipboard.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(LunaColors.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(macIsConnectingRemoteKey)
                        .accessibilityIdentifier("onboarding.macRemoteKey.clipboardOneTap")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("连接密钥或配对链接")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            Button {
                                if let clip = LunaClipboard.readString()?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                    macRemoteKeyInput = clip
                                    macRemoteConnectError = nil
                                } else {
                                    macRemoteConnectError = "剪贴板里暂时没有内容，请先在主控电脑点「一键复制密钥」。"
                                }
                            } label: {
                                Label("粘贴", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(macIsConnectingRemoteKey)
                            .accessibilityIdentifier("onboarding.macRemoteKey.pasteButton")
                        }

                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $macRemoteKeyInput)
                                .font(.system(.caption, design: .monospaced))
                                .frame(minHeight: 88, maxHeight: 124)
                                .padding(8)
                                .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(macIsRemoteKeyValid ? LunaColors.success.opacity(0.65) : LunaColors.separator, lineWidth: 1)
                                )
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("onboarding.macRemoteKey.input")

                            if macRemoteKeyInput.isEmpty {
                                Text("粘贴从主控电脑复制的连接密钥或配对链接…")
                                    .font(.caption)
                                    .foregroundStyle(LunaColors.tertiaryText)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 14)
                                    .allowsHitTesting(false)
                            }
                        }

                        if macIsRemoteKeyValid {
                            Label("已识别有效连接密钥，点下方按钮立即连上主控电脑", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(LunaColors.success)
                        }
                    }

                    if let err = macRemoteConnectError, !err.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(LunaColors.warning)
                                .padding(.top, 2)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(LunaColors.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button("重试") {
                                Task { await connectMacRemoteKey(macRemoteKeyInput) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(macTrimmedRemoteKey.isEmpty || macIsConnectingRemoteKey)
                        }
                        .padding(10)
                        .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        Task { await connectMacRemoteKey(macRemoteKeyInput) }
                    } label: {
                        HStack(spacing: 8) {
                            if macIsConnectingRemoteKey {
                                ProgressView().controlSize(.small)
                                Text("正在建立加密直连…")
                            } else {
                                Image(systemName: "bolt.shield.fill")
                                Text("连上我的主控电脑")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LunaColors.accent)
                    .controlSize(.large)
                    .disabled(macTrimmedRemoteKey.isEmpty || macIsConnectingRemoteKey)
                    .accessibilityIdentifier("onboarding.macRemoteKey.connectButton")

                    DisclosureGroup("这台电脑就是主控机？（重新检测本机 / 查看安装口令）", isExpanded: $showMacLocalHostFoldout) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("如果你想在这台 Mac 上直接运行助手服务，请先启动或安装本机助手，完成后点下方重新检测。")
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 10) {
                                Button {
                                    macDiscoveryState = .probing
                                    Task { await probeAndMintMacTicket() }
                                } label: {
                                    Label("重新检测本机助手", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    LunaAppServices.shared.copyToClipboard(LunaInstallCommandConstants.macOneLiner, successHaptic: true)
                                    macCopiedCommand = true
                                    Task { try? await Task.sleep(for: .seconds(2)); macCopiedCommand = false }
                                } label: {
                                    Label(macCopiedCommand ? "已复制安装口令" : "复制安装口令", systemImage: macCopiedCommand ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            Text(LunaInstallCommandConstants.macOneLiner)
                                .font(.caption.monospaced())
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .textSelection(.enabled)
                        }
                        .padding(.top, 8)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            Button {
                Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                store.selectedTab = .inbox
                onFinish()
            } label: {
                Text("先在电脑上直接使用，稍后再连")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(LunaColors.secondaryBackground, in: Capsule())
            }
            .buttonStyle(.plain)

            advancedFoldout
        }
    }

    private func connectMacRemoteKey(_ raw: String) async {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        guard LunaPairPayloadParser.parse(raw: candidate) != nil else {
            macRemoteConnectError = "这串内容不是有效的连接密钥。请回到主控电脑点「一键复制密钥」后再粘贴。"
            return
        }
        macIsConnectingRemoteKey = true
        macRemoteConnectError = nil
        activeError = nil
        defer { macIsConnectingRemoteKey = false }

        let outcome = await store.applyUnifiedPairQRCodeDetailed(candidate) { stage in
            Task { @MainActor in
                if case .recognized(let host) = stage {
                    recognizedHostName = host
                }
            }
        }
        loadDraft()
        if outcome.ok {
            LunaHaptics.success()
            if let host = outcome.hostName, !host.isEmpty {
                recognizedHostName = host
            }
            macPairedViaRemoteKey = true
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                macPairedSuccess = true
            }
            try? await Task.sleep(for: .milliseconds(700))
            store.selectedTab = .inbox
            onFinish()
        } else {
            LunaHaptics.error()
            macRemoteConnectError = outcome.message.isEmpty ? "暂时没连上主控电脑，请确认主控电脑正在运行且网络畅通后重试。" : outcome.message
        }
    }

    private func macGuideStepRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(LunaColors.accent, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(LunaColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runMacAutoDiscoveryLifecycle() async {
        await probeAndMintMacTicket()
        while !Task.isCancelled && !macPairedSuccess {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !macPairedSuccess else { break }
            if let ticket = macTicket {
                let left = Int(ticket.expiresAt.timeIntervalSinceNow)
                macRemainingSeconds = max(0, left)
                let base = LunaMausBotStore.shared.baseURL.isEmpty ? "http://127.0.0.1:8799" : LunaMausBotStore.shared.baseURL
                if await LunaEndpointRouter.shared.checkLocalPairingRedeemed(localBaseURL: base, pairingId: ticket.pairingId) {
                    LunaHaptics.success()
                    macPairedViaRemoteKey = false
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { macPairedSuccess = true }
                    Task { await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store) }
                    try? await Task.sleep(for: .milliseconds(800))
                    store.selectedTab = .inbox
                    onFinish()
                    return
                }
                if left <= 5 {
                    await probeAndMintMacTicket()
                }
            } else if LunaMacConnectionModeResolver.shouldPollLocalHost(
                mode: macDiscoveryState,
                isConnectingRemoteKey: macIsConnectingRemoteKey || !macTrimmedRemoteKey.isEmpty,
                isPairedSuccess: macPairedSuccess
            ) {
                // 静默探测本机助手，用户若未输入远端密钥且在本机装好服务，则自动切回亮码
                try? await Task.sleep(for: .seconds(1))
                await probeAndMintMacTicket()
            }
        }
    }

    private func probeAndMintMacTicket() async {
        guard !macIsConnectingRemoteKey, !macPairedSuccess, macTrimmedRemoteKey.isEmpty else { return }
        if let found = await LunaEndpointRouter.shared.discoverLocalMacServer(timeoutSeconds: 1.5) {
            guard !macIsConnectingRemoteKey, !macPairedSuccess, macTrimmedRemoteKey.isEmpty else { return }
            AppConfigStore.shared.updateAPI({ api in
                api.mausBotURL = found.baseURL
                if let envId = found.envId, !envId.isEmpty { api.serverEnvironmentId = envId }
            }, message: "已自动连上本机助手")
            LunaMausBotStore.shared.applyConfig(baseURL: found.baseURL, token: nil)
            if let ticket = await LunaEndpointRouter.shared.mintLocalV3PairingTicket(localBaseURL: found.baseURL) {
                macTicket = ticket
                macRemainingSeconds = max(1, Int(ticket.expiresAt.timeIntervalSinceNow))
                macDiscoveryState = LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: true, hasMintedTicket: true)
            } else {
                macDiscoveryState = LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: true, hasMintedTicket: false)
            }
        } else {
            macDiscoveryState = LunaMacConnectionModeResolver.resolveOnboardingMode(localServerFound: false, hasMintedTicket: false)
        }
    }
    #endif

    // MARK: - iOS 首屏：打开即内嵌实时扫码取景框 + ≤3 秒联动 + 折叠高级连接

    #if os(iOS)
    private var iosDirectScanView: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("扫码直连你的电脑")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                Text("对准电脑上的二维码，3 秒连上")
                    .font(.subheadline)
                    .foregroundStyle(LunaColors.secondaryText)
            }
            .padding(.top, 4)

            deploymentModePickerCard

            if scanPhase == .failed, let err = activeError {
                LunaFriendlyErrorCard(
                    error: err,
                    onPrimary: { handleErrorAction(err.primaryAction) },
                    onSecondary: { handleErrorAction(err.secondaryAction) }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                ZStack {
                    LunaEmbeddedQRScannerView(
                        isLockedOnTarget: scanPhase == .recognized || scanPhase == .handshaking || scanPhase == .succeeded,
                        isPaused: scanPhase != .idle,
                        isTorchOn: $isTorchOn,
                        onFound: { raw in
                            Task { await handleScannedQRCode(raw) }
                        },
                        onDenied: { },
                        onPickFromAlbum: { showPhotoPicker = true },
                        onOpenAdvanced: { withAnimation { showAdvancedSetup = true } }
                    )

                    if scanPhase == .recognized || scanPhase == .handshaking || scanPhase == .succeeded {
                        scanHandshakeOverlay
                            .transition(.opacity)
                    }
                }
            }

            Button { showPhotoPicker = true } label: {
                Label("从相册选二维码", systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(LunaColors.primaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(LunaColors.secondaryBackground, in: Capsule())
            }
            .buttonStyle(.plain)

            Button { showMacGuideSheet = true } label: {
                HStack(spacing: 8) {
                    Text("电脑还没装？1 步发安装口令给 Mac")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.tertiaryText)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            if let banner = statusBanner, !banner.isEmpty {
                LunaStatusBanner(icon: "checkmark.circle.fill", text: banner, tint: LunaColors.success)
            }

            advancedFoldout
                .padding(.top, 8)
        }
    }

    private var scanHandshakeOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
            VStack(spacing: 12) {
                if scanPhase == .succeeded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(LunaColors.success)
                    Text("直连成功")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(pairedFingerprint.map { "已加密 · 安全码 \($0)" } ?? "已加密 · 仅你的手机和电脑可见")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                } else {
                    ProgressView()
                        .tint(LunaColors.accent)
                        .scaleEffect(1.2)
                    Text(scanPhase == .recognized ? (recognizedHostName.map { "已认出「\($0)」" } ?? "已认出你的电脑") : "正在建立加密直连…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(20)
        }
        .frame(width: 280, height: 280)
    }
    #endif

    // MARK: - 服务方式切换卡（默认官方中转 llmrelay.ai / 支持私有化部署）

    private var deploymentModePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("服务方式", selection: $deploymentMode) {
                ForEach(LunaDeploymentMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: deploymentMode) { _, nextMode in
                LunaHaptics.selection()
                persistDeploymentModeSelection(nextMode)
                if nextMode == .privateDeployment {
                    withAnimation(.easeInOut(duration: 0.2)) { showAdvancedSetup = true }
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Image(systemName: deploymentMode == .officialRelay ? "sparkles" : "server.rack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                Text(deploymentMode.shortDescription)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 底部折叠「高级连接」（默认收起，完整保留手动配置与导入文件）

    private var advancedFoldout: some View {
        DisclosureGroup(deploymentMode == .privateDeployment ? "手动填写私有服务器" : "高级连接", isExpanded: $showAdvancedSetup) {
            VStack(alignment: .leading, spacing: 12) {
                #if os(macOS)
                deploymentModePickerCard
                #endif

                if let clip = clipboardPairCode, !clip.isEmpty {
                    Button {
                        Task { await handleScannedQRCode(clip) }
                    } label: {
                        Label("检测到剪贴板配对码，一键连接", systemImage: "doc.on.clipboard.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(LunaColors.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if deploymentMode == .officialRelay {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(LunaColors.success)
                        Text("默认官方中转：\(LunaDeploymentMode.officialRelayURL)")
                            .font(.caption)
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                    }
                } else {
                    TextField("私有中转地址（选填，例如 https://你的中转地址）", text: $privateRelayURL)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                TextField(deploymentMode == .privateDeployment ? "私有网关地址（例如 https://你的服务器地址）" : "连接地址（例如 https://你的地址）", text: $mausBotURL)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("连接口令（本机直连可留空）", text: $mausBotToken)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack(spacing: 10) {
                    Button("导入配置文件") { showFileImporter = true }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button {
                        Task { await saveManualAndVerify() }
                    } label: {
                        if isTesting { ProgressView().controlSize(.small) } else { Text("校验并连接") }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LunaColors.accent)
                    .disabled(mausBotURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)
                }

                #if os(iOS)
                Divider().padding(.vertical, 2)
                Button {
                    LunaOnboardingState.shared.markCompleted()
                    store.selectedTab = .results
                    onFinish()
                } label: {
                    Text("暂不连接电脑，先体验本机健康打分")
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                #endif
            }
            .padding(.top, 10)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(LunaColors.secondaryText)
        .padding(14)
        .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 交互逻辑

    private func handleScannedQRCode(_ raw: String) async {
        lastRawQRCode = raw
        activeError = nil
        statusBanner = nil
        LunaHaptics.success()
        withAnimation(.easeInOut(duration: 0.2)) { scanPhase = .recognized }

        let outcome = await store.applyUnifiedPairQRCodeDetailed(raw) { stage in
            Task { @MainActor in
                switch stage {
                case .recognized(let host):
                    recognizedHostName = host
                    withAnimation(.easeInOut(duration: 0.2)) { scanPhase = .recognized }
                case .handshaking:
                    withAnimation(.easeInOut(duration: 0.2)) { scanPhase = .handshaking }
                case .succeeded(let fp):
                    pairedFingerprint = fp
                    LunaHaptics.success()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { scanPhase = .succeeded }
                }
            }
        }

        loadDraft()
        if outcome.ok {
            pairedFingerprint = outcome.fingerprint
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { scanPhase = .succeeded }
            try? await Task.sleep(for: .milliseconds(500))
            onFinish()
        } else {
            LunaHaptics.error()
            activeError = outcome.userError ?? LunaErrorCatalog.error(for: .connectionTimeout)
            withAnimation(.easeInOut(duration: 0.2)) { scanPhase = .failed }
        }
    }

    private func handleErrorAction(_ action: LunaErrorRecoveryAction) {
        switch action {
        case .retry, .retryRemoteOnly, .reconnectNow:
            if let raw = lastRawQRCode {
                Task { await handleScannedQRCode(raw) }
            } else {
                activeError = nil
                withAnimation { scanPhase = .idle }
            }
        case .rescanQR:
            activeError = nil
            withAnimation { scanPhase = .idle }
        case .pickFromAlbum:
            #if os(iOS)
            showPhotoPicker = true
            #endif
        case .openAdvancedConnect:
            activeError = nil
            withAnimation {
                scanPhase = .idle
                showAdvancedSetup = true
            }
        case .openMacGuide, .openRemoteGuide, .confirmMacPermission, .restartLocalService:
            showMacGuideSheet = true
        case .openAppSettings, .openNetworkSettings:
            #if os(iOS)
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            #endif
        }
    }

    private func checkClipboardForPairCode() {
        if let raw = LunaClipboard.readString()?.trimmingCharacters(in: .whitespacesAndNewlines),
           LunaPairPayloadParser.parse(raw: raw) != nil {
            clipboardPairCode = raw
        }
    }

    private func loadDraft() {
        let api = configStore.config.api
        deploymentMode = api.deploymentMode
        mausBotURL = api.mausBotURL
        mausBotToken = api.mausBotToken.isEmpty ? (LunaKeychain.loadMausBotToken() ?? "") : api.mausBotToken
        privateRelayURL = LunaDeploymentMode.isOfficialRelayURL(api.relayBaseURL) ? "" : api.relayBaseURL
    }

    private func persistDeploymentModeSelection(_ mode: LunaDeploymentMode) {
        let existing = configStore.config.api
        guard existing.deploymentMode != mode else { return }
        configStore.updateAPI({ api in
            _ = api.applyDeploymentModeSwitch(to: mode)
        }, message: mode == .officialRelay ? "已切换为官方中转服务" : "已切换为私有化部署")
        if mode == .privateDeployment && LunaDeploymentMode.isOfficialRelayURL(privateRelayURL) {
            privateRelayURL = ""
        }
    }

    private func saveManualAndVerify() async {
        var api = configStore.config.api
        let prevMode = api.deploymentMode
        let prevEffectiveRelay = api.effectiveRelayBaseURL
        api.deploymentMode = deploymentMode
        api.mausBotURL = mausBotURL
        api.mausBotToken = mausBotToken
        if deploymentMode == .officialRelay {
            if api.relayBaseURL.isEmpty || !LunaDeploymentMode.isOfficialRelayURL(api.relayBaseURL) {
                api.relayBaseURL = LunaDeploymentMode.officialRelayURL
            }
        } else {
            let trimmedPrivateRelay = privateRelayURL.trimmingCharacters(in: .whitespacesAndNewlines)
            api.relayBaseURL = LunaDeploymentMode.isOfficialRelayURL(trimmedPrivateRelay) ? "" : trimmedPrivateRelay
        }
        if LunaDeploymentMode.shouldClearRelayCredential(
            previousMode: prevMode,
            previousEffectiveRelayURL: prevEffectiveRelay,
            nextMode: api.deploymentMode,
            nextEffectiveRelayURL: api.effectiveRelayBaseURL
        ) {
            api.relayAPIKey = ""
            LunaKeychain.deleteRelayAPIKey()
        }
        api.normalize()
        store.saveUnifiedAPIConfig(api)
        await verifyAndEnterIfReady()
    }

    private func verifyAndEnterIfReady() async {
        isTesting = true
        activeError = nil
        defer { isTesting = false }
        let api = configStore.config.api
        let tok = api.mausBotToken.isEmpty ? (LunaKeychain.loadMausBotToken() ?? "") : api.mausBotToken
        let res = await LunaMausBotStore.shared.testConnection(baseURL: api.mausBotURL, token: tok)
        if res.ok {
            await AppSyncCoordinator.shared.syncAll(trigger: .manualReconnect, store: store)
            statusBanner = "已连上！现在可以直接聊天了。"
            LunaOnboardingState.shared.markCompleted()
            store.selectedTab = .inbox
            onFinish()
        } else {
            activeError = LunaErrorCatalog.error(for: .connectionTimeout)
            scanPhase = .failed
        }
    }
}
