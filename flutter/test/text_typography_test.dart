import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart' show WireReader, WireText;

import 'drawing.dart';
import 'writer.dart';

WireText text(String value, {required int flags, required bool alignRtl, double size = 20, double nominal = 0,
    String locale = '', List<(int, int, String, double)> runs = const []}) {
  final writer = Writer()
    ..f32(size)..u16(400)..u8(0)..u8(0)..u8(0)
    ..u32(0xff000000)..i32(0)..u8(flags | 4)..f32s([0, 0])..string(value)
    ..u8(alignRtl ? 1 : 0)..string(locale)..f32(nominal)..i32(runs.length);
  for (final (start, end, locale, size) in runs) {
    writer..i32(start)..i32(end)..string(locale)..f32(size);
  }
  return WireText.read(WireReader(writer.body()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('paragraph writing direction can differ from physical alignment', () {
    final leftText = text('اب', flags: 0x40, alignRtl: false, locale: 'ar');
    final rightText = text('اب', flags: 0x40, alignRtl: true, locale: 'ar');
    final left = leftText.layout(180), right = rightText.layout(180);
    addTearDown(left.dispose);
    addTearDown(right.dispose);
    expect(leftText.locale, const ui.Locale('ar'));
    expect(left.getGlyphInfoAt(0)!.writingDirection, ui.TextDirection.rtl);
    expect(right.getGlyphInfoAt(0)!.writingDirection, ui.TextDirection.rtl);
    expect(left.computeLineMetrics().single.left, closeTo(0, 1));
    expect(right.computeLineMetrics().single.left, greaterThan(100));
  });

  test('font scale affects glyph advances without changing system line metrics', () {
    final fullText = text('MMMM', flags: 0, alignRtl: false, size: 30);
    final smallText = text('MMMM', flags: 0, alignRtl: false, size: 22, nominal: 30);
    final mixedText = text('MMMM', flags: 0, alignRtl: false, size: 30, runs: [(0, 2, 'en', 22)]);
    final full = fullText.layout(180), small = smallText.layout(180), mixed = mixedText.layout(180);
    addTearDown(full.dispose);
    addTearDown(small.dispose);
    addTearDown(mixed.dispose);
    expect(small.longestLine, lessThan(mixed.longestLine));
    expect(mixed.longestLine, lessThan(full.longestLine));
    expect(smallText.lines!.height, fullText.lines!.height);
    expect(mixedText.lines!.height, fullText.lines!.height);
  });
}
