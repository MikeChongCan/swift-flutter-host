import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'text.dart';

typedef _Vertex = ({ui.Offset point, ui.Offset left, ui.Offset top, ui.Offset right, ui.Offset bottom, Float32x4 color});

/// Cubic boundary curves define a Coons patch between each set of four points.
/// Tessellate in unit coordinates once, so resizing only changes the transform.
class WireMesh {
  WireMesh.read(WireReader reader) {
    final width = reader.i32(), height = reader.i32(), flags = reader.u8();
    final smooth = flags & 1 != 0, perceptual = flags & 2 != 0;
    background = ui.Color(reader.u32());
    ui.Offset point() => ui.Offset(reader.f32(), reader.f32());
    Float32x4 color() {
      if (perceptual) {
        final l = reader.f32(), a = reader.f32(), b = reader.f32(), alpha = reader.f32();
        return Float32x4(l * alpha, a * alpha, b * alpha, alpha);
      }
      final color = ui.Color(reader.u32());
      return Float32x4(color.r * color.a, color.g * color.a, color.b * color.a, color.a);
    }

    final points = List<_Vertex>.generate(width * height, (_) => (
      point: point(), left: point(), top: point(), right: point(), bottom: point(), color: color(),
    ));
    // A dense grid already splits the surface into small patches.
    final steps = (72 ~/ math.max(width, height)).clamp(4, 24);
    final row = steps + 1;
    final indices = Uint16List(steps * steps * 6);
    var next = 0;
    for (var y = 0; y < steps; y++) {
      for (var x = 0; x < steps; x++) {
        final at = y * row + x;
        for (final index in [at, at + 1, at + row + 1, at, at + row + 1, at + row]) {
          indices[next++] = index;
        }
      }
    }

    _Vertex vertex(int x, int y) => points[y * width + x];
    Float32x4 horizontalColor(int x, int y, double u) {
      final a = vertex(x, y).color, b = vertex(x + 1, y).color;
      if (!smooth) return _mixColor(a, b, u);
      final left = x == 0 ? a.scale(2) - b : vertex(x - 1, y).color;
      final right = x + 2 == width ? b.scale(2) - a : vertex(x + 2, y).color;
      return _spline(left, a, b, right, u);
    }

    final topEdge = <ui.Offset>[], rightEdge = <ui.Offset>[], bottomEdge = <ui.Offset>[], leftEdge = <ui.Offset>[];
    for (var y = 0; y < height - 1; y++) {
      for (var x = 0; x < width - 1; x++) {
        final tl = vertex(x, y), tr = vertex(x + 1, y), bl = vertex(x, y + 1), br = vertex(x + 1, y + 1);
        final horizontal = List.generate(row, (i) {
          final u = i / steps;
          final a = horizontalColor(x, y, u), b = horizontalColor(x, y + 1, u);
          return (
            straightTop: _mix(tl.point, tr.point, u), straightBottom: _mix(bl.point, br.point, u),
            top: _curve(tl.point, tl.right, tr.left, tr.point, u), bottom: _curve(bl.point, bl.right, br.left, br.point, u),
            a: a, b: b,
            above: !smooth || y == 0 ? a.scale(2) - b : horizontalColor(x, y - 1, u),
            below: !smooth || y + 2 == height ? b.scale(2) - a : horizontalColor(x, y + 2, u),
          );
        });
        final positions = Float32List(row * row * 2), colors = Int32List(row * row);
        var index = 0;
        for (var j = 0; j <= steps; j++) {
          final v = j / steps;
          final left = _curve(tl.point, tl.bottom, bl.top, bl.point, v);
          final right = _curve(tr.point, tr.bottom, br.top, br.point, v);
          for (var i = 0; i <= steps; i++) {
            final u = i / steps, h = horizontal[i];
            final point = _mix(h.top, h.bottom, v) + _mix(left, right, u) - _mix(h.straightTop, h.straightBottom, v);
            positions[2 * index] = point.dx;
            positions[2 * index + 1] = point.dy;
            colors[index++] = _argb(smooth ? _spline(h.above, h.a, h.b, h.below, v) : _mixColor(h.a, h.b, v), perceptual);
            if (y == 0 && j == 0 && i < steps) topEdge.add(point);
            if (x == width - 2 && i == steps && j < steps) rightEdge.add(point);
            if (y == height - 2 && j == steps && i > 0) bottomEdge.add(point);
            if (x == 0 && i == 0 && j > 0) leftEdge.add(point);
          }
        }
        _patches.add(ui.Vertices.raw(ui.VertexMode.triangles, positions, colors: colors, indices: indices));
      }
    }
    _boundary = ui.Path()..addPolygon([...topEdge, ...rightEdge, ...bottomEdge.reversed, ...leftEdge.reversed], true);
  }

