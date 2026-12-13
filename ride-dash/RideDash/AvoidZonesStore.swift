import Foundation
import CoreLocation
import Combine

/// 禁摩避让区（圆形）。用户手动在地图上长按添加，初始为空，不预置任何数据。
/// 圆心是地图长按得到的 GCJ-02 坐标：直接画圆、直接拼高德 avoidpolygons，都不转换。
struct AvoidZone: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var latitude: Double    // GCJ-02（地图坐标）
    var longitude: Double   // GCJ-02（地图坐标）
    var radiusMeters: Double
    var isEnabled: Bool = true

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

final class AvoidZonesStore: ObservableObject {
    @Published private(set) var zones: [AvoidZone] = []

    private let storageKey = "avoidZones"

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([AvoidZone].self, from: data) {
            zones = decoded
        }
    }

    func add(name: String, center: CLLocationCoordinate2D, radiusMeters: Double) {
        let clamped = min(max(radiusMeters, 200), 3000)
        zones.append(AvoidZone(name: name,
                               latitude: center.latitude,
                               longitude: center.longitude,
                               radiusMeters: clamped))
        persist()
    }

    func remove(_ zone: AvoidZone) {
        zones.removeAll { $0.id == zone.id }
        persist()
    }

    func setEnabled(_ zone: AvoidZone, enabled: Bool) {
        guard let idx = zones.firstIndex(where: { $0.id == zone.id }) else { return }
        zones[idx].isEnabled = enabled
        persist()
    }

    func setRadius(_ zone: AvoidZone, radiusMeters: Double) {
        guard let idx = zones.firstIndex(where: { $0.id == zone.id }) else { return }
        zones[idx].radiusMeters = min(max(radiusMeters, 200), 3000)
        persist()
    }

    var enabledZones: [AvoidZone] { zones.filter { $0.isEnabled } }

    /// 拼高德 avoidpolygons 参数：启用中的圆转 16 边形。
    /// 圆心本就是 GCJ-02，高德也收 GCJ-02，直接拼，不做任何转换。
    /// 格式：lng,lat;lng,lat;...|lng,lat;...（多边形间用 | 分隔），最多 32 个。
    func amapAvoidPolygonsParameter() -> String? {
        let enabled = Array(enabledZones.prefix(32))
        guard !enabled.isEmpty else { return nil }
        let polygons = enabled.map { zone -> String in
            let points = Self.polygonPoints(center: zone.center, radiusMeters: zone.radiusMeters, sides: 16)
            return points.map { p in
                String(format: "%.6f,%.6f", p.longitude, p.latitude)
            }.joined(separator: ";")
        }
        return polygons.joined(separator: "|")
    }

    static func polygonPoints(center: CLLocationCoordinate2D,
                              radiusMeters: Double,
                              sides: Int) -> [CLLocationCoordinate2D] {
        let latRad = center.latitude * .pi / 180.0
        return (0..<sides).map { i in
            let theta = Double(i) / Double(sides) * 2.0 * .pi
            let dLat = radiusMeters * cos(theta) / 111_320.0
            let dLng = radiusMeters * sin(theta) / (111_320.0 * max(cos(latRad), 0.01))
            return CLLocationCoordinate2D(latitude: center.latitude + dLat,
                                          longitude: center.longitude + dLng)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(zones) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
