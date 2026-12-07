#!/usr/bin/env swift
import Foundation

// 直接抽取并编译运行生产代码 Sources/Core/Sync/LunaICloudSyncStore.swift 的核心同步引擎，
// 覆盖：安全红线脱敏、历史敏感字段剥离与向后兼容、分区级冲突合并、
// 新设备首次启动（captureLocalPayload）防覆盖老设备设置、未登录/关闭 iCloud 静默本地降级、以及体积超限裁剪保护。
// 运行方式：swift Scripts/test_icloud_sync.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = rootURL.appendingPathComponent("Sources/Core/Sync/LunaICloudSyncStore.swift")

guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
    fputs("❌ 无法读取生产源码: \(sourceURL.path)\n", stderr)
    exit(1)
}

let beginMarker = "// BEGIN_LUNA_ICLOUD_SYNC_CORE"
let endMarker = "// END_LUNA_ICLOUD_SYNC_CORE"
guard let startRange = source.range(of: beginMarker),
      let endRange = source.range(of: endMarker),
      startRange.upperBound < endRange.lowerBound else {
    fputs("❌ 未在生产源码中找到 \(beginMarker) ... \(endMarker) 标记\n", stderr)
    exit(1)
}

let coreCode = String(source[startRange.upperBound..<endRange.lowerBound])

