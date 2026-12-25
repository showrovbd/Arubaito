import Foundation

/// Real-time transit via the Google Maps Directions API, using
/// Showrov's OWN API key (entered in Settings, stored in
/// UserDefaults — never shipped in the app, never sent anywhere
/// except to Google's Directions endpoint).
///
/// Flow: `refreshUpcoming` (app launch / foreground) fetches plans
/// for shifts in the next 7 days and caches them in UserDefaults.
/// The synchronous paths (ReminderManager scheduling, widget
/// snapshot, Today card) read the cache only, so scheduling never
/// blocks on the network. Without a key, or on any API error, the
/// cache simply has no plan and callers fall back to the
/// travel-minutes logic.
enum TransitService {

    static let apiKeyKey = "settings.googleMapsAPIKey"
    private static let cacheKey = "settings.transitCache.v1"

    static var apiKey: String {
        (UserDefaults.standard.string(forKey: apiKeyKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var hasKey: Bool { !apiKey.isEmpty }

    /// One computed commute for one shift. Pure values only.
    struct Plan: Codable, Equatable {
        var shiftID: String
        /// Shift start the plan was computed for (invalidates cache
        /// when the shift is edited).
        var shiftStart: Date
        var homeStation: String
        var workStation: String
        /// Leave home by this time (first departure − initial walk
        /// − buffer).
        var leaveBy: Date
        /// First train departure from the home station.
        var trainDeparture: Date
        /// e.g. "Yamanote Line" / headsign text.
        var lineName: String
        var departureStation: String
        var arrival: Date
        var fetchedAt: Date

        /// "Leave by 16:12 — catch 16:24 Yamanote Line from Ikebukuro"
        var summary: String {
            "Leave by \(TransitService.hhmm(leaveBy)) — catch "
                + "\(TransitService.hhmm(trainDeparture)) \(lineName) "
                + "from \(departureStation)"
        }
    }

    // MARK: - Cache (UserDefaults, JSON)

    static func cachedPlan(shiftID: UUID, shiftStart: Date) -> Plan? {
        guard hasKey,
              let plan = loadCache()[shiftID.uuidString],
              abs(plan.shiftStart.timeIntervalSince(shiftStart)) < 60
        else { return nil }
        return plan
    }

    private static func loadCache() -> [String: Plan] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cache = try? JSONDecoder().decode([String: Plan].self, from: data)
        else { return [:] }
        return cache
    }

    private static func saveCache(_ cache: [String: Plan]) {
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    // MARK: - Refresh (async, next 7 days)

    /// Fetch fresh plans for upcoming shifts (≤7 days, not paid
    /// leave, workplace + both stations set). Returns true when at
    /// least one plan was stored, so callers can reschedule
    /// reminders / rewrite the widget snapshot with real times.
    /// Throttled: plans fetched <30 min ago are kept as-is.
    @MainActor
    static func refreshUpcoming(shifts: [Shift]) async -> Bool {
        guard hasKey else { return false }
        let home = (UserDefaults.standard.string(
            forKey: ReminderManager.homeStationKey) ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard !home.isEmpty else { return false }
        let now = Date()
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        var cache = loadCache()
        // Drop stale entries (past shifts / edited starts).
        cache = cache.filter { $0.value.shiftStart > now.addingTimeInterval(-3600) }
        var changed = false

        // Extract plain values first; no model access after awaits.
        struct Job {
            let id: UUID, start: Date, workStation: String, buffer: Int
        }
        let jobs: [Job] = shifts.compactMap { shift in
            guard !shift.isPaidLeave, shift.start > now, shift.start <= horizon,
                  let workplace = shift.workplace else { return nil }
            let station = workplace.workStation
                .trimmingCharacters(in: .whitespaces)
            guard !station.isEmpty else { return nil }
            if let cached = cache[shift.id.uuidString],
               abs(cached.shiftStart.timeIntervalSince(shift.start)) < 60,
               cached.homeStation == home, cached.workStation == station,
               now.timeIntervalSince(cached.fetchedAt) < 30 * 60 {
                return nil // fresh enough
            }
            return Job(id: shift.id, start: shift.start,
                       workStation: station,
                       buffer: max(0, workplace.bufferMinutes))
        }

        for job in jobs {
            if let plan = await fetchPlan(
                shiftID: job.id, shiftStart: job.start,
                homeStation: home, workStation: job.workStation,
                bufferMinutes: job.buffer) {
                cache[job.id.uuidString] = plan
                changed = true
            }
            // On error keep any old cached plan; fallback logic
            // covers shifts with no plan at all.
        }
        if changed || !jobs.isEmpty { saveCache(cache) }
        return changed
    }

    // MARK: - Directions API

    private static func fetchPlan(shiftID: UUID, shiftStart: Date,
                                  homeStation: String, workStation: String,
                                  bufferMinutes: Int) async -> Plan? {
        var components = URLComponents(
            string: "https://maps.googleapis.com/maps/api/directions/json")!
        components.queryItems = [
            URLQueryItem(name: "origin", value: homeStation + " Station"),
            URLQueryItem(name: "destination", value: workStation + " Station"),
            URLQueryItem(name: "mode", value: "transit"),
            URLQueryItem(name: "arrival_time",
                         value: String(Int(shiftStart.timeIntervalSince1970))),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "region", value: "jp"),
            URLQueryItem(name: "key", value: apiKey),
        ]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return nil
            }
            let decoded = try JSONDecoder().decode(DirectionsResponse.self,
                                                   from: data)
            guard decoded.status == "OK",
                  let leg = decoded.routes.first?.legs.first,
                  let arrival = leg.arrivalTime?.date
            else { return nil }

            // First transit step = the train to catch; walking
            // steps before it are the walk to the station.
            var walkSeconds = 0
            for step in leg.steps {
                if step.travelMode == "TRANSIT",
                   let details = step.transitDetails,
                   let departure = details.departureTime?.date {
                    let line = details.line?.shortName
                        ?? details.line?.name
                        ?? details.headsign
                        ?? "train"
                    let leaveBy = departure.addingTimeInterval(
                        -Double(walkSeconds + bufferMinutes * 60))
                    return Plan(
                        shiftID: shiftID.uuidString,
                        shiftStart: shiftStart,
                        homeStation: homeStation,
                        workStation: workStation,
                        leaveBy: leaveBy,
                        trainDeparture: departure,
                        lineName: line,
                        departureStation: details.departureStop?.name
                            ?? homeStation,
                        arrival: arrival,
                        fetchedAt: Date())
                }
                walkSeconds += step.duration?.value ?? 0
            }
            return nil // walking-only route: fallback logic is fine
        } catch {
            return nil
        }
    }

    static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    // MARK: - Directions JSON (only the fields we use)

    private struct DirectionsResponse: Decodable {
        let status: String
        let routes: [Route]
        struct Route: Decodable { let legs: [Leg] }
        struct Leg: Decodable {
            let arrivalTime: TimeValue?
            let steps: [Step]
            enum CodingKeys: String, CodingKey {
                case arrivalTime = "arrival_time"
                case steps
            }
        }
        struct Step: Decodable {
            let travelMode: String
            let duration: DurationValue?
            let transitDetails: TransitDetails?
            enum CodingKeys: String, CodingKey {
                case travelMode = "travel_mode"
                case duration
                case transitDetails = "transit_details"
            }
        }
        struct DurationValue: Decodable { let value: Int }
        struct TimeValue: Decodable {
            let value: Int
            var date: Date { Date(timeIntervalSince1970: TimeInterval(value)) }
        }
        struct TransitDetails: Decodable {
            let departureTime: TimeValue?
            let departureStop: Stop?
            let headsign: String?
            let line: Line?
            enum CodingKeys: String, CodingKey {
                case departureTime = "departure_time"
                case departureStop = "departure_stop"
                case headsign, line
            }
        }
        struct Stop: Decodable { let name: String? }
        struct Line: Decodable {
            let name: String?
            let shortName: String?
            enum CodingKeys: String, CodingKey {
                case name
                case shortName = "short_name"
            }
        }
    }
}
