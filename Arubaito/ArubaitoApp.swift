import SwiftUI
import SwiftData
import UIKit
import UserNotifications
import WidgetKit

/// The one SwiftData store, shared by the SwiftUI scene and the App
/// Intents (Siri / Shortcuts run in the app process, so they must write
/// through the same container the UI observes — a second container on the
/// same file would not publish changes to `@Query`).
enum ArubaitoModelContainer {
    static let shared: ModelContainer = {
        do {
            return try ModelContainer(
                for: Workplace.self, Shift.self, WageRate.self, Deduction.self,
                BonusEntry.self, DayEntry.self, FavoriteShift.self,
                PayslipRecord.self)
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()
}

/// Deep links understood by the app (`arubaito://…`), from widgets, the
/// Control Center mic, Home Screen quick actions, notifications and the
/// OpenVoiceAdd intent. `ContentView` consumes `pending`.
enum DeepLink: Equatable {
    case voiceAdd   // arubaito://voice-add
    case addShift   // arubaito://add-shift
    case today      // arubaito://today
    case salary     // arubaito://salary

    init?(url: URL) {
        guard url.scheme == "arubaito" else { return nil }
        // Host carries the route ("arubaito://voice-add"); also accept a
        // path form ("arubaito:///voice-add") defensively.
        let route = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            .lowercased()
        switch route {
        case "voice-add", "voiceadd", "voice": self = .voiceAdd
        case "add-shift", "addshift", "add": self = .addShift
        case "today", "calendar", "shift": self = .today
        case "salary", "pay": self = .salary
        default: return nil
        }
    }

    /// Home Screen quick-action types (see Info.plist shortcut items).
    init?(shortcutType: String) {
        switch shortcutType {
        case "com.showrov.arubaito.voice-add": self = .voiceAdd
        case "com.showrov.arubaito.add-shift": self = .addShift
        case "com.showrov.arubaito.today": self = .today
        default: return nil
        }
    }
}

/// Holds the latest not-yet-consumed deep link. A singleton because the
/// producers (AppDelegate / SceneDelegate / onOpenURL / intents) live
/// outside the SwiftUI hierarchy; `ContentView` observes and clears it.
/// Cold start: the link is parked here before `ContentView` appears and
/// consumed on appear, so nothing is lost.
final class DeepLinkRouter: ObservableObject {
    static let shared = DeepLinkRouter()
    @Published private(set) var pending: DeepLink?

    private init() {}

    func handle(_ link: DeepLink) {
        if Thread.isMainThread {
            pending = link
        } else {
            DispatchQueue.main.async { self.pending = link }
        }
    }

    func handle(url: URL) {
        if let link = DeepLink(url: url) { handle(link) }
    }

    func handle(shortcutType: String) {
        if let link = DeepLink(shortcutType: shortcutType) { handle(link) }
    }

    func consume() -> DeepLink? {
        defer { pending = nil }
        return pending
    }
}

/// App delegate: notification presentation/tap routing and Home Screen
/// quick actions. With the SwiftUI scene lifecycle, quick actions are
/// delivered to the scene delegate, so we vend one below; the app-level
/// `performActionFor` is kept as a fallback for non-scene delivery.
final class ArubaitoAppDelegate: NSObject, UIApplicationDelegate,
                                 UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Notification hookup: show banners in-app and route taps through
        // the deep-link router (see `didReceive` below).
        UNUserNotificationCenter.current().delegate = self
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            DeepLinkRouter.shared.handle(shortcutType: item.type)
        }
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = ArubaitoSceneDelegate.self
        if let item = options.shortcutItem {
            DeepLinkRouter.shared.handle(shortcutType: item.type)
        }
        return configuration
    }

    func application(_ application: UIApplication,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        DeepLinkRouter.shared.handle(shortcutType: shortcutItem.type)
        completionHandler(true)
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        // Notification payloads may carry "deepLink": "arubaito://today"
        // (or a bare route like "today"); default to today's calendar.
        let userInfo = response.notification.request.content.userInfo
        // Leave-home alerts carry a Google Maps transit URL: open it.
        if let maps = userInfo["mapsURL"] as? String,
           let url = URL(string: maps) {
            UIApplication.shared.open(url)
        } else if let raw = userInfo["deepLink"] as? String,
           let url = URL(string: raw), DeepLink(url: url) != nil {
            DeepLinkRouter.shared.handle(url: url)
        } else if let route = userInfo["deepLink"] as? String,
                  let url = URL(string: "arubaito://\(route)") {
            DeepLinkRouter.shared.handle(url: url)
        } else {
            DeepLinkRouter.shared.handle(.today)
        }
        completionHandler()
    }
}

