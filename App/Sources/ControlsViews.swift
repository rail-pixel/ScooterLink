import SwiftUI

/// What each joystick direction does in each mode, for the phone UI.
enum ControlsHelp {
    static func rows(for mode: RideMode) -> [(Stick, String)] {
        switch mode {
        case .menu: return [(.up, "Пункт выше"), (.down, "Пункт ниже"), (.right, "Открыть"), (.left, "Назад")]
        case .music: return [(.up, "Предыдущий трек"), (.down, "Следующий трек"), (.right, "Пауза / пуск"), (.left, "Меню")]
        case .volume: return [(.up, "Громче"), (.down, "Тише, удержание — без звука"), (.right, "Без звука / вернуть"), (.left, "Меню")]
        case .navigation: return [(.right, "Повторить подсказку"), (.left, "Меню")]
        case .weather: return [(.right, "Обновить"), (.left, "Меню")]
        }
    }
}

/// The current mode, the menu and the joystick setup, on the home screen.
struct ControlsCardContent: View {
    @EnvironmentObject private var client: SABClient
    @State private var showCalibration = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("РУЛЬ").font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(1.2)

            HStack(spacing: 8) {
                ForEach(RideControls.menuItems, id: \.self) { mode in
                    let page = DashPage(mode)
                    let isCurrent = client.controls.mode == mode
                    let isHighlighted = client.controls.mode == .menu && client.controls.highlighted == mode
                    Button {
                        client.page = page
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: page.symbol).font(.title3)
                            Text(mode.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(isCurrent ? Color.orange.opacity(0.35) : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isHighlighted ? Color.orange : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(client.controls.mode == .menu
                 ? "Меню: выбран пункт «\(client.controls.highlighted.title)»"
                 : "Режим: \(client.controls.mode.title)")
                .font(.subheadline.weight(.medium))

            VStack(alignment: .leading, spacing: 8) {
                ForEach(ControlsHelp.rows(for: client.controls.mode), id: \.0) { stick, action in
                    HStack(spacing: 10) {
                        Image(systemName: stick.symbol).frame(width: 22).foregroundStyle(.orange)
                        Text(stick.title).frame(width: 70, alignment: .leading)
                        Text(action).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }

            Divider()
            HStack {
                Image(systemName: client.stickMap.calibrated ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(client.stickMap.calibrated ? .green : .yellow)
                Text(client.stickMap.calibrated ? "Джойстик настроен" : "Джойстик не настроен: раскладка угадана")
                    .font(.subheadline)
                Spacer()
            }
            Button {
                client.startCalibration()
                showCalibration = true
            } label: {
                Label("Настроить джойстик", systemImage: "dot.arrowtriangles.up.right.down.left.circle")
            }
            Toggle("Озвучивать меню, когда приборка его не показывает", isOn: $client.announceModes)
                .font(.subheadline)
            Toggle("Щелчок на каждое действие", isOn: Binding(
                get: { AudioFeedback.shared.clicksEnabled },
                set: { AudioFeedback.shared.clicksEnabled = $0 }))
                .font(.subheadline)
        }
        .sheet(isPresented: $showCalibration, onDismiss: {
            if client.isCalibrating { client.cancelCalibration() }
        }) {
            CalibrationView()
                .environmentObject(client)
                .presentationDetents([.large])
        }
    }
}

/// Learns which byte each joystick direction sends: the rider presses each one on the bike.
struct CalibrationView: View {
    @EnvironmentObject private var client: SABClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if client.phase != .ready {
                    Label("Скутер не подключён. Включите зажигание и дождитесь «Можно ехать».", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .padding(.horizontal)
                } else if client.dashMode != .phone {
                    Label("Переключите приборку на экран телефона (кнопка Mute): на штатном экране джойстик не передаётся.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .padding(.horizontal)
                }
                if let step = client.calibrationStep {
                    Spacer()
                    Image(systemName: step.symbol)
                        .font(.system(size: 90, weight: .bold))
                        .foregroundStyle(.orange)
                        .contentTransition(.symbolEffect(.replace))
                    Text("Нажмите на руле:").font(.title3).foregroundStyle(.secondary)
                    Text(step.title.uppercased()).font(.largeTitle.bold())
                    Text("Один короткий щелчок джойстиком.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Пропустить (нет такого)") { client.skipCalibrationStep() }
                    Spacer()
                } else {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green)
                    Text("Готово").font(.title.bold())
                    let preview = StickMap.from(captured: client.calibrationCaptured.map { ($0.stick, $0.raw) })
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Stick.allCases) { stick in
                            HStack {
                                Image(systemName: stick.symbol).frame(width: 24).foregroundStyle(.orange)
                                Text(stick.title)
                                Spacer()
                                if let raw = client.calibrationCaptured.first(where: { $0.stick == stick })?.raw {
                                    Text(String(format: "%02X", raw)).monospaced()
                                    if preview.stick(for: raw) != stick {
                                        Text("= \(preview.stick(for: raw)?.title ?? "—")").font(.caption).foregroundStyle(.yellow)
                                    }
                                } else {
                                    Text("—").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding()
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal)
                    Text("Жёлтым отмечены направления, которые шлют тот же байт, что и другое: они будут работать как то направление.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                    Button {
                        client.saveCalibration()
                        dismiss()
                    } label: {
                        Text("Сохранить").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal)
                    .disabled(client.calibrationCaptured.isEmpty)
                    Button("Заново") { client.startCalibration() }
                    Spacer()
                }
            }
            .animation(.snappy, value: client.calibrationStep)
            .navigationTitle("Настройка джойстика")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { client.cancelCalibration(); dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Menu {
                        Button("Вернуть угаданную раскладку", role: .destructive) { client.resetStickMap(); client.cancelCalibration(); dismiss() }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
    }
}
