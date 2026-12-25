import Foundation

/// Wage maths, including Japan's statutory late-night premium:
/// work between 22:00 and 05:00 is paid at +25% when enabled.
///
/// The break is deducted proportionally across day/night minutes, which
/// matches how most shift apps (and payroll offices) treat an unpaid break
/// whose exact timing is not recorded.
enum WageCalculator {

    static let nightPremiumRate = 0.25

    static func pay(start: Date, end: Date, breakMinutes: Int,
                    hourlyWage: Double, nightPremium: Bool) -> Double {
        let total = max(0, Int(end.timeIntervalSince(start) / 60))
        guard total > 0, hourlyWage > 0 else { return 0 }
        let paid = max(0, total - breakMinutes)
        guard paid > 0 else { return 0 }

        if !nightPremium {
            return Double(paid) / 60 * hourlyWage
        }

        let night = nightMinutes(start: start, end: end)
        let ratio = Double(paid) / Double(total)
        let paidNight = Double(night) * ratio
        let paidDay = Double(paid) - paidNight
        let base = Double(paid) / 60 * hourlyWage
        let premium = paidNight / 60 * hourlyWage * nightPremiumRate
        _ = paidDay // day minutes are already covered by `base`
        return base + premium
    }

    /// Minutes of [start, end) that fall inside 22:00–05:00.
    static func nightMinutes(start: Date, end: Date) -> Int {
        guard end > start else { return 0 }
        let calendar = Calendar.current
        var count = 0
        var cursor = start
        // Minute-stepping is at most ~1,440 iterations for a 24h shift and
        // keeps the boundary logic obviously correct.
        while cursor < end {
            let hour = calendar.component(.hour, from: cursor)
            if hour >= 22 || hour < 5 { count += 1 }
            cursor = cursor.addingTimeInterval(60)
        }
        return count
    }
}

enum MoneyFormatter {
    static func string(_ amount: Double, symbol: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let number = formatter.string(from: NSNumber(value: amount.rounded())) ?? "\(Int(amount.rounded()))"
        return "\(symbol)\(number)"
    }

    static func hours(_ hours: Double) -> String {
        if hours == hours.rounded() { return "\(Int(hours))h" }
        return String(format: "%.1fh", hours)
    }
}
