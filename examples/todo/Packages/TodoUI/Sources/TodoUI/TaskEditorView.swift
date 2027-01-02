import Foundation
import SwiftUI
import TodoCore

struct TaskEditorView: View {
    let store: TodoStore
    private let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var draft: TodoItem
    @State private var hasDueDate: Bool
    @State private var dueDate: Date

    init(store: TodoStore, task: TodoItem) {
        self.store = store
        isNew = !store.items.contains { $0.id == task.id }
        _draft = State(initialValue: task)
        _hasDueDate = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: task.dueDate ?? store.now.addingTimeInterval(3600))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Picker("List", selection: $draft.listID) {
                        ForEach(store.lists) { list in
                            Text(list.name).tag(list.id)
                        }
                    }
                    Picker("Priority", selection: $draft.priority) {
                        ForEach(TodoPriority.allCases, id: \.self) { priority in
                            Text(priority.rawValue.capitalized).tag(priority)
                        }
                    }
                }
                Section {
                    Toggle("Due date", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("Due", selection: $dueDate)
                    }
                } footer: {
                    Text("Allow notifications in Settings to receive a reminder when a task is due.")
                }
                if let error = store.storageError {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle(isNew ? "New Task" : "Edit Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        var item = draft
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.dueDate = hasDueDate ? dueDate : nil
        store.save(item)
        saving = true
        Task {
            await store.flush()
            saving = false
            guard store.items.contains(item) else { return }
            dismiss()
            if !item.isCompleted, let due = item.dueDate, due > store.now,
               !(await store.reminders.isAuthorized()) {
                _ = await store.requestAuthorization()
            }
        }
    }
}
