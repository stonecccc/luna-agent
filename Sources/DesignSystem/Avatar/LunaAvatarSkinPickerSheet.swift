import SwiftUI

// MARK: - 自动绑定主 Bot 真实实时状态与已选皮肤的便捷组件

public struct LunaLivePrimaryBotAvatar: View {
    public var bot: LunaMausBot?; public var threadId: String?; public var progressSnapshot: LunaChatProgressSnapshot?
    public var isSending: Bool; public var overrideState: BotAvatarState?; public var size: CGFloat; public var animated: Bool; public var showStatusRing: Bool
    private var skinStore = BotAvatarSkinStore.shared; private var maus = LunaMausBotStore.shared

    public init(bot: LunaMausBot? = nil, threadId: String? = nil, progressSnapshot: LunaChatProgressSnapshot? = nil, isSending: Bool = false, overrideState: BotAvatarState? = nil, size: CGFloat = 38, animated: Bool = true, showStatusRing: Bool = true) {
        self.bot = bot; self.threadId = threadId; self.progressSnapshot = progressSnapshot; self.isSending = isSending
        self.overrideState = overrideState; self.size = size; self.animated = animated; self.showStatusRing = showStatusRing
    }

    public var body: some View {
        let state = overrideState ?? skinStore.resolveLiveState(for: bot, threadId: threadId, progressSnapshot: progressSnapshot, isSending: isSending, maus: maus)
        LunaPrimaryBotAvatarView(skin: skinStore.selectedSkin, state: state, size: size, animated: animated, showStatusRing: showStatusRing)
    }
}

// MARK: - 主助手换肤选择器（4 套皮肤一键切换，运行状态 100% 随助手真实行为自动联动）

public struct LunaAvatarSkinPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var skinStore = BotAvatarSkinStore.shared; private var maus = LunaMausBotStore.shared
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    public init() {}

    public var body: some View {
        let currentSkin = skinStore.selectedSkin, state = skinStore.resolveLiveState(maus: maus)
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 12) {
                        LunaPrimaryBotAvatarView(skin: currentSkin, state: state, size: 96, animated: true, showStatusRing: true).padding(.top, 6)
                        VStack(spacing: 5) {
                            HStack(spacing: 6) {
                                Text(currentSkin.displayName).font(.headline.weight(.bold)).foregroundStyle(LunaColors.primaryText)
                                Text(currentSkin.shortTag).font(.caption2.weight(.semibold)).foregroundStyle(currentSkin.previewTint)
                                    .padding(.horizontal, 7).padding(.vertical, 2.5).background(currentSkin.previewTint.opacity(0.14), in: Capsule())
                            }
                            HStack(spacing: 5) {
                                Circle().fill(state.accentColor).frame(width: 6, height: 6)
                                Text("当前自动状态：\(state.displayName)中 · 随工作自动变化").font(.caption).foregroundStyle(LunaColors.secondaryText)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 18).padding(.horizontal, 14)
                    .background(LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LunaColors.cardBorder, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("点一下立刻换肤，实时生效").font(.caption.weight(.medium)).foregroundStyle(LunaColors.secondaryText).padding(.horizontal, 4)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(BotAvatarSkin.allCases) { skin in
                                let isSelected = currentSkin == skin
                                Button {
                                    LunaHaptics.selection(); withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) { skinStore.selectSkin(skin) }
                                } label: {
                                    VStack(spacing: 10) {
                                        ZStack(alignment: .topTrailing) {
                                            LunaPrimaryBotAvatarView(skin: skin, state: state, size: 62, animated: true, showStatusRing: true).frame(maxWidth: .infinity).padding(.top, 4)
                                            if isSelected { Image(systemName: "checkmark.circle.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(skin.previewTint) }
                                        }
                                        VStack(spacing: 3) {
                                            Text(skin.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText).lineLimit(1).minimumScaleFactor(0.85)
                                            Text(skin.subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .padding(12).frame(maxWidth: .infinity, minHeight: 152, alignment: .top)
                                    .background(isSelected ? skin.previewTint.opacity(0.11) : LunaColors.elevatedCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(isSelected ? skin.previewTint : LunaColors.cardBorder, lineWidth: isSelected ? 1.6 : 0.8))
                                }.buttonStyle(LunaTactileButtonStyle(scale: 0.97)).accessibilityLabel("\(skin.displayName)\(isSelected ? "，当前已选" : "")")
                            }
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 14)
            }
            .background(LunaColors.groupedBackground.ignoresSafeArea())
            .navigationTitle("主助手形象").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.large, .fraction(0.82)]).presentationDragIndicator(.visible)
    }
}
