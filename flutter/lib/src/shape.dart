import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'draw_effects.dart';
import 'text.dart';

/// A path from Swift, in the coordinates of its node.
class WirePath {
  WirePath._(this._commands, this._oval);

  /// Paths supplied directly by Dart have no wire verbs to inspect.
  WirePath.native(ui.Path path) : this._(path, null);

  factory WirePath.read(WireReader reader) {
    final path = ui.Path();
    final count = reader.i32(), start = reader.offset;
    for (var i = 0; i < count; i++) {
      final verb = reader.u8();
      switch (verb) {
        case 0:
          path.moveTo(reader.f32(), reader.f32());
        case 1:
          path.lineTo(reader.f32(), reader.f32());
        case 2:
          path.quadraticBezierTo(reader.f32(), reader.f32(), reader.f32(), reader.f32());
        case 3:
          path.cubicTo(reader.f32(), reader.f32(), reader.f32(), reader.f32(), reader.f32(), reader.f32());
        case 4:
          path.close();
        default:
          throw FormatException('unknown path element $verb');
      }
    }
    ui.Rect? oval;
    if (count == 10) {
      final end = reader.offset, bounds = path.getBounds();
      reader.offset = start;
      if (_isOval(reader, bounds)) oval = bounds;
      reader.offset = end;
    }
    return WirePath._(path, oval);
  }

  final ui.Path _commands;
  final ui.Rect? _oval;

  // Clips and hit tests follow the same oval as drawOval. For dashes the
  // original commands also determine where the pattern starts.
  late final ui.Path path = _oval == null ? _commands : (ui.Path()..addOval(_oval));

  // Path.addEllipse sends four zero-length lines and four cubic arcs starting
  // at the top. Check every control point, allowing for Float32 rounding.
  static bool _isOval(WireReader reader, ui.Rect rect) {
    if (rect.isEmpty) return false;
    final center = rect.center, x = rect.width / 2, y = rect.height / 2;
    final dx = x * 0.5523, dy = y * 0.5523;
    bool point(double a, double b) =>
        (reader.f32() - (center.dx + a)).abs() <= x * 1e-6 && (reader.f32() - (center.dy + b)).abs() <= y * 1e-6;
    bool arc(double a, double b, double c, double d, double e, double f, double g, double h) =>
        reader.u8() == 1 && point(a, b) && reader.u8() == 3 && point(c, d) && point(e, f) && point(g, h);
    return reader.u8() == 0 && point(0, -y) &&
        arc(0, -y, dx, -y, x, -dy, x, 0) &&
        arc(x, 0, x, dy, dx, y, 0, y) &&
        arc(0, y, -dx, y, -x, dy, -x, 0) &&
        arc(-x, 0, -x, -dy, -dx, -y, 0, -y) &&
        reader.u8() == 4;
  }

  WirePath inSize(ui.Size original, ui.Size size) {
    if (original.isEmpty || original == size) return this;
    final x = size.width / original.width, y = size.height / original.height;
    final oval = _oval;
    return WirePath._(
      _commands.transform(WirePaint._moved(ui.Offset.zero, x, y)),
      oval == null ? null : ui.Rect.fromLTRB(oval.left * x, oval.top * y, oval.right * x, oval.bottom * y),
    );
  }

  void draw(ui.Canvas canvas, ui.Paint paint) {
    final oval = _oval;
    if (oval == null) {
      canvas.drawPath(_commands, paint);
    } else if ((oval.width - oval.height).abs() < 1e-6 && (paint.style == ui.PaintingStyle.fill || paint.strokeWidth < oval.width)) {
      // Impeller shades both edges of a solid circle directly.
      canvas.drawCircle(oval.center, oval.width / 2, paint);
    } else {
      canvas.drawOval(oval, paint);
    }
  }
}

/// A colour or a gradient, laid out in the size of its node.
class WirePaint {
  WirePaint._(this.color) : _gradient = -1, _usesPathBounds = false, _numbers = const [], _colors = const [], _stops = const [];
  WirePaint._ofGradient(this._gradient, this._usesPathBounds, this._numbers, this._colors, this._stops) : color = const ui.Color(0xFF000000);

  factory WirePaint._readGradient(WireReader reader) {
    final kind = reader.u8(), numbers = List.generate(4, (_) => reader.f32()), colors = <ui.Color>[], stops = <double>[];
    if (kind > 7) throw FormatException('unknown gradient $kind');
    for (var count = reader.i32(); count > 0; count--) {
      stops.add(reader.f32().clamp(stops.lastOrNull ?? 0.0, 1.0));
      colors.add(ui.Color(reader.u32()));
    }
    // Flutter wants two colours at least.
    while (colors.length < 2) {
      colors.add(colors.firstOrNull ?? const ui.Color(0xFF000000));
      stops.add(1);
    }
    return WirePaint._ofGradient(kind & 3, kind & 4 != 0, numbers, colors, stops);
  }

