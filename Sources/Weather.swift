import Cocoa
import CoreLocation

// ─────────────────────────────────────────────────────────────────────────────
// Weather.
//
// Weather comes from Open-Meteo (open-meteo.com): free, no account, no key.
// Only the coordinates of your city (or of your approximate position) are sent.
// ─────────────────────────────────────────────────────────────────────────────

// MARK: - Weather

final class WeatherMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherMonitor()

    struct Weather: Equatable {
        let place: String
        let temperature: Double
        let low: Double
        let high: Double
        let code: Int
        let isDay: Bool

        var symbol: String { WeatherMonitor.symbol(for: code, isDay: isDay) }
        var summary: String { WeatherMonitor.summary(for: code) }
    }

    @Published private(set) var weather: Weather?
    @Published private(set) var problem: String?

    private let location = CLLocationManager()
    private var timer: Timer?
    private var lastCoordinate: CLLocationCoordinate2D?

    func start() {
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        timer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func refresh() {
        guard Prefs.weatherEnabled else {
            weather = nil
            return
        }
        let city = Prefs.weatherCity.trimmingCharacters(in: .whitespaces)
        if city.isEmpty {
            // No city chosen: use the Mac's approximate position.
            switch location.authorizationStatus {
            case .notDetermined: location.requestWhenInUseAuthorization()
            case .denied, .restricted: problem = "Location is off: type a city in Settings → Tools."
            default: location.requestLocation()
            }
        } else {
            geocode(city)
        }
    }

    // MARK: Location

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined, .denied, .restricted: break
        default: if Prefs.weatherCity.isEmpty { manager.requestLocation() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        lastCoordinate = coordinate
        CLGeocoder().reverseGeocodeLocation(locations.last!) { [weak self] placemarks, _ in
            let name = placemarks?.first?.locality ?? "Here"
            self?.fetch(latitude: coordinate.latitude, longitude: coordinate.longitude, place: name)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async { self.problem = "Could not find your position: type a city in Settings → Tools." }
    }

    // MARK: Open-Meteo

    private func geocode(_ city: String) {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
        guard let url = components.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double else {
                DispatchQueue.main.async { self?.problem = "City not found: \(city)" }
                return
            }
            self?.fetch(latitude: lat, longitude: lon, place: first["name"] as? String ?? city)
        }.resume()
    }

    private func fetch(latitude: Double, longitude: Double, place: String) {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "temperature_unit", value: Prefs.weatherFahrenheit ? "fahrenheit" : "celsius"),
        ]
        guard let url = components.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let current = json["current"] as? [String: Any],
                  let daily = json["daily"] as? [String: Any],
                  let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue else {
                DispatchQueue.main.async { self?.problem = "Weather is unavailable right now." }
                return
            }
            let high = ((daily["temperature_2m_max"] as? [NSNumber])?.first?.doubleValue) ?? temperature
            let low = ((daily["temperature_2m_min"] as? [NSNumber])?.first?.doubleValue) ?? temperature
            let weather = Weather(place: place, temperature: temperature, low: low, high: high,
                                  code: (current["weather_code"] as? NSNumber)?.intValue ?? 0,
                                  isDay: (current["is_day"] as? NSNumber)?.intValue != 0)
            DispatchQueue.main.async {
                self?.weather = weather
                self?.problem = nil
            }
        }.resume()
    }

    // MARK: WMO weather codes

    static func symbol(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func summary(for code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "—"
        }
    }
}
