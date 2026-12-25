import Foundation

/// Snapshot the main app writes into the shared App Group container so the
/// widgets can render without opening the SwiftData store.
///
/// Backward compatibility: every field added after v1 is optional with a
/// `nil` default, so a v1 payload (written by an older build) still decodes
/// — synthesized `Codable` uses `decodeIfPresent` for optionals — and a v2
/// payload still decodes in an older widget (unknown keys are ignored).
/// Widgets must therefore treat every optional as "may be absent" and also
/// validate dates against the entry date: the snapshot is only rewritten
/// when the app runs, so "today" fields can be stale after midnight.
struct SharedSnapshot: Codable {
    // MARK: v1 fields (unchanged)
    var monthPay: Double
    var monthHours: Double
    var monthShiftCount: Int
    var currencySymbol: String
    var todayShiftText: String?
    var todayShiftColorHex: String?
    var nextShiftText: String?
    var nextShiftColorHex: String?
    var updatedAt: Date

    // MARK: v2 — today's shift (structured, for Today / Lock Screen widgets)
    /// Workplace (or spot) name of today's first shift.
    var todayWorkplaceName: String? = nil
    var todayShiftStart: Date? = nil
    var todayShiftEnd: Date? = nil
    /// When to leave home: start − commute − buffer. `nil` until commute
    /// minutes are known (see `SnapshotRefresher.commuteMinutes`).
    var todayLeaveBy: Date? = nil
    /// Pay for today's shift alone.
    var todayShiftPay: Double? = nil

    // MARK: v2 — next upcoming shift (first shift starting after `updatedAt`)
    var nextWorkplaceName: String? = nil
    var nextShiftStart: Date? = nil
    var nextShiftEnd: Date? = nil
    var nextLeaveBy: Date? = nil

    // MARK: v2 — month goal + week hours
    /// Monthly pay goal (0 / nil = no goal set).
    var monthGoal: Double? = nil
    /// Paid hours in the current week (week start per app setting).
    var weekHours: Double? = nil
    /// Weekly limit the hours are measured against (28, or 40 in break mode).
    var weekLimitHours: Double? = nil

    // MARK: v2 — theme (widgets are always light, tinted by these)
    /// Theme accent fill, e.g. "#FFD21F" (sunshine).
    var themeAccentHex: String? = nil
    /// Readable-on-white step of the accent (text / progress bars).
    var themeAccentDarkHex: String? = nil
    /// Pale page wash behind the white widget card.
    var themePageHex: String? = nil
    /// Soft accent tint (chips / progress track).
    var themeAccentSoftHex: String? = nil

    // MARK: v3 — real-time train (Google Maps Directions, optional)
    /// e.g. "16:24 Yamanote Line from Ikebukuro" for today's shift.
    var todayTrainText: String? = nil
    var nextTrainText: String? = nil

    static let empty = SharedSnapshot(
        monthPay: 0, monthHours: 0, monthShiftCount: 0,
        currencySymbol: "¥", todayShiftText: nil, todayShiftColorHex: nil,
        nextShiftText: nil, nextShiftColorHex: nil, updatedAt: .distantPast
    )
}

enum SharedStore {
    static let appGroupID = "group.com.showrov.arubaito"
    private static let key = "widgetSnapshot.v1"

    static func save(_ snapshot: SharedSnapshot) {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    static func load() -> SharedSnapshot {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(SharedSnapshot.self, from: data)
        else { return .empty }
        return snapshot
    }
}
