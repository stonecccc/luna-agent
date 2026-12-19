import Observation
#if canImport(PhotosUI)
import PhotosUI
#endif
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(VisionKit)
import VisionKit
#endif
import UniformTypeIdentifiers

// MARK: - 个人医疗/体检资料分类、上传历史与持久健康要点记忆卡

enum LunaMedicalRecordCategory: String, CaseIterable, Identifiable, Codable {
    case checkup = "体检报告", diagnosis = "病历诊断", lab = "化验单"
    case prescription = "处方用药", imaging = "影像报告", other = "其他个人健康资料"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .checkup: return "heart.text.square"
        case .diagnosis: return "stethoscope"
        case .lab: return "testtube.2"
        case .prescription: return "pills"
        case .imaging: return "waveform.path.ecg.rectangle"
        case .other: return "doc.text"
        }
    }
}

struct LunaMedicalUploadRecord: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString; var uploadedAt: Date; var recordDate: String; var category: String
    var filenames: [String]; var note: String; var issueIdentifier: String?; var statusText: String

    init(id: String = UUID().uuidString, uploadedAt: Date, recordDate: String, category: String, filenames: [String], note: String, issueIdentifier: String?, statusText: String) {
        self.id = id; self.uploadedAt = uploadedAt; self.recordDate = recordDate; self.category = category
        self.filenames = filenames; self.note = note; self.issueIdentifier = issueIdentifier; self.statusText = statusText
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        uploadedAt = try c.decodeIfPresent(Date.self, forKey: .uploadedAt) ?? Date()
        recordDate = try c.decodeIfPresent(String.self, forKey: .recordDate) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "其他个人健康资料"
        filenames = try c.decodeIfPresent([String].self, forKey: .filenames) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        issueIdentifier = try c.decodeIfPresent(String.self, forKey: .issueIdentifier)
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText) ?? ""
    }
}

@MainActor @Observable
final class LunaMedicalUploadStore {
    static let shared = LunaMedicalUploadStore()
    private(set) var records: [LunaMedicalUploadRecord] = []
    var lastUpdatedAt: Date? { records.map(\.uploadedAt).max() }
    @ObservationIgnored private let storageKey = "luna.medical.uploads.v1"

    private init() {
        if let d = UserDefaults.standard.data(forKey: storageKey), let decoded = try? LunaJSON.decoder.decode([LunaMedicalUploadRecord].self, from: d) { records = decoded }
    }

    func add(_ record: LunaMedicalUploadRecord) {
        records.insert(record, at: 0)
        let maxRetained = LunaUIConfigStore.shared.current.assistant.medicalRecordsMaxRetained
        if records.count > maxRetained { records = Array(records.prefix(maxRetained)) }
        if let d = try? LunaJSON.encoder.encode(records) { UserDefaults.standard.set(d, forKey: storageKey) }
        PersonalAssistantStore.shared.syncOverviewFromManagers()
    }
}

@MainActor @Observable
final class LunaHealthMemoryStore {
    static let shared = LunaHealthMemoryStore()
    private(set) var memory = LunaHealthMemory()
    private(set) var isLoading = false; private(set) var isSaving = false
    private(set) var lastSyncedAt: Date? = nil; var syncNotice: String? = nil

