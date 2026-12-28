import Foundation

/// Payslip item extraction + comparison against the app estimate.
/// Pure value logic (no SwiftData models created), so it is safe to
/// run on every render.
enum PayslipAnalyzer {

    struct Items: Codable, Equatable {
        var basic: Double = 0        // 基本給
        var night: Double = 0        // 深夜手当
        var overtime: Double = 0     // 残業手当 / 時間外
        var transport: Double = 0    // 交通費 / 通勤手当
        var gross: Double = 0        // 総支給額
        var tax: Double = 0          // 所得税
        var net: Double = 0          // 差引支給額 / 手取り
        var hours: Double = 0        // 労働時間
        var hourlyWage: Double = 0   // 時給
    }

    struct Row: Codable, Identifiable {
        var id: String { label }
        var label: String
        var slip: Double
        var estimate: Double
        var isHours: Bool = false
        var diff: Double { slip - estimate }
    }

    struct Analysis: Codable {
        var rows: [Row] = []
        var reasons: [String] = []
        var wageFound: Double = 0
        var wageInApp: Double = 0
    }

    // MARK: OCR extraction

    /// Normalizes full-width digits/punctuation OCR often produces.
    static func normalized(_ text: String) -> String {
        var result = ""
        for ch in text {
            if let v = ch.unicodeScalars.first?.value, v >= 0xFF10, v <= 0xFF19 {
                result.append(Character(UnicodeScalar(v - 0xFF10 + 0x30)!))
            } else if ch == "，" || ch == "、" {
                result.append(",")
            } else if ch == "．" {
                result.append(".")
            } else if ch == "￥" || ch == "¥" {
                continue
            } else {
                result.append(ch)
            }
        }
        return result
    }

    /// All numbers (with optional decimal) in a line, commas removed.
    static func numbers(in line: String) -> [Double] {
        let cleaned = line.replacingOccurrences(of: ",", with: "")
        var result: [Double] = []
        var current = ""
        var seenDot = false
        for ch in cleaned {
            if ch.isNumber {
                current.append(ch)
            } else if ch == ".", !current.isEmpty, !seenDot {
                current.append(ch); seenDot = true
            } else {
                if let v = Double(current), v > 0 { result.append(v) }
                current = ""; seenDot = false
            }
        }
        if let v = Double(current), v > 0 { result.append(v) }
        return result
    }

    static func extract(from rawText: String) -> Items {
        let text = normalized(rawText)
        let lines = text.components(separatedBy: "\n")
        var items = Items()

        // Money fields: largest plausible amount on the keyword line
        // or the following line (OCR often splits label and value).
        func money(_ keywords: [String], range: ClosedRange<Double> = 100...2_000_000) -> Double {
            for (i, line) in lines.enumerated() {
                guard keywords.contains(where: { line.contains($0) }) else { continue }
                let nearby = line + " " + (i + 1 < lines.count ? lines[i + 1] : "")
                let candidates = numbers(in: nearby).filter { range.contains($0) }
                if let best = candidates.max() { return best }
            }
            return 0
        }

        items.basic = money(["基本給", "基本賃金"])
        items.night = money(["深夜手当", "深夜割増", "深夜"])
        items.overtime = money(["残業手当", "時間外手当", "時間外", "残業"])
        items.transport = money(["交通費", "通勤手当", "通勤費"])
        items.gross = money(["総支給"])
        items.tax = money(["所得税"])
        items.net = money(["差引支給", "差引", "手取", "振込額", "振込"])
        items.hourlyWage = money(["時給", "時間給", "時間単価"], range: 500...5_000)

        // Hours: 労働時間 123.5 / 123時間30分
        for (i, line) in lines.enumerated() {
            guard line.contains("労働時間") || line.contains("勤務時間")
                    || line.contains("実働") || line.contains("総労働") else { continue }
            let nearby = line + " " + (i + 1 < lines.count ? lines[i + 1] : "")
            let nums = numbers(in: nearby).filter { $0 > 0 && $0 <= 400 }
            if nearby.contains("時間"), nums.count >= 2,
               let h = nums.first, h == h.rounded(), nums[1] < 60 {
                items.hours = h + nums[1] / 60
            } else if let best = nums.max() {
                items.hours = best
            }
            if items.hours > 0 { break }
        }

        // Fallbacks matching the old checker behaviour.
        if items.net == 0 {
            items.net = lines.flatMap { numbers(in: $0) }
                .filter { $0 >= 1_000 && $0 <= 2_000_000 }.max() ?? 0
        }
        // Basic often equals hours x wage when not printed separately.
        if items.basic == 0, items.hours > 0, items.hourlyWage > 0 {
            items.basic = (items.hours * items.hourlyWage).rounded()
        }
        return items
    }

    // MARK: Estimate breakdown

