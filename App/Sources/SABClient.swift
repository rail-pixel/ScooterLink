import CoreBluetooth
import Foundation
import MapKit
import UIKit

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
    let isError: Bool
}

struct ScannedScooter: Identifiable {
    let peripheral: CBPeripheral
    var name: String
    var rssi: Int
    var isHonda: Bool
    var id: UUID { peripheral.identifier }
}

struct ButtonPress: Identifiable {
    let id = UUID()
    let time = Date()
    let raw: UInt8
    /// The whole notification, in case the ADV160 sends more than one byte.
    var bytes = Data()
    /// Milliseconds since the previous notification (nil for the first one).
    var sincePrevious: Int?
    var function: ButtonFunction? { ButtonFunction(rawValue: raw) }
}

/// Connects to the PCX dashboard, runs the RoadSync security handshake and button
/// assignments, then reports every handlebar press. Everything runs on the main queue.
final class SABClient: NSObject, ObservableObject {
    enum Phase: String {
        case idle = "Not connected"
        case scanning = "Scanning…"
        case connecting = "Connecting…"
        case securing = "Pairing (security)…"
        case assigning = "Setting up buttons…"
        case ready = "Ready: press handlebar buttons"
        case failed = "Stopped (see log)"
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var devices: [ScannedScooter] = []
    @Published private(set) var log: [LogLine] = []
    @Published private(set) var presses: [ButtonPress] = []
    @Published private(set) var connectedName: String?
    @Published var showAllDevices = false
    @Published var registerColors = true
    @Published private(set) var theme = Theme.load()
    let screenColors = ScreenColors.theme
    @Published private(set) var dashScreen: LiveScreen?
    enum DashMode: String { case unknown = "?", phone = "Phone screen", scooter = "Scooter screen" }
    @Published private(set) var dashMode: DashMode = .unknown
    private var phoneScreenAttempts = 0
    private var lastPhoneScreenRequest: Date?
    private var readyAt: Date?
    private var setupTask: UIBackgroundTaskIdentifier = .invalid
    let ride = RideState()
    let nav: Navigator = MainActor.assumeIsolated { Navigator() }
    let weather: WeatherService = MainActor.assumeIsolated { WeatherService() }
    /// The joystick state machine (menu / music / volume / navigation / weather), as in RoadSync.
    @Published private(set) var controls = RideControls()
    /// Which byte each joystick direction sends; learned by calibration.
    @Published private(set) var stickMap = StickMap.load()
    private var holdTracker = HoldTracker()
    /// Joystick calibration: the direction we are waiting for, and what was captured so far.
    @Published private(set) var calibrationStep: Stick?
    @Published private(set) var calibrationCaptured: [CapturedStick] = []
    @Published private(set) var isCalibrating = false
    struct CapturedStick: Identifiable, Equatable {
        let stick: Stick
        let raw: UInt8
        var id: String { stick.rawValue }
    }
    /// Speak the mode / menu item when the dash can't show it (drawing off).
    @Published var announceModes = UserDefaults.standard.object(forKey: "announceModes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(announceModes, forKey: "announceModes") }
    }

    /// Which page our dash screen shows: the current mode. Setting it switches the mode.
    var page: DashPage {
        get { DashPage(controls.mode) }
        set { controls.show(newValue.mode) }
    }
    /// Runtime switch for drawing on the dash (Features.drawOnDash), off by default.
    @Published var drawEnabled = Features.drawOnDash {
        didSet {
            UserDefaults.standard.set(drawEnabled, forKey: Features.drawOnDashKey)
            note(drawEnabled ? "Drawing on the dash: ON" : "Drawing on the dash: OFF")
            if drawEnabled { Task { @MainActor in self.pushScreen(force: true) } }
        }
    }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var pendingServices = 0

    // Continuations for the async GATT helpers; each slot holds one outstanding request.
    private var readWaiters: [CBUUID: CheckedContinuation<Data, Error>] = [:]
    private var writeWaiters: [CBUUID: CheckedContinuation<Void, Error>] = [:]
    private var notifyStateWaiters: [CBUUID: CheckedContinuation<Void, Error>] = [:]
    private var notificationWaiters: [CBUUID: CheckedContinuation<Data, Error>] = [:]
    private var notificationBuffer: [CBUUID: [Data]] = [:]
    private var discoveryWaiter: CheckedContinuation<Void, Error>?
    private var flow: Task<Void, Never>?
    private var requestId: UInt8 = 0
    private var lastSentScreen: LiveScreen?
    private var lastSentAt = Date.distantPast
    private var awaitingReceipt: (id: UInt8, since: Date)?
    private var receiptsLogged = 0
    private var autoPickFirstHonda = false
    private var userDisconnected = false
    /// Set while a handshake is running, so autoConnect doesn't start a second one.
    private var flowRunning = false
    /// Increases with every flow; only the newest may clear flowRunning or end the background time.
    private var flowGeneration = 0
    /// Set right before we drop the link ourselves, so didDisconnect knows it wasn't the ignition.
    private var restartingConnection = false
    /// Full reconnects after repeated setup failures; reset once setup succeeds.
    private var restarts = 0
    /// Shown on the home screen when the dash refused our key.
    @Published private(set) var keyProblem: String?
    let logFile = LogFile()

