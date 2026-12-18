// Recorded Apple Maps route, Kuta (Bali) -> Jalan Raya Kuta, 2026-12-18, toll-free, automobile.
// Step polylines exactly as MKRoute.steps returned them (manoeuvre at the end of each).
let kutaRoute: [(String, [Maneuver.Point])] = [
    ("", [.init(lat: -8.723194, lon: 115.175981)]),
    ("Поверните направо на дорогу Jalan Kuta Theater", [.init(lat: -8.723194, lon: 115.175981), .init(lat: -8.722949, lon: 115.176059)]),
    ("Поверните налево на дорогу Jalan Raya Kuta", [.init(lat: -8.722949, lon: 115.176059), .init(lat: -8.723026, lon: 115.176378), .init(lat: -8.723044, lon: 115.176453), .init(lat: -8.723064, lon: 115.176703)]),
    ("Держитесь правее, чтобы выехать на дорогу Jalan Raya Kuta", [.init(lat: -8.723064, lon: 115.176703), .init(lat: -8.722541, lon: 115.176731)]),
    ("Плавно поверните направо на дорогу Jalan Raya Kuta", [.init(lat: -8.722541, lon: 115.176731), .init(lat: -8.722426, lon: 115.176820), .init(lat: -8.722327, lon: 115.176925)]),
    ("Поверните направо на дорогу Jalan Merdeka Raya", [.init(lat: -8.722327, lon: 115.176925), .init(lat: -8.722183, lon: 115.179299), .init(lat: -8.722152, lon: 115.179442), .init(lat: -8.722125, lon: 115.179493), .init(lat: -8.722045, lon: 115.179553), .init(lat: -8.721051, lon: 115.179926), .init(lat: -8.720035, lon: 115.180275), .init(lat: -8.717982, lon: 115.180905), .init(lat: -8.717237, lon: 115.181078), .init(lat: -8.716844, lon: 115.181140), .init(lat: -8.716468, lon: 115.181156), .init(lat: -8.714195, lon: 115.181093)]),
    ("Поверните налево", [.init(lat: -8.714195, lon: 115.181093), .init(lat: -8.714280, lon: 115.181759), .init(lat: -8.714465, lon: 115.183145), .init(lat: -8.714663, lon: 115.184878)]),
    ("Пункт назначения находится слева", [.init(lat: -8.714663, lon: 115.184878), .init(lat: -8.714343, lon: 115.184942), .init(lat: -8.714022, lon: 115.184993), .init(lat: -8.713387, lon: 115.185034), .init(lat: -8.712591, lon: 115.185055), .init(lat: -8.712467, lon: 115.185030), .init(lat: -8.710834, lon: 115.184097)]),
]
