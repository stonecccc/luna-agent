#!/usr/bin/env swift
import Foundation

// 定位火星坐标纠偏（排除港澳台）+ 精度过滤与地名刷新回归单测
// 运行方式：swift Scripts/test_location_gcj02_and_accuracy.swift

let scriptURL = URL(fileURLWithPath: #filePath)
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

func readSource(_ relativePath: String) -> String {
    let url = rootURL.appendingPathComponent(relativePath)
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
        fputs("❌ 无法读取源码: \(url.path)\n", stderr)
        exit(1)
    }
    return content
}

var passed = 0
var failed = 0
func expect(_ cond: Bool, _ name: String) {
    if cond {
        print("✅ PASS [\(name)]")
        passed += 1
    } else {
        fputs("❌ FAIL [\(name)]\n", stderr)
        failed += 1
    }
}

// MARK: - 1. 源码接线与边界门禁

let mapViewSrc = readSource("Sources/Features/PersonalAssistant/Views/LunaLocationTrackDetailView.swift")
let ctxSrc = readSource("Sources/Features/PersonalAssistant/Services/LunaContextManager.swift")
    + "\n" + readSource("Sources/Features/PersonalAssistant/Services/LunaContextManager+LocationDelegate.swift")
let storeSrc = readSource("Sources/Features/PersonalAssistant/Services/LunaLocationTrackStore.swift")

expect(
    mapViewSrc.contains("LunaCoordinateTransform.mapDisplayCoordinates(")
        && mapViewSrc.contains("LunaCoordinateTransform.wgs84ToGcj02IfMainlandChina(")
        && mapViewSrc.contains("UserAnnotation()"),
    "门禁1: 地图展示层接入 GCJ-02 纠偏并加上系统原生 UserAnnotation 蓝点对照"
)
expect(
    !storeSrc.contains("wgs84ToGcj02") && !ctxSrc.contains("wgs84ToGcj02"),
    "门禁2: 原始轨迹存储与 CLGeocoder 保持纯净 WGS-84，绝不误转 GCJ-02"
)
expect(
    ctxSrc.contains("LunaLocationAccuracyPolicy.selectBestCurrentLocation(")
        && ctxSrc.contains("LunaLocationAccuracyPolicy.shouldReverseGeocode("),
    "门禁3: LunaContextManager 接入精度/过期点过滤与高精度收敛跳过冷却重算地名"
)
expect(
    ctxSrc.contains("isReducedLocationAccuracy")
        && ctxSrc.contains("accuracyAuthorization == .reducedAccuracy")
        && mapViewSrc.contains("isReducedLocationAccuracy")
        && mapViewSrc.contains("开启精确位置"),
    "门禁4: 检测 reducedAccuracy 并提供简洁大白话「开启精确位置」提示与入口"
)

