import 'dart:ui' as ui;

import 'text.dart';

// Fitted to the alpha step response at two radii.
double blurSigma(double radius) => radius * .935;

class DropShadow {
  DropShadow.read(WireReader reader)
    : color = ui.Color(reader.u32()),
      radius = reader.f32(),
      offset = ui.Offset(reader.f32(), reader.f32());

  final ui.Color color;
  final double radius;
  final ui.Offset offset;

  void apply(ui.Paint paint, double opacity) {
    paint.colorFilter = ui.ColorFilter.mode(color.withValues(alpha: color.a * opacity), ui.BlendMode.srcIn);
    if (radius > 0) paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, radius);
  }

  ui.Paint get layerPaint {
    final paint = ui.Paint()..colorFilter = ui.ColorFilter.mode(color, ui.BlendMode.srcIn);
    if (radius > 0) paint.imageFilter = ui.ImageFilter.blur(sigmaX: radius, sigmaY: radius, tileMode: ui.TileMode.decal);
    return paint;
  }
}
