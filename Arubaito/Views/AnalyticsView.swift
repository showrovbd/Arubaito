import SwiftUI
import SwiftData
import Charts

/// Analytics with four tabs: Summary, Income-wall simulation (壁シミュ),
/// Income and Work. Everything the reference locks behind premium is free.
struct AnalyticsView: View {
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.indigo.rawValue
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
    private var theme: AppTheme { AppTheme.current(themeRaw) }

    private var monthShifts: [Shift] {
        allShifts.filter { calendar.isDate($0.start, equalTo: displayedMonth, toGranularity: .month) }
    }

    private var monthTotal: Double {
        PayEngine.monthTotal(month: displayedMonth, shifts: allShifts,
                             workplaces: workplaces, bonuses: bonuses)
    }

    private struct WorkplaceTotal: Identifiable {
        let id: UUID
        let name: String
        let color: Color
        let pay: Double
        let hours: Double
        let count: Int
    }

    private var workplaceTotals: [WorkplaceTotal] {
        workplaces.map { place in
            let shifts = monthShifts.filter { $0.workplace?.id == place.id }
            var pay = shifts.reduce(0) { $0 + $1.pay }
            if place.payType == .monthly { pay += place.monthlyWage }
            pay += place.transportPerMonth - place.monthlyDeductionsTotal
            return WorkplaceTotal(
                id: place.id, name: place.name, color: place.color,
                pay: pay, hours: shifts.reduce(0) { $0 + $1.paidHours },
                count: shifts.count)
        }
        .filter { $0.count > 0 || $0.pay != 0 }
        .sorted { $0.pay > $1.pay }
    }

    private struct MonthTotal: Identifiable {
        let id: Date
        let label: String
        let pay: Double
        let hours: Double
    }

    private var lastSixMonths: [MonthTotal] {
        (0..<6).reversed().compactMap { offset -> MonthTotal? in
            guard let month = calendar.date(byAdding: .month, value: -offset, to: displayedMonth) else { return nil }
            let start = calendar.startOfMonth(for: month)
            let shifts = allShifts.filter { calendar.isDate($0.start, equalTo: start, toGranularity: .month) }
            return MonthTotal(
                id: start,
                label: start.formatted(.dateTime.month(.abbreviated)),
                pay: PayEngine.monthTotal(month: start, shifts: allShifts,
                                          workplaces: workplaces, bonuses: bonuses),
                hours: shifts.reduce(0) { $0 + $1.paidHours })
        }
    }

