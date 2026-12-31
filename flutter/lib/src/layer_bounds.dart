import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/widgets.dart' show Matrix4;

// Null means the output has no finite geometry bound, for example a color
// matrix that changes transparent black. The active canvas clip supplies it.
ui.Rect? transformBounds(ui.Rect? bounds, Float64List? matrix) {
  if (bounds == null || !bounds.isFinite) return null;
  if (matrix == null || bounds.isEmpty) return bounds;
  if (matrix[3] != 0 || matrix[7] != 0 || matrix[15] != 1) {
    final w = [
      for (final x in [bounds.left, bounds.right])
        for (final y in [bounds.top, bounds.bottom]) matrix[3] * x + matrix[7] * y + matrix[15],
    ];
    // A corner-only projection misses an edge that passes through infinity.
    if (w.any((value) => !value.isFinite || value <= 0)) return null;
  }
  final projected = MatrixUtils.transformRect(Matrix4.fromFloat64List(matrix), bounds);
  return projected.isFinite ? projected : null;
}

// Convert a destination pixel back through an affine canvas transform. The
// hard clip needs enough room for antialiasing even when the canvas shrinks.
double _rasterPadding(ui.Canvas canvas) {
  final matrix = canvas.getTransform();
  if (matrix[3] != 0 || matrix[7] != 0 || matrix[15] != 1) return 1;
  final a = matrix[0], b = matrix[1], c = matrix[4], d = matrix[5];
  final padding = math.max(c.abs() + d.abs(), a.abs() + b.abs()) / (a * d - b * c).abs();
  return padding.isFinite ? padding : 1;
}

ui.Rect layerArea(ui.Canvas canvas, ui.Size size, ui.Rect? bounds) {
  if (bounds != null && bounds.isFinite && bounds.isEmpty) return ui.Rect.zero;
  final clip = canvas.getLocalClipBounds();
  if (bounds == null || !bounds.isFinite) return clip.isFinite ? clip : ui.Offset.zero & size;
  final padded = bounds.inflate(_rasterPadding(canvas));
  final visible = clip.isFinite ? padded.intersect(clip) : padded;
  return visible.isEmpty ? ui.Rect.zero : visible;
}

void paintLayer(ui.Canvas canvas, ui.Rect area, ui.Paint paint, void Function() source) {
  if (area.isEmpty) return;
  canvas
    ..save()
    ..clipRect(area, doAntiAlias: false)
    ..saveLayer(area, paint);
  source();
  canvas..restore()..restore();
}
