import SwiftUI
import SwiftData

/// First-launch onboarding (~5 steps). Re-runnable from Settings.
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.indigo.rawValue
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.tenkeyTimeInput) private var tenkeyTimeInput = false
    @AppStorage(SettingsKey.shiftReminders) private var shiftReminders = false
    @AppStorage(SettingsKey.paydayNotices) private var paydayNotices = false
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    @State private var page = 0
    @State private var workplaceName = ""
    @State private var wageText = "1200"
    @State private var colorHex = Workplace.palette[6]

    var body: some View {
        VStack {
            TabView(selection: $page) {
                welcomePage.tag(0)
                themePage.tag(1)
                calendarPage.tag(2)
                basicsPage.tag(3)
                workplacePage.tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            HStack {
                if page < 4 {
                    Button(L.t("Skip", "বাদ দাও")) { finish(createWorkplace: false) }
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L.t("Next", "পরের")) {
                        withAnimation { page += 1 }
                    }
                    .fontWeight(.semibold)
                } else {
                    Button(L.t("Skip for now", "এখন বাদ দাও")) { finish(createWorkplace: false) }
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L.t("Start", "শুরু করো")) { finish(createWorkplace: true) }
                        .fontWeight(.bold)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func pageLayout(icon: String, title: String, subtitle: String,
                            @ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: icon)
                    .font(.system(size: 54))
                    .foregroundStyle(AppTheme.current(themeRaw).color)
                    .padding(.top, 40)
                Text(title).font(.title.weight(.bold)).multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                content()
            }
            .padding(24)
        }
    }

    private var welcomePage: some View {
        pageLayout(icon: "calendar.badge.clock", title: L.t("Welcome to Arubaito", "আরুবাইতোতে স্বাগতম"),
                   subtitle: "Track your part-time shifts, calculate pay with Japan's night/overtime/holiday premiums, and stay inside your student work-hour limit. No ads, no subscription — everything stays on your phone.") {
            EmptyView()
        }
    }

    private var themePage: some View {
        pageLayout(icon: "paintpalette.fill", title: L.t("Pick a theme", "থিম বেছে নাও"),
                   subtitle: "You can change this anytime in Settings.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
                ForEach(AppTheme.allCases) { theme in
                    Button { themeRaw = theme.rawValue } label: {
                        VStack(spacing: 6) {
                            Circle().fill(theme.color.gradient).frame(width: 52, height: 52)
                                .overlay {
                                    if themeRaw == theme.rawValue {
                                        Image(systemName: "checkmark")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            Text(theme.title).font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var calendarPage: some View {
        pageLayout(icon: "calendar", title: L.t("Calendar style", "ক্যালেন্ডারের ধরন"),
                   subtitle: "How should shifts appear on the month calendar?") {
            VStack(spacing: 10) {
                ForEach(CalendarDisplayMode.allCases) { mode in
                    Button { displayModeRaw = mode.rawValue } label: {
                        HStack {
                            Text(mode.title)
                            Spacer()
                            if displayModeRaw == mode.rawValue {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.current(themeRaw).color)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14)
                            .fill(Color(.secondarySystemGroupedBackground)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var basicsPage: some View {
        pageLayout(icon: "gearshape.fill", title: L.t("Basic settings", "সাধারণ সেটিংস"),
                   subtitle: "Time input style and notifications.") {
            VStack(spacing: 12) {
                Toggle(L.t("Tenkey (numeric) time input", "নম্বর দিয়ে সময় লেখা"), isOn: $tenkeyTimeInput)
                Toggle(L.t("Shift reminders (1 hour before)", "শিফটের মনে করিয়ে দেওয়া (১ ঘণ্টা আগে)"), isOn: $shiftReminders)
                Toggle(L.t("Payday notices", "বেতনের দিনের খবর"), isOn: $paydayNotices)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemGroupedBackground)))
            .onChange(of: shiftReminders) { _, on in
                if on { NotificationManager.requestAuthorization() }
            }
            .onChange(of: paydayNotices) { _, on in
                if on { NotificationManager.requestAuthorization() }
            }
        }
    }

    private var workplacePage: some View {
        pageLayout(icon: "building.2.fill", title: L.t("Add your workplace", "তোমার কাজের জায়গা যোগ করো"),
                   subtitle: "Optional — you can add more later, with pay type, closing day and payday settings.") {
            VStack(spacing: 14) {
                TextField("Name (e.g. FamilyMart)", text: $workplaceName)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text(L.t("Hourly wage", "ঘণ্টার বেতন"))
                    Spacer()
                    Text(currencySymbol).foregroundStyle(.secondary)
                    TextField("1200", text: $wageText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                    ForEach(Workplace.palette, id: \.self) { hex in
                        Button { colorHex = hex } label: {
                            ZStack {
                                Circle().fill(Color(hex: hex)).frame(width: 38, height: 38)
                                if colorHex == hex {
                                    Image(systemName: "checkmark")
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    private func finish(createWorkplace: Bool) {
        if createWorkplace {
            let name = workplaceName.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                let place = Workplace(name: name,
                                      hourlyWage: Double(wageText) ?? 0,
                                      colorHex: colorHex)
                modelContext.insert(place)
            }
        }
        onboardingDone = true
        dismiss()
    }
}
