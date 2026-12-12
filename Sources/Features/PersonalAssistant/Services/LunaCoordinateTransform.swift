import CoreLocation
import Foundation

/// 中国大陆 MapKit 展示层 WGS-84 -> GCJ-02（火星坐标）纯数学纠偏工具
/// 严格原则：仅用于 MapKit 自定义绘制与相机定位；原始轨迹存储、里程计算与 CLGeocoder 始终保持 WGS-84。
enum LunaCoordinateTransform {
    private static let earthSemiMajorAxis = 6_378_245.0
    private static let eccentricitySquared = 0.00669342162296594323

    /// 判断坐标是否位于需做 GCJ-02 纠偏的中国大陆区域（显式排除香港、澳门、台湾与海外）
    static func isInMainlandChina(_ coordinate: CLLocationCoordinate2D) -> Bool {
        let lat = coordinate.latitude
        let lon = coordinate.longitude
        guard CLLocationCoordinate2DIsValid(coordinate),
              lat >= 0.8293, lat <= 55.8271,
              lon >= 72.004, lon <= 137.8347
        else {
            return false
        }
        if isInTaiwan(lat: lat, lon: lon) || isInMacau(lat: lat, lon: lon) || isInHongKong(lat: lat, lon: lon) {
            return false
        }
        return true
    }

    /// 若位于中国大陆则将 WGS-84 转为 GCJ-02 供高德/苹果大陆底图对齐；港澳台及海外原样返回
    static func wgs84ToGcj02IfMainlandChina(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard isInMainlandChina(coordinate) else { return coordinate }
        let lat = coordinate.latitude
        let lon = coordinate.longitude
        var dLat = transformLat(x: lon - 105.0, y: lat - 35.0)
        var dLon = transformLon(x: lon - 105.0, y: lat - 35.0)
        let radLat = lat / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1.0 - eccentricitySquared * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((earthSemiMajorAxis * (1.0 - eccentricitySquared)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (earthSemiMajorAxis / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lon + dLon)
    }

    static func mapDisplayCoordinates(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        coordinates.map(wgs84ToGcj02IfMainlandChina)
    }

    private static func isInHongKong(lat: Double, lon: Double) -> Bool {
        // 香港岛 / 九龙 / 大屿山 / 新界大部
        if lat >= 22.15, lat <= 22.48, lon >= 113.83, lon <= 114.41 {
            return true
        }
        // 新界北区（粉岭 / 上水 / 落马洲，深圳河以南，避免误伤深圳福田与南山）
        if lat > 22.48, lat <= 22.525, lon >= 113.99, lon <= 114.32 {
            return true
        }
        return false
    }

    private static func isInMacau(lat: Double, lon: Double) -> Bool {
        lat >= 22.10 && lat <= 22.216 && lon >= 113.52 && lon <= 113.60
    }

    private static func isInTaiwan(lat: Double, lon: Double) -> Bool {
        lat >= 21.85 && lat <= 25.35 && lon >= 119.30 && lon <= 122.05
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}

/// 当前位置精度过滤与反向地理编码刷新策略（纯逻辑，支持独立单测）
enum LunaLocationAccuracyPolicy {
    static let maxCurrentLocationAccuracy: CLLocationAccuracy = 100
    static let maxCurrentLocationAge: TimeInterval = 60
    static let coldStartMaxAge: TimeInterval = 300
    static let highPrecisionThreshold: CLLocationAccuracy = 35
    static let coarseGeocodeThreshold: CLLocationAccuracy = 80
    static let geocodeDistanceMeters: CLLocationDistance = 200
    static let geocodeCooldownSeconds: TimeInterval = 180

    /// 过滤 >100m 粗点与 >60s 过期点；已有有效位置时绝不降级污染，仅冷启动无任何位置时允许短时兜底
    static func selectBestCurrentLocation(
        from locations: [CLLocation],
        hasExistingLocation: Bool,
        now: Date = Date()
    ) -> CLLocation? {
        let freshAccurate = locations.filter { loc in
            loc.horizontalAccuracy >= 0
                && loc.horizontalAccuracy <= maxCurrentLocationAccuracy
                && abs(now.timeIntervalSince(loc.timestamp)) <= maxCurrentLocationAge
        }
        if let latestQualified = freshAccurate.last {
            return latestQualified
        }
        guard !hasExistingLocation else { return nil }
        return locations.last { loc in
            loc.horizontalAccuracy >= 0
                && abs(now.timeIntervalSince(loc.timestamp)) <= coldStartMaxAge
        }
    }

    /// 判断是否应重新反向地理编码：新点收敛到 <=35m 且上次地名基于粗点时跳过 3 分钟冷却立刻重算
    static func shouldReverseGeocode(
        newLocation: CLLocation,
        lastGeocodedLocation: CLLocation?,
        lastGeocodedAt: Date?,
        hasCity: Bool,
        isGeocodingInFlight: Bool,
        now: Date = Date()
    ) -> Bool {
        guard !isGeocodingInFlight else { return false }
        guard hasCity, let prevLoc = lastGeocodedLocation, let prevAt = lastGeocodedAt else {
            return true
        }
        let newAcc = newLocation.horizontalAccuracy
        let prevAcc = prevLoc.horizontalAccuracy
        if newAcc >= 0, newAcc <= highPrecisionThreshold {
            let previousWasCoarse = prevAcc < 0 || prevAcc > coarseGeocodeThreshold
            let precisionDoubled = prevAcc > highPrecisionThreshold && prevAcc >= newAcc * 2.0
            if previousWasCoarse || precisionDoubled {
                return true
            }
        }
        return newLocation.distance(from: prevLoc) >= geocodeDistanceMeters
            || now.timeIntervalSince(prevAt) >= geocodeCooldownSeconds
    }
}
