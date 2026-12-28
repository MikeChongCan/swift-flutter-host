import Foundation
import LocalData

struct ValueRecord: LocalRecord, Equatable {
    static let table = "value_records"

    let id: String
    let minimumInteger: Int
    let maximumInteger: Int
    let minimumDouble: Double
    let maximumDouble: Double
    let tinyDouble: Double
    let flag: Bool
    let text: String
    let bytes: Data
    let emptyBytes: Data
    let dateValue: Date
    let uuidValue: UUID
    let urlValue: URL
    let optionalText: String?
    let priority: TestPriority
    let details: NestedDetails
}

enum TestPriority: String, Codable, Sendable, Equatable {
    case normal
    case urgent
}

struct NestedDetails: Codable, Sendable, Equatable {
    let note: String
    let values: [Int]
    let child: NestedChild?
}

struct NestedChild: Codable, Sendable, Equatable {
    let enabled: Bool
}

struct TaskRecord: LocalRecord, Equatable {
    static let table = "tasks"

    let id: Int
    let title: String
    let done: Bool
}

struct TagRecord: LocalRecord, Equatable {
    static let table = "tags"

    let id: Int
    let taskID: Int
    let value: String
}

struct TaskTagRecord: LocalRecord, Equatable {
    static let table = "tasks"

    let id: Int
    let title: String
    let tag: String?
}

struct DateStorageProbe: LocalRecord {
    static let table = "value_records"

    let id: String
    let dateValue: Double
}

struct UUIDStorageProbe: LocalRecord {
    static let table = "value_records"

    let id: String
    let uuidValue: String
}

struct MigrationMarker: LocalRecord, Equatable {
    static let table = "migration_marker"

    let id: Int
    let value: String
}

struct FutureMarker: LocalRecord, Equatable {
    static let table = "future_marker"

    let id: Int
    let value: String
}

struct BenchRecord: LocalRecord, Equatable {
    static let table = "bench_rows"

    let id: Int
    let payload: String
}

enum LocalDataTestFailure: Error, Sendable {
    case unexpectedRows
    case migrationAbort
}

func valueRecordMigration() -> Migration {
    Migration("values.v1") { tx in
        try tx.execute("""
        CREATE TABLE value_records (
            id TEXT PRIMARY KEY NOT NULL,
            minimumInteger INTEGER NOT NULL,
            maximumInteger INTEGER NOT NULL,
            minimumDouble REAL NOT NULL,
            maximumDouble REAL NOT NULL,
            tinyDouble REAL NOT NULL,
            flag INTEGER NOT NULL,
            text TEXT NOT NULL,
            bytes BLOB NOT NULL,
            emptyBytes BLOB NOT NULL,
            dateValue REAL NOT NULL,
            uuidValue TEXT NOT NULL,
            urlValue TEXT NOT NULL,
            optionalText TEXT,
            priority TEXT NOT NULL,
            details TEXT NOT NULL
        )
        """)
    }
}

func taskAndTagMigrations() -> [Migration] {
    [
        Migration("tasks.v1") { tx in
            try tx.execute("""
            CREATE TABLE tasks (
                id INTEGER PRIMARY KEY NOT NULL,
                title TEXT NOT NULL,
                done INTEGER NOT NULL
            )
            """)
        },
        Migration("tags.v1") { tx in
            try tx.execute("""
            CREATE TABLE tags (
                id INTEGER PRIMARY KEY NOT NULL,
                taskID INTEGER NOT NULL,
                value TEXT NOT NULL
            )
            """)
        },
    ]
}

func benchMigration(withIndex: Bool = false) -> Migration {
    Migration(withIndex ? "bench.v1.indexed" : "bench.v1") { tx in
        try tx.execute("""
        CREATE TABLE bench_rows (
            id INTEGER PRIMARY KEY NOT NULL,
            payload TEXT NOT NULL
        )
        """)
        if withIndex {
            try tx.execute("CREATE INDEX bench_rows_payload_idx ON bench_rows(payload)")
        }
    }
}

func temporaryDatabaseURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("local-data-\(UUID().uuidString)")
        .appendingPathExtension("sqlite")
}

func removeDatabaseFiles(at url: URL) {
    let paths = [url.path, url.path + "-wal", url.path + "-shm"]
    for path in paths {
        try? FileManager.default.removeItem(atPath: path)
    }
}

func withMemoryDatabase<Result>(
    migrations: [Migration],
    perform: @Sendable (Database) async throws -> Result
) async throws -> Result {
    try await withOpenDatabase(at: nil, migrations: migrations, perform: perform)
}

func withFileDatabase<Result>(
    at url: URL,
    migrations: [Migration],
    perform: @Sendable (Database) async throws -> Result
) async throws -> Result {
    defer { removeDatabaseFiles(at: url) }
    return try await withOpenDatabase(at: url, migrations: migrations, perform: perform)
}

func withOpenDatabase<Result>(
    at url: URL?,
    migrations: [Migration],
    perform: @Sendable (Database) async throws -> Result
) async throws -> Result {
    let db = try await Database(url: url, migrations: migrations)
    do {
        let result = try await perform(db)
        await db.close()
        return result
    } catch {
        await db.close()
        throw error
    }
}

enum BoundedWaitFailure: Error {
    case timedOut
}

func withTimeout<Value: Sendable>(
    _ timeout: Duration = .seconds(2),
    operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(for: timeout)
            throw BoundedWaitFailure.timedOut
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else {
            throw BoundedWaitFailure.timedOut
        }
        return result
    }
}

actor RecordedValues<Value: Sendable> {
    private var values: [Value] = []

    func append(_ value: Value) {
        values.append(value)
    }

    func count() -> Int {
        values.count
    }

    func snapshot() -> [Value] {
        values
    }
}

func waitUntil(
    _ timeout: Duration = .seconds(2),
    condition: @escaping @Sendable () async -> Bool
) async throws {
    try await withTimeout(timeout) {
        while !(await condition()) {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

func recordRows<Element: Sendable>(
    _ stream: AsyncThrowingStream<Element, Error>,
    into values: RecordedValues<Element>,
    finished: RecordedValues<Bool>? = nil
) -> Task<Void, Never> {
    Task {
        do {
            for try await element in stream {
                await values.append(element)
            }
        } catch {
            // Stream failure is asserted by APIs that consume a throwing stream directly.
        }
        await finished?.append(true)
    }
}

func stopRecording(
    _ task: Task<Void, Never>,
    finished: RecordedValues<Bool>
) async throws {
    task.cancel()
    try await waitUntil {
        await finished.count() == 1
    }
}
