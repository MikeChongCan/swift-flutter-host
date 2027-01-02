import CHost
import Dispatch
import Foundation
import LocalData
import LocalDataUI
import _SwiftUICore

@MainActor func makeLocalDataScene(_ backend: any RenderBackend) -> ViewGraph {
    ViewGraph(rootView: LocalDataProbeView(), backend: backend)
}

private struct ProbeRow: LocalRecord, Equatable {
    static let table = "probe"
    let id: Int
    let title: String
}

private let original = ProbeRow(id: 1, title: "Before")
private let committed = ProbeRow(id: 1, title: "After")
private let migrations = [
    Migration("create") { tx in
        try tx.execute("CREATE TABLE probe(id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
        try tx.insert(original)
        try tx.insert(ProbeRow(id: 2, title: "Other"))
    },
    Migration("index") { tx in
        try tx.execute("CREATE INDEX probe_title ON probe(title)")
    }
]

private enum ProbeError: Error {
    case rollback, writerTimeout, noInitialValue, noRefresh
}

private struct LiveRows: View {
    @LiveQuery(ProbeRow.self, "WHERE id = 1") private var rows: LiveQueryState<ProbeRow>
    let rendered: AsyncStream<String>.Continuation

    var body: some View {
        let label = label
        Text(verbatim: label)
            .onChange(of: label, initial: true) { _, value in
                if value != "Loading" { rendered.yield(value) }
            }
    }

    private var label: String {
        switch rows {
        case .loading: return "Loading"
        case .failed(let error): return "Query failed: \(error)"
        case .value(let rows): return rows.map(\.title).joined(separator: ",")
        }
    }
}

struct LocalDataProbeView: View {
    @State private var database: Database?
    @State private var result = "LocalData"
    @State private var events = AsyncStream<String>.makeStream()

    var body: some View {
        VStack {
            Text(verbatim: result)
            if let database {
                LiveRows(rendered: events.continuation).localDatabase(database)
            }
        }
        .task { await run() }
    }

    private func run() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("probe.sqlite")
        var passed = 0
        var total = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            total += 1
            if ok { passed += 1 }
            sf_log("GATE local-data \(name) \(ok ? "PASS" : "FAIL") \(detail)")
        }

        var active: Database?
        do {
            let db = try await Database(url: file, migrations: migrations)
            active = db
            let count = try await db.count(ProbeRow.self)
            check("migrations", count == 2, "rows=\(count)")
            let indexed = try await db.fetch(ProbeRow.self,
                "SELECT * FROM probe INDEXED BY probe_title WHERE title = \(original.title)")
            check("indexed-fetch", indexed == [original], "matches=\(indexed.count)")

            // Wait for a real view update on each side of the commit. A fresh
            // subscription after the write would not prove live invalidation.
            let output = events.continuation
            let timeout = Task {
                try await Task.sleep(for: .seconds(15))
                output.finish()
            }
            defer { timeout.cancel() }
            var labels = events.stream.makeAsyncIterator()
            database = db
            guard let before = await labels.next(), before == original.title else { throw ProbeError.noInitialValue }
            let concurrent = try await readDuringWrite(db)
            check("wal-readers", concurrent, "both readers saw the previous commit=\(concurrent)")
            guard let after = await labels.next() else { throw ProbeError.noRefresh }
            check("live-query", after == committed.title, "\(before) -> \(after)")
            database = nil

            var rolledBack = false
            do {
                try await db.write { tx in
                    try tx.delete(committed)
                    throw ProbeError.rollback
                }
            } catch ProbeError.rollback { rolledBack = true }
            let rows = try await db.fetch(ProbeRow.self, "WHERE id = 1")
            check("rollback", rolledBack && rows == [committed], "rows=\(rows.count)")
            await db.close()
            let reopened = try await Database(url: file, migrations: migrations)
            active = reopened
            let saved = try await reopened.fetch(ProbeRow.self, "ORDER BY id")
            check("reopen", saved == [committed, ProbeRow(id: 2, title: "Other")], "rows=\(saved.count)")
        } catch {
            check("run", false, String(describing: error))
        }
        database = nil
        events.continuation.finish()
        await active?.close()
        do { try FileManager.default.removeItem(at: directory) }
        catch { check("cleanup", false, String(describing: error)) }
        result = "GATE local-data DONE \(passed)/\(total)"
        sf_log(result)
    }
}

// Only the SQLite writer queue waits, with a deadline. Neither reader nor
// the main actor needs the writer to make progress.
private func readDuringWrite(_ db: Database) async throws -> Bool {
    let started = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let writer = Task {
        defer { started.continuation.finish() }
        try await db.write { tx in
            try tx.update(committed)
            started.continuation.yield(())
            guard release.wait(timeout: .now() + 5) == .success else { throw ProbeError.writerTimeout }
        }
    }
    var snapshotsMatch = false
    for await _ in started.stream {
        defer { release.signal() }
        async let first = db.fetch(ProbeRow.self, "WHERE id = 1")
        async let second = db.fetch(ProbeRow.self, "WHERE id = 1")
        let (a, b) = try await (first, second)
        snapshotsMatch = a == [original] && b == [original]
        break
    }
    try await writer.value
    return snapshotsMatch
}
