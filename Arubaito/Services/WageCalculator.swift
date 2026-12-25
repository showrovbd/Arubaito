import Foundation
import UserNotifications

/// Wage maths. Japan premiums (all configurable per workplace):
/// late-night 22:00–05:00 +25%, overtime beyond 8h/day +25%,
/// national-holiday work +35%. Premiums stack additively on the base rate.
/// The break is deducted proportionally across minute categories, matching
/// how payroll treats an unpaid break whose timing is not recorded.
enum WageCalculator {

    static let nightPremiumRate = 0.25

    /// Legacy simple calculation (kept for previews).
    static func pay(start: Date, end: Date, breakMinutes: Int,
                    hourlyWage: Double, nightPremium: Bool) -> Double {
        let total = max(0, Int(end.timeIntervalSince(start) / 60))
        guard total > 0, hourlyWage > 0 else { return 0 }
        let paid = max(0, total - breakMinutes)
        guard paid > 0 else { return 0 }
        var result = Double(paid) / 60 * hourlyWage
        if nightPremium {
            let ratio = Double(paid) / Double(total)
            result += Double(nightMinutes(start: start, end: end)) * ratio / 60 * hourlyWage * nightPremiumRate
        }
        return result
    }

    /// Full per-shift pay for a workplace (hourly / daily; monthly salary is
    /// added once per month by PayEngine). Includes per-shift transport.
    static func shiftPay(shift: Shift, workplace: Workplace) -> Double {
        shiftPay(start: shift.start, end: shift.end,
                 breakMinutes: shift.breakMinutes,
                 isPaidLeave: shift.isPaidLeave, workplace: workplace)
    }

    /// Pure pay calculation from plain values — creates NO SwiftData
    /// model. Use this for previews/drafts: constructing a `Shift` and
    /// linking it to a managed `Workplace` auto-inserts it into the
    /// context, which persisted a duplicate shift on every render.
    static func shiftPay(start: Date, end: Date, breakMinutes: Int,
                         isPaidLeave: Bool, workplace: Workplace) -> Double {
        switch workplace.payType {
        case .daily:
            return workplace.rounding.apply(workplace.dailyWage + workplace.transportPerShift)
        case .monthly:
            return workplace.transportPerShift
        case .hourly:
            let rate = workplace.hourlyRate(on: start)
            guard rate > 0 else { return workplace.transportPerShift }
            let total = max(0, Int(end.timeIntervalSince(start) / 60))
            let paidRaw = max(0, total - breakMinutes)
            if isPaidLeave {
                // Paid leave: scheduled paid hours at base rate, no premiums.
                let minutes = roundedMinutes(paidRaw, unit: workplace.calcUnitMinutes)
                return workplace.rounding.apply(Double(minutes) / 60 * rate + workplace.transportPerShift)
            }
            guard total > 0 else { return workplace.transportPerShift }
            guard paidRaw > 0 else { return workplace.transportPerShift }
            let paid = roundedMinutes(paidRaw, unit: workplace.calcUnitMinutes)
            let ratio = Double(paidRaw) / Double(total)

            var amount = Double(paid) / 60 * rate
            if workplace.nightPremiumEnabled {
                let night = Double(nightMinutes(start: start, end: end)) * ratio
                amount += night / 60 * rate * workplace.nightPremiumRate
            }
            if workplace.overtimeEnabled, paid > 480 {
                amount += Double(paid - 480) / 60 * rate * workplace.overtimeRate
            }
            if workplace.holidayPremiumEnabled, JapaneseHolidays.isHoliday(start) {
                amount += Double(paid) / 60 * rate * workplace.holidayPremiumRate
            }
            amount += workplace.transportPerShift
            return workplace.rounding.apply(amount)
        }
    }

    /// Floor worked minutes to the calculation unit (1/5/10/15 min).
    static func roundedMinutes(_ minutes: Int, unit: Int) -> Int {
        guard unit > 1 else { return minutes }
        return (minutes / unit) * unit
    }

