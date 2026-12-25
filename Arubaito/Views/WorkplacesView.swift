import SwiftUI
import SwiftData

struct WorkplacesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @State private var editing: Workplace?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            Group {
                if workplaces.isEmpty {
                    ContentUnavailableView(
                        "No workplaces yet",
                        systemImage: "building.2",
                        description: Text("Add the places you work — convenience store, restaurant, warehouse — with their hourly wage.")
                    )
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
                                    } label: {
                                        Label("Delete workplace", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("Workplaces")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                    .accessibilityLabel("Add workplace")
                }
            }
            .sheet(isPresented: $adding) {
                WorkplaceEditorView()
            }
            .sheet(item: $editing) { place in
                WorkplaceEditorView(workplace: place)
            }
        }
    }

    private func workplaceCard(_ place: Workplace) -> some View {
        let totalPay = place.shifts.reduce(0) { $0 + $1.pay }
        let totalHours = place.shifts.reduce(0) { $0 + $1.paidHours }
        return Card {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(place.color.gradient)
                        .frame(width: 52, height: 52)
                    Image(systemName: "briefcase.fill")
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name)
                        .font(.headline)
                    Text("\(MoneyFormatter.string(place.hourlyWage, symbol: currencySymbol))/h\(place.nightPremiumEnabled ? " · night +25%" : "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(place.shifts.count) shifts · \(MoneyFormatter.hours(totalHours)) · \(MoneyFormatter.string(totalPay, symbol: currencySymbol)) total")
                        .font(.caption)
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
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    private let existing: Workplace?
    private let onCreate: ((Workplace) -> Void)?

    @State private var name: String
    @State private var wageText: String
    @State private var colorHex: String
    @State private var nightPremium: Bool
    @State private var showingDeleteConfirm = false

    init(workplace: Workplace? = nil, onCreate: ((Workplace) -> Void)? = nil) {
        existing = workplace
        self.onCreate = onCreate
        _name = State(initialValue: workplace?.name ?? "")
        _wageText = State(initialValue: workplace.map { String(Int($0.hourlyWage)) } ?? "1200")
        _colorHex = State(initialValue: workplace?.colorHex ?? Workplace.palette[6])
        _nightPremium = State(initialValue: workplace?.nightPremiumEnabled ?? true)
    }

    private var wage: Double { Double(wageText) ?? 0 }
    private var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && wage > 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section("Workplace") {
                    TextField("Name (e.g. FamilyMart)", text: $name)
                    HStack {
                        Text("Hourly wage")
                        Spacer()
                        Text(currencySymbol).foregroundStyle(.secondary)
                        TextField("1200", text: $wageText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    Toggle("Night premium +25% (22:00–05:00)", isOn: $nightPremium)
                }

                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Workplace.palette, id: \.self) { hex in
                            Button {
                                colorHex = hex
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 40, height: 40)
                                    if colorHex == hex {
                                        Image(systemName: "checkmark")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Colour \(hex)")
                        }
                    }
                    .padding(.vertical, 4)

                    ColorPicker("Custom colour", selection: Binding(
                        get: { Color(hex: colorHex) },
                        set: { colorHex = $0.hexString }
                    ))
                }

                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("Delete workplace", systemImage: "trash")
                        }
                    } footer: {
                        Text("Shifts keep their times but lose this workplace and its pay.")
                    }
                }
            }
            .navigationTitle(existing == nil ? "New Workplace" : "Edit Workplace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!isValid)
                }
            }
            .confirmationDialog("Delete this workplace?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let existing { modelContext.delete(existing) }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let existing {
            existing.name = trimmed
            existing.hourlyWage = wage
            existing.colorHex = colorHex
            existing.nightPremiumEnabled = nightPremium
        } else {
            let place = Workplace(name: trimmed, hourlyWage: wage,
                                  colorHex: colorHex, nightPremiumEnabled: nightPremium)
            modelContext.insert(place)
            onCreate?(place)
        }
        dismiss()
    }
}