let harnessCode = """
import Foundation

\(coreCode)

final class InMemoryKVStore: LunaKeyValueStoreProtocol {
    var storage: [String: Data] = [:]
    var writeCount: Int = 0
    var syncCount: Int = 0

    func data(forKey key: String) -> Data? { storage[key] }
    func set(_ data: Data?, forKey key: String) {
        writeCount += 1
        if let data { storage[key] = data } else { storage.removeValue(forKey: key) }
    }
    @discardableResult func synchronize() -> Bool {
        syncCount += 1
        return true
    }
}

var failed = 0
var passed = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        fputs("❌ FAIL: \\(msg)\\n", stderr)
    }
}

// 1. 安全红线：严禁任何明文密钥、口令、Bearer、私钥或带凭据 URL 写入 iCloud KVStore
do {
    let fakeOpenAIKey = ["sk", "liveSecretToken1234567890"].joined(separator: "-")
    let fakeGhToken = ["ghp", "1234567890abcdef123456"].joined(separator: "_")
    let fakeBearer = "Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
    let dirtyPayload = LunaICloudSyncPayload(
        updatedAt: 100,
        deviceTag: "iPhone",
        primaryBotAvatarSkin: "kitty",
        primaryBotAvatarSkinUpdatedAt: 100,
        botAvatarOverrides: ["bot-1": fakeOpenAIKey, "bot-2": "emoji:✨", "bot-3": fakeBearer],
        botAvatarOverridesUpdatedAt: 100,
        officeNameOverrides: ["office-1": "https://admin:superpass@relay.example.com/v1?api_key=\\(fakeGhToken)", "office-2": "默认画布"],
        officeOverridesUpdatedAt: 100
    )

    let encoded = LunaICloudSyncSanitizer.encodeBounded(dirtyPayload)
    expect(encoded != nil, "脱敏编码应成功返回 Data")
    let rawText = encoded.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    expect(!rawText.contains(fakeOpenAIKey), "KVStore 编码字节绝不能包含 OpenAI 风格密钥")
    expect(!rawText.contains(fakeGhToken), "KVStore 编码字节绝不能包含 GitHub Token")
    expect(!rawText.contains("eyJhbGciOi"), "KVStore 编码字节绝不能包含 Bearer Token")
    expect(!rawText.contains("superpass"), "KVStore 编码字节绝不能包含 URL userinfo 密码")
    expect(rawText.contains("emoji:✨"), "合法头像覆盖应保留")
    expect(rawText.contains("默认画布"), "合法画布名称应保留")
}

// 2. 100% 向后兼容 + 历史敏感/废弃字段自动剥离（私有域名、昵称、助手名、quickPrompts、pinnedBotIds 绝不再上云）
do {
    let legacyJSON = #\"\"\"
    {
        "primaryBotAvatarSkin": "kitty",
        "primaryBotAvatarSkinUpdatedAt": 123,
        "deploymentPreference": {
            "deploymentModeRaw": "private-deployment",
            "relayBaseURL": "https://private.internal.example.com",
            "relayAPIFormat": "openai",
            "profileName": "私有助手名",
            "userNickname": "私人昵称",
            "updatedAt": 123
        },
        "pinnedBotIds": ["bot-1"],
        "pinnedBotIdsUpdatedAt": 123,
        "quickPrompts": [{"id": "q1", "title": "旧指令", "prompt": "旧内容", "updatedAt": 123, "isDeleted": false}]
    }
    \"\"\"#.data(using: .utf8)!
    let decoded = try? JSONDecoder().decode(LunaICloudSyncPayload.self, from: legacyJSON)
    expect(decoded != nil, "包含历史敏感/废弃字段的旧版 JSON 必须无损解码")
    expect(decoded?.schemaVersion == 1, "缺失 schemaVersion 应回退默认 1")
    expect(decoded?.primaryBotAvatarSkin == "kitty", "合法外观字段应正确还原")

    let reencodedText = decoded.flatMap { LunaICloudSyncSanitizer.encodeBounded($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    expect(!reencodedText.contains("deploymentPreference"), "重新编码后绝不能包含 deploymentPreference")
    expect(!reencodedText.contains("private.internal.example.com"), "重新编码后绝不能包含私有域名")
    expect(!reencodedText.contains("userNickname"), "重新编码后绝不能包含 userNickname")
    expect(!reencodedText.contains("profileName"), "重新编码后绝不能包含 profileName")
    expect(!reencodedText.contains("pinnedBotIds"), "重新编码后绝不能包含废弃字段 pinnedBotIds")
    expect(!reencodedText.contains("quickPrompts"), "重新编码后绝不能包含废弃字段 quickPrompts")
}

// 3. 分区级冲突合并：iPhone 改皮肤与隐藏看板 + Mac 改工作台与自动精简模式，互不覆盖
do {
    let iphoneLocal = LunaICloudSyncPayload(
        updatedAt: 200,
        deviceTag: "iPhone",
        primaryBotAvatarSkin: "crescent",
        primaryBotAvatarSkinUpdatedAt: 200,
        chatWorkspaceOverrides: ["bot-a": "standard"],
        chatWorkspaceUpdatedAt: 100,
        contextAutoCompactMode: "off",
        contextAutoCompactUpdatedAt: 100,
        hiddenBoardThreadIds: ["thread-1", "thread-2"],
        hiddenBoardThreadIdsUpdatedAt: 200
    )
    let macRemote = LunaICloudSyncPayload(
        updatedAt: 210,
        deviceTag: "Mac",
        primaryBotAvatarSkin: "mochi",
        primaryBotAvatarSkinUpdatedAt: 100,
        chatWorkspaceOverrides: ["bot-a": "videoStudio"],
        chatWorkspaceEnabledOverrides: ["videoStudio": true],
        chatWorkspaceUpdatedAt: 210,
        contextAutoCompactMode: "balanced",
        contextAutoCompactUpdatedAt: 210,
        hiddenBoardThreadIds: ["thread-1"],
        hiddenBoardThreadIdsUpdatedAt: 100
    )

    let res = LunaICloudSyncMerger.merge(local: iphoneLocal, remote: macRemote)
    expect(res.merged.primaryBotAvatarSkin == "crescent", "较新的 iPhone 皮肤应保留")
    expect(res.merged.hiddenBoardThreadIds == ["thread-1", "thread-2"], "较新的 iPhone 看板隐藏列表应保留")
    expect(res.merged.chatWorkspaceOverrides["bot-a"] == "videoStudio", "较新的 Mac 工作台偏好应合入本地")
    expect(res.merged.chatWorkspaceEnabledOverrides["videoStudio"] == true, "较新的 Mac 工作台开关应合入本地")
    expect(res.merged.contextAutoCompactMode == "balanced", "较新的 Mac 长对话精简模式应合入本地")
    expect(res.localChanged == true, "本地收到了 Mac 的改动应标记 localChanged")
    expect(res.remoteChanged == true, "本地较新字段需回推应标记 remoteChanged")
}

// 4. P1-1 核心防回归：新设备 B 首次启动（本地快照为空）绝不覆盖老设备 A 的远端设置
do {
    let suiteA = "luna.test.icloud.deviceA.\\(UUID().uuidString)"
    let suiteB = "luna.test.icloud.deviceB.\\(UUID().uuidString)"
    let defaultsA = UserDefaults(suiteName: suiteA)!
    let defaultsB = UserDefaults(suiteName: suiteB)!
    defer {
        defaultsA.removePersistentDomain(forName: suiteA)
        defaultsB.removePersistentDomain(forName: suiteB)
    }

    let sharedKV = InMemoryKVStore()
    let engineA = LunaICloudSyncEngine(kvStore: sharedKV, localDefaults: defaultsA, accountAvailableProvider: { true })
    let engineB = LunaICloudSyncEngine(kvStore: sharedKV, localDefaults: defaultsB, accountAvailableProvider: { true })

    // 老设备 A 在 T=1000 做了真实设置并推上 iCloud
    let deviceASettings = LunaICloudSyncPayload(
        updatedAt: 1000,
        deviceTag: "Mac",
        primaryBotAvatarSkin: "crescent",
        primaryBotAvatarSkinUpdatedAt: 1000,
        botAvatarOverrides: ["bot-design": "emoji:🎨"],
        botAvatarOverridesUpdatedAt: 1000,
        officeNameOverrides: ["main": "工作画布"],
        officeAppearanceOverrides: ["main": "warm"],
        officeOverridesUpdatedAt: 1000,
        chatWorkspaceOverrides: ["bot-design": "studio"],
        chatWorkspaceEnabledOverrides: ["studio": true],
        chatWorkspaceUpdatedAt: 1000,
        contextAutoCompactMode: "aggressive",
        contextAutoCompactUpdatedAt: 1000,
        hiddenBoardThreadIds: ["t-archived"],
        hiddenBoardThreadIdsUpdatedAt: 1000
    )
    expect(engineA.pushLocalSnapshot(deviceASettings) == true, "设备 A 应成功推送真实设置到 iCloud")
    let kvWritesBeforeB = sharedKV.writeCount

    // 新设备 B 首次冷启动：本地快照为空，各 Store 均为出厂默认值，当前时间 T=5000 远晚于 T=1000
    expect(engineB.hasSavedLocalSnapshot == false, "新设备 B 首次启动前不应存在本地快照")
    let deviceBFactoryDefaults = LunaICloudLocalPreferencesSnapshot(
        deviceTag: "iPhone",
        primaryBotAvatarSkin: "mochi",
        botAvatarOverrides: [:],
        officeNameOverrides: [:],
        officeAppearanceOverrides: [:],
        chatWorkspaceOverrides: [:],
        chatWorkspaceEnabledOverrides: [:],
        contextAutoCompactMode: "off",
        hiddenBoardThreadIds: []
    )
    let capturedB = engineB.captureLocalPayload(from: deviceBFactoryDefaults, changedSection: nil, now: 5000)

    // 断言：新设备出厂默认值所有分区时间戳必须严格为 0
    expect(capturedB.primaryBotAvatarSkinUpdatedAt == 0, "新设备首次启动主助手皮肤出厂默认值时间戳必须为 0")
    expect(capturedB.botAvatarOverridesUpdatedAt == 0, "新设备首次启动助手头像出厂默认值时间戳必须为 0")
    expect(capturedB.officeOverridesUpdatedAt == 0, "新设备首次启动办公室出厂默认值时间戳必须为 0")
    expect(capturedB.chatWorkspaceUpdatedAt == 0, "新设备首次启动工作台出厂默认值时间戳必须为 0")
    expect(capturedB.contextAutoCompactUpdatedAt == 0, "新设备首次启动自动精简出厂默认值时间戳必须为 0")
    expect(capturedB.hiddenBoardThreadIdsUpdatedAt == 0, "新设备首次启动隐藏看板出厂默认值时间戳必须为 0")
    expect(capturedB.hasMeaningfulContent == false, "新设备出厂默认快照不应视为有意义改动")

    // 执行首次拉取合并：必须完全采用设备 A 的远端设置，且严禁回写覆盖 KVStore
    let (mergeRes, didSync) = engineB.pullAndMerge(currentLocal: capturedB)
    expect(didSync == true, "新设备 B 首次同步应连接云端")
    expect(mergeRes.localChanged == true, "新设备 B 应采用远端设置并标记 localChanged=true")
    expect(mergeRes.remoteChanged == false, "新设备 B 绝不能覆盖老设备远端设置（remoteChanged 必须为 false）")
    expect(sharedKV.writeCount == kvWritesBeforeB, "新设备 B 首次启动合并绝不能向 KVStore 写入覆盖远端")
    expect(mergeRes.merged.primaryBotAvatarSkin == "crescent", "新设备 B 必须采用设备 A 的皮肤 crescent")
    expect(mergeRes.merged.botAvatarOverrides["bot-design"] == "emoji:🎨", "新设备 B 必须采用设备 A 的自定义头像")
    expect(mergeRes.merged.officeNameOverrides["main"] == "工作画布", "新设备 B 必须采用设备 A 的画布名")
    expect(mergeRes.merged.chatWorkspaceOverrides["bot-design"] == "studio", "新设备 B 必须采用设备 A 的工作台偏好")
    expect(mergeRes.merged.contextAutoCompactMode == "aggressive", "新设备 B 必须采用设备 A 的自动精简模式")
    expect(mergeRes.merged.hiddenBoardThreadIds == ["t-archived"], "新设备 B 必须采用设备 A 的看板隐藏列表")

    // 首次同步后，用户在设备 B 主动修改皮肤，此时才应以新时间戳回推云端
    var deviceBUserChanged = deviceBFactoryDefaults
    deviceBUserChanged.primaryBotAvatarSkin = "kitty"
    deviceBUserChanged.botAvatarOverrides = mergeRes.merged.botAvatarOverrides
    deviceBUserChanged.officeNameOverrides = mergeRes.merged.officeNameOverrides
    deviceBUserChanged.officeAppearanceOverrides = mergeRes.merged.officeAppearanceOverrides
    deviceBUserChanged.chatWorkspaceOverrides = mergeRes.merged.chatWorkspaceOverrides
    deviceBUserChanged.chatWorkspaceEnabledOverrides = mergeRes.merged.chatWorkspaceEnabledOverrides
    deviceBUserChanged.contextAutoCompactMode = mergeRes.merged.contextAutoCompactMode
    deviceBUserChanged.hiddenBoardThreadIds = mergeRes.merged.hiddenBoardThreadIds

    let capturedAfterEdit = engineB.captureLocalPayload(from: deviceBUserChanged, changedSection: "avatarSkin", now: 6000)
    expect(capturedAfterEdit.primaryBotAvatarSkin == "kitty", "用户主动修改的皮肤应写入载荷")
    expect(capturedAfterEdit.primaryBotAvatarSkinUpdatedAt == 6000, "用户主动修改的分区应获得最新时间戳")
    expect(capturedAfterEdit.contextAutoCompactUpdatedAt == 1000, "未改动的分区应保持来自设备 A 的时间戳")
    let (pushMergeRes, _) = engineB.pullAndMerge(currentLocal: capturedAfterEdit)
    expect(pushMergeRes.remoteChanged == true, "用户主动修改后应回推云端")
    expect(engineA.loadRemotePayload()?.primaryBotAvatarSkin == "kitty", "设备 A 应能读到设备 B 的新皮肤")
    expect(engineA.loadRemotePayload()?.contextAutoCompactMode == "aggressive", "设备 A 未被改动的高级设置应保持不变")
}

// 5. P1-1 进阶场景：新设备 B 先在未登录 iCloud 时冷启动，稍后登录 iCloud 依然不覆盖老设备 A
do {
    let suiteB = "luna.test.icloud.delayedLogin.\\(UUID().uuidString)"
    let defaultsB = UserDefaults(suiteName: suiteB)!
    defer { defaultsB.removePersistentDomain(forName: suiteB) }

    let sharedKV = InMemoryKVStore()
    let remoteA = LunaICloudSyncPayload(
        updatedAt: 1000,
        deviceTag: "Mac",
        primaryBotAvatarSkin: "crescent",
        primaryBotAvatarSkinUpdatedAt: 1000,
        contextAutoCompactMode: "balanced",
        contextAutoCompactUpdatedAt: 1000
    )
    sharedKV.storage[LunaICloudSyncEngine.kvPayloadKey] = LunaICloudSyncSanitizer.encodeBounded(remoteA)

    var isLoggedIn = false
    let engineB = LunaICloudSyncEngine(kvStore: sharedKV, localDefaults: defaultsB, accountAvailableProvider: { isLoggedIn })
    let factoryB = LunaICloudLocalPreferencesSnapshot(
        deviceTag: "iPhone",
        primaryBotAvatarSkin: "mochi",
        contextAutoCompactMode: "off"
    )

    // 阶段 1：未登录 iCloud 时冷启动
    let offlineCap = engineB.captureLocalPayload(from: factoryB, changedSection: nil, now: 2000)
    let (_, syncedOffline) = engineB.pullAndMerge(currentLocal: offlineCap)
    expect(syncedOffline == false, "未登录时应静默本地降级")

    // 阶段 2：稍后登录 iCloud（用户仍未手动修改任何设置）
    isLoggedIn = true
    let onlineCap = engineB.captureLocalPayload(from: factoryB, changedSection: nil, now: 3000)
    expect(onlineCap.primaryBotAvatarSkinUpdatedAt == 0, "登录后未手动改动过皮肤，时间戳仍应为 0")
    expect(onlineCap.contextAutoCompactUpdatedAt == 0, "登录后未手动改动过精简模式，时间戳仍应为 0")
    let (mergeRes, syncedOnline) = engineB.pullAndMerge(currentLocal: onlineCap)
    expect(syncedOnline == true, "登录后应完成云端合并")
    expect(mergeRes.merged.primaryBotAvatarSkin == "crescent", "登录后应采纳设备 A 的皮肤，不覆盖远端")
    expect(mergeRes.merged.contextAutoCompactMode == "balanced", "登录后应采纳设备 A 的精简模式，不覆盖远端")
    expect(mergeRes.remoteChanged == false, "登录后不应回写覆盖远端")
}

// 6. 未登录 iCloud 静默本地降级
do {
    let suiteName = "luna.test.icloud.unavailable.\\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let kv = InMemoryKVStore()
    let engine = LunaICloudSyncEngine(kvStore: kv, localDefaults: defaults, accountAvailableProvider: { false })

    expect(engine.availability == .unavailable, "未登录 iCloud 时应识别为 unavailable")
    let local = LunaICloudSyncPayload(updatedAt: 500, primaryBotAvatarSkin: "miniBot", primaryBotAvatarSkinUpdatedAt: 500)
    let pushed = engine.pushLocalSnapshot(local)
    expect(pushed == false, "未登录 iCloud 时 pushLocalSnapshot 返回 false 且静默降级")
    expect(kv.writeCount == 0, "未登录 iCloud 时绝不写入 KVStore")
    expect(engine.loadLocalSnapshot().primaryBotAvatarSkin == "miniBot", "本地快照必须已安全落盘")

    let (mergeRes, didSyncCloud) = engine.pullAndMerge(currentLocal: local)
    expect(didSyncCloud == false, "未登录 iCloud 时 pullAndMerge 标记 didSyncCloud=false")
    expect(mergeRes.merged.primaryBotAvatarSkin == "miniBot", "降级模式下本地数据保持完整")
}

// 7. 关闭 iCloud 开关静默降级 + 重新打开自动恢复双向同步
do {
    let suiteName = "luna.test.icloud.toggle.\\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let kv = InMemoryKVStore()
    let engine = LunaICloudSyncEngine(kvStore: kv, localDefaults: defaults, accountAvailableProvider: { true })

    engine.isEnabled = false
    expect(engine.availability == .disabled, "关闭开关后应进入 disabled 状态")
    let local = LunaICloudSyncPayload(updatedAt: 600, primaryBotAvatarSkin: "kitty", primaryBotAvatarSkinUpdatedAt: 600)
    expect(engine.pushLocalSnapshot(local) == false, "关闭开关时不写 KVStore")
    expect(kv.writeCount == 0, "关闭开关时 KVStore 写次数必须为 0")

    // 模拟另一台设备已经把数据写入 KVStore
    let remote = LunaICloudSyncPayload(
        updatedAt: 650,
        primaryBotAvatarSkin: "mochi",
        primaryBotAvatarSkinUpdatedAt: 500,
        hiddenBoardThreadIds: ["thread-hidden"],
        hiddenBoardThreadIdsUpdatedAt: 650
    )
    kv.storage[LunaICloudSyncEngine.kvPayloadKey] = LunaICloudSyncSanitizer.encodeBounded(remote)

    // 用户重新开启 iCloud 同步
    engine.isEnabled = true
    expect(engine.availability == .ready, "重新开启后应恢复 ready")
    let (mergeRes, didSync) = engine.pullAndMerge(currentLocal: local)
    expect(didSync == true, "重新开启后 pullAndMerge 应完成云端同步")
    expect(mergeRes.merged.primaryBotAvatarSkin == "kitty", "本地更新的皮肤应保留")
    expect(mergeRes.merged.hiddenBoardThreadIds == ["thread-hidden"], "远端更新的看板隐藏偏好应拉回本地")
    expect(kv.writeCount >= 1, "合并后较新的本地字段应回推到 KVStore")
}

// 8. 体积超限自动裁剪保护
do {
    var huge = LunaICloudSyncPayload(updatedAt: 900, primaryBotAvatarSkin: "crescent", primaryBotAvatarSkinUpdatedAt: 900)
    huge.hiddenBoardThreadIds = (0..<200).map { "thread-very-long-identifier-\\(String(repeating: "x", count: 40))-\\($0)" }
    huge.hiddenBoardThreadIdsUpdatedAt = 900
    huge.botAvatarOverrides = Dictionary(uniqueKeysWithValues: (0..<100).map { ("bot-\\($0)", "emoji:✨-\\(String(repeating: "a", count: 50))") })
    huge.botAvatarOverridesUpdatedAt = 900
    let bounded = LunaICloudSyncSanitizer.encodeBounded(huge, maxBytes: 2048)
    expect(bounded != nil, "超限载荷应自动裁剪后成功编码")
    expect((bounded?.count ?? 99999) <= 2048, "裁剪后的字节数必须严格 <= maxBytes")
    let decoded = bounded.flatMap { try? JSONDecoder().decode(LunaICloudSyncPayload.self, from: $0) }
    expect(decoded?.primaryBotAvatarSkin == "crescent", "裁剪后核心外观偏好必须完整保留")
}

if failed == 0 {
    print("✅ PASS: iCloud 多端同步与首次启动防覆盖单测全通过 (\\(passed)/\\(passed))")
    exit(0)
} else {
    fputs("❌ FAILED: \\(failed) 项失败, \\(passed) 项通过\\n", stderr)
    exit(1)
}
"""

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-icloud-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let srcFile = tmpDir.appendingPathComponent("main.swift")
let binFile = tmpDir.appendingPathComponent("test_runner")
try harnessCode.write(to: srcFile, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [srcFile.path, "-o", binFile.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ 单测编译失败\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binFile
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
