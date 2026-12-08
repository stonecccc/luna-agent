import SwiftUI

// MARK: - 兼容路由包装（零改动看板路由：直接转发至新版「协作态势沙盘」LunaCollabMissionView）

struct LunaCollabGroupChatView: View {
    let initialGroup: LunaBoardCollabGroup
    var showInlineBackButton: Bool = false
    var isEmbeddedInMacInspector: Bool = false
    var onCloseInspector: (() -> Void)? = nil
    var onOpenMemberTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil

    init(
        group: LunaBoardCollabGroup,
        showInlineBackButton: Bool = false,
        isEmbeddedInMacInspector: Bool = false,
        onCloseInspector: (() -> Void)? = nil,
        onOpenMemberTask: ((LunaMausUnifiedBoardItem) -> Void)? = nil
    ) {
        self.initialGroup = group
        self.showInlineBackButton = showInlineBackButton
        self.isEmbeddedInMacInspector = isEmbeddedInMacInspector
        self.onCloseInspector = onCloseInspector
        self.onOpenMemberTask = onOpenMemberTask
    }

    var body: some View {
        LunaCollabMissionView(
            group: initialGroup,
            showInlineBackButton: showInlineBackButton,
            isEmbeddedInMacInspector: isEmbeddedInMacInspector,
            onCloseInspector: onCloseInspector,
            onOpenMemberTask: onOpenMemberTask
        )
    }
}
