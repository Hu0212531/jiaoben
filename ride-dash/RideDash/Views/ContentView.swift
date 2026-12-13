import SwiftUI

enum AppTab: String, CaseIterable {
    case dashboard, map, recorder, settings
    var title: String {
        switch self {
        case .dashboard: return "首页"
        case .map: return "地图"
        case .recorder: return "录像"
        case .settings: return "设置"
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: return "gauge"
        case .map: return "map"
        case .recorder: return "video.circle"
        case .settings: return "gearshape"
        }
    }
}

/// 主框架：横屏左侧导航栏，竖屏底部导航栏；按钮尺寸按戴手套设计。
/// 各页面用 ZStack 保活，切页不销毁状态（录像在后台继续、地图路线不丢）。
struct ContentView: View {
    @State private var tab: AppTab = .dashboard
    @EnvironmentObject private var cameraManager: CameraManager

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            Group {
                if isLandscape {
                    HStack(spacing: 0) {
                        navRail(vertical: true)
                        content
                    }
                } else {
                    VStack(spacing: 0) {
                        content
                        navRail(vertical: false)
                    }
                }
            }
            .background(Color.black.ignoresSafeArea())
        }
    }

    private var content: some View {
        ZStack {
            DashboardView()
                .opacity(tab == .dashboard ? 1 : 0)
                .allowsHitTesting(tab == .dashboard)
            MapScreenView()
                .opacity(tab == .map ? 1 : 0)
                .allowsHitTesting(tab == .map)
            RecorderView(isActive: tab == .recorder)
                .opacity(tab == .recorder ? 1 : 0)
                .allowsHitTesting(tab == .recorder)
            SettingsView()
                .opacity(tab == .settings ? 1 : 0)
                .allowsHitTesting(tab == .settings)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func navRail(vertical: Bool) -> some View {
        let layout = vertical
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            ForEach(AppTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 28))
                            if item == .recorder, cameraManager.isRecording {
                                Circle().fill(Color.red)
                                    .frame(width: 12, height: 12)
                                    .offset(x: 8, y: -4)
                            }
                        }
                        Text(item.title).font(.system(size: 15, weight: .medium))
                    }
                    .foregroundColor(tab == item ? .green : .gray)
                    .frame(minWidth: 76, minHeight: 64)
                    .background(tab == item ? Color.white.opacity(0.12) : Color.clear)
                    .cornerRadius(14)
                }
            }
        }
        .padding(vertical ? .vertical : .horizontal, 10)
        .padding(vertical ? .horizontal : .vertical, 6)
        .background(Color(white: 0.08))
    }
}
