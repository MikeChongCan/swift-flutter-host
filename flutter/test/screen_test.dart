import 'dart:ffi' show nullptr;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/screen.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  MethodCall message(String method, String owner, [String json = '{}']) =>
      MethodCall(method, {'owner': owner, 'json': json});

  testWidgets('ten visits release each graph and its buffers, without replaying a result', (tester) async {
    final native = FakeLibrary(null);
    final starts = <String>[];
    final screen = SwiftScreenPresenter(native, (info, json) {
      starts.add(json);
      return native.attach(info);
    });
    final replies = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(screen.channel, (call) async {
      replies.add(call);
      return null;
    });

    for (var i = 1; i <= 10; i++) {
      final owner = 'visit-$i';
      expect(await screen.handle(message('open', owner, '{"number":$i}')), i);
      await tester.pump();
      await tester.pump();
      final host = SwiftHostBinding.host!;
      expect(find.byType(SwiftView), findsOneWidget);
      await screen.handle(message('update', owner, '"à 北"'));
      expect(native.events.last, 'screen $i "à 北"');
      final writer = Writer()
        ..op(10, 0)
        ..u8(3)
        ..string('"editing"')
        ..op(10, 0)
        ..u8(4)
        ..string('{"number":$i}');
      native.batch(writer.batch());
      host.drain();
      await tester.pump();
      expect(replies.length, i * 2);
      expect(replies[replies.length - 2].method, 'change');
      expect(replies.last.method, 'result');
      expect(replies.last.arguments, {'owner': owner, 'json': starts.last});
      expect(await screen.handle(message('close', owner)), 0);
      await tester.pump();
      expect(SwiftHostBinding.host, isNull);
      expect(find.byType(SwiftView), findsNothing);
      expect(host.onScreenMessage, isNull);
      expect(host.debugMetrics.ffiBuffers, 0);
    }
    expect(starts.length, 10);
    expect(native.events.where((e) => e.startsWith('detach ')).length, 10);
    expect(native.logs, isEmpty);
  });

  testWidgets('a replacement rejects a stale close, update and delayed reply', (tester) async {
    final native = FakeLibrary(null);
    final screen = SwiftScreenPresenter(native, (info, _) => native.attach(info));
    final replies = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(screen.channel, (call) async {
      replies.add(call);
      return null;
    });
    await screen.handle(message('open', 'old'));
    await tester.pump();
    final lateReply = SwiftHostBinding.host!.onScreenMessage!;
    await screen.handle(message('open', 'new'));
    await screen.handle(message('close', 'old'));
    await screen.handle(message('update', 'old'));
    await lateReply('42', true);
    await tester.pump();
    expect(SwiftHostBinding.host?.session, 2);
    expect(native.events.where((e) => e.startsWith('screen ')), isEmpty);
    expect(replies, isEmpty);
    await screen.handle(message('close', 'new'));
    await tester.pump();
    expect(native.events.where((e) => e.startsWith('detach ')), ['detach 1', 'detach 2']);
  });

  testWidgets('a change from the initial attach is delivered to the opening activity', (tester) async {
    final batch = Writer()..op(10, 0)..u8(3)..string('12');
    final native = FakeLibrary(batch.batch());
    final screen = SwiftScreenPresenter(native, (info, _) => native.attach(info));
    final replies = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(screen.channel, (call) async {
      replies.add(call);
      return null;
    });
    await screen.handle(message('open', 'new'));
    await tester.pump();
    expect(replies.single.arguments, {'owner': 'new', 'json': '12'});
    await screen.handle(message('close', 'new'));
    await tester.pump();
  });

  testWidgets('a rejected start does not attach a host', (tester) async {
    final native = FakeLibrary(null);
    final screen = SwiftScreenPresenter(native, (info, json) => json == '{}' ? nullptr : native.attach(info));
    await expectLater(screen.handle(message('open', 'bad')), throwsA(isA<SwiftHostException>()));
    expect(native.sessionID, 0);
    expect(SwiftHostBinding.host, isNull);
    expect(await screen.handle(message('open', 'retry', '"ok"')), 1);
    await screen.handle(message('close', 'retry'));
    await tester.pump();
  });
}
