import 'dart:ffi';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart' show measureText;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'drawing_test.dart' show state;
import 'writer.dart';

void text(Writer writer, String string) => writer
  ..f32(16)..u16(400)..u8(0)..u8(0)..u8(2)
  ..u32(0xff000000)..i32(0)..u8(0)..f32s([0, 0])..string(string);

({int lines, bool truncated, List<({int row, int offset, int end, bool rtl, ui.Rect bounds})> clusters})
layout(String string, {double width = 65, double height = 100}) {
  final capacity = 3 + (string.length + 1) * 6 + string.length * 8;
  final request = Writer()..f32(width)..f32(height)..f32(1)..i32(capacity);
  text(request, string);
  final bytes = request.body();
  final input = allocate<Uint8>(bytes.length), output = allocate<Float>(capacity * sizeOf<Float>());
  try {
    input.asTypedList(bytes.length).setAll(0, bytes);
    expect(measureText(input, bytes.length, -2, output), 0);
    final lines = output[0].round(), clusters = output[1].round();
    return (lines: lines, truncated: output[2] != 0, clusters: List.generate(clusters, (index) {
      final at = 3 + lines * 6 + index * 8;
      return (row: output[at].round(), offset: output[at + 1].round(), end: output[at + 2].round(), rtl: output[at + 3] != 0,
        bounds: ui.Rect.fromLTWH(output[at + 4], output[at + 5], output[at + 6], output[at + 7]));
    }));
  } finally {
    free(input);
    free(output);
  }
}

void main() {
  test('frame timing counts paragraph layout callbacks from custom renderers', () {
    final previous = measureTimes;
    final samples = measureTimes = [];
    try {
      layout('A paragraph');
      expect(samples, hasLength(1));
      final (start, end) = samples.single;
      expect(end, greaterThanOrEqualTo(start));
    } finally {
      measureTimes = previous;
    }
  });

  test('paragraph metrics preserve source ranges, wrapping and bidi direction', () {
    final measured = layout('AA\nاب');
    expect(measured.lines, 2);
    expect(measured.truncated, isFalse);
    final letters = measured.clusters.where((glyph) => !glyph.bounds.isEmpty).toList();
    expect(letters.map((glyph) => glyph.offset), [0, 1, 3, 4]);
    expect(letters.map((glyph) => glyph.rtl), [false, false, true, true]);
    expect(letters[0].bounds.right, lessThanOrEqualTo(letters[1].bounds.left + 1));
    expect(letters[2].bounds.top, greaterThan(letters[0].bounds.top));
  });

  test('a custom renderer draws measured glyphs separately and can use display padding', () async {
    const string = 'MM';
    final measured = layout(string, width: 75, height: 30).clusters;
    final first = measured[0].bounds, second = measured[1].bounds;
    final writer = Writer();
    writer.node(1, 0x6e, [20, 20, 75, 30], () {
      text(writer, string);
      writer..f32s([0, 15, 15, 0])..i32(4);
      state(writer, matrix: [1, 0, 0, 1, -12, 0]);
      writer..u8(9)..i32(0)..u8(1)..f32s([75, 30])..u8(0);
      text(writer, string);
      writer..i32(1)..f32s([first.left, first.top, first.width, first.height]);
      state(writer, matrix: [1, 0, 0, 1, 0, 24]);
      writer..u8(9)..i32(0)..u8(0)..i32(1)..f32s([second.left, second.top, second.width, second.height]);
    });
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    final pixel = await pixels(scene);
    int ink(ui.Rect area) {
      var total = 0;
      for (var y = area.top.floor(); y < area.bottom.ceil(); y++) {
        for (var x = area.left.floor(); x < area.right.ceil(); x++) {
          if (pixel(x, y) >> 24 > 100) total++;
        }
      }
      return total;
    }
    final paddingPart = first.shift(const ui.Offset(8, 20)).intersect(const ui.Rect.fromLTRB(0, 0, 20, 70));
    expect(ink(paddingPart), greaterThan(5));
    expect(ink(second.shift(const ui.Offset(20, 44))), greaterThan(5));
    expect(ink(second.shift(const ui.Offset(20, 20))), 0);
    expect(scene.spoken.map((entry) => entry.label), contains(string));
    scene.dispose();
  });
}