  late final ui.Color background;
  late final ui.Path _boundary;
  final _patches = <ui.Vertices>[];

  void paint(ui.Canvas canvas, ui.Rect bounds, ui.Rect area) {
    if (bounds.isEmpty) return;
    canvas.save();
    canvas.translate(bounds.left, bounds.top);
    canvas.scale(bounds.width, bounds.height);
    if (background.a > 0) {
      final normalized = ui.Rect.fromLTRB(
        (area.left - bounds.left) / bounds.width, (area.top - bounds.top) / bounds.height,
        (area.right - bounds.left) / bounds.width, (area.bottom - bounds.top) / bounds.height,
      );
      final outside = ui.Path.combine(ui.PathOperation.difference, ui.Path()..addRect(normalized), _boundary);
      canvas.drawPath(outside, ui.Paint()..color = background..isAntiAlias = false);
    }
    final paint = ui.Paint();
    for (final patch in _patches) {
      canvas.drawVertices(patch, ui.BlendMode.dst, paint);
    }
    canvas.restore();
  }

  static ui.Offset _mix(ui.Offset a, ui.Offset b, double t) => a + (b - a) * t;

  static ui.Offset _curve(ui.Offset a, ui.Offset b, ui.Offset c, ui.Offset d, double t) {
    final s = 1 - t;
    return a * (s * s * s) + b * (3 * s * s * t) + c * (3 * s * t * t) + d * (t * t * t);
  }

  static Float32x4 _mixColor(Float32x4 a, Float32x4 b, double t) => a + (b - a).scale(t);

  static Float32x4 _spline(Float32x4 before, Float32x4 a, Float32x4 b, Float32x4 after, double t) {
    final s = 1 - t;
    return _mixColor(a, b, t * t * (3 - 2 * t)) + (b - before).scale(s * s * t / 2) - (after - a).scale(s * t * t / 2);
  }

  static int _argb(Float32x4 value, bool perceptual) {
    final alpha = value.w;
    if (alpha <= 0) return 0;
    var r = value.x / alpha, g = value.y / alpha, b = value.z / alpha;
    if (perceptual) {
      double cube(double x) => x * x * x;
      double gamma(double x) => x <= .0031308 ? 12.92 * x : 1.055 * math.pow(x, 1 / 2.4) - .055;
      final l = cube(r + .3963377774 * g + .2158037573 * b);
      final m = cube(r - .1055613458 * g - .0638541728 * b);
      final s = cube(r - .0894841775 * g - 1.2914855480 * b);
      r = gamma(4.0767416621 * l - 3.3077115913 * m + .2309699292 * s);
      g = gamma(-1.2684380046 * l + 2.6097574011 * m - .3413193965 * s);
      b = gamma(-.0041960863 * l - .7034186147 * m + 1.7076147010 * s);
    }
    int channel(double x) => (x.clamp(0.0, 1.0) * 255).round();
    return channel(alpha) << 24 | channel(r) << 16 | channel(g) << 8 | channel(b);
  }
}
