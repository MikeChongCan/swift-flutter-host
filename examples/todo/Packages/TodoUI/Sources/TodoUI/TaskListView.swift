import Foundation
import SwiftUI
import TodoCore

struct TaskListView: View {
    let store: TodoStore
    let list: TodoList
    @State private var search = ""
    @State private var editing: TodoItem?

    var body: some View {
        let tasks = store.tasks(in: list.id, search: search)
        List {
            if let error = store.storageError {
                Text(error).foregroundStyle(.red)
            }
            ForEach(tasks) { task in
                HStack {
                    Button {
                        store.toggle(id: task.id)
                    } label: {
                        Image(systemName: task.isCompleted ? "checkmark.circle" : "circle")
                            .font(.title2)
                            .foregroundStyle(task.isCompleted ? Color.blue : Color.gray)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark complete")

                    Button { editing = task } label: {
                        TaskDetails(task: task, now: store.now)
                    }
                    .buttonStyle(.plain)
                }
                .moveDisabled(store.settings.sortOrder != .manual || !search.isEmpty)
            }
            .onDelete { offsets in
                for index in offsets { store.delete(id: tasks[index].id) }
            }
            .onMove { offsets, destination in
                store.move(in: list.id, from: offsets, to: destination)
            }
        }
        .overlay {
            if tasks.isEmpty && store.storageError == nil {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label("No Tasks", systemImage: "checklist")
                    } description: {
                        Text("Add a task to this list.")
                    } actions: {
                        Button("Add Task") { editing = TodoItem(listID: list.id) }
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle(list.name)
        .searchable(text: $search, prompt: "Search titles and notes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Task", systemImage: "plus") { editing = TodoItem(listID: list.id) }
            }
        }
        .sheet(item: $editing) { task in
            TaskEditorView(store: store, task: task)
        }
    }
}

private struct TaskDetails: View {
    let task: TodoItem
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.title)
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? Color.gray : Color.primary)
            if !task.notes.isEmpty {
                Text(task.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                if let due = task.dueDate {
                    Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .foregroundStyle(due < now && !task.isCompleted ? Color.red : Color.gray)
                }
                if task.priority != .normal {
                    Label(task.priority.rawValue.capitalized, systemImage: "flag")
                        .foregroundStyle(task.priority == .high ? Color.orange : Color.gray)
                }
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
