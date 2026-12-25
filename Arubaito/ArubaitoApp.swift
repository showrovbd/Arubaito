import SwiftUI
import SwiftData

@main
struct ArubaitoApp: App {
    init() {
        // SF Pro Rounded for navigation titles and tab labels.
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let descriptor = base.fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return base
        }
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.largeTitleTextAttributes = [.font: rounded(32, .bold)]
        nav.titleTextAttributes = [.font: rounded(17, .semibold)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        let item = UITabBarItemAppearance()
        item.normal.titleTextAttributes = [.font: rounded(11, .medium)]
        item.selected.titleTextAttributes = [.font: rounded(11, .semibold)]
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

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

/// Minimal accent themes: one muted flat colour, used sparingly
/// (selected states, primary actions, progress). No gradients.
enum AppTheme: String, CaseIterable, Identifiable {
    case ink, indigo, slate, sage, clay
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .ink:
            return Color(UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0.92, green: 0.92, blue: 0.94, alpha: 1)
                    : UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
            })
        case .indigo: return Color(hex: "#6467A8") // muted indigo
        case .slate: return Color(hex: "#5A6B84")  // slate blue
        case .sage: return Color(hex: "#7A8B6F")   // muted sage
        case .clay: return Color(hex: "#B07A5B")   // muted clay
        }
    }
    static func current(_ raw: String) -> AppTheme {
        // Older stored values (teal/orange/pink/green/blue) fall back to indigo.
        AppTheme(rawValue: raw) ?? .indigo
    }
}

/// Design tokens: light-first, neutral, glass-friendly.
enum DS {
    /// Soft off-white page wash (near-black in dark mode).
    static var pageBackground: Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
                : UIColor(red: 0.965, green: 0.968, blue: 0.978, alpha: 1)
        })
    }
    /// Hairline border for cards and glass surfaces.
    static var hairline: Color { Color.primary.opacity(0.08) }
    /// Muted warning colours (semantic use only).
    static let warning = Color(hex: "#C08A3E")
    static let danger = Color(hex: "#C05B4D")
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