  static WirePaint? read(WireReader reader) => switch (reader.u8()) {
    0 => null,
    1 => WirePaint._(ui.Color(reader.u32())),
    2 => WirePaint._readGradient(reader),
    final kind => throw FormatException('unknown paint $kind'),
  };

  final ui.Color color;
  ui.Color? get solidColor => _gradient < 0 ? color : null;
  bool get isVisible => _gradient >= 0 || color.a > 0;

  /// 0 linear, 1 radial, 2 angular, 3 elliptical, -1 for a colour.
  final int _gradient;
  final bool _usesPathBounds;
  final List<double> _numbers, _stops;
  final List<ui.Color> _colors;

  void applyTo(ui.Paint paint, ui.Size size, {double opacity = 1, ui.Rect? pathBounds}) {
    if (_gradient >= 0) {
      paint.shader = _shader(pathBounds?.size ?? size, pathBounds?.topLeft ?? ui.Offset.zero);
      if (opacity < 1) paint.color = ui.Color.fromRGBO(0, 0, 0, opacity);
    } else {
      paint.color = opacity < 1 ? color.withValues(alpha: color.a * opacity) : color;
    }
  }

  ui.Shader _shader(ui.Size size, ui.Offset origin) {
    final [x, y, a, b] = _numbers;
    final center = origin + ui.Offset(x * size.width, y * size.height);
    switch (_gradient) {
      case 0:
        return ui.Gradient.linear(center, origin + ui.Offset(a * size.width, b * size.height), _colors, _stops);
      case 1:
        return _radial(center, a, b, null);
      case 2:
        return _angular(center, a, b);
      default:
        // A circle of the diameter 1, as large as the node.
        return _radial(ui.Offset.zero, a / 2, b / 2, _moved(center, math.max(size.width, 1e-3), math.max(size.height, 1e-3)));
    }
  }

  /// Angular gradient matching iOS: for |span| <= 2π, the seam splits the un-gradiented gap in half
  /// (first half in the first colour, second half in the last). For |span| > 2π, the last full turn
  /// ending at `end` overwrites earlier laps.
  ui.Shader _angular(ui.Offset center, double start, double end) {
    const turn = 2 * math.pi;
    final span = end - start, absSpan = span.abs(), isReversed = span < 0;
    if (absSpan <= turn) {
      final seam = (start + end) / 2 + math.pi;
      final colors = isReversed ? _colors.reversed.toList() : _colors;
      final stops = isReversed ? [for (final s in _stops.reversed) 1.0 - s] : _stops;
      final halfGap = (turn - absSpan) / (2 * turn);
      final mapped = [for (final s in stops) halfGap + s * (1 - 2 * halfGap)];
      return ui.Gradient.sweep(center, colors, mapped, ui.TileMode.clamp, 0, turn, _turned(center, seam));
    }
    final t0 = 1.0 - turn / absSpan;
    final slicedColors = <ui.Color>[_colorAt(t0)], slicedStops = <double>[0.0];
    for (var i = 0; i < _stops.length; i++) {
      if (_stops[i] > t0) {
        slicedStops.add((_stops[i] - t0) / (1 - t0));
        slicedColors.add(_colors[i]);
      }
    }
    if (slicedStops.length < 2) {
      slicedStops.add(1.0);
      slicedColors.add(_colors.last);
    }
    final colors = isReversed ? slicedColors.reversed.toList() : slicedColors;
    final stops = isReversed ? [for (final s in slicedStops.reversed) 1.0 - s] : slicedStops;
    return ui.Gradient.sweep(center, colors, stops, ui.TileMode.clamp, 0, turn, _turned(center, end));
  }

  ui.Color _colorAt(double t) {
    if (t <= _stops.first) return _colors.first;
    if (t >= _stops.last) return _colors.last;
    for (var i = 1; i < _stops.length; i++) {
      if (t <= _stops[i]) {
        final span = _stops[i] - _stops[i - 1];
        final part = span > 0 ? (t - _stops[i - 1]) / span : 1.0;
        return ui.Color.lerp(_colors[i - 1], _colors[i], part)!;
      }
    }
    return _colors.last;
  }

  /// Flutter's circle starts in the middle, so the stops move out to the first radius.
  ui.Shader _radial(ui.Offset center, double start, double end, Float64List? matrix) {
    final isReversed = end < start, inner = math.max(math.min(start, end), 0.0), outer = math.max(math.max(start, end), 1e-4);
    final colors = isReversed ? _colors.reversed.toList() : _colors, stops = isReversed ? [for (final stop in _stops.reversed) 1 - stop] : _stops;
    return ui.Gradient.radial(center, outer, colors, [for (final stop in stops) (inner + stop * (outer - inner)) / outer], ui.TileMode.clamp, matrix);
  }

  static Float64List _moved(ui.Offset to, double scaleX, double scaleY) => Float64List(16)
    ..[0] = scaleX
    ..[5] = scaleY
    ..[10] = 1
    ..[12] = to.dx
    ..[13] = to.dy
    ..[15] = 1;

