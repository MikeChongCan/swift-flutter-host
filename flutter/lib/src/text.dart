import 'dart:convert';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;

import 'image.dart' show SymbolFrame, WireSymbol;

part 'text_layout_metrics.dart';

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
  int minor = 0;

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
  Uint8List bytes() {
    final count = i32(), at = _advance(count);
    return Uint8List.sublistView(_bytes, at, at + count);
  }

  String string() => decodeText(bytes());
}

class WireFont {
  WireFont.read(WireReader reader)
    : size = reader.f32(),
      weight = reader.u16(),
      italic = reader.flag(),
      _features = reader.u8(),
      _flags = reader.u8();

  /// Metric-matched UI sans-serif font (Inter v4.1 outlines with iOS advances and kerning).
  static const systemSansFamily = 'packages/swift_host/HostUISans';

  final double size;
  final int weight;
  final bool italic;
  final int _features;
  static const _tabular = 1, _stylisticSetOne = 2;
  bool get tabularDigits => _features & _tabular != 0;
  final int _flags;

  bool get monospaced => _flags & 1 != 0;
  bool get usesNativeMetrics => _flags & 2 != 0;
  bool get usesSystemSans => !monospaced && !usesNativeMetrics && size > 0;

  SystemLines? lines({double spacing = 0, double? exactHeight, double nominalSize = 0}) {
    if (usesNativeMetrics || size <= 0) return null;
    return SystemLines(nominalSize > 0 ? nominalSize : size, _flags >> 2, spacing, exactHeight);
  }

  ui.FontWeight get fontWeight => ui.FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)];
  ui.FontStyle get fontStyle => italic ? ui.FontStyle.italic : ui.FontStyle.normal;
  String? get family => monospaced ? 'monospace' : (usesNativeMetrics ? null : systemSansFamily);
  List<ui.FontFeature>? get features {
    // The first stylistic set of the system font changes only six and nine.
    // Inter's full ss01 also changes other digits, so select these two variants.
    if (usesSystemSans && _features & _stylisticSetOne != 0) {
      const alternates = [ui.FontFeature('cv03'), ui.FontFeature('cv04')];
      return tabularDigits ? const [ui.FontFeature.tabularFigures(), ...alternates] : alternates;
    }
    return tabularDigits ? const [ui.FontFeature.tabularFigures()] : null;
  }

  /// Variation coordinates matching iOS system font advances at [pointSize] (defaults to [size]).
  List<ui.FontVariation>? variations([double? pointSize, int? runWeight]) {
    if (!usesSystemSans) return null;
    final s = pointSize ?? size;
    return [
      ui.FontVariation('wght', (runWeight ?? weight).clamp(100, 900).toDouble()),
      ui.FontVariation('opsz', s.clamp(17.0, 28.0)),
      ui.FontVariation('TRAK', systemTrackingUnits(s)),
    ];
  }

  /// Size-dependent tracking delta in 2048-UPM font units relative to the
  /// optical-size blend between 17 pt (Text) and 28 pt (Display), measured on iOS 27.3.
  static double systemTrackingUnits(double size) {
    if (size <= _trackingKnots.first.$1) return _trackingKnots.first.$2;
    if (size >= _trackingKnots.last.$1) return _trackingKnots.last.$2;
    for (var i = 1; i < _trackingKnots.length; i++) {
      final (s1, v1) = _trackingKnots[i];
      if (size <= s1) {
        final (s0, v0) = _trackingKnots[i - 1];
        return v0 + (size - s0) / (s1 - s0) * (v1 - v0);
      }
    }
    return _trackingKnots.last.$2;
  }

  static const _trackingKnots = <(double, double)>[
    (8.0, 104.0),
    (10.0, 76.0),
    (13.0, 40.0),
    (15.0, 20.0),
    (16.0, 12.0),
    (17.0, 0.0),
    (19.0, -3.27),
    (20.0, -12.91),
    (22.0, -14.18),
    (24.0, -7.45),
    (28.0, 0.0),
    (32.0, -2.0),
    (34.0, -5.0),
    (37.0, -8.0),
    (48.0, -13.0),
    (60.0, -19.0),
  ];
}

/// iOS measures the first line without the leading between baselines.
/// Only vertical metrics change. Flutter still shapes, wraps and truncates the original string.
class SystemLines {
  SystemLines(this.size, this.extra, this.spacing, [this.exactHeight]);

  final double? exactHeight;

  final double size, spacing;
  final int extra;
  double get ascent => size * 1950 / 2048;
  double get height => exactHeight ?? size * 2444 / 2048;

  // A fixed font uses its own height. A text style includes leading.
  double get pitch => exactHeight ?? (extra == 0 ? height : size + extra) + math.max(0.0, spacing);
  double get multiplier => pitch / size;

  double baseline(double scale, [int index = 0]) => ((ascent * scale).round() + (index * pitch * scale).ceil()) / scale;

  // Round the total only once in Swift, even for fixed fonts with a fractional pitch.
  double paragraphHeight(ui.Paragraph paragraph) => height + math.max(0, paragraph.numberOfLines - 1) * pitch;

  int linesFitting(double available) => 1 + (math.max(0.0, available + 0.01 - height) / pitch).floor();
}

/// A decorated range in the UTF-16 coordinates of the original paragraph.
class _Decoration {
  _Decoration(this.start, this.end, this.lines, this.pattern, this.color);

  final int start, end, lines, pattern;
  final ui.Color? color;
  ui.Color? foreground;
  double? tracking;

