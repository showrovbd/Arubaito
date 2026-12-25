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
    /// JSON `LastFetch`, shown as the API status line in
    /// Menu -> Notifications. Public so the view can @AppStorage it
    /// and update live after a test.
    static let lastFetchKey = "settings.transitLastFetch"
    // v3: plans use arrivalTime = shiftStart - buffer, exact Place ID
    // waypoints, preferred full line names, and cache buffer/transfer fields.
    private static let cacheKey = "settings.transitCache.v3"
    private static let stationPlaceIDsKey = "settings.stationPlaceIDs"

    static var apiKey: String {
        (UserDefaults.standard.string(forKey: apiKeyKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var hasKey: Bool { !apiKey.isEmpty }

    static var homeStation: String {
        (UserDefaults.standard.string(forKey: ReminderManager.homeStationKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Place IDs (saved from Places Autocomplete)

    static func savePlaceID(_ placeID: String?, for station: String) {
        let name = station.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let id = placeID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return }
        var map = (UserDefaults.standard.dictionary(forKey: stationPlaceIDsKey)
                   as? [String: String]) ?? [:]
        map[name] = id
        UserDefaults.standard.set(map, forKey: stationPlaceIDsKey)
    }

    static func placeID(for station: String) -> String? {
        let name = station.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let map = UserDefaults.standard.dictionary(forKey: stationPlaceIDsKey)
                as? [String: String]
        else { return nil }
        return map[name]
    }

    /// One computed commute for one shift. Pure values only.
    struct Plan: Codable, Equatable {
        var shiftID: String
        /// Shift start the plan was computed for (invalidates cache
        /// when the shift is edited).
        var shiftStart: Date
        var homeStation: String
        var workStation: String
        /// Leave home by this time (first departure − initial walk,
        /// or a 5-min station cushion when origin is the station itself).
        var leaveBy: Date
        /// First train departure from the home station.
        var trainDeparture: Date
        /// e.g. "Keikyū Main Line" / "Yamanote Line".
        var lineName: String
        var departureStation: String
        var arrival: Date
        var fetchedAt: Date
        /// Google-encoded route polyline for the map card, when the
        /// Routes API returned one. Optional so older cached plans
        /// still decode.
        var encodedPolyline: String? = nil
        /// Buffer minutes used when computing this plan (invalidates
        /// cache when workplace buffer changes).
        var bufferMinutes: Int? = nil
        /// Number of transit transfers (0 = direct).
        var transferCount: Int? = nil
        /// Direction/headsign of the first train, when provided.
        var headsign: String? = nil

        /// "Leave by 16:39 — catch 16:44 Keikyū Main Line from Hinodechō"
        var summary: String {
            var text = "Leave by \(TransitService.hhmm(leaveBy)) — catch "
                + "\(TransitService.hhmm(trainDeparture)) \(lineName) "
                + "from \(departureStation)"
            if let transfers = transferCount, transfers > 0 {
                text += transfers == 1 ? " (1 transfer)" : " (\(transfers) transfers)"
            }
            return text
        }
    }

    // MARK: - Last fetch status + errors (for the test tools)

    /// Result of the most recent Routes API call, success or
    /// failure, so Settings can show whether real-time trains are
    /// actually working instead of failing silently.
    struct LastFetch: Codable, Equatable {
        var date: Date
        var success: Bool
        var messageEN: String
        var messageBN: String
        var message: String { L.t(messageEN, messageBN) }
    }

    static var lastFetch: LastFetch? {
        guard let data = UserDefaults.standard.data(forKey: lastFetchKey)
        else { return nil }
        return try? JSONDecoder().decode(LastFetch.self, from: data)
    }

    private static func recordFetch(success: Bool,
                                    messageEN: String, messageBN: String) {
        let status = LastFetch(date: Date(), success: success,
                               messageEN: messageEN, messageBN: messageBN)
        if let data = try? JSONEncoder().encode(status) {
            UserDefaults.standard.set(data, forKey: lastFetchKey)
        }
    }

    /// Why a Routes API call failed, in plain words for the test
    /// result line (English / Bangla).
    enum TransitError: Error, Equatable {
        case noKey
        case apiNotEnabled
        case invalidKey
        case quotaExceeded
        case noRoute
        case network(String)
        case http(status: Int, message: String)

        var messageEN: String {
            switch self {
            case .noKey:
                return "No API key yet — paste your Google Maps API key above."
            case .apiNotEnabled:
                return "Routes API is not enabled in your Google Cloud project. Enable Routes API (and Places API (New) for station suggestions), wait a minute, then test again."
            case .invalidKey:
                return "Google rejected the API key. Check the key was copied fully and that its restrictions allow the Routes API."
            case .quotaExceeded:
                return "Google quota exceeded for now. Check usage/billing in Google Cloud, or test again later."
            case .noRoute:
                return "No train route found between these stations for that time. Check both station names."
            case .network(let detail):
                return "Network problem: \(detail)"
            case .http(let status, let message):
                return "Google error \(status): \(message)"
            }
        }

        var messageBN: String {
            switch self {
            case .noKey:
                return "এখনো API key বসানো হয়নি — উপরে Google Maps API key বসাও।"
            case .apiNotEnabled:
                return "Google Cloud project-এ Routes API চালু করা হয়নি। Routes API চালু করো (স্টেশন সাজেশনের জন্য Places API (New)-ও), এক মিনিট অপেক্ষা করে আবার টেস্ট করো।"
            case .invalidKey:
                return "Google key-টা নিচ্ছে না। পুরো key ঠিকমতো কপি হয়েছে কিনা আর key-র restriction-এ Routes API আছে কিনা দেখো।"
            case .quotaExceeded:
                return "Google-এর quota শেষ আপাতত। Google Cloud-এ usage/billing দেখো, বা পরে আবার টেস্ট করো।"
            case .noRoute:
                return "এই সময়ে দুই স্টেশনের মধ্যে ট্রেনের রুট পাওয়া যায়নি। দুটো স্টেশনের নাম ঠিক আছে কিনা দেখো।"
            case .network(let detail):
                return "নেটওয়ার্কের সমস্যা: \(detail)"
            case .http(let status, let message):
                return "Google error \(status): \(message)"
            }
        }

        var message: String { L.t(messageEN, messageBN) }
    }

    /// One-off route check for the "Test train alert" button:
    /// calls the Routes API now and reports the exact train or the
    /// plain reason it failed. Does not touch the plan cache.
    static func testRoute(homeStation: String, workStation: String,
                          arrival: Date,
                          bufferMinutes: Int) async -> Result<Plan, TransitError> {
        guard hasKey else {
            recordFetch(success: false,
                        messageEN: TransitError.noKey.messageEN,
                        messageBN: TransitError.noKey.messageBN)
            return .failure(.noKey)
        }
        return await fetchPlanResult(
            shiftID: UUID(), shiftStart: arrival,
            homeStation: homeStation, workStation: workStation,
            bufferMinutes: bufferMinutes)
    }

    // MARK: - Cache (UserDefaults, JSON)

    static func cachedPlan(shiftID: UUID, shiftStart: Date,
                           workStation: String? = nil,
                           bufferMinutes: Int? = nil) -> Plan? {
        guard hasKey,
              let plan = loadCache()[shiftID.uuidString],
              abs(plan.shiftStart.timeIntervalSince(shiftStart)) < 60
        else { return nil }
        let currentHome = homeStation
        guard !currentHome.isEmpty, plan.homeStation == currentHome else {
            return nil
        }
        if let workStation {
            let trimmedWork = workStation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedWork.isEmpty, plan.workStation == trimmedWork else {
                return nil
            }
        }
        if let bufferMinutes, let cachedBuffer = plan.bufferMinutes,
           cachedBuffer != max(0, bufferMinutes) {
            return nil
        }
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
    /// least one plan was stored or stale cache entries were pruned,
    /// so callers can reschedule reminders / rewrite the widget snapshot.
    /// Throttled: matching plans fetched <30 min ago are kept as-is.
    @MainActor
    static func refreshUpcoming(shifts: [Shift]) async -> Bool {
        guard hasKey else { return false }
        let home = homeStation
        guard !home.isEmpty else { return false }
        let now = Date()
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        var cache = loadCache()
        let originalCount = cache.count
        let activeIDs = Set(shifts.map { $0.id.uuidString })
        // Drop stale entries (past shifts / deleted shifts).
        cache = cache.filter {
            $0.value.shiftStart > now.addingTimeInterval(-3600)
                && activeIDs.contains($0.key)
        }
        var changed = cache.count != originalCount

        // Extract plain values first; no model access after awaits.
        struct Job {
            let id: UUID, start: Date, workStation: String, buffer: Int
        }
        let jobs: [Job] = shifts.compactMap { shift in
            guard !shift.isPaidLeave, shift.start > now, shift.start <= horizon,
                  let workplace = shift.workplace else { return nil }
            let station = workplace.workStation
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !station.isEmpty else { return nil }
            let buffer = max(0, workplace.bufferMinutes)
            if let cached = cache[shift.id.uuidString],
               abs(cached.shiftStart.timeIntervalSince(shift.start)) < 60,
               cached.homeStation == home,
               cached.workStation == station,
               cached.bufferMinutes == buffer,
               now.timeIntervalSince(cached.fetchedAt) < 30 * 60 {
                return nil // fresh enough
            }
            return Job(id: shift.id, start: shift.start,
                       workStation: station,
                       buffer: buffer)
        }

        for job in jobs {
            if let plan = await fetchPlan(
                shiftID: job.id, shiftStart: job.start,
                homeStation: home, workStation: job.workStation,
                bufferMinutes: job.buffer) {
                cache[job.id.uuidString] = plan
                changed = true
            }
            // On error keep any old matching cached plan; fallback logic
            // covers shifts with no plan at all.
        }
        if changed { saveCache(cache) }
        return changed
    }

    // MARK: - Routes API

    private static let isoPlainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func fetchPlan(shiftID: UUID, shiftStart: Date,
                                  homeStation: String, workStation: String,
                                  bufferMinutes: Int) async -> Plan? {
        try? await fetchPlanResult(
            shiftID: shiftID, shiftStart: shiftStart,
            homeStation: homeStation, workStation: workStation,
            bufferMinutes: bufferMinutes).get()
    }

    /// Same call as `fetchPlan`, but keeps the failure reason and
    /// records it as the last-fetch status either way.
    private static func fetchPlanResult(
        shiftID: UUID, shiftStart: Date,
        homeStation: String, workStation: String,
        bufferMinutes: Int
    ) async -> Result<Plan, TransitError> {
        func fail(_ error: TransitError) -> Result<Plan, TransitError> {
            recordFetch(success: false,
                        messageEN: error.messageEN,
                        messageBN: error.messageBN)
            return .failure(error)
        }
        guard let url = URL(
            string: "https://routes.googleapis.com/directions/v2:computeRoutes")
        else { return fail(.network("bad URL")) }

        let safeBuffer = max(0, bufferMinutes)
        // Ask Google for a train that arrives `safeBuffer` minutes BEFORE
        // the shift starts so the user actually reaches work on time
        // (instead of arriving at 16:59 for a 17:00 shift).
        let targetArrival = shiftStart.addingTimeInterval(-Double(safeBuffer * 60))
        let body = RoutesRequest(
            origin: Self.waypoint(for: homeStation),
            destination: Self.waypoint(for: workStation),
            travelMode: "TRANSIT",
            arrivalTime: isoPlainFormatter.string(from: targetArrival),
            languageCode: "en",
            regionCode: "jp")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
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
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200 else {
                return fail(googleError(statusCode: statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(RoutesResponse.self, from: data)
            guard let route = decoded.routes?.first,
                  let steps = route.legs?.first?.steps,
                  !steps.isEmpty
            else { return fail(.noRoute) }
            let encodedPolyline = route.polyline?.encodedPolyline

            // First transit step = the train to catch; walking
            // steps before it are the walk to the station. Routes
            // API legs have no start/end timestamps, so destination
            // arrival is the last transit arrival plus any walking
            // steps after it.
            var walkSecondsBeforeFirstTrain = 0.0
            var firstTrain: (departure: Date, line: String, station: String, headsign: String?)?
            var transitStepCount = 0
            var lastTransitArrival: Date?
            var walkSecondsAfterLastTrain = 0.0

            for step in steps {
                if step.travelMode == "TRANSIT",
                   let details = step.transitDetails,
                   let stopDetails = details.stopDetails,
                   let departure = parseTimestamp(stopDetails.departureTime),
                   let stepArrival = parseTimestamp(stopDetails.arrivalTime) {
                    transitStepCount += 1
                    if firstTrain == nil {
                        // In Japan `nameShort` is often a code like "KK" or "JY";
                        // prefer the readable full line `name` first.
                        let cleanHeadsign = details.headsign?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let line = [details.transitLine?.name,
                                    details.transitLine?.nameShort,
                                    cleanHeadsign]
                            .compactMap { $0?.trimmingCharacters(
                                in: .whitespacesAndNewlines) }
                            .first { !$0.isEmpty } ?? "train"
                        firstTrain = (
                            departure: departure,
                            line: line,
                            station: stopDetails.departureStop?.name
                                ?? homeStation,
                            headsign: (cleanHeadsign?.isEmpty == false && cleanHeadsign != line)
                                ? cleanHeadsign : nil)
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
                // Walking-only route: no train to catch.
                return fail(.noRoute)
            }
            // When origin is the station itself, Google returns 0s walk;
            // keep a 5-min gate/platform cushion so leaveBy never equals
            // the train departure minute.
            let walkBefore = walkSecondsBeforeFirstTrain >= 60
                ? walkSecondsBeforeFirstTrain : Double(5 * 60)
            let leaveBy = firstTrain.departure.addingTimeInterval(-walkBefore)
            let plan = Plan(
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
                encodedPolyline: encodedPolyline,
                bufferMinutes: safeBuffer,
                transferCount: max(0, transitStepCount - 1),
                headsign: firstTrain.headsign)
            recordFetch(
                success: true,
                messageEN: "OK — \(plan.summary), arrive \(hhmm(plan.arrival))",
                messageBN: "ঠিক আছে — \(plan.summary), পৌঁছাবে \(hhmm(plan.arrival))")
            return .success(plan)
        } catch let error as URLError {
            return fail(.network(error.localizedDescription))
        } catch {
            return fail(.network(error.localizedDescription))
        }
    }

    private static func waypoint(for station: String) -> RoutesRequest.Waypoint {
        if let id = placeID(for: station) {
            return RoutesRequest.Waypoint(placeId: id, address: nil)
        }
        return RoutesRequest.Waypoint(placeId: nil, address: Self.stationAddress(station))
    }

    /// Map a Google error body to a plain reason. Routes API errors
    /// look like {"error": {"code": 403, "message": "...",
    /// "status": "PERMISSION_DENIED", "details": [{"reason":
    /// "SERVICE_DISABLED" / "API_KEY_INVALID", ...}]}}.
    private static func googleError(statusCode: Int, data: Data) -> TransitError {
        let decoded = try? JSONDecoder().decode(GoogleErrorResponse.self,
                                                from: data)
        let message = decoded?.error?.message ?? ""
        let status = decoded?.error?.status ?? ""
        let reasons = (decoded?.error?.details ?? [])
            .compactMap { $0.reason }
        let lower = message.lowercased()
        if statusCode == 429 || status == "RESOURCE_EXHAUSTED"
            || lower.contains("quota") {
            return .quotaExceeded
        }
        if reasons.contains("API_KEY_INVALID")
            || lower.contains("api key not valid")
            || lower.contains("api_key_invalid") {
            return .invalidKey
        }
        if reasons.contains("SERVICE_DISABLED")
            || lower.contains("has not been used")
            || lower.contains("is disabled")
            || lower.contains("not enabled") {
            return .apiNotEnabled
        }
        if statusCode == 401 || statusCode == 403 {
            // Key restrictions (API/IP/app) also land here.
            return .invalidKey
        }
        return .http(status: statusCode,
                     message: message.isEmpty ? "unknown error" : message)
    }

    private struct GoogleErrorResponse: Decodable {
        struct Body: Decodable {
            let code: Int?
            let message: String?
            let status: String?
            let details: [Detail]?
        }
        struct Detail: Decodable { let reason: String? }
        let error: Body?
    }

    /// Address fallback for the Routes API (and Google Maps URL).
    /// Autocomplete fills exact names like "Hinodechō Station" or
    /// "Yokohama, Kanagawa, Japan", so only append "Station" to bare
    /// names typed by hand ("Hinodecho").
    static func stationAddress(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let lower = trimmed.lowercased()
        let alreadyQualified = lower.contains("station")
            || lower.contains("sta.")
            || trimmed.contains("駅")
            || trimmed.contains(",")
            || lower.contains("japan")
            || lower.contains("ward")
            || lower.contains("city")
            || lower.contains("prefecture")
            || lower.contains("airport")
            || lower.contains("terminal")
        if alreadyQualified {
            return trimmed
        }
        return trimmed + " Station"
    }

    private static func parseTimestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        return isoFractionalFormatter.date(from: value)
            ?? isoPlainFormatter.date(from: value)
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
        struct Waypoint: Encodable {
            let placeId: String?
            let address: String?
        }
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
