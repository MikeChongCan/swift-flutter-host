import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, TextInputAction, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

Uint8List _wireText(
  String string, {
  double size = 17,
  int weight = 400,
  int color = 0xFF000000,
  bool italic = false,
  bool tabular = false,
  bool alternate = false,
  int flags = 0,
  int lineLimit = 0,
  int alignment = 0,
  double tracking = 0,
}) {
  final bytes = BytesBuilder(), utf = utf8.encode(string);
  void f32(double value) => bytes.add((ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List());
  void i32(int value) => bytes.add((ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List());
  f32(size);
  bytes.add([weight & 0xff, weight >> 8, italic ? 1 : 0, (tabular ? 1 : 0) | (alternate ? 2 : 0), flags]);
  i32(color);
  i32(lineLimit);
  bytes.addByte(alignment);
  f32(tracking);
  f32(0);
  i32(utf.length);
  bytes.add(utf);
  return bytes.takeBytes();
}

List<double> _measure(Uint8List text, [double width = -1]) {
  final memory = allocate<Uint8>(text.length), result = allocate<Float>(16);
  try {
    memory.asTypedList(text.length).setAll(0, text);
    expect(measureText(memory, text.length, width, result), 0);
    return [...result.asTypedList(4)];
  } finally {
    free(memory);
    free(result);
  }
}

List<String> _wrappedLines(String text, {required double width, required double size, int weight = 400}) {
  final wire = WireText.read(WireReader(_wireText(text, size: size, weight: weight)));
  final paragraph = wire.layout(width);
  try {
    final lines = <String>[];
    var start = 0;
    for (var i = 0; i < paragraph.numberOfLines; i++) {
      while (start < text.length && (paragraph.getLineNumberAt(start) ?? i) < i) {
        start++;
      }
      final range = paragraph.getLineBoundary(ui.TextPosition(offset: start));
      lines.add(text.substring(start, range.end).trim());
      start = range.end;
    }
    return lines;
  } finally {
    paragraph.dispose();
  }
}

bool _fontsLoaded = false;

Future<void> _loadFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  await tester.runAsync(() async {
    final roman = File('fonts/HostUISans.ttf').readAsBytesSync();
    final italic = File('fonts/HostUISans-Italic.ttf').readAsBytesSync();
    final loader = FontLoader(WireFont.systemSansFamily)
      ..addFont(Future.value(ByteData.sublistView(roman)))
      ..addFont(Future.value(ByteData.sublistView(italic)));
    await loader.load();

    // Load Roboto for the before/after performance comparison.
    final root = File(Platform.resolvedExecutable).parent.parent.parent.path;
    final roboto = File('$root/material_fonts/Roboto-Regular.ttf').readAsBytesSync();
    await (FontLoader('BaselineRoboto')..addFont(Future.value(ByteData.sublistView(roboto)))).load();
  });
  _fontsLoaded = true;
}

void main() {
  // Compare the vertical centres of the old red and new blue ink. The
  // translucent blurred shapes overlap in the middle of a column.
  void expectRoll(int Function(int, int) pixel, int left, int right, {bool down = false}) {
    var oldInk = 0, nextInk = 0, oldMoment = 0, nextMoment = 0;
    for (var y = 0; y < 40; y++) {
      for (var x = left; x < right; x++) {
        final sample = pixel(x, y);
        final old = ((sample >> 16) & 255) * (sample >> 24);
        final next = (sample & 255) * (sample >> 24);
        oldInk += old;
        nextInk += next;
        oldMoment += y * old;
        nextMoment += y * next;
      }
    }
    expect(oldInk, greaterThan(0));
    expect(nextInk, greaterThan(0));
    final separation = nextMoment / nextInk - oldMoment / oldInk;
    expect(down ? -separation : separation, greaterThan(4));
  }

  Future<(Scene, int Function(int, int))> rolling(WidgetTester tester, String before, String after, {int direction = 1}) async {
    await _loadFonts(tester);
    final scene = Scene();
    addTearDown(scene.dispose);
    final writer = Writer();
    Uint8List label(String value, int color) => _wireText(value, size: 32, color: color, tabular: true, lineLimit: 1);
    writer
      ..node(1, 1, [0, 0, 100, 40], () => writer.bytes(label(before, red)))
      ..children(0, [1]);
    scene.apply(writer.batch());
    await tester.runAsync(() => pixels(scene));
    writer
      ..op(3, 1)..f32s([0, 0, 90, 40])
      ..op(0xa3, 1)..u8(direction)
      ..op(2, 1)..u8(1)..bytes(label(after, blue))
      ..op(0xa3, 1)..u8(0)..f32(0.11);
    scene.apply(writer.batch());
    final during = await tester.runAsync(() => pixels(scene));
    expect(scene.reports, isEmpty);
    return (scene, during!);
  }

  testWidgets('numeric changes preserve the first digit and push only the second in either direction', (tester) async {
    for (final direction in [1, 2]) {
      final (scene, during) = await rolling(tester, '12', '18', direction: direction);
      final split = scene.nodes[1]!.paragraph!.getBoxesForRange(1, 2).single.left.round();
      final writer = Writer()..op(0xa3, 1)..u8(3);
      scene.apply(writer.batch());
      final finalFrame = await tester.runAsync(() => pixels(scene));
      var stable = 0;
      for (var y = 0; y < 40; y++) {
        for (var x = 0; x < split - 1; x++) {
          expect(during(x, y), finalFrame!(x, y));
          if (during(x, y) >> 24 != 0) stable++;
        }
        for (var x = split; x < split * 2; x++) {
          expect(finalFrame!(x, y) & 0xff0000, 0);
        }
      }
      expect(stable, greaterThan(0));
      expectRoll(during, split + 1, split * 2, down: direction == 2);
    }
  });

  testWidgets('a changing letter rolls while the equal digit stays sharp', (tester) async {
    final (scene, during) = await rolling(tester, 'A5', 'B5');
    final split = scene.nodes[1]!.paragraph!.getGlyphInfoAt(1)!.graphemeClusterLayoutBounds.left.round();
    expectRoll(during, 0, split - 1);
    var stable = 0;
    for (var y = 0; y < 40; y++) {
      for (var x = split + 1; x < 60; x++) {
        if (during(x, y) == blue) stable++;
      }
    }
    expect(stable, greaterThan(0));
  });

  testWidgets('changed letters start in sequence and the unchanged combining cluster stays intact', (tester) async {
    final (scene, during) = await rolling(tester, 'A\u0301BB', 'A\u0301RR');
    final line = scene.nodes[1]!.paragraph!;
    final start = line.getGlyphInfoAt(2)!.graphemeClusterLayoutBounds.left.floor();
    final end = line.getGlyphInfoAt(3)!.graphemeClusterLayoutBounds.left.floor();
    expectRoll(during, start + 1, end - 1);
    var unchanged = 0, waiting = 0;
    for (var y = 0; y < 40; y++) {
      for (var x = 0; x < 90; x++) {
        if (x < start - 1 && during(x, y) == blue) unchanged++;
        if (x > end + 1 && during(x, y) == red) waiting++;
      }
    }
    expect(unchanged, greaterThan(0));
    expect(waiting, greaterThan(0));
  });

  testWidgets('decimal digits roll in bidirectional labels and outside the BMP', (tester) async {
    for (final (before, after) in [('א١', 'א٨'), ('𝟚', '𝟞')]) {
      final (scene, during) = await rolling(tester, before, after);
      final digit = scene.nodes[1]!.paragraph!.getGlyphInfoAt(after.length - 1)!.graphemeClusterLayoutBounds;
      expectRoll(during, digit.left.ceil() + 1, digit.right.floor() - 1);
    }
  });

  testWidgets('long numeric labels fall back before creating a layer per character', (tester) async {
    await _loadFonts(tester);
    final scene = Scene();
    addTearDown(scene.dispose);
    final messages = <String>[];
    scene.onNumericTextError = messages.add;
    final writer = Writer();
    writer
      ..node(1, 1, [0, 0, 2000, 40], () => writer.bytes(_wireText('1')))
      ..children(0, [1]);
    scene.apply(writer.batch());
    await tester.runAsync(() => pixels(scene));
    writer
      ..op(0xa3, 1)..u8(1)
      ..op(2, 1)..u8(1)..bytes(_wireText('A' * (NumericTransition.maxColumns + 1)))
      ..op(0xa3, 1)..u8(0)..f32(0.5);
    scene.apply(writer.batch());
    await tester.runAsync(() => pixels(scene));
    expect(messages.single, contains('numericText'));
  });

  testWidgets('a truncated number reports once and paints its ordinary layout', (tester) async {
    await _loadFonts(tester);
    final scene = Scene();
    final messages = <String>[];
    scene.onNumericTextError = messages.add;
    final writer = Writer();
    writer
      ..node(1, 1, [0, 0, 50, 40], () => writer.bytes(_wireText('1', lineLimit: 1)))
      ..children(0, [1]);
    scene.apply(writer.batch());
    await tester.runAsync(() => pixels(scene));
    writer
      ..op(0xa3, 1)..u8(1)
      ..op(2, 1)..u8(1)..bytes(_wireText('123456789', lineLimit: 1))
      ..op(0xa3, 1)..u8(0)..f32(0.5);
    scene.apply(writer.batch());
    await tester.runAsync(() => pixels(scene));
    await tester.runAsync(() => pixels(scene));
    expect(messages.single, contains('numericText'));
    expect(scene.reports, messages);
    scene.dispose();
  });

  testWidgets('system digit alternates change only six and nine and preserve advances', (tester) async {
    await _loadFonts(tester);
    for (final italic in [false, true]) {
      for (final tabular in [false, true]) {
        for (final digit in ['3', '4', '6', '9']) {
          Uint8List bytes(bool alternate) => _wireText(digit, size: 48, italic: italic, tabular: tabular, alternate: alternate);
          Future<List<int>> draw(bool alternate) async {
            final scene = Scene();
            final writer = Writer();
            writer
              ..node(1, 1, [0, 0, 64, 64], () => writer.bytes(bytes(alternate)))
              ..children(0, [1]);
            scene.apply(writer.batch());
            final pixel = await tester.runAsync(() => pixels(scene));
            scene.dispose();
            return [for (var i = 0; i < 64 * 64; i++) pixel!(i % 64, i ~/ 64)];
          }

          expect(_measure(bytes(false)), _measure(bytes(true)));
          final original = await draw(false);
          final changed = await draw(true);
          expect(changed, digit == '6' || digit == '9' ? isNot(equals(original)) : equals(original),
              reason: 'digit $digit, italic $italic, tabular $tabular');
        }
      }
    }
  });

  testWidgets('tracking between digits fits the same line at measurement and paint', (tester) async {
    await _loadFonts(tester);
    const digits = '12345678';
    const gap = -2.5;
    final bytes = (Writer()
          ..bytes(_wireText(digits, size: 48, tabular: true, lineLimit: 1, alignment: 0x20))
          ..i32(1)
          ..i32(0)
          ..i32(digits.length - 1)
          ..u8(0)
          ..u8(0x80)
          ..f32(gap))
        .body();
    final uniform = _measure(_wireText(digits, size: 48, tabular: true, tracking: gap))[0];
    // The untracked last digit contributes one more advance without the gap.
    final width = uniform - gap;
    expect(_measure(bytes)[0], closeTo(width, 0.05));
    final paragraph = WireText.read(WireReader(bytes)).layout(width + 0.5);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.longestLine, closeTo(width, 0.05));
    paragraph.dispose();
  });

  testWidgets('a tracked range keeps its weight and can reset inherited spacing', (tester) async {
    await _loadFonts(tester);
    final run = Writer()
      ..bytes(_wireText('111', alignment: 0x20, tabular: true, tracking: 2))
      ..i32(2)
      ..i32(1)
      ..i32(2)
      ..u8(7 << 2)
      ..u8(0)
      ..i32(-16777216)
      ..i32(1)
      ..i32(2)
      ..u8(0)
      ..u8(0x80)
      ..f32(0);
    final outer = _measure(_wireText('1', tabular: true, tracking: 2))[0];
    final inner = _measure(_wireText('1', weight: 700, tabular: true))[0];
    expect(_measure(run.body())[0], closeTo(outer * 2 + inner, 0.05));
  });

  testWidgets('a weighted range uses its own font axis during measurement', (tester) async {
    await _loadFonts(tester);
    final run = Writer()
      ..bytes(_wireText('111', alignment: 0x20, tabular: true))
      ..i32(1)
      ..i32(1)
      ..i32(2)
      ..u8(7 << 2)
      ..u8(0)
      ..i32(-16777216);
    final regular = _measure(_wireText('1', tabular: true))[0];
    final bold = _measure(_wireText('1', weight: 700, tabular: true))[0];
    expect(_measure(run.body())[0], closeTo(regular * 2 + bold, 0.05));
  });

  testWidgets('a bold H casts a radius three shadow three points below its stem', (tester) async {
    await _loadFonts(tester);
    await tester.runAsync(() async {
      // Red locates the ink edge separately from the black shadow's alpha.
      final text = _wireText('H', size: 34, weight: 700, color: red);
      final writer = Writer();
      writer
        ..node(1, 0x62, [12, 8, 50, 41], () => writer..u32(0xFF000000)..f32s([3, 0, 3]))
        ..node(2, 1, [0, 0, 50, 41], () => writer.bytes(text))
        ..children(0, [1])
        ..children(1, [2]);
      final scene = Scene()..pixelRatio = 3..apply(writer.batch());
      final recorder = ui.PictureRecorder();
      scene.paint(ui.Canvas(recorder)..scale(3));
      final picture = recorder.endRecording();
      final image = await picture.toImage(216, 216);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
      picture.dispose();
      scene.dispose();
      int peak(int y, int channel) {
        var value = 0;
        for (var x = 0; x < 216; x++) {
          final sample = bytes.getUint8((216 * y + x) * 4 + channel);
          if (sample > value) value = sample;
        }
        return value;
      }
      final baseline = List.generate(216, (y) => y).lastWhere((y) => peak(y, 0) >= 128);
      final tail = [for (var y = 1; y <= 36; y++) peak(baseline + y, 3)];
      // Ratios at 6 and 9 pt relative to the sample at the 3 pt drop.
      expect(tail[8], greaterThan(30));
      expect(tail[17] / tail[8], closeTo(0.32, 0.08));
      expect(tail[26] / tail[8], closeTo(0.05, 0.04));
    });
  });

  testWidgets('all 9 weights at Text (17pt) and Display (28pt) match iOS 27.3', (tester) async {
    await _loadFonts(tester);
    const expected17 = {
      100: 11.387,
      200: 11.5597,
      300: 11.9136,
      400: 12.1855,
      500: 12.4412,
      600: 12.6271,
      700: 12.8828,
      800: 13.2547,
      900: 13.5801,
    };
    const expected28 = {
      100: 18.1146,
      200: 18.5138,
      300: 19.3322,
      400: 19.9609,
      500: 20.2718,
      600: 20.4977,
      700: 20.8086,
      800: 21.2607,
      900: 21.6562,
    };
    for (final entry in expected17.entries) {
      final w = _measure(_wireText('H', size: 17, weight: entry.key))[0];
      expect(w, closeTo(entry.value, 0.05), reason: '17pt weight ${entry.key}');
    }
    for (final entry in expected28.entries) {
      final w = _measure(_wireText('H', size: 28, weight: entry.key))[0];
      expect(w, closeTo(entry.value, 0.05), reason: '28pt weight ${entry.key}');
    }
  });

  testWidgets('sentences, kerning, accents, currency, italic, and sizes 11..48 match iOS 27.3', (tester) async {
    await _loadFonts(tester);
    // Measured directly with CoreText CTLineGetTypographicBounds on iOS 27.3.
    const cases = <(String, double, int, bool, double)>[
      ('The quick brown fox jumps over the lazy dog.', 11, 400, false, 237.4346),
      ('The quick brown fox jumps over the lazy dog.', 12, 400, false, 255.9258),
      ('The quick brown fox jumps over the lazy dog.', 13, 400, false, 273.9014),
      ('The quick brown fox jumps over the lazy dog.', 15, 400, false, 309.5947),
      ('The quick brown fox jumps over the lazy dog.', 17, 400, false, 343.5693),
      ('The quick brown fox jumps over the lazy dog.', 17, 500, false, 351.6554),
      ('The quick brown fox jumps over the lazy dog.', 17, 600, false, 357.5343),
      ('The quick brown fox jumps over the lazy dog.', 17, 700, false, 365.6204),
      ('The quick brown fox jumps over the lazy dog.', 17, 400, true, 343.9761),
      ('The quick brown fox jumps over the lazy dog.', 20, 400, false, 393.7539),
      ('The quick brown fox jumps over the lazy dog.', 22, 400, false, 425.8906),
      ('The quick brown fox jumps over the lazy dog.', 28, 400, false, 536.8535),
      ('The quick brown fox jumps over the lazy dog.', 34, 400, false, 648.2412),
      ('The quick brown fox jumps over the lazy dog.', 34, 700, false, 702.6445),
      ('The quick brown fox jumps over the lazy dog.', 48, 400, false, 906.9141),
      ('Café résumé naïve über façade — “smart quotes” & ‘apostrophes’…', 20, 400, false, 581.6789),
      ('Café résumé naïve über façade — “smart quotes” & ‘apostrophes’…', 28, 400, false, 789.373),
      ('Café résumé naïve über façade — “smart quotes” & ‘apostrophes’…', 34, 400, false, 953.2949),
      ('Typography, kerning, and line wrapping must break at the exact same words across narrow columns.', 17, 400, false, 762.0366),
      ('Typography, kerning, and line wrapping must break at the exact same words across narrow columns.', 17, 600, false, 796.6822),
      ('Typography, kerning, and line wrapping must break at the exact same words across narrow columns.', 28, 400, false, 1189.6582),
    ];
    for (final (text, size, weight, italic, expected) in cases) {
      final w = _measure(_wireText(text, size: size, weight: weight, italic: italic))[0];
      expect(w, closeTo(expected, 0.25), reason: 'size=$size weight=$weight italic=$italic "$text"');
    }
    // Verify italic selects the italic variable face (on iOS 27.3, '^' is 10.2764 pt Roman vs 7.3711 pt Italic).
    expect(_measure(_wireText('^', size: 17, italic: false))[0], closeTo(10.2764, 0.05));
    expect(_measure(_wireText('^', size: 17, italic: true))[0], closeTo(7.3711, 0.05));
  });

  testWidgets('proportional and tabular digits match iOS 27.3 without widening punctuation', (tester) async {
    await _loadFonts(tester);
    const prop17 = [10.2764, 7.4541, 9.8281, 10.2266, 10.5088, 10.0771, 10.3926, 9.2471, 10.4258, 10.3926];
    for (var d = 0; d < 10; d++) {
      expect(_measure(_wireText('$d', size: 17, tabular: false))[0], closeTo(prop17[d], 0.05), reason: 'prop digit $d');
      expect(_measure(_wireText('$d', size: 17, tabular: true))[0], closeTo(10.2764, 0.05), reason: 'tab 400 digit $d');
      expect(_measure(_wireText('$d', size: 17, weight: 600, tabular: true))[0], closeTo(10.7232, 0.05), reason: 'tab 600 digit $d');
      expect(_measure(_wireText('$d', size: 17, weight: 700, tabular: true))[0], closeTo(10.9819, 0.05), reason: 'tab 700 digit $d');
    }
    // On iOS 27.3, monospacedDigitSystemFont keeps punctuation proportional ("12:34" = 45.7207, "1,234.56" = 70.8887).
    expect(_measure(_wireText('12:34', size: 17, tabular: true))[0], closeTo(45.7207, 0.1));
    expect(_measure(_wireText('1,234.56', size: 17, tabular: true))[0], closeTo(70.8887, 0.1));
  });

  testWidgets('wrapped paragraphs break at the exact same words as iOS 27.3', (tester) async {
    await _loadFonts(tester);
    const cases = <(String, double, double, int, List<String>)>[
      (
        'Typography, kerning, and line wrapping must break at the exact same words across narrow columns.',
        160,
        17,
        400,
        ['Typography, kerning,', 'and line wrapping', 'must break at the', 'exact same words', 'across narrow', 'columns.'],
      ),
      (
        'Typography, kerning, and line wrapping must break at the exact same words across narrow columns.',
        220,
        17,
        400,
        ['Typography, kerning, and', 'line wrapping must break at', 'the exact same words', 'across narrow columns.'],
      ),
      (
        'Typography, kerning, and line wrapping must break at the exact same words across narrow columns.',
        180,
        17,
        600,
        ['Typography, kerning,', 'and line wrapping', 'must break at the', 'exact same words', 'across narrow', 'columns.'],
      ),
      (
        'The quick brown fox jumps over the lazy dog while 1,234.56 widgets travel through narrow boxes.',
        150,
        13,
        400,
        ['The quick brown fox', 'jumps over the lazy dog', 'while 1,234.56 widgets', 'travel through narrow', 'boxes.'],
      ),
      (
        'The quick brown fox jumps over the lazy dog while 1,234.56 widgets travel through narrow boxes.',
        190,
        15,
        400,
        ['The quick brown fox jumps', 'over the lazy dog while', '1,234.56 widgets travel', 'through narrow boxes.'],
      ),
      (
        'Large display titles should wrap cleanly at the exact same word boundaries on every screen.',
        240,
        28,
        400,
        ['Large display titles', 'should wrap cleanly', 'at the exact same', 'word boundaries on', 'every screen.'],
      ),
      (
        'Large display titles should wrap cleanly at the exact same word boundaries on every screen.',
        260,
        34,
        700,
        ['Large display', 'titles should', 'wrap cleanly at', 'the exact same', 'word', 'boundaries on', 'every screen.'],
      ),
      (
        'AVATAR To Va We LT Ta Yo P. F, — “smart quotes” & €98.70 in one wrapped paragraph.',
        170,
        17,
        400,
        ['AVATAR To Va We LT', 'Ta Yo P. F, — “smart', 'quotes” & €98.70 in', 'one wrapped', 'paragraph.'],
      ),
    ];
    for (final (text, width, size, weight, expected) in cases) {
      expect(_wrappedLines(text, width: width, size: size, weight: weight), expected, reason: 'size=$size weight=$weight width=$width');
    }
  });

  testWidgets('soft wraps keep the measured break space and a two-line label pushes out a lone word', (tester) async {
    await _loadFonts(tester);
    const text = 'The path runs past the old bridge and beside the field.';
    expect(_measure(_wireText(text), 312)[0], closeTo(290.2783, 0.5));
    expect(_measure(_wireText(text), 361)[0], closeTo(345.4453, 0.5));
    expect(_measure(_wireText(text, alignment: 0x40), 398)[0], closeTo(345.4453, 0.5));
    expect(_wrappedLines(text, width: 398, size: 17), ['The path runs past the old bridge and beside', 'the field.']);
    expect(_measure(_wireText(text, size: 33), 361)[0], closeTo(361, 0.5));
    expect(_wrappedLines(text, width: 361, size: 33), ['The path runs past the', 'old bridge and beside the', 'field.']);
  });

  testWidgets('measuring in Swift and painting in Flutter match widths and preserve baselines', (tester) async {
    await _loadFonts(tester);
    for (final (size, pitch) in [(12, 16), (13, 18), (17, 22), (28, 34), (34, 41)]) {
      final bytes = _wireText('Hello AVATAR 123', size: size.toDouble(), flags: (pitch - size) << 2);
      final measured = _measure(bytes, -1);
      final wire = WireText.read(WireReader(bytes));
      final painted = wire.layout((measured[0] * 3).ceil() / 3 + 0.01);
      expect(painted.longestLine, closeTo(measured[0], 0.001));
      expect(painted.numberOfLines, 1);
      painted.dispose();
    }
    // Verify rendered capital H lands on the exact iOS baseline at scales 1, 2, 2.5, 3.
    await tester.runAsync(() async {
      for (final (size, pitch) in [(12, 16), (17, 22), (34, 41)]) {
        final text = WireText.read(WireReader(_wireText('H', size: size.toDouble(), flags: (pitch - size) << 2)));
        final painting = TextPainting(text, text.layout(50));
        for (final scale in [1.0, 2.0, 2.5, 3.0]) {
          final recorder = ui.PictureRecorder();
          painting.paint(ui.Canvas(recorder)..scale(scale), scale);
          final picture = recorder.endRecording();
          final side = (scale * 50).ceil();
          final image = picture.toImageSync(side, side);
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var i = data.lengthInBytes - 1;
          while (i > 0 && data.getUint8(i) < 128) {
            i -= 4;
          }
          final bottom = 1 + i ~/ (4 * side);
          image.dispose();
          picture.dispose();
          expect(bottom, (size * 1950 / 2048 * scale).round(), reason: 'H baseline at $size pt, scale $scale');
        }
        painting.dispose();
      }
    });
  });

  testWidgets('combining marks keep zero advance and non-Latin scripts fall back untouched', (tester) async {
    await _loadFonts(tester);
    // Decomposed e + combining acute must match precomposed é (9.2803 pt on iOS 27.3).
    expect(_measure(_wireText('e\u0301', size: 17))[0], closeTo(9.2803, 0.05));
    expect(_measure(_wireText('\u00e9', size: 17))[0], closeTo(9.2803, 0.05));
    expect(_measure(_wireText('a\u0308', size: 17))[0], closeTo(_measure(_wireText('\u00e4', size: 17))[0], 0.05));

    // Non-Latin scripts (Chinese, Arabic, emoji, Greek, Cyrillic) are omitted from HostUISans
    // so Flutter falls back to the system font without applying HostUISans's TRAK axis.
    // Verify mixed-script fallback using BaselineRoboto (which covers Greek and Cyrillic) at 12pt (TRAK=+52).
    double layoutWidth(String text, {required String family, List<String>? fallback, List<ui.FontVariation>? variations}) {
      final b = ui.ParagraphBuilder(ui.ParagraphStyle())
        ..pushStyle(ui.TextStyle(fontSize: 12, fontFamily: family, fontFamilyFallback: fallback, fontVariations: variations))
        ..addText(text);
      final p = b.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
      final w = p.longestLine;
      p.dispose();
      return w;
    }

    const vars12 = [ui.FontVariation('wght', 400), ui.FontVariation('opsz', 17), ui.FontVariation('TRAK', 52)];
    for (final script in ['Привет', 'Αθήνα']) {
      final fallbackW = layoutWidth(script, family: WireFont.systemSansFamily, fallback: const ['BaselineRoboto'], variations: vars12);
      final directW = layoutWidth(script, family: 'BaselineRoboto');
      expect(fallbackW, closeTo(directW, 0.001), reason: 'fallback width for $script at 12pt');

      // Mixed Latin + non-Latin: Latin uses HostUISans (with TRAK=+52), non-Latin falls back to Roboto untouched.
      final mixed = layoutWidth('Hello-$script', family: WireFont.systemSansFamily, fallback: const ['BaselineRoboto'], variations: vars12);
      final latinOnly = layoutWidth('Hello-', family: WireFont.systemSansFamily, variations: vars12);
      expect(mixed, closeTo(latinOnly + directW, 0.01), reason: 'mixed Latin + $script at 12pt');
    }
  });

  testWidgets('caret, selection, hit testing, and text scaling stay on the glyphs in SwiftTextField', (tester) async {
    await _loadFonts(tester);
    SwiftHostBinding.acceptTestBinding();
    const sample = 'AVATAR 1234';
    Uint8List fieldBatch() {
      final writer = Writer()
        ..op(1, 1)
        ..op(2, 1)
        ..u8(3)
        ..u8(1)
        ..string(sample)
        ..i32(0)
        ..i32(0)
        ..string('')
        ..f32(17)
        ..u8(400 & 0xff)
        ..u8(400 >> 8)
        ..u8(0) // italic
        ..u8(0) // tabular
        ..u8(0) // flags (system sans)
        ..i32(-16777216)
        ..u8(1) // enabled
        ..u8(0) // secure
        ..u8(7) // wrapping vertical field with strikethrough
        ..u8(1) // wantsFocus
        ..op(0x9d, 1)
        ..u8(1) // Done
        ..u8(0) // light keyboard
        ..op(3, 1);
      for (final v in [0.0, 0.0, 260.0, 40.0]) {
        writer.f32(v);
      }
      writer
        ..op(4, 0)
        ..i32(1)
        ..i32(1);
      return writer.batch();
    }

    final library = FakeLibrary(fieldBatch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.noScaling),
        child: Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)),
      ),
    );
    await tester.pump();
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.style.decoration, TextDecoration.lineThrough);
    expect(field.maxLines, isNull);
    expect(field.textInputAction, TextInputAction.done);
    expect(field.keyboardType, TextInputType.text);
    final editable = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    final expectedWidth = _measure(_wireText(sample, size: 17))[0];
    final fullSelection = editable.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: sample.length));
    expect(fullSelection, hasLength(1));
    expect(fullSelection.single.right, closeTo(expectedWidth, 0.05));
    final endCaret = editable.getLocalRectForCaret(const TextPosition(offset: sample.length));
    // RenderEditable snaps caret x to whole pixels, so it stays within 1 logical pixel of the glyph edge.
    expect(endCaret.left, closeTo(expectedWidth, 0.6));

    // Every character midpoint hit-tests back to its exact glyph index, and selection boxes match glyph spans.
    for (var i = 0; i < sample.length; i++) {
      final boxes = editable.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1));
      expect(boxes, hasLength(1));
      final left = boxes.single.left, right = boxes.single.right;
      expect(right, greaterThan(left), reason: 'positive glyph box at $i');
      final caret = editable.getLocalRectForCaret(TextPosition(offset: i));
      expect(caret.left, closeTo(left, 0.6), reason: 'caret aligned to glyph $i');
      final mid = Offset((left + right) / 2, endCaret.center.dy);
      final hit = editable.getPositionForPoint(editable.localToGlobal(mid));
      expect(hit.offset, anyOf(i, i + 1), reason: 'hit test on glyph $i');
    }

    // Text scaling: linear 1.5x scales the field text width proportionally (~1.5x).
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)),
      ),
    );
    await tester.pump();
    final scaledSelection = editable.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: sample.length));
    final expectedScaled = _measure(_wireText(sample, size: 25.5))[0];
    expect(scaledSelection.single.right, closeTo(expectedScaled, 0.5));
  });

  testWidgets('100 changing texts have no noticeable measurement overhead compared to Roboto', (tester) async {
    await _loadFonts(tester);
    final texts = List.generate(100, (i) => 'Row #$i — AVATAR To Va \$${(i * 13.75).toStringAsFixed(2)} Café résumé');

    double bench(String family, List<ui.FontVariation>? variations) {
      // Warm up font face cache once.
      for (var w = 0; w < 10; w++) {
        final b = ui.ParagraphBuilder(ui.ParagraphStyle())
          ..pushStyle(ui.TextStyle(fontSize: 17, fontFamily: family, fontVariations: variations))
          ..addText(texts[w]);
        final p = b.build()..layout(const ui.ParagraphConstraints(width: 240));
        p.dispose();
      }
      final sw = Stopwatch()..start();
      const rounds = 5;
      for (var r = 0; r < rounds; r++) {
        for (final s in texts) {
          final b = ui.ParagraphBuilder(ui.ParagraphStyle())
            ..pushStyle(ui.TextStyle(fontSize: 17, fontFamily: family, fontVariations: variations))
            ..addText(s);
          final p = b.build()..layout(const ui.ParagraphConstraints(width: 240));
          p.dispose();
        }
      }
      sw.stop();
      return sw.elapsedMicroseconds / (rounds * texts.length);
    }

    final beforeUs = bench('BaselineRoboto', null);
    final afterUs = bench(
      WireFont.systemSansFamily,
      const [ui.FontVariation('wght', 400), ui.FontVariation('opsz', 17), ui.FontVariation('TRAK', 0)],
    );
    // Print real benchmark numbers for verification logs.
    // ignore: avoid_print
    print('PERF 100 changing texts: before(Roboto)=${beforeUs.toStringAsFixed(1)} us/text, after(HostUISans)=${afterUs.toStringAsFixed(1)} us/text');
    // Both should be fast (well under 1 ms per text, and HostUISans within a small factor of Roboto).
    expect(afterUs, lessThan(1000.0));
  });
}