  static List<_Decoration> readAll(WireReader reader) {
    final count = reader.i32();
    final ranges = <_Decoration>[];
    for (var i = 0; i < count; i++) {
      final start = reader.i32(), end = reader.i32(), lines = reader.u8(), pattern = reader.u8();
      if (pattern == 0x80 || pattern == 0x81) {
        // Tracking and foreground follow any weight or lines on this range.
        if (ranges.isEmpty || ranges.last.start != start || ranges.last.end != end) {
          ranges.add(_Decoration(start, end, 0, 0, null));
        }
        if (pattern == 0x80) {
          ranges.last.tracking = reader.f32();
        } else {
          ranges.last.foreground = ui.Color(reader.u32());
        }
      } else {
        ranges.add(_Decoration(start, end, lines, pattern, ui.Color(reader.u32())));
      }
    }
    return ranges;
  }

  int? get weight => lines >> 2 == 0 ? null : math.min(lines >> 2, 9) * 100;
  ui.TextDecoration? get decoration => switch (lines & 3) {
      0 => null,
      1 => ui.TextDecoration.underline,
      2 => ui.TextDecoration.lineThrough,
      _ => ui.TextDecoration.combine([ui.TextDecoration.underline, ui.TextDecoration.lineThrough]),
    };
  ui.TextDecorationStyle get style => switch (pattern) {
      1 => ui.TextDecorationStyle.dotted,
      2 => ui.TextDecorationStyle.dashed,
      _ => ui.TextDecorationStyle.solid,
    };
}

/// The byte before a text's spacing. Each feature has its own bit; `Wire.TextFlag` in Swift has the same list.
abstract final class _TextFlag {
  static const alignment = 0x03;
  static const typography = 0x04;
  static const redacted = 0x08;
  static const exactLineHeight = 0x10;
  static const styledRuns = 0x20;
  static const rightToLeft = 0x40;
  static const symbols = 0x80;
}

abstract final class _TypographyFlag {
  static const alignmentRTL = 1;
  static const selectable = 2;
}

ui.Locale? typesettingLocale(String identifier) {
  if (identifier.isEmpty) return null;
  final subtags = identifier.split('-');
  return ui.Locale.fromSubtags(
    languageCode: subtags.first,
    scriptCode: subtags.skip(1).where((part) => part.length == 4).firstOrNull,
    countryCode: subtags.skip(1).where((part) => part.length == 2 || part.length == 3).firstOrNull,
  );
}

/// One text as Swift describes it. Measuring and painting build the same paragraph from it.
class WireText {
  WireText.read(WireReader reader)
    : font = WireFont.read(reader),
      color = ui.Color(reader.u32()),
      lineLimit = reader.i32(),
      _flags = reader.u8(),
      tracking = reader.f32(),
      lineSpacing = reader.f32(),
      string = reader.string() {
    symbols = _flags & _TextFlag.symbols == 0 ? const [] : List.generate(reader.i32(), (_) => (reader.i32(), WireSymbol.read(reader)));
    _decorations = _flags & _TextFlag.styledRuns == 0 ? const [] : _Decoration.readAll(reader);
    if (_flags & _TextFlag.typography != 0) {
      final options = reader.u8();
      _alignmentRtl = options & _TypographyFlag.alignmentRTL != 0;
      _selectable = options & _TypographyFlag.selectable != 0;
      locale = typesettingLocale(reader.string());
      _nominalSize = reader.f32();
      _runTypography = List.generate(reader.i32(), (_) => (
        start: reader.i32(), end: reader.i32(), locale: typesettingLocale(reader.string()), size: reader.f32(),
      ));
    }
  }

  final WireFont font;
  final ui.Color color;
  final int lineLimit;
  final int _flags;
  bool get isRedacted => _flags & _TextFlag.redacted != 0;
  bool _selectable = false;
  bool get isSelectable => !isRedacted && _selectable;
  /// Swift sends it with each text: a part of a page can have a direction of its own.
  bool get _rtl => _flags & _TextFlag.rightToLeft != 0;
  bool? _alignmentRtl;
  ui.Locale? locale;
  double _nominalSize = 0;
  List<({int start, int end, ui.Locale? locale, double size})> _runTypography = const [];
  ui.TextAlign get align {
    final value = _flags & _TextFlag.alignment;
    return const [ui.TextAlign.left, ui.TextAlign.center, ui.TextAlign.right][(_alignmentRtl ?? _rtl) ? 2 - value : value];
  }
  late final List<(int, WireSymbol)> symbols;
  late final List<_Decoration> _decorations;
  final double tracking, lineSpacing;
  final String string;

  bool get _exact => _flags & _TextFlag.exactLineHeight != 0;
  // Native text collapses a pair of lines with negative advance.
  bool _collapsed(ui.Paragraph paragraph) => _exact && (lineSpacing == 0 || (lineSpacing < 0 && paragraph.numberOfLines == 2));
  late final SystemLines? lines = _exact ? font.lines(exactHeight: lineSpacing, nominalSize: _nominalSize)
      : font.lines(spacing: lineSpacing, nominalSize: _nominalSize);

  ui.Paragraph layout(double width, {double? height}) {
    // SkParagraph discards the lines of centred and right-aligned text at infinite width.
    final alignment = width.isInfinite ? ui.TextAlign.left : align;
    final paragraph = _layoutWithLimit(width, lineLimit, alignment: alignment);
    // Flutter rounds advances to whole points. A frame that holds the native
    // paragraph already needs no truncation, even if the logical pitch is taller.
    // Zero advance never consumes a line budget. A negative advance
    // positions successive baselines above the first one.
    if (height == null || (_exact && lineSpacing <= 0)) return paragraph;
    if (symbols.isEmpty && height >= paragraph.height) return paragraph;
    final budget = _inline(paragraph)?.linesFitting(height) ?? lines?.linesFitting(height);
    if (budget == null || paragraph.numberOfLines <= budget) return paragraph;
    paragraph.dispose();
    return _layoutWithLimit(width, budget, alignment: alignment);
  }

