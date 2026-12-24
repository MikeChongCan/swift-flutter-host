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
  Pointer<NativeRecord> Function(int, int, int, Pointer<Uint8>, int, int, int, int) get edit => (_, node, _, _, _, _, _, _) {
    events.add('edit $node');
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

Uint8List _fields(List<int> ids) {
  final writer = Writer();
  for (final id in ids) {
    writer
      ..op(1, id)
      ..op(2, id)
      ..u8(3)
      ..u8(1)
      ..string('text $id')
      ..i32(-1)
      ..i32(-1)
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
      ..u8(0)
      ..op(3, id);
    for (final value in [0.0, 50.0 * id, 200.0, 40.0]) {
      writer.f32(value);
    }
  }
  _children(writer, ids);
  return writer.batch();
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late _Library library;
  late SwiftHost host;
  SwiftTextFieldState field(WidgetTester tester, int id) =>
      tester.stateList<SwiftTextFieldState>(find.byType(SwiftTextField)).firstWhere((state) => state.widget.node.id == id);

  Future<void> show(WidgetTester tester) async {
    library = _Library(_fields([1, 2]));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    for (final id in [1, 2]) {
      field(tester, id).focus.requestFocus();
      await tester.pump();
    }
    expect(library.events, ['focusGained 1', 'focusLost 1', 'focusGained 2']);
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
}
