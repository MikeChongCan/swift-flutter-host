import 'dart:convert';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;

/// Text from Swift. Dart's decoder takes a U+FEFF at the start for a mark and drops it; then every selection behind it would be wrong.
String decodeText(Uint8List bytes) {
  var start = 0;
  while (bytes.length - start >= 3 && bytes[start] == 0xEF && bytes[start + 1] == 0xBB && bytes[start + 2] == 0xBF) {
    start += 3;
  }
  return start == 0 ? utf8.decode(bytes) : '\uFEFF' * (start ~/ 3) + utf8.decode(Uint8List.sublistView(bytes, start));
}

/// Reads the wire format: little-endian, no padding.
class WireReader {
  WireReader(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int offset = 0;

  int _advance(int count) {
    final at = offset;
    offset += count;
    return at;
  }

  int u8() => _data.getUint8(_advance(1));
  bool flag() => u8() != 0;
  int u16() => _data.getUint16(_advance(2), Endian.little);
  int u32() => _data.getUint32(_advance(4), Endian.little);
  int i32() => _data.getInt32(_advance(4), Endian.little);
  double f32() => _data.getFloat32(_advance(4), Endian.little);
  String string() {
    final count = i32(), at = _advance(count);
    return decodeText(Uint8List.sublistView(_bytes, at, at + count));
  }
}

class WireFont {
  WireFont.read(WireReader reader)
    : size = reader.f32(),
      weight = reader.u16(),
      italic = reader.flag(),
      tabularDigits = reader.flag(),
      _flags = reader.u8();

  final double size;
  final int weight;
  final bool italic, tabularDigits;
  final int _flags;

  bool get monospaced => _flags & 1 != 0;
  SystemLines? lines({double spacing = 0}) {
    if (_flags & 2 != 0 || size <= 0) return null;
    return SystemLines(size, _flags >> 2, spacing);
  }

  ui.FontWeight get fontWeight => ui.FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)];
  ui.FontStyle get fontStyle => italic ? ui.FontStyle.italic : ui.FontStyle.normal;
  String? get family => monospaced ? 'monospace' : null;
  List<ui.FontFeature>? get features => tabularDigits ? const [ui.FontFeature.tabularFigures()] : null;
}

/// iOS measures the first line without the leading between baselines.
/// Only vertical metrics change. Flutter still shapes, wraps and truncates the original string.
class SystemLines {
  SystemLines(this.size, this.extra, this.spacing);

  final double size, spacing;
  final int extra;
  double get ascent => size * 1950 / 2048;
  double get height => size * 2444 / 2048;

  // A fixed font uses its own height. A text style includes leading.
  double get pitch => (extra == 0 ? height : size + extra) + math.max(0.0, spacing);
  double get multiplier => pitch / size;

  double baseline(double scale, [int index = 0]) => ((ascent * scale).round() + (index * pitch * scale).ceil()) / scale;

  // Round the total only once in Swift, even for fixed fonts with a fractional pitch.
  double paragraphHeight(ui.Paragraph paragraph) => height + math.max(0, paragraph.numberOfLines - 1) * pitch;

  int linesFitting(double available) => 1 + (math.max(0.0, available + 0.01 - height) / pitch).floor();
}

/// One text as Swift describes it. Measuring and painting build the same paragraph from it.
class WireText {
  WireText.read(WireReader reader)
    : font = WireFont.read(reader),
      color = ui.Color(reader.u32()),
      lineLimit = reader.i32(),
      align = const [ui.TextAlign.left, ui.TextAlign.center, ui.TextAlign.right][reader.u8()],
      tracking = reader.f32(),
      lineSpacing = reader.f32(),
      string = reader.string();

  final WireFont font;
  final ui.Color color;
  final int lineLimit;
  final ui.TextAlign align;
  final double tracking, lineSpacing;
  final String string;

  late final SystemLines? lines = font.lines(spacing: lineSpacing);

  ui.Paragraph layout(double width, {double? height}) {
    final constraints = ui.ParagraphConstraints(width: width);
    // SkParagraph discards the lines of centred and right-aligned text at infinite width.
    final alignment = width.isInfinite ? ui.TextAlign.left : align;
    final paragraph = _build(lineLimit, alignment: alignment)..layout(constraints);
    // Flutter rounds advances to whole points. A frame that holds the native
    // paragraph already needs no truncation, even if the logical pitch is taller.
    if (height == null || height >= paragraph.height) return paragraph;
    final budget = lines?.linesFitting(height);
    if (budget == null || paragraph.numberOfLines <= budget) return paragraph;
    paragraph.dispose();
    return _build(budget, alignment: alignment)..layout(constraints);
  }

  double paintOffset(ui.Paragraph paragraph, double scale) {
    final target = lines?.baseline(scale);
    return target == null ? 0 : target - paintedBaseline(paragraph.alphabeticBaseline);
  }

  ui.Paragraph _build(int limit, {String? fragment, ui.TextAlign? alignment}) {
    final builder =
        ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: alignment ?? align, maxLines: limit > 0 ? limit : null, ellipsis: limit > 0 ? '…' : null))
          ..pushStyle(
            ui.TextStyle(
              color: color,
              fontSize: font.size,
              height: lines?.multiplier,
              fontWeight: font.fontWeight,
              fontStyle: font.fontStyle,
              fontFamily: font.family,
              letterSpacing: tracking == 0 ? null : tracking,
              fontFeatures: font.tabularDigits ? const [ui.FontFeature.tabularFigures()] : null,
            ),
          )
          ..addText(fragment ?? string);
    return builder.build();
  }
}

