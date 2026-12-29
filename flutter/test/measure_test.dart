import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

/// A text as Swift writes it (ByteWriter.text).
Uint8List _text(String string, {int lineLimit = 0, double size = 16, int flags = 0, int weight = 400, int alignment = 0, double? exactHeight}) {
  final bytes = BytesBuilder(), utf = utf8.encode(string);
  void f32(double value) => bytes.add((ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List());
  void i32(int value) => bytes.add((ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List());
  f32(size);
  bytes.add([weight & 0xff, weight >> 8, 0, 0, flags]);
  i32(-16777216);
  i32(lineLimit);
  bytes.addByte(alignment | (exactHeight == null ? 0 : 0x10));
  f32(0);
  f32(exactHeight ?? 0);
  i32(utf.length);
  bytes.add(utf);
  return bytes.takeBytes();
}

List<double> _measure(Uint8List text, double width) {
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

class _Baselines extends Fake implements ui.Canvas {
  final values = <double>[];

  @override
  void drawParagraph(ui.Paragraph paragraph, ui.Offset offset) {
    for (final line in paragraph.computeLineMetrics()) {
      values.add(offset.dy + paragraph.alphabeticBaseline.round() + line.baseline - paragraph.getLineMetricsAt(0)!.baseline);
    }
  }
}

void main() {
  test('a line height does not hide the text', () {
    expect(WireText.read(WireReader(_text('Total', exactHeight: 30))).isRedacted, isFalse);
    expect(WireText.read(WireReader(_text('•••••', alignment: 0x08))).isRedacted, isTrue);
  });

  test('two negatively spaced lines collapse together', () {
    final bytes = _text('One\nTwo', exactHeight: -5);
    expect(_measure(bytes, 200)[1], 0);
    final text = WireText.read(WireReader(bytes));
    final painting = TextPainting(text, text.layout(200, height: 0));
    final canvas = _Baselines();
    painting.paint(canvas, 1);
    painting.dispose();
    expect(canvas.values, isEmpty);
  });

  test('zero line height preserves the advance without painting and negative baselines go up', () {
    for (final height in [0.0, -5.0]) {
      final bytes = _text('One\nTwo\nThree', exactHeight: height);
      final metrics = _measure(bytes, 200);
      expect(metrics[0], greaterThan(0));
      expect(metrics[1], 3 * height);
      final text = WireText.read(WireReader(bytes));
      final painting = TextPainting(text, text.layout(200, height: 0));
      final canvas = _Baselines();
      painting.paint(canvas, 1);
      painting.dispose();
      if (height == 0) {
        expect(canvas.values, isEmpty);
      } else {
        expect(canvas.values, [15, 10, 5]);
      }
    }
  });

  testWidgets('exact height applies to the first line and every following line', (tester) async {
    for (final height in [15.5, 28.0]) {
      final visible = _text('A', exactHeight: height);
      expect(_measure(visible, 300)[1], height);
      expect(WireText.read(WireReader(visible)).isRedacted, isFalse);
      expect(_measure(_text('A\nB', exactHeight: height), 300)[1], 2 * height);
      final placeholder = _text('•', alignment: 0x08, exactHeight: height);
      expect(WireText.read(WireReader(placeholder)).isRedacted, isTrue);
      expect(_measure(placeholder, 300)[1], height);
    }
    expect(_measure(_text('•', alignment: 0x08), 300)[1], _measure(_text('A'), 300)[1]);
  });

  testWidgets('unbounded alignment preserves hard breaks and the two heights used by the stack', (_) async {
    for (final (string, size, limit) in [('North\nSouth', 17.0, 0), ('West\nEast!', 13.0, 3)]) {
      for (final align in [0, 1, 2]) {
        final bytes = _text(string, size: size, flags: 5 << 2, lineLimit: limit, alignment: align);
        final metrics = _measure(bytes, -1);
        final expected = size == 17 ? 127 / 3 : 101 / 3;
        expect(metrics[0], size * 5);
        expect((metrics[1] * 3).ceil() / 3, expected);
        expect(metrics[3], size + 5);
        expect(_measure(bytes, metrics[0] + 0.01), metrics);
        expect(_measure(bytes, -1), metrics);
        final text = WireText.read(WireReader(bytes));
        final paragraph = text.layout(metrics[0] + 0.01, height: expected);
        expect(paragraph.numberOfLines, 2);
        expect(paragraph.didExceedMaxLines, isFalse);
        final painting = TextPainting(text, paragraph);
        final canvas = _Baselines();
        painting.paint(canvas, 3);
        expect(canvas.values.length, 2);
        expect(canvas.values.last - canvas.values.first, closeTo(size + 5, 0.001));
        painting.dispose();
      }
    }
    for (final string in ['A\r\nB', 'A\n\nB', 'A\n', 'A\u2028B']) {
      final left = _measure(_text(string), -1);
      expect(_measure(_text(string, alignment: 1), -1), left);
      expect(_measure(_text(string, alignment: 2), -1), left);
    }
  });

  testWidgets('Roboto capital H ends on the target baseline after canvas scaling', (tester) async {
    await tester.runAsync(() async {
      final root = File(Platform.resolvedExecutable).parent.parent.parent.path;
      final file = File('$root/material_fonts/Roboto-Regular.ttf');
      await (FontLoader('monospace')..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      for (final (size, pitch) in [(12, 16), (13, 18), (17, 22), (34, 41)]) {
        final text = WireText.read(WireReader(_text('H', size: size.toDouble(), flags: 1 | ((pitch - size) << 2))));
        final painting = TextPainting(text, text.layout(50));
        for (final scale in [1.0, 2.0, 2.5, 3.0, 24.0]) {
          final recorder = ui.PictureRecorder();
          painting.paint(ui.Canvas(recorder)..scale(scale), scale);
          final picture = recorder.endRecording();
          final side = (scale * 50).ceil();
          final image = picture.toImageSync(side, side);
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var i = bytes.lengthInBytes - 1;
          while (i > 0 && bytes.getUint8(i) < 128) {
            i -= 4;
          }
          final bottom = 1 + i ~/ (4 * side);
          image.dispose();
          picture.dispose();
          expect(bottom, (size * 1950 / 2048 * scale).round(), reason: '$size pt at $scale');
        }
        painting.dispose();
      }
    });
  });

  testWidgets('fixed text paints each line at its independently rounded baseline', (_) async {
    final text = WireText.read(WireReader(_text('A\nB\nC', size: 17)));
    final painting = TextPainting(text, text.layout(200));
    for (final scale in [3.0, 2.5]) {
      final canvas = _Baselines();
      painting.paint(canvas, scale);
      final expected = scale == 3 ? [49 / 3, 110 / 3, 57.0] : [16.0, 36.4, 56.8];
      expect(canvas.values.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        expect(canvas.values[i], closeTo(expected[i], 0.001));
      }
    }
    painting.dispose();
  });

  testWidgets('the first line, baseline and line distance agree with iOS at 17 points', (_) async {
    for (final weight in [100, 400, 600, 700, 900]) {
      for (final limit in [0, 1, 2]) {
        final bytes = _text('A\nB\nC', size: 17, weight: weight, lineLimit: limit, flags: 5 << 2);
        final text = WireText.read(WireReader(bytes));
        final metrics = _measure(bytes, 200);
        final count = limit == 0 ? 3 : limit;
        expect((metrics[1] * 3).ceil() / 3, closeTo(61 / 3 + 22 * (count - 1), 0.0001));
        expect(metrics[3], 22);
        final paragraph = text.layout(200);
        expect(paragraph.numberOfLines, count);
        expect(paragraph.longestLine, closeTo(metrics[0], 0.001));
        for (final (scale, baseline) in [(1.0, 16.0), (2.0, 16.0), (2.5, 16.0), (3.0, 49 / 3)]) {
          expect((metrics[2] * scale).round() / scale, baseline);
          final dy = text.paintOffset(paragraph, scale);
          expect(paragraph.alphabeticBaseline.round() + dy, closeTo(baseline, 0.001));
          final first = paragraph.getLineMetricsAt(0)!;
          final last = paragraph.getLineMetricsAt(count - 1)!;
          expect(last.baseline - first.baseline, closeTo(22 * (count - 1), 0.001));
        }
        paragraph.dispose();
      }
    }
  });

  testWidgets('fixed fonts round the whole block once and keep the same metrics across scripts', (_) async {
    for (final string in ['A', '你好', 'A中', 'مرحبا', 'Aع', '😀', 'A😀']) {
      for (final flags in [0, 1]) {
        final bytes = _text('$string\n$string\n$string', size: 17, flags: flags);
        final metrics = _measure(bytes, 300);
        expect((metrics[1] * 3).ceil() / 3, 61);
        expect(metrics[3], closeTo(20.287109375, 0.00001));
        final lines = WireText.read(WireReader(bytes)).lines!;
        expect(lines.baseline(3, 2), 57);
        expect(lines.baseline(2.5, 2), 56.8);
      }
    }
    final small = _measure(_text('A\nA', size: 16.5), 200);
    expect((small[1] * 3).ceil() / 3, 119 / 3);
  });

  testWidgets('height truncation uses the same line distance as measurement', (_) async {
    final text = WireText.read(WireReader(_text('A\nB\nC', size: 17, flags: 5 << 2)));
    for (final (height, count) in [(41.0, 1), (42.5, 2), (64.5, 3)]) {
      final paragraph = text.layout(200, height: height);
      expect(paragraph.numberOfLines, count);
      expect(paragraph.didExceedMaxLines, count < 3);
      paragraph.dispose();
    }
  });

  testWidgets('vertical metrics leave widths, wraps and named font metrics intact', (_) async {
    for (final string in ['several words wrapping here', '中 A', 'مرحبا', 'A😀', 'A\nB']) {
      for (final design in [0, 1]) {
        final system = _text(string, flags: design);
        final named = _text(string, flags: design | 2);
        final native = WireText.read(WireReader(named));
        final a = WireText.read(WireReader(system)).layout(100), b = native.layout(100);
        expect(a.longestLine, b.longestLine);
        expect(a.numberOfLines, b.numberOfLines);
        final metrics = _measure(named, 100);
        expect(metrics[1], closeTo(b.height, 0.001));
        expect(metrics[2], closeTo(b.alphabeticBaseline, 0.001));
        expect(native.paintOffset(b, 3), 0);
        a.dispose();
        b.dispose();
      }
    }
  });

  testWidgets('a text has the same sizes when only its width changes', (_) async {
    for (final limit in [0, 1, 2]) {
      final text = _text('some words that need several lines', lineLimit: limit), other = _text('another text');
      const widths = [-1.0, 0.0, 90.0, 300.0, 40.0, -1.0];
      final fresh = [
        for (final width in widths)
          () {
            _measure(other, -1);
            return _measure(text, width);
          }(),
      ];
      _measure(other, -1);
      expect([for (final width in widths) _measure(text, width)], fresh, reason: 'line limit $limit');
      expect(fresh[2][1], limit == 1 ? fresh[0][1] : greaterThan(fresh[0][1]));
    }
  });
}
