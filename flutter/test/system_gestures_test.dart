import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/scene.dart';
import 'package:swift_host/src/system_gestures.dart';
import 'package:swift_host/swift_host.dart' show SwiftHost, SwiftHostBinding, SwiftView;

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  void window(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(200, 240)
      ..devicePixelRatio = 2
      ..systemGestureInsets = const FakeViewPadding(left: 24, right: 20);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetSystemGestureInsets);
  }

  testWidgets('Swift scroll and Flutter clips bound the physical edge rectangles', (tester) async {
    window(tester);
    final writer = Writer();
    writer.node(1, 10, [0, 20, 100, 30], () => writer.scroll([100, 100], flags: 0x32));
    writer.node(2, 0, [0, 15, 100, 35], () {});
    writer..op(0xb3, 2)..u8(10)..children(0, [1])..children(1, [2]);
    final scene = Scene()..apply(writer.batch(minor: 15));
    addTearDown(scene.dispose);
    final clip = ui.Path()..addRect(const Rect.fromLTRB(0, 15, 100, 53));
    List<Rect> exclusions() => scene.systemGestureExclusionRects(view: tester.view, viewport: const Size(100, 110),
      toWindow: Matrix4.translationValues(0, 10, 0), enclosingClips: [clip], report: fail);

    expect(exclusions(), [const Rect.fromLTRB(0, 90, 24, 106), const Rect.fromLTRB(180, 90, 200, 106)]);
    scene.nodes[1]!.scrollOffset = const Offset(0, 20);
    expect(exclusions(), [const Rect.fromLTRB(0, 60, 24, 106), const Rect.fromLTRB(180, 60, 200, 106)]);
    scene.nodes[1]!.opacity = 0;
    expect(exclusions(), isEmpty);
  });

  testWidgets('a curved clip cannot reserve the corners of its bounding box', (tester) async {
    window(tester);
    tester.view.systemGestureInsets = const FakeViewPadding(left: 48);
    final writer = Writer()
      ..node(1, 0, [0, 12, 48, 48], () {})
      ..node(2, 0, [0, 0, 48, 48], () {})
      ..op(0xb3, 1)..u8(2)..children(0, [1])..children(1, [2]);
    final scene = Scene()..apply(writer.batch(minor: 15));
    addTearDown(scene.dispose);
    scene.nodes[2]!.clip = ui.Path()..addOval(const Rect.fromLTWH(0, 0, 48, 48));
    final rects = scene.systemGestureExclusionRects(view: tester.view, viewport: const Size(100, 120),
      toWindow: Matrix4.identity(), enclosingClips: const [], report: fail);
    final circle = ui.Path()..addOval(const Rect.fromLTWH(0, 24, 96, 96));
    expect(rects.any((rect) => rect.contains(const Offset(20, 72))), isTrue);
    for (final rect in rects) {
      final outside = ui.Path.combine(ui.PathOperation.difference, ui.Path()..addRect(rect), circle);
      expect(outside.getBounds().isEmpty, isTrue);
      expect(rect.right, lessThanOrEqualTo(48));
    }
  });

  testWidgets('a projection across infinity leaves Back to the system', (tester) async {
    window(tester);
    final writer = Writer()
      ..node(1, 0, [0, 10, 100, 44], () {})
      ..op(0xb3, 1)..u8(2)..children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 15));
    addTearDown(scene.dispose);
    final reports = <String>[];
    final rects = scene.systemGestureExclusionRects(view: tester.view, viewport: const Size(100, 120),
      toWindow: Matrix4.identity()..setEntry(3, 0, -0.02), enclosingClips: const [], report: reports.add);
    expect(rects, isEmpty);
    expect(reports, contains('defersSystemGestures: a view or clip has a non-finite projection'));
  });

  testWidgets('Flutter moves, clears and restores exclusions with its mounted view and activity', (tester) async {
    window(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, null));
    final writer = Writer()
      ..node(1, 0, [0, 4, 40, 33], () {})
      ..op(0xb3, 1)..u8(3)..children(0, [1]);
    final library = FakeLibrary(writer.batch(minor: 15));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    Widget content(double top, {bool offstage = false}) => Directionality(textDirection: TextDirection.ltr,
      child: Offstage(offstage: offstage, child: Padding(padding: EdgeInsets.only(top: top), child: SwiftView(host))));

    await tester.pumpWidget(content(10));
    host.frameSubmitted();
    host.frameSubmitted();
    await tester.pump();
    expect(calls.map((call) => call.method), ['update']);
    expect(calls.last.arguments, [[0, 28, 24, 94]]);
    expect(library.logs.where((log) => log.contains('top and bottom')), hasLength(1));

    await tester.pumpWidget(content(15));
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.arguments, [[0, 38, 24, 104]]);
    host.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await tester.pump();
    expect(calls.last.method, 'clear');
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.arguments, [[0, 38, 24, 104]]);

    await tester.pumpWidget(content(15, offstage: true));
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.method, 'clear');
    await tester.pumpWidget(content(15));
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.arguments, [[0, 38, 24, 104]]);

    final clear = Writer()..op(2, 1)..u8(0);
    library.batch(clear.batch(minor: 15));
    host.drain();
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.method, 'clear');
    expect(host.scene.hasSystemGestureRequests, isFalse);

    final restore = Writer()..op(0xb3, 1)..u8(2);
    library.batch(restore.batch(minor: 15));
    host.drain();
    host.frameSubmitted();
    await tester.pump();
    expect(calls.last.method, 'update');
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.method, 'clear');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a Flutter host reports why it cannot request gesture exclusion', (tester) async {
    window(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, (_) async => {
      'rects': [], 'reason': 'Android Back gesture exclusion requires Android 10 or later',
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, null));
    final writer = Writer()
      ..node(1, 0, [0, 0, 40, 33], () {})
      ..op(0xb3, 1)..u8(2)..children(0, [1]);
    final library = FakeLibrary(writer.batch(minor: 15));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pumpWidget(SwiftView(host));
    host.frameSubmitted();
    await tester.pump();
    final android = defaultTargetPlatform == TargetPlatform.android;
    final reason = android ? 'Android Back gesture exclusion requires Android 10 or later'
        : 'this Flutter platform cannot exclude system gestures';
    expect(host.scene.reports, ['defersSystemGestures: $reason']);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('Android without the plugin reports the unavailable gesture bridge', (tester) async {
    window(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // Reply as a platform without the plugin, without waiting for the test engine's messenger.
    messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, (_) async => throw MissingPluginException());
    addTearDown(() => messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, null));
    final writer = Writer()
      ..node(1, 0, [0, 0, 40, 33], () {})
      ..op(0xb3, 1)..u8(2)..children(0, [1]);
    final host = SwiftHost.attach(FakeLibrary(writer.batch(minor: 15)));
    addTearDown(host.close);
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pumpWidget(SwiftView(host));
    host.frameSubmitted();
    await tester.pump();
    expect(host.scene.reports, ['defersSystemGestures: the native Flutter host has no Android gesture exclusion bridge']);
    expect(host.systemGestures.excludesBackAt(const Offset(2, 10)), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a horizontal drag yields to Back only outside the region Android accepted', (tester) async {
    window(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, (call) async => call.method == 'update' ? {
      'rects': [[0, 44, 20, 104]],
    } : null);
    addTearDown(() => messenger.setMockMethodCallHandler(SystemGestureExclusions.channel, null));
    final writer = Writer();
    writer
      ..node(1, 0, [0, 20, 100, 35], () {})
      ..node(2, 0x90, [0, 0, 100, 35], () => writer..u8(0)..f32s([10, -1, 15]))
      ..node(3, 2, [0, 0, 100, 35], () => writer.u32(red))
      ..op(0xb3, 1)..u8(2)..children(0, [1])..children(1, [2])..children(2, [3]);
    final library = FakeLibrary(writer.batch(minor: 15));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pumpWidget(SwiftView(host));
    host.frameSubmitted();
    await tester.pump();
    await tester.dragFrom(const Offset(4, 30), const Offset(44, 0));
    expect(library.events, contains('gesture 2 -42.0 48.0 10.0'));

    library.events.clear();
    await tester.dragFrom(const Offset(4, 21), const Offset(44, 0));
    expect(library.events, contains('gesture 2 -43.0 4.0 1.0'));
    expect(library.events.where((event) => event.startsWith('gesture 2 -42.0')), isEmpty);

    library.events.clear();
    library.batch((Writer()..op(2, 1)..u8(0)).batch(minor: 15));
    host.drain();
    host.frameSubmitted();
    await tester.pump();
    await tester.dragFrom(const Offset(4, 30), const Offset(44, 0));
    expect(library.events, contains('gesture 2 -43.0 4.0 10.0'));
    expect(library.events.where((event) => event.startsWith('gesture 2 -42.0')), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
