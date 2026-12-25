import SwiftUI

/// Type system: SF Pro Rounded for headings/figures (friendly, matches
/// Liquid Glass), SF Pro for body, monospaced digits for money/time.
/// Bengali falls back to the system Bengali font automatically.
enum DSFont {
    static let largeTitle = Font.system(size: 30, weight: .bold, design: .rounded)
    static let title = Font.system(size: 24, weight: .bold, design: .rounded)
    static let figure = Font.system(size: 34, weight: .bold, design: .rounded)
    static let heading = Font.system(size: 20, weight: .bold, design: .rounded)
    static let section = Font.system(size: 17, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 16)
    static let caption = Font.system(size: 12)
}

/// Liquid Glass surface: real `.glassEffect` on iOS 26 (when built with
/// Xcode 26+), translucent material fallback on earlier systems.
struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 20
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.glassEffect(.regular,
                                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }
    private func fallback(_ content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.35))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.5), lineWidth: 0.75)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DS.hairline, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.04), radius: 12, y: 4)
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius))
    }
}

/// Light glass card used across the app.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: 20)
    }
}

/// Small stat block: icon, value, label.
struct StatBlock: View {
    let icon: String
    let value: String
    let label: String
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(DSFont.heading).monospacedDigit()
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
                .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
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
                    .foregroundStyle(.secondary)
            }
            Text(title).font(DSFont.section)
            Spacer()
        }
    }
}