  /// Lays out [fragment] (or [string]) with the same line break rules as measurement.
  ui.Paragraph _layoutWithLimit(double width, int limit, {required ui.TextAlign alignment, String? fragment, int offset = 0}) {
    final source = fragment ?? string;
    final paragraph = _build(limit, fragment: fragment, alignment: alignment, offset: offset)..layout(ui.ParagraphConstraints(width: width));
    return _adjustLineBreaks(paragraph, width, limit, alignment: alignment, source: source, offset: offset);
  }

  ui.Paragraph _adjustLineBreaks(
    ui.Paragraph paragraph,
    double width,
    int limit, {
    required ui.TextAlign alignment,
    required String source,
    int offset = 0,
    bool disposeOriginal = true,
  }) {
    if (!width.isFinite || source.isEmpty) return paragraph;
    if (!paragraph.didExceedMaxLines) {
      return _pushOutLastWord(paragraph, width, limit, alignment, source, offset, disposeOriginal);
    }
    if (limit <= 0) return paragraph;
    final count = paragraph.numberOfLines;
    if (count <= 0) return paragraph;
    final last = count - 1;

    var start = 0;
    for (var i = 0; i < last; i++) {
      while (start < source.length && (paragraph.getLineNumberAt(start) ?? i) < i) {
        start++;
      }
      final range = paragraph.getLineBoundary(ui.TextPosition(offset: start));
      if (!range.isValid || range.end <= start) return paragraph;
      start = range.end;
    }
    while (start < source.length && (paragraph.getLineNumberAt(start) ?? last) < last) {
      start++;
    }
    if (start >= source.length) return paragraph;

    var lineEnd = source.length;
    for (var i = start; i < source.length; i++) {
      if (_isLineBreak(source.codeUnitAt(i))) {
        lineEnd = i;
        break;
      }
    }

    // Step by grapheme cluster through the kept prefix of the last line.
    var cut = start;
    while (cut < lineEnd) {
      final info = paragraph.getGlyphInfoAt(cut);
      if (info == null) break;
      final next = info.graphemeClusterCodeUnitRange.end;
      cut = next > cut ? math.min(next, lineEnd) : cut + 1;
    }

    // A cut caused solely by a hard line break keeps preceding spaces, as on iOS.
    if (cut == lineEnd && lineEnd < source.length) return paragraph;

    // Strip trailing whitespace clusters without ever splitting a grapheme cluster.
    var trimmed = cut;
    while (trimmed > start) {
      final info = paragraph.getGlyphInfoAt(trimmed - 1);
      final clusterStart = info?.graphemeClusterCodeUnitRange.start ?? (trimmed - 1);
      if (clusterStart < start) break;
      if (trimmed - clusterStart == 1 && _isTrimmedWhitespace(source.codeUnitAt(clusterStart))) {
        trimmed = clusterStart;
      } else {
        break;
      }
    }
    if (trimmed == cut) return paragraph;

    // Keep Flutter's own ellipsis run, alignment, BiDi ordering, and didExceedMaxLines
    // by terminating the trimmed prefix with a placeholder wider than the line.
    final String prefix;
    if (trimmed > start) {
      prefix = source.substring(0, trimmed);
    } else if (start > 0 && !_isLineBreak(source.codeUnitAt(start - 1))) {
      prefix = _isTrimmedWhitespace(source.codeUnitAt(start - 1))
          ? '${source.substring(0, start - 1)}\n\u200B'
          : '${source.substring(0, start)}\u200B';
    } else {
      prefix = '${source.substring(0, start)}\u200B';
    }
    final rebuilt = _build(limit, fragment: prefix, alignment: alignment, overflowWidth: width + 1, offset: offset)
      ..layout(ui.ParagraphConstraints(width: width));
    if (!rebuilt.didExceedMaxLines) {
      rebuilt.dispose();
      return paragraph;
    }
    if (disposeOriginal) paragraph.dispose();
    return rebuilt;
  }

  static final _whitespace = RegExp(r'\s');

  /// The iOS line break strategy keeps a last word with the preceding word in
  /// a two-line paragraph. Preserve UTF-16 offsets for style ranges.
  ui.Paragraph _pushOutLastWord(ui.Paragraph paragraph, double width, int limit, ui.TextAlign alignment,
      String source, int offset, bool disposeOriginal) {
    if (paragraph.numberOfLines != 2 || symbols.isNotEmpty) return paragraph;
    final lastPosition = ui.TextPosition(offset: source.trimRight().length - 1);
    if (lastPosition.offset < 0) return paragraph;
    final last = paragraph.getLineBoundary(lastPosition);
    if (!last.isValid || last.start == 0 || last.end > source.length || source.codeUnitAt(last.start - 1) != 0x20 ||
        _whitespace.hasMatch(source.substring(last.start, last.end).trimRight())) {
      return paragraph;
    }
    final joined = source.replaceRange(last.start - 1, last.start, '\u00A0');
    final rebuilt = _build(limit, fragment: joined, alignment: alignment, offset: offset)
      ..layout(ui.ParagraphConstraints(width: width));
    if (rebuilt.didExceedMaxLines || rebuilt.numberOfLines != 2 || rebuilt.getLineBoundary(lastPosition).start >= last.start) {
      rebuilt.dispose();
      return paragraph;
    }
    if (disposeOriginal) paragraph.dispose();
    return rebuilt;
  }

