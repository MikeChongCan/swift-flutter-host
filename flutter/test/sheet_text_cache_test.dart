import 'dart:ffi' hide Size;

import 'package:flutter/services.dart' show JSONMessageCodec, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart' show measureText;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

class _FontLibrary extends FakeLibrary {
  _FontLibrary(super.bytes);
  int changes = 0;

  @override
  Pointer<NativeRecord> Function(int, int, int, double, double, double, Pointer<Uint8>, int) get event =>
      (session, node, event, a, b, c, bytes, length) {
        if (event == -77) {
          changes++;
          return drain(session);
        }
        return super.event(session, node, event, a, b, c, bytes, length);
      };
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  testWidgets('font changes discard both measured and painted paragraphs', (tester) async {
    final text = (Writer()
      ..f32(16)..u16(400)..u8(0)..u8(0)..u8(0)
      ..u32(0xff000000)..i32(0)..u8(0)..f32s([0, 0])..string('Priority')).body();
    final writer = Writer();
    writer
      ..node(1, 1, [0, 0, 180, 32], () => writer.bytes(text))
      ..children(0, [1]);
    final library = _FontLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.pump();
    final input = allocate<Uint8>(text.length), result = allocate<Float>(20);
    addTearDown(() => free(input));
    addTearDown(() => free(result));
    input.asTypedList(text.length).setAll(0, text);
    expect(measureText(input, text.length, -1, result), 0);
    final before = host.scene.nodes[1]!.paragraph;
    expect(host.debugMetrics.sharedTextLayouts, 1);
    Future<void> notify() => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.system.name, const JSONMessageCodec().encodeMessage({'type': 'fontsChange'}), null,
    );
    await notify();
    expect(library.changes, 1);
    expect(host.debugMetrics.sharedTextLayouts, 0);
    await tester.pump();
    expect(host.scene.nodes[1]!.paragraph, isNot(same(before)));
    await tester.pumpWidget(const SizedBox.shrink());
    await notify();
    expect(library.changes, 1);
  });
}
