import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 独立「定妆」模块（人物：主角/配角 + 场景：动态背景多角度参考）

enum LunaVideoLookbookFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case characters = "人物"
    case scenes = "场景"

    var id: String { rawValue }
}

enum LunaVideoLookbookInspectItem: Identifiable {
    case character(LunaVideoCastOption)
    case scene(LunaVideoSceneLookbookItem, initialAngleIndex: Int)

    var id: String {
        switch self {
        case .character(let item): return "char-\(item.id)"
        case .scene(let item, let idx): return "scene-\(item.id)-\(idx)"
        }
    }

    var title: String {
        switch self {
        case .character(let item): return item.label
        case .scene(let item, _): return item.label
        }
    }

    var isSelected: Bool {
        switch self {
        case .character(let item): return item.selected
        case .scene(let item, _): return item.selected
        }
    }

    var status: LunaVideoLookbookStatus {
        switch self {
        case .character(let item): return item.effectiveStatus
        case .scene(let item, _): return item.effectiveStatus
        }
    }

    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

struct LunaVideoLookbookModuleView: View {
    let project: LunaVideoProjectSnapshot
    let isLargeScreen: Bool
    let mediaRefreshNonce: Int
    let selectingCastId: String?
    let selectingSceneId: String?
    let onSelectCharacter: (LunaVideoCastOption) -> Void
    let onSelectScene: (LunaVideoSceneLookbookItem) -> Void
    let onInspectItem: (LunaVideoLookbookInspectItem, _ focusRedraw: Bool) -> Void
    let onRequestGenerateCharacters: () -> Void
    let onRequestGenerateScenes: () -> Void
    let onRefresh: () async -> Void

    @State private var filter: LunaVideoLookbookFilter = .all
    @State private var selectedAngleIndexBySceneId: [String: Int] = [:]

    private var characters: [LunaVideoCastOption] {
        project.effectiveCharacterLookbookItems
    }

    private var leadCharacters: [LunaVideoCastOption] {
        project.leadCharacterLookbookItems
    }

    private var supportingCharacters: [LunaVideoCastOption] {
        project.supportingCharacterLookbookItems
    }

    private var scenes: [LunaVideoSceneLookbookItem] {
        project.effectiveSceneLookbookItems
    }

    private var characterColumns: [GridItem] {
        if isLargeScreen {
            return [GridItem(.adaptive(minimum: 184, maximum: 240), spacing: 14, alignment: .top)]
        }
        return [
            GridItem(.flexible(minimum: 144), spacing: 12, alignment: .top),
            GridItem(.flexible(minimum: 144), spacing: 12, alignment: .top)
        ]
    }

    private var sceneColumns: [GridItem] {
        if isLargeScreen {
            return [GridItem(.adaptive(minimum: 310, maximum: 460), spacing: 14, alignment: .top)]
        }
        return [GridItem(.flexible(), spacing: 12, alignment: .top)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                lookbookHeaderStrip

                if filter == .all || filter == .characters {
                    charactersSection
                }

                if filter == .all || filter == .scenes {
                    scenesSection
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 32)
            .geometryGroup()
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.visible)
        .refreshable {
            await onRefresh()
        }
    }

    // MARK: 顶部筛选胶囊与定妆概况

    private var lookbookHeaderStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(LunaVideoLookbookFilter.allCases) { tab in
                    let active = filter == tab
                    let countText: String = {
                        switch tab {
                        case .all:
                            let total = characters.count + scenes.count
                            return total > 0 ? "全部 \(total)" : "全部"
                        case .characters:
                            return characters.isEmpty ? "人物" : "人物 \(characters.count)"
                        case .scenes:
                            return scenes.isEmpty ? "场景" : "场景 \(scenes.count)"
                        }
                    }()
                    Button {
                        LunaHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            filter = tab
                        }
                    } label: {
                        Text(countText)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : LunaColors.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 4)
            }

