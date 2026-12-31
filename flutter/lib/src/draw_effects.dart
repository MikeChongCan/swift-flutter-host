import 'dart:ui' as ui;

import 'layer_bounds.dart';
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

  void paint(ui.Canvas canvas, ui.Rect bounds, void Function() source, {bool inverted = false, ui.BlendMode blend = ui.BlendMode.srcOver}) {
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    final extent = bounds.inflate(radius * 3 + (inverted ? offset.distance : 0));
    final area = layerArea(canvas, bounds.size, extent);
    if (area.isEmpty) {
      canvas.restore();
      return;
    }
    canvas
      ..clipRect(area, doAntiAlias: false)
      ..saveLayer(area, layerPaint..blendMode = blend);
    if (inverted) {
      canvas.drawRect(extent, ui.Paint()..color = const ui.Color(0xffffffff));
      canvas.saveLayer(extent.intersect(canvas.getLocalClipBounds()), ui.Paint()..blendMode = ui.BlendMode.dstOut);
      source();
      canvas.restore();
    } else {
      source();
    }
    canvas.restore();
    canvas.restore();
  }
}

const drawBlendModes = [
  ui.BlendMode.srcOver, ui.BlendMode.multiply, ui.BlendMode.screen, ui.BlendMode.overlay,
  ui.BlendMode.darken, ui.BlendMode.lighten, ui.BlendMode.colorDodge, ui.BlendMode.colorBurn,
  ui.BlendMode.softLight, ui.BlendMode.hardLight, ui.BlendMode.difference, ui.BlendMode.exclusion,
  ui.BlendMode.hue, ui.BlendMode.saturation, ui.BlendMode.color, ui.BlendMode.luminosity,
  ui.BlendMode.srcATop, ui.BlendMode.dstOver, ui.BlendMode.dstOut, ui.BlendMode.plus,
];

const plusDarkerBlendCode = 20;

/// A destination owned by the scene or Canvas. A Dart canvas has no API for
/// custom blending with its current destination. Capture only when the caller
/// uses plusDarker, and let the runtime shader sample both premultiplied inputs.
class PlusDarkerSurface {
  PlusDarkerSurface(this.program, this.size, this.scale) {
    _open();
  }

  final ui.FragmentProgram program;
  final ui.Size size;
  final double scale;
  late final int _width = (size.width * scale).ceil(), _height = (size.height * scale).ceil();
  late ui.PictureRecorder _recorder;
  late ui.Canvas canvas;

  void _open() {
    _recorder = ui.PictureRecorder();
    canvas = ui.Canvas(_recorder)..scale(scale);
  }

  ui.Image _snapshot() {
    final picture = _recorder.endRecording();
    final image = picture.toImageSync(_width, _height);
    picture.dispose();
    return image;
  }

  void composite(void Function(ui.Canvas) paintSource) {
    final backdrop = _snapshot();
    _open();
    paintSource(canvas);
    final source = _snapshot();
    _open();
    final shader = program.fragmentShader()
      ..setFloat(0, _width / scale)
      ..setFloat(1, _height / scale)
      ..setImageSampler(0, backdrop)
      ..setImageSampler(1, source);
    canvas.drawRect(ui.Rect.fromLTWH(0, 0, _width / scale, _height / scale), ui.Paint()..shader = shader);
    shader.dispose();
    source.dispose();
    backdrop.dispose();
  }

  void paint(ui.Canvas target) {
    final picture = _recorder.endRecording();
    target.save();
    target.clipRect(ui.Offset.zero & size);
    target.scale(1 / scale);
    target.drawPicture(picture);
    target.restore();
    picture.dispose();
  }

  static bool canCapture(ui.Size size, double scale) => !size.isEmpty && size.isFinite && scale.isFinite && scale > 0 &&
      size.width * scale <= 4096 && size.height * scale <= 4096;
}

enum LayerKind { blur, mask, maskSource, group, blend }

class SceneLayer {
  SceneLayer.read(int code, WireReader reader) : kind = LayerKind.values[code - 0x64] {
    if (kind == LayerKind.blur) {
      sigma = blurSigma(reader.f32());
      opaque = reader.flag();
    }
    if (kind == LayerKind.blend) {
      final code = reader.u8();
      plusDarker = code == plusDarkerBlendCode;
      if (!plusDarker) blend = drawBlendModes[code];
    }
  }

  final LayerKind kind;
  double sigma = 0;
  bool opaque = false;
  bool plusDarker = false;
  ui.BlendMode blend = ui.BlendMode.srcOver;

  bool get active => switch (kind) {
    LayerKind.blur => sigma > 0,
    LayerKind.blend => plusDarker || blend != ui.BlendMode.srcOver,
    _ => true,
  };

  void begin(ui.Canvas canvas, ui.Size size, double opacity, ui.Rect area) {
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
    // saveLayer's bounds are a hint. Constrain the actual render pass too.
    canvas
      ..clipRect(area, doAntiAlias: false)
      ..saveLayer(area, paint);
  }
}
