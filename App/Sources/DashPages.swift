import Foundation

/// The pages our dash screen can show. Menu (and Back, while drawing is on) cycles through them.
enum DashPage: Int, CaseIterable, Identifiable {
    case music, navigation, weather, volume

    var id: Int { rawValue }

    /// Phone UI title.
    var title: String {
        switch self {
        case .music: return "Музыка"
        case .navigation: return "Навигация"
        case .weather: return "Погода"
        case .volume: return "Громкость"
        }
    }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .navigation: return "arrow.triangle.turn.up.right.diamond.fill"
        case .weather: return "cloud.sun.fill"
        case .volume: return "speaker.wave.2.fill"
        }
    }

    var next: DashPage { DashPage(rawValue: (rawValue + 1) % DashPage.allCases.count) ?? .music }
}

/// What the navigation page shows: the next manoeuvre.
struct NavDisplay: Equatable {
    var icon: UInt8
    var distance: Double?      // metres to the manoeuvre; nil = no number
    var street: String
    var arrived = false
}

/// What the weather page shows.
struct WeatherNow: Equatable {
    var temperature: Double
    var code: Int              // WMO weather code
    var isDay: Bool
    var place: String

    var icon: UInt8 { WeatherCodes.icon(code: code, isDay: isDay) }
    /// Dash text: ASCII only, e.g. "28C Rain".
    var dashLine: String { "\(Int(temperature.rounded()))C \(WeatherCodes.english(code))" }
    var russian: String { WeatherCodes.russian(code) }
}

/// Dash strings are built by hand in ASCII: the dash cannot show "м", "°" or Cyrillic.
enum DashText {
    static func distance(_ metres: Double) -> String {
        if metres < 100 { return "\(max(0, Int((metres / 10).rounded()) * 10)) m" }
        if metres < 1000 { return "\(Int((metres / 50).rounded()) * 50) m" }
        if metres < 10_000 { return String(format: "%.1f km", metres / 1000) }
        return "\(Int((metres / 1000).rounded())) km"
    }

    /// Indonesian street names are long: "Jalan Raya Mawang" -> "Jl. Raya Mawang".
    static func street(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        for (long, short) in [("Jalan ", "Jl. "), ("Gang ", "Gg. ")] where s.hasPrefix(long) {
            s = short + s.dropFirst(long.count)
        }
        return s
    }
}

/// The screens, as pure functions of state, so they can be tested without a bike.
enum DashScreens {
    static func music(playing: Bool) -> LiveScreen {
        LiveScreen(header: "Music",
                   line1: playing ? "Playing" : "Paused",
                   line2: nil,
                   leftAction: playing ? DashIcon.pause : DashIcon.play,
                   rightAction: DashIcon.next,
                   colors: .theme)
    }

    /// Arrow + distance in the content area, street in the header (unverified layout: RoadSync
    /// puts the street on line 2 and hides the arrow, which loses the arrow on most steps).
    static func navigation(_ nav: NavDisplay?) -> LiveScreen {
        guard let nav else {
            return LiveScreen(header: "Navigation", line1: "No route", line2: nil,
                              left: nil, right: nil, contentIcon: DashIcon.navigation, colors: .navigation)
        }
        let street = DashText.street(nav.street)
        let line1: String
        if nav.arrived { line1 = "Arrived" } else { line1 = nav.distance.map(DashText.distance) ?? "" }
        return LiveScreen(header: street.isEmpty ? "Navigation" : street,
                          line1: line1, line2: nil, left: nil, right: nil,
                          contentIcon: nav.icon, colors: .navigation)
    }

    static func weather(_ now: WeatherNow?) -> LiveScreen {
        guard let now else {
            return LiveScreen(header: "Weather", line1: "No data", line2: nil,
                              left: nil, right: nil, contentIcon: DashIcon.noWeather, colors: .neutral)
        }
        return LiveScreen(header: now.place.isEmpty ? "Weather" : now.place,
                          line1: now.dashLine, line2: nil, left: nil, right: nil,
                          contentIcon: now.icon, colors: .neutral)
    }

    /// Up/down change the volume on this page.
    static func volume(percent: Int?) -> LiveScreen {
        let level: Int
        if let percent { level = percent <= 0 ? 0 : ((min(100, percent) - 1) * 5) / 100 + 1 } else { level = 0 }
        return LiveScreen(header: "Volume",
                          line1: percent.map { "\($0)%" } ?? "?",
                          line2: nil,
                          left: DashAction(frame: DashIcon.arrowUp, icon: DashIcon.volumeUp),
                          right: DashAction(frame: DashIcon.arrowDown, icon: DashIcon.volumeDown),
                          contentIcon: percent == nil ? DashIcon.volume : DashIcon.volumeLevel(level),
                          colors: .neutral)
    }
}

/// WMO weather codes (Open-Meteo) to dash icons and words.
enum WeatherCodes {
    static func icon(code: Int, isDay: Bool) -> UInt8 {
        switch code {
        case 0, 1: return isDay ? DashIcon.sunny : DashIcon.clearNight
        case 2: return DashIcon.partlyCloudy
        case 3: return DashIcon.cloudy
        case 45, 48: return DashIcon.fog
        case 51...67, 80...82: return DashIcon.rain
        case 71...77, 85, 86: return DashIcon.snow
        case 95...99: return DashIcon.storm
        default: return DashIcon.cloudy
        }
    }

    static func english(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67, 80...82: return "Rain"
        case 71...77, 85, 86: return "Snow"
        case 95...99: return "Storm"
        default: return "Cloudy"
        }
    }

    static func russian(_ code: Int) -> String {
        switch code {
        case 0: return "Ясно"
        case 1: return "Почти ясно"
        case 2: return "Переменная облачность"
        case 3: return "Пасмурно"
        case 45, 48: return "Туман"
        case 51...57: return "Морось"
        case 61...67, 80...82: return "Дождь"
        case 71...77, 85, 86: return "Снег"
        case 95...99: return "Гроза"
        default: return "Облачно"
        }
    }
}
