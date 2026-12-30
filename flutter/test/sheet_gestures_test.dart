import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;
  const start = Offset(120, 240);

  List<String> events() => library.events.where((event) => event.startsWith('gesture') || event.startsWith('primary')).toList();

  Future<void> show(WidgetTester tester, {bool expands = false, double offset = 0, bool snaps = false, double? slop, double scale = 1,
    bool scrollsFirst = false}) async {
    final writer = Writer();
    final expansion = expands ? 200.0 : 0.0;
    writer
      ..node(1, 0x94, [0, 100, 300, 500], () => writer.f32(scrollsFirst ? -expansion - 1 : expansion))
      ..node(2, 10, [0, 100, 300, 400], () => writer.scroll([300, 900], flags: 0x7E, bounce: snaps ? 16 : 0, request: 1, offset: [0, offset]))
      ..node(3, 4, [0, 0, 300, 150], () => writer.u8(3));
    if (scale != 1) writer.node(4, 0x60, [0, 0, 300, 500], () => writer.f32s([0, 0, scale, scale, 0, 0, 0]));
    writer
      ..children(0, [1])
      ..children(1, [scale == 1 ? 2 : 4])
      ..children(2, [3]);
    if (scale != 1) writer.children(4, [2]);
    library = FakeLibrary(writer.batch(minor: 2));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    final view = Directionality(textDirection: TextDirection.ltr, child: SwiftView(host));
    await tester.pumpWidget(slop == null ? view : MediaQuery(
      data: MediaQueryData(gestureSettings: DeviceGestureSettings(touchSlop: slop)),
      child: view,
    ));
  }

  for (final y in [208.0, 300.0]) {
    testWidgets('sheet expands before the list at device touch slop from y=$y', (tester) async {
      await show(tester, expands: true, slop: 8);
      final finger = await tester.startGesture(Offset(120, y));
      await finger.moveBy(const Offset(0, -5));
      await finger.moveBy(const Offset(0, -6));
      await finger.moveBy(const Offset(0, -90));
      expect(host.scene.nodes[2]!.scrollOffset, Offset.zero);
      expect(events(), contains(startsWith('gesture 1 -51.0 -101.0')));
      await finger.moveBy(const Offset(0, -150));
      expect(events().last, startsWith('gesture 1 -51.0 -200.0'));
      expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(51, 0.01));
      await finger.up();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a downward drag at the top moves the sheet and cancels the button', (tester) async {
    await show(tester);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, 40));
    await finger.moveBy(const Offset(0, 30));
    await finger.up();
    expect(events().first, startsWith('gesture 1 -50.0'));
    expect(events(), contains(startsWith('gesture 1 -51.0 70.0')));
    expect(events().last, startsWith('gesture 1 -52.0 70.0'));
    expect(host.scene.nodes[2]!.scrollOffset, Offset.zero);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a cancelled expansion leaves the next tap free', (tester) async {
    await show(tester, expands: true);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, -40));
    await finger.cancel();
    expect(events().first, startsWith('gesture 1 -50.0'));
    expect(events().last, startsWith('gesture 1 -53.0'));
    await tester.tapAt(start);
    expect(events().last, 'primary 3');
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a fully expanded sheet lets an upward drag scroll', (tester) async {
    await show(tester);
    await tester.dragFrom(start, const Offset(0, -110));
    await tester.pumpAndSettle();
    expect(host.scene.nodes[2]!.scrollOffset.dy, greaterThan(0));
    expect(events(), isEmpty);
  });

  testWidgets('a scroll-first sheet expands only after an upward drag uses the remaining content', (tester) async {
    await show(tester, expands: true, offset: 425, scrollsFirst: true);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, -40));
    expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(465, 0.01));
    expect(events(), isEmpty);

    await finger.moveBy(const Offset(0, -80));
    expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(500, 0.01));
    expect(events().last, startsWith('gesture 1 -51.0 -45.0'));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('an upward drag from the bottom bounces the scroll inside a medium sheet', (tester) async {
    await show(tester, expands: true, offset: 500);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, -40));
    await finger.moveBy(const Offset(0, -40));
    expect(host.scene.nodes[2]!.scrollOffset.dy, greaterThan(500));
    expect(events(), isEmpty);
    await finger.up();
    await tester.pumpAndSettle();
    expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(500, 0.5));
  });

  testWidgets('the scroll view takes a downward drag away from the top', (tester) async {
    await show(tester, offset: 250);
    await tester.dragFrom(start, const Offset(0, 65));
    await tester.pumpAndSettle();
    expect(host.scene.nodes[2]!.scrollOffset.dy, lessThan(250));
    expect(events(), isEmpty);
  });

  testWidgets('a slow downward drag in a sheet dismisses the keyboard and settles a scroll target', (tester) async {
    await show(tester, offset: 500, snaps: true);
    final focus = FocusNode()..attach(tester.element(find.byType(SwiftView))).reparent();
    addTearDown(focus.dispose);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, 40));
    await finger.moveBy(const Offset(0, 30));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    await finger.up();
    host.frame();
    expect(library.events, containsAllInOrder(['scrollPhase 2 1.0', 'scrollPhase 2 2.0', startsWith('gesture 2 -61.0')]));
    expect(events().where((event) => event.startsWith('gesture 1 ')), isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('one drag can use up the scroll offset and then pull the sheet down', (tester) async {
    await show(tester, offset: 60);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, 40));
    expect(host.scene.nodes[2]!.scrollOffset.dy, 20);
    expect(events(), isEmpty);
    await finger.moveBy(const Offset(0, 60));
    expect(host.scene.nodes[2]!.scrollOffset.dy, 0);
    expect(events().first, startsWith('gesture 1 -50.0'));
    expect(events().last, startsWith('gesture 1 -51.0 40.0'));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a scaled scroll reaches its top before passing scene distance to the sheet', (tester) async {
    const scale = 386 / 402;
    await show(tester, offset: 60, scale: scale);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, 40));
    expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(60 - 40 / scale, 0.001));
    expect(events(), isEmpty);
    await finger.moveBy(const Offset(0, 60));
    expect(host.scene.nodes[2]!.scrollOffset.dy, 0);
    expect(events().first, startsWith('gesture 1 -50.0'));
    final movement = events().last.split(' ');
    expect(movement.take(3), ['gesture', '1', '-51.0']);
    expect(double.parse(movement[3]), closeTo(100 - 60 * scale, 0.001));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('an expanding sheet passes the extra drag to the scaled scroll in local points', (tester) async {
    const scale = 386 / 402;
    await show(tester, expands: true, scale: scale);
    final finger = await tester.startGesture(start);
    await finger.moveBy(const Offset(0, -250));
    expect(events().last, startsWith('gesture 1 -51.0 -200.0'));
    expect(host.scene.nodes[2]!.scrollOffset.dy, closeTo(50 / scale, 0.001));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a fling keeps scrolling after an expansion consumes part of the drag', (tester) async {
    await show(tester, expands: true);
    await tester.flingFrom(start, const Offset(0, -250), 1250);
    final released = host.scene.nodes[2]!.scrollOffset.dy;
    expect(released, greaterThan(0));
    await tester.pumpAndSettle();
    expect(host.scene.nodes[2]!.scrollOffset.dy, greaterThan(released));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
