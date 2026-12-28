import Foundation
import LocalData
import XCTest

private struct PausedRow: LocalRecord {
    static let table = "items"
    static let entered = AsyncStream<Void>.makeStream()
    static let resume = DispatchSemaphore(value: 0)
    let id: Int

    init(from decoder: Decoder) throws {
        id = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .id)
        if id == 1 {
            Self.entered.continuation.yield(())
            guard Self.resume.wait(timeout: .now() + 5) == .success else { throw BoundedWaitFailure.timedOut }
        }
    }
}

private struct Item: LocalRecord, Equatable {
    static let table = "items"
    let id: Int
    let label: String?
}

@MainActor
final class BoundaryTests: XCTestCase {
    func testCommitDuringInitialDecode() async throws {
        let url = temporaryDatabaseURL()
        try await withFileDatabase(at: url, migrations: []) { db in
            try await db.execute("CREATE TABLE items(id INTEGER PRIMARY KEY)")
            try await db.execute("INSERT INTO items VALUES (1)")
            let stream = db.observe(PausedRow.self)
            try await withTimeout { for await _ in PausedRow.entered.stream { return } }
            try await db.execute("UPDATE items SET id = 2")
            PausedRow.resume.signal()
            let final = try await withTimeout {
                for try await rows in stream where rows.first?.id == 2 { return true }
                return false
            }
            XCTAssertTrue(final)
        }
    }

    func testNullUpdateNulTextRawOrderAndFailedTransaction() async throws {
        let db = try await Database()
        try await db.execute("CREATE TABLE items(id INTEGER PRIMARY KEY, label TEXT)")
        let text = "a\u{0}b"
        try await db.insert(Item(id: 1, label: text))
        let order = "id DESC"
        let initial = try await db.fetch(Item.self, "WHERE label = \(text) ORDER BY \(raw: order)")
        XCTAssertEqual(initial, [Item(id: 1, label: text)])
        try await db.update(Item(id: 1, label: nil))
        do {
            try await db.write { tx in
                try? tx.execute("INSERT OR ROLLBACK INTO items(id) VALUES (1)")
                try tx.execute("INSERT INTO items(id) VALUES (2)")
            }
            XCTFail("The transaction should have ended")
        } catch is DatabaseError {}
        for sql: SQL in ["COMMIT", "DELETE FROM items; SELECT 1", "PRAGMA foreign_keys=OFF"] {
            do {
                try await db.execute(sql)
                XCTFail("Unsafe transaction control or extra statement accepted")
            } catch is DatabaseError {}
        }
        let rows = try await db.fetch(Item.self)
        XCTAssertEqual(rows, [Item(id: 1, label: nil)])
        await db.close()
    }

    func testCreatesParentFolderAndEnforcesForeignKeys() async throws {
        let folder = temporaryDatabaseURL()
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try await Database(url: folder.appendingPathComponent("test.sqlite"))
        try await db.execute("CREATE TABLE parent(id INTEGER PRIMARY KEY)")
        try await db.execute("CREATE TABLE child(id INTEGER REFERENCES parent)")
        do {
            try await db.execute("INSERT INTO child VALUES (1)")
            XCTFail("Foreign keys should be enforced")
        } catch let error as DatabaseError {
            XCTAssertEqual(error.code & 255, 19)
        }
        await db.close()
    }

    func testDuplicateAndReorderedMigrations() async throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }
        let first = Migration("one") { try $0.execute("CREATE TABLE items(id INTEGER PRIMARY KEY, label TEXT)") }
        let second = Migration("two") { try $0.insert(Item(id: 1, label: nil)) }
        let db = try await Database(url: url, migrations: [first, second])
        await db.close()
        let original = try Data(contentsOf: url)
        for steps in [[first, first], [second, first], [first]] {
            do {
                let invalid = try await Database(url: url, migrations: steps)
                await invalid.close()
                XCTFail("Invalid migration order accepted")
            } catch is DatabaseError {}
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testCancellationReleasesDatabase() async throws {
        weak var retained: Database?
        do {
            let db = try await Database()
            retained = db
            let consumer = Task {
                for try await _ in db.observe(Item.self, "SELECT 1 AS id, NULL AS label") {
                    break
                }
            }
            try await consumer.value
        }
        for _ in 0..<100 where retained != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(retained)
    }
}