    private static let lastDeviceKey = "lastScooterIdentifier"

    struct GATTError: Error, CustomStringConvertible {
        let description: String
    }

    /// One refused validation; can be a dash that isn't ready yet, so it is retried once.
    struct ValidationRejected: Error, CustomStringConvertible {
        let detail: String
        var description: String { "validation rejected: \(detail)" }
    }

    /// The dash refused our key (or holds someone else's): retrying won't help, the rider must re-pair.
    struct KeyProblem: Error {
        let detail: String
        static let userMessage = "Ключ не принят. Удалите сопряжение на приборке и подключитесь заново. Проверьте, что приложение Honda RoadSync удалено."
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: true,
                                             CBCentralManagerOptionRestoreIdentifierKey: "scooterlink.central"])
        wireSources()
        MainActor.assumeIsolated { AudioFeedback.shared.log = { [weak self] in self?.note($0, error: true) } }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        note("=== ScooterLink \(version) started ===")
    }

    /// App lifecycle goes into the log too: after a ride it shows whether iOS kept us alive.
    func noteLifecycle(_ text: String) { note(text) }

    /// Starts the handshake on a connected peripheral, replacing any running one.
    @MainActor
    private func startFlow(_ p: CBPeripheral, why: String) {
        note(why)
        flow?.cancel()
        flow = Task { @MainActor in await self.runFlow(p) }
    }

    /// Navigation, weather and volume changes redraw the dash (from their own callbacks, because
    /// timers don't run while the phone is locked).
    private func wireSources() {
        MainActor.assumeIsolated { wireSourcesOnMain() }
    }

    @MainActor
    private func wireSourcesOnMain() {
        nav.onUpdate = { [weak self] in
            guard let self else { return }
            if self.nav.isNavigating, self.page != .navigation, self.lastNavStart != self.nav.route {
                self.lastNavStart = self.nav.route
                self.page = .navigation
            }
            if self.page == .navigation { self.pushScreen() }
        }
        nav.onLocation = { [weak self] location in self?.weather.refreshIfNeeded(at: location) }
        weather.onUpdate = { [weak self] in if self?.page == .weather { self?.pushScreen() } }
        VolumeControl.shared.onUpdate = { [weak self] in
            guard let self else { return }
            if self.controls.muted != VolumeControl.shared.muted { self.controls.muted = VolumeControl.shared.muted }
            if self.page == .volume { self.pushScreen() }
        }
    }

    private var lastNavStart: MKRoute?

    /// The dash screen for a page, from the current state.
    @MainActor
    func screen(for page: DashPage) -> LiveScreen {
        switch page {
        case .menu:
            return DashScreens.menu(items: RideControls.menuItems.map(DashPage.init), index: controls.menuIndex)
        case .music:
            ride.refresh()
            return DashScreens.music(playing: ride.isAudioPlaying)
        case .navigation: return DashScreens.navigation(nav.display)
        case .weather: return DashScreens.weather(weather.now)
        case .volume: return DashScreens.volume(percent: VolumeControl.shared.percent, muted: VolumeControl.shared.muted)
        }
    }

    /// Diagnostics: send one frame of a page once, to test it on the stopped bike.
    @MainActor
    func sendTestScreen(_ page: DashPage) {
        guard let c = characteristics[SAB.DataCommunication.controlPoint], phase == .ready else {
            note("Test screen: not connected", error: true); return
        }
        guard dashMode == .phone else { note("Test screen: dash is not on the phone screen", error: true); return }
        var screen = screen(for: page)
        if page == .navigation, nav.display == nil {
            screen = DashScreens.navigation(NavDisplay(icon: DashIcon.turnRight, distance: 300, street: "Jalan Test"))
        }
        requestId &+= 1
        let bytes = screen.encode(requestId: requestId)
        awaitingReceipt = (requestId, Date())
        receiptsLogged = 0
        note("⇢ Test \(page.title): \(bytes.hex)")
        Task { @MainActor in
            do { try await write(bytes, to: c) } catch { note("Test screen failed: \(error)", error: true) }
        }
    }

    /// A joystick direction goes through the RideControls state machine.
    @MainActor
    private func handleStick(_ stick: Stick, _ event: HoldTracker.Event) {
        let actions = controls.handle(stick, event)
        if event == .hold { note("   ↳ hold \(stick.rawValue)") }
        perform(actions)
    }

    /// Bytes that aren't joystick directions (dedicated keys, or before calibration).
    @MainActor
    private func handleOtherButton(_ function: ButtonFunction, _ event: HoldTracker.Event) {
        let log: (String) -> Void = { [weak self] in self?.note("   ↳ \($0)") }
        switch function {
        case .volumeUp, .volumeDown:
            if event != .hold { log(VolumeControl.shared.step(up: function == .volumeUp)) }
        case .menu:
            if event == .press { controls.show(.menu); perform([.entered(.menu)]) }
        case .volumeMute where dashMode == .phone && event == .press:
            // Several RoadSync dashes send Mute (07) themselves on a long press down.
            controls.muted = !VolumeControl.shared.muted
            perform([VolumeControl.shared.muted ? .unmute : .mute])
        case .modeSAB, .modeHU, .volumeMute:
            break   // screen switching is handled on arrival; Mute brings our screen back
        default:
            if event == .press { ButtonActions.handle(function, log: log) }
        }
    }

    @MainActor
    private func perform(_ actions: [RideControls.Action]) {
        let log: (String) -> Void = { [weak self] in self?.note("   ↳ \($0)") }
        let volume = VolumeControl.shared
        for action in actions {
            switch action {
            case .previousTrack: AudioFeedback.shared.click(.move); log(MediaControl.send(.previous))
            case .nextTrack: AudioFeedback.shared.click(.move); log(MediaControl.send(.next))
            case .playPause: AudioFeedback.shared.click(.confirm); log(MediaControl.send(.togglePlayPause))
            case .volumeUp: AudioFeedback.shared.click(.move); log(volume.step(up: true))
            case .volumeDown: AudioFeedback.shared.click(.move); log(volume.step(up: false))
            case .mute: log(volume.mute()); AudioFeedback.shared.click(.back)
            case .unmute: log(volume.unmute()); AudioFeedback.shared.click(.confirm)
            case .repeatInstruction: nav.repeatInstruction()
            case .refreshWeather:
                AudioFeedback.shared.click(.confirm)
                if let location = nav.location { weather.refreshIfNeeded(at: location, force: true) } else { nav.requestOneShotLocation() }
            case .entered(let mode):
                AudioFeedback.shared.click(mode == .menu ? .back : .confirm)
                log("mode → \(mode.title)")
                if mode == .weather {
                    if let location = nav.location { weather.refreshIfNeeded(at: location) } else { nav.requestOneShotLocation() }
                }
                speak(mode == .menu ? "Меню. \(controls.highlighted.title)" : mode.title)
            case .highlighted(let mode):
                AudioFeedback.shared.click(.move)
                log("menu: \(mode.title)")
                speak(mode.title)
            }
        }
    }

    /// Voice feedback for the menu, only when the dash isn't showing it.
    @MainActor
    private func speak(_ text: String) {
        guard announceModes, !(Features.drawOnDash && dashMode == .phone) else { return }
        nav.announce(text)
    }

    // MARK: Joystick calibration

    func startCalibration() {
        calibrationCaptured = []
        calibrationStep = Stick.allCases.first
        isCalibrating = true
        holdTracker = HoldTracker()
        note("Joystick calibration started")
        ensurePhoneScreen()   // outside the phone screen the dash only sends Mute and Mode
    }

    func skipCalibrationStep() {
        guard let step = calibrationStep else { return }
        note("Calibration: skipped \(step.rawValue)")
        advanceCalibration()
    }

    func cancelCalibration() {
        isCalibrating = false
        calibrationStep = nil
        calibrationCaptured = []
        note("Calibration cancelled")
    }

    func saveCalibration() {
        let map = StickMap.from(captured: calibrationCaptured.map { ($0.stick, $0.raw) })
        stickMap = map
        map.save()
        isCalibrating = false
        calibrationStep = nil
        note("Joystick map saved: " + Stick.allCases.map { "\($0.rawValue)=\(map.byte(for: $0).map { String(format: "%02X", $0) } ?? "-")" }.joined(separator: " "))
    }

    func resetStickMap() {
        stickMap = .guess
        UserDefaults.standard.removeObject(forKey: "stickMap")
        note("Joystick map reset to the guess")
    }

    private func captureCalibration(_ raw: UInt8, _ event: HoldTracker.Event) {
        guard event == .press, let step = calibrationStep else { return }
        guard !StickMap.reserved.contains(raw) else { note("Calibration: \(String(format: "%02X", raw)) is a screen key, ignored"); return }
        calibrationCaptured.append(CapturedStick(stick: step, raw: raw))
        note("Calibration: \(step.rawValue) = \(String(format: "%02X", raw))")
        advanceCalibration()
    }

    private func advanceCalibration() {
        guard let step = calibrationStep, let i = Stick.allCases.firstIndex(of: step) else { return }
        let next = Stick.allCases.index(after: i)
        calibrationStep = next < Stick.allCases.endIndex ? Stick.allCases[next] : nil
    }

    // MARK: Public actions

    func startScan() {
        guard central.state == .poweredOn else { note("Bluetooth is not on yet (\(central.state.rawValue))", error: true); return }
        devices = []
        phase = .scanning
        // A scooter already linked at the OS level doesn't advertise; list it too.
        for p in central.retrieveConnectedPeripherals(withServices: SAB.customServices) {
            devices.append(ScannedScooter(peripheral: p, name: p.name ?? "Connected device", rssi: 0, isHonda: true))
            note("Already connected at system level: \(p.name ?? p.identifier.uuidString)")
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        note("Scanning. Turn the scooter on (ignition) and keep the phone close.")
    }

    func stopScan() {
        central.stopScan()
        if phase == .scanning { phase = .idle }
    }

    func connect(_ device: ScannedScooter) {
        central.stopScan()
        userDisconnected = false
        autoPickFirstHonda = false
        peripheral = device.peripheral
        device.peripheral.delegate = self
        UserDefaults.standard.set(device.id.uuidString, forKey: Self.lastDeviceKey)
        connectedName = device.name
        phase = .connecting
        note("Connecting to \(device.name)…")
        central.connect(device.peripheral)
    }

    /// Connects to the scooter as soon as it's around: picks up an iOS-level connection,
    /// otherwise leaves a pending connect (iOS completes it when the ignition comes on,
    /// even with the app in the background). Without a remembered scooter, scans for one.
    func autoConnect() {
        guard central.state == .poweredOn else { return }
        // Linked but the handshake never finished (dash not ready at ignition, timeout…): run it again.
        if let p = peripheral, p.state == .connected {
            if phase != .ready, !flowRunning, !userDisconnected {
                MainActor.assumeIsolated { startFlow(p, why: "Connected but not set up: running setup again") }
            }
            return
        }
        guard peripheral?.state != .connecting else { return }
        if let p = central.retrieveConnectedPeripherals(withServices: SAB.customServices).first {
            note("Scooter already linked by iOS, attaching")
            connect(ScannedScooter(peripheral: p, name: p.name ?? "Scooter", rssi: 0, isHonda: true))
        } else if let string = UserDefaults.standard.string(forKey: Self.lastDeviceKey),
                  let uuid = UUID(uuidString: string),
                  let p = central.retrievePeripherals(withIdentifiers: [uuid]).first {
            note("Waiting for the scooter (turn the ignition on)")
            connect(ScannedScooter(peripheral: p, name: p.name ?? "Scooter", rssi: 0, isHonda: true))
        } else {
            autoPickFirstHonda = true
            startScan()
        }
    }

    func reconnectLast() {
        if let p = peripheral, p.state == .connected {
            userDisconnected = false
            restarts = 0
            MainActor.assumeIsolated { startFlow(p, why: "Running setup again (asked from the menu)") }
            return
        }
        guard let string = UserDefaults.standard.string(forKey: Self.lastDeviceKey),
              let uuid = UUID(uuidString: string),
              let p = central.retrievePeripherals(withIdentifiers: [uuid]).first
        else { note("No remembered scooter yet. Scan first.", error: true); return }
        connect(ScannedScooter(peripheral: p, name: p.name ?? "Scooter", rssi: 0, isHonda: true))
    }

    func disconnect() {
        userDisconnected = true
        flow?.cancel()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }

    func forgetKey() {
        guard let peripheral else { note("Connect once first so the app knows which scooter.", error: true); return }
        KeyStore.delete(for: peripheral.identifier)
        note("Forgot the saved key for this scooter.")
    }

    func requestPhoneScreen() {
        guard let c = characteristics[SAB.DataCommunication.controlPoint] else { note("Not connected", error: true); return }
        requestId &+= 1
        let command = Data([SAB.DataCommunication.requestSABMode, requestId])
        Task { @MainActor in
            do {
                try await write(command, to: c)
                note("Sent REQUEST_SAB_MODE \(command.hex)")
            } catch { note("REQUEST_SAB_MODE failed: \(error)", error: true) }
        }
    }

    /// Asks the dash for the phone screen and retries until it reports the switch.
    /// Asks the dash for the phone screen. Retries are driven by Bluetooth events (the dash
    /// pings every 10 s), because timers don't run while the phone is locked.
    func ensurePhoneScreen() {
        guard phase == .ready, dashMode != .phone else { return }
        // Don't stack requests: at most one every 4 s.
        if let last = lastPhoneScreenRequest, Date().timeIntervalSince(last) < 4 { return }
        lastPhoneScreenRequest = Date()
        phoneScreenAttempts += 1
        requestPhoneScreen()
    }

    /// Called on every dash ping: keep asking during the first minute after connecting,
    /// then leave the screen to the rider (they may have switched to the scooter screen on purpose).
    private func retryPhoneScreenIfNeeded() {
        guard phase == .ready, dashMode != .phone, let readyAt, Date().timeIntervalSince(readyAt) < 60,
              phoneScreenAttempts < 6 else { return }
        note("Dash still on its own screen, asking again")
        ensurePhoneScreen()
    }

    func clearLog() {
        log = []
        presses = []
        logFile.clear()
        note("Log cleared")
    }

    var logText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return log.map { "\(formatter.string(from: $0.time)) \($0.isError ? "!! " : "")\($0.text)" }.joined(separator: "\n")
    }

    // MARK: Connection flow

    /// Seconds to let the dash finish booting before the handshake (it may not answer right
    /// after the ignition comes on), and between retries.
    static let settleDelay: UInt64 = 1_000_000_000
    static let retryDelay: UInt64 = 2_000_000_000
    static let attemptsPerConnection = 3
    static let maxRestarts = 2

    @MainActor
    private func runFlow(_ p: CBPeripheral) async {
        flowGeneration += 1
        let generation = flowGeneration
        flowRunning = true
        beginSetupTime()
        defer {
            // A replaced flow finishes after its successor started: leave the successor's state alone.
            if generation == flowGeneration { flowRunning = false; endSetupTime() }
        }
        keyProblem = nil
        var rejections = 0
        for attempt in 1...Self.attemptsPerConnection {
            do {
                phase = .connecting
                try await Task.sleep(nanoseconds: attempt == 1 ? Self.settleDelay : Self.retryDelay)
                if attempt > 1 { note("Setup attempt \(attempt) of \(Self.attemptsPerConnection)") }
                notificationBuffer = [:]
                try await discoverEverything(p)
                await readVehicleInfo(p)
                phase = .securing
                try await secure(p)
                phase = .assigning
                try await assignButtons(p)
                try await subscribeData(p)
                phase = .ready
                readyAt = Date()
                restarts = 0
                phoneScreenAttempts = 0
                lastPhoneScreenRequest = nil
                note("✅ Ready. Press every handlebar button once and watch the list.")
                ensurePhoneScreen()
                return
            } catch is CancellationError {
                note("Flow cancelled")
                return
            } catch let problem as KeyProblem {
                // Retrying can't help: the dash holds another key.
                phase = .failed
                keyProblem = KeyProblem.userMessage
                note("Stopped: \(problem.detail)", error: true)
                note(KeyProblem.userMessage, error: true)
                return
            } catch let rejected as ValidationRejected where rejections >= 1 {
                phase = .failed
                keyProblem = KeyProblem.userMessage
                note("Stopped: the dash refused the saved key twice (\(rejected.detail))", error: true)
                note(KeyProblem.userMessage, error: true)
                return
            } catch {
                if Task.isCancelled { note("Flow cancelled"); return }   // disconnected or replaced
                if error is ValidationRejected { rejections += 1 }
                note("Setup attempt \(attempt) failed: \(error)", error: true)
                failAllWaiters(GATTError(description: "setup restarted"))
                guard p.state == .connected else {
                    // didDisconnect leaves a pending connect; setup runs again on didConnect.
                    phase = .failed
                    return
                }
            }
        }
        // Still linked but setup keeps failing: drop the link and start from scratch.
        if restarts < Self.maxRestarts, !userDisconnected {
            restarts += 1
            note("Setup failed \(Self.attemptsPerConnection) times: reconnecting from scratch (\(restarts)/\(Self.maxRestarts))", error: true)
            phase = .connecting
            restartingConnection = true
            central.cancelPeripheralConnection(p)   // didDisconnect puts back a pending connect
        } else {
            phase = .failed
            note("Giving up for now. Menu → «Переподключить», or turn the ignition off and on.", error: true)
        }
    }

    /// Extra background time so the ~10 s setup finishes with the phone locked.
    private func beginSetupTime() {
        endSetupTime()
        setupTask = UIApplication.shared.beginBackgroundTask(withName: "ScooterLink setup") { [weak self] in
            self?.endSetupTime()
        }
    }

    private func endSetupTime() {
        guard setupTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(setupTask)
        setupTask = .invalid
    }

    @MainActor
    private func discoverEverything(_ p: CBPeripheral) async throws {
        characteristics = [:]
        try await withTimeout(15, "service discovery") {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                self.discoveryWaiter = c
                p.discoverServices(nil)
            }
        }
        for service in p.services ?? [] {
            note("Service \(SAB.name(of: service.uuid))")
            for ch in service.characteristics ?? [] {
                characteristics[ch.uuid] = ch
                note("   • \(SAB.name(of: ch.uuid)) [\(ch.properties.short)]")
            }
        }
        let missing = [SAB.Security.controlPoint, SAB.Assignment.control, SAB.DataCommunication.functionSource]
            .filter { characteristics[$0] == nil }
        if !missing.isEmpty {
            throw GATTError(description: "this device is missing RoadSync characteristics: \(missing.map(SAB.name(of:)).joined(separator: ", "))")
        }
    }

    @MainActor
    private func readVehicleInfo(_ p: CBPeripheral) async {
        for (uuid, name) in SAB.VehicleInformation.characteristics {
            guard let c = characteristics[uuid], c.properties.contains(.read) else { continue }
            if let value = try? await read(c) {
                let text = String(data: value, encoding: .utf8).map { " \"\($0)\"" } ?? ""
                note("Vehicle \(name): \(value.hex)\(text)")
            }
        }
    }

    @MainActor
    private func secure(_ p: CBPeripheral) async throws {
        guard let status = characteristics[SAB.Security.status],
              let control = characteristics[SAB.Security.controlPoint],
              let source = characteristics[SAB.Security.dataSource]
        else { throw GATTError(description: "security service incomplete") }

        let statusValue = try await read(status)
        let alreadyKeyed = statusValue == Data([1])
        note("Security status: \(statusValue.hex)\(alreadyKeyed ? " (scooter already holds a key)" : " (no key yet)")")

        let stored = KeyStore.lookup(for: p.identifier)
        var key = stored.key
        if key == nil && stored.status != errSecItemNotFound {
            // e.g. -25308: phone locked before its first unlock. Not a pairing problem: retry later.
            throw GATTError(description: "saved key unavailable (Keychain status \(stored.status)\(stored.status == errSecInteractionNotAllowed ? ", phone locked" : ""))")
        }
        if alreadyKeyed && key == nil {
            throw KeyProblem(detail: "the scooter already holds a key from another phone/app (RoadSync), and this app has none")
        }
        if !alreadyKeyed {
            note("Key exchange: generating RSA-1024 key…")
            let rsa = try SABCrypto.makeRSAKey()
            let command = try SABCrypto.secureExchangeCommand(privateKey: rsa)
            try await write(command, to: control)
            let response = try await read(source)
            note("Exchange answer: \(response.count) bytes")
            let newKey = try SABCrypto.aesKey(fromExchangeResponse: response, privateKey: rsa)
            KeyStore.save(newKey, for: p.identifier)
            key = newKey
            note("🔑 Got and saved the scooter key")
        }
        guard let key else { throw GATTError(description: "no key") }

        try await write(try SABCrypto.validationCommand(key: key), to: control)
        let answer = try await read(source)
        do {
            let increment = try SABCrypto.checkValidationResponse(answer, key: key)
            note("🔓 Key validated (increment \(increment))")
        } catch {
            note("Validation answer: \(answer.hex)", error: true)
            throw ValidationRejected(detail: "\(error)")
        }
    }

    @MainActor
    private func assignButtons(_ p: CBPeripheral) async throws {
        guard let control = characteristics[SAB.Assignment.control] else { return }
        try await setNotify(control)
        let assignments = Assignments.all(includeColors: registerColors,
                                          theme: Features.customColours ? theme.palette : nil)
        var failures = 0
        for bytes in assignments {
            notificationBuffer[control.uuid] = []
            try await write(Data(bytes), to: control)
            let result = try await nextNotification(on: control, timeout: 3)
            if Assignments.isFailure(result) { failures += 1 }
            note("Assign \(Data(bytes).hex) → \(Assignments.describeResult(result))", error: Assignments.isFailure(result))
        }
        notificationBuffer[control.uuid] = []
        try await write(Data(SAB.Assignment.end), to: control)
        if let end = try? await nextNotification(on: control, timeout: 3) {
            note("Assignments end: \(end.hex)")
        } else {
            note("No end notification (continuing)")
        }
        if failures > 0 { note("\(failures) assignment(s) failed; buttons may still work", error: true) }
    }

    func applyTheme(_ newTheme: Theme) {
        theme = newTheme
        newTheme.save()
        note("🎨 Colour saved. The dash picks it up next time the ignition is turned on.")
    }

    // MARK: Dash screen

    @MainActor
    private func startScreenLoop() {
        pushScreen(force: true)
    }

    private func stopScreenLoop() {
        awaitingReceipt = nil
        lastSentScreen = nil
    }

    /// Sends the Ride screen when it changed (or every 10 s), one command in flight at a time.
    @MainActor
    func pushScreen(force: Bool = false) {
        guard let c = characteristics[SAB.DataCommunication.controlPoint], phase == .ready else { return }
        let screen = screen(for: page)
        dashScreen = screen
        guard dashMode == .phone, Features.drawOnDash else { return }
        if let waiting = awaitingReceipt, Date().timeIntervalSince(waiting.since) < 2 { return }
        if !force, Date().timeIntervalSince(lastSentAt) < 1 { return }      // at most ~1 frame/s
        guard force || screen != lastSentScreen || Date().timeIntervalSince(lastSentAt) > 10 else { return }
        requestId &+= 1
        let id = requestId
        let bytes = screen.encode(requestId: id)
        awaitingReceipt = (id, Date())
        lastSentScreen = screen
        lastSentAt = Date()
        if receiptsLogged < 3 { note("⇢ Screen \(bytes.hex)") }
        Task { @MainActor in
            do { try await write(bytes, to: c) } catch { note("Screen send failed: \(error)", error: true) }
        }
    }

    private func handleReceipt(_ value: Data) {
        guard let receipt = Receipt(value) else { note("⇠ Data.ControlPoint: \(value.hex)"); return }
        if awaitingReceipt?.id == receipt.requestId { awaitingReceipt = nil }
        if !receipt.isOK {
            note("Dash refused command \(receipt.command) (status \(receipt.status), error at byte \(receipt.errorPosition.map(String.init) ?? "?"))", error: true)
            if receipt.command == 0x01, Features.drawOnDash {
                // Don't keep sending a frame the dash rejects.
                drawEnabled = false
                note("Drawing switched off after a refused screen. Check the log before turning it on again.", error: true)
            }
        } else if receiptsLogged < 3 {
            receiptsLogged += 1
            note("Dash accepted command \(receipt.command) ✓")
        }
    }

    @MainActor
    private func subscribeData(_ p: CBPeripheral) async throws {
        // Buttons, receipts and anything else that notifies, except firmware update.
        for (uuid, c) in characteristics where c.service?.uuid != SAB.dfuService && c.service?.uuid != SAB.Security.service {
            guard uuid != SAB.Assignment.control,
                  c.properties.contains(.notify) || c.properties.contains(.indicate) else { continue }
            do {
                try await setNotify(c)
                note("Listening to \(SAB.name(of: uuid))")
            } catch {
                note("Could not listen to \(SAB.name(of: uuid)): \(error)", error: true)
            }
        }
    }

    // MARK: Async GATT helpers

    @MainActor
    private func read(_ c: CBCharacteristic) async throws -> Data {
        try await withTimeout(20, "read \(SAB.name(of: c.uuid))") {
            try await withCheckedThrowingContinuation { cont in
                self.readWaiters[c.uuid] = cont
                c.service?.peripheral?.readValue(for: c)
            }
        }
    }

    @MainActor
    private func write(_ data: Data, to c: CBCharacteristic) async throws {
        guard let p = c.service?.peripheral else { throw GATTError(description: "no peripheral") }
        if c.properties.contains(.write) {
            try await withTimeout(20, "write \(SAB.name(of: c.uuid))") {
                try await withCheckedThrowingContinuation { cont in
                    self.writeWaiters[c.uuid] = cont
                    p.writeValue(data, for: c, type: .withResponse)
                }
            }
        } else {
            p.writeValue(data, for: c, type: .withoutResponse)
        }
    }

    @MainActor
    private func setNotify(_ c: CBCharacteristic) async throws {
        try await withTimeout(20, "subscribe \(SAB.name(of: c.uuid))") {
            try await withCheckedThrowingContinuation { cont in
                self.notifyStateWaiters[c.uuid] = cont
                c.service?.peripheral?.setNotifyValue(true, for: c)
            }
        }
    }

    @MainActor
    private func nextNotification(on c: CBCharacteristic, timeout: Double) async throws -> Data {
        if var buffered = notificationBuffer[c.uuid], !buffered.isEmpty {
            let first = buffered.removeFirst()
            notificationBuffer[c.uuid] = buffered
            return first
        }
        return try await withTimeout(timeout, "notification on \(SAB.name(of: c.uuid))") {
            try await withCheckedThrowingContinuation { cont in
                self.notificationWaiters[c.uuid] = cont
            }
        }
    }

    /// Races `operation` against a timer; on timeout, fails every waiter so nothing leaks.
    @MainActor
    private func withTimeout<T>(_ seconds: Double, _ what: String, _ operation: @escaping () async throws -> T) async throws -> T {
        let timer = Task { @MainActor in
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            self.failAllWaiters(GATTError(description: "timed out: \(what)"))
        }
        defer { timer.cancel() }
        return try await operation()
    }

    private func failAllWaiters(_ error: Error) {
        readWaiters.values.forEach { $0.resume(throwing: error) }
        writeWaiters.values.forEach { $0.resume(throwing: error) }
        notifyStateWaiters.values.forEach { $0.resume(throwing: error) }
        notificationWaiters.values.forEach { $0.resume(throwing: error) }
        discoveryWaiter?.resume(throwing: error)
        readWaiters = [:]; writeWaiters = [:]; notifyStateWaiters = [:]; notificationWaiters = [:]; discoveryWaiter = nil
    }

    private func note(_ text: String, error: Bool = false) {
        let line = LogLine(text: text, isError: error)
        logFile.append(text, at: line.time, isError: error)
        log.append(line)
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }
}

