# Проект: своё приложение для Honda ADV160 RoadSync (iPhone)

Этот файл — `CLAUDE.md` форка https://github.com/rail-pixel/ScooterLink (ветка `adv160`, upstream — gdorgian/ScooterLink).

## Цель

Своё iPhone-приложение, которое подключается к TFT-приборке Honda ADV160 по BLE и:
1. Управляет **любой** музыкой (Spotify, YouTube Music, подкасты) кнопками на руле. Штатный RoadSync на iPhone умеет только Apple Music.
2. Показывает на приборке **нормальную навигацию**: стрелка поворота, расстояние, улица.
3. По возможности показывает на приборке своё: текст, статус.

## Исходные данные

- Мотоцикл: **Honda ADV160 RoadSync**, Индонезия, 2026 год. 5" цветная TFT-панель, мультиджойстик на левой ручке.
- Телефон: **iPhone**.
- Оборудования нет. **Mac есть** (macOS 27). Xcode пока не установлен (только Command Line Tools) — ставит пользователь из App Store; XcodeGen ставить через `brew install xcodegen`. Сборка локально: `App/install-device.sh <udid>`, подпись из `App/Config/Signing.xcconfig` (копия `Signing.example.xcconfig`, git-ignored).
- ADV160 сделан на базе PCX160; панель и модуль RoadSync у них одинаковые, поэтому протокол PCX 2025 должен подойти, но на ADV160 **не проверен**.

## База: открытый проект ScooterLink

- Репозиторий: https://github.com/gdorgian/ScooterLink (MIT, без кода Honda).
- Автор сделал его для PCX125 2025, описание протокола: `docs/PROTOCOL.md`.
- Последнее обновление: 2026-11-08 («работает со всеми Honda с RoadSync»).
- Swift / SwiftUI, ~1700 строк, проект через XcodeGen (`App/project.yml`), Xcode 16+.
- Установка без сборки: `.ipa` из GitHub Releases → Sideloadly (Windows/Mac) или SideStore/AltStore. Бесплатный Apple ID — переподпись каждые 7 дней; платный ($99/год) — без ограничения.
- В App Store не попадёт: управление чужой музыкой идёт через закрытый фреймворк MediaRemote.

### Файлы
| Файл | Что делает |
|---|---|
| `App/Sources/SABCrypto.swift` | RSA-1024 + AES-128, CRC-16/ARC, хранение ключа в Keychain |
| `App/Sources/SABClient.swift` | CoreBluetooth: скан, подключение, рукопожатие, регистрация кнопок, автоподключение при зажигании |
| `App/Sources/SABProtocol.swift` | UUID и форматы команд |
| `App/Sources/ButtonActions.swift` | play/pause/next/prev через MediaRemote (`MRMediaRemoteSendCommand`) |
| `App/Sources/DashScreen.swift` | Отрисовка своего экрана на приборке. **Выключено**: `Features.drawOnDash = false`, `customColours = false` |
| `App/Sources/HomeView.swift`, `ScooterLinkApp.swift`, `RideState.swift` | UI и состояние |

## Протокол (кратко, из PROTOCOL.md)

**Транспорт:** BLE, телефон — central. Блок рекламируется как `HONDA BTU XXXX`. MTU 512.

| Сервис | UUID |
|---|---|
| Security | `592C1017-9C7B-4A35-ABA6-F268592FB8FC` |
| Data communication | `8536E103-6771-4D4B-9702-287CB5E1340F` |
| Assignment | `F0746E98-61D6-4570-BE7E-7635C65C21CB` |
| Vehicle information | `4D87B1EA-528B-4798-B002-E2E1442A2E86` |
| **Firmware update (DFU)** | `0EA1BD92-5C48-41AD-9B8F-70DA1BD08F35` — **НИКОГДА НЕ ПИСАТЬ** |

Характеристики: Security.ControlPoint `4FA28B27-…`, Security.DataSource `EBB3656F-…`, Security.Status `A65B7152-…`, Data.ControlPoint `D2E23443-…` (write w/o response + notify), Data.Buttons `6C060578-…` (notify), Assignment.Control `4F5FBE6B-…`. Data.DrivingInfo на PCX **отсутствует** (скорость по BLE не отдаётся) — проверить на ADV160.

**1. Сопряжение (один раз).** Читаем Security.Status (`01` ключ есть / `00` нет). Генерируем RSA-1024 (e=65537), пишем `02 ‖ modulus(128 байт)` в Security.ControlPoint. Читаем Security.DataSource (128 байт), расшифровываем raw RSA без паддинга: байты `[110..126)` — AES-128 ключ, `[126..128)` — CRC-16/ARC ключа (little-endian). Блок хранит **один** ключ: перед этим удалить сопряжение со штатным RoadSync в меню приборки.

