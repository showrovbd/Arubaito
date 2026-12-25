import AppIntents
import WidgetKit
import SwiftUI

// Widget set for Arubaito. All data comes from the App Group snapshot
// (`SharedSnapshot`) the app writes; widgets never open the SwiftData
// store. The snapshot can be stale (app not opened since yesterday), so
// every date is validated against the entry date before display.
//
// Look: always light — pale theme-tinted background, white cards, dark
// text — even in system dark mode, matching the app. The theme accent
// arrives as hex in the snapshot. Lock Screen accessories are the one
// exception: the system tints them, so they use a clear background.

// MARK: - Timeline

struct ArubaitoEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedSnapshot
}

struct ArubaitoProvider: TimelineProvider {
    func placeholder(in context: Context) -> ArubaitoEntry {
        ArubaitoEntry(date: Date(), snapshot: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (ArubaitoEntry) -> Void) {
        completion(ArubaitoEntry(date: Date(),
                                 snapshot: context.isPreview ? Self.sample : SharedStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ArubaitoEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedStore.load()
        let cal = Calendar.current

        // Entry points where the rendered text changes: hourly (relative
        // "in 2h" labels), leave-by, shift start/end, and midnight (when
        // "today" rolls over). Same snapshot throughout; views validate
        // dates against each entry's date.
        var points: Set<Date> = [now]
        for hour in 1...12 {
            if let date = cal.date(byAdding: .hour, value: hour, to: now) {
                points.insert(date)
            }
        }
        for date in [snapshot.todayLeaveBy, snapshot.todayShiftStart,
                     snapshot.todayShiftEnd, snapshot.nextShiftStart] {
            if let date, date > now { points.insert(date) }
        }
        if let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) {
            points.insert(midnight)
        }
        let entries = points.sorted().map { ArubaitoEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    static let sample = SharedSnapshot(
        monthPay: 86_400, monthHours: 72, monthShiftCount: 14,
        currencySymbol: "¥",
        todayShiftText: "FamilyMart · Today 17:00–22:00",
        todayShiftColorHex: "#8FA6B8",
        nextShiftText: "FamilyMart · Tomorrow 17:00–22:00",
        nextShiftColorHex: "#8FA6B8",
        updatedAt: Date(),
        todayWorkplaceName: "FamilyMart",
        todayShiftStart: Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()),
        todayShiftEnd: Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date()),
        todayLeaveBy: Calendar.current.date(bySettingHour: 16, minute: 20, second: 0, of: Date()),
        todayShiftPay: 6_250,
        nextWorkplaceName: "FamilyMart",
        nextShiftStart: Calendar.current.date(byAdding: .day, value: 1, to: Date()),
        nextShiftEnd: Calendar.current.date(byAdding: .day, value: 1, to: Date()),
        nextLeaveBy: nil,
        monthGoal: 100_000,
        weekHours: 18, weekLimitHours: 28,
        themeAccentHex: "#FFD21F", themeAccentDarkHex: "#A87B00",
        themePageHex: "#F3F1F8", themeAccentSoftHex: "#FFF0B3")
}

// MARK: - Shared styling / formatting

private enum W {
    static let ink = Color(hex: "#1C1C22")
    static let secondary = Color(hex: "#6B6B76")
    static let danger = Color(hex: "#E5484D")

    static func accent(_ s: SharedSnapshot) -> Color {
        Color(hex: s.themeAccentHex ?? "#FFD21F")
    }
    static func accentDark(_ s: SharedSnapshot) -> Color {
        Color(hex: s.themeAccentDarkHex ?? "#A87B00")
    }
    static func page(_ s: SharedSnapshot) -> Color {
        Color(hex: s.themePageHex ?? "#F3F1F8")
    }
    static func accentSoft(_ s: SharedSnapshot) -> Color {
        Color(hex: s.themeAccentSoftHex ?? "#FFF0B3")
    }
    /// Dark text on bright accents (sunshine yellow), white on deep ones.
    static func onAccent(_ s: SharedSnapshot) -> Color {
        let hex = (s.themeAccentHex ?? "#FFD21F")
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6 ? ink : .white
    }

    static func money(_ amount: Double, _ s: SharedSnapshot) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let number = formatter.string(from: NSNumber(value: amount.rounded()))
            ?? "\(Int(amount.rounded()))"
        return "\(s.currencySymbol)\(number)"
    }

    static func hours(_ hours: Double) -> String {
        hours == hours.rounded() ? "\(Int(hours))h" : String(format: "%.1fh", hours)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func dayTime(_ date: Date, relativeTo now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today \(time(date))" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)),
           cal.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(time(date))"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            + " \(time(date))"
    }

    /// "in 2h 15m" / "in 40m" / "now" for a future moment.
    static func relative(to date: Date, from now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes)m" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "in \(hours)h" : "in \(hours)h \(rest)m"
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

private extension WidgetFamily {
    var isAccessory: Bool {
        self == .accessoryRectangular || self == .accessoryCircular || self == .accessoryInline
    }
}

/// Validated view of the snapshot for one entry date. "Today" fields are
/// only honoured if the shift really starts today; "next" only if it is
/// still in the future — otherwise a stale snapshot would lie.
private struct SnapshotView {
    let entry: ArubaitoEntry
    var s: SharedSnapshot { entry.snapshot }
    var now: Date { entry.date }

    var todayStart: Date? {
        guard let start = s.todayShiftStart,
              Calendar.current.isDate(start, inSameDayAs: now) else { return nil }
        return start
    }
    var todayEnd: Date? { todayStart == nil ? nil : s.todayShiftEnd }
    var todayName: String? { todayStart == nil ? nil : s.todayWorkplaceName }
    var todayLeaveBy: Date? { todayStart == nil ? nil : s.todayLeaveBy }
    var todayPay: Double? { todayStart == nil ? nil : s.todayShiftPay }
    var todayColor: Color {
        Color(hex: (todayStart == nil ? nil : s.todayShiftColorHex) ?? "#8FA6B8")
    }

    var nextStart: Date? {
        guard let start = s.nextShiftStart, start > now,
              start != todayStart else { return nil }
        return start
    }
    var nextEnd: Date? { nextStart == nil ? nil : s.nextShiftEnd }
    var nextName: String? { nextStart == nil ? nil : s.nextWorkplaceName }
    var nextLeaveBy: Date? { nextStart == nil ? nil : s.nextLeaveBy }

    var goal: Double { s.monthGoal ?? 0 }
    var goalFraction: Double {
        goal > 0 ? min(1, max(0, s.monthPay / goal)) : 0
    }
    var weekHours: Double { s.weekHours ?? 0 }
    var weekLimit: Double { s.weekLimitHours ?? 28 }
    var weekFraction: Double {
        weekLimit > 0 ? min(1, max(0, weekHours / weekLimit)) : 0
    }
    var weekOver: Bool { weekHours > weekLimit }
}

// MARK: - Small building blocks

private struct WidgetHeader: View {
    let snapshot: SharedSnapshot
    let title: String
    var icon: String = "briefcase.fill"

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(W.accentDark(snapshot))
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(W.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

private struct ProgressBar: View {
    let fraction: Double
    let snapshot: SharedSnapshot
    var danger: Bool = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(W.accentSoft(snapshot))
                Capsule()
                    .fill(danger ? W.danger : W.accentDark(snapshot))
                    .frame(width: max(6, geo.size.width * fraction))
            }
        }
        .frame(height: 8)
    }
}

private struct AddShiftButton: View {
    let snapshot: SharedSnapshot
    var compact: Bool = false

    var body: some View {
        Link(destination: URL(string: "arubaito://add-shift")!) {
            Label(compact ? "Add" : "Add shift", systemImage: "plus")
                .font(.caption.weight(.bold))
                .foregroundStyle(W.onAccent(snapshot))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(W.accent(snapshot)))
        }
    }
}

private struct VoiceAddButton: View {
    let snapshot: SharedSnapshot

