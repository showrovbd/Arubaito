import Foundation
import SwiftData

@Model
final class Shift {
    @Attribute(.unique) var id: UUID
    /// Start of the shift (includes the calendar day it belongs to).
    var start: Date
    /// End of the shift. May fall on the next calendar day (overnight).
    var end: Date
    var breakMinutes: Int
    var memo: String
    var workplace: Workplace?

    init(start: Date, end: Date, breakMinutes: Int = 0, memo: String = "", workplace: Workplace? = nil) {
        self.id = UUID()
        self.start = start
        self.end = end
        self.breakMinutes = breakMinutes
        self.memo = memo
        self.workplace = workplace
    }

    /// Gross duration in minutes.
    var durationMinutes: Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }

    /// Paid minutes after deducting the break.
    var paidMinutes: Int {
        max(0, durationMinutes - breakMinutes)
    }

    var paidHours: Double { Double(paidMinutes) / 60 }

    var isOvernight: Bool {
        !Calendar.current.isDate(start, inSameDayAs: end)
    }

    /// Pay for this shift using its workplace's wage and night-premium setting.
    var pay: Double {
        guard let workplace else { return 0 }
        return WageCalculator.pay(
            start: start, end: end, breakMinutes: breakMinutes,
            hourlyWage: workplace.hourlyWage,
            nightPremium: workplace.nightPremiumEnabled
        )
    }
}
