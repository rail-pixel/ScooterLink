import SwiftUI

/// Main screen: the bike, the connection state, the last button press and the button map.
struct HomeView: View {
    @EnvironmentObject private var client: SABClient

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HeroCard()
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
        case .failed:
            return .init(title: "Что-то пошло не так", detail: "Подробности — в Диагностике", symbol: "exclamationmark.triangle.fill", tone: .bad)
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