    var body: some View {
        Link(destination: URL(string: "arubaito://voice-add")!) {
            Label("Voice", systemImage: "mic.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(W.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().stroke(Color.black.opacity(0.10)))
        }
    }
}

private struct ShiftSummary: View {
    let view: SnapshotView
    let name: String?
    let start: Date?
    let end: Date?
    let leaveBy: Date?
    var showLeaveBy: Bool = true
    var trainText: String? = nil

    var body: some View {
        if let start, let name {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(W.ink)
                    .lineLimit(1)
                Text(end.map { "\(W.time(start))–\(W.time($0))" } ?? W.time(start))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(W.accentDark(view.s))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showLeaveBy, let leaveBy, leaveBy > view.now {
                    Label(trainText.map { "Leave by \(W.time(leaveBy)) · \($0)" }
                          ?? "Leave by \(W.time(leaveBy)) · \(W.relative(to: leaveBy, from: view.now))",
                          systemImage: "tram.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(W.secondary)
                        .lineLimit(1)
                } else if start > view.now {
                    Text("Starts \(W.relative(to: start, from: view.now))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(W.secondary)
                } else if let end, end > view.now {
                    Text("Working now · ends \(W.time(end))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(W.secondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("No shift")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(W.ink)
                Text("Enjoy your day off")
                    .font(.caption)
                    .foregroundStyle(W.secondary)
            }
        }
    }
}

// MARK: - Today widget

struct TodayShiftWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry
    private var view: SnapshotView { SnapshotView(entry: entry) }

    var body: some View {
        let v = view
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(snapshot: v.s, title: "Today")
            ShiftSummary(view: v, name: v.todayName, start: v.todayStart,
                         end: v.todayEnd, leaveBy: v.todayLeaveBy,
                         trainText: v.s.todayTrainText)
            Spacer(minLength: 0)
            if family == .systemMedium {
                HStack(spacing: 8) {
                    if let pay = v.todayPay, v.todayStart != nil {
                        Text(W.money(pay, v.s))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(W.ink)
                    }
                    Spacer()
                    VoiceAddButton(snapshot: v.s)
                    AddShiftButton(snapshot: v.s)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(W.page(v.s), for: .widget)
        .widgetURL(URL(string: "arubaito://today"))
    }
}

struct TodayShiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoTodayShift", provider: ArubaitoProvider()) { entry in
            TodayShiftWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Shift")
        .description("Today's shift time, workplace and when to leave.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Next shift widget

struct NextShiftWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry
    private var view: SnapshotView { SnapshotView(entry: entry) }

    var body: some View {
        let v = view
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(snapshot: v.s, title: "Next shift", icon: "calendar")
            if let start = v.nextStart, let name = v.nextName {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(W.ink)
                        .lineLimit(1)
                    Text(W.dayTime(start, relativeTo: v.now)
                         + (v.nextEnd.map { "–\(W.time($0))" } ?? ""))
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(W.accentDark(v.s))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let leaveBy = v.nextLeaveBy, family == .systemMedium {
                        Label("Leave by \(W.time(leaveBy))", systemImage: "tram.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(W.secondary)
                    }
                }
            } else {
                Text("Nothing scheduled")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(W.ink)
                Text("Tap + to add a shift")
                    .font(.caption)
                    .foregroundStyle(W.secondary)
            }
            Spacer(minLength: 0)
            if family == .systemMedium {
                HStack { Spacer(); AddShiftButton(snapshot: v.s) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(W.page(v.s), for: .widget)
        .widgetURL(URL(string: "arubaito://today"))
    }
}

struct NextShiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoNextShift", provider: ArubaitoProvider()) { entry in
            NextShiftWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Shift")
        .description("Your next upcoming shift.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Month pay + goal widget (also the legacy ArubaitoWidget kind)

struct MonthPayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry
    private var view: SnapshotView { SnapshotView(entry: entry) }

    var body: some View {
        let v = view
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(snapshot: v.s, title: "This month", icon: "yensign.circle.fill")
            Text(W.money(v.s.monthPay, v.s))
                .font(.system(size: family == .systemSmall ? 24 : 32,
                              weight: .bold, design: .rounded))
                .foregroundStyle(W.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text("\(v.s.monthShiftCount) shifts · \(W.hours(v.s.monthHours))")
                .font(.caption)
                .foregroundStyle(W.secondary)

            if v.goal > 0 {
                ProgressBar(fraction: v.goalFraction, snapshot: v.s)
                Text("\(Int((v.goalFraction * 100).rounded()))% of \(W.money(v.goal, v.s)) goal"
                     + (v.s.monthPay < v.goal
                        ? " · \(W.money(v.goal - v.s.monthPay, v.s)) to go" : " · reached"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(W.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if family == .systemLarge {
                Divider()
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TODAY").font(.caption2.weight(.bold)).foregroundStyle(W.secondary)
                        ShiftSummary(view: v, name: v.todayName, start: v.todayStart,
                                     end: v.todayEnd, leaveBy: v.todayLeaveBy,
                         trainText: v.s.todayTrainText)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("WEEK").font(.caption2.weight(.bold)).foregroundStyle(W.secondary)
                        Text("\(W.hours(v.weekHours)) / \(W.hours(v.weekLimit))")
                            .font(.system(.headline, design: .rounded).weight(.bold))
                            .foregroundStyle(v.weekOver ? W.danger : W.ink)
                        ProgressBar(fraction: v.weekFraction, snapshot: v.s, danger: v.weekOver)
                            .frame(width: 90)
                    }
                }
            }

            Spacer(minLength: 0)
            if family != .systemSmall {
                HStack(spacing: 8) {
                    Spacer()
                    VoiceAddButton(snapshot: v.s)
                    AddShiftButton(snapshot: v.s)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(W.page(v.s), for: .widget)
        .widgetURL(URL(string: "arubaito://salary"))
    }
}

struct MonthPayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoMonthPay", provider: ArubaitoProvider()) { entry in
            MonthPayWidgetView(entry: entry)
        }
        .configurationDisplayName("Month Pay & Goal")
        .description("This month's pay and progress toward your goal.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

/// Original widget kind, kept so already-placed widgets keep working.
struct ArubaitoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoWidget", provider: ArubaitoProvider()) { entry in
            MonthPayWidgetView(entry: entry)
        }
        .configurationDisplayName("Arubaito")
        .description("This month's pay, goal progress and your next shift.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Week hours widget

struct WeekHoursWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry
    private var view: SnapshotView { SnapshotView(entry: entry) }

    var body: some View {
        let v = view
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(snapshot: v.s, title: "This week", icon: "clock.fill")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(W.hours(v.weekHours))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(v.weekOver ? W.danger : W.ink)
                Text("/ \(W.hours(v.weekLimit))")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(W.secondary)
            }
            ProgressBar(fraction: v.weekFraction, snapshot: v.s, danger: v.weekOver)
            Text(v.weekOver
                 ? "\(W.hours(v.weekHours - v.weekLimit)) over the limit"
                 : "\(W.hours(v.weekLimit - v.weekHours)) left this week")
                .font(.caption.weight(.semibold))
                .foregroundStyle(v.weekOver ? W.danger : W.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if family == .systemMedium {
                HStack {
                    if let start = v.todayStart, let name = v.todayName {
                        Text("Today: \(name) \(W.time(start))")
                            .font(.caption)
                            .foregroundStyle(W.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    AddShiftButton(snapshot: v.s, compact: true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(W.page(v.s), for: .widget)
        .widgetURL(URL(string: "arubaito://today"))
    }
}

struct WeekHoursWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoWeekHours", provider: ArubaitoProvider()) { entry in
            WeekHoursWidgetView(entry: entry)
        }
        .configurationDisplayName("Week Hours")
        .description("This week's hours against your limit (28h, or 40h in break mode).")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Lock Screen widgets

struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry
    private var view: SnapshotView { SnapshotView(entry: entry) }

    var body: some View {
        let v = view
        Group {
            switch family {
            case .accessoryCircular:
                Gauge(value: v.weekFraction) {
                    Image(systemName: "briefcase.fill")
                } currentValueLabel: {
                    Text("\(Int(v.weekHours.rounded()))h")
                        .font(.caption.weight(.bold))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryInline:
                if let start = v.todayStart, let name = v.todayName {
                    Label("\(name) \(W.time(start))", systemImage: "briefcase.fill")
                } else if let start = v.nextStart, let name = v.nextName {
                    Label("Next: \(name) \(W.dayTime(start, relativeTo: v.now))",
                          systemImage: "briefcase")
                } else {
                    Label("No shift", systemImage: "briefcase")
                }
            default: // accessoryRectangular
                VStack(alignment: .leading, spacing: 1) {
                    if let start = v.todayStart, let name = v.todayName {
                        Label(name, systemImage: "briefcase.fill")
                            .font(.headline)
                            .lineLimit(1)
                        Text(W.time(start) + (v.todayEnd.map { "–\(W.time($0))" } ?? ""))
                            .font(.subheadline.weight(.semibold))
                        if let leaveBy = v.todayLeaveBy, leaveBy > v.now {
                            Label("Leave by \(W.time(leaveBy))", systemImage: "tram.fill")
                                .font(.caption)
                        } else {
                            Text(W.money(v.s.monthPay, v.s) + " this month")
                                .font(.caption)
                        }
                    } else if let start = v.nextStart, let name = v.nextName {
                        Label("Next: \(name)", systemImage: "briefcase")
                            .font(.headline)
                            .lineLimit(1)
                        Text(W.dayTime(start, relativeTo: v.now))
                            .font(.subheadline.weight(.semibold))
                        Text(W.money(v.s.monthPay, v.s) + " this month")
                            .font(.caption)
                    } else {
                        Label("No shift today", systemImage: "briefcase")
                            .font(.headline)
                        Text(W.money(v.s.monthPay, v.s) + " this month")
                            .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(.clear, for: .widget)
        .widgetURL(URL(string: "arubaito://today"))
    }
}

struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArubaitoLockScreen", provider: ArubaitoProvider()) { entry in
            LockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("Shift (Lock Screen)")
        .description("Today's shift and leave-by time on your Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Control Center / Lock Screen mic control (iOS 18+)

/// Mic button for Control Center (and the Lock Screen controls row):
/// opens the app straight into Bangla voice adding via the deep link.
/// The same control can be placed in both locations.
@available(iOS 18.0, *)
struct VoiceAddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.showrov.arubaito.voice-add-control") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "arubaito://voice-add")!)) {
                Label("Voice Add", systemImage: "mic.fill")
            }
        }
        .displayName("Voice Add Shift")
        .description("Open Arubaito and speak a shift to add it.")
    }
}

// MARK: - Bundle

@main
struct ArubaitoWidgetBundle: WidgetBundle {
    var body: some Widget {
        ArubaitoWidget()
        TodayShiftWidget()
        NextShiftWidget()
        MonthPayWidget()
        WeekHoursWidget()
        LockScreenWidget()
        if #available(iOS 18.0, *) {
            VoiceAddControl()
        }
    }
}
