import Foundation
import CoreLocation

/// WGS-84 ↔ GCJ-02 坐标转换。
///
/// 背景：
/// - CoreLocation 给出的是 WGS-84。
/// - 高德 Web 服务接口（restapi.amap.com）收发的是 GCJ-02（火星坐标）。
/// - 中国区 MapKit 底图实际按 GCJ-02 体系渲染，传入 WGS-84 坐标时系统会做相应处理，
///   蓝点和标注能对齐；但把高德返回的 GCJ-02 路线点直接画到 MapKit 上会偏移几百米，
///   所以高德路线点必须先转回 WGS-84 再画；发给高德的起终点/避让区则要先转成 GCJ-02。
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
