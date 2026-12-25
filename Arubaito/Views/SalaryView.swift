import SwiftUI
import SwiftData

/// Salary tab: month/year totals, goal ring, worked vs scheduled split,
/// and a per-workplace breakdown with closing/payday information.
///
/// Performance: `body` builds one `SalaryData` in a single pass over the
/// shifts (each shift's `pay`/`paidHours` read once) and passes plain
/// values down. Previously `monthTotal`/`yearTotal`/`monthShifts` were
/// computed properties re-filtering every shift and re-running
/// `PayEngine` (12 month totals for a year) on every access — the goal
/// card alone read the total five times per render.
struct SalaryView: View {
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.monthlyGoal) private var monthlyGoal = 100000.0
    // Observing the theme key re-renders this tab live when the
    // picker changes it (DS tokens read the new palette).
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.sunshine.rawValue
    @AppStorage(SettingsKey.showWorkedSplit) private var showWorkedSplit = true

    @State private var period: Period = .month
    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())

    enum Period: String, CaseIterable {
        case month = "Month"
        case year = "Year"
    }

    private var calendar: Calendar { .current }

    // MARK: One-pass data

    private struct WorkplaceRowData: Identifiable {
        let id: UUID
        let place: Workplace
        let amount: Double
        let shiftCount: Int
        let hours: Double
        let payday: PaydayCalculator.PaydayInfo
        let paydayText: String
    }

    private struct SalaryData {
        let total: Double
        let goal: Double
        let worked: Double
        let scheduled: Double
        let rows: [WorkplaceRowData]
        let bonusTotal: Double
        let hasBonuses: Bool
    }

    /// Single pass over shifts + bonuses; replicates `PayEngine`
    /// month/year semantics (monthly salary, transport and deductions
    /// only for months where the workplace is active; future months of
    /// the displayed year excluded from the year total).
    private func makeData() -> SalaryData {
        let cal = calendar
        let year = cal.component(.year, from: displayedMonth)
        let now = Date()

        struct Agg { var pay = 0.0; var hours = 0.0; var count = 0 }
        var periodAgg: [UUID: Agg] = [:]          // per workplace, displayed period
        var monthShiftPay: [Int: Double] = [:]    // month -> shift pay (displayed year)
        var monthActive: [Int: Set<UUID>] = [:]   // month -> workplaces with shifts
        var worked = 0.0, scheduled = 0.0

        for shift in allShifts {
            let comps = cal.dateComponents([.year, .month], from: shift.start)
            guard comps.year == year, let month = comps.month else { continue }
            let pay = shift.pay
            monthShiftPay[month, default: 0] += pay
            if let id = shift.workplace?.id {
                monthActive[month, default: []].insert(id)
            }
            let inPeriod = period == .year
                || cal.isDate(shift.start, equalTo: displayedMonth, toGranularity: .month)
            if inPeriod {
                if let id = shift.workplace?.id {
                    var agg = periodAgg[id] ?? Agg()
                    agg.pay += pay
                    agg.hours += shift.paidHours
                    agg.count += 1
                    periodAgg[id] = agg
                }
                if period == .month {
                    if shift.end <= now { worked += pay } else { scheduled += pay }
                }
            }
        }

        var monthBonus: [Int: Double] = [:]
        var periodBonus = 0.0
        var hasPeriodBonus = false
        for bonus in bonuses {
            let comps = cal.dateComponents([.year, .month], from: bonus.date)
            guard comps.year == year, let month = comps.month else { continue }
            monthBonus[month, default: 0] += bonus.amount
            if period == .year
                || cal.isDate(bonus.date, equalTo: displayedMonth, toGranularity: .month) {
                periodBonus += bonus.amount
                hasPeriodBonus = true
            }
        }

        func monthTotal(_ month: Int) -> Double {
            var total = (monthShiftPay[month] ?? 0) + (monthBonus[month] ?? 0)
            let active = monthActive[month] ?? []
            for place in workplaces where active.contains(place.id) || place.payType == .monthly {
                if place.payType == .monthly { total += place.monthlyWage }
                total += place.transportPerMonth - place.monthlyDeductionsTotal
            }
            return total
        }

        let total: Double
        if period == .month {
            total = monthTotal(cal.component(.month, from: displayedMonth))
        } else {
            var sum = 0.0
            for month in 1...12 {
                guard let date = cal.date(from: DateComponents(year: year, month: month, day: 1))
                else { continue }
                if date > now && !cal.isDate(date, equalTo: now, toGranularity: .month) { continue }
                sum += monthTotal(month)
            }
            total = sum
        }

        let multiplier = period == .month ? 1.0 : 12.0
        let rows = workplaces.map { place -> WorkplaceRowData in
            let agg = periodAgg[place.id] ?? Agg()
            var amount = agg.pay
            if place.payType == .monthly { amount += place.monthlyWage * multiplier }
            amount += (place.transportPerMonth - place.monthlyDeductionsTotal) * multiplier
            let info = PaydayCalculator.nextPayday(for: place)
            return WorkplaceRowData(
                id: place.id, place: place, amount: amount,
                shiftCount: agg.count, hours: agg.hours,
                payday: info,
                paydayText: PaydayCalculator.describe(info, symbol: currencySymbol))
        }

        return SalaryData(
            total: total,
            goal: period == .month ? monthlyGoal : monthlyGoal * 12,
            worked: worked, scheduled: scheduled,
            rows: rows, bonusTotal: periodBonus, hasBonuses: hasPeriodBonus)
    }

    var body: some View {
        let data = makeData()
        return NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases, id: \.self) { item in
                            Text(item == .month ? L.t("Month", "মাস") : L.t("Year", "বছর")).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    periodHeader
                    goalCard(data)
                    if period == .month && showWorkedSplit {
                        splitCard(data)
                    }
                    breakdownCard(data)
                    paydayCard(data)
                }
                .padding(16)
            }
            .background(DS.pageBackground)
            .tint(DS.tintColor)
            .navigationTitle(L.t("Salary", "বেতন"))
        }
    }

    private var periodHeader: some View {
        HStack {
            Button { move(by: -1) } label: { chevron("chevron.left") }
                .buttonStyle(.plain)
            Spacer()
            Text(period == .month
                 ? displayedMonth.formatted(.dateTime.year().month(.wide))
                 : displayedMonth.formatted(.dateTime.year()))
                .font(.headline)
            Spacer()
            Button { move(by: 1) } label: { chevron("chevron.right") }
                .buttonStyle(.plain)
        }
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.primary)
            .frame(width: 36, height: 36)
            .background(Circle().fill(DS.cardBackground))
    }

    private func move(by value: Int) {
        Haptics.selection()
        let component: Calendar.Component = period == .month ? .month : .year
        if let next = calendar.date(byAdding: component, value: value, to: displayedMonth) {
            displayedMonth = calendar.startOfMonth(for: next)
        }
    }

    private func goalCard(_ data: SalaryData) -> some View {
        let ratio = data.goal > 0 ? data.total / data.goal : 0
        return Card {
            VStack(spacing: 14) {
                ZStack {
                    ProgressRing(progress: ratio, tint: DS.accent, lineWidth: 12)
                        .frame(width: 150, height: 150)
                    VStack(spacing: 2) {
                        Text("\(Int((min(ratio, 9.99) * 100).rounded()))%")
                            .font(DSFont.figure).tracking(-0.5).monospacedDigit()
                        Text(L.t("of goal", "লক্ষ্যের"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                VStack(spacing: 2) {
                    Text(MoneyFormatter.string(data.total, symbol: currencySymbol))
                        .font(DSFont.title).tracking(-0.3)
                        .foregroundStyle(.primary)
                    Text("Goal \(MoneyFormatter.string(data.goal, symbol: currencySymbol))\(period == .year ? " / year" : " / month")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if data.total >= data.goal, data.goal > 0 {
                        Label(L.t("Goal reached — great work!", "লক্ষ্য পূরণ — দারুণ!"), systemImage: "party.popper.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    } else if data.goal > 0 {
                        Text("\(MoneyFormatter.string(data.goal - data.total, symbol: currencySymbol)) to go")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }

    private func splitCard(_ data: SalaryData) -> some View {
        let total = max(data.worked + data.scheduled, 1)
        return VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("Worked vs scheduled", "করা কাজ বনাম ঠিক করা কাজ"))
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    RefProgressBar(fraction: data.worked / total,
                                   tint: DS.accent,
                                   track: DS.accent.opacity(0.3))
                    HStack {
                        Label("Worked \(MoneyFormatter.string(data.worked, symbol: currencySymbol))",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                        Spacer()
                        Label("Scheduled \(MoneyFormatter.string(data.scheduled, symbol: currencySymbol))",
                              systemImage: "clock.fill")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
    }

    private func breakdownCard(_ data: SalaryData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("By workplace", "কাজের জায়গা অনুযায়ী"))
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    if data.rows.isEmpty {
                        RefEmptyState(
                            icon: "building.2",
                            title: L.t("No workplaces yet", "এখনো কোনো কাজের জায়গা নেই"),
                            subtitle: "Add a workplace to see the breakdown.")
                    }
                    ForEach(data.rows) { row in
                        workplaceRow(row)
                    }
                    if data.hasBonuses {
                        Divider()
                        HStack {
                            Label("Bonuses / allowances", systemImage: "gift.fill")
                                .font(.subheadline)
                            Spacer()
                            Text("+" + MoneyFormatter.string(data.bonusTotal, symbol: currencySymbol))
                                .font(.subheadline.weight(.semibold))
                                .refValuePill()
                        }
                    }
                }
            }
        }
    }

    private func workplaceRow(_ row: WorkplaceRowData) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle().fill(row.place.color).frame(width: 10, height: 10)
                Text(row.place.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(MoneyFormatter.string(row.amount, symbol: currencySymbol))
                    .font(.subheadline.weight(.bold))
                    .refValuePill()
            }
            Text("\(row.shiftCount) shifts · \(MoneyFormatter.hours(row.hours)) · \(MoneyFormatter.string(row.place.baseAmount, symbol: currencySymbol))\(row.place.payType.suffix)")
                .font(.caption).foregroundStyle(.secondary)
            Text(row.paydayText)
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func paydayCard(_ data: SalaryData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("Upcoming paydays", "সামনের বেতনের দিন"))
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    if data.rows.isEmpty {
                        Text("No workplaces yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(data.rows) { row in
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(row.place.color.opacity(0.16))
                                    .frame(width: 42, height: 42)
                                VStack(spacing: 0) {
                                    Text(row.payday.payday.formatted(.dateTime.month(.abbreviated)))
                                        .font(.system(size: 9, weight: .bold))
                                    Text("\(calendar.component(.day, from: row.payday.payday))")
                                        .font(.headline.weight(.bold))
                                }
                                .foregroundStyle(row.place.color)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.place.name).font(.subheadline.weight(.semibold))
                                Text(row.paydayText)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
    }
}