    /// Minutes of [start, end) that fall inside 22:00–05:00.
    /// Analytic interval intersection: one [22:00, next-day 05:00) window
    /// per calendar day overlapped, instead of stepping minute by minute.
    /// Matches the old loop exactly for minute-aligned times (all shifts),
    /// including overnight and multi-day spans.
    static func nightMinutes(start: Date, end: Date) -> Int {
        guard end > start else { return 0 }
        let cal = Calendar.current
        var seconds = 0.0
        // Start a day early: last night's window runs until 05:00 today.
        var day = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: start)) ?? start
        while day < end {
            if let windowStart = cal.date(bySettingHour: 22, minute: 0, second: 0, of: day),
               let nextDay = cal.date(byAdding: .day, value: 1, to: day),
               let windowEnd = cal.date(bySettingHour: 5, minute: 0, second: 0, of: nextDay) {
                let lo = max(start, windowStart)
                let hi = min(end, windowEnd)
                if hi > lo { seconds += hi.timeIntervalSince(lo) }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return Int(seconds / 60)
    }
}

/// Monthly / yearly totals across workplaces, bonuses and deductions.
enum PayEngine {

    /// Total pay for a calendar month: hourly+daily shift pay, monthly
    /// salaries (once, if the workplace has any shift that month or is
    /// monthly-paid), per-month transport, bonuses, minus deductions.
    /// Deductions/transport-month apply when the workplace has shifts or a
    /// monthly salary that month.
    /// (year, month) as plain ints — far cheaper than
    /// `Calendar.isDate(_:equalTo:toGranularity:)` inside loops.
    private static func yearMonth(of date: Date, cal: Calendar) -> (Int, Int) {
        let c = cal.dateComponents([.year, .month], from: date)
        return (c.year ?? 0, c.month ?? 0)
    }

    /// Workplace fixed amounts for one month. A workplace is active when it
    /// has shifts that month or is monthly-paid; monthly salary, per-month
    /// transport and deductions apply only then.
    private static func fixedTotal(workplaces: [Workplace],
                                   activeIDs: Set<UUID>) -> Double {
        var total = 0.0
        for place in workplaces where activeIDs.contains(place.id) || place.payType == .monthly {
            if place.payType == .monthly { total += place.monthlyWage }
            total += place.transportPerMonth
            total -= place.monthlyDeductionsTotal
        }
        return total
    }

    static func monthTotal(month: Date, shifts: [Shift], workplaces: [Workplace],
                           bonuses: [BonusEntry]) -> Double {
        let cal = Calendar.current
        let (year, mon) = yearMonth(of: month, cal: cal)
        var total = 0.0
        var activeIDs = Set<UUID>()
        for shift in shifts {
            let (y, m) = yearMonth(of: shift.start, cal: cal)
            guard y == year, m == mon else { continue }
            total += shift.pay
            if let id = shift.workplace?.id { activeIDs.insert(id) }
        }
        for bonus in bonuses {
            let (y, m) = yearMonth(of: bonus.date, cal: cal)
            if y == year, m == mon { total += bonus.amount }
        }
        return total + fixedTotal(workplaces: workplaces, activeIDs: activeIDs)
    }

    static func yearTotal(year: Int, shifts: [Shift], workplaces: [Workplace],
                          bonuses: [BonusEntry]) -> Double {
        let cal = Calendar.current
        let (currentYear, currentMonth) = yearMonth(of: Date(), cal: cal)
        // Only count months that have started, to avoid projecting monthly
        // salaries/deductions for the whole future year.
        let lastMonth = year < currentYear ? 12 : (year == currentYear ? currentMonth : 0)
        guard lastMonth > 0 else { return 0 }

        // Single pass: group shift pay, active workplaces and bonuses by
        // month (1...12), instead of re-filtering everything 12 times.
        var shiftPay = [Double](repeating: 0, count: 13)
        var bonusPay = [Double](repeating: 0, count: 13)
        var activeIDs = [Set<UUID>](repeating: [], count: 13)
        for shift in shifts {
            let (y, m) = yearMonth(of: shift.start, cal: cal)
            guard y == year, m >= 1, m <= lastMonth else { continue }
            shiftPay[m] += shift.pay
            if let id = shift.workplace?.id { activeIDs[m].insert(id) }
        }
        for bonus in bonuses {
            let (y, m) = yearMonth(of: bonus.date, cal: cal)
            guard y == year, m >= 1, m <= lastMonth else { continue }
            bonusPay[m] += bonus.amount
        }
        var total = 0.0
        for month in 1...lastMonth {
            total += shiftPay[month] + bonusPay[month]
                + fixedTotal(workplaces: workplaces, activeIDs: activeIDs[month])
        }
        return total
    }