  /// Turned about a point.
  static Float64List _turned(ui.Offset point, double angle) {
    final sine = math.sin(angle), cosine = math.cos(angle);
    return Float64List(16)
      ..[0] = cosine
      ..[1] = sine
      ..[4] = -sine
      ..[5] = cosine
      ..[10] = 1
      ..[12] = point.dx - cosine * point.dx + sine * point.dy
      ..[13] = point.dy - sine * point.dx - cosine * point.dy
      ..[15] = 1;
  }
}

class WireShape {
  WireShape.readCanvas(WireReader reader, {required bool isStroke})
    : _outline = WirePath.read(reader),
      pathSize = ui.Size.zero,
      fill = isStroke ? null : WirePaint.read(reader),
      stroke = isStroke ? WirePaint.read(reader) : null,
      lineWidth = isStroke ? reader.f32() : 0,
      cap = isStroke ? ui.StrokeCap.values[reader.u8()] : ui.StrokeCap.butt,
      join = isStroke ? ui.StrokeJoin.values[reader.u8()] : ui.StrokeJoin.miter,
      miterLimit = isStroke ? reader.f32() : 10,
      dashPhase = isStroke ? reader.f32() : 0,
      dashes = isStroke ? List.generate(reader.i32(), (_) => reader.f32()) : const [] {
    if (!isStroke && reader.flag()) path.fillType = ui.PathFillType.evenOdd;
  }

  WireShape.read(WireReader reader)
    : _outline = WirePath.read(reader),
      pathSize = ui.Size(reader.f32(), reader.f32()),
      fill = WirePaint.read(reader),
      stroke = WirePaint.read(reader),
      lineWidth = reader.f32(),
      cap = ui.StrokeCap.values[reader.u8()],
      join = ui.StrokeJoin.values[reader.u8()],
      miterLimit = reader.f32(),
      dashPhase = reader.f32(),
      dashes = List.generate(reader.i32(), (_) => reader.f32());

  final WirePath _outline;
  ui.Path get path => _outline.path;
  late final ui.Rect? _gradientBounds = (fill ?? stroke)?._usesPathBounds == true ? path.getBounds() : null;

  /// The size that the path was made for. During an animation the node can have another one.
  final ui.Size pathSize;
  final WirePaint? fill, stroke;
  final double lineWidth, miterLimit, dashPhase;
  final ui.StrokeCap cap;
  final ui.StrokeJoin join;
  final List<double> dashes;

  bool isFilledAt(ui.Offset position, ui.Size size) => fill?.isVisible == true && _outline.inSize(pathSize, size).path.contains(position);

  ui.Color? solidFillAt(ui.Offset position, ui.Size size) =>
      fill?.solidColor != null && isFilledAt(position, size) ? fill!.solidColor : null;

  void paint(ui.Canvas canvas, ui.Size size, {DropShadow? shadow, double opacity = 1, ui.BlendMode blend = ui.BlendMode.srcOver}) {
    final outline = _outline.inSize(pathSize, size);
    if (fill case final fill?) {
      final paint = ui.Paint()..blendMode = blend;
      fill.applyTo(paint, size, opacity: shadow == null ? opacity : 1, pathBounds: _gradientBounds);
      shadow?.apply(paint, opacity);
      outline.draw(canvas, paint);
    }
    // Flutter draws a line of the width 0 one pixel wide, SwiftUI not at all.
    if (stroke case final stroke? when lineWidth > 0) {
      final paint = ui.Paint()
        ..blendMode = blend
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = lineWidth
        ..strokeCap = cap
        ..strokeJoin = join
        ..strokeMiterLimit = miterLimit;
      stroke.applyTo(paint, size, opacity: shadow == null ? opacity : 1, pathBounds: _gradientBounds);
      shadow?.apply(paint, opacity);
      if (dashes.isEmpty) {
        outline.draw(canvas, paint);
      } else {
        canvas.drawPath(dashed(outline._commands, dashes, dashPhase), paint);
      }
    }
  }

  /// The parts of a path that a dash pattern draws. Flutter has no dashes.
  static ui.Path dashed(ui.Path path, List<double> dashes, double phase) {
    final lengths = [for (final length in dashes) math.max(length, 0.0)], pattern = lengths.length.isOdd ? [...lengths, ...lengths] : lengths;
    final total = pattern.fold(0.0, (sum, length) => sum + length);
    if (total <= 0) return path;
    final result = ui.Path();
    for (final line in path.computeMetrics()) {
      // Where the pattern stands at the start of each part of the path.
      var index = 0, left = phase % total;
      while (left >= pattern[index]) {
        left -= pattern[index];
        index = (index + 1) % pattern.length;
      }
      var at = 0.0, rest = pattern[index] - left;
      while (at < line.length) {
        final end = math.min(at + rest, line.length);
        if (index.isEven) result.addPath(line.extractPath(at, end), ui.Offset.zero);
        at = end;
        index = (index + 1) % pattern.length;
        rest = pattern[index];
      }
    }
    return result;
  }
}
