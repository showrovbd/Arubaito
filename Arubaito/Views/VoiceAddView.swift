import SwiftData
import SwiftUI

/// Bangla voice + AI text quick-add.
///
/// Speak ("কাল বিকাল ৫টা থেকে ১০টা কনবিনি") or type ("tomorrow 17-22"),
/// the shared `ShiftParser` turns it into plain values, and an
/// editable confirm card is shown before anything is inserted —
/// voice errors are caught there, never silently saved. The pay
/// preview uses the pure `WageCalculator.shiftPay(start:…)`; no draft
/// `Shift` is ever built for previewing (linking one to a managed
/// `Workplace` auto-inserts it — see ShiftEditorView).
///
/// `autoStart` is for the deep link / Control Center entry: present
/// with `VoiceAddView(autoStart: true)` and listening begins at once.
/// `initialText` is the text quick-add entry: it parses straight to
/// the confirm card. `initialDay` is the day assumed when the phrase
/// mentions no date (e.g. the calendar day Quick Add was opened for).
struct VoiceAddView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Workplace.createdAt) private var workplaces: [Workplace]
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"

    private let autoStart: Bool
    private let initialText: String
    private let initialDay: Date?

    @StateObject private var recognizer = VoiceRecognizer()

    private enum Phase { case input, confirm }
    @State private var phase: Phase = .input
    @State private var text = ""
    @State private var parsed: ParsedShift?
    @State private var match: WorkplaceMatch = .none

    // Editable confirm-card fields, seeded from the parse.
    @State private var day = Date()
    @State private var startTime = Date()
    @State private var endTime = Date()
    @State private var breakMinutes = 0
    @State private var selectedWorkplace: Workplace?

    @State private var duplicateExists = false
    @State private var showingDuplicateAlert = false
    @State private var saveError: String?
    @State private var didAdd = false
    @State private var didAutoStart = false
    @FocusState private var textFieldFocused: Bool

    init(autoStart: Bool = false, initialText: String = "",
         initialDay: Date? = nil) {
        self.autoStart = autoStart
        self.initialText = initialText
        self.initialDay = initialDay
    }

    /// Example phrases shown as tappable chips (also used by the
    /// text quick-add entry in QuickAddView).
    static let exampleChips = [
        "কাল বিকাল ৫টা থেকে ১০টা কনবিনি",
        "tomorrow 17-22",
        "আজ রাত ১০টা থেকে ২টা",
        "kal 5-10 break 30"
    ]

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .input:
                    Group {
                        micSection
                        textSection.refRows()
                    }
                case .confirm:
                    Group {
                        heardSection.refRows()
                        scheduleSection.refRows()
                        workplaceSection.refRows()
                        previewSection.refRows()
                        actionSection.refRows()
                    }
                }
            }
            .refPage()
            .presentationBackground(DS.pageBackground)
            .navigationTitle(L.t("Voice Add", "ভয়েসে যোগ করো"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RefCloseButton(label: L.t("Cancel", "বাতিল")) {
                        recognizer.cancel()
                        dismiss()
                    }
                }
            }
            .alert(L.t("Already added?", "আগেই যোগ করা আছে?"),
                   isPresented: $showingDuplicateAlert) {
                Button(L.t("OK", "ঠিক আছে"), role: .cancel) {}
            } message: {
                Text(L.t("A shift with the same start, end and workplace already exists, so this was not added again.",
                         "একই সময় আর একই কাজের জায়গার শিফট আগেই আছে, তাই আবার যোগ করা হয়নি।"))
            }
            .alert(L.t("Could not save", "সেভ করা গেল না"),
                   isPresented: Binding(get: { saveError != nil },
                                        set: { if !$0 { saveError = nil } })) {
                Button(L.t("OK", "ঠিক আছে"), role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .onAppear {
                if phase == .input, !initialText.isEmpty {
                    text = initialText
                    parseAndConfirm(initialText)
                }
            }
            .task {
                guard autoStart, !didAutoStart, initialText.isEmpty else { return }
                didAutoStart = true
                startListening()
            }
            .onChange(of: recognizer.state) { oldState, newState in
                // Listening ended (silence, tap, cap) with something
                // heard → straight to the confirm card.
                guard oldState == .listening, newState == .idle,
                      phase == .input else { return }
                let heard = recognizer.transcript
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !heard.isEmpty else { return }
                text = heard
                parseAndConfirm(heard)
            }
            .onDisappear { recognizer.cancel() }
        }
    }

    // MARK: Input phase

    @ViewBuilder
    private var micSection: some View {
        Section {
            VStack(spacing: 14) {
                Button {
                    if recognizer.isListening {
                        recognizer.stop()
                    } else {
                        startListening()
                    }
                } label: {
                    ZStack {
                        if recognizer.isListening {
                            Circle()
                                .stroke(DS.accent.opacity(0.55), lineWidth: 3)
                                .frame(width: 116, height: 116)
                                .scaleEffect(1.12)
                                .opacity(0.7)
                                .animation(.easeInOut(duration: 0.9)
                                    .repeatForever(autoreverses: true),
                                           value: recognizer.isListening)
                        }
                        Circle()
                            .fill(DS.accent)
                            .frame(width: 96, height: 96)
                        Image(systemName: recognizer.isListening
                              ? "stop.fill" : "mic.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(DS.accentInk)
                            .symbolEffect(.pulse, isActive: recognizer.isListening)
                    }
                    .frame(width: 128, height: 128)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recognizer.isListening
                    ? L.t("Stop listening", "শোনা বন্ধ করো")
                    : L.t("Voice add — tap and speak", "ভয়েসে যোগ — ট্যাপ করে বলো"))

                Text(micStatusText)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)

                if !recognizer.transcript.isEmpty {
                    Text(recognizer.transcript)
                        .font(DSFont.section)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14)
                            .fill(DS.cardBackground))
                }

                if recognizer.isListening,
                   !recognizer.localeIdentifier.isEmpty,
                   !recognizer.localeIdentifier.hasPrefix("bn") {
                    Label(L.t("Bangla voice is unavailable on this device — listening in English.",
                              "এই ফোনে বাংলা ভয়েস নেই — ইংরেজিতে শুনছি।"),
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private var micStatusText: String {
        switch recognizer.state {
        case .idle:
            return L.t("Tap and say your shift — Bangla works",
                       "ট্যাপ করে শিফটটা বলো — বাংলায় বললেই হবে")
        case .requestingPermission:
            return L.t("Asking for microphone permission…",
                       "মাইক্রোফোনের অনুমতি চাইছি…")
        case .listening:
            return L.t("Listening… tap to stop", "শুনছি… থামাতে ট্যাপ করো")
        case .error(let message), .unavailable(let message):
            return message
        }
    }

    @ViewBuilder
    private var textSection: some View {
        Section(L.t("Or type it", "অথবা লিখে দাও")) {
            TextField(L.t("e.g. কাল বিকাল ৫টা থেকে ১০টা কনবিনি",
                          "যেমন: কাল বিকাল ৫টা থেকে ১০টা কনবিনি"),
                      text: $text)
                .focused($textFieldFocused)
                .submitLabel(.done)
                .onSubmit { submitText() }
            Button {
                submitText()
            } label: {
                Label(L.t("Check shift", "শিফটটা দেখো"),
                      systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(DS.accentInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(DS.accent))
            }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.exampleChips, id: \.self) { chip in
                        Button(chip) {
                            text = chip
                            parseAndConfirm(chip)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.accentDark)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(DS.accentPale))
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: Confirm phase

    @ViewBuilder
    private var heardSection: some View {
        if let parsed {
            Section(L.t("Heard", "যা শুনলাম")) {
                Text("“\(parsed.rawText)”")
                    .font(.subheadline.weight(.semibold))
                ForEach(Array(parsed.issues.enumerated()), id: \.offset) { _, issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(DS.warning)
                }
                if duplicateExists {
                    Label(L.t("Same shift already exists — change something or cancel.",
                              "একই শিফট আগেই আছে — কিছু বদলাও বা বাতিল করো।"),
                          systemImage: "doc.on.doc.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.danger)
                }
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        Section(L.t("Schedule", "সময়সূচি")) {
            DatePicker(L.t("Date", "তারিখ"), selection: $day,
                       displayedComponents: .date)
            DatePicker(L.t("Start", "শুরু"), selection: $startTime,
                       displayedComponents: .hourAndMinute)
            DatePicker(L.t("End", "শেষ"), selection: $endTime,
                       displayedComponents: .hourAndMinute)
            if isOvernight {
                Label(L.t("Overnight — ends the next day",
                          "রাতের শিফট — পরের দিন শেষ"),
                      systemImage: "moon.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Stepper(L.t("Break: \(breakMinutes) min",
                        "ব্রেক: \(breakMinutes) মিনিট"),
                    value: $breakMinutes, in: 0...240, step: 5)
        }
        .onChange(of: day) { _, _ in refreshDuplicate() }
        .onChange(of: startTime) { _, _ in refreshDuplicate() }
        .onChange(of: endTime) { _, _ in refreshDuplicate() }
    }

    @ViewBuilder
    private var workplaceSection: some View {
        Section(L.t("Workplace", "কাজের জায়গা")) {
            Picker(L.t("Workplace", "কাজের জায়গা"),
                   selection: $selectedWorkplace) {
                Text(L.t("None", "নেই")).tag(Workplace?.none)
                ForEach(workplaces) { place in
                    HStack {
                        Circle().fill(place.color).frame(width: 10, height: 10)
                        Text(place.name)
                    }
                    .tag(Workplace?.some(place))
                }
            }
            .onChange(of: selectedWorkplace?.id) { _, _ in refreshDuplicate() }

            if workplaces.isEmpty {
                Label(L.t("No workplaces yet — this will be added without one.",
                          "এখনো কোনো কাজের জায়গা নেই — ছাড়াই যোগ হবে।"),
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if match.isAmbiguous {
                Label(L.t("That name could match more than one workplace — check the pick above.",
                          "নামটা একাধিক জায়গার সঙ্গে মিলতে পারে — উপরের বাছাইটা দেখে নাও।"),
                      systemImage: "questionmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.warning)
            } else if case .none = match, let guess = parsed?.workplaceNameGuess {
                Label(L.t("Heard “\(guess)” but it doesn't match a saved workplace — pick one above.",
                          "“\(guess)” শুনলাম, কিন্তু সেভ করা কোনো জায়গার সঙ্গে মিলল না — উপরে বেছে নাও।"),
                      systemImage: "questionmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.warning)
            } else if case .matched = match, let guess = parsed?.workplaceNameGuess,
                      workplaces.count > 1 {
                Label(L.t("Matched “\(guess)” to the workplace above.",
                          "“\(guess)” উপরের জায়গাটার সঙ্গে মেলানো হয়েছে।"),
                      systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("Paid time", "বেতনের সময়"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(MoneyFormatter.hours(paidHours)).font(.headline)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L.t("Pay", "বেতন"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let previewPay {
                        Text(MoneyFormatter.string(previewPay, symbol: currencySymbol))
                            .font(DSFont.heading).monospacedDigit()
                            .foregroundStyle(DS.accentInk)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Capsule().fill(DS.accent))
                    } else {
                        Text("—").font(DSFont.heading)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let selectedWorkplace, selectedWorkplace.payType == .monthly {
                Label(L.t("Monthly salary is counted once per month in Salary totals.",
                          "মাসের বেতন Salary-তে মাসে একবারই ধরা হয়।"),
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        Section {
            Button {
                addShift()
            } label: {
                Label(L.t("Add shift", "শিফট যোগ করো"),
                      systemImage: "checkmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(DS.accentInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Capsule().fill(
                        DS.accent.opacity(didAdd || duplicateExists ? 0.45 : 1)))
            }
            .buttonStyle(.plain)
            .disabled(didAdd)

            Button {
                phase = .input
                parsed = nil
                duplicateExists = false
            } label: {
                Label(L.t("Try again", "আবার চেষ্টা করো"),
                      systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Derived confirm values (pure, no model creation)

    private func combine(day: Date, time: Date) -> Date {
        let cal = Calendar.current
        return cal.date(bySettingHour: cal.component(.hour, from: time),
                        minute: cal.component(.minute, from: time),
                        second: 0, of: day) ?? day
    }

    private var confirmStart: Date { combine(day: day, time: startTime) }

    private var confirmEnd: Date {
        let sameDay = combine(day: day, time: endTime)
        guard sameDay <= confirmStart else { return sameDay }
        return Calendar.current.date(byAdding: .day, value: 1, to: sameDay)
            ?? sameDay
    }

    private var isOvernight: Bool {
        !Calendar.current.isDate(confirmStart, inSameDayAs: confirmEnd)
    }

    private var paidHours: Double {
        Double(max(0, Int(confirmEnd.timeIntervalSince(confirmStart) / 60)
                   - breakMinutes)) / 60
    }

    /// Pure preview — never builds a draft `Shift`.
    private var previewPay: Double? {
        guard let selectedWorkplace else { return nil }
        return WageCalculator.shiftPay(start: confirmStart, end: confirmEnd,
                                       breakMinutes: breakMinutes,
                                       isPaidLeave: false,
                                       workplace: selectedWorkplace)
    }

    // MARK: Actions

    private func startListening() {
        textFieldFocused = false
        recognizer.start(contextualStrings: workplaces.map(\.name))
    }

    private func submitText() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        textFieldFocused = false
        parseAndConfirm(trimmed)
    }

    private func parseAndConfirm(_ phrase: String) {
        let result = ShiftParser.parse(phrase, defaultDay: initialDay)
        parsed = result
        match = ShiftParser.matchWorkplace(guess: result.workplaceNameGuess,
                                           in: workplaces)
        selectedWorkplace = match.preselected
        day = result.date
        startTime = result.start
        endTime = result.end
        breakMinutes = result.breakMinutes
        phase = .confirm
        refreshDuplicate()
    }

    /// Exact same start + end + workplace already saved?
    /// Fetched on demand (confirm/edit/add), never per render.
    private func refreshDuplicate() {
        let start = confirmStart
        let end = confirmEnd
        let descriptor = FetchDescriptor<Shift>(
            predicate: #Predicate { $0.start == start && $0.end == end })
        let existing = (try? modelContext.fetch(descriptor)) ?? []
        duplicateExists = existing.contains {
            $0.workplace?.id == selectedWorkplace?.id
        }
    }

    private func addShift() {
        // One-shot: repeated taps must not insert a shift per tap.
        guard !didAdd else { return }
        refreshDuplicate()
        if duplicateExists {
            showingDuplicateAlert = true
            return
        }
        didAdd = true
        let shift = Shift(start: confirmStart, end: confirmEnd,
                          breakMinutes: breakMinutes,
                          workplace: selectedWorkplace)
        modelContext.insert(shift)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(shift)
            didAdd = false
            saveError = L.t("The shift could not be saved. Try again.",
                            "শিফটটা সেভ করা গেল না। আবার চেষ্টা করো।")
            return
        }
        Haptics.success()
        dismiss()
    }
}
