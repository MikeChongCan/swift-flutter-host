import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'text.dart';

/// A path from Swift, in the coordinates of its node.
ui.Path readPath(WireReader reader) {
  final path = ui.Path();
  for (var count = reader.i32(); count > 0; count--) {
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
  return path;
}

/// A colour or a gradient, laid out in the size of its node.
class WirePaint {
  WirePaint._(this.color) : _gradient = -1, _numbers = const [], _colors = const [], _stops = const [];
  WirePaint._ofGradient(this._gradient, this._numbers, this._colors, this._stops) : color = const ui.Color(0xFF000000);

  factory WirePaint._readGradient(WireReader reader) {
    final kind = reader.u8(), numbers = List.generate(4, (_) => reader.f32()), colors = <ui.Color>[], stops = <double>[];
    if (kind > 3) throw FormatException('unknown gradient $kind');
    for (var count = reader.i32(); count > 0; count--) {
      stops.add(reader.f32().clamp(stops.lastOrNull ?? 0.0, 1.0));
      colors.add(ui.Color(reader.u32()));
    }
    // Flutter wants two colours at least.
    while (colors.length < 2) {
      colors.add(colors.firstOrNull ?? const ui.Color(0xFF000000));
      stops.add(1);
    }
    return WirePaint._ofGradient(kind, numbers, colors, stops);
  }

  static WirePaint? read(WireReader reader) => switch (reader.u8()) {
    0 => null,
    1 => WirePaint._(ui.Color(reader.u32())),
    2 => WirePaint._readGradient(reader),
    final kind => throw FormatException('unknown paint $kind'),
  };

  final ui.Color color;
  bool get isVisible => _gradient >= 0 || color.a > 0;

  /// 0 linear, 1 radial, 2 angular, 3 elliptical, -1 for a colour.
  final int _gradient;
  final List<double> _numbers, _stops;
  final List<ui.Color> _colors;

  void applyTo(ui.Paint paint, ui.Size size) {
    if (_gradient >= 0) {
      paint.shader = _shader(size);
    } else {
      paint.color = color;
    }
  }

  ui.Shader _shader(ui.Size size) {
    final [x, y, a, b] = _numbers;
    final center = ui.Offset(x * size.width, y * size.height);
    switch (_gradient) {
      case 0:
        return ui.Gradient.linear(center, ui.Offset(a * size.width, b * size.height), _colors, _stops);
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
  WireShape.read(WireReader reader)
    : path = readPath(reader),
      pathSize = ui.Size(reader.f32(), reader.f32()),
      fill = WirePaint.read(reader),
      stroke = WirePaint.read(reader),
      lineWidth = reader.f32(),
      cap = ui.StrokeCap.values[reader.u8()],
      join = ui.StrokeJoin.values[reader.u8()],
      miterLimit = reader.f32(),
      dashPhase = reader.f32(),
      dashes = List.generate(reader.i32(), (_) => reader.f32());

  final ui.Path path;

  /// The size that the path was made for. During an animation the node can have another one.
  final ui.Size pathSize;
  final WirePaint? fill, stroke;
  final double lineWidth, miterLimit, dashPhase;
  final ui.StrokeCap cap;
  final ui.StrokeJoin join;
  final List<double> dashes;

  ui.Path _pathIn(ui.Size size) => pathSize.width > 0 && pathSize.height > 0 && pathSize != size
      ? path.transform(WirePaint._moved(ui.Offset.zero, size.width / pathSize.width, size.height / pathSize.height))
      : path;

  bool isFilledAt(ui.Offset position, ui.Size size) => fill?.isVisible == true && _pathIn(size).contains(position);

  void paint(ui.Canvas canvas, ui.Size size) {
    final path = _pathIn(size);
    if (fill case final fill?) {
      final paint = ui.Paint();
      fill.applyTo(paint, size);
      canvas.drawPath(path, paint);
    }
    // Flutter draws a line of the width 0 one pixel wide, SwiftUI not at all.
    if (stroke case final stroke? when lineWidth > 0) {
      final paint = ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = lineWidth
        ..strokeCap = cap
        ..strokeJoin = join
        ..strokeMiterLimit = miterLimit;
      stroke.applyTo(paint, size);
      canvas.drawPath(dashed(path, dashes, dashPhase), paint);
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
