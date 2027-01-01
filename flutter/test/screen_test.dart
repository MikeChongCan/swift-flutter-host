import 'dart:ffi' show nullptr;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/screen.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  MethodCall message(String method, String owner, [String json = '{}']) =>
      MethodCall(method, {'owner': owner, 'json': json});

  test('a regular scene cannot dispatch an editor change or result', () {
    for (final tag in [3, 4]) {
      final writer = Writer()..op(10, 0)..u8(tag)..string('12');
      expect(() => Scene().apply(writer.batch()), throwsFormatException);
    }
  });

  testWidgets('only the edge-to-edge activity samples the navigation edge, including a sheet', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final native = FakeLibrary(null);
    final screen = SwiftScreenPresenter(native, (info, _) => native.attach(info));
    await screen.handle(message('open', 'editor'));
    await tester.pump();
    final host = SwiftHostBinding.host!;
    SystemUiOverlayStyle style() => tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    ).value;
    Future<void> show(FakeViewPadding padding, List<double> frame, int color) async {
      tester.view.viewPadding = padding;
      final writer = Writer();
      writer
        ..node(1, 2, frame, () => writer.u32(color))
        ..children(0, [1]);
      native.batch(writer.batch());
      host.drain();
      await tester.pump();
    }
    const black = 0xFF000000, white = 0xFFFFFFFF;
    for (final height in [24.0, 48.0]) {
      final bottom = FakeViewPadding(top: 20, bottom: height);
      await show(bottom, [0, 400 - height, 800, height], black);
      expect(style().statusBarIconBrightness, Brightness.dark);
      expect(style().systemNavigationBarColor, const Color(0x00000000));
      expect(style().systemNavigationBarIconBrightness, Brightness.light);
      await show(bottom, [0, 120, 800, 280], white);
      expect(style().systemNavigationBarIconBrightness, Brightness.dark);
    }
    await show(const FakeViewPadding(right: 48), [752, 0, 48, 400], black);
    expect(style().systemNavigationBarIconBrightness, Brightness.light);
    await show(const FakeViewPadding(left: 48), [0, 0, 48, 400], black);
    expect(style().systemNavigationBarIconBrightness, Brightness.light);
    await screen.handle(message('close', 'editor'));
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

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
      expect(host.scene.screenReply, isNull);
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
    final oldHost = SwiftHostBinding.host!;
    final lateReply = oldHost.scene.screenReply!('42', true);
    await screen.handle(message('open', 'new'));
    await screen.handle(message('close', 'old'));
    await screen.handle(message('update', 'old'));
    await lateReply.perform(oldHost);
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
