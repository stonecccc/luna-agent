import Observation
import SwiftUI

/// 统一的轻量 Toast 提示数据模型，每次展示分配唯一 `id` 以便 `.task(id:)` 自动取消旧定时器。
public struct LunaToastItem: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let message: String
    public let isError: Bool
    public let duration: Duration

    public init(
        id: UUID = UUID(),
        message: String,
        isError: Bool = false,
        duration: Duration = .seconds(2.5)
    ) {
        self.id = id
        self.message = message
        self.isError = isError
        self.duration = duration
    }
}

/// 供 `@Observable` Store 等非 View 对象复用的 Toast 定时控制器，自动取消旧定时器防闪烁。
@MainActor
@Observable
public final class LunaToastController {
    public private(set) var current: LunaToastItem?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    public init() {}

    public func show(
        _ message: String,
        isError: Bool = false,
        duration: Duration = .seconds(3.0),
        showAnimation: Animation = .spring(response: 0.28, dampingFraction: 0.88),
        dismissAnimation: Animation = .easeOut(duration: 0.2)
    ) {
        dismissTask?.cancel()
        let item = LunaToastItem(message: message, isError: isError, duration: duration)
        withAnimation(showAnimation) {
            current = item
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, current?.id == item.id else { return }
            withAnimation(dismissAnimation) {
                self.current = nil
            }
        }
    }

    public func dismiss(animation: Animation = .easeOut(duration: 0.18)) {
        dismissTask?.cancel()
        dismissTask = nil
        withAnimation(animation) {
            current = nil
        }
    }
}

/// 仅接管定时自动消失的轻量 ViewModifier（适配已有自定义布局/Banner 槽位的视图）。
/// 借助 SwiftUI `.task(id:)` 绑定视图生命周期：新 Toast 自动取消旧计时，视图销毁自动停止计时。
public struct LunaToastAutoDismissModifier: ViewModifier {
    @Binding var item: LunaToastItem?
    let dismissAnimation: Animation?

    public func body(content: Content) -> some View {
        content.task(id: item?.id) {
            guard let current = item else { return }
            try? await Task.sleep(for: current.duration)
            guard !Task.isCancelled, item?.id == current.id else { return }
            if let dismissAnimation {
                withAnimation(dismissAnimation) {
                    item = nil
                }
            } else {
                item = nil
            }
        }
    }
}

/// 标准胶囊 Toast Overlay + 定时自动消失 ViewModifier。
public struct LunaToastOverlayModifier: ViewModifier {
    @Binding var item: LunaToastItem?
    let alignment: Alignment
    let bottomPadding: CGFloat
    let animation: Animation

    public func body(content: Content) -> some View {
        content
            .overlay(alignment: alignment) {
                if let toast = item {
                    Text(toast.message)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.bottom, bottomPadding)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .allowsHitTesting(false)
                }
            }
            .animation(animation, value: item?.id)
            .lunaToastAutoDismiss(item: $item, dismissAnimation: animation)
    }
}

public extension View {
    func lunaToastAutoDismiss(
        item: Binding<LunaToastItem?>,
        dismissAnimation: Animation? = .easeOut(duration: 0.2)
    ) -> some View {
        modifier(LunaToastAutoDismissModifier(item: item, dismissAnimation: dismissAnimation))
    }

    func lunaToastOverlay(
        item: Binding<LunaToastItem?>,
        alignment: Alignment = .bottom,
        bottomPadding: CGFloat = 22,
        animation: Animation = .easeInOut(duration: 0.18)
    ) -> some View {
        modifier(
            LunaToastOverlayModifier(
                item: item,
                alignment: alignment,
                bottomPadding: bottomPadding,
                animation: animation
            )
        )
    }
}
