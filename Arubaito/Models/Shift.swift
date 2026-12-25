import Foundation
import SwiftData
import SwiftUI

enum ShiftLabel: String, CaseIterable, Identifiable {
    case none, early, mid, late, night, help, training
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return L.t("None", "নেই")
        case .early: return L.t("Early", "সকালের")
        case .mid: return L.t("Mid", "মাঝের")
        case .late: return L.t("Late", "বিকালের")
        case .night: return L.t("Night", "রাতের")
        case .help: return L.t("Help", "হেল্প")
        case .training: return L.t("Training", "ট্রেনিং")
        }
    }
    var color: Color {
        switch self {
        case .none: return .gray
        case .early: return Color(hex: "#C4A484")
        case .mid: return Color(hex: "#8FA6B8")
        case .late: return Color(hex: "#6467A8")
        case .night: return Color(hex: "#5E6B7A")
        case .help: return Color(hex: "#B5838D")
        case .training: return Color(hex: "#A8B5A0")
        }
    }
}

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

    // Additions (defaulted for migration safety)
    var isPaidLeave: Bool = false
    /// Per-shift allowance (+) or deduction (−), in yen.
    var adjustmentAmount: Double = 0
    var manualPayEnabled: Bool = false
    var manualPay: Double = 0
    var labelRaw: String = ShiftLabel.none.rawValue
    /// Spot baito (no workplace): free-text name + flat amount.
    var spotName: String = ""
    var spotAmount: Double = 0

    init(start: Date, end: Date, breakMinutes: Int = 0, memo: String = "", workplace: Workplace? = nil) {
        self.id = UUID()
        self.start = start
        self.end = end
        self.breakMinutes = breakMinutes
        self.memo = memo
        self.workplace = workplace
    }

    var label: ShiftLabel { ShiftLabel(rawValue: labelRaw) ?? .none }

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

    var displayName: String {
        if let workplace { return workplace.name }
        return spotName.isEmpty ? "Spot shift" : spotName
    }

    var displayColor: Color {
        if label != .none { return label.color }
        return workplace?.color ?? .gray
    }

    /// Pay for this shift alone. Monthly-salary workplaces contribute their
    /// salary once per month in `PayEngine` totals, so a single shift is 0
    /// here (plus any per-shift adjustment / transport).
    var pay: Double {
        if manualPayEnabled {
            return manualPay + adjustmentAmount
        }
        guard let workplace else {
            return spotAmount + adjustmentAmount
        }
        return WageCalculator.shiftPay(shift: self, workplace: workplace) + adjustmentAmount
    }
}
