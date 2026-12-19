import Foundation
import SwiftUI

/// Things that write new kinds of data into the dash. On 2026-10-17 colour slots above 18
/// (and/or a first drawn screen) left a PCX unable to show the phone screen until the pairing was
/// deleted and redone, so drawing is a runtime switch the rider turns on, **off by default**.
enum Features {
    static let drawOnDashKey = "drawOnDash"
    /// Send our own LIVE screens (music, navigation, weather, volume) to the dash.
    static var drawOnDash: Bool { UserDefaults.standard.bool(forKey: drawOnDashKey) }
    /// Put the user's colour into the orange slots instead of RoadSync's orange. Keep off.
    static let customColours = false
}

/// Dash colour slots. 0/1 are fixed white/black; 2-18 are RoadSync's palette, registered by us
/// at connect. Slots above 18 are accepted but stop the dash from showing the phone screen.
enum DashColor {
    static let white: UInt8 = 0
    static let black: UInt8 = 1
    static let greenLight: UInt8 = 4, green: UInt8 = 5, greenDark: UInt8 = 6
    static let orangeLight: UInt8 = 13, orange: UInt8 = 14, orangeDark: UInt8 = 15
    static let greyLight: UInt8 = 16, grey: UInt8 = 17, greyDark: UInt8 = 18
}

/// Built-in dash icons (RoadSync Assignments.IconId, see docs/ADV160-FINDINGS.md). Values overlap
/// between groups: the byte means different icons in the action frame, inside an action and as
/// the content icon. 86-88 are firmware-update icons: never used.
enum DashIcon {
    static let none: UInt8 = 0
    // Live-screen action frame
    static let arrowLeft: UInt8 = 1, arrowRight: UInt8 = 2, arrowUp: UInt8 = 3, arrowDown: UInt8 = 4
    // Live-screen action contents
    static let cancel: UInt8 = 1, play: UInt8 = 3, pause: UInt8 = 4, next: UInt8 = 5, retry: UInt8 = 6
    static let volumeDown: UInt8 = 10, volumeUp: UInt8 = 11
    // Content icons
    static let navigation: UInt8 = 2, volume: UInt8 = 5
    static let sunny: UInt8 = 10, clearNight: UInt8 = 11, partlyCloudy: UInt8 = 12, cloudy: UInt8 = 13
    static let rain: UInt8 = 14, storm: UInt8 = 15, snow: UInt8 = 16, fog: UInt8 = 17
    static let forecast: UInt8 = 90, noWeather: UInt8 = 91
    static let straight: UInt8 = 39, arrive: UInt8 = 40, depart: UInt8 = 41, merge: UInt8 = 42
    static let turnRight: UInt8 = 44, sharpRight: UInt8 = 45, slightRight: UInt8 = 46, uTurnRight: UInt8 = 47
    static let forkRight: UInt8 = 48, roundaboutRight: UInt8 = 49, rampRight: UInt8 = 50, arriveRight: UInt8 = 52
    static let turnLeft: UInt8 = 53, sharpLeft: UInt8 = 54, slightLeft: UInt8 = 55, uTurnLeft: UInt8 = 56
    static let forkLeft: UInt8 = 57, roundaboutLeft: UInt8 = 58, rampLeft: UInt8 = 59, arriveLeft: UInt8 = 61
    /// Roundabout with exit number 1-8: counter-clockwise (right-hand traffic) and clockwise
    /// (left-hand traffic, e.g. Indonesia).
    static func roundaboutExit(_ exit: Int, clockwise: Bool) -> UInt8 {
        UInt8((clockwise ? 69 : 61) + max(1, min(8, exit)))
    }
    static let musicPlayer: UInt8 = 111
    static let volumeStatic: UInt8 = 117
    /// Volume 0...5 bars.
    static func volumeLevel(_ level: Int) -> UInt8 { UInt8(118 + max(0, min(5, level))) }
}

/// User theme: one accent colour, with darker and lighter variants derived from it.
struct Theme: Equatable {
    var red: Double, green: Double, blue: Double

    static let honda = Theme(red: 0.80, green: 0.08, blue: 0.12)

    var color: Color { Color(red: red, green: green, blue: blue) }

    init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    #if canImport(UIKit)
    init(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b))
    }
    #endif

    private func rgb(_ transform: (Double) -> Double) -> [UInt8] {
        [red, green, blue].map { UInt8(max(0, min(255, (transform($0) * 255).rounded()))) }
    }

    var palette: (main: [UInt8], dark: [UInt8], light: [UInt8]) { (main, dark, light) }
    var main: [UInt8] { rgb { $0 } }
    var dark: [UInt8] { rgb { $0 * 0.35 } }
    var light: [UInt8] { rgb { $0 + (1 - $0) * 0.35 } }

    // Persistence
    private static let key = "dashTheme"
    static func load() -> Theme {
        guard let values = UserDefaults.standard.array(forKey: key) as? [Double], values.count == 3 else { return .honda }
        return Theme(red: values[0], green: values[1], blue: values[2])
    }
    func save() { UserDefaults.standard.set([red, green, blue], forKey: Theme.key) }
}

