import Foundation
import Security

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "PASS" : "FAIL", name); if !ok { failures += 1 } }

// CRC: CRC-16/ARC check value, and the first entries of RoadSync's table (Checksum.java).
check(SABCrypto.crc16(Array("123456789".utf8)) == 0xBB3D, "crc16 ARC check value 0xBB3D")
check(SABCrypto.crc16([1]) == 49345, "crc16 table[1] = 49345 like RoadSync")
check(SABCrypto.crc16LE([3]) == [UInt8(SABCrypto.crc16([3]) & 0xFF), UInt8(SABCrypto.crc16([3]) >> 8)], "crc LE order")

// RSA exchange round trip: simulate the scooter encrypting [pad|key|crc] to our modulus.
let priv = try SABCrypto.makeRSAKey()
let cmd = try SABCrypto.secureExchangeCommand(privateKey: priv)
check(cmd.count == 129 && cmd.first == 0x02, "exchange command = 0x02 + 128-byte modulus (\(cmd.count))")
let aesKey = (0..<16).map { _ in UInt8.random(in: 0...255) }
var block = [UInt8](repeating: 0, count: 110) + aesKey + SABCrypto.crc16LE(aesKey)
block[0] = 0; block[1] = 0x42
let cipher = SecKeyCreateEncryptedData(SecKeyCopyPublicKey(priv)!, .rsaEncryptionRaw, Data(block) as CFData, nil)! as Data
let recovered = try SABCrypto.aesKey(fromExchangeResponse: cipher, privateKey: priv)
check(recovered == Data(aesKey), "AES key recovered from RSA block")

// AES-ECB/PKCS7 against openssl, and a simulated validation answer.
let key = Data((0..<16).map { UInt8($0) })
let enc = try SABCrypto.aes(encrypt: true, key: key, data: Data([3, 1, 2]), padding: true)
print("AESHEX", enc.map { String(format: "%02x", $0) }.joined())
let vcmd = try SABCrypto.validationCommand(key: key)
check(vcmd.count == 18 && vcmd.prefix(2) == Data([1, 0]), "validation command = 01 00 + 16 bytes")
let answer = Data([0x01, 0x00]) + (try SABCrypto.aes(encrypt: true, key: key, data: Data([1, 0x2A, 0, 0, 0]), padding: true))
check(try SABCrypto.checkValidationResponse(answer, key: key) == 42, "validation answer parsed, increment 42")

// Assignments match AssignmentBuilder byte layout.
let a = Assignments.all(includeColors: true)
check(a.count == 27, "27 assignments (10 functions + 17 colours)")
check(a[0] == [1, 1, 0, 5, 1, 7, 0x80, 0], "volume-up assignment bytes")
check(a[2] == [1, 3, 0, 1, 2], "previous assignment bytes")
check(a[10] == [2, 11, 0, 2, 0xD6, 0x47, 0x47], "first colour (negative) bytes")
// Live screen layout (CommandBuilder.f): header + 4 fixed + left + right + content icon + lines.
let screen = LiveScreen(header: "14:32", line1: "47 km/h", line2: "Playing", leftAction: DashIcon.pause, rightAction: DashIcon.next, colors: .theme)
let enc2 = [UInt8](screen.encode(requestId: 7))
let expected: [UInt8] = [1, 7, 14, 5] + Array("14:32".utf8) + [0, 2, 14, 1, 1, 4, 0, 13, 2, 1, 5, 0, 13, 15, 0,
                          7] + Array("47 km/h".utf8) + [0, 7] + Array("Playing".utf8) + [0]
check(enc2 == expected, "live screen bytes")
let bare = [UInt8](LiveScreen(header: "Hi", line1: nil, line2: nil, leftAction: nil, rightAction: nil, colors: .theme).encode(requestId: 1))
check(bare == [1, 1, 14, 2, 72, 105, 0, 2, 14, 0, 0, 15, 0, 0, 0], "live screen without actions/lines")
check(LiveScreen.clean("Ελλάδα café 🚀 " + String(repeating: "x", count: 40)).count == 30, "text cleaned and capped at 30")
let themed = Assignments.all(includeColors: true, theme: Theme(red: 1, green: 0, blue: 0).palette)
check(themed.count == 27 && themed[22] == [2, 23, 0, 14, 255, 0, 0] && themed[21] == [2, 22, 0, 13, 255, 89, 89], "theme replaces orange slots")

