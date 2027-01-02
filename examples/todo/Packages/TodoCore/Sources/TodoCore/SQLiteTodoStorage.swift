import Foundation
import LocalData

extension TodoList: LocalRecord {
    public static let table = "lists"
}

extension TodoItem: LocalRecord {
    public static let table = "items"
}

private struct Preferences: LocalRecord {
    static let table = "settings"
    let id: Int
    let showCompleted: Bool
    let sortOrder: TodoSortOrder
}

struct SQLiteTodoStorage: Sendable {
    let database: Database
    let warning: String?

    private static let schema = Migration("todo") { tx in
        try tx.execute("""
            CREATE TABLE lists (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL,
                                position INTEGER NOT NULL DEFAULT 0)
            """)
        try tx.execute("""
            CREATE TABLE items (id TEXT PRIMARY KEY NOT NULL, listID TEXT NOT NULL REFERENCES lists(id),
                                title TEXT NOT NULL, notes TEXT NOT NULL, dueDate REAL,
                                priority TEXT NOT NULL, isCompleted INTEGER NOT NULL,
                                position INTEGER NOT NULL DEFAULT 0)
            """)
        try tx.execute("CREATE INDEX items_by_list ON items(listID, position)")
        try tx.execute("""
            CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK(id = 1),
                                   showCompleted INTEGER NOT NULL, sortOrder TEXT NOT NULL)
            """)
    }

    static func open(in directory: URL) async throws -> (SQLiteTodoStorage, TodoSnapshot) {
        let file = directory.appendingPathComponent("todo.sqlite")
        let legacy = directory.appendingPathComponent("todo.json")
        let files = FileManager.default
        var warning: String?
        if !files.fileExists(atPath: file.path), files.fileExists(atPath: legacy.path) {
            do {
                let data = try Data(contentsOf: legacy)
                let snapshot = try JSONDecoder().decode(TodoSnapshot.self, from: data)
                try await importLegacy(snapshot, to: file)
                do {
                    try files.moveItem(at: legacy, to: legacy.appendingPathExtension("migrated"))
                } catch {
                    warning = "Your tasks were imported. Could not rename the original todo.json."
                }
            } catch is DecodingError {
                let backup = legacy.appendingPathExtension("backup-\(UUID().uuidString)")
                try files.moveItem(at: legacy, to: backup)
                warning = "Could not read your tasks. The original file was kept as \(backup.lastPathComponent)."
            }
        }
        let database = try await Database(url: file, migrations: [schema])
        do {
            let snapshot = try await database.write { tx in
                guard let settings = try tx.fetch(Preferences.self).first else {
                    let initial = TodoSnapshot(lists: [TodoList(name: "Inbox")])
                    try persist(initial, after: nil, in: tx)
                    return initial
                }
                return TodoSnapshot(
                    lists: try tx.fetch(TodoList.self, "ORDER BY position"),
                    items: try tx.fetch(TodoItem.self, "ORDER BY position"),
                    settings: TodoSettings(showCompleted: settings.showCompleted, sortOrder: settings.sortOrder)
                )
            }
            return (SQLiteTodoStorage(database: database, warning: warning), snapshot)
        } catch {
            await database.close()
            throw error
        }
    }

    // Publish only a fully committed, checkpointed file. A failed import can retry on next launch.
    private static func importLegacy(_ snapshot: TodoSnapshot, to file: URL) async throws {
        let staging = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("todo.sqlite")
        let db = try await Database(url: temporary, migrations: [schema])
        do {
            try await db.write { try persist(snapshot, after: nil, in: $0) }
        } catch {
            await db.close()
            throw error
        }
        await db.close()
        guard !FileManager.default.fileExists(atPath: temporary.path + "-wal") else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.moveItem(at: temporary, to: file)
    }

    func save(_ snapshot: TodoSnapshot, after previous: TodoSnapshot) async throws {
        try await database.write { try Self.persist(snapshot, after: previous, in: $0) }
    }

    private static func persist(_ next: TodoSnapshot, after previous: TodoSnapshot?, in tx: WriteTransaction) throws {
        // Move items before deleting their old list. Positions are global, including hidden items.
        try upsert(next.lists, after: previous?.lists ?? [], in: tx)
        try upsert(next.items, after: previous?.items ?? [], in: tx)
        let items = Set(next.items.map(\.id))
        let lists = Set(next.lists.map(\.id))
        for item in previous?.items ?? [] where !items.contains(item.id) { try tx.delete(item) }
        for list in previous?.lists ?? [] where !lists.contains(list.id) { try tx.delete(list) }
        if next.settings != previous?.settings {
            try tx.save(Preferences(id: 1, showCompleted: next.settings.showCompleted, sortOrder: next.settings.sortOrder))
        }
    }

    private static func upsert<Row: LocalRecord & Equatable>(
        _ rows: [Row], after previous: [Row], in tx: WriteTransaction
    ) throws where Row.ID == UUID {
        let indices = Dictionary(uniqueKeysWithValues: previous.indices.map { (previous[$0].id, $0) })
        for (position, row) in rows.enumerated() {
            let old = indices[row.id]
            if let old {
                if previous[old] != row { try tx.update(row) }
            } else {
                try tx.insert(row)
            }
            if old != position {
                try tx.execute("UPDATE \(raw: Row.table) SET position = \(position) WHERE id = \(row.id)")
            }
        }
    }
}
