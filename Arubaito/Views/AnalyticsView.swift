import SwiftUI
import SwiftData
import Charts

/// Analytics with four tabs: Summary, Income-wall simulation (壁シミュ),
/// Income and Work. Everything the reference locks behind premium is free.
///
/// Performance: `body` builds one `AnalyticsData` in a single pass over
/// the shifts (each shift's `pay`/`paidHours` read once, bucketed by
/// month) and passes plain values to the cards. Previously
/// `workplaceTotals` was recomputed 4× per render (empty check, chart,
/// chart height, row list), `lastSixMonths` ran 6 × `PayEngine.monthTotal`
/// (each re-filtering all shifts) per access, and `monthTotal` /
/// `monthShifts` were re-derived in every card. Only the visible tab's
/// extras (wall year total, night hours) are computed.
struct AnalyticsView: View {
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    // Observing the theme key re-renders this tab live when the
    // picker changes it (DS tokens read the new palette).
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.sunshine.rawValue
    @State private var tab: Tab = .summary
    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())

    enum Tab: String, CaseIterable {
        case summary = "Summary"
        case wall = "Income wall"
        case income = "Income"
        case work = "Work"
    }

    private func tabTitle(_ item: Tab) -> String {
        switch item {
        case .summary: return L.t("Summary", "সারাংশ")
        case .wall: return L.t("Income wall", "আয়ের দেয়াল")
        case .income: return L.t("Income", "আয়")
        case .work: return L.t("Work", "কাজ")
        }
    }

    private var calendar: Calendar { .current }

    // MARK: One-pass data

    private struct WorkplaceTotal: Identifiable {
        let id: UUID
        let name: String
        let color: Color
        let pay: Double
        let hours: Double
        let count: Int
    }

    private struct MonthTotal: Identifiable {
        let id: Date
        let label: String
        let pay: Double
        let hours: Double
    }

    private struct AnalyticsData {
        var monthTotal = 0.0
        var monthHours = 0.0
        var monthCount = 0
        var workplaceTotals: [WorkplaceTotal] = []
        var lastSixMonths: [MonthTotal] = []
        var worked = 0.0
        var scheduled = 0.0
        var bonusTotal = 0.0
        var hasBonuses = false
        var monthlyRows: [(title: String, amount: Double)] = []
        var transportRows: [(title: String, amount: Double)] = []
        var deductionRows: [(title: String, amount: Double)] = []
        var workDays = 0
        var nightHours = 0.0
        var leaveCount = 0
        var wallYear = 0
        var wallEarned = 0.0
        var wallProjected = 0.0
    }

    private func makeData() -> AnalyticsData {
        let cal = calendar
        var data = AnalyticsData()

        if tab == .wall {
            // Year-to-date in one pass, replicating PayEngine.yearTotal
            // (future months excluded; monthly/transport/deductions only
            // for months where the workplace is active).
            let now = Date()
            let year = cal.component(.year, from: now)
            var monthShiftPay: [Int: Double] = [:]
            var monthActive: [Int: Set<UUID>] = [:]
            for shift in allShifts {
                let comps = cal.dateComponents([.year, .month], from: shift.start)
                guard comps.year == year, let month = comps.month else { continue }
                monthShiftPay[month, default: 0] += shift.pay
                if let id = shift.workplace?.id {
                    monthActive[month, default: []].insert(id)
                }
            }
            var monthBonus: [Int: Double] = [:]
            for bonus in bonuses {
                let comps = cal.dateComponents([.year, .month], from: bonus.date)
                guard comps.year == year, let month = comps.month else { continue }
                monthBonus[month, default: 0] += bonus.amount
            }
            var earned = 0.0
            for month in 1...12 {
                guard let date = cal.date(from: DateComponents(year: year, month: month, day: 1))
                else { continue }
                if date > now && !cal.isDate(date, equalTo: now, toGranularity: .month) { continue }
                var total = (monthShiftPay[month] ?? 0) + (monthBonus[month] ?? 0)
                let active = monthActive[month] ?? []
                for place in workplaces where active.contains(place.id) || place.payType == .monthly {
                    if place.payType == .monthly { total += place.monthlyWage }
                    total += place.transportPerMonth - place.monthlyDeductionsTotal
                }
                earned += total
            }
            data.wallYear = year
            data.wallEarned = earned
            // Simple projection: scale year-to-date by elapsed months.
            let monthIndex = max(1, cal.component(.month, from: now))
            data.wallProjected = earned / Double(monthIndex) * 12
            return data
        }

        // Six month buckets ending at the displayed month.
        let monthStarts: [Date] = (0..<6).reversed().compactMap { offset in
            cal.date(byAdding: .month, value: -offset, to: displayedMonth)
                .map { cal.startOfMonth(for: $0) }
        }
        let bucketIndex = Dictionary(uniqueKeysWithValues:
            monthStarts.enumerated().map { ($1, $0) })
        var bucketPay = [Double](repeating: 0, count: monthStarts.count)
        var bucketHours = [Double](repeating: 0, count: monthStarts.count)
        var bucketActive = [Set<UUID>](repeating: [], count: monthStarts.count)
        var bucketBonus = [Double](repeating: 0, count: monthStarts.count)

        struct Agg { var pay = 0.0; var hours = 0.0; var count = 0 }
        var placeAgg: [UUID: Agg] = [:]
        let now = Date()
        var workDaySet = Set<Date>()

        for shift in allShifts {
            let start = cal.startOfMonth(for: shift.start)
            guard let bucket = bucketIndex[start] else { continue }
            let pay = shift.pay
            let hours = shift.paidHours
            bucketPay[bucket] += pay
            bucketHours[bucket] += hours
            if let id = shift.workplace?.id { bucketActive[bucket].insert(id) }

            guard start == displayedMonth else { continue }
            data.monthCount += 1
            data.monthHours += hours
            if shift.end <= now { data.worked += pay } else { data.scheduled += pay }
            if let id = shift.workplace?.id {
                var agg = placeAgg[id] ?? Agg()
                agg.pay += pay
                agg.hours += hours
                agg.count += 1
                placeAgg[id] = agg
            }
            if tab == .work {
                workDaySet.insert(cal.startOfDay(for: shift.start))
                data.nightHours += Double(
                    WageCalculator.nightMinutes(start: shift.start, end: shift.end)) / 60
                if shift.isPaidLeave { data.leaveCount += 1 }
            }
        }
        data.workDays = workDaySet.count

        for bonus in bonuses {
            let start = cal.startOfMonth(for: bonus.date)
            guard let bucket = bucketIndex[start] else { continue }
            bucketBonus[bucket] += bonus.amount
            if start == displayedMonth {
                data.bonusTotal += bonus.amount
                data.hasBonuses = true
            }
        }

        func bucketTotal(_ bucket: Int) -> Double {
            var total = bucketPay[bucket] + bucketBonus[bucket]
            for place in workplaces
            where bucketActive[bucket].contains(place.id) || place.payType == .monthly {
                if place.payType == .monthly { total += place.monthlyWage }
                total += place.transportPerMonth - place.monthlyDeductionsTotal
            }
            return total
        }

        data.lastSixMonths = monthStarts.enumerated().map { bucket, start in
            MonthTotal(id: start,
                       label: start.formatted(.dateTime.month(.abbreviated)),
                       pay: bucketTotal(bucket),
                       hours: bucketHours[bucket])
        }
        data.monthTotal = data.lastSixMonths.last?.pay ?? 0

        data.workplaceTotals = workplaces.compactMap { place -> WorkplaceTotal? in
            let agg = placeAgg[place.id] ?? Agg()
            var pay = agg.pay
            if place.payType == .monthly { pay += place.monthlyWage }
            pay += place.transportPerMonth - place.monthlyDeductionsTotal
            guard agg.count > 0 || pay != 0 else { return nil }
            return WorkplaceTotal(id: place.id, name: place.name, color: place.color,
                                  pay: pay, hours: agg.hours, count: agg.count)
        }
        .sorted { $0.pay > $1.pay }

        if tab == .income {
            for place in workplaces {
                if place.payType == .monthly {
                    data.monthlyRows.append(("\(place.name) monthly salary", place.monthlyWage))
                }
                if place.transportPerMonth > 0 {
                    data.transportRows.append(("\(place.name) transport / month", place.transportPerMonth))
                }
                if place.monthlyDeductionsTotal > 0 {
                    data.deductionRows.append(("\(place.name) deductions", -place.monthlyDeductionsTotal))
                }
            }
        }
        return data
    }

    var body: some View {
        let data = makeData()
        return NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Analytics tab", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { item in
                            Text(tabTitle(item)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tab) { _, _ in Haptics.selection() }

                    if tab != .wall {
                        monthPicker
                    }

                    switch tab {
                    case .summary:
                        summaryCard(data)
                        incomeByWorkplaceCard(data)
                        trendCard(data)
                    case .wall:
                        wallCard(data)
                    case .income:
                        incomeCard(data)
                        trendCard(data)
                    case .work:
                        workCard(data)
                        hoursTrendCard(data)
                    }
                }
                .padding(16)
            }
            .background(DS.pageBackground)
            .tint(DS.tintColor)
            .navigationTitle(L.t("Analytics", "হিসাব"))
        }
    }

    private var monthPicker: some View {
        HStack {
            Button { moveMonth(by: -1) } label: { chevron("chevron.left") }
                .buttonStyle(.plain)
            Spacer()
            Text(displayedMonth.formatted(.dateTime.year().month(.wide)))
                .font(.headline)
            Spacer()
            Button { moveMonth(by: 1) } label: { chevron("chevron.right") }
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

    private func moveMonth(by value: Int) {
        Haptics.selection()
        if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = calendar.startOfMonth(for: next)
        }
    }

    // MARK: Summary

    private func summaryCard(_ data: AnalyticsData) -> some View {
        Card {
            HStack(spacing: 12) {
                StatBlock(icon: "yensign.circle.fill",
                          value: MoneyFormatter.string(data.monthTotal, symbol: currencySymbol),
                          label: L.t("Total pay", "মোট বেতন"), tint: DS.accent)
                StatBlock(icon: "clock.fill",
                          value: MoneyFormatter.hours(data.monthHours),
                          label: L.t("Hours", "ঘণ্টা"), tint: .secondary)
                StatBlock(icon: "calendar.badge.clock",
                          value: "\(data.monthCount)",
                          label: L.t("Shifts", "শিফট"), tint: .secondary)
            }
        }
    }

    private func incomeByWorkplaceCard(_ data: AnalyticsData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("Income by workplace", "কাজের জায়গা অনুযায়ী আয়"))
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    if data.workplaceTotals.isEmpty {
                        RefEmptyState(
                            icon: "chart.bar.fill",
                            title: L.t("No shifts this month yet.", "এই মাসে এখনো শিফট নেই।"),
                            subtitle: "")
                    } else {
                        Chart(data.workplaceTotals) { total in
                            BarMark(
                                x: .value(L.t("Pay", "বেতন"), total.pay),
                                y: .value(L.t("Workplace", "কাজের জায়গা"), total.name)
                            )
                            .foregroundStyle(total.color.opacity(0.85))
                            .cornerRadius(6)
                            .annotation(position: .trailing) {
                                Text(MoneyFormatter.string(total.pay, symbol: currencySymbol))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: max(90, CGFloat(data.workplaceTotals.count) * 52))

                        Divider()
                        ForEach(data.workplaceTotals) { total in
                            HStack(spacing: 8) {
                                Circle().fill(total.color).frame(width: 10, height: 10)
                                Text(total.name).font(.subheadline)
                                Spacer()
                                Text(MoneyFormatter.hours(total.hours))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(MoneyFormatter.string(total.pay, symbol: currencySymbol))
                                    .font(.subheadline.weight(.semibold))
                                    .refValuePill()
                            }
                        }
                    }
                }
            }
        }
    }

    private func trendCard(_ data: AnalyticsData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("Last 6 months", "গত ৬ মাস"))
            Card {
                Chart(data.lastSixMonths) { month in
                    BarMark(
                        x: .value("Month", month.label),
                        y: .value(L.t("Pay", "বেতন"), month.pay)
                    )
                    .foregroundStyle(DS.accent)
                    .cornerRadius(6)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let amount = value.as(Double.self) {
                                Text(MoneyFormatter.string(amount, symbol: currencySymbol))
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 190)
            }
        }
    }

    // MARK: Income wall simulation

    private func wallCard(_ data: AnalyticsData) -> some View {
        let walls: [(amount: Double, note: String)] = [
            (1_030_000, "¥1.03M — income tax / dependent deduction wall"),
            (1_060_000, "¥1.06M — social insurance wall (large employers)"),
            (1_300_000, "¥1.30M — social insurance dependent wall")
        ]
        return VStack(spacing: 16) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(title: "Income wall simulation (\(data.wallYear))", icon: "building.columns.fill")
                    Text("Earned so far: \(MoneyFormatter.string(data.wallEarned, symbol: currencySymbol))")
                        .font(.headline)
                    Text("Projected year-end at this pace: \(MoneyFormatter.string(data.wallProjected, symbol: currencySymbol))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Useful for students and dependents watching the ¥1.03M / ¥1.06M / ¥1.30M thresholds. This is an estimate, not tax advice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(walls, id: \.amount) { wall in
                wallRow(amount: wall.amount, note: wall.note, earned: data.wallEarned)
            }
        }
    }

    private func wallRow(amount: Double, note: String, earned: Double) -> some View {
        let ratio = earned / amount
        let remaining = amount - earned
        let tint: Color = ratio >= 1 ? DS.danger : (ratio >= 0.85 ? DS.warning : DS.accent)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(note)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ratio >= 0.85 ? tint : .primary)
                }
                RefProgressBar(fraction: ratio, tint: tint)
                Text(remaining >= 0
                     ? "\(MoneyFormatter.string(remaining, symbol: currencySymbol)) of headroom left this year"
                     : "\(MoneyFormatter.string(-remaining, symbol: currencySymbol)) over this wall")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Income

    private func incomeCard(_ data: AnalyticsData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: L.t("Income detail", "আয়ের বিস্তারিত"))
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    incomeRow("Shift pay (worked)", data.worked)
                    incomeRow("Shift pay (scheduled)", data.scheduled)
                    ForEach(Array(data.monthlyRows.enumerated()), id: \.offset) { _, row in
                        incomeRow(row.title, row.amount)
                    }
                    ForEach(Array(data.transportRows.enumerated()), id: \.offset) { _, row in
                        incomeRow(row.title, row.amount)
                    }
                    ForEach(Array(data.deductionRows.enumerated()), id: \.offset) { _, row in
                        incomeRow(row.title, row.amount)
                    }
                    if data.hasBonuses {
                        incomeRow("Bonuses / allowances", data.bonusTotal)
                    }
                    Divider()
                    HStack {
                        Text(L.t("Total", "মোট")).font(.headline)
                        Spacer()
                        Text(MoneyFormatter.string(data.monthTotal, symbol: currencySymbol))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(DS.accentInk)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(DS.accent))
                    }
                }
            }
        }
    }

    private func incomeRow(_ title: String, _ amount: Double) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text((amount < 0 ? "−" : "") + MoneyFormatter.string(abs(amount), symbol: currencySymbol))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(amount < 0 ? DS.danger : .primary)
                .refValuePill()
        }
    }

    // MARK: Work

    private func workCard(_ data: AnalyticsData) -> some View {
        VStack(spacing: 16) {
            Card {
                HStack(spacing: 12) {
                    StatBlock(icon: "clock.fill",
                              value: MoneyFormatter.hours(data.monthHours),
                              label: "Paid hours", tint: DS.accent)
                    StatBlock(icon: "calendar",
                              value: "\(data.workDays)",
                              label: "Work days", tint: .secondary)
                    StatBlock(icon: "moon.fill",
                              value: MoneyFormatter.hours(data.nightHours),
                              label: "Night hours", tint: .secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                RefSectionLabel(title: L.t("Hours by workplace", "কাজের জায়গা অনুযায়ী ঘণ্টা"))
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        if data.workplaceTotals.isEmpty {
                            RefEmptyState(
                                icon: "briefcase.fill",
                                title: L.t("No shifts this month yet.", "এই মাসে এখনো শিফট নেই।"),
                                subtitle: "")
                        }
                        ForEach(data.workplaceTotals) { total in
                            HStack(spacing: 8) {
                                Circle().fill(total.color).frame(width: 10, height: 10)
                                Text(total.name).font(.subheadline)
                                Spacer()
                                Text("\(total.count) shifts")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(MoneyFormatter.hours(total.hours))
                                    .font(.subheadline.weight(.semibold))
                                    .refValuePill()
                            }
                        }
                        if data.leaveCount > 0 {
                            Divider()
                            Label("\(data.leaveCount) paid-leave shift\(data.leaveCount == 1 ? "" : "s") this month",
                                  systemImage: "leaf.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func hoursTrendCard(_ data: AnalyticsData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RefSectionLabel(title: "Hours — last 6 months")
            Card {
                Chart(data.lastSixMonths) { month in
                    BarMark(
                        x: .value("Month", month.label),
                        y: .value(L.t("Hours", "ঘণ্টা"), month.hours)
                    )
                    .foregroundStyle(Color.primary.opacity(0.25))
                    .cornerRadius(6)
                }
                .frame(height: 170)
            }
        }
    }
}
