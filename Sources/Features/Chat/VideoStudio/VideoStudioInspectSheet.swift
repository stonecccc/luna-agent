import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif


// MARK: - 6. 单帧聚焦审片与定点重修 Sheet（支持双指缩放 / 对比上一版 / 退回上一版 / 附实拍参考图只修这一张）

struct LunaVideoFrameFocusSheet: View {
    let projectId: String
    let shot: LunaVideoShotItem
    let frameRole: String
    let assetRef: String
    let backupRef: String?
    let onFixFrame: (_ note: String, _ referenceImages: [LunaPendingChatImage]) -> Void
    let onRevertFrame: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showPreviousVersion = false
    @State private var fixNote = ""
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var referenceImages: [LunaPendingChatImage] = []

    private var roleTitle: String { frameRole == "start" ? "首帧" : "尾帧" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                let activeRef = (showPreviousVersion ? backupRef : nil) ?? assetRef
                LunaVideoAssetImageView(
                    projectId: projectId,
                    assetRef: activeRef,
                    aspectRatio: 9.0 / 16.0,
                    cornerRadius: 16,
                    highResolution: true
                )
                .id("\(projectId)|\(activeRef)")
                .scaleEffect(zoomScale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            zoomScale = min(max(lastZoomScale * value, 1.0), 4.0)
                        }
                        .onEnded { _ in
                            lastZoomScale = zoomScale
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        zoomScale = zoomScale > 1.2 ? 1.0 : 2.2
                        lastZoomScale = zoomScale
                    }
                }
                .frame(maxHeight: 420)
                .clipped()
                .padding(.horizontal, 16)

                if backupRef != nil {
                    HStack(spacing: 10) {
                        Button {
                            LunaHaptics.selection()
                            showPreviousVersion.toggle()
                        } label: {
                            Label(showPreviousVersion ? "切回当前新版" : "对比上一版", systemImage: "arrow.left.arrow.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LunaColors.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(LunaColors.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if let onRevertFrame {
                            Button {
                                LunaHaptics.light()
                                onRevertFrame()
                                dismiss()
                            } label: {
                                Label("退回上一版", systemImage: "arrow.uturn.backward")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(LunaColors.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(LunaColors.surfaceElevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(LunaColors.separator, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("只修这一张（\(shot.displayName) · \(roleTitle)）")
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
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(LunaColors.accent)
                                .frame(width: 36, height: 36)
                                .background(LunaColors.accentSoft, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("附实拍参考图")

                        TextField("说说这张画面要怎么改…", text: $fixNote, axis: .vertical)
                            .lineLimit(1...3)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LunaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LunaColors.separator, lineWidth: 0.6))
                        let canFix = LunaVideoStudioComposerPolicy.canSendFrameFix(note: fixNote, referenceImageCount: referenceImages.count)
                        Button {
                            let clean = LunaVideoStudioComposerPolicy.trimmedDraft(fixNote)
                            guard !clean.isEmpty || !referenceImages.isEmpty else { return }
                            LunaHaptics.light()
                            onFixFrame(clean.isEmpty ? "请按所附实拍参考图修正这一帧" : clean, referenceImages)
                            dismiss()
                        } label: {
                            Text("发送重修")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(canFix ? LunaColors.accent : LunaColors.tertiaryText.opacity(0.45), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(LunaTactileButtonStyle(scale: 0.96))
                        .disabled(!canFix)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .padding(.top, 12)
            .background(LunaColors.background)
            .navigationTitle("\(shot.displayName) · \(roleTitle)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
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
                            filename: "ref-\(Int(Date().timeIntervalSince1970)).jpg",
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
