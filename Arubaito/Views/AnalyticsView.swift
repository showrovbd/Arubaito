import SwiftUI
import SwiftData
import Charts

struct AnalyticsView: View {
    @Query(sort: \Shift.start) private var allShifts: [Shift]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @State private var displayedMonth = Calendar.current.startOfMonth(for: Date())

    private var calendar: Calendar { .current }

    private var monthShifts: [Shift] {
        allShifts.filter { calendar.isDate($0.start, equalTo: displayedMonth, toGranularity: .month) }
    }

    private struct WorkplaceTotal: Identifiable {
        let id: UUID
        let name: String
        let color: Color
        let pay: Double
        let hours: Double
    }

    private var workplaceTotals: [WorkplaceTotal] {
        let grouped = Dictionary(grouping: monthShifts) { $0.workplace?.id }
        return grouped.compactMap { key, shifts in
            guard let place = shifts.first?.workplace else { return nil }
            return WorkplaceTotal(
                id: key ?? place.id,
                name: place.name,
                color: place.color,
                pay: shifts.reduce(0) { $0 + $1.pay },
                hours: shifts.reduce(0) { $0 + $1.paidHours }
            )
        }
        .sorted { $0.pay > $1.pay }
    }

    private struct MonthTotal: Identifiable {
        let id: Date
        let label: String
        let pay: Double
    }

    private var lastSixMonths: [MonthTotal] {
        (0..<6).reversed().compactMap { offset -> MonthTotal? in
            guard let month = calendar.date(byAdding: .month, value: -offset, to: displayedMonth) else { return nil }
            let start = calendar.startOfMonth(for: month)
            let pay = allShifts
                .filter { calendar.isDate($0.start, equalTo: start, toGranularity: .month) }
                .reduce(0) { $0 + $1.pay }
            return MonthTotal(id: start, label: start.formatted(.dateTime.month(.abbreviated)), pay: pay)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    monthPicker
                    summaryCard
                    incomeByWorkplaceCard
                    trendCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Analytics")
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
        withAnimation(.spring(duration: 0.4)) {
            if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
                displayedMonth = calendar.startOfMonth(for: next)
            }
        }
    }

    private var summaryCard: some View {
        Card {
            HStack(spacing: 12) {
                StatBlock(icon: "yensign.circle.fill",
                          value: MoneyFormatter.string(monthShifts.reduce(0) { $0 + $1.pay }, symbol: currencySymbol),
                          label: "Total pay", tint: .indigo)
                StatBlock(icon: "clock.fill",
                          value: MoneyFormatter.hours(monthShifts.reduce(0) { $0 + $1.paidHours }),
                          label: "Hours", tint: .teal)
                StatBlock(icon: "calendar.badge.clock",
                          value: "\(monthShifts.count)",
                          label: "Shifts", tint: .orange)
            }
        }
    }

    private var incomeByWorkplaceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Income by workplace")
                    .font(.headline)
                if workplaceTotals.isEmpty {
                    Text("No shifts this month yet.")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                } else {
                    Chart(workplaceTotals) { total in
                        BarMark(
                            x: .value("Pay", total.pay),
                            y: .value("Workplace", total.name)
                        )
                        .foregroundStyle(total.color)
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
                Text("Last 6 months")
                    .font(.headline)
                Chart(lastSixMonths) { month in
                    BarMark(
                        x: .value("Month", month.label),
                        y: .value("Pay", month.pay)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [.indigo, .purple.opacity(0.7)],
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
}
