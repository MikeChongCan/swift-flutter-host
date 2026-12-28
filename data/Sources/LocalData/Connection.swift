import Foundation
import SQLite3

public struct DatabaseError: Error, Sendable, LocalizedError {
    public let code: Int32
    public let message: String
    public let sql: String
    public var errorDescription: String? { "SQLite \(code): \(message) [\(sql)]" }

    init(_ message: String, sql: String = "", code: Int32 = SQLITE_MISUSE) {
        self.message = message
        self.sql = sql
        self.code = code
    }

    static let closed = DatabaseError("Database is closed")
}

// SQLite calls the authorizer synchronously on the connection's queue. Keep it
// installed through step, since SQLite may recompile after a schema change.
private final class Access {
    var reads: Set<String> = []
    var writes: Set<String> = []
    var schema = false
    var internalSQL = false

    func authorize(_ action: Int32, _ first: UnsafePointer<CChar>?) -> Int32 {
        if internalSQL { return SQLITE_OK }
        switch action {
        case SQLITE_TRANSACTION, SQLITE_SAVEPOINT, SQLITE_ATTACH, SQLITE_DETACH, SQLITE_PRAGMA,
             SQLITE_CREATE_TEMP_TABLE, SQLITE_CREATE_TEMP_VIEW, SQLITE_CREATE_TEMP_TRIGGER, SQLITE_CREATE_TEMP_INDEX:
            return SQLITE_DENY
        case SQLITE_READ:
            if let first { reads.insert(String(cString: first).lowercased()) }
        case SQLITE_INSERT, SQLITE_UPDATE, SQLITE_DELETE:
            if let first {
                let table = String(cString: first).lowercased()
                if table == "_localdata_migrations" { return SQLITE_DENY }
                writes.insert(table)
            }
        case SQLITE_CREATE_TABLE, SQLITE_DROP_TABLE, SQLITE_ALTER_TABLE, SQLITE_DROP_VIEW,
             SQLITE_CREATE_VIEW, SQLITE_DROP_TRIGGER, SQLITE_CREATE_TRIGGER:
            schema = true
        default: break
        }
        return SQLITE_OK
    }
}

struct Changes: Sendable {
    var tables: Set<String> = []
    var schema = false

    func affects(_ reads: Set<String>) -> Bool {
        schema || !tables.isDisjoint(with: reads)
    }
}

final class Connection {
    private let handle: OpaquePointer
    private let access = Access()
    private(set) var changes = Changes()
    var reads: Set<String> { access.reads }
    var inTransaction: Bool { sqlite3_get_autocommit(handle) == 0 }

    init(_ url: URL?, reader: Bool = false) throws {
        var db: OpaquePointer?
        let flags = reader ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let result: Int32
        if let url {
            result = try url.withUnsafeFileSystemRepresentation { file in
                guard let file else { throw DatabaseError("Invalid database file path") }
                return sqlite3_open_v2(file, &db, flags, nil)
            }
        } else {
            result = sqlite3_open_v2(":memory:", &db, flags, nil)
        }
        guard result == SQLITE_OK, let db else {
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            throw DatabaseError(message, sql: "open", code: result)
        }
        handle = db
        sqlite3_busy_timeout(db, 5000)
        let rc = sqlite3_set_authorizer(db, { context, action, first, _, _, _ in
            guard let context else { return SQLITE_DENY }
            return Unmanaged<Access>.fromOpaque(context).takeUnretainedValue().authorize(action, first)
        }, Unmanaged.passUnretained(access).toOpaque())
        guard rc == SQLITE_OK else { throw failure("authorizer") }
        try control("PRAGMA foreign_keys = ON")
    }

    deinit { sqlite3_close(handle) }

