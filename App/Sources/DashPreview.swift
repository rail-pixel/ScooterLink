import SwiftUI

/// A phone-side drawing of the frame we send, so the layout can be checked without the bike.
/// Colours are RoadSync's palette; icons are SF Symbols standing in for the dash's own.
struct DashPreview: View {
    let screen: LiveScreen

    var body: some View {
        if let arrows = screen.menuArrows { menuBody(arrows) } else { liveBody }
    }

    /// RoadSync's category menu: name, big icon, small arrows.
    private func menuBody(_ arrows: MenuArrows) -> some View {
        VStack(spacing: 0) {
            Text(Self.ascii(screen.header))
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Self.color(screen.colors.dark))
            VStack(spacing: 6) {
                Image(systemName: "arrowtriangle.up.fill").font(.caption2).opacity(arrows.up ? 1 : 0)
                HStack {
                    Image(systemName: "arrowtriangle.left.fill").font(.caption2).opacity(arrows.left ? 1 : 0)
                    Spacer()
                    Image(systemName: Self.symbol(screen.contentIcon ?? 0)).font(.system(size: 56, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrowtriangle.right.fill").font(.caption2).opacity(arrows.right ? 1 : 0)
                }
                Image(systemName: "arrowtriangle.down.fill").font(.caption2).opacity(arrows.down ? 1 : 0)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 130)
            .background(Self.color(screen.colors.main))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.15)))
    }

    private var liveBody: some View {
        VStack(spacing: 0) {
            Text(Self.ascii(screen.header))
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Self.color(screen.colors.main))
            HStack(spacing: 10) {
                actionView(screen.left)
                VStack(spacing: 6) {
                    if let icon = screen.contentIcon, icon != DashIcon.none {
                        Image(systemName: Self.symbol(icon))
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    if let line1 = screen.line1, !line1.isEmpty {
                        Text(Self.ascii(line1)).font(.title2.weight(.bold)).foregroundStyle(.white)
                    }
                    if let line2 = screen.line2, !line2.isEmpty {
                        Text(Self.ascii(line2)).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 110)
                .background(Self.color(screen.colors.dark), in: RoundedRectangle(cornerRadius: 10))
                actionView(screen.right)
            }
            .padding(10)
            .background(Self.color(screen.colors.main))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.15)))
    }

    @ViewBuilder
    private func actionView(_ action: DashAction?) -> some View {
        if let action {
            VStack(spacing: 2) {
                Image(systemName: Self.frameSymbol(action.frame)).font(.caption2.bold())
                Image(systemName: Self.actionSymbol(action.icon)).font(.title3.bold())
            }
            .foregroundStyle(.white)
            .frame(width: 44, height: 64)
            .background(Self.color(screen.colors.light), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    static func ascii(_ text: String) -> String {
        String(decoding: LiveScreen.clean(text), as: UTF8.self)
    }

    static func color(_ slot: UInt8) -> Color {
        let rgb: [UInt8]
        switch slot {
        case 0: rgb = [255, 255, 255]
        case 1: rgb = [0, 0, 0]
        case 2: rgb = [0xD6, 0x47, 0x47]
        case 3: rgb = [0x38, 0xA8, 0x43]
        case 4: rgb = [0x30, 0x9A, 0x87]
        case 5: rgb = [0x24, 0x73, 0x65]
        case 6: rgb = [0x0B, 0x27, 0x22]
        case 13: rgb = [0xD8, 0x84, 0x2B]
        case 14: rgb = [0xAA, 0x69, 0x27]
        case 15: rgb = [0x4C, 0x28, 0x0A]
        case 16: rgb = [0x71, 0x71, 0x71]
        case 17: rgb = [0x4B, 0x4B, 0x4B]
        case 18: rgb = [0x27, 0x27, 0x27]
        default: rgb = [0x40, 0x40, 0x40]
        }
        return Color(red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
    }

    static func frameSymbol(_ id: UInt8) -> String {
        switch id {
        case DashIcon.arrowLeft: return "chevron.left"
        case DashIcon.arrowRight: return "chevron.right"
        case DashIcon.arrowUp: return "chevron.up"
        case DashIcon.arrowDown: return "chevron.down"
        default: return "square"
        }
    }

    static func actionSymbol(_ id: UInt8) -> String {
        switch id {
        case DashIcon.cancel: return "xmark"
        case DashIcon.play: return "play.fill"
        case DashIcon.pause: return "pause.fill"
        case DashIcon.next: return "forward.end.fill"
        case DashIcon.retry: return "arrow.clockwise"
        case DashIcon.volumeDown: return "speaker.minus.fill"
        case DashIcon.volumeUp: return "speaker.plus.fill"
        default: return "questionmark"
        }
    }

    /// Content icon → SF Symbol stand-in.
    static func symbol(_ id: UInt8) -> String {
        switch id {
        case DashIcon.navigation: return "location.north.line.fill"
        case DashIcon.volume, 117: return "speaker.wave.2.fill"
        case 118: return "speaker.slash.fill"
        case 119, 120: return "speaker.wave.1.fill"
        case 121, 122: return "speaker.wave.2.fill"
        case 123: return "speaker.wave.3.fill"
        case DashIcon.sunny: return "sun.max.fill"
        case DashIcon.clearNight: return "moon.stars.fill"
        case DashIcon.partlyCloudy: return "cloud.sun.fill"
        case DashIcon.cloudy: return "cloud.fill"
        case DashIcon.rain: return "cloud.rain.fill"
        case DashIcon.storm: return "cloud.bolt.rain.fill"
        case DashIcon.snow: return "snowflake"
        case DashIcon.fog: return "cloud.fog.fill"
        case DashIcon.forecast: return "calendar"
        case DashIcon.noWeather: return "questionmark.circle"
        case DashIcon.straight: return "arrow.up"
        case DashIcon.arrive, DashIcon.arriveLeft, DashIcon.arriveRight: return "flag.checkered"
        case DashIcon.depart: return "location.fill"
        case DashIcon.merge: return "arrow.merge"
        case DashIcon.turnRight: return "arrow.turn.up.right"
        case DashIcon.turnLeft: return "arrow.turn.up.left"
        case DashIcon.slightRight, DashIcon.forkRight, DashIcon.rampRight: return "arrow.up.right"
        case DashIcon.slightLeft, DashIcon.forkLeft, DashIcon.rampLeft: return "arrow.up.left"
        case DashIcon.sharpRight: return "arrow.down.right"
        case DashIcon.sharpLeft: return "arrow.down.left"
        case DashIcon.uTurnRight: return "arrow.uturn.down"
        case DashIcon.uTurnLeft: return "arrow.uturn.down"
        case DashIcon.roundaboutRight, DashIcon.roundaboutLeft, 51, 60, 62...77: return "arrow.triangle.2.circlepath"
        case DashIcon.musicPlayer: return "music.note"
        default: return "questionmark.square"
        }
    }
}
