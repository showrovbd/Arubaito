import SwiftUI
import SwiftData

@main
struct ArubaitoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [
            Workplace.self, Shift.self, WageRate.self, Deduction.self,
            BonusEntry.self, DayEntry.self, FavoriteShift.self
        ])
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
    static let theme = "settings.theme"
    static let calendarDisplayMode = "settings.calendarDisplayMode" // dot | time | name
    static let monthlyGoal = "settings.monthlyGoal"
    static let shiftReminders = "settings.shiftReminders"
    static let paydayNotices = "settings.paydayNotices"
    static let tenkeyTimeInput = "settings.tenkeyTimeInput"
    static let spotBaitoEnabled = "settings.spotBaitoEnabled"
    static let showWorkedSplit = "settings.showWorkedSplit"
    static let onboardingDone = "settings.onboardingDone"
    static let language = "settings.language" // "en" (default) | "bn"
}

enum AppTheme: String, CaseIterable, Identifiable {
    case indigo, teal, orange, pink, green, blue
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .indigo: return .indigo
        case .teal: return .teal
        case .orange: return .orange
        case .pink: return .pink
        case .green: return .green
        case .blue: return .blue
        }
    }
    var gradient: [Color] {
        switch self {
        case .indigo: return [.indigo, .purple.opacity(0.85)]
        case .teal: return [.teal, .green.opacity(0.8)]
        case .orange: return [.orange, .red.opacity(0.75)]
        case .pink: return [.pink, .purple.opacity(0.8)]
        case .green: return [.green, .teal.opacity(0.85)]
        case .blue: return [.blue, .cyan.opacity(0.8)]
        }
    }
    static func current(_ raw: String) -> AppTheme {
        AppTheme(rawValue: raw) ?? .indigo
    }
}

enum CalendarDisplayMode: String, CaseIterable, Identifiable {
    case dot, time, name
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dot: return L.t("Dots", "ডট")
        case .time: return L.t("Time labels", "সময় লেখা")
        case .name: return L.t("Workplace names", "কাজের জায়গার নাম")
        }
    }
}


/// Runtime in-app localization: English by default, simple Bangla optional.
/// Views read the language from @AppStorage in ContentView, which rebuilds
/// the tab hierarchy (`.id(language)`) so strings switch without a restart.
enum L {
    static var isBangla: Bool {
        UserDefaults.standard.string(forKey: SettingsKey.language) == "bn"
    }
    static func t(_ en: String, _ bn: String) -> String {
        isBangla ? bn : en
    }
}
