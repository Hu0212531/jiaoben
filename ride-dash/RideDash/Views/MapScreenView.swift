import SwiftUI
import MapKit
import CoreLocation

struct SearchItem: Identifiable {
    let id = UUID()
    let name: String
    let subtitle: String
    /// GCJ-02（MKLocalSearch 结果即地图坐标），标注/目的地/发高德都直接用。
    let coordinate: CLLocationCoordinate2D
}

/// 地图与导航页：搜索目的地、规划路线（高德避让优先）、跟随导航、偏航重算、
/// 长按地图添加禁摩避让区。横竖屏均可用，面板自适应宽度。
struct MapScreenView: View {
    @EnvironmentObject private var locationManager: LocationManager
    @EnvironmentObject private var avoidZonesStore: AvoidZonesStore
    @AppStorage("amapKey") private var amapKey: String = ""

    @State private var searchText = ""
    @State private var results: [SearchItem] = []
    @State private var destinationName: String?
    @State private var destination: CLLocationCoordinate2D?
    @State private var route: RouteResult?
    @State private var statusText: String?
    @State private var isPlanning = false
    @State private var isNavigating = false
    @State private var followUser = true
    @State private var showZones = false
    @State private var pendingZone: PendingZone?
    @State private var pendingRadius: Double = 800
    @State private var lastReplanTime: Date = .distantPast
    @State private var replanInFlight = false

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack(alignment: .top) {
                MapViewRepresentable(
                    routeCoordinates: route?.coordinates ?? [],
                    destination: destination,
                    zones: avoidZonesStore.zones,
                    followUser: $followUser,
                    onLongPress: { coord in
                        pendingRadius = 800
                        pendingZone = PendingZone(coordinate: coord)
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                VStack(spacing: 10) {
                    searchBar
                    if !results.isEmpty {
                        resultsList
                    }
                    Spacer()
                    bottomPanel(isLandscape: isLandscape)
                }
                .padding(14)
            }
        }
        .sheet(isPresented: $showZones) {
            ZonesListView()
                .environmentObject(avoidZonesStore)
        }
        .sheet(item: $pendingZone) { item in
            zoneEditor(center: item.coordinate)
        }
        .onReceive(locationManager.$location) { loc in
            checkDeviation(location: loc)
        }
    }