    @ObservationIgnored private var cacheFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LunaHealth", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir.appendingPathComponent("health-memory.json")
    }

    private init() {
        if let d = try? Data(contentsOf: cacheFileURL), let decoded = try? LunaJSON.decoder.decode(LunaHealthMemory.self, from: d) { memory = decoded }
    }

    func refreshFromServer() async {
        let maus = LunaMausBotStore.shared; guard maus.isConfigured, !isLoading else { return }
        isLoading = true; defer { isLoading = false }
        if let res = try? await APIClient.shared.getDataWithCache(baseURL: maus.baseURL, token: maus.resolvedToken, path: "/api/personal-assistant/health-memory", timeout: 15, coalesce: true, useETagCache: false),
           let decoded = Self.decodeServerMemory(from: res.data) {
            memory = decoded; lastSyncedAt = Date(); saveToLocalCache(); PersonalAssistantStore.shared.syncOverviewFromManagers()
        }
    }

    func saveMemory(_ updated: LunaHealthMemory) async -> Bool {
        var copy = updated
        if copy.disclaimer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.disclaimer = LunaHealthMemory.defaultDisclaimer }
        memory = copy; saveToLocalCache(); PersonalAssistantStore.shared.syncOverviewFromManagers()
        let maus = LunaMausBotStore.shared
        guard maus.isConfigured else { syncNotice = "已保存在本机缓存（未连接主助手服务，联机后可再同步）。"; return true }
        isSaving = true; syncNotice = nil; defer { isSaving = false }
        do {
            let (data, http) = try await APIClient.shared.send(
                baseURL: maus.baseURL, token: maus.resolvedToken, path: "/api/personal-assistant/health-memory", method: "PUT",
                jsonBody: ["focusMetrics": copy.focusMetrics, "medications": copy.medications, "doctorNotes": copy.doctorNotes, "lifestyleRules": copy.lifestyleRules, "autoSummary": true], timeout: 20
            )
            guard (200...299).contains(http.statusCode) else { syncNotice = "已保存在本机，电脑端暂时没同步上，连上网后点这里重试。"; return false }
            if let decoded = Self.decodeServerMemory(from: data) { memory = decoded; saveToLocalCache() }
            lastSyncedAt = Date(); syncNotice = "已同步保存到健康要点记忆卡，将自动反哺每日快模型分析。"
            PersonalAssistantStore.shared.syncOverviewFromManagers(); return true
        } catch { syncNotice = "已保存在本机缓存，网络恢复后会自动同步。"; return false }
    }

    private func saveToLocalCache() { if let d = try? LunaJSON.encoder.encode(memory) { try? d.write(to: cacheFileURL, options: .atomic) } }

    private static func decodeServerMemory(from data: Data) -> LunaHealthMemory? {
        struct Env: Decodable { let updatedAt: String?; let focusMetrics: [String]?; let medications: [String]?; let doctorNotes: [String]?; let lifestyleRules: [String]?; let summary: String?; let sourceRecords: [LunaHealthMemorySourceRecord]?; let disclaimer: String? }
        guard let e = try? LunaJSON.decoder.decode(Env.self, from: data) else { return nil }
        return LunaHealthMemory(updatedAt: e.updatedAt ?? "", focusMetrics: e.focusMetrics ?? [], medications: e.medications ?? [], doctorNotes: e.doctorNotes ?? [], lifestyleRules: e.lifestyleRules ?? [], summary: e.summary ?? "", sourceRecords: e.sourceRecords ?? [], disclaimer: (e.disclaimer?.isEmpty == false) ? e.disclaimer! : LunaHealthMemory.defaultDisclaimer)
    }
}

// MARK: - 病历与体检资料上传视图

struct LunaMedicalUploadSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { LunaMedicalUploadContentView().padding(14) }
                .background(LunaColors.background.ignoresSafeArea()).navigationTitle("上传病历与体检资料").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
        }
    }
}

struct LunaMedicalUploadContentView: View {
    private var uploadStore = LunaMedicalUploadStore.shared, memoryStore = LunaHealthMemoryStore.shared
    @State private var showHealthMemoryEditor = false
    @State private var selectedCategory: LunaMedicalRecordCategory = .checkup
    @State private var recordDate = Date()
    @State private var noteText = ""
    @State private var pendingItems: [LunaStore.PendingAttachment] = []
    @State private var showFileImporter = false
    @State private var showCameraPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isUploading = false
    @State private var uploadProgressText = ""
    @State private var errorMessage: String? = nil
    @State private var successMessage: String? = nil

    private static var tsFmt: DateFormatter { LunaFormatters.fileTimestamp }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            healthMemoryCard
            VStack(alignment: .leading, spacing: 6) {
                PACardHeader(title: "永久归档到个人私密服务目录", icon: "externaldrive.badge.checkmark", updatedAt: uploadStore.lastUpdatedAt)
                Text("上传的病历、体检报告、化验单将自动归档到你已连接的个人服务私密目录，仅私密保存，不进公开库，方便 Luna Agent 随时结合历史帮你解读。")
                    .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            }.paSectionCard(padding: 12, radius: 13)

