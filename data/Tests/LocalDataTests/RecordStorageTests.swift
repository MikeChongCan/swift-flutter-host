import XCTest
import LocalData

@MainActor
final class RecordStorageTests: XCTestCase {
    func testCodableValuesRoundTripAtSupportedExtremes() async throws {
        let expected = ValueRecord(
            id: "row-👩🏽‍💻",
            minimumInteger: .min,
            maximumInteger: .max,
            minimumDouble: -.greatestFiniteMagnitude,
            maximumDouble: .greatestFiniteMagnitude,
            tinyDouble: .leastNonzeroMagnitude,
            flag: true,
            text: "Emoji 🐈‍⬛, 日本語, newline\n, and apostrophe: '",
            bytes: Data([0x00, 0x01, 0x7F, 0xFF]),
            emptyBytes: Data(),
            dateValue: Date(timeIntervalSinceReferenceDate: 42.25),
            uuidValue: UUID(uuidString: "01234567-89ab-cdef-0123-456789abcdef")!,
            urlValue: URL(string: "https://example.invalid/p/%F0%9F%90%88?x=1&y=two")!,
            optionalText: nil,
            priority: .urgent,
            details: NestedDetails(
                note: "nested 🧪",
                values: [.min, 0, .max],
                child: NestedChild(enabled: false)
            )
        )
        let presentOptional = ValueRecord(
            id: "row-with-optional",
            minimumInteger: expected.minimumInteger,
            maximumInteger: expected.maximumInteger,
            minimumDouble: expected.minimumDouble,
            maximumDouble: expected.maximumDouble,
            tinyDouble: expected.tinyDouble,
            flag: expected.flag,
            text: expected.text,
            bytes: expected.bytes,
            emptyBytes: expected.emptyBytes,
            dateValue: expected.dateValue,
            uuidValue: expected.uuidValue,
            urlValue: expected.urlValue,
            optionalText: "present 🪲",
            priority: expected.priority,
            details: expected.details
        )

        try await withMemoryDatabase(migrations: [valueRecordMigration()]) { db in
            try await db.insert(expected)
            try await db.insert(presentOptional)

            let rows = try await db.fetch(ValueRecord.self, "WHERE id = \(expected.id)")
            XCTAssertEqual(rows, [expected])
            let optionalRows = try await db.fetch(ValueRecord.self, "WHERE id = \(presentOptional.id)")
            XCTAssertEqual(optionalRows, [presentOptional])

            let dates = try await db.fetch(
                DateStorageProbe.self,
                "SELECT id, dateValue FROM value_records WHERE id = \(expected.id)"
            )
            XCTAssertEqual(dates.first?.dateValue, 42.25, "Date storage is seconds since the 2001 reference date")

            let uuids = try await db.fetch(
                UUIDStorageProbe.self,
                "SELECT id, uuidValue FROM value_records WHERE id = \(expected.id)"
            )
            XCTAssertEqual(uuids.first?.uuidValue, expected.uuidValue.uuidString)
            XCTAssertEqual(uuids.first?.uuidValue, uuids.first?.uuidValue.uppercased())
        }
    }

    func testCRUDAndBoundedStringInterpolation() async throws {
        let injected = "' OR 1=1 --"
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            try await db.insert(TaskRecord(id: 1, title: "ordinary", done: false))
            try await db.insert(TaskRecord(id: 2, title: injected, done: false))

            let matching = try await db.fetch(TaskRecord.self, "WHERE title = \(injected)")
            XCTAssertEqual(matching.map(\.id), [2], "Interpolated values must be bound, not treated as SQL")

            try await db.update(TaskRecord(id: 2, title: "updated", done: true))
            let updated = try await db.fetch(TaskRecord.self, "WHERE id = \(2)")
            XCTAssertEqual(updated.first?.title, "updated")
            let doneCount = try await db.count(TaskRecord.self, "WHERE done = \(true)")
            XCTAssertEqual(doneCount, 1)

            try await db.save(TaskRecord(id: 3, title: "saved", done: false))
            try await db.save(TaskRecord(id: 3, title: "saved again", done: true))
            let saved = try await db.fetch(TaskRecord.self, "WHERE id = \(3)")
            XCTAssertEqual(saved.first?.title, "saved again")

            try await db.delete(TaskRecord(id: 3, title: "ignored", done: false))
            let remainingCount = try await db.count(TaskRecord.self)
            XCTAssertEqual(remainingCount, 2)
        }
    }

    func testDatabaseErrorsKeepSQLAndOmitBoundValues() async throws {
        let privateValue = "private-sentinel-🛑"
        try await withMemoryDatabase(migrations: taskAndTagMigrations()) { db in
            do {
                _ = try await db.fetch(
                    TaskRecord.self,
                    "SELECT * FROM absent_table WHERE title = \(privateValue)"
                )
                XCTFail("A query against a missing table should fail")
            } catch let error as DatabaseError {
                XCTAssertNotEqual(error.code, 0)
                XCTAssertTrue(error.sql.contains("absent_table"))
                XCTAssertFalse(error.sql.contains(privateValue))
                XCTAssertFalse(error.message.contains(privateValue))
            }
        }
    }
}
