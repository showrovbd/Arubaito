import SwiftUI
import SwiftData

/// First-launch onboarding (~5 steps). Re-runnable from Settings.
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.tenkeyTimeInput) private var tenkeyTimeInput = false
    @AppStorage(SettingsKey.shiftReminders) private var shiftReminders = false
    @AppStorage(SettingsKey.paydayNotices) private var paydayNotices = false
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    @State private var page = 0
    @State private var workplaceName = ""
    @State private var wageText = "1200"
    @State private var colorHex = Workplace.palette[6]
    @State private var didFinish = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? DS.accent : DS.accent.opacity(0.3))
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
                Text("\(page + 1) / 5")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
            }
            .padding(.top, 18)

            TabView(selection: $page) {
                welcomePage.tag(0)
                themePage.tag(1)
                calendarPage.tag(2)
                basicsPage.tag(3)
                workplacePage.tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack(spacing: 12) {
                if page < 4 {
                    RefPrimaryButton(title: L.t("Next", "পরের")) {
                        withAnimation(.easeInOut(duration: 0.25)) { page += 1 }
                    }
                    Button(L.t("Skip", "বাদ দাও")) { finish(createWorkplace: false) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    RefPrimaryButton(title: L.t("Start", "শুরু করো")) {
                        finish(createWorkplace: true)
                    }
                    Button(L.t("Skip for now", "এখন বাদ দাও")) { finish(createWorkplace: false) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(DS.pageBackground)
        .tint(DS.tintColor)
        .preferredColorScheme(.light)
    }

    private func pageLayout(icon: String, title: String, subtitle: String,
                            @ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(DS.accent.opacity(0.22))
                        .frame(width: 96, height: 96)
                    Image(systemName: icon)
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(DS.accentDark)
                }
                .padding(.top, 28)
                Text(title).font(DSFont.largeTitle).tracking(-0.5).multilineTextAlignment(.center)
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
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    featureRow(icon: "calendar.badge.clock",
                               title: L.t("Shift management", "শিফট ব্যবস্থাপনা"),
                               subtitle: L.t("See every shift on the calendar", "ক্যালেন্ডারে সব শিফট দেখো"))
                    featureRow(icon: "yensign.circle.fill",
                               title: L.t("Pay calculation", "বেতনের হিসাব"),
                               subtitle: L.t("Night, overtime and holiday premiums included", "রাত, ওভারটাইম আর ছুটির বাড়তি হারসহ"))
                    featureRow(icon: "bolt.fill",
                               title: L.t("Quick add", "ঝটপট যোগ"),
                               subtitle: L.t("Favorites and recent shifts in one tap", "পছন্দ আর আগের শিফট এক ট্যাপে"))
                }
            }
        }
    }

    private var themePage: some View {
        pageLayout(icon: "paintpalette.fill", title: L.t("Pick a theme", "থিম বেছে নাও"),
                   subtitle: "You can change this anytime in Settings.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
                ForEach(AppTheme.allCases) { theme in
                    Button { themeStore.select(theme); Haptics.selection() } label: {
                        VStack(spacing: 6) {
                            Circle().fill(theme.accent).frame(width: 52, height: 52)
                                .overlay {
                                    if themeStore.theme == theme {
                                        Image(systemName: "checkmark")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(theme.onAccent)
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
                                ZStack {
                                    Circle().fill(DS.accent).frame(width: 24, height: 24)
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DS.accentInk)
                                }
                            }
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(DS.cardBackground))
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
                Toggle(L.t("Tenkey (numeric) time input", "নম্বর দিয়ে সময় লেখা"), isOn: $tenkeyTimeInput).tint(DS.accent)
                Toggle(L.t("Shift reminders (1 hour before)", "শিফটের মনে করিয়ে দেওয়া (১ ঘণ্টা আগে)"), isOn: $shiftReminders).tint(DS.accent)
                Toggle(L.t("Payday notices", "বেতনের দিনের খবর"), isOn: $paydayNotices).tint(DS.accent)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(DS.cardBackground))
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
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(DS.pageBackground))
                HStack {
                    Text(L.t("Hourly wage", "ঘণ্টার বেতন"))
                    Spacer()
                    HStack(spacing: 4) {
                        Text(currencySymbol).foregroundStyle(.secondary)
                        TextField("1200", text: $wageText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 74)
                    }
                    .refValuePill()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Workplace.palette, id: \.self) { hex in
                            Button { colorHex = hex } label: {
                                ZStack {
                                    Circle().fill(Color(hex: hex)).frame(width: 38, height: 38)
                                    if colorHex == hex {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(DS.cardBackground))
        }
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(DS.accent.opacity(0.22)).frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func finish(createWorkplace: Bool) {
        guard !didFinish else { return }
        didFinish = true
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
