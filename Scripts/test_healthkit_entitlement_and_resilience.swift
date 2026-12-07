#!/usr/bin/env swift
import Foundation

// 回归门禁：确保 Luna Agent（iOS 端）HealthKit 权限、打包预签防丢失机制与健康管理器抗并发/防空覆盖保护永不回归
// 运行方式：swift Scripts/test_healthkit_entitlement_and_resilience.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readText(_ rel: String) -> String {
    let url = rootURL.appendingPathComponent(rel)
    guard let s = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取文件: \(url.path)\n", stderr)
        exit(1)
    }
    return s
}

let phoneEntitlements = readText("Info/Phone.entitlements")
let phonePlist = readText("Info/Phone.plist")
let pbxproj = readText("PiLink.xcodeproj/project.pbxproj")
let releaseScript = readText("Build/release_ios_tf.sh")
let healthMgr = readText("Sources/Features/PersonalAssistant/Services/LunaHealthManager.swift")

var passed = 0
var failed = 0

func expect(_ name: String, _ cond: Bool) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

expect("01 Phone.entitlements 包含 com.apple.developer.healthkit", phoneEntitlements.contains("<key>com.apple.developer.healthkit</key>"))
expect("02 Phone.entitlements 包含 iCloud KVS 权限", phoneEntitlements.contains("<key>com.apple.developer.ubiquity-kvstore-identifier</key>"))
expect("03 Phone.plist 包含 NSHealthShareUsageDescription", phonePlist.contains("<key>NSHealthShareUsageDescription</key>"))
expect("04 project.pbxproj 绑定 Info/Phone.entitlements (Debug+Release)", pbxproj.components(separatedBy: "CODE_SIGN_ENTITLEMENTS = Info/Phone.entitlements;").count >= 3)
expect("05 release_ios_tf.sh 在 exportArchive 前预签嵌入 Phone.entitlements", releaseScript.contains("codesign --force --sign - --entitlements Info/Phone.entitlements"))
expect("06 release_ios_tf.sh 导出 IPA 后强校验 com.apple.developer.healthkit", releaseScript.contains("grep -q \"com.apple.developer.healthkit\""))
expect("07 release_ios_tf.sh 导出 IPA 后强校验 com.apple.developer.ubiquity-kvstore-identifier", releaseScript.contains("grep -q \"com.apple.developer.ubiquity-kvstore-identifier\""))
expect("08 LunaHealthManager 授权请求具备 single-flight 并发去重", healthMgr.contains("inFlightAuthTask"))
expect("09 LunaHealthManager 同日空查询严禁覆盖本机已有健康缓存", healthMgr.contains("!snap.hasAnyHealthData && snapshot.hasAnyHealthData && snap.dayKey == snapshot.dayKey"))
expect("10 LunaHealthManager 错误文案去技术黑话（不透出 localizedDescription 英文报错）", !healthMgr.contains("qErr.localizedDescription") && !healthMgr.contains("$0.localizedDescription"))

print("\nHealthKit Resilience Summary: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
