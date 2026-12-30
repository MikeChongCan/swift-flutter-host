import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'text.dart';

/// Mirrors the clipped contents into the available safe area before drawing
/// the unfiltered original. The result is visual only.
class BackgroundExtension {
  BackgroundExtension.read(WireReader reader)
    : top = reader.f32(), left = reader.f32(), bottom = reader.f32(), right = reader.f32();

  final double top, left, bottom, right;

  bool get hasCopies => top > 0 || left > 0 || bottom > 0 || right > 0;

  bool paint(ui.Canvas canvas, ui.Size size, double scale, void Function(ui.Canvas) contents) {
    if (!hasCopies || size.isEmpty) return true;
    if (!size.isFinite || size.width * scale > 4096 || size.height * scale > 4096) return false;
    final width = (size.width * scale).ceil(), height = (size.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final local = ui.Canvas(recorder)..scale(width / size.width, height / size.height);
    final bounds = ui.Offset.zero & size;
    local.clipRect(bounds);
    contents(local);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    final matrix = Float64List(16)
      ..[0] = size.width / width
      ..[5] = size.height / height
      ..[10] = 1
      ..[15] = 1;
    final mirrored = ui.ImageShader(image, ui.TileMode.mirror, ui.TileMode.mirror, matrix);
    final paint = ui.Paint()
      ..shader = mirrored
      ..imageFilter = ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8, tileMode: ui.TileMode.mirror)
      ..filterQuality = ui.FilterQuality.low;
    final outer = ui.Rect.fromLTRB(-left, -top, size.width + right, size.height + bottom);
    canvas.save();
    canvas.clipPath(ui.Path()..fillType = ui.PathFillType.evenOdd..addRect(outer)..addRect(bounds));
    canvas.drawRect(outer, paint);
    canvas.restore();
    mirrored.dispose();
    image.dispose();
    return true;
  }
}

/// The part of a scroll viewport lying under stationary controls. The mask
/// makes the soft style a progressive transition into the unfiltered content.
class ScrollEdgeEffects {
  ScrollEdgeEffects.read(WireReader reader) : color = ui.Color(reader.u32()),
    _bands = List.generate(4, (_) => (hard: reader.u8() == 1, width: reader.f32()));

  final ui.Color color;
  final List<({bool hard, double width})> _bands;

  void paint(ui.Canvas canvas, ui.Size size, ui.Offset offset, ui.Size scrollable, void Function(ui.Canvas) contents) {
    final viewport = ui.Offset.zero & size;
    for (final (edge, band) in _bands.indexed) {
      if (band.width <= 0) continue;
      final vertical = edge.isEven;
      final length = math.min(band.width, vertical ? size.height : size.width);
      if (length <= 0) continue;
      final distance = switch (edge) {
        0 => offset.dy,
        1 => offset.dx,
        2 => scrollable.height - offset.dy,
        _ => scrollable.width - offset.dx,
      };
      final progress = (distance / length).clamp(0.0, 1.0);
      if (progress <= 0) continue;
      final (outer, inner, box) = switch (edge) {
        0 => (ui.Offset.zero, ui.Offset(0, length), ui.Rect.fromLTWH(0, 0, size.width, length)),
        1 => (ui.Offset.zero, ui.Offset(length, 0), ui.Rect.fromLTWH(0, 0, length, size.height)),
        2 => (ui.Offset(0, size.height), ui.Offset(0, size.height - length), ui.Rect.fromLTWH(0, size.height - length, size.width, length)),
        _ => (ui.Offset(size.width, 0), ui.Offset(size.width - length, 0), ui.Rect.fromLTWH(size.width - length, 0, length, size.height)),
      };
      final sigma = band.hard ? 5.0 : 8.0;
      final sample = box.inflate(sigma * 3).intersect(viewport);
      canvas.saveLayer(sample, ui.Paint());
      canvas.save();
      canvas.clipRect(sample);
      canvas.saveLayer(sample, ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp));
      contents(canvas);
      canvas.restore();
      canvas.restore();
      final tint = ui.Paint()..color = color.withValues(alpha: band.hard ? .83 : .57);
      canvas.drawRect(box, tint);
      canvas.saveLayer(sample, ui.Paint()..blendMode = ui.BlendMode.dstIn);
      final mask = ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, progress);
      if (!band.hard) {
        mask.shader = ui.Gradient.linear(outer, inner, [const ui.Color(0xff000000), const ui.Color(0x00000000)]);
      }
      canvas.drawRect(box, mask);
      canvas.restore();
      canvas.restore();
    }
  }
}
