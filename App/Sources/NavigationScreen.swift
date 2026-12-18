import MapKit
import SwiftUI

/// Phone side of navigation: the map with the route, address search, start/stop, the next turn.
struct NavigationScreen: View {
    @EnvironmentObject private var client: SABClient
    @ObservedObject var nav: Navigator
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var pending: CLLocationCoordinate2D?

    var body: some View {
        ZStack(alignment: .top) {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    if let route = nav.route {
                        MapPolyline(route.polyline).stroke(.orange, lineWidth: 6)
                    }
                    if let pending, nav.route == nil {
                        Marker("Сюда?", systemImage: "mappin", coordinate: pending).tint(.orange)
                    }
                    if let destination = nav.destination {
                        Marker(nav.destinationTitle, systemImage: "flag.checkered", coordinate: destination.placemark.coordinate)
                            .tint(.red)
                    }
                }
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                }
                .safeAreaPadding(.top, 70)
                .onTapGesture { point in
                    guard !nav.isNavigating, let coordinate = proxy.convert(point, from: .local) else { return }
                    pending = coordinate
                }
            }
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 10) {
                if nav.isNavigating || nav.arrived {
                    TurnBanner(nav: nav)
                } else {
                    SearchPanel(nav: nav)
                }
                Spacer()
                BottomPanel(nav: nav, pending: $pending)
            }
            .padding()
        }
        .navigationTitle("Навигация")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { nav.requestPermission() }
        .onChange(of: nav.route) { _, route in
            if let route { camera = .rect(route.polyline.boundingMapRect.insetBy(dx: -2000, dy: -2000)) }
        }
        .onChange(of: nav.isNavigating) { _, navigating in
            if navigating { camera = .userLocation(followsHeading: true, fallback: .automatic) }
        }
    }
}

private struct SearchPanel: View {
    @ObservedObject var nav: Navigator

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Куда едем?", text: $nav.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !nav.query.isEmpty {
                    Button { nav.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
            }
            .padding(12)
            if !nav.completions.isEmpty {
                Divider()
                ForEach(nav.completions, id: \.self) { completion in
                    Button {
                        nav.select(completion)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title).foregroundStyle(.primary)
                            if !completion.subtitle.isEmpty {
                                Text(completion.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
            }
            if !nav.status.isEmpty {
                Divider()
                Text(nav.status).font(.footnote).foregroundStyle(.secondary).padding(10)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct TurnBanner: View {
    @ObservedObject var nav: Navigator

    var body: some View {
        HStack(spacing: 14) {
            let display = nav.display
            Image(systemName: DashPreview.symbol(display?.icon ?? DashIcon.navigation))
                .font(.system(size: 36, weight: .bold))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 4) {
                if let d = nav.distanceToManeuver, !nav.arrived {
                    Text(Self.russianDistance(d)).font(.title.bold())
                }
                Text(nav.currentInstruction).font(.headline).lineLimit(2)
                if !nav.status.isEmpty { Text(nav.status).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(DashPreview.color(DashColor.green), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    static func russianDistance(_ m: Double) -> String {
        if m < 1000 { return "\(max(0, Int((m / 10).rounded()) * 10)) м" }
        return String(format: "%.1f км", m / 1000)
    }
}

private struct BottomPanel: View {
    @ObservedObject var nav: Navigator
    @Binding var pending: CLLocationCoordinate2D?

    var body: some View {
        VStack(spacing: 10) {
            if let route = nav.route, !nav.isNavigating {
                VStack(alignment: .leading, spacing: 4) {
                    Text(nav.destinationTitle).font(.headline)
                    Text("\(TurnBanner.russianDistance(route.distance)) · \(Int(route.expectedTravelTime / 60)) мин на машине · без платных дорог")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Toggle(isOn: $nav.voiceEnabled) { Label("Голос", systemImage: "speaker.wave.2") }
                    .toggleStyle(.button)
                Spacer()
                if nav.isNavigating || nav.arrived {
                    Button(role: .destructive) { nav.stop() } label: { Label("Стоп", systemImage: "xmark") }
                        .buttonStyle(.borderedProminent).tint(.red)
                } else if nav.route != nil {
                    Button { nav.stop() } label: { Text("Сброс") }.buttonStyle(.bordered)
                    Button { nav.start() } label: { Label("Поехали", systemImage: "location.fill") }
                        .buttonStyle(.borderedProminent)
                } else if let pending {
                    Button { self.pending = nil } label: { Text("Отмена") }.buttonStyle(.bordered)
                    Button {
                        nav.setDestination(pending)
                        self.pending = nil
                    } label: { Label("Маршрут сюда", systemImage: "arrow.triangle.turn.up.right.diamond") }
                        .buttonStyle(.borderedProminent)
                } else {
                    Text("Найдите адрес или нажмите точку на карте").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
