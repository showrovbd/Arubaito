import SwiftUI
import SwiftData

// MARK: - Shared weekly repeat helpers (pure values only)

/// Duration preset for repeating a weekly fixed shift schedule.
enum RepeatDuration: String, CaseIterable, Identifiable {
    case thisMonth
    case nextMonth
    case oneMonth
    case threeMonths
    case sixMonths
    case oneYear
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisMonth: return L.t("This month", "এই মাস")
        case .nextMonth: return L.t("Next month", "পরের মাস")
        case .oneMonth: return L.t("1 month", "১ মাস")
        case .threeMonths: return L.t("3 months", "৩ মাস")
        case .sixMonths: return L.t("6 months", "৬ মাস")
        case .oneYear: return L.t("1 year", "১ বছর")
        case .custom: return L.t("Custom date", "নিজের তারিখ")
        }
    }

    /// Inclusive (start, end) day range for this preset relative to `anchorDay`.
    func dateRange(from anchorDay: Date, customEnd: Date) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let base = cal.startOfDay(for: anchorDay)
        switch self {
        case .thisMonth:
            let end = cal.date(byAdding: DateComponents(month: 1, day: -1),
                               to: cal.startOfMonth(for: base)) ?? base
            return (base, max(base, end))
        case .nextMonth:
            let thisStart = cal.startOfMonth(for: base)
            let nextStart = cal.date(byAdding: .month, value: 1, to: thisStart) ?? base
            let nextEnd = cal.date(byAdding: DateComponents(month: 1, day: -1),
                                   to: nextStart) ?? nextStart
            return (nextStart, max(nextStart, nextEnd))
        case .oneMonth:
            let end = cal.date(byAdding: DateComponents(month: 1, day: -1),
                               to: base) ?? base
            return (base, max(base, end))
        case .threeMonths:
            let end = cal.date(byAdding: DateComponents(month: 3, day: -1),
                               to: base) ?? base
            return (base, max(base, end))
        case .sixMonths:
            let end = cal.date(byAdding: DateComponents(month: 6, day: -1),
                               to: base) ?? base
            return (base, max(base, end))
        case .oneYear:
            let end = cal.date(byAdding: DateComponents(year: 1, day: -1),
                               to: base) ?? base
            return (base, max(base, end))
        case .custom:
            let end = cal.startOfDay(for: customEnd)
            return (base, max(base, end))
        }
    }
}

/// Pure-value plan for generating repeated weekly shifts without duplicates.
struct RepeatPlan {
    let shiftTimes: [(start: Date, end: Date)]
    let skippedCount: Int
    let capped: Bool
}

enum RecurringShiftHelper {
    /// Hard cap so a huge date range can't create thousands of shifts.
    static let maxGeneratedShifts = 366