**2. Проверка (каждое подключение).** Plaintext `03 ‖ CRC16(03)`, пишем `01 00 ‖ AES-128-ECB-PKCS7(key, plaintext)`. Ответ из DataSource: отбросить 2 байта, расшифровать; первый байт `01` = OK.

**3. Регистрация кнопок (каждое подключение).** Включить notify на Assignment.Control. Функция: `01 ‖ id(LE16) ‖ function ‖ 02`. Цветовой слот: `02 ‖ id ‖ slot ‖ R G B` (RoadSync использует слоты 2–18; 0 белый, 1 чёрный). Конец: `03`. Статусы: 1 OK, 13 уже есть, 11/12 ошибка. Сбрасывается при включении зажигания; первый RGB для слота после зажигания «залипает».

**4. Экран телефона.** `0A ‖ requestId` в Data.ControlPoint → квитанция `0A ‖ id ‖ 01`. Без этого приборка отдаёт только Mute и Mode.

**5. Кнопки** (по одному байту в Data.Buttons): `01` Prev, `02` Next, `03` Back, `04` Select, `05/06` Vol± (нет на PCX), `07` Mute, `08` Menu, `09` → экран телефона, `0A` → экран байка. Удержание = автоповтор 0.2–0.4 с.

**6. Рисование (экспериментально, не подтверждено).** Команды в Data.ControlPoint: `01` экран (menu `01` / live `02`), `02` попап, `03` индикаторы, `0A` экран телефона, **`0B` обновление прошивки — НИКОГДА**.
Live-экран: `01 ‖ id ‖ headerBg ‖ text(header) ‖ 02 ‖ bodyBg ‖ leftAction ‖ rightAction ‖ contentBg ‖ contentIcon[‖tint] ‖ text(line1) ‖ text(line2)`.
`text = len ‖ utf8 ‖ colour` или `00`. До 30 символов, только печатный ASCII. Action = `00` или `frameIcon ‖ frameTint ‖ icon ‖ iconTint ‖ bg`.
~130 встроенных иконок: play `03`, pause `04`, next `05`, **стрелки поворотов, полосы, погода** (их ID надо найти — в Android-приложении RoadSync, enum `Assignments.IconId`). Своих картинок/битмапов нет.

## Ограничения (проверено автором)

- Название трека из чужого приложения прочитать нельзя (iOS не даёт). Показать можно только для своей музыки или через SDK Spotify/MusicKit.
- Шумоподавление AirPods из приложения не переключить.
- Нельзя заменить штатный экран спидометра — только свой экран в «режиме телефона».
- Google Maps напрямую не подцепить: маршрут строить самим (Apple MapKit `MKDirections` или другой сервис) и слать стрелки.
- Готовый CarPlay-модуль CarABC (внутрь панели) существует, но производитель прямо пишет: **для ADV160 пока не покупать**.

## Правила безопасности (обязательно)

В коде: `subscribeData` в `SABClient.swift` — общая подписка исключает DFU и Security. `Features.drawOnDash` (`DashScreen.swift`) теперь **переключатель в приложении, по умолчанию выключен** («Показывать на приборке»); при отказе приборки (`Receipt.status != 1` на команду `01`) он сам выключается. `customColours` — константа `false`. Иконки 86–88 (DFU) не используются. Не ослаблять эти проверки.


1. Никогда не писать в DFU-сервис `0EA1BD92-…` и не отправлять команду `0B`.
2. Цветовые слоты только 0–18. Слоты 19+ и свой экран однажды сломали показ экрана телефона до пересопряжения.
3. Менять одну вещь за тест. Тестировать на стоящем байке.
4. Если панель перестала показывать экран телефона: удалить сопряжение в меню приборки → «Забыть устройство» в настройках Bluetooth iOS → подключиться заново.
5. Перед переходом на своё приложение сохранить возможность вернуться на штатный RoadSync.

## Что уже сделано (ветка `adv160`)

