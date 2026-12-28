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
    func publish(_ writer: Connection, to readers: [Worker]) -> DatabaseError? {
        guard !readers.isEmpty else { return nil }
        return readers[0].queue.sync {
            readers[1].queue.sync {
                do {
                    for reader in readers {
                        guard let connection = reader.connection else { throw DatabaseError.closed }
                        try writer.copyCommittedState(to: connection)
                    }
                    return nil
                } catch {
                    // Stop writes already queued behind this one before they commit.
                    connection = nil
                    for reader in readers { reader.connection = nil }
                    return DatabaseError("Commit succeeded but in-memory snapshots failed. Database closed.",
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
    private var closedError: DatabaseError?
    private var closeTask: Task<Void, Never>?
    private var observers: [UUID: Observer] = [:]

    /// Omit the URL for a private, in-memory database.
    public init(url: URL? = nil, migrations: [Migration] = []) async throws {
        inMemory = url == nil
        try await writer.open {
            if let url {
                guard url.isFileURL, !url.hasDirectoryPath else { throw DatabaseError("Expected a database file URL") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let db = try Connection(url)
            try db.prepare(migrations, fileBacked: url != nil)
            return db
        }
        for reader in readers {
            try await reader.open { try Connection(url, reader: url != nil) }
        }
        if inMemory {
            try await writer.perform { [writer, readers] in
                if let error = writer.publish($0, to: readers) { throw error }
            }
        }
    }

    private func stop(_ error: DatabaseError) {
        closedError = error
        for observer in observers.values {
            observer.signal.finish(throwing: error)
            observer.cancellation.cancel()
        }
        observers.removeAll()
    }

    /// Drain accepted operations before releasing the SQLite handles.
    public func close() async {
        if let closeTask { return await closeTask.value }
        if closedError == nil { stop(.closed) }
        // The final file handle must be writable to checkpoint the WAL.
        // In memory, queued writes still need both readers for publication.
        let order = inMemory ? [writer] + readers : readers + [writer]
        let task = Task {
            for worker in order { await worker.close() }
        }
        closeTask = task
        await task.value
    }

    func read<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        guard closedError == nil else { throw DatabaseError.closed }
        let reader = readers[nextReader]
        nextReader = (nextReader + 1) % readers.count
        return try await reader.perform(body)
    }

    public func fetch<R: LocalRecord>(_ type: R.Type, _ query: SQL = "") async throws -> [R] {
        try await read { try $0.fetch(type, query) }
    }

    public func count<R: LocalRecord>(_ type: R.Type, _ suffix: SQL = "") async throws -> Int {
        try await read { try $0.count(type, suffix) }
    }

    public func write<T: Sendable>(_ body: @escaping @Sendable (WriteTransaction) throws -> T) async throws -> T {
        guard closedError == nil else { throw DatabaseError.closed }
        let copies = inMemory ? readers : []
        let (value, changes, failure) = try await writer.perform { [writer] connection in
            let value = try connection.transaction(body)
            let failure = writer.publish(connection, to: copies)
            return (value, connection.changes, failure)
        }
        if let failure {
            stop(failure)
            throw failure
        }
        for id in observers.keys { observers[id]?.committed(changes) }
        return value
    }

    public func execute(_ sql: SQL) async throws { try await write { try $0.execute(sql) } }
    public func insert<R: LocalRecord>(_ row: R) async throws { try await write { try $0.insert(row) } }
    public func update<R: LocalRecord>(_ row: R) async throws { try await write { try $0.update(row) } }
    public func save<R: LocalRecord>(_ row: R) async throws { try await write { try $0.save(row) } }
    public func delete<R: LocalRecord>(_ row: R) async throws { try await write { try $0.delete(row) } }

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

    public nonisolated func observe<R: LocalRecord>(_ type: R.Type, _ query: SQL = "") -> AsyncThrowingStream<[R], Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let task = Task { await self.observe(type, query, output) }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private func observe<R: LocalRecord>(_ type: R.Type, _ query: SQL,
                                    _ output: AsyncThrowingStream<[R], Error>.Continuation) async {
        guard closedError == nil else {
            output.finish(throwing: DatabaseError.closed)
            return
        }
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
                if let closedError { throw closedError }
                observers[id]?.watching(tables)
                if case .terminated = output.yield(rows) { return }
            }
            output.finish()
        } catch {
            output.finish(throwing: closedError ?? error)
        }
    }
}
