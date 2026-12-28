import XCTest
import LocalData

@MainActor
final class MigrationTests: XCTestCase {
    func testThrownMigrationStepRollsBackAndCanBeRetried() async throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }

        let baseline = Migration("baseline.v1") { tx in
            try tx.execute("""
            CREATE TABLE migration_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO migration_marker(id, value) VALUES (1, 'baseline')")
        }
        let broken = Migration("retry.v2") { tx in
            try tx.execute("""
            CREATE TABLE future_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO future_marker(id, value) VALUES (2, 'partial')")
            throw LocalDataTestFailure.migrationAbort
        }

        var didFail = false
        do {
            let unexpected = try await Database(url: url, migrations: [baseline, broken])
            await unexpected.close()
        } catch {
            didFail = true
        }
        XCTAssertTrue(didFail, "A thrown migration must fail database initialization")

        let retry = Migration("retry.v2") { tx in
            try tx.execute("""
            CREATE TABLE future_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO future_marker(id, value) VALUES (2, 'complete')")
        }
        try await withOpenDatabase(at: url, migrations: [baseline, retry]) { db in
            let baselineRows = try await db.fetch(MigrationMarker.self)
            let futureRows = try await db.fetch(FutureMarker.self)
            XCTAssertEqual(baselineRows.map(\.value), ["baseline"])
            XCTAssertEqual(futureRows.map(\.value), ["complete"])
        }
    }

    func testSQLiteMigrationErrorRollsBackStepBeforeRetry() async throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }

        let baseline = Migration("sql-baseline.v1") { tx in
            try tx.execute("""
            CREATE TABLE migration_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
        }
        let invalidSQL = Migration("sql-retry.v2") { tx in
            try tx.execute("CREATE TABLE")
        }

        do {
            let unexpected = try await Database(url: url, migrations: [baseline, invalidSQL])
            await unexpected.close()
            XCTFail("Invalid migration SQL must fail")
        } catch let error as DatabaseError {
            XCTAssertNotEqual(error.code, 0)
            XCTAssertTrue(error.sql.contains("CREATE TABLE"))
        }

        let correctedSQL = Migration("sql-retry.v2") { tx in
            try tx.execute("""
            CREATE TABLE future_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO future_marker(id, value) VALUES (3, 'recovered')")
        }
        try await withOpenDatabase(at: url, migrations: [baseline, correctedSQL]) { db in
            let rows = try await db.fetch(FutureMarker.self)
            XCTAssertEqual(rows, [FutureMarker(id: 3, value: "recovered")])
        }
    }

    func testOlderMigrationListRejectsNewerDatabaseWithoutChangingIt() async throws {
        let url = temporaryDatabaseURL()
        defer { removeDatabaseFiles(at: url) }

        let baseline = Migration("version.v1") { tx in
            try tx.execute("""
            CREATE TABLE migration_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO migration_marker(id, value) VALUES (1, 'base')")
        }
        let future = Migration("version.v2") { tx in
            try tx.execute("""
            CREATE TABLE future_marker (
                id INTEGER PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            )
            """)
            try tx.execute("INSERT INTO future_marker(id, value) VALUES (2, 'future')")
        }

        let newerDB = try await Database(url: url, migrations: [baseline, future])
        await newerDB.close()

        var rejection: Error?
        do {
            let unexpected = try await Database(url: url, migrations: [baseline])
            await unexpected.close()
        } catch {
            rejection = error
        }
        XCTAssertNotNil(rejection, "An older app must reject a database with an unknown migration")
        let detail = String(describing: rejection).lowercased()
        XCTAssertTrue(
            detail.contains("newer") || detail.contains("version.v2") || detail.contains("unknown"),
            "The failure should identify the newer or unknown migration: \(detail)"
        )

        try await withOpenDatabase(at: url, migrations: [baseline, future]) { reopened in
            let baseRows = try await reopened.fetch(MigrationMarker.self)
            let futureRows = try await reopened.fetch(FutureMarker.self)
            XCTAssertEqual(baseRows.map(\.value), ["base"])
            XCTAssertEqual(futureRows.map(\.value), ["future"])
        }
    }
}
