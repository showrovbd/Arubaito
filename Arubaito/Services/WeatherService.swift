import Foundation

/// Daily weather forecast for Yokohama / Kanagawa.
///
/// Primary source: JMA (Japan Meteorological Agency) Kanagawa forecast
/// JSON — free, no API key, no per-IP daily quota:
/// https://www.jma.go.jp/bosai/forecast/data/forecast/140000.json
/// Fallback: Open-Meteo (free, no key) if JMA fails or returns nothing.
/// Cached in UserDefaults for 3 hours. Fails silently offline —
/// calendar simply shows no emoji.
@MainActor
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    struct Day: Codable, Equatable {
        var dateKey: String      // yyyy-MM-dd
        var code: Int            // WMO weather code (JMA codes mapped to this)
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

        /// One-line summary for notification bodies, e.g.
        /// "☀️ 12°/4° rain 10%" / "🌧️ 9°/5° rain 80% — take an umbrella".
        var notificationText: String {
            var text = "\(emoji) \(Int(tempMax.rounded()))°/\(Int(tempMin.rounded()))°"
                + " rain \(rainPercent)%"
            if rainPercent >= 50 { text += " — take an umbrella ☂️" }
            return text
        }
    }

    @Published private(set) var days: [String: Day] = [:]
    private var lastFetch: Date?
    private var isFetching = false
    private var lastAttempt: Date?

    // v2: JMA-sourced data; drops any empty/stale v1 cache.
    private let cacheKey = "weather.cache.v2"
    private let cacheDateKey = "weather.cacheDate.v2"

    private init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode([String: Day].self, from: data) {
            days = cached
        }
        lastFetch = UserDefaults.standard.object(forKey: cacheDateKey) as? Date
    }

    nonisolated static func key(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func day(for date: Date) -> Day? { days[Self.key(for: date)] }

    /// Cache keys, also read nonisolated below.
    nonisolated static let cacheKeyStatic = "weather.cache.v2"
    nonisolated static let cacheDateKeyStatic = "weather.cacheDate.v2"

    /// Cached forecast for a date, readable from any thread (the
    /// notification scheduler is not main-actor isolated). Reads the
    /// UserDefaults cache the service maintains; nil if none yet.
    nonisolated static func cachedDay(for date: Date) -> Day? {
        guard let data = UserDefaults.standard.data(forKey: cacheKeyStatic),
              let cached = try? JSONDecoder().decode([String: Day].self, from: data)
        else { return nil }
        return cached[key(for: date)]
    }

    /// True when the cache is missing or older than 3 hours.
    nonisolated static var cacheIsStale: Bool {
        guard let last = UserDefaults.standard.object(forKey: cacheDateKeyStatic) as? Date,
              UserDefaults.standard.data(forKey: cacheKeyStatic) != nil
        else { return true }
        return Date().timeIntervalSince(last) >= 3 * 3600
    }

    /// Fetch fresh weather if the cache is stale. Returns true when
    /// new data was stored (callers may want to reschedule
    /// notifications so their bodies pick the weather up).
    func refreshIfNeeded() async -> Bool {
        guard !isFetching, Self.cacheIsStale else { return false }
        isFetching = true
        defer { isFetching = false }
        let before = lastFetch
        await fetch()
        return lastFetch != before
    }

    func loadIfNeeded() {
        guard !isFetching else { return }
        // Fresh cache with today/upcoming days: nothing to do.
        // If days is empty (or only past days), always retry even if
        // lastFetch is recent — a failed/empty fetch must not block
        // weather for 3 hours. Throttle empty retries to once a minute
        // so calendar re-renders don't spam the network.
        let todayKey = Self.key(for: Date())
        let hasUpcoming = days.keys.contains { $0 >= todayKey }
        if hasUpcoming, let lastFetch,
           Date().timeIntervalSince(lastFetch) < 3 * 3600 {
            return
        }
        if !hasUpcoming, let lastAttempt,
           Date().timeIntervalSince(lastAttempt) < 60 {
            return
        }
        lastAttempt = Date()
        isFetching = true
        Task {
            await fetch()
            isFetching = false
        }
    }

    private func fetch() async {
        if let result = await fetchJMA(), !result.isEmpty {
            store(result)
            return
        }
        if let result = await fetchOpenMeteo(), !result.isEmpty {
            store(result)
        }
        // Both failed: keep whatever cache we have.
    }

    private func store(_ result: [String: Day]) {
        days = result
        lastFetch = Date()
        if let encoded = try? JSONEncoder().encode(result) {
            UserDefaults.standard.set(encoded, forKey: cacheKey)
            UserDefaults.standard.set(lastFetch, forKey: cacheDateKey)
        }
    }

    // MARK: - JMA (primary)

    /// JMA Kanagawa forecast. Structure (verified 2026-12-28):
    /// `[0]` short-term: timeSeries[0] weatherCodes per area
    /// (東部 = eastern Kanagawa incl. Yokohama), timeSeries[1] pops
    /// (6-hourly), timeSeries[2] temps for 横浜.
    /// `[1]` weekly: timeSeries[0] weatherCodes/pops per day,
    /// timeSeries[1] tempsMin/tempsMax for 横浜 (today may be "").
    private func fetchJMA() async -> [String: Day]? {
        let urlString = "https://www.jma.go.jp/bosai/forecast/data/forecast/140000.json"
        guard let url = URL(string: urlString) else { return nil }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return nil
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  root.count >= 2 else { return nil }
            return parseJMA(shortTerm: root[0], weekly: root[1])
        } catch {
            return nil
        }
    }

    private func parseJMA(shortTerm: [String: Any], weekly: [String: Any]) -> [String: Day] {
        // Per-date accumulators.
        var codes: [String: Int] = [:]          // JMA weather code
        var pops: [String: Int] = [:]
        var tempMins: [String: Double] = [:]
        var tempMaxs: [String: Double] = [:]

        // Weekly first (7 days); short-term overrides today/tomorrow.
        if let series = weekly["timeSeries"] as? [[String: Any]], series.count >= 2 {
            let dates = dateKeys(series[0]["timeDefines"])
            if let area = firstArea(series[0]) {
                let weatherCodes = stringArray(area["weatherCodes"])
                let weeklyPops = stringArray(area["pops"])
                for (i, key) in dates.enumerated() {
                    if let code = intValue(weatherCodes[safe: i]) { codes[key] = code }
                    if let pop = intValue(weeklyPops[safe: i]) { pops[key] = pop }
                }
            }
            let tempDates = dateKeys(series[1]["timeDefines"])
            if let area = area(named: "横浜", in: series[1]) ?? firstArea(series[1]) {
                let mins = stringArray(area["tempsMin"])
                let maxs = stringArray(area["tempsMax"])
                for (i, key) in tempDates.enumerated() {
                    if let value = doubleValue(mins[safe: i]) { tempMins[key] = value }
                    if let value = doubleValue(maxs[safe: i]) { tempMaxs[key] = value }
                }
            }
        }

        if let series = shortTerm["timeSeries"] as? [[String: Any]] {
            // Weather codes: 東部 (Yokohama side), today + tomorrow.
            if series.count >= 1, let area = area(named: "東部", in: series[0]) ?? firstArea(series[0]) {
                let dates = dateKeys(series[0]["timeDefines"])
                let weatherCodes = stringArray(area["weatherCodes"])
                for (i, key) in dates.enumerated() {
                    if let code = intValue(weatherCodes[safe: i]) { codes[key] = code }
                }
            }
            // Precipitation probability: 6-hourly, take the day's max.
            if series.count >= 2, let area = area(named: "東部", in: series[1]) ?? firstArea(series[1]) {
                let dates = dateKeys(series[1]["timeDefines"])
                let shortPops = stringArray(area["pops"])
                var byDay: [String: Int] = [:]
                for (i, key) in dates.enumerated() {
                    if let pop = intValue(shortPops[safe: i]) {
                        byDay[key] = max(byDay[key] ?? 0, pop)
                    }
                }
                for (key, pop) in byDay { pops[key] = pop }
            }
            // Temps for 横浜 fill gaps (weekly leaves today blank).
            if series.count >= 3, let area = area(named: "横浜", in: series[2]) ?? firstArea(series[2]) {
                let dates = dateKeys(series[2]["timeDefines"])
                let temps = stringArray(area["temps"])
                var shortMins: [String: Double] = [:]
                var shortMaxs: [String: Double] = [:]
                for (i, key) in dates.enumerated() {
                    guard let value = doubleValue(temps[safe: i]) else { continue }
                    shortMins[key] = min(shortMins[key] ?? value, value)
                    shortMaxs[key] = max(shortMaxs[key] ?? value, value)
                }
                for (key, value) in shortMins where tempMins[key] == nil {
                    tempMins[key] = value
                }
                for (key, value) in shortMaxs where tempMaxs[key] == nil {
                    tempMaxs[key] = value
                }
            }
        }

        var result: [String: Day] = [:]
        for (key, jmaCode) in codes {
            let tempMax = tempMaxs[key] ?? tempMins[key] ?? 0
            let tempMin = tempMins[key] ?? tempMax
            result[key] = Day(dateKey: key,
                              code: Self.wmoCode(fromJMA: jmaCode),
                              tempMax: tempMax,
                              tempMin: tempMin,
                              rainPercent: pops[key] ?? 0)
        }
        return result
    }

    /// Map a JMA weather code to a WMO code so `Day.emoji` stays as is.
    /// JMA first digit: 1 sunny, 2 cloudy, 3 rain, 4 snow.
    static func wmoCode(fromJMA code: Int) -> Int {
        switch code {
        case 100: return 0                       // 晴れ
        case 101, 110, 111, 130, 131: return 1   // 晴れ時々/後 曇り
        case 102, 103, 106, 107, 108, 112, 113, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128:
            return 51                            // 晴れ時々/後 雨
        case 104, 105, 114, 115, 116, 117, 118:
            return 71                            // 晴れ時々/後 雪
        case 200: return 3                       // 曇り
        case 201, 210, 211: return 2             // 曇り時々/後 晴れ
        case 202, 203, 206, 207, 208, 209, 212, 213, 214, 218, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229:
            return 61                            // 曇り時々/後 雨
        case 204, 205, 215, 216, 217, 230, 231:
            return 71                            // 曇り時々/後 雪
        case 300, 302, 311, 313, 314, 320, 321, 322, 323, 324, 325, 326, 327, 328, 329:
            return 61                            // 雨
        case 301: return 80                      // 雨時々晴れ
        case 303, 304, 315, 316, 317: return 71  // 雨時々/後 雪
        case 306: return 65                      // 大雨
        case 308: return 95                      // 雨で暴風を伴う
        case 309, 340: return 71                 // 雨時々/後 雪 (variants)
        default:
            switch code / 100 {
            case 1: return 1
            case 2: return 3
            case 3: return 61
            case 4: return 71
            default: return 1
            }
        }
    }

    // MARK: - JMA JSON helpers

    private func firstArea(_ series: [String: Any]) -> [String: Any]? {
        (series["areas"] as? [[String: Any]])?.first
    }

    private func area(named name: String, in series: [String: Any]) -> [String: Any]? {
        guard let areas = series["areas"] as? [[String: Any]] else { return nil }
        return areas.first { ($0["area"] as? [String: Any])?["name"] as? String == name }
    }

    /// "2026-12-28T05:00:00+09:00" -> "2026-12-28"
    private func dateKeys(_ value: Any?) -> [String] {
        stringArray(value).map { String($0.prefix(10)) }
    }

    private func stringArray(_ value: Any?) -> [String] {
        (value as? [Any])?.map { "\($0)" } ?? []
    }

    private func intValue(_ value: String?) -> Int? {
        guard let value, !value.isEmpty else { return nil }
        return Int(value)
    }

    private func doubleValue(_ value: String?) -> Double? {
        guard let value, !value.isEmpty else { return nil }
        return Double(value)
    }

    // MARK: - Open-Meteo (fallback)

    private struct OpenMeteoResponse: Decodable {
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int]
            var temperature_2m_max: [Double]
            var temperature_2m_min: [Double]
            var precipitation_probability_max: [Int?]?
        }
        var daily: Daily
    }

    private func fetchOpenMeteo() async -> [String: Day]? {
        // Yokohama. forecast_days=16 is Open-Meteo's max.
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=35.4437&longitude=139.6380"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            + "&timezone=Asia%2FTokyo&forecast_days=16"
        guard let url = URL(string: urlString) else { return nil }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return nil
            }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            var result: [String: Day] = [:]
            for (i, key) in decoded.daily.time.enumerated() {
                guard i < decoded.daily.weather_code.count,
                      i < decoded.daily.temperature_2m_max.count,
                      i < decoded.daily.temperature_2m_min.count else { continue }
                let rain = decoded.daily.precipitation_probability_max?[safe: i] ?? nil
                result[key] = Day(dateKey: key,
                                  code: decoded.daily.weather_code[i],
                                  tempMax: decoded.daily.temperature_2m_max[i],
                                  tempMin: decoded.daily.temperature_2m_min[i],
                                  rainPercent: rain ?? 0)
            }
            return result.isEmpty ? nil : result
        } catch {
            return nil
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
