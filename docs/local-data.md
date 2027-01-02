# LocalData

Use LocalData for new local stores shared by iOS, Android and Windows apps. The same Swift models, queries and migrations work against ordinary SQLite files. The popular Swift SQLite packages we considered lack official support for both Android and Windows. LocalData calls SQLite directly. It has no ORM, code generator or model macros.

The existing SwiftData compatibility module remains available for small JSON stores off Apple platforms. It gets no more features. Moving those files requires an explicit import.

## Add the package

On Apple platforms, point Xcode at the checkout’s `data` folder, or add this dependency to a Swift package, adjusting the relative path.

```swift
// dependencies
.package(path: "../swift-flutter-host/data")
// target dependencies
.product(name: "LocalData", package: "data"),
.product(name: "LocalDataUI", package: "data")
```

A logic target needs only LocalData. LocalDataUI imports the platform’s SwiftUI. The package requires Swift 6, iOS 17 or macOS 14. You can copy `data/Package.swift`, `data/Sources` and `data/Tests` into a local folder named `data` and include the repository licence. A SwiftPM Git dependency selects the root manifest. The root package here is FlutterBackend, so a Git URL alone does not select this subpackage.

On Android and Windows import the modules from the [prebuilt archives](prebuilt.md). Source builds off Apple platforms use the adjacent engine’s SQLite3 and SwiftUI products.

For a complete app, see [Todo](../examples/todo/README.md). Its [SQLite store](../examples/todo/Packages/TodoCore/Sources/TodoCore/SQLiteTodoStorage.swift) imports legacy JSON into a temporary database, closes it and checks that the WAL is gone before moving the file into place. A failed transaction leaves the JSON available for the next launch. The [observable store](../examples/todo/Packages/TodoCore/Sources/TodoCore/TodoStore.swift) serializes edits and waits for a successful commit before updating reminders.

## A notes list

Open the database once at app startup. Pass a file URL in Application Support to `openNotes(at:)`, show any opening error, then present `NotesRoot(db: db)`. Call `try await addNote("Bread", to: db)` from a save action. For an in-memory store omit the URL argument to `Database`.

```swift
import Foundation
import SwiftUI
import LocalData
import LocalDataUI

struct Note: LocalRecord {
    static let table = "notes"
    let id: UUID
    var title: String
}

func openNotes(at url: URL) async throws -> Database {
    let db = try await Database(url: url, migrations: [
        Migration("notes") { tx in
            try tx.execute("CREATE TABLE notes (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL)")
        },
        Migration("title index") { tx in
            try tx.execute("CREATE INDEX notes_by_title ON notes(title)")
        }
    ])
    return db
}

func addNote(_ title: String, to db: Database) async throws -> [Note] {
    try await db.write { tx in
        try tx.insert(Note(id: UUID(), title: title))
        return try tx.fetch(Note.self, "WHERE title = \(title)")
    }
}

struct Notes: View {
    @LiveQuery(Note.self, "ORDER BY title") var notes: LiveQueryState<Note>

    var body: some View {
        switch notes {
        case .loading: ProgressView()
        case .failed(let error): Text(error.localizedDescription)
        case .value(let rows): List(rows) { Text($0.title) }
        }
    }
}

struct NotesRoot: View {
    let db: Database
    var body: some View { Notes().localDatabase(db) }
}
```

Each migration runs synchronously in its own transaction together with its entry in `_localdata_migrations`. Append steps with unique, permanent names. Do not edit a shipped step. A failed step rolls back and can be retried. Earlier commits remain. Opening checks that the recorded names are an exact prefix of the supplied list before changing the journal mode or running any migration. An unknown or reordered step fails the open. Use the newer app to read a newer file.

If two processes open the same file during an upgrade, each checks the history again after it acquires SQLite's writer lock. This skips steps committed by the other process and rejects incompatible histories before applying another step. A writer that holds the lock longer than the busy timeout can still cause the other open to fail.

## Rows and SQL

Use a keyed Codable value with a nonoptional primary key encoded as `id`. The other coding keys name the columns. Match the SQLite affinity to the representation below.

| Swift column | SQLite representation |
|---|---|
| Int and other supported integers | INTEGER, signed 64-bit range |
| Bool | INTEGER, 0 or 1 |
| Double, Float | REAL, NaN rejected |
| String | TEXT, UTF-8 |
| Data | BLOB, including zero bytes for empty data |
| Date | REAL, seconds since 2001-01-01 00:00:00 UTC |
| UUID | TEXT, uppercase hyphenated UUID string |
| URL | TEXT, absoluteString |
| RawRepresentable enum | Its scalar raw value |
| Other nested Codable value | TEXT, JSON with Foundation’s default value strategies |
| Optional | NULL for nil, otherwise the wrapped representation |

Synthesized Codable handles optional updates, including clearing a column. In a custom encoder use a keyed container and encode a nested value at its key. Omitted keys are absent from the write. An update sets all supplied non-ID fields and affects zero rows for an absent ID. Save inserts or updates on ID conflict. Delete uses the ID.

