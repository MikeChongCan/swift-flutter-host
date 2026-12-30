import 'dart:typed_data';

// Keep the SDK spinner while the host supports Flutter 3.50 without extra packages.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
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
  Offset offset([int id = 1]) => host.scene.nodes[id]!.scrollOffset;
  List<String> sent() => library.events.where((event) => event.startsWith('scrolled')).toList();

  Future<void> show(WidgetTester tester, void Function(Writer writer) write) async {
    final writer = Writer();
    write(writer);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  /// One frame as in an app: tickers, Swift's step, Flutter's layout. The test binding has Swift's step only when it is told.
  Future<void> frame(WidgetTester tester, [int milliseconds = 16]) async {
    await tester.pump(Duration(milliseconds: milliseconds));
    host.frame();
    await tester.pump();
  }

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 300; i++) {
      await frame(tester);
    }
  }

  /// A scroll view of 200 x 300 at 0, 100. Its content is one button, 2000 high.
  void Function(Writer) list({int flags = 0x3E, int bounce = 0, double height = 2000, List<double>? anchor}) => (writer) => writer
    ..node(1, 10, [0, 100, 200, 300], () => writer.scroll([200, height], flags: flags, bounce: bounce, anchor: anchor))
    ..node(2, 4, [0, 0, 200, height], () => writer.u8(3))
    ..children(1, [2])
    ..children(0, [1]);

  Future<TestGesture> drag(WidgetTester tester, Offset from, Offset by) async {
    final finger = await tester.startGesture(from);
    // The first part only wins the arena.
    await finger.moveBy(by / 2);
    await finger.moveBy(by / 2);
    return finger;
  }

  testWidgets('Swift hears the offset before its step of the same frame, and a drag is no tap', (tester) async {
    await show(tester, list());
    final finger = await drag(tester, const Offset(100, 350), const Offset(0, -200));
    expect(offset().dy, greaterThan(50));
    expect(library.events, isNot(contains(startsWith('scrolled'))));
    await frame(tester);
    expect(sent(), ['scrolled 1 0.0 ${offset().dy} 0.0']);
    expect(library.events.indexOf(sent().single), lessThan(library.events.lastIndexOf('frame')));
    expect(library.events, contains('scrollPhase 1 2.0'));
    expect(host.scene.nodes[2]!.position.dy, 100 - offset().dy);
    // Nothing has moved.
    library.events.clear();
    await frame(tester);
    expect(library.events, ['frame']);
    await finger.up();
    await rest(tester);
    expect(library.events, isNot(contains('primary 2')));
    expect(library.events, contains('scrollPhase 1 0.0'));
  });

  testWidgets('a flick before vsync reports its start before movement and release', (tester) async {
    await show(tester, list(bounce: 16));
    final finger = await tester.startGesture(const Offset(100, 350));
    await finger.moveBy(const Offset(0, -40), timeStamp: const Duration(milliseconds: 10));
    await finger.moveBy(const Offset(0, -80), timeStamp: const Duration(milliseconds: 30));
    await finger.moveBy(const Offset(0, -60), timeStamp: const Duration(milliseconds: 45));
    await finger.up(timeStamp: const Duration(milliseconds: 48));
    host.frame();
    expect(library.events, containsAllInOrder([
      'scrollPhase 1 1.0',
      'scrollPhase 1 2.0',
      startsWith('scrolled 1 '),
      'scrollPhase 1 3.0',
      startsWith('gesture 1 -61.0'),
    ]));
    await tester.pumpAndSettle();
  });

  testWidgets('a short pull reveals the refresh spinner below a header with no inset', (tester) async {
    await show(tester, list(bounce: 4));
    final finger = await drag(tester, const Offset(100, 200), const Offset(0, 80));
    await frame(tester);
    expect(-offset().dy, inExclusiveRange(0, 60));
    final spinner = find.byType(CupertinoActivityIndicator);
    expect(spinner, findsOneWidget);
    expect(tester.getRect(spinner).top, greaterThanOrEqualTo(100));
    expect(tester.getRect(spinner).bottom, lessThanOrEqualTo(100 - offset().dy));
    await finger.up();
    await rest(tester);
  });

  testWidgets('changing refresh and snap options preserves a running fling', (tester) async {
    await show(tester, list(height: 20000));
    final state = tester.state<ScrollableState>(find.byType(Scrollable));
    await tester.flingFrom(const Offset(100, 350), const Offset(0, -200), 3000);
    await frame(tester);
    for (final bounce in [4, 0, 16, 0]) {
      final before = offset().dy;
      library.batch((Writer()
            ..op(2, 1)
            ..u8(10)
            ..scroll([200, 20000], bounce: bounce))
          .batch());
      await frame(tester);
      expect(tester.state<ScrollableState>(find.byType(Scrollable)), same(state));
      await frame(tester);
      expect(offset().dy, greaterThan(before));
    }
    await rest(tester);
  });

  testWidgets('only a released pull refreshes, and completion settles at zero', (tester) async {
    await show(tester, list(bounce: 4, height: 180));
    final cancelled = await drag(tester, const Offset(100, 130), const Offset(0, 500));
    await frame(tester);
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    await cancelled.cancel();
    await rest(tester);
    expect(library.events, isNot(contains('gesture 1 -60.0 0.0 0.0')));
    final finger = await drag(tester, const Offset(100, 130), const Offset(0, 500));
    await finger.up();
    await frame(tester);
    expect(library.events.where((event) => event == 'gesture 1 -60.0 0.0 0.0'), hasLength(1));
    void update(int flags) {
      library.batch((Writer()
            ..op(2, 1)
            ..u8(10)
            ..scroll([200, 180], bounce: flags))
          .batch());
    }
    update(12);
    await frame(tester);
    for (var i = 0; i < 30; i++) {
      await frame(tester);
    }
    expect(offset().dy, closeTo(-60, 0.1));
    update(4);
    await frame(tester);
    await rest(tester);
    expect(offset(), Offset.zero);
    expect(find.byType(CupertinoActivityIndicator), findsNothing);
  });

  testWidgets('a snapped target animates through the ordinary offset stream', (tester) async {
    await show(tester, list(bounce: 16));
    final finger = await drag(tester, const Offset(100, 300), const Offset(0, -120));
    await finger.up();
    await frame(tester);
    expect(library.events, contains(startsWith('gesture 1 -61.0')));
    library.batch((Writer()
          ..op(2, 1)
          ..u8(10)
          ..scroll([200, 2000], bounce: 48, request: 1, offset: [0, 300]))
        .batch());
    await frame(tester);
    expect(offset().dy, lessThan(300));
    await rest(tester);
    expect(offset().dy, closeTo(300, 0.1));
    expect(sent().last, endsWith(' 1.0'));
  });

  testWidgets('the indicator uses the physical margins without reducing the viewport', (tester) async {
    await show(tester, (writer) {
      writer
        ..node(1, 10, [0, 0, 200, 300], () {
          writer
            ..scroll([200, 1000], flags: 0xBE)
            ..f32s([5, 20, 9, 35]);
        })
        ..children(0, [1]);
    });
    expect(tester.widget<RawScrollbar>(find.bySubtype<RawScrollbar>()).padding, const EdgeInsets.fromLTRB(5, 20, 9, 35));
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 700);
  });

  testWidgets('a touch that stops a fling presses nothing, the next one does', (tester) async {
    await show(tester, list(height: 20000));
    await tester.flingFrom(const Offset(100, 350), const Offset(0, -200), 3000);
    await frame(tester);
    final moving = offset().dy;
    await frame(tester);
    expect(offset().dy, greaterThan(moving));
    await tester.tapAt(const Offset(100, 200));
    await frame(tester);
    final stopped = offset();
    await rest(tester);
    expect(offset(), stopped);
    expect(library.events, isNot(contains('primary 2')));
    await tester.tapAt(const Offset(100, 200));
    expect(library.events.last, 'primary 2');
  });

  testWidgets('a request of Swift ends a fling, and is not sent back', (tester) async {
    await show(tester, list());
    await tester.flingFrom(const Offset(100, 350), const Offset(0, -100), 2000);
    await frame(tester);
    library.onFrame = () {
      library.onFrame = null;
      library.batch((Writer()
            ..op(2, 1)
            ..u8(10)
            ..scroll([200, 3000], request: 1, offset: [0, 2500]))
          .batch());
    };
    await frame(tester);
    expect(offset(), const Offset(0, 2500));
    library.events.clear();
    await rest(tester);
    expect(offset(), const Offset(0, 2500), reason: 'the content is longer since the same frame');
    expect(sent(), isEmpty);
    final finger = await drag(tester, const Offset(100, 200), const Offset(0, 100));
    await frame(tester);
    expect(offset().dy, inExclusiveRange(2390, 2500));
    expect(sent(), ['scrolled 1 0.0 ${offset().dy} 1.0']);
    await finger.up();
    await rest(tester);
  });

  void correctOffset() {
    library.batch((Writer()
          ..op(2, 1)
          ..u8(10)
          ..scroll([200, 20100], bounce: 128, request: 1, offset: [0, offset().dy + 100]))
        .batch());
  }

  testWidgets('a row measurement corrects the offset without ending the drag', (tester) async {
    await show(tester, list(height: 20000));
    final finger = await drag(tester, const Offset(100, 350), const Offset(0, -150));
    await frame(tester);
    final before = offset().dy;
    correctOffset();
    await frame(tester);
    expect(offset().dy, closeTo(before + 100, 0.01));
    await finger.moveBy(const Offset(0, -30));
    await frame(tester);
    expect(offset().dy, closeTo(before + 130, 0.01));
    expect(sent().last, endsWith(' 1.0'));
    await finger.up();
    await rest(tester);
  });

  testWidgets('a row measurement corrects the offset without ending the fling', (tester) async {
    await show(tester, list(height: 20000));
    await tester.flingFrom(const Offset(100, 350), const Offset(0, -150), 2500);
    await frame(tester);
    var corrected = 0.0;
    library.onFrame = () {
      library.onFrame = null;
      corrected = offset().dy + 100;
      correctOffset();
    };
    await frame(tester);
    expect(offset().dy, closeTo(corrected, 0.01));
    await frame(tester);
    expect(offset().dy, greaterThan(corrected));
    expect(sent().last, endsWith(' 1.0'));
    await rest(tester);
  });

  testWidgets('the first offset is there before anything is painted, also if the content grows', (tester) async {
    await show(tester, list(anchor: [0.5, 1]));
    var steps = 0;
    library.onFrame = () {
      if (++steps != 2) return;
      library.batch((Writer()
            ..op(2, 1)
            ..u8(10)
            ..scroll([200, 2100], anchor: [0.5, 1]))
          .batch());
    };
    host.frame();
    expect(library.events, ['frame', 'scrolled 1 0.0 1700.0 0.0', 'frame', 'scrolled 1 0.0 1800.0 0.0', 'frame']);
    await tester.pump();
    library.events.clear();
    await rest(tester);
    expect(offset().dy, 1800);
    expect(sent(), isEmpty);
  });

  testWidgets('content that becomes shorter comes back', (tester) async {
    await show(tester, list());
    final finger = await drag(tester, const Offset(100, 390), const Offset(0, -280));
    await finger.up();
    await rest(tester);
    expect(offset().dy, 140);
    library.batch((Writer()
          ..op(2, 1)
          ..u8(10)
          ..scroll([200, 400]))
        .batch());
    await rest(tester);
    expect(offset().dy, moreOrLessEquals(100, epsilon: 0.5));
  });

  testWidgets('short content bounces, unless it is told not to', (tester) async {
    await show(tester, list(height: 100));
    var finger = await drag(tester, const Offset(100, 150), const Offset(0, 100));
    expect(offset().dy, lessThan(0));
    await finger.up();
    await rest(tester);
    expect(offset().dy, moreOrLessEquals(0, epsilon: 0.5));
    for (final content in [list(height: 100, bounce: 2), list(flags: 0x2E)]) {
      await tester.pumpWidget(const SizedBox());
      host.close();
      await show(tester, content);
      finger = await drag(tester, const Offset(100, 150), const Offset(0, 100));
      expect(offset().dy, 0);
      await finger.up();
      await tester.pump();
    }
  });

  testWidgets('a row that scrolls to the side inside a list', (tester) async {
    await show(tester, (writer) => writer
      ..node(1, 10, [0, 0, 300, 400], () => writer.scroll([300, 2000]))
      ..node(2, 10, [0, 50, 300, 100], () => writer.scroll([1000, 100], flags: 0x3D))
      ..node(3, 2, [0, 0, 1000, 100], () => writer.u32(red))
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]));
    var finger = await drag(tester, const Offset(250, 100), const Offset(-100, 0));
    expect((offset(1), offset(2).dx > 20), (Offset.zero, true));
    await finger.up();
    await rest(tester);
    final side = offset(2);
    finger = await drag(tester, const Offset(250, 100), const Offset(0, -60));
    expect((offset(1).dy > 10, offset(2)), (true, side));
    // The row is where it is painted.
    await frame(tester);
    final top = tester.getTopLeft(find.byType(SwiftView)).dy + 50 - offset(1).dy;
    expect(host.scene.nodes[3]!.position, Offset(-side.dx, top));
    await finger.up();
    await rest(tester);
  });

  testWidgets('what lies over a scroll view keeps it still', (tester) async {
    await show(tester, (writer) {
      list()(writer);
      writer
        ..node(9, 2, [0, 200, 200, 300], () => writer.u32(blue))
        ..children(0, [1, 9]);
    });
    var finger = await drag(tester, const Offset(100, 390), const Offset(0, -150));
    expect(offset(), Offset.zero);
    await finger.up();
    await rest(tester);
    finger = await drag(tester, const Offset(100, 190), const Offset(0, -80));
    expect(offset().dy, greaterThan(10));
    await finger.up();
    await rest(tester);
  });

  testWidgets('a border, clear colours and what takes no touch do not keep it still', (tester) async {
    await show(tester, (writer) {
      list()(writer);
      writer
        ..node(6, 5, [0, 100, 200, 300], () => writer
          ..rectangle(0, 0, 200, 300)
          ..f32s([200, 300])
          ..color(null)
          ..color(red)
          ..line(2))
        ..node(7, 2, [0, 100, 200, 300], () => writer.u32(clear))
        ..node(8, 11, [0, 100, 200, 300], () {})
        ..node(9, 2, [0, 0, 200, 300], () => writer.u32(blue))
        ..children(8, [9])
        ..children(0, [1, 6, 7, 8]);
    });
    final finger = await drag(tester, const Offset(100, 390), const Offset(0, -150));
    expect(offset().dy, greaterThan(50));
    await finger.up();
    await rest(tester);
  });

  testWidgets('a scroll view that has no size yet keeps its anchor, and only the axis that scrolls is moved', (tester) async {
    await show(tester, (writer) => writer
      ..node(1, 10, [0, 0, 200, 0], () => writer.scroll([400, 2000], anchor: [0.5, 1]))
      ..children(0, [1]));
    host.frame();
    expect(offset(), Offset.zero);
    library.batch((Writer()
          ..op(3, 1)
          ..f32s([0, 0, 200, 300]))
        .batch());
    host.frame();
    expect(offset(), const Offset(0, 1700));
    await tester.pump();
  });

  testWidgets('a text field moves with its scroll view, is cut by it, and lets a drag through', (tester) async {
    await show(tester, (writer) => writer
      ..node(1, 10, [0, 100, 200, 300], () => writer.scroll([200, 2000]))
      ..node(2, 3, [0, 50, 200, 40], () {
        writer
          ..u8(1)
          ..string('text')
          ..i32(-1)
          ..i32(-1)
          ..string('')
          ..f32(16)
          ..u8(400 & 0xff)
          ..u8(400 >> 8)
          ..u8(0)
          ..u8(0)
          ..u8(0)
          ..u32(red)
          ..u8(1)
          ..u8(0)
          ..u8(0)
          ..u8(0);
      })
      ..node(3, 4, [0, 0, 200, 2000], () => writer.u8(3))
      ..children(1, [3, 2])
      ..children(0, [1]));
    final field = find.byType(SwiftTextField);
    expect(tester.getTopLeft(field).dy, 150);
    expect(host.scene.buttonAt(const Offset(100, 170)), isNull, reason: 'the button is behind the field');
    expect(host.scene.buttonAt(const Offset(100, 250))?.id, 3);
    final finger = await drag(tester, const Offset(100, 170), const Offset(0, -140));
    await frame(tester);
    expect(offset().dy, greaterThan(50));
    expect(tester.getTopLeft(field).dy, moreOrLessEquals(150 - offset().dy, epsilon: 0.01));
    expect(tester.state<SwiftTextFieldState>(field).focus.hasFocus, isFalse);
    await finger.up();
    await rest(tester);
  });

  test('the rows are painted at the offset, inside the scroll view only', () async {
    final writer = Writer();
    writer
      ..node(1, 10, [20, 20, 60, 60], () => writer.scroll([60, 1000], request: 1, offset: [0, 500]))
      ..node(2, 2, [0, 490, 100, 30], () => writer.u32(red))
      ..node(3, 2, [0, 520, 60, 480], () => writer.u32(blue))
      ..children(1, [2, 3])
      ..children(0, [1]);
    final scene = Scene()..apply(Uint8List.fromList(writer.batch())), at = await pixels(scene);
    expect([at(50, 15), at(50, 25), at(50, 38), at(50, 45), at(50, 85), at(85, 25)], [clear, red, red, blue, clear, clear]);
  });
}
