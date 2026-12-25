import SwiftUI
import SwiftData

/// Salary tab: month/year totals, goal ring, worked vs scheduled split,
/// and a per-workplace breakdown with closing/payday information.
struct SalaryView: View {
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @Query(sort: \BonusEntry.date) private var bonuses: [BonusEntry]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.monthlyGoal) private var monthlyGoal = 100000.0
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.indigo.rawValue
    @AppStorage(SettingsKey.showWorkedSplit) private var showWorkedSplit = true

    @State private var period: Period = .month
    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())

    enum Period: String, CaseIterable {
        case month = "Month"
        case year = "Year"
    }

    private var calendar: Calendar { .current }
    private var theme: AppTheme { AppTheme.current(themeRaw) }

    private var monthTotal: Double {
        PayEngine.monthTotal(month: displayedMonth, shifts: allShifts,
                             workplaces: workplaces, bonuses: bonuses)
    }

    private var yearTotal: Double {
        PayEngine.yearTotal(year: calendar.component(.year, from: displayedMonth),
                            shifts: allShifts, workplaces: workplaces, bonuses: bonuses)
    }

    private var displayedTotal: Double { period == .month ? monthTotal : yearTotal }
    private var goal: Double { period == .month ? monthlyGoal : monthlyGoal * 12 }

    private var monthShifts: [Shift] {
        allShifts.filter { calendar.isDate($0.start, equalTo: displayedMonth, toGranularity: .month) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases, id: \.self) { item in
                            Text(item == .month ? L.t("Month", "মাস") : L.t("Year", "বছর")).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    periodHeader
                    goalCard
                    if period == .month && showWorkedSplit {
                        splitCard
                    }
                    breakdownCard
                    paydayCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L.t("Salary", "বেতন"))
            .animation(.spring(duration: 0.45), value: period)
            .animation(.spring(duration: 0.45), value: displayedMonth)
        }
    }

    private var periodHeader: some View {
        HStack {
            Button { move(by: -1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(period == .month
                 ? displayedMonth.formatted(.dateTime.year().month(.wide))
                 : displayedMonth.formatted(.dateTime.year()))
                .font(.headline)
            Spacer()
            Button { move(by: 1) } label: { Image(systemName: "chevron.right") }
        }
        .padding(.horizontal, 4)
    }

    private func move(by value: Int) {
        Haptics.selection()
        withAnimation(.spring(duration: 0.4)) {
            let component: Calendar.Component = period == .month ? .month : .year
            if let next = calendar.date(byAdding: component, value: value, to: displayedMonth) {
                displayedMonth = calendar.startOfMonth(for: next)
            }
        }
    }

    private var goalCard: some View {
        let ratio = goal > 0 ? displayedTotal / goal : 0
        return VStack(spacing: 14) {
            ZStack {
                ProgressRing(progress: ratio, tint: .white, lineWidth: 12)
                    .frame(width: 150, height: 150)
                VStack(spacing: 2) {
                    Text("\(Int((min(ratio, 9.99) * 100).rounded()))%")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text(L.t("of goal", "লক্ষ্যের"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .foregroundStyle(.white)
            }
            VStack(spacing: 2) {
                Text(MoneyFormatter.string(displayedTotal, symbol: currencySymbol))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("Goal \(MoneyFormatter.string(goal, symbol: currencySymbol))\(period == .year ? " / year" : " / month")")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                if displayedTotal >= goal, goal > 0 {
                    Label(L.t("Goal reached — great work!", "লক্ষ্য পূরণ — দারুণ!"), systemImage: "party.popper.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                } else if goal > 0 {
                    Text("\(MoneyFormatter.string(goal - displayedTotal, symbol: currencySymbol)) to go")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: theme.gradient,
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: theme.color.opacity(0.35), radius: 14, y: 6)
        )
    }

    private var splitCard: some View {
        let split = PayEngine.workedVsScheduled(month: displayedMonth, shifts: allShifts)
        let total = max(split.worked + split.scheduled, 1)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: L.t("Worked vs scheduled", "করা কাজ বনাম ঠিক করা কাজ"), icon: "clock.badge.checkmark")
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(theme.color)
                            .frame(width: max(0, geo.size.width * split.worked / total - 2))
                        RoundedRectangle(cornerRadius: 6)
                            .fill(theme.color.opacity(0.3))
                    }
                }
                .frame(height: 12)
                HStack {
                    Label("Worked \(MoneyFormatter.string(split.worked, symbol: currencySymbol))",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(theme.color)
                    Spacer()
                    Label("Scheduled \(MoneyFormatter.string(split.scheduled, symbol: currencySymbol))",
                          systemImage: "clock.fill")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.weight(.semibold))
            }
        }
    }

    private var breakdownCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: L.t("By workplace", "কাজের জায়গা অনুযায়ী"), icon: "building.2")
                if workplaces.isEmpty {
                    Text("Add a workplace to see the breakdown.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(workplaces) { place in
                    workplaceRow(place)
                }
                let monthBonuses = bonuses.filter {
                    period == .month
                        ? calendar.isDate($0.date, equalTo: displayedMonth, toGranularity: .month)
                        : calendar.component(.year, from: $0.date) == calendar.component(.year, from: displayedMonth)
                }
                if !monthBonuses.isEmpty {
                    Divider()
                    HStack {
                        Label("Bonuses / allowances", systemImage: "gift.fill")
                            .font(.subheadline)
                        Spacer()
                        Text("+" + MoneyFormatter.string(
                            monthBonuses.reduce(0) { $0 + $1.amount }, symbol: currencySymbol))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private func workplaceRow(_ place: Workplace) -> some View {
        let shifts: [Shift]
        if period == .month {
            shifts = monthShifts.filter { $0.workplace?.id == place.id }
        } else {
            shifts = allShifts.filter {
                $0.workplace?.id == place.id
                    && calendar.component(.year, from: $0.start) == calendar.component(.year, from: displayedMonth)
            }
        }
        var amount = shifts.reduce(0) { $0 + $1.pay }
        if place.payType == .monthly {
            amount += period == .month ? place.monthlyWage : place.monthlyWage * 12
        }
        if period == .month {
            amount += place.transportPerMonth - place.monthlyDeductionsTotal
        } else {
            amount += (place.transportPerMonth - place.monthlyDeductionsTotal) * 12
        }
        let hours = shifts.reduce(0) { $0 + $1.paidHours }
        let info = PaydayCalculator.nextPayday(for: place)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle().fill(place.color).frame(width: 10, height: 10)
                Text(place.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(MoneyFormatter.string(amount, symbol: currencySymbol))
                    .font(.subheadline.weight(.bold))
            }
            Text("\(shifts.count) shifts · \(MoneyFormatter.hours(hours)) · \(MoneyFormatter.string(place.baseAmount, symbol: currencySymbol))\(place.payType.suffix)")
                .font(.caption).foregroundStyle(.secondary)
            Text(PaydayCalculator.describe(info, symbol: currencySymbol))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var paydayCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: L.t("Upcoming paydays", "সামনের বেতনের দিন"), icon: "banknote")
                if workplaces.isEmpty {
                    Text("No workplaces yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(workplaces) { place in
                    let info = PaydayCalculator.nextPayday(for: place)
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(place.color.opacity(0.16))
                                .frame(width: 42, height: 42)
                            VStack(spacing: 0) {
                                Text(info.payday.formatted(.dateTime.month(.abbreviated)))
                                    .font(.system(size: 9, weight: .bold))
                                Text("\(calendar.component(.day, from: info.payday))")
                                    .font(.headline.weight(.bold))
                            }
                            .foregroundStyle(place.color)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.name).font(.subheadline.weight(.semibold))
                            Text(PaydayCalculator.describe(info, symbol: currencySymbol))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
        }
    }
}