    /// Pay split into already-worked vs scheduled (future) for a month.
    static func workedVsScheduled(month: Date, shifts: [Shift]) -> (worked: Double, scheduled: Double) {
        let cal = Calendar.current
        let (year, mon) = yearMonth(of: month, cal: cal)
        let now = Date()
        var worked = 0.0, scheduled = 0.0
        for shift in shifts {
            let (y, m) = yearMonth(of: shift.start, cal: cal)
            guard y == year, m == mon else { continue }
            if shift.end <= now { worked += shift.pay } else { scheduled += shift.pay }
        }
        return (worked, scheduled)
    }
}

/// Closing-day / payday computation (締め日・給料日).
enum PaydayCalculator {

    struct PaydayInfo {
        let periodStart: Date
        let periodEnd: Date
        let payday: Date
    }

    /// The next payday on/after `reference`, with the work period it covers.
    static func nextPayday(for workplace: Workplace, from reference: Date = Date()) -> PaydayInfo {
        let cal = Calendar.current
        let refDay = cal.startOfDay(for: reference)
        // Scan closing months around the reference date.
        for offset in -3...4 {
            guard let anchor = cal.date(byAdding: .month, value: offset, to: refDay) else { continue }
            let periodEnd = closingDate(inMonthOf: anchor, closingDay: workplace.closingDay)
            guard let prevAnchor = cal.date(byAdding: .month, value: -1, to: periodEnd) else { continue }
            let prevClosing = closingDate(inMonthOf: prevAnchor, closingDay: workplace.closingDay)
            let periodStart = cal.date(byAdding: .day, value: 1, to: prevClosing) ?? prevClosing
            guard let payAnchor = cal.date(byAdding: .month, value: workplace.payMonthOffset, to: periodEnd) else { continue }
            var payday = dayInMonth(of: payAnchor, day: workplace.payday)
            payday = adjust(payday, mode: workplace.holidayAdjustment)
            if payday >= refDay {
                return PaydayInfo(periodStart: periodStart, periodEnd: periodEnd, payday: payday)
            }
        }
        return PaydayInfo(periodStart: refDay, periodEnd: refDay, payday: refDay)
    }

    /// Closing date inside the month containing `date` (0 = month-end).
    static func closingDate(inMonthOf date: Date, closingDay: Int) -> Date {
        dayInMonth(of: date, day: closingDay)
    }

    /// A specific day in a month; 0 (or overflow) means month-end.
    static func dayInMonth(of date: Date, day: Int) -> Date {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: date)?.start ?? cal.startOfDay(for: date)
        let days = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        let target = (day <= 0 || day > days) ? days : day
        return cal.date(byAdding: .day, value: target - 1, to: start) ?? start
    }

    static func isBusinessDay(_ date: Date) -> Bool {
        let weekday = Calendar.current.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 { return false }
        return !JapaneseHolidays.isHoliday(date)
    }

    static func adjust(_ date: Date, mode: HolidayAdjustment) -> Date {
        guard mode != .none else { return date }
        let cal = Calendar.current
        var result = date
        let step = mode == .previous ? -1 : 1
        var guardCount = 0
        while !isBusinessDay(result), guardCount < 10 {
            result = cal.date(byAdding: .day, value: step, to: result) ?? result
            guardCount += 1
        }
        return result
    }

    static func describe(_ info: PaydayInfo, symbol: String) -> String {
        let fmt = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(info.periodStart.formatted(fmt))–\(info.periodEnd.formatted(fmt)) work → paid \(info.payday.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated)))"
    }
}

