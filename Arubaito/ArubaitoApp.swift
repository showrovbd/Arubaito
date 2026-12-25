import SwiftUI
import SwiftData

@main
struct ArubaitoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Workplace.self, Shift.self])
    }
}

/// Keys for @AppStorage-backed settings, shared across views.
enum SettingsKey {
    static let weekStartDay = "settings.weekStartDay"          // 1 = Sunday, 2 = Monday
    static let currencySymbol = "settings.currencySymbol"
    static let showTimeOnCalendar = "settings.showTimeOnCalendar"
    static let studentGuardEnabled = "settings.studentGuardEnabled"
    static let weeklyLimitHours = "settings.weeklyLimitHours"  // default 28
    static let breakModeEnabled = "settings.breakModeEnabled"  // 40h during school breaks
}
