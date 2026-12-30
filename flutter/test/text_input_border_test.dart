import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

Writer _field({required int border, bool create = false}) {
  final writer = Writer();
  void content() {
    writer
      ..u8(create ? 1 : 0)
      ..string(create ? 'Name' : '')
      ..i32(-1)
      ..i32(-1)
      ..string('Name')
      ..f32(16)
      ..u16(400)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..u32(0xFF000000)
      ..u8(1)
      ..u8(0)
      ..u8(border == 0 ? 0 : 64)
      ..u8(0);
  }
  if (create) {
    writer.node(1, 3, [20, 20, 160, 42], content);
    writer.children(0, [1]);
  } else {
    writer
      ..op(2, 1)
      ..u8(3);
    content();
  }
  if (border != 0) {
    writer
      ..op(0xaf, 1)
      ..u8(border);
  }
  return writer;
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('the bezel paints and clips with the field hit path while the editor stays mounted', (tester) async {
    final library = FakeLibrary(_field(border: 1, create: true).batch(minor: 1));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));

    const corner = Offset(25, 22), center = Offset(90, 40);
    final editor = find.byType(EditableText);
    final state = tester.state<EditableTextState>(editor);
    final field = host.scene.nodes[1]!;
    final boxes = find.ancestor(of: editor, matching: find.byType(DecoratedBox));
    Iterable<ShapeBorder> paintedBorders() => tester.widgetList<DecoratedBox>(boxes)
        .map((widget) => widget.decoration)
        .whereType<ShapeDecoration>()
        .map((decoration) => decoration.shape);
    ShapeBorder? clipBorder() {
      final clips = find.ancestor(of: editor, matching: find.byType(ClipPath));
      return tester.widgetList<ClipPath>(clips).map((clip) => clip.clipper).whereType<ShapeBorderClipper>().singleOrNull?.shape;
    }

    expect(paintedBorders().single, isA<StadiumBorder>());
    expect(clipBorder(), isA<StadiumBorder>());
    expect(host.scene.fieldAt(field, corner), isFalse);
    await tester.tapAt(corner);
    await tester.pump();
    expect(state.widget.focusNode.hasFocus, isFalse);
    await tester.tapAt(center);
    await tester.pump();
    expect(state.widget.focusNode.hasFocus, isTrue);
    await tester.enterText(editor, 'Edited');

    library.batch(_field(border: 2).batch(minor: 1));
    host.frame();
    await tester.pump();
    expect(paintedBorders().single, isA<RoundedRectangleBorder>());
    expect(clipBorder(), isA<RoundedRectangleBorder>());
    expect(host.scene.fieldAt(field, corner), isTrue);
    expect(tester.state<EditableTextState>(editor), same(state));
    expect(state.widget.focusNode.hasFocus, isTrue);
    expect(state.widget.controller.text, 'Edited');

    library.batch(_field(border: 0).batch(minor: 1));
    host.frame();
    await tester.pump();
    expect(paintedBorders(), isEmpty);
    expect(clipBorder(), isNull);
    expect(tester.state<EditableTextState>(editor), same(state));
    expect(state.widget.focusNode.hasFocus, isTrue);
  });
}
