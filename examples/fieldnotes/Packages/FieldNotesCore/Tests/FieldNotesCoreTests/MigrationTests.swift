import Foundation
import LocalData
import Testing
@testable import FieldNotesCore

@Suite struct MigrationTests {
    private let hike = UUID(), paddle = UUID(), first = UUID(), twin = UUID()

    /// Writes a file as the first versions of the app left it.
    private func oldFile(at url: URL, steps: Int) async throws {
        let (hike, paddle, first, twin) = (hike, paddle, first, twin)
        let db = try await Database(url: url, migrations: Array(FieldNotesSchema.migrations.prefix(steps)))
        try await db.write { tx in
            for (id, title, activity) in [(hike, "Café on the ridge", "hike"), (paddle, "River", "paddle")] {
                try tx.execute("""
                    INSERT INTO entries (id, title, place, notes, activity, startedAt, duration, distance, elevationGain, rating, createdAt, updatedAt)
                    VALUES (\(id), \(title), 'Somewhere', 'Notes', \(activity), \(day(2025, 3, 4)), 3600.0, 5000.0, 120.0, 4, \(day(2025, 3, 4)), \(day(2025, 3, 5)))
                    """)
            }
            guard steps >= 2 else { return }
            for (id, name) in [(first, "Água"), (twin, "AGUA")] {
                try tx.execute("INSERT INTO tags (id, name, color) VALUES (\(id), \(name), 'lake')")
            }
            try tx.insert(EntryTag(entryID: hike, tagID: first))
            try tx.insert(EntryTag(entryID: hike, tagID: twin))
            try tx.insert(EntryTag(entryID: paddle, tagID: twin))
        }
        await db.close()
    }

    @Test func aFileOfTheFirstVersionOpensWithDefaults() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            try await oldFile(at: url, steps: 1)
            let journal = try await JournalRepository.open(at: url)
            let entry = try #require(await journal.entry(hike))
            #expect(entry.title == "Café on the ridge")
            #expect(entry.startedAt == day(2025, 3, 4))
            #expect(entry.updatedAt == day(2025, 3, 5))
            #expect(entry.weather == .clear)
            #expect(entry.temperature == nil)
            #expect(!entry.isPinned && !entry.isArchived)
            #expect(try await journal.preferences() == nil)
            await journal.database.close()
        }
    }

    @Test func oldEntriesBecomeSearchableAndTwinTagsBecomeOne() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            try await oldFile(at: url, steps: 6)
            let journal = try await JournalRepository.open(at: url)
            var filter = JournalFilter()
            filter.search = "cafe"
            #expect(try await journal.rows(matching: filter).map(\.id) == [hike])
            #expect(try await journal.tags().map(\.id) == [first])
            #expect(try await journal.tagIDs(of: hike) == [first])
            #expect(try await journal.tagIDs(of: paddle) == [first])
            #expect(try await journal.database.count(EntryTag.self) == 2)
            await journal.database.close()
        }
    }

    @Test func everyStepOpensEveryEarlierFile() async throws {
        for steps in 1..<FieldNotesSchema.migrations.count {
            try await withFolder { folder in
                let url = folder.appendingPathComponent("journal.sqlite")
                try await oldFile(at: url, steps: steps)
                let journal = try await JournalRepository.open(at: url)
                #expect(try await journal.rows(matching: JournalFilter()).count == 2, "after \(steps) steps")
                try await journal.save(draft("New"), now: day(2026, 5, 1))
                #expect(try await journal.rows(matching: JournalFilter()).count == 3)
                await journal.database.close()
            }
        }
    }

    /// A phone that went back to an older version of the app must not write into the newer file.
    @Test func anOlderAppRefusesANewerFile() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            let journal = try await JournalRepository.open(at: url)
            await journal.database.close()
            await #expect(throws: DatabaseError.self) {
                _ = try await Database(url: url, migrations: Array(FieldNotesSchema.migrations.dropLast()))
            }
        }
    }
}
