import 'dart:ffi' hide Size;

import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/native.dart' show NativeViewMetrics;
import 'package:swift_host/src/semantics.dart' show SceneSemantics;
import 'package:swift_host/src/text.dart' show measureText;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _text(Writer writer, String value) {
  writer
    ..f32(16)..u16(400)..u8(0)..u8(0)..u8(0)
    ..u32(0xff000000)..i32(0)..u8(0)..f32s([0, 0])..string(value);
}

class _MetricsLibrary extends FakeLibrary {
  _MetricsLibrary() : super(null);

  void Function()? onEdit, onStats;

  @override
  Pointer<NativeRecord> Function(int, int, int, Pointer<Uint8>, int, int, int, int) get edit =>
      (session, node, sequence, text, length, start, end, composing) {
        onEdit?.call();
        return super.edit(session, node, sequence, text, length, start, end, composing);
      };

  @override
  void Function(Pointer<SessionStats>) get readSessionStats => (stats) {
    final length = sizeOf<SessionStats>();
    stats.cast<Uint8>().asTypedList(length).fillRange(0, length, 0);
    onStats?.call();
  };
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('snapshots count existing layouts and the attached semantics subtree', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final writer = Writer();
    writer.node(1, 1, [10, 10, 190, 70], () => _text(writer, 'One\nTwo'));
    writer.node(2, 0x78, [10, 90, 140, 40], () {
      writer..i32(1)..u8(3)..f32s([10, 10, 0, 0]);
      _text(writer, 'In a Canvas');
    });
    writer.children(0, [1, 2]);
    final library = FakeLibrary(writer.batch(minor: 2));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);

    final initial = host.debugMetrics;
    expect(initial.sceneNodes, 3);
    expect(initial.textLayouts, 1); // Canvas text was decoded. Scene text has not been painted.
    expect(initial.semanticsNodes, 0);
    expect(host.debugMetrics, initial);

    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    // Main text paragraph, its two split rows and the Canvas paragraph.
    expect(host.debugMetrics.textLayouts, 4);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    int count(SemanticsNode node) {
      var result = 1;
      node.visitChildren((child) { result += count(child); return true; });
      return result;
    }
    final built = count(tester.getSemantics(find.byType(SceneSemantics)));
    expect(built, greaterThan(1));
    expect(host.debugMetrics.semanticsNodes, built);

    library.batch((Writer()
          ..op(5, 1)
          ..op(5, 2)
          ..children(0, []))
        .batch());
    host.frame();
    await tester.pump();
    expect(host.debugMetrics.sceneNodes, 1);
    expect(host.debugMetrics.textLayouts, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(host.debugMetrics.semanticsNodes, 0);
    semantics.dispose();
  });

  testWidgets('host and shared FFI buffers are counted only for their lifetime', (_) async {
    final library = _MetricsLibrary();
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    final frameBytes = sizeOf<NativeViewMetrics>();
    expect((host.debugMetrics.ffiBuffers, host.debugMetrics.ffiBytes), (1, frameBytes));
    library.onEdit = () {
      expect((host.debugMetrics.ffiBuffers, host.debugMetrics.ffiBytes), (2, frameBytes + 3));
      expect(host.debugMetrics.sharedFfiBuffers, 0);
    };
    host.sendEdit(1, const TextEditingValue(text: 'abc'));
    expect((host.debugMetrics.ffiBuffers, host.debugMetrics.ffiBytes), (1, frameBytes));

    library.onStats = () {
      expect(host.debugMetrics.ffiBuffers, 1);
      expect((host.debugMetrics.sharedFfiBuffers, host.debugMetrics.sharedFfiBytes), (1, sizeOf<SessionStats>()));
    };
    library.sessionStats();
    expect((host.debugMetrics.sharedFfiBuffers, host.debugMetrics.sharedFfiBytes), (0, 0));
    host.close();
    expect((host.debugMetrics.ffiBuffers, host.debugMetrics.ffiBytes), (0, 0));
  });

  testWidgets('the isolate measurement cache remains separate from the host', (_) async {
    final host = SwiftHost.attach(FakeLibrary(null));
    addTearDown(host.close);
    final result = allocate<Float>(sizeOf<Float>() * 16);
    addTearDown(() => free(result));
    for (final value in ['First measurement', 'Second measurement']) {
      final writer = Writer();
      _text(writer, value);
      final bytes = writer.body(), input = allocate<Uint8>(bytes.length);
      try {
        input.asTypedList(bytes.length).setAll(0, bytes);
        expect(measureText(input, bytes.length, 300, result), 0);
        final live = host.debugMetrics;
        expect((live.textLayouts, live.sharedTextLayouts), (0, 1));
      } finally {
        free(input);
      }
    }
  });
}
