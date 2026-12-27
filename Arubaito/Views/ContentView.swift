import SwiftUI
import SwiftData

/// Root view with a custom floating pill tab bar (reference look):
/// white/translucent glass capsule, theme-accent pill on the selected tab.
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
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.duplicateCleanupVersion) private var duplicateCleanupVersion = 0
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage(SettingsKey.onboardingDone) private var onboardingDone = false
    @AppStorage(SettingsKey.language) private var language = "en"
    @ObservedObject private var deepLinkRouter = DeepLinkRouter.shared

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
    // Deep-link presentations (widgets / Control Center / quick actions).
    @State private var showingVoiceAdd = false
    @State private var showingAddShift = false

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
        .tint(themeStore.theme.tintColor)
        // Always light surfaces, even in system dark mode.
        .preferredColorScheme(.light)
        .fullScreenCover(isPresented: Binding(
            get: { !onboardingDone },
            set: { if !$0 { onboardingDone = true } }
        )) {
            OnboardingView()
        }
        // arubaito://voice-add — straight into listening.
        .sheet(isPresented: $showingVoiceAdd) {
            VoiceAddView(autoStart: true)
        }
        // arubaito://add-shift — add editor for today. The editor only
        // inserts on Save; presenting it creates no draft model object.
        .sheet(isPresented: $showingAddShift) {
            ShiftEditorView(initialDate: Date())
        }
        .onAppear { consumeDeepLink() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Rebuild auto reminders on every foreground, not
                // only when a Google key exists.
                let shifts = (try? modelContext.fetch(FetchDescriptor<Shift>())) ?? []
                let workplaces = (try? modelContext.fetch(FetchDescriptor<Workplace>())) ?? []
                ReminderManager.reschedule(shifts: shifts, workplaces: workplaces)
                refreshTransitPlans()
            }
        }
        .onChange(of: deepLinkRouter.pending) { _, _ in consumeDeepLink() }
        .onChange(of: onboardingDone) { _, _ in consumeDeepLink() }
    }

    /// Routes a pending deep link. While onboarding is up the link stays
    /// parked (a sheet under the cover would be lost) and is consumed
    /// when onboarding finishes.
    private func consumeDeepLink() {
        guard onboardingDone, let link = deepLinkRouter.pending else { return }
        _ = deepLinkRouter.consume()
        switch link {
        case .voiceAdd:
            select(.shift)
            showingVoiceAdd = true
        case .addShift:
            select(.shift)
            showingAddShift = true
        case .today:
            select(.shift)
        case .salary:
            select(.salary)
        }
    }

    private func select(_ tab: Tab) {
        visited.insert(tab)
        selected = tab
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
        // Keep work-day / leave-home / payday reminders in sync.
        let shifts = (try? modelContext.fetch(FetchDescriptor<Shift>())) ?? []
        let workplaces = (try? modelContext.fetch(FetchDescriptor<Workplace>())) ?? []
        ReminderManager.reschedule(shifts: shifts, workplaces: workplaces)
        refreshTransitPlans()
    }

    /// Real-time trains (Google Maps Directions, his own API key):
    /// refresh plans for the next 7 days on launch/foreground, then
    /// reschedule reminders + widget snapshot with exact times.
    /// No key / API error = silently keep travel-minutes fallback.
    private func refreshTransitPlans() {
        guard TransitService.hasKey else { return }
        Task { @MainActor in
            let shifts = (try? modelContext.fetch(
                FetchDescriptor<Shift>(sortBy: [SortDescriptor(\.start)]))) ?? []
            guard await TransitService.refreshUpcoming(shifts: shifts)
            else { return }
            let workplaces = (try? modelContext.fetch(
                FetchDescriptor<Workplace>())) ?? []
            ReminderManager.reschedule(shifts: shifts, workplaces: workplaces)
            SnapshotRefresher.refresh(in: modelContext)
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