  /// SkParagraph excludes the break space from its line width. SwiftUI keeps
  /// its advance, up to the proposed width, when the line wraps.
  double _measuredWidth(ui.Paragraph paragraph, double width) {
    var longest = paragraph.longestLine;
    if (!width.isFinite || longest >= width || paragraph.numberOfLines < 2 || paragraph.didExceedMaxLines) return longest;
    var position = 0;
    for (final line in paragraph.computeLineMetrics()) {
      if (line.lineNumber == paragraph.numberOfLines - 1) break;
      while (position < string.length && (paragraph.getLineNumberAt(position) ?? line.lineNumber) < line.lineNumber) {
        position++;
      }
      final range = paragraph.getLineBoundary(ui.TextPosition(offset: position));
      if (!range.isValid || range.end <= position || range.end > string.length) break;
      position = range.end;
      if (line.hardBreak || _isLineBreak(string.codeUnitAt(position - 1))) continue;
      var spaces = position;
      while (spaces > range.start && _isTrimmedWhitespace(string.codeUnitAt(spaces - 1))) {
        spaces--;
      }
      if (spaces == position) continue;
      var advance = 0.0;
      for (final box in paragraph.getBoxesForRange(spaces, position)) {
        advance += box.right - box.left;
      }
      longest = math.max(longest, math.min(width, line.width + advance));
    }
    return longest;
  }

  static bool _isLineBreak(int c) => c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;

  static bool _isTrimmedWhitespace(int c) =>
      c == 0x20 ||
      c == 0x09 ||
      c == 0x0B ||
      c == 0x0C ||
      c == 0x85 ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000;

  double paintOffset(ui.Paragraph paragraph, double scale) {
    final target = lines?.baseline(scale);
    return target == null ? 0 : target - paintedBaseline(paragraph.alphabeticBaseline);
  }

  _InlineLayout? _inline(ui.Paragraph paragraph) =>
      symbols.isEmpty || lines == null ? null : _InlineLayout(paragraph, lines!, symbols);

  double? _textHeight(double? runSize) {
    final drawnSize = (runSize ?? 0) > 0 ? runSize! : font.size;
    return lines == null || drawnSize <= 0 ? null : lines!.pitch / drawnSize;
  }

  ui.Paragraph _build(int limit, {String? fragment, ui.TextAlign? alignment, double? overflowWidth, int offset = 0}) {
    ui.TextStyle style([_Decoration? line, ({int start, int end, ui.Locale? locale, double size})? run]) => ui.TextStyle(
      color: line?.foreground ?? color,
      fontSize: run != null && run.size > 0 ? run.size : font.size,
      locale: run == null ? locale : run.locale ?? const ui.Locale('und'),
      // Shape at the font's natural height for nonpositive advances.
      height: _exact && lineSpacing <= 0 ? null : _textHeight(run?.size),
      fontWeight: line?.weight == null ? font.fontWeight : ui.FontWeight.values[line!.weight! ~/ 100 - 1],
      fontStyle: font.fontStyle,
      fontFamily: font.family,
      letterSpacing: line?.tracking ?? (tracking == 0 ? null : tracking),
      fontFeatures: font.features,
      fontVariations: font.variations(run != null && run.size > 0 ? run.size : null, line?.weight),
      decoration: line?.decoration,
      decorationStyle: line?.style,
      decorationColor: line?.color,
    );
    final builder =
        ui.ParagraphBuilder(ui.ParagraphStyle(
          textAlign: alignment ?? align,
          textDirection: _rtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
          locale: locale,
          maxLines: limit > 0 ? limit : null,
          ellipsis: limit > 0 ? '…' : null,
        ))
          ..pushStyle(style());
    final source = fragment ?? string;
    // Wrapped rows are slices of the original. Merge the two sorted sets of
    // ranges in their original coordinates, leaving symbols as placeholders.
    var decorationIndex = 0, typographyIndex = 0;
    void addText(int from, int to) {
      if (_decorations.isEmpty && _runTypography.isEmpty) {
        builder.addText(from == 0 && to == source.length ? source : source.substring(from, to));
        return;
      }
      var cursor = from + offset;
      final end = to + offset;
      while (cursor < end) {
        while (decorationIndex < _decorations.length && _decorations[decorationIndex].end <= cursor) {
          decorationIndex++;
        }
        while (typographyIndex < _runTypography.length && _runTypography[typographyIndex].end <= cursor) {
          typographyIndex++;
        }
        var boundary = end;
        final decoration = decorationIndex < _decorations.length ? _decorations[decorationIndex] : null;
        final run = typographyIndex < _runTypography.length ? _runTypography[typographyIndex] : null;
        final usesDecoration = decoration != null && decoration.start <= cursor;
        final usesTypography = run != null && run.start <= cursor;
        if (decoration != null) boundary = math.min(boundary, usesDecoration ? decoration.end : decoration.start);
        if (run != null) boundary = math.min(boundary, usesTypography ? run.end : run.start);
        if (usesDecoration || usesTypography) builder.pushStyle(style(usesDecoration ? decoration : null, usesTypography ? run : null));
        builder.addText(source.substring(cursor - offset, boundary - offset));
        if (usesDecoration || usesTypography) builder.pop();
        cursor = boundary;
      }
    }

    var start = 0;
    for (final (position, symbol) in symbols) {
      final at = position - offset;
      if (at < 0) continue;
      if (at >= source.length) break;
      if (source.codeUnitAt(at) != 0xFFFC) continue;
      if (at > start) addText(start, at);
      builder.addPlaceholder(
        symbol.box.width, symbol.box.height, ui.PlaceholderAlignment.baseline,
        baseline: ui.TextBaseline.alphabetic, baselineOffset: symbol.baseline,
      );
      start = at + 1;
    }
    if (start == 0 || start < source.length) addText(start, source.length);
    if (overflowWidth != null) {
      builder.addPlaceholder(overflowWidth, 0, ui.PlaceholderAlignment.baseline, baseline: ui.TextBaseline.alphabetic);
    }
    return builder.build();
  }
}

