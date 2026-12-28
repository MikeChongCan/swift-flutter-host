import Foundation

public struct Migration: Sendable {
    let name: String
    let apply: @Sendable (Transaction) throws -> Void

    public init(_ name: String, _ apply: @escaping @Sendable (Transaction) throws -> Void) {
        self.name = name
        self.apply = apply
    }
}

extension Connection {
    func prepare(_ steps: [Migration], fileBacked: Bool) throws {
        let names = steps.map(\.name)
        guard Set(names).count == names.count, !names.contains("") else {
            throw DatabaseError("Migration names must be unique and nonempty")
        }

        // Check the entire prefix before changing even the journal mode.
        let exists = try control("SELECT 1 FROM sqlite_master WHERE type='table' AND name='_localdata_migrations' COLLATE NOCASE")
        let history = exists.isEmpty ? [] : try control("SELECT name FROM _localdata_migrations ORDER BY position")
        for (offset, row) in history.enumerated() {
            guard offset < names.count, row["name"] == .text(names[offset]) else {
                throw DatabaseError("Unknown or reordered migration at step \(offset + 1). This database may require a newer app.")
            }
        }
        if fileBacked {
            guard try control("PRAGMA journal_mode = WAL").first?["journal_mode"] == .text("wal") else {
                throw DatabaseError("Could not enable WAL")
            }
        }
        for step in steps.dropFirst(history.count) {
            try transaction { tx in
                try control("CREATE TABLE IF NOT EXISTS _localdata_migrations (position INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE)")
                try step.apply(tx)
                guard inTransaction else { throw DatabaseError("Migration rolled back") }
                try control("INSERT INTO _localdata_migrations(name) VALUES (\(step.name))")
            }
        }
    }
}
