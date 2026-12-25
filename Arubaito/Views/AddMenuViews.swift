import SwiftUI
import SwiftData

// MARK: - Recurring shifts

/// Create the same shift on selected weekdays across a date range.
struct RecurringShiftView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]

    @State private var workplace: Workplace?
    @State private var startDate = Date()
    @State private var endDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var weekdays: Set<Int> = [2, 4, 6] // Mon Wed Fri
    @State private var startHour = 17
    @State private var startMinute = 0
    @State private var endHour = 22
    @State private var endMinute = 0
    @State private var breakMinutes = 0
    @State private var label: ShiftLabel = .none
    @State private var didCreate = false

    private let weekdayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// Hard cap so a huge date range can't create thousands of shifts.
    static let maxGeneratedShifts = 366

    private var generatedDays: [Date] {
        let cal = Calendar.current
        var days: [Date] = []
        var cursor = cal.startOfDay(for: startDate)
        let last = cal.startOfDay(for: endDate)
        while cursor <= last {
            if weekdays.contains(cal.component(.weekday, from: cursor)) {
                days.append(cursor)
                if days.count >= Self.maxGeneratedShifts { break }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return days
    }

    var body: some View {
        let days = generatedDays
        return NavigationStack {
            Form {
                workplaceSection.refRows()
                repeatSection.refRows()
                timeSection.refRows()
                summarySection(count: days.count).refRows()
            }
            .refPage()
            .navigationTitle(L.t("Recurring Shift", "নিয়মিত শিফট"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RefSaveButton(title: L.t("Create", "বানাও"), isEnabled: !days.isEmpty && !didCreate) {
                        create(days: days)
                    }
                }
            }
            .presentationBackground(DS.pageBackground)
            .onAppear { if workplace == nil { workplace = workplaces.first } }
        }
    }

    private func create(days: [Date]) {
        guard !didCreate else { return }
        didCreate = true
        let cal = Calendar.current
        for day in days.prefix(Self.maxGeneratedShifts) {
            let start = cal.date(bySettingHour: startHour, minute: startMinute, second: 0, of: day) ?? day
            var end = cal.date(bySettingHour: endHour, minute: endMinute, second: 0, of: day) ?? day
            if end <= start { end = cal.date(byAdding: .day, value: 1, to: end) ?? end }
            let shift = Shift(start: start, end: end, breakMinutes: breakMinutes, workplace: workplace)
            shift.labelRaw = label.rawValue
            modelContext.insert(shift)
        }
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
        Section(L.t("Repeat on", "যে দিনগুলোতে হবে")) {
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { day in
                    Button {
                        if weekdays.contains(day) { weekdays.remove(day) }
                        else { weekdays.insert(day) }
                    } label: {
                        Text(weekdayNames[day - 1])
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(
                                weekdays.contains(day)
                                    ? DS.accent
                                    : DS.pageBackground))
                            .foregroundStyle(weekdays.contains(day) ? DS.accentInk : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            DatePicker(L.t("From", "থেকে"), selection: $startDate, displayedComponents: .date)
            DatePicker(L.t("Until", "পর্যন্ত"), selection: $endDate, displayedComponents: .date)
        }
    }

    @ViewBuilder
    private var timeSection: some View {
        Section(L.t("Time", "সময়")) {
            TimeRow(title: L.t("Start", "শুরু করো"), hour: $startHour, minute: $startMinute)
            TimeRow(title: L.t("End", "শেষ"), hour: $endHour, minute: $endMinute)
            Stepper("Break: \(breakMinutes) min", value: $breakMinutes, in: 0...240, step: 15)
        }
    }

    @ViewBuilder
    private func summarySection(count: Int) -> some View {
        Section {
            Text(count >= RecurringShiftView.maxGeneratedShifts
                 ? "Will create \(count) shifts (maximum)."
                 : "Will create \(count) shifts.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