// Keep the system font's line metrics, growing each line above and below
// its baseline just enough to include the symbols on that line.
class _InlineLayout {
  _InlineLayout(ui.Paragraph paragraph, SystemLines lines, List<(int, WireSymbol)> symbols) {
    final count = paragraph.numberOfLines;
    final above = List.filled(count, lines.ascent), below = List.filled(count, lines.height - lines.ascent);
    final boxes = paragraph.getBoxesForPlaceholders();
    for (var i = 0; i < math.min(boxes.length, symbols.length); i++) {
      final (offset, symbol) = symbols[i];
      final line = paragraph.getLineNumberAt(offset);
      if (line == null || line >= count || boxes[i].toRect().isEmpty) continue;
      above[line] = math.max(above[line], symbol.baseline);
      below[line] = math.max(below[line], symbol.box.height - symbol.baseline);
      placements.add((line, boxes[i].left, symbol));
    }
    for (var i = 0; i < count; i++) {
      if (i > 0) height += lines.pitch - lines.height;
      baselines.add(height + above[i]);
      height += above[i] + below[i];
      bottoms.add(height);
    }
  }

  final placements = <(int, double, WireSymbol)>[];
  final baselines = <double>[], bottoms = <double>[];
  double height = 0;

  int linesFitting(double available) {
    final overflow = bottoms.indexWhere((bottom) => bottom > available + 0.01);
    return overflow < 0 ? bottoms.length : math.max(1, overflow);
  }

  double baseline(double scale, int line) =>
      ((baselines.first * scale).round() + ((baselines[line] - baselines.first) * scale - 0.001).ceil()) / scale;
}

// SkParagraph TextLine::buildTextBlob rounds the local baseline before the
// canvas transform, independently of the font and device pixel ratio.
double paintedBaseline(double alphabeticBaseline) => (alphabeticBaseline + 0.5).floorToDouble();

typedef _TextRow = ({ui.Paragraph paragraph, int start, int end});
typedef _PlacedText = ({_TextRow row, ui.Offset origin});

/// A paragraph usually paints in one call. Some renderers round each advance to
/// whole points. Where baselines would drift, reuse the paragraph's own breaks
/// and horizontal positions and draw each line without clipping its accents.
class TextPainting {
  // Paragraph layout bounds omit glyph overhang and can use different
  // baselines from TextPainting. Include both sets of baselines and overhang.
  ui.Rect paintBounds(double scale) {
    final dy = text.paintOffset(paragraph, scale);
    ui.Rect? ink;
    for (final line in paragraph.computeLineMetrics()) {
      final native = line.baseline + dy;
      final adjusted = text.lines?.baseline(scale, line.lineNumber) ?? native;
      final area = ui.Rect.fromLTRB(
        line.left, math.min(native, adjusted) - line.ascent,
        line.left + line.width, math.max(native, adjusted) + line.descent,
      ).inflate(math.max(text.font.size, line.height));
      ink = ink?.expandToInclude(area) ?? area;
    }
    if (text.symbols.isNotEmpty) {
      var margin = text.font.size;
      for (final (_, symbol) in text.symbols) {
        margin = math.max(margin, math.max(symbol.box.longestSide, symbol.size));
      }
      final range = ui.TextRange(start: 0, end: text.string.length);
      for (final box in selectionLayout(scale).boxes(range)) {
        final area = box.inflate(margin);
        ink = ink?.expandToInclude(area) ?? area;
      }
    }
    return ink ?? ui.Rect.zero;
  }

  TextPainting(this.text, this.paragraph);

  final WireText text;
  final ui.Paragraph paragraph;
  List<_TextRow>? _rows;

  Iterable<ui.Paragraph> get retainedParagraphs sync* {
    yield paragraph;
    for (final row in _rows ?? const <_TextRow>[]) {
      yield row.paragraph;
    }
    for (final (_, symbol) in text.symbols) {
      yield* symbol.retainedParagraphs;
    }
  }
  late final _InlineLayout? _inline = text._inline(paragraph);

  _TextRow get _whole => (paragraph: paragraph, start: 0, end: text.string.length);

  // The selection's geometry follows the paragraphs actually drawn, including
  // their adjusted line baselines. The fast path still draws one paragraph.
  bool _place(double scale, void Function(_TextRow, ui.Offset) visit) {
    final count = paragraph.numberOfLines, inline = _inline, metrics = text.lines;
    if (inline != null && count > 0) {
      final rows = count == 1 ? [_whole] : (_rows ??= _split(count));
      if (rows.isNotEmpty) {
        for (var i = 0; i < count; i++) {
          final x = count == 1 || (i == count - 1 && paragraph.didExceedMaxLines) ? 0.0 : paragraph.getLineMetricsAt(i)!.left;
          visit(rows[i], ui.Offset(x, inline.baseline(scale, i) - paintedBaseline(rows[i].paragraph.alphabeticBaseline)));
        }
        return true;
      }
    }
    if (metrics != null && count > 1 && text.symbols.isEmpty) {
      final first = paragraph.getLineMetricsAt(0)!;
      final last = paragraph.getLineMetricsAt(count - 1)!;
      final advance = metrics.baseline(scale, count - 1) - metrics.baseline(scale);
      if ((last.baseline - first.baseline - advance).abs() > 0.001 || metrics.pitch * scale % 1 != 0) {
        final rows = _rows ??= _split(count);
        if (rows.isNotEmpty) {
          for (var i = 0; i < count; i++) {
            final row = rows[i];
            final x = i == count - 1 && paragraph.didExceedMaxLines ? 0.0 : paragraph.getLineMetricsAt(i)!.left;
            visit(row, ui.Offset(x, metrics.baseline(scale, i) - paintedBaseline(row.paragraph.alphabeticBaseline)));
          }
          return false;
        }
      }
    }
    visit(_whole, ui.Offset(0, text.paintOffset(paragraph, scale)));
    return false;
  }

