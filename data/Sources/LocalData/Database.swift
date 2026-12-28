import Foundation

// A connection never leaves its serial queue. The only cross-queue operation,
// an in-memory backup, holds all queues in writer -> first reader -> second reader order.
private final class Worker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "LocalData.connection", qos: .userInitiated)
    private var connection: Connection?

    func perform<T: Sendable>(isolation: isolated (any Actor)? = #isolation, _ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result {
                    guard let connection else { throw DatabaseError.closed }
                    return try body(connection)
                })
            }
        }
    }

    func open(_ make: @escaping @Sendable () throws -> Connection) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result { connection = try make() })
            }
        }
    }

    // Do not expose a new generation on one reader while the other still
    // serves the previous generation. No reader ever acquires the writer.
    static func publish(_ writer: Connection, to readers: [Worker]) throws {
        guard !readers.isEmpty else { return }
        try readers[0].queue.sync {
            try readers[1].queue.sync {
                do {
                    for reader in readers {
                        guard let connection = reader.connection else { throw DatabaseError.closed }
                        try writer.copyCommittedState(to: connection)
                    }
                } catch {
                    for reader in readers { reader.connection = nil }
                    throw DatabaseError("Write committed but snapshots failed. Reopen the database.",
                                        sql: "backup", code: (error as? DatabaseError)?.code ?? 1)
                }
            }
        }
    }

    func close() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                connection = nil
                continuation.resume()
            }
        }
    }
}

public actor Database {
    private let writer = Worker()
    private let readers = [Worker(), Worker()]
    private let inMemory: Bool
    private var nextReader = 0
    private var closing = false
    private var closeTask: Task<Void, Never>?
    private var observers: [UUID: Observer] = [:]

    /// Omit the URL for a private, in-memory database.
    public init(url: URL? = nil, migrations: [Migration] = []) async throws {
        inMemory = url == nil
        try await writer.open {
            if let url {
                guard url.isFileURL else { throw DatabaseError("Expected a file URL") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let db = try Connection(url?.path ?? ":memory:")
            try db.prepare(migrations, fileBacked: url != nil)
            return db
        }
        for reader in readers {
            try await reader.open { try Connection(url?.path ?? ":memory:", reader: url != nil) }
        }
        if inMemory {
            try await writer.perform { [readers] in try Worker.publish($0, to: readers) }
        }
    }

    /// Drain accepted operations before releasing the SQLite handles.
    public func close() async {
        if let closeTask { return await closeTask.value }
        closing = true
        for observer in observers.values {
            observer.signal.finish(throwing: DatabaseError.closed)
            observer.cancellation.cancel()
        }
        observers.removeAll()
        let task = Task { [writer, readers] in
            await writer.close()
            for reader in readers { await reader.close() }
        }
        closeTask = task
        await task.value
    }

    private func read<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        guard !closing else { throw DatabaseError.closed }
        let reader = readers[nextReader]
        nextReader = (nextReader + 1) % readers.count
        return try await reader.perform(body)
    }

    public func fetch<R: Record>(_ type: R.Type, _ query: SQL = "") async throws -> [R] {
        try await read { try $0.fetch(type, query) }
    }

    public func count<R: Record>(_ type: R.Type, _ suffix: SQL = "") async throws -> Int {
        try await read { try $0.count(type, suffix) }
    }

    public func write<T: Sendable>(_ body: @escaping @Sendable (Transaction) throws -> T) async throws -> T {
        guard !closing else { throw DatabaseError.closed }
        let copies = inMemory ? readers : []
        let (value, changes) = try await writer.perform { connection in
            let value = try connection.transaction(body)
            try Worker.publish(connection, to: copies)
            return (value, connection.changes)
        }
        for id in observers.keys { observers[id]?.committed(changes) }
        return value
    }

    public func execute(_ sql: SQL) async throws { try await write { try $0.execute(sql) } }
    public func insert<R: Record>(_ row: R) async throws { try await write { try $0.insert(row) } }
    public func update<R: Record>(_ row: R) async throws { try await write { try $0.update(row) } }
    public func save<R: Record>(_ row: R) async throws { try await write { try $0.save(row) } }
    public func delete<R: Record>(_ row: R) async throws { try await write { try $0.delete(row) } }

    private struct Observer {
        let signal: AsyncThrowingStream<Void, Error>.Continuation
        let cancellation: Progress
        var tables: Set<String>?
        var pending = Changes()

        mutating func committed(_ changes: Changes) {
            if let tables {
                if changes.affects(tables) { signal.yield(()) }
            } else {
                pending.tables.formUnion(changes.tables)
                pending.schema = pending.schema || changes.schema
            }
        }

        mutating func watching(_ tables: Set<String>) {
            self.tables = tables
            if pending.affects(tables) { signal.yield(()) }
            pending = Changes()
        }
    }

    public nonisolated func observe<R: Record>(_ type: R.Type, _ query: SQL = "") -> AsyncThrowingStream<[R], Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let task = Task { await self.observe(type, query, output) }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private func observe<R: Record>(_ type: R.Type, _ query: SQL,
                                    _ output: AsyncThrowingStream<[R], Error>.Continuation) async {
        let id = UUID()
        let (events, signal) = AsyncThrowingStream<Void, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let cancellation = Progress(totalUnitCount: 1)
        observers[id] = Observer(signal: signal, cancellation: cancellation)
        defer { observers[id] = nil }
        signal.yield(())
        do {
            for try await _ in events {
                try Task.checkCancellation()
                // Remember any commits during the fetch until SQLite tells us
                // the dependencies, including the first read and changed views.
                observers[id]?.tables = nil
                let (rows, tables) = try await withTaskCancellationHandler {
                    try await read { try $0.observedFetch(type, query, cancellation: cancellation) }
                } onCancel: {
                    cancellation.cancel()
                }
                guard !closing else { throw DatabaseError.closed }
                observers[id]?.watching(tables)
                if case .terminated = output.yield(rows) { return }
            }
            output.finish()
        } catch {
            output.finish(throwing: closing ? DatabaseError.closed : error)
        }
    }
}
