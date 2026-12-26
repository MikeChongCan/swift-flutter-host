import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

Uint8List _wireText(
  String string, {
  double size = 17,
  int weight = 400,
  int lineLimit = 0,
  int alignment = 0,
  int flags = 0,
}) {
  final bytes = BytesBuilder(), utf = utf8.encode(string);
  void f32(double value) => bytes.add((ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List());
  void i32(int value) => bytes.add((ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List());
  f32(size);
  bytes.add([weight & 0xff, weight >> 8, 0, 0, flags]);
  i32(-16777216);
  i32(lineLimit);
  bytes.addByte(alignment);
  f32(0);
  f32(0);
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

class _RecordedDraws extends Fake implements ui.Canvas {
  final draws = <(ui.Paragraph, ui.Offset)>[];

  @override
  void drawParagraph(ui.Paragraph paragraph, ui.Offset offset) => draws.add((paragraph, offset));
}

bool _fontsLoaded = false;

Future<void> _loadFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  await tester.runAsync(() async {
    final roman = File('fonts/HostUISans.ttf').readAsBytesSync();
    await (FontLoader(WireFont.systemSansFamily)..addFont(Future.value(ByteData.sublistView(roman)))).load();
  });
  _fontsLoaded = true;
}

void main() {
  testWidgets('one space and multiple spaces before ellipsis are stripped as on iOS 27.3', (tester) async {
    await _loadFonts(tester);
    // Measured on iOS 27.3 at 17pt Regular:
    // "abo…" = 41.819, "abou…" = 51.307, "about…" = 57.051, "about s…" = 69.868.
    const oneSpaceCases = <(double, double)>[
      (50.0, 41.819),
      (52.0, 51.307),
      (57.0, 51.307),
      (58.0, 57.051),
      (60.0, 57.051),
      (62.0, 57.051),
      (68.0, 57.051),
      (70.0, 69.868),
    ];
    for (final (width, expected) in oneSpaceCases) {
      final bytes = _wireText('about something', lineLimit: 1);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(expected, 0.05), reason: 'one space at W=$width');
      final text = WireText.read(WireReader(bytes));
      final p = text.layout(width);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }

    // Multiple spaces: "about   something" at W=60..78 stays "about…" (57.051); at W=81 fits "about   s…" (78.567).
    for (final (width, expected) in [(60.0, 57.051), (66.0, 57.051), (72.0, 57.051), (78.0, 57.051), (81.0, 78.567)]) {
      final bytes = _wireText('about   something', lineLimit: 1);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(expected, 0.05), reason: 'multiple spaces at W=$width');
      final p = WireText.read(WireReader(bytes)).layout(width);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }
  });

  testWidgets('NBSP and Unicode whitespace before ellipsis are stripped as on iOS 27.3', (tester) async {
    await _loadFonts(tester);
    // On iOS 27.3, every space kind below is stripped before "…" -> "about…" (57.051).
    const spaces = <(String, String, double)>[
      ('NBSP', '\u00A0', 65.6),
      ('EN SPACE', '\u2002', 69.3),
      ('EM SPACE', '\u2003', 77.8),
      ('THIN SPACE', '\u2009', 63.2),
      ('NNBSP', '\u202F', 63.2),
      ('IDEOGRAPHIC SPACE', '\u3000', 78.0),
      ('TAB', '\t', 65.0),
    ];
    for (final (label, sp, width) in spaces) {
      final bytes = _wireText('about${sp}something', lineLimit: 1);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(57.051, 0.05), reason: '$label at W=$width');
      final p = WireText.read(WireReader(bytes)).layout(width);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }
  });

  testWidgets('punctuation before cut is kept while trailing spaces after it are stripped', (tester) async {
    await _loadFonts(tester);
    // Measured on iOS 27.3 at 17pt Regular:
    // "hello,…" = 53.897, "hello.…" = 53.897, "hello:…" = 54.063,
    // "hello-…" = 56.869, "hello—…" = 63.875, "hello/…" = 54.196, "hello (…" = 59.857.
    const cases = <(String, double, double)>[
      ('hello, world today', 59.0, 53.897),
      ('hello. world today', 59.0, 53.897),
      ('hello: world today', 59.0, 54.063),
      ('hello,   world today', 66.0, 53.897),
      ('hello-world today', 64.0, 56.869),
      ('hello—world today', 70.0, 63.875),
      ('hello/world today', 60.0, 54.196),
      ('hello (world) today', 61.0, 59.857),
    ];
    for (final (string, width, expected) in cases) {
      final bytes = _wireText(string, lineLimit: 1);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(expected, 0.1), reason: '"$string" at W=$width');
      final p = WireText.read(WireReader(bytes)).layout(width);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }
  });

  testWidgets('mid-word cuts, leading-space cuts, and hard newlines match iOS 27.3', (tester) async {
    await _loadFonts(tester);
    // Mid-word: "supercalifragilistic" at W=50, 75, 100, 120 -> 41.147, 74.250, 93.649, 116.294.
    for (final (width, expected) in [(50.0, 41.147), (75.0, 74.250), (100.0, 93.649), (120.0, 116.294)]) {
      final bytes = _wireText('supercalifragilistic', lineLimit: 1);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(expected, 0.05), reason: 'mid-word at W=$width');
      final p = WireText.read(WireReader(bytes)).layout(width);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }

    // Leading spaces before cut: "   hello world" at W=30 -> "…" (13.248).
    final leadBytes = _wireText('   hello world', lineLimit: 1);
    final leadW = _measure(leadBytes, 30.0)[0];
    expect(leadW, closeTo(13.248, 0.05));
    final leadP = WireText.read(WireReader(leadBytes)).layout(30.0);
    expect(leadP.didExceedMaxLines, isTrue);
    expect(leadP.longestLine, closeTo(leadW, 0.001));
    leadP.dispose();

    // Width overflow before a hard newline strips spaces; a hard newline cut without width overflow stays untouched.
    final nlOverflow = _wireText('about something\nmore', lineLimit: 1);
    expect(_measure(nlOverflow, 65.0)[0], closeTo(57.051, 0.05));
    final nlFit = _wireText('about \nsomething', lineLimit: 1);
    final nlFitP = WireText.read(WireReader(nlFit)).layout(200.0);
    expect(nlFitP.longestLine, closeTo(_measure(nlFit, 200.0)[0], 0.001));
    nlFitP.dispose();
  });

  testWidgets('multi-line truncation, height budget, and TextPainting split match measured width', (tester) async {
    await _loadFonts(tester);
    // 2-line hard-break truncation with trailing space before cut on line 2.
    for (final align in [0, 1, 2]) {
      final bytes = _wireText('Hi\nabout something else', lineLimit: 2, alignment: align);
      final measured = _measure(bytes, 65.0)[0];
      expect(measured, closeTo(57.051, 0.05), reason: '2-line align=$align');
      final text = WireText.read(WireReader(bytes));
      final p = text.layout(65.0);
      expect(p.numberOfLines, 2);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));

      // Fixed-size 17pt at scale 3 forces TextPainting._split (fractional pitch 20.287*3 % 1 != 0).
      final painting = TextPainting(text, p);
      final canvas = _RecordedDraws();
      painting.paint(canvas, 3.0);
      expect(canvas.draws, hasLength(2));
      final (lastRow, lastOffset) = canvas.draws.last;
      expect(lastOffset.dx, 0.0);
      expect(lastRow.didExceedMaxLines, isTrue);
      expect(lastRow.longestLine, closeTo(measured, 0.001));
      final expectedLeft = align == 0 ? 0.0 : (align == 1 ? (65.0 - measured) / 2 : 65.0 - measured);
      expect(lastRow.getLineMetricsAt(0)!.left, closeTo(expectedLeft, 0.05), reason: 'split last row left align=$align');
      painting.dispose();
    }

    // Height-budget truncation (lineLimit == 0, height fits only 2 lines).
    final heightBytes = _wireText('Hi\nabout something else\nmore', lineLimit: 0, flags: 5 << 2);
    final heightText = WireText.read(WireReader(heightBytes));
    final hp = heightText.layout(65.0, height: 43.0);
    expect(hp.numberOfLines, 2);
    expect(hp.didExceedMaxLines, isTrue);
    expect(hp.longestLine, closeTo(57.051, 0.05));
    hp.dispose();

    // 3-line text where line 3 cuts after multiple spaces.
    final softBytes = _wireText('One\ntwo\nabout   something else', lineLimit: 3, alignment: 1);
    final softMeasured = _measure(softBytes, 65.0)[0];
    final softText = WireText.read(WireReader(softBytes));
    final sp = softText.layout(65.0);
    expect(sp.numberOfLines, 3);
    expect(sp.didExceedMaxLines, isTrue);
    expect(sp.longestLine, closeTo(softMeasured, 0.001));
    // Line 3 alone must have width "about…" (57.051), not "about  …" (~65).
    final line3 = sp.getLineMetricsAt(2)!;
    expect(line3.left, closeTo((65.0 - 57.051) / 2, 0.1));
    sp.dispose();
  });

  testWidgets('all three alignments position cut text without trailing space width', (tester) async {
    await _loadFonts(tester);
    const width = 65.0;
    const expectedW = 57.051;
    for (final (align, expectedLeft) in [
      (0, 0.0),
      (1, (width - expectedW) / 2),
      (2, width - expectedW),
    ]) {
      final bytes = _wireText('about something', lineLimit: 1, alignment: align);
      final measured = _measure(bytes, width)[0];
      expect(measured, closeTo(expectedW, 0.05));
      final text = WireText.read(WireReader(bytes));
      final p = text.layout(width);
      expect(p.longestLine, closeTo(measured, 0.001));
      expect(p.getLineMetricsAt(0)!.left, closeTo(expectedLeft, 0.05), reason: 'align=$align');

      // Verify actual rendered pixel edges match the trimmed alignment.
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final painting = TextPainting(text, p)..paint(ui.Canvas(rec), 1.0);
        final pic = rec.endRecording();
        final img = pic.toImageSync(68, 24);
        final bd = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        var minX = 68, maxX = -1;
        for (var y = 0; y < 24; y++) {
          for (var x = 0; x < 68; x++) {
            if (bd.getUint8((y * 68 + x) * 4 + 3) > 10) {
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
            }
          }
        }
        img.dispose();
        pic.dispose();
        painting.dispose();
        expect(minX.toDouble(), closeTo(expectedLeft, 1.5), reason: 'painted left align=$align');
        expect(maxX.toDouble(), closeTo(expectedLeft + expectedW, 2.0), reason: 'painted right align=$align');
      });
    }
  });

  testWidgets('RTL text strips trailing space before ellipsis and matches measured and painted width', (tester) async {
    await _loadFonts(tester);
    for (final s in ['שלום עולם גדול מאוד', 'مرحبا بكم في العالم الكبير']) {
      // Find the exact width where the first two words + space + ellipsis fit,
      // while the first letter of the third word does not.
      final words = s.split(' ');
      final twoWords = '${words[0]} ${words[1]}';
      final ellW = _measure(_wireText('…'), -1)[0];
      final noSpW = _measure(_wireText(twoWords), -1)[0] + ellW;
      final withSpW = _measure(_wireText('$twoWords '), -1)[0] + ellW;
      final nextCharW = _measure(_wireText('$twoWords ${words[2].substring(0, 1)}'), -1)[0] + ellW;
      final testW = (withSpW + nextCharW) / 2;

      final bytes = _wireText(s, lineLimit: 1, alignment: 2);
      final measured = _measure(bytes, testW)[0];
      expect(measured, closeTo(noSpW, 0.2), reason: 'RTL "$s" at W=$testW (should strip space: $noSpW vs $withSpW)');
      final p = WireText.read(WireReader(bytes)).layout(testW);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }
  });

  testWidgets('emoji grapheme clusters are never split and spaces after emoji are stripped', (tester) async {
    await _loadFonts(tester);
    final ellW = _measure(_wireText('…'), -1)[0];

    // Spaces after simple, ZWJ family, skin-tone, and flag emoji are stripped.
    for (final emoji in ['😀', '👨‍👩‍👧‍👦', '👋🏽', '🇺🇸']) {
      final prefix = 'Hi $emoji';
      final s = '$prefix   there friend';
      final noSpW = _measure(_wireText(prefix), -1)[0] + ellW;
      final withSpW = _measure(_wireText('$prefix  '), -1)[0] + ellW;
      final testW = withSpW + 1.0; // fits 2 spaces + ellipsis, not "   t…"
      final bytes = _wireText(s, lineLimit: 1);
      final measured = _measure(bytes, testW)[0];
      expect(measured, closeTo(noSpW, 0.1), reason: 'emoji $emoji at W=$testW');
      final p = WireText.read(WireReader(bytes)).layout(testW);
      expect(p.didExceedMaxLines, isTrue);
      expect(p.longestLine, closeTo(measured, 0.001));
      p.dispose();
    }

    // Multi-codepoint combining mark cluster ("e\u0301") is never split when trailing spaces are stripped.
    final combPrefix = 'cafe\u0301';
    final combFull = '$combPrefix   more';
    final combNoSp = _measure(_wireText(combPrefix), -1)[0] + ellW;
    final combWithSp = _measure(_wireText('$combPrefix  '), -1)[0] + ellW;
    final combBytes = _wireText(combFull, lineLimit: 1);
    final combMeasured = _measure(combBytes, combWithSp + 1.0)[0];
    expect(combMeasured, closeTo(combNoSp, 0.05));
    final combP = WireText.read(WireReader(combBytes)).layout(combWithSp + 1.0);
    expect(combP.didExceedMaxLines, isTrue);
    expect(combP.longestLine, closeTo(combMeasured, 0.001));
    combP.dispose();
  });
}
