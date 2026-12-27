import Foundation

/// Daily weather forecast from Open-Meteo (free, no API key).
/// Yokohama coordinates; cached in UserDefaults for 3 hours.
/// Fails silently offline — calendar simply shows no emoji.
@MainActor
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    struct Day: Codable, Equatable {
        var dateKey: String      // yyyy-MM-dd
        var code: Int            // WMO weather code
        var tempMax: Double
        var tempMin: Double
        var rainPercent: Int     // precipitation probability max

        var emoji: String {
            switch code {
            case 0: return "☀️"
            case 1, 2: return "🌤️"
            case 3: return "☁️"
            case 45, 48: return "🌫️"
            case 51, 53, 55, 56, 57: return "🌦️"
            case 61, 63, 65, 66, 67, 80, 81, 82: return "🌧️"
            case 71, 73, 75, 77, 85, 86: return "❄️"
            case 95, 96, 99: return "⛈️"
            default: return "🌤️"
            }
        }
    }

    @Published private(set) var days: [String: Day] = [:]
    private var lastFetch: Date?

    private let cacheKey = "weather.cache.v1"
    private let cacheDateKey = "weather.cacheDate.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode([String: Day].self, from: data) {
            days = cached
        }
        lastFetch = UserDefaults.standard.object(forKey: cacheDateKey) as? Date
    }

    static func key(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func day(for date: Date) -> Day? { days[Self.key(for: date)] }

    func loadIfNeeded() {
        if let lastFetch, Date().timeIntervalSince(lastFetch) < 3 * 3600, !days.isEmpty {
            return
        }
        Task { await fetch() }
    }

    private struct Response: Decodable {
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int]
            var temperature_2m_max: [Double]
            var temperature_2m_min: [Double]
            var precipitation_probability_max: [Int?]?
        }
        var daily: Daily
    }

    private func fetch() async {
        // Yokohama. forecast_days=16 is Open-Meteo's max.
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=35.4437&longitude=139.6380"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            + "&timezone=Asia%2FTokyo&forecast_days=16"
        guard let url = URL(string: urlString) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(Response.self, from: data)
            var result: [String: Day] = [:]
            for (i, key) in response.daily.time.enumerated() {
                guard i < response.daily.weather_code.count,
                      i < response.daily.temperature_2m_max.count,
                      i < response.daily.temperature_2m_min.count else { continue }
                let rain = response.daily.precipitation_probability_max?[safe: i] ?? nil
                result[key] = Day(dateKey: key,
                                  code: response.daily.weather_code[i],
                                  tempMax: response.daily.temperature_2m_max[i],
                                  tempMin: response.daily.temperature_2m_min[i],
                                  rainPercent: rain ?? 0)
            }
            guard !result.isEmpty else { return }
            days = result
            lastFetch = Date()
            if let encoded = try? JSONEncoder().encode(result) {
                UserDefaults.standard.set(encoded, forKey: cacheKey)
                UserDefaults.standard.set(lastFetch, forKey: cacheDateKey)
            }
        } catch {
            // Offline: keep cache, show nothing new.
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
