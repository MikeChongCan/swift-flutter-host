import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/widgets.dart' show Matrix4;

import 'draw_effects.dart';
import 'image_paint.dart';
import 'layer_bounds.dart';
import 'mesh.dart';
import 'shader.dart';
import 'text.dart';

/// A path from Swift, in the coordinates of its node.
class WirePath {
  WirePath._(this._commands, this._oval, {bool fromWire = false}) : _fromWire = fromWire;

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
    return WirePath._(path, oval, fromWire: true);
  }

  final ui.Path _commands;
  final ui.Rect? _oval;
  final bool _fromWire;
  (ui.Size, ui.Size, WirePath)? _scaled;

  set fillType(ui.PathFillType value) {
    path.fillType = value;
    _commands.fillType = value;
    _scaled = null;
  }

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
    // Moving a row usually preserves the snapped size of its outline.
    // Keep just that scale. A path supplied by Dart can change in place.
    final last = _scaled;
    if (last != null && last.$1 == original && last.$2 == size) return last.$3;
    final x = size.width / original.width, y = size.height / original.height;
    final oval = _oval;
    final result = WirePath._(
      _commands.transform(WirePaint._moved(ui.Offset.zero, x, y))..fillType = _commands.fillType,
      oval == null ? null : ui.Rect.fromLTRB(oval.left * x, oval.top * y, oval.right * x, oval.bottom * y),
    );
    if (_fromWire) _scaled = (original, size, result);
    return result;
  }

  void draw(ui.Canvas canvas, ui.Paint paint) {
    final oval = _oval;
    if (oval == null || !paint.isAntiAlias) {
      canvas.drawPath(path, paint);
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
  WirePaint._(this.color) : _gradient = -1, _usesPathBounds = false, _numbers = const [], _colors = const [], _stops = const [],
    _mesh = null, _fragment = null, _image = null, _tile = ui.TileMode.clamp, _usesPoints = false;
  WirePaint._ofGradient(this._gradient, this._usesPathBounds, this._numbers, this._colors, this._stops, this._tile, this._usesPoints)
    : color = const ui.Color(0xFF000000), _mesh = null, _fragment = null, _image = null;
  WirePaint._ofMesh(this._mesh) : color = const ui.Color(0), _gradient = -1, _usesPathBounds = false, _fragment = null,
    _image = null, _numbers = const [], _colors = const [], _stops = const [], _tile = ui.TileMode.clamp, _usesPoints = false;
  WirePaint._ofFragment(this._fragment) : color = const ui.Color(0), _gradient = -1, _usesPathBounds = true, _mesh = null,
    _image = null, _numbers = const [], _colors = const [], _stops = const [], _tile = ui.TileMode.clamp, _usesPoints = false;
  WirePaint._ofImage(this._image) : color = const ui.Color(0), _gradient = -1, _usesPathBounds = true, _mesh = null, _fragment = null,
    _numbers = const [], _colors = const [], _stops = const [], _tile = ui.TileMode.clamp, _usesPoints = false;

  factory WirePaint._readGradient(WireReader reader) {
    final kind = reader.u8(), numbers = List.generate(4, (_) => reader.f32()), colors = <ui.Color>[], stops = <double>[];
    if (kind > 63) throw FormatException('unknown gradient $kind');
    final tile = switch (kind >> 3 & 3) {
      0 => ui.TileMode.clamp,
      1 => ui.TileMode.repeated,
      2 => ui.TileMode.mirror,
      _ => throw FormatException('unknown gradient $kind'),
    };
    for (var count = reader.i32(); count > 0; count--) {
      stops.add(reader.f32().clamp(stops.lastOrNull ?? 0.0, 1.0));
      colors.add(ui.Color(reader.u32()));
    }
    if (colors.length < 2) return WirePaint._(colors.firstOrNull ?? const ui.Color(0));
    return WirePaint._ofGradient(kind & 3, kind & 4 != 0, numbers, colors, stops, tile, kind & 32 != 0);
  }

  static WirePaint? read(WireReader reader, ShaderPrograms programs, WireImagePaint Function(WireReader) readImagePaint) => switch (reader.u8()) {
    0 => null,
    1 => WirePaint._(ui.Color(reader.u32())),
    2 => WirePaint._readGradient(reader),
    3 => WirePaint._ofMesh(WireMesh.read(reader)),
    4 => WirePaint._ofFragment(WireShader.read(reader, programs)),
    5 => WirePaint._ofImage(readImagePaint(reader)),
    final kind => throw FormatException('unknown paint $kind'),
  };

  final ui.Color color;
  ui.Color? get solidColor => _gradient < 0 && _mesh == null && _fragment == null && _image == null ? color : null;
  bool get isVisible => _gradient >= 0 || _mesh != null || _fragment != null || (_image?.opacity ?? 0) > 0 || color.a > 0;

  /// 0 linear, 1 radial, 2 angular, 3 elliptical, -1 for a colour.
  final int _gradient;
  final bool _usesPathBounds;
  final bool _usesPoints;
  final List<double> _numbers, _stops;
  final List<ui.Color> _colors;
  final WireMesh? _mesh;
  final WireShader? _fragment;
  final WireImagePaint? _image;
  final ui.TileMode _tile;

  ui.Image? get paintedImage => _image?.image;
  ui.Image? get retainedCrop => _image?.retainedCrop;

  void dispose() => _image?.dispose();

  bool applyTo(ui.Paint paint, ui.Size size, {double opacity = 1, ui.Rect? pathBounds}) {
    if (_fragment case final fragment?) return fragment.applyPaint(paint, pathBounds ?? (ui.Offset.zero & size), opacity);
    if (_image case final image?) return image.applyTo(paint, pathBounds?.topLeft ?? ui.Offset.zero, opacity);
    if (_gradient >= 0) {
      paint.shader = _usesPoints ? _shader(const ui.Size(1, 1), ui.Offset.zero) :
          _shader(pathBounds?.size ?? size, pathBounds?.topLeft ?? ui.Offset.zero);
      if (opacity < 1) paint.color = ui.Color.fromRGBO(0, 0, 0, opacity);
    } else {
      paint.color = opacity < 1 ? color.withValues(alpha: color.a * opacity) : color;
    }
    return true;
  }

  bool paintMasked(ui.Canvas canvas, ui.Rect bounds, double margin, void Function() mask) {
    final paint = ui.Paint();
    if (_mesh == null && !applyTo(paint, bounds.size, pathBounds: bounds)) return _image != null;
    final area = bounds.inflate(margin);
    canvas
      ..save()
      ..clipRect(area, doAntiAlias: false)
      ..saveLayer(area, ui.Paint());
    if (_mesh case final mesh?) {
      mesh.paint(canvas, bounds, area);
    } else {
      canvas.drawRect(area, paint);
      _releaseImageShader(paint);
    }
    canvas.saveLayer(area, ui.Paint()..blendMode = ui.BlendMode.dstIn);
    mask();
    canvas..restore()..restore()..restore();
    return true;
  }

  void _releaseImageShader(ui.Paint paint) {
    if (_image == null) return;
    final shader = paint.shader;
    paint.shader = null;
    shader?.dispose();
  }

  ui.Shader _shader(ui.Size size, ui.Offset origin) {
    final [x, y, a, b] = _numbers;
    final center = origin + ui.Offset(x * size.width, y * size.height);
    switch (_gradient) {
      case 0:
        return ui.Gradient.linear(center, origin + ui.Offset(a * size.width, b * size.height), _colors, _stops, _tile);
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
    if (_tile != ui.TileMode.clamp && inner < outer) {
      if (inner == 0) return ui.Gradient.radial(center, outer, colors, stops, _tile, matrix);
      // A tiled radial gradient needs a period of outer - inner, rather than
      // the entire radius. The two-point gradient gives it that period.
      final focal = center == ui.Offset.zero ? const ui.Offset(1, 1) : center;
      final transform = center == ui.Offset.zero ? _moved(-focal, 1, 1) : matrix;
      return ui.Gradient.radial(focal, outer, colors, stops, _tile, transform, focal, inner);
    }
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
  WireShape.readCanvas(WireReader reader, this._programs, WireImagePaint Function(WireReader) readImagePaint, {required bool isStroke})
    : _isCanvas = true,
      _outline = WirePath.read(reader),
      pathSize = ui.Size.zero,
      fill = isStroke ? null : WirePaint.read(reader, _programs, readImagePaint),
      stroke = isStroke ? WirePaint.read(reader, _programs, readImagePaint) : null,
      lineWidth = isStroke ? reader.f32() : 0,
      _capFlags = isStroke ? reader.u8() : 0,
      join = isStroke ? ui.StrokeJoin.values[reader.u8()] : ui.StrokeJoin.miter,
      miterLimit = isStroke ? reader.f32() : 10,
      dashPhase = isStroke ? reader.f32() : 0,
      dashes = isStroke ? List.generate(reader.i32(), (_) => reader.f32()) : const [] {
    final fillFlags = isStroke ? 0 : reader.u8();
    antialiased = _capFlags & 0x80 == 0 && fillFlags & 2 == 0;
    if (fillFlags & 1 != 0) _setEvenOdd();
    if (_needsCoverageFilter) _programs.request(ShaderPrograms.binaryCoverage);
  }

  WireShape.read(WireReader reader, this._programs, WireImagePaint Function(WireReader) readImagePaint)
    : _isCanvas = false,
      _outline = WirePath.read(reader),
      pathSize = ui.Size(reader.f32(), reader.f32()),
      fill = WirePaint.read(reader, _programs, readImagePaint),
      stroke = WirePaint.read(reader, _programs, readImagePaint),
      lineWidth = reader.f32(),
      _capFlags = reader.u8(),
      join = ui.StrokeJoin.values[reader.u8()],
      miterLimit = reader.f32(),
      dashPhase = reader.f32(),
      dashes = List.generate(reader.i32(), (_) => reader.f32()) {
    antialiased = _capFlags & 0x80 == 0;
    if (_capFlags & 0x40 != 0) _setEvenOdd();
    if (_needsCoverageFilter) _programs.request(ShaderPrograms.binaryCoverage);
  }

  void _setEvenOdd() {
    _outline.fillType = ui.PathFillType.evenOdd;
  }

  final WirePath _outline;
  final ShaderPrograms _programs;
  ui.Path get path => _outline.path;
  late final ui.Rect? _pathBounds = (fill ?? stroke)?._usesPathBounds == true ? path.getBounds() : null;
  bool get usesShader => _needsCoverageFilter || fill?._fragment != null || stroke?._fragment != null;
  bool get isSingleDraw => !usesShader && fill?._mesh == null && stroke?._mesh == null &&
      (fill == null || stroke == null || lineWidth <= 0);
  bool get _needsCoverageFilter => !antialiased && ui.ImageFilter.isShaderFilterSupported;
  final bool _isCanvas;

  /// The size that the path was made for. During an animation the node can have another one.
  final ui.Size pathSize;
  final WirePaint? fill, stroke;
  final double lineWidth, miterLimit, dashPhase;
  final int _capFlags;
  ui.StrokeCap get cap => ui.StrokeCap.values[_capFlags & 0x3f];
  late final bool antialiased;
  final ui.StrokeJoin join;
  final List<double> dashes;

  Iterable<ui.Image> get paintedImages sync* {
    if (fill?.paintedImage case final image?) yield image;
    if (stroke?.paintedImage case final image?) yield image;
  }

  Iterable<ui.Image> get retainedCrops sync* {
    if (fill?.retainedCrop case final image?) yield image;
    if (stroke?.retainedCrop case final image?) yield image;
  }

  void dispose() {
    fill?.dispose();
    stroke?.dispose();
  }

  WirePath outlineAt(ui.Size size) => _outline.inSize(pathSize, size);

  ui.Rect paintBounds(ui.Size size) {
    final bounds = outlineAt(size).path.getBounds();
    if (stroke == null || lineWidth <= 0) return bounds;
    final limit = join == ui.StrokeJoin.miter ? miterLimit : 1.0;
    final end = cap == ui.StrokeCap.square ? math.sqrt2 : 1.0;
    return bounds.inflate(lineWidth * math.max(limit, end) / 2);
  }

  bool isFilledAt(ui.Offset position, ui.Size size) => fill?.isVisible == true && outlineAt(size).path.contains(position);

  ui.Color? solidFillAt(ui.Offset position, ui.Size size) =>
      fill?.solidColor != null && isFilledAt(position, size) ? fill!.solidColor : null;

  void paintWithInnerShadow(ui.Canvas canvas, ui.Size size, DropShadow shadow, {double pixelRatio = 1}) {
    if (shadow.color.a == 0) {
      paint(canvas, size, pixelRatio: pixelRatio);
      return;
    }
    void source() => paint(canvas, size, pixelRatio: pixelRatio);
    final bounds = paintBounds(size);
    paintLayer(canvas, layerArea(canvas, size, bounds), ui.Paint(), () {
      source();
      shadow.paint(canvas, bounds, source, inverted: true, blend: ui.BlendMode.srcATop);
    });
  }

  void paint(ui.Canvas canvas, ui.Size size, {
    DropShadow? shadow, double opacity = 1, ui.BlendMode blend = ui.BlendMode.srcOver, double pixelRatio = 1,
  }) {
    final outline = _outline.inSize(pathSize, size);
    final paintBounds = identical(outline, _outline) || _pathBounds == null ? _pathBounds : outline.path.getBounds();
    final coverage = _needsCoverageFilter ? _programs.coverageFilter : null;

    void draw(WirePaint source, ui.Paint paint, [ui.Path? dashedPath]) {
      final mesh = source._mesh;
      if (mesh == null && !source.applyTo(paint, size, opacity: shadow == null ? opacity : 1, pathBounds: paintBounds)) return;
      try {
        final path = dashedPath ?? outline.path;
        if (coverage != null && _paintBinaryCoverage(canvas, path, paint, mesh, size, coverage, shadow, opacity, pixelRatio)) return;
        if (mesh != null) {
          _paintMesh(canvas, mesh, path, size, paint, shadow, opacity);
        } else {
          shadow?.apply(paint, opacity);
          if (dashedPath == null) {
            outline.draw(canvas, paint);
          } else {
            canvas.drawPath(path, paint);
          }
        }
      } finally {
        source._releaseImageShader(paint);
      }
    }

    if (fill case final fill?) {
      draw(fill, ui.Paint()..blendMode = blend..isAntiAlias = antialiased);
    }
    // Flutter draws a line of the width 0 one pixel wide, SwiftUI not at all.
    if (stroke case final stroke? when lineWidth > 0) {
      final paint = ui.Paint()
        ..blendMode = blend
        ..isAntiAlias = antialiased
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = lineWidth
        ..strokeCap = cap
        ..strokeJoin = join
        ..strokeMiterLimit = miterLimit;
      draw(stroke, paint, dashes.isEmpty ? null : dashed(outline._commands, dashes, dashPhase));
    }
  }

  // Impeller resolves fractional path coverage even with isAntiAlias off. Use
  // the opaque path as a separate mask so thresholding preserves paint alpha.
  bool _paintBinaryCoverage(ui.Canvas canvas, ui.Path path, ui.Paint paint, WireMesh? mesh, ui.Size size,
      ui.ImageFilter coverage, DropShadow? shadow, double opacity, double pixelRatio) {
    final isStroke = paint.style == ui.PaintingStyle.stroke;
    final padding = isStroke ? lineWidth * math.max(1, miterLimit) / 2 : 0.0;
    final area = path.getBounds().inflate(padding + 2);
    final visible = shadow == null ? area : area.inflate(3 * shadow.radius);
    final target = MatrixUtils.transformRect(Matrix4.fromFloat64List(canvas.getTransform()), visible)
        .intersect(canvas.getDestinationClipBounds());
    if (target.isEmpty) return true;
    if (!PlusDarkerSurface.canCapture(target.size, pixelRatio)) {
      _programs.report('antialiased(false): path exceeds the coverage capture size limit');
      return false;
    }
    final restore = (shadow?.layerPaint ?? ui.Paint())..blendMode = paint.blendMode;
    if (mesh != null || shadow != null) restore.color = ui.Color.fromRGBO(0, 0, 0, opacity);
    final mask = ui.Paint()
      ..style = paint.style
      ..strokeWidth = paint.strokeWidth
      ..strokeCap = paint.strokeCap
      ..strokeJoin = paint.strokeJoin
      ..strokeMiterLimit = paint.strokeMiterLimit;
    canvas
      ..save()
      ..clipRect(visible, doAntiAlias: false)
      ..saveLayer(visible, restore);
    if (mesh == null) {
      canvas.drawRect(area, paint..style = ui.PaintingStyle.fill..blendMode = ui.BlendMode.srcOver);
    } else {
      mesh.paint(canvas, _isCanvas ? this.path.getBounds() : ui.Offset.zero & size, area);
    }
    ShaderPrograms.maskCoverage(canvas, area, coverage, path, mask);
    canvas..restore()..restore();
    return true;
  }

  void _paintMesh(ui.Canvas canvas, WireMesh mesh, ui.Path path, ui.Size size, ui.Paint paint, DropShadow? shadow, double opacity) {
    final isStroke = paint.style == ui.PaintingStyle.stroke;
    final bounds = _isCanvas ? this.path.getBounds() : ui.Offset.zero & size;
    final area = isStroke ? path.getBounds().inflate(lineWidth * math.max(1, miterLimit) / 2) : path.getBounds();
    canvas.save();
    if (shadow != null) {
      final cast = area.inflate(3 * shadow.radius);
      canvas
        ..clipRect(cast, doAntiAlias: false)
        ..saveLayer(cast, shadow.layerPaint..color = ui.Color.fromRGBO(0, 0, 0, opacity))
        ..save();
    }
    canvas.clipRect(area, doAntiAlias: false);
    if (!isStroke) canvas.clipPath(path, doAntiAlias: antialiased);
    final restore = ui.Paint()
      ..blendMode = paint.blendMode
      ..color = ui.Color.fromRGBO(0, 0, 0, shadow == null ? opacity : 1);
    canvas.saveLayer(area, restore);
    mesh.paint(canvas, bounds, area);
    if (isStroke) {
      canvas.saveLayer(area, ui.Paint()..blendMode = ui.BlendMode.dstIn);
      canvas.drawPath(path, paint..blendMode = ui.BlendMode.srcOver);
      canvas.restore();
    }
    canvas.restore();
    canvas.restore();
    if (shadow != null) canvas..restore()..restore();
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
