import SwiftUI

private func cardBackground<V: View>(_ content: V) -> some View {
    content
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(white: 0.10))
        .cornerRadius(20)
}

// MARK: - 时钟卡

struct ClockCard: View {
    var body: some View {
        cardBackground(
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.date, format: .dateTime.month().day())
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.white)
                        Text(context.date, format: .dateTime.weekday(.wide))
                            .font(.system(size: 18))
                            .foregroundColor(.gray)
                    }
                    Spacer()
                }
            }
        )
    }
}

// MARK: - 天气卡

struct WeatherCard: View {
    @EnvironmentObject private var weatherService: WeatherService
    @EnvironmentObject private var locationManager: LocationManager

    var body: some View {
        cardBackground(
            VStack(alignment: .leading, spacing: 12) {
                if let snap = weatherService.snapshot {
                    HStack(spacing: 16) {
                        Image(systemName: WeatherService.symbolName(code: snap.weatherCode, isDay: snap.isDay))
                            .font(.system(size: 52))
                            .foregroundColor(.yellow)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Int(snap.temperature.rounded()))°  \(snap.conditionText)")
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            Text("更新于 \(snap.fetchedAt, format: .dateTime.hour().minute()) · \(snap.sourceText)\(weatherService.lastError != nil ? "（更新失败，显示上次数据）" : "")")
                                .font(.system(size: 15))
                                .foregroundColor(.gray)
                        }
                        Spacer()
                        Button {
                            Task { await weatherService.refreshIfNeeded(location: locationManager.location) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 24))
                                .foregroundColor(.white)
                                .frame(minWidth: 52, minHeight: 52)
                                .background(Color.white.opacity(0.14))
                                .cornerRadius(12)
                        }
                    }
                    if !snap.hourly.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(snap.hourly.prefix(6)) { hour in
                                VStack(spacing: 3) {
                                    Text(hourLabel(hour.time))
                                        .font(.system(size: 14)).foregroundColor(.gray)
                                    Text("\(Int(hour.temperature.rounded()))°")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundColor(.white)
                                    Text(hour.precipitationProbability.map { "雨 \($0)%" } ?? "雨 --")
                                        .font(.system(size: 14))
                                        .foregroundColor((hour.precipitationProbability ?? 0) >= 40 ? .cyan : .gray)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: "cloud.sun")
                            .font(.system(size: 44)).foregroundColor(.gray)
                        Text(weatherService.isLoading ? "天气加载中…" : "暂无天气数据，等定位后自动更新")
                            .font(.system(size: 20)).foregroundColor(.gray)
                        Spacer()
                    }
                }
            }
        )
    }

    private func hourLabel(_ iso: String) -> String {
        // "2026-12-13T14:00" → "14时"
        guard let tIndex = iso.firstIndex(of: "T") else { return iso }
        let hourPart = iso[iso.index(after: tIndex)...].prefix(2)
        return "\(hourPart)时"
    }
}

// MARK: - 音乐卡

struct MusicCard: View {
    @EnvironmentObject private var musicManager: MusicManager

    var body: some View {
        cardBackground(
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    if let artwork = musicManager.artwork {
                        Image(uiImage: artwork)
                            .resizable()
                            .frame(width: 76, height: 76)
                            .cornerRadius(10)
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 40))
                            .foregroundColor(.gray)
                            .frame(width: 76, height: 76)
                            .background(Color.white.opacity(0.10))
                            .cornerRadius(10)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(musicManager.title ?? "没有正在播放")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(musicManager.artist ?? "打开音乐 App 播放后，这里可控制")
                            .font(.system(size: 18))
                            .foregroundColor(.gray)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                HStack(spacing: 18) {
                    controlButton(symbol: "backward.fill") { musicManager.previous() }
                    controlButton(symbol: musicManager.isPlaying ? "pause.fill" : "play.fill",
                                  large: true) { musicManager.togglePlayPause() }
                    controlButton(symbol: "forward.fill") { musicManager.next() }
                }
                .frame(maxWidth: .infinity)
            }
        )
    }

    private func controlButton(symbol: String, large: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: large ? 40 : 30))
                .foregroundColor(.white)
                .frame(minWidth: large ? 96 : 80, minHeight: 64)
                .background(Color.white.opacity(0.14))
                .cornerRadius(16)
        }
    }
}
