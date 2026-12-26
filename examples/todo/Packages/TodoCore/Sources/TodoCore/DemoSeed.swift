import Foundation

public enum DemoSeed {
    public static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["TODO_DEMO"] == "1"
            || ProcessInfo.processInfo.arguments.contains("TODO_DEMO=1")
    }

    public static let date = Date(timeIntervalSince1970: 1_767_268_800)

    public static var snapshot: TodoSnapshot {
        let home = TodoList(id: id(1), name: "Home")
        let garden = TodoList(id: id(2), name: "Garden")
        let errands = TodoList(id: id(3), name: "Errands")
        return TodoSnapshot(lists: [home, garden, errands], items: [
            TodoItem(id: id(4), listID: home.id, title: "Bake bread", notes: "Start the dough tonight",
                     dueDate: date.addingTimeInterval(86_400), priority: .high),
            TodoItem(id: id(5), listID: home.id, title: "Wash the sheets", isCompleted: true),
            TodoItem(id: id(6), listID: home.id, title: "Sort the books", priority: .low),
            TodoItem(id: id(7), listID: garden.id, title: "Water the herbs",
                     dueDate: date.addingTimeInterval(-3_600))
        ])
    }

    @MainActor
    public static func makeStore() -> TodoStore {
        TodoStore(storage: InMemoryTodoStorage(snapshot: snapshot),
                  reminders: InMemoryReminderScheduler(), now: { date })
    }

    private static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }
}
