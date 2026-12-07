import SwiftUI

// MARK: - 兼容旧入口：薄包装转发至新版瘦身「通知偏好」页

struct LunaUnifiedNotificationsView: View {
    var body: some View {
        LunaNotificationPreferencesView(isPresentedAsSheet: false)
    }
}