    /// App-side estimate split into the same items, for one workplace
    /// closing period (periodStart...periodEnd inclusive by day).
    static func estimate(place: Workplace, shifts: [Shift],
                         periodStart: Date, periodEnd: Date) -> Items {
        let cal = Calendar.current
        var est = Items()
        est.hourlyWage = place.hourlyRate(on: periodEnd)
        var shiftPayTotal = 0.0
        var active = false
        for shift in shifts where shift.workplace?.id == place.id {
            let day = cal.startOfDay(for: shift.start)
            guard day >= cal.startOfDay(for: periodStart),
                  day <= cal.startOfDay(for: periodEnd) else { continue }
            active = true
            shiftPayTotal += shift.pay
            let paid = WageCalculator.roundedMinutes(
                shift.paidMinutes, unit: place.calcUnitMinutes)
            est.hours += Double(paid) / 60
            if place.payType == .hourly {
                let rate = place.hourlyRate(on: shift.start)
                est.basic += Double(paid) / 60 * rate
                if place.nightPremiumEnabled, !shift.isPaidLeave {
                    let total = max(shift.durationMinutes, 1)
                    let ratio = Double(shift.paidMinutes) / Double(total)
                    let night = Double(WageCalculator.nightMinutes(
                        start: shift.start, end: shift.end)) * ratio
                    est.night += night / 60 * rate * place.nightPremiumRate
                }
                if place.overtimeEnabled, paid > 480, !shift.isPaidLeave {
                    est.overtime += Double(paid - 480) / 60 * rate * place.overtimeRate
                }
            }
            est.transport += place.transportPerShift
        }
        if active || place.payType == .monthly {
            if place.payType == .monthly { est.basic += place.monthlyWage }
            est.transport += place.transportPerMonth
            est.gross = shiftPayTotal
                + (place.payType == .monthly ? place.monthlyWage : 0)
                + place.transportPerMonth
            est.net = est.gross - place.monthlyDeductionsTotal
        }
        return est
    }

    // MARK: Comparison

    static func analyze(slip: Items, estimate: Items) -> Analysis {
        var analysis = Analysis()
        analysis.wageFound = slip.hourlyWage
        analysis.wageInApp = estimate.hourlyWage
        func row(_ label: String, _ s: Double, _ e: Double, hours: Bool = false) {
            if s > 0 || e > 0 {
                analysis.rows.append(Row(label: label, slip: s, estimate: e, isHours: hours))
            }
        }
        row("Basic 基本給", slip.basic, estimate.basic)
        row("Night 深夜", slip.night, estimate.night)
        row("Overtime 残業", slip.overtime, estimate.overtime)
        row("Transport 交通費", slip.transport, estimate.transport)
        row("Gross 総支給", slip.gross, estimate.gross)
        row("Tax 所得税", slip.tax, estimate.tax)
        row("Net 差引", slip.net, estimate.net)
        row("Hours 労働時間", slip.hours, estimate.hours, hours: true)

        var reasons: [String] = []
        if slip.hourlyWage > 0, estimate.hourlyWage > 0,
           abs(slip.hourlyWage - estimate.hourlyWage) >= 1 {
            reasons.append("Hourly wage differs: slip ¥\(Int(slip.hourlyWage))/h vs app ¥\(Int(estimate.hourlyWage))/h — this explains most of the basic-pay gap.")
        }
        if slip.hours > 0, estimate.hours > 0,
           abs(slip.hours - estimate.hours) >= 0.5 {
            reasons.append("Hours differ by \(String(format: "%.1f", slip.hours - estimate.hours))h — check break minutes or a missing/extra shift in this closing period.")
        }
        if slip.tax > 0 {
            reasons.append("Income tax ¥\(Int(slip.tax)) is deducted on the slip; the app estimate does not include tax, so net will be lower.")
        }
        if slip.night > 0, estimate.night == 0 {
            reasons.append("Slip has night premium but the app counted none — check night premium is on for this workplace.")
        } else if slip.night > 0, estimate.night > 0,
                  abs(slip.night - estimate.night) > max(500, estimate.night * 0.2) {
            reasons.append("Night premium differs — the company may count night hours or the rate differently (22:00–05:00, +25%).")
        }
        if slip.transport > 0, estimate.transport == 0 {
            reasons.append("Slip pays transport but the app has none set — add transport per shift/month in the workplace.")
        } else if slip.transport == 0, estimate.transport > 0 {
            reasons.append("App expects transport but the slip shows none — it may be paid separately or capped.")
        }
        if slip.overtime > 0, estimate.overtime == 0 {
            reasons.append("Slip has overtime but the app counted none — overtime may start earlier than 8h/day at this company.")
        }
        let netDiff = slip.net - estimate.net
        if estimate.net > 0, abs(netDiff) <= max(100, estimate.net * 0.005) {
            reasons.append("Net matches the estimate (rounding only).")
        } else if reasons.isEmpty, estimate.net > 0 {
            reasons.append("Net differs by ¥\(Int(netDiff)) with no single item explaining it — likely rounding units (1/5/10/15 min) or a deduction not in the app.")
        }
        analysis.reasons = reasons
        return analysis
    }

    // MARK: Learning

    /// Blended correction factor from a saved payslip. Clamped so one
    /// odd month cannot distort future estimates.
    static func learnedFactor(current: Double, samples: Int,
                              net: Double, expected: Double) -> (factor: Double, samples: Int) {
        guard expected > 0, net > 0 else { return (current, samples) }
        let observed = min(max(net / expected, 0.8), 1.2)
        let weight = min(samples, 5)
        let blended = (current * Double(weight) + observed) / Double(weight + 1)
        return (blended, samples + 1)
    }
}
