import SwiftUI

/// Main screen: the bike, the connection state, the last button press and the button map.
struct HomeView: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HeroCard()
                NavigationEntryCard()
                DashCard()
                WeatherCard(weather: client.weather, nav: client.nav)
                VolumeCard(volume: VolumeControl.shared)
                LastPressCard()
                ButtonMapCard()
                Text("Включите зажигание — ScooterLink подключится сам. Не смахивайте приложение из переключателя: iOS не перезапустит закрытое приложение.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
            }
            .padding(16)
        }
        .background(Backdrop(status: client.status))
    }
}

// MARK: - Status model

/// What the rider needs to know, in plain words.
struct ConnectionStatus: Equatable {
    enum Tone { case waiting, working, good, warning, bad }
    let title: String
    let detail: String
    let symbol: String
    let tone: Tone

    var color: Color {
        switch tone {
        case .waiting: return Color(white: 0.6)
        case .working: return .orange
        case .good: return .green
        case .warning: return .yellow
        case .bad: return .red
        }
    }
}

extension SABClient {
    var status: ConnectionStatus {
        switch phase {
        case .idle:
            return .init(title: "Ждём скутер", detail: "Включите зажигание", symbol: "key.horizontal.fill", tone: .waiting)
        case .scanning:
            return .init(title: "Ищем скутер", detail: "Держите телефон рядом с байком", symbol: "dot.radiowaves.left.and.right", tone: .working)
        case .connecting:
            return .init(title: "Подключение…", detail: connectedName ?? "Honda BTU", symbol: "link", tone: .working)
        case .securing, .assigning:
            return .init(title: "Сопряжение…", detail: "Настраиваем кнопки на руле", symbol: "lock.shield.fill", tone: .working)
        case .ready where dashMode == .phone:
            return .init(title: "Можно ехать", detail: "Кнопки управляют музыкой", symbol: "checkmark.circle.fill", tone: .good)
        case .ready:
            return .init(title: "Подключено", detail: "На приборке штатный экран. Нажмите Mute, чтобы переключить", symbol: "rectangle.on.rectangle", tone: .warning)
        case .failed where keyProblem != nil:
            return .init(title: "Ключ не принят", detail: keyProblem ?? "", symbol: "key.slash", tone: .bad)
        case .failed:
            return .init(title: "Что-то пошло не так", detail: "Меню → «Переподключить». Подробности — в Диагностике", symbol: "exclamationmark.triangle.fill", tone: .bad)
        }
    }
}

// MARK: - Cards

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

private struct HeroCard: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        let status = client.status
        VStack(spacing: 18) {
            BikeImage()
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ScooterLink").font(.system(.title, design: .rounded).weight(.bold))
                        Text("Honda ADV160").font(.subheadline).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: status.color.opacity(0.45), radius: 24, y: 8)

            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(status.color.opacity(0.18)).frame(width: 52, height: 52)
                    Image(systemName: status.symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(status.color)
                        .symbolEffect(.variableColor.iterative, isActive: status.tone == .working)
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.title).font(.headline)
                    Text(status.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .animation(.smooth, value: status)

            if client.phase == .ready && client.dashMode != .phone {
                Button {
                    client.ensurePhoneScreen()
                } label: {
                    Label("Показать экран телефона на приборке", systemImage: "iphone.gen3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

/// Your own bike photo if the asset catalog has a "Logo" image (not shipped in the repo),
/// otherwise a drawn placeholder.
private struct BikeImage: View {
    var body: some View {
        if let photo = UIImage(named: "Logo") {
            Image(uiImage: photo).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.78), Color(white: 0.42)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "moped.fill")
                    .font(.system(size: 120, weight: .light))
                    .foregroundStyle(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                    .offset(y: -16)
            }
        }
    }
}

private struct LastPressCard: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        Card {
            HStack(spacing: 18) {
                let press = client.presses.first
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [.orange, .red.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 76, height: 76)
                        .opacity(press == nil ? 0.25 : 1)
                    Image(systemName: press?.function?.symbol ?? "hand.tap.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.bounce, value: press?.id)
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("ПОСЛЕДНЯЯ КНОПКА").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                    if let press, let function = press.function {
                        Text(function.label).font(.title3.weight(.semibold))
                        Text("\(function.action) · \(press.time, style: .relative) назад")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Нажмите кнопку на руле").font(.title3.weight(.semibold))
                        Text("Она появится здесь").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .animation(.snappy, value: client.presses.first?.id)
        }
    }
}

private struct ButtonMapCard: View {
    private let rows: [ButtonFunction] = [.select, .back, .next, .previous, .volumeMute]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("КНОПКИ").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                ForEach(rows, id: \.rawValue) { function in
                    HStack(spacing: 12) {
                        Image(systemName: function.symbol)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.orange)
                            .frame(width: 36, height: 36)
                            .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(function.label).font(.body.weight(.medium))
                        Spacer()
                        Text(function.action).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct Backdrop: View {
    let status: ConnectionStatus
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), .black], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [status.color.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 420)
                .animation(.smooth(duration: 0.8), value: status)
        }
        .ignoresSafeArea()
    }
}

extension ButtonFunction {
    /// What the button does in ScooterLink.
    var action: String {
        switch self {
        case .select, .back: return "Пауза / пуск"
        case .next: return "Следующий трек"
        case .previous: return "Предыдущий трек"
        case .volumeMute: return "Экран телефона"
        case .menu: return "—"
        case .volumeUp, .volumeDown: return "—"
        case .modeSAB: return "Включён экран телефона"
        case .modeHU: return "Включён экран скутера"
        }
    }
}

// MARK: - Navigation, dash, weather, volume

private struct NavigationEntryCard: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        NavigationLink {
            NavigationScreen(nav: client.nav)
        } label: {
            NavigationEntryLabel(nav: client.nav)
        }
        .buttonStyle(.plain)
    }
}

