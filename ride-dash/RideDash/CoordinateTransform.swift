import Foundation
import CoreLocation

/// WGS-84 ↔ GCJ-02 坐标转换。
///
/// 坐标模型（中国区，务必按此约定，搞反会偏移几百米）：
/// - MKMapView 显示坐标 = GCJ-02。所有画到地图上的东西（标注、路线折线、避让区圆、
///   地图中心/搜索范围）都必须是 GCJ-02 才与底图对齐；蓝点由系统处理，不用管。
/// - CLLocation 给的是 WGS-84 → 用于地图中心/跟随、路线起点、偏航计算、发给高德之前，
///   先 wgs84ToGcj02。
/// - MKLocalSearch 搜索结果坐标 = GCJ-02（地图坐标）→ 标注、目的地、发给高德都直接用，不转换。
/// - 地图长按 convert 得到的坐标 = GCJ-02 → 避让区圆心直接存、直接画、直接拼 avoidpolygons。
/// - 高德 Web 服务收发 = GCJ-02 → 起终点/避让区直接发，返回折线直接画。
/// - MKDirections 的 source/destination 用 GCJ-02，返回折线 GCJ-02 直接画。
/// - Open-Meteo 天气接口用 WGS-84（原始定位坐标直接发）。
enum CoordinateTransform {
    private static let a: Double = 6378245.0
    private static let ee: Double = 0.00669342162296594323

    static func outOfChina(lat: Double, lng: Double) -> Bool {
        lng < 72.004 || lng > 137.8347 || lat < 0.8293 || lat > 55.8271
    }

    static func wgs84ToGcj02(_ coord: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        if outOfChina(lat: coord.latitude, lng: coord.longitude) { return coord }
        var dLat = transformLat(x: coord.longitude - 105.0, y: coord.latitude - 35.0)
        var dLng = transformLng(x: coord.longitude - 105.0, y: coord.latitude - 35.0)
        let radLat = coord.latitude / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLng = (dLng * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: coord.latitude + dLat,
                                      longitude: coord.longitude + dLng)
    }

    /// GCJ-02 → WGS-84。用迭代逼近（3 次足够，误差 <1 米）。
    static func gcj02ToWgs84(_ coord: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        if outOfChina(lat: coord.latitude, lng: coord.longitude) { return coord }
        var guess = coord
        for _ in 0..<3 {
            let converted = wgs84ToGcj02(guess)
            guess = CLLocationCoordinate2D(
                latitude: guess.latitude + (coord.latitude - converted.latitude),
                longitude: guess.longitude + (coord.longitude - converted.longitude)
            )
        }
        return guess
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLng(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}
