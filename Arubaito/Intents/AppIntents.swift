import AppIntents
import Foundation
import SwiftData

// Siri / Shortcuts intents. They run in the app process and read/write
// through `ArubaitoModelContainer.shared` — the same store the UI
// observes — so an intent-added shift appears in the calendar live.
//
// Note: Siri itself handles English commands; Bangla voice goes through
// the in-app VoiceAddView (bn-BD recognizer), opened by
// `OpenVoiceAddIntent`, the Control Center mic and the quick action.
//
// Rule honoured throughout: no draft `@Model` objects are ever created.
// A `Shift` is constructed and inserted only inside `perform()`, after
// every parameter is resolved and the duplicate guard has passed.

// MARK: - Workplace entity

struct WorkplaceEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Workplace"
    static var defaultQuery = WorkplaceQuery()

    var id: UUID
    @Property(title: "Name") var name: String

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct WorkplaceQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [WorkplaceEntity] {
        let all = await MainActor.run { IntentData.workplaceEntities() }
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WorkplaceEntity] {
        await MainActor.run { IntentData.workplaceEntities() }
    }

    /// Fuzzy name match so "konbini", "Family Mart" or a partial name
    /// still resolves to the right workplace. Best matches first; Siri
    /// disambiguates when several come back close.
    func entities(matching string: String) async throws -> [WorkplaceEntity] {
        let all = await MainActor.run { IntentData.workplaceEntities() }
        return all
            .map { (entity: $0, score: IntentData.matchScore(query: string, name: $0.name)) }
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .map(\.entity)
    }
}

// MARK: - Shared data access

@MainActor
enum IntentData {
    static var context: ModelContext { ArubaitoModelContainer.shared.mainContext }

