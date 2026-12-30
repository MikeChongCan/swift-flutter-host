import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('hover uses local coordinates and help follows changes without taking taps', (tester) async {
    final w = Writer();
    w
      ..node(1, 6, [40, 10, 100, 80], () => w.f32(1))
      ..op(0xa4, 1)
      ..op(0xa5, 1)
      ..string('Details')
      ..node(2, 4, [0, 0, 100, 80], () => w.u8(1))
      ..children(1, [2])
      ..children(0, [1]);
    final library = FakeLibrary(w.batch(minor: 6));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(20, 30));
    await mouse.moveTo(const Offset(60, 40));
    await mouse.moveTo(const Offset(61, 42));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Details'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Details'), findsOneWidget);
    w..op(0xa5, 1)..string('Changed');
    library.batch(w.batch(minor: 6));
    host.frame();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text('Changed'), findsOneWidget);
    await mouse.moveTo(const Offset(141, 40));
    await tester.pump();
    expect(find.text('Changed'), findsNothing);
    expect(library.events.where((event) => event.startsWith('hover')), [
      'hover 1 1.0 20.0 30.0',
      'hover 1 2.0 21.0 32.0',
      'hover 1 0.0 0.0 0.0',
    ]);
    await tester.tapAt(const Offset(70, 40));
    await tester.pump();
    expect(library.events, contains('primary 2'));
    await mouse.removePointer();
  });

  test('nested hover obeys the frontmost hit, scroll clip and content offset', () {
    final w = Writer();
    w
      ..node(1, 10, [0, 10, 100, 100], () => w.scroll([100, 300]))
      ..op(0xa4, 1)
      ..node(2, 2, [0, 80, 100, 90], () => w.u32(red))
      ..op(0xa4, 2)
      ..node(3, 2, [0, 0, 20, 100], () => w.u32(blue))
      ..children(1, [2])
      ..children(0, [1, 3]);
    final scene = Scene()..apply(w.batch(minor: 6));
    final scroll = scene.nodes[1]!, child = scene.nodes[2]!;
    scroll.scrollOffset = const Offset(0, 60);
    expect(scene.pointerTargetsAt(const Offset(10, 50)), isEmpty);
    expect(scene.pointerTargetsAt(const Offset(25, 112)), isEmpty);
    expect(scene.pointerTargetsAt(const Offset(25, 50)), {child: const Offset(25, 20), scroll: const Offset(25, 40)});
  });
}
