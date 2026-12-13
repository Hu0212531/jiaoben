import Foundation
import CoreLocation
import Combine

struct HourForecast: Codable, Identifiable {
    var id: String { time }
    let time: String          // "2026-12-13T14:00"
    let temperature: Double
    let precipitationProbability: Int?
}

struct WeatherSnapshot: Codable {
    let temperature: Double
    let weatherCode: Int
    let isDay: Bool
    let hourly: [HourForecast]
    let fetchedAt: Date
    let latitude: Double
    let longitude: Double

    var conditionText: String { WeatherService.conditionText(code: weatherCode) }
}

/// 天气：Open-Meteo 免费接口，无需 Key。
/// 30 分钟缓存（或移动超过 5 公里）才重新请求；失败时保留上次数据，界面标注更新时间。
@MainActor
final class WeatherService: ObservableObject {
    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    private let cacheKey = "weatherSnapshotCache"
    private let cacheLifetime: TimeInterval = 30 * 60

    init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(WeatherSnapshot.self, from: data) {
            snapshot = cached
        }
    }

    func refreshIfNeeded(location: CLLocation?) async {
        guard let location else { return }
        if let snap = snapshot {
            let age = Date().timeIntervalSince(snap.fetchedAt)
            let cachedLoc = CLLocation(latitude: snap.latitude, longitude: snap.longitude)
            if age < cacheLifetime, location.distance(from: cachedLoc) < 5000 {
                return
            }
        }
        await refresh(location: location)
    }

    func refresh(location: CLLocation) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability"),
            URLQueryItem(name: "forecast_hours", value: "8"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = components.url else { return }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                lastError = "天气接口返回异常"
                return
            }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            var hours: [HourForecast] = []
            let times = decoded.hourly.time
            for i in times.indices {
                let temp = i < decoded.hourly.temperature_2m.count ? decoded.hourly.temperature_2m[i] : 0
                let prob: Int? = (i < (decoded.hourly.precipitation_probability?.count ?? 0))
                    ? decoded.hourly.precipitation_probability?[i] : nil
                hours.append(HourForecast(time: times[i], temperature: temp, precipitationProbability: prob))
            }
            let snap = WeatherSnapshot(
                temperature: decoded.current.temperature_2m,
                weatherCode: decoded.current.weather_code,
                isDay: decoded.current.is_day == 1,
                hourly: hours,
                fetchedAt: Date(),
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
            snapshot = snap
            lastError = nil
            if let encoded = try? JSONEncoder().encode(snap) {
                UserDefaults.standard.set(encoded, forKey: cacheKey)
            }
        } catch {
            // 失败保留上次数据，只记录错误供界面标注。
            lastError = "天气更新失败"
        }
    }

    /// WMO weather code → 中文描述。
    /// nonisolated：WeatherSnapshot.conditionText 是非隔离上下文，会同步调用它。
    nonisolated static func conditionText(code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "大致晴朗"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51: return "毛毛雨（小）"
        case 53: return "毛毛雨"
        case 55: return "毛毛雨（大）"
        case 56, 57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80: return "阵雨（小）"
        case 81: return "阵雨"
        case 82: return "暴雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷阵雨伴冰雹"
        default: return "未知天气"
        }
    }

    nonisolated static func symbolName(code: Int, isDay: Bool) -> String {
        switch code {
        case 0, 1: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int
    }
    struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double]
        let precipitation_probability: [Int?]?
    }
    let current: Current
    let hourly: Hourly
}
