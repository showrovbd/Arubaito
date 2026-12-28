import Foundation

/// Exact-train commute via Yahoo! Transit (temporary provider,
/// no API key): one polite arrival-time search per upcoming shift
/// (type=4), parsing the page's __NEXT_DATA__ JSON. If Yahoo
/// changes its page, parsing fails silently and callers fall back
/// to travel-minutes reminders. Plans cache in UserDefaults;
/// synchronous paths read cache only.
enum TransitService {

    static let apiKeyKey = "settings.googleMapsAPIKey"
    /// JSON `LastFetch`, shown as the API status line in
    /// Menu -> Notifications. Public so the view can @AppStorage it
    /// and update live after a test.
    static let lastFetchKey = "settings.transitLastFetch"
    // v3: plans use arrivalTime = shiftStart - buffer, exact Place ID
    // waypoints, preferred full line names, and cache buffer/transfer fields.
    private static let cacheKey = "settings.transitCache.v5.yahoo.legs"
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
        /// Each train leg with transfer stations/times.
        var legs: [Leg]? = nil

        struct Leg: Codable, Equatable {
            var fromStation: String
            var lineName: String
            var headsign: String?
            var departure: Date
            var toStation: String
            var arrival: Date
            var text: String {
                "\(TransitService.hhmm(departure)) \(fromStation) \(lineName)"
                    + (headsign.map { " (\($0))" } ?? "")
                    + " → \(TransitService.hhmm(arrival)) \(toStation)"
            }
        }

        /// Full leg-by-leg route, e.g.
        /// "15:34 日ノ出町 京急本線 → 15:38 横浜 · transfer · 15:48 横浜 相鉄本線 → 15:57 和田町"
        var routeText: String {
            guard let legs, !legs.isEmpty else { return summary }
            return legs.map(\.text).joined(separator: " · transfer · ")
        }

        /// "Leave by 16:39 — catch 16:44 Keikyū Main Line from Hinodechō"
        var summary: String {
            var text = "Leave by \(TransitService.hhmm(leaveBy)) — catch "
                + "\(TransitService.hhmm(trainDeparture)) \(lineName) "
                + "from \(departureStation)"
            if let legs, legs.count > 1 {
                text += " · transfer at " + legs.dropFirst().map(\.fromStation).joined(separator: ", ")
                    + " → arrive \(TransitService.hhmm(arrival))"
            } else if let transfers = transferCount, transfers > 0 {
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
        // Test must never search in the past: if the next shift is
        // soon (or buffer pushes target back), use now + 2 hours.
        let earliest = Date().addingTimeInterval(2 * 3600)
        let testArrival = max(arrival, earliest.addingTimeInterval(Double(max(0, bufferMinutes) * 60)))
        return await fetchPlanResult(
            shiftID: UUID(), shiftStart: testArrival,
            homeStation: homeStation, workStation: workStation,
            bufferMinutes: bufferMinutes)
    }

    // MARK: - Cache (UserDefaults, JSON)

    static func cachedPlan(shiftID: UUID, shiftStart: Date,
                           workStation: String? = nil,
                           bufferMinutes: Int? = nil) -> Plan? {
        guard let plan = loadCache()[shiftID.uuidString],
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

    /// Yahoo! Transit arrival search (type=4 = 到着). Target
    /// arrival = shift start − buffer. Picks the latest departure
    /// arriving by the target. One request per shift; failures are
    /// silent for scheduling (fallback reminder) and plain in test.
    private static func fetchPlanResult(
        shiftID: UUID, shiftStart: Date,
        homeStation: String, workStation: String,
        bufferMinutes: Int
    ) async -> Result<Plan, TransitError> {
        func fail(_ error: TransitError) -> Result<Plan, TransitError> {
            recordFetch(success: false, messageEN: error.messageEN,
                        messageBN: error.messageBN)
            return .failure(error)
        }
        let safeBuffer = max(0, bufferMinutes)
        let target = shiftStart.addingTimeInterval(-Double(safeBuffer * 60))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: target)
        var comps = URLComponents()
        comps.scheme = "https"; comps.host = "transit.yahoo.co.jp"
        comps.path = "/search/result"
        comps.queryItems = [
            .init(name: "from", value: yahooStationName(homeStation)),
            .init(name: "to", value: yahooStationName(workStation)),
            .init(name: "y", value: "\(c.year ?? 2026)"),
            .init(name: "m", value: "\(c.month ?? 1)"),
            .init(name: "d", value: "\(c.day ?? 1)"),
            .init(name: "hh", value: "\(c.hour ?? 0)"),
            .init(name: "m1", value: "\((c.minute ?? 0) / 10)"),
            .init(name: "m2", value: "\((c.minute ?? 0) % 10)"),
            .init(name: "type", value: "4"), // arrival-time search
        ]
        guard let url = comps.url else { return fail(.network("bad URL")) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("ja", forHTTPHeaderField: "Accept-Language")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let html = String(data: data, encoding: .utf8),
                  let plan = parseYahoo(html: html, shiftID: shiftID,
                                        shiftStart: shiftStart,
                                        homeStation: homeStation,
                                        workStation: workStation,
                                        bufferMinutes: safeBuffer, target: target)
            else {
                return fail(status == 200 ? .noRoute
                            : .http(status: status, message: "Yahoo Transit"))
            }
            recordFetch(success: true,
                        messageEN: "OK — \(plan.routeText)",
                        messageBN: "ঠিক আছে — \(plan.routeText)")
            return .success(plan)
        } catch {
            return fail(.network(error.localizedDescription))
        }
    }

    /// "Hinodechō Station" / "Yokohama, Kanagawa" -> Yahoo-friendly
    /// bare name ("Hinodecho" / "Yokohama"); Japanese names pass.
    static func yahooStationName(_ name: String) -> String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = value.firstIndex(of: ",") {
            value = String(value[..<comma])
        }
        for suffix in [" Station", " station", " Sta.", " sta."] {
            if value.hasSuffix(suffix) { value = String(value.dropLast(suffix.count)) }
        }
        if let jp = StationDirectory.japaneseName(for: value) { return jp }
        let folded = (value.applyingTransform(.stripDiacritics, reverse: false) ?? value)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Yahoo resolves some English names to the wrong station
        // (Yokohama -> Hazawa-Yokohama-Kokudai). Map known ones.
        let known: [String: String] = [
            "yokohama": "横浜", "hinodecho": "日ノ出町",
            "wadamachi": "和田町", "hoshikawa": "星川",
            "tennocho": "天王町", "nishi-yokohama": "西横浜",
            "sakuragicho": "桜木町", "kannai": "関内",
            "shin-yokohama": "新横浜", "tsurumi": "鶴見",
            "kawasaki": "川崎", "shinagawa": "品川",
            "tokyo": "東京", "shibuya": "渋谷", "shinjuku": "新宿",
        ]
        return known[folded.lowercased()] ?? folded
    }

