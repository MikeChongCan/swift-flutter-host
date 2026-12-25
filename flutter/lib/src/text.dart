import 'dart:convert';
import 'dart:ffi';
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
      monospaced = reader.u8() == 1;

  final double size;
  final int weight;
  final bool italic, tabularDigits, monospaced;

  ui.FontWeight get fontWeight => ui.FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)];
  ui.FontStyle get fontStyle => italic ? ui.FontStyle.italic : ui.FontStyle.normal;
  String? get family => monospaced ? 'monospace' : null;
  List<ui.FontFeature>? get features => tabularDigits ? const [ui.FontFeature.tabularFigures()] : null;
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

  ui.Paragraph layout(double width) => _build()..layout(ui.ParagraphConstraints(width: width));

  ui.Paragraph _build() {
    final builder =
        ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: align, maxLines: lineLimit > 0 ? lineLimit : null, ellipsis: lineLimit > 0 ? '…' : null))
          ..pushStyle(
            ui.TextStyle(
              color: color,
              fontSize: font.size,
              fontWeight: font.fontWeight,
              fontStyle: font.fontStyle,
              fontFamily: font.family,
              letterSpacing: tracking == 0 ? null : tracking,
              fontFeatures: font.tabularDigits ? const [ui.FontFeature.tabularFigures()] : null,
            ),
          )
          ..addText(string);
    return builder.build();
  }
}

/// The last text that Swift asked for. A layout asks for one text with several widths in a row, and only the first one shapes it.
Uint8List _lastBytes = Uint8List(0);
ui.Paragraph? _lastParagraph;

ui.Paragraph _paragraph(Uint8List bytes) {
  final last = _lastParagraph;
  if (last != null && listEquals(bytes, _lastBytes)) return last;
  final paragraph = WireText.read(WireReader(bytes))._build();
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
    final line = paragraph.getLineMetricsAt(0);
    result[0] = paragraph.longestLine;
    result[1] = paragraph.height;
    result[2] = paragraph.alphabeticBaseline;
    result[3] = line?.height ?? paragraph.height;
    times?.add((start, measureClock.elapsedMicroseconds));
    return 0;
  } catch (_) {
    return 1;
  }
}
