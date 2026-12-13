import SwiftUI
import UIKit

@main
struct RideDashApp: App {
    @StateObject private var locationManager = LocationManager()
    @StateObject private var motionManager = MotionManager()
    @StateObject private var weatherService = WeatherService()
    @StateObject private var musicManager = MusicManager()
    @StateObject private var avoidZonesStore = AvoidZonesStore()
    @StateObject private var cameraManager = CameraManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(locationManager)
                .environmentObject(motionManager)
                .environmentObject(weatherService)
                .environmentObject(musicManager)
                .environmentObject(avoidZonesStore)
                .environmentObject(cameraManager)
                .preferredColorScheme(.dark)
                .onAppear {
                    // 骑行时屏幕常亮，避免中途熄屏。代价是耗电和发热，README 里有说明。
                    UIApplication.shared.isIdleTimerDisabled = true
                    locationManager.requestAndStart()
                    motionManager.start()
                    musicManager.start()
                    // 碰撞检测（加速度突变）触发时锁定录像文件。
                    motionManager.onCrashDetected = { [weak cameraManager] in
                        cameraManager?.lockCurrentAndPrevious()
                    }
                }
        }
    }
}
