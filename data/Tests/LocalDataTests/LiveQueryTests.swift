import LocalData
@testable import LocalDataUI
import XCTest

@MainActor
final class LiveQueryTests: XCTestCase {
    func testMissingLoadingValueQueryChangeAndError() async throws {
        let subscription = LiveQuerySubscription<TaskRecord>()
        guard case .failed(let error) = subscription.state(database: nil, suffix: "") else {
            return XCTFail("Missing environment was silent")
        }
        XCTAssertTrue(error.localizedDescription.contains(".localDatabase"))
        let db = try await Database(migrations: taskAndTagMigrations())
        try await db.insert(TaskRecord(id: 1, title: "first", done: true))
        guard case .loading = subscription.state(database: db, suffix: "") else {
            return XCTFail("Expected loading")
        }
        try await waitUntil {
            await MainActor.run {
                guard case .value(let rows) = subscription.state(database: db, suffix: "") else { return false }
                return rows.first?.title == "first"
            }
        }
        let invalid: SQL = "WHERE absent = 1"
        guard case .loading = subscription.state(database: db, suffix: invalid) else {
            return XCTFail("Previous result leaked into changed query")
        }
        try await waitUntil {
            await MainActor.run {
                guard case .failed(let error) = subscription.state(database: db, suffix: invalid) else { return false }
                return error is DatabaseError
            }
        }
        await db.close()
    }
}
