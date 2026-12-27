import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _field(Writer writer, int id, List<double> frame) {
  writer.node(id, 3, frame, () {
    writer
      ..u8(1)
      ..string('text')
      ..i32(2)
      ..i32(2)
      ..string('')
      ..f32(16)
      ..u16(400)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..u32(0xFF000000)
      ..u8(1)
      ..u8(0)
      ..u8(0)
      ..u8(0);
  });
}

void _cover(Writer writer, int id) {
  writer.node(id, 5, [0, 0, 200, 160], () {
    writer
      ..rectangle(0, 0, 200, 160)
      ..f32s([200, 160])
      ..color(red)
      ..color(null)
      ..line(0);
  });
}

/// Include the Flutter editor layers in the picture, as on screen.
Future<int Function(int x, int y)> _pixel(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('scene')));
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final width = image.width;
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
    return (int x, int y) => bytes.getUint32(4 * (y * width + x));
  }))!;
}

bool _allRed(int Function(int, int) pixel, int top) {
  for (var y = top; y < top + 40; y++) {
    for (var x = 20; x < 180; x++) {
      if (pixel(x, y) != 0xFF0000FF) return false;
    }
  }
  return true;
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;

  Widget view([List<LayerLink> links = const []]) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(children: [
      RepaintBoundary(key: const ValueKey('scene'), child: SwiftView(host)),
      for (final link in links)
        CompositedTransformFollower(link: link, child: SizedBox(key: ObjectKey(link), width: 1, height: 1)),
    ]),
  );

  Future<void> show(WidgetTester tester, Writer writer) async {
    library = FakeLibrary(writer.batch(minor: 1));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(view());
  }

  testWidgets('a shape between two fields covers only the earlier field for paint and touch', (tester) async {
    final writer = Writer();
    _field(writer, 1, [20, 30, 160, 40]);
    _cover(writer, 2);
    _field(writer, 3, [20, 90, 160, 40]);
    writer.children(0, [1, 2, 3]);
    await show(tester, writer);
    final pixel = await _pixel(tester);
    expect(_allRed(pixel, 30), isTrue);
    expect(_allRed(pixel, 90), isFalse);
    await tester.tapAt(const Offset(50, 50));
    await tester.pump();
    expect(library.events, isNot(contains('focusGained 1')));
    await tester.tapAt(const Offset(50, 110));
    await tester.pump();
    expect(library.events, contains('focusGained 3'));
  });

  testWidgets('a modal covers the page field and its button receives the tap', (tester) async {
    final writer = Writer();
    _field(writer, 1, [20, 30, 160, 40]);
    _cover(writer, 2);
    writer
      ..node(3, 0, [0, 0, 200, 160], () {})
      ..node(4, 4, [20, 30, 160, 40], () => writer.u8(1))
      ..children(3, [2, 4])
      ..children(0, [1, 3])
      ..op(8, 3)
      ..u8(0)
      ..i32(0)
      ..i32(1 << 14)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0);
    await show(tester, writer);
    expect(_allRed(await _pixel(tester), 30), isTrue);
    await tester.tapAt(const Offset(50, 50));
    await tester.pump();
    expect(library.events, isNot(contains('focusGained 1')));
    expect(library.events, contains('primary 4'));
    final field = tester.state<SwiftTextFieldState>(find.byType(SwiftTextField));
    field.focus.requestFocus();
    await tester.pump();
    expect(field.focus.hasFocus, isFalse);
  });

  testWidgets('a scrolled field keeps the caret and both handle anchors at the text', (tester) async {
    final writer = Writer();
    _cover(writer, 1);
    writer
      ..node(2, 10, [20, 30, 180, 100], () => writer.scroll([180, 400], request: 1, offset: [0, 40]))
      ..op(6, 2)
      ..f32s([1, 1, 1, 0.5, 0.5, 10, 5, 0]);
    _field(writer, 3, [10, 60, 160, 40]);
    writer
      ..children(2, [3])
      ..children(0, [1, 2]);
    await show(tester, writer);
    final field = find.byType(SwiftTextField);
    const origin = Offset(40, 55);
    expect(tester.getTopLeft(field), origin);
    await tester.tapAt(origin + const Offset(25, 15));
    await tester.pump();
    final state = tester.state<SwiftTextFieldState>(field);
    expect(state.focus.hasFocus, isTrue);
    final editable = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    final caret = editable.getLocalRectForCaret(state.controller.selection.extent);
    final position = editable.localToGlobal(caret.center);
    expect((origin & const Size(160, 40)).contains(position), isTrue);
    expect(editable.getPositionForPoint(position).offset, state.controller.selection.extentOffset);

    // Follow the same layer links as the selection handles, without choosing a platform style.
    const selection = TextSelection(baseOffset: 1, extentOffset: 3);
    state.controller.selection = selection;
    final links = [editable.startHandleLayerLink, editable.endHandleLayerLink];
    await tester.pumpWidget(view(links));
    expect(tester.state<SwiftTextFieldState>(field), same(state));
    final endpoints = editable.getEndpointsForSelection(selection);
    for (final (index, link) in links.indexed) {
      expect(tester.getTopLeft(find.byKey(ObjectKey(link))), within(distance: 0.01, from: editable.localToGlobal(endpoints[index].point)));
    }
  });
}
