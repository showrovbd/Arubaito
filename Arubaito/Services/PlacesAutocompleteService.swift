import Foundation

/// Station / location suggestions via the Google Places API (New),
/// using the same API key as the Routes API transit plans (entered
/// in Settings, stored in UserDefaults — never shipped in the app,
/// never sent anywhere except to Google's Places endpoint).
///
/// One session token per editing session (Places billing groups the
/// autocomplete calls of a session; the token is regenerated after a
/// selection). Failures are returned as a plain reason so the field
/// can show WHY there are no suggestions (Places API (New) not
/// enabled is the usual one) instead of silently showing nothing.
enum PlacesAutocompleteService {

    /// One suggestion row. Pure values only.
    struct Suggestion: Identifiable, Equatable {
        /// Place ID when Google provides one, else the full text.
        let id: String
        /// Actual Google Place ID (nil when absent), used for exact
        /// Routes API waypoints without ambiguous geocoding.
        let placeID: String?
        /// Main text, e.g. "Hinodechō Station" — what gets filled in.
        let title: String
        /// Secondary text, e.g. "Naka Ward, Yokohama, Kanagawa, Japan".
        let subtitle: String?
        /// Full prediction text (title + locality), for reference.
        let fullText: String
    }

    /// Why a Places call failed, in plain words for the status line
    /// under the field (English / Bangla).
    enum PlacesError: Error, Equatable {
        case noKey
        case apiNotEnabled
        case invalidKey
        case quotaExceeded
        case network(String)
        case http(status: Int, message: String)

        var messageEN: String {
            switch self {
            case .noKey:
                return "No API key yet — add it in Menu > Notifications for station suggestions."
            case .apiNotEnabled:
                return "Places API (New) is not enabled in your Google Cloud project. Enable \"Places API (New)\" (same key as Routes API), wait a minute, then type again."
            case .invalidKey:
                return "Google rejected the API key for Places. Check the key is copied fully and its API restrictions include Places API (New)."
            case .quotaExceeded:
                return "Google Places quota exceeded for now. Check usage/billing in Google Cloud, or try again later."
            case .network(let detail):
                return "Network problem: \(detail)"
            case .http(let status, let message):
                return "Google Places error \(status): \(message)"
            }
        }

        var messageBN: String {
            switch self {
            case .noKey:
                return "এখনো API key বসানো হয়নি — স্টেশন সাজেশনের জন্য Menu > Notifications-এ key বসাও।"
            case .apiNotEnabled:
                return "Google Cloud project-এ Places API (New) চালু করা হয়নি। \"Places API (New)\" চালু করো (Routes API-র একই key), এক মিনিট অপেক্ষা করে আবার টাইপ করো।"
            case .invalidKey:
                return "Google Places-এর জন্য key-টা নিচ্ছে না। পুরো key ঠিকমতো কপি হয়েছে কিনা আর key-র API restriction-এ Places API (New) আছে কিনা দেখো।"
            case .quotaExceeded:
                return "Google Places-এর quota শেষ আপাতত। Google Cloud-এ usage/billing দেখো, বা পরে আবার চেষ্টা করো।"
            case .network(let detail):
                return "নেটওয়ার্কের সমস্যা: \(detail)"
            case .http(let status, let message):
                return "Google Places error \(status): \(message)"
            }
        }

        var message: String { L.t(messageEN, messageBN) }
    }

    /// Station-first type filter, Google Maps style. All five are
    /// Table A primary types for Autocomplete (New); if the API
    /// still rejects the filter (400), the request is retried
    /// unfiltered so suggestions keep working.
    private static let primaryTypes = [
        "transit_station", "train_station", "subway_station",
        "light_rail_station", "locality",
    ]