    func enableWAL() throws {
        guard try control("PRAGMA journal_mode = WAL").first?["journal_mode"] == .text("wal") else {
            throw DatabaseError("Could not enable WAL")
        }
        // Apple's SQLite keeps the sidecars even after a successful checkpoint
        // by default. Ask SQLite itself to remove them on the last close.
        var persist: Int32 = 0
        let code = sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &persist)
        guard code == SQLITE_OK else {
            throw DatabaseError(String(cString: sqlite3_errstr(code)), sql: "SQLITE_FCNTL_PERSIST_WAL", code: code)
        }
    }

    // A private :memory: connection has no WAL. Copy the last commit to
    // each reader while the writer is between transactions.
    func copyCommittedState(to reader: Connection) throws {
        guard let backup = sqlite3_backup_init(reader.handle, "main", handle, "main") else {
            throw reader.failure("backup")
        }
        let rc = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard rc == SQLITE_DONE && finish == SQLITE_OK else { throw reader.failure("backup") }
    }

    func observedFetch<R: LocalRecord>(_ type: R.Type, _ query: SQL, cancellation: Progress) throws -> ([R], Set<String>) {
        guard !cancellation.isCancelled else { throw CancellationError() }
        sqlite3_progress_handler(handle, 1000, { context in
            guard let context else { return 1 }
            return Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue().isCancelled ? 1 : 0
        }, Unmanaged.passUnretained(cancellation).toOpaque())
        defer {
            sqlite3_progress_handler(handle, 0, nil, nil)
            withExtendedLifetime(cancellation) {}
        }
        return (try fetch(type, query), reads)
    }

    private func failure(_ sql: String, runtime: Bool = false) -> DatabaseError {
        let code = sqlite3_extended_errcode(handle)
        // A trigger or SQL function can include arbitrary input in its error.
        let message = runtime ? sqlite3_errstr(code) : sqlite3_errmsg(handle)
        return DatabaseError(String(cString: message!), sql: sql, code: code)
    }

    @discardableResult
    func control(_ sql: SQL) throws -> [[String: Value]] {
        access.internalSQL = true
        defer { access.internalSQL = false }
        return try run(sql)
    }

    func transaction<T>(_ body: (WriteTransaction) throws -> T) throws -> T {
        changes = Changes()
        try control("BEGIN IMMEDIATE")
        let tx = WriteTransaction(self)
        defer { tx.invalidate() }
        do {
            let value = try body(tx)
            try control("COMMIT")
            return value
        } catch {
            if sqlite3_get_autocommit(handle) == 0 { try control("ROLLBACK") }
            throw error
        }
    }

    func run(_ sql: SQL, readOnly: Bool = false) throws -> [[String: Value]] {
        let text = sql.text
        guard !text.utf8.contains(0) else { throw DatabaseError("NUL in SQL", sql: text) }
        access.reads = []
        access.writes = []
        access.schema = false
        var statement: OpaquePointer?
        let before = sqlite3_total_changes(handle)
        defer {
            // OR FAIL can preserve earlier rows. A RETURNING statement may
            // also finish writing during finalize after a row decoding error.
            sqlite3_finalize(statement)
            if sqlite3_total_changes(handle) != before { changes.tables.formUnion(access.writes) }
        }
        try text.withCString { source in
            var tail: UnsafePointer<CChar>?
            guard sqlite3_prepare_v2(handle, source, -1, &statement, &tail) == SQLITE_OK else {
                throw failure(text)
            }
            guard statement != nil, let tail, String(cString: tail).allSatisfy(\.isWhitespace) else {
                throw DatabaseError("Expected one SQL statement", sql: text)
            }
        }
        guard !readOnly || sqlite3_stmt_readonly(statement) != 0 else {
            throw DatabaseError("Expected a read-only query", sql: text)
        }
        guard sqlite3_bind_parameter_count(statement) == sql.values.count else {
            throw DatabaseError("Use interpolation for every SQL parameter", sql: text)
        }
        for (offset, value) in sql.values.enumerated() {
            let index = Int32(offset + 1)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let rc: Int32
            switch value {
            case .null: rc = sqlite3_bind_null(statement, index)
            case .integer(let n): rc = sqlite3_bind_int64(statement, index, n)
            case .real(let n):
                guard !n.isNaN else { throw DatabaseError("SQLite cannot store NaN", sql: text) }
                rc = sqlite3_bind_double(statement, index, n)
            case .text(let s):
                guard let size = Int32(exactly: s.utf8.count) else { throw DatabaseError("Text too large", sql: text) }
                rc = sqlite3_bind_text(statement, index, s, size, transient)
            case .blob(let data):
                guard let size = Int32(exactly: data.count) else { throw DatabaseError("Blob too large", sql: text) }
                rc = data.isEmpty ? sqlite3_bind_zeroblob(statement, index, 0) : data.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, size, transient)
                }
            }
            guard rc == SQLITE_OK else { throw failure(text, runtime: true) }
        }
        var result: [[String: Value]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                var row: [String: Value] = [:]
                for i in 0..<sqlite3_column_count(statement) {
                    let key = String(cString: sqlite3_column_name(statement, i))
                    guard row[key] == nil else { throw DatabaseError("Alias duplicate result columns", sql: text) }
                    switch sqlite3_column_type(statement, i) {
                    case SQLITE_INTEGER: row[key] = .integer(sqlite3_column_int64(statement, i))
                    case SQLITE_FLOAT: row[key] = .real(sqlite3_column_double(statement, i))
                    case SQLITE_TEXT:
                        let bytes = sqlite3_column_text(statement, i)
                        let count = Int(sqlite3_column_bytes(statement, i))
                        row[key] = .text(String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self))
                    case SQLITE_BLOB:
                        let bytes = sqlite3_column_blob(statement, i)
                        let count = Int(sqlite3_column_bytes(statement, i))
                        row[key] = .blob(bytes.map { Data(bytes: $0, count: count) } ?? Data())
                    default: row[key] = .null
                    }
                }
                result.append(row)
            case SQLITE_DONE:
                if access.schema { changes.schema = true }
                return result
            default:
                throw failure(text, runtime: true)
            }
        }
    }
}