/// Scene delegate solely to receive Home Screen quick actions while the
/// app is running (SwiftUI owns the window; we never create one here).
final class ArubaitoSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        DeepLinkRouter.shared.handle(shortcutType: shortcutItem.type)
        completionHandler(true)
    }
}

@main
struct ArubaitoApp: App {
    @UIApplicationDelegateAdaptor(ArubaitoAppDelegate.self) private var appDelegate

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
                // Always light, even in system dark mode: white /
                // theme-tinted surfaces with dark text everywhere,
                // including sheets and covers.
                .preferredColorScheme(.light)
                .onOpenURL { url in
                    DeepLinkRouter.shared.handle(url: url)
                }
        }
        .modelContainer(ArubaitoModelContainer.shared)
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
    static let homeStation = "settings.homeStation"
    static let workDayReminder = "settings.workDayReminder"
    static let leaveHomeAlert = "settings.leaveHomeAlert"
}

/// Accent themes. Each theme is a full palette, not one flat colour:
/// the accent fill, the readable-on-white step, soft/pale tints, the
/// calendar header gradient, the page wash it blends into, and the
/// deep fill used for the round header buttons. `.sunshine` is the
/// reference look (warm yellow on lavender) and the default.
///
/// The app is ALWAYS light (see `preferredColorScheme(.light)` at the
/// root), even in system dark mode — surfaces stay white / theme-tinted
/// with dark text. So these are plain light values, no trait variants.
enum AppTheme: String, CaseIterable, Identifiable {
    case sunshine, ink, indigo, slate, sage, clay
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Main accent fill: selected tab pill, primary buttons, goal
    /// ring, charts, chips, toggles. Also the picker swatch colour, so
    /// what you pick is exactly what you get.
    var accent: Color {
        switch self {
        case .sunshine: return Color(hex: "#FFD21F")
        case .ink: return Color(hex: "#2A2A33")
        case .indigo: return Color(hex: "#5F63B8")
        case .slate: return Color(hex: "#54708F")
        case .sage: return Color(hex: "#6F8F5E")
        case .clay: return Color(hex: "#C0734F")
        }
    }
    /// Picker swatch (kept name for existing call sites).
    var color: Color { accent }

    /// Text/icon colour on top of `accent`.
    var onAccent: Color {
        self == .sunshine ? Color(hex: "#1C1C22") : .white
    }

    /// Darker step of the accent, readable as text/icon/tint on white
    /// and on the pale page wash (Saturday numbers, links, icons).
    var accentDark: Color {
        switch self {
        case .sunshine: return Color(hex: "#A87B00")
        case .ink: return Color(hex: "#2A2A33")
        case .indigo: return Color(hex: "#494D96")
        case .slate: return Color(hex: "#425A73")
        case .sage: return Color(hex: "#52704A")
        case .clay: return Color(hex: "#9A5A38")
        }
    }
    /// Tint for controls/links.
    var tintColor: Color { accentDark }

    /// Soft tint fill: today circle, empty-state icon discs.
    var accentSoft: Color {
        switch self {
        case .sunshine: return Color(hex: "#FFF0B3")
        case .ink: return Color(hex: "#E6E6ED")
        case .indigo: return Color(hex: "#E1E3F5")
        case .slate: return Color(hex: "#DCE7F1")
        case .sage: return Color(hex: "#E2EDD8")
        case .clay: return Color(hex: "#F6E0D0")
        }
    }

    /// Palest tint fill: selected calendar day, value pills' wash.
    var accentPale: Color {
        switch self {
        case .sunshine: return Color(hex: "#FFF7D6")
        case .ink: return Color(hex: "#F0F0F4")
        case .indigo: return Color(hex: "#EEEFF9")
        case .slate: return Color(hex: "#EBF1F7")
        case .sage: return Color(hex: "#EFF5E9")
        case .clay: return Color(hex: "#FAEFE6")
        }
    }

