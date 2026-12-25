import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.start) private var shifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]

    @AppStorage(SettingsKey.weekStartDay) private var weekStartDay = 2
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.studentGuardEnabled) private var studentGuardEnabled = true
    @AppStorage(SettingsKey.weeklyLimitHours) private var weeklyLimitHours = 28.0
    @AppStorage(SettingsKey.breakModeEnabled) private var breakModeEnabled = false
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.sunshine.rawValue
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.monthlyGoal) private var monthlyGoal = 100000.0
    @AppStorage(SettingsKey.shiftReminders) private var shiftReminders = false
    @AppStorage(SettingsKey.paydayNotices) private var paydayNotices = false
    @AppStorage(SettingsKey.tenkeyTimeInput) private var tenkeyTimeInput = false
    @AppStorage(SettingsKey.spotBaitoEnabled) private var spotBaitoEnabled = true
    @AppStorage(SettingsKey.showWorkedSplit) private var showWorkedSplit = true
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @AppStorage(SettingsKey.language) private var language = "en"

    @State private var goalText = ""
    @State private var showingCalculator = false
    @State private var showingOnboarding = false
    @State private var showingFavorites = false
    @State private var showingRecurring = false
    @State private var showingDuplicateConfirm = false
    @State private var duplicateResult: String?

    var body: some View {
        NavigationStack {
            Form {
                workSection.refRows()
                languageSection.refRows()
                themeSection.refRows()
                calendarSection.refRows()
                goalSection.refRows()
                inputSection.refRows()
                notificationsSection.refRows()
                visaSection.refRows()
                toolsSection.refRows()
                aboutSection.refRows()
            }
            .refPage()
            .navigationTitle(L.t("Menu", "মেনু"))
            .sheet(isPresented: $showingCalculator) {
                CalculatorView().presentationBackground(DS.pageBackground)
            }
            .sheet(isPresented: $showingFavorites) {
                QuickAddView(day: Date()).presentationBackground(DS.pageBackground)
            }
            .sheet(isPresented: $showingRecurring) {
                RecurringShiftView().presentationBackground(DS.pageBackground)
            }
            .fullScreenCover(isPresented: $showingOnboarding) {
                OnboardingView()
            }
            .confirmationDialog(
                L.t("Remove duplicate shifts?", "একই শিফটের কপি মুছবে?"),
                isPresented: $showingDuplicateConfirm, titleVisibility: .visible
            ) {
                Button(L.t("Remove duplicates", "কপিগুলো মুছো"), role: .destructive) {
                    let removed = (try? ShiftDuplicateCleanup.removeDuplicates(in: modelContext)) ?? 0
                    duplicateResult = L.t(
                        "Removed \(removed) duplicate shift(s).",
                        "\(removed)টা একই শিফটের কপি মোছা হয়েছে।")
                }
                Button(L.t("Cancel", "বাতিল"), role: .cancel) {}
            } message: {
                Text(L.t("Exact copies (same time, workplace, label and memo) are deleted, keeping one of each.",
                         "হুবহু একই শিফট (একই সময়, জায়গা, লেবেল, মেমো) মুছে একটা করে রাখা হবে।"))
            }
            .onAppear {
                goalText = monthlyGoal > 0 ? String(Int(monthlyGoal)) : ""
            }
            .onDisappear { saveGoal() }
        }
    }

    private func saveGoal() {
        if let value = Double(goalText), value >= 0 {
            monthlyGoal = value
        }
    }

    @ViewBuilder
    private var workSection: some View {
        Section(L.t("Work", "কাজ")) {
            NavigationLink {
                WorkplacesView()
            } label: {
                Label(L.t("Workplaces", "কাজের জায়গা"), systemImage: "building.2")
            }
            Button {
                showingFavorites = true
            } label: {
                Label(L.t("Favorite shifts", "পছন্দের শিফট"), systemImage: "star")
            }
            Button {
                showingRecurring = true
            } label: {
                Label(L.t("Recurring shifts", "নিয়মিত শিফট"), systemImage: "repeat")
            }
            NavigationLink {
                ShiftListView()
            } label: {
                Label(L.t("Shift list", "শিফটের তালিকা"), systemImage: "list.bullet.rectangle")
            }
            NavigationLink {
                HoursSummaryView()
            } label: {
                Label(L.t("Work hours", "কাজের ঘণ্টা"), systemImage: "clock.badge.checkmark")
            }
            Button {
                showingCalculator = true
            } label: {
                Label(L.t("Calculator", "ক্যালকুলেটর"), systemImage: "plus.forwardslash.minus")
            }
        }
    }

    @ViewBuilder
    private var languageSection: some View {
        Section(L.t("Language", "ভাষা")) {
            Picker(L.t("Language", "ভাষা"), selection: $language) {
                Text("English").tag("en")
                Text("বাংলা").tag("bn")
            }
            .pickerStyle(.segmented)
            .onChange(of: language) { _, _ in Haptics.selection() }
        }
    }

    @ViewBuilder
    private var themeSection: some View {
        Section(L.t("Theme", "থিম")) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        themeRaw = theme.rawValue
                        Haptics.selection()
                    } label: {
                        ZStack {
                            Circle().fill(theme.color)
                                .frame(width: 40, height: 40)
                            if themeRaw == theme.rawValue {
                                Image(systemName: "checkmark")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(theme == .sunshine ? .black : .white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.title)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var calendarSection: some View {
        Section(L.t("Calendar", "ক্যালেন্ডার")) {
            Picker(L.t("Week starts on", "সপ্তাহ শুরু"), selection: $weekStartDay) {
                Text(L.t("Sunday", "রবিবার")).tag(1)
                Text(L.t("Monday", "সোমবার")).tag(2)
            }
            Picker(L.t("Shift display", "শিফট দেখানোর ধরন"), selection: $displayModeRaw) {
                ForEach(CalendarDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            Toggle(L.t("Show worked / scheduled split", "করা/ঠিক করা কাজ আলাদা দেখাও"), isOn: $showWorkedSplit)
            Picker(L.t("Currency symbol", "টাকার চিহ্ন"), selection: $currencySymbol) {
                Text("¥ Yen").tag("¥")
                Text("$ Dollar").tag("$")
                Text("€ Euro").tag("€")
                Text("৳ Taka").tag("৳")
            }
            LabeledContent(L.t("Text size", "লেখার সাইজ"), value: "Follows iOS Dynamic Type")
        }
    }

    @ViewBuilder
    private var goalSection: some View {
        Section(L.t("Goal", "লক্ষ্য")) {
            HStack {
                Text(L.t("Monthly income goal", "মাসের আয়ের লক্ষ্য"))
                Spacer()
                HStack(spacing: 4) {
                    Text(currencySymbol).foregroundStyle(.secondary)
                    TextField("100000", text: $goalText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                        .onSubmit { saveGoal() }
                }
                .refValuePill()
            }
            if monthlyGoal > 0 {
                Text("Current goal: \(MoneyFormatter.string(monthlyGoal, symbol: currencySymbol)) / month")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var inputSection: some View {
        Section(L.t("Input & shifts", "লেখা ও শিফট")) {
            Toggle(L.t("Tenkey (numeric) time input", "নম্বর দিয়ে সময় লেখা"), isOn: $tenkeyTimeInput)
            Toggle(L.t("Spot baito (shifts without a workplace)", "স্পট বাইতো (কাজের জায়গা ছাড়া শিফট)"), isOn: $spotBaitoEnabled)
        }
    }

    @ViewBuilder
    private var notificationsSection: some View {
        Section(L.t("Notifications", "নোটিফিকেশন")) {
            Toggle(L.t("Shift reminders (1 hour before)", "শিফটের মনে করিয়ে দেওয়া (১ ঘণ্টা আগে)"), isOn: $shiftReminders)
            Toggle(L.t("Payday notices", "বেতনের দিনের খবর"), isOn: $paydayNotices)
        }
        .onChange(of: shiftReminders) { _, _ in rescheduleNotifications() }
        .onChange(of: paydayNotices) { _, _ in rescheduleNotifications() }
    }

    @ViewBuilder
    private var visaSection: some View {
        Section {
            Toggle(L.t("Student hours guard", "ছাত্রদের ঘণ্টার সীমা"), isOn: $studentGuardEnabled)
            if studentGuardEnabled {
                Stepper("Weekly limit: \(Int(weeklyLimitHours))h",
                        value: $weeklyLimitHours, in: 1...60, step: 1)
                Toggle(L.t("Break mode (40h limit)", "ব্রেক মোড (৪০ ঘণ্টা সীমা)"), isOn: $breakModeEnabled)
            }
        } header: {
            Text(L.t("Visa hours", "ভিসার ঘণ্টা"))
        } footer: {
            Text("International students in Japan may generally work up to 28 hours per week while school is in session, and up to 40 hours per week during long school breaks. This is a reminder only — always check your own visa conditions.")
        }
    }

    @ViewBuilder
    private var toolsSection: some View {
        Section(L.t("Tools", "টুলস")) {
            NavigationLink {
                ShiftListView()
            } label: {
                Label(L.t("Shift list", "শিফটের তালিকা"), systemImage: "list.bullet.rectangle")
            }
            NavigationLink {
                HoursSummaryView()
            } label: {
                Label(L.t("Work-hours summary", "কাজের ঘণ্টার হিসাব"), systemImage: "clock.badge.checkmark")
            }
            Button {
                showingCalculator = true
            } label: {
                Label(L.t("Calculator", "ক্যালকুলেটর"), systemImage: "plus.forwardslash.minus")
            }
            ShareLink(
                item: CSVExporter.makeCSV(shifts: shifts, bonuses: bonuses),
                preview: SharePreview("Arubaito shifts CSV")
            ) {
                Label(L.t("Export shifts as CSV", "CSV হিসেবে শিফট পাঠাও"), systemImage: "square.and.arrow.up")
            }
            duplicateCleanupRow
        }
    }

    /// Manual re-run of the duplicate cleanup, with live count.
    @ViewBuilder
    private var duplicateCleanupRow: some View {
        let duplicateCount = ShiftDuplicateCleanup.duplicateCount(in: shifts)
        Button(role: .destructive) {
            showingDuplicateConfirm = true
        } label: {
            Label(
                duplicateCount > 0
                    ? L.t("Remove duplicate shifts (\(duplicateCount))",
                          "একই শিফটের কপি মুছো (\(duplicateCount))")
                    : L.t("Remove duplicate shifts", "একই শিফটের কপি মুছো"),
                systemImage: "doc.on.doc")
        }
        .disabled(duplicateCount == 0)
        if let duplicateResult {
            Text(duplicateResult)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var aboutSection: some View {
        Section(L.t("About", "সম্পর্কে")) {
            LabeledContent(L.t("App", "অ্যাপ"), value: "Arubaito")
            LabeledContent(L.t("Version", "ভার্সন"), value: "1.1")
            Text("Track shifts, calculate pay with Japan's night/overtime/holiday premiums, watch the income walls, and stay inside your student work-hour limit. No ads, no premium locks.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showingOnboarding = true
            } label: {
                Label(L.t("Run setup again", "আবার সেটআপ করো"), systemImage: "sparkles")
            }
        }
    }

    private func rescheduleNotifications() {
        if shiftReminders || paydayNotices {
            NotificationManager.requestAuthorization()
        }
        NotificationManager.reschedule(
            shifts: shifts, workplaces: workplaces,
            shiftReminders: shiftReminders, paydayNotices: paydayNotices,
            currencySymbol: currencySymbol)
    }
}
