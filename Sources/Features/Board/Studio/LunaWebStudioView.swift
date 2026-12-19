import SwiftUI
import WebKit

// MARK: - 网页工坊第 1 期（手机/电脑双端视口切换 + 圈选红圈标注 + 直连 AI 现场改 UI）

enum LunaWebStudioViewport: String, CaseIterable, Identifiable {
    case mobile
    case desktop

    var id: String { rawValue }
    var label: String { self == .mobile ? "手机预览" : "电脑预览" }
    var symbol: String { self == .mobile ? "iphone" : "laptopcomputer" }
    var sizeDescription: String { self == .mobile ? "手机视口 (390×844)" : "电脑宽屏视口 (1440×900)" }
}

struct LunaWebAnnotationStroke: Identifiable, Equatable {
    let id: UUID
    let index: Int
    var points: [CGPoint]
    let canvasSize: CGSize

    var boundingBox: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(12, maxX - minX), height: max(12, maxY - minY))
    }

    var badgeOrigin: CGPoint {
        let box = boundingBox
        return CGPoint(x: max(16, box.minX), y: max(16, box.minY - 6))
    }

    var normalizedSummary: String {
        let w = max(1, canvasSize.width)
        let h = max(1, canvasSize.height)
        let box = boundingBox
        let xPct = Int(((box.midX / w) * 100).rounded())
        let yPct = Int(((box.midY / h) * 100).rounded())
        let wPct = Int(((box.width / w) * 100).rounded())
        let hPct = Int(((box.height / h) * 100).rounded())
        return "#\(index) 圈选区域（中心约横向 \(xPct)%、纵向 \(yPct)%，范围约 \(wPct)%×\(hPct)%）"
    }
}

