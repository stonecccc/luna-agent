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
    @State private var referenceImages: [LunaPendingChatImage] = []

    private var roleTitle: String { frameRole == "start" ? "首帧" : "尾帧" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                let activeRef = (showPreviousVersion ? backupRef : nil) ?? assetRef
                LunaZoomableMediaContainer(minZoomScale: 1.0, maxZoomScale: 4.0, resetToken: "\(projectId)|\(activeRef)") {
                    LunaVideoAssetImageView(
                        projectId: projectId,
                        assetRef: activeRef,
                        aspectRatio: 9.0 / 16.0,
                        cornerRadius: 16,
                        highResolution: true
                    )
                    .id("\(projectId)|\(activeRef)")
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
                    Text("只修这一张（\(shot.displayName) · \(roleTitle)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LunaColors.secondaryText)

                    LunaReferenceImagePickerStrip(
                        referenceImages: $referenceImages,
                        maxCount: 6,
                        helperHint: "支持多选最多 6 张参考图，点缩略图可裁剪或圈画标注"
                    )

                    HStack(spacing: 8) {
                        LunaReferenceMultiPhotoButton(referenceImages: $referenceImages, maxCount: 6)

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
                            onFixFrame(clean.isEmpty ? "请按所附 \(referenceImages.count) 张实拍参考图修正这一帧" : clean, referenceImages)
                            dismiss()
                        } label: {
                            Text(referenceImages.count > 1 ? "上传 \(referenceImages.count) 张重修" : "发送重修")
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
        }
    }
}
