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
        // No UITabBar appearance: ContentView draws its own floating
        // pill tab bar.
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
    static let duplicateCleanupVersion = "maintenance.duplicateCleanupVersion"
}

/// Minimal accent themes: one flat colour, used sparingly (selected
/// states, primary actions, progress). `.sunshine` is the reference
/// look (warm yellow) and the default.
enum AppTheme: String, CaseIterable, Identifiable {
    case sunshine, ink, indigo, slate, sage, clay
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .sunshine: return Color(hex: "#F2C200") // text-safe yellow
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
    /// Tint for controls/links: sunshine goes a step darker so tinted
    /// text stays readable on white/lavender.
    var tintColor: Color {
        self == .sunshine ? Color(hex: "#D9A400") : color
    }
    static func current(_ raw: String) -> AppTheme {
        // Legacy installs stored "indigo" (the old default): map it to
        // sunshine so they pick up the reference look. Unknown older
        // values (teal/orange/pink/green/blue) also fall back to sunshine.
        if raw == AppTheme.indigo.rawValue { return .sunshine }
        return AppTheme(rawValue: raw) ?? .sunshine
    }
}

/// Design tokens, matching the reference app: warm yellow header,
/// white cards on a light lavender-gray page, black text.
/// Light-first with near-black dark variants.
enum DS {
    /// Dynamic colour from light/dark hex values.
    private static func dynamic(light: String, dark: String) -> Color {
        Color(UIColor { trait in
            UIColor(Color(hex: trait.userInterfaceStyle == .dark ? dark : light))
        })
    }

    /// Light lavender-gray page / sheet wash (near-black in dark mode).
    static var pageBackground: Color { dynamic(light: "#F3F1F8", dark: "#0B0B0F") }
    /// Sheet background — same lavender-gray as the page.
    static var sheetBackground: Color { pageBackground }
    /// Flat white card fill (dark: #1C1C1E).
    static var cardBackground: Color { dynamic(light: "#FFFFFF", dark: "#1C1C1E") }

    /// Brand yellow for fills (selected pill, primary buttons).
    static let accent = Color(hex: "#FFD21F")
    /// Text/icon colour on top of `accent`.
    static let accentInk = Color.black
    /// Darker yellow, readable as text/icon on light backgrounds
    /// (brighter in dark mode so it stays readable on dark cards).
    static var accentDark: Color { dynamic(light: "#D9A400", dark: "#FFD21F") }

    /// Warm yellow header, fading to pale yellow/lavender. Dark mode
    /// uses a deep warm amber so header text can stay adaptive
    /// (.primary) instead of black-on-bright-yellow.
    static var headerTop: Color { dynamic(light: "#FFDE45", dark: "#6E5700") }
    static var headerBottom: Color { dynamic(light: "#FFF3B0", dark: "#3A3319") }
    static var headerGradient: LinearGradient {
        LinearGradient(colors: [headerTop, headerBottom],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Calendar semantics.
    static var sunday: Color { dynamic(light: "#E5484D", dark: "#FF7A7E") }
    static var saturday: Color { dynamic(light: "#C99200", dark: "#E8B93C") }
    /// Pale yellow fill behind today.
    static var todayFill: Color { dynamic(light: "#FFF0B3", dark: "#4A3F14") }
    /// Paler yellow fill behind the selected day.
    static var selectedFill: Color { dynamic(light: "#FFF7D6", dark: "#3A3319") }

    /// Hairline border for cards and glass surfaces.
    static var hairline: Color { Color.primary.opacity(0.08) }
    /// Semantic colours (aligned with the calendar palette).
    static var warning: Color { saturday }
    static var danger: Color { sunday }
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
