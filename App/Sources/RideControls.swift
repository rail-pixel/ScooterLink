import Foundation

/// Joystick directions on the left handlebar.
enum Stick: String, CaseIterable, Codable, Identifiable {
    case up, down, left, right, center

    var id: String { rawValue }

    var title: String {
        switch self {
        case .up: return "Вверх"
        case .down: return "Вниз"
        case .left: return "Влево"
        case .right: return "Вправо"
        case .center: return "Центр (нажатие)"
        }
    }

    var symbol: String {
        switch self {
        case .up: return "arrowtriangle.up.fill"
        case .down: return "arrowtriangle.down.fill"
        case .left: return "arrowtriangle.left.fill"
        case .right: return "arrowtriangle.right.fill"
        case .center: return "circle.fill"
        }
    }
}

/// Which Data.Buttons byte each direction sends. The ADV160 joystick layout isn't documented,
/// so it is learned once on the bike (calibration); until then a guess is used.
struct StickMap: Codable, Equatable {
    var bytes: [UInt8: Stick]
    var calibrated: Bool

    /// Guess from OpenSAB / the vladyslavhurzhyi ADV160 fork: up/down send Previous/Next,
    /// left Back, centre Select. Replaced by calibration.
    static let guess = StickMap(bytes: [0x01: .up, 0x02: .down, 0x03: .left, 0x04: .right], calibrated: false)

    /// Mode keys switch the dash between screens: never take them for a direction.
    static let reserved: Set<UInt8> = [0x09, 0x0A]

    func stick(for raw: UInt8) -> Stick? { bytes[raw] }

    func byte(for stick: Stick) -> UInt8? { bytes.first { $0.value == stick }?.key }

    /// Builds a map from the bytes captured per direction. A byte captured twice (e.g. centre
    /// sends the same as right) stays with the first direction.
    static func from(captured: [(Stick, UInt8)]) -> StickMap {
        var bytes: [UInt8: Stick] = [:]
        for (stick, raw) in captured where bytes[raw] == nil && !reserved.contains(raw) { bytes[raw] = stick }
        return StickMap(bytes: bytes, calibrated: true)
    }

    private static let key = "stickMap"

    static func load(_ defaults: UserDefaults = .standard) -> StickMap {
        guard let data = defaults.data(forKey: key), let map = try? JSONDecoder().decode(StickMap.self, from: data) else { return .guess }
        return map
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// The dash has no "released" or "held" event: a held button repeats its byte every 0.2-0.4 s.
/// A byte within `repeatGap` of the same byte is a repeat; repeats for `holdAfter` make a hold.
struct HoldTracker {
    enum Event: Equatable {
        case press
        case repeated(held: Bool)   // held: the hold was already reported
        case hold
    }

    /// Just above the dash's 0.2-0.4 s auto-repeat (the old de-dupe used 0.45 s). Tune from the raw ms log.
    var repeatGap: TimeInterval = 0.45
    var holdAfter: TimeInterval = 0.8
    private var raw: UInt8?
    private var start = Date.distantPast
    private var last = Date.distantPast
    private var held = false

    mutating func feed(_ byte: UInt8, at time: Date) -> Event {
        defer { last = time }
        guard byte == raw, time.timeIntervalSince(last) <= repeatGap else {
            raw = byte
            start = time
            held = false
            return .press
        }
        if !held && time.timeIntervalSince(start) >= holdAfter {
            held = true
            return .hold
        }
        return .repeated(held: held)
    }
}

/// What the rider is controlling, as in RoadSync: a menu, and modes entered from it.
enum RideMode: String, CaseIterable, Equatable {
    case menu, music, volume, navigation, weather

    var title: String {
        switch self {
        case .menu: return "Меню"
        case .music: return "Музыка"
        case .volume: return "Громкость"
        case .navigation: return "Навигация"
        case .weather: return "Погода"
        }
    }
}

/// The state machine behind the joystick. Pure: it only says what should happen.
struct RideControls: Equatable {
    enum Action: Equatable {
        case previousTrack, nextTrack, playPause
        case volumeUp, volumeDown, mute, unmute
        case repeatInstruction, refreshWeather
        case entered(RideMode)        // mode changed (menu included)
        case highlighted(RideMode)    // menu selection moved
    }

    /// Volume last, as on the ADV160 photo (Volume shows only ▲).
    static let menuItems: [RideMode] = [.music, .navigation, .weather, .volume]

    private(set) var mode: RideMode = .music
    private(set) var menuIndex = 0
    /// The mode the menu was opened from: left in the menu goes back to it.
    private(set) var returnMode: RideMode = .music
    var muted = false

    var highlighted: RideMode { Self.menuItems[menuIndex] }

    /// Jump to a mode from the phone (or when navigation starts).
    mutating func show(_ newMode: RideMode) {
        if newMode == .menu, mode != .menu { returnMode = mode }
        if let i = Self.menuItems.firstIndex(of: newMode) { menuIndex = i }
        mode = newMode
    }

    mutating func handle(_ stick: Stick, _ event: HoldTracker.Event) -> [Action] {
        // Holding repeats the byte. Only volume up/down care; everywhere else act once per press.
        if case .repeated = event, !(mode == .volume && stick == .up) { return [] }
        if event == .hold, !(mode == .volume && stick == .down) { return [] }

        switch mode {
        case .menu:
            switch stick {
            // Like RoadSync: a list with ends, no wrap-around (the arrows show what's left).
            case .up:
                guard menuIndex > 0 else { return [] }
                menuIndex -= 1
                return [.highlighted(highlighted)]
            case .down:
                guard menuIndex < Self.menuItems.count - 1 else { return [] }
                menuIndex += 1
                return [.highlighted(highlighted)]
            case .right, .center:
                mode = highlighted
                return [.entered(mode)]
            case .left:
                mode = returnMode
                return [.entered(mode)]
            }

        case .music:
            switch stick {
            case .up: return [.previousTrack]
            case .down: return [.nextTrack]
            case .right, .center: return [.playPause]
            case .left: return goToMenu()
            }

        case .volume:
            switch (stick, event) {
            case (.left, _): return goToMenu()
            case (.up, _) where muted, (.down, .press) where muted:
                muted = false
                return [.unmute]
            case (.up, _): return [.volumeUp]
            case (.down, .press): return [.volumeDown]
            case (.down, .hold):
                muted = true
                return [.mute]
            case (.right, _), (.center, _):
                muted.toggle()
                return [muted ? .mute : .unmute]
            default: return []
            }

        case .navigation:
            switch stick {
            case .right, .center: return [.repeatInstruction]
            case .left: return goToMenu()
            default: return []
            }

        case .weather:
            switch stick {
            case .right, .center: return [.refreshWeather]
            case .left: return goToMenu()
            default: return []
            }
        }
    }

    private mutating func goToMenu() -> [Action] {
        if let i = Self.menuItems.firstIndex(of: mode) { menuIndex = i }
        if mode != .menu { returnMode = mode }
        mode = .menu
        return [.entered(.menu)]
    }
}
