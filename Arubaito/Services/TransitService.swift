import Foundation

/// Real-time transit via the Google Routes API, using
/// Showrov's OWN API key (entered in Settings, stored in
/// UserDefaults — never shipped in the app, never sent anywhere
/// except to Google's Routes endpoint).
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
    // v2: plans gained the route polyline for the map card; bumping
    // the key refetches plans once instead of showing map-less ones.
    private static let cacheKey = "settings.transitCache.v2"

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
        /// Google-encoded route polyline for the map card, when the
        /// Routes API returned one. Optional so older cached plans
        /// still decode.
        var encodedPolyline: String? = nil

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

    // MARK: - Routes API

    private static func fetchPlan(shiftID: UUID, shiftStart: Date,
                                  homeStation: String, workStation: String,
                                  bufferMinutes: Int) async -> Plan? {
        guard let url = URL(
            string: "https://routes.googleapis.com/directions/v2:computeRoutes")
        else { return nil }

        let arrivalFormatter = ISO8601DateFormatter()
        arrivalFormatter.formatOptions = [.withInternetDateTime]
        let body = RoutesRequest(
            origin: .init(address: Self.stationAddress(homeStation)),
            destination: .init(address: Self.stationAddress(workStation)),
            travelMode: "TRANSIT",
            arrivalTime: arrivalFormatter.string(from: shiftStart),
            languageCode: "en",
            regionCode: "jp")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(
            "routes.legs.steps.travelMode,"
                + "routes.legs.steps.staticDuration,"
                + "routes.legs.steps.transitDetails,"
                + "routes.polyline.encodedPolyline",
            forHTTPHeaderField: "X-Goog-FieldMask")
        do {
            request.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return nil
            }
            let decoded = try JSONDecoder().decode(RoutesResponse.self, from: data)
            guard let route = decoded.routes?.first,
                  let steps = route.legs?.first?.steps,
                  !steps.isEmpty
            else { return nil }
            let encodedPolyline = route.polyline?.encodedPolyline

            // First transit step = the train to catch; walking
            // steps before it are the walk to the station. Routes
            // API legs have no start/end timestamps, so destination
            // arrival is the last transit arrival plus any walking
            // steps after it.
            var walkSecondsBeforeFirstTrain = 0.0
            var firstTrain: (departure: Date, line: String, station: String)?
            var lastTransitArrival: Date?
            var walkSecondsAfterLastTrain = 0.0

            for step in steps {
                if step.travelMode == "TRANSIT",
                   let details = step.transitDetails,
                   let stopDetails = details.stopDetails,
                   let departure = parseTimestamp(stopDetails.departureTime),
                   let stepArrival = parseTimestamp(stopDetails.arrivalTime) {
                    if firstTrain == nil {
                        let line = [details.transitLine?.nameShort,
                                    details.transitLine?.name,
                                    details.headsign]
                            .compactMap { $0?.trimmingCharacters(
                                in: .whitespacesAndNewlines) }
                            .first { !$0.isEmpty } ?? "train"
                        firstTrain = (
                            departure: departure,
                            line: line,
                            station: stopDetails.departureStop?.name
                                ?? homeStation)
                    }
                    lastTransitArrival = stepArrival
                    walkSecondsAfterLastTrain = 0
                } else if firstTrain == nil {
                    walkSecondsBeforeFirstTrain += parseDuration(step.staticDuration)
                } else if lastTransitArrival != nil {
                    walkSecondsAfterLastTrain += parseDuration(step.staticDuration)
                }
            }

            guard let firstTrain, let lastTransitArrival else {
                return nil // walking-only route: fallback logic is fine
            }
            let leaveBy = firstTrain.departure.addingTimeInterval(
                -(walkSecondsBeforeFirstTrain + Double(bufferMinutes * 60)))
            return Plan(
                shiftID: shiftID.uuidString,
                shiftStart: shiftStart,
                homeStation: homeStation,
                workStation: workStation,
                leaveBy: leaveBy,
                trainDeparture: firstTrain.departure,
                lineName: firstTrain.line,
                departureStation: firstTrain.station,
                arrival: lastTransitArrival.addingTimeInterval(
                    walkSecondsAfterLastTrain),
                fetchedAt: Date(),
                encodedPolyline: encodedPolyline)
        } catch {
            return nil
        }
    }

    /// Address for the Routes API. Autocomplete fills exact names
    /// like "Hinodechō Station", so only append "Station" to bare
    /// names typed by hand ("Hinodecho").
    static func stationAddress(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("station") || trimmed.contains("駅") {
            return trimmed
        }
        return trimmed + " Station"
    }

    private static func parseTimestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    /// Routes API durations are protobuf strings such as "180s"
    /// or "3.5s".
    private static func parseDuration(_ value: String?) -> Double {
        guard let value, value.hasSuffix("s") else { return 0 }
        return Double(value.dropLast()) ?? 0
    }

    static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    // MARK: - Routes API JSON (only the fields we use)

    private struct RoutesRequest: Encodable {
        struct Waypoint: Encodable { let address: String }
        let origin: Waypoint
        let destination: Waypoint
        let travelMode: String
        let arrivalTime: String
        let languageCode: String
        let regionCode: String
    }

    private struct RoutesResponse: Decodable {
        let routes: [Route]?
        struct Route: Decodable {
            let legs: [Leg]?
            let polyline: Polyline?
        }
        struct Polyline: Decodable { let encodedPolyline: String? }
        struct Leg: Decodable { let steps: [Step]? }
        struct Step: Decodable {
            let travelMode: String?
            let staticDuration: String?
            let transitDetails: TransitDetails?
        }
        struct TransitDetails: Decodable {
            let stopDetails: StopDetails?
            let headsign: String?
            let transitLine: TransitLine?
        }
        struct StopDetails: Decodable {
            let arrivalStop: Stop?
            let arrivalTime: String?
            let departureStop: Stop?
            let departureTime: String?
        }
        struct Stop: Decodable { let name: String? }
        struct TransitLine: Decodable {
            let name: String?
            let nameShort: String?
        }
    }
}
