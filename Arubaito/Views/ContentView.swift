import SwiftUI
import SwiftData

struct ContentView: View {
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.indigo.rawValue
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @AppStorage(SettingsKey.shiftReminders) private var shiftReminders = false
    @AppStorage(SettingsKey.paydayNotices) private var paydayNotices = false
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.language) private var language = "en"
    @Query(sort: \Shift.start) private var shifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]

    var body: some View {
        TabView {
            CalendarView()
                .tabItem { Label(L.t("Calendar", "ক্যালেন্ডার"), systemImage: "calendar") }
            SalaryView()
                .tabItem { Label(L.t("Salary", "বেতন"), systemImage: "yensign.circle.fill") }
            WorkplacesView()
                .tabItem { Label(L.t("Workplaces", "কাজের জায়গা"), systemImage: "building.2") }
            AnalyticsView()
                .tabItem { Label(L.t("Analytics", "হিসাব"), systemImage: "chart.bar.fill") }
            SettingsView()
                .tabItem { Label(L.t("Settings", "সেটিংস"), systemImage: "gearshape.fill") }
        }
        .id(language)
        .tint(AppTheme.current(themeRaw).color)
        .fullScreenCover(isPresented: Binding(
            get: { !onboardingDone },
            set: { if !$0 { onboardingDone = true } }
        )) {
            OnboardingView()
        }
        .onAppear {
            if shiftReminders || paydayNotices {
                NotificationManager.reschedule(
                    shifts: shifts, workplaces: workplaces,
                    shiftReminders: shiftReminders, paydayNotices: paydayNotices,
                    currencySymbol: currencySymbol)
            }
        }
    }
}
