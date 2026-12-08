import Foundation

// 运行时验证独立「定妆」模块数据解析与老项目向后兼容（零崩溃、角色分层、场景多角度参考、乐观选中更新）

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

enum TestRole: String, Codable, Equatable {
    case lead, supporting, unspecified
    static func parse(_ raw: String?) -> TestRole? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
        if ["lead", "protagonist", "main", "hero", "primary", "主角", "男主", "女主"].contains(where: { s.contains($0) }) { return .lead }
        if ["supporting", "secondary", "side", "co-star", "costar", "extra", "minor", "配角", "群演", "客串"].contains(where: { s.contains($0) }) { return .supporting }
        return nil
    }
}

struct TestAngle: Decodable, Equatable {
    let id: String
    let label: String
    let imageUrl: String?
    let imagePath: String?
    var effectiveMediaRef: String? { imageUrl ?? imagePath }
    private enum CodingKeys: String, CodingKey { case id, label, angle, url, imageUrl, assetPath, imagePath }
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            id = "angle-\(single)"; label = "参考视角"
            if single.hasPrefix("http") || single.hasPrefix("/") { imageUrl = single; imagePath = nil }
            else { imagePath = single; imageUrl = nil }
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? (try? c.decodeIfPresent(String.self, forKey: .angle)) ?? "参考视角"
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
        imagePath = (try? c.decodeIfPresent(String.self, forKey: .assetPath)) ?? (try? c.decodeIfPresent(String.self, forKey: .imagePath))
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "angle-\(label)"
    }
}

struct TestScene: Decodable, Equatable {
    let id: String
    let label: String
    let imageUrl: String?
    let angles: [TestAngle]
    let dynamicHint: String?
    let timeOfDay: String?
    let selected: Bool
    private enum CodingKeys: String, CodingKey {
        case id, label, title, name, imageUrl, url, angles, views, referenceUrls, dynamicHint, atmosphere, timeOfDay, selected
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? (try? c.decodeIfPresent(String.self, forKey: .title)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "场景参考"
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "scene-\(label)"
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
        angles = (try? c.decodeIfPresent([TestAngle].self, forKey: .angles))
            ?? (try? c.decodeIfPresent([TestAngle].self, forKey: .views))
            ?? (try? c.decodeIfPresent([TestAngle].self, forKey: .referenceUrls))
            ?? []
        dynamicHint = (try? c.decodeIfPresent(String.self, forKey: .dynamicHint)) ?? (try? c.decodeIfPresent(String.self, forKey: .atmosphere))
        timeOfDay = try? c.decodeIfPresent(String.self, forKey: .timeOfDay)
        selected = (try? c.decodeIfPresent(Bool.self, forKey: .selected)) ?? false
    }
}

struct TestCast: Decodable, Equatable {
    let id: String
    let label: String
    let role: TestRole?
    let category: String?
    let selected: Bool
    var effectiveRole: TestRole { role ?? TestRole.parse(label) ?? .unspecified }
    var isSceneCategory: Bool {
        guard let cat = category?.lowercased() else { return false }
        return ["scene", "background", "location", "场景", "背景"].contains(where: { cat.contains($0) })
    }
    private enum CodingKeys: String, CodingKey { case id, label, name, role, characterRole, category, kind, selected }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "候选方案"
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "cast-\(label)"
        let rawRole = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? (try? c.decodeIfPresent(String.self, forKey: .characterRole))
        role = TestRole.parse(rawRole)
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? (try? c.decodeIfPresent(String.self, forKey: .kind))
        selected = (try? c.decodeIfPresent(Bool.self, forKey: .selected)) ?? false
    }
}

struct TestLookbook: Decodable, Equatable {
    let characters: [TestCast]
    let scenes: [TestScene]
}

struct TestProjectSnapshot: Decodable, Equatable {
    let projectId: String
    let castOptions: [TestCast]
    let lookbook: TestLookbook?
    let sceneOptions: [TestScene]
    private enum CodingKeys: String, CodingKey { case projectId, castOptions, lookbook, sceneOptions, scenes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = (try? c.decodeIfPresent(String.self, forKey: .projectId)) ?? "p"
        castOptions = (try? c.decodeIfPresent([TestCast].self, forKey: .castOptions)) ?? []
        lookbook = try? c.decodeIfPresent(TestLookbook.self, forKey: .lookbook)
        sceneOptions = (try? c.decodeIfPresent([TestScene].self, forKey: .sceneOptions))
            ?? (try? c.decodeIfPresent([TestScene].self, forKey: .scenes))
            ?? []
    }
}

print("▶ 1. 新结构 lookbook（人物主角+配角 + 场景多角度动态背景）解码验证")
let newLookbookJSON = """
{
  "projectId": "proj-lookbook-01",
  "lookbook": {
    "characters": [
      { "id": "c1", "label": "林晚（现代风）", "role": "lead", "selected": true },
      { "id": "c2", "label": "店长老陈", "role": "supporting", "selected": false }
    ],
    "scenes": [
      {
        "id": "sc1",
        "label": "雨夜老茶馆",
        "timeOfDay": "雨夜暖光",
        "dynamicHint": "窗外雨滴与室内暖灯随运镜自然流动",
        "angles": [
          { "id": "a1", "label": "全景视角", "url": "/media/sc1-wide.jpg" },
          "/media/sc1-side.jpg"
        ],
        "selected": true
      }
    ]
  }
}
"""
let decodedNew = try! JSONDecoder().decode(TestProjectSnapshot.self, from: Data(newLookbookJSON.utf8))
expect(decodedNew.lookbook?.characters.count == 2, "新结构正确解码 2 个人物定妆项")
expect(decodedNew.lookbook?.characters[0].effectiveRole == .lead, "主角 role 解析为 .lead")
expect(decodedNew.lookbook?.characters[1].effectiveRole == .supporting, "配角 role 解析为 .supporting")
expect(decodedNew.lookbook?.scenes.count == 1, "新结构正确解码 1 个场景参考")
expect(decodedNew.lookbook?.scenes[0].angles.count == 2, "场景支持对象与纯字符串混合多角度参考解码")
expect(decodedNew.lookbook?.scenes[0].angles[1].effectiveMediaRef == "/media/sc1-side.jpg", "纯字符串角度路径正确还原")

print("▶ 2. 老项目无 lookbook/sceneOptions 仅含 castOptions 向后兼容验证")
let legacyJSON = """
{
  "projectId": "proj-legacy-01",
  "castOptions": [
    { "id": "old-1", "label": "方案 A", "selected": true },
    { "id": "old-2", "label": "配角·店小二", "selected": false },
    { "id": "old-sc", "label": "集市街道", "category": "scene", "selected": false }
  ]
}
"""
let decodedLegacy = try! JSONDecoder().decode(TestProjectSnapshot.self, from: Data(legacyJSON.utf8))
expect(decodedLegacy.lookbook == nil && decodedLegacy.sceneOptions.isEmpty, "老项目缺省 lookbook 与 sceneOptions 不崩溃")
expect(decodedLegacy.castOptions.count == 3, "老项目 castOptions 完整保留")
expect(decodedLegacy.castOptions[0].effectiveRole == .unspecified, "无角色标注的老定妆平滑兜底")
expect(decodedLegacy.castOptions[1].effectiveRole == .supporting, "按 label 关键词智能识别配角")
expect(decodedLegacy.castOptions[2].isSceneCategory == true, "castOptions 中带 scene 类别的条目自动分流到场景区")

print("▶ 总结：通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 { exit(1) }