    static func weekdayShortName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return L.t("Sun", "রবি")
        case 2: return L.t("Mon", "সোম")
        case 3: return L.t("Tue", "মঙ্গল")
        case 4: return L.t("Wed", "বুধ")
        case 5: return L.t("Thu", "বৃহ")
        case 6: return L.t("Fri", "শুক্র")
        case 7: return L.t("Sat", "শনি")
        default: return ""
        }
    }

    static func makeShiftInterval(on day: Date,
                                  startHour: Int, startMinute: Int,
                                  endHour: Int, endMinute: Int) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: startHour, minute: startMinute,
                             second: 0, of: day) ?? day
        var end = cal.date(bySettingHour: endHour, minute: endMinute,
                           second: 0, of: day) ?? day
        if end <= start {
            end = cal.date(byAdding: .day, value: 1, to: end) ?? end
        }
        return (start, end)
    }

    private static func duplicateKey(workplaceID: UUID?, start: Date, end: Date) -> String {
        let s = Int(start.timeIntervalSince1970.rounded())
        let e = Int(end.timeIntervalSince1970.rounded())
        return "\(workplaceID?.uuidString ?? "spot")|\(s)|\(e)"
    }

    static func buildPlan(
        rangeStart: Date,
        rangeEnd: Date,
        weekdays: Set<Int>,
        startHour: Int, startMinute: Int,
        endHour: Int, endMinute: Int,
        workplaceID: UUID?,
        existingShifts: [Shift],
        skipExisting: Bool
    ) -> RepeatPlan {
        guard !weekdays.isEmpty else {
            return RepeatPlan(shiftTimes: [], skippedCount: 0, capped: false)
        }
        var existingKeys = Set<String>()
        if skipExisting {
            existingKeys.reserveCapacity(existingShifts.count)
            for shift in existingShifts {
                existingKeys.insert(duplicateKey(
                    workplaceID: shift.workplace?.id,
                    start: shift.start,
                    end: shift.end))
            }
        }
        let cal = Calendar.current
        var times: [(start: Date, end: Date)] = []
        var skipped = 0
        var capped = false
        var cursor = cal.startOfDay(for: rangeStart)
        let last = cal.startOfDay(for: rangeEnd)
        while cursor <= last {
            if weekdays.contains(cal.component(.weekday, from: cursor)) {
                let interval = makeShiftInterval(
                    on: cursor,
                    startHour: startHour, startMinute: startMinute,
                    endHour: endHour, endMinute: endMinute)
                let key = duplicateKey(
                    workplaceID: workplaceID,
                    start: interval.start,
                    end: interval.end)
                if skipExisting && existingKeys.contains(key) {
                    skipped += 1
                } else {
                    if times.count >= maxGeneratedShifts {
                        capped = true
                        break
                    }
                    times.append(interval)
                }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return RepeatPlan(shiftTimes: times, skippedCount: skipped, capped: capped)
    }

    /// Pure-value total pay preview — never creates draft @Model objects.
    static func totalPreviewPay(
        plan: RepeatPlan,
        breakMinutes: Int,
        isPaidLeave: Bool,
        workplace: Workplace?,
        adjustment: Double,
        manualPayEnabled: Bool,
        manualPay: Double,
        spotAmount: Double
    ) -> Double {
        plan.shiftTimes.reduce(0) { sum, interval in
            if manualPayEnabled {
                return sum + manualPay + adjustment
            }
            guard let workplace else {
                return sum + spotAmount + adjustment
            }
            return sum + WageCalculator.shiftPay(
                start: interval.start, end: interval.end,
                breakMinutes: breakMinutes,
                isPaidLeave: isPaidLeave,
                workplace: workplace) + adjustment
        }
    }

    static func totalPaidHours(plan: RepeatPlan, breakMinutes: Int) -> Double {
        plan.shiftTimes.reduce(0) { sum, interval in
            let minutes = max(0, Int(interval.end.timeIntervalSince(interval.start) / 60) - breakMinutes)
            return sum + Double(minutes) / 60
        }
    }
}

/// Reusable 7-day pill selector (Sun–Sat).
struct WeekdayToggleRow: View {
    @Binding var weekdays: Set<Int>

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...7, id: \.self) { day in
                let selected = weekdays.contains(day)
                Button {
                    if selected { weekdays.remove(day) }
                    else { weekdays.insert(day) }
                    Haptics.selection()
                } label: {
                    Text(RecurringShiftHelper.weekdayShortName(day))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(
                            selected ? DS.accent : DS.pageBackground))
                        .foregroundStyle(selected ? DS.accentInk : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Recurring shifts

/// Create the same fixed weekly shift across a month or custom date range.
struct RecurringShiftView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.tenkeyTimeInput) private var tenkeyTimeInput = false

    @State private var workplace: Workplace?
    @State private var duration: RepeatDuration = .thisMonth
    @State private var startDate = Date()
    @State private var customEndDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var weekdays: Set<Int> = [2, 4, 6] // Mon Wed Fri
    @State private var startHour = 17
    @State private var startMinute = 0
    @State private var endHour = 22
    @State private var endMinute = 0
    @State private var breakMinutes = 0
    @State private var label: ShiftLabel = .none
    @State private var memo = ""
    @State private var skipExisting = true
    @State private var didCreate = false

    private var activeRange: (start: Date, end: Date) {
        duration.dateRange(from: startDate, customEnd: customEndDate)
    }

    private var plan: RepeatPlan {
        let range = activeRange
        return RecurringShiftHelper.buildPlan(
            rangeStart: range.start,
            rangeEnd: range.end,
            weekdays: weekdays,
            startHour: startHour, startMinute: startMinute,
            endHour: endHour, endMinute: endMinute,
            workplaceID: workplace?.id,
            existingShifts: allShifts,
            skipExisting: skipExisting)
    }

    var body: some View {
        let currentPlan = plan
        return NavigationStack {
            Form {
                workplaceSection.refRows()
                repeatSection.refRows()
                timeSection.refRows()
                memoSection.refRows()
                summarySection(currentPlan).refRows()
            }
            .refPage()
            .navigationTitle(L.t("Recurring Shift", "নিয়মিত শিফট"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(
                        title: L.t("Create", "বানাও"),
                        isEnabled: !currentPlan.shiftTimes.isEmpty && !didCreate
                    ) {
                        create(plan: currentPlan)
                    }
                }
            }
            .presentationBackground(DS.pageBackground)
            .onAppear { if workplace == nil { workplace = workplaces.first } }
        }
    }

    private func create(plan: RepeatPlan) {
        guard !didCreate, !plan.shiftTimes.isEmpty else { return }
        didCreate = true
        for interval in plan.shiftTimes.prefix(RecurringShiftHelper.maxGeneratedShifts) {
            let shift = Shift(start: interval.start, end: interval.end,
                              breakMinutes: breakMinutes, memo: memo,
                              workplace: workplace)
            shift.labelRaw = label.rawValue
            modelContext.insert(shift)
        }
        try? modelContext.save()
        SnapshotRefresher.syncAfterChange(in: modelContext)
        Haptics.success()
        dismiss()
    }

    @ViewBuilder
    private var workplaceSection: some View {
        Section(L.t("Workplace", "কাজের জায়গা")) {
            Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplace) {
                Text(L.t("None", "নেই")).tag(Workplace?.none)
                ForEach(workplaces) { place in
                    Text(place.name).tag(Workplace?.some(place))
                }
            }
            Picker(L.t("Label", "লেবেল"), selection: $label) {
                ForEach(ShiftLabel.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
        }
    }

    @ViewBuilder
    private var repeatSection: some View {
        Section(L.t("Repeat on", "যে বারগুলোতে হবে")) {
            WeekdayToggleRow(weekdays: $weekdays)
            Picker(L.t("Duration", "কতদিন ধরে"), selection: $duration) {
                ForEach(RepeatDuration.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            if duration != .nextMonth {
                DatePicker(L.t("From", "থেকে"), selection: $startDate, displayedComponents: .date)
            }
            if duration == .custom {
                DatePicker(L.t("Until", "পর্যন্ত"), selection: $customEndDate, displayedComponents: .date)
            }
            Toggle(L.t("Skip matching existing shifts", "আগের একই শিফট বাদ দাও"),
                   isOn: $skipExisting).tint(DS.accent)
        }
    }

    @ViewBuilder
    private var timeSection: some View {
        Section(L.t("Time", "সময়")) {
            if tenkeyTimeInput {
                ShiftTenkeyRow(title: L.t("Start", "শুরু করো"), hour: $startHour, minute: $startMinute)
                ShiftTenkeyRow(title: L.t("End", "শেষ"), hour: $endHour, minute: $endMinute)
            } else {
                TimeRow(title: L.t("Start", "শুরু করো"), hour: $startHour, minute: $startMinute)
                TimeRow(title: L.t("End", "শেষ"), hour: $endHour, minute: $endMinute)
            }
            Stepper(L.t("Break: \(breakMinutes) min", "ব্রেক: \(breakMinutes) মিনিট"),
                    value: $breakMinutes, in: 0...240, step: 15)
        }
    }

    @ViewBuilder
    private var memoSection: some View {
        Section(L.t("Memo", "মেমো")) {
            TextField(L.t("Optional note", "চাইলে নোট লেখো"), text: $memo)
        }
    }

    @ViewBuilder
    private func summarySection(_ currentPlan: RepeatPlan) -> some View {
        let count = currentPlan.shiftTimes.count
        let hours = RecurringShiftHelper.totalPaidHours(
            plan: currentPlan, breakMinutes: breakMinutes)
        let showPay = workplace != nil && workplace?.payType != .monthly
        let totalPay = showPay ? RecurringShiftHelper.totalPreviewPay(
            plan: currentPlan, breakMinutes: breakMinutes,
            isPaidLeave: false, workplace: workplace,
            adjustment: 0, manualPayEnabled: false,
            manualPay: 0, spotAmount: 0) : 0
        let range = activeRange
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(range.start.dayText) – \(range.end.dayText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if count == 0 {
                    Text(L.t("No new shifts to create.", "যোগ করার মতো নতুন শিফট নেই।"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L.t(
                        "Will create \(count) shift(s) · \(MoneyFormatter.hours(hours))"
                            + (showPay ? " · \(MoneyFormatter.string(totalPay, symbol: currencySymbol))" : "")
                            + (currentPlan.capped ? " (max)" : ""),
                        "\(count)টা শিফট যোগ হবে · \(MoneyFormatter.hours(hours))"
                            + (showPay ? " · \(MoneyFormatter.string(totalPay, symbol: currencySymbol))" : "")
                            + (currentPlan.capped ? " (সর্বোচ্চ)" : "")))
                        .font(.subheadline.weight(.semibold))
                }
                if currentPlan.skippedCount > 0 {
                    Text(L.t(
                        "Skipping \(currentPlan.skippedCount) already scheduled shift(s).",
                        "\(currentPlan.skippedCount)টা আগেই থাকা শিফট বাদ দেওয়া হচ্ছে।"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Shared numeric hour/minute input row.
struct ShiftTenkeyRow: View {
    let title: String
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 2) {
                TextField("17", value: $hour, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .frame(width: 44)
                    .onChange(of: hour) { _, value in
                        hour = min(23, max(0, value))
                    }
                Text(":").foregroundStyle(.secondary)
                TextField("00", value: $minute, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .frame(width: 44)
                    .onChange(of: minute) { _, value in
                        minute = min(59, max(0, value))
                    }
            }
            .refValuePill()
        }
    }
}

// MARK: - Bonus / allowance entry

struct BonusEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    let initialDate: Date
    @State private var date: Date
    @State private var title = "Bonus"
    @State private var amountText = ""
    @State private var workplace: Workplace?
    @State private var didSave = false

    init(initialDate: Date) {
        self.initialDate = initialDate
        _date = State(initialValue: initialDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L.t("Bonus / allowance", "বোনাস / ভাতা")) {
                    TextField(L.t("Title", "নাম"), text: $title)
                    HStack {
                        Text(L.t("Amount", "টাকা"))
                        Spacer()
                        HStack(spacing: 4) {
                            Text(currencySymbol).foregroundStyle(.secondary)
                            TextField("0", text: $amountText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 94)
                        }
                        .refValuePill()
                    }
                    DatePicker(L.t("Date", "তারিখ"), selection: $date, displayedComponents: .date)
                    Picker(L.t("Workplace", "কাজের জায়গা"), selection: $workplace) {
                        Text(L.t("None", "নেই")).tag(Workplace?.none)
                        ForEach(workplaces) { place in
                            Text(place.name).tag(Workplace?.some(place))
                        }
                    }
                }
                .refRows()
            }
            .refPage()
            .presentationBackground(DS.pageBackground)
            .navigationTitle(L.t("Add Bonus", "বোনাস যোগ করো"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(title: L.t("Save", "সেভ করো"),
                                  isEnabled: (Double(amountText) ?? 0) != 0 && !didSave) {
                        guard !didSave else { return }
                        didSave = true
                        let entry = BonusEntry(
                            date: date,
                            amount: Double(amountText) ?? 0,
                            title: title.isEmpty ? "Bonus" : title,
                            workplace: workplace)
                        modelContext.insert(entry)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Plan / day memo

struct DayEntryEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let kind: DayEntryKind
    @State private var date: Date
    @State private var title = ""
    @State private var hasTime = false
    @State private var start: Date
    @State private var end: Date
    @State private var colorHex = "#8FA6B8"
    @State private var didSave = false

    init(kind: DayEntryKind, initialDate: Date) {
        self.kind = kind
        _date = State(initialValue: initialDate)
        let cal = Calendar.current
        _start = State(initialValue: cal.date(bySettingHour: 10, minute: 0, second: 0, of: initialDate) ?? initialDate)
        _end = State(initialValue: cal.date(bySettingHour: 12, minute: 0, second: 0, of: initialDate) ?? initialDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(kind == .plan ? L.t("Plan", "প্ল্যান") : L.t("Memo", "মেমো")) {
                    TextField(kind == .plan ? "e.g. School event" : "Note for this day", text: $title)
                    DatePicker(L.t("Date", "তারিখ"), selection: $date, displayedComponents: .date)
                    if kind == .plan {
                        Toggle(L.t("Set time", "সময় দাও"), isOn: $hasTime).tint(DS.accent)
                        if hasTime {
                            DatePicker(L.t("Start", "শুরু করো"), selection: $start, displayedComponents: .hourAndMinute)
                            DatePicker(L.t("End", "শেষ"), selection: $end, displayedComponents: .hourAndMinute)
                        }
                        ColorPicker(L.t("Colour", "রঙ"), selection: Binding(
                            get: { Color(hex: colorHex) },
                            set: { colorHex = $0.hexString }
                        ))
                    }
                }
                .refRows()
            }
            .refPage()
            .presentationBackground(DS.pageBackground)
            .navigationTitle(kind == .plan ? L.t("Add Plan", "প্ল্যান যোগ করো") : L.t("Add Memo", "মেমো যোগ করো"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(title: L.t("Save", "সেভ করো"),
                                  isEnabled: !title.trimmingCharacters(in: .whitespaces).isEmpty && !didSave) {
                        guard !didSave else { return }
                        didSave = true
                        let cal = Calendar.current
                        func onDay(_ time: Date) -> Date {
                            cal.date(bySettingHour: cal.component(.hour, from: time),
                                     minute: cal.component(.minute, from: time),
                                     second: 0, of: date) ?? date
                        }
                        let entry = DayEntry(
                            date: cal.startOfDay(for: date),
                            title: title,
                            kind: kind,
                            start: hasTime ? onDay(start) : nil,
                            end: hasTime ? onDay(end) : nil,
                            colorHex: colorHex)
                        modelContext.insert(entry)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Quick add (favorites + recent patterns)

struct QuickAddView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \FavoriteShift.createdAt) private var favorites: [FavoriteShift]
    @Query(sort: \Shift.start, order: .reverse) private var recentShifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    let day: Date
    @State private var savingFavoriteFrom: Shift?
    @State private var didAdd = false
    @State private var savedFavoriteFromIDs: Set<UUID> = []

    /// Voice / AI text quick-add presentation (mic = autoStart,
    /// typed phrase = initialText parsed straight to confirm).
    private struct VoiceSheetRequest: Identifiable {
        let id = UUID()
        let autoStart: Bool
        let initialText: String
    }
    @State private var voiceSheet: VoiceSheetRequest?
    @State private var quickText = ""

    /// Distinct recent patterns (workplace + times), newest first.
    private var recentPatterns: [Shift] {
        var seen = Set<String>()
        var result: [Shift] = []
        for shift in recentShifts {
            let cal = Calendar.current
            let key = "\(shift.workplace?.id.uuidString ?? shift.spotName)-\(cal.component(.hour, from: shift.start)):\(cal.component(.minute, from: shift.start))-\(cal.component(.hour, from: shift.end)):\(cal.component(.minute, from: shift.end))"
            if seen.insert(key).inserted {
                result.append(shift)
            }
            if result.count >= 8 { break }
        }
        return result
    }

    var body: some View {
        let patterns = recentPatterns
        return NavigationStack {
            List {
                voiceTextSection.refRows()
                favoritesSection.refRows()
                recentSection(patterns).refRows()
            }
            .disabled(didAdd)
            .refPage()
            .presentationBackground(DS.pageBackground)
            .navigationTitle(L.t("Quick Add", "ঝটপট যোগ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Close", "বন্ধ করো")) { dismiss() }
                }
            }
            .sheet(item: $voiceSheet) { request in
                VoiceAddView(autoStart: request.autoStart,
                             initialText: request.initialText,
                             initialDay: day)
            }
            .alert(L.t("Save as favorite", "পছন্দে সেভ করো"), isPresented: Binding(
                get: { savingFavoriteFrom != nil },
                set: { if !$0 { savingFavoriteFrom = nil } }
            )) {
                Button(L.t("Save", "সেভ করো")) {
                    if let shift = savingFavoriteFrom { saveFavorite(from: shift) }
                    savingFavoriteFrom = nil
                }
                Button(L.t("Cancel", "বাতিল"), role: .cancel) { savingFavoriteFrom = nil }
            } message: {
                Text("Save this shift pattern for one-tap adding.")
            }
        }
    }

    private func copy(_ shift: Shift) {
        guard !didAdd else { return }
        didAdd = true
        let cal = Calendar.current
        let start = cal.date(bySettingHour: cal.component(.hour, from: shift.start),
                             minute: cal.component(.minute, from: shift.start),
                             second: 0, of: day) ?? day
        var end = cal.date(bySettingHour: cal.component(.hour, from: shift.end),
                           minute: cal.component(.minute, from: shift.end),
                           second: 0, of: day) ?? day
        if end <= start { end = cal.date(byAdding: .day, value: 1, to: end) ?? end }
        let copy = Shift(start: start, end: end, breakMinutes: shift.breakMinutes,
                         memo: shift.memo, workplace: shift.workplace)
        copy.labelRaw = shift.labelRaw
        copy.adjustmentAmount = shift.adjustmentAmount
        modelContext.insert(copy)
    }

    /// Bangla voice button + AI text quick-add, both landing on the
    /// editable confirm card in VoiceAddView. Phrases with no date
    /// land on `day` (the day Quick Add was opened for).
    @ViewBuilder
    private var voiceTextSection: some View {
        Section(L.t("Voice / AI quick add", "ভয়েস / AI ঝটপট যোগ")) {
            Button {
                voiceSheet = VoiceSheetRequest(autoStart: true, initialText: "")
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(DS.accentInk)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(DS.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("Voice add", "ভয়েসে যোগ করো"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(L.t("Say it in Bangla: “কাল বিকাল ৫টা থেকে ১০টা”",
                                 "বাংলায় বলো: “কাল বিকাল ৫টা থেকে ১০টা”"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                TextField(L.t("Type a shift… e.g. tomorrow 17-22",
                              "শিফট লেখো… যেমন: কাল ৫টা থেকে ১০টা"),
                          text: $quickText)
                    .submitLabel(.done)
                    .onSubmit { submitQuickText() }
                Button {
                    submitQuickText()
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(DS.accentInk)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(DS.accent))
                }
                .buttonStyle(.plain)
                .disabled(quickText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel(L.t("Check shift", "শিফটটা দেখো"))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(VoiceAddView.exampleChips, id: \.self) { chip in
                        Button(chip) {
                            quickText = chip
                            voiceSheet = VoiceSheetRequest(autoStart: false,
                                                           initialText: chip)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.accentDark)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(DS.accentPale))
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func submitQuickText() {
        let trimmed = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        voiceSheet = VoiceSheetRequest(autoStart: false, initialText: trimmed)
    }

    @ViewBuilder
    private var favoritesSection: some View {
        Section("Favorites — tap to add to \(day.dayText)") {
            if favorites.isEmpty {
                Text("No favorites yet. Save one from a recent shift below, or from the shift editor.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(favorites) { favorite in
                Button {
                    guard !didAdd else { return }
                    didAdd = true
                    modelContext.insert(favorite.makeShift(on: day))
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "star.fill").foregroundStyle(DS.accentDark)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(favorite.name).font(.subheadline.weight(.semibold))
                            Text("\(favorite.workplace?.name ?? "No workplace") · \(favorite.timeText)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DS.accentInk)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(DS.accent))
                    }
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) {
                        modelContext.delete(favorite)
                    } label: { Label(L.t("Delete", "মুছো"), systemImage: "trash") }
                }
            }
        }
    }

    @ViewBuilder
    private func recentSection(_ patterns: [Shift]) -> some View {
        Section("Recent shifts — tap to copy to \(day.dayText)") {
            ForEach(patterns) { shift in
                HStack(spacing: 10) {
                    Button {
                        copy(shift)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shift.displayName).font(.subheadline.weight(.semibold))
                            Text("\(shift.start.timeText) – \(shift.end.timeText) · break \(shift.breakMinutes)m")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        savingFavoriteFrom = shift
                    } label: {
                        Image(systemName: "star")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.t("Save as favorite", "পছন্দে সেভ করো"))
                }
            }
        }
    }

    private func saveFavorite(from shift: Shift) {
        guard !savedFavoriteFromIDs.contains(shift.id) else { return }
        savedFavoriteFromIDs.insert(shift.id)
        let cal = Calendar.current
        let favorite = FavoriteShift(
            name: "\(shift.displayName) \(shift.start.timeText)",
            startHour: cal.component(.hour, from: shift.start),
            startMinute: cal.component(.minute, from: shift.start),
            endHour: cal.component(.hour, from: shift.end),
            endMinute: cal.component(.minute, from: shift.end),
            breakMinutes: shift.breakMinutes,
            label: shift.label,
            workplace: shift.workplace)
        modelContext.insert(favorite)
    }
}

/// Shared hour/minute menu row (15-minute steps).
struct TimeRow: View {
    let title: String
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 2) {
                Picker("\(title) hour", selection: $hour) {
                    ForEach(0..<24, id: \.self) { h in
                        Text(String(format: "%02d", h)).tag(h)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                // Fixed width + no wrapping: without this the menu
                // label collapses and "17" stacks as 1 over 7.
                .frame(width: 52)
                .fixedSize(horizontal: true, vertical: false)
                Text(":").foregroundStyle(.secondary)
                Picker("\(title) minute", selection: $minute) {
                    ForEach([0, 15, 30, 45], id: \.self) { m in
                        Text(String(format: "%02d", m)).tag(m)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 52)
                .fixedSize(horizontal: true, vertical: false)
            }
            .font(.body.monospacedDigit())
            .lineLimit(1)
            .refValuePill()
        }
    }
}