// Content icon: icon + white tint, only when nonzero.
let navFrame = [UInt8](DashScreens.navigation(NavDisplay(icon: DashIcon.turnRight, distance: 312, street: "Jalan Raya Mawang")).encode(requestId: 3))
let navExpected: [UInt8] = [1, 3, 5, 15] + Array("Jl. Raya Mawang".utf8) + [0, 2, 5, 0, 0, 6, 44, 0, 5] + Array("300 m".utf8) + [0, 0]
check(navFrame == navExpected, "navigation frame: street in header, arrow 44 + white, distance line")
let vol = [UInt8](DashScreens.volume(percent: 60).encode(requestId: 9))
check(vol == [1, 9, 17, 6] + Array("Volume".utf8) + [0, 2, 17, 3, 1, 11, 0, 16, 4, 1, 10, 0, 16, 18, 121, 0, 3] + Array("60%".utf8) + [0, 0], "volume frame: up/down actions, level icon 121")
let idle = [UInt8](DashScreens.navigation(nil).encode(requestId: 1))
check(idle.contains(DashIcon.navigation) && idle.count > 10, "navigation standby frame")
check(DashScreens.weather(WeatherNow(temperature: 27.6, code: 61, isDay: true, place: "Ubud")).line1 == "28C Rain", "weather line is ASCII")
check(DashScreens.weather(WeatherNow(temperature: 27.6, code: 61, isDay: true, place: "Ubud")).contentIcon == DashIcon.rain, "weather rain icon")
check(LiveScreen.clean("Через 300 м").allSatisfy { $0 >= 0x20 && $0 < 0x7F } && !LiveScreen.clean("Убуд").isEmpty, "Cyrillic transliterated, not dropped")

// Distances on the dash.
check(DashText.distance(47) == "50 m" && DashText.distance(312) == "300 m" && DashText.distance(1240) == "1.2 km" && DashText.distance(12600) == "13 km", "distance text")

// Manoeuvres from Apple Maps sentences (Russian, as on this phone; Indonesia = left-hand traffic).
check(Maneuver.icon(instruction: "Поверните направо на дорогу Jalan Teuku Umar", angle: 85) == DashIcon.turnRight, "ru right")
check(Maneuver.icon(instruction: "Плавно поверните налево на дорогу Jalan Veteran", angle: -30) == DashIcon.slightLeft, "ru slight left")
check(Maneuver.icon(instruction: "Держитесь правее, чтобы выехать на дорогу Jalan Raya Mawang", angle: 10) == DashIcon.forkRight, "ru keep right")
check(Maneuver.icon(instruction: "Поверните направо", angle: 150) == DashIcon.sharpRight, "angle refines sharp")
check(Maneuver.icon(instruction: "", angle: -95) == DashIcon.turnLeft, "geometry only: left")
check(Maneuver.icon(instruction: "", angle: 5) == DashIcon.straight, "geometry only: straight")
check(Maneuver.icon(instruction: "На круговом перекрёстке выберите 2-й съезд", angle: nil) == 71, "roundabout exit 2, clockwise")
check(Maneuver.icon(instruction: "Take the third exit at the roundabout", angle: nil, leftHandTraffic: false) == 64, "roundabout third exit, counter-clockwise")
check(Maneuver.icon(instruction: "Развернитесь", angle: 175) == DashIcon.uTurnRight, "u-turn")
check(Maneuver.icon(instruction: "Turn left onto Main St", angle: nil) == DashIcon.turnLeft, "en left")
check(Maneuver.icon(instruction: "Belok kanan ke Jalan Sunset", angle: nil) == DashIcon.turnRight, "id right")
check(Maneuver.icon(instruction: "Пункт назначения справа", angle: nil, isLast: true) == DashIcon.arriveRight, "arrive right")
check(Maneuver.street(from: "Поверните направо на дорогу Jalan Teuku Umar") == "Jalan Teuku Umar", "street ru")
check(Maneuver.street(from: "Turn left onto Main St.") == "Main St", "street en")
check(Maneuver.street(from: "Поверните направо") == "", "no street")
let north = Maneuver.bearing(.init(lat: 0, lon: 0), .init(lat: 1, lon: 0)), east = Maneuver.bearing(.init(lat: 0, lon: 0), .init(lat: 0, lon: 1))
check(abs(north) < 0.01 && abs(east - 90) < 0.01 && Maneuver.turnAngle(from: 350, to: 80) == 90, "bearings and turn angle")
check(abs(Maneuver.distance(.init(lat: -8.67, lon: 115.21), .init(lat: -8.67, lon: 115.22)) - 1100) < 20, "distance ~1.1 km")
check(DashIcon.roundaboutExit(1, clockwise: false) == 62 && DashIcon.roundaboutExit(8, clockwise: true) == 77, "roundabout id ranges")

