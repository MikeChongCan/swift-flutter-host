import XCTest
import LocalData

@MainActor
final class TransactionTests: XCTestCase {
    func testWriteTransactionCanReadAndMutateItsOwnChanges() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            let inserted = TaskRecord(id: 1, title: "first", done: false)
            let updated = TaskRecord(id: 1, title: "updated in transaction", done: false)
            let extra = TaskRecord(id: 2, title: "saved", done: false)

            try await db.write { tx in
                try tx.insert(inserted)

                let visibleInsideWrite = try tx.fetch(TaskRecord.self, "WHERE id = \(inserted.id)")
                guard visibleInsideWrite == [inserted] else {
                    throw LocalDataTestFailure.unexpectedRows
                }

                try tx.update(updated)
                try tx.save(extra)
                try tx.execute("UPDATE tasks SET done = \(true) WHERE id = \(updated.id)")
                try tx.delete(extra)

                let remainingInsideWrite = try tx.fetch(TaskRecord.self)
                guard remainingInsideWrite == [TaskRecord(id: 1, title: updated.title, done: true)] else {
                    throw LocalDataTestFailure.unexpectedRows
                }
                guard try tx.count(TaskRecord.self) == 1 else {
                    throw LocalDataTestFailure.unexpectedRows
                }
            }

            let committed = try await db.fetch(TaskRecord.self)
            XCTAssertEqual(committed, [TaskRecord(id: 1, title: updated.title, done: true)])
        }
    }

    func testThrownWriteRollsBackEveryChange() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            var didThrow = false
            do {
                try await db.write { tx in
                    try tx.insert(TaskRecord(id: 1, title: "rolled back", done: false))
                    throw LocalDataTestFailure.migrationAbort
                }
            } catch {
                didThrow = true
            }
            XCTAssertTrue(didThrow, "The original write failure must escape the transaction")

            let count = try await db.count(TaskRecord.self)
            let rows = try await db.fetch(TaskRecord.self)
            XCTAssertEqual(count, 0)
            XCTAssertTrue(rows.isEmpty)
        }
    }
}
