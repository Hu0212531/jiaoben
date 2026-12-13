import Foundation
import CoreLocation
import MapKit

struct RouteResult {
    /// WGS-84 坐标串，可直接画到 MapKit 上。
    let coordinates: [CLLocationCoordinate2D]
    let distanceMeters: Double
    let durationSeconds: Double
    /// 主要道路/路线名摘要。
    let summary: String
    /// 来源："高德（避让禁摩区）" 或 "苹果地图"。
    let source: String

    var distanceText: String {
        distanceMeters >= 1000
            ? String(format: "%.1f 公里", distanceMeters / 1000)
            : "\(Int(distanceMeters)) 米"
    }
    var durationText: String {
        let minutes = Int((durationSeconds / 60).rounded())
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分钟" }
        return "\(max(minutes, 1)) 分钟"
    }
}

enum RouteError: LocalizedError {
    case amapFailed(String)
    case noRoute
    var errorDescription: String? {
        switch self {
        case .amapFailed(let msg): return "高德路线规划失败：\(msg)"
        case .noRoute: return "没有找到可用路线"
        }
    }
}

/// 路线规划：优先高德 Web 服务驾车接口（支持 avoidpolygons 避让多边形），
/// 没填 Key 或接口失败时回退 MapKit MKDirections（不支持避让区）。
enum RouteService {

    static func planRoute(from origin: CLLocationCoordinate2D,
                          to destination: CLLocationCoordinate2D,
                          avoidZones: AvoidZonesStore,
                          amapKey: String) async throws -> RouteResult {
        let key = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            do {
                return try await amapRoute(from: origin, to: destination,
                                           avoidPolygons: avoidZones.amapAvoidPolygonsParameter(),
                                           key: key)
            } catch {
                // 高德失败不直接报错给用户，先回退苹果地图保证能走；
                // 来源字段会标明实际用的哪条，界面据此提示避让未生效。
                return try await mapKitRoute(from: origin, to: destination)
            }
        }
        return try await mapKitRoute(from: origin, to: destination)
    }

    // MARK: - 高德驾车接口
    // 文档：restapi.amap.com/v3/direction/driving
    // 坐标 GCJ-02；avoidpolygons 最多 32 个多边形，点间 ; 分隔、多边形间 | 分隔。

    private static func amapRoute(from origin: CLLocationCoordinate2D,
                                  to destination: CLLocationCoordinate2D,
                                  avoidPolygons: String?,
                                  key: String) async throws -> RouteResult {
        let o = CoordinateTransform.wgs84ToGcj02(origin)
        let d = CoordinateTransform.wgs84ToGcj02(destination)

        var query: [(String, String)] = [
            ("key", key),
            ("origin", String(format: "%.6f,%.6f", o.longitude, o.latitude)),
            ("destination", String(format: "%.6f,%.6f", d.longitude, d.latitude)),
            ("extensions", "all"),
            ("strategy", "0")
        ]
        if let avoidPolygons, !avoidPolygons.isEmpty {
            query.append(("avoidpolygons", avoidPolygons))
        }
        let queryString = query.map { "\($0.0)=\(percentEncode($0.1))" }.joined(separator: "&")
        guard let url = URL(string: "https://restapi.amap.com/v3/direction/driving?\(queryString)") else {
            throw RouteError.amapFailed("URL 构造失败")
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw RouteError.amapFailed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        let decoded = try JSONDecoder().decode(AmapDrivingResponse.self, from: data)
        guard decoded.status == "1", let path = decoded.route?.paths?.first else {
            throw RouteError.amapFailed(decoded.info ?? "未知错误")
        }

        var coords: [CLLocationCoordinate2D] = []
        var roads: [String] = []
        for step in path.steps ?? [] {
            if let road = step.road, !road.isEmpty, roads.last != road {
                roads.append(road)
            }
            for pair in (step.polyline ?? "").split(separator: ";") {
                let parts = pair.split(separator: ",")
                guard parts.count == 2,
                      let lng = Double(parts[0]), let lat = Double(parts[1]) else { continue }
                let wgs = CoordinateTransform.gcj02ToWgs84(
                    CLLocationCoordinate2D(latitude: lat, longitude: lng))
                if let last = coords.last,
                   abs(last.latitude - wgs.latitude) < 1e-7,
                   abs(last.longitude - wgs.longitude) < 1e-7 {
                    continue
                }
                coords.append(wgs)
            }
        }
        guard coords.count >= 2 else { throw RouteError.noRoute }

        let summary = roads.prefix(3).joined(separator: " → ")
        return RouteResult(
            coordinates: coords,
            distanceMeters: Double(path.distance ?? "") ?? 0,
            durationSeconds: Double(path.duration ?? "") ?? 0,
            summary: summary.isEmpty ? "高德规划路线" : summary,
            source: avoidPolygons == nil ? "高德" : "高德（避让禁摩区）"
        )
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - MapKit 回退

    private static func mapKitRoute(from origin: CLLocationCoordinate2D,
                                    to destination: CLLocationCoordinate2D) async throws -> RouteResult {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = .automobile
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw RouteError.noRoute }
        var coords = [CLLocationCoordinate2D](
            repeating: kCLLocationCoordinate2DInvalid,
            count: route.polyline.pointCount)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: route.polyline.pointCount))
        return RouteResult(
            coordinates: coords,
            distanceMeters: route.distance,
            durationSeconds: route.expectedTravelTime,
            summary: route.name.isEmpty ? "苹果地图路线" : route.name,
            source: "苹果地图（未避让禁摩区）"
        )
    }

    // MARK: - 偏航检测

    /// 当前位置到路线折线的最短距离（米）。用局部等距投影近似，足够偏航判定。
    static func distanceToRoute(location: CLLocationCoordinate2D,
                                route: [CLLocationCoordinate2D]) -> Double {
        guard route.count >= 2 else { return .greatestFiniteMagnitude }
        let latRad = location.latitude * .pi / 180.0
        func project(_ c: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            (x: (c.longitude - location.longitude) * 111_320.0 * cos(latRad),
             y: (c.latitude - location.latitude) * 111_320.0)
        }
        var best = Double.greatestFiniteMagnitude
        for i in 0..<(route.count - 1) {
            let a = project(route[i])
            let b = project(route[i + 1])
            let dx = b.x - a.x
            let dy = b.y - a.y
            let lenSq = dx * dx + dy * dy
            var t: Double = 0
            if lenSq > 0 {
                t = max(0, min(1, (-a.x * dx - a.y * dy) / lenSq))
            }
            let px = a.x + t * dx
            let py = a.y + t * dy
            best = min(best, (px * px + py * py).squareRoot())
        }
        return best
    }
}

// MARK: - 高德响应模型

private struct AmapDrivingResponse: Decodable {
    let status: String?
    let info: String?
    let route: Route?
    struct Route: Decodable {
        let paths: [Path]?
    }
    struct Path: Decodable {
        let distance: String?
        let duration: String?
        let steps: [Step]?
    }
    struct Step: Decodable {
        let road: String?
        let polyline: String?
    }
}
