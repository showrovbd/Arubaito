import SwiftUI

/// Station text field with Google Maps-style suggestions (Places API
/// (New), same API key as real-time trains). Typing shows a dropdown
/// of matching stations/locations; tapping one fills the exact name.
/// Without an API key it is a plain field with a hint — free typing
/// always works either way.
///
/// Used for the home station (Settings) and each workplace's work
/// station (Workplaces editor), in the reference label-left /
/// value-pill-right row style.
struct StationAutocompleteField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    /// Shown under the field when no API key is set yet.
    var noKeyHint: String = L.t(
        "Add your Google Maps API key in Menu > Notifications for station suggestions.",
        "স্টেশনের সাজেশনের জন্য Menu > Notifications-এ Google Maps API key বসাও।")

    @FocusState private var isFocused: Bool
    @State private var suggestions: [PlacesAutocompleteService.Suggestion] = []
    @State private var sessionToken = UUID()
    /// Text as filled by tapping a suggestion — suppresses an
    /// immediate re-search for the just-chosen name.
    @State private var selectedText: String?
    @State private var isSearching = false
    /// Delayed hide task on blur so a tap on a suggestion always
    /// fires before the dropdown is removed.
    @State private var hideTask: Task<Void, Never>?
    /// Plain reason the last search produced nothing (Places API not
    /// enabled, bad key, quota…), shown under the field so the user
    /// can self-diagnose instead of guessing.
    @State private var statusMessage: String?
    @State private var statusIsError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                TextField(placeholder, text: $text)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isFocused)
                    .frame(maxWidth: 215)
                    .refValuePill()
            }
            // Do NOT gate on `isFocused` here: inside a SwiftUI Form,
            // tapping a suggestion resigns TextField focus BEFORE the
            // Button action fires. `hideTask` clears `suggestions`
            // after a short delay on blur instead.
            if !suggestions.isEmpty {
                suggestionList
            } else if isFocused, isSearching {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L.t("Searching stations…", "স্টেশন খুঁজছে…"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if isFocused, let statusMessage {
                Label(statusMessage,
                      systemImage: statusIsError
                        ? "exclamationmark.triangle.fill"
                        : "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(statusIsError ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !TransitService.hasKey {
                Label(noKeyHint, systemImage: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        // Focus is part of the id so tapping into a prefilled field
        // (text unchanged) still triggers a search.
        .task(id: "\(text)|\(isFocused)") { await search() }
        .onChange(of: text) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let selectedText, trimmed != selectedText {
                self.selectedText = nil
            }
        }
        .onChange(of: isFocused) { _, focused in
            hideTask?.cancel()
            hideTask = nil
            if focused {
                // New Places session per editing session.
                sessionToken = UUID()
            } else {
                // Wait briefly so a tap on a suggestion lands before
                // the dropdown disappears.
                hideTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled, !isFocused else { return }
                    suggestions = []
                    isSearching = false
                }
            }
        }
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                if index > 0 {
                    Divider().padding(.leading, 40)
                }
                Button {
                    select(suggestion)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "tram.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.accentDark)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let subtitle = suggestion.subtitle {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DS.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DS.hairline, lineWidth: 0.5)
        )
    }

    private func select(_ suggestion: PlacesAutocompleteService.Suggestion) {
        hideTask?.cancel()
        hideTask = nil
        TransitService.savePlaceID(suggestion.placeID, for: suggestion.title)
        selectedText = suggestion.title
        text = suggestion.title
        suggestions = []
        isSearching = false
        statusMessage = nil
        isFocused = false
        // Selection ends the Places session; next edit gets a new one.
        sessionToken = UUID()
        Haptics.selection()
    }

    /// Debounced (300 ms) suggestion fetch. `.task(id:)` cancels the
    /// previous run on every keystroke, so only the latest query
    /// reaches the network.
    private func search() async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFocused else { return }
        guard TransitService.hasKey else {
            suggestions = []
            isSearching = false
            statusMessage = nil
            return
        }
        guard query != selectedText else {
            suggestions = []
            isSearching = false
            statusMessage = nil
            return
        }
        guard query.count >= 2 else {
            suggestions = []
            isSearching = false
            statusMessage = query.isEmpty ? nil : L.t(
                "Type at least 2 letters for station suggestions.",
                "স্টেশন সাজেশনের জন্য কমপক্ষে ২টা অক্ষর টাইপ করো।")
            statusIsError = false
            return
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled, isFocused else { return }
        isSearching = true
        statusMessage = nil
        let result = await PlacesAutocompleteService.suggestions(
            for: query, sessionToken: sessionToken)
        guard !Task.isCancelled else { return }
        // Ignore stale answers if the text moved on meanwhile; the
        // newer search owns isSearching/status then.
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) == query
        else { return }
        isSearching = false
        switch result {
        case .success(let results):
            suggestions = results
            if results.isEmpty {
                statusMessage = L.t(
                    "No stations or locations found for \"\(query)\". Try another spelling.",
                    "\"\(query)\"-এর জন্য কোনো স্টেশন বা লোকেশন পাওয়া যায়নি। অন্য বানান চেষ্টা করো।")
                statusIsError = false
            } else {
                statusMessage = nil
            }
        case .failure(let error):
            suggestions = []
            // The no-key hint below the field already covers .noKey.
            statusMessage = error == .noKey ? nil : error.message
            statusIsError = true
        }
    }
}
