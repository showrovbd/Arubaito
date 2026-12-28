import SwiftUI
import SwiftData

/// Calendar tab, modelled on the reference app: theme-colour gradient
/// header, big white hairline-grid month card, lavender page below with
/// the selected day's detail.
///
/// Performance notes (this screen used to hang):
/// - Everything the body needs is computed ONCE per body evaluation in
///   `prepare()` into dictionaries / value models and passed down.
///   Day cells never filter `allShifts` (that was 42 full scans per
///   render) and never call `PayEngine`.
/// - Day cells are `Equatable` value-model views, so changing the
///   selection only re-renders the two affected cells.
/// - Flat fills only: no glass/material/shadow on cells or rows, and
///   no spring animations on selection or month change.
/// - The widget snapshot is written on appear and when the shift count
///   changes only — never from `onChange(of: monthPay)`, which could
///   feed back into rendering.
struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @Query(sort: \DayEntry.date) private var dayEntries: [DayEntry]

    @AppStorage(SettingsKey.weekStartDay) private var weekStartDay = 2
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.showTimeOnCalendar) private var showTimeOnCalendar = true
    @AppStorage(SettingsKey.studentGuardEnabled) private var studentGuardEnabled = true
    @AppStorage(SettingsKey.weeklyLimitHours) private var weeklyLimitHours = 28.0
    @AppStorage(SettingsKey.breakModeEnabled) private var breakModeEnabled = false
    // Observing the theme key re-renders this tab live when the
    // picker changes it; the value also feeds DayCellModel so the
    // equatable day cells repaint in the new palette.
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.sunshine.rawValue
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.showWorkedSplit) private var showWorkedSplit = true
    // Observing transit status / home station refreshes the train card
    // as soon as a background Routes API fetch finishes or station changes.
    @AppStorage(TransitService.lastFetchKey) private var lastFetchData = Data()
    @AppStorage(ReminderManager.homeStationKey) private var homeStation = ""

    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())
    @State private var selectedDay: Date?
    @State private var editingShift: Shift?
    @State private var addingShiftOn: IdentifiableDate?
    @State private var showingRecurring = false
    @State private var bonusOn: IdentifiableDate?
    @State private var planOn: IdentifiableDate?
    @State private var memoOn: IdentifiableDate?
    @State private var quickAddOn: IdentifiableDate?
    @State private var showingWorkplaces = false
    @ObservedObject private var weather = WeatherService.shared

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay
        return cal
    }

    private var effectiveLimit: Double { breakModeEnabled ? 40 : weeklyLimitHours }

    // MARK: - Precomputed data (once per body evaluation)

    private struct PreparedData {
        var cellModels: [DayCellModel] = []
        var weekdaySymbols: [String] = []
        var weekdayNumbers: [Int] = []          // 1 = Sunday ... 7 = Saturday, per column
        var monthPay: Double = 0
        var monthHours: Double = 0
        var monthShiftCount: Int = 0
        var workedPay: Double = 0
        var scheduledPay: Double = 0
        var weekHours: Double = 0
        var selectedDay: Date = Date()
        var selectedShifts: [Shift] = []
        var selectedShiftPay: [UUID: Double] = [:]
        var selectedEntries: [DayEntry] = []
        var selectedBonuses: [BonusEntry] = []
        var selectedTotal: Double = 0
        var selectedHoliday: String?
    }

    private func prepare() -> PreparedData {
        let cal = calendar
        let now = Date()
        let mode = CalendarDisplayMode(rawValue: displayModeRaw) ?? .time
        let today = cal.startOfDay(for: now)
        let selected = selectedDay.map { cal.startOfDay(for: $0) } ?? today
        let weekInterval = cal.dateInterval(of: .weekOfYear, for: now)

        var data = PreparedData()
        data.selectedDay = selected
        data.weekdaySymbols = cal.orderedWeekdaySymbols(firstWeekday: weekStartDay)
        data.weekdayNumbers = (0..<7).map { ((weekStartDay - 1 + $0) % 7) + 1 }

        // Single pass over shifts: day buckets + month stats + week hours.
        var shiftsByDay: [Date: [Shift]] = [:]
        shiftsByDay.reserveCapacity(min(allShifts.count, 128))
        for shift in allShifts {
            shiftsByDay[cal.startOfDay(for: shift.start), default: []].append(shift)
            if cal.isDate(shift.start, equalTo: displayedMonth, toGranularity: .month) {
                data.monthShiftCount += 1
                data.monthHours += shift.paidHours
                if shift.end <= now { data.workedPay += shift.pay }
                else { data.scheduledPay += shift.pay }
            }
            if let weekInterval, weekInterval.contains(shift.start) {
                data.weekHours += shift.paidHours
            }
        }
        var entriesByDay: [Date: [DayEntry]] = [:]
        for entry in dayEntries {
            entriesByDay[cal.startOfDay(for: entry.date), default: []].append(entry)
        }
        var bonusesByDay: [Date: [BonusEntry]] = [:]
        for bonus in bonuses {
            bonusesByDay[cal.startOfDay(for: bonus.date), default: []].append(bonus)
        }

        // The one PayEngine call per render.
        data.monthPay = PayEngine.monthTotal(month: displayedMonth, shifts: allShifts,
                                             workplaces: workplaces, bonuses: bonuses)

        // Selected-day detail, resolved from the buckets.
        data.selectedShifts = shiftsByDay[selected] ?? []
        data.selectedEntries = entriesByDay[selected] ?? []
        data.selectedBonuses = bonusesByDay[selected] ?? []
        data.selectedHoliday = JapaneseHolidays.name(for: selected)
        var total = 0.0
        for shift in data.selectedShifts {
            let pay = shift.pay
            data.selectedShiftPay[shift.id] = pay
            total += pay
        }
        for bonus in data.selectedBonuses { total += bonus.amount }
        data.selectedTotal = total

        // Cell models for the 42 grid days.
        let days = cal.daysInMonthGrid(for: displayedMonth)
        data.cellModels = days.enumerated().map { index, day in
            let dayShifts = shiftsByDay[day] ?? []
            let dayEntriesForCell = entriesByDay[day] ?? []
            var chips: [DayChip] = []
            var dots: [Color] = []
            if mode == .dot {
                dots = dayShifts.prefix(4).map { $0.displayColor }
                    + dayEntriesForCell.prefix(2).map { $0.color }
            } else {
                chips = dayShifts.prefix(2).map { shift in
                    DayChip(id: shift.id,
                            text: mode == .time ? shift.start.timeText : shift.displayName,
                            color: shift.displayColor)
                }
            }
            return DayCellModel(
                themeRaw: themeRaw,
                day: day,
                dayNumber: cal.component(.day, from: day),
                weekday: cal.component(.weekday, from: day),
                inMonth: cal.isDate(day, equalTo: displayedMonth, toGranularity: .month),
                isToday: day == today,
                isSelected: day == selected,
                holiday: JapaneseHolidays.name(for: day),
                chips: chips,
                dots: dots,
                extraCount: mode == .dot ? 0 : max(0, dayShifts.count - 2),
                shiftCount: dayShifts.count,
                weatherEmoji: weather.day(for: day)?.emoji,
                showTrailingLine: index % 7 != 6,
                showBottomLine: index < 35
            )
        }
        return data
    }

    // MARK: - Body

    var body: some View {
        let data = prepare()
        return NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    topSection(data)
                    detailSection(data)
                }
            }
            .background(DS.pageBackground)
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editingShift) { shift in
                ShiftEditorView(shift: shift)
            }
            .sheet(item: $addingShiftOn) { wrapper in
                ShiftEditorView(initialDate: wrapper.date)
            }
            .sheet(isPresented: $showingRecurring) {
                RecurringShiftView()
            }
            .sheet(item: $bonusOn) { wrapper in
                BonusEditorView(initialDate: wrapper.date)
            }
            .sheet(item: $planOn) { wrapper in
                DayEntryEditorView(kind: .plan, initialDate: wrapper.date)
            }
            .sheet(item: $memoOn) { wrapper in
                DayEntryEditorView(kind: .memo, initialDate: wrapper.date)
            }
            .sheet(item: $quickAddOn) { wrapper in
                QuickAddView(day: wrapper.date)
            }
            .sheet(isPresented: $showingWorkplaces) {
                NavigationStack { WorkplacesView() }
            }
            .onAppear {
                weather.loadIfNeeded()
                if selectedDay == nil { selectedDay = calendar.startOfDay(for: Date()) }
                writeWidgetSnapshot(precomputed: data)
            }
            .onChange(of: allShifts.count) { _, _ in
                SnapshotRefresher.syncAfterChange(in: modelContext)
            }
        }
    }

    // MARK: - Theme header + calendar card

    private func topSection(_ data: PreparedData) -> some View {
        VStack(spacing: 0) {
            headerRow(data)
            // Compact month pay under the title (reference has no pay
            // card). Two short lines so it can never truncate into or
            // overlap the weekday row, even with huge totals.
            VStack(alignment: .leading, spacing: 2) {
                Text(payLineTop(data))
                if showWorkedSplit {
                    Text(payLineSplit(data))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.65))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 36)
            .padding(.top, 2)
            weekdayRow(data)
                .padding(.top, 14)
                .padding(.bottom, 6)
            monthGrid(data)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                stops: [
                    .init(color: DS.headerTop, location: 0),
                    .init(color: DS.headerBottom, location: 0.45),
                    .init(color: DS.pageBackground, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }

    private func headerRow(_ data: PreparedData) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button { moveMonth(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L.t("Previous month", "আগের মাস"))

            Button { jumpToToday() } label: {
                Text(displayedMonth.formatted(.dateTime.year().month(.wide)))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .accessibilityLabel(L.t("Jump to today", "আজকে যাও"))

            Button { moveMonth(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L.t("Next month", "পরের মাস"))

            Spacer(minLength: 4)
            displayModeMenu
            addMenu(day: data.selectedDay)
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
    }

    private func payLineTop(_ data: PreparedData) -> String {
        "\(L.t("Expected", "সম্ভাব্য")) \(MoneyFormatter.string(data.monthPay, symbol: currencySymbol))"
            + " · \(MoneyFormatter.hours(data.monthHours)) · \(data.monthShiftCount) \(L.t("shifts", "শিফট"))"
    }

    private func payLineSplit(_ data: PreparedData) -> String {
        "\(L.t("Worked", "হয়েছে")) \(MoneyFormatter.string(data.workedPay, symbol: currencySymbol))"
            + " / \(L.t("Scheduled", "আসছে")) \(MoneyFormatter.string(data.scheduledPay, symbol: currencySymbol))"
    }

    /// Small dark pill (reference top-right) switching dot / time / name.
    private var displayModeMenu: some View {
        Menu {
            ForEach(CalendarDisplayMode.allCases) { mode in
                Button { displayModeRaw = mode.rawValue } label: {
                    Label(mode.title,
                          systemImage: displayModeRaw == mode.rawValue ? "checkmark" : modeIcon(mode))
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(DS.onDeepFill)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(DS.deepFill))
        }
        .accessibilityLabel(L.t("Calendar display", "ক্যালেন্ডার দেখানো"))
    }

    private func modeIcon(_ mode: CalendarDisplayMode) -> String {
        switch mode {
        case .dot: return "circle.grid.2x2"
        case .time: return "clock"
        case .name: return "textformat"
        }
    }

    private func weekdayRow(_ data: PreparedData) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(data.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(weekdayColor(data.weekdayNumbers[index]))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 2)
    }

    private func weekdayColor(_ weekday: Int) -> Color {
        switch weekday {
        case 1: return DS.sunday
        case 7: return DS.saturday
        default: return .primary
        }
    }

    private func monthGrid(_ data: PreparedData) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let index = row * 7 + column
                        if index < data.cellModels.count {
                            let model = data.cellModels[index]
                            DayCellView(model: model) {
                                Haptics.selection()
                                selectedDay = model.day
                            }
                            .equatable()
                        }
                    }
                }
            }
        }
        .background(DS.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(DS.hairline, lineWidth: 0.5)
        )
        .gesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width < -40 { moveMonth(by: 1) }
                    else if value.translation.width > 40 { moveMonth(by: -1) }
                }
        )
    }

    private func moveMonth(by value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = calendar.startOfMonth(for: next)
        }
    }

    private func jumpToToday() {
        let now = Date()
        displayedMonth = calendar.startOfMonth(for: now)
        selectedDay = calendar.startOfDay(for: now)
    }

    // MARK: - Below the calendar (lavender)

    private func detailSection(_ data: PreparedData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if studentGuardEnabled {
                studentGuardStrip(data)
            }
            dayDetailHeader(data)
            weatherLine(data)
            trainCard(data)
            dayDetailBody(data)
            bottomButtons(day: data.selectedDay)
                .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 90) // floating pill tab bar clearance
    }

    /// Compact student-hours strip (was a big glass card with a ring).
    private func studentGuardStrip(_ data: PreparedData) -> some View {
        let limit = effectiveLimit
        let ratio = limit > 0 ? data.weekHours / limit : 0
        let tint: Color = ratio >= 1 ? DS.danger : (ratio >= 0.85 ? DS.warning : DS.accentDark)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(breakModeEnabled
                     ? L.t("Break mode · 40h limit", "ব্রেক মোড · ৪০ ঘণ্টা সীমা")
                     : L.t("Student hours this week", "এই সপ্তাহে কাজের ঘণ্টা"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(MoneyFormatter.hours(data.weekHours)) / \(MoneyFormatter.hours(limit))")
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(tint)
                        .frame(width: geo.size.width * min(max(ratio, 0), 1))
                }
            }
            .frame(height: 6)
            if ratio >= 1 {
                Text(L.t("Over the limit — check your visa conditions.", "সীমা ছাড়িয়ে গেছে — ভিসার শর্ত দেখে নাও।"))
                    .font(.caption.weight(.semibold)).foregroundStyle(DS.danger)
            } else if ratio >= 0.85 {
                Text(L.t("Close to the limit. Plan carefully.", "সীমার কাছাকাছি। হিসাব করে চলো।"))
                    .font(.caption.weight(.semibold)).foregroundStyle(DS.warning)
            } else {
                Text("\(MoneyFormatter.hours(max(0, limit - data.weekHours))) \(L.t("left this week", "বাকি এই সপ্তাহে"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(DS.cardBackground)
        )
    }

    private func dayDetailHeader(_ data: PreparedData) -> some View {
        let day = data.selectedDay
        let isToday = calendar.isDateInToday(day)
        return HStack(alignment: .center, spacing: 8) {
            Text("\(calendar.component(.day, from: day))")
                .font(.system(size: 22, weight: .bold, design: .rounded))
            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            if isToday {
                Text(L.t("Today", "আজ"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(DS.accentInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DS.accent))
            }
            if let holiday = data.selectedHoliday {
                Text(holiday)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.sunday)
                    .lineLimit(1)
            }
            Spacer()
            if data.selectedTotal != 0 {
                Text(MoneyFormatter.string(data.selectedTotal, symbol: currencySymbol))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .padding(.top, 2)
    }

    /// Weather for the selected day (Open-Meteo, Yokohama).
    @ViewBuilder
    private func weatherLine(_ data: PreparedData) -> some View {
        if let w = weather.day(for: data.selectedDay) {
            HStack(spacing: 8) {
                Text(w.emoji)
                Text(L.t("\(Int(w.tempMax.rounded()))° / \(Int(w.tempMin.rounded()))° · rain \(w.rainPercent)%\(w.rainPercent >= 50 ? " · take an umbrella" : "")",
                         "\(Int(w.tempMax.rounded()))° / \(Int(w.tempMin.rounded()))° · বৃষ্টি \(w.rainPercent)%\(w.rainPercent >= 50 ? " · ছাতা নাও" : "")"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 4)
        }
    }

    /// Real-time train for the selected day's first upcoming shift,
    /// when a Google Maps plan is cached (API key in Settings).
    /// Falls back to a compact leave-by card when commute stations
    /// and travel minutes are configured.
    @ViewBuilder
    private func trainCard(_ data: PreparedData) -> some View {
        let _ = lastFetchData
        let trimmedHome = homeStation.trimmingCharacters(in: .whitespacesAndNewlines)
        if let shift = data.selectedShifts.first(where: { $0.start > Date() && !$0.isPaidLeave }),
           let workplace = shift.workplace {
            let trimmedWork = workplace.workStation.trimmingCharacters(in: .whitespacesAndNewlines)
            if let plan = TransitService.cachedPlan(
                shiftID: shift.id,
                shiftStart: shift.start,
                workStation: trimmedWork,
                bufferMinutes: workplace.bufferMinutes) {
                let earlyMin = max(0, Int((shift.start.timeIntervalSince(plan.arrival) / 60).rounded()))
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        if let url = ReminderManager.mapsURL(
                            homeStation: plan.homeStation,
                            workStation: plan.workStation) {
                            openURL(url)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "tram.fill")
                                .foregroundStyle(DS.accentDark)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plan.routeText)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                let headsignPart = plan.headsign.map { " · toward \($0)" } ?? ""
                                let earlyPart = earlyMin > 0 ? " (\(earlyMin)m early)" : ""
                                Text(L.t(
                                    "Arrives \(TransitService.hhmm(plan.arrival))\(earlyPart)\(headsignPart) · \(shift.displayName) \(shift.start.timeText)",
                                    "পৌঁছাবে \(TransitService.hhmm(plan.arrival))\(earlyPart)\(headsignPart) · \(shift.displayName) \(shift.start.timeText)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    RouteMapView(plan: plan)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(DS.cardBackground))
            } else if !trimmedHome.isEmpty, !trimmedWork.isEmpty,
                      let fallbackLeave = ReminderManager.leaveBy(shift: shift, workplace: workplace) {
                Button {
                    if let url = ReminderManager.mapsURL(
                        homeStation: trimmedHome,
                        workStation: trimmedWork) {
                        openURL(url)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "tram.fill")
                            .foregroundStyle(DS.accentDark)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.t(
                                "Leave by \(TransitService.hhmm(fallbackLeave)) · \(trimmedHome) → \(trimmedWork)",
                                "\(TransitService.hhmm(fallbackLeave))-এর মধ্যে বের হও · \(trimmedHome) → \(trimmedWork)"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Text(L.t("Estimated commute · tap for Google Maps trains",
                                     "আনুমানিক সময় · ট্রেন দেখতে ট্যাপ করো"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(DS.cardBackground))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func dayDetailBody(_ data: PreparedData) -> some View {
        if workplaces.isEmpty {
            CalendarEmptyState(
                icon: "building.2",
                title: L.t("Register your workplace first", "আগে কাজের জায়গা যোগ করো"),
                subtitle: L.t("Add a workplace and shift management can start right away.",
                              "কাজের জায়গা যোগ করলেই শিফট ম্যানেজ করা শুরু করা যাবে।"),
                ctaTitle: L.t("Register workplace", "কাজের জায়গা যোগ করো")
            ) { showingWorkplaces = true }
        } else if data.selectedShifts.isEmpty && data.selectedEntries.isEmpty && data.selectedBonuses.isEmpty {
            CalendarEmptyState(
                icon: "moon.zzz",
                title: L.t("No shifts — day off.", "শিফট নেই — ছুটির দিন।"),
                subtitle: L.t("Nothing scheduled for this day yet.", "এই দিনে এখনো কিছু নেই।"),
                ctaTitle: L.t("Add shift", "শিফট যোগ করো")
            ) { addingShiftOn = IdentifiableDate(date: data.selectedDay) }
        }
        ForEach(data.selectedShifts) { shift in
            Button { editingShift = shift } label: {
                shiftRow(shift, pay: data.selectedShiftPay[shift.id] ?? 0)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    editingShift = shift
                } label: { Label(L.t("Edit shift", "শিফট বদলাও"), systemImage: "pencil") }
                Button(role: .destructive) {
                    modelContext.delete(shift)
                    try? modelContext.save()
                    ReminderManager.reschedule(
                        shifts: allShifts.filter { $0.id != shift.id },
                        workplaces: workplaces)
                } label: { Label(L.t("Delete shift", "শিফট মুছো"), systemImage: "trash") }
            }
        }
        ForEach(data.selectedEntries) { entry in
            entryRow(entry)
        }
        ForEach(data.selectedBonuses) { bonus in
            bonusRow(bonus)
        }
    }

    private func bottomButtons(day: Date) -> some View {
        HStack(spacing: 12) {
            whitePillButton(title: L.t("Shift", "শিফট"), icon: "plus") {
                addingShiftOn = IdentifiableDate(date: day)
            }
            whitePillButton(title: L.t("Quick add", "ঝটপট যোগ"), icon: "bolt.fill") {
                quickAddOn = IdentifiableDate(date: day)
            }
        }
    }

    private func whitePillButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Capsule().fill(DS.cardBackground))
            .overlay(Capsule().stroke(DS.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Day detail rows (flat white cards)

    private func flatCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(DS.cardBackground)
            )
    }

    private func shiftRow(_ shift: Shift, pay: Double) -> some View {
        flatCard {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(shift.displayColor)
                    .frame(width: 5)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(shift.displayColor).frame(width: 10, height: 10)
                        Text(shift.displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if shift.label != .none {
                            Text(shift.label.title)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(shift.label.color.opacity(0.18)))
                                .foregroundStyle(shift.label.color)
                        }
                        if shift.isPaidLeave {
                            Text(L.t("Paid leave", "বেতনসহ ছুটি"))
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("\(shift.start.timeText) – \(shift.end.timeText)\(shift.isOvernight ? " (+1)" : "") · break \(shift.breakMinutes)m")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !shift.memo.isEmpty {
                        Text(shift.memo)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(MoneyFormatter.string(pay, symbol: currencySymbol))
                        .font(.headline.weight(.bold))
                        .monospacedDigit()
                    Text(MoneyFormatter.hours(shift.paidHours))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func entryRow(_ entry: DayEntry) -> some View {
        flatCard {
            HStack(spacing: 10) {
                Image(systemName: entry.kind.icon)
                    .foregroundStyle(entry.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.subheadline.weight(.semibold))
                    if let start = entry.start {
                        Text("\(start.timeText)\(entry.end.map { " – \($0.timeText)" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(entry.kind.title)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                modelContext.delete(entry)
            } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
        }
    }

    private func bonusRow(_ bonus: BonusEntry) -> some View {
        flatCard {
            HStack(spacing: 10) {
                Image(systemName: "gift.fill").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bonus.title).font(.subheadline.weight(.semibold))
                    if let place = bonus.workplace {
                        Text(place.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("+" + MoneyFormatter.string(bonus.amount, symbol: currencySymbol))
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                modelContext.delete(bonus)
            } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
        }
    }

    // MARK: - Add menu (deep-fill circle, reference top-right)

    private func addMenu(day: Date) -> some View {
        Menu {
            Button { addingShiftOn = IdentifiableDate(date: day) } label: {
                Label(L.t("Add shift", "শিফট যোগ করো"), systemImage: "plus")
            }
            Button { quickAddOn = IdentifiableDate(date: day) } label: {
                Label(L.t("Quick add (favorites)", "ঝটপট যোগ (পছন্দের)"), systemImage: "bolt.fill")
            }
            Button { showingRecurring = true } label: {
                Label(L.t("Recurring shift", "নিয়মিত শিফট"), systemImage: "repeat")
            }
            Button { bonusOn = IdentifiableDate(date: day) } label: {
                Label(L.t("Bonus / allowance", "বোনাস / ভাতা"), systemImage: "gift.fill")
            }
            Button { planOn = IdentifiableDate(date: day) } label: {
                Label(L.t("Add plan", "প্ল্যান যোগ করো"), systemImage: "calendar.badge.plus")
            }
            Button { memoOn = IdentifiableDate(date: day) } label: {
                Label(L.t("Add memo", "মেমো যোগ করো"), systemImage: "note.text")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DS.onDeepFill)
                .frame(width: 34, height: 34)
                .background(Circle().fill(DS.deepFill))
        }
        .accessibilityLabel(L.t("Add", "যোগ করো"))
    }

    // MARK: - Widget snapshot

    /// Written on appear and on shift-count change only. Delegates to
    /// `SnapshotRefresher` (shared with App Intents) so the structured
    /// today/next/goal/week/theme fields stay in one code path; the
    /// precomputed month total is no longer reused because the refresher
    /// needs the current month, not necessarily the displayed one.
    private func writeWidgetSnapshot(precomputed: PreparedData?) {
        _ = precomputed
        SnapshotRefresher.refresh(
            shifts: allShifts, workplaces: workplaces, bonuses: bonuses,
            currencySymbol: currencySymbol,
            weekLimitHours: effectiveLimit,
            theme: AppTheme.current(themeRaw))
    }
}

// MARK: - Day cell (value model, equatable)

private struct DayChip: Identifiable, Equatable {
    let id: UUID
    let text: String
    let color: Color
}

private struct DayCellModel: Equatable {
    let themeRaw: String // palette version: theme change repaints cells
    let day: Date
    let dayNumber: Int
    let weekday: Int // 1 = Sunday ... 7 = Saturday
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let holiday: String?
    let chips: [DayChip]
    let dots: [Color]
    let extraCount: Int
    let shiftCount: Int
    let weatherEmoji: String?
    let showTrailingLine: Bool
    let showBottomLine: Bool
}

private struct DayCellView: View, Equatable {
    let model: DayCellModel
    let onTap: () -> Void

    static func == (lhs: DayCellView, rhs: DayCellView) -> Bool {
        lhs.model == rhs.model
    }

    private var numberColor: Color {
        let base: Color
        if model.holiday != nil || model.weekday == 1 {
            base = DS.sunday
        } else if model.weekday == 7 {
            base = DS.saturday
        } else {
            base = .primary
        }
        return model.inMonth ? base : base.opacity(0.35)
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 1) {
                Text("\(model.dayNumber)")
                    .font(.system(size: 15, weight: model.isToday || model.isSelected ? .bold : .medium))
                    .foregroundStyle(numberColor)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle().fill(model.isToday ? DS.todayFill : .clear)
                    )
                    .overlay(
                        Circle().stroke(
                            model.isToday && model.isSelected ? DS.accent : .clear,
                            lineWidth: 1.5
                        )
                    )
                if let holiday = model.holiday {
                    Text(holiday)
                        .font(.system(size: 6.5, weight: .medium))
                        .foregroundStyle(DS.sunday.opacity(model.inMonth ? 0.9 : 0.4))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(height: 8)
                } else {
                    Color.clear.frame(height: 8)
                }
                if let emoji = model.weatherEmoji {
                    Text(emoji).font(.system(size: 9)).frame(height: 11)
                }
                markers
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .background(model.isSelected ? DS.selectedFill : Color.clear)
            .overlay(alignment: .trailing) {
                if model.showTrailingLine {
                    Rectangle().fill(DS.hairline).frame(width: 0.5)
                }
            }
            .overlay(alignment: .bottom) {
                if model.showBottomLine {
                    Rectangle().fill(DS.hairline).frame(height: 0.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.day.dayText), \(model.shiftCount) shifts")
    }

    @ViewBuilder
    private var markers: some View {
        if !model.dots.isEmpty {
            HStack(spacing: 3) {
                ForEach(Array(model.dots.enumerated()), id: \.offset) { _, color in
                    Circle().fill(color).frame(width: 6, height: 6)
                }
            }
            .frame(height: 12)
        } else {
            VStack(spacing: 2) {
                ForEach(model.chips) { chip in
                    Text(chip.text)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(chip.color.opacity(0.25))
                        )
                }
                if model.extraCount > 0 {
                    Text("+\(model.extraCount)")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Empty state (local; reference building-icon style)

private struct CalendarEmptyState: View {
    let icon: String
    let title: String
    let subtitle: String
    let ctaTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(DS.todayFill)
                    .frame(width: 76, height: 76)
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .regular))
                    .foregroundStyle(DS.accentDark)
            }
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: action) {
                Text(ctaTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DS.accentInk)
                    .padding(.horizontal, 28)
                    .frame(height: 46)
                    .background(Capsule().fill(DS.accent))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 20)
    }
}

struct IdentifiableDate: Identifiable {
    let date: Date
    var id: TimeInterval { date.timeIntervalSince1970 }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        dateInterval(of: .month, for: date)?.start ?? startOfDay(for: date)
    }

    /// Six weeks of days covering the month, aligned to firstWeekday.
    func daysInMonthGrid(for month: Date) -> [Date] {
        let first = startOfMonth(for: month)
        let weekday = component(.weekday, from: first)
        let offset = (weekday - firstWeekday + 7) % 7
        guard let gridStart = date(byAdding: .day, value: -offset, to: first) else { return [] }
        return (0..<42).compactMap { date(byAdding: .day, value: $0, to: gridStart) }
    }

    func orderedWeekdaySymbols(firstWeekday: Int) -> [String] {
        let symbols = veryShortWeekdaySymbols // Sunday-first
        let start = max(0, min(6, firstWeekday - 1))
        return Array(symbols[start...] + symbols[..<start])
    }
}
