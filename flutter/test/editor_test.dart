import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _write(Writer writer, {String? text, bool create = false, bool secure = false, bool styled = false}) {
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
    ..u32(0xff000000)
    ..u8(1)
    ..u8(secure ? 1 : 0)
    ..u8(secure ? 0 : 1)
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

  Future<void> show(WidgetTester tester, String initial, {bool secure = false, bool styled = false}) async {
    final writer = Writer();
    _write(writer, create: true, text: initial, secure: secure, styled: styled);
    library = FakeLibrary(writer.batch(minor: 6));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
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
}
