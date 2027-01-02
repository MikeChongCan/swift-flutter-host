import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:typed_data';

import 'package:swift_host/src/native.dart' show AttachInfo, NativeViewMetrics;
import 'package:swift_host/swift_host.dart';

/// A Swift library whose batches the test writes.
class FakeLibrary implements NativeLibrary {
  FakeLibrary(this._next);
  Uint8List? _next;
  final events = <String>[];
  final linkOrigins = <double>[];
  bool canGoBack = false;
  bool handlesKeys = true;
  bool acceptsDrag = true;
  final refusedDragTargets = <int>{};
  bool reportSubmission = false;
  int sessionID = 0;
  final locales = <(int, String)>[];
  final edits = <(int, int)>[];
  void Function(NativeViewMetrics)? onMetrics;
  final _record = allocate<NativeRecord>(sizeOf<NativeRecord>());

  void batch(Uint8List bytes) => _next = bytes;

  /// What Swift gives the focused field with the next answer.
  (int, String, int, int)? text;
  Uint8List lastEdit = Uint8List(0);

  Pointer<NativeRecord> _answer() {
    final bytes = _next;
    _next = null;
    _record.ref
      ..flags = canGoBack ? 4 : 0
      ..session = sessionID
      ..deadline = -1
      ..batchLength = bytes?.length ?? 0;
    if (reportSubmission) {
      _record.ref.flags |= 32;
      reportSubmission = false;
    }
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
        ..flags |= 2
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
  bool mayStartBackground = false;
  @override
  bool Function(int) get backgroundAvailable => (_) => mayStartBackground;
  int? attachedPhase, attachedScene;
  @override
  double Function() get monotonicTime => () => 0;
  /// The list of pictures that Swift gets, a copy.
  Uint8List images = Uint8List(0);
  @override
  Pointer<NativeRecord> Function(Pointer<AttachInfo>) get attach => (info) {
    sessionID++;
    attachedPhase = info.ref.phase;
    attachedScene = info.ref.scene;
    onMetrics?.call(info.ref.metrics);
    images = Uint8List.fromList(info.ref.images.asTypedList(info.ref.imagesLength));
    return _answer();
  };
  final logs = <String>[];
  @override
  void log(String line) => logs.add(line);
  @override
  void Function(int) get detach => (session) => events.add('detach $session');
  /// What Swift does in a step.
  void Function()? onFrame;
  @override
  Pointer<NativeRecord> Function(int, double, Pointer<NativeViewMetrics>) get frame => (_, _, metrics) {
    onMetrics?.call(metrics.ref);
    events.add('frame');
    onFrame?.call();
    return _answer();
  };
  @override
  Pointer<NativeRecord> Function(int, int) get phase => (session, phase) {
    events.add('phase $session $phase');
    return _answer();
  };
  @override
  SessionCall get drain => (_) => _answer();
  @override
  SessionCall get back => (session) {
    events.add('back $session');
    canGoBack = false;
    return _answer()..ref.flags |= 8;
  };
  @override
  Pointer<NativeRecord> Function(int, int, int, double, double, double, Pointer<Uint8>, int) get event => (session, node, event, a, b, c, data, length) {
    if (event == -77) {
      events.add('fontsChanged $session');
      return _answer();
    }
    if (event == -76) {
      events.add('screen $session ${utf8.decode(data.asTypedList(length))}');
      return _answer();
    }
    if (event == -75) {
      final token = utf8.decode(data.asTypedList(length));
      events.add('drag ${a.toInt()} $node $b $c $token');
      return _answer()..ref.flags |= acceptsDrag && !refusedDragTargets.contains(node) && (a != 1 || node != 0) ? 64 : 0;
    }
    if (event == -74) {
      events.add('preview $a $b $c');
      if (a == 3) canGoBack = false;
      return _answer()..ref.flags |= 8;
    }
    if (event == -73) {
      events.add('submitted $session $a $b');
      return _answer();
    }
    if (event == -72) {
      locales.add((session, utf8.decode(data.asTypedList(length))));
      return _answer();
    }
    if (event == -70 || event == -71) {
      if (event == -71) linkOrigins.add(a);
      final text = utf8.decode(data.asTypedList(length));
      events.add(event == -70 ? 'key $node $a $b $c $text' : 'link $text');
      return _answer()..ref.flags |= handlesKeys ? 16 : 0;
    }
    final kind = HostEvent.values[event - 1];
    events.add(switch (kind) {
      HostEvent.accessibilityAction when a < 0 => 'gesture $node $a $b $c',
      HostEvent.displayCorner || HostEvent.pressed || HostEvent.scrollPhase || HostEvent.accessibilityAction => '${kind.name} $node $a',
      HostEvent.pointerSample || HostEvent.stylusPose ||
      HostEvent.localDrop || HostEvent.hover => '${kind.name} $node $a $b $c',
      HostEvent.scrolled => 'scrolled $node $a $b $c',
      _ => '${kind.name} $node',
    });
    return _answer();
  };
  @override
  Pointer<NativeRecord> Function(int, int, int, Pointer<Uint8>, int, int, int, int) get edit => (session, node, sequence, text, length, start, end, _) {
    edits.add((session, sequence));
    lastEdit = Uint8List.fromList(text.asTypedList(length));
    events.add('edit $node "${utf8.decode(text.asTypedList(length))}" $start..$end');
    return _answer();
  };
  @override
  ByteData? sendTextInput(ByteData message, {required bool isInEdit}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