            VStack(alignment: .leading, spacing: 10) {
                Text("1. 选择资料（可多选）").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                HStack(spacing: 8) {
                    Button { showFileImporter = true } label: { sourceButtonLabel("folder.fill", "选文件", "PDF/文档") }.buttonStyle(.plain)
                    PhotosPicker(selection: $selectedPhotoItems, maxSelectionCount: 10, matching: .images) { sourceButtonLabel("photo.on.rectangle.angled", "选相册", "支持多选") }.buttonStyle(.plain)
                    Button {
                        #if os(iOS)
                        if VNDocumentCameraViewController.isSupported {
                            showCameraPicker = true
                        } else {
                            errorMessage = "当前设备暂不支持文稿扫描，请改用「选相册」或「选文件」上传。"
                        }
                        #else
                        errorMessage = "macOS 端请直接点击「选相册」或「选文件」上传。"
                        #endif
                    } label: { sourceButtonLabel("doc.viewfinder.fill", "扫描单据", "纠偏连拍") }.buttonStyle(.plain)
                }
                if !pendingItems.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(Array(pendingItems.enumerated()), id: \.offset) { idx, item in
                            HStack(spacing: 8) {
                                Image(systemName: item.isImage ? "photo" : "doc.fill").font(.caption).foregroundStyle(LunaColors.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.filename).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(1)
                                    Text(formatByteSize(item.data.count)).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                }
                                Spacer()
                                Button { pendingItems.remove(at: idx) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(LunaColors.secondaryText) }.buttonStyle(.plain)
                            }.padding(.horizontal, 10).padding(.vertical, 7).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }.padding(.top, 4)
                }
            }.paSectionCard(padding: 12, radius: 13)

            VStack(alignment: .leading, spacing: 10) {
                Text("2. 分类与备注").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(LunaMedicalRecordCategory.allCases) { cat in
                        let active = selectedCategory == cat
                        Button { selectedCategory = cat } label: {
                            HStack(spacing: 6) { Image(systemName: cat.icon).font(.caption); Text(cat.rawValue).font(.caption.weight(.semibold)).lineLimit(1); Spacer(minLength: 0) }
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .background(active ? LunaColors.accent.opacity(0.16) : LunaColors.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .foregroundStyle(active ? LunaColors.accent : LunaColors.primaryText)
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(active ? LunaColors.accent : .clear, lineWidth: 1))
                        }.buttonStyle(.plain)
                    }
                }
                DatePicker("检查/报告日期", selection: $recordDate, displayedComponents: .date).font(.caption).foregroundStyle(LunaColors.primaryText)
                TextField("补充一句备注（如：2026 年度体检、复查血常规）", text: $noteText, axis: .vertical)
                    .font(.subheadline).lineLimit(2...4).padding(10).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.paSectionCard(padding: 12, radius: 13)

            if let err = errorMessage, !err.isEmpty { LunaNoticeBanner(title: "提示", message: err, tone: .danger) }
            if let ok = successMessage, !ok.isEmpty { LunaNoticeBanner(title: "上传已提交", message: ok, tone: .success) }

            Button { Task { await performUpload() } } label: {
                HStack(spacing: 8) {
                    if isUploading { ProgressView().tint(.white) } else { Image(systemName: "icloud.and.arrow.up.fill") }
                    Text(isUploading ? (uploadProgressText.isEmpty ? "正在上传并归档..." : uploadProgressText) : "一键上传并归档").font(.subheadline.weight(.semibold))
                }.frame(maxWidth: .infinity).padding(.vertical, 13)
                .background((pendingItems.isEmpty || isUploading) ? LunaColors.secondaryText.opacity(0.35) : LunaColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.white)
            }.buttonStyle(.plain).disabled(pendingItems.isEmpty || isUploading)

            if !uploadStore.records.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("最近上传记录（共 \(uploadStore.records.count) 条）").font(.caption.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                        Spacer()
                        Text(PersonalAssistantRefreshTimeFormatter.label(for: uploadStore.lastUpdatedAt)).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText)
                    }
                    ForEach(uploadStore.records.prefix(LunaUIConfigStore.shared.current.assistant.medicalUploadPreviewLimit)) { rec in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                LunaStatusBadge(text: rec.category, tone: .accent)
                                Text(rec.recordDate).font(.caption2).foregroundStyle(LunaColors.secondaryText)
                                Spacer()
                                if let id = rec.issueIdentifier { Text(id).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText) }
                            }
                            Text(rec.filenames.joined(separator: "、")).font(.caption.weight(.medium)).foregroundStyle(LunaColors.primaryText).lineLimit(2)
                            if !rec.note.isEmpty { Text(rec.note).font(.caption2).foregroundStyle(LunaColors.secondaryText) }
                            Text(rec.statusText).font(.caption2).foregroundStyle(LunaColors.success)
                        }.paSectionCard(padding: 10, radius: 11)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { handleFileImport($0) }
        .onChange(of: selectedPhotoItems) { _, items in guard !items.isEmpty else { return }; Task { await loadPhotos(items) } }
        .fullScreenCover(isPresented: $showCameraPicker) {
            LunaDocumentScannerView(
                onScanPages: { images in
                    let ts = Self.tsFmt.string(from: Date())
                    Task {
                        let results: [LunaStore.PendingAttachment] = await Task.detached(priority: .userInitiated) {
                            images.enumerated().compactMap { idx, img in
                                guard let jpeg = Self.compressedJPEGData(from: img) else { return nil }
                                let suffix = images.count > 1 ? "_第\(idx + 1)页" : ""
                                return LunaStore.PendingAttachment(
                                    filename: "病历扫描_\(ts)\(suffix).jpg",
                                    mimeType: "image/jpeg",
                                    data: jpeg,
                                    isImage: true
                                )
                            }
                        }.value
                        if !results.isEmpty {
                            pendingItems.append(contentsOf: results)
                            errorMessage = nil
                        }
                    }
                },
                onError: { msg in
                    errorMessage = msg
                }
            ).ignoresSafeArea()
        }
        .sheet(isPresented: $showHealthMemoryEditor) { LunaHealthMemoryEditorSheet(initial: memoryStore.memory) { updated in Task { _ = await memoryStore.saveMemory(updated) } } }
        .task { await memoryStore.refreshFromServer() }
    }

    private var healthMemoryCard: some View {
        let mem = memoryStore.memory
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "heart.text.clipboard.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.teal)
                Text("个人健康要点记忆卡").font(.subheadline.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
                if mem.totalItemCount > 0 { LunaStatusBadge(text: "\(mem.totalItemCount) 项", tone: .accent) }
                Spacer(minLength: 4)
                Button { showHealthMemoryEditor = true } label: {
                    Label("编辑要点", systemImage: "pencil").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(LunaColors.accent.opacity(0.14), in: Capsule()).foregroundStyle(LunaColors.accent)
                }.buttonStyle(.plain)
            }
            if mem.isEmpty {
                Text("把体检关注的指标、常备药/补剂、医生叮嘱和作息注意点记在这里，每日快模型和主助手都会自动参考，不用每次重复说。")
                    .font(.caption).foregroundStyle(LunaColors.secondaryText).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if !mem.focusMetrics.isEmpty { memoryGroupRow("waveform.path.ecg", .red, "关注指标", mem.focusMetrics) }
                    if !mem.medications.isEmpty { memoryGroupRow("pills.fill", .blue, "常备药/补剂", mem.medications) }
                    if !mem.doctorNotes.isEmpty { memoryGroupRow("stethoscope", .teal, "医生叮嘱", mem.doctorNotes) }
                    if !mem.lifestyleRules.isEmpty { memoryGroupRow("moon.stars.fill", .indigo, "作息注意点", mem.lifestyleRules) }
                }
            }
            if let notice = memoryStore.syncNotice, !notice.isEmpty { Text(notice).font(.caption2).foregroundStyle(LunaColors.accent).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                Text("仅作日常健康参考，不构成医疗诊断").font(.caption2).foregroundStyle(LunaColors.secondaryText)
                Spacer(minLength: 4)
                if memoryStore.isLoading || memoryStore.isSaving { ProgressView().controlSize(.mini) }
                else { Text(PersonalAssistantRefreshTimeFormatter.label(for: memoryStore.lastSyncedAt, prefix: "同步于 ")).font(.caption2.monospacedDigit()).foregroundStyle(LunaColors.secondaryText.opacity(0.85)) }
            }
        }.paSectionCard().overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.teal.opacity(0.22), lineWidth: 1))
    }

    private func memoryGroupRow(_ icon: String, _ tint: Color, _ title: String, _ items: [String]) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon).font(.caption2.weight(.semibold)).foregroundStyle(tint).frame(width: 14).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(LunaColors.secondaryText)
                Text(items.joined(separator: " · ")).font(.caption).foregroundStyle(LunaColors.primaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.paInnerBox(padding: 8, radius: 9)
    }

    private func sourceButtonLabel(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.title3).foregroundStyle(LunaColors.accent)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(LunaColors.primaryText)
            Text(subtitle).font(.caption2).foregroundStyle(LunaColors.secondaryText)
        }.frame(maxWidth: .infinity).padding(.vertical, 12).background(LunaColors.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else {
            if case .failure(let err) = result { errorMessage = APIClient.friendlyErrorMessage(err, fallback: "未能读取所选文件，请重新选择。") }; return
        }
        Task {
            let loaded: [LunaStore.PendingAttachment] = await Task.detached(priority: .userInitiated) {
                urls.compactMap { url in
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
                    let mime = Self.mimeType(for: url.pathExtension.lowercased())
                    return LunaStore.PendingAttachment(filename: url.lastPathComponent, mimeType: mime, data: data, isImage: mime.hasPrefix("image/"))
                }
            }.value
            if !loaded.isEmpty { pendingItems.append(contentsOf: loaded); errorMessage = nil }
            else { errorMessage = "未能读取到所选文件内容，请重试。" }
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        let ts = Self.tsFmt.string(from: Date())
        for (i, item) in items.enumerated() {
            if let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty {
                let data: Data = await Task.detached(priority: .userInitiated) { LunaChatImageMemoryCache.downsampledThumbnail(from: raw, maxPixelSize: 2048)?.jpegData(compressionQuality: 0.82) ?? raw }.value
                pendingItems.append(LunaStore.PendingAttachment(filename: "健康资料_\(ts)_\(i + 1).jpg", mimeType: "image/jpeg", data: data, isImage: true))
            }
        }
        selectedPhotoItems = []; errorMessage = nil
    }

    private nonisolated static func compressedJPEGData(from image: UIImage) -> Data? {
        let maxSide: CGFloat = 2048, size = image.size
        guard max(size.width, size.height) > maxSide else { return image.jpegData(compressionQuality: 0.82) }
        let s = maxSide / max(size.width, size.height), ns = CGSize(width: size.width * s, height: size.height * s)
        return UIGraphicsImageRenderer(size: ns).image { _ in image.draw(in: CGRect(origin: .zero, size: ns)) }.jpegData(compressionQuality: 0.82)
    }

    private func performUpload() async {
        guard !pendingItems.isEmpty else { return }
        let maus = LunaMausBotStore.shared
        guard let primary = maus.primaryBot else { errorMessage = "尚未连接 Luna Agent 电脑端，请先扫码直连后再上传。"; return }
        isUploading = true; errorMessage = nil; successMessage = nil; defer { isUploading = false; uploadProgressText = "" }
        let dateStr = LunaContextManager.dayKey(for: recordDate), cleanNote = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        uploadProgressText = "正在上传 \(pendingItems.count) 份真实文件给 \(primary.name)..."
        let root = AppConfigStore.shared.config.paths.vaultRoot
        let healthDir = root.isEmpty ? "03-健康/个人病历与体检/" : "\(root)/03-健康/个人病历与体检/"
        let desc = "【个人健康资料归档】\(selectedCategory.rawValue) · \(dateStr)（\(pendingItems.count) 份）\n请将上方附带的真实文件按私密边界归档到 `\(healthDir)`，并帮我提炼关键异常指标与复查建议：\n- 分类：\(selectedCategory.rawValue)\n- 报告日期：\(dateStr)\n- 备注：\(cleanNote.isEmpty ? "无" : cleanNote)\n- 文件清单：\n" + pendingItems.map { "- \($0.filename)（\($0.mimeType)，约 \(max(1, $0.data.count / 1024)) KB）" }.joined(separator: "\n")
        let ok = await maus.sendMessageWithAttachments(to: primary, threadId: nil, text: desc, attachments: pendingItems.map { ($0.filename, $0.mimeType, $0.data, $0.isImage) })
        uploadStore.add(LunaMedicalUploadRecord(uploadedAt: Date(), recordDate: dateStr, category: selectedCategory.rawValue, filenames: pendingItems.map(\.filename), note: cleanNote, issueIdentifier: ok ? primary.name : nil, statusText: ok ? "已真实上传 \(pendingItems.count) 份附件并发送给 \(primary.name) 归档" : (maus.lastError ?? "上传失败，请检查 Luna Agent 连接状态")))
        if ok { successMessage = "已真实上传 \(pendingItems.count) 份病历/报告并发送给 \(primary.name) 归档解读。"; pendingItems = []; noteText = "" }
        else { errorMessage = maus.lastError ?? "上传失败，请确认 Luna Agent 连接状态。" }
    }

    private nonisolated static func mimeType(for ext: String) -> String {
        ["pdf":"application/pdf","jpg":"image/jpeg","jpeg":"image/jpeg","png":"image/png","heic":"image/heic","heif":"image/heif","webp":"image/webp","txt":"text/plain","md":"text/markdown","markdown":"text/markdown","doc":"application/msword","docx":"application/vnd.openxmlformats-officedocument.wordprocessingml.document","zip":"application/zip"][ext] ?? "application/octet-stream"
    }

    private func formatByteSize(_ b: Int) -> String { b < 1024 ? "\(b) B" : (b < 1_048_576 ? String(format: "%.1f KB", Double(b) / 1024) : String(format: "%.2f MB", Double(b) / 1_048_576)) }
}

