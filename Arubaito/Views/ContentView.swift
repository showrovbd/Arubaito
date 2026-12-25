import SwiftUI
import SwiftData

/// Root view with a custom floating pill tab bar (reference look):
/// white/translucent glass capsule, yellow pill on the selected tab.
///
/// Perf notes:
/// - Tabs are lazy: a tab's view (and its @Query + computations) is only
///   created after first selection, then kept alive. Launch builds just
///   the Shift tab instead of all four.
/// - No @Query here and no notification reschedule on appear (that used
///   to fetch every shift/workplace at launch). Rescheduling happens in
///   Settings when the toggles change.
struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.duplicateCleanupVersion) private var duplicateCleanupVersion = 0
    @AppStorage(SettingsKey.theme) private var themeRaw = AppTheme.sunshine.rawValue
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @AppStorage(SettingsKey.language) private var language = "en"

    private enum Tab: Int, CaseIterable {
        case shift, salary, analytics, menu

        var title: String {
            switch self {
            case .shift: return L.t("Shift", "শিফট")
            case .salary: return L.t("Salary", "বেতন")
            case .analytics: return L.t("Analytics", "হিসাব")
            case .menu: return L.t("Menu", "মেনু")
            }
        }

        func icon(selected: Bool) -> String {
            switch self {
            case .shift: return "calendar"
            case .salary: return selected ? "yensign.circle.fill" : "yensign.circle"
            case .analytics: return selected ? "chart.bar.fill" : "chart.bar"
            case .menu: return "line.3.horizontal"
            }
        }
    }

    @State private var selected: Tab = .shift
    @State private var visited: Set<Tab> = [.shift]

    var body: some View {
        ZStack {
            DS.pageBackground.ignoresSafeArea()
            tabContent(.shift) { CalendarView() }
            tabContent(.salary) { SalaryView() }
            tabContent(.analytics) { AnalyticsView() }
            tabContent(.menu) { SettingsView() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar
        }
        .task { runDuplicateCleanupIfNeeded() }
        .id(language)
        .tint(AppTheme.current(themeRaw).tintColor)
        .fullScreenCover(isPresented: Binding(
            get: { !onboardingDone },
            set: { if !$0 { onboardingDone = true } }
        )) {
            OnboardingView()
        }
    }

    /// Duplicate cleanup (v2): earlier builds auto-inserted duplicate
    /// shifts live (draft preview model linked to a workplace), so this
    /// now runs on EVERY launch — a cheap single pass that only writes
    /// when duplicates actually exist — until the store stays clean.
    /// The version flag records that the v2 sweep has completed once.
    private func runDuplicateCleanupIfNeeded() {
        do {
            try ShiftDuplicateCleanup.removeDuplicates(in: modelContext)
            if duplicateCleanupVersion < 2 { duplicateCleanupVersion = 2 }
        } catch {
            // Leave the version unset so it retries on next launch.
        }
    }

    /// Builds the tab only after its first visit; afterwards it stays in
    /// the hierarchy (state/navigation preserved) but hidden.
    @ViewBuilder
    private func tabContent<Content: View>(
        _ tab: Tab, @ViewBuilder content: () -> Content
    ) -> some View {
        if visited.contains(tab) {
            content()
                .opacity(selected == tab ? 1 : 0)
                .allowsHitTesting(selected == tab)
                .accessibilityHidden(selected != tab)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { tab in
                tabButton(tab)
            }
        }
        .padding(6)
        .glassSurface(cornerRadius: 34)
        .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func tabButton(_ tab: Tab) -> some View {
        let isSelected = selected == tab
        return Button {
            guard selected != tab else { return }
            Haptics.selection()
            visited.insert(tab)
            withAnimation(.easeOut(duration: 0.2)) {
                selected = tab
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.icon(selected: isSelected))
                    .font(.system(size: 20, weight: .semibold))
                Text(tab.title)
                    .font(.system(size: 11,
                                  weight: isSelected ? .bold : .medium,
                                  design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? DS.accentInk : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(isSelected ? DS.accent : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
