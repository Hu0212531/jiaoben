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
    /// 高德实况天气中文（如「多云」）；有值时优先于 WMO 码映射显示。
    var conditionOverride: String? = nil
    /// 数据来源标注：「高德」或「Open-Meteo」。
    var sourceText: String = "Open-Meteo"
    /// 高德逆地理得到的城市/区县名（可选）。
    var cityName: String? = nil

    var conditionText: String {
        conditionOverride ?? WeatherService.conditionText(code: weatherCode)
    }

    // 兼容旧版缓存：新字段缺失时给默认值，不让整份缓存作废。
    enum CodingKeys: String, CodingKey {
        case temperature, weatherCode, isDay, hourly, fetchedAt
        case latitude, longitude, conditionOverride, sourceText, cityName
    }

    init(temperature: Double, weatherCode: Int, isDay: Bool,
         hourly: [HourForecast], fetchedAt: Date,
         latitude: Double, longitude: Double,
         conditionOverride: String? = nil,
         sourceText: String = "Open-Meteo",
         cityName: String? = nil) {
        self.temperature = temperature
        self.weatherCode = weatherCode
        self.isDay = isDay
        self.hourly = hourly
        self.fetchedAt = fetchedAt
        self.latitude = latitude
        self.longitude = longitude
        self.conditionOverride = conditionOverride
        self.sourceText = sourceText
        self.cityName = cityName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        temperature = try c.decode(Double.self, forKey: .temperature)
        weatherCode = try c.decode(Int.self, forKey: .weatherCode)
        isDay = try c.decode(Bool.self, forKey: .isDay)
        hourly = try c.decode([HourForecast].self, forKey: .hourly)
        fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        conditionOverride = try c.decodeIfPresent(String.self, forKey: .conditionOverride)
        sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText) ?? "Open-Meteo"
        cityName = try c.decodeIfPresent(String.self, forKey: .cityName)
    }
}