    static func workplaces() -> [Workplace] {
        (try? context.fetch(FetchDescriptor<Workplace>(
            sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    static func workplaceEntities() -> [WorkplaceEntity] {
        workplaces().map { WorkplaceEntity(id: $0.id, name: $0.name) }
    }

    static func shifts() -> [Shift] {
        (try? context.fetch(FetchDescriptor<Shift>(
            sortBy: [SortDescriptor(\.start)]))) ?? []
    }

    static func bonuses() -> [BonusEntry] {
        (try? context.fetch(FetchDescriptor<BonusEntry>(
            sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    static var currencySymbol: String {
        UserDefaults.standard.string(forKey: SettingsKey.currencySymbol) ?? "¥"
    }

    /// 0 = no match. Exact > prefix > substring > subsequence, on a
    /// normalised (lowercased, punctuation/space-stripped) form so
    /// "FamilyMart" matches "family mart" and vice versa.
    nonisolated static func matchScore(query: String, name: String) -> Int {
        func normalise(_ value: String) -> String {
            value.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let q = normalise(query)
        let n = normalise(name)
        guard !q.isEmpty, !n.isEmpty else { return 0 }
        if q == n { return 100 }
        if n.hasPrefix(q) || q.hasPrefix(n) { return 80 }
        if n.contains(q) || q.contains(n) { return 60 }
        // Subsequence: every query character appears in order.
        var rest = Substring(n)
        for character in q {
            guard let index = rest.firstIndex(of: character) else { return 0 }
            rest = rest[rest.index(after: index)...]
        }
        return 30
    }
}

// MARK: - Add shift

struct AddShiftIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Shift"
    static var description = IntentDescription(
        "Add a shift at one of your workplaces. Asks for anything missing and refuses exact duplicates.")

    @Parameter(title: "Date")
    var date: Date?

    @Parameter(title: "Start Time")
    var startTime: Date?

    @Parameter(title: "End Time")
    var endTime: Date?

    @Parameter(title: "Workplace")
    var workplace: WorkplaceEntity?

    @Parameter(title: "Break (minutes)", default: 0)
    var breakMinutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Add a shift") {
            \.$workplace
            \.$date
            \.$startTime
            \.$endTime
            \.$breakMinutes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = IntentData.context
        let workplaces = IntentData.workplaces()
        guard !workplaces.isEmpty else {
            return .result(dialog: "You have no workplace yet. Open Arubaito and add one first, then I can add shifts.")
        }

        // Resolve the workplace: given, or the only one, or ask.
        let workplaceEntity: WorkplaceEntity
        if let workplace {
            workplaceEntity = workplace
        } else if workplaces.count == 1, let only = workplaces.first {
            workplaceEntity = WorkplaceEntity(id: only.id, name: only.name)
        } else {
            workplaceEntity = try await $workplace.requestValue("Which workplace is this shift at?")
        }
        guard let place = workplaces.first(where: { $0.id == workplaceEntity.id }) else {
            return .result(dialog: "I couldn't find that workplace anymore. Nothing was added.")
        }

        let day = try await resolvedDate()
        let startClock = try await resolvedStartTime()
        let endClock = try await resolvedEndTime()

        let cal = Calendar.current
        func combine(clock: Date) -> Date {
            cal.date(bySettingHour: cal.component(.hour, from: clock),
                     minute: cal.component(.minute, from: clock),
                     second: 0, of: day) ?? day
        }
        let start = combine(clock: startClock)
        var end = combine(clock: endClock)
        if end <= start {
            // Overnight shift (same rule as the in-app editor).
            end = cal.date(byAdding: .day, value: 1, to: end) ?? end
        }
        let durationMinutes = Int(end.timeIntervalSince(start) / 60)
        guard durationMinutes > 0, durationMinutes <= 24 * 60 else {
            return .result(dialog: "That shift length doesn't look right. Nothing was added.")
        }
        let breakValue = max(0, breakMinutes)
        guard breakValue < durationMinutes else {
            return .result(dialog: "The break is longer than the shift itself. Nothing was added.")
        }

        // Duplicate guard: exact copy, same times elsewhere, or an
        // overlap at the same workplace — refuse and say what exists.
        let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
        for existing in IntentData.shifts() {
            let sameTimes = existing.start == start && existing.end == end
            if sameTimes && existing.workplace?.id == place.id {
                return .result(dialog: "That exact shift is already there: \(place.name), \(start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) \(start.formatted(timeFormat))–\(end.formatted(timeFormat)). Nothing was added.")
            }
            if sameTimes {
                return .result(dialog: "You already have a shift at those exact times (\(existing.displayName)). Nothing was added.")
            }
            if existing.workplace?.id == place.id,
               existing.start < end, start < existing.end {
                return .result(dialog: "That overlaps your existing \(place.name) shift \(existing.start.formatted(timeFormat))–\(existing.end.formatted(timeFormat)) that day. Nothing was added.")
            }
        }

        // Only now — parameters resolved, guard passed — create + insert.
        let shift = Shift(start: start, end: end,
                          breakMinutes: breakValue, workplace: place)
        context.insert(shift)
        do {
            try context.save()
        } catch {
            context.delete(shift)
            return .result(dialog: "I couldn't save that shift. Nothing was added.")
        }
        SnapshotRefresher.refresh(in: context)

        let pay = MoneyFormatter.string(shift.pay, symbol: IntentData.currencySymbol)
        let breakText = breakValue > 0 ? ", break \(breakValue) minutes" : ""
        return .result(dialog: "Added \(place.name) on \(start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(start.formatted(timeFormat))–\(end.formatted(timeFormat))\(breakText). That's about \(pay).")
    }

    private func resolvedDate() async throws -> Date {
        if let date { return Calendar.current.startOfDay(for: date) }
        let value = try await $date.requestValue("Which day is the shift?")
        return Calendar.current.startOfDay(for: value)
    }

    private func resolvedStartTime() async throws -> Date {
        if let startTime { return startTime }
        return try await $startTime.requestValue("What time does it start?")
    }

    private func resolvedEndTime() async throws -> Date {
        if let endTime { return endTime }
        return try await $endTime.requestValue("What time does it end?")
    }
}

// MARK: - Today's shift

struct TodayShiftIntent: AppIntent {
    static var title: LocalizedStringResource = "Today's Shift"
    static var description = IntentDescription(
        "Hear today's shift time, workplace and when to leave.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cal = Calendar.current
        let now = Date()
        let shifts = IntentData.shifts()
        let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
        let todays = shifts.filter { cal.isDateInToday($0.start) }

        if todays.isEmpty {
            if let next = shifts.first(where: { $0.start > now }) {
                return .result(dialog: "No shift today. Your next shift is \(next.displayName) on \(next.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) at \(next.start.formatted(timeFormat)).")
            }
            return .result(dialog: "No shift today, and nothing coming up.")
        }

        let parts = todays.map { shift -> String in
            var text = "\(shift.displayName), \(shift.start.formatted(timeFormat)) to \(shift.end.formatted(timeFormat))"
            if let leaveBy = SnapshotRefresher.leaveBy(for: shift), leaveBy > now {
                text += ". Leave by \(leaveBy.formatted(timeFormat))"
            }
            return text
        }
        let prefix = todays.count == 1 ? "Today: " : "Today you have \(todays.count) shifts: "
        return .result(dialog: "\(prefix)\(parts.joined(separator: ". ")).")
    }
}

// MARK: - This month's pay

struct MonthPayIntent: AppIntent {
    static var title: LocalizedStringResource = "This Month's Pay"
    static var description = IntentDescription(
        "Hear this month's pay so far and progress toward your goal.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        let cal = Calendar.current
        let shifts = IntentData.shifts()
        let total = PayEngine.monthTotal(month: now, shifts: shifts,
                                         workplaces: IntentData.workplaces(),
                                         bonuses: IntentData.bonuses())
        let monthShifts = shifts.filter {
            cal.isDate($0.start, equalTo: now, toGranularity: .month)
        }
        let hours = monthShifts.reduce(0) { $0 + $1.paidHours }
        let symbol = IntentData.currencySymbol
        var text = "This month you've earned \(MoneyFormatter.string(total, symbol: symbol)) from \(monthShifts.count) shifts, \(MoneyFormatter.hours(hours))."
        let goal = (UserDefaults.standard.object(forKey: SettingsKey.monthlyGoal) as? Double) ?? 100_000
        if goal > 0 {
            if total >= goal {
                text += " You've reached your \(MoneyFormatter.string(goal, symbol: symbol)) goal."
            } else {
                let percent = Int((total / goal * 100).rounded())
                text += " That's \(percent)% of your \(MoneyFormatter.string(goal, symbol: symbol)) goal, \(MoneyFormatter.string(goal - total, symbol: symbol)) to go."
            }
        }
        return .result(dialog: "\(text)")
    }
}

// MARK: - Open the app to a screen

struct OpenVoiceAddIntent: AppIntent {
    static var title: LocalizedStringResource = "Voice Add Shift"
    static var description = IntentDescription(
        "Open Arubaito straight into voice adding — speak in Bangla or English.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkRouter.shared.handle(.voiceAdd)
        return .result()
    }
}

struct OpenAddShiftIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Add Shift"
    static var description = IntentDescription(
        "Open Arubaito's add-shift editor for today.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkRouter.shared.handle(.addShift)
        return .result()
    }
}

// MARK: - App Shortcuts (Siri phrases + Shortcuts gallery)

struct ArubaitoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddShiftIntent(),
            phrases: [
                "Add a shift in \(.applicationName)",
                "Add shift in \(.applicationName)",
                "New shift in \(.applicationName)"
            ],
            shortTitle: "Add Shift",
            systemImageName: "calendar.badge.plus")
        AppShortcut(
            intent: TodayShiftIntent(),
            phrases: [
                "What's my shift today in \(.applicationName)",
                "Today's shift in \(.applicationName)",
                "Do I work today in \(.applicationName)"
            ],
            shortTitle: "Today's Shift",
            systemImageName: "briefcase")
        AppShortcut(
            intent: MonthPayIntent(),
            phrases: [
                "How much did I earn this month in \(.applicationName)",
                "This month's pay in \(.applicationName)",
                "My pay in \(.applicationName)"
            ],
            shortTitle: "This Month's Pay",
            systemImageName: "yensign.circle")
        AppShortcut(
            intent: OpenVoiceAddIntent(),
            phrases: [
                "Voice add a shift in \(.applicationName)",
                "Speak a shift in \(.applicationName)"
            ],
            shortTitle: "Voice Add",
            systemImageName: "mic.fill")
    }

    static var shortcutTileColor: ShortcutTileColor = .yellow
}
