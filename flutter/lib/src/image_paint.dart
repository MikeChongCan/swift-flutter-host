import 'dart:ui' as ui;

import 'image.dart';
import 'text.dart';

/// The image is owned by the node's catalog reference or the scene's encoded cache.
/// A cropped repeat cell is owned by this paint and reused until the source changes.
class WireImagePaint {
  WireImagePaint.read(WireReader reader, this._report, {
    required ShownImage? Function(String) asset, required ui.Image? Function(int) encoded,
    required void Function(String) usesAsset, void Function(int)? usesEncoded,
  }) {
    if (reader.flag()) {
      final id = reader.i32(), backingScale = reader.f32();
      usesEncoded?.call(id);
      _source = () => (encoded(id), backingScale);
    } else {
      final name = reader.string();
      usesAsset(name);
      _source = () {
        final shown = asset(name);
        if (shown == null) _report('ImagePaint: catalog image $name is unavailable');
        return (shown?.image, shown?.scale ?? 1);
      };
    }
    _unitRect = ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());
    _scale = reader.f32();
    opacity = reader.f32().clamp(0.0, 1.0);
  }

  final void Function(String) _report;
  late final (ui.Image?, double) Function() _source;
  late final ui.Rect _unitRect;
  late final double _scale, opacity;
  ui.Image? _previous, _crop;
  ui.Image? get image => _source().$1;
  ui.Image? get retainedCrop => _crop;

  bool applyTo(ui.Paint paint, ui.Offset origin, double opacity) {
    final (image, backingScale) = _source();
    if (image == null) return false;
    final bounds = ui.Offset.zero & ui.Size(image.width.toDouble(), image.height.toDouble());
    final source = ui.Rect.fromLTRB(_unitRect.left * image.width, _unitRect.top * image.height,
        _unitRect.right * image.width, _unitRect.bottom * image.height).intersect(bounds);
    final scale = _scale / backingScale;
    if (source.isEmpty || !source.isFinite || !scale.isFinite || scale <= 0 || !origin.isFinite) {
      _report('ImagePaint: invalid source rectangle or tile scale');
      return false;
    }
    if (!identical(image, _previous)) {
      dispose();
      if (source != bounds) {
        if (source.width.ceil() > 4096 || source.height.ceil() > 4096) {
          _report('ImagePaint: cropped tile exceeds 4,096 pixels per side');
          return false;
        }
        try {
          _crop = cropImageRegion(image, source, quality: ui.FilterQuality.none);
        } on Object {
          _report('ImagePaint: could not render the cropped tile');
          return false;
        }
      }
      _previous = image;
    }
    final cell = _crop ?? image;
    try {
      paint.shader = repeatingImageShader(cell, origin, scale * source.width / cell.width, scale * source.height / cell.height);
    } on Object {
      _report('ImagePaint: could not create a repeating tile');
      return false;
    }
    paint
      ..color = ui.Color.fromRGBO(0, 0, 0, this.opacity * opacity)
      ..filterQuality = ui.FilterQuality.low;
    return true;
  }

  void dispose() {
    _crop?.dispose();
    _crop = null;
    _previous = null;
  }
}