    private struct YahooPage: Decodable {
        struct Props: Decodable { let pageProps: PageProps }
        struct PageProps: Decodable { let naviSearchParam: Navi? }
        struct Navi: Decodable { let featureInfoList: [Feature]? }
        struct Feature: Decodable {
            let summaryInfo: Summary?
            let edgeInfoList: [Edge]?
        }
        struct Summary: Decodable {
            let departureTime: String?
            let arrivalTime: String?
            let transferCount: String?
            let calendarData: CalendarData?
        }
        struct CalendarData: Decodable {
            let startTime: String?
            let endTime: String?
        }
        struct Edge: Decodable {
            let stationName: String?
            let railName: String?
            let railNameExcludingDestination: String?
            let destination: String?
            let timeInfo: [TimeInfo]?
            struct TimeInfo: Decodable { let time: String?; let type: Int? }
        }
        let props: Props
    }

    private static func parseYahoo(html: String, shiftID: UUID,
                                   shiftStart: Date, homeStation: String,
                                   workStation: String, bufferMinutes: Int,
                                   target: Date) -> Plan? {
        guard let marker = html.range(of: "__NEXT_DATA__"),
              let open = html.range(of: ">", range: marker.upperBound..<html.endIndex),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let json = String(html[open.upperBound..<close.lowerBound]).data(using: .utf8),
              let page = try? JSONDecoder().decode(YahooPage.self, from: json),
              let features = page.props.pageProps.naviSearchParam?.featureInfoList,
              !features.isEmpty
        else { return nil }

        func stamp(_ value: String?) -> Date? {
            guard let value else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "Asia/Tokyo")
            f.dateFormat = "yyyyMMdd'T'HHmmss"
            return f.date(from: value)
        }
        // Latest departure that still arrives by the target.
        let candidates = features.compactMap { feature -> (YahooPage.Feature, Date, Date)? in
            guard let dep = stamp(feature.summaryInfo?.calendarData?.startTime),
                  let arr = stamp(feature.summaryInfo?.calendarData?.endTime)
            else { return nil }
            return (feature, dep, arr)
        }
        guard let best = candidates.filter({ $0.2 <= target.addingTimeInterval(59) })
            .max(by: { $0.1 < $1.1 }) ?? candidates.first
        else { return nil }
        let edges = best.0.edgeInfoList ?? []
        let first = edges.first
        // Legs: edge i departs its station (timeInfo type 1, or 3 at
        // origin) on its line, arrives at edge i+1 station (type 2,
        // or 3 at destination). Dates anchored to departure day.
        func legDate(_ hhmm: String?, near anchor: Date) -> Date? {
            guard let hhmm else { return nil }
            let parts = hhmm.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
            var c = cal.dateComponents([.year, .month, .day], from: anchor)
            c.hour = parts[0]; c.minute = parts[1]
            guard var date = cal.date(from: c) else { return nil }
            if date < anchor.addingTimeInterval(-6 * 3600) {
                date = date.addingTimeInterval(24 * 3600) // past midnight
            }
            return date
        }
        var legs: [Plan.Leg] = []
        if edges.count >= 2 {
            for i in 0..<(edges.count - 1) {
                let e = edges[i], next = edges[i + 1]
                let depText = e.timeInfo?.first { $0.type == 1 }?.time
                    ?? e.timeInfo?.first?.time
                let arrText = next.timeInfo?.first { $0.type == 2 }?.time
                    ?? next.timeInfo?.last?.time
                guard let dep = legDate(depText, near: best.1),
                      let arr = legDate(arrText, near: dep) else { continue }
                legs.append(Plan.Leg(
                    fromStation: e.stationName ?? homeStation,
                    lineName: e.railNameExcludingDestination ?? e.railName ?? "train",
                    headsign: e.destination, departure: dep,
                    toStation: next.stationName ?? workStation, arrival: arr))
            }
        }
        let line = first?.railNameExcludingDestination ?? first?.railName ?? "train"
        return Plan(
            shiftID: shiftID.uuidString, shiftStart: shiftStart,
            homeStation: homeStation, workStation: workStation,
            // 5-min station cushion; walk time is in travel fallback.
            leaveBy: best.1.addingTimeInterval(-5 * 60),
            trainDeparture: best.1, lineName: line,
            departureStation: first?.stationName ?? homeStation,
            arrival: best.2, fetchedAt: Date(), encodedPolyline: nil,
            bufferMinutes: bufferMinutes,
            transferCount: Int(best.0.summaryInfo?.transferCount ?? ""),
            headsign: first?.destination,
            legs: legs.isEmpty ? nil : legs)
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
