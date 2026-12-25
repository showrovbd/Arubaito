import SwiftUI
import SwiftData

/// Add / edit a shift. Times are picked in 15-minute steps, matching how
/// Japanese shift schedules are written. If the end time is not after the
/// start time, the shift is treated as overnight (ends the next day).
struct ShiftEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    private let existing: Shift?

    @State private var day: Date
    @State private var startHour: Int
    @State private var startMinute: Int
    @State private var endHour: Int
    @State private var endMinute: Int
    @State private var breakMinutes: Int
    @State private var memo: String
    @State private var workplace: Workplace?
    @State private var showingNewWorkplace = false
    @State private var showingDeleteConfirm = false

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

    private var isOvernight: Bool { endDate > Calendar.current.startOfDay(for: day).addingTimeInterval(86400 - 1) && !Calendar.current.isDate(startDate, inSameDayAs: endDate) }

    private var previewPay: Double {
        guard let workplace else { return 0 }
        return WageCalculator.pay(start: startDate, end: endDate, breakMinutes: breakMinutes,
                                  hourlyWage: workplace.hourlyWage,
                                  nightPremium: workplace.nightPremiumEnabled)
    }

    private var paidHours: Double {
        Double(max(0, Int(endDate.timeIntervalSince(startDate) / 60) - breakMinutes)) / 60
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Workplace") {
                    if workplaces.isEmpty {
                        Button {
                            showingNewWorkplace = true
                        } label: {
                            Label("Create your first workplace", systemImage: "building.2")
                        }
                    } else {
                        Picker("Workplace", selection: $workplace) {
                            Text("None").tag(Workplace?.none)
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
                            Label("New workplace", systemImage: "plus")
                        }
                    }
                }

                Section("Schedule") {
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    timePicker(title: "Start", hour: $startHour, minute: $startMinute)
                    timePicker(title: "End", hour: $endHour, minute: $endMinute)
                    if isOvernight {
                        Label("Overnight — ends the next day", systemImage: "moon.fill")
                            .font(.caption)
                            .foregroundStyle(.indigo)
                    }
                    Stepper("Break: \(breakMinutes) min", value: $breakMinutes, in: 0...240, step: 15)
                }

                Section("Memo") {
                    TextField("Optional note", text: $memo)
                }

                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Paid time").font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.hours(paidHours)).font(.headline)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Pay").font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.string(previewPay, symbol: currencySymbol))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.indigo)
                        }
                    }
                    if workplace?.nightPremiumEnabled == true,
                       WageCalculator.nightMinutes(start: startDate, end: endDate) > 0 {
                        Label("Includes +25% night premium (22:00–05:00)", systemImage: "moon.stars")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("Delete shift", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Shift" : "Edit Shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingNewWorkplace) {
                WorkplaceEditorView { created in
                    workplace = created
                }
            }
            .confirmationDialog("Delete this shift?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let existing { modelContext.delete(existing) }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                if workplace == nil, existing == nil {
                    workplace = workplaces.first
                }
            }
        }
    }

    private func timePicker(title: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker("\(title) hour", selection: hour) {
                ForEach(0..<24, id: \.self) { h in
                    Text(String(format: "%02d", h)).tag(h)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            Text(":").foregroundStyle(.secondary)
            Picker("\(title) minute", selection: minute) {
                ForEach([0, 15, 30, 45], id: \.self) { m in
                    Text(String(format: "%02d", m)).tag(m)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private func save() {
        if let existing {
            existing.start = startDate
            existing.end = endDate
            existing.breakMinutes = breakMinutes
            existing.memo = memo
            existing.workplace = workplace
        } else {
            let shift = Shift(start: startDate, end: endDate,
                              breakMinutes: breakMinutes, memo: memo,
                              workplace: workplace)
            modelContext.insert(shift)
        }
        dismiss()
    }
}
