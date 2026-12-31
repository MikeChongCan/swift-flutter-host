part of 'image.dart';

/// A transition is scoped to a symbol's drawing. Its siblings, the label’s
/// text, accessibility bounds and the surrounding button stay in place.
class SymbolFrame {
  const SymbolFrame(this.motion, this.grouping, this.visibility);
  final int motion, grouping;
  final double visibility;
  bool get draw => motion == 3;

  SymbolFrame layer(int index, int count) {
    if (grouping == 0 || count <= 1) return this;
    // Overlap adjacent groups for byLayer. Individually draws one at a time.
    final step = grouping == 2 ? 1.0 : 0.4;
    final value = visibility * (1 + step * (count - 1)) - step * index;
    return SymbolFrame(motion, grouping, value.clamp(0.0, 1.0).toDouble());
  }

  void appear(ui.Canvas canvas, ui.Rect bounds, void Function() paint) {
    if (visibility <= 0) return;
    if (visibility >= 1) return paint();
    final scale = 1 + (motion == 2 ? 0.5 : -0.8) * (1 - visibility);
    final area = bounds.inflate(bounds.longestSide);
    canvas
      ..save()
      ..clipRect(area, doAntiAlias: false)
      ..saveLayer(area, ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, visibility))
      ..translate(bounds.center.dx, bounds.center.dy)
      ..scale(scale)
      ..translate(-bounds.center.dx, -bounds.center.dy);
    paint();
    canvas..restore()..restore();
  }
}

/// A Material glyph mask or a small set of independently paintable shapes.
class _SymbolPaint {
  _SymbolPaint.read(WireReader reader)
    : recipe = reader.u8(),
      flags = reader.u8(),
      variant = reader.u8(),
      value = reader.f32().clamp(0.0, 1.0).toDouble(),
      primary = ui.Color(reader.u32()),
      secondary = ui.Color(reader.u32()),
      mark = reader.string();

  final int recipe, flags, variant;
  final double value;
  final ui.Color primary, secondary;
  final String mark;
  bool get _gradient => flags & 1 != 0;
  bool get _draw => flags & 2 != 0;
  bool get _filled => flags & 4 != 0;
  ({ui.Paragraph paragraph, ui.Offset offset})? _mark;

