import CoreLocation
import Foundation

// MARK: - 高精度行动轨迹点与停留点模型（向后兼容 Codable）

struct LunaTrackPoint: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var timestamp: Date
    var latitude: Double
    var longitude: Double
    var horizontalAccuracy: Double
    var speed: Double?
    var altitude: Double?
    var placeName: String?

    init(
        id: String = UUID().uuidString, timestamp: Date, latitude: Double, longitude: Double,
        horizontalAccuracy: Double, speed: Double? = nil, altitude: Double? = nil, placeName: String? = nil
    ) {
        self.id = id; self.timestamp = timestamp; self.latitude = latitude; self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy; self.speed = speed; self.altitude = altitude; self.placeName = placeName
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    var clLocation: CLLocation {
        CLLocation(
            coordinate: coordinate, altitude: altitude ?? 0, horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: -1, course: -1, speed: speed ?? -1, timestamp: timestamp
        )
    }
}

struct LunaTrackStayPoint: Identifiable, Equatable, Hashable {
    let id: String
    let latitude: Double
    let longitude: Double
    let arrivalDate: Date
    let departureDate: Date
    let pointCount: Int
    let placeName: String

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var durationMinutes: Int { max(1, Int((departureDate.timeIntervalSince(arrivalDate) / 60.0).rounded())) }

    var durationText: String {
        let mins = durationMinutes
        guard mins >= 60 else { return "\(mins)分钟" }
        return mins % 60 > 0 ? "\(mins / 60)小时\(mins % 60)分" : "\(mins / 60)小时"
    }
}

struct LunaDailyLocationTrack: Codable, Equatable {
    var dayKey: String
    var updatedAt: Date
    var points: [LunaTrackPoint]

    var totalDistanceMeters: Double {
        guard points.count >= 2 else { return 0 }
        return (1..<points.count).reduce(0) { sum, idx in
            let d = points[idx].clLocation.distance(from: points[idx - 1].clLocation)
            return sum + ((d.isFinite && d >= 0 && d < 200_000) ? d : 0)
        }
    }

    var totalDistanceKm: Double { totalDistanceMeters / 1000.0 }

    var activeSpanText: String {
        guard let first = points.first?.timestamp, let last = points.last?.timestamp else { return "暂无" }
        return "\(LunaFormatters.hm.string(from: first)) – \(LunaFormatters.hm.string(from: last))"
    }

    /// 自动聚类停留点（半径 80 米内持续停留 ≥ 5 分钟）
    func computeStayPoints(radiusMeters: Double = 80, minDurationSeconds: TimeInterval = 300) -> [LunaTrackStayPoint] {
        guard points.count >= 2 else { return [] }
        var stays: [LunaTrackStayPoint] = []
        var i = 0
        while i < points.count {
            let anchor = points[i]
            var j = i + 1
            var latSum = anchor.latitude, lonSum = anchor.longitude
            var bestName = anchor.placeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            while j < points.count, points[j].clLocation.distance(from: anchor.clLocation) <= radiusMeters {
                latSum += points[j].latitude
                lonSum += points[j].longitude
                if bestName.isEmpty, let pn = points[j].placeName?.trimmingCharacters(in: .whitespacesAndNewlines), !pn.isEmpty {
                    bestName = pn
                }
                j += 1
            }
            let endPoint = points[j - 1]
            if endPoint.timestamp.timeIntervalSince(anchor.timestamp) >= minDurationSeconds {
                let count = j - i
                let avgLat = latSum / Double(count), avgLon = lonSum / Double(count)
                let label = bestName.isEmpty ? String(format: "停留点 %.4f, %.4f", avgLat, avgLon) : bestName
                stays.append(LunaTrackStayPoint(
                    id: "\(dayKey)-stay-\(i)", latitude: avgLat, longitude: avgLon,
                    arrivalDate: anchor.timestamp, departureDate: endPoint.timestamp, pointCount: count, placeName: label
                ))
                i = j
            } else {
                i += 1
            }
        }
        return stays
    }
}

// MARK: - GPS 漂移与冗余点过滤器

enum LunaTrackPointFilter {
    static func shouldAccept(
        candidate: CLLocation, lastAccepted: LunaTrackPoint?,
        maxAccuracyMeters: Double = 65, minDistanceMeters: Double = 8,
        minTimeIntervalWhenStationary: TimeInterval = 120, maxPlausibleSpeedMetersPerSec: Double = 110
    ) -> Bool {
        guard candidate.horizontalAccuracy >= 0, candidate.horizontalAccuracy <= maxAccuracyMeters,
              abs(candidate.timestamp.timeIntervalSinceNow) <= 300 else { return false }
        guard let last = lastAccepted else { return true }
        let dt = candidate.timestamp.timeIntervalSince(last.timestamp)
        guard dt >= 1.0 else { return false }
        let dist = candidate.distance(from: last.clLocation)
        if dist > 120 && (dist / dt) > maxPlausibleSpeedMetersPerSec { return false }
        return dist >= minDistanceMeters || dt >= minTimeIntervalWhenStationary
    }
}
