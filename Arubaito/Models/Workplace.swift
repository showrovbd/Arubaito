import Foundation
import SwiftData
import SwiftUI

enum PayType: String, CaseIterable, Identifiable {
    case hourly, daily, monthly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hourly: return L.t("Hourly", "ঘণ্টা হিসেবে")
        case .daily: return L.t("Daily", "দিন হিসেবে")
        case .monthly: return L.t("Monthly salary", "মাসের বেতন")
        }
    }
    var suffix: String {
        switch self {
        case .hourly: return "/h"
        case .daily: return "/day"
        case .monthly: return "/month"
        }
    }
}

enum HolidayAdjustment: String, CaseIterable, Identifiable {
    case previous, next, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .previous: return L.t("Previous business day", "আগের কাজের দিন")
        case .next: return L.t("Next business day", "পরের কাজের দিন")
        case .none: return L.t("No adjustment", "বদলাবে না")
        }
    }
}

enum SubYenRounding: String, CaseIterable, Identifiable {
    case floor, round, ceil
    var id: String { rawValue }
    var title: String {
        switch self {
        case .floor: return L.t("Round down", "কমিয়ে ধরো")
        case .round: return L.t("Round to nearest", "কাছের সংখ্যা")
        case .ceil: return L.t("Round up", "বাড়িয়ে ধরো")
        }
    }
    func apply(_ value: Double) -> Double {
        switch self {
        case .floor: return value.rounded(.down)
        case .round: return value.rounded()
        case .ceil: return value.rounded(.up)
        }
    }
}

@Model
final class Workplace {
    @Attribute(.unique) var id: UUID
    var name: String
    var hourlyWage: Double
    var colorHex: String
    var nightPremiumEnabled: Bool
    var createdAt: Date

    // Pay type & amounts (additive, defaulted for migration safety)
    var payTypeRaw: String = PayType.hourly.rawValue
    var dailyWage: Double = 0
    var monthlyWage: Double = 0

    // Pay schedule: closing day 0 = month-end, else 1...28.
    var closingDay: Int = 0
    /// 0 = same month, 1 = next month, 2 = month after next.
    var payMonthOffset: Int = 1
    /// Payday 0 = month-end, else 1...28.
    var payday: Int = 0
    var holidayAdjustmentRaw: String = HolidayAdjustment.previous.rawValue

    // Allowances
    var transportPerShift: Double = 0
    var transportPerMonth: Double = 0

    // Premiums
    var nightPremiumRate: Double = 0.25
    var overtimeEnabled: Bool = true
    var overtimeRate: Double = 0.25
    var holidayPremiumEnabled: Bool = true
    var holidayPremiumRate: Double = 0.35

    // Calculation
    var calcUnitMinutes: Int = 1
    var roundingRaw: String = SubYenRounding.round.rawValue

    // Commute (additive, defaulted for migration safety). Leave-by =
    // shift start - travelMinutes - bufferMinutes; the leave-home
    // alert also needs workStation plus the home station in Settings.
    var workStation: String = ""
    var travelMinutes: Int = 0
    var bufferMinutes: Int = 10

    // Payslip-learned correction: net/expected factor blended over
    // saved payslips (1 = no correction yet).
    var payslipAdjustmentFactor: Double = 1
    var payslipAdjustmentSamples: Int = 0

    @Relationship(deleteRule: .nullify, inverse: \Shift.workplace)
    var shifts: [Shift] = []

    @Relationship(deleteRule: .cascade, inverse: \WageRate.workplace)
    var wageRates: [WageRate] = []

    @Relationship(deleteRule: .cascade, inverse: \Deduction.workplace)
    var deductions: [Deduction] = []

    @Relationship(deleteRule: .nullify, inverse: \BonusEntry.workplace)
    var bonuses: [BonusEntry] = []

    init(name: String, hourlyWage: Double, colorHex: String, nightPremiumEnabled: Bool = true) {
        self.id = UUID()
        self.name = name
        self.hourlyWage = hourlyWage
        self.colorHex = colorHex
        self.nightPremiumEnabled = nightPremiumEnabled
        self.createdAt = Date()
    }

    var color: Color { Color(hex: colorHex) }
    var payType: PayType { PayType(rawValue: payTypeRaw) ?? .hourly }
    var holidayAdjustment: HolidayAdjustment { HolidayAdjustment(rawValue: holidayAdjustmentRaw) ?? .previous }
    var rounding: SubYenRounding { SubYenRounding(rawValue: roundingRaw) ?? .round }

    /// Base amount for the selected pay type.
    var baseAmount: Double {
        switch payType {
        case .hourly: return hourlyWage
        case .daily: return dailyWage
        case .monthly: return monthlyWage
        }
    }

    /// Hourly rate in effect on a date, honouring raise history.
    func hourlyRate(on date: Date) -> Double {
        let applicable = wageRates
            .filter { $0.effectiveFrom <= date }
            .sorted { $0.effectiveFrom > $1.effectiveFrom }
        return applicable.first?.amount ?? hourlyWage
    }

    var monthlyDeductionsTotal: Double {
        deductions.reduce(0) { $0 + $1.amount }
    }

    /// Palette offered in the workplace editor.
    /// Muted, desaturated tones that sit quietly on light glass.
    static let palette: [String] = [
        "#B5838D", "#C4A484", "#A8B5A0", "#8FA6B8", "#7D8597",
        "#9B8EA6", "#B7B7A4", "#6B705C", "#A26769", "#5E6B7A",
        "#8A817C", "#3E3E3E"
    ]
}

/// A wage amount effective from a date (raise history).
@Model
final class WageRate {
    @Attribute(.unique) var id: UUID
    var amount: Double
    var effectiveFrom: Date
    var workplace: Workplace?

    init(amount: Double, effectiveFrom: Date, workplace: Workplace? = nil) {
        self.id = UUID()
        self.amount = amount
        self.effectiveFrom = effectiveFrom
        self.workplace = workplace
    }
}

/// A recurring monthly deduction (天引き), e.g. uniform, meals, insurance.
@Model
final class Deduction {
    @Attribute(.unique) var id: UUID
    var name: String
    var amount: Double
    var workplace: Workplace?

    init(name: String, amount: Double, workplace: Workplace? = nil) {
        self.id = UUID()
        self.name = name
        self.amount = amount
        self.workplace = workplace
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X",
                      Int((r * 255).rounded()),
                      Int((g * 255).rounded()),
                      Int((b * 255).rounded()))
    }
}
