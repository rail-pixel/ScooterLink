import Foundation

/// Apple Maps route steps carry only a localized sentence and a polyline, no manoeuvre type.
/// The dash arrow is worked out from the sentence (Russian, English, Indonesian words) and, where
/// the words don't say, from the angle between the road before and after the manoeuvre.
enum Maneuver {
    struct Point: Equatable { var lat: Double, lon: Double }

    /// Initial bearing from a to b, degrees 0...360 clockwise from north.
    static func bearing(_ a: Point, _ b: Point) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180
        let Δλ = (b.lon - a.lon) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        let θ = atan2(y, x) * 180 / .pi
        return (θ + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Signed change of heading, -180...180; positive = turning right.
    static func turnAngle(from incoming: Double, to outgoing: Double) -> Double {
        var d = outgoing - incoming
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        return d
    }

    /// Distance in metres (equirectangular; fine for the few hundred metres we compare).
    static func distance(_ a: Point, _ b: Point) -> Double {
        let x = (b.lon - a.lon) * .pi / 180 * cos((a.lat + b.lat) / 2 * .pi / 180)
        let y = (b.lat - a.lat) * .pi / 180
        return sqrt(x * x + y * y) * 6_371_000
    }

    /// Distance from p to the segment a-b, in metres.
    static func distance(_ p: Point, toSegment a: Point, _ b: Point) -> Double {
        let k = cos(p.lat * .pi / 180) * 111_320.0
        let ax = (a.lon - p.lon) * k, ay = (a.lat - p.lat) * 110_540
        let bx = (b.lon - p.lon) * k, by = (b.lat - p.lat) * 110_540
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
        let cx = ax + t * dx, cy = ay + t * dy
        return sqrt(cx * cx + cy * cy)
    }

    private enum Side { case left, right }
    private enum Kind { case straight, slight, normal, sharp, uTurn, fork, ramp }

    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    /// Roundabout exit number from "3-й съезд", "third exit", "exit 2", "keluar ke-2".
    static func roundaboutExit(_ text: String) -> Int? {
        let t = text.lowercased()
        let words: [(String, Int)] = [
            ("перв", 1), ("втор", 2), ("трет", 3), ("четв", 4), ("пят", 5), ("шест", 6), ("седьм", 7), ("восьм", 8),
            ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("sixth", 6), ("seventh", 7), ("eighth", 8),
            ("pertama", 1), ("kedua", 2), ("ketiga", 3), ("keempat", 4), ("kelima", 5),
        ]
        if let match = t.range(of: #"(\d)\s*(-?й|st|nd|rd|th)?\s*(съезд|exit)"#, options: .regularExpression)
            ?? t.range(of: #"(съезд|exit|keluar ke-?)\s*(\d)"#, options: .regularExpression),
           let digit = t[match].first(where: \.isNumber), let n = Int(String(digit)), (1...8).contains(n) {
            return n
        }
        guard has(t, ["съезд", "exit", "keluar"]) else { return nil }
        return words.first { t.contains($0.0) }?.1
    }

    /// The dash icon for a step.
    /// - Parameters:
    ///   - angle: heading change at the manoeuvre (positive = right), if known.
    ///   - isFirst / isLast: departure and arrival steps.
    ///   - leftHandTraffic: Indonesia drives on the left: roundabouts go clockwise.
    static func icon(instruction: String, angle: Double?, isFirst: Bool = false, isLast: Bool = false,
                     leftHandTraffic: Bool = true) -> UInt8 {
        let t = instruction.lowercased()
        if isLast || has(t, ["пункт назначения", "прибыт", "destination", "arrive", "tujuan"]) {
            if has(t, ["справа", "on the right", "di kanan"]) { return DashIcon.arriveRight }
            if has(t, ["слева", "on the left", "di kiri"]) { return DashIcon.arriveLeft }
            return DashIcon.arrive
        }
        if isFirst && t.isEmpty { return DashIcon.depart }

        if has(t, ["кольц", "кругов", "roundabout", "bundaran", "rotary"]) {
            if let exit = roundaboutExit(t) { return DashIcon.roundaboutExit(exit, clockwise: leftHandTraffic) }
            return leftHandTraffic ? DashIcon.roundaboutLeft : DashIcon.roundaboutRight
        }

        // Side words are matched without the road name ("Jalan … Kanan" must not turn us right).
        let street = Maneuver.street(from: instruction).lowercased()
        let sideText = street.isEmpty ? t : t.replacingOccurrences(of: street, with: " ")
        var side: Side?
        if has(sideText, ["направо", "правее", "вправо", "right", "kanan"]) { side = .right }
        else if has(sideText, ["налево", "левее", "влево", "left", "kiri"]) { side = .left }
        else if let angle, abs(angle) >= 20, !has(t, ["развернитесь", "разворот", "u-turn", "make a u", "putar balik"]) {
            side = angle > 0 ? .right : .left
        }

        var kind: Kind?
        if has(t, ["развернитесь", "разворот", "u-turn", "make a u", "putar balik"]) { kind = .uTurn }
        else if has(t, ["плавно", "slight", "sedikit"]) { kind = .slight }
        else if has(t, ["резко", "sharp", "tajam"]) { kind = .sharp }
        else if has(t, ["держитесь", "keep ", "tetap di"]) { kind = .fork }
        else if has(t, ["съезд", "take exit", "take the exit", "ramp", "jalan keluar"]) { kind = .ramp }
        else if side == nil, has(t, ["прямо", "продолжайте", "straight", "continue", "lurus"]) { kind = .straight }
        else if side != nil, let angle {
            let a = abs(angle)
            kind = a < 45 ? .slight : a < 135 ? .normal : a < 165 ? .sharp : .uTurn
        } else if side != nil { kind = .normal }

        if kind == .uTurn {
            // A U-turn swings across oncoming traffic: right in left-hand traffic.
            return (side ?? (leftHandTraffic ? .right : .left)) == .right ? DashIcon.uTurnRight : DashIcon.uTurnLeft
        }
        guard let side, kind != .straight else { return DashIcon.straight }
        switch (kind ?? .normal, side) {
        case (.slight, .right): return DashIcon.slightRight
        case (.slight, .left): return DashIcon.slightLeft
        case (.sharp, .right): return DashIcon.sharpRight
        case (.sharp, .left): return DashIcon.sharpLeft
        case (.fork, .right): return DashIcon.forkRight
        case (.fork, .left): return DashIcon.forkLeft
        case (.ramp, .right): return DashIcon.rampRight
        case (.ramp, .left): return DashIcon.rampLeft
        case (_, .right): return DashIcon.turnRight
        case (_, .left): return DashIcon.turnLeft
        }
    }

    /// The road name inside "Поверните направо на дорогу Jalan Teuku Umar" / "Turn right onto X".
    static func street(from instruction: String) -> String {
        let markers = ["на дорогу ", "на улицу ", "на шоссе ", "в направлении ", " onto ", " toward ", " towards ",
                       " on ", " ke arah ", " ke ", " на "]
        for marker in markers {
            if let range = instruction.range(of: marker, options: [.backwards, .caseInsensitive]) {
                let name = instruction[range.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                // "Jalan Setiabudi, направление: Sanur" -> "Jalan Setiabudi"
                let road = name.split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? name
                if !road.isEmpty { return road }
            }
        }
        return ""
    }

    // MARK: Route progress (pure, tested)

    struct Progress: Equatable {
        var target: Int          // step whose manoeuvre (at the end of its polyline) comes next
        var distance: Double?    // metres along the road to that manoeuvre
        var arrived: Bool
        var distanceFromRoute: Double
    }

    static func closest(_ here: Point, on points: [Point]) -> (index: Int, distance: Double) {
        guard points.count >= 2 else { return (0, points.first.map { distance(here, $0) } ?? .infinity) }
        var best = (index: 0, distance: Double.infinity)
        for i in 0..<(points.count - 1) {
            let d = distance(here, toSegment: points[i], points[i + 1])
            if d < best.distance { best = (i, d) }
        }
        return best
    }

    /// One GPS fix. `steps` are the step polylines; Apple puts step i's manoeuvre at its last point.
    static func progress(steps: [[Point]], target start: Int, here: Point, speed: Double) -> Progress {
        var target = start
        guard steps.indices.contains(target) else { return Progress(target: target, distance: nil, arrived: false, distanceFromRoute: .infinity) }
        let reach = max(20, min(40, speed * 2))
        while steps.indices.contains(target) {
            let end = steps[target].last ?? here
            let atPoint = distance(here, end) < reach
            let onNext = target + 1 < steps.count
                && closest(here, on: steps[target + 1]).distance < 15 && closest(here, on: steps[target]).distance > 30
            guard atPoint || onNext else { break }
            if target == steps.count - 1 { return Progress(target: target, distance: 0, arrived: true, distanceFromRoute: 0) }
            target += 1
        }
        let leg = steps[target]
        let best = closest(here, on: leg)
        var remaining: Double
        if leg.count >= 2 {
            remaining = distance(here, leg[best.index + 1])
            for i in (best.index + 1)..<(leg.count - 1) { remaining += distance(leg[i], leg[i + 1]) }
        } else {
            remaining = distance(here, leg.first ?? here)
        }
        // On route = near this step's road, the next one, or the one we just left (we switch ~20 m early).
        let nextBest = target + 1 < steps.count ? closest(here, on: steps[target + 1]).distance : .infinity
        let previousBest = target >= 1 ? closest(here, on: steps[target - 1]).distance : .infinity
        return Progress(target: target, distance: remaining, arrived: false, distanceFromRoute: min(best.distance, nextBest, previousBest))
    }
}
