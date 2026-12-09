#if os(macOS)
import SwiftUI

// MARK: - macOS 原生视频工坊工作区（左侧历史项目库 + 筛选搜索 + 一键新建独立项目 + 与手机端 100% 同步）

struct MacVideoStudioWorkspaceView: View {
    @Binding var displayMode: LunaBoardDisplayMode
    @Binding var showCreateProjectSheet: Bool

    private var videoProjectStore = LunaVideoProjectStore.shared
    private var maus = LunaMausBotStore.shared
    @Bindable private var router = AppRouter.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    private enum ProjectFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case active = "制作中"
        case waiting = "待确认"
        case done = "已完成"

        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var filter: ProjectFilter = .all
    @State private var showProjectSidebar: Bool = true
    @State private var toastMessage: String? = nil

    private var filteredProjects: [LunaVideoProjectSnapshot] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return videoProjectStore.projects.filter { proj in
            let matchesFilter: Bool = {
                switch filter {
                case .all: return true
                case .waiting: return proj.isWaitingApproval
                case .done: return proj.isCompletedProject
                case .active: return !proj.isCompletedProject && !proj.isWaitingApproval
                }
            }()
            guard matchesFilter else { return false }
            guard !q.isEmpty else { return true }
            let cleanTitle = proj.title.lowercased()
            let cleanStatus = (proj.statusLine ?? "").lowercased()
            return cleanTitle.contains(q) || cleanStatus.contains(q)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showProjectSidebar {
                projectLibrarySidebar
                    .frame(width: 276)
                Divider()
            }

            ZStack(alignment: .top) {
                LunaBoardVideoStudioHostView(displayMode: $displayMode, hideTopModeSwitch: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let toastMessage, !toastMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(MacNativeColors.systemGreen)
                        Text(toastMessage)
                            .font(MacTypography.metadataMedium)
                            .foregroundStyle(MacNativeColors.label)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .macFloatingControlSurface(in: Capsule())
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .background(MacNativeColors.windowBackground)
        .task {
            await videoProjectStore.refresh(force: true)
        }
        .onChange(of: scenePhase) { _, next in
            if next == .active {
                Task { await videoProjectStore.refresh(force: true) }
            }
        }
        .sheet(isPresented: $showCreateProjectSheet) {
            MacCreateVideoProjectSheet { msg in
                showToast(msg)
            }
        }
    }

    // MARK: - 左侧历史项目库侧栏

    private var projectLibrarySidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("历史项目库")
                        .font(MacTypography.sectionTitle)
                        .foregroundStyle(MacNativeColors.label)

                    Text("\(videoProjectStore.projects.count)")
                        .font(MacTypography.badge)
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())

                    Spacer()

                    Button {
                        Task { await videoProjectStore.refresh(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .frame(width: 26, height: 26)
                            .macNativeHover(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("刷新历史视频项目")
                }

                Button {
                    showCreateProjectSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text("新建视频项目")
                            .font(MacTypography.controlLabel)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MacNativeColors.tertiaryLabel)
                    TextField("搜索片名或状态…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(MacTypography.cardSubtitle)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(MacNativeColors.tertiaryLabel)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MacNativeColors.controlSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(MacNativeColors.separator.opacity(0.5), lineWidth: 0.5)
                )

                Picker("筛选", selection: $filter) {
                    ForEach(ProjectFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(14)

            Divider()

            ScrollView {
                if videoProjectStore.isLoading && videoProjectStore.projects.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在同步视频项目…")
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 44)
                } else if filteredProjects.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(MacNativeColors.tertiaryLabel)
                        Text(videoProjectStore.projects.isEmpty ? "还没有视频项目" : "当前筛选下暂无项目")
                            .font(MacTypography.cardSubtitle)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                        if videoProjectStore.projects.isEmpty {
                            Button("创建第一个视频项目") {
                                showCreateProjectSheet = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 44)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredProjects) { proj in
                            projectRow(proj)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .background(MacNativeColors.windowBackground)
    }

    private func projectRow(_ proj: LunaVideoProjectSnapshot) -> some View {
        let isSelected = (videoProjectStore.activeProject?.projectId == proj.projectId)
        let statusTint: Color = proj.isWaitingApproval
            ? MacNativeColors.systemOrange
            : (proj.isCompletedProject ? MacNativeColors.systemGreen : Color.accentColor)
        let statusLabel: String = proj.isWaitingApproval
            ? "待你确认"
            : (proj.isCompletedProject ? "已完成" : "制作中")
        let shotCount = proj.segments.count

        return Button {
            videoProjectStore.selectProject(proj.projectId)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(statusTint.opacity(scheme == .dark ? 0.18 : 0.10))
                    Image(systemName: proj.isCompletedProject ? "checkmark.seal.fill" : "film.stack")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(statusTint)
                }
                .frame(width: 48, height: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text(proj.title.isEmpty ? "未命名视频项目" : proj.title)
                        .font(MacTypography.cardTitle)
                        .foregroundStyle(MacNativeColors.label)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusTint)
                            .frame(width: 6, height: 6)
                        Text(statusLabel)
                            .font(MacTypography.badge)
                            .foregroundStyle(statusTint)
                        if shotCount > 0 {
                            Text("· \(shotCount) 镜")
                                .font(MacTypography.badge)
                                .foregroundStyle(MacNativeColors.secondaryLabel)
                        }
                    }

                    if let line = proj.statusLine, !line.isEmpty {
                        Text(line)
                            .font(MacTypography.metadata)
                            .foregroundStyle(MacNativeColors.secondaryLabel)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(scheme == .dark ? 0.18 : 0.10) : MacNativeColors.controlSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.85) : MacNativeColors.separator.opacity(0.45),
                        lineWidth: isSelected ? 1.2 : 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: MacSpacing.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                Task { await videoProjectStore.loadProjectDetail(projectId: proj.projectId, force: true) }
            } label: {
                Label("立即刷新此项目", systemImage: "arrow.clockwise")
            }
            if let tid = proj.threadId, !tid.isEmpty {
                Button {
                    let matchedBot = maus.bots.first { candidate in
                        if candidate.activeThreadId == tid { return true }
                        return (candidate.tasks ?? []).contains { $0.threadId == tid }
                    }
                    if let bot = matchedBot ?? maus.primaryBot {
                        router.openMacBotSession(botId: bot.id, threadId: tid)
                    }
                } label: {
                    Label("在助手会话中打开", systemImage: "bubble.left.and.bubble.right")
                }
            }
            Button {
                LunaClipboard.copy(proj.title)
                showToast("已复制项目名称")
            } label: {
                Label("复制项目名称", systemImage: "doc.on.doc")
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut(duration: 0.2)) {
                if toastMessage == text { toastMessage = nil }
            }
        }
    }
}

private extension LunaVideoProjectSnapshot {
    var isCompletedProject: Bool {
        if let stage = currentStageId?.lowercased(), stage.contains("done") || stage.contains("complete") || stage.contains("final") {
            return true
        }
        let s = (statusLine ?? "").lowercased()
        return s.contains("已完成") || s.contains("成片已生成") || s.contains("已完成合成")
    }
}
#endif
