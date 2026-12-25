import SwiftUI
import SwiftData

struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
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
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.indigo.rawValue
    @AppStorage(SettingsKey.calendarDisplayMode) private var displayModeRaw = CalendarDisplayMode.time.rawValue
    @AppStorage(SettingsKey.showWorkedSplit) private var showWorkedSplit = true

    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())
    @State private var selectedDay: Date?
    @State private var editingShift: Shift?
    @State private var addingShiftOn: Date?
    @State private var showingRecurring = false
    @State private var bonusOn: Date?
    @State private var planOn: Date?
    @State private var memoOn: Date?
    @State private var quickAddOn: Date?

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay
        return cal
    }

    private var monthShifts: [Shift] {
        allShifts.filter { calendar.isDate($0.start, equalTo: displayedMonth, toGranularity: .month) }
    }

    private var monthPay: Double {
        PayEngine.monthTotal(month: displayedMonth, shifts: allShifts,
                             workplaces: workplaces, bonuses: bonuses)
    }
    private var monthHours: Double { monthShifts.reduce(0) { $0 + $1.paidHours } }

    /// Paid hours in the current week (respecting the week-start setting).
    private var weekHours: Double {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return allShifts
            .filter { interval.contains($0.start) }
            .reduce(0) { $0 + $1.paidHours }
    }

    private var effectiveLimit: Double { breakModeEnabled ? 40 : weeklyLimitHours }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    summaryHeader
                    if studentGuardEnabled { studentGuardCard }
                    monthGrid
                    if let selectedDay {
                        dayDetail(day: selectedDay)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(DS.pageBackground)
            .overlay(alignment: .bottomTrailing) {
                addMenu(day: selectedDay ?? Date(), prominent: true)
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
            .navigationTitle("Arubaito")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu(day: selectedDay ?? Date())
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(L.t("Today", "আজ")) {
                        withAnimation(.spring(duration: 0.4)) {
                            displayedMonth = calendar.startOfMonth(for: Date())
                            selectedDay = calendar.startOfDay(for: Date())
                        }
                    }
                }
            }
            .sheet(item: $editingShift) { shift in
                ShiftEditorView(shift: shift)
            }
            .sheet(item: Binding(
                get: { addingShiftOn.map { IdentifiableDate(date: $0) } },
                set: { addingShiftOn = $0?.date }
            )) { wrapper in
                ShiftEditorView(initialDate: wrapper.date)
            }
            .sheet(isPresented: $showingRecurring) {
                RecurringShiftView()
            }
            .sheet(item: Binding(
                get: { bonusOn.map { IdentifiableDate(date: $0) } },
                set: { bonusOn = $0?.date }
            )) { wrapper in
                BonusEditorView(initialDate: wrapper.date)
            }
            .sheet(item: Binding(
                get: { planOn.map { IdentifiableDate(date: $0) } },
                set: { planOn = $0?.date }
            )) { wrapper in
                DayEntryEditorView(kind: .plan, initialDate: wrapper.date)
            }
            .sheet(item: Binding(
                get: { memoOn.map { IdentifiableDate(date: $0) } },
                set: { memoOn = $0?.date }
            )) { wrapper in
                DayEntryEditorView(kind: .memo, initialDate: wrapper.date)
            }
            .sheet(item: Binding(
                get: { quickAddOn.map { IdentifiableDate(date: $0) } },
                set: { quickAddOn = $0?.date }
            )) { wrapper in
                QuickAddView(day: wrapper.date)
            }
            .onAppear {
                if selectedDay == nil { selectedDay = calendar.startOfDay(for: Date()) }
                writeWidgetSnapshot()
            }
            .onChange(of: allShifts.count) { _, _ in writeWidgetSnapshot() }
            .onChange(of: monthPay) { _, _ in writeWidgetSnapshot() }
        }
    }

    // MARK: - Header

    private var summaryHeader: some View {
        VStack(spacing: 14) {
            HStack {
                Button { moveMonth(by: -1) } label: {
                    Image(systemName: "chevron.left").font(.headline)
                }
                Spacer()
                Text(displayedMonth.formatted(.dateTime.year().month(.wide)))
                    .font(DSFont.title).tracking(-0.3)
                Spacer()
                Button { moveMonth(by: 1) } label: {
                    Image(systemName: "chevron.right").font(.headline)
                }
            }
            .foregroundStyle(.primary)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("Expected pay", "সম্ভাব্য বেতন"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(MoneyFormatter.string(monthPay, symbol: currencySymbol))
                        .font(DSFont.figure).tracking(-0.5).monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(MoneyFormatter.hours(monthHours))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("\(monthShifts.count) shifts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if showWorkedSplit {
                let split = PayEngine.workedVsScheduled(month: displayedMonth, shifts: allShifts)
                HStack(spacing: 14) {
                    Label("Worked \(MoneyFormatter.string(split.worked, symbol: currencySymbol))",
                          systemImage: "checkmark.circle.fill")
                    Label("Scheduled \(MoneyFormatter.string(split.scheduled, symbol: currencySymbol))",
                          systemImage: "clock.fill")
                    Spacer()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .glassSurface(cornerRadius: 24)
        .padding(.top, 8)
    }

    private func moveMonth(by value: Int) {
        withAnimation(.spring(duration: 0.4)) {
            if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
                displayedMonth = calendar.startOfMonth(for: next)
            }
        }
    }

    // MARK: - Student hours guard

    private var studentGuardCard: some View {
        let limit = effectiveLimit
        let ratio = limit > 0 ? weekHours / limit : 0
        let tint: Color = ratio >= 1 ? DS.danger : (ratio >= 0.85 ? DS.warning : AppTheme.current(themeRaw).color)
        return Card {
            HStack(spacing: 16) {
                ZStack {
                    ProgressRing(progress: ratio, tint: tint)
                        .frame(width: 64, height: 64)
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.caption.weight(.bold))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(breakModeEnabled ? L.t("Break mode · 40h limit", "ব্রেক মোড · ৪০ ঘণ্টা সীমা") : L.t("Student hours this week", "এই সপ্তাহে কাজের ঘণ্টা"))
                        .font(.subheadline.weight(.semibold))
                    Text("\(MoneyFormatter.hours(weekHours)) of \(MoneyFormatter.hours(limit))")
                        .font(.headline)
                    if ratio >= 1 {
                        Text(L.t("Over the limit — check your visa conditions.", "সীমা ছাড়িয়ে গেছে — ভিসার শর্ত দেখে নাও।"))
                            .font(.caption).foregroundStyle(DS.danger)
                    } else if ratio >= 0.85 {
                        Text(L.t("Close to the limit. Plan carefully.", "সীমার কাছাকাছি। হিসাব করে চলো।"))
                            .font(.caption).foregroundStyle(DS.warning)
                    } else {
                        Text("\(MoneyFormatter.hours(max(0, limit - weekHours))) left this week.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }

    // MARK: - Month grid

    private var monthGrid: some View {
        let days = calendar.daysInMonthGrid(for: displayedMonth)
        let symbols = calendar.orderedWeekdaySymbols(firstWeekday: weekStartDay)
        return Card {
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(days, id: \.self) { day in
                        dayCell(day)
                    }
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    if value.translation.width < -40 { moveMonth(by: 1) }
                    else if value.translation.width > 40 { moveMonth(by: -1) }
                }
        )
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: displayedMonth, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let dayShifts = allShifts.filter { calendar.isDate($0.start, inSameDayAs: day) }
        let holiday = JapaneseHolidays.name(for: day)
        let entries = dayEntries.filter { calendar.isDate($0.date, inSameDayAs: day) }
        let mode = CalendarDisplayMode(rawValue: displayModeRaw) ?? .time

        Button {
            Haptics.selection()
            withAnimation(.spring(duration: 0.3)) { selectedDay = day }
        } label: {
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.subheadline.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? .white
                        : holiday != nil ? DS.danger
                        : (inMonth ? .primary : .secondary.opacity(0.5)))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isToday ? Color.accentColor : .clear))

                VStack(spacing: 2) {
                    if mode == .dot {
                        HStack(spacing: 3) {
                            ForEach(dayShifts.prefix(4)) { shift in
                                Circle()
                                    .fill(shift.displayColor)
                                    .frame(width: 6, height: 6)
                            }
                            ForEach(entries.prefix(2)) { entry in
                                Circle()
                                    .fill(entry.color)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .frame(height: 12)
                    } else {
                        ForEach(dayShifts.prefix(2)) { shift in
                            Text(mode == .time ? shift.start.timeText : shift.displayName)
                                .font(.system(size: 8, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(shift.displayColor.opacity(0.22))
                                )
                                .foregroundStyle(.primary)
                        }
                        if dayShifts.count > 2 {
                            Text("+\(dayShifts.count - 2)")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let holiday {
                        Text(holiday)
                            .font(.system(size: 6, weight: .medium))
                            .foregroundStyle(DS.danger.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                .frame(height: 34, alignment: .top)
            }
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.dayText), \(dayShifts.count) shifts")
    }

    // MARK: - Selected day

    @ViewBuilder
    private func dayDetail(day: Date) -> some View {
        let dayShifts = allShifts.filter { calendar.isDate($0.start, inSameDayAs: day) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(day.dayText)
                        .font(.headline)
                    if let holiday = JapaneseHolidays.name(for: day) {
                        Text(holiday)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DS.danger)
                    }
                }
                Spacer()
                Button {
                    quickAddOn = day
                } label: {
                    Label(L.t("Quick add", "ঝটপট যোগ"), systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                }
                addMenu(day: day)
            }
            let entries = dayEntries.filter { calendar.isDate($0.date, inSameDayAs: day) }
            let dayBonuses = bonuses.filter { calendar.isDate($0.date, inSameDayAs: day) }
            if dayShifts.isEmpty && entries.isEmpty && dayBonuses.isEmpty {
                Card {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz")
                            .foregroundStyle(.secondary)
                        Text(L.t("No shifts — day off.", "শিফট নেই — ছুটির দিন।"))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            ForEach(dayShifts) { shift in
                Button { editingShift = shift } label: {
                    shiftRow(shift)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) {
                        modelContext.delete(shift)
                    } label: { Label(L.t("Delete shift", "শিফট মুছো"), systemImage: "trash") }
                }
            }
            ForEach(entries) { entry in
                Card {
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
            ForEach(dayBonuses) { bonus in
                Card {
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
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    Button(role: .destructive) {
                        modelContext.delete(bonus)
                    } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
                }
            }
        }
    }

    private func shiftRow(_ shift: Shift) -> some View {
        Card {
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
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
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
                    Text(MoneyFormatter.string(shift.pay, symbol: currencySymbol))
                        .font(.headline.weight(.bold))
                    Text(MoneyFormatter.hours(shift.paidHours))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Add menu

    private func addMenu(day: Date, prominent: Bool = false) -> some View {
        Menu {
            Button { addingShiftOn = day } label: {
                Label(L.t("Add shift", "শিফট যোগ করো"), systemImage: "briefcase.fill")
            }
            Button { quickAddOn = day } label: {
                Label(L.t("Quick add (favorites)", "ঝটপট যোগ (পছন্দের)"), systemImage: "bolt.fill")
            }
            Button { showingRecurring = true } label: {
                Label(L.t("Recurring shift", "নিয়মিত শিফট"), systemImage: "repeat")
            }
            Button { bonusOn = day } label: {
                Label(L.t("Bonus / allowance", "বোনাস / ভাতা"), systemImage: "gift.fill")
            }
            Button { planOn = day } label: {
                Label(L.t("Add plan", "প্ল্যান যোগ করো"), systemImage: "calendar.badge.plus")
            }
            Button { memoOn = day } label: {
                Label(L.t("Add memo", "মেমো যোগ করো"), systemImage: "note.text")
            }
        } label: {
            if prominent {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 58, height: 58)
                    .glassSurface(cornerRadius: 29)
            } else {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
            }
        }
        .accessibilityLabel(L.t("Add", "যোগ করো"))
    }

    // MARK: - Widget snapshot

    private func writeWidgetSnapshot() {
        let now = Date()
        let today = allShifts.first { calendar.isDateInToday($0.start) }
        let next = allShifts.first { $0.start > now }
        func text(for shift: Shift?) -> String? {
            guard let shift else { return nil }
            let name = shift.workplace?.name ?? "Shift"
            return "\(name) · \(shift.start.dayText) \(shift.start.timeText)–\(shift.end.timeText)"
        }
        let thisMonth = allShifts.filter { calendar.isDate($0.start, equalTo: now, toGranularity: .month) }
        SharedStore.save(SharedSnapshot(
            monthPay: PayEngine.monthTotal(month: now, shifts: allShifts,
                                          workplaces: workplaces, bonuses: bonuses),
            monthHours: thisMonth.reduce(0) { $0 + $1.paidHours },
            monthShiftCount: thisMonth.count,
            currencySymbol: currencySymbol,
            todayShiftText: text(for: today),
            todayShiftColorHex: today?.workplace?.colorHex,
            nextShiftText: text(for: next),
            nextShiftColorHex: next?.workplace?.colorHex,
            updatedAt: now
        ))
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
