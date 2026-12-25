import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' hide Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';
import 'package:swift_host/src/native.dart' show AttachInfo;

import 'writer.dart';

/// A Swift library whose batches the test writes.
class _Library implements NativeLibrary {
  _Library(this._next);
  Uint8List? _next;
  final events = <String>[];
  final _record = allocate<NativeRecord>(sizeOf<NativeRecord>());

  void batch(Uint8List bytes) => _next = bytes;

  /// What Swift gives the focused field with the next answer.
  (int, String, int, int)? text;
  Uint8List lastEdit = Uint8List(0);

  Pointer<NativeRecord> _answer() {
    final bytes = _next;
    _next = null;
    _record.ref
      ..flags = 0
      ..session = 1
      ..deadline = -1
      ..batchLength = bytes?.length ?? 0;
    if (bytes != null) {
      final memory = allocate<Uint8>(bytes.length);
      memory.asTypedList(bytes.length).setAll(0, bytes);
      _record.ref.batch = memory;
    }
    if (text case (final node, final string, final start, final end)?) {
      text = null;
      final units = utf8.encode(string), memory = allocate<Uint8>(units.length);
      memory.asTypedList(units.length).setAll(0, units);
      _record.ref
        ..flags = 2
        ..textNode = node
        ..textOrigin = 1
        ..text = memory
        ..textLength = units.length
        ..selectionStart = start
        ..selectionEnd = end;
    }
    return _record;
  }

  @override
  int Function() get checkThreads => () => 3;
  @override
  double Function() get monotonicTime => () => 0;
  @override
  Pointer<NativeRecord> Function(Pointer<AttachInfo>) get attach => (_) => _answer();
  @override
  void Function(int) get detach => (session) => events.add('detach $session');
  @override
  SessionCall get drain => (_) => _answer();
  @override
  Pointer<NativeRecord> Function(int, int, int, double, double, double, Pointer<Uint8>, int) get event => (_, node, event, _, _, _, _, _) {
    events.add('${HostEvent.values[event - 1].name} $node');
    return _answer();
  };
  @override
  Pointer<NativeRecord> Function(int, int, int, Pointer<Uint8>, int, int, int, int) get edit => (_, node, _, text, length, start, end, _) {
    lastEdit = Uint8List.fromList(text.asTypedList(length));
    events.add('edit $node "${utf8.decode(text.asTypedList(length))}" $start..$end');
    return _answer();
  };
  @override
  ByteData? sendTextInput(ByteData message, {required bool isInEdit}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _children(Writer writer, List<int> ids) {
  writer
    ..op(4, 0)
    ..i32(ids.length);
  ids.forEach(writer.i32);
}

/// `caret`: the selection that Swift gives each field, -1 for none.
Uint8List _fields(List<int> ids, {int caret = -1}) {
  final writer = Writer();
  for (final id in ids) {
    _field(writer, id, caret: caret);
    writer.op(3, id);
    for (final value in [0.0, 50.0 * id, 200.0, 40.0]) {
      writer.f32(value);
    }
  }
  _children(writer, ids);
  return writer.batch();
}

void _field(Writer writer, int id, {int caret = -1}) {
  writer
    ..op(1, id)
    ..op(2, id)
    ..u8(3)
    ..u8(1)
    ..string('text $id')
    ..i32(caret)
    ..i32(caret)
    ..string('')
    ..f32(16)
    ..u8(400 & 0xff)
    ..u8(400 >> 8);
  for (var i = 0; i < 3 + 4; i++) {
    writer.u8(0);
  }
  writer
    ..u8(1)
    ..u8(0)
    ..u8(0)
    ..u8(0);
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late _Library library;
  late SwiftHost host;
  SwiftTextFieldState field(WidgetTester tester, int id) =>
      tester.stateList<SwiftTextFieldState>(find.byType(SwiftTextField)).firstWhere((state) => state.widget.node.id == id);

  Future<void> showBatch(WidgetTester tester, Uint8List batch) async {
    library = _Library(batch);
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  Future<void> show(WidgetTester tester) async {
    await showBatch(tester, _fields([1, 2]));
    for (final id in [1, 2]) {
      field(tester, id).focus.requestFocus();
      await tester.pump();
    }
    // Flutter puts the caret at the end of a field that has none.
    expect(library.events, ['focusGained 1', 'edit 1 "text 1" 6..6', 'focusLost 1', 'focusGained 2', 'edit 2 "text 2" 6..6']);
    library.events.clear();
  }

  testWidgets('the focus of a removed field goes to no other field, and its edits go nowhere', (tester) async {
    await show(tester);
    final writer = Writer()..op(5, 2);
    _children(writer, [1]);
    library.batch(writer.batch());
    host.drain();
    field(tester, 2).controller.text = 'typed before the next frame';
    await tester.pump();
    await tester.pump();
    expect(find.byType(SwiftTextField), findsOneWidget);
    expect(field(tester, 1).focus.hasFocus, isFalse);
    expect(library.events, isEmpty);
  });

  testWidgets('Swift hears that the focus has left when the view goes', (tester) async {
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    expect(library.events, ['focusLost 2']);
  });

  testWidgets('Swift is detached when its first scene cannot be shown', (_) async {
    final broken = _Library(_fields([1])..[4] = 9);
    expect(() => SwiftHost.attach(broken), throwsFormatException);
    expect(broken.events, ['detach 1']);
  });

  testWidgets('the first key in a field with a caret reaches Swift', (tester) async {
    await showBatch(tester, _fields([1], caret: 6));
    field(tester, 1).focus.requestFocus();
    await tester.pump();
    library.events.clear();
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'text 1x', selection: TextSelection.collapsed(offset: 7)));
    expect(library.events, ['edit 1 "text 1x" 7..7']);
  });

  testWidgets('a text that starts with U+FEFF keeps it, and its selection', (tester) async {
    await showBatch(tester, _fields([1], caret: 6));
    field(tester, 1).focus.requestFocus();
    await tester.pump();
    library.text = (1, '\uFEFF\uFEFFA', 3, 3);
    host.drain();
    final controller = field(tester, 1).controller;
    expect(controller.text.codeUnits, [0xFEFF, 0xFEFF, 0x41]);
    expect(controller.selection, const TextSelection.collapsed(offset: 3));
    library.events.clear();
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '\uFEFF\uFEFFAB', selection: TextSelection.collapsed(offset: 4)));
    expect(library.lastEdit, [0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x41, 0x42]);
    expect(library.events.single, endsWith('4..4'));
  });
}
