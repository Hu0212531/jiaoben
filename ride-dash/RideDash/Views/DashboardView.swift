import SwiftUI

/// 首页桌面：横屏左右分栏（码表左、卡片右），竖屏上下布局（码表上、卡片下可滚动）。
struct DashboardView: View {
    @EnvironmentObject private var locationManager: LocationManager
    @EnvironmentObject private var weatherService: WeatherService

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            Group {
                if isLandscape {
                    HStack(spacing: 16) {
                        GaugeView()
                            .frame(width: geo.size.width * 0.52)
                        ScrollView {
                            cards
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        GaugeView()
                            .frame(height: geo.size.height * 0.46)
                        ScrollView {
                            cards
                        }
                    }
                }
            }
            .padding(16)
        }
        .task {
            // 每 10 分钟检查一次，服务内部有 30 分钟缓存，不会频繁请求。
            while !Task.isCancelled {
                await weatherService.refreshIfNeeded(location: locationManager.location)
                try? await Task.sleep(nanoseconds: 600_000_000_000)
            }
        }
        .onChange(of: locationManager.hasFix) { hasFix in
            if hasFix {
                Task { await weatherService.refreshIfNeeded(location: locationManager.location) }
            }
        }
    }

    private var cards: some View {
        VStack(spacing: 16) {
            ClockCard()
            WeatherCard()
            MusicCard()
        }
        .padding(.vertical, 2)
    }
}

/// 大码表区：速度、航向、里程小计、压弯倾角。
struct GaugeView: View {
    @EnvironmentObject private var locationManager: LocationManager
    @EnvironmentObject private var motionManager: MotionManager
    @AppStorage("speedUnit") private var speedUnit: String = "kmh"

    private var displaySpeed: Double {
        speedUnit == "mph" ? locationManager.speedKmh * 0.621371 : locationManager.speedKmh
    }
    private var unitText: String { speedUnit == "mph" ? "mph" : "km/h" }

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(Int(displaySpeed.rounded()))")
                    .font(.system(size: 150, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(unitText)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundColor(.gray)
            }

            if !locationManager.hasFix {
                Text("定位中…请到开阔处")
                    .font(.system(size: 18))
                    .foregroundColor(.orange)
            }

            HStack(spacing: 28) {
                infoBlock(title: "航向", value: locationManager.headingText)
                infoBlock(title: "里程小计",
                          value: String(format: "%.1f km", locationManager.tripDistanceMeters / 1000))
                infoBlock(title: motionManager.leanText,
                          value: "\(Int(abs(motionManager.leanDegrees).rounded()))°")
            }

            HStack(spacing: 16) {
                bigButton(title: "里程清零", symbol: "arrow.counterclockwise") {
                    locationManager.resetTrip()
                }
                bigButton(title: "倾角校准", symbol: "level") {
                    motionManager.calibrate()
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.10))
        .cornerRadius(20)
    }

    private func infoBlock(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 15)).foregroundColor(.gray)
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.white)
        }
    }

    private func bigButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 22)
                .frame(minHeight: 56)
                .background(Color.white.opacity(0.14))
                .cornerRadius(14)
        }
    }
}