private struct NavigationEntryLabel: View {
    @ObservedObject var nav: Navigator

    var body: some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: DashPreview.symbol(nav.display?.icon ?? DashIcon.navigation))
                    .font(.title.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(DashPreview.color(DashColor.green), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("НАВИГАЦИЯ").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                    if nav.isNavigating {
                        Text(nav.currentInstruction).font(.headline).lineLimit(2)
                    } else {
                        Text("Проложить маршрут").font(.headline)
                        Text("Apple Maps, без платных дорог").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
        }
    }
}

private struct DashCard: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("ЭКРАН ПРИБОРКИ").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                Toggle(isOn: $client.drawEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Показывать на приборке").font(.body.weight(.medium))
                        Text("Эксперимент. Сначала проверьте каждый экран в Диагностике → Экран, на стоящем байке.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("Страница", selection: $client.page) {
                    ForEach(DashPage.allCases) { page in
                        Label(page.title, systemImage: page.symbol).tag(page)
                    }
                }
                .pickerStyle(.segmented)
                DashPreviewLive()
                Text("На руле: Меню или Назад — следующая страница. «Выбор»: музыка — пауза, навигация — повторить подсказку, погода — обновить. На странице громкости вверх/вниз меняют громкость.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Redraws when any source changes.
private struct DashPreviewLive: View {
    @EnvironmentObject private var client: SABClient
    @ObservedObject private var volume = VolumeControl.shared

    var body: some View {
        DashPreviewSources(nav: client.nav, weather: client.weather, volume: volume)
    }
}

private struct DashPreviewSources: View {
    @EnvironmentObject private var client: SABClient
    @ObservedObject var nav: Navigator
    @ObservedObject var weather: WeatherService
    @ObservedObject var volume: VolumeControl

    var body: some View {
        DashPreview(screen: client.screen(for: client.page))
    }
}

private struct WeatherCard: View {
    @ObservedObject var weather: WeatherService
    @ObservedObject var nav: Navigator

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("ПОГОДА").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                    Spacer()
                    Button {
                        if let location = nav.location { weather.refreshIfNeeded(at: location, force: true) } else { nav.requestOneShotLocation() }
                    } label: { Image(systemName: "arrow.clockwise") }
                }
                if let now = weather.now {
                    HStack(spacing: 14) {
                        Image(systemName: DashPreview.symbol(now.icon)).font(.system(size: 34)).symbolRenderingMode(.multicolor)
                        VStack(alignment: .leading) {
                            Text("\(Int(now.temperature.rounded()))° · \(now.russian)").font(.title3.weight(.semibold))
                            if !now.place.isEmpty { Text(now.place).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(weather.hours.dropFirst().prefix(6)) { hour in
                            VStack(spacing: 4) {
                                Text(hour.time, format: .dateTime.hour()).font(.caption2).foregroundStyle(.secondary)
                                Image(systemName: DashPreview.symbol(WeatherCodes.icon(code: hour.code, isDay: true))).symbolRenderingMode(.multicolor)
                                Text("\(Int(hour.temperature.rounded()))°").font(.caption.weight(.medium))
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    Text(weather.status.isEmpty ? "Нужна геопозиция: нажмите ↻" : weather.status)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if let location = nav.location { weather.refreshIfNeeded(at: location) } else { nav.requestOneShotLocation() }
        }
    }
}

private struct VolumeCard: View {
    @ObservedObject var volume: VolumeControl
    @State private var last = ""

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("ГРОМКОСТЬ (ЭКСПЕРИМЕНТ)").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)
                HStack {
                    Button { last = volume.step(up: false) } label: { Image(systemName: "speaker.minus.fill") }
                        .buttonStyle(.bordered)
                    Text(volume.percent.map { "\($0)%" } ?? "—").font(.title3.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: .infinity)
                    Button { last = volume.step(up: true) } label: { Image(systemName: "speaker.plus.fill") }
                        .buttonStyle(.bordered)
                }
                Text(last.isEmpty ? "Так же громкость меняется кнопками руля на странице «Громкость». В фоне может не работать." : last)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
