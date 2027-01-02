# Read LocalData from Dart

[Notes](../examples/localdata) is a Flutter widget package and a Swift dynamic library in one directory.
Swift owns the SQLite file. Dart receives typed snapshots through FFI. The example uses no JSON or platform channels.

## Open one store per file

Add `bridge/examples/localdata` as a path dependency named `localdata_notes` in a Flutter app.
Its [build hook](../examples/localdata/hook/build.dart) bundles the library with the generated Dart asset ID.
Keep the repository layout intact. [Package.swift](../examples/localdata/Package.swift) uses the local bridge and data packages.

Open an app-owned file before building the view. Supply an absolute file path, handle open errors in the caller,
and pass the same store on rebuilds.

```dart
import 'package:flutter/widgets.dart';
import 'package:localdata_notes/notes_view.dart';

Future<void> showNotes(String databasePath) async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await openNotes(path: databasePath);
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: NotesView(store: store),
  ));
}
```

[NoteStore.swift](../examples/localdata/Sources/Notes/NoteStore.swift) opens the file and runs the named migration
before returning a handle. Keep applied migrations unchanged and append new ones.
Use the **same handle** for writes. LocalData observes commits through that database. A second connection
to the file will not notify the view.

```dart
const draft = Note(id: 7, text: 'Pack a lunch');
const revision = Note(id: 7, text: 'Pack a picnic');
await store.insert(draft);
await store.update(revision);
final matches = await store.watch(search: 'picnic').first;
await store.delete(revision);
```

Use a unique integer ID for each new note. The search is a case-sensitive substring match.
SQL interpolation binds the search text as a value. Quotes, `%` and `_` are literal.
An empty search returns all rows in ID order.

## Follow changes and release resources

- `watch` returns LocalData’s `AsyncThrowingStream<[Note], Error>` directly. The generated Dart
  `Stream<List<Note>>` starts on listen. Each subscription gets an initial snapshot, including an empty list.
  A slow reader can skip intermediate snapshots. Use a new stream for each listener.
- [NotesView](../examples/localdata/lib/notes_view.dart) keeps the stream outside `build`.
  Change `search` to replace the query. The keyed `StreamBuilder` cancels the old subscription
  and clears the old results. A database failure reaches Dart as a `SwiftException`.
  The view shows stream errors. Catch write errors where you await each write.
- The view owns its store. Removing the view or replacing its handle starts `close()` and releases
  the Swift reference with `dispose()` in a `finally` block. Do not reuse that handle.
  If you own the store outside the widget, use your own `StreamBuilder`, cancel any manual subscriptions,
  await `store.close()` and call `store.dispose()` in `finally`. Closing a database with an active query
  ends the stream with an error. Cancelling a subscription alone leaves the store usable.

See [LocalData](../../docs/local-data.md) for migration, concurrency and backup rules.

## Run the checks

Use Swift 6.4 or newer and Flutter with native assets. Linux needs SQLite development headers and
`pkg-config`. The Swift package requires macOS 14 or iOS 17 on Apple platforms.
From the repository root, run the following commands. Omit `--check` to regenerate after changing exports.

```sh
bridge/examples/generate.sh --check
swift test --package-path bridge/examples/localdata
cd bridge/examples/localdata
flutter pub get
flutter analyze
flutter test
```

The [Swift tests](../examples/localdata/Tests/NotesTests/NoteStoreTests.swift) use temporary files.
The [Flutter tests](../examples/localdata/test/notes_test.dart) load the Swift library and exercise
SQLite through the generated functions, including widget updates, cancellation and handle release.