/// 天气：填了高德 Web 服务 Key 时，实况温度/状况用高德（更贴本地），
/// 逐小时仍用 Open-Meteo（高德免费版只有实况+逐日，没有逐小时），两者合并；
/// 无 Key 或高德失败时回退纯 Open-Meteo。Key 与路线规划共用设置里的同一个。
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

        let amapKey = (UserDefaults.standard.string(forKey: "amapKey") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 高德实况与 Open-Meteo 并行拉，互不阻塞；任一成功都能出数据。
        async let openMeteoTask = fetchOpenMeteo(location: location)
        async let amapTask: AmapLive? = amapKey.isEmpty
            ? nil
            : fetchAmapLive(location: location, key: amapKey)
        let openMeteo = await openMeteoTask
        let amap = await amapTask

        guard openMeteo != nil || amap != nil else {
            // 两边都失败：保留上次数据，只记录错误供界面标注。
            lastError = "天气更新失败"
            return
        }

        let snap: WeatherSnapshot
        if let amap {
            // 实况温度/状况用高德；逐小时、昼夜、图标码尽量用 Open-Meteo。
            snap = WeatherSnapshot(
                temperature: amap.temperature,
                weatherCode: openMeteo?.weatherCode ?? Self.weatherCode(forAmapText: amap.weather),
                isDay: openMeteo?.isDay ?? Self.isDaytimeNow(),
                hourly: openMeteo?.hourly ?? snapshot?.hourly ?? [],
                fetchedAt: Date(),
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                conditionOverride: amap.weather,
                sourceText: "高德",
                cityName: amap.city
            )
        } else if let openMeteo {
            snap = WeatherSnapshot(
                temperature: openMeteo.temperature,
                weatherCode: openMeteo.weatherCode,
                isDay: openMeteo.isDay,
                hourly: openMeteo.hourly,
                fetchedAt: Date(),
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                sourceText: "Open-Meteo"
            )
        } else {
            return // 上面 guard 已排除，满足编译器
        }
        snapshot = snap
        lastError = nil
        if let encoded = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(encoded, forKey: cacheKey)
        }
    }

    // MARK: - Open-Meteo（WGS-84 原始定位坐标）

    private struct OpenMeteoResult {
        let temperature: Double
        let weatherCode: Int
        let isDay: Bool
        let hourly: [HourForecast]
    }

    private func fetchOpenMeteo(location: CLLocation) async -> OpenMeteoResult? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability"),
            URLQueryItem(name: "forecast_hours", value: "8"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            var hours: [HourForecast] = []
            let times = decoded.hourly.time
            for i in times.indices {
                let temp = i < decoded.hourly.temperature_2m.count ? decoded.hourly.temperature_2m[i] : 0
                let prob: Int? = (i < (decoded.hourly.precipitation_probability?.count ?? 0))
                    ? decoded.hourly.precipitation_probability?[i] : nil
                hours.append(HourForecast(time: times[i], temperature: temp, precipitationProbability: prob))
            }
            return OpenMeteoResult(
                temperature: decoded.current.temperature_2m,
                weatherCode: decoded.current.weather_code,
                isDay: decoded.current.is_day == 1,
                hourly: hours)
        } catch {
            return nil
        }
    }

    // MARK: - 高德实况天气
    // 先逆地理编码拿 adcode（location 需 GCJ-02），再查 weatherInfo 实况。
    // extensions=base 返回 lives 实况；extensions=all 只有逐日预报、没有实况温度，
    // 所以实况走 base。免费版无逐小时，逐小时仍靠 Open-Meteo。

    private struct AmapLive {
        let temperature: Double
        let weather: String
        let city: String?
    }

    private func fetchAmapLive(location: CLLocation, key: String) async -> AmapLive? {
        let gcj = CoordinateTransform.wgs84ToGcj02(location.coordinate)
        let locParam = String(format: "%.6f,%.6f", gcj.longitude, gcj.latitude)

        // 1) 逆地理编码 → adcode
        var regeo = URLComponents(string: "https://restapi.amap.com/v3/geocode/regeo")!
        regeo.queryItems = [
            URLQueryItem(name: "location", value: locParam),
            URLQueryItem(name: "key", value: key)
        ]
        guard let regeoURL = regeo.url,
              let regeoData = try? await URLSession.shared.data(from: regeoURL).0,
              let regeoDecoded = try? JSONDecoder().decode(AmapRegeoResponse.self, from: regeoData),
              regeoDecoded.status == "1",
              let adcode = regeoDecoded.regeocode?.addressComponent?.adcode,
              !adcode.isEmpty
        else { return nil }

        // 2) 实况天气
        var weather = URLComponents(string: "https://restapi.amap.com/v3/weather/weatherInfo")!
        weather.queryItems = [
            URLQueryItem(name: "city", value: adcode),
            URLQueryItem(name: "extensions", value: "base"),
            URLQueryItem(name: "key", value: key)
        ]
        guard let weatherURL = weather.url,
              let weatherData = try? await URLSession.shared.data(from: weatherURL).0,
              let decoded = try? JSONDecoder().decode(AmapWeatherResponse.self, from: weatherData),
              decoded.status == "1",
              let live = decoded.lives?.first,
              let temp = Double(live.temperature ?? ""),
              let text = live.weather, !text.isEmpty
        else { return nil }

        return AmapLive(temperature: temp, weather: text, city: live.city)
    }

    /// 高德天气中文 → 近似 WMO 码，仅用于选图标（Open-Meteo 不可用时）。
    nonisolated static func weatherCode(forAmapText text: String) -> Int {
        if text.contains("雷") { return 95 }
        if text.contains("雪") { return 71 }
        if text.contains("暴雨") || text.contains("大雨") { return 82 }
        if text.contains("雨") { return 61 }
        if text.contains("雾") || text.contains("霾") { return 45 }
        if text.contains("阴") { return 3 }
        if text.contains("多云") { return 2 }
        if text.contains("晴") { return 0 }
        return 2
    }

    nonisolated static func isDaytimeNow() -> Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 6 && hour < 19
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

private struct AmapRegeoResponse: Decodable {
    let status: String?
    let regeocode: Regeocode?
    struct Regeocode: Decodable {
        let addressComponent: AddressComponent?
    }
    struct AddressComponent: Decodable {
        let adcode: String?
    }
}

private struct AmapWeatherResponse: Decodable {
    let status: String?
    let lives: [Live]?
    struct Live: Decodable {
        let city: String?
        let weather: String?
        let temperature: String?
    }
}