    /// Fetch suggestions for `input` (caller debounces and enforces
    /// the minimum length). Empty success = no matches.
    static func suggestions(
        for input: String, sessionToken: UUID
    ) async -> Result<[Suggestion], PlacesError> {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TransitService.hasKey else { return .failure(.noKey) }
        guard query.count >= 2 else { return .success([]) }

        let filtered = await fetch(query: query,
                                   sessionToken: sessionToken,
                                   types: primaryTypes)
        guard !Task.isCancelled else { return .success([]) }
        switch filtered {
        case .success(let items) where !items.isEmpty:
            return filtered
        case .success:
            // Primary-type filter only checks a place's main type, so
            // stations/areas/locations tagged as sublocality, bus_station,
            // establishment, etc. can come back empty. Retry once unfiltered.
            return await fetch(query: query,
                               sessionToken: sessionToken,
                               types: nil)
        case .failure(.http(let status, _)) where status == 400:
            // Type filter rejected: retry once without it.
            return await fetch(query: query,
                               sessionToken: sessionToken,
                               types: nil)
        case .failure:
            // Disabled API / bad key / quota / network: surface it,
            // retrying unfiltered would fail the same way.
            return filtered
        }
    }

    private static func fetch(
        query: String, sessionToken: UUID, types: [String]?
    ) async -> Result<[Suggestion], PlacesError> {
        guard let url = URL(
            string: "https://places.googleapis.com/v1/places:autocomplete")
        else { return .failure(.network("bad URL")) }

        let body = AutocompleteRequest(
            input: query,
            languageCode: "en",
            regionCode: "jp",
            includedRegionCodes: ["jp"],
            includedPrimaryTypes: types,
            sessionToken: sessionToken.uuidString)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(TransitService.apiKey,
                         forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(
            "suggestions.placePrediction.placeId,"
                + "suggestions.placePrediction.text,"
                + "suggestions.placePrediction.structuredFormat",
            forHTTPHeaderField: "X-Goog-FieldMask")
        do {
            request.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200 else {
                return .failure(googleError(statusCode: statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(
                AutocompleteResponse.self, from: data)
            var seen = Set<String>()
            var results: [Suggestion] = []
            for suggestion in decoded.suggestions ?? [] {
                guard let prediction = suggestion.placePrediction else { continue }
                let full = prediction.text?.text?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let main = prediction.structuredFormat?.mainText?.text?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = main.isEmpty ? full : main
                guard !title.isEmpty else { continue }
                let subtitle = prediction.structuredFormat?.secondaryText?.text?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSubtitle = (subtitle?.isEmpty == false) ? subtitle : nil
                let dedupeKey = "\(title)|\(cleanSubtitle ?? "")"
                guard seen.insert(dedupeKey).inserted else { continue }
                let rawPlaceID = prediction.placeId?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let placeID = (rawPlaceID?.isEmpty == false) ? rawPlaceID : nil
                results.append(Suggestion(
                    id: placeID ?? full,
                    placeID: placeID,
                    title: title,
                    subtitle: cleanSubtitle,
                    fullText: full.isEmpty ? title : full))
                if results.count >= 5 { break }
            }
            return .success(results)
        } catch is CancellationError {
            return .success([])
        } catch let error as URLError where error.code == .cancelled {
            return .success([])
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    /// Map a Google error body to a plain reason, same shape as the
    /// Routes API errors TransitService parses.
    private static func googleError(statusCode: Int,
                                    data: Data) -> PlacesError {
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

    // MARK: - Places API (New) JSON (only the fields we use)

    private struct AutocompleteRequest: Encodable {
        let input: String
        let languageCode: String
        let regionCode: String
        let includedRegionCodes: [String]
        let includedPrimaryTypes: [String]?
        let sessionToken: String
    }

    private struct AutocompleteResponse: Decodable {
        let suggestions: [SuggestionItem]?
        struct SuggestionItem: Decodable {
            let placePrediction: PlacePrediction?
        }
        struct PlacePrediction: Decodable {
            let placeId: String?
            let text: FormattedText?
            let structuredFormat: StructuredFormat?
        }
        struct StructuredFormat: Decodable {
            let mainText: FormattedText?
            let secondaryText: FormattedText?
        }
        struct FormattedText: Decodable {
            let text: String?
        }
    }
}
