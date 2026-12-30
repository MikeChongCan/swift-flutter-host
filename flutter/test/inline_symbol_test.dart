import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/image.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

// iOS 27.3, 17 pt regular. Each object in the string is a filled star.
Uint8List _text(String string, {int limit = 0, bool rtl = false, void Function(Writer)? styles}) {
  final positions = RegExp('\uFFFC').allMatches(string);
  final writer = Writer()
    ..f32(17)
    ..u16(400)
    ..u8(0)
    ..u8(0)
    ..u8(0)
    ..u32(blue)
    ..i32(limit)
    ..u8((rtl ? 0xC0 : 0x80) | (styles == null ? 0 : 0x20))
    ..f32s([0, 0])
    ..string(string)
    ..i32(positions.length);
  for (final position in positions) {
    writer
      ..i32(position.start)
      ..string('star')
      ..u8(1)
      ..u16(0x8000 | 400)
      ..f32(20.4)
      ..u8(0)
      ..u32(red)
      ..f32s([22, 62 / 3, 52 / 3, 5 / 3, 4 / 3, 56 / 3, 18])
      ..u8(0);
  }
  styles?.call(writer);
  return writer.body();
}

List<double> _measure(Uint8List text, double width) {
  final memory = allocate<Uint8>(text.length), result = allocate<Float>(20);
  try {
    memory.asTypedList(text.length).setAll(0, text);
    expect(measureText(memory, text.length, width, result), 0);
    return [...result.asTypedList(5)];
  } finally {
    free(memory);
    free(result);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final family in [WireSymbol.fontFamily, WireFont.systemSansFamily]) {
      final font = File('fonts/${family.split('/').last}.ttf').readAsBytesSync();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(font)))).load();
    }
  });

  test('an inline symbol reserves its advance and grows the line above its baseline', () async {
    final text = _text('A\uFFFCB');
    final measured = _measure(text, -1);
    expect(measured[0] - _measure(_text('AB'), -1)[0], closeTo(22, 0.1));
    expect((measured[1] * 3).ceil(), 65);
    expect(measured[2], closeTo(52 / 3, 0.001));
    final writer = Writer();
    writer
      ..node(1, 1, [0, 0, 44, 65 / 3], () => writer.bytes(text))
      ..children(0, [1]);
    final scene = Scene()
      ..pixelRatio = 3
      ..apply(writer.batch());
    addTearDown(scene.dispose);
    final pixel = await pixels(scene);
    expect(pixel(22, 10), red);
    final paragraph = scene.nodes[1]!.paragraph!;
    expect(paragraph.numberOfLines, 1);
    expect(paragraph.getBoxesForPlaceholders().single.toRect().width, closeTo(22, 0.01));
  });

  test('solid text beside a symbol keeps its own ink and underline in one paragraph', () async {
    const green = 0xff00ff00;
    for (final decorated in [false, true]) {
      Uint8List sample(bool highlight) => _text('\uFFFCMMWW', styles: (writer) {
        writer.i32((decorated ? 2 : 0) + (highlight ? 1 : 0));
        if (decorated) {
          writer
            ..i32(1)..i32(3)..u8(29)..u8(0)..u32(green)
            ..i32(1)..i32(3)..u8(0)..u8(0x80)..f32(1.5);
        }
        if (highlight) writer..i32(1)..i32(3)..u8(0)..u8(0x81)..u32(red);
      });

      final text = sample(true);
      expect(_measure(text, 100), _measure(sample(false), 100));
      final writer = Writer();
      writer
        ..node(1, 1, [0, 0, 100, 40], () => writer.bytes(text))
        ..children(0, [1]);
      final scene = Scene()..apply(writer.batch());
      addTearDown(scene.dispose);
      final at = await pixels(scene);
      final paragraph = scene.nodes[1]!.paragraph!;
      expect(paragraph.numberOfLines, 1);
      expect(at(11, 10), red);
      final box = paragraph.getBoxesForRange(1, 3).single;
      var highlighted = 0, plain = 0, underline = 0;
      for (var x = box.left.ceil() + 1; x < 100; x++) {
        for (var y = 0; y < 40; y++) {
          final pixel = at(x, y);
          if (pixel >> 24 == 0) continue;
          final rgb = pixel & 0xffffff;
          if (x < box.right.floor()) {
            if (rgb == (red & 0xffffff)) highlighted++;
            if (rgb == (green & 0xffffff)) underline++;
          } else if (rgb == (blue & 0xffffff)) {
            plain++;
          }
        }
      }
      expect(highlighted, greaterThan(10));
      expect(plain, greaterThan(10));
      expect(underline > 0, decorated);
    }
  });

  test('a symbol on the second line only changes that line', () async {
    final text = _text('A\n\uFFFC');
    final metrics = _measure(text, -1);
    expect(metrics[2], closeTo(17 * 1950 / 2048, 0.001));
    expect(metrics[1], closeTo(17 * 2444 / 2048 + 52 / 3 + 17 * 494 / 2048, 0.001));
    expect(metrics[4], closeTo(17 * 2444 / 2048 + 52 / 3, 0.001));
    final writer = Writer();
    writer
      ..node(1, 1, [0, 0, 40, 43], () => writer.bytes(text))
      ..children(0, [1]);
    final scene = Scene()..apply(writer.batch());
    addTearDown(scene.dispose);
    final pixel = await pixels(scene);
    expect(pixel(11, 31), red);
    expect(_measure(_text('A\n\uFFFC', limit: 1), -1)[1], closeTo(17 * 2444 / 2048, 0.001));
  });

  test('wrapping and truncation keep the same symbols in layout and paint', () async {
    for (final limit in [0, 1]) {
      final text = _text('\uFFFC\uFFFC\uFFFC', limit: limit);
      final metrics = _measure(text, 46);
      final writer = Writer();
      writer
        ..node(1, 1, [0, 0, 46, (metrics[1] * 3).ceil() / 3], () => writer.bytes(text))
        ..children(0, [1]);
      final scene = Scene()
        ..pixelRatio = 3
        ..apply(writer.batch());
      addTearDown(scene.dispose);
      final at = await pixels(scene);
      final paragraph = scene.nodes[1]!.paragraph!;
      expect(paragraph.numberOfLines, limit == 1 ? 1 : 2);
      expect(paragraph.longestLine, closeTo(metrics[0], 0.01));
      expect(at(11, 10), red);
      expect(at(11, 32), limit == 1 ? clear : red);
      expect(at(33, 10) == red, limit != 1);
    }
  });

  test('a leading right-to-left symbol starts on the right', () {
    final text = WireText.read(WireReader(_text('\uFFFC', rtl: true)));
    final paragraph = text.layout(60);
    expect(paragraph.getBoxesForPlaceholders().single.left, closeTo(38, 0.01));
    paragraph.dispose();
  });
}