    /// Calendar header gradient (top -> bottom, then fades into the
    /// page wash). Light enough that dark header text stays readable.
    var headerTop: Color {
        switch self {
        case .sunshine: return Color(hex: "#FFDE45")
        case .ink: return Color(hex: "#C6C6D2")
        case .indigo: return Color(hex: "#B7B9E6")
        case .slate: return Color(hex: "#ABC2D8")
        case .sage: return Color(hex: "#BCD2AC")
        case .clay: return Color(hex: "#EDBE9E")
        }
    }
    var headerBottom: Color {
        switch self {
        case .sunshine: return Color(hex: "#FFF3B0")
        case .ink: return Color(hex: "#E9E9EF")
        case .indigo: return Color(hex: "#E4E5F7")
        case .slate: return Color(hex: "#E0EAF2")
        case .sage: return Color(hex: "#E8F1DE")
        case .clay: return Color(hex: "#F9E8D9")
        }
    }

    /// Page/sheet wash: white blended toward the theme colour.
    /// Sunshine keeps the reference lavender.
    var pageTint: Color {
        switch self {
        case .sunshine: return Color(hex: "#F3F1F8")
        case .ink: return Color(hex: "#F2F2F5")
        case .indigo: return Color(hex: "#EFEFF8")
        case .slate: return Color(hex: "#EDF1F6")
        case .sage: return Color(hex: "#F0F4EC")
        case .clay: return Color(hex: "#F8F0EA")
        }
    }

    /// Deep fill for the round header buttons (+ / display menu),
    /// with `onDeepFill` icons. Sunshine/ink keep the reference black.
    var deepFill: Color {
        switch self {
        case .sunshine, .ink: return Color(hex: "#1C1C22")
        case .indigo: return Color(hex: "#3E4178")
        case .slate: return Color(hex: "#33475E")
        case .sage: return Color(hex: "#41573A")
        case .clay: return Color(hex: "#7C482B")
        }
    }

    /// Hex forms for the widget snapshot (widgets can't see AppTheme).
    var accentHex: String { accent.hexString }
    var accentDarkHex: String { accentDark.hexString }
    var pageTintHex: String { pageTint.hexString }
    var accentSoftHex: String { accentSoft.hexString }

    static func current(_ raw: String) -> AppTheme {
        // No legacy remapping: a stored "indigo" is a real pick and
        // must show indigo. Only absent/unknown values (old
        // teal/orange/pink/green/blue) fall back to sunshine.
        AppTheme(rawValue: raw) ?? .sunshine
    }
}

