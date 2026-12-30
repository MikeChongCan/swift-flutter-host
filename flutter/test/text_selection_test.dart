import 'dart:ui' show PointerDeviceKind;

// Use the selection controls bundled with the pinned Flutter SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _content(Writer writer, String text, {bool selectable = true, bool styled = false, bool rtl = false}) {
  writer
    ..f32(17)..u16(400)..u8(0)..u8(0)..u8(0)
    ..u32(0xff000000)..i32(0)..u8((selectable || rtl ? 4 : 0) | (styled ? 0x20 : 0))
    ..f32s([0, 0])..string(text);
  if (styled) {
    writer..i32(1)..i32(0)..i32(4)..u8(7 << 2)..u8(0)..u32(0xff000000);
  }
  if (selectable || rtl) {
    writer..u8((rtl ? 1 : 0) | (selectable ? 2 : 0))..string(rtl ? 'fr' : '')..f32(0)..i32(0);
  }
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  late FakeLibrary library;
  late SwiftHost host;
  late String? copied;

  Future<void> mount(WidgetTester tester, Writer writer) async {
    copied = null;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    library = FakeLibrary(writer.batch())..handlesKeys = false;
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    await tester.pumpAndSettle();
  }

  Offset letter(int id, int offset) {
    final node = host.scene.nodes[id]!;
    final (shift, _) = node.selectionPlacement;
    final paragraph = node.paragraph!;
    final box = paragraph.getBoxesForRange(offset, offset + 1).single.toRect();
    return node.position + shift + box.center + Offset(0, node.text!.paintOffset(paragraph, host.scene.pixelRatio));
  }

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey modifier, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
  }

  testWidgets('right alignment and shaping language are independent of selection', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 24], () => _content(writer, 'site code', styled: true, rtl: true))
      ..node(2, 1, [20, 180, 280, 24], () => _content(writer, 'other code', selectable: false, rtl: true))
      ..children(0, [1, 2]);
    await mount(tester, writer);
    for (final id in [1, 2]) {
      final text = host.scene.nodes[id]!.text!;
      expect(text.align, TextAlign.right);
      expect(text.locale, const Locale('fr'));
      expect(text.isSelectable, id == 1);
    }
    await tester.longPressAt(letter(1, 6));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'code');
  });

  testWidgets('a long press copies only the selected word without starting an editor', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 24], () => _content(writer, 'room code'))
      ..children(0, [1]);
    await mount(tester, writer);

    await tester.longPressAt(letter(1, 6));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'code');
    expect(tester.testTextInput.isVisible, isFalse);
    expect(library.edits, isEmpty);
  });

  testWidgets('dragging both touch handles extends the word copied by the toolbar', (tester) async {
    const value = 'Gate code L73';
    final writer = Writer();
    writer
      ..node(1, 1, [60, 140, 380, 24], () => _content(writer, value))
      ..children(0, [1]);
    await mount(tester, writer);
    await tester.longPressAt(letter(1, 6));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);

    final node = host.scene.nodes[1]!;
    final (shift, _) = node.selectionPlacement;
    final layout = node.painting!.selectionLayout(host.scene.pixelRatio);
    Future<void> moveHandle(int from, int to, {required bool trailing}) async {
      Offset handle(int index) => node.position + shift + layout.pointAt(index, trailing: trailing).offset;
      final gesture = await tester.startGesture(handle(from));
      await gesture.moveTo(handle(to));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await moveHandle(5, 0, trailing: false);
    await moveHandle(9, value.length, trailing: true);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, value);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(library.edits, isEmpty);
  });

  testWidgets('replacing a selected label dismisses its old toolbar', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 24], () => _content(writer, 'room code'))
      ..children(0, [1]);
    await mount(tester, writer);
    await tester.longPressAt(letter(1, 6));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);

    final update = Writer()..op(2, 1)..u8(1);
    _content(update, 'new');
    library.batch(update.batch());
    host.frame();
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
    await tester.longPressAt(letter(1, 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'new');
  });

  testWidgets('the keyboard selects and copies styled text with its Unicode intact', (tester) async {
    const value = 'Bold\n👩🏾‍💻 café';
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 60], () => _content(writer, value, styled: true))
      ..children(0, [1]);
    await mount(tester, writer);

    await tester.longPressAt(letter(1, 2));
    await tester.pumpAndSettle();
    await chord(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyA);
    await chord(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyC);
    expect(copied, value);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('dragging with a mouse copies the exact range', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 24], () => _content(writer, 'one two three'))
      ..children(0, [1]);
    await mount(tester, writer);
    final node = host.scene.nodes[1]!;
    final (shift, _) = node.selectionPlacement;
    final layout = node.painting!.selectionLayout(host.scene.pixelRatio);
    Offset edge(int index, {required bool trailing}) {
      final point = layout.pointAt(index, trailing: trailing);
      return node.position + shift + point.offset - Offset(0, point.height / 2);
    }

    final mouse = await tester.startGesture(edge(4, trailing: false), kind: PointerDeviceKind.mouse);
    await mouse.moveTo(edge(7, trailing: true));
    await mouse.up();
    await tester.pumpAndSettle();
    await chord(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyC);
    expect(copied, 'two');
  });

  testWidgets('a drag over selectable text still scrolls its horizontal viewport', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 10, [20, 140, 280, 80], () => writer.scroll([600, 80], flags: 0x35))
      ..node(2, 1, [0, 0, 600, 24], () => _content(writer, 'room code'))
      ..children(1, [2])
      ..children(0, [1]);
    await mount(tester, writer);
    expect(host.scene.nodes[1]!.scrollOffset.dx, 0);
    await tester.dragFrom(letter(2, 6), const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(host.scene.nodes[1]!.scrollOffset.dx, greaterThan(0));
    expect(find.text('Copy'), findsNothing);
  });

  testWidgets('opt-out clears an existing selection and active button labels still tap', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 1, [20, 140, 280, 24], () => _content(writer, 'room code'))
      ..node(2, 1, [20, 180, 280, 24], () => _content(writer, 'nested opt out', selectable: false))
      ..node(3, 4, [20, 220, 280, 24], () => writer.u8(1))
      ..node(4, 1, [0, 0, 280, 24], () => _content(writer, 'button label'))
      ..children(3, [4])
      ..children(0, [1, 2, 3]);
    await mount(tester, writer);
    expect(find.byType(SelectionArea), findsOneWidget);
    await tester.tapAt(const Offset(100, 230));
    expect(library.events, contains('primary 3'));
    await tester.longPressAt(letter(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);

    await tester.longPressAt(letter(1, 6));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    final update = Writer()..op(2, 1)..u8(1);
    _content(update, 'room code', selectable: false);
    library.batch(update.batch());
    host.frame();
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsNothing);
    expect(find.text('Copy'), findsNothing);
  });
}
