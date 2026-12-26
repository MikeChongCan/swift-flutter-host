import Foundation
import Observation

@MainActor
@Observable
public final class TodoStore {
    private let storage: any TodoStorage
    public let reminders: any ReminderScheduling
    private let clock: () -> Date
    private var snapshot = TodoSnapshot(lists: [TodoList(name: "Inbox")])
    private var canSave = true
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
        storage: any TodoStorage,
        reminders: any ReminderScheduling,
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.reminders = reminders
        self.clock = now
        do {
            if let saved = try storage.load() { snapshot = saved }
            storageError = storage.warning
        } catch {
            canSave = false
            storageError = "Could not open or back up your tasks. Saving is disabled."
        }
    }

    @discardableResult
    private func commit(_ next: TodoSnapshot) -> Bool {
        guard canSave, next != snapshot else { return false }
        do {
            try storage.save(next)
            snapshot = next
            storageError = storage.warning
            return true
        } catch {
            storageError = "Could not save your changes. Please try again."
            return false
        }
    }

    public func addList(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var next = snapshot
        next.lists.append(TodoList(name: name))
        commit(next)
    }

    public func deleteList(id: UUID) {
        let removed = items.filter { $0.listID == id }
        var next = snapshot
        next.lists.removeAll { $0.id == id }
        next.items.removeAll { $0.listID == id }
        if commit(next) {
            for item in removed { reminders.cancel(id: item.id) }
        }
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
        if commit(next) { updateReminder(for: item) }
    }

    public func delete(id: UUID) {
        var next = snapshot
        next.items.removeAll { $0.id == id }
        if commit(next) { reminders.cancel(id: id) }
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
