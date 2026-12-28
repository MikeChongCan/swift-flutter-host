import Foundation

private func quoted(_ identifier: String) -> String {
    "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

extension Connection {
    func fetch<R: LocalRecord>(_ type: R.Type, _ query: SQL) throws -> [R] {
        let keyword = query.text.split(whereSeparator: \.isWhitespace).first?.uppercased()
        let full = keyword == "SELECT" || keyword == "WITH"
        let sql = full ? query : SQL(text: "SELECT * FROM \(quoted(R.table)) " + query.text, values: query.values)
        return try run(sql, readOnly: true).map { try decodeRow(type, $0) }
    }

    func count<R: LocalRecord>(_ type: R.Type, _ suffix: SQL) throws -> Int {
        let sql = SQL(text: "SELECT COUNT(*) AS n FROM (SELECT 1 FROM \(quoted(R.table)) \(suffix.text))", values: suffix.values)
        guard case let .integer(n) = try run(sql, readOnly: true).first?["n"], let count = Int(exactly: n) else {
            throw DatabaseError("Invalid row count", sql: sql.text)
        }
        return count
    }
}

/// Valid only during its synchronous write or migration closure.
public final class WriteTransaction {
    private var connection: Connection?
    init(_ connection: Connection) { self.connection = connection }
    func invalidate() { connection = nil }

    private func active() throws -> Connection {
        guard let connection, connection.inTransaction else {
            throw DatabaseError("The transaction is no longer active")
        }
        return connection
    }

    public func execute(_ sql: SQL) throws {
        _ = try active().run(sql)
    }

    public func fetch<R: LocalRecord>(_ type: R.Type, _ query: SQL = "") throws -> [R] {
        try active().fetch(type, query)
    }

    public func count<R: LocalRecord>(_ type: R.Type, _ suffix: SQL = "") throws -> Int {
        try active().count(type, suffix)
    }

    public func insert<R: LocalRecord>(_ row: R) throws { try put(row, upsert: false) }
    public func save<R: LocalRecord>(_ row: R) throws { try put(row, upsert: true) }

    private func fields<R: LocalRecord>(_ row: R) throws -> ([String: Value], Value) {
        let fields = try encodeRow(row)
        guard let id = fields["id"], id != .null else { throw DatabaseError("A record needs a non-null id column") }
        return (fields, id)
    }

    private func put<R: LocalRecord>(_ row: R, upsert: Bool) throws {
        let (fields, _) = try fields(row)
        let keys = fields.keys.sorted()
        let columns = keys.map(quoted).joined(separator: ", ")
        let placeholders = keys.map { _ in "?" }.joined(separator: ", ")
        var sql = "INSERT INTO \(quoted(R.table)) (\(columns)) VALUES (\(placeholders))"
        if upsert {
            let assignments = keys.filter { $0 != "id" }.map { "\(quoted($0)) = excluded.\(quoted($0))" }
            sql += " ON CONFLICT(id) DO " + (assignments.isEmpty ? "NOTHING" : "UPDATE SET " + assignments.joined(separator: ", "))
        }
        try execute(SQL(text: sql, values: keys.map { fields[$0]! }))
    }

    public func update<R: LocalRecord>(_ row: R) throws {
        let (fields, id) = try fields(row)
        let keys = fields.keys.filter { $0 != "id" }.sorted()
        guard !keys.isEmpty else { throw DatabaseError("No columns to update") }
        let assignments = keys.map { "\(quoted($0)) = ?" }.joined(separator: ", ")
        let sql = "UPDATE \(quoted(R.table)) SET \(assignments) WHERE id = ?"
        try execute(SQL(text: sql, values: keys.map { fields[$0]! } + [id]))
    }

    public func delete<R: LocalRecord>(_ row: R) throws {
        let (_, id) = try fields(row)
        try execute(SQL(text: "DELETE FROM \(quoted(R.table)) WHERE id = ?", values: [id]))
    }
}