  void paint(ui.Canvas canvas, ui.Rect bounds, int weight, SymbolFrame? transition) {
    if (bounds.isEmpty || !bounds.isFinite) return;
    final first = _paint(primary, bounds);
    final second = _paint(secondary, bounds);
    final dormant = _paint(secondary.withValues(alpha: secondary.a * 0.23), bounds);
    final unit = bounds.shortestSide;
    final stroke = unit * (0.045 + weight.clamp(100, 700) / 12000);
    ui.Offset point(double x, double y) => ui.Offset(bounds.left + bounds.width * x, bounds.top + bounds.height * y);
    void layer(int index, int count, void Function(double amount) paint) {
      final current = transition?.layer(index, count);
      if (current == null || current.visibility >= 1) {
        paint(1);
      } else if (current.draw) {
        if (current.visibility > 0) paint(current.visibility);
      } else {
        current.appear(canvas, bounds, () => paint(1));
      }
    }

    void outline(ui.Path path, ui.Paint paint, double amount) {
      if (amount >= 1) return canvas.drawPath(path, paint);
      for (final metric in path.computeMetrics()) {
        canvas.drawPath(metric.extractPath(0, metric.length * amount), paint);
      }
    }

    switch (recipe) {
      case 1:
      case 2:
        layer(0, 2, (amount) {
          if (!_filled) {
            second
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = stroke;
          }
          final rim = _filled ? bounds : bounds.deflate(stroke / 2);
          final path = ui.Path();
          if (recipe == 1) {
            path.addOval(rim);
          } else {
            path.addRRect(ui.RRect.fromRectAndRadius(rim, ui.Radius.circular(unit * 0.19)));
          }
          if (_filled && amount < 1) {
            canvas
              ..save()
              ..clipPath(ui.Path()
                ..moveTo(bounds.center.dx, bounds.center.dy)
                ..arcTo(bounds.inflate(bounds.longestSide), -math.pi / 2, math.pi * 2 * amount, false)
                ..close())
              ..drawPath(path, second)
              ..restore();
          } else {
            outline(path, second, amount);
          }
        });
        layer(1, 2, (amount) {
          if (amount < 1) {
            canvas
              ..save()
              ..clipRect(ui.Rect.fromLTWH(bounds.left, bounds.top, bounds.width * amount, bounds.height));
          }
          _drawMark(canvas, bounds, weight);
          if (amount < 1) canvas.restore();
        });
      case 3:
        layer(0, 4, (amount) => canvas.drawCircle(point(0.5, 0.90), unit * 0.08 * amount, first));
        _arcs(canvas, second, dormant, point(0.5, 0.92), bounds.width * 0.64, bounds.height * 0.86, stroke, 3, -3 * math.pi / 4, math.pi / 2, layer);
      case 4:
        final body = ui.Rect.fromPoints(point(0, 0.05), point(0.93, 0.95));
        final radius = ui.Radius.circular(unit * 0.19);
        final count = _draw ? 2 : 5;
        layer(0, count, (amount) {
          final rim = ui.Path()..addRRect(ui.RRect.fromRectAndRadius(body.deflate(stroke / 2), radius));
          outline(rim, first
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = stroke, amount);
          final terminal = ui.Rect.fromPoints(point(0.95, 0.34), point(1, 0.34 + 0.32 * amount));
          canvas.drawRRect(ui.RRect.fromRectAndRadius(terminal, radius), first..style = ui.PaintingStyle.fill);
        });
        final capacity = body.deflate(stroke * 1.5);
        if (capacity.isEmpty) break;
        if (_draw) {
          if (value > 0) {
            layer(1, count, (amount) {
              final level = ui.Rect.fromLTWH(capacity.left, capacity.top, capacity.width * value * amount, capacity.height);
              canvas.drawRRect(ui.RRect.fromRectAndRadius(level, radius), second);
            });
          }
        } else {
          final spacing = stroke * 0.38;
          final width = (capacity.width - 3 * spacing) / 4;
          if (width <= 0) break;
          for (var index = 0; index < 4; index++) {
            layer(index + 1, count, (amount) {
              final level = ui.Rect.fromLTWH(capacity.left + index * (width + spacing), capacity.top, width * amount, capacity.height);
              canvas.drawRRect(ui.RRect.fromRectAndRadius(level, ui.Radius.circular(spacing)), value * 4 >= index + 1 ? second : dormant);
            });
          }
        }
      case 5:
        layer(0, variant + 1, (amount) {
          final cone = ui.Path()
            ..moveTo(point(0.02, 0.33).dx, point(0.02, 0.33).dy)
            ..lineTo(point(0.18, 0.33).dx, point(0.18, 0.33).dy)
            ..lineTo(point(0.43, 0.05).dx, point(0.43, 0.05).dy)
            ..lineTo(point(0.43, 0.95).dx, point(0.43, 0.95).dy)
            ..lineTo(point(0.18, 0.67).dx, point(0.18, 0.67).dy)
            ..lineTo(point(0.02, 0.67).dx, point(0.02, 0.67).dy)
            ..close();
          if (amount < 1) {
            canvas
              ..save()
              ..clipRect(ui.Rect.fromLTWH(bounds.left, bounds.top, bounds.width * 0.43 * amount, bounds.height));
          }
          canvas.drawPath(cone, first);
          if (amount < 1) canvas.restore();
        });
        _arcs(canvas, second, dormant, point(0.43, 0.5), bounds.width * 0.52, bounds.height * 0.56, stroke, variant, -math.pi / 4, math.pi / 2, layer);
      case 6:
        first
          ..style = ui.PaintingStyle.stroke
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round
          ..strokeWidth = stroke * 1.3;
        final strokes = switch (mark) {
          'check' => [[point(.06, .52), point(.35, .91), point(.94, .09)]],
          'close' => [[point(.08, .08), point(.92, .92)], [point(.92, .08), point(.08, .92)]],
          'add' => [[point(.06, .5), point(.94, .5)], [point(.5, .06), point(.5, .94)]],
          _ => [[point(.06, .5), point(.94, .5)]],
        };
        for (final (index, points) in strokes.indexed) {
          layer(index, strokes.length, (amount) => outline(ui.Path()..addPolygon(points, false), first, amount));
        }
    }
    first.shader?.dispose();
    second.shader?.dispose();
    dormant.shader?.dispose();
  }

