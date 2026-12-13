import SwiftUI

/// 设置页：高德 Key、速度单位、记录仪容量、倾角校准、关于。
/// Key 只存在本机 UserDefaults，不随源码分发（仓库公开，代码里没有任何 Key）。
struct SettingsView: View {
    @EnvironmentObject private var motionManager: MotionManager
    @EnvironmentObject private var cameraManager: CameraManager

    @AppStorage("amapKey") private var amapKey: String = ""
    @AppStorage("speedUnit") private var speedUnit: String = "kmh"
    @AppStorage("recorderCapGB") private var recorderCapGB: Double = 4

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "骑行桌面 v\(version) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("设置")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(.white)

                section(title: "高德地图 Key（禁摩避让需要）") {
                    TextField("粘贴高德 Web 服务 Key", text: $amapKey)
                        .font(.system(size: 19, design: .monospaced))
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 58)
                        .background(Color.white.opacity(0.10))
                        .cornerRadius(12)
                    Text(amapKey.isEmpty
                         ? "未填写：路线走苹果地图，不避让禁摩区。Key 在高德开放平台免费申请，类型选「Web 服务」。"
                         : "已填写：路线走高德并避让启用的禁摩区。Key 只存在本机。")
                        .font(.system(size: 16))
                        .foregroundColor(.gray)
                }

                section(title: "速度单位") {
                    Picker("速度单位", selection: $speedUnit) {
                        Text("km/h").tag("kmh")
                        Text("mph").tag("mph")
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 52)
                }

                section(title: "行车记录仪容量上限") {
                    Picker("容量上限", selection: $recorderCapGB) {
                        Text("2 GB").tag(2.0)
                        Text("4 GB").tag(4.0)
                        Text("8 GB").tag(8.0)
                        Text("16 GB").tag(16.0)
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 52)
                    Text("超过上限自动删最旧的未锁定录像；碰撞锁定的文件不会被删。")
                        .font(.system(size: 16))
                        .foregroundColor(.gray)
                }

                section(title: "压弯倾角校准") {
                    HStack(spacing: 16) {
                        Text("当前倾角 \(Int(abs(motionManager.leanDegrees).rounded()))°（\(motionManager.leanText)）")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.white)
                        Spacer()
                        Button("设为 0 度") {
                            motionManager.calibrate()
                        }
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 56)
                        .background(Color.green)
                        .cornerRadius(14)
                    }
                    Text("车辆直立、手机装好支架后点校准。换支架角度后需重新校准。")
                        .font(.system(size: 16))
                        .foregroundColor(.gray)
                }

                section(title: "关于") {
                    Text(versionText)
                        .font(.system(size: 19))
                        .foregroundColor(.white)
                    Text("无激活码、无统计上报、无第三方 SDK。定位和录像只存在本机；天气走 Open-Meteo 免费接口；路线在填了 Key 时走高德 Web 服务。")
                        .font(.system(size: 16))
                        .foregroundColor(.gray)
                }
            }
            .padding(22)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func section<Content: View>(title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(.gray)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.10))
        .cornerRadius(18)
    }
}