// MARK: - 2. 运行时真实核心逻辑单测（直接编译执行 LunaCoordinateTransform.swift）

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("luna-loc-gcj02-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let harnessCode = """
import CoreLocation
import Foundation

@main
struct LocationAccuracyRunner {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("❌ RUNTIME FAIL: \\(msg)\\n", stderr)
            exit(1)
        }
        print("✅ RUNTIME PASS: \\(msg)")
    }

    static func distanceMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    static func makeLoc(
        lat: Double = 39.908722,
        lon: Double = 116.397499,
        accuracy: CLLocationAccuracy,
        ageSeconds: TimeInterval,
        now: Date
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 45,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 10,
            timestamp: now.addingTimeInterval(-ageSeconds)
        )
    }

    static func main() {
        // 1) 中国大陆坐标必须准确纠偏（北京天安门 / 上海陆家嘴 / 深圳福田）
        let beijingWGS = CLLocationCoordinate2D(latitude: 39.908722, longitude: 116.397499)
        let beijingGCJ = LunaCoordinateTransform.wgs84ToGcj02IfMainlandChina(beijingWGS)
        let bjShift = distanceMeters(beijingWGS, beijingGCJ)
        assertTrue(LunaCoordinateTransform.isInMainlandChina(beijingWGS), "北京天安门判为中国大陆")
        assertTrue(bjShift > 450 && bjShift < 650, "北京 WGS-84 -> GCJ-02 偏移处于合理区间 450–650m (实测 \\(Int(bjShift))m)")
        assertTrue(abs(beijingGCJ.latitude - 39.91012) < 0.0005 && abs(beijingGCJ.longitude - 116.40374) < 0.0005, "北京 GCJ-02 转换结果匹配标准火星坐标")

        let shenzhenWGS = CLLocationCoordinate2D(latitude: 22.543099, longitude: 114.057868)
        let shenzhenGCJ = LunaCoordinateTransform.wgs84ToGcj02IfMainlandChina(shenzhenWGS)
        assertTrue(LunaCoordinateTransform.isInMainlandChina(shenzhenWGS) && distanceMeters(shenzhenWGS, shenzhenGCJ) > 300, "深圳福田正确识别为大陆并纠偏，不被香港排除区误伤")

        // 2) 香港 / 澳门 / 台湾 / 海外严格不纠偏（0 米偏移）
        let nonMainlandSamples: [(String, CLLocationCoordinate2D)] = [
            ("香港中环", CLLocationCoordinate2D(latitude: 22.2819, longitude: 114.1588)),
            ("香港机场", CLLocationCoordinate2D(latitude: 22.3080, longitude: 113.9185)),
            ("香港上水", CLLocationCoordinate2D(latitude: 22.5011, longitude: 114.1280)),
            ("澳门大三巴", CLLocationCoordinate2D(latitude: 22.1975, longitude: 113.5409)),
            ("台北 101", CLLocationCoordinate2D(latitude: 25.0339, longitude: 121.5645)),
            ("日本东京", CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671)),
            ("美国旧金山", CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194))
        ]
        for (label, coord) in nonMainlandSamples {
            let out = LunaCoordinateTransform.wgs84ToGcj02IfMainlandChina(coord)
            assertTrue(
                !LunaCoordinateTransform.isInMainlandChina(coord) && distanceMeters(coord, out) == 0,
                "\\(label) 严格不加偏（偏移 0 米）"
            )
        }

        // 3) 过滤 >100m 粗点与 >60s 过期点
        let now = Date()
        let coarse = makeLoc(accuracy: 350, ageSeconds: 2, now: now)
        let stale = makeLoc(accuracy: 12, ageSeconds: 95, now: now)
        let invalid = makeLoc(accuracy: -1, ageSeconds: 1, now: now)
        let sharp = makeLoc(lat: 39.9090, lon: 116.3980, accuracy: 18, ageSeconds: 3, now: now)

        let rejectedWhenExisting = LunaLocationAccuracyPolicy.selectBestCurrentLocation(
            from: [invalid, stale, coarse],
            hasExistingLocation: true,
            now: now
        )
        assertTrue(rejectedWhenExisting == nil, "已有当前位置时，>100m 粗点与 >60s 过期点全部丢弃，绝不污染当前位置")

        let pickedSharp = LunaLocationAccuracyPolicy.selectBestCurrentLocation(
            from: [stale, sharp, coarse],
            hasExistingLocation: true,
            now: now
        )
        assertTrue(pickedSharp?.horizontalAccuracy == 18, "同批混杂粗点与过期点时，精准挑出 <=100m 且 <=60s 的有效点")

        let coldStartFallback = LunaLocationAccuracyPolicy.selectBestCurrentLocation(
            from: [coarse],
            hasExistingLocation: false,
            now: now
        )
        assertTrue(coldStartFallback?.horizontalAccuracy == 350, "首次冷启动尚无任何位置时允许兜底展示粗点，避免白板")

        // 4) 精度收敛 <=35m 且旧地名来自粗点时，跳过 3 分钟冷却立刻重算地名
        let prevCoarse = makeLoc(lat: 39.908722, lon: 116.397499, accuracy: 260, ageSeconds: 10, now: now)
        let newSharpNearby = makeLoc(lat: 39.908900, lon: 116.397600, accuracy: 15, ageSeconds: 1, now: now)
        let bypassCooldown = LunaLocationAccuracyPolicy.shouldReverseGeocode(
            newLocation: newSharpNearby,
            lastGeocodedLocation: prevCoarse,
            lastGeocodedAt: now.addingTimeInterval(-8),
            hasCity: true,
            isGeocodingInFlight: false,
            now: now
        )
        assertTrue(bypassCooldown, "精度从 260m 收敛到 15m（<=35m）时，即使距上次仅 8 秒且位移 <200m 也跳过冷却立即重算地名")

        let prevAlreadySharp = makeLoc(lat: 39.908722, lon: 116.397499, accuracy: 12, ageSeconds: 10, now: now)
        let stillCooling = LunaLocationAccuracyPolicy.shouldReverseGeocode(
            newLocation: newSharpNearby,
            lastGeocodedLocation: prevAlreadySharp,
            lastGeocodedAt: now.addingTimeInterval(-30),
            hasCity: true,
            isGeocodingInFlight: false,
            now: now
        )
        assertTrue(!stillCooling, "上次地名已由高精度点生成且位移 <200m、间隔 <180s 时遵守冷却不滥刷地理编码")

        let afterCooldown = LunaLocationAccuracyPolicy.shouldReverseGeocode(
            newLocation: newSharpNearby,
            lastGeocodedLocation: prevAlreadySharp,
            lastGeocodedAt: now.addingTimeInterval(-185),
            hasCity: true,
            isGeocodingInFlight: false,
            now: now
        )
        assertTrue(afterCooldown, "超过 180 秒冷却期后正常触发重算地名")
    }
}
"""

let harnessURL = tempDir.appendingPathComponent("main.swift")
try harnessCode.write(to: harnessURL, atomically: true, encoding: .utf8)
let transformURL = rootURL.appendingPathComponent("Sources/Features/PersonalAssistant/Services/LunaCoordinateTransform.swift")
let binURL = tempDir.appendingPathComponent("location_gcj02_test_bin")

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-parse-as-library", transformURL.path, harnessURL.path, "-o", binURL.path]
let compilePipe = Pipe()
compile.standardError = compilePipe
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    let errText = String(data: compilePipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("❌ 编译定位纠偏与精度单测失败:\n\(errText)\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binURL
try run.run()
run.waitUntilExit()
if run.terminationStatus != 0 {
    fputs("❌ 运行时单测失败\n", stderr)
    exit(1)
}

print("\n全部定位火星坐标纠偏与精度过滤单测通过：\(passed) 项门禁 + 全部运行时断言 0 失败")
if failed > 0 { exit(1) }
