import Foundation
import CoreLocation
import Combine

/// 定位与速度/航向/里程小计。
/// location.coordinate 是 WGS-84。凡是往地图上画、发给高德、做偏航计算的，
/// 先用 gcjCoordinate（转 GCJ-02）；蓝点跟随由 MKMapView 系统处理，不用手动转。
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var speedKmh: Double = 0
    @Published private(set) var courseDegrees: Double = -1
    @Published private(set) var tripDistanceMeters: Double = 0
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    private var lastTripLocation: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = manager.authorizationStatus
    }

    func requestAndStart() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            // 已有使用期间权限，再申请后台（Always），用于切 App 时导航不中断。
            manager.requestAlwaysAuthorization()
            startUpdates()
        case .authorizedAlways:
            startUpdates()
        default:
            break
        }
    }

    private func startUpdates() {
        if Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") != nil {
            manager.allowsBackgroundLocationUpdates = true
        }
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }

    func resetTrip() {
        tripDistanceMeters = 0
        lastTripLocation = location
    }

    var hasFix: Bool { location != nil }

    /// 当前位置的 GCJ-02 坐标（地图显示/高德/偏航计算用）。无定位时为 nil。
    var gcjCoordinate: CLLocationCoordinate2D? {
        location.map { CoordinateTransform.wgs84ToGcj02($0.coordinate) }
    }

    var headingText: String {
        guard courseDegrees >= 0 else { return "--" }
        let dirs = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let idx = Int((courseDegrees + 22.5) / 45.0) % 8
        return "\(dirs[idx]) \(Int(courseDegrees.rounded()))°"
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        switch manager.authorizationStatus {
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
            startUpdates()
        case .authorizedAlways:
            startUpdates()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        location = loc
        // speed 单位 m/s，-1 表示无效；低速时 GPS 速度抖动大，<0.5 m/s 直接归零。
        if loc.speed >= 0.5 {
            speedKmh = loc.speed * 3.6
        } else {
            speedKmh = 0
        }
        courseDegrees = loc.course

        // 里程小计：过滤精度差和跳变点。
        if loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 50 {
            if let last = lastTripLocation {
                let delta = loc.distance(from: last)
                if delta >= 2, delta < 300 {
                    tripDistanceMeters += delta
                    lastTripLocation = loc
                } else if delta >= 300 {
                    lastTripLocation = loc
                }
            } else {
                lastTripLocation = loc
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 定位失败时保留上次数据，界面靠 hasFix/速度归零自然表现，不弹窗打扰骑行。
    }
}