- Русский интерфейс, «Honda ADV160».
- Страницы приборки: Музыка / Навигация / Погода / Громкость (`DashPages.swift`), превью кадра на телефоне (`DashPreview.swift`), ручная отправка одного кадра: Диагностика → «Экран».
- Навигация на Apple Maps (`Navigator.swift`, `Maneuver.swift`): поиск адреса, тап по карте, без платных дорог, ведение по GPS, перестроение, голос по-русски. Манёвр Apple Maps стоит в **конце** полилинии шага (проверено на маршруте Кута → Санур). Стрелка — по тексту подсказки (ru/en/id) + угол.
- Погода: Open-Meteo (`Weather.swift`), без ключа.
- Громкость: `MPVolumeView` (`VolumeControl.swift`), эксперимент.
- Руль как в RoadSync (`RideControls.swift`, чистая машина состояний + тесты): MENU (вверх/вниз — пункты, вправо/центр — открыть), MUSIC (вверх — пред., вниз — след., вправо — пауза, влево — меню), VOLUME (вверх/вниз, удержание вниз ≥0.8 с — mute, короткое после mute — вернуть звук), NAVIGATION/WEATHER (вправо — повтор подсказки/обновить). Удержание = автоповтор байта (`HoldTracker`). Байт→направление — `StickMap`, задаётся мастером «Настроить джойстик» на байке; до этого угадано (01 вверх, 02 вниз, 03 влево, 04 вправо). Когда приборка не показывает экран — пункты меню озвучиваются.
- Звук (`AudioFeedback.swift`): щелчки на каждое действие (mixWithOthers, музыку не приглушают), голос приглушает музыку; сессия отпускается с повтором (сразу после речи `setActive(false)` часто даёт «busy» — из-за этого музыка оставалась тихой). Отменённые фразы (`didCancel`) тоже отпускают сессию.
- Меню на приборке — как у RoadSync на фото ADV160: тело **MENU (`01`)**, шапка = название категории (тёмная, 18), тело серое (17), большая иконка категории, слоты стрелок ▲/▼ (есть ли пункты выше/ниже, без прокрутки по кругу) и ▶ (открыть). Раскладка MENU — из Massacre80 §6.6: `01 ‖ id ‖ hdrBg ‖ text ‖ 01 ‖ bodyBg ‖ up ‖ down ‖ left ‖ right ‖ content ‖ line1 ‖ line2`, слот = `icon ‖ tint` или `00` (правило оттенка не подтверждено). На байке **не проверено**; при отказе приборки рисование выключится само. Порядок: Music, Navigation, Weather, Volume.
- Кнопка Mute (07) на экране телефона = вкл/выкл звук (на CB350 долгое «вниз» само шлёт 07, долгое «влево» — 08 Menu).
- Подключение: пауза 1 с, 3 повтора рукопожатия, переподключение с нуля, восстановление pending connect, журнал в файле `Documents/ScooterLink-log.txt`.
- Тесты: `cd App && xcrun swiftc -o /tmp/sl-test Sources/SABCrypto.swift Sources/SABProtocol.swift Sources/DashScreen.swift Sources/DashPages.swift Sources/RideControls.swift Sources/Maneuver.swift Sources/LogFile.swift Sources/ToneWAV.swift Tests/RouteFixture.swift Tests/main.swift && /tmp/sl-test`.

**На байке не проверено ничего из рисования.** Порядок первого теста: кнопки → один кадр «Музыка» → «Навигация» → «Погода» → «Громкость», по одному, смотреть квитанцию в «Журнале».

## План работ

1. **Проверка на ADV160.** Поставить готовый ScooterLink `.ipa`. Если кнопки управляют Spotify — протокол совпадает. Записать значения VehicleInfo (type, display capability, series code) с ADV160 — у PCX125: `01`, `07`, `AE 05`.
2. **Форк и сборка.** Свой форк, сборка через Xcode или GitHub Actions (macOS runner) → `.ipa` → Sideloadly.
3. **Тестовый экран.** Включить `drawOnDash` только со штатными цветами (без `customColours`). Вывести простой текст. Проверить квитанцию (status `1`).
4. ~~Найти ID иконок стрелок.~~ **Готово:** см. `docs/ADV160-FINDINGS.md` (таблица `IconId`, цвета, раскладка экранов навигации/погоды/громкости из OpenSAB). OpenSAB — GPL-3.0: код не копировать, только факты.
5. **Навигация.** MapKit: поиск адреса → `MKDirections` → шаги маршрута → по GPS считать расстояние до манёвра → слать на приборку стрелку + «300 m» + название улицы. Обновлять не чаще ~1 раза в секунду.
6. **Озвучка** (по желанию): AVSpeechSynthesizer в наушники.

## Открытые вопросы

- Отличается ли ADV160 от PCX по VehicleInfo? Vol± (`05/06`), по данным OpenSAB и форка vladyslavhurzhyi/adv160, нет: джойстик вверх/вниз шлёт Previous/Next — проверить во вкладке «Кнопки».
- Отдаёт ли ADV160 DrivingInfo (скорость)?

## Ссылки

- ScooterLink: https://github.com/gdorgian/ScooterLink
- Протокол: https://github.com/gdorgian/ScooterLink/blob/main/docs/PROTOCOL.md
- Honda RoadSync FAQ: https://global.honda/voice-control-system/en-top/faq.html
- CarABC модуль (ADV160 пока не поддерживается): https://carabc.cn/products/2024-2026-honda-motorcycle-carplay-module
- Пример похожего реверса (другой мотоцикл, Google Maps на приборку): https://dev.to/mrwick/i-reverse-engineered-my-motorcycles-bluetooth-protocol-to-put-google-maps-on-the-dashboard-256j