```swift
let matches = try await db.fetch(Note.self, "WHERE title = \(title) ORDER BY id")
let count = try await db.count(Note.self, "WHERE title = \(title)")
try await db.save(note)
try await db.update(note)
try await db.delete(note)
```

Interpolate values without quotes. They become SQLite parameters. For a trusted clause selected by your code, use `"ORDER BY \(raw: order)"`. Never pass user input as raw SQL. For joins pass a full SELECT or WITH query to fetch or observe, aliasing columns to unique coding keys. Use one statement per execute call. LocalData owns transaction boundaries, connections and PRAGMAs. Throw from a write to roll back all changes. Use the supplied transaction for reads that must see pending writes.

A SQLite failure gives a `DatabaseError` with code, message and SQL containing placeholders. During execution SQLite can include data in a trigger or function error, so LocalData uses SQLite’s message for the result code. Literal and raw SQL remain visible in diagnostics.

## Watching changes

```swift
for try await rows in db.observe(Note.self, "ORDER BY title") {
    print(rows.count)
}
```

The stream delivers an initial snapshot and refreshes after relevant commits. SQLite’s authorizer records reads, including joins, and potential writes, including trigger bodies. A changed statement can refresh a table even if a conditional trigger skipped its write. Schema changes invalidate all queries. Commits during the first read are tracked before dependencies are known. If you catch an `INSERT OR FAIL` error inside a write, SQLite can keep rows inserted before the conflict. Observers see those changes when the transaction commits. Let the error escape to roll back the entire write without notifying observers. A slow consumer may skip intermediate snapshots but receives the latest state. Cancel the consuming task to stop. Closing the database terminates streams with an error. A missing environment database produces a failed LiveQuery with instructions.

## Concurrency, files and backup

Use one Database per file. One serial writer and two reader queues keep SQLite, migrations, encoding and decoding off the main thread. A file uses WAL so a reader can see committed data during a write. Extra readers queue. A long transaction delays later writes and close. A long read can delay WAL checkpoints. In-memory SQLite has no WAL. LocalData copies each committed database into two in-memory readers with SQLite backup, so large in-memory writes cost extra time and memory. Readers can wait during snapshot publication. If a snapshot fails after commit, LocalData closes the in-memory database and reports the backup failure to the writer and all observers. The in-memory contents cannot be recovered by reopening it.

Keep transactions short. Constructing SQL and arguments, processing results and updating views run on the caller’s executor and can block the main thread. Never synchronously wait on the database from a transaction. Call `await db.close()` to drain accepted work and release handles.

LocalData creates parent directories, enables foreign keys, sets a five-second busy timeout and leaves iOS file protection at the system default. Committed pages may still be in the `-wal` file. For a manual backup, call `await db.close()`. LocalData closes file readers before the writer so SQLite can checkpoint the final commits and remove the sidecars. Check that the `-wal` file is gone before copying the main file alone. Never delete a remaining WAL by hand. For an online backup use SQLite’s backup API. Copying an open database alone or copying the database, `-wal` and `-shm` separately during a write can lose data. The `-shm` file is a rebuildable index.

This version excludes encryption, sync, CloudKit, full-text search helpers, Dart view access and sharing a file between processes.

## Verification

| Platform | What ran for this change |
|---|---|
| macOS arm64 | 34 LocalData tests and 12 TodoCore tests passed, 0 skipped. All six LocalData probe checks passed in a temporary harness with the headless SwiftUI engine. In an earlier run, 31 of 32 tests also passed under Thread Sanitizer. That count excludes the names check. Earlier SwiftPM checks compiled the notes example by local path and from a copy without the engine. |
| iOS | The Todo app built for the iOS Simulator. No simulator run. The package tests ran on macOS. |
| Linux x64 | 12 TodoCore tests passed with SQLite. The earlier 31 LocalData tests passed in CI against the SwiftUI engine of this project. The child-process recovery test is macOS only. |
| Android arm64 | Todo and Field Notes APKs linked from source and passed `android-check`; both demo apps launched cleanly with no crashes or `GATE` reports. Gate 0 `cold=local-data` passed **6/6** on a real Android 17 phone (`migrations`, `indexed-fetch`, `wal-readers`, `live-query`, `rollback`, `reopen`). |
| Windows x64 | 33 LocalData tests passed (0 failures). Todo Windows release built from source with LocalData. Persistent Todo storage run pending. |

One macOS debug run against in-memory SQLite, without the sanitizer, measured 116.49 ms to insert 10,000 rows in one transaction, 27.27 ms to fetch all 10,000 and 0.33 ms to fetch 50 of 100,000 using an index. These are individual measurements, not thresholds. The fetch includes decoding.

The backup test restores all five rows from the main file alone after a clean close. The macOS filename test reopens files containing spaces, `%`, `#`, `?` and Chinese characters. SQLite receives the URL’s file system representation. Windows disallows `?` in ordinary filenames.

The tests cover a writer killed with SIGKILL during an uncommitted transaction, two concurrent reads during a write, a commit while the first observed result is decoding, and 1,000 consecutive writes. The view subscription tests exercise state transitions without rendering a screen.

The two modules add 0.2 MB to the Android archive (27.7 MB) and 0.4 MB to the Windows archive (59.0 MB).