// SkParagraph TextLine::buildTextBlob rounds the local baseline before the
// canvas transform, independently of the font and device pixel ratio.
double paintedBaseline(double alphabeticBaseline) => (alphabeticBaseline + 0.5).floorToDouble();

/// A paragraph usually paints in one call. Some renderers round each advance to
/// whole points. Where baselines would drift, reuse the paragraph's own breaks
/// and horizontal positions and draw each line without clipping its accents.
class TextPainting {
  TextPainting(this.text, this.paragraph);

  final WireText text;
  final ui.Paragraph paragraph;
  List<ui.Paragraph>? _rows;

  void paint(ui.Canvas canvas, double scale) {
    final metrics = text.lines;
    final count = paragraph.numberOfLines;
    if (metrics != null && count > 1) {
      final first = paragraph.getLineMetricsAt(0)!;
      final last = paragraph.getLineMetricsAt(count - 1)!;
      final advance = metrics.baseline(scale, count - 1) - metrics.baseline(scale);
      if ((last.baseline - first.baseline - advance).abs() > 0.001 || metrics.pitch * scale % 1 != 0) {
        final rows = _rows ??= _split(count);
        if (rows.isNotEmpty) {
          for (var i = 0; i < count; i++) {
            final row = rows[i];
            final x = i == count - 1 && paragraph.didExceedMaxLines ? 0.0 : paragraph.getLineMetricsAt(i)!.left;
            canvas.drawParagraph(row, ui.Offset(x, metrics.baseline(scale, i) - paintedBaseline(row.alphabeticBaseline)));
          }
          return;
        }
      }
    }
    canvas.drawParagraph(paragraph, ui.Offset(0, text.paintOffset(paragraph, scale)));
  }

  List<ui.Paragraph> _split(int count) {
    final rows = <ui.Paragraph>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      if (i == count - 1 && paragraph.didExceedMaxLines) {
        // Leave the suffix to Flutter so that it chooses the ellipsis and its position.
        rows.add(text._build(1, fragment: text.string.substring(start))..layout(ui.ParagraphConstraints(width: paragraph.width)));
        break;
      }
      // A hard break can sit outside the preceding line's visible range.
      while (start < text.string.length && (paragraph.getLineNumberAt(start) ?? i) < i) {
        start++;
      }
      final range = paragraph.getLineBoundary(ui.TextPosition(offset: start));
      if (!range.isValid || range.end < start || (range.end == start && i + 1 < count)) {
        for (final row in rows) {
          row.dispose();
        }
        return [];
      }
      final fragment = text.string.substring(start, range.end).replaceFirst(_endOfLine, '');
      rows.add(text._build(0, fragment: fragment, alignment: ui.TextAlign.left)..layout(const ui.ParagraphConstraints(width: double.infinity)));
      start = range.end;
    }
    return rows;
  }

  static final _endOfLine = RegExp(r'(\r\n|[\r\n\u2028\u2029])$');

  void dispose() {
    paragraph.dispose();
    for (final row in _rows ?? const <ui.Paragraph>[]) {
      row.dispose();
    }
  }
}

/// The last text that Swift asked for. A layout asks for one text with several widths in a row, and only the first one shapes it.
Uint8List _lastBytes = Uint8List(0);
ui.Paragraph? _lastParagraph;
SystemLines? _lastLines;

ui.Paragraph _paragraph(Uint8List bytes) {
  final last = _lastParagraph;
  if (last != null && listEquals(bytes, _lastBytes)) return last;
  final text = WireText.read(WireReader(bytes));
  // Alignment does not change widths or line breaks. Measure from the left
  // even for unbounded proposals, where other alignments lose the line list.
  final paragraph = text._build(text.lineLimit, alignment: ui.TextAlign.left);
  _lastLines = text.lines;
  last?.dispose();
  // Swift writes the next text into the same memory.
  _lastBytes = Uint8List.fromList(bytes);
  return _lastParagraph = paragraph;
}

/// For tests that look at a start: when each text was asked for and answered, in microseconds of the clock. Null: nobody looks.
List<(int, int)>? measureTimes;
final measureClock = Stopwatch()..start();

/// Swift asks for a size inside a call from Dart. Pure: paragraphs only, no widget, no call into Swift, no exception (plan, rule 9).
int measureText(Pointer<Uint8> bytes, int length, double width, Pointer<Float> result) {
  final times = measureTimes, start = times == null ? 0 : measureClock.elapsedMicroseconds;
  try {
    final paragraph = _paragraph(bytes.asTypedList(length))..layout(ui.ParagraphConstraints(width: width < 0 ? double.infinity : width));
    final lines = _lastLines;
    result[0] = paragraph.longestLine;
    result[1] = lines?.paragraphHeight(paragraph) ?? paragraph.height;
    result[2] = lines?.ascent ?? paragraph.alphabeticBaseline;
    result[3] = lines?.pitch ?? paragraph.getLineMetricsAt(0)?.height ?? paragraph.height;
    times?.add((start, measureClock.elapsedMicroseconds));
    return 0;
  } catch (_) {
    return 1;
  }
}