  void paint(ui.Canvas canvas, double scale, [SymbolFrame? symbolFrame]) {
    if (text._collapsed(paragraph)) return;
    final metrics = text.lines;
    if (text.isRedacted) {
      final paint = ui.Paint()..color = text.color.withValues(alpha: text.color.a * 0.2);
      for (final line in paragraph.computeLineMetrics()) {
        final baseline = metrics?.baseline(scale, line.lineNumber) ?? line.baseline;
        final height = text.font.size * 0.72;
        final box = ui.Rect.fromLTWH(line.left, baseline - height, line.width, height);
        canvas.drawRRect(ui.RRect.fromRectAndRadius(box, ui.Radius.circular(height * 0.2)), paint);
      }
      return;
    }
    final placedInline = _place(scale, (row, origin) => canvas.drawParagraph(row.paragraph, origin));
    if (placedInline) {
      final inline = _inline!;
      for (final (line, left, symbol) in inline.placements) {
        canvas.save();
        canvas.translate(left, inline.baseline(scale, line) - symbol.baseline);
        symbol.paint(canvas, symbol.box, symbolFrame);
        canvas.restore();
      }
    } else if (text.symbols.isNotEmpty) {
      final dy = text.paintOffset(paragraph, scale);
      final boxes = paragraph.getBoxesForPlaceholders();
      for (var i = 0; i < math.min(boxes.length, text.symbols.length); i++) {
        if (boxes[i].toRect().isEmpty) continue;
        final symbol = text.symbols[i].$2;
        canvas.save();
        canvas.translate(boxes[i].left, boxes[i].top + dy);
        symbol.paint(canvas, symbol.box, symbolFrame);
        canvas.restore();
      }
    }
  }

  List<_TextRow> _split(int count) {
    final rows = <_TextRow>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      // A hard break can sit outside the preceding line's visible range.
      while (start < text.string.length && (paragraph.getLineNumberAt(start) ?? i) < i) {
        start++;
      }
      if (i == count - 1 && paragraph.didExceedMaxLines) {
        // Use the same truncation rule as measurement and single-call painting.
        rows.add((paragraph: text._layoutWithLimit(paragraph.width, 1, alignment: text.align, fragment: text.string.substring(start), offset: start), start: start, end: text.string.length));
        break;
      }
      final range = paragraph.getLineBoundary(ui.TextPosition(offset: start));
      if (!range.isValid || range.end < start || (range.end == start && i + 1 < count)) {
        for (final row in rows) {
          row.paragraph.dispose();
        }
        return [];
      }
      final fragment = text.string.substring(start, range.end).replaceFirst(_endOfLine, '');
      final shaped = text._build(0, fragment: fragment, alignment: ui.TextAlign.left, offset: start)
        ..layout(const ui.ParagraphConstraints(width: double.infinity));
      rows.add((paragraph: shaped, start: start, end: start + fragment.length));
      start = range.end;
    }
    return rows;
  }

  static final _endOfLine = RegExp(r'(\r\n|[\r\n\u2028\u2029])$');

  TextSelectionLayout selectionLayout(double scale) {
    final placed = <_PlacedText>[];
    if (!text._collapsed(paragraph)) {
      _place(scale, (row, origin) => placed.add((row: row, origin: origin)));
    }
    return TextSelectionLayout._(text.string, placed);
  }

  void dispose() {
    paragraph.dispose();
    for (final (_, symbol) in text.symbols) {
      symbol.dispose();
    }
    for (final row in _rows ?? const <_TextRow>[]) {
      row.paragraph.dispose();
    }
  }
}

/// UTF-16 positions and local coordinates from the same shaped paragraphs that
/// the scene paints. A row split keeps the original string offsets.
class TextSelectionLayout {
  TextSelectionLayout._(this.text, this._parts);

  final String text;
  final List<_PlacedText> _parts;
  bool get hasContent => text.isNotEmpty && _parts.isNotEmpty;

  int _inside(int offset, _TextRow row) => (offset - row.start).clamp(0, row.end - row.start);

  _PlacedText _partAt(int offset) => _parts.firstWhere((part) => offset < part.row.end, orElse: () => _parts.last);

  int _positionIn(_PlacedText part, ui.Offset point) {
    final row = part.row;
    final position = row.paragraph.getPositionForOffset(point - part.origin).offset;
    return row.start + position.clamp(0, row.end - row.start);
  }

  int positionAt(ui.Offset point) {
    if (_parts.length == 1) return _positionIn(_parts.single, point);
    double distance(_PlacedText part) => (point.dy - part.origin.dy - part.row.paragraph.height / 2).abs();
    final part = _parts.reduce((a, b) => distance(a) <= distance(b) ? a : b);
    return _positionIn(part, point);
  }

  ui.TextRange wordAt(int offset) {
    final part = _partAt(offset), row = part.row;
    final at = math.min(_inside(offset, row), math.max(0, row.end - row.start - 1));
    final word = row.paragraph.getWordBoundary(ui.TextPosition(offset: at));
    if (!word.isValid) return ui.TextRange(start: offset, end: offset);
    return ui.TextRange(start: row.start + word.start, end: math.min(row.end, row.start + word.end));
  }