/// The three colour slots a screen is drawn with.
struct ScreenColors: Equatable {
    var main: UInt8, dark: UInt8, light: UInt8
    /// The orange family, which carries the user's theme RGB (music).
    static let theme = ScreenColors(main: DashColor.orange, dark: DashColor.orangeDark, light: DashColor.orangeLight)
    /// RoadSync's navigation colours.
    static let navigation = ScreenColors(main: DashColor.green, dark: DashColor.greenDark, light: DashColor.greenLight)
    /// RoadSync's weather / volume colours.
    static let neutral = ScreenColors(main: DashColor.grey, dark: DashColor.greyDark, light: DashColor.greyLight)
}

/// Which small arrows the category menu shows (more items above/below, enter, back).
struct MenuArrows: Equatable {
    var up = false, down = false, left = false, right = false
}

/// A side button drawn on the live screen: a frame (arrow) with an icon inside.
struct DashAction: Equatable {
    var frame: UInt8
    var icon: UInt8
}

/// RoadSync's LIVE screen (CommandBuilder.f / projections.LiveScreen.a):
/// header bar, optional content icon, two text lines, optional left/right action icons.
struct LiveScreen: Equatable {
    var header: String
    var line1: String?
    var line2: String?
    var left: DashAction?
    var right: DashAction?
    var contentIcon: UInt8?
    var colors: ScreenColors
    /// Set for RoadSync's category menu (the MENU body, type 01) instead of the LIVE body:
    /// one big category icon with small arrows around it, as on the ADV160 dash photo.
    var menuArrows: MenuArrows?

    static let maxText = 30

    init(header: String, line1: String?, line2: String?, left: DashAction?, right: DashAction?,
         contentIcon: UInt8? = nil, colors: ScreenColors) {
        self.header = header; self.line1 = line1; self.line2 = line2
        self.left = left; self.right = right; self.contentIcon = contentIcon; self.colors = colors
    }

    /// Left/right arrows with an icon inside, the music-screen layout.
    init(header: String, line1: String?, line2: String?, leftAction: UInt8?, rightAction: UInt8?,
         contentIcon: UInt8? = nil, colors: ScreenColors) {
        self.init(header: header, line1: line1, line2: line2,
                  left: leftAction.map { DashAction(frame: DashIcon.arrowLeft, icon: $0) },
                  right: rightAction.map { DashAction(frame: DashIcon.arrowRight, icon: $0) },
                  contentIcon: contentIcon, colors: colors)
    }

    /// The dash font is basic: transliterate to Latin, keep printable ASCII, 30 characters.
    static func clean(_ text: String) -> [UInt8] {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let folded = latin.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let scalars = folded.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }
        return Array(String(String.UnicodeScalarView(scalars)).prefix(maxText).utf8)
    }

    private static func text(_ string: String?, color: UInt8) -> [UInt8] {
        let bytes = string.map(clean) ?? []
        return bytes.isEmpty ? [0] : [UInt8(bytes.count)] + bytes + [color]
    }

    private func action(_ action: DashAction?) -> [UInt8] {
        guard let action, action.frame != DashIcon.none else { return [DashIcon.none] }
        // frame icon, frame tint, content icon, content tint, background
        return [action.frame, DashColor.black, action.icon, DashColor.white, colors.light]
    }

    /// Icon slot of the MENU body: icon, then its tint only when there is an icon (same rule
    /// as the LIVE content icon; not confirmed for MENU).
    private static func slot(_ icon: UInt8) -> [UInt8] {
        icon == DashIcon.none ? [DashIcon.none] : [icon, DashColor.white]
    }

    func encode(requestId: UInt8) -> Data {
        // MYSTERY_BOX, request, header background (the menu has a dark header over a lighter body, per the photo)
        var bytes: [UInt8] = [0x01, requestId, menuArrows == nil ? colors.main : colors.dark]
        bytes += Self.text(header, color: DashColor.white)
        if let arrows = menuArrows {
            // MENU body: background, then icon slots up, down, left, right, content, then two lines.
            bytes += [0x01, colors.main]
            bytes += Self.slot(arrows.up ? DashIcon.arrowUp : DashIcon.none)
            bytes += Self.slot(arrows.down ? DashIcon.arrowDown : DashIcon.none)
            bytes += Self.slot(arrows.left ? DashIcon.arrowLeft : DashIcon.none)
            bytes += Self.slot(arrows.right ? DashIcon.arrowRight : DashIcon.none)
            bytes += Self.slot(contentIcon ?? DashIcon.none)
            bytes += Self.text(line1, color: DashColor.white)
            bytes += Self.text(line2, color: DashColor.white)
            return Data(bytes)
        }
        bytes += [0x02, colors.main]                                   // LIVE_SCREEN body, body background
        bytes += action(left)
        bytes += action(right)
        bytes += [colors.dark]                                         // content background
        if let icon = contentIcon, icon != DashIcon.none {
            bytes += [icon, DashColor.white]                           // content icon + tint
        } else {
            bytes += [DashIcon.none]
        }
        bytes += Self.text(line1, color: DashColor.white)
        bytes += Self.text(line2, color: DashColor.white)
        return Data(bytes)
    }
}

/// Receipt on Data.ControlPoint: [command, requestId, status, errorPosition?]
struct Receipt {
    let command: UInt8, requestId: UInt8, status: UInt8, errorPosition: UInt8?

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 3, b.count <= 4 else { return nil }
        command = b[0]; requestId = b[1]; status = b[2]
        errorPosition = b.count == 4 ? b[3] : nil
    }

    var isOK: Bool { status == 1 }
}