// MARK: - CBCentralManagerDelegate

extension SABClient: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            note("Bluetooth on")
            autoConnect()
        case .unauthorized: note("Bluetooth permission denied. Allow it in Settings → ScooterLink.", error: true)
        case .poweredOff: note("Bluetooth is off", error: true)
        default: note("Bluetooth state \(central.state.rawValue)")
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
        peripheral = restored
        restored.delegate = self
        connectedName = restored.name
        let states = ["disconnected", "connecting", "connected", "disconnecting"]
        note("Relaunched by iOS for the scooter (state: \(states.indices.contains(restored.state.rawValue) ? states[restored.state.rawValue] : "?"))")
        switch restored.state {
        case .connected:
            MainActor.assumeIsolated { startFlow(restored, why: "Restored a live link: running setup") }
        case .disconnected, .disconnecting:
            // No pending connect survived: put one back (now if Bluetooth is up, else when it comes up).
            if central.state == .poweredOn {
                central.connect(restored)
                note("Pending connect restored")
            } else {
                note("Will connect once Bluetooth is on")   // centralManagerDidUpdateState → autoConnect
            }
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            + (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? [])
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let isHonda = services.contains { SAB.customServices.contains($0) || $0 == SAB.dfuService }
            || (name ?? "").localizedCaseInsensitiveContains("honda")
        guard isHonda || name != nil else { return }
        if let i = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            devices[i].rssi = RSSI.intValue
            devices[i].isHonda = devices[i].isHonda || isHonda
        } else {
            devices.append(ScannedScooter(peripheral: peripheral, name: name ?? "Unnamed", rssi: RSSI.intValue, isHonda: isHonda))
            if isHonda {
                note("Found \(name ?? "device") advertising \(services.map(SAB.name(of:)).joined(separator: ", "))")
                if autoPickFirstHonda, let found = devices.last { connect(found) }
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            startFlow(peripheral, why: "Connected (MTU for writes: \(peripheral.maximumWriteValueLength(for: .withResponse)) bytes)")
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        phase = .failed
        note("Connection failed: \(error?.localizedDescription ?? "unknown")", error: true)
        if !userDisconnected {
            central.connect(peripheral)
            note("Will try again when the scooter is around")
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        flow?.cancel()
        stopScreenLoop()
        failAllWaiters(GATTError(description: "disconnected"))
        if phase != .failed { phase = .idle }
        dashMode = .unknown
        readyAt = nil
        note("Disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")", error: error != nil)
        // Ignition off (not our own restart): the next ride gets a fresh set of restarts.
        if !restartingConnection { restarts = 0 }
        restartingConnection = false
        // Ignition off: keep a pending connect so we come back on our own next ride.
        if !userDisconnected {
            central.connect(peripheral)
            note("Will reconnect when the scooter is back")
        }
    }
}

// MARK: - CBPeripheralDelegate

extension SABClient: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { discoveryWaiter?.resume(throwing: error); discoveryWaiter = nil; return }
        let services = peripheral.services ?? []
        pendingServices = services.count
        if services.isEmpty { discoveryWaiter?.resume(); discoveryWaiter = nil }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { note("Characteristics of \(SAB.name(of: service.uuid)) failed: \(error.localizedDescription)", error: true) }
        pendingServices -= 1
        if pendingServices == 0 { discoveryWaiter?.resume(); discoveryWaiter = nil }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let waiter = readWaiters.removeValue(forKey: c.uuid) {
            if let error { waiter.resume(throwing: error) } else { waiter.resume(returning: c.value ?? Data()) }
            return
        }
        guard error == nil, let value = c.value else { return }
        if c.uuid == SAB.DataCommunication.functionSource, let byte = value.first {
            var press = ButtonPress(raw: byte, bytes: value)
            if let previous = presses.first { press.sincePrevious = Int(press.time.timeIntervalSince(previous.time) * 1000) }
            presses.insert(press, at: 0)
            if presses.count > 500 { presses.removeLast(presses.count - 500) }
            // Raw first, before any de-duplication, so held buttons show every repeat.
            note("🔘 RAW \(value.hex) +\(press.sincePrevious.map { "\($0) ms" } ?? "first") \(press.function?.label ?? "unknown")")
            switch press.function {
            case .modeSAB:
                dashMode = .phone
                Task { @MainActor in self.startScreenLoop() }
            case .modeHU:
                dashMode = .scooter
            case .volumeMute where dashMode != .phone:
                // The dash still sends Mute on its own screen: use it to bring ours back.
                ensurePhoneScreen()
            default:
                break
            }
            // Holding a button repeats its byte every ~0.2-0.4 s: the tracker turns that into press / repeat / hold.
            let event = holdTracker.feed(byte, at: press.time)
            if isCalibrating {
                captureCalibration(byte, event)
                return
            }
            let handled: Bool = MainActor.assumeIsolated {
                if let stick = stickMap.stick(for: byte) {
                    handleStick(stick, event)
                    return true
                } else if let function = press.function {
                    handleOtherButton(function, event)
                    return true
                }
                return false
            }
            if handled {
                if Features.drawOnDash {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        self?.pushScreen()
                    }
                }
            }
            return
        }
        if c.uuid == SAB.DataCommunication.controlPoint {
            handleReceipt(value)
            return
        }
        if c.uuid == CBUUID(string: "2A19") {
            // The dash pings every 10 s: a free moment to catch play-state changes.
            retryPhoneScreenIfNeeded()
            if Features.drawOnDash { Task { @MainActor in self.pushScreen() } }
            return
        }
        if let waiter = notificationWaiters.removeValue(forKey: c.uuid) {
            waiter.resume(returning: value)
        } else if c.uuid == SAB.Assignment.control {
            notificationBuffer[c.uuid, default: []].append(value)
        } else {
            note("⇠ \(SAB.name(of: c.uuid)): \(value.hex)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard let waiter = writeWaiters.removeValue(forKey: c.uuid) else { return }
        if let error { waiter.resume(throwing: error) } else { waiter.resume() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard let waiter = notifyStateWaiters.removeValue(forKey: c.uuid) else { return }
        if let error { waiter.resume(throwing: error) } else { waiter.resume() }
    }
}

extension CBCharacteristicProperties {
    var short: String {
        var parts: [String] = []
        if contains(.read) { parts.append("read") }
        if contains(.write) { parts.append("write") }
        if contains(.writeWithoutResponse) { parts.append("write-nr") }
        if contains(.notify) { parts.append("notify") }
        if contains(.indicate) { parts.append("indicate") }
        return parts.joined(separator: ",")
    }
}

/// The scooter's AES key, kept in the Keychain per scooter.
enum KeyStore {
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "scooterlink") + ".key",
         kSecAttrAccount as String: id.uuidString]
    }

    static func load(for id: UUID) -> Data? { lookup(for: id).key }

    /// The key plus the Keychain status, so "no key" and "Keychain unavailable" can be told apart.
    static func lookup(for id: UUID) -> (key: Data?, status: OSStatus) {
        var q = query(id)
        q[kSecReturnData as String] = true
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        return (status == errSecSuccess ? result as? Data : nil, status)
    }

    static func save(_ key: Data, for id: UUID) {
        delete(for: id)
        var q = query(id)
        q[kSecValueData as String] = key
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(for id: UUID) {
        SecItemDelete(query(id) as CFDictionary)
    }
}
