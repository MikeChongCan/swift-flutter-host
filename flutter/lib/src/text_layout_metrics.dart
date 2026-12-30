part of 'text.dart';

// Match LayoutMeasurePacket in FlutterBackend. The negative selector uses the
// existing synchronous measure callback without changing its FFI signature.
const _layoutMeasureSelector = -2.0;
const _layoutLineWords = 6, _layoutClusterWords = 8;

int _measureLayout(Uint8List bytes, Pointer<Float> result) {
  final reader = WireReader(bytes);
  final width = reader.f32(), height = reader.f32(), scale = reader.f32(), capacity = reader.i32();
  final text = WireText.read(reader);
  final paragraph = text.layout(width + .01, height: height);
  final painting = TextPainting(text, paragraph);
  try {
    final lines = paragraph.computeLineMetrics();
    var cursor = 3;
    if (cursor + lines.length * _layoutLineWords > capacity) return 1;
    final corrections = <double>[];
    for (final line in lines) {
      final baseline = painting._inline?.baseline(scale, line.lineNumber) ?? text.lines?.baseline(scale, line.lineNumber) ??
          paintedBaseline(line.baseline) + text.paintOffset(paragraph, scale);
      corrections.add(baseline - line.baseline);
      result[cursor++] = line.left;
      result[cursor++] = baseline;
      result[cursor++] = line.ascent;
      result[cursor++] = line.descent;
      result[cursor++] = math.max(0.0, line.height - line.ascent - line.descent);
      result[cursor++] = line.width;
    }
    var clusters = 0;
    for (var offset = 0; offset < text.string.length;) {
      final glyph = paragraph.getGlyphInfoAt(offset);
      if (glyph == null) {
        offset++;
        continue;
      }
      final range = glyph.graphemeClusterCodeUnitRange;
      final line = paragraph.getLineNumberAt(offset);
      offset = math.max(offset + 1, range.end);
      if (line == null || line < 0 || line >= lines.length) continue;
      if (cursor + _layoutClusterWords > capacity) return 1;
      final rect = glyph.graphemeClusterLayoutBounds.translate(0, corrections[line]);
      result[cursor++] = line.toDouble();
      result[cursor++] = range.start.toDouble();
      result[cursor++] = range.end.toDouble();
      result[cursor++] = glyph.writingDirection == ui.TextDirection.ltr ? 0 : 1;
      result[cursor++] = rect.left;
      result[cursor++] = rect.top;
      result[cursor++] = rect.width;
      result[cursor++] = rect.height;
      clusters++;
    }
    result[0] = lines.length.toDouble();
    result[1] = clusters.toDouble();
    result[2] = paragraph.didExceedMaxLines ? 1 : 0;
    return 0;
  } finally {
    painting.dispose();
  }
}