  ui.TextRange lineAt(int offset) {
    final row = _partAt(offset).row;
    final line = row.paragraph.getLineBoundary(ui.TextPosition(offset: _inside(offset, row)));
    if (!line.isValid) return ui.TextRange(start: offset, end: offset);
    return ui.TextRange(start: row.start + line.start, end: math.min(row.end, row.start + line.end));
  }

  List<ui.Rect> boxes(ui.TextRange selection) => [
    for (final (:row, :origin) in _parts)
      if (selection.start < row.end && selection.end > row.start)
        for (final box in row.paragraph.getBoxesForRange(
          _inside(selection.start, row), _inside(selection.end, row), boxHeightStyle: ui.BoxHeightStyle.max,
        )) box.toRect().shift(origin),
  ];

  ({ui.Offset offset, double height, bool rtl}) pointAt(int offset, {required bool trailing}) {
    final index = trailing && offset > 0 ? offset - 1 : offset;
    final (:row, :origin) = _partAt(index);
    final at = _inside(index, row);
    final glyph = row.paragraph.getGlyphInfoAt(at);
    if (glyph != null) {
      final bounds = glyph.graphemeClusterLayoutBounds.shift(origin);
      final rtl = glyph.writingDirection == ui.TextDirection.rtl;
      return (offset: ui.Offset(trailing == rtl ? bounds.left : bounds.right, bounds.bottom), height: bounds.height, rtl: rtl);
    }
    final last = row.paragraph.numberOfLines - 1;
    final line = last >= 0 ? row.paragraph.getLineMetricsAt(row.paragraph.getLineNumberAt(at) ?? last) : null;
    final x = line == null ? 0.0 : line.left + (trailing ? line.width : 0);
    final y = line == null ? 0.0 : line.baseline + line.descent;
    return (offset: origin + ui.Offset(x, y), height: line?.height ?? 0, rtl: false);
  }

  int adjacentLine(int offset, double x, {required bool forward}) {
    final part = _partAt(offset), row = part.row;
    final line = row.paragraph.getLineNumberAt(_inside(offset, row)) ?? row.paragraph.numberOfLines - 1;
    var next = line + (forward ? 1 : -1), target = part;
    if (next < 0 || next >= row.paragraph.numberOfLines) {
      final index = _parts.indexOf(part) + (forward ? 1 : -1);
      if (index < 0 || index >= _parts.length) return forward ? text.length : 0;
      target = _parts[index];
      next = forward ? 0 : target.row.paragraph.numberOfLines - 1;
    }
    final metrics = next < 0 ? null : target.row.paragraph.getLineMetricsAt(next);
    if (metrics == null) return offset;
    return _positionIn(target, ui.Offset(x, target.origin.dy + metrics.baseline - metrics.ascent / 2));
  }
}

/// Match digits from the units end so adding a leading digit or a grouping
/// separator does not roll the rest of the number. Punctuation and currency
/// symbols match independently. Clip the original shaped paragraphs rather
/// than reshaping isolated digits, which would lose tracking and kerning.
class NumericTransition {
  NumericTransition(this.previous, {required this.down});

  final TextPainting previous;
  final bool down;
  double progress = 0;
  TextPainting? _target;
  late final _before = _columns(previous);
  Map<(String, int), (String, ui.Rect)>? _after;

  // Each visible column can need two offscreen layers. Bound both the
  // number of clusters and the size of a pathological combining sequence.
  static const maxColumns = 64;
  static const maxCodeUnits = 1024;
  static final _decimal = RegExp(r'^\p{Nd}', unicode: true);

  static Map<(String, int), (String, ui.Rect)>? _columns(TextPainting painting) {
    final paragraph = painting.paragraph;
    final string = painting.text.string;
    if (string.isEmpty) return {};
    if (string.length > maxCodeUnits || paragraph.numberOfLines != 1 || paragraph.didExceedMaxLines) return null;

    // Match in logical order but animate at the shaped positions. In a
    // right-to-left caption a number can still run from left to right.
    // A surrogate pair or a base with combining marks moves as one unit.
    final glyphs = <(String, ui.Rect, bool)>[];
    var count = 0;
    for (var at = 0; at < string.length;) {
      if (++count > maxColumns) return null;
      final glyph = paragraph.getGlyphInfoAt(at);
      if (glyph == null) return null;
      final end = glyph.graphemeClusterCodeUnitRange.end;
      if (end <= at || end > string.length) return null;
      final box = glyph.graphemeClusterLayoutBounds;
      if (box.width > 0) {
        final cluster = string.substring(at, end);
        glyphs.add((cluster, box, _decimal.hasMatch(cluster)));
      }
      at = end;
    }

    final columns = <(String, int), (String, ui.Rect)>{};
    final first = glyphs.indexWhere((g) => g.$3), last = glyphs.lastIndexWhere((g) => g.$3);
    var places = 0;
    for (var i = glyphs.length - 1; i >= 0; i--) {
      final (cluster, box, digit) = glyphs[i];
      // A label without a number can itself become the prefix of one.
      final key = digit ? ('', places++)
          : first < 0 || i < first ? ('prefix', i)
          : i > last ? ('suffix', glyphs.length - i)
          : (cluster, i - last);
      columns[key] = (cluster, box);
    }
    return columns;
  }

  final _delays = <(String, int), double>{};

