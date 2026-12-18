import CoreLocation
import Foundation
import MapKit

/// Current weather and the next hours from Open-Meteo (free, no key, no account). Refreshed at
/// most every 15 minutes, or when the rider has moved more than 5 km.
@MainActor
final class WeatherService: ObservableObject {
    struct Hour: Identifiable, Equatable {
        let time: Date
        let temperature: Double
        let code: Int
        var id: Date { time }
    }

    @Published private(set) var now: WeatherNow?
    @Published private(set) var hours: [Hour] = []
    @Published private(set) var status = ""
    @Published private(set) var updatedAt: Date?

    var onUpdate: (@MainActor () -> Void)?

    private var lastFetch: (date: Date, location: CLLocation)?
    private var loading = false

    func refreshIfNeeded(at location: CLLocation, force: Bool = false) {
        if !force, let last = lastFetch,
           Date().timeIntervalSince(last.date) < 15 * 60, location.distance(from: last.location) < 5000 { return }
        guard !loading else { return }
        loading = true
        lastFetch = (Date(), location)
        Task {
            defer { loading = false }
            do {
                let (current, hours) = try await Self.fetch(location.coordinate)
                let place = await Self.placeName(location)
                now = WeatherNow(temperature: current.temperature, code: current.code, isDay: current.isDay, place: place)
                self.hours = hours
                updatedAt = Date()
                status = ""
                onUpdate?()
            } catch {
                status = "Погода недоступна: \(error.localizedDescription)"
                lastFetch = nil
            }
        }
    }

    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double]
            let weather_code: [Int]
        }
        let current: Current
        let hourly: Hourly
    }

    private static func fetch(_ c: CLLocationCoordinate2D) async throws -> ((temperature: Double, code: Int, isDay: Bool), [Hour]) {
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", c.latitude)),
            .init(name: "longitude", value: String(format: "%.2f", c.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code"),
            .init(name: "forecast_hours", value: "7"),
            .init(name: "timezone", value: "auto"),
        ]
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm"
        parser.locale = Locale(identifier: "en_US_POSIX")
        let hours = zip(decoded.hourly.time, zip(decoded.hourly.temperature_2m, decoded.hourly.weather_code))
            .compactMap { time, value in parser.date(from: time).map { Hour(time: $0, temperature: value.0, code: value.1) } }
        return ((decoded.current.temperature_2m, decoded.current.weather_code, decoded.current.is_day == 1), hours)
    }

    /// "Kabupaten Badung" -> "Badung", "Kota Denpasar" -> "Denpasar".
    static func shortPlace(_ name: String) -> String {
        for prefix in ["Kabupaten ", "Kota ", "Kecamatan ", "Desa "] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name
    }

    private static func placeName(_ location: CLLocation) async -> String {
        shortPlace(await rawPlaceName(location))
    }

    private static func rawPlaceName(_ location: CLLocation) async -> String {
        if #available(iOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location),
                  let item = try? await request.mapItems.first else { return "" }
            return item.addressRepresentations?.cityName ?? item.name ?? ""
        } else {
            let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
            return placemark?.locality ?? placemark?.name ?? ""
        }
    }
}
