// ignore: deprecated_member_use
import 'package:flutter/material.dart' show MaterialApp, ThemeData;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _write(
  Writer writer, {
  String? text,
  bool create = false,
  bool secure = false,
  bool multiline = true,
  bool dark = false,
  bool styled = false,
}) {
  if (create) writer.op(1, 1);
  writer
    ..op(2, 1)
    ..u8(3)
    ..u8(text == null ? 0 : 1)
    ..string(text ?? '')
    ..i32(-1)
    ..i32(-1)
    ..string('Write')
    ..f32(17)
    ..u16(400)
    ..u8(0)
    ..u8(0)
    ..u8(0)
    ..u32(dark ? 0xffffffff : 0xff000000)
    ..u8(1)
    ..u8(secure ? 1 : 0)
    ..u8(!secure && multiline ? 1 : 0)
    ..u8(0);
  if (styled) {
    writer
      ..op(0xb0, 1)
      ..i32(6)
      ..f32(3)
      ..i32(2)
      ..i32(2)
      ..i32(5)
      ..u16(1)
      ..u32(0xffff0000)
      ..i32(3)
      ..i32(6)
      ..u16(2 | 4 | 8)
      ..u32(0xff00ff00);
  }
  if (create) {
    writer
      ..op(3, 1)
      ..f32s([0, 0, 320, 120])
      ..children(0, [1]);
  }
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;
  late SwiftTextFieldState state;

  Future<void> show(
    WidgetTester tester,
    String initial, {
    bool secure = false,
    bool multiline = true,
    bool styled = false,
    Brightness? appearance,
  }) async {
    final writer = Writer();
    _write(writer, create: true, text: initial, secure: secure, styled: styled,
        multiline: multiline, dark: appearance == Brightness.dark);
    library = FakeLibrary(writer.batch(minor: 6));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    final view = SwiftView(host);
    await tester.pumpWidget(appearance == null ? view : MaterialApp(theme: ThemeData(brightness: appearance), home: view));
    state = tester.state<SwiftTextFieldState>(find.byType(SwiftTextField));
    state.focus.requestFocus();
    await tester.pump();
  }

  testWidgets('overlapping editor styles follow UTF-16 and keep the composing underline', (tester) async {
    await show(tester, '😀abc字', styled: true);
    const editing = TextEditingValue(
      text: '😀abcに',
      selection: TextSelection.collapsed(offset: 6),
      composing: TextRange(start: 4, end: 6),
    );
    tester.testTextInput.updateEditingValue(editing);
    final writer = Writer();
    _write(writer, styled: true);
    library.batch(writer.batch(minor: 6));
    host.drain();
    await tester.pump();
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    final span = state.controller.buildTextSpan(context: state.context, style: editor.style, withComposing: true);
    expect(span.toPlainText(), editing.text);
    final pieces = span.children!.cast<TextSpan>();
    expect(pieces.map((part) => part.text), ['😀', 'a', 'b', 'c', 'に']);
    expect(pieces[3].style!.color, const Color(0xffff0000));
    expect(pieces[3].style!.backgroundColor, const Color(0xff00ff00));
    expect(pieces[3].style!.fontWeight, FontWeight.bold);
    expect(pieces.last.style!.decoration!.contains(TextDecoration.underline), isTrue);
    expect(state.controller.value, editing);
    expect(state.endedCompositions, 0);
  });

  testWidgets('styled editors add spacing to the nominal height of scaled text', (tester) async {
    final writer = Writer();
    _write(writer, text: 'Sample', styled: true, create: true);
    writer
      ..op(0xad, 1)
      ..u8(0)
      ..u8(0)
      ..string('en')
      ..f32(24);
    library = FakeLibrary(writer.batch(minor: 14));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(editor.style.fontSize, 17);
    expect(editor.style.height! * 17, closeTo(24 * 2444 / 2048 + 3, .001));
  });

  for (final kind in ['TextField', 'SecureField', 'TextEditor']) {
    for (final appearance in Brightness.values) {
      testWidgets('$kind prompt ignores MaterialApp fallback decoration in ${appearance.name} mode', (tester) async {
        final secure = kind == 'SecureField';
        final multiline = kind == 'TextEditor';
        await show(tester, '', secure: secure, multiline: multiline, appearance: appearance);
        final editor = tester.widget<EditableText>(find.byType(EditableText));
        expect(editor.obscureText, secure);
        expect(editor.maxLines, multiline ? null : 1);
        expect(editor.keyboardAppearance, appearance);

        final prompt = find.descendant(of: find.text('Write'), matching: find.byType(RichText));
        void checkPrompt() {
          final style = tester.widget<RichText>(prompt).text.style!;
          expect(style.decoration?.contains(TextDecoration.underline) ?? false, isFalse);
          expect(style.color, appearance == Brightness.dark ? const Color(0x4DEBEBF5) : const Color(0x4D3C3C43));
          expect(style.fontSize, 17);
        }

        checkPrompt();
        tester.testTextInput.enterText('a');
        await tester.pump();
        expect(prompt, findsNothing);
        tester.testTextInput.enterText('');
        await tester.pump();
        checkPrompt();
      });
    }
  }

  testWidgets('secure input prevents learning, correction, suggestions and copying', (tester) async {
    await show(tester, 'sample', secure: true);
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(editor.obscureText, isTrue);
    expect(editor.enableIMEPersonalizedLearning, isFalse);
    expect(editor.enableSuggestions, isFalse);
    expect(editor.autocorrect, isFalse);
    state.controller.selection = const TextSelection(baseOffset: 0, extentOffset: 6);
    final editing = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editing.copyEnabled, isFalse);
    expect(editing.cutEnabled, isFalse);
  });

  testWidgets('selection gestures select a word and a tap repositions the caret', (tester) async {
    await show(tester, 'abc def');
    final editor = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    Offset at(int index) => editor.localToGlobal(editor.getLocalRectForCaret(TextPosition(offset: index)).center);
    await tester.tapAt(at(1));
    await tester.pump();
    expect(state.controller.selection.extentOffset, 1);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.longPressAt(at(5));
    await tester.pump();
    expect(state.controller.selection.textInside(state.controller.text), 'def');
    expect(library.events, contains('edit 1 "abc def" 4..7'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Copy'), findsOneWidget);
    await tester.tapAt(at(2));
    await tester.pump();
    expect(state.controller.selection.isCollapsed, isTrue);
    expect(state.controller.selection.extentOffset, 2);
  });

  testWidgets('keyboard undo, redo and shift selection work without a WidgetsApp', (tester) async {
    await show(tester, 'one');
    library.handlesKeys = false;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(find.byType(EditableText), 'one\ntwo');
    await tester.pump(const Duration(milliseconds: 600));
    Future<void> chord(LogicalKeyboardKey modifier, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }
    await chord(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyZ);
    expect(state.controller.text, 'one');
    await chord(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyY);
    expect(state.controller.text, 'one\ntwo');
    await chord(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.arrowLeft);
    expect(state.controller.selection.textInside(state.controller.text), 'o');
  });

  testWidgets('IME candidates survive a frame and commit exactly once across scripts', (tester) async {
    await show(tester, '');
    for (final (raw, result) in [('ni hao', '你好'), ('にほん', '日本'), ('한구', '한국')]) {
      final edit = TextEditingValue(
        text: raw,
        selection: TextSelection.collapsed(offset: raw.length),
        composing: TextRange(start: 0, end: raw.length),
      );
      tester.testTextInput.updateEditingValue(edit);
      final writer = Writer();
      _write(writer);
      library.batch(writer.batch(minor: 6));
      host.drain();
      await tester.pump();
      expect(state.controller.value, edit);
      final committed = TextEditingValue(text: result, selection: TextSelection.collapsed(offset: result.length));
      tester.testTextInput.updateEditingValue(committed);
      await tester.pump();
      expect(state.controller.value, committed);
      expect(library.events.where((e) => e.startsWith('edit 1 "$result"')), hasLength(1));
    }
    expect(state.endedCompositions, 0);
  });
}