#if os(iOS)
private struct LunaDocumentScannerView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onScanPages: ([UIImage]) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: LunaDocumentScannerView
        init(_ p: LunaDocumentScannerView) { parent = p }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var pages: [UIImage] = []
            pages.reserveCapacity(scan.pageCount)
            for idx in 0..<scan.pageCount {
                pages.append(scan.imageOfPage(at: idx))
            }
            if !pages.isEmpty {
                parent.onScanPages(pages)
            }
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onError("文稿扫描未能完成，请重试或改用相册选图。")
            parent.dismiss()
        }
    }
}
#else
private struct LunaDocumentScannerView: View {
    @Environment(\.dismiss) private var dismiss
    let onScanPages: ([UIImage]) -> Void
    let onError: (String) -> Void
    var body: some View {
        VStack(spacing: 12) {
            Text("macOS 端请使用「选文件」或「选相册」上传病历与体检报告").font(.subheadline).foregroundStyle(LunaColors.secondaryText)
            Button("关闭") { dismiss() }
        }.padding(24)
    }
}
#endif

private struct LunaHealthMemoryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss; let initial: LunaHealthMemory; let onSave: (LunaHealthMemory) -> Void
    @State private var focusMetrics: [String]; @State private var medications: [String]; @State private var doctorNotes: [String]; @State private var lifestyleRules: [String]
    @State private var newFocus = ""; @State private var newMed = ""; @State private var newDoc = ""; @State private var newRule = ""

    init(initial: LunaHealthMemory, onSave: @escaping (LunaHealthMemory) -> Void) {
        self.initial = initial; self.onSave = onSave
        _focusMetrics = State(initialValue: initial.focusMetrics); _medications = State(initialValue: initial.medications)
        _doctorNotes = State(initialValue: initial.doctorNotes); _lifestyleRules = State(initialValue: initial.lifestyleRules)
    }

    var body: some View {
        NavigationStack {
            Form {
                editableListSection("重点关注指标", "例如：尿酸偏高、空腹血糖、轻度脂肪肝", $focusMetrics, $newFocus)
                editableListSection("常备药 / 补剂", "例如：维生素 D3、鱼油、褪黑素", $medications, $newMed)
                editableListSection("医生叮嘱", "例如：少熬夜、半年复查血脂与肝功", $doctorNotes, $newDoc)
                editableListSection("作息与生活注意点", "例如：下午 3 点后不喝咖啡、晚间少酒", $lifestyleRules, $newRule)
                Section { Label("仅作日常健康参考，不构成医疗诊断。保存后会自动反哺每日快模型与主助手的健康建议。", systemImage: "info.circle").font(.caption).foregroundStyle(LunaColors.secondaryText) }
            }
            .navigationTitle("编辑个人健康要点").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        appendItem($newFocus, to: $focusMetrics); appendItem($newMed, to: $medications); appendItem($newDoc, to: $doctorNotes); appendItem($newRule, to: $lifestyleRules)
                        var next = initial; next.focusMetrics = focusMetrics; next.medications = medications; next.doctorNotes = doctorNotes; next.lifestyleRules = lifestyleRules
                        onSave(next); dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
    }

    private func editableListSection(_ title: String, _ placeholder: String, _ items: Binding<[String]>, _ input: Binding<String>) -> some View {
        Section(title) {
            ForEach(Array(items.wrappedValue.enumerated()), id: \.offset) { idx, item in
                HStack(spacing: 8) {
                    Text(item).font(.subheadline).foregroundStyle(LunaColors.primaryText); Spacer()
                    Button(role: .destructive) { items.wrappedValue.remove(at: idx) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red.opacity(0.8)) }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                TextField(placeholder, text: input).font(.subheadline).submitLabel(.done).onSubmit { appendItem(input, to: items) }
                Button("添加") { appendItem(input, to: items) }.font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                    .disabled(input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func appendItem(_ input: Binding<String>, to list: Binding<[String]>) {
        let t = input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if !list.wrappedValue.contains(t) { list.wrappedValue.append(t) }; input.wrappedValue = ""
    }
}