/// Single source of truth for the selected theme.
///
/// Why a store and not just @AppStorage: `DS` tokens are static and
/// read from dozens of views, so they resolve through here. Picking a
/// theme updates `theme` first (so every `DS` read is already the new
/// palette), then writes UserDefaults — which fires the @AppStorage
/// observers in ContentView's tabs (Calendar/Salary/Analytics keep an
/// @AppStorage on the theme key purely as a re-render trigger) and
/// this store's @Published for ContentView/Settings/Onboarding.
/// Net effect: header, tab pill, buttons, chips, charts, ring and
/// toggles all recolour live, no restart.
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    @Published private(set) var theme: AppTheme

    private init() {
        theme = AppTheme.current(
            UserDefaults.standard.string(forKey: SettingsKey.theme) ?? "")
    }

    func select(_ newTheme: AppTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        UserDefaults.standard.set(newTheme.rawValue, forKey: SettingsKey.theme)
        // Recolour widgets now, not on next calendar appearance.
        var snapshot = SharedStore.load()
        snapshot.themeAccentHex = newTheme.accentHex
        snapshot.themeAccentDarkHex = newTheme.accentDarkHex
        snapshot.themePageHex = newTheme.pageTintHex
        snapshot.themeAccentSoftHex = newTheme.accentSoftHex
        SharedStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Design tokens, matching the reference app: white cards on a pale
/// theme-tinted page, dark text, theme accent for selected states and
/// primary actions. Always light — the root forces
/// `preferredColorScheme(.light)`, so these never need dark variants
/// and system dark mode cannot turn surfaces black.
enum DS {
    /// Currently selected theme (see ThemeStore for propagation).
    static var theme: AppTheme { ThemeStore.shared.theme }

    /// Pale theme-tinted page / sheet wash (lavender for sunshine).
    static var pageBackground: Color { theme.pageTint }
    /// Sheet background — same wash as the page.
    static var sheetBackground: Color { pageBackground }
    /// Flat white card fill, in both system appearances.
    static let cardBackground = Color.white

    /// Accent fill for the selected theme.
    static var accent: Color { theme.accent }
    /// Text/icon colour on top of `accent`.
    static var accentInk: Color { theme.onAccent }
    /// Readable-on-white step of the accent (text, icons, tint).
    static var accentDark: Color { theme.accentDark }
    /// Soft / pale accent tints.
    static var accentSoft: Color { theme.accentSoft }
    static var accentPale: Color { theme.accentPale }
    /// Control/link tint.
    static var tintColor: Color { theme.tintColor }
    /// Deep header-button fill + its icon colour.
    static var deepFill: Color { theme.deepFill }
    static let onDeepFill = Color.white

    /// Calendar header gradient colours (theme version of the
    /// reference yellow header).
    static var headerTop: Color { theme.headerTop }
    static var headerBottom: Color { theme.headerBottom }
    static var headerGradient: LinearGradient {
        LinearGradient(colors: [headerTop, headerBottom],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Calendar semantics. Sunday stays red; Saturday follows the
    /// theme (gold for sunshine, as in the reference).
    static let sunday = Color(hex: "#E5484D")
    static var saturday: Color { theme.accentDark }
    /// Soft accent fill behind today.
    static var todayFill: Color { theme.accentSoft }
    /// Pale accent fill behind the selected day.
    static var selectedFill: Color { theme.accentPale }

    /// Hairline border for cards and glass surfaces.
    static let hairline = Color.black.opacity(0.08)
    /// Semantic colours (fixed, theme-independent).
    static let warning = Color(hex: "#C99200")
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


/// Builds and saves the widget snapshot. Single writer used by the
/// calendar (on appear / shift-count change) and by App Intents after an
/// insert, so widgets never lag a Siri-added shift until the app opens.
enum SnapshotRefresher {
    /// Buffer added on top of travel time for leave-by.
    static let leaveBufferMinutes = 10

    /// Commute minutes for a workplace, if known. Per-workplace keys are
    /// checked first, then a global one; the commute-settings UI (home
    /// station → workplace station) writes these. `nil` = unknown, and
    /// widgets then simply omit leave-by instead of guessing.
    static func commuteMinutes(workplaceID: UUID?) -> Int? {
        let defaults = UserDefaults.standard
        var keys: [String] = []
        if let workplaceID {
            keys.append("settings.commuteMinutes.\(workplaceID.uuidString)")
            keys.append("commute.minutes.\(workplaceID.uuidString)")
        }
        keys.append("settings.commuteMinutes")
        for key in keys {
            let minutes = defaults.integer(forKey: key)
            if minutes > 0 { return minutes }
        }
        return nil
    }

    static func leaveBy(for shift: Shift) -> Date? {
        // Real-time Google Maps plan first, when cached.
        if let plan = TransitService.cachedPlan(
            shiftID: shift.id,
            shiftStart: shift.start,
            workStation: shift.workplace?.workStation,
            bufferMinutes: shift.workplace?.bufferMinutes) {
            return plan.leaveBy
        }
        // Per-workplace commute settings (station-to-station) next.
        if let workplace = shift.workplace, workplace.travelMinutes > 0 {
            return ReminderManager.leaveBy(shift: shift, workplace: workplace)
        }
        guard let travel = commuteMinutes(workplaceID: shift.workplace?.id)
        else { return nil }
        return shift.start.addingTimeInterval(
            -Double(travel + leaveBufferMinutes) * 60)
    }

    /// "16:44 Keikyū Main Line from Hinodechō" from the cached
    /// real-time plan, nil without an API key / plan.
    static func trainText(for shift: Shift) -> String? {
        guard let plan = TransitService.cachedPlan(
            shiftID: shift.id,
            shiftStart: shift.start,
            workStation: shift.workplace?.workStation,
            bufferMinutes: shift.workplace?.bufferMinutes) else { return nil }
        return "\(TransitService.hhmm(plan.trainDeparture)) "
            + "\(plan.lineName) from \(plan.departureStation)"
    }

    static func refresh(shifts: [Shift], workplaces: [Workplace],
                        bonuses: [BonusEntry], currencySymbol: String,
                        weekLimitHours: Double, theme: AppTheme) {
        let now = Date()
        var cal = Calendar.current
        let weekStart = UserDefaults.standard.integer(forKey: SettingsKey.weekStartDay)
        if (1...7).contains(weekStart) { cal.firstWeekday = weekStart }

        let sorted = shifts.sorted { $0.start < $1.start }
        let todayShift = sorted.first { cal.isDateInToday($0.start) }
        let nextShift = sorted.first { $0.start > now }

        func text(for shift: Shift?) -> String? {
            guard let shift else { return nil }
            return "\(shift.displayName) · \(shift.start.dayText) \(shift.start.timeText)–\(shift.end.timeText)"
        }

        var monthHours = 0.0
        var monthShiftCount = 0
        var weekHours = 0.0
        let weekInterval = cal.dateInterval(of: .weekOfYear, for: now)
        for shift in sorted {
            if cal.isDate(shift.start, equalTo: now, toGranularity: .month) {
                monthShiftCount += 1
                monthHours += shift.paidHours
            }
            if let weekInterval, weekInterval.contains(shift.start) {
                weekHours += shift.paidHours
            }
        }
        let monthPay = PayEngine.monthTotal(month: now, shifts: sorted,
                                            workplaces: workplaces, bonuses: bonuses)
        let goal = UserDefaults.standard.object(forKey: SettingsKey.monthlyGoal) as? Double
            ?? 100_000

        SharedStore.save(SharedSnapshot(
            monthPay: monthPay,
            monthHours: monthHours,
            monthShiftCount: monthShiftCount,
            currencySymbol: currencySymbol,
            todayShiftText: text(for: todayShift),
            todayShiftColorHex: todayShift?.workplace?.colorHex,
            nextShiftText: text(for: nextShift),
            nextShiftColorHex: nextShift?.workplace?.colorHex,
            updatedAt: now,
            todayWorkplaceName: todayShift?.displayName,
            todayShiftStart: todayShift?.start,
            todayShiftEnd: todayShift?.end,
            todayLeaveBy: todayShift.flatMap { leaveBy(for: $0) },
            todayShiftPay: todayShift?.pay,
            nextWorkplaceName: nextShift?.displayName,
            nextShiftStart: nextShift?.start,
            nextShiftEnd: nextShift?.end,
            nextLeaveBy: nextShift.flatMap { leaveBy(for: $0) },
            monthGoal: goal,
            weekHours: weekHours,
            weekLimitHours: weekLimitHours,
            themeAccentHex: theme.accentHex,
            themeAccentDarkHex: theme.accentDarkHex,
            themePageHex: theme.pageTintHex,
            themeAccentSoftHex: theme.accentSoftHex,
            todayTrainText: todayShift.flatMap { trainText(for: $0) },
            nextTrainText: nextShift.flatMap { trainText(for: $0) }
        ))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Convenience for App Intents: fetch everything from a context and
    /// refresh with the current settings/theme.
    @MainActor
    static func refresh(in context: ModelContext) {
        let shifts = (try? context.fetch(
            FetchDescriptor<Shift>(sortBy: [SortDescriptor(\.start)]))) ?? []
        let workplaces = (try? context.fetch(
            FetchDescriptor<Workplace>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let bonuses = (try? context.fetch(
            FetchDescriptor<BonusEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
        let defaults = UserDefaults.standard
        let breakMode = defaults.bool(forKey: SettingsKey.breakModeEnabled)
        let limit = (defaults.object(forKey: SettingsKey.weeklyLimitHours) as? Double) ?? 28
        refresh(shifts: shifts, workplaces: workplaces, bonuses: bonuses,
                currencySymbol: defaults.string(forKey: SettingsKey.currencySymbol) ?? "¥",
                weekLimitHours: breakMode ? 40 : limit,
                theme: ThemeStore.shared.theme)
    }

    /// Re-sync reminders, widget snapshot, and (if a Google API key
    /// is configured) upcoming real-time train plans right after any
    /// shift add/edit/delete or recurring creation.
    @MainActor
    static func syncAfterChange(in context: ModelContext) {
        let shifts = (try? context.fetch(
            FetchDescriptor<Shift>(sortBy: [SortDescriptor(\.start)]))) ?? []
        let workplaces = (try? context.fetch(
            FetchDescriptor<Workplace>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        ReminderManager.reschedule(shifts: shifts, workplaces: workplaces)
        refresh(in: context)
        guard TransitService.hasKey else { return }
        Task { @MainActor in
            guard await TransitService.refreshUpcoming(shifts: shifts) else { return }
            let latestShifts = (try? context.fetch(
                FetchDescriptor<Shift>(sortBy: [SortDescriptor(\.start)]))) ?? []
            let latestPlaces = (try? context.fetch(
                FetchDescriptor<Workplace>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
            ReminderManager.reschedule(shifts: latestShifts, workplaces: latestPlaces)
            refresh(in: context)
        }
    }
}
