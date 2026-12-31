import Foundation
@testable import LocalData
import XCTest

@MainActor
final class CommitTests: XCTestCase {
    func testFullDatabaseRollsBackTheWholeWriteAndRetriesOnReopen() throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }
        let steps = taskAndTagMigrations()
        let before = TaskRecord(id: 1, title: "committed", done: false)
        do {
            let db = try Connection(url)
            try db.prepare(steps, fileBacked: true)
            try db.transaction { try $0.insert(before) }
            // SQLite clamps the limit to the current number of pages.
            try db.control("PRAGMA max_page_count = 1")
            XCTAssertThrowsError(try db.transaction { tx in
                try tx.execute("UPDATE tasks SET done = 1")
                try tx.execute("INSERT INTO tasks VALUES(2, zeroblob(1048576), 0)")
            }) { error in
                XCTAssertEqual((error as? DatabaseError)?.code, 13, "Expected SQLITE_FULL")
            }
            XCTAssertFalse(db.inTransaction)
        }
        let db = try Connection(url)
        try db.prepare(steps, fileBacked: true)
        XCTAssertEqual(try db.fetch(TaskRecord.self, ""), [before])
        try db.transaction { try $0.execute("UPDATE tasks SET done = 1") }
        XCTAssertTrue(try XCTUnwrap(db.fetch(TaskRecord.self, "").first).done)
    }

    func testClosedMainFileIsACompleteBackup() async throws {
        let source = temporaryDatabaseURL()
        let copy = temporaryDatabaseURL()
        defer {
            removeDatabaseFiles(at: source)
            removeDatabaseFiles(at: copy)
        }
        let migrations = taskAndTagMigrations()
        let db = try await Database(url: source, migrations: migrations)
        // Both readers must participate in WAL before the last write.
        _ = try await db.fetch(TaskRecord.self)
        _ = try await db.fetch(TaskRecord.self)
        let rows = (1...5).map { TaskRecord(id: $0, title: "task \($0)", done: false) }
        try await db.write { tx in
            for row in rows { try tx.insert(row) }
        }
        await db.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path + "-wal"))
        try FileManager.default.copyItem(at: source, to: copy)
        try await withOpenDatabase(at: copy, migrations: migrations) { backup in
            let restored = try await backup.fetch(TaskRecord.self, "ORDER BY id")
            XCTAssertEqual(restored, rows)
        }
    }

    func testFileSystemNames() async throws {
        let folder = temporaryDatabaseURL()
        defer { try? FileManager.default.removeItem(at: folder) }
        var names = ["项目 50% #1.sqlite", "literal%23.sqlite"]
        #if !os(Windows)
        names.append("测试 ?# %20.sqlite")
        #endif
        for (id, name) in names.enumerated() {
            let url = folder.appendingPathComponent(name)
            let row = TaskRecord(id: id, title: name, done: false)
            try await withOpenDatabase(at: url, migrations: taskAndTagMigrations()) { db in
                try await db.insert(row)
            }
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            XCTAssertTrue(files.contains(name))
            try await withOpenDatabase(at: url, migrations: taskAndTagMigrations()) { db in
                let rows = try await db.fetch(TaskRecord.self)
                XCTAssertEqual(rows, [row])
            }
        }
    }

    func testDirectoryURLDoesNotCreateARegularFile() async throws {
        let url = temporaryDatabaseURL().appendingPathComponent("目录", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do {
            let db = try await Database(url: url)
            await db.close()
            XCTFail("A directory URL opened as a database file")
        } catch is DatabaseError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCaughtFailPublishesOnlyIfCommitted() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            let values = RecordedValues<[TaskRecord]>()
            let consumer = recordRows(db.observe(TaskRecord.self), into: values)
            defer { consumer.cancel() }
            try await waitUntil { await values.count() == 1 }
            let sql: SQL = "INSERT OR FAIL INTO tasks VALUES (1, 'kept', 0), (1, 'duplicate', 1)"
            do {
                try await db.execute(sql)
                XCTFail("Expected duplicate key")
            } catch is DatabaseError {}
            try await Task.sleep(for: .milliseconds(100))
            let afterRollback = await values.count()
            XCTAssertEqual(afterRollback, 1)
            try await db.write { tx in
                do {
                    try tx.execute(sql)
                    XCTFail("Expected duplicate key")
                } catch is DatabaseError {}
            }
            let rows = try await db.fetch(TaskRecord.self)
            XCTAssertEqual(rows, [TaskRecord(id: 1, title: "kept", done: false)])
            try await waitUntil { await values.snapshot().last == rows }
        }
    }

    func testMemoryCloseLetsAcceptedWritePublish() async throws {
        let db = try await Database(migrations: taskAndTagMigrations())
        let started = AsyncStream<Void>.makeStream()
        let writer = Task {
            try await db.write { tx in
                try tx.insert(TaskRecord(id: 1, title: "pending", done: false))
                started.continuation.yield(())
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        try await withTimeout { for await _ in started.stream { return } }
        await db.close()
        try await writer.value
    }

    func testFailedSnapshotEndsAllObservationsAndRejectsLaterWrites() async throws {
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            let events = RecordedValues<String>()
            let queries: [SQL] = ["SELECT * FROM tasks", "SELECT id, value AS title, 0 AS done FROM tags"]
            let observers = queries.map { query in
                Task {
                    do {
                        for try await _ in db.observe(TaskRecord.self, query) { await events.append("ready") }
                    } catch let error as DatabaseError {
                        await events.append(error.sql)
                    }
                }
            }
            defer { for observer in observers { observer.cancel() } }
            try await waitUntil { await events.count() == 2 }
            // SQLite refuses a backup into a destination with an open transaction.
            _ = try await db.read { try $0.control("BEGIN IMMEDIATE") }
            do {
                try await db.insert(TaskRecord(id: 1, title: "committed", done: false))
                XCTFail("Expected backup failure")
            } catch let error as DatabaseError {
                XCTAssertEqual(error.sql, "backup")
            }
            do {
                try await db.write { _ in XCTFail("A write ran without usable readers") }
            } catch let error as DatabaseError {
                XCTAssertEqual(error.message, DatabaseError.closed.message)
            }
            try await waitUntil { await events.snapshot() == ["ready", "ready", "backup", "backup"] }
        }
    }
}