// Real Apple phrasing for roundabouts, and road names that contain side words.
check(Maneuver.icon(instruction: "Съезжайте с кольца по четвертому съезду, направление: Simpang Dewa Ruci", angle: nil) == 73, "real roundabout phrase: exit 4, clockwise")
check(Maneuver.icon(instruction: "Прибытие в пункт назначения", angle: nil) == DashIcon.arrive, "real arrival phrase")
check(Maneuver.icon(instruction: "Поверните налево на дорогу Jalan Kanan Raya", angle: nil) == DashIcon.turnLeft, "street name does not flip the side")

// Ride the recorded route every 5 m: the next manoeuvre must advance in order, the distance must
// shrink within each step, and arrival must fire at the end.
do {
    let steps = kutaRoute.map(\.1)
    var path: [Maneuver.Point] = []
    for step in steps { for p in step where path.last != p { path.append(p) } }
    var samples: [Maneuver.Point] = []
    for i in 0..<(path.count - 1) {
        let n = max(1, Int(Maneuver.distance(path[i], path[i + 1]) / 5))
        for k in 0..<n {
            let f = Double(k) / Double(n)
            samples.append(.init(lat: path[i].lat + (path[i + 1].lat - path[i].lat) * f, lon: path[i].lon + (path[i + 1].lon - path[i].lon) * f))
        }
    }
    samples.append(path.last!)
    var target = 1, seen: [Int] = [1], arrived = false, monotonic = true, lastDistance = Double.infinity, maxOff = 0.0
    for here in samples {
        let p = Maneuver.progress(steps: steps, target: target, here: here, speed: 8)
        if p.arrived { arrived = true; break }
        if p.target != target { target = p.target; seen.append(target); lastDistance = .infinity }
        if let d = p.distance { if d > lastDistance + 3 { monotonic = false }; lastDistance = d }
        maxOff = max(maxOff, p.distanceFromRoute)
    }
    check(seen == Array(1..<steps.count), "ride: every manoeuvre in order \(seen)")
    check(monotonic, "ride: distance to the manoeuvre only shrinks within a step")
    check(arrived, "ride: arrival at the end")
    check(maxOff < 5, "ride: on route the whole way (max \(Int(maxOff)) m off)")
    // 80 m beside the middle of the route counts as off route.
    let mid = samples[samples.count / 2]
    var midTarget = 1
    for here in samples.prefix(samples.count / 2) { midTarget = Maneuver.progress(steps: steps, target: midTarget, here: here, speed: 8).target }
    let onRoute = Maneuver.progress(steps: steps, target: midTarget, here: mid, speed: 8)
    let off = Maneuver.progress(steps: steps, target: midTarget, here: .init(lat: mid.lat, lon: mid.lon + 80 / 110_000), speed: 8)
    check(onRoute.distanceFromRoute < 5 && off.distanceFromRoute > 50 && off.distanceFromRoute < 120,
          "80 m beside the road is off route (\(Int(off.distanceFromRoute)) m), on the road is not")
}