/// Japanese national holidays, computed algorithmically (fixed dates,
/// Happy-Monday rules, equinox approximation, substitute & citizen's days).
enum JapaneseHolidays {

    static func name(for date: Date) -> String? {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        let year = cal.component(.year, from: day)
        return holidays(year: year)[day]
    }

    static func isHoliday(_ date: Date) -> Bool { name(for: date) != nil }

    private static var cache: [Int: [Date: String]] = [:]
    private static let cacheLock = NSLock()

    static func holidays(year: Int) -> [Date: String] {
        // Computed at most once per year; the lock keeps concurrent
        // callers (views + notifications) from racing the cache.
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cache[year] { return cached }
        let cal = Calendar.current
        var result: [Date: String] = [:]
        func add(_ month: Int, _ day: Int, _ name: String) {
            if let date = cal.date(from: DateComponents(year: year, month: month, day: day)) {
                result[cal.startOfDay(for: date)] = name
            }
        }
        func nthMonday(_ month: Int, _ n: Int, _ name: String) {
            guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)) else { return }
            let weekday = cal.component(.weekday, from: first) // 1 Sun ... 7 Sat
            let offsetToMonday = (9 - weekday) % 7
            if let date = cal.date(byAdding: .day, value: offsetToMonday + (n - 1) * 7, to: first) {
                result[cal.startOfDay(for: date)] = name
            }
        }
        add(1, 1, "New Year's Day")
        nthMonday(1, 2, "Coming of Age Day")
        add(2, 11, "Foundation Day")
        add(2, 23, "Emperor's Birthday")
        // Vernal equinox (approximation valid 1980–2099)
        let spring = Int(20.8431 + 0.242194 * Double(year - 1980)) - (year - 1980) / 4
        add(3, spring, "Vernal Equinox")
        add(4, 29, "Shōwa Day")
        add(5, 3, "Constitution Day")
        add(5, 4, "Greenery Day")
        add(5, 5, "Children's Day")
        nthMonday(7, 3, "Marine Day")
        add(8, 11, "Mountain Day")
        nthMonday(9, 3, "Respect for the Aged Day")
        let autumn = Int(23.2488 + 0.242194 * Double(year - 1980)) - (year - 1980) / 4
        add(9, autumn, "Autumnal Equinox")
        nthMonday(10, 2, "Sports Day")
        add(11, 3, "Culture Day")
        add(11, 23, "Labour Thanksgiving")

        // Citizen's holiday: a weekday sandwiched between two holidays.
        let sorted = result.keys.sorted()
        for date in sorted {
            if let plus2 = cal.date(byAdding: .day, value: 2, to: date),
               let middle = cal.date(byAdding: .day, value: 1, to: date),
               result[plus2] != nil, result[middle] == nil {
                let weekday = cal.component(.weekday, from: middle)
                if weekday != 1 && weekday != 7 {
                    result[middle] = "Citizen's Holiday"
                }
            }
        }
        // Substitute holiday: holiday on Sunday → next non-holiday weekday.
        for date in sorted where cal.component(.weekday, from: date) == 1 {
            var candidate = cal.date(byAdding: .day, value: 1, to: date)
            var guardCount = 0
            while let c = candidate, result[c] != nil, guardCount < 7 {
                candidate = cal.date(byAdding: .day, value: 1, to: c)
                guardCount += 1
            }
            if let c = candidate, result[c] == nil {
                result[c] = "Substitute Holiday"
            }
        }
        cache[year] = result
        return result
    }
}

/// Local notifications: shift reminders and payday notices.
enum NotificationManager {

