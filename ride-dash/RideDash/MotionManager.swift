import Foundation
import CoreMotion
import Combine

/// 压弯倾角（deviceMotion attitude.roll）与碰撞检测（userAcceleration 突变）。
/// 手机在支架上的安装姿态各不相同，所以提供校准：把当前 roll 记为 0 度。
final class MotionManager: ObservableObject {
    /// 校准后的倾角（度）。正负号只表示方向，界面显示绝对值 + 左/右。
    @Published private(set) var leanDegrees: Double = 0
    @Published private(set) var isAvailable: Bool = false

    /// 加速度突变超阈值时回调（碰撞锁定录像用），带 10 秒冷却。
    var onCrashDetected: (() -> Void)?

    private let motion = CMMotionManager()
    private var rawRollDegrees: Double = 0
    private var calibrationOffset: Double {
        get { UserDefaults.standard.double(forKey: "leanCalibrationOffset") }
        set { UserDefaults.standard.set(newValue, forKey: "leanCalibrationOffset") }
    }
    private var lastCrashTime: Date = .distantPast
    /// 碰撞阈值：userAcceleration 单位为 g。正常骑行颠簸一般 <1.5g，
    /// 2.8g 以上大概率是摔车/撞击。宁可误锁一段录像，也不要漏掉事故片段。
    private let crashThresholdG: Double = 2.8

    func start() {
        guard motion.isDeviceMotionAvailable else {
            isAvailable = false
            return
        }
        isAvailable = true
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.rawRollDegrees = data.attitude.roll * 180.0 / .pi
            self.leanDegrees = self.rawRollDegrees - self.calibrationOffset

            let a = data.userAcceleration
            let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            if magnitude > self.crashThresholdG,
               Date().timeIntervalSince(self.lastCrashTime) > 10 {
                self.lastCrashTime = Date()
                self.onCrashDetected?()
            }
        }
    }

    /// 把当前姿态设为 0 度。应在车辆直立、手机装好支架后点。
    func calibrate() {
        calibrationOffset = rawRollDegrees
        leanDegrees = 0
    }

    var leanText: String {
        let absDeg = abs(leanDegrees)
        if absDeg < 2 { return "直立" }
        return leanDegrees > 0 ? "右倾" : "左倾"
    }
}
