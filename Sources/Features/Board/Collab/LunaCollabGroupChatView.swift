import SwiftUI

// MARK: - 兼容路由包装（零改动看板路由：直接转发至新版「协作态势沙盘」LunaCollabMissionView）

struct LunaCollabGroupChatView: View {
    let initialGroup: LunaBoardCollabGroup
    var showInlineBackButton: Bool = false

    init(group: LunaBoardCollabGroup, showInlineBackButton: Bool = false) {
        self.initialGroup = group
        self.showInlineBackButton = showInlineBackButton
    }

    var body: some View {
        LunaCollabMissionView(group: initialGroup, showInlineBackButton: showInlineBackButton)
    }
}
