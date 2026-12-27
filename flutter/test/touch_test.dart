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
  List<String> events() => library.events.where((e) => e.startsWith('gesture') || e.startsWith('primary')).toList();

  Future<void> show(WidgetTester tester, int flags, {double drag = -1, double hold = -1}) async {
    final writer = Writer();
    writer
      ..node(1, 10, [0, 100, 300, 200], () => writer.scroll([300, 900]))
      ..node(2, 0x90, [20, 0, 250, 100], () {
        writer
          ..u8(flags)
          ..f32s([drag, hold, 15]);
      })
      ..node(3, 4, [0, 0, 250, 100], () => writer.u8(3))
      ..children(0, [1])
      ..children(1, [2])
      ..children(2, [3]);
    library = FakeLibrary(writer.batch(minor: 2));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  testWidgets('ordinary parent tap yields to the button', (tester) async {
    await show(tester, 8);
    await tester.tapAt(point);
    expect(events(), contains('gesture 2 -43.0 80.0 30.0'));
    expect(events().where((e) => e.startsWith('primary')), hasLength(1));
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
}