    // MARK: - 顶部搜索

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.gray)
                TextField("搜索目的地", text: $searchText)
                    .font(.system(size: 20))
                    .foregroundColor(.white)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        results = []
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .background(Color(white: 0.12).opacity(0.95))
            .cornerRadius(14)

            Button {
                Task { await search() }
            } label: {
                Text("搜索")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 56)
                    .background(Color.green)
                    .cornerRadius(14)
            }
        }
    }

    private var resultsList: some View {
        VStack(spacing: 0) {
            ForEach(results) { item in
                Button {
                    selectDestination(item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.white)
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle)
                                .font(.system(size: 15))
                                .foregroundColor(.gray)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                }
                if item.id != results.last?.id {
                    Divider().background(Color.white.opacity(0.15))
                }
            }
        }
        .background(Color(white: 0.12).opacity(0.97))
        .cornerRadius(14)
    }

    // MARK: - 底部面板

    private func bottomPanel(isLandscape: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let route {
                HStack(spacing: 16) {
                    Text(route.distanceText)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("约 \(route.durationText)")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.green)
                    Spacer()
                    Text(route.source)
                        .font(.system(size: 15))
                        .foregroundColor(.gray)
                }
                Text(route.summary)
                    .font(.system(size: 17))
                    .foregroundColor(.gray)
                    .lineLimit(1)
            } else if let destinationName {
                Text("目的地：\(destinationName)")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(.white)
            } else {
                Text("搜索目的地开始规划；长按地图可添加禁摩避让区")
                    .font(.system(size: 17))
                    .foregroundColor(.gray)
            }

            if let statusText {
                Text(statusText)
                    .font(.system(size: 16))
                    .foregroundColor(.orange)
            }

            HStack(spacing: 12) {
                panelButton(title: isNavigating ? "结束导航" : "开始导航",
                            symbol: isNavigating ? "stop.fill" : "location.north.fill",
                            prominent: true) {
                    toggleNavigation()
                }
                .disabled(destination == nil || isPlanning)
                .opacity(destination == nil ? 0.4 : 1)

                panelButton(title: followUser ? "跟随中" : "回到我",
                            symbol: "scope") {
                    followUser = true
                }

                panelButton(title: "避让区（\(avoidZonesStore.enabledZones.count)）",
                            symbol: "nosign") {
                    showZones = true
                }

                if isPlanning {
                    ProgressView().tint(.white)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: isLandscape ? 640 : .infinity, alignment: .leading)
        .background(Color(white: 0.12).opacity(0.95))
        .cornerRadius(16)
    }

    private func panelButton(title: String, symbol: String, prominent: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(prominent ? .black : .white)
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .background(prominent ? Color.green : Color.white.opacity(0.14))
                .cornerRadius(14)
        }
    }

    // MARK: - 避让区编辑

    struct PendingZone: Identifiable {
        let id = UUID()
        let coordinate: CLLocationCoordinate2D
    }

    private func zoneEditor(center: CLLocationCoordinate2D) -> some View {
        VStack(spacing: 20) {
            Text("添加禁摩避让区")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(.white)
            Text("规划路线时会绕开这个圆形区域（需在设置里填高德 Key 才生效）。\n半径：\(Int(pendingRadius)) 米")
                .font(.system(size: 18))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            Slider(value: $pendingRadius, in: 200...3000, step: 100)
                .tint(.green)
                .padding(.horizontal, 8)
            HStack(spacing: 14) {
                Button("取消") { pendingZone = nil }
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(Color.white.opacity(0.14))
                    .cornerRadius(14)
                Button("添加") {
                    let name = "避让区 \(avoidZonesStore.zones.count + 1)"
                    avoidZonesStore.add(name: name, center: center, radiusMeters: pendingRadius)
                    pendingZone = nil
                    if destination != nil { Task { await plan() } }
                }
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(Color.green)
                .cornerRadius(14)
            }
            Spacer()
        }
        .padding(24)
        .background(Color.black.ignoresSafeArea())
        .presentationDetents([.medium])
    }

    // MARK: - 逻辑

    private func search() async {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        // 搜索范围中心是地图坐标，用 GCJ-02；搜索结果坐标本身也是 GCJ-02，直接用。
        if let center = locationManager.gcjCoordinate {
            request.region = MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: 0.3, longitudeDelta: 0.3))
        }
        do {
            let response = try await MKLocalSearch(request: request).start()
            results = response.mapItems.prefix(6).map { item in
                SearchItem(name: item.name ?? "未知地点",
                           subtitle: item.placemark.title ?? "",
                           coordinate: item.placemark.coordinate)
            }
            if results.isEmpty { statusText = "没搜到，换个说法试试" }
        } catch {
            statusText = "搜索失败，请检查网络"
        }
    }

    private func selectDestination(_ item: SearchItem) {
        destination = item.coordinate
        destinationName = item.name
        results = []
        searchText = item.name
        followUser = false
        Task { await plan() }
    }

    private func plan() async {
        // 起点：定位 WGS-84 转 GCJ-02；目的地：搜索结果本就是 GCJ-02。
        // RouteService 入参约定两者均为 GCJ-02。
        guard let destination, let origin = locationManager.gcjCoordinate else {
            statusText = "还没有定位，稍等再规划"
            return
        }
        isPlanning = true
        // 尝试时就记时间：规划持续失败（无网/Key 失效）时偏航检查不会每秒重试。
        lastReplanTime = Date()
        defer { isPlanning = false }
        do {
            route = try await RouteService.planRoute(
                from: origin, to: destination,
                avoidZones: avoidZonesStore, amapKey: amapKey)
            statusText = nil
            lastReplanTime = Date()
        } catch {
            statusText = "路线规划失败：\(error.localizedDescription)"
        }
    }

    private func toggleNavigation() {
        if isNavigating {
            isNavigating = false
            followUser = false
        } else {
            isNavigating = true
            followUser = true
            if route == nil { Task { await plan() } }
        }
    }

    private func checkDeviation(location: CLLocation?) {
        guard isNavigating, let location, let route, !replanInFlight else { return }
        guard Date().timeIntervalSince(lastReplanTime) > 30 else { return }
        // 路线是 GCJ-02，定位先转 GCJ-02 再算距离，两边同系。
        let gcj = CoordinateTransform.wgs84ToGcj02(location.coordinate)
        let distance = RouteService.distanceToRoute(
            location: gcj, route: route.coordinates)
        if distance > 80 {
            replanInFlight = true
            statusText = "已偏航，正在重新规划…"
            Task {
                await plan()
                replanInFlight = false
            }
        }
    }
}

// MARK: - 避让区列表