struct LunaWebStudioView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    var hideTopModeSwitch: Bool = false

    private var maus = LunaMausBotStore.shared
    @Environment(\.colorScheme) private var scheme

    private static let savedURLKey = "luna.webStudio.lastPreviewURL.v1"
    private static let recentURLsKey = "luna.webStudio.recentPreviewURLs.v1"

    @State private var urlInput: String = UserDefaults.standard.string(forKey: "luna.webStudio.lastPreviewURL.v1") ?? "http://127.0.0.1:5173"
    @State private var activeURLString: String = UserDefaults.standard.string(forKey: "luna.webStudio.lastPreviewURL.v1") ?? "http://127.0.0.1:5173"
    @State private var recentURLs: [String] = UserDefaults.standard.stringArray(forKey: "luna.webStudio.recentPreviewURLs.v1") ?? [
        "http://127.0.0.1:5173",
        "http://127.0.0.1:3000"
    ]
    @State private var viewport: LunaWebStudioViewport = .mobile
    @State private var isAnnotating: Bool = false
    @State private var annotations: [LunaWebAnnotationStroke] = []
    @State private var activeStrokePoints: [CGPoint] = []
    @State private var reloadNonce: Int = 0
    @State private var isLoadingPage: Bool = false
    @State private var loadErrorText: String? = nil
    @State private var showURLPopover: Bool = false

    @State private var selectedWebBotId: String? = nil
    @State private var instructionText: String = ""
    @State private var isSendingInstruction: Bool = false
    @State private var sendFeedback: (text: String, isError: Bool)? = nil

    private var targetDevBot: LunaMausBot? {
        if let selectedWebBotId, let manual = maus.bots.first(where: { $0.id == selectedWebBotId }) {
            return manual
        }
        return LunaStudioBotMatcher.bestBot(for: .web, from: maus.bots, primaryBot: maus.primaryBot)
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()
            previewStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            bottomPromptDock
        }
        .background(LunaColors.background)
    }

    // MARK: - 顶部控制栏（首屏严格 ≤3 个主操作）

    private var topControlBar: some View {
        HStack(spacing: 10) {
            if !hideTopModeSwitch {
                LunaBoardModeSegmentedSwitch(mode: $displayMode, showWhiteboardSubToggle: false)
            } else {
                Button {
                    showURLPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(LunaColors.accent)
                        Text(activeURLString)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(LunaColors.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 260, alignment: .leading)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(LunaColors.secondaryBackground, in: Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showURLPopover, arrowEdge: .bottom) {
                    urlEditorPopover
                }
            }

            Spacer(minLength: 6)

            // 语境按钮 1：一键切换网页修改执行助手
            if !maus.bots.isEmpty {
                Menu {
                    ForEach(maus.bots) { bot in
                        Button {
                            LunaHaptics.selection()
                            selectedWebBotId = bot.id
                        } label: {
                            HStack {
                                Text(bot.name)
                                if bot.id == targetDevBot?.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(targetDevBot?.name ?? "选择助手")
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(LunaColors.accentSoft, in: Capsule())
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                #endif
                .help("切换负责修改网页的执行助手")
            }

            // 语境按钮 2：手机 / 电脑双端视口一键切换
            Button {
                LunaHaptics.selection()
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    viewport = (viewport == .mobile) ? .desktop : .mobile
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: viewport.symbol)
                        .font(.system(size: 13, weight: .semibold))
                    Text(viewport.label)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(LunaColors.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(LunaColors.secondaryBackground, in: Capsule())
                .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .help("一键切换手机与电脑预览画面")

            // 语境按钮 2：圈选改（开启手绘红圈标注）
            Button {
                LunaHaptics.selection()
                withAnimation(.easeOut(duration: 0.16)) {
                    isAnnotating.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isAnnotating ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(isAnnotating ? "完成圈选" : "圈选改")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(isAnnotating ? .white : LunaColors.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(isAnnotating ? LunaColors.accent : LunaColors.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .help("在页面上直接画圈标注，告诉助手要改哪里")

            if !hideTopModeSwitch {
                Button {
                    showURLPopover.toggle()
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(LunaColors.secondaryText)
                        .frame(width: 30, height: 30)
                        .background(LunaColors.secondaryBackground, in: Circle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showURLPopover, arrowEdge: .bottom) {
                    urlEditorPopover
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(LunaColors.surfacePrimary.opacity(0.95))
    }

    private var urlEditorPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("预览网页地址")
                .font(.system(size: 14, weight: .semibold))
            HStack(spacing: 8) {
                TextField("例如：http://127.0.0.1:5173", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13.5))
                    .onSubmit { applyPreviewURL(urlInput) }
                Button("打开") {
                    applyPreviewURL(urlInput)
                    showURLPopover = false
                }
                .buttonStyle(.borderedProminent)
            }

            if !recentURLs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("最近预览")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LunaColors.secondaryText)
                    ForEach(recentURLs.prefix(5), id: \.self) { item in
                        Button {
                            urlInput = item
                            applyPreviewURL(item)
                            showURLPopover = false
                        } label: {
                            HStack {
                                Image(systemName: "clock")
                                    .font(.system(size: 12))
                                    .foregroundStyle(LunaColors.tertiaryText)
                                Text(item)
                                    .font(.system(size: 13))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()
            HStack {
                Button {
                    reloadNonce &+= 1
                    loadErrorText = nil
                    showURLPopover = false
                } label: {
                    Label("刷新画面", systemImage: "arrow.clockwise")
                        .font(.system(size: 13))
                }
                .buttonStyle(.bordered)
                Spacer()
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    // MARK: - 中间实时预览画布（支持手机 390×844 / 电脑自适应 + 红圈标注叠加）

    private var previewStage: some View {
        GeometryReader { geo in
            ZStack {
                (scheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.04))
                    .ignoresSafeArea()

                let isPhoneFrame = (viewport == .mobile && geo.size.width > 430)
                let frameWidth: CGFloat = isPhoneFrame ? min(390, geo.size.width - 32) : max(320, geo.size.width - (isPhoneFrame ? 32 : 24))
                let frameHeight: CGFloat = isPhoneFrame ? min(800, geo.size.height - 28) : max(320, geo.size.height - 24)

                ZStack {
                    if let url = URL(string: activeURLString), url.scheme?.hasPrefix("http") == true {
                        LunaStudioWebViewRepresentable(
                            url: url,
                            reloadNonce: reloadNonce,
                            isLoading: $isLoadingPage,
                            loadError: $loadErrorText
                        )
                        .allowsHitTesting(!isAnnotating)
                    }

                    if let loadErrorText {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(LunaColors.warning)
                            Text("预览还没连上")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Text("请确认本地网页服务已启动，或换一个预览地址后再试。")
                                .font(.system(size: 13.5))
                                .foregroundStyle(LunaColors.secondaryText)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 320)
                            HStack(spacing: 10) {
                                Button("重新连接") {
                                    self.loadErrorText = nil
                                    reloadNonce &+= 1
                                }
                                .buttonStyle(.borderedProminent)
                                Button("更换地址") {
                                    showURLPopover = true
                                }
                                .buttonStyle(.bordered)
                            }
                            Text(loadErrorText)
                                .font(.system(size: 12))
                                .foregroundStyle(LunaColors.tertiaryText)
                                .lineLimit(2)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(LunaColors.background.opacity(0.96))
                    }

                    if isAnnotating || !annotations.isEmpty {
                        annotationOverlay
                    }

                    if isAnnotating {
                        VStack {
                            HStack(spacing: 8) {
                                Image(systemName: "hand.draw.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.red)
                                Text(annotations.isEmpty ? "在画面上直接画红圈标记要改的地方" : "已标注 \(annotations.count) 处，可直接发给助手修改")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                if !annotations.isEmpty {
                                    Button("撤销") {
                                        _ = annotations.popLast()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Button("清空") {
                                        annotations.removeAll()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6))
                            .padding(.top, 10)
                            Spacer()
                        }
                    }
                }
                .frame(width: frameWidth, height: frameHeight)
                .clipShape(RoundedRectangle(cornerRadius: isPhoneFrame ? 28 : 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: isPhoneFrame ? 28 : 12, style: .continuous)
                        .strokeBorder(LunaColors.separator.opacity(isPhoneFrame ? 0.9 : 0.6), lineWidth: isPhoneFrame ? 2 : 0.75)
                )
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.35 : 0.08), radius: isPhoneFrame ? 18 : 8, y: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var annotationOverlay: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, _ in
                    for stroke in annotations {
                        drawRedPath(stroke.points, in: &context)
                    }
                    if activeStrokePoints.count > 1 {
                        drawRedPath(activeStrokePoints, in: &context)
                    }
                }

                ForEach(annotations) { stroke in
                    Text("#\(stroke.index)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.red, in: Capsule())
                        .position(stroke.badgeOrigin)
                }
            }
            .contentShape(Rectangle())
            .allowsHitTesting(isAnnotating)
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        activeStrokePoints.append(value.location)
                    }
                    .onEnded { _ in
                        if activeStrokePoints.count > 2 {
                            let nextIndex = annotations.count + 1
                            annotations.append(
                                LunaWebAnnotationStroke(
                                    id: UUID(),
                                    index: nextIndex,
                                    points: activeStrokePoints,
                                    canvasSize: geo.size
                                )
                            )
                        }
                        activeStrokePoints = []
                    }
            )
        }
    }

    private func drawRedPath(_ points: [CGPoint], in context: inout GraphicsContext) {
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: first)
        for p in points.dropFirst() {
            path.addLine(to: p)
        }
        context.stroke(
            path,
            with: .color(.red.opacity(0.9)),
            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        )
    }

    // MARK: - 底部轻对话条（直连开发助手现场改 UI）

    private var bottomPromptDock: some View {
        VStack(spacing: 8) {
            if let sendFeedback {
                HStack(spacing: 8) {
                    Image(systemName: sendFeedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(sendFeedback.isError ? LunaColors.danger : LunaColors.success)
                    Text(sendFeedback.text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(LunaColors.primaryText)
                    Spacer()
                    if !sendFeedback.isError {
                        Button("刷新预览") {
                            reloadNonce &+= 1
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button("关闭") { self.sendFeedback = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(LunaColors.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 10) {
                TextField(
                    annotations.isEmpty
                        ? "直接说你想改什么（如：把顶部按钮改大一点，配色更清爽）…"
                        : "已带 \(annotations.count) 处圈选标注，说改动要求（如：把 #1 按钮移到底部）…",
                    text: $instructionText
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
                .onSubmit {
                    Task { await sendRevisionInstruction() }
                }

                Button {
                    reloadNonce &+= 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .help("刷新实时预览")

                Button {
                    Task { await sendRevisionInstruction() }
                } label: {
                    HStack(spacing: 5) {
                        if isSendingInstruction { ProgressView().controlSize(.small) }
                        Text(isSendingInstruction ? "发送中…" : "现场改")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSendingInstruction || instructionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LunaColors.surfacePrimary.opacity(0.95))
    }

    private func applyPreviewURL(_ raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if !cleaned.lowercased().hasPrefix("http://") && !cleaned.lowercased().hasPrefix("https://") {
            cleaned = "http://\(cleaned)"
        }
        activeURLString = cleaned
        urlInput = cleaned
        loadErrorText = nil
        UserDefaults.standard.set(cleaned, forKey: Self.savedURLKey)
        var next = recentURLs.filter { $0 != cleaned }
        next.insert(cleaned, at: 0)
        recentURLs = Array(next.prefix(6))
        UserDefaults.standard.set(recentURLs, forKey: Self.recentURLsKey)
        reloadNonce &+= 1
    }

    private func sendRevisionInstruction() async {
        let cleanText = instructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard let bot = targetDevBot else {
            sendFeedback = ("还没连上主控电脑，暂时无法发给助手修改。", true)
            return
        }
        isSendingInstruction = true
        sendFeedback = nil

        let annotationLines = annotations.map(\.normalizedSummary).joined(separator: "\n")
        let fullPrompt = """
        【网页工坊 · 现场改 UI】
        当前预览地址：\(activeURLString)
        当前视口：\(viewport.sizeDescription)
        \(annotationLines.isEmpty ? "" : "圈选标注位置：\n\(annotationLines)\n")
        修改要求：
        \(cleanText)

        请直接修改对应网页源码并保存，完成后告诉我已更新，我会在预览里刷新确认。
        """

        let sent = await maus.sendMessage(to: bot, threadId: nil, text: fullPrompt)
        isSendingInstruction = false
        if sent {
            LunaHaptics.success()
            instructionText = ""
            annotations.removeAll()
            isAnnotating = false
            sendFeedback = ("已交给「\(bot.name)」现场修改，保存后点击右侧刷新即可看到效果。", false)
        } else {
            sendFeedback = ("没能发出修改要求，请检查网络后重试。", true)
        }
    }
}

// MARK: - 跨平台 WKWebView 预览桥接

#if os(macOS)
private struct LunaStudioWebViewRepresentable: NSViewRepresentable {
    let url: URL
    let reloadNonce: Int
    @Binding var isLoading: Bool
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        context.coordinator.lastURL = url
        context.coordinator.lastReloadNonce = reloadNonce
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastURL != url || context.coordinator.lastReloadNonce != reloadNonce {
            context.coordinator.lastURL = url
            context.coordinator.lastReloadNonce = reloadNonce
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LunaStudioWebViewRepresentable
        var lastURL: URL?
        var lastReloadNonce: Int = -1
        init(parent: LunaStudioWebViewRepresentable) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.loadError = nil
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.loadError = nil
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.loadError = "当前预览页面暂时打不开，请确认本地网页服务已运行。"
            }
        }
    }
}
#else
private struct LunaStudioWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let reloadNonce: Int
    @Binding var isLoading: Bool
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        context.coordinator.lastURL = url
        context.coordinator.lastReloadNonce = reloadNonce
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastURL != url || context.coordinator.lastReloadNonce != reloadNonce {
            context.coordinator.lastURL = url
            context.coordinator.lastReloadNonce = reloadNonce
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LunaStudioWebViewRepresentable
        var lastURL: URL?
        var lastReloadNonce: Int = -1
        init(parent: LunaStudioWebViewRepresentable) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.loadError = nil
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.loadError = nil
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.loadError = "当前预览页面暂时打不开，请确认电脑上的本地预览服务已启动。"
            }
        }
    }
}
#endif

// MARK: - 四合一工坊统一精准路由匹配器（强匹配 + 反向排除 + 否定分句剥离 + 兜底主总管，零个人硬编码）

public enum LunaStudioKind: String, CaseIterable, Sendable {
    case appleApp
    case web
    case video
    case whiteboard
}

public enum LunaStudioBotMatcher {
    private static let negationMarkers = [
        "不负责", "不做", "不碰", "不含", "严禁", "禁派", "绝不承接", "不承接", "不处理", "不替代", "一切视频分镜与出片归"
    ]

    /// 剥离简介中说明「禁派边界」的否定子句，避免正向词或反向排除词互相误伤
    private static func positiveClauseText(from raw: String) -> String {
        let separators = CharacterSet(charactersIn: "；;。，,\n")
        let clauses = raw.lowercased().components(separatedBy: separators)
        let kept = clauses.filter { clause in
            let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            for marker in negationMarkers where trimmed.contains(marker) {
                return false
            }
            return true
        }
        return kept.joined(separator: " ")
    }

    public static func score(for kind: LunaStudioKind, name: String, title: String?, description: String?) -> Int {
        guard kind != .whiteboard else { return 0 }

        let lowerName = name.lowercased()
        let lowerTitle = (title ?? "").lowercased()
        let cleanDesc = positiveClauseText(from: description ?? "")
        let meta = "\(lowerName) \(lowerTitle) \(cleanDesc)"

        let exclusionKeywords: [String]
        let nameBoostKeywords: [String]
        let strongKeywords: [String]

        switch kind {
        case .appleApp:
            exclusionKeywords = [
                "苹果健康", "healthkit", "健康管理", "健康打分", "作息建议",
                "财务", "认款", "对账", "视频制作", "小红书", "代码审查", "安全审查", "只读审查"
            ]
            nameBoostKeywords = ["苹果开发", "苹果应用", "ios", "macos", "swift"]
            strongKeywords = [
                "苹果开发", "苹果应用", "ios", "macos", "ipados", "watchos",
                "swiftui", "swift", "xcode", "testflight", "app 开发", "app开发", "app store"
            ]
        case .web:
            exclusionKeywords = [
                "苹果开发", "苹果应用", "ios", "macos", "ipados", "watchos",
                "swiftui", "swift", "xcode", "testflight",
                "苹果健康", "healthkit", "健康管理", "健康打分",
                "视频制作", "剪辑", "财务", "认款", "对账",
                "代码审查", "安全审查", "只读审查", "小红书"
            ]
            nameBoostKeywords = ["系统与程序", "网页", "前端", "全栈", "web"]
            strongKeywords = [
                "系统与程序开发", "系统与程序", "网页", "网站", "前端", "全栈",
                "web", "react", "vue", "next.js", "html", "css", "个人小工具", "后端接口", "后端"
            ]
        case .video:
            exclusionKeywords = [
                "调研", "小红书", "图文", "知识整理",
                "苹果开发", "苹果应用", "ios", "macos",
                "健康管理", "苹果健康", "财务", "认款", "对账",
                "代码审查", "安全审查", "只读审查"
            ]
            nameBoostKeywords = ["视频制作", "视频", "video", "大片", "剪辑"]
            strongKeywords = [
                "视频制作", "ai大片", "ai电影", "微电影", "剪辑", "配音",
                "remotion", "发货视频", "锁脸", "分镜", "成片", "video"
            ]
        case .whiteboard:
            return 0
        }

        for kw in exclusionKeywords where meta.contains(kw) {
            return -50
        }

        var points = 0
        for kw in nameBoostKeywords where lowerName.contains(kw) {
            points += 30
            break
        }
        for kw in strongKeywords where meta.contains(kw) {
            points += 15
        }
        return points
    }

    public static func bestBot(for kind: LunaStudioKind, from bots: [LunaMausBot], primaryBot: LunaMausBot?) -> LunaMausBot? {
        if kind == .whiteboard {
            return primaryBot ?? bots.first(where: { $0.chiefOfStaff == true }) ?? bots.first
        }
        var best: (bot: LunaMausBot, score: Int)?
        for bot in bots {
            let s = score(for: kind, name: bot.name, title: bot.title, description: bot.description)
            guard s > 0 else { continue }
            if let current = best {
                if s > current.score { best = (bot, s) }
            } else {
                best = (bot, s)
            }
        }
        return best?.bot ?? primaryBot ?? bots.first(where: { $0.chiefOfStaff == true }) ?? bots.first
    }

    /// 看板新建任务默认执行人：已手动筛选则尊重筛选，否则一律优先主助手（总管），绝不误取 subBots.first
    public static func defaultBoardTaskBotId(
        selectedBotId: String,
        primaryBot: LunaMausBot?,
        bots: [LunaMausBot]
    ) -> String {
        let trimmed = selectedBotId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return primaryBot?.id
            ?? bots.first(where: { $0.chiefOfStaff == true })?.id
            ?? bots.first?.id
            ?? ""
    }
}

// MARK: - 苹果 App 工坊匹配器兼容薄代理（保留旧符号确保既有引用与测试零破坏）

public enum LunaAppleAppStudioBotMatcher {
    public static func score(name: String, title: String?, description: String?) -> Int {
        LunaStudioBotMatcher.score(for: .appleApp, name: name, title: title, description: description)
    }

    public static func bestBot(from bots: [LunaMausBot], primaryBot: LunaMausBot?) -> LunaMausBot? {
        LunaStudioBotMatcher.bestBot(for: .appleApp, from: bots, primaryBot: primaryBot)
    }
}

// MARK: - 苹果 App 工坊（一期交互入口 + 精准匹配苹果开发助手 + 支持一键切换执行助手）

struct LunaAppleAppStudioView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    var hideTopModeSwitch: Bool = false

    private var maus = LunaMausBotStore.shared
    @State private var selectedBotId: String? = nil
    @State private var promptText: String = ""
    @State private var isSending: Bool = false
    @State private var feedback: (text: String, isError: Bool)? = nil

    private var appleDevBot: LunaMausBot? {
        if let selectedBotId, let manual = maus.bots.first(where: { $0.id == selectedBotId }) {
            return manual
        }
        return LunaStudioBotMatcher.bestBot(for: .appleApp, from: maus.bots, primaryBot: maus.primaryBot)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !hideTopModeSwitch {
                HStack {
                    LunaBoardModeSegmentedSwitch(mode: $displayMode, showWhiteboardSubToggle: false)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(LunaColors.surfacePrimary.opacity(0.95))
                Divider()
            }

            ScrollView {
                VStack(spacing: 20) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(LunaColors.accentSoft)
                            .frame(width: 72, height: 72)
                        Image(systemName: "iphone.gen3")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(LunaColors.accent)
                    }

                    VStack(spacing: 8) {
                        Text("苹果 App 工坊")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        Text("直接告诉助手想改的界面或功能，自动改完并编译验证、打包推送 TestFlight。")
                            .font(.system(size: 14))
                            .foregroundStyle(LunaColors.secondaryText)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("快速发一条 App 改动指令")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LunaColors.primaryText)
                            Spacer()
                            if !maus.bots.isEmpty {
                                Menu {
                                    ForEach(maus.bots) { bot in
                                        Button {
                                            selectedBotId = bot.id
                                        } label: {
                                            HStack {
                                                Text(bot.name)
                                                if bot.id == appleDevBot?.id {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("执行助手：\(appleDevBot?.name ?? "选择助手")")
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(LunaColors.accent)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(LunaColors.accent)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(LunaColors.accentSoft, in: Capsule())
                                }
                                #if os(macOS)
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                #endif
                            }
                        }

                        TextField("例如：把设置页的配对按钮放更醒目一点，改完推一版测试包", text: $promptText, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 14))

                        HStack {
                            if let bot = appleDevBot {
                                Text("将交给「\(bot.name)」执行（点右上角可切换）")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(LunaColors.secondaryText)
                            }
                            Spacer()
                            Button {
                                Task { await sendAppPrompt() }
                            } label: {
                                HStack(spacing: 6) {
                                    if isSending { ProgressView().controlSize(.small) }
                                    Text(isSending ? "正在派发…" : "发给助手开干")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isSending || promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if let feedback {
                            Text(feedback.text)
                                .font(.system(size: 13))
                                .foregroundStyle(feedback.isError ? LunaColors.danger : LunaColors.success)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: 520)
                    .background(LunaColors.secondaryBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(LunaColors.separator.opacity(0.6), lineWidth: 0.6)
                    )
                }
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .background(LunaColors.background)
    }

    private func sendAppPrompt() async {
        let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let bot = appleDevBot else {
            feedback = ("还没连上主控电脑，请检查连接后再试。", true)
            return
        }
        isSending = true
        feedback = nil
        let sent = await maus.sendMessage(to: bot, threadId: nil, text: "【苹果 App 工坊需求】\n\(text)")
        isSending = false
        if sent {
            LunaHaptics.success()
            promptText = ""
            feedback = ("已交给「\(bot.name)」处理，你可以在消息或任务线里随时看进度。", false)
        } else {
            feedback = ("没能发出去，请检查网络后再试。", true)
        }
    }
}
