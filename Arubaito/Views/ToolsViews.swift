import SwiftUI
import SwiftData

// MARK: - Shift list (all shifts, chronological)

struct ShiftListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.start, order: .reverse) private var allShifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @State private var editingShift: Shift?
    @State private var search = ""

    private struct RowData: Identifiable {
        let id: UUID
        let shift: Shift
        let pay: Double
        let hours: Double
    }

    private struct MonthGroup: Identifiable {
        let id: Date
        let month: Date
        let rows: [RowData]
        let total: Double
    }

    /// One pass: filter, bucket by month, read each shift's pay/hours
    /// once (previously `filtered` + `grouped` re-ran per access and the
    /// section header re-summed `shift.pay` over rows already rendered).
    private func makeGroups() -> [MonthGroup] {
        let cal = Calendar.current
        var buckets: [Date: [RowData]] = [:]
        var totals: [Date: Double] = [:]
        for shift in allShifts {
            if !search.isEmpty
                && !shift.displayName.localizedCaseInsensitiveContains(search)
                && !shift.memo.localizedCaseInsensitiveContains(search) {
                continue
            }
            let month = cal.startOfMonth(for: shift.start)
            let pay = shift.pay
            buckets[month, default: []].append(
                RowData(id: shift.id, shift: shift, pay: pay, hours: shift.paidHours))
            totals[month, default: 0] += pay
        }
        return buckets.keys.sorted(by: >).map {
            MonthGroup(id: $0, month: $0, rows: buckets[$0] ?? [], total: totals[$0] ?? 0)
        }
    }

    var body: some View {
        let groups = makeGroups()
        return List {
            emptyState(isEmpty: groups.isEmpty)
            monthSections(groups)
        }
        .refPage()
        .searchable(text: $search, prompt: "Search workplace or memo")
        .navigationTitle(L.t("Shift List", "শিফটের তালিকা"))
        .sheet(item: $editingShift) { shift in
            ShiftEditorView(shift: shift)
        }
    }

    @ViewBuilder
    private func emptyState(isEmpty: Bool) -> some View {
        if isEmpty {
            RefEmptyState(
                icon: "calendar.badge.clock",
                title: L.t("No shifts", "শিফট নেই"),
                subtitle: "Shifts you add will appear here.")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func monthSections(_ groups: [MonthGroup]) -> some View {
    ForEach(groups) { group in
        Section {
            ForEach(group.rows) { row in
                let shift = row.shift
                Button { editingShift = shift } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(shift.displayColor)
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shift.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("\(shift.start.dayText) · \(shift.start.timeText)–\(shift.end.timeText)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(MoneyFormatter.string(row.pay, symbol: currencySymbol))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(MoneyFormatter.hours(row.hours))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(DS.cardBackground)
                .listRowSeparatorTint(DS.hairline)
                .swipeActions {
                    Button(role: .destructive) {
                        modelContext.delete(shift)
                    } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
                }
            }
        } header: {
            HStack {
                Text(group.month.formatted(.dateTime.year().month(.wide)))
                Spacer()
                Text(MoneyFormatter.string(group.total, symbol: currencySymbol))
            }
        }
    }
    }
}

// MARK: - Work-hours summary

struct HoursSummaryView: View {
    @Query(sort: \Shift.start, order: .reverse) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.weeklyLimitHours) private var weeklyLimitHours = 28.0
    @AppStorage(SettingsKey.breakModeEnabled) private var breakModeEnabled = false

    private var calendar: Calendar { .current }

    private struct PlaceHours: Identifiable {
        let id: UUID
        let place: Workplace
        let hours: Double
    }

    private struct MonthHours: Identifiable {
        let id: Date
        let month: Date
        let count: Int
        let hours: Double
        let places: [PlaceHours]
    }

    private struct HoursData {
        let weekHours: Double
        let months: [MonthHours]
    }

    /// One pass over the shifts (previously every month section
    /// re-filtered all shifts, then re-filtered per workplace).
    private func makeData() -> HoursData {
        let cal = calendar
        let week = cal.dateInterval(of: .weekOfYear, for: Date())
        var weekHours = 0.0
        var counts: [Date: Int] = [:]
        var monthHours: [Date: Double] = [:]
        var placeHours: [Date: [UUID: Double]] = [:]
        for shift in allShifts {
            let hours = shift.paidHours
            if let week, week.contains(shift.start) { weekHours += hours }
            let month = cal.startOfMonth(for: shift.start)
            counts[month, default: 0] += 1
            monthHours[month, default: 0] += hours
            if let id = shift.workplace?.id {
                placeHours[month, default: [:]][id, default: 0] += hours
            }
        }
        let months = counts.keys.sorted(by: >).map { month in
            MonthHours(
                id: month, month: month,
                count: counts[month] ?? 0,
                hours: monthHours[month] ?? 0,
                places: workplaces.compactMap { place in
                    guard let hours = placeHours[month]?[place.id] else { return nil }
                    return PlaceHours(id: place.id, place: place, hours: hours)
                })
        }
        return HoursData(weekHours: weekHours, months: months)
    }

    @ViewBuilder
    private func thisWeekSection(_ data: HoursData) -> some View {
        Section {
            let limit = breakModeEnabled ? 40.0 : weeklyLimitHours
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("This week", "এই সপ্তাহ")).font(.subheadline.weight(.semibold))
                    Text("Student limit \(MoneyFormatter.hours(limit))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(MoneyFormatter.hours(data.weekHours))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(data.weekHours > limit ? DS.danger : .primary)
                    .refValuePill()
            }
        }
        .refRows()
    }

    @ViewBuilder
    private func monthSections(_ data: HoursData) -> some View {
        ForEach(data.months) { month in
            Section(month.month.formatted(.dateTime.year().month(.wide))) {
                HStack {
                    Text(L.t("Total", "মোট"))
                    Spacer()
                    Text("\(month.count) shifts · \(MoneyFormatter.hours(month.hours))")
                        .fontWeight(.semibold)
                        .refValuePill()
                }
                ForEach(month.places) { entry in
                    HStack(spacing: 8) {
                        Circle().fill(entry.place.color).frame(width: 10, height: 10)
                        Text(entry.place.name)
                        Spacer()
                        Text(MoneyFormatter.hours(entry.hours))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .refRows()
        }
    }

    @ViewBuilder
    private func emptyState(isEmpty: Bool) -> some View {
        if isEmpty {
            RefEmptyState(
                icon: "clock",
                title: L.t("No hours yet", "এখনো ঘণ্টা নেই"),
                subtitle: "Add shifts to see your hours summary.")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    var body: some View {
        let data = makeData()
        return List {
            thisWeekSection(data)
            monthSections(data)
            emptyState(isEmpty: data.months.isEmpty)
        }
        .refPage()
        .navigationTitle(L.t("Work Hours", "কাজের ঘণ্টা"))
    }
}

// MARK: - Simple calculator (電卓)

struct CalculatorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var display = "0"
    @State private var accumulator: Double?
    @State private var pendingOp: String?
    @State private var enteringNew = true

    private let rows: [[String]] = [
        ["C", "±", "%", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
        ["0", ".", "⌫", "="]
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(display)
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 8)
                    .padding(.top, 24)

                VStack(spacing: 12) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 12) {
                            ForEach(row, id: \.self) { key in
                                Button { press(key) } label: {
                                    Text(key)
                                        .font(.title2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 64)
                                        .background(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .fill(keyColor(key))
                                        )
                                        .foregroundStyle(keyForeground(key))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(DS.pageBackground)
            .presentationBackground(DS.pageBackground)
            .preferredColorScheme(.light)
            .navigationTitle(L.t("Calculator", "ক্যালকুলেটর"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(title: L.t("Done", "হয়ে গেছে")) { dismiss() }
                }
            }
        }
    }

    private func keyColor(_ key: String) -> Color {
        if key == "=" { return DS.accent }
        if ["÷", "×", "−", "+"].contains(key) { return DS.accent.opacity(0.28) }
        return DS.cardBackground
    }

    private func keyForeground(_ key: String) -> Color {
        if key == "=" { return DS.accentInk }
        return .primary
    }

    private var value: Double { Double(display) ?? 0 }

    private func setDisplay(_ number: Double) {
        if number == number.rounded(), abs(number) < 1e15 {
            display = String(Int(number))
        } else {
            display = String(format: "%g", number)
        }
    }

    private func press(_ key: String) {
        Haptics.impact()
        switch key {
        case "C":
            display = "0"; accumulator = nil; pendingOp = nil; enteringNew = true
        case "⌫":
            if display.count > 1 { display.removeLast() } else { display = "0" }
        case "±":
            setDisplay(-value)
        case "%":
            setDisplay(value / 100)
        case "÷", "×", "−", "+":
            applyPending()
            accumulator = value
            pendingOp = key
            enteringNew = true
        case "=":
            applyPending()
            pendingOp = nil
            accumulator = nil
            enteringNew = true
        case ".":
            if enteringNew { display = "0."; enteringNew = false }
            else if !display.contains(".") { display += "." }
        default:
            if enteringNew || display == "0" {
                display = key
                enteringNew = false
            } else if display.count < 14 {
                display += key
            }
        }
    }

    private func applyPending() {
        guard let accumulator, let pendingOp else { return }
        let rhs = value
        let result: Double
        switch pendingOp {
        case "+": result = accumulator + rhs
        case "−": result = accumulator - rhs
        case "×": result = accumulator * rhs
        case "÷": result = rhs == 0 ? 0 : accumulator / rhs
        default: result = rhs
        }
        setDisplay(result)
    }
}
