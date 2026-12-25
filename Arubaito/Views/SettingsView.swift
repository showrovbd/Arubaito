import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.weekStartDay) private var weekStartDay = 2
    @AppStorage(SettingsKey.currencySymbol) private var currencySymbol = "¥"
    @AppStorage(SettingsKey.showTimeOnCalendar) private var showTimeOnCalendar = true
    @AppStorage(SettingsKey.studentGuardEnabled) private var studentGuardEnabled = true
    @AppStorage(SettingsKey.weeklyLimitHours) private var weeklyLimitHours = 28.0
    @AppStorage(SettingsKey.breakModeEnabled) private var breakModeEnabled = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Calendar") {
                    Picker("Week starts on", selection: $weekStartDay) {
                        Text("Sunday").tag(1)
                        Text("Monday").tag(2)
                    }
                    Toggle("Show shift time on calendar", isOn: $showTimeOnCalendar)
                    Picker("Currency symbol", selection: $currencySymbol) {
                        Text("¥ Yen").tag("¥")
                        Text("$ Dollar").tag("$")
                        Text("€ Euro").tag("€")
                        Text("৳ Taka").tag("৳")
                    }
                }

                Section {
                    Toggle("Student hours guard", isOn: $studentGuardEnabled)
                    if studentGuardEnabled {
                        Stepper("Weekly limit: \(Int(weeklyLimitHours))h",
                                value: $weeklyLimitHours, in: 1...60, step: 1)
                        Toggle("Break mode (40h limit)", isOn: $breakModeEnabled)
                    }
                } header: {
                    Text("Visa hours")
                } footer: {
                    Text("International students in Japan may generally work up to 28 hours per week while school is in session, and up to 40 hours per week during long school breaks. This is a reminder only — always check your own visa conditions.")
                }

                Section("About") {
                    LabeledContent("App", value: "Arubaito")
                    LabeledContent("Version", value: "1.0")
                    Text("Track shifts, calculate pay with Japan's +25% night premium, and stay inside your student work-hour limit.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }
}
