import XCTest
import LocalData

@MainActor
final class ObservationTests: XCTestCase {
    func testChangesToAnUnreferencedTableDoNotYield() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "one", done: false))

            let values = RecordedValues<[TaskRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(db.observe(TaskRecord.self), into: values, finished: finished)
            try await waitUntil {
                await values.count() >= 1
            }
            let countBeforeUnrelatedWrite = await values.count()

            try await db.insert(TagRecord(id: 1, taskID: 1, value: "unrelated to this query"))
            try await Task.sleep(for: .milliseconds(250))

            let countAfterUnrelatedWrite = await values.count()
            XCTAssertEqual(countAfterUnrelatedWrite, countBeforeUnrelatedWrite)
            try await stopRecording(consumer, finished: finished)
        }
    }

    func testRowsDeletedOrClearedByAForeignKeyAreSeen() async throws {
        let schema = Migration("schema") { tx in
            try tx.execute("CREATE TABLE lists(id INTEGER PRIMARY KEY)")
            try tx.execute("""
            CREATE TABLE tasks(id INTEGER PRIMARY KEY, title TEXT NOT NULL, done INTEGER NOT NULL,
                               listID INTEGER DEFAULT 1 REFERENCES lists ON DELETE CASCADE)
            """)
            try tx.execute("INSERT INTO lists VALUES (1)")
        }
        try await withMemoryDatabase(migrations: [schema]) { db in
            try await db.insert(TaskRecord(id: 1, title: "one", done: false))
            let values = RecordedValues<[TaskRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(db.observe(TaskRecord.self), into: values, finished: finished)
            try await waitUntil { await values.snapshot().last?.count == 1 }
            // Names only the parent table. SQLite itself deletes the task.
            try await db.execute("DELETE FROM lists WHERE id = 1")
            try await waitUntil(.seconds(3)) { await values.snapshot().last?.isEmpty == true }
            try await stopRecording(consumer, finished: finished)
        }
    }

    func testJoinObservationTracksBothTables() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "joined", done: false))
            let query: SQL = """
            SELECT tasks.id AS id, tasks.title AS title, tags.value AS tag
            FROM tasks LEFT JOIN tags ON tags.taskID = tasks.id
            WHERE tasks.id = 1 ORDER BY tags.id
            """
            let values = RecordedValues<[TaskTagRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(db.observe(TaskTagRecord.self, query), into: values, finished: finished)

            try await waitUntil {
                await values.count() >= 1
            }
            let initial = await values.snapshot()
            XCTAssertEqual(initial.first?.first?.title, "joined")
            XCTAssertNil(initial.first?.first?.tag)

            try await db.insert(TagRecord(id: 2, taskID: 1, value: "label 🏷️"))
            try await waitUntil(.seconds(3)) {
                let latest = await values.snapshot().last
                return latest?.first?.tag == "label 🏷️"
            }

            try await db.update(TaskRecord(id: 1, title: "task changed", done: false))
            try await waitUntil(.seconds(3)) {
                let latest = await values.snapshot().last?.first
                return latest?.title == "task changed" && latest?.tag == "label 🏷️"
            }

            try await stopRecording(consumer, finished: finished)
        }
    }

    func testLastWriteIsNotLostBeforeTheConsumerStarts() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "initial", done: false))

            // The stream exists before this commit, but its first iterator starts afterward.
            let stream = db.observe(TaskRecord.self, "WHERE id = 1")
            try await db.save(TaskRecord(id: 1, title: "committed before iteration", done: true))

            let values = RecordedValues<[TaskRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(stream, into: values, finished: finished)
            try await waitUntil(.seconds(3)) {
                let latest = await values.snapshot().last
                return latest?.first?.title == "committed before iteration"
            }

            try await stopRecording(consumer, finished: finished)
        }
    }

    func testOneThousandFastWritesEventuallyYieldTheFinalState() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "initial", done: false))
            let values = RecordedValues<[TaskRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(db.observe(TaskRecord.self, "WHERE id = 1"), into: values, finished: finished)
            try await waitUntil {
                await values.count() >= 1
            }

            for revision in 1...1_000 {
                try await db.save(TaskRecord(id: 1, title: "revision-\(revision)", done: revision.isMultiple(of: 2)))
            }

            try await waitUntil(.seconds(5)) {
                let latest = await values.snapshot().last
                return latest?.first?.title == "revision-1000"
            }
            try await stopRecording(consumer, finished: finished)
        }
    }

    func testCancellationStopsTheConsumerAndReleasesItsObservation() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "before cancellation", done: false))

            let values = RecordedValues<[TaskRecord]>()
            let finished = RecordedValues<Bool>()
            let consumer = recordRows(db.observe(TaskRecord.self, "WHERE id = 1"), into: values, finished: finished)
            try await waitUntil {
                await values.count() >= 1
            }

            consumer.cancel()
            try await waitUntil { await finished.count() == 1 }
            let deliveredBeforeWrite = await values.count()

            try await db.save(TaskRecord(id: 1, title: "after cancellation", done: true))
            try await Task.sleep(for: .milliseconds(150))

            let deliveredAfterWrite = await values.count()
            XCTAssertEqual(deliveredAfterWrite, deliveredBeforeWrite)
        }
    }
}
