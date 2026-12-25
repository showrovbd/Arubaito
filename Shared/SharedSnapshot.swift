import Foundation

/// Snapshot the main app writes into the shared App Group container so the
/// widget can render without opening the SwiftData store.
struct SharedSnapshot: Codable {
    var monthPay: Double
    var monthHours: Double
    var monthShiftCount: Int
    var currencySymbol: String
    var todayShiftText: String?
    var todayShiftColorHex: String?
    var nextShiftText: String?
    var nextShiftColorHex: String?
    var updatedAt: Date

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
