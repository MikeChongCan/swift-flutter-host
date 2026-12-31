import Foundation

public struct Migration: Sendable {
    let name: String
    let apply: @Sendable (WriteTransaction) throws -> Void

    public init(_ name: String, _ apply: @escaping @Sendable (WriteTransaction) throws -> Void) {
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

        func appliedSteps() throws -> Int {
            let history = try control("SELECT name FROM _localdata_migrations ORDER BY position")
            for (offset, row) in history.enumerated() {
                guard offset < names.count, row["name"] == .text(names[offset]) else {
                    throw DatabaseError("Unknown or reordered migration at step \(offset + 1). This database may require a newer app.")
                }
            }
            return history.count
        }

        // Check the entire prefix before changing even the journal mode.
        let exists = try control("SELECT 1 FROM sqlite_master WHERE type='table' AND name='_localdata_migrations' COLLATE NOCASE")
        var count = exists.isEmpty ? 0 : try appliedSteps()
        if fileBacked { try enableWAL() }
        while count < steps.count {
            count = try transaction { tx in
                try control("CREATE TABLE IF NOT EXISTS _localdata_migrations (position INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE)")
                // Another process may have upgraded while BEGIN IMMEDIATE
                // waited. Only choose a step with the writer lock held.
                let next = try appliedSteps()
                guard next < steps.count else { return next }
                let step = steps[next]
                try step.apply(tx)
                guard inTransaction else { throw DatabaseError("Migration rolled back") }
                try control("INSERT INTO _localdata_migrations(name) VALUES (\(step.name))")
                return next + 1
            }
        }
    }
}
