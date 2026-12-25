import WidgetKit
import SwiftUI

struct ArubaitoEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedSnapshot
}

struct ArubaitoProvider: TimelineProvider {
    func placeholder(in context: Context) -> ArubaitoEntry {
        ArubaitoEntry(date: Date(), snapshot: SharedSnapshot(
            monthPay: 86400, monthHours: 72, monthShiftCount: 14,
            currencySymbol: "¥",
            todayShiftText: "FamilyMart · Today 17:00–22:00",
            todayShiftColorHex: "#8FA6B8",
            nextShiftText: "FamilyMart · Tomorrow 17:00–22:00",
            nextShiftColorHex: "#8FA6B8",
            updatedAt: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (ArubaitoEntry) -> Void) {
        completion(ArubaitoEntry(date: Date(), snapshot: SharedStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ArubaitoEntry>) -> Void) {
        let entry = ArubaitoEntry(date: Date(), snapshot: SharedStore.load())
        // Refresh hourly; the app also rewrites the snapshot on every change.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ArubaitoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ArubaitoEntry

    private var snapshot: SharedSnapshot { entry.snapshot }

    private func money(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let number = formatter.string(from: NSNumber(value: amount.rounded())) ?? "\(Int(amount.rounded()))"
        return "\(snapshot.currencySymbol)\(number)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "briefcase.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)
                Text("ARUBAITO")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Text(money(snapshot.monthPay))
                .font(.system(size: family == .systemSmall ? 24 : 30, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("This month · \(snapshot.monthShiftCount) shifts")
                .font(.caption)
                .foregroundStyle(.secondary)

            if family != .systemSmall {
                Divider()
                shiftLine(title: "Today", text: snapshot.todayShiftText, hex: snapshot.todayShiftColorHex)
                shiftLine(title: "Next", text: snapshot.nextShiftText, hex: snapshot.nextShiftColorHex)
            } else if let today = snapshot.todayShiftText {
                Text(today)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func shiftLine(title: String, text: String?, hex: String?) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(hex.map { Color(hex: $0) } ?? Color.gray)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 38, alignment: .leading)
            Text(text ?? "No shift")
                .font(.caption)
                .foregroundStyle(text == nil ? .secondary : .primary)
                .lineLimit(1)
            Spacer()
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct ArubaitoWidget: Widget {
    let kind = "ArubaitoWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ArubaitoProvider()) { entry in
            ArubaitoWidgetView(entry: entry)
        }
        .configurationDisplayName("Arubaito")
        .description("This month's pay and your next shift.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct ArubaitoWidgetBundle: WidgetBundle {
    var body: some Widget {
        ArubaitoWidget()
    }
}
