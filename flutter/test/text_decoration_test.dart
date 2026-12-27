import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final family = WireFont.systemSansFamily;
    final data = File('fonts/${family.split('/').last}.ttf').readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(data)))).load();
  });

  Uint8List text(double size, {bool rtl = false, bool decorated = true}) {
    final writer = Writer()
      ..f32(size)
      ..u16(400)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..u32(0xFF000000)
      ..i32(0)
      ..u8((rtl ? 0x40 : 0) | (decorated ? 0x20 : 0))
      ..f32s([0, 0])
      ..string('AA\nBB');
    if (decorated) {
      writer
        ..i32(2)
        ..i32(0)..i32(2)..u8(2)..u8(0)..u32(red)
        ..i32(3)..i32(5)..u8(1)..u8(0)..u32(blue);
    }
    return writer.body();
  }

  test('strike and underline paint their own lines without changing measurement', () async {
    for (final size in [17.0, 34.0]) {
      for (final rtl in [false, true]) {
        final bytes = text(size, rtl: rtl);
        final decorated = WireText.read(WireReader(bytes));
        final plain = WireText.read(WireReader(text(size, rtl: rtl, decorated: false))).layout(100);
        final paragraph = decorated.layout(100);
        expect(paragraph.numberOfLines, 2);
        expect(paragraph.height, plain.height);
        expect(paragraph.longestLine, plain.longestLine);
        plain.dispose();
        final scene = Scene();
        final writer = Writer();
        writer
          ..node(1, 1, [0, 0, 100, 100], () => writer.bytes(bytes))
          ..children(0, [1]);
        scene.apply(writer.batch());
        final at = await pixels(scene);
        scene.dispose();
        final split = decorated.lines!.pitch.round();
        var struck = 0, underlined = 0;
        for (var y = 0; y < 100; y++) {
          for (var x = 0; x < 100; x++) {
            final pixel = at(x, y);
            if (pixel & 0xFF0000 != 0) {
              expect(y, lessThan(split));
              expect(x >= 50, rtl);
              struck++;
            }
            if (pixel & 0xFF != 0) {
              expect(y, greaterThan(split));
              expect(x >= 50, rtl);
              underlined++;
            }
          }
        }
        expect(struck, greaterThan(0));
        expect(underlined, greaterThan(0));
        paragraph.dispose();
      }
    }
  });
}
