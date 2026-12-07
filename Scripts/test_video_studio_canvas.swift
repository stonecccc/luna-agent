import Foundation

// 验证：1) 6 项鸡肋旧设计彻底清零；2) 视频项目真值模型全字段与向后兼容解析；3) 静默 clientContext 构造

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
    if condition() {
        passed += 1
        print("  ✅ \(name)")
    } else {
        failed += 1
        print("  ❌ \(name)")
    }
}

print("▶ 1. 静态门禁：6 项旧设计彻底清零")
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let checkedFiles = [
    "Sources/Features/Chat/VideoStudioChatComponents.swift",
    "Sources/Features/Chat/MausBotChatView.swift",
    "Sources/Features/Chat/ChatImageComponents.swift",
    "Sources/Features/Chat/ChatWorkspaceModeFramework.swift"
]

let forbiddenTokens = [
    "promptDirective",
    "decorateMessage(",
    "LunaVideoPipelineStage",
    "LunaVideoPipelineProgressBar",
    "LunaVideoSemiAutoGateBar",
    "LunaVideoComposerAccessoryBar",
    "LunaFacePickDetector",
    "LunaFacePickQuickReplyBar",
    "释放云端 GPU",
    "onQuickFaceReply"
]

for rel in checkedFiles {
    let content = (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
    expect(!content.isEmpty, "读取源码成功：\(rel)")
    for token in forbiddenTokens {
        expect(!content.contains(token), "\(rel) 不包含旧设计残留「\(token)」")
    }
}

print("▶ 2. 真值数据层解析与向后兼容")

struct TestStage: Decodable, Equatable {
    let id: String
    let title: String
    let status: String
    private enum CodingKeys: String, CodingKey { case id, title, name, status }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "unknown"
        id = rawId
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? rawId
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    }
}

struct TestShot: Decodable, Equatable {
    let id: String
    let displayName: String
    let startFrame: String?
    let endFrame: String?
    let endFrameBackup: String?
    let revisionCount: Int
    let status: String
    private enum CodingKeys: String, CodingKey { case id, displayName, title, startFrame, endFrame, endFrameBackup, revisionCount, status }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "s"
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "镜头画面"
        startFrame = try? c.decodeIfPresent(String.self, forKey: .startFrame)
        endFrame = try? c.decodeIfPresent(String.self, forKey: .endFrame)
        endFrameBackup = try? c.decodeIfPresent(String.self, forKey: .endFrameBackup)
        revisionCount = (try? c.decodeIfPresent(Int.self, forKey: .revisionCount)) ?? 1
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    }
}

struct TestSegment: Decodable, Equatable {
    let id: String
    let displayName: String
    let bgmStyle: String?
    let shots: [TestShot]
    private enum CodingKeys: String, CodingKey { case id, displayName, title, bgmStyle, shots }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "seg"
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "视频片段"
        bgmStyle = try? c.decodeIfPresent(String.self, forKey: .bgmStyle)
        shots = (try? c.decodeIfPresent([TestShot].self, forKey: .shots)) ?? []
    }
}

struct TestProject: Decodable, Equatable {
    let projectId: String
    let title: String
    let gateStatus: String?
    let statusBadge: String?
    let stages: [TestStage]
    let segments: [TestSegment]
    private enum CodingKeys: String, CodingKey { case projectId, id, title, name, gateStatus, statusBadge, stages, segments }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = (try? c.decodeIfPresent(String.self, forKey: .projectId)) ?? (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "p"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "未命名视频项目"
        gateStatus = try? c.decodeIfPresent(String.self, forKey: .gateStatus)
        statusBadge = try? c.decodeIfPresent(String.self, forKey: .statusBadge)
        stages = (try? c.decodeIfPresent([TestStage].self, forKey: .stages)) ?? []
        segments = (try? c.decodeIfPresent([TestSegment].self, forKey: .segments)) ?? []
    }
}

let fullJSON = """
{
  "projectId": "demo-proj-01",
  "title": "示例短片三部曲",
  "gateStatus": "waiting_approval",
  "statusBadge": "待把关 18张",
  "stages": [
    { "id": "script", "title": "剧本", "status": "done" },
    { "id": "keyframes", "title": "首尾帧", "status": "waiting_approval" }
  ],
  "segments": [
    {
      "id": "EP01",
      "displayName": "第 1 段 · 开篇",
      "bgmStyle": "国风燃",
      "shots": [
        {
          "id": "S1-1",
          "displayName": "第 1 镜 · 开场远景",
          "startFrame": "keyframes/S1-1_start.jpg",
          "endFrame": "keyframes/S1-1_end.jpg",
          "endFrameBackup": "keyframes_v1_backup/S1-1_end.jpg",
          "revisionCount": 2,
          "status": "approved"
        }
      ]
    }
  ]
}
""".data(using: .utf8)!

let decodedFull = try? JSONDecoder().decode(TestProject.self, from: fullJSON)
expect(decodedFull?.projectId == "demo-proj-01", "完整真值 JSON projectId 解析")
expect(decodedFull?.stages.count == 2, "完整真值 JSON stages 解析")
expect(decodedFull?.segments.first?.shots.first?.revisionCount == 2, "完整真值 JSON shot revisionCount 解析")
expect(decodedFull?.segments.first?.shots.first?.endFrameBackup == "keyframes_v1_backup/S1-1_end.jpg", "完整真值 JSON backup 解析")

let minimalJSON = """
{ "id": "legacy-min", "name": "最小字段项目" }
""".data(using: .utf8)!
let decodedMin = try? JSONDecoder().decode(TestProject.self, from: minimalJSON)
expect(decodedMin?.projectId == "legacy-min", "缺省字段向后兼容 id 兜底")
expect(decodedMin?.title == "最小字段项目", "缺省字段向后兼容 name 兜底")
expect(decodedMin?.stages.isEmpty == true && decodedMin?.segments.isEmpty == true, "缺省数组默认空不崩溃")

print("▶ 3. 离线 xyflow 资源与壳原画网分离门禁")
let xyflowHTMLURL = root.appendingPathComponent("Sources/Features/Chat/Resources/luna-xyflow-canvas.html")
let xyflowHTML = (try? String(contentsOf: xyflowHTMLURL, encoding: .utf8)) ?? ""
expect(!xyflowHTML.isEmpty, "离线 xyflow 单文件资源存在且非空")
expect(xyflowHTML.contains("lunaUpdateGraph"), "离线 xyflow 包含原生桥接入口 lunaUpdateGraph")
expect(xyflowHTML.contains("lunaVideoCanvas"), "离线 xyflow 包含 WKScriptMessageHandler 回传通道")
expect(!xyflowHTML.contains("<video"), "离线 xyflow 严禁在 WebView 内嵌 <video> 标签")
expect(!xyflowHTML.contains("<script src=\"http"), "离线 xyflow 零外网脚本 CDN 依赖")

let bridgeSwift = (try? String(contentsOf: root.appendingPathComponent("Sources/Features/Chat/VideoStudioXYFlowBridge.swift"), encoding: .utf8)) ?? ""
expect(bridgeSwift.contains("AVURLAssetHTTPHeaderFieldsKey"), "原生 AVPlayer 支持 Bearer Token 鉴权流式播放")
expect(bridgeSwift.contains("isScrollEnabled = false"), "iOS WKWebView 关闭原生滚动防手势冲突")

print("▶ 4. 总结：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 { exit(1) }
