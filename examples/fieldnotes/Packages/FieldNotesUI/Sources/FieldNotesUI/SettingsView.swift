import FieldNotesCore
import SwiftUI

struct SettingsView: View {
    @Bindable var store: FieldNotesStore
    @State private var question: Question?

    private enum Question: Identifiable {
        case samples, erase
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(localized("Look")) {
                    Picker(localized("Appearance"), selection: $store.preferences.appearance) {
                        ForEach(Appearance.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker(localized("Units"), selection: $store.preferences.units) {
                        ForEach(UnitSystem.allCases) { Text($0.name).tag($0) }
                    }
                }
                ReminderSection(store: store)
                Section(localized("Journal")) {
                    NavigationLink {
                        TagsView(store: store)
                    } label: {
                        Label(localized("Tags"), systemImage: "tag").badge(store.tags.count)
                    }
                    NavigationLink {
                        ExportView(store: store)
                    } label: {
                        Label(localized("Export"), systemImage: "square.and.arrow.up")
                    }
                }
                Section {
                    Button(store.isDemo ? localized("Reset the demo") : localized("Load sample entries")) { question = .samples }
                    Button(localized("Erase the journal"), role: .destructive) { question = .erase }
                } footer: {
                    Text(store.isDemo
                        ? localized("This is the demo. It forgets everything when the app closes.")
                        : localized("Your journal stays on this device. Nothing is sent anywhere."))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(localized("Settings"))
            .alert(title, isPresented: isAsking, presenting: question) { question in
                Button(question == .samples ? localized("Replace") : localized("Erase"), role: .destructive) {
                    Task {
                        switch question {
                        case .samples: await store.loadSamples()
                        case .erase: await store.eraseJournal()
                        }
                    }
                }
                Button(localized("Cancel"), role: .cancel) {}
            } message: { _ in
                Text(localized("All entries, photos and tags are deleted. You cannot undo this."))
            }
        }
    }

    private var title: String {
        question == .samples ? localized("Replace the journal with samples?") : localized("Erase the journal?")
    }

    private var isAsking: Binding<Bool> {
        Binding { question != nil } set: { if !$0 { question = nil } }
    }
}

private struct ReminderSection: View {
    let store: FieldNotesStore
    @State private var isChanging = false
    @Environment(\.locale) private var locale

    private var schedule: ReminderSchedule { store.preferences.reminder }

    var body: some View {
        Section {
            Toggle(localized("Remind me to write"), isOn: binding(\.isEnabled))
                .disabled(isChanging)
            if schedule.isEnabled {
                Picker(localized("Repeat"), selection: binding(\.frequency)) {
                    ForEach(ReminderSchedule.Frequency.allCases) { Text($0.name).tag($0) }
                }
                if schedule.frequency == .weekly {
                    Picker(localized("Day"), selection: binding(\.weekday)) {
                        ForEach(weekdays, id: \.number) { Text($0.name).tag($0.number) }
                    }
                }
                DatePicker(localized("Time of day"), selection: time, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text(localized("Reminder"))
        } footer: {
            if store.reminderPermission == .denied {
                Text(localized("Notifications are off for this app. Allow them in the settings of your device."))
            } else if schedule.isEnabled, let next = schedule.nextDate(after: store.now, calendar: store.calendar) {
                Text(localized("Next: \(next.dayAndTimeText(locale))"))
            }
        }
        .task { await store.loadReminderPermission() }
    }

    /// Every change goes through the store, which talks to the system first.
    private func binding<Value>(_ path: WritableKeyPath<ReminderSchedule, Value>) -> Binding<Value> {
        Binding {
            schedule[keyPath: path]
        } set: { value in
            var changed = schedule
            changed[keyPath: path] = value
            apply(changed)
        }
    }

    private var time: Binding<Date> {
        Binding {
            schedule.timeOfDay(on: store.now, calendar: store.calendar)
        } set: { date in
            var changed = schedule
            changed.setTimeOfDay(date, calendar: store.calendar)
            apply(changed)
        }
    }

    private func apply(_ schedule: ReminderSchedule) {
        isChanging = true
        let change = store.setReminder(schedule)
        Task {
            await change.value
            isChanging = false
        }
    }

    /// The days in the order of the user's calendar.
    private var weekdays: [(number: Int, name: String)] {
        var calendar = store.calendar
        calendar.locale = locale
        let names = calendar.standaloneWeekdaySymbols
        return names.indices.map { offset in
            let index = (calendar.firstWeekday - 1 + offset) % names.count
            return (index + 1, names[index])
        }
    }
}
