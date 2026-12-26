import SwiftUI
import TodoCore

struct SettingsView: View {
    @Bindable var store: TodoStore
    @Environment(\.dismiss) private var dismiss
    @State private var authorized: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section("Tasks") {
                    Toggle("Show completed tasks", isOn: $store.settings.showCompleted)
                    Picker("Sort by", selection: $store.settings.sortOrder) {
                        Text("Manual").tag(TodoSortOrder.manual)
                        Text("Due date").tag(TodoSortOrder.dueDate)
                        Text("Title").tag(TodoSortOrder.title)
                    }
                }
                Section("Reminders") {
                    if let allowed = authorized {
                        if allowed {
                            Label("Notifications allowed", systemImage: "checkmark.circle")
                        } else {
                            Button("Allow notifications") {
                                Task { authorized = await store.requestAuthorization() }
                            }
                            Text("If permission was denied, enable notifications in your device settings.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView()
                    }
                }
                if let error = store.storageError {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { authorized = await store.reminders.isAuthorized() }
        }
    }
}
