import Foundation

/// Station / location suggestions via the Google Places API (New),
/// using the same API key as the Routes API transit plans (entered
/// in Settings, stored in UserDefaults — never shipped in the app,
/// never sent anywhere except to Google's Places endpoint).
///
/// One session token per editing session (Places billing groups the
/// autocomplete calls of a session; the token is regenerated after a
/// selection). Without a key, or on any API error, this simply
/// returns no suggestions and the fields stay free-typing.
enum PlacesAutocompleteService {

    /// One suggestion row. Pure values only.
    struct Suggestion: Identifiable, Equatable {
        /// Place ID when Google provides one, else the full text.
        let id: String
        /// Main text, e.g. "Hinodechō Station" — what gets filled in.
        let title: String
        /// Secondary text, e.g. "Naka Ward, Yokohama, Kanagawa, Japan".
        let subtitle: String?
        /// Full prediction text (title + locality), for reference.
        let fullText: String
    }

    /// Station-first type filter, Google Maps style. If the API
    /// rejects a type name, the request is retried unfiltered so
    /// suggestions keep working.
    private static let primaryTypes = [
        "transit_station", "train_station", "subway_station",
        "locality", "sublocality",
    ]

    /// Fetch suggestions for `input` (caller debounces and enforces
    /// the minimum length). Returns [] without a key or on error.
    static func suggestions(for input: String,
                            sessionToken: UUID) async -> [Suggestion] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TransitService.hasKey, query.count >= 2 else { return [] }

        if let results = await fetch(query: query,
                                     sessionToken: sessionToken,
                                     types: primaryTypes) {
            return results
        }
        // Filtered request failed (e.g. a type name this project/API
        // version does not accept): retry once without the filter.
        return await fetch(query: query,
                           sessionToken: sessionToken,
                           types: nil) ?? []
    }

    /// nil = request failed (retryable); [] = no matches.
    private static func fetch(query: String,
                              sessionToken: UUID,
                              types: [String]?) async -> [Suggestion]? {
        guard let url = URL(
            string: "https://places.googleapis.com/v1/places:autocomplete")
        else { return nil }

        let body = AutocompleteRequest(
            input: query,
            languageCode: "en",
            regionCode: "jp",
            includedPrimaryTypes: types,
            sessionToken: sessionToken.uuidString)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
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
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return nil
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
                guard !title.isEmpty, seen.insert(title).inserted else { continue }
                let subtitle = prediction.structuredFormat?.secondaryText?.text?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                results.append(Suggestion(
                    id: prediction.placeId ?? full,
                    title: title,
                    subtitle: (subtitle?.isEmpty == false) ? subtitle : nil,
                    fullText: full.isEmpty ? title : full))
                if results.count >= 5 { break }
            }
            return results
        } catch {
            return nil
        }
    }

    // MARK: - Places API (New) JSON (only the fields we use)

    private struct AutocompleteRequest: Encodable {
        let input: String
        let languageCode: String
        let regionCode: String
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
