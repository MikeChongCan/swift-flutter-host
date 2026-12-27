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

  Future<void> show(WidgetTester tester, {bool expands = false, double offset = 0}) async {
    final writer = Writer();
    writer
      ..node(1, 0x94, [0, 100, 300, 500], () => writer.f32(expands ? 200 : 0))
      ..node(2, 10, [0, 100, 300, 400], () => writer.scroll([300, 900], request: 1, offset: [0, offset]))
      ..node(3, 4, [0, 0, 300, 150], () => writer.u8(3))
      ..children(0, [1])
      ..children(1, [2])
      ..children(2, [3]);
    library = FakeLibrary(writer.batch(minor: 2));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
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

  testWidgets('the scroll view takes a downward drag away from the top', (tester) async {
    await show(tester, offset: 250);
    await tester.dragFrom(start, const Offset(0, 65));
    await tester.pumpAndSettle();
    expect(host.scene.nodes[2]!.scrollOffset.dy, lessThan(250));
    expect(events(), isEmpty);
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
