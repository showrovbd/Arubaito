import SwiftUI

/// Soft card used across the app.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
            )
    }
}

/// Small stat block: icon, value, label.
struct StatBlock: View {
    let icon: String
    let value: String
    let label: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Circular progress ring for the weekly student-hours guard.
struct ProgressRing: View {
    let progress: Double // 0...1+
    let tint: Color
    var lineWidth: CGFloat = 9

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(progress, 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.6), value: progress)
        }
    }
}

/// Coloured dot + name used for workplaces.
struct WorkplaceLabel: View {
    let workplace: Workplace?
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(workplace?.color ?? Color.gray)
                .frame(width: 10, height: 10)
            Text(workplace?.name ?? "No workplace")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
    }
}

extension Date {
    var timeText: String {
        formatted(date: .omitted, time: .shortened)
    }
    var dayText: String {
        formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// Light haptic feedback for key interactions.
enum Haptics {
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func impact() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

/// Section header with icon, used across Salary / Analytics / Settings.
struct SectionTitle: View {
    let title: String
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
            }
            Text(title).font(.headline)
            Spacer()
        }
    }
}
