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
/// Reserve for floating chrome only (tab bar, + button, headers) —
/// glass on every card was the main scroll/launch perf cost.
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
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DS.hairline, lineWidth: 0.5)
            )
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius))
    }
}

/// Flat white card used across the app (reference look): solid fill,
/// hairline border, NO glass and NO shadow — cheap to render in lists
/// and scroll views, unlike the previous glassEffect + shadow per card.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(DS.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(DS.hairline, lineWidth: 0.5)
            )
    }
}

/// Primary action: yellow pill, black bold label (reference look).
struct PrimaryPillButton: View {
    let title: String
    var icon: String? = nil
    var fullWidth: Bool = false
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.bold))
                }
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }
            .foregroundStyle(DS.accentInk)
            .padding(.horizontal, 22)
            .padding(.vertical, 13)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(Capsule().fill(DS.accent))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .disabled(!isEnabled)
    }
}

/// Empty state: pale-yellow circle icon, title, subtitle, optional
/// yellow pill action.
struct EmptyStateView: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(DS.todayFill)
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(DS.accentDark)
            }
            .frame(width: 64, height: 64)
            Text(title)
                .font(DSFont.section)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let buttonTitle, let action {
                PrimaryPillButton(title: buttonTitle, action: action)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
    }
}

/// White pill background for text fields / pickers on lavender sheets.
struct PillField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Capsule().fill(DS.cardBackground))
            .overlay(Capsule().stroke(DS.hairline, lineWidth: 0.5))
    }
}

extension View {
    func pillField() -> some View { modifier(PillField()) }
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
                .animation(.easeOut(duration: 0.25), value: progress)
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

/// Light haptic feedback for key interactions. Generators are reused
/// and prepared — creating one per tap adds latency and can drop the
/// feedback entirely.
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static let impactGenerator = UIImpactFeedbackGenerator(style: .light)

    static func selection() {
        selectionGenerator.prepare()
        selectionGenerator.selectionChanged()
    }
    static func success() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.success)
    }
    static func impact() {
        impactGenerator.prepare()
        impactGenerator.impactOccurred()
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
