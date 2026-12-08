#if os(macOS)
import SwiftUI

// MARK: - Mac 原生单列泳道容器（列头快捷新建 + 拖拽落位高亮 + 空列态）

struct MacBoardColumnView: View {
    let column: LunaMausBoardColumn
    let entries: [MacBoardColumnEntry]
    let selectedEntryId: String?
    let expandedGroupIds: Set<String>
    let resumingGroupIds: Set<String>
    let isResumingGlobal: Bool
    let interruptionReasonProvider: (LunaMausUnifiedBoardItem) -> String?
    let onCreateInColumn: () -> Void
    let onSelectItem: (LunaMausUnifiedBoardItem) -> Void
    let onSelectGroup: (LunaBoardCollabGroup) -> Void
    let onToggleExpandGroup: (String) -> Void
    let onResumeGroup: (LunaBoardCollabGroup) -> Void
    let onOpenItemInChat: (LunaMausUnifiedBoardItem) -> Void
    let onMoveItemToColumn: (LunaMausUnifiedBoardItem, LunaMausBoardColumn) -> Void
    let onSendItemToWhiteboard: (LunaMausUnifiedBoardItem) -> Void
    let onSendGroupToWhiteboard: (LunaBoardCollabGroup) -> Void
    let onDeleteOrHideItem: (LunaMausUnifiedBoardItem) -> Void
    let onDropTaskId: (String) -> Bool

    @Environment(\.colorScheme) private var scheme
    @State private var isDropTargeted = false

    private var laneShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    private var selectedItemId: String? {
        guard let selectedEntryId, selectedEntryId.hasPrefix("item:") else { return nil }
        return String(selectedEntryId.dropFirst(5))
    }

    var body: some View {
        let tint = MacBoardFormatters.columnTint(for: column)

        VStack(alignment: .leading, spacing: 0) {
            // 列头
            HStack(spacing: 7) {
                Image(systemName: column.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)

                Text(column.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MacNativeColors.label)

                Text("\(entries.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(MacNativeColors.secondaryLabel)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Capsule())

                Spacer(minLength: 4)

                Button(action: onCreateInColumn) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(MacNativeColors.secondaryLabel)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .macNativeHover(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .help("在「\(column.label)」列新建任务")
                .accessibilityLabel("在\(column.label)列新建任务")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // 泳道卡片流
            ScrollView(.vertical, showsIndicators: true) {
                if entries.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: isDropTargeted ? "arrow.down.doc" : column.systemImage)
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(isDropTargeted ? Color.accentColor : MacNativeColors.tertiaryLabel)
                        Text(isDropTargeted ? "松手移入「\(column.label)」" : "暂无\(column.label)任务")
                            .font(.system(size: 12))
                            .foregroundStyle(isDropTargeted ? Color.accentColor : MacNativeColors.tertiaryLabel)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .padding(.horizontal, 10)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .collabGroup(let group):
                                MacBoardCollabGroupCard(
                                    group: group,
                                    isExpanded: expandedGroupIds.contains(group.id),
                                    isSelected: selectedEntryId == entry.id,
                                    isResuming: resumingGroupIds.contains(group.id) || isResumingGlobal,
                                    selectedItemId: selectedItemId,
                                    onOpenGroup: { onSelectGroup(group) },
                                    onToggleExpand: { onToggleExpandGroup(group.id) },
                                    onSelectMemberItem: { onSelectItem($0) },
                                    onResumeGroup: { onResumeGroup(group) },
                                    onSendToWhiteboard: { onSendGroupToWhiteboard(group) }
                                )
                            case .singleItem(let item):
                                MacBoardTaskCard(
                                    item: item,
                                    isSelected: selectedEntryId == entry.id,
                                    interruptionReason: interruptionReasonProvider(item),
                                    onOpen: { onSelectItem(item) },
                                    onOpenInChat: item.bot != nil ? { onOpenItemInChat(item) } : nil,
                                    onMoveToColumn: { target in onMoveItemToColumn(item, target) },
                                    onSendToWhiteboard: { onSendItemToWhiteboard(item) },
                                    onDeleteOrHide: { onDeleteOrHideItem(item) }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            laneShape.fill(MacNativeColors.boardLaneFill(scheme))
                .overlay(
                    laneShape.fill(isDropTargeted ? Color.accentColor.opacity(0.05) : Color.clear)
                )
        )
        .overlay(
            laneShape.strokeBorder(
                isDropTargeted
                    ? Color.accentColor.opacity(0.75)
                    : MacNativeColors.separator.opacity(0.45),
                lineWidth: isDropTargeted ? 1.5 : 0.5
            )
        )
        .dropDestination(for: String.self) { droppedIds, _ in
            guard let taskId = droppedIds.first else { return false }
            return onDropTaskId(taskId)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}
#endif
