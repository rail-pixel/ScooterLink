import SwiftUI

@main
struct ScooterLinkApp: App {
    @StateObject private var client = SABClient()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        client.noteLifecycle("App opened")
                        client.autoConnect()   // finishes a setup that got stuck while we were away
                    case .background: client.noteLifecycle("App in background")
                    default: break
                    }
                }
                .preferredColorScheme(.dark)
                .tint(.orange)
                .environment(\.locale, Locale(identifier: "ru_RU"))
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        NavigationStack {
            HomeView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            DiagnosticsView()
                        } label: {
                            Image(systemName: "wrench.and.screwdriver")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Переподключить", systemImage: "arrow.clockwise") { client.reconnectLast() }
                            Button("Экран телефона на приборке", systemImage: "iphone.gen3") { client.ensurePhoneScreen() }
                            Divider()
                            Button("Отключить", systemImage: "xmark.circle") { client.disconnect() }
                            Button("Забыть ключ скутера", systemImage: "key.slash", role: .destructive) { client.forgetKey() }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .background(HiddenVolumeView().frame(width: 1, height: 1))
    }
}

/// Scanning, raw button events and the protocol log, for when something needs looking into.
struct DiagnosticsView: View {
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Устройства").tag(0)
                Text("Кнопки").tag(1)
                Text("Журнал").tag(2)
                Text("Экран").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            switch tab {
            case 0: DevicesView(onConnect: { tab = 1 })
            case 1: ButtonsView()
            case 2: LogView()
            default: TestScreenView()
            }
        }
        .navigationTitle("Диагностика")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ButtonsView: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        VStack(spacing: 16) {
            if let last = client.presses.first {
                VStack(spacing: 8) {
                    Image(systemName: last.function?.symbol ?? "questionmark")
                        .font(.system(size: 64, weight: .semibold))
                    Text(last.function?.label ?? "Неизвестная 0x\(String(format: "%02X", last.raw))")
                        .font(.title.bold())
                    Text(last.time, style: .time).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal)
                .id(last.id)
                .transition(.scale.combined(with: .opacity))
            } else {
                ContentUnavailableView("Нажатий пока нет",
                                       systemImage: "hand.tap",
                                       description: Text("Подключитесь во вкладке «Устройства» и нажмите каждую кнопку на руле."))
            }

            List {
                Section {
                    ForEach(client.presses.prefix(60)) { press in
                        HStack {
                            Text(press.time, format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                            Text(press.bytes.isEmpty ? String(format: "%02X", press.raw) : press.bytes.hex).bold()
                            Spacer()
                            Text(press.sincePrevious.map { "+\($0) мс" } ?? "")
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(.footnote, design: .monospaced))
                    }
                } header: {
                    Text("Сырые байты")
                } footer: {
                    Text("Нажмите по очереди вверх, вниз, влево, вправо, центр, потом подержите каждое по 2 секунды. Всё пишется в журнал, отправьте его кнопкой «Поделиться журналом».")
                }
                Section("Уже нажимали") {
                    ForEach(ButtonFunction.allCases, id: \.rawValue) { function in
                        let count = client.presses.filter { $0.raw == function.rawValue }.count
                        HStack {
                            Image(systemName: function.symbol).frame(width: 28)
                            Text(function.label)
                            Spacer()
                            Text(count == 0 ? "—" : "×\(count)")
                                .foregroundStyle(count == 0 ? .secondary : .primary)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .animation(.spring(duration: 0.25), value: client.presses.first?.id)
    }
}

struct DevicesView: View {
    @EnvironmentObject private var client: SABClient
    let onConnect: () -> Void

    var body: some View {
        List {
            Section {
                if client.phase == .scanning {
                    Button("Остановить поиск", systemImage: "stop.circle") { client.stopScan() }
                } else {
                    Button("Искать скутер", systemImage: "dot.radiowaves.left.and.right") { client.startScan() }
                }
                Toggle("Показывать все Bluetooth-устройства", isOn: $client.showAllDevices)
            } footer: {
                Text("Перед первым подключением удалите сопряжение RoadSync с телефоном в меню приборки ADV160, иначе скутер не примет ключ этого приложения.")
            }
            Section("Найдено") {
                ForEach(client.devices.filter { client.showAllDevices || $0.isHonda }) { device in
                    Button {
                        client.connect(device)
                        onConnect()
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(device.name)
                                Text(device.id.uuidString.prefix(8)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if device.isHonda { Text("Honda").font(.caption.bold()).foregroundStyle(.red) }
                            if device.rssi != 0 { Text("\(device.rssi) dBm").font(.caption).monospacedDigit() }
                        }
                    }
                }
            }
        }
    }
}

struct LogView: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ShareLink(item: client.logFile.url) { Label("Поделиться журналом", systemImage: "square.and.arrow.up") }
                Spacer()
                Button("Копировать", systemImage: "doc.on.doc") { UIPasteboard.general.string = client.logFile.contents() }
                Button("Очистить", systemImage: "trash", role: .destructive) { client.clearLog() }
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
            ScrollViewReader { proxy in
                List(client.log) { line in
                    Text(line.text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(line.isError ? .red : .primary)
                        .id(line.id)
                }
                .listStyle(.plain)
                .onChange(of: client.log.count) { _, _ in
                    if let last = client.log.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }
}

/// Send one frame of each page by hand, one at a time, on the stopped bike.
struct TestScreenView: View {
    @EnvironmentObject private var client: SABClient
    @State private var selected: DashPage = .music

    var body: some View {
        List {
            Section {
                Picker("Страница", selection: $selected) {
                    ForEach(DashPage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                DashPreview(screen: previewScreen)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                Button("Отправить этот экран один раз", systemImage: "paperplane") { client.sendTestScreen(selected) }
                    .disabled(client.phase != .ready)
            } footer: {
                Text("Байк стоит, зажигание включено, на приборке экран телефона. Отправляйте по одному экрану и смотрите «Журнал»: «Dash accepted command 1 ✓» — экран принят. Если приборка перестала показывать экран телефона: удалите сопряжение в меню приборки, «Забыть устройство» в Bluetooth iPhone и подключитесь заново.")
            }
            Section("Байты") {
                Text(previewScreen.encode(requestId: 0).hex)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }

    private var previewScreen: LiveScreen {
        if selected == .navigation, client.nav.display == nil {
            return DashScreens.navigation(NavDisplay(icon: DashIcon.turnRight, distance: 300, street: "Jalan Test"))
        }
        return client.screen(for: selected)
    }
}
