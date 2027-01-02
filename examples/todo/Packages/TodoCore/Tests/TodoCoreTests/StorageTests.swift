import Foundation
import Testing
import TodoCore

@MainActor
struct StorageTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var json: URL { folder.appendingPathComponent("todo.json") }
    private var sqlite: URL { folder.appendingPathComponent("todo.sqlite") }

    private func open(reminders: InMemoryReminderScheduler = .init()) async -> TodoStore {
        let store = TodoStore(directory: folder, reminders: reminders)
        await store.flush()
        #expect(!store.isLoading)
        return store
    }

    private func reopen(_ store: TodoStore) async throws -> TodoStore {
        await store.flush()
        let db = try #require(store.database)
        await db.close()
        let next = await open()
        #expect(next.storageError == nil)
        #expect(next.lists == store.lists)
        #expect(next.items == store.items)
        #expect(next.settings == store.settings)
        return next
    }

    private func writeLegacy(_ data: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: json)
    }

    @Test func persistsCRUDAndEmptyLists() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var store = await open()
        #expect(store.storageError == nil)
        let inbox = try #require(store.lists.first)
        #expect(inbox.name == "Inbox")
        store.addList(name: "Work")
        let work = try #require(store.lists.last)
        var task = TodoItem(listID: inbox.id, title: "Buy tea", notes: "Green", dueDate: DemoSeed.date, priority: .high)
        store.save(task)
        store = try await reopen(store)
        #expect(store.items == [task])
        #expect(try Data(contentsOf: sqlite).starts(with: "SQLite format 3\0".utf8))
        #expect(!FileManager.default.fileExists(atPath: json.path))
        task.title = "Buy coffee"
        task.dueDate = nil
        task.listID = work.id
        store.save(task)
        store.toggle(id: task.id)
        store.deleteList(id: inbox.id)
        store = try await reopen(store)
        task.isCompleted = true
        #expect(store.items == [task])
        store.delete(id: task.id)
        store = try await reopen(store)
        #expect(store.items.isEmpty)
        store.save(task)
        await store.flush()
        store.deleteList(id: work.id)
        store = try await reopen(store)
        #expect(store.lists.isEmpty)
        #expect(store.items.isEmpty)
        await store.database?.close()
    }

    @Test func preservesManualSlotsWhileFilteringAndSorting() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeLegacy(JSONEncoder().encode(DemoSeed.snapshot))
        var store = await open()
        let list = try #require(store.lists.first)
        store.settings.showCompleted = false
        store.move(in: list.id, from: IndexSet(integer: 1), to: 0)
        store.settings.sortOrder = .title
        store = try await reopen(store)
        #expect(store.items.map(\.title) == ["Sort the books", "Wash the sheets", "Bake bread", "Water the herbs"])
        #expect(store.tasks(in: list.id).map(\.title) == ["Bake bread", "Sort the books"])
        store.settings.sortOrder = .dueDate
        store = try await reopen(store)
        #expect(store.tasks(in: list.id).map(\.title) == ["Bake bread", "Sort the books"])
        store.settings.sortOrder = .manual
        store = try await reopen(store)
        #expect(store.tasks(in: list.id).map(\.title) == ["Sort the books", "Bake bread"])
        await store.database?.close()
    }

    @Test func importsLegacyOnceAndKeepsTheOriginalBytes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var legacy = DemoSeed.snapshot
        legacy.settings = TodoSettings(showCompleted: false, sortOrder: .dueDate)
        let bytes = try JSONEncoder().encode(legacy)
        try writeLegacy(bytes)
        var store = await open()
        #expect(store.storageError == nil)
        #expect(store.lists == legacy.lists)
        #expect(store.items == legacy.items)
        #expect(store.settings == legacy.settings)
        #expect(!FileManager.default.fileExists(atPath: json.path))
        #expect(try Data(contentsOf: json.appendingPathExtension("migrated")) == bytes)
        try writeLegacy(bytes)
        store.addList(name: "New")
        store = try await reopen(store)
        #expect(store.lists.last?.name == "New")
        #expect(try Data(contentsOf: json) == bytes)
        await store.database?.close()
    }

    @Test func failedImportLeavesNoPartialDatabaseAndCanRetry() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var legacy = DemoSeed.snapshot
        legacy.items.append(TodoItem(listID: UUID(), title: "Missing list"))
        let bytes = try JSONEncoder().encode(legacy)
        try writeLegacy(bytes)
        let failed = await open()
        #expect(failed.storageError?.contains("disabled") == true)
        #expect(failed.database == nil)
        failed.addList(name: "New")
        #expect(!FileManager.default.fileExists(atPath: sqlite.path))
        #expect(try Data(contentsOf: json) == bytes)
        try writeLegacy(JSONEncoder().encode(DemoSeed.snapshot))
        let store = await open()
        #expect(store.items == DemoSeed.snapshot.items)
        await store.database?.close()
    }

    @Test func preservesCorruptJSONAndReportsBackupAfterSaving() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = Data("broken JSON".utf8)
        try writeLegacy(original)
        var store = await open()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let backup = try #require(files.first { $0.hasPrefix("todo.json.backup-") })
        #expect(try Data(contentsOf: folder.appendingPathComponent(backup)) == original)
        #expect(!FileManager.default.fileExists(atPath: json.path))
        #expect(store.storageError?.contains(backup) == true)
        store.addList(name: "New")
        await store.flush()
        #expect(store.storageError?.contains(backup) == true)
        store = try await reopen(store)
        #expect(store.lists.map(\.name) == ["Inbox", "New"])
        await store.database?.close()
    }

    @Test func failedWritesLeaveTasksAndRemindersUntouched() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let reminders = InMemoryReminderScheduler(authorized: true)
        var store = await open(reminders: reminders)
        let db = try #require(store.database)
        let inbox = try #require(store.lists.first)
        let task = TodoItem(listID: inbox.id, title: "Call", dueDate: store.now.addingTimeInterval(3600))
        store.save(task)
        await store.flush()
        #expect(reminders.pending[task.id] == task)
        try await db.execute("CREATE TRIGGER reject BEFORE DELETE ON lists BEGIN SELECT RAISE(ABORT, 'blocked'); END")
        store.deleteList(id: inbox.id)
        await store.flush()
        #expect(store.storageError != nil)
        #expect(store.items == [task])
        #expect(store.lists == [inbox])
        #expect(reminders.pending[task.id] == task)
        store = try await reopen(store)
        await store.database?.close()
    }

    @Test func concurrentEditsSurviveReopen() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = await open()
        let inbox = try #require(store.lists.first)
        let tasks = (0..<100).map { TodoItem(listID: inbox.id, title: "Task \($0)") }
        await withTaskGroup(of: Void.self) { group in
            for task in tasks {
                group.addTask {
                    await store.save(task)
                    await store.toggle(id: task.id)
                }
            }
        }
        store.settings.showCompleted = false
        let next = try await reopen(store)
        #expect(next.items.count == tasks.count)
        #expect(Set(next.items.map(\.id)) == Set(tasks.map(\.id)))
        #expect(next.items.allSatisfy { $0.isCompleted })
        #expect(next.tasks(in: inbox.id).isEmpty)
        await next.database?.close()
    }
}
