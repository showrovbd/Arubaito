import SwiftUI
import SwiftData

/// Add / edit a shift. Times are picked in 15-minute steps (or tenkey
/// numeric entry). End not after start = overnight. Supports labels,
/// paid leave, per-shift adjustment, manual pay override and spot baito.
struct ShiftEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.tenkeyTimeInput) private var tenkeyTimeInput = false
    @AppStorage(SettingsKey.spotBaitoEnabled) private var spotBaitoEnabled = true

    private let existing: Shift?

    @State private var day: Date
    @State private var startHour: Int
    @State private var startMinute: Int
    @State private var endHour: Int
    @State private var endMinute: Int
    @State private var breakMinutes: Int
    @State private var memo: String
    @State private var workplace: Workplace?
    @State private var label: ShiftLabel
    @State private var isPaidLeave: Bool
    @State private var adjustmentText: String
    @State private var manualPayEnabled: Bool
    @State private var manualPayText: String
    @State private var spotName: String
    @State private var spotAmountText: String
    @State private var showingNewWorkplace = false
    @State private var showingDeleteConfirm = false
    @State private var savedFavorite = false

    init(shift: Shift) {
        existing = shift
        let cal = Calendar.current
        _day = State(initialValue: cal.startOfDay(for: shift.start))
        _startHour = State(initialValue: cal.component(.hour, from: shift.start))
        _startMinute = State(initialValue: Self.roundedMinute(cal.component(.minute, from: shift.start)))
        _endHour = State(initialValue: cal.component(.hour, from: shift.end))
        _endMinute = State(initialValue: Self.roundedMinute(cal.component(.minute, from: shift.end)))
        _breakMinutes = State(initialValue: shift.breakMinutes)
        _memo = State(initialValue: shift.memo)
        _workplace = State(initialValue: shift.workplace)
        _label = State(initialValue: shift.label)
        _isPaidLeave = State(initialValue: shift.isPaidLeave)
        _adjustmentText = State(initialValue: shift.adjustmentAmount == 0 ? "" : String(Int(shift.adjustmentAmount)))
        _manualPayEnabled = State(initialValue: shift.manualPayEnabled)
        _manualPayText = State(initialValue: shift.manualPay == 0 ? "" : String(Int(shift.manualPay)))
        _spotName = State(initialValue: shift.spotName)
        _spotAmountText = State(initialValue: shift.spotAmount == 0 ? "" : String(Int(shift.spotAmount)))
    }

    init(initialDate: Date) {
        existing = nil
        _day = State(initialValue: Calendar.current.startOfDay(for: initialDate))
        _startHour = State(initialValue: 17)
        _startMinute = State(initialValue: 0)
        _endHour = State(initialValue: 22)
        _endMinute = State(initialValue: 0)
        _breakMinutes = State(initialValue: 0)
        _memo = State(initialValue: "")
        _workplace = State(initialValue: nil)
        _label = State(initialValue: .none)
        _isPaidLeave = State(initialValue: false)
        _adjustmentText = State(initialValue: "")
        _manualPayEnabled = State(initialValue: false)
        _manualPayText = State(initialValue: "")
        _spotName = State(initialValue: "")
        _spotAmountText = State(initialValue: "")
    }

    private static func roundedMinute(_ minute: Int) -> Int {
        min(45, (minute / 15) * 15)
    }

    private var startDate: Date {
        Calendar.current.date(bySettingHour: startHour, minute: startMinute, second: 0, of: day) ?? day
    }

    private var endDate: Date {
        let sameDay = Calendar.current.date(bySettingHour: endHour, minute: endMinute, second: 0, of: day) ?? day
        if sameDay <= startDate {
            return Calendar.current.date(byAdding: .day, value: 1, to: sameDay) ?? sameDay
        }
        return sameDay
    }

    private var isOvernight: Bool {
        !Calendar.current.isDate(startDate, inSameDayAs: endDate)
    }

    private var adjustment: Double { Double(adjustmentText) ?? 0 }

    private var previewPay: Double {
        if manualPayEnabled {
            return (Double(manualPayText) ?? 0) + adjustment
        }
        guard let workplace else {
            return (Double(spotAmountText) ?? 0) + adjustment
        }
        let draft = Shift(start: startDate, end: endDate, breakMinutes: breakMinutes, workplace: workplace)
        draft.isPaidLeave = isPaidLeave
        return WageCalculator.shiftPay(shift: draft, workplace: workplace) + adjustment
    }

    private var paidHours: Double {
        Double(max(0, Int(endDate.timeIntervalSince(startDate) / 60) - breakMinutes)) / 60
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L.t("Workplace", "কাজের জায়গা")) {
                    if workplaces.isEmpty && !spotBaitoEnabled {
                        Button {
                            showingNewWorkplace = true
                        } label: {
                            Label(L.t("Create your first workplace", "প্রথম কাজের জায়গা বানাও"), systemImage: "building.2")
                        }
                    } else {
                        Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplace) {
                            Text(spotBaitoEnabled ? "None (spot baito)" : L.t("None", "নেই")).tag(Workplace?.none)
                            ForEach(workplaces) { place in
                                HStack {
                                    Circle().fill(place.color).frame(width: 10, height: 10)
                                    Text(place.name)
                                }
                                .tag(Workplace?.some(place))
                            }
                        }
                        Button {
                            showingNewWorkplace = true
                        } label: {
                            Label(L.t("New workplace", "নতুন কাজের জায়গা"), systemImage: "plus")
                        }
                    }
                    if workplace == nil && spotBaitoEnabled {
                        TextField(L.t("Spot job name", "স্পট কাজের নাম"), text: $spotName)
                        amountRow(title: L.t("Spot amount", "স্পট টাকা"), text: $spotAmountText)
                    }
                    Picker(L.t("Label", "লেবেল"), selection: $label) {
                        ForEach(ShiftLabel.allCases) { item in
                            HStack {
                                Circle().fill(item.color).frame(width: 10, height: 10)
                                Text(item.title)
                            }
                            .tag(item)
                        }
                    }
                }

                Section(L.t("Schedule", "সময়সূচি")) {
                    DatePicker(L.t("Date", "তারিখ"), selection: $day, displayedComponents: .date)
                    if tenkeyTimeInput {
                        tenkeyRow(title: L.t("Start", "শুরু করো"), hour: $startHour, minute: $startMinute)
                        tenkeyRow(title: L.t("End", "শেষ"), hour: $endHour, minute: $endMinute)
                    } else {
                        TimeRow(title: L.t("Start", "শুরু করো"), hour: $startHour, minute: $startMinute)
                        TimeRow(title: L.t("End", "শেষ"), hour: $endHour, minute: $endMinute)
                    }
                    if isOvernight {
                        Label(L.t("Overnight — ends the next day", "রাতের শিফট — পরের দিন শেষ"), systemImage: "moon.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Stepper("Break: \(breakMinutes) min", value: $breakMinutes, in: 0...240, step: 15)
                    Toggle("Paid leave (有給)", isOn: $isPaidLeave)
                }

                Section(L.t("Pay adjustments", "বেতনের বাড়তি/কমতি")) {
                    amountRow(title: L.t("Allowance / deduction (±)", "ভাতা / কাটা (±)"), text: $adjustmentText, signed: true)
                    Toggle(L.t("Manual pay override", "নিজে বেতন বসাও"), isOn: $manualPayEnabled)
                    if manualPayEnabled {
                        amountRow(title: L.t("Manual pay", "নিজে বসানো বেতন"), text: $manualPayText)
                    }
                }

                Section(L.t("Memo", "মেমো")) {
                    TextField(L.t("Optional note", "চাইলে নোট লেখো"), text: $memo)
                }

                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.t("Paid time", "বেতনের সময়")).font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.hours(paidHours)).font(.headline)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(L.t("Pay", "বেতন")).font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.string(previewPay, symbol: currencySymbol))
                                .font(DSFont.heading).monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    if let workplace, workplace.payType == .monthly, !manualPayEnabled {
                        Label("Monthly salary is counted once per month in Salary totals.",
                              systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let workplace, workplace.nightPremiumEnabled, !isPaidLeave,
                              WageCalculator.nightMinutes(start: startDate, end: endDate) > 0 {
                        Label("Includes night premium (22:00–05:00)",
                              systemImage: "moon.stars")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        saveFavorite()
                    } label: {
                        Label(savedFavorite ? L.t("Saved to favorites", "পছন্দে সেভ হয়েছে") : L.t("Save as favorite shift", "পছন্দের শিফট হিসেবে সেভ করো"),
                              systemImage: savedFavorite ? "star.fill" : "star")
                    }
                    .disabled(savedFavorite)
                }

                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label(L.t("Delete shift", "শিফট মুছো"), systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Shift" : L.t("Edit Shift", "শিফট বদলাও"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("Save", "সেভ করো")) { save() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingNewWorkplace) {
                WorkplaceEditorView { created in
                    workplace = created
                }
            }
            .confirmationDialog("Delete this shift?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
                Button(L.t("Delete", "মুছো"), role: .destructive) {
                    if let existing { modelContext.delete(existing) }
                    dismiss()
                }
                Button(L.t("Cancel", "বাতিল"), role: .cancel) {}
            }
            .onAppear {
                if workplace == nil, existing == nil, !spotBaitoEnabled {
                    workplace = workplaces.first
                }
            }
        }
    }

    private func amountRow(title: String, text: Binding<String>, signed: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(currencySymbol).foregroundStyle(.secondary)
            TextField("0", text: text)
                .keyboardType(signed ? .numbersAndPunctuation : .numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 100)
        }
    }

    private func tenkeyRow(title: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("17", value: hour, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
                .onChange(of: hour.wrappedValue) { _, value in
                    hour.wrappedValue = min(23, max(0, value))
                }
            Text(":").foregroundStyle(.secondary)
            TextField("00", value: minute, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
                .onChange(of: minute.wrappedValue) { _, value in
                    minute.wrappedValue = min(59, max(0, value))
                }
        }
    }

    private func saveFavorite() {
        let name = "\(workplace?.name ?? (spotName.isEmpty ? "Shift" : spotName)) \(String(format: "%02d:%02d", startHour, startMinute))"
        let favorite = FavoriteShift(
            name: name, startHour: startHour, startMinute: startMinute,
            endHour: endHour, endMinute: endMinute,
            breakMinutes: breakMinutes, label: label, workplace: workplace)
        modelContext.insert(favorite)
        savedFavorite = true
    }

    private func save() {
        let shift: Shift
        if let existing {
            shift = existing
        } else {
            shift = Shift(start: startDate, end: endDate)
            modelContext.insert(shift)
        }
        shift.start = startDate
        shift.end = endDate
        shift.breakMinutes = breakMinutes
        shift.memo = memo
        shift.workplace = workplace
        shift.labelRaw = label.rawValue
        shift.isPaidLeave = isPaidLeave
        shift.adjustmentAmount = adjustment
        shift.manualPayEnabled = manualPayEnabled
        shift.manualPay = Double(manualPayText) ?? 0
        shift.spotName = spotName
        shift.spotAmount = Double(spotAmountText) ?? 0
        dismiss()
    }
}