  bool paint(ui.Canvas canvas, double scale, TextPainting target, double height) {
    final before = _before;
    if (before == null) return false;
    if (_target != target) {
      _target = target;
      final after = _after = _columns(target);
      if (after == null) return false;
      // iOS 27.3: only changed columns take a turn. The three letters
      // of a replacement start about 75 ms apart. Bound the whole stagger.
      final changed = {...after.keys, ...before.keys}.where((k) => before[k]?.$1 != after[k]?.$1).toList();
      final gap = math.min(0.075, 0.15 / math.max(1, changed.length - 1));
      _delays.clear();
      for (final (i, key) in changed.reversed.indexed) {
        _delays[key] = gap * i;
      }
    }
    final after = _after;
    if (after == null) return false;
    final t = progress.clamp(0.0, 1.0);
    if (t == 0 || t == 1) {
      (t == 0 ? previous : target).paint(canvas, scale);
      return true;
    }

    // Match Animation.numericTransitionClock. The outgoing glyph shrinks
    // and blurs. The incoming one travels from the opposite side and settles
    // with a small overshoot. Keep the two paragraphs' shaping and kerning.
    final elapsed = t * 0.65;
    final travel = (down ? 1 : -1) * height * 0.38;
    final align = 1 - (1 + elapsed * 20) * math.exp(-elapsed * 20);
    void draw(TextPainting painting, ui.Rect box, double dx, double? delay, {required bool incoming}) {
      var dy = 0.0, amount = 1.0;
      if (delay != null) {
        final time = elapsed - delay;
        if (time <= 0) {
          if (incoming) return;
        } else if (time >= 0.5) {
          if (!incoming) return;
        } else {
          final remaining = math.exp(-10.3 * time) * (math.cos(14.2 * time) + (10.3 / 14.2) * math.sin(14.2 * time));
          dy = travel * (incoming ? -remaining : 1 - remaining);
          final fade = (1 + time * 20) * math.exp(-time * 20);
          amount = incoming ? 1 - fade : fade;
        }
      }
      if (amount < 0.001) return;
      final bounds = ui.Rect.fromLTRB(box.left + dx, 0, box.right + dx, height);
      canvas.save();
      canvas.clipRect(bounds, doAntiAlias: false);
      if (amount < 1) {
        final blur = math.min(12.0, (1 - amount) * painting.text.font.size * 0.14);
        final layer = ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, amount * math.sqrt(amount));
        if (blur > 0.1) layer.imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur);
        canvas.saveLayer(bounds, layer);
      }
      canvas.translate(dx, dy);
      if (amount < 1) {
        final shrink = 0.75 + 0.25 * amount;
        canvas.translate(box.center.dx, height / 2);
        canvas.scale(shrink);
        canvas.translate(-box.center.dx, -height / 2);
        canvas.clipRect(ui.Rect.fromLTRB(box.left, 0, box.right, height), doAntiAlias: false);
      }
      painting.paint(canvas, scale);
      if (amount < 1) canvas.restore();
      canvas.restore();
    }

    for (final entry in before.entries) {
      final delay = _delays[entry.key];
      if (delay == null) continue;
      final box = entry.value.$2;
      final shift = (after[entry.key]?.$2.left ?? box.left) - box.left;
      draw(previous, box, shift * align, delay, incoming: false);
    }
    for (final entry in after.entries) {
      final box = entry.value.$2;
      final shift = (before[entry.key]?.$2.left ?? box.left) - box.left;
      draw(target, box, shift * (1 - align), _delays[entry.key], incoming: true);
    }
    return true;
  }
}

/// The last text that Swift asked for. A layout asks for one text with several widths in a row, and only the first one shapes it.
Uint8List _lastBytes = Uint8List(0);
WireText? _lastText;
ui.Paragraph? _lastParagraph;

/// The native measurement callback shares one cached paragraph in this isolate.
int get sharedMeasureLayouts => _lastParagraph == null ? 0 : 1;

/// A font may load without changing any of the bytes from Swift.
void clearMeasurementCache() {
  _lastParagraph?.dispose();
  _lastParagraph = null;
  _lastText = null;
  _lastBytes = Uint8List(0);
}

ui.Paragraph _paragraph(Uint8List bytes) {
  final last = _lastParagraph;
  if (last != null && listEquals(bytes, _lastBytes)) return last;
  final text = WireText.read(WireReader(bytes));
  // Alignment does not change widths or line breaks. Measure from the left
  // even for unbounded proposals, where other alignments lose the line list.
  final paragraph = text._build(text.lineLimit, alignment: ui.TextAlign.left);
  _lastText = text;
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
    if (width == _layoutMeasureSelector) return _measureLayout(bytes.asTypedList(length), result);
    final paragraph = _paragraph(bytes.asTypedList(length));
    final constraintWidth = width < 0 ? double.infinity : width;
    paragraph.layout(ui.ParagraphConstraints(width: constraintWidth));
    final text = _lastText!;
    final effective = text._adjustLineBreaks(
      paragraph,
      constraintWidth,
      text.lineLimit,
      alignment: ui.TextAlign.left,
      source: text.string,
      disposeOriginal: false,
    );
    try {
      final lines = text.lines;
      final inline = text._inline(effective);
      result[0] = text._measuredWidth(effective, constraintWidth);
      result[1] = text._collapsed(effective) ? 0 : inline?.height ?? lines?.paragraphHeight(effective) ?? effective.height;
      result[2] = inline?.baselines.firstOrNull ?? lines?.ascent ?? effective.alphabeticBaseline;
      result[3] = lines?.pitch ?? effective.getLineMetricsAt(0)?.height ?? effective.height;
      if (inline != null && inline.baselines.isNotEmpty) result[4] = inline.baselines.last;
    } finally {
      if (!identical(effective, paragraph)) effective.dispose();
    }
    return 0;
  } catch (_) {
    return 1;
  } finally {
    times?.add((start, measureClock.elapsedMicroseconds));
  }
}
