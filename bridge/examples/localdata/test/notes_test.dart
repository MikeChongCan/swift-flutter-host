import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localdata_notes/notes_view.dart';

void main() {
  late Directory directory;
  late String path;
  late NoteStore store;
  const first = Note(id: 1, text: 'Field notes');
  const changed = Note(id: 1, text: "100%_O'Brien 🦉");

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('notes-');
    path = '${directory.path}/notes.sqlite';
    store = await openNotes(path: path);
  });

  tearDown(() async {
    if (!store.isDisposed) {
      await store.close();
      store.dispose();
    }
    await waitForIdle();
    await directory.delete(recursive: true);
  });

  test('one subscription sees the initial rows and each commit', () async {
    final rows = StreamIterator(store.watch());
    try {
      expect(await rows.moveNext(), isTrue);
      expect(rows.current, isEmpty);
      await store.insert(first);
      expect(await rows.moveNext(), isTrue);
      expect(rows.current, [first]);
      await store.update(changed);
      expect(await rows.moveNext(), isTrue);
      expect(rows.current, [changed]);
      await store.delete(changed);
      expect(await rows.moveNext(), isTrue);
      expect(rows.current, isEmpty);
    } finally {
      await rows.cancel();
    }
  });

  test('reopening preserves rows and search binds literal text', () async {
    await store.insert(changed);
    await store.insert(const Note(id: 2, text: "100xyO'Brien"));
    await store.close();
    store.dispose();
    store = await openNotes(path: path);
    expect(await store.watch(search: "%_O'Brien").first, [changed]);
  });

  test('write errors and terminal stream errors reach Dart', () async {
    await store.insert(first);
    final databaseError = isA<SwiftException>().having(
      (e) => e.type,
      'type',
      endsWith('DatabaseError'),
    );
    await expectLater(store.insert(first), throwsA(databaseError));
    final rows = StreamIterator(store.watch());
    expect(await rows.moveNext(), isTrue);
    expect(rows.current, [first]);
    await store.close();
    await expectLater(rows.moveNext(), throwsA(databaseError));
  });

  test(
    'cancelling stops the Swift call and dispose releases the handle',
    () async {
      final rows = StreamIterator(store.watch());
      expect(await rows.moveNext(), isTrue);
      expect(swiftDebug.runningCalls, 1);
      await rows.cancel();
      await waitForIdle();
      await store.insert(first);
      expect(await store.watch().first, [first]);
      await store.close();
      store.dispose();
      expect(swiftDebug.objects, 0);
      await expectLater(store.insert(first), throwsStateError);
    },
  );

  testWidgets('the view follows the query and releases its store on removal', (
    tester,
  ) async {
    Widget view(String search) => Directionality(
      textDirection: TextDirection.ltr,
      child: NotesView(store: store, search: search),
    );

    // Native callbacks arrive on the real event loop, outside the fake clock.
    Future<void> pumpUntil(bool Function() ready) async {
      final elapsed = Stopwatch()..start();
      while (!ready() && elapsed.elapsed < const Duration(seconds: 5)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(ready(), isTrue);
    }

    await tester.pumpWidget(view(''));
    await pumpUntil(() => find.text('No notes').evaluate().isNotEmpty);
    await tester.runAsync(() => store.insert(first));
    await pumpUntil(() => find.text(first.text).evaluate().isNotEmpty);
    await tester.pumpWidget(view(''));
    expect(find.text(first.text), findsOneWidget);
    await tester.pumpWidget(view('owl'));
    expect(find.text(first.text), findsNothing);
    await pumpUntil(() => find.text('No notes').evaluate().isNotEmpty);
    await pumpUntil(() => swiftDebug.runningCalls == 1);

    final original = store;
    store = (await tester.runAsync(() => openNotes(path: '$path.other')))!;
    await tester.pumpWidget(view('owl'));
    await pumpUntil(() => original.isDisposed && swiftDebug.runningCalls == 1);
    await tester.runAsync(() => store.close());
    await pumpUntil(
      () => find.textContaining('Cannot read notes').evaluate().isNotEmpty,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpUntil(() => store.isDisposed && swiftDebug.runningCalls == 0);
    expect(swiftDebug.objects, 0);
  });
}

Future<void> waitForIdle() async {
  final elapsed = Stopwatch()..start();
  while (swiftDebug.runningCalls != 0 &&
      elapsed.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(swiftDebug.runningCalls, 0);
}