  ui.Paint _paint(ui.Color color, ui.Rect bounds) => ui.Paint()
    ..color = _gradient ? const ui.Color(0xffffffff) : color
    ..shader = _gradient ? _symbolGradient(bounds, color) : null;

  void _arcs(ui.Canvas canvas, ui.Paint active, ui.Paint dormant, ui.Offset center, double width, double height,
      double stroke, int count, double start, double sweep,
      void Function(int, int, void Function(double)) layer) {
    for (final paint in [active, dormant]) {
      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = ui.StrokeCap.round;
    }
    for (var index = 0; index < count; index++) {
      final fraction = (index + 1) / count;
      final oval = ui.Rect.fromCenter(center: center, width: width * fraction * 2, height: height * fraction * 2);
      final amount = (value * count - index).clamp(0.0, 1.0).toDouble();
      layer(index + 1, count + 1, (progress) {
        if (_draw) {
          if (amount > 0) canvas.drawArc(oval, start, sweep * amount * progress, false, active);
        } else {
          canvas.drawArc(oval, start, sweep * progress, false, amount == 1 ? active : dormant);
        }
      });
    }
  }

  void _drawMark(ui.Canvas canvas, ui.Rect bounds, int weight) {
    final row = materialBounds[mark];
    if (row == null) return;
    final nearest = (weight ~/ 100).clamp(1, 7) - 1;
    final index = nearest * 4;
    double edge(int offset) => (row.codeUnitAt(index + offset) - materialBias).toDouble();
    final markInk = ui.Rect.fromLTRB(edge(0), -edge(3), edge(2), -edge(1));
    final unit = bounds.shortestSide * 0.53 / markInk.longestSide;
    final fit = _mark ??= _layoutMark(markInk, unit, weight);
    if (_gradient) canvas..save()..clipRect(bounds, doAntiAlias: false)..saveLayer(bounds, ui.Paint());
    canvas.drawParagraph(fit.paragraph, bounds.center + fit.offset);
    if (_gradient) {
      final shader = _symbolGradient(bounds, primary.withValues(alpha: 1));
      canvas.drawRect(bounds, ui.Paint()..shader = shader..blendMode = ui.BlendMode.srcIn);
      canvas..restore()..restore();
      shader.dispose();
    }
  }

  ({ui.Paragraph paragraph, ui.Offset offset}) _layoutMark(ui.Rect ink, double unit, int weight) {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(textDirection: ui.TextDirection.ltr, maxLines: 1))
      ..pushStyle(ui.TextStyle(
        color: primary,
        fontSize: materialEm * unit,
        height: 1,
        leadingDistribution: ui.TextLeadingDistribution.even,
        fontFamily: WireSymbol.fontFamily,
        fontVariations: [ui.FontVariation('FILL', 0), ui.FontVariation('wght', weight.clamp(100, 700).toDouble())],
      ))
      ..addText(mark);
    final paragraph = builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
    return (paragraph: paragraph, offset: -ink.center * unit - ui.Offset(0, paragraph.alphabeticBaseline));
  }

  void dispose() {
    _mark?.paragraph.dispose();
    _mark = null;
  }
}

ui.Shader _symbolGradient(ui.Rect bounds, ui.Color color) {
  final white = ui.Color.from(alpha: color.a, red: 1, green: 1, blue: 1);
  final black = ui.Color.from(alpha: color.a, red: 0, green: 0, blue: 0);
  return ui.Gradient.linear(bounds.topCenter, bounds.bottomCenter, [ui.Color.lerp(color, white, 0.30)!, ui.Color.lerp(color, black, 0.24)!]);
}
