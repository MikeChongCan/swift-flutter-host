import Foundation
import Testing
import TodoCore

@MainActor
struct TodoCoreTests {
    @Test func createEditCompleteAndDelete() throws {
        let storage = InMemoryTodoStorage()
        let store = TodoStore(storage: storage, reminders: InMemoryReminderScheduler())
        let inbox = try #require(store.lists.first)
        store.addList(name: "  Work  ")
        let work = try #require(store.lists.last)
        #expect(work.name == "Work")
        store.addList(name: "  ")
        store.save(TodoItem(listID: work.id, title: "\n"))
        store.save(TodoItem(listID: UUID(), title: "Missing list"))
        #expect(store.lists.count == 2)
        #expect(store.items.isEmpty)

        var task = TodoItem(listID: inbox.id, title: "  Draft  ")
        store.save(task)
        #expect(storage.snapshot?.items.first?.title == "Draft")
        task.listID = work.id
        task.title = "Submit"
        store.save(task)
        #expect(store.tasks(in: inbox.id).isEmpty)
        #expect(store.tasks(in: work.id) == [task])
        #expect(store.openCount(in: work.id) == 1)
        store.toggle(id: task.id)
        #expect(store.openCount(in: work.id) == 0)
        #expect(storage.snapshot?.items.first?.isCompleted == true)
        store.delete(id: task.id)
        #expect(storage.snapshot?.items.isEmpty == true)
        store.save(task)
        store.deleteList(id: work.id)
        #expect(storage.snapshot?.lists == [inbox])
        #expect(storage.snapshot?.items.isEmpty == true)
    }

    @Test func searchFilterAndSort() throws {
        let store = DemoSeed.makeStore()
        let home = try #require(store.lists.first)
        let titles = store.tasks(in: home.id).map(\.title)
        #expect(titles == ["Bake bread", "Wash the sheets", "Sort the books"])
        #expect(store.tasks(in: home.id, search: " BREAD ").map(\.title) == ["Bake bread"])
        #expect(store.tasks(in: home.id, search: "dough").map(\.title) == ["Bake bread"])
        #expect(store.tasks(in: home.id, search: "herbs").isEmpty)
        store.settings.sortOrder = .title
        #expect(store.tasks(in: home.id).map(\.title) == ["Bake bread", "Sort the books", "Wash the sheets"])
        store.settings.sortOrder = .dueDate
        store.save(TodoItem(listID: home.id, title: "First", dueDate: store.now))
        #expect(store.tasks(in: home.id).map(\.title) == ["First", "Bake bread", "Wash the sheets", "Sort the books"])
        store.settings.showCompleted = false
        #expect(store.tasks(in: home.id, search: "sheets").isEmpty)
    }

    @Test func reorderVisibleTasksOnly() throws {
        let store = DemoSeed.makeStore()
        let home = try #require(store.lists.first)
        store.settings.showCompleted = false
        store.save(TodoItem(listID: home.id, title: "Clean"))
        store.move(in: home.id, from: IndexSet([0, 2]), to: 3)
        #expect(store.items.map(\.title) == ["Sort the books", "Wash the sheets", "Bake bread", "Water the herbs", "Clean"])
        store.move(in: home.id, from: IndexSet(integer: 2), to: 0)
        #expect(store.tasks(in: home.id).map(\.title) == ["Clean", "Sort the books", "Bake bread"])
        store.settings.sortOrder = .title
        let before = store.items
        store.move(in: home.id, from: IndexSet(integer: 0), to: 2)
        #expect(store.items == before)
    }

    @Test func remindersFollowPermissionAndChanges() async throws {
        let reminders = InMemoryReminderScheduler()
        let store = TodoStore(storage: InMemoryTodoStorage(), reminders: reminders, now: { DemoSeed.date })
        let list = try #require(store.lists.first)
        var task = TodoItem(listID: list.id, title: "Call", dueDate: store.now.addingTimeInterval(60))
        store.save(task)
        #expect(reminders.pending.isEmpty)
        let allowed = await store.requestAuthorization()
        #expect(allowed)
        #expect(reminders.pending[task.id] == task)
        store.toggle(id: task.id)
        #expect(reminders.pending.isEmpty)
        store.toggle(id: task.id)
        #expect(reminders.pending[task.id] == task)
        task.dueDate = store.now.addingTimeInterval(120)
        store.save(task)
        #expect(reminders.pending[task.id] == task)
        task.dueDate = store.now
        store.save(task)
        #expect(reminders.pending.isEmpty)
        task.dueDate = store.now.addingTimeInterval(60)
        store.save(task)
        task.dueDate = nil
        store.save(task)
        #expect(reminders.pending.isEmpty)
        task.dueDate = store.now.addingTimeInterval(60)
        store.save(task)
        store.delete(id: task.id)
        #expect(reminders.pending.isEmpty)
        store.save(task)
        store.deleteList(id: list.id)
        #expect(reminders.pending.isEmpty)
    }

    @Test func demoStartsFreshWithFixedDataAndDate() throws {
        let first = DemoSeed.makeStore()
        let second = DemoSeed.makeStore()
        #expect(first.now == DemoSeed.date)
        #expect(first.lists == second.lists)
        #expect(first.items == second.items)
        first.delete(id: try #require(first.items.first).id)
        #expect(second.items == DemoSeed.snapshot.items)
    }
}
