import Foundation
import LocalData
import SwiftBridge

@BridgeExport
struct Note: LocalRecord, Equatable {
    static let table = "notes"
    let id: Int64
    let text: String
}

// The database opens asynchronously. Only return a handle after migrations succeed.
@BridgeExport
func openNotes(path: String) async throws -> NoteStore {
    let database = try await Database(url: URL(fileURLWithPath: path), migrations: [
        Migration("create-notes") { transaction in
            try transaction.execute("CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL)")
        }
    ])
    return NoteStore(database)
}

@BridgeExport
actor NoteStore {
    private let database: Database

    init(_ database: Database) {
        self.database = database
    }

    // Return LocalData's own sequence so cancellation and query errors cross the bridge.
    @BridgeExport
    func watch(search: String = "") -> AsyncThrowingStream<[Note], Error> {
        database.observe(Note.self, "WHERE instr(text, \(search)) > 0 ORDER BY id")
    }

    @BridgeExport
    func insert(_ note: Note) async throws {
        try await database.insert(note)
    }

    @BridgeExport
    func update(_ note: Note) async throws {
        try await database.update(note)
    }

    @BridgeExport
    func delete(_ note: Note) async throws {
        try await database.delete(note)
    }

    @BridgeExport
    func close() async {
        await database.close()
    }
}