    static func requestAuthorization() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Reschedule reminders for upcoming shifts (1 hour before) and the
    /// next payday per workplace (09:00 on the day). Clears our old ones.
    static func reschedule(shifts: [Shift], workplaces: [Workplace],
                           shiftReminders: Bool, paydayNotices: Bool,
                           currencySymbol: String) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let ours = pending.map(\.identifier).filter {
                $0.hasPrefix("shift-") || $0.hasPrefix("payday-")
            }
            center.removePendingNotificationRequests(withIdentifiers: ours)

            let now = Date()
            if shiftReminders {
                // Nearest 30 upcoming shifts only (iOS caps pending
                // notifications at 64 anyway); sort once, format in-loop
                // only for those actually scheduled.
                let upcoming = shifts
                    .filter { $0.start > now }
                    .sorted { $0.start < $1.start }
                    .prefix(30)
                let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
                for shift in upcoming {
                    let fire = shift.start.addingTimeInterval(-3600)
                    guard fire > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "Shift in 1 hour"
                    content.body = "\(shift.displayName) · \(shift.start.formatted(timeFormat))–\(shift.end.formatted(timeFormat))"
                    content.sound = .default
                    let comps = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute], from: fire)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    center.add(UNNotificationRequest(
                        identifier: "shift-\(shift.id.uuidString)",
                        content: content, trigger: trigger))
                }
            }
            if paydayNotices {
                for place in workplaces {
                    let info = PaydayCalculator.nextPayday(for: place)
                    guard let fire = Calendar.current.date(
                        bySettingHour: 9, minute: 0, second: 0, of: info.payday),
                        fire > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "Payday — \(place.name)"
                    content.body = PaydayCalculator.describe(info, symbol: currencySymbol)
                    content.sound = .default
                    let comps = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute], from: fire)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    center.add(UNNotificationRequest(
                        identifier: "payday-\(place.id.uuidString)",
                        content: content, trigger: trigger))
                }
            }
        }
    }
}

/// CSV export of shifts and pay.
enum CSVExporter {
    static func makeCSV(shifts: [Shift], bonuses: [BonusEntry]) -> String {
        var lines = ["Date,Workplace,Label,Start,End,Break(min),Paid hours,Pay,Paid leave,Memo"]
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm"
        for shift in shifts.sorted(by: { $0.start < $1.start }) {
            let memo = shift.memo.replacingOccurrences(of: ",", with: " ")
            let name = shift.displayName.replacingOccurrences(of: ",", with: " ")
            lines.append([
                dateFmt.string(from: shift.start), name, shift.label.title,
                timeFmt.string(from: shift.start), timeFmt.string(from: shift.end),
                "\(shift.breakMinutes)", String(format: "%.2f", shift.paidHours),
                "\(Int(shift.pay.rounded()))", shift.isPaidLeave ? "yes" : "no", memo
            ].joined(separator: ","))
        }
        for bonus in bonuses.sorted(by: { $0.date < $1.date }) {
            let title = bonus.title.replacingOccurrences(of: ",", with: " ")
            lines.append([
                dateFmt.string(from: bonus.date),
                (bonus.workplace?.name ?? "").replacingOccurrences(of: ",", with: " "),
                "Bonus", "", "", "0", "0", "\(Int(bonus.amount.rounded()))", "no", title
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

enum MoneyFormatter {
    /// One shared formatter — allocating a NumberFormatter per call is
    /// expensive and this runs for every money label on screen. The lock
    /// guards it since NumberFormatter is not thread-safe.
    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()
    private static let lock = NSLock()

    static func string(_ amount: Double, symbol: String) -> String {
        lock.lock()
        let number = formatter.string(from: NSNumber(value: amount.rounded()))
        lock.unlock()
        return "\(symbol)\(number ?? "\(Int(amount.rounded()))")"
    }

    static func hours(_ hours: Double) -> String {
        if hours == hours.rounded() { return "\(Int(hours))h" }
        return String(format: "%.1fh", hours)
    }
}
