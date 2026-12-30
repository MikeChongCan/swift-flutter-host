import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late SwiftHost host;
  late FakeLibrary library;
  const point = Offset(100, 130);
  List<String> events() => library.events.where((e) => e.startsWith('gesture') || e.startsWith('primary')).toList();

  Future<void> show(WidgetTester tester, int flags, {double drag = -1, double hold = -1, String child = 'button'}) async {
    final writer = Writer();
    writer
      ..node(1, 10, [0, 100, 300, 200], () => writer.scroll([300, 900]))
      ..node(2, 0x90, [20, 0, 250, 100], () {
        writer
          ..u8(flags)
          ..f32s([drag, hold, 15]);
        if (flags & 32 != 0) {
          writer..u8(1)..f32s([1, 25]);
        }
      })
      ..node(3, 4, [0, 0, 250, 100], () => writer.u8(3))
      ..children(0, [1])
      ..node(4, 0x90, [0, 0, 250, 100], () {
        writer..u8(8)..f32s([-1, -1, 10]);
      })
      ..node(5, 2, [0, 0, 250, 100], () => writer.u32(red));
    writer.children(1, switch (child) {
      'behind' => [3, 2],
      'outer' => [3],
      _ => [2],
    });
    if (child == 'outer') writer.children(3, [2]);
    writer.children(2, [child == 'tap' ? 4 : child == 'button' ? 3 : 5]);
    library = FakeLibrary(writer.batch(minor: 3));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  testWidgets('ordinary parent tap yields to the button', (tester) async {
    await show(tester, 8);
    await tester.tapAt(point);
    expect(events(), contains('gesture 2 -43.0 80.0 30.0'));
    expect(events().where((e) => e.startsWith('primary')), hasLength(1));
  });

  testWidgets('a simultaneous edge drag reaches navigation when no system gesture owns it', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 0x90, [0, 0, 300, 600], () {
        writer..u8(2)..f32s([10, -1, 15]);
      })
      ..node(2, 2, [0, 0, 300, 600], () => writer.u32(red))
      ..children(1, [2])
      ..children(0, [1]);
    library = FakeLibrary(writer.batch(minor: 3));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.dragFrom(const Offset(4, 90), const Offset(100, 0));
    expect(events().last, 'gesture 1 -42.0 104.0 90.0');
  });

  testWidgets('pinch reports local center, scale and rotation', (tester) async {
    await show(tester, 4);
    final a = await tester.startGesture(point);
    final b = await tester.startGesture(point + const Offset(20, 0));
    await b.moveTo(point + const Offset(0, 40));
    await b.up();
    await a.up();
    expect(events(), contains('gesture 2 -45.0 90.0 30.0'));
    expect(events(), contains('gesture 2 -46.0 2.0 90.0'));
    expect(events().last, 'gesture 2 -42.0 80.0 30.0');
  });

  testWidgets('high priority takes the tap', (tester) async {
    await show(tester, 9);
    await tester.tapAt(point);
    expect(events(), ['gesture 2 -40.0 80.0 30.0', 'gesture 2 -42.0 80.0 30.0']);
  });

  testWidgets('simultaneous tap also lets the child activate', (tester) async {
    await show(tester, 10);
    await tester.tapAt(point);
    expect(events(), contains('gesture 2 -42.0 80.0 30.0'));
    expect(events().where((e) => e.startsWith('primary')), hasLength(1));
  });

  testWidgets('hold deadline runs once and cancellation removes its timer', (tester) async {
    await show(tester, 0, hold: 0.25);
    final first = await tester.startGesture(point);
    await first.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(events().last, 'gesture 2 -43.0 80.0 30.0');
    final second = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 260));
    expect(events().last, 'gesture 2 -44.0 80.0 30.0');
    await second.up();
    await tester.pumpAndSettle();
    expect(events().where((e) => e.contains('-44.0')), hasLength(1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('drag beats scrolling and sends local movement', (tester) async {
    await show(tester, 0, drag: 10);
    final finger = await tester.startGesture(point);
    await finger.moveBy(const Offset(0, 12));
    await finger.moveBy(const Offset(0, 55));
    await finger.up();
    expect(events().last, 'gesture 2 -42.0 80.0 97.0');
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
  testWidgets('nested tap and parent hold both get a chance', (tester) async {
    await show(tester, 0, hold: 0.25, child: 'tap');
    await tester.tapAt(point);
    expect(events().join(), contains('gesture 4 -42'));
    final finger = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 300));
    await finger.up();
    expect(events().join(), contains('gesture 2 -44'));
    expect(events().join(), contains('gesture 4 -43'));
  });

  testWidgets('parent drag wins after child tap moves', (tester) async {
    await show(tester, 0, drag: 10, child: 'tap');
    await tester.dragFrom(point, const Offset(100, 0));
    expect(events().join(), contains('gesture 2 -42'));
    expect(events().join(), contains('gesture 4 -43'));
  });

  testWidgets('high priority drag leaves stationary tap to child', (tester) async {
    await show(tester, 1, drag: 10, child: 'tap');
    await tester.tapAt(point);
    expect(events().join(), contains('gesture 4 -42'));
  });

  for (final button in ['behind', 'outer']) {
    testWidgets('tap target beats button $button', (tester) async {
      await show(tester, 8, child: button);
      await tester.tapAt(point);
      expect(events().join(), contains('gesture 2 -42'));
      expect(events(), isNot(contains('primary 3')));
    });
  }

  testWidgets('staggered pinch uses live points and preserves first drag', (tester) async {
    await show(tester, 4, drag: 0);
    final first = await tester.startGesture(point);
    await first.moveTo(const Offset(150, 130));
    final second = await tester.startGesture(const Offset(200, 130));
    await second.moveTo(const Offset(205, 130));
    await second.up();
    await first.moveTo(const Offset(170, 130));
    await first.up();
    expect(events(), contains('gesture 2 -45.0 155.0 30.0'));
    expect(events(), contains('gesture 2 -46.0 1.1 0.0'));
    expect(events(), contains('gesture 2 -41.0 150.0 30.0'));
    expect(events().last, 'gesture 2 -42.0 150.0 30.0');
  });

  testWidgets('singular transform cancels an active drag', (tester) async {
    await show(tester, 0, drag: 0);
    final finger = await tester.startGesture(point);
    host.scene.nodes[2]!.scaleX = 0;
    await finger.up();
    expect(events().last, startsWith('gesture 2 -43'));
  });

  testWidgets('drag distance follows local scale', (tester) async {
    await show(tester, 0, drag: 10);
    host.scene.nodes[2]!.scaleX = 2;
    final finger = await tester.startGesture(point);
    await finger.moveBy(const Offset(12, 0));
    await finger.up();
    expect(events().join(), contains('gesture 2 -43'));
  });

  testWidgets('infinite hold cannot throw or activate', (tester) async {
    await show(tester, 0, hold: double.infinity);
    await tester.tapAt(point);
    expect(tester.takeException(), isNull);
    expect(events().join(), isNot(contains('gesture 2 -44')));
  });

  testWidgets('a wider hold survives cancellation of the shorter timer', (tester) async {
    await show(tester, 32, hold: 0.25);
    final finger = await tester.startGesture(point);
    await finger.moveBy(const Offset(16, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(events().join(), isNot(contains('gesture 2 -44')));
    await tester.pump(const Duration(milliseconds: 750));
    expect(events().last, 'gesture 2 -49.0 1.0 25.0');
    await finger.up();
  });
}