    var body: some View {
        NavigationStack {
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
                        summaryCard
                        incomeByWorkplaceCard
                        trendCard
                    case .wall:
                        wallCard
                    case .income:
                        incomeCard
                        trendCard
                    case .work:
                        workCard
                        hoursTrendCard
                    }
                }
                .padding(16)
                .animation(.spring(duration: 0.45), value: tab)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L.t("Analytics", "হিসাব"))
        }
    }

    private var monthPicker: some View {
        HStack {
            Button { moveMonth(by: -1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(displayedMonth.formatted(.dateTime.year().month(.wide)))
                .font(.headline)
            Spacer()
            Button { moveMonth(by: 1) } label: { Image(systemName: "chevron.right") }
        }
        .padding(.horizontal, 4)
    }

    private func moveMonth(by value: Int) {
        Haptics.selection()
        withAnimation(.spring(duration: 0.4)) {
            if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
                displayedMonth = calendar.startOfMonth(for: next)
            }
        }
    }

    // MARK: Summary

    private var summaryCard: some View {
        Card {
            HStack(spacing: 12) {
                StatBlock(icon: "yensign.circle.fill",
                          value: MoneyFormatter.string(monthTotal, symbol: currencySymbol),
                          label: L.t("Total pay", "মোট বেতন"), tint: theme.color)
                StatBlock(icon: "clock.fill",
                          value: MoneyFormatter.hours(monthShifts.reduce(0) { $0 + $1.paidHours }),
                          label: L.t("Hours", "ঘণ্টা"), tint: .teal)
                StatBlock(icon: "calendar.badge.clock",
                          value: "\(monthShifts.count)",
                          label: L.t("Shifts", "শিফট"), tint: .orange)
            }
        }
    }

    private var incomeByWorkplaceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L.t("Income by workplace", "কাজের জায়গা অনুযায়ী আয়"), icon: "chart.bar.fill")
                if workplaceTotals.isEmpty {
                    Text(L.t("No shifts this month yet.", "এই মাসে এখনো শিফট নেই।"))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                } else {
                    Chart(workplaceTotals) { total in
                        BarMark(
                            x: .value(L.t("Pay", "বেতন"), total.pay),
                            y: .value(L.t("Workplace", "কাজের জায়গা"), total.name)
                        )
                        .foregroundStyle(total.color.gradient)
                        .cornerRadius(6)
                        .annotation(position: .trailing) {
                            Text(MoneyFormatter.string(total.pay, symbol: currencySymbol))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .chartXAxis(.hidden)
                    .frame(height: max(90, CGFloat(workplaceTotals.count) * 52))

                    Divider()
                    ForEach(workplaceTotals) { total in
                        HStack(spacing: 8) {
                            Circle().fill(total.color).frame(width: 10, height: 10)
                            Text(total.name).font(.subheadline)
                            Spacer()
                            Text(MoneyFormatter.hours(total.hours))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.string(total.pay, symbol: currencySymbol))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
        }
    }

    private var trendCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L.t("Last 6 months", "গত ৬ মাস"), icon: "chart.line.uptrend.xyaxis")
                Chart(lastSixMonths) { month in
                    BarMark(
                        x: .value("Month", month.label),
                        y: .value(L.t("Pay", "বেতন"), month.pay)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: theme.gradient,
                                       startPoint: .bottom, endPoint: .top)
                    )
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

    private var wallCard: some View {
        let year = calendar.component(.year, from: Date())
        let earned = PayEngine.yearTotal(year: year, shifts: allShifts,
                                         workplaces: workplaces, bonuses: bonuses)
        // Simple projection: scale year-to-date by elapsed months.
        let monthIndex = max(1, calendar.component(.month, from: Date()))
        let projected = earned / Double(monthIndex) * 12
        let walls: [(amount: Double, note: String)] = [
            (1_030_000, "¥1.03M — income tax / dependent deduction wall"),
            (1_060_000, "¥1.06M — social insurance wall (large employers)"),
            (1_300_000, "¥1.30M — social insurance dependent wall")
        ]
        return VStack(spacing: 16) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(title: "Income wall simulation (\(year))", icon: "building.columns.fill")
                    Text("Earned so far: \(MoneyFormatter.string(earned, symbol: currencySymbol))")
                        .font(.headline)
                    Text("Projected year-end at this pace: \(MoneyFormatter.string(projected, symbol: currencySymbol))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Useful for students and dependents watching the ¥1.03M / ¥1.06M / ¥1.30M thresholds. This is an estimate, not tax advice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(walls, id: \.amount) { wall in
                let ratio = earned / wall.amount
                let remaining = wall.amount - earned
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(wall.note)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(Int((ratio * 100).rounded()))%")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(ratio >= 1 ? .red : ratio >= 0.85 ? .orange : .green)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(.tertiarySystemFill))
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(LinearGradient(
                                        colors: ratio >= 1 ? [.red, .orange]
                                            : ratio >= 0.85 ? [.orange, .yellow]
                                            : theme.gradient,
                                        startPoint: .leading, endPoint: .trailing))
                                    .frame(width: geo.size.width * min(ratio, 1))
                            }
                        }
                        .frame(height: 12)
                        Text(remaining >= 0
                             ? "\(MoneyFormatter.string(remaining, symbol: currencySymbol)) of headroom left this year"
                             : "\(MoneyFormatter.string(-remaining, symbol: currencySymbol)) over this wall")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Income

    private var incomeCard: some View {
        let split = PayEngine.workedVsScheduled(month: displayedMonth, shifts: allShifts)
        let monthBonuses = bonuses.filter {
            calendar.isDate($0.date, equalTo: displayedMonth, toGranularity: .month)
        }
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: L.t("Income detail", "আয়ের বিস্তারিত"), icon: "yensign.circle.fill")
                incomeRow("Shift pay (worked)", split.worked)
                incomeRow("Shift pay (scheduled)", split.scheduled)
                ForEach(workplaces.filter { $0.payType == .monthly }) { place in
                    incomeRow("\(place.name) monthly salary", place.monthlyWage)
                }
                ForEach(workplaces.filter { $0.transportPerMonth > 0 }) { place in
                    incomeRow("\(place.name) transport / month", place.transportPerMonth)
                }
                ForEach(workplaces.filter { $0.monthlyDeductionsTotal > 0 }) { place in
                    incomeRow("\(place.name) deductions", -place.monthlyDeductionsTotal)
                }
                if !monthBonuses.isEmpty {
                    incomeRow("Bonuses / allowances",
                              monthBonuses.reduce(0) { $0 + $1.amount })
                }
                Divider()
                HStack {
                    Text(L.t("Total", "মোট")).font(.headline)
                    Spacer()
                    Text(MoneyFormatter.string(monthTotal, symbol: currencySymbol))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(theme.color)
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
                .foregroundStyle(amount < 0 ? .red : .primary)
        }
    }

    // MARK: Work

    private var workCard: some View {
        let totalHours = monthShifts.reduce(0) { $0 + $1.paidHours }
        let days = Set(monthShifts.map { calendar.startOfDay(for: $0.start) }).count
        let nightHours = Double(monthShifts.reduce(0) {
            $0 + WageCalculator.nightMinutes(start: $1.start, end: $1.end)
        }) / 60
        let leaveCount = monthShifts.filter { $0.isPaidLeave }.count
        return VStack(spacing: 16) {
            Card {
                HStack(spacing: 12) {
                    StatBlock(icon: "clock.fill",
                              value: MoneyFormatter.hours(totalHours),
                              label: "Paid hours", tint: theme.color)
                    StatBlock(icon: "calendar",
                              value: "\(days)",
                              label: "Work days", tint: .teal)
                    StatBlock(icon: "moon.fill",
                              value: MoneyFormatter.hours(nightHours),
                              label: "Night hours", tint: .purple)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(title: L.t("Hours by workplace", "কাজের জায়গা অনুযায়ী ঘণ্টা"), icon: "briefcase.fill")
                    if workplaceTotals.isEmpty {
                        Text(L.t("No shifts this month yet.", "এই মাসে এখনো শিফট নেই।"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(workplaceTotals) { total in
                        HStack(spacing: 8) {
                            Circle().fill(total.color).frame(width: 10, height: 10)
                            Text(total.name).font(.subheadline)
                            Spacer()
                            Text("\(total.count) shifts")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(MoneyFormatter.hours(total.hours))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    if leaveCount > 0 {
                        Divider()
                        Label("\(leaveCount) paid-leave shift\(leaveCount == 1 ? "" : "s") this month",
                              systemImage: "leaf.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private var hoursTrendCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Hours — last 6 months", icon: "chart.bar.fill")
                Chart(lastSixMonths) { month in
                    BarMark(
                        x: .value("Month", month.label),
                        y: .value(L.t("Hours", "ঘণ্টা"), month.hours)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [.teal, .green.opacity(0.7)],
                                       startPoint: .bottom, endPoint: .top)
                    )
                    .cornerRadius(6)
                }
                .frame(height: 170)
            }
        }
    }
}
