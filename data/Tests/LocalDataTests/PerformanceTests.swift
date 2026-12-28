import Foundation
import XCTest
import LocalData

@MainActor
final class PerformanceTests: XCTestCase {
    func testInsertTenThousandRowsInOneTransactionAndFetchAll() async throws {
        try await withMemoryDatabase(migrations: [benchMigration()]) { db in
            let insertStart = ProcessInfo.processInfo.systemUptime
            try await db.write { tx in
                for id in 0..<10_000 {
                    try tx.insert(BenchRecord(id: id, payload: "item-\(id)"))
                }
            }
            let insertMilliseconds = (ProcessInfo.processInfo.systemUptime - insertStart) * 1_000

            let fetchStart = ProcessInfo.processInfo.systemUptime
            let rows = try await db.fetch(BenchRecord.self, "ORDER BY id")
            let fetchMilliseconds = (ProcessInfo.processInfo.systemUptime - fetchStart) * 1_000

            XCTAssertEqual(rows.count, 10_000)
            XCTAssertEqual(rows.first, BenchRecord(id: 0, payload: "item-0"))
            XCTAssertEqual(rows.last, BenchRecord(id: 9_999, payload: "item-9999"))
            print(String(format: "BENCH LocalData insert_10000_ms=%.2f fetch_10000_ms=%.2f rows=%d", insertMilliseconds, fetchMilliseconds, rows.count))
        }
    }

    func testIndexedFetchReturnsFiftyRowsFromOneHundredThousand() async throws {
        try await withMemoryDatabase(migrations: [benchMigration(withIndex: true)]) { db in
            try await db.write { tx in
                for id in 0..<100_000 {
                    try tx.insert(BenchRecord(id: id, payload: "group-\(id % 1_000)"))
                }
            }

            let fetchStart = ProcessInfo.processInfo.systemUptime
            let target = "group-42"
            let rows = try await db.fetch(
                BenchRecord.self,
                "INDEXED BY bench_rows_payload_idx WHERE payload = \(target) ORDER BY id LIMIT 50"
            )
            let fetchMilliseconds = (ProcessInfo.processInfo.systemUptime - fetchStart) * 1_000

            XCTAssertEqual(rows.count, 50)
            XCTAssertEqual(rows.first?.id, 42)
            XCTAssertEqual(rows.last?.id, 49_042)
            print(String(format: "BENCH LocalData indexed_fetch_50_of_100000_ms=%.2f rows=%d", fetchMilliseconds, rows.count))
        }
    }
}
