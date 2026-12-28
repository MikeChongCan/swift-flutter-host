import Foundation
import XCTest
import LocalData
#if os(macOS)
import Darwin
#endif

@MainActor
final class ConcurrencyAndRecoveryTests: XCTestCase {
    func testFileReadersSeeCommittedStateDuringLongWrite() async throws {
        let url = temporaryDatabaseURL()
        try await withFileDatabase(at: url, migrations: taskAndTagMigrations()) { db in
            let before = TaskRecord(id: 1, title: "committed", done: false)
            try await db.insert(before)

            let started = AsyncStream<Void>.makeStream()
            let writerResult = RecordedValues<String>()
            _ = Task {
                do {
                    try await db.write { tx in
                        try tx.save(TaskRecord(id: 1, title: "uncommitted", done: true))
                        started.continuation.yield(())
                        Thread.sleep(forTimeInterval: 1.0)
                    }
                    await writerResult.append("committed")
                } catch {
                    await writerResult.append("failed: \(error)")
                }
            }

            try await withTimeout(.seconds(2)) {
                for await _ in started.stream { return }
            }

            async let firstReader = db.fetch(TaskRecord.self, "WHERE id = \(1)")
            async let secondReader = db.fetch(TaskRecord.self, "WHERE id = \(1)")
            let (firstSnapshot, secondSnapshot) = try await (firstReader, secondReader)
            XCTAssertEqual(firstSnapshot, [before], "A parallel reader sees the last committed row")
            XCTAssertEqual(secondSnapshot, [before], "Concurrent readers see the same committed state")
            let writerHadFinishedDuringRead = await writerResult.count() > 0
            XCTAssertFalse(writerHadFinishedDuringRead, "The read must complete before the long write commits")

            try await waitUntil(.seconds(3)) {
                await writerResult.count() == 1
            }
            let writerOutcome = await writerResult.snapshot().first
            XCTAssertEqual(writerOutcome, "committed")
            let afterCommit = try await db.fetch(TaskRecord.self, "WHERE id = \(1)")
            XCTAssertEqual(afterCommit.first?.title, "uncommitted")
        }
    }

    func testCloseDrainsAnActiveWriterAndKeepsItsCommitReadable() async throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }

        let migrations = taskAndTagMigrations()
        let db = try await Database(url: url, migrations: migrations)
        let started = AsyncStream<Void>.makeStream()
        let writerResult = RecordedValues<String>()
        _ = Task {
            do {
                try await db.write { tx in
                    try tx.insert(TaskRecord(id: 7, title: "saved before close", done: true))
                    started.continuation.yield(())
                    Thread.sleep(forTimeInterval: 0.5)
                }
                await writerResult.append("committed")
            } catch {
                await writerResult.append("failed: \(error)")
            }
        }

        try await withTimeout(.seconds(2)) {
            for await _ in started.stream { return }
        }
        let closeResult = RecordedValues<Bool>()
        _ = Task {
            await db.close()
            await closeResult.append(true)
        }
        try await waitUntil(.seconds(3)) {
            await closeResult.count() == 1
        }
        let closeReturned = await closeResult.count() == 1
        XCTAssertTrue(closeReturned, "close() must drain active work within the bounded wait")
        guard closeReturned else { return }

        try await waitUntil(.seconds(2)) {
            await writerResult.count() == 1
        }
        let writerOutcome = await writerResult.snapshot().first
        XCTAssertEqual(writerOutcome, "committed")

        try await withOpenDatabase(at: url, migrations: migrations) { reopened in
            let rows = try await reopened.fetch(TaskRecord.self)
            XCTAssertEqual(rows, [TaskRecord(id: 7, title: "saved before close", done: true)])
        }
    }

    #if os(macOS)
    func testKilledWriterLeavesAReadableFileWithoutItsUncommittedRows() async throws {
        let url = temporaryDatabaseURL()
        let readyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-data-writer-ready-\(UUID().uuidString)")
        defer {
            removeDatabaseFiles(at: url)
            try? FileManager.default.removeItem(at: readyURL)
        }

        let migrations = taskAndTagMigrations()
        try await withOpenDatabase(at: url, migrations: migrations) { db in
            try await db.insert(TaskRecord(id: 1, title: "committed before child", done: false))
        }

        let sqliteExecutable = URL(fileURLWithPath: "/usr/bin/sqlite3")
        guard FileManager.default.isExecutableFile(atPath: sqliteExecutable.path) else {
            throw XCTSkip("The sqlite3 command line tool is needed for the killed writer check")
        }

        let process = Process()
        let input = Pipe()
        process.executableURL = sqliteExecutable
        process.arguments = ["-batch", "-bail", url.path]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            try? input.fileHandleForWriting.close()
        }

        let readyCommand = readyURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let commands = """
        PRAGMA cache_size = 10;
        BEGIN IMMEDIATE;
        WITH RECURSIVE seq(i) AS (
            VALUES(1000)
            UNION ALL SELECT i + 1 FROM seq WHERE i < 1099
        )
        INSERT INTO tasks(id, title, done)
        SELECT i, printf('uncommitted-%01000d', i), 0 FROM seq;
        .shell touch '\(readyCommand)'
        """
        try input.fileHandleForWriting.write(contentsOf: Data((commands + "\n").utf8))

        let start = ProcessInfo.processInfo.systemUptime
        while !FileManager.default.fileExists(atPath: readyURL.path),
              ProcessInfo.processInfo.systemUptime - start < 5 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let writerReachedItsOpenTransaction = FileManager.default.fileExists(atPath: readyURL.path)
        guard writerReachedItsOpenTransaction else {
            Darwin.kill(process.processIdentifier, SIGKILL)
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            XCTFail("The child writer did not reach its uncommitted transaction")
            return
        }

        Darwin.kill(process.processIdentifier, SIGKILL)
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
        XCTAssertEqual(process.terminationStatus, Int32(SIGKILL))

        try await withOpenDatabase(at: url, migrations: migrations) { recovered in
            let rows = try await recovered.fetch(TaskRecord.self)
            XCTAssertEqual(rows, [TaskRecord(id: 1, title: "committed before child", done: false)])
        }
    }
    #endif
}
