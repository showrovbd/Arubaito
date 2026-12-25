import Foundation
import SwiftData
import SwiftUI

/// A one-off bonus / allowance payment (賞与・手当).
@Model
final class BonusEntry {
    @Attribute(.unique) var id: UUID
    var date: Date
    var amount: Double
    var title: String
    var workplace: Workplace?

    init(date: Date, amount: Double, title: String = "Bonus", workplace: Workplace? = nil) {
        self.id = UUID()
        self.date = date
        self.amount = amount
        self.title = title
        self.workplace = workplace
    }
}

enum DayEntryKind: String, CaseIterable, Identifiable {
    case plan, memo
    var id: String { rawValue }
    var title: String { self == .plan ? L.t("Plan", "প্ল্যান") : L.t("Memo", "মেমো") }
    var icon: String { self == .plan ? "calendar.badge.plus" : "note.text" }
}

/// A non-work calendar entry: a plan (schedule) or a day memo.
@Model
final class DayEntry {
    @Attribute(.unique) var id: UUID
    var date: Date
    var title: String
    var kindRaw: String = DayEntryKind.plan.rawValue
    var start: Date?
    var end: Date?
    var colorHex: String = "#48DBFB"

    init(date: Date, title: String, kind: DayEntryKind = .plan,
         start: Date? = nil, end: Date? = nil, colorHex: String = "#48DBFB") {
        self.id = UUID()
        self.date = date
        self.title = title
        self.kindRaw = kind.rawValue
        self.start = start
        self.end = end
        self.colorHex = colorHex
    }

    var kind: DayEntryKind { DayEntryKind(rawValue: kindRaw) ?? .plan }
    var color: Color { Color(hex: colorHex) }
}

/// A saved shift pattern for one-tap quick add (お気に入りシフト).
@Model
final class FavoriteShift {
    @Attribute(.unique) var id: UUID
    var name: String
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int
    var breakMinutes: Int = 0
    var labelRaw: String = ShiftLabel.none.rawValue
    var workplace: Workplace?
    var createdAt: Date = Date()

    init(name: String, startHour: Int, startMinute: Int,
         endHour: Int, endMinute: Int, breakMinutes: Int = 0,
         label: ShiftLabel = .none, workplace: Workplace? = nil) {
        self.id = UUID()
        self.name = name
        self.startHour = startHour
        self.startMinute = startMinute
        self.endHour = endHour
        self.endMinute = endMinute
        self.breakMinutes = breakMinutes
        self.labelRaw = label.rawValue
        self.workplace = workplace
        self.createdAt = Date()
    }

    var label: ShiftLabel { ShiftLabel(rawValue: labelRaw) ?? .none }

    var timeText: String {
        String(format: "%02d:%02d – %02d:%02d", startHour, startMinute, endHour, endMinute)
    }

    /// Build a concrete shift on a given day (overnight-aware).
    func makeShift(on day: Date) -> Shift {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: startHour, minute: startMinute, second: 0, of: day) ?? day
        var end = cal.date(bySettingHour: endHour, minute: endMinute, second: 0, of: day) ?? day
        if end <= start {
            end = cal.date(byAdding: .day, value: 1, to: end) ?? end
        }
        let shift = Shift(start: start, end: end, breakMinutes: breakMinutes, workplace: workplace)
        shift.labelRaw = labelRaw
        return shift
    }
}
