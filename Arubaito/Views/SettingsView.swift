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
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.monthlyGoal) private var monthlyGoal = 100000.0
    @AppStorage(SettingsKey.shiftReminders) private var shiftReminders = false
    @AppStorage(SettingsKey.paydayNotices) private var paydayNotices = false
    // Reminder keys live in ReminderManager (string literals there);
    // values: "settings.homeStation" / "settings.workDayReminder" /
    // "settings.leaveHomeAlert".
    @AppStorage(ReminderManager.homeStationKey) private var homeStation = ""
    @AppStorage(ReminderManager.workDayReminderKey) private var workDayReminder = false
    @AppStorage(ReminderManager.leaveHomeAlertKey) private var leaveHomeAlert = false
    @AppStorage(TransitService.apiKeyKey) private var googleMapsAPIKey = ""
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
    @State private var homeStationRescheduleTask: Task<Void, Never>?
    // Notification / API test tools.
    @AppStorage(TransitService.lastFetchKey) private var lastFetchData = Data()
    @State private var testWorkplaceID = ""
    @State private var testShiftID = ""
    @State private var testingTrain = false
    @State private var trainTestResult: (success: Bool, text: String)?
    @State private var reminderTestResult: String?
    @State private var pendingReminderText: String?
    @ObservedObject private var auth = AuthService.shared
    @ObservedObject private var sync = SyncService.shared
    @State private var showingRestoreConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                workSection.refRows()
                accountSection.refRows()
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
            NavigationLink {
                PayslipView()
            } label: {
                Label(L.t("Payslip checker", "পে-স্লিপ চেকার"), systemImage: "doc.text.magnifyingglass")
            }
            Button {
                showingCalculator = true
            } label: {
                Label(L.t("Calculator", "ক্যালকুলেটর"), systemImage: "plus.forwardslash.minus")
            }
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        Section(L.t("Account", "অ্যাকাউন্ট")) {
            if let email = auth.signedInEmail {
                LabeledContent(L.t("Signed in", "লগইন করা"), value: email)
                Button {
                    sync.syncNow()
                } label: {
                    Label(L.t("Sync now", "এখন sync করো"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(sync.isSyncing)
                Button(role: .destructive) {
                    showingRestoreConfirm = true
                } label: {
                    Label(L.t("Restore from server", "সার্ভার থেকে ফিরিয়ে আনো"),
                          systemImage: "icloud.and.arrow.down")
                }
                .disabled(sync.isSyncing)
                .confirmationDialog(
                    L.t("Replace this phone's data with the server copy?",
                        "এই ফোনের ডেটা সার্ভারের কপি দিয়ে বদলে দিবে?"),
                    isPresented: $showingRestoreConfirm,
                    titleVisibility: .visible) {
                    Button(L.t("Restore", "ফিরিয়ে আনো"), role: .destructive) {
                        sync.restoreFromServer()
                    }
                    Button(L.t("Cancel", "বাতিল"), role: .cancel) {}
                }
                if !sync.statusText.isEmpty {
                    Text(sync.statusText)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(L.t("Sign out", "লগআউট")) { auth.signOut() }
            } else if auth.isConfigured {
                Button {
                    auth.signInWithGoogle()
                } label: {
                    Label(L.t("Continue with Google", "Google দিয়ে লগইন"),
                          systemImage: "person.crop.circle")
                }
                if !auth.statusText.isEmpty {
                    Text(auth.statusText)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(L.t("Login saves your shifts and settings to the server, so a new phone can restore them. Payslip photos sync too — or choose Google Drive when saving a payslip.",
                         "লগইন করলে শিফট আর সেটিংস সার্ভারে সেভ হবে, নতুন ফোনে ফিরিয়ে আনা যাবে। পে-স্লিপের ছবিও sync হবে — অথবা পে-স্লিপ সেভের সময় Google Drive বেছে নাও।"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label(L.t("Google login: setup needed", "Google লগইন: সেটআপ বাকি"),
                      systemImage: "person.crop.circle.badge.exclamationmark")
                Text(L.t("Data is saved on this phone for now. Server sync starts after the Supabase setup is finished.",
                         "এখন ডেটা এই ফোনেই সেভ থাকে। Supabase সেটআপ শেষ হলে সার্ভার sync চালু হবে।"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func refreshPendingDiagnostic() {
        // Reschedule first, then report what iOS actually holds.
        rescheduleNotifications(requestAuthorization: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            ReminderManager.pendingDiagnostic { count, nextFire, nextTitle in
                if count == 0 {
                    pendingReminderText = L.t(
                        "Scheduled auto reminders: 0 — check the toggles above and that you have upcoming shifts.",
                        "সেট করা অটো রিমাইন্ডার: ০ — উপরের toggle আর সামনের শিফট আছে কিনা দেখো।")
                } else if let nextFire {
                    pendingReminderText = L.t(
                        "Scheduled auto reminders: \(count). Next: \(nextTitle ?? "") \(Self.testTime(nextFire)).",
                        "সেট করা অটো রিমাইন্ডার: \(count)টা। পরেরটা: \(nextTitle ?? "") \(Self.testTime(nextFire))।")
                } else {
                    pendingReminderText = L.t(
                        "Scheduled auto reminders: \(count).",
                        "সেট করা অটো রিমাইন্ডার: \(count)টা।")
                }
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
                        themeStore.select(theme)
                        Haptics.selection()
                    } label: {
                        ZStack {
                            Circle().fill(theme.accent)
                                .frame(width: 40, height: 40)
                            if themeStore.theme == theme {
                                Image(systemName: "checkmark")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(theme.onAccent)
                            }
                        }
                        .overlay(
                            Circle().stroke(
                                themeStore.theme == theme ? DS.accentDark : DS.hairline,
                                lineWidth: themeStore.theme == theme ? 2 : 0.5)
                            .frame(width: 46, height: 46)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.title)
                }
            }
            .padding(.vertical, 4)
            Text(themeStore.theme.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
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
            Toggle(L.t("Show worked / scheduled split", "করা/ঠিক করা কাজ আলাদা দেখাও"), isOn: $showWorkedSplit).tint(DS.accent)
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
            Toggle(L.t("Tenkey (numeric) time input", "নম্বর দিয়ে সময় লেখা"), isOn: $tenkeyTimeInput).tint(DS.accent)
            Toggle(L.t("Spot baito (shifts without a workplace)", "স্পট বাইতো (কাজের জায়গা ছাড়া শিফট)"), isOn: $spotBaitoEnabled).tint(DS.accent)
        }
    }

    @ViewBuilder
    private var notificationsSection: some View {
        Section {
            Toggle(L.t("Work-day reminder (10:00 AM)", "কাজের দিনের রিমাইন্ডার (সকাল ১০টা)"), isOn: $workDayReminder).tint(DS.accent)
            Toggle(L.t("Leave-home alert (train)", "বাসা থেকে বের হওয়ার অ্যালার্ট (ট্রেন)"), isOn: $leaveHomeAlert).tint(DS.accent)
            StationAutocompleteField(
                label: L.t("Home station", "বাসার স্টেশন"),
                placeholder: "Station (e.g. Ikebukuro)",
                text: $homeStation,
                noKeyHint: L.t("Add the Google Maps API key below for station suggestions like Google Maps.",
                               "Google Maps-এর মতো স্টেশন সাজেশনের জন্য নিচে Google Maps API key বসাও।"))
            VStack(alignment: .leading, spacing: 6) {
                Text(L.t("Exact trains: Yahoo Transit (no API key needed)",
                         "ঠিক ট্রেন: Yahoo Transit (API key লাগবে না)"))
                SecureField("AIza…", text: $googleMapsAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .refValuePill()
                Text(L.t("Set home + work stations and leave-home alerts show the exact train from Yahoo Transit. The Google key below is optional, only for station-name suggestions.",
                         "বাসা + কাজের স্টেশন বসালেই Yahoo Transit থেকে ঠিক ট্রেন দেখাবে। নিচের Google key ঐচ্ছিক, শুধু স্টেশনের নাম সাজেশনের জন্য।"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(L.t("Shift reminders (1 hour before)", "শিফটের মনে করিয়ে দেওয়া (১ ঘণ্টা আগে)"), isOn: $shiftReminders).tint(DS.accent)
            Toggle(L.t("Payday notices", "বেতনের দিনের খবর"), isOn: $paydayNotices).tint(DS.accent)
            notificationTestRows
        } header: {
            Text(L.t("Notifications", "নোটিফিকেশন"))
        } footer: {
            Text("Work-day reminder comes at 10:00 AM on the shift day (the evening before for shifts starting by 10:00). The leave-home alert fires 10 minutes before you must leave, using each workplace's work station, travel time and buffer — set those in Workplaces. Tapping it opens Google Maps transit directions from your home station.")
        }
        .onChange(of: workDayReminder) { _, _ in rescheduleNotifications() }
        .onChange(of: leaveHomeAlert) { _, _ in rescheduleNotifications() }
        .onChange(of: shiftReminders) { _, _ in rescheduleNotifications() }
        .onChange(of: paydayNotices) { _, _ in rescheduleNotifications() }
        .onChange(of: googleMapsAPIKey) { _, _ in
            homeStationRescheduleTask?.cancel()
            homeStationRescheduleTask = Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled else { return }
                _ = await TransitService.refreshUpcoming(shifts: shifts)
                rescheduleNotifications(requestAuthorization: false)
                SnapshotRefresher.refresh(in: modelContext)
            }
        }
        .onChange(of: homeStation) { _, _ in
            // Debounce: reschedule once typing pauses, and never
            // prompt for permission just for editing the station.
            // A new home station also invalidates cached train
            // plans, so refetch them before rescheduling.
            homeStationRescheduleTask?.cancel()
            homeStationRescheduleTask = Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled else { return }
                _ = await TransitService.refreshUpcoming(shifts: shifts)
                rescheduleNotifications(requestAuthorization: false)
                SnapshotRefresher.refresh(in: modelContext)
            }
        }
    }

    // MARK: - Notification / API test tools

    /// Workplaces that can be train-tested (work station set).
    private var testableWorkplaces: [Workplace] {
        workplaces.filter {
            !$0.workStation.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private var selectedTestWorkplace: Workplace? {
        testableWorkplaces.first { $0.id.uuidString == testWorkplaceID }
            ?? testableWorkplaces.first
    }

    /// Next ~10 future shifts (any workplace with a work station),
    /// soonest first. The test checks the selected one, so the
    /// time shown always matches a shift the user can see —
    /// previously it silently used the first workplace's next
    /// shift, which could be a night shift days away.
    private var testableShifts: [Shift] {
        let now = Date()
        return Array(shifts
            .filter { shift in
                !shift.isPaidLeave && shift.start > now
                    && !(shift.workplace?.workStation
                        .trimmingCharacters(in: .whitespaces).isEmpty ?? true)
            }
            .sorted { $0.start < $1.start }
            .prefix(10))
    }

    private var selectedTestShift: Shift? {
        testableShifts.first { $0.id.uuidString == testShiftID }
            ?? testableShifts.first
    }

    private static func shiftLabel(_ shift: Shift) -> String {
        "\(testTime(shift.start)) · \(shift.displayName)"
    }

    private var lastFetch: TransitService.LastFetch? {
        try? JSONDecoder().decode(TransitService.LastFetch.self,
                                  from: lastFetchData)
    }

    @ViewBuilder
    private var notificationTestRows: some View {
        // Each control is its own Form row: bundling them in one
        // VStack cell made the workplace Picker swallow taps meant
        // for the buttons below it.
        Group {
            Text(L.t("Test notifications & train API",
                     "নোটিফিকেশন ও ট্রেন API টেস্ট"))
                .font(.subheadline.weight(.semibold))

            // API status line: last Routes API fetch, ok or reason.
            if let lastFetch {
                Label {
                    Text(L.t("Last train check \(Self.testTime(lastFetch.date)): ",
                             "শেষ ট্রেন চেক \(Self.testTime(lastFetch.date)): ")
                         + lastFetch.message)
                        .font(.caption)
                        .foregroundStyle(lastFetch.success ? .secondary : DS.danger)
                } icon: {
                    Image(systemName: lastFetch.success
                          ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(lastFetch.success ? DS.accentDark : DS.danger)
                }
            } else {
                Text(L.t("Train API not checked yet — tap Test train alert.",
                         "ট্রেন API এখনো চেক হয়নি — Test train alert চাপো।"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !testableShifts.isEmpty {
                Picker(L.t("Test shift", "টেস্টের শিফট"),
                       selection: $testShiftID) {
                    ForEach(testableShifts) { shift in
                        Text(Self.shiftLabel(shift))
                            .tag(shift.id.uuidString)
                    }
                }
                .pickerStyle(.menu)
                .onAppear {
                    if testShiftID.isEmpty,
                       let first = testableShifts.first {
                        testShiftID = first.id.uuidString
                    }
                }
            } else if testableWorkplaces.count > 1 {
                Picker(L.t("Test workplace", "টেস্টের কাজের জায়গা"),
                       selection: $testWorkplaceID) {
                    ForEach(testableWorkplaces) { place in
                        Text("\(place.name) · \(place.workStation)")
                            .tag(place.id.uuidString)
                    }
                }
                .pickerStyle(.menu)
                .onAppear {
                    if testWorkplaceID.isEmpty,
                       let first = testableWorkplaces.first {
                        testWorkplaceID = first.id.uuidString
                    }
                }
            }

            Button {
                testTrainAlert()
            } label: {
                HStack {
                    Label(L.t("Test train alert", "ট্রেন অ্যালার্ট টেস্ট"),
                          systemImage: "tram.fill")
                    if testingTrain {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(testingTrain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            if let trainTestResult {
                Text(trainTestResult.text)
                    .font(.caption)
                    .foregroundStyle(trainTestResult.success ? .secondary : DS.danger)
            }

            Button {
                testReminder()
            } label: {
                Label(L.t("Test reminder", "রিমাইন্ডার টেস্ট"),
                      systemImage: "bell.badge")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            if let reminderTestResult {
                Text(reminderTestResult)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let pendingReminderText {
                Text(pendingReminderText)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button {
                refreshPendingDiagnostic()
            } label: {
                Label(L.t("Check scheduled reminders", "সেট করা রিমাইন্ডার দেখো"),
                      systemImage: "list.bullet.clipboard")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }

    private static func testTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE MMM d HH:mm"
        return formatter.string(from: date)
    }

    /// Call the Routes API right now for home -> selected workplace
    /// (next shift there, else arrive in 2 hours), show the exact
    /// train or the plain error, and on success fire the same
    /// leave-home notification in 10 seconds.
    private func testTrainAlert() {
        let home = homeStation.trimmingCharacters(in: .whitespaces)
        guard !home.isEmpty else {
            trainTestResult = (false, L.t(
                "Set your home station above first.",
                "আগে উপরে বাসার স্টেশন বসাও।"))
            return
        }
        let shift = selectedTestShift
        guard let workplace = shift?.workplace ?? selectedTestWorkplace else {
            trainTestResult = (false, L.t(
                "No workplace has a work station yet — set one in Workplaces.",
                "কোনো কাজের জায়গায় স্টেশন বসানো নেই — Workplaces-এ বসাও।"))
            return
        }
        let now = Date()
        let arrival = shift?.start ?? now.addingTimeInterval(2 * 3600)
        let shiftText = shift.map {
            "Shift \(Self.testTime($0.start)) \($0.displayName): "
        } ?? ""
        let workStation = workplace.workStation
            .trimmingCharacters(in: .whitespaces)
        let buffer = max(0, workplace.bufferMinutes)
        let workplaceName = workplace.name

        testingTrain = true
        trainTestResult = nil
        Task {
            let result = await TransitService.testRoute(
                homeStation: home, workStation: workStation,
                arrival: arrival, bufferMinutes: buffer)
            testingTrain = false
            switch result {
            case .success(let plan):
                var userInfo: [String: Any] = [:]
                if let url = ReminderManager.mapsURL(
                    homeStation: home, workStation: workStation) {
                    userInfo[ReminderManager.mapsURLUserInfoKey] = url.absoluteString
                }
                var body = "\(plan.summary) for \(workplaceName)"
                if let weather = WeatherService.cachedDay(for: arrival) {
                    body += ". \(weather.notificationText)"
                }
                ReminderManager.scheduleTestNotification(
                    id: "train", title: "Leave home soon (test)",
                    body: body, delaySeconds: 10,
                    userInfo: userInfo) { delivered in
                    trainTestResult = (true, L.t(
                        "✓ \(shiftText)train \(TransitService.hhmm(plan.trainDeparture)) → arrive \(TransitService.hhmm(plan.arrival)). \(body). "
                            + (delivered
                               ? "Test notification coming in 10 seconds."
                               : "But notifications are off for Arubaito — turn them on in iOS Settings."),
                        "✓ \(shiftText)ট্রেন \(TransitService.hhmm(plan.trainDeparture)) → পৌঁছাবে \(TransitService.hhmm(plan.arrival))। \(body)। "
                            + (delivered
                               ? "১০ সেকেন্ডে টেস্ট নোটিফিকেশন আসবে।"
                               : "কিন্তু Arubaito-র নোটিফিকেশন বন্ধ — iOS Settings থেকে চালু করো।")))
                }
            case .failure(let error):
                trainTestResult = (false, "✗ " + shiftText + error.message)
            }
        }
    }

    /// Fire a work-day-reminder-style notification in 5 seconds,
    /// using the next real shift when there is one.
    private func testReminder() {
        let now = Date()
        var body: String
        var weatherDate = now
        if let next = shifts.first(where: { $0.end > now && !$0.isPaidLeave }) {
            body = "Work today: \(next.displayName) "
                + "\(TransitService.hhmm(next.start))-\(TransitService.hhmm(next.end))"
            weatherDate = next.start
        } else {
            body = "Work today: Konbini 17:00-22:00 (test)"
        }
        if let weather = WeatherService.cachedDay(for: weatherDate) {
            body += ". \(weather.notificationText)"
        }
        ReminderManager.scheduleTestNotification(
            id: "reminder", title: "Work today (test)",
            body: body, delaySeconds: 5) { delivered in
            reminderTestResult = delivered
                ? L.t("Test reminder coming in 5 seconds.",
                      "৫ সেকেন্ডে টেস্ট রিমাইন্ডার আসবে।")
                : L.t("Notifications are off for Arubaito — turn them on in iOS Settings.",
                      "Arubaito-র নোটিফিকেশন বন্ধ — iOS Settings থেকে চালু করো।")
        }
    }

    @ViewBuilder
    private var visaSection: some View {
        Section {
            Toggle(L.t("Student hours guard", "ছাত্রদের ঘণ্টার সীমা"), isOn: $studentGuardEnabled).tint(DS.accent)
            if studentGuardEnabled {
                Stepper("Weekly limit: \(Int(weeklyLimitHours))h",
                        value: $weeklyLimitHours, in: 1...60, step: 1)
                Toggle(L.t("Break mode (40h limit)", "ব্রেক মোড (৪০ ঘণ্টা সীমা)"), isOn: $breakModeEnabled).tint(DS.accent)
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

    private func rescheduleNotifications(requestAuthorization: Bool = true) {
        if requestAuthorization,
           workDayReminder || leaveHomeAlert || shiftReminders || paydayNotices {
            ReminderManager.requestAuthorization()
        }
        ReminderManager.reschedule(
            shifts: shifts, workplaces: workplaces,
            settings: ReminderManager.Settings(
                workDayReminder: workDayReminder,
                leaveHomeAlert: leaveHomeAlert,
                shiftReminders: shiftReminders,
                paydayNotices: paydayNotices,
                homeStation: homeStation,
                currencySymbol: currencySymbol))
    }
}