// Log file: survives a new instance (relaunch), keeps the newest lines when trimmed.
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sl-log-test-\(UUID().uuidString).txt")
    let log = LogFile(url: url, maxBytes: 2_000, keepBytes: 1_000)
    log.append("first line")
    check(LogFile(url: url).contents().contains("first line"), "log file survives a relaunch")
    for i in 0..<200 { log.append("line \(i)") }
    let text = log.contents()
    check(text.utf8.count <= 2_100 && text.contains("line 199") && !text.contains("first line"), "log file trims to the newest lines")
    check(text.split(separator: "\n").allSatisfy { $0.hasPrefix("20") }, "trimmed log starts on a whole line")
    check(log.line("x", at: Date(timeIntervalSince1970: 0)).hasSuffix(".000 x\n"), "log lines carry milliseconds")
    log.clear()
    check(log.contents().isEmpty, "log file clears")
}

// MARK: Task 2: joystick, hold detection, RoadSync-style modes

do {
    let t0 = Date(timeIntervalSince1970: 1000)
    var tracker = HoldTracker()
    check(tracker.feed(0x02, at: t0) == .press, "hold: first byte is a press")
    check(tracker.feed(0x02, at: t0 + 0.3) == .repeated(held: false), "hold: same byte 0.3 s later is a repeat")
    check(tracker.feed(0x02, at: t0 + 0.6) == .repeated(held: false), "hold: still under 0.8 s")
    var quick = HoldTracker()
    _ = quick.feed(0x02, at: t0)
    check(quick.feed(0x02, at: t0 + 0.5) == .press, "hold: two taps 0.5 s apart are two presses")
    check(tracker.feed(0x02, at: t0 + 0.9) == .hold, "hold: reported once past 0.8 s")
    check(tracker.feed(0x02, at: t0 + 1.2) == .repeated(held: true), "hold: later repeats are marked held")
    check(tracker.feed(0x02, at: t0 + 2.5) == .press, "hold: a gap means a new press")
    check(tracker.feed(0x01, at: t0 + 2.6) == .press, "hold: another byte is a new press")
}

do {
    var c = RideControls()
    check(c.mode == .music, "controls start in music")
    check(c.handle(.up, .press) == [.previousTrack], "music: up = previous track")
    check(c.handle(.down, .press) == [.nextTrack], "music: down = next track")
    check(c.handle(.right, .press) == [.playPause], "music: right = play/pause")
    check(c.handle(.down, .repeated(held: false)).isEmpty, "music: held down skips only one track")
    check(c.handle(.left, .press) == [.entered(.menu)] && c.mode == .menu, "music: left = menu")
    check(c.highlighted == .music, "menu opens on the mode we came from")
    check(c.handle(.down, .press) == [.highlighted(.navigation)] && c.handle(.left, .press) == [.entered(.music)] && c.mode == .music,
          "menu: left goes back to where we were")
    _ = c.handle(.left, .press)
    check(c.handle(.down, .press) == [.highlighted(.navigation)], "menu: down moves to Navigation")
    check(c.handle(.up, .press) == [.highlighted(.music)], "menu: up moves back")
    check(c.handle(.up, .press).isEmpty && c.highlighted == .music, "menu: no wrap above the first item")
    _ = c.handle(.down, .press); _ = c.handle(.down, .press); _ = c.handle(.down, .press)
    check(c.highlighted == .volume && c.handle(.down, .press).isEmpty, "menu: no wrap below the last item (Volume)")
    check(c.handle(.right, .press) == [.entered(.volume)] && c.mode == .volume, "menu: right enters Volume")

    check(c.handle(.up, .press) == [.volumeUp], "volume: up = louder")
    check(c.handle(.up, .repeated(held: false)) == [.volumeUp], "volume: holding up keeps going")
    check(c.handle(.down, .press) == [.volumeDown], "volume: down = quieter")
    check(c.handle(.down, .repeated(held: false)).isEmpty, "volume: down repeats wait for the hold")
    check(c.handle(.down, .hold) == [.mute] && c.muted, "volume: long hold down = mute")
    check(c.handle(.down, .repeated(held: true)).isEmpty, "volume: still holding after mute does nothing")
    check(c.handle(.up, .press) == [.unmute] && !c.muted, "volume: after mute, short up brings sound back")
    _ = c.handle(.down, .press); _ = c.handle(.down, .hold)
    check(c.handle(.down, .press) == [.unmute] && !c.muted, "volume: after mute, short down brings sound back")
    check(c.handle(.left, .press) == [.entered(.menu)] && c.highlighted == .volume, "volume: left = menu on Volume")

    _ = c.handle(.up, .press); _ = c.handle(.up, .press)
    check(c.handle(.center, .press) == [.entered(.navigation)], "menu: centre enters too")
    check(c.handle(.right, .press) == [.repeatInstruction], "navigation: right repeats the prompt")
    check(c.handle(.up, .press).isEmpty, "navigation: up does nothing")
    c.show(.weather)
    check(c.mode == .weather && c.handle(.right, .press) == [.refreshWeather], "weather: right refreshes")
    check(c.handle(.left, .hold).isEmpty, "holds outside volume do nothing")
}

