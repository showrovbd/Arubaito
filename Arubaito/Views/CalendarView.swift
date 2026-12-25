import SwiftUI
import SwiftData

struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]

    @AppStorage(SettingsKey.weekStartDay) private var weekStartDay = 2
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.showTimeOnCalendar) private var showTimeOnCalendar = true
    @AppStorage(SettingsKey.studentGuardEnabled) private var studentGuardEnabled = true
    @AppStorage(SettingsKey.weeklyLimitHours) private var weeklyLimitHours = 28.0
    @AppStorage(SettingsKey.breakModeEnabled) private var breakModeEnabled = false

    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())
    @State private var selectedDay: Date?
    @State private var editingShift: Shift?
    @State private var addingShiftOn: Date?

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = weekStartDay
        return cal
    }

    private var monthShifts: [Shift] {
        allShifts.filter { calendar.isDate($0.start, equalTo: displayedMonth, toGranularity: .month) }
    }

    private var monthPay: Double { monthShifts.reduce(0) { $0 + $1.pay } }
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
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Arubaito")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        addingShiftOn = selectedDay ?? Date()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .accessibilityLabel("Add shift")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") {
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
                    .font(.title2.weight(.bold))
                Spacer()
                Button { moveMonth(by: 1) } label: {
                    Image(systemName: "chevron.right").font(.headline)
                }
            }
            .foregroundStyle(.white)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Expected pay")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Text(MoneyFormatter.string(monthPay, symbol: currencySymbol))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(MoneyFormatter.hours(monthHours))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("\(monthShifts.count) shifts")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.indigo, Color.purple.opacity(0.85)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .indigo.opacity(0.35), radius: 14, y: 6)
        )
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
        let tint: Color = ratio >= 1 ? .red : (ratio >= 0.85 ? .orange : .green)
        return Card {
            HStack(spacing: 16) {
                ZStack {
                    ProgressRing(progress: ratio, tint: tint)
                        .frame(width: 64, height: 64)
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.caption.weight(.bold))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(breakModeEnabled ? "Break mode · 40h limit" : "Student hours this week")
                        .font(.subheadline.weight(.semibold))
                    Text("\(MoneyFormatter.hours(weekHours)) of \(MoneyFormatter.hours(limit))")
                        .font(.headline)
                    if ratio >= 1 {
                        Text("Over the limit — check your visa conditions.")
                            .font(.caption).foregroundStyle(.red)
                    } else if ratio >= 0.85 {
                        Text("Close to the limit. Plan carefully.")
                            .font(.caption).foregroundStyle(.orange)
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

        Button {
            withAnimation(.spring(duration: 0.3)) { selectedDay = day }
        } label: {
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.subheadline.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? .white : (inMonth ? .primary : .secondary.opacity(0.5)))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isToday ? Color.accentColor : .clear))

                VStack(spacing: 2) {
                    ForEach(dayShifts.prefix(2)) { shift in
                        Text(showTimeOnCalendar
                             ? "\(shift.start.timeText)"
                             : (shift.workplace?.name ?? "Shift"))
                            .font(.system(size: 8, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill((shift.workplace?.color ?? .gray).opacity(0.85))
                            )
                            .foregroundStyle(.white)
                    }
                    if dayShifts.count > 2 {
                        Text("+\(dayShifts.count - 2)")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 30, alignment: .top)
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
                Text(day.dayText)
                    .font(.headline)
                Spacer()
                Button {
                    addingShiftOn = day
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if dayShifts.isEmpty {
                Card {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz")
                            .foregroundStyle(.secondary)
                        Text("No shifts — day off.")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            } else {
                ForEach(dayShifts) { shift in
                    Button { editingShift = shift } label: {
                        shiftRow(shift)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func shiftRow(_ shift: Shift) -> some View {
        Card {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(shift.workplace?.color ?? .gray)
                    .frame(width: 5)
                VStack(alignment: .leading, spacing: 3) {
                    WorkplaceLabel(workplace: shift.workplace)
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
            monthPay: thisMonth.reduce(0) { $0 + $1.pay },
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
