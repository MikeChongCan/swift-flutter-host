import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  const point = Offset(100, 130);

  Future<void> show(WidgetTester tester, {int flags = 64, int? inputs, double hold = -1}) async {
    final writer = Writer();
    writer
      ..node(1, 0x90, [20, 100, 250, 160], () {
        writer..u8(flags | (inputs == null ? 0 : 128))..f32s([-1, hold, 10]);
        if (inputs != null) writer.u8(inputs);
      })
      ..node(2, 4, [0, 0, 250, 160], () => writer.u8(3))
      ..children(0, [1])
      ..children(1, [2]);
    library = FakeLibrary(writer.batch(minor: 7));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  List<String> samples() => library.events.where((e) => e.startsWith('pointerSample')).toList();

  testWidgets('contacts keep independent local positions and lifetimes', (tester) async {
    await show(tester);
    final first = await tester.startGesture(point, pointer: 1);
    final second = await tester.startGesture(point + const Offset(30, 0), pointer: 2);
    await first.up();
    await second.moveBy(const Offset(-10, 22));
    final third = await tester.startGesture(point, pointer: 3);
    await second.cancel();
    await third.up();
    expect(samples(), [
      'pointerSample 1 256.0 80.0 30.0',
      'pointerSample 1 512.0 110.0 30.0',
      'pointerSample 1 258.0 80.0 30.0',
      'pointerSample 1 513.0 100.0 52.0',
      'pointerSample 1 768.0 80.0 30.0',
      'pointerSample 1 515.0 100.0 52.0',
      'pointerSample 1 770.0 80.0 30.0',
    ]);
    expect(library.events.where((e) => e.startsWith('primary')), isEmpty);
  });

  testWidgets('a simultaneous observer keeps the button and hardware modifiers', (tester) async {
    await show(tester, flags: 66);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final mouse = await tester.startGesture(point, pointer: 9, kind: PointerDeviceKind.mouse);
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(samples(), ['pointerSample 1 2332.0 80.0 30.0', 'pointerSample 1 2334.0 80.0 30.0']);
    expect(library.events.where((e) => e.startsWith('primary')), hasLength(1));
  });

  testWidgets('the stylus pose precedes the corresponding sample', (tester) async {
    await show(tester);
    final pen = await tester.startGesture(point, pointer: 4, kind: PointerDeviceKind.stylus);
    await pen.up();
    final index = library.events.indexOf('pointerSample 1 1032.0 80.0 30.0');
    expect(index, greaterThan(0));
    expect(library.events[index - 1], 'stylusPose 1 1032.0 ${-math.pi / 2} ${math.pi / 2}');
  });

  testWidgets('an explicit all-device mask keeps the kind for filtered child taps', (tester) async {
    await show(tester, flags: 9, inputs: 15);
    final pen = await tester.startGesture(point, pointer: 4, kind: PointerDeviceKind.stylus);
    await pen.up();
    expect(samples(), ['pointerSample 1 1032.0 80.0 30.0']);
    expect(library.events, contains('gesture 1 -42.0 80.0 30.0'));
    expect(library.events.where((e) => e.startsWith('gesture 1 -40.0')), isEmpty);
  });

  testWidgets('filtered taps and holds never take an excluded device from a button', (tester) async {
    await show(tester, flags: 9, inputs: 8, hold: 0.25);
    await tester.tapAt(point);
    expect(samples(), isEmpty);
    expect(library.events.where((e) => e.startsWith('primary')), hasLength(1));
    final mouse = await tester.startGesture(point, pointer: 5, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 260));
    await mouse.up();
    expect(samples(), ['pointerSample 1 1292.0 80.0 30.0']);
    expect(library.events, containsAllInOrder(['gesture 1 -44.0 80.0 30.0', 'gesture 1 -42.0 80.0 30.0']));
    expect(library.events.where((e) => e.startsWith('primary')), hasLength(1));
  });
}
