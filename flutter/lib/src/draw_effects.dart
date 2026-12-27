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

const drawBlendModes = [
  ui.BlendMode.srcOver, ui.BlendMode.multiply, ui.BlendMode.screen, ui.BlendMode.overlay,
  ui.BlendMode.darken, ui.BlendMode.lighten, ui.BlendMode.colorDodge, ui.BlendMode.colorBurn,
  ui.BlendMode.softLight, ui.BlendMode.hardLight, ui.BlendMode.difference, ui.BlendMode.exclusion,
  ui.BlendMode.hue, ui.BlendMode.saturation, ui.BlendMode.color, ui.BlendMode.luminosity,
  ui.BlendMode.srcATop, ui.BlendMode.dstOver, ui.BlendMode.dstOut, ui.BlendMode.plus,
];

enum LayerKind { blur, mask, maskSource, group, blend }

class SceneLayer {
  SceneLayer.read(int code, WireReader reader) : kind = LayerKind.values[code - 0x64] {
    if (kind == LayerKind.blur) {
      sigma = blurSigma(reader.f32());
      opaque = reader.flag();
    }
    if (kind == LayerKind.blend) blend = drawBlendModes[reader.u8()];
  }

  final LayerKind kind;
  double sigma = 0;
  bool opaque = false;
  ui.BlendMode blend = ui.BlendMode.srcOver;

  bool get active => switch (kind) {
    LayerKind.blur => sigma > 0,
    LayerKind.blend => blend != ui.BlendMode.srcOver,
    _ => true,
  };

  void begin(ui.Canvas canvas, ui.Size size, double opacity) {
    if (!active) return;
    final paint = ui.Paint()
      ..color = ui.Color.fromRGBO(0, 0, 0, opacity)
      ..blendMode = kind == LayerKind.maskSource ? ui.BlendMode.dstIn : blend;
    if (sigma > 0) {
      if (opaque) canvas.clipRect(ui.Offset.zero & size);
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: sigma, sigmaY: sigma, tileMode: opaque ? ui.TileMode.clamp : ui.TileMode.decal,
      );
    }
    canvas.saveLayer(null, paint);
  }
}
