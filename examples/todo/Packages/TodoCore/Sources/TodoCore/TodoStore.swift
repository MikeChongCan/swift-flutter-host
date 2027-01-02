import Foundation
import LocalData
import Observation

@MainActor
@Observable
public final class TodoStore {
    private enum Storage {
        case memory(InMemoryTodoStorage)
        case sqlite(SQLiteTodoStorage)
    }

    private var storage: Storage?
    @ObservationIgnored private var pending: Task<Void, Never>?
    public private(set) var isLoading = false
    public var database: Database? {
        if case let .sqlite(store) = storage { return store.database }
        return nil
    }

    public let reminders: any ReminderScheduling
    private let clock: () -> Date
    private var snapshot = TodoSnapshot(lists: [TodoList(name: "Inbox")])
    public private(set) var storageError: String?

    public var lists: [TodoList] { snapshot.lists }
    public var items: [TodoItem] { snapshot.items }
    public var now: Date { clock() }
    public var settings: TodoSettings {
        get { snapshot.settings }
        set {
            var next = snapshot
            next.settings = newValue
            commit(next)
        }
    }

    public init(
        storage: InMemoryTodoStorage,
        reminders: any ReminderScheduling,
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = .memory(storage)
        self.reminders = reminders
        self.clock = now
        if let saved = storage.snapshot { snapshot = saved }
    }

    public init(directory: URL, reminders: any ReminderScheduling) {
        self.reminders = reminders
        clock = Date.init
        isLoading = true
        pending = Task {
            do {
                let (store, saved) = try await SQLiteTodoStorage.open(in: directory)
                storage = .sqlite(store)
                snapshot = saved
                storageError = store.warning
            } catch {
                storageError = "Could not open or back up your tasks. Saving is disabled."
            }
            isLoading = false
            pending = nil
        }
    }

    /// Wait for opening or for all edits accepted during the current write.
    public func flush() async {
        await pending?.value
    }

    private func commit(_ next: TodoSnapshot) {
        guard let storage, next != snapshot else { return }
        let previous = snapshot
        snapshot = next
        switch storage {
        case .memory(let store):
            store.save(next)
            reconcileReminders(from: previous, to: next)
        case .sqlite(let store):
            if pending == nil {
                pending = Task { await drain(store, from: previous) }
            }
        }
    }

    // Only this task writes. New edits build on the displayed snapshot while a write
    // is suspended. Diff against the last successful transaction, even after a failure.
    private func drain(_ store: SQLiteTodoStorage, from saved: TodoSnapshot) async {
        var persisted = saved
        defer { pending = nil }
        while persisted != snapshot {
            let next = snapshot
            do {
                try await store.save(next, after: persisted)
                reconcileReminders(from: persisted, to: next)
                persisted = next
                storageError = store.warning
            } catch {
                storageError = "Could not save your changes. Please try again."
                if snapshot == next { snapshot = persisted }
            }
        }
    }

    private func reconcileReminders(from previous: TodoSnapshot, to next: TodoSnapshot) {
        var old = Dictionary(uniqueKeysWithValues: previous.items.map { ($0.id, $0) })
        for item in next.items {
            if old.removeValue(forKey: item.id) != item { updateReminder(for: item) }
        }
        for id in old.keys { reminders.cancel(id: id) }
    }

    public func addList(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var next = snapshot
        next.lists.append(TodoList(name: name))
        commit(next)
    }

    public func deleteList(id: UUID) {
        var next = snapshot
        next.lists.removeAll { $0.id == id }
        next.items.removeAll { $0.listID == id }
        commit(next)
    }

    public func save(_ item: TodoItem) {
        var item = item
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.title.isEmpty, lists.contains(where: { $0.id == item.listID }) else { return }
        var next = snapshot
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            next.items[index] = item
        } else {
            next.items.append(item)
        }
        commit(next)
    }

    public func delete(id: UUID) {
        var next = snapshot
        next.items.removeAll { $0.id == id }
        commit(next)
    }

    public func toggle(id: UUID) {
        guard var item = items.first(where: { $0.id == id }) else { return }
        item.isCompleted.toggle()
        save(item)
    }

    public func openCount(in listID: UUID) -> Int {
        items.filter { $0.listID == listID && !$0.isCompleted }.count
    }

    public func tasks(in listID: UUID, search: String = "") -> [TodoItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = items.filter { item in
            item.listID == listID && (settings.showCompleted || !item.isCompleted)
                && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
                    || item.notes.localizedCaseInsensitiveContains(query))
        }
        switch settings.sortOrder {
        case .manual:
            return matches
        case .dueDate:
            return matches.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        case .title:
            return matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    public func move(in listID: UUID, from offsets: IndexSet, to destination: Int) {
        guard settings.sortOrder == .manual, let last = offsets.last else { return }
        // Only replace visible slots, leaving hidden tasks and other lists in place.
        let slots = items.indices.filter {
            items[$0].listID == listID && (settings.showCompleted || !items[$0].isCompleted)
        }
        guard last < slots.count, (0...slots.count).contains(destination) else { return }
        let visible = slots.map { items[$0] }
        let moving = offsets.map { visible[$0] }
        var reordered = visible.indices.filter { !offsets.contains($0) }.map { visible[$0] }
        let insertion = destination - offsets.count(in: 0..<destination)
        reordered.insert(contentsOf: moving, at: insertion)
        var next = snapshot
        for (slot, item) in zip(slots, reordered) { next.items[slot] = item }
        commit(next)
    }

    public func requestAuthorization() async -> Bool {
        guard await reminders.requestAuthorization() else { return false }
        await flush()
        for item in items { updateReminder(for: item) }
        return true
    }

    private func updateReminder(for item: TodoItem) {
        if !item.isCompleted, let due = item.dueDate, due > now {
            reminders.schedule(item)
        } else {
            reminders.cancel(id: item.id)
        }
    }
}
