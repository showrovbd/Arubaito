import SwiftUI
import SwiftData

struct WorkplacesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \Shift.start) private var shifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @State private var editing: Workplace?
    @State private var adding = false

    var body: some View {
            Group {
                if workplaces.isEmpty {
                    ScrollView {
                        RefEmptyState(
                            icon: "building.2",
                            title: L.t("No workplaces yet", "এখনো কোনো কাজের জায়গা নেই"),
                            subtitle: "Add the places you work — convenience store, restaurant, warehouse — with hourly, daily or monthly pay.",
                            ctaTitle: L.t("Add workplace", "কাজের জায়গা যোগ করো")) {
                            adding = true
                        }
                        .padding(.top, 120)
                    }
                    .background(DS.pageBackground)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(workplaces) { place in
                                Button { editing = place } label: {
                                    workplaceCard(place)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        modelContext.delete(place)
                                        try? modelContext.save()
                                        ReminderManager.reschedule(
                                            shifts: shifts,
                                            workplaces: workplaces.filter { $0.id != place.id })
                                    } label: {
                                        Label(L.t("Delete workplace", "কাজের জায়গা মুছো"), systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .background(DS.pageBackground)
                }
            }
            .navigationTitle(L.t("Workplaces", "কাজের জায়গা"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(DS.cardBackground))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.t("Add workplace", "কাজের জায়গা যোগ করো"))
                }
            }
            .sheet(isPresented: $adding) {
                WorkplaceEditorView().presentationBackground(DS.pageBackground)
            }
            .sheet(item: $editing) { place in
                WorkplaceEditorView(workplace: place).presentationBackground(DS.pageBackground)
            }
    }

    private func workplaceCard(_ place: Workplace) -> some View {
        let totalPay = place.shifts.reduce(0) { $0 + $1.pay }
        let totalHours = place.shifts.reduce(0) { $0 + $1.paidHours }
        let next = PaydayCalculator.nextPayday(for: place)
        return Card {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(place.color.opacity(0.85))
                        .frame(width: 52, height: 52)
                    Image(systemName: "briefcase.fill")
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name)
                        .font(.headline)
                    Text("\(MoneyFormatter.string(place.baseAmount, symbol: currencySymbol))\(place.payType.suffix) · \(place.payType.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(place.shifts.count) shifts · \(MoneyFormatter.hours(totalHours)) · \(MoneyFormatter.string(totalPay, symbol: currencySymbol)) shift pay")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Label("Next payday \(next.payday.formatted(.dateTime.month(.abbreviated).day()))",
                          systemImage: "banknote")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct WorkplaceEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Shift.start) private var shifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    private let existing: Workplace?
    private let onCreate: ((Workplace) -> Void)?

    @State private var name: String
    @State private var payType: PayType
    @State private var amountText: String
    @State private var colorHex: String
    @State private var closingDay: Int
    @State private var payMonthOffset: Int
    @State private var payday: Int
    @State private var holidayAdjustment: HolidayAdjustment
    @State private var transportShiftText: String
    @State private var transportMonthText: String
    @State private var nightPremium: Bool
    @State private var nightRateText: String
    @State private var overtimeEnabled: Bool
    @State private var overtimeRateText: String
    @State private var holidayPremiumEnabled: Bool
    @State private var holidayRateText: String
    @State private var calcUnit: Int
    @State private var rounding: SubYenRounding
    @State private var workStation: String
    @State private var travelText: String
    @State private var bufferMinutes: Int
    @State private var showingDeleteConfirm = false
    @State private var newRateAmount = ""
    @State private var newRateDate = Date()
    @State private var newDeductionName = ""
    @State private var newDeductionAmount = ""
    @State private var didSave = false

    init(workplace: Workplace? = nil, onCreate: ((Workplace) -> Void)? = nil) {
        existing = workplace
        self.onCreate = onCreate
        _name = State(initialValue: workplace?.name ?? "")
        _payType = State(initialValue: workplace?.payType ?? .hourly)
        _amountText = State(initialValue: workplace.map { String(Int($0.baseAmount)) } ?? "1200")
        _colorHex = State(initialValue: workplace?.colorHex ?? Workplace.palette[6])
        _closingDay = State(initialValue: workplace?.closingDay ?? 0)
        _payMonthOffset = State(initialValue: workplace?.payMonthOffset ?? 1)
        _payday = State(initialValue: workplace?.payday ?? 0)
        _holidayAdjustment = State(initialValue: workplace?.holidayAdjustment ?? .previous)
        _transportShiftText = State(initialValue: Self.text(workplace?.transportPerShift))
        _transportMonthText = State(initialValue: Self.text(workplace?.transportPerMonth))
        _nightPremium = State(initialValue: workplace?.nightPremiumEnabled ?? true)
        _nightRateText = State(initialValue: String(Int(((workplace?.nightPremiumRate ?? 0.25) * 100).rounded())))
        _overtimeEnabled = State(initialValue: workplace?.overtimeEnabled ?? true)
        _overtimeRateText = State(initialValue: String(Int(((workplace?.overtimeRate ?? 0.25) * 100).rounded())))
        _holidayPremiumEnabled = State(initialValue: workplace?.holidayPremiumEnabled ?? true)
        _holidayRateText = State(initialValue: String(Int(((workplace?.holidayPremiumRate ?? 0.35) * 100).rounded())))
        _calcUnit = State(initialValue: workplace?.calcUnitMinutes ?? 1)
        _rounding = State(initialValue: workplace?.rounding ?? .round)
        _workStation = State(initialValue: workplace?.workStation ?? "")
        _travelText = State(initialValue: workplace.flatMap {
            $0.travelMinutes > 0 ? String($0.travelMinutes) : nil
        } ?? "")
        _bufferMinutes = State(initialValue: workplace?.bufferMinutes ?? 10)
    }

    private static func text(_ value: Double?) -> String {
        guard let value, value != 0 else { return "" }
        return String(Int(value))
    }

    private var amount: Double { Double(amountText) ?? 0 }
    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && amount > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                basicSection.refRows()
                payScheduleSection.refRows()
                transportSection.refRows()
                commuteSection.refRows()
                premiumsSection.refRows()
                calculationSection.refRows()
                historySections.refRows()
                colourSection.refRows()
                deleteSection.refRows()
            }
            .refPage()
            .navigationTitle(existing == nil ? L.t("New Workplace", "নতুন কাজের জায়গা") : L.t("Edit Workplace", "কাজের জায়গা বদলাও"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(title: L.t("Save", "সেভ করো"), isEnabled: isValid && !didSave) { save() }
                }
            }
            .presentationBackground(DS.pageBackground)
            .confirmationDialog("Delete this workplace?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
                Button(L.t("Delete", "মুছো"), role: .destructive) {
                    if let existing {
                        modelContext.delete(existing)
                        try? modelContext.save()
                        ReminderManager.reschedule(
                            shifts: shifts,
                            workplaces: workplaces.filter { $0.id != existing.id })
                    }
                    dismiss()
                }
                Button(L.t("Cancel", "বাতিল"), role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func raiseHistorySection(_ place: Workplace) -> some View {
        Section {
            if place.wageRates.isEmpty {
                Text("No raises recorded. Shifts use the wage above.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(place.wageRates.sorted { $0.effectiveFrom > $1.effectiveFrom }) { rate in
                HStack {
                    Text(MoneyFormatter.string(rate.amount, symbol: currencySymbol) + "/h")
                    Spacer()
                    Text("from \(rate.effectiveFrom.formatted(.dateTime.year().month(.abbreviated).day()))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        modelContext.delete(rate)
                    } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
                }
            }
            HStack {
                TextField("New wage", text: $newRateAmount)
                    .keyboardType(.numberPad)
                DatePicker("", selection: $newRateDate, displayedComponents: .date)
                    .labelsHidden()
                Button(L.t("Add", "যোগ করো")) {
                    guard let value = Double(newRateAmount), value > 0 else { return }
                    newRateAmount = ""
                    let rate = WageRate(amount: value, effectiveFrom: newRateDate, workplace: place)
                    modelContext.insert(rate)
                }
                .disabled((Double(newRateAmount) ?? 0) <= 0)
            }
        } header: {
            Text(L.t("Raise history", "বেতন বাড়ার হিসাব"))
        } footer: {
            Text("Each shift uses the wage in effect on its date.")
        }
    }

    @ViewBuilder
    private var basicSection: some View {
        Section(L.t("Workplace", "কাজের জায়গা")) {
            HStack {
                Text(L.t("Workplace", "কাজের জায়গা"))
                Spacer()
                TextField("Name (e.g. FamilyMart)", text: $name)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 190)
                    .refValuePill()
            }
            Picker(L.t("Pay type", "বেতনের ধরন"), selection: $payType) {
                ForEach(PayType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)
            amountRow(title: payType == .hourly ? L.t("Hourly wage", "ঘণ্টার বেতন")
                      : payType == .daily ? L.t("Daily wage", "দিনের বেতন") : L.t("Monthly salary", "মাসের বেতন"),
                      text: $amountText)
        }
    }

    @ViewBuilder
    private var payScheduleSection: some View {
        Section {
            dayPicker(title: "Closing day (締め日)", value: $closingDay)
            Picker(L.t("Pay month", "বেতনের মাস"), selection: $payMonthOffset) {
                Text(L.t("Same month", "একই মাসে")).tag(0)
                Text(L.t("Next month", "পরের মাসে")).tag(1)
                Text(L.t("Month after next", "তার পরের মাসে")).tag(2)
            }
            dayPicker(title: L.t("Payday", "বেতনের দিন"), value: $payday)
            Picker(L.t("If payday is a holiday", "বেতনের দিন ছুটি হলে"), selection: $holidayAdjustment) {
                ForEach(HolidayAdjustment.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if let existing {
                let info = PaydayCalculator.nextPayday(for: existing)
                Label(PaydayCalculator.describe(info, symbol: currencySymbol),
                      systemImage: "banknote")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L.t("Pay schedule", "বেতনের তারিখ"))
        } footer: {
            Text("Example: closing month-end, pay next month-end = December work is paid at the end of January.")
        }
    }

    @ViewBuilder
    private var transportSection: some View {
        Section(L.t("Transport allowance", "যাতায়াত ভাতা")) {
            amountRow(title: L.t("Per shift", "প্রতি শিফটে"), text: $transportShiftText)
            amountRow(title: L.t("Per month", "প্রতি মাসে"), text: $transportMonthText)
        }
    }

    /// Station-to-station commute for the leave-home alert. The home
    /// station itself lives in Settings (Menu > Notifications).
    @ViewBuilder
    private var commuteSection: some View {
        Section {
            StationAutocompleteField(
                label: L.t("Work station", "কাজের স্টেশন"),
                placeholder: "Station (e.g. Shinjuku)",
                text: $workStation)
            HStack {
                Text(L.t("Travel time", "যাতায়াতের সময়"))
                Spacer()
                HStack(spacing: 4) {
                    TextField("0", text: $travelText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                    Text("min").foregroundStyle(.secondary)
                }
                .refValuePill()
            }
            Stepper(L.t("Buffer: \(bufferMinutes) min",
                        "বাড়তি সময়: \(bufferMinutes) মিনিট"),
                    value: $bufferMinutes, in: 0...60, step: 5)
            if let travel = Int(travelText), travel > 0 {
                Label(L.t("Leave home \(travel + bufferMinutes) min before the shift starts",
                          "শিফট শুরুর \(travel + bufferMinutes) মিনিট আগে বের হতে হবে"),
                      systemImage: "tram.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L.t("Commute", "যাতায়াত"))
        } footer: {
            Text("Set your home station in Menu > Notifications and turn on the leave-home alert. You will be notified 10 minutes before you must leave; tapping the notification opens Google Maps transit directions. Station suggestions need the Google Maps API key (Routes API + Places API (New) enabled) in Menu > Notifications.")
        }
    }

    @ViewBuilder
    private var premiumsSection: some View {
        Section(L.t("Premiums", "বাড়তি হার")) {
            Toggle("Night +\(nightRateText)% (22:00–05:00)", isOn: $nightPremium).tint(DS.accent)
            if nightPremium {
                percentRow(title: "Night rate", text: $nightRateText)
            }
            Toggle("Overtime +\(overtimeRateText)% (over 8h/day)", isOn: $overtimeEnabled).tint(DS.accent)
            if overtimeEnabled {
                percentRow(title: "Overtime rate", text: $overtimeRateText)
            }
            Toggle("Holiday +\(holidayRateText)%", isOn: $holidayPremiumEnabled).tint(DS.accent)
            if holidayPremiumEnabled {
                percentRow(title: "Holiday rate", text: $holidayRateText)
            }
        }
    }

    @ViewBuilder
    private var calculationSection: some View {
        Section(L.t("Calculation", "হিসাবের নিয়ম")) {
            Picker(L.t("Calculation unit", "হিসাবের একক"), selection: $calcUnit) {
                Text("1 min").tag(1)
                Text("5 min").tag(5)
                Text("10 min").tag(10)
                Text("15 min").tag(15)
            }
            Picker(L.t("Sub-yen rounding", "ইয়েনের ভগ্নাংশ"), selection: $rounding) {
                ForEach(SubYenRounding.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
        }
    }

    @ViewBuilder
    private var historySections: some View {
        if let existing {
            raiseHistorySection(existing)
            deductionsSection(existing)
        }
    }

    @ViewBuilder
    private var colourSection: some View {
        Section(L.t("Colour", "রঙ")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Workplace.palette, id: \.self) { hex in
                        Button {
                            colorHex = hex
                            Haptics.selection()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 38, height: 38)
                                if colorHex == hex {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour \(hex)")
                    }
                }
                .padding(.vertical, 4)
            }
            ColorPicker(L.t("Custom colour", "নিজের রঙ"), selection: Binding(
                get: { Color(hex: colorHex) },
                set: { colorHex = $0.hexString }
            ))
        }
    }

    @ViewBuilder
    private var deleteSection: some View {
        if existing != nil {
            Section {
                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Label(L.t("Delete workplace", "কাজের জায়গা মুছো"), systemImage: "trash")
                }
            } footer: {
                Text("Shifts keep their times but lose this workplace and its pay.")
            }
        }
    }

    @ViewBuilder
    private func deductionsSection(_ place: Workplace) -> some View {
        Section {
            if place.deductions.isEmpty {
                Text("No monthly deductions (天引き).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(place.deductions) { deduction in
                HStack {
                    Text(deduction.name)
                    Spacer()
                    Text("−" + MoneyFormatter.string(deduction.amount, symbol: currencySymbol))
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        modelContext.delete(deduction)
                    } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
                }
            }
            HStack {
                TextField("Name (uniform, meals…)", text: $newDeductionName)
                TextField(L.t("Amount", "টাকা"), text: $newDeductionAmount)
                    .keyboardType(.numberPad)
                    .frame(width: 80)
                Button(L.t("Add", "যোগ করো")) {
                    guard let value = Double(newDeductionAmount), value > 0,
                          !newDeductionName.isEmpty else { return }
                    let deductionName = newDeductionName
                    newDeductionName = ""
                    newDeductionAmount = ""
                    let deduction = Deduction(name: deductionName, amount: value, workplace: place)
                    modelContext.insert(deduction)
                }
                .disabled((Double(newDeductionAmount) ?? 0) <= 0 || newDeductionName.isEmpty)
            }
        } header: {
            Text(L.t("Monthly deductions", "মাসে কাটা টাকা"))
        } footer: {
            Text("Subtracted from the monthly total in Salary.")
        }
    }

    private func dayPicker(title: String, value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            Text("Month-end").tag(0)
            ForEach(1...28, id: \.self) { day in
                Text("\(day)").tag(day)
            }
        }
    }

    private func amountRow(title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 4) {
                Text(currencySymbol).foregroundStyle(.secondary)
                TextField("0", text: text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 84)
            }
            .refValuePill()
        }
    }

    private func percentRow(title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 2) {
                TextField("25", text: text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
                Text("%").foregroundStyle(.secondary)
            }
            .refValuePill()
        }
    }

    private func save() {
        guard !didSave else { return }
        didSave = true
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let place: Workplace
        if let existing {
            place = existing
        } else {
            place = Workplace(name: trimmed, hourlyWage: 0, colorHex: colorHex)
            modelContext.insert(place)
        }
        place.name = trimmed
        place.payTypeRaw = payType.rawValue
        switch payType {
        case .hourly: place.hourlyWage = amount
        case .daily: place.dailyWage = amount
        case .monthly: place.monthlyWage = amount
        }
        place.colorHex = colorHex
        place.closingDay = closingDay
        place.payMonthOffset = payMonthOffset
        place.payday = payday
        place.holidayAdjustmentRaw = holidayAdjustment.rawValue
        place.transportPerShift = Double(transportShiftText) ?? 0
        place.transportPerMonth = Double(transportMonthText) ?? 0
        place.nightPremiumEnabled = nightPremium
        place.nightPremiumRate = (Double(nightRateText) ?? 25) / 100
        place.overtimeEnabled = overtimeEnabled
        place.overtimeRate = (Double(overtimeRateText) ?? 25) / 100
        place.holidayPremiumEnabled = holidayPremiumEnabled
        place.holidayPremiumRate = (Double(holidayRateText) ?? 35) / 100
        place.calcUnitMinutes = calcUnit
        place.roundingRaw = rounding.rawValue
        place.workStation = workStation.trimmingCharacters(in: .whitespaces)
        place.travelMinutes = min(max(Int(travelText) ?? 0, 0), 600)
        place.bufferMinutes = min(max(bufferMinutes, 0), 120)
        try? modelContext.save()
        if existing == nil { onCreate?(place) }
        // Commute/payday may have changed: rebuild reminders. A brand
        // new workplace may not be in the @Query results yet.
        let places = workplaces.contains { $0.id == place.id }
            ? workplaces : workplaces + [place]
        ReminderManager.reschedule(shifts: shifts, workplaces: places)
        // Work station may have changed: refetch real-time plans,
        // then reschedule with the fresh leave-by times.
        let currentShifts = shifts
        Task {
            if await TransitService.refreshUpcoming(shifts: currentShifts) {
                ReminderManager.reschedule(shifts: currentShifts,
                                           workplaces: places)
            }
        }
        dismiss()
    }
}
