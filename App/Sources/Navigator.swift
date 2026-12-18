import AVFoundation
import CoreLocation
import MapKit

/// Turn-by-turn on Apple Maps: address search, a route that avoids toll roads (motorcycles are
/// not allowed on most Indonesian toll roads), progress from GPS, voice prompts, and the next
/// manoeuvre for the dash. Runs in the background while a route is active (location mode).
@MainActor
final class Navigator: NSObject, ObservableObject {
    struct Step {
        let instruction: String
        let icon: UInt8
        let street: String
        let points: [Maneuver.Point]
        /// Apple Maps puts a step's manoeuvre at the END of its polyline: the polyline is the road
        /// that leads to it (checked on a Kuta–Sanur route, 15 of 15 turns).
        var end: Maneuver.Point { points.last ?? Maneuver.Point(lat: 0, lon: 0) }
    }

    @Published var query = "" { didSet { completer.queryFragment = query } }
    @Published private(set) var completions: [MKLocalSearchCompletion] = []
    @Published private(set) var destination: MKMapItem?
    @Published private(set) var route: MKRoute?
    @Published private(set) var steps: [Step] = []
    @Published private(set) var target = 1                 // index of the next manoeuvre step
    @Published private(set) var distanceToManeuver: Double?
    @Published private(set) var location: CLLocation?
    @Published private(set) var isNavigating = false
    @Published private(set) var arrived = false
    @Published private(set) var status = ""
    @Published var voiceEnabled = UserDefaults.standard.object(forKey: "navVoice") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceEnabled, forKey: "navVoice") }
    }

    /// Called whenever what the dash should show may have changed.
    var onUpdate: (@MainActor () -> Void)?
    var onLocation: (@MainActor (CLLocation) -> Void)?

    private let manager = CLLocationManager()
    private let completer = MKLocalSearchCompleter()
    private let speech = AVSpeechSynthesizer()
    private var announcedFar = -1, announcedNear = -1
    private var offRouteCount = 0
    private var lastReroute = Date.distantPast
    private var calculating = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 5
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        speech.delegate = self
    }

    // MARK: What the dash shows

    var display: NavDisplay? {
        guard isNavigating || arrived else { return nil }
        if arrived { return NavDisplay(icon: DashIcon.arrive, distance: nil, street: "", arrived: true) }
        guard steps.indices.contains(target) else { return nil }
        let step = steps[target]
        return NavDisplay(icon: step.icon, distance: distanceToManeuver, street: step.street)
    }

    var destinationTitle: String {
        guard let name = destination?.name, !name.isEmpty, name != "Unknown Location" else { return "Точка на карте" }
        return name
    }

    var currentInstruction: String {
        if arrived { return "Вы прибыли" }
        guard isNavigating, steps.indices.contains(target) else { return "" }
        return steps[target].instruction
    }

    // MARK: Search and route

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    /// One location fix (for weather) without starting navigation.
    func requestOneShotLocation() {
        requestPermission()
        manager.requestLocation()
    }

    func select(_ completion: MKLocalSearchCompletion) {
        query = ""
        completions = []
        status = "Ищу адрес…"
        Task {
            do {
                let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
                guard let item = response.mapItems.first else { status = "Адрес не найден"; return }
                destination = item
                status = ""
                await calculateRoute()
            } catch {
                status = "Поиск не удался: \(error.localizedDescription)"
            }
        }
    }

    func setDestination(_ coordinate: CLLocationCoordinate2D) {
        destination = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        Task { await calculateRoute() }
    }

    func calculateRoute() async {
        guard let destination, !calculating else { return }
        requestPermission()
        calculating = true
        defer { calculating = false }
        status = "Строю маршрут…"
        let request = MKDirections.Request()
        if let location {
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: location.coordinate))
        } else {
            request.source = MKMapItem.forCurrentLocation()
        }
        request.destination = destination
        request.transportType = .automobile
        request.tollPreference = .avoid
        do {
            let response = try await MKDirections(request: request).calculate()
            guard let best = response.routes.first else { status = "Маршрут не найден"; return }
            route = best
            steps = Self.makeSteps(best.steps)
            target = min(1, steps.count - 1)
            arrived = false
            announcedFar = -1; announcedNear = -1
            offRouteCount = 0
            status = ""
            if let location { progress(at: location) }
            onUpdate?()
        } catch {
            status = "Маршрут не построен: \(error.localizedDescription)"
        }
    }

    func start() {
        guard route != nil else { return }
        requestPermission()
        isNavigating = true
        arrived = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        if voiceEnabled, steps.indices.contains(target) { say(steps[target].instruction) }
        onUpdate?()
    }

    func stop() {
        isNavigating = false
        arrived = false
        route = nil
        steps = []
        destination = nil
        distanceToManeuver = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        onUpdate?()
    }

    /// Select on the handlebar: say the next manoeuvre again.
    func repeatInstruction() {
        guard isNavigating, steps.indices.contains(target) else { return }
        say(spoken(steps[target].instruction, distance: distanceToManeuver))
    }

    static func makeSteps(_ routeSteps: [MKRoute.Step]) -> [Step] {
        let raw: [(String, [Maneuver.Point])] = routeSteps.map { step in
            let count = step.polyline.pointCount
            var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
            step.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
            return (step.instructions, coords.map { Maneuver.Point(lat: $0.latitude, lon: $0.longitude) })
        }
        var result: [Step] = []
        for (i, (text, points)) in raw.enumerated() {
            var angle: Double?
            if i + 1 < raw.count, let incoming = headingAtEnd(points), let outgoing = headingAtStart(raw[i + 1].1) {
                angle = Maneuver.turnAngle(from: incoming, to: outgoing)
            }
            let icon = Maneuver.icon(instruction: text, angle: angle, isFirst: i == 0, isLast: i == raw.count - 1)
            result.append(Step(instruction: text, icon: icon, street: Maneuver.street(from: text), points: points))
        }
        return result
    }

    /// Heading of the last ~20 m of a polyline.
    private static func headingAtEnd(_ points: [Maneuver.Point]) -> Double? {
        guard let last = points.last else { return nil }
        for p in points.dropLast().reversed() where Maneuver.distance(p, last) >= 15 {
            return Maneuver.bearing(p, last)
        }
        return points.count >= 2 ? Maneuver.bearing(points[points.count - 2], last) : nil
    }

    private static func headingAtStart(_ points: [Maneuver.Point]) -> Double? {
        guard let first = points.first else { return nil }
        for p in points.dropFirst() where Maneuver.distance(first, p) >= 15 {
            return Maneuver.bearing(first, p)
        }
        return points.count >= 2 ? Maneuver.bearing(first, points[1]) : nil
    }

    // MARK: Progress

    private func progress(at location: CLLocation) {
        guard isNavigating, steps.indices.contains(target) else { return }
        let here = Maneuver.Point(lat: location.coordinate.latitude, lon: location.coordinate.longitude)

        func closest(_ points: [Maneuver.Point]) -> (index: Int, distance: Double) {
            guard points.count >= 2 else { return (0, points.first.map { Maneuver.distance(here, $0) } ?? .infinity) }
            var best = (index: 0, distance: Double.infinity)
            for i in 0..<(points.count - 1) {
                let d = Maneuver.distance(here, toSegment: points[i], points[i + 1])
                if d < best.distance { best = (i, d) }
            }
            return best
        }

        // Reached the manoeuvre point, or already riding on the next step's road: move on.
        let reach = max(20, min(40, location.speed * 2))
        while steps.indices.contains(target) {
            let atPoint = Maneuver.distance(here, steps[target].end) < reach
            let onNext = target + 1 < steps.count
                && closest(steps[target + 1].points).distance < 15 && closest(steps[target].points).distance > 30
            guard atPoint || onNext else { break }
            if target == steps.count - 1 { arrive(); return }
            target += 1
        }

        // Distance along this step's road to its end, from the closest point on it.
        let leg = steps[target].points
        let best = closest(leg)
        if leg.count >= 2 {
            var remaining = Maneuver.distance(here, leg[best.index + 1])
            for i in (best.index + 1)..<(leg.count - 1) { remaining += Maneuver.distance(leg[i], leg[i + 1]) }
            distanceToManeuver = remaining
        } else {
            distanceToManeuver = Maneuver.distance(here, steps[target].end)
        }

        let nextBest = target + 1 < steps.count ? closest(steps[target + 1].points).distance : .infinity
        if min(best.distance, nextBest) > 50 && location.horizontalAccuracy < 40 {
            offRouteCount += 1
            if offRouteCount >= 3, Date().timeIntervalSince(lastReroute) > 10 {
                lastReroute = Date()
                offRouteCount = 0
                status = "Перестраиваю маршрут…"
                if voiceEnabled { say("Перестраиваю маршрут") }
                Task { await calculateRoute() }
            }
        } else {
            offRouteCount = 0
        }
        announce()
    }

    private func arrive() {
        arrived = true
        isNavigating = false
        distanceToManeuver = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        if voiceEnabled { say("Вы прибыли") }
        onUpdate?()
    }

    private func announce() {
        guard voiceEnabled, let d = distanceToManeuver, steps.indices.contains(target) else { return }
        let text = steps[target].instruction
        if d < 60, announcedNear != target {
            announcedNear = target
            announcedFar = target
            say(text)
        } else if d < 400, d > 150, announcedFar != target {
            announcedFar = target
            say(spoken(text, distance: d))
        }
    }

    private func spoken(_ instruction: String, distance: Double?) -> String {
        guard let distance, distance >= 60 else { return instruction }
        let rounded = distance < 1000 ? "\(Int((distance / 50).rounded()) * 50) метров" : String(format: "%.1f километра", distance / 1000)
        let lower = instruction.prefix(1).lowercased() + instruction.dropFirst()
        return "Через \(rounded) \(lower)"
    }

    private func say(_ text: String) {
        guard !text.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        speech.speak(utterance)
    }
}

extension Navigator: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            self.location = last
            if self.status.hasPrefix("Нет GPS") { self.status = "" }
            self.onLocation?(last)
            let before = self.display
            self.progress(at: last)
            if self.isNavigating || self.display != before { self.onUpdate?() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown is transient: the next fix will come.
        if (error as? CLError)?.code == .locationUnknown { return }
        Task { @MainActor in self.status = "Нет GPS: \(error.localizedDescription)" }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .denied, .restricted: self.status = "Нет доступа к геопозиции: разрешите в Настройках"
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            default: break
            }
        }
    }
}

extension Navigator: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = Array(completer.results.prefix(8))
        Task { @MainActor in self.completions = results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.completions = [] }
    }
}

extension Navigator: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard !self.speech.isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