do {
    check(StickMap.guess.stick(for: 0x01) == .up && StickMap.guess.stick(for: 0x03) == .left, "guessed map: 01 up, 03 left")
    let map = StickMap.from(captured: [(.up, 0x05), (.down, 0x06), (.left, 0x01), (.right, 0x02), (.center, 0x02)])
    check(map.calibrated && map.stick(for: 0x05) == .up && map.stick(for: 0x01) == .left, "calibrated map from captured bytes")
    check(map.stick(for: 0x02) == .right, "a byte captured twice stays with the first direction")
    check(StickMap.from(captured: [(.up, 0x09)]).stick(for: 0x09) == nil, "screen keys are never directions")
    let defaults = UserDefaults(suiteName: "sl-test-\(UUID().uuidString)")!
    map.save(defaults)
    check(StickMap.load(defaults) == map, "stick map survives a relaunch")
}

do {
    let items: [DashPage] = [.music, .navigation, .weather, .volume]
    let last = DashScreens.menu(items: items, index: 3)
    check(last.header == "Volume" && last.contentIcon == DashIcon.volumeStatic && last.line1 == nil,
          "menu frame: category name + big icon, like the dash photo")
    check(last.menuArrows == MenuArrows(up: true, down: false, left: false, right: true), "last category: only ▲ and ▶")
    check(DashScreens.menu(items: items, index: 0).menuArrows == MenuArrows(up: false, down: true, left: false, right: true), "first category: ▼ and ▶")
    // 01 id hdrBg [len "Volume" white] 01 bodyBg | up(03 tint) | down 00 | left 00 | right(02 tint) | content(117 tint) | 00 00
    let menuBytes = [UInt8](last.encode(requestId: 7))
    let expected: [UInt8] = [0x01, 7, last.colors.dark, 6] + Array("Volume".utf8) + [DashColor.white, 0x01, last.colors.main,
                             DashIcon.arrowUp, DashColor.white, 0, 0, DashIcon.arrowRight, DashColor.white,
                             117, DashColor.white, 0, 0]
    check(menuBytes == expected, "MENU body bytes: \(Data(menuBytes).hex)")
    check(menuBytes.first == 0x01, "menu frame is a screen command (01), never 0B")
    check([last.colors.main, last.colors.dark, last.colors.light].allSatisfy { $0 <= 18 }, "menu frame: colour slots 0-18 only")
    let wav = ToneWAV.make([(1000, 0.01)])
    check(wav.prefix(4) == Data("RIFF".utf8) && wav.count == 44 + 441 * 2, "click tone is a valid 10 ms WAV")
    let muted = DashScreens.volume(percent: 50, muted: true)
    check(muted.line1 == "Muted" && muted.contentIcon == DashIcon.volumeLevel(0), "muted volume frame")
    for page in DashPage.allCases { check(DashPage(page.mode) == page, "page <-> mode round trip: \(page.title)") }
}
exit(failures == 0 ? 0 : 1)
