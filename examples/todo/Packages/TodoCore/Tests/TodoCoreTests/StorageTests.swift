import Foundation
import Testing
import TodoCore

@MainActor
struct StorageTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { folder.appendingPathComponent("tasks.json") }

    private func makeStore() -> TodoStore {
        TodoStore(storage: JSONFileTodoStorage(fileURL: file), reminders: InMemoryReminderScheduler())
    }

    @Test func savesEveryChangeAndReopensJSON() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore()
        #expect(store.storageError == nil)
        let inbox = try #require(store.lists.first)
        store.save(TodoItem(listID: inbox.id, title: "Buy tea", notes: "Green", dueDate: DemoSeed.date, priority: .high))
        #expect(makeStore().items == store.items)
        store.settings.showCompleted = false
        store.settings.sortOrder = .dueDate
        let saved = try JSONDecoder().decode(TodoSnapshot.self, from: Data(contentsOf: file))
        #expect(saved.lists == store.lists)
        #expect(saved.items == store.items)
        #expect(saved.settings == store.settings)
        #expect(makeStore().settings == store.settings)
    }

    @Test func preservesUnreadableFileBeforeSaving() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = Data("broken JSON".utf8)
        try original.write(to: file)
        let store = makeStore()
        store.addList(name: "New")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let backup = try #require(files.first { $0 != file.lastPathComponent })
        let bytes = try Data(contentsOf: folder.appendingPathComponent(backup))
        #expect(bytes == original)
        #expect(store.storageError?.contains(backup) == true)
        #expect(makeStore().lists == store.lists)
    }

    @Test func failedWritesLeaveTasksAndRemindersUntouched() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let reminders = InMemoryReminderScheduler(authorized: true)
        let store = TodoStore(storage: JSONFileTodoStorage(fileURL: file), reminders: reminders)
        let inbox = try #require(store.lists.first)
        // A regular file cannot contain the directory needed for the atomic write.
        try Data().write(to: folder)
        store.save(TodoItem(listID: inbox.id, title: "Call", dueDate: store.now.addingTimeInterval(60)))
        #expect(store.storageError != nil)
        #expect(store.items.isEmpty)
        #expect(reminders.pending.isEmpty)
    }
}
