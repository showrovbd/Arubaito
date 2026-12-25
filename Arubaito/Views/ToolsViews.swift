import SwiftUI
import SwiftData

// MARK: - Shift list (all shifts, chronological)

struct ShiftListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.start, order: .reverse) private var allShifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @State private var editingShift: Shift?
    @State private var search = ""

    private var filtered: [Shift] {
        guard !search.isEmpty else { return allShifts }
        return allShifts.filter {
            $0.displayName.localizedCaseInsensitiveContains(search)
                || $0.memo.localizedCaseInsensitiveContains(search)
        }
    }

    private var grouped: [(month: Date, shifts: [Shift])] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: filtered) { cal.startOfMonth(for: $0.start) }
        return dict.keys.sorted(by: >).map { (month: $0, shifts: dict[$0] ?? []) }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                ContentUnavailableView(
                    L.t("No shifts", "শিফট নেই"),
                    systemImage: "calendar.badge.clock",
                    description: Text("Shifts you add will appear here."))
            }
            ForEach(grouped, id: \.month) { group in
                Section {
                    ForEach(group.shifts) { shift in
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
                                    Text(MoneyFormatter.string(shift.pay, symbol: currencySymbol))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)
                                    Text(MoneyFormatter.hours(shift.paidHours))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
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
                        Text(MoneyFormatter.string(
                            group.shifts.reduce(0) { $0 + $1.pay }, symbol: currencySymbol))
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search workplace or memo")
        .navigationTitle(L.t("Shift List", "শিফটের তালিকা"))
        .sheet(item: $editingShift) { shift in
            ShiftEditorView(shift: shift)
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

    private var months: [Date] {
        let starts = Set(allShifts.map { calendar.startOfMonth(for: $0.start) })
        return starts.sorted(by: >)
    }

    var body: some View {
        List {
            Section {
                let limit = breakModeEnabled ? 40.0 : weeklyLimitHours
                if let interval = calendar.dateInterval(of: .weekOfYear, for: Date()) {
                    let weekHours = allShifts
                        .filter { interval.contains($0.start) }
                        .reduce(0) { $0 + $1.paidHours }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.t("This week", "এই সপ্তাহ")).font(.subheadline.weight(.semibold))
                            Text("Student limit \(MoneyFormatter.hours(limit))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(MoneyFormatter.hours(weekHours))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(weekHours > limit ? .red : .primary)
                    }
                }
            }
            ForEach(months, id: \.self) { month in
                let shifts = allShifts.filter {
                    calendar.isDate($0.start, equalTo: month, toGranularity: .month)
                }
                Section(month.formatted(.dateTime.year().month(.wide))) {
                    HStack {
                        Text(L.t("Total", "মোট"))
                        Spacer()
                        Text("\(shifts.count) shifts · \(MoneyFormatter.hours(shifts.reduce(0) { $0 + $1.paidHours }))")
                            .fontWeight(.semibold)
                    }
                    ForEach(workplaces) { place in
                        let placeShifts = shifts.filter { $0.workplace?.id == place.id }
                        if !placeShifts.isEmpty {
                            HStack(spacing: 8) {
                                Circle().fill(place.color).frame(width: 10, height: 10)
                                Text(place.name)
                                Spacer()
                                Text(MoneyFormatter.hours(placeShifts.reduce(0) { $0 + $1.paidHours }))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if months.isEmpty {
                ContentUnavailableView(
                    L.t("No hours yet", "এখনো ঘণ্টা নেই"),
                    systemImage: "clock",
                    description: Text("Add shifts to see your hours summary."))
            }
        }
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
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L.t("Calculator", "ক্যালকুলেটর"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("Done", "হয়ে গেছে")) { dismiss() }
                }
            }
        }
    }

    private func keyColor(_ key: String) -> Color {
        if key == "=" { return .accentColor }
        if ["÷", "×", "−", "+"].contains(key) { return Color.accentColor.opacity(0.18) }
        if ["C", "±", "%", "⌫"].contains(key) { return Color(.tertiarySystemFill) }
        return Color(.secondarySystemGroupedBackground)
    }

    private func keyForeground(_ key: String) -> Color {
        if key == "=" { return .white }
        if ["÷", "×", "−", "+"].contains(key) { return .accentColor }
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
