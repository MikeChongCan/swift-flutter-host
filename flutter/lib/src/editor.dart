import 'package:flutter/widgets.dart';

import 'text.dart';

/// Styles belong to one revision of the text. They never write to the input
/// connection. Ranges, including the composing range, are in UTF-16.
class EditorStyles {
  EditorStyles.read(WireReader reader)
      : length = reader.i32(),
        spacing = reader.f32(),
        runs = List.generate(reader.i32(), (_) => _Run.read(reader));
  final int length;
  final double spacing;
  final List<_Run> runs;
}

class _Run {
  _Run(this.start, this.end, this.style);

  factory _Run.read(WireReader reader) {
    final start = reader.i32(), end = reader.i32(), flags = reader.u16();
    final color = flags & 1 != 0 ? Color(reader.u32()) : null;
    final background = flags & 2 != 0 ? Color(reader.u32()) : null;
    final font = flags & 128 != 0 ? WireFont.read(reader) : null;
    final tracking = flags & 256 != 0 ? reader.f32() : null;
    final scale = flags & 512 != 0 ? reader.f32() : 1.0;
    final lines = [
      if (flags & 16 != 0) TextDecoration.lineThrough,
      if (flags & 64 != 0) TextDecoration.underline,
    ];
    return _Run(start, end, (base, source) {
      final bold = flags & 4 != 0;
      final mono = flags & 32 != 0;
      final size = (font?.size ?? base.fontSize ?? source.size) * (scale.isFinite && scale > 0 ? scale : 1.0);
      return base.copyWith(
        color: color,
        backgroundColor: background,
        fontWeight: bold ? FontWeight.bold : font?.fontWeight,
        fontStyle: flags & 8 != 0 ? FontStyle.italic : font?.fontStyle,
        fontFamily: mono ? 'monospace' : font?.family,
        fontSize: size,
        fontFeatures: font?.features,
        fontVariations: mono ? const [] : (bold || font != null || scale != 1)
            ? (font ?? source).variations(size, bold ? 700 : null) : null,
        letterSpacing: tracking,
        decoration: lines.isEmpty ? null : TextDecoration.combine([?base.decoration, ...lines]),
      );
    });
  }

  final int start, end;
  final TextStyle Function(TextStyle, WireFont) style;
}

class EditorController extends TextEditingController {
  EditorController(super.value) : super.fromValue();

  EditorStyles? _styles;
  WireFont? _font;
  String? _styledText;

  void apply(EditorStyles? styles, WireFont font) {
    _styles = styles;
    _font = font;
    _styledText = styles?.length == text.length ? text : null;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final runs = _styles?.runs;
    if (runs == null || runs.isEmpty || text != _styledText) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    // Sweep start and end events, so one long foreground or IME range can
    // overlap short style runs without losing glyphs or duplicating text.
    final starts = <int, List<int>>{}, ends = <int, List<int>>{};
    bool boundary(int at) => at == 0 || at == text.length ||
        (at > 0 && at < text.length && text.codeUnitAt(at) & 0xfc00 != 0xdc00);
    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      if (!boundary(run.start) || !boundary(run.end) || run.end <= run.start) continue;
      (starts[run.start] ??= []).add(i);
      (ends[run.end] ??= []).add(i);
    }
    final composing = value.composing;
    final mark = withComposing && value.isComposingRangeValid && !composing.isCollapsed &&
        boundary(composing.start) && boundary(composing.end);
    final cuts = <int>{0, text.length, ...starts.keys, ...ends.keys, if (mark) ...[composing.start, composing.end]}.toList()..sort();
    final active = <int>{}, children = <TextSpan>[];
    for (var i = 0; i + 1 < cuts.length; i++) {
      final at = cuts[i];
      if (ends[at] case final leaving?) active.removeAll(leaving);
      if (starts[at] case final entering?) active.addAll(entering);
      var part = style ?? const TextStyle();
      for (final index in active.toList()..sort()) {
        part = runs[index].style(part, _font!);
      }
      if (mark && at >= composing.start && at < composing.end) {
        part = part.copyWith(decoration: TextDecoration.combine([?part.decoration, TextDecoration.underline]));
      }
      children.add(TextSpan(text: text.substring(at, cuts[i + 1]), style: part));
    }
    return TextSpan(style: style, children: children);
  }
}