            if let summary = project.lookbook?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(LunaColors.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 14)
    }

    // MARK: 分区一：人物（主角 + 配角）

    private var charactersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("人物定妆", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                if !characters.isEmpty {
                    let confirmedCount = characters.filter { $0.effectiveStatus == .confirmed }.count
                    Text(confirmedCount > 0 ? "已确认 \(confirmedCount)/\(characters.count)" : "共 \(characters.count) 套 · 点图放大")
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)

            if characters.isEmpty {
                lookbookEmptyCard(
                    symbol: "person.crop.rectangle.stack",
                    title: "还没有人物定妆照",
                    subtitle: "确认故事文案后，主角和配角的造型定妆会自动铺开在这里，也可以直接让助手先出造型。",
                    actionTitle: "生成人物定妆",
                    action: onRequestGenerateCharacters
                )
            } else if !supportingCharacters.isEmpty {
                // 同时有主角与配角时，清晰拆分为两个子分组
                if !leadCharacters.isEmpty {
                    characterSubgroup(title: "主角", badgeColor: LunaColors.accent, items: leadCharacters)
                }
                characterSubgroup(title: "配角", badgeColor: LunaColors.secondaryText, items: supportingCharacters)
            } else {
                // 仅主角或老项目历史 castOptions 平滑兼容展示
                LazyVGrid(columns: characterColumns, spacing: 12) {
                    ForEach(characters) { item in
                        characterCard(item: item, showRoleTag: item.effectiveRole != .unspecified)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func characterSubgroup(title: String, badgeColor: Color, items: [LunaVideoCastOption]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.12), in: Capsule())
                Text("\(items.count) 套")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 14)

            LazyVGrid(columns: characterColumns, spacing: 12) {
                ForEach(items) { item in
                    characterCard(item: item, showRoleTag: true)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func characterCard(item: LunaVideoCastOption, showRoleTag: Bool) -> some View {
        let isSubmitting = selectingCastId == item.id
        let status = item.effectiveStatus
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                LunaHaptics.selection()
                onInspectItem(.character(item), false)
            } label: {
                ZStack(alignment: .topTrailing) {
                    if let ref = item.effectiveMediaRef {
                        LunaVideoAssetImageView(
                            projectId: project.projectId,
                            assetRef: ref,
                            aspectRatio: 3.0 / 4.0,
                            cornerRadius: 11,
                            allowsRetryButton: false,
                            refreshNonce: mediaRefreshNonce
                        )
                        .id("\(project.projectId)|\(ref)|\(mediaRefreshNonce)")
                        .allowsHitTesting(false)
                    } else {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(LunaColors.surfaceRecessed)
                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                            .overlay {
                                Image(systemName: "person.crop.rectangle")
                                    .font(.title2)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .allowsHitTesting(false)
                    }

                    lookbookStatusPill(status: status, isSubmitting: isSubmitting)
                        .padding(6)

                    if item.allMediaRefs.count > 1 {
                        VStack {
                            Spacer()
                            HStack {
                                Text("\(item.allMediaRefs.count) 张参考")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.58), in: Capsule())
                                Spacer()
                            }
                            .padding(6)
                        }
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放大预览\(item.label)")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if showRoleTag {
                        Text(item.effectiveRole.displayTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(item.effectiveRole == .supporting ? LunaColors.secondaryText : LunaColors.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (item.effectiveRole == .supporting ? LunaColors.surfaceRecessed : LunaColors.accentSoft),
                                in: Capsule()
                            )
                    }
                    Text(item.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                if let note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 6) {
                Button {
                    onSelectCharacter(item)
                } label: {
                    HStack(spacing: 4) {
                        if isSubmitting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: item.selected ? "checkmark.circle.fill" : "checkmark")
                                .font(.caption2.weight(.bold))
                        }
                        Text(item.selected ? "已确认" : "确认这套")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(item.selected ? .white : LunaColors.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(item.selected ? LunaColors.success : LunaColors.accentSoft, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                .disabled(selectingCastId != nil)

                Button {
                    LunaHaptics.selection()
                    onInspectItem(.character(item), true)
                } label: {
                    Text("重画")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LunaColors.surfaceRecessed, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            }
        }
        .padding(9)
        .background(
            item.selected ? LunaColors.success.opacity(0.06) : LunaColors.surfaceElevated,
            in: cardShape
        )
        .overlay(
            cardShape.strokeBorder(
                item.selected ? LunaColors.success : LunaColors.separator,
                lineWidth: item.selected ? 1.4 : 0.6
            )
        )
    }

    // MARK: 分区二：场景（动态背景多角度参考）

    private var scenesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("场景 · 动态背景参考", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    if !scenes.isEmpty {
                        let confirmedCount = scenes.filter { $0.effectiveStatus == .confirmed }.count
                        Text(confirmedCount > 0 ? "已确认 \(confirmedCount)/\(scenes.count)" : "共 \(scenes.count) 处场景")
                            .font(.caption2)
                            .foregroundStyle(LunaColors.secondaryText)
                    }
                    Spacer(minLength: 4)
                }
                Text("通过多角度空间与光影参考保持背景连贯，镜头运动时自然变化，不做成死板固定底图。")
                    .font(.caption2)
                    .foregroundStyle(LunaColors.secondaryText)
            }
            .padding(.horizontal, 14)

            if scenes.isEmpty {
                let hasLegacyCast = !characters.isEmpty
                lookbookEmptyCard(
                    symbol: "mountain.2",
                    title: hasLegacyCast ? "当前项目暂未单独拆分场景定妆" : "还没有场景背景参考",
                    subtitle: hasLegacyCast
                        ? "已有的人物定妆照可正常确认和使用；如果需要统一镜头里的动态环境，可以一键补做多角度场景参考。"
                        : "确认故事后，各主要场景的多角度光影参考会展示在这里，方便单独预览和重画。",
                    actionTitle: hasLegacyCast ? "补做多角度场景" : "生成场景定妆",
                    action: onRequestGenerateScenes
                )
            } else {
                LazyVGrid(columns: sceneColumns, spacing: 14) {
                    ForEach(scenes) { scene in
                        sceneCard(scene: scene)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func sceneCard(scene: LunaVideoSceneLookbookItem) -> some View {
        let angles = scene.allAngles
        let activeIdx = min(selectedAngleIndexBySceneId[scene.id] ?? 0, max(0, angles.count - 1))
        let activeRef = angles.indices.contains(activeIdx) ? angles[activeIdx].effectiveMediaRef : scene.effectiveMediaRef
        let isSubmitting = selectingSceneId == scene.id
        let status = scene.effectiveStatus
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                LunaHaptics.selection()
                onInspectItem(.scene(scene, initialAngleIndex: activeIdx), false)
            } label: {
                ZStack(alignment: .topTrailing) {
                    if let ref = activeRef {
                        LunaVideoAssetImageView(
                            projectId: project.projectId,
                            assetRef: ref,
                            aspectRatio: 16.0 / 9.0,
                            cornerRadius: 11,
                            allowsRetryButton: false,
                            refreshNonce: mediaRefreshNonce
                        )
                        .id("\(project.projectId)|\(ref)|\(mediaRefreshNonce)")
                        .allowsHitTesting(false)
                    } else {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(LunaColors.surfaceRecessed)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.title2)
                                    .foregroundStyle(LunaColors.tertiaryText)
                            }
                            .allowsHitTesting(false)
                    }

                    lookbookStatusPill(status: status, isSubmitting: isSubmitting)
                        .padding(8)

                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            if let time = scene.timeOfDay?.trimmingCharacters(in: .whitespacesAndNewlines), !time.isEmpty {
                                Text(time)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.6), in: Capsule())
                            }
                            if angles.count > 1 {
                                Text("\(angles.count) 个动态视角")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.6), in: Capsule())
                            }
                            Spacer()
                        }
                        .padding(8)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放大预览场景\(scene.label)")

            // 多角度缩略图快速切换条
            if angles.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(angles.enumerated()), id: \.element.id) { idx, angle in
                            let isActiveAngle = idx == activeIdx
                            Button {
                                LunaHaptics.selection()
                                selectedAngleIndexBySceneId[scene.id] = idx
                            } label: {
                                HStack(spacing: 5) {
                                    if let aRef = angle.effectiveMediaRef {
                                        LunaVideoAssetImageView(
                                            projectId: project.projectId,
                                            assetRef: aRef,
                                            aspectRatio: 16.0 / 9.0,
                                            cornerRadius: 5,
                                            allowsRetryButton: false,
                                            refreshNonce: mediaRefreshNonce
                                        )
                                        .frame(width: 34, height: 20)
                                        .allowsHitTesting(false)
                                    }
                                    Text(angle.label)
                                        .font(.caption2.weight(isActiveAngle ? .semibold : .medium))
                                        .foregroundStyle(isActiveAngle ? LunaColors.accent : LunaColors.secondaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(
                                    isActiveAngle ? LunaColors.accentSoft : LunaColors.surfaceRecessed,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(isActiveAngle ? LunaColors.accent.opacity(0.55) : .clear, lineWidth: 0.8)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(scene.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LunaColors.primaryText)
                    .lineLimit(1)
                if let hint = scene.dynamicHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(LunaColors.secondaryText)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 8) {
                Button {
                    onSelectScene(scene)
                } label: {
                    HStack(spacing: 4) {
                        if isSubmitting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: scene.selected ? "checkmark.circle.fill" : "checkmark")
                                .font(.caption2.weight(.bold))
                        }
                        Text(scene.selected ? "已确认场景" : "确认场景")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(scene.selected ? .white : LunaColors.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(scene.selected ? LunaColors.success : LunaColors.accentSoft, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                .disabled(selectingSceneId != nil)

                Button {
                    LunaHaptics.selection()
                    onInspectItem(.scene(scene, initialAngleIndex: activeIdx), true)
                } label: {
                    Label("重画", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(LunaColors.surfaceRecessed, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
            }
        }
        .padding(10)
        .background(
            scene.selected ? LunaColors.success.opacity(0.06) : LunaColors.surfaceElevated,
            in: cardShape
        )
        .overlay(
            cardShape.strokeBorder(
                scene.selected ? LunaColors.success : LunaColors.separator,
                lineWidth: scene.selected ? 1.4 : 0.6
            )
        )
    }

    // MARK: 公共小组件

    @ViewBuilder
    private func lookbookStatusPill(status: LunaVideoLookbookStatus, isSubmitting: Bool) -> some View {
        if isSubmitting {
            ProgressView()
                .controlSize(.mini)
                .tint(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.65), in: Capsule())
        } else {
            switch status {
            case .confirmed:
                HStack(spacing: 3) {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold))
                    Text("已确认").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(LunaColors.success, in: Capsule())
            case .generating:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini).tint(.white)
                    Text("生成中").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(LunaColors.accent, in: Capsule())
            case .pending:
                Text("待确认")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.55), in: Capsule())
            }
        }
    }

    private func lookbookEmptyCard(
        symbol: String,
        title: String,
        subtitle: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(LunaColors.accent)
                    .frame(width: 36, height: 36)
                    .background(LunaColors.accentSoft, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LunaColors.primaryText)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(LunaColors.secondaryText)
                }
            }
            Button {
                LunaHaptics.selection()
                action()
            } label: {
                Text(actionTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LunaColors.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(LunaColors.accentSoft, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LunaColors.separator, lineWidth: 0.6)
        )
        .padding(.horizontal, 14)
    }
}

// MARK: - 定妆大图预览与单独重绘 Sheet（支持人物与场景多角度切换、双指缩放、附参考图重画、一键确认）

struct LunaVideoLookbookInspectSheet: View {
    let projectId: String
    let item: LunaVideoLookbookInspectItem
    let focusRedrawOnAppear: Bool
    let onConfirm: () -> Void
    let onRedraw: (_ note: String, _ referenceImages: [LunaPendingChatImage]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIndex: Int
    @State private var redrawNote = ""
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var referenceImages: [LunaPendingChatImage] = []
    @FocusState private var isNoteFocused: Bool

    init(
        projectId: String,
        item: LunaVideoLookbookInspectItem,
        focusRedrawOnAppear: Bool,
        onConfirm: @escaping () -> Void,
        onRedraw: @escaping (_ note: String, _ referenceImages: [LunaPendingChatImage]) -> Void
    ) {
        self.projectId = projectId
        self.item = item
        self.focusRedrawOnAppear = focusRedrawOnAppear
        self.onConfirm = onConfirm
        self.onRedraw = onRedraw
        switch item {
        case .character:
            _selectedIndex = State(initialValue: 0)
        case .scene(_, let initialAngleIndex):
            _selectedIndex = State(initialValue: initialAngleIndex)
        }
    }

    private var mediaGallery: [(label: String, ref: String)] {
        switch item {
        case .character(let cast):
            return cast.allMediaRefs.enumerated().map { idx, ref in
                (idx == 0 ? "主造型" : "参考 \(idx + 1)", ref)
            }
        case .scene(let scene, _):
            return scene.allAngles.compactMap { angle in
                guard let ref = angle.effectiveMediaRef else { return nil }
                return (angle.label, ref)
            }
        }
    }

    private var activeMediaRef: String? {
        guard !mediaGallery.isEmpty else { return nil }
        let safeIdx = min(max(0, selectedIndex), mediaGallery.count - 1)
        return mediaGallery[safeIdx].ref
    }

    private var previewAspectRatio: CGFloat {
        item.isCharacter ? (3.0 / 4.0) : (16.0 / 9.0)
    }

    private var detailSubtitle: String? {
        switch item {
        case .character(let cast):
            let rolePrefix = cast.effectiveRole == .unspecified ? nil : cast.effectiveRole.displayTitle
            let note = cast.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rolePrefix, let note, !note.isEmpty { return "\(rolePrefix) · \(note)" }
            return note?.isEmpty == false ? note : rolePrefix
        case .scene(let scene, _):
            let time = scene.timeOfDay?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hint = scene.dynamicHint?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let time, !time.isEmpty, let hint, !hint.isEmpty { return "\(time) · \(hint)" }
            return hint?.isEmpty == false ? hint : (time?.isEmpty == false ? time : "多角度动态背景参考")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let activeRef = activeMediaRef {
                    LunaZoomableMediaContainer(minZoomScale: 1.0, maxZoomScale: 4.0, resetToken: "\(projectId)|\(activeRef)") {
                        LunaVideoAssetImageView(
                            projectId: projectId,
                            assetRef: activeRef,
                            aspectRatio: previewAspectRatio,
                            cornerRadius: 16,
                            highResolution: true
                        )
                        .id("\(projectId)|\(activeRef)")
                    }
                    .frame(maxHeight: item.isCharacter ? 400 : 300)
                    .clipped()
                    .padding(.horizontal, 16)
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LunaColors.surfaceRecessed)
                        .aspectRatio(previewAspectRatio, contentMode: .fit)
                        .frame(maxHeight: 300)
                        .overlay {
                            Text("暂未生成参考图")
                                .font(.caption)
                                .foregroundStyle(LunaColors.tertiaryText)
                        }
                        .padding(.horizontal, 16)
                }

                // 多视角/多参考图切换条
                if mediaGallery.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(mediaGallery.enumerated()), id: \.offset) { idx, entry in
                                let active = idx == selectedIndex
                                Button {
                                    LunaHaptics.selection()
                                    selectedIndex = idx
                                } label: {
                                    Text(entry.label)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? .white : LunaColors.primaryText)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(active ? LunaColors.accent : LunaColors.surfaceElevated, in: Capsule())
                                        .overlay(Capsule().strokeBorder(active ? .clear : LunaColors.separator, lineWidth: 0.6))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                // 信息摘要 + 一键确认按钮
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LunaColors.primaryText)
                        if let subtitle = detailSubtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(LunaColors.secondaryText)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        LunaHaptics.light()
                        onConfirm()
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.isSelected ? "checkmark.circle.fill" : "checkmark")
                                .font(.caption.weight(.bold))
                            Text(item.isSelected ? "已确认" : (item.isCharacter ? "确认这套" : "确认场景"))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(item.isSelected ? LunaColors.success : LunaColors.accent, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                }
                .padding(.horizontal, 16)

                Spacer(minLength: 4)

                // 单独重画输入区（支持附实拍参考图）
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(item.isCharacter ? "单独重画这套人物定妆" : "单独重画这处场景参考")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        if !referenceImages.isEmpty {
                            HStack(spacing: 4) {
                                Text("已附 \(referenceImages.count) 张参考图")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LunaColors.success)
                                Button {
                                    referenceImages.removeAll()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(LunaColors.tertiaryText)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                            Image(systemName: "photo.badge.plus")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 36, height: 36)
                                .background(LunaColors.accentSoft, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("附参考图")

                        TextField(
                            item.isCharacter ? "说说服装、发型或气质要怎么改…" : "说说光线、机位角度或环境氛围要怎么改…",
                            text: $redrawNote,
                            axis: .vertical
                        )
                        .lineLimit(1...3)
                        .font(.subheadline)
                        .focused($isNoteFocused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))

                        let canRedraw = LunaVideoStudioComposerPolicy.canSendFrameFix(note: redrawNote, referenceImageCount: referenceImages.count)
                        Button {
                            let clean = LunaVideoStudioComposerPolicy.trimmedDraft(redrawNote)
                            guard !clean.isEmpty || !referenceImages.isEmpty else { return }
                            LunaHaptics.light()
                            let defaultNote = item.isCharacter ? "请按所附参考图重新设计这套人物定妆" : "请按所附参考图重新生成这处多角度场景参考"
                            onRedraw(clean.isEmpty ? defaultNote : clean, referenceImages)
                            dismiss()
                        } label: {
                            Text("重画")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(canRedraw ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .disabled(!canRedraw)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .padding(.top, 12)
            .background(LunaColors.background)
            .navigationTitle(item.isCharacter ? "人物定妆预览" : "场景定妆预览")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if focusRedrawOnAppear {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        isNoteFocused = true
                    }
                }
            }
            .onChange(of: pickedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        #if os(iOS)
                        let jpeg = img.jpegData(compressionQuality: 0.85) ?? data
                        #else
                        let jpeg = data
                        #endif
                        let pending = LunaPendingChatImage(
                            filename: "lookbook-ref-\(Int(Date().timeIntervalSince1970)).jpg",
                            jpegData: jpeg,
                            previewImage: img
                        )
                        referenceImages = [pending]
                    }
                    pickedPhotoItem = nil
                }
            }
        }
    }
}