struct ZonesListView: View {
    @EnvironmentObject private var avoidZonesStore: AvoidZonesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("禁摩避让区")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Button("完成") { dismiss() }
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.green)
                    .frame(minWidth: 64, minHeight: 52)
            }
            .padding(20)

            if avoidZonesStore.zones.isEmpty {
                Spacer()
                Text("还没有避让区。\n在地图上长按任意位置即可添加，\n规划路线时会绕开启用的区域\n（需在设置里填高德 Key）。")
                    .font(.system(size: 19))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                Spacer()
            } else {
                List {
                    ForEach(avoidZonesStore.zones) { zone in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(zone.name)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundColor(.white)
                                Text("半径 \(Int(zone.radiusMeters)) 米")
                                    .font(.system(size: 15))
                                    .foregroundColor(.gray)
                                Slider(
                                    value: Binding(
                                        get: { zone.radiusMeters },
                                        set: { avoidZonesStore.setRadius(zone, radiusMeters: $0) }),
                                    in: 200...3000, step: 100)
                                .tint(.green)
                            }
                            Toggle("", isOn: Binding(
                                get: { zone.isEnabled },
                                set: { avoidZonesStore.setEnabled(zone, enabled: $0) }))
                            .labelsHidden()
                            .tint(.green)
                            Button(role: .destructive) {
                                avoidZonesStore.remove(zone)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 22))
                                    .foregroundColor(.red)
                                    .frame(minWidth: 52, minHeight: 52)
                            }
                        }
                        .listRowBackground(Color(white: 0.12))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Color.black.ignoresSafeArea())
    }
}

// MARK: - MKMapView 包装（iOS 16 稳妥方案，不用 iOS 17 的新 Map API）

struct MapViewRepresentable: UIViewRepresentable {
    var routeCoordinates: [CLLocationCoordinate2D]
    var destination: CLLocationCoordinate2D?
    var zones: [AvoidZone]
    @Binding var followUser: Bool
    var onLongPress: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = false
        map.userTrackingMode = .followWithHeading
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.6
        map.addGestureRecognizer(longPress)
        context.coordinator.mapView = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncOverlays(on: map,
                                         route: routeCoordinates,
                                         destination: destination,
                                         zones: zones)
        let desired: MKUserTrackingMode = followUser ? .followWithHeading : .none
        if map.userTrackingMode != desired {
            map.setUserTrackingMode(desired, animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: MapViewRepresentable
        weak var mapView: MKMapView?
        private var lastSignature = ""
        private var lastRouteKey = ""

        init(parent: MapViewRepresentable) { self.parent = parent }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = mapView else { return }
            let point = gesture.location(in: map)
            // convert 得到的是 GCJ-02 地图坐标，避让区圆心直接存，不转换。
            let coord = map.convert(point, toCoordinateFrom: map)
            parent.onLongPress(coord)
        }

        func syncOverlays(on map: MKMapView,
                          route: [CLLocationCoordinate2D],
                          destination: CLLocationCoordinate2D?,
                          zones: [AvoidZone]) {
            let signature = [
                "\(route.count)",
                route.first.map { "\($0.latitude),\($0.longitude)" } ?? "-",
                // 中间抽样点：起终点和点数相同但走向不同的重算路线也要能识别出变化。
                route.isEmpty ? "-" : "\(route[route.count / 2].latitude),\(route[route.count / 2].longitude)",
                route.last.map { "\($0.latitude),\($0.longitude)" } ?? "-",
                destination.map { "\($0.latitude),\($0.longitude)" } ?? "-",
                zones.map { "\($0.id)-\($0.radiusMeters)-\($0.isEnabled)" }.joined(separator: ",")
            ].joined(separator: "|")
            guard signature != lastSignature else { return }
            let routeKey = signature.split(separator: "|").prefix(4).joined(separator: "|")
            let routeChanged = routeKey != lastRouteKey
            lastRouteKey = routeKey
            lastSignature = signature

            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })

            // 以下 route / destination / zone.center 均为 GCJ-02，与底图同系，直接画。
            for zone in zones {
                let circle = MKCircle(center: zone.center, radius: zone.radiusMeters)
                circle.title = zone.isEnabled ? "zone-on" : "zone-off"
                map.addOverlay(circle)
            }
            if route.count >= 2 {
                let polyline = MKPolyline(coordinates: route, count: route.count)
                polyline.title = "route"
                map.addOverlay(polyline)
                if routeChanged, !parent.followUser {
                    map.setVisibleMapRect(
                        polyline.boundingMapRect,
                        edgePadding: UIEdgeInsets(top: 120, left: 60, bottom: 220, right: 60),
                        animated: true)
                }
            }
            if let destination {
                let annotation = MKPointAnnotation()
                annotation.coordinate = destination
                annotation.title = "目的地"
                map.addAnnotation(annotation)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = .systemGreen
                renderer.lineWidth = 7
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle)
                let enabled = circle.title == "zone-on"
                renderer.fillColor = UIColor.systemRed.withAlphaComponent(enabled ? 0.20 : 0.06)
                renderer.strokeColor = UIColor.systemRed.withAlphaComponent(enabled ? 0.9 : 0.35)
                renderer.lineWidth = 2
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            // 用户手动拖动地图时系统会切到 .none，同步回 SwiftUI 状态。
            if mode == .none, parent.followUser {
                DispatchQueue.main.async { self.parent.followUser = false }
            }
        }
    }
}
