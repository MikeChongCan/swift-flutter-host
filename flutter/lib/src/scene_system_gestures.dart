part of 'scene.dart';

extension SceneSystemGestures on Scene {
  /// The wire uses Swift's Edge.Set bits after resolving the layout direction.
  static const _left = 2, _right = 8, _vertical = 1 | 4;

  bool get hasSystemGestureRequests => _systemGestureNodes.isNotEmpty;
  bool get hasVerticalSystemGestureRequests => _systemGestureNodes.any((node) => node._systemGestureEdges & _vertical != 0);
  bool get hasBackGestureRequests => _systemGestureNodes.any((node) => node._systemGestureEdges & (_left | _right) != 0);

  /// Returned rectangles are inside the view, scene clips and Android's side
  /// strips, in physical pixels relative to the Flutter view.
  List<ui.Rect> systemGestureExclusionRects({
    required ui.Size viewport,
    required ui.FlutterView view,
    required Matrix4 toWindow,
    required List<ui.Path> enclosingClips,
    required void Function(String) report,
  }) {
    final size = view.physicalSize;
    final insets = view.systemGestureInsets;
    final left = ui.Rect.fromLTRB(0, 0, insets.left, size.height);
    final right = ui.Rect.fromLTRB(size.width - insets.right, 0, size.width, size.height);
    if (left.isEmpty && right.isEmpty) return const [];

    final scale = Matrix4.diagonal3Values(view.devicePixelRatio, view.devicePixelRatio, 1);
    final toPixels = scale.clone()..multiply(toWindow);
    ui.Path transformed(ui.Path path, Matrix4 transform) {
      final bounds = path.getBounds(), matrix = transform.storage;
      // A projective plane can cross infinity between two finite corners.
      // Such an outline cannot be bounded by an Android rectangle.
      final weights = [for (final x in [bounds.left, bounds.right])
        for (final y in [bounds.top, bounds.bottom]) matrix[3] * x + matrix[7] * y + matrix[15]];
      if (!bounds.isFinite || weights.any((w) => !w.isFinite || w == 0 || w.isNegative != weights.first.isNegative) ||
          !MatrixUtils.transformRect(transform, bounds).isFinite) {
        report('defersSystemGestures: a view or clip has a non-finite projection');
        return ui.Path();
      }
      return path.transform(matrix);
    }
    ui.Path rectPath(ui.Rect rect) => ui.Path()..addRect(rect);
    ui.Path intersect(ui.Path a, ui.Path b) => ui.Path.combine(ui.PathOperation.intersect, a, b);
    var windowClip = transformed(rectPath(ui.Offset.zero & viewport), toPixels);
    for (final clip in enclosingClips) {
      windowClip = intersect(windowClip, transformed(clip, scale));
    }

    final result = <ui.Rect>{};
    for (final node in _systemGestureNodes) {
      final onLeft = node._systemGestureEdges & _left != 0 && !left.isEmpty;
      final onRight = node._systemGestureEdges & _right != 0 && !right.isEmpty;
      if ((!onLeft && !onRight) || !node.isTouchable || node.frame.isEmpty || isCoveredByModal(node)) continue;

      final toView = toPixels.clone()..multiply(node.toScene);
      var area = transformed(rectPath(ui.Offset.zero & node.frame.size), toView);
      final bounds = area.getBounds();
      if ((!onLeft || !bounds.overlaps(left)) && (!onRight || !bounds.overlaps(right))) continue;

      // A raster alpha mask has no geometric outline with which to bound the
      // exclusion. Leave that region available to Android.
      bool masked = node.hasMaskAncestor;
      area = intersect(area, windowClip);
      void clipTo(SceneNode ancestor) {
        final clip = ancestor._childClip;
        final hit = ancestor.hitPath;
        if (ancestor.layer?.kind == LayerKind.mask) masked = true;
        if (clip == null && hit == null) return;
        final transform = toPixels.clone()..multiply(ancestor.toScene);
        if (clip != null) area = intersect(area, transformed(clip, transform));
        if (hit != null) area = intersect(area, transformed(hit, transform));
      }
      for (var ancestor = node.parent; ancestor != null && !area.getBounds().isEmpty; ancestor = ancestor.parent) {
        clipTo(ancestor);
      }
      // The wrapped view may put its own clip, hit shape or opacity just
      // inside the modifier. Follow only that single chain of wrappers.
      for (var inner = node; inner.children.length == 1 && !area.getBounds().isEmpty;) {
        inner = inner.children.single;
        clipTo(inner);
        if (!inner.isTouchable) area = ui.Path();
        if (inner.kind == NodeKind.scroll || inner.kind == NodeKind.sheet) break;
      }
      if (masked) {
        if (!area.getBounds().isEmpty) report('defersSystemGestures: a raster mask cannot define an Android exclusion region');
        continue;
      }

      if (onLeft) _inscribedGestureRects(intersect(area, rectPath(left)), result);
      if (onRight) _inscribedGestureRects(intersect(area, rectPath(right)), result);
    }
    return result.toList();
  }
}

/// Split only the part crossing a shape boundary. Android accepts rectangles,
/// so keep whole-pixel rectangles completely inside the intersection. A depth
/// cap bounds the work for arbitrary clips on a moving view.
void _inscribedGestureRects(ui.Path area, Set<ui.Rect> output) {
  void subdivide(ui.Path shape, int remaining) {
    final bounds = shape.getBounds();
    if (!bounds.isFinite || bounds.isEmpty) return;
    final inside = ui.Rect.fromLTRB(bounds.left.ceilToDouble(), bounds.top.ceilToDouble(),
      bounds.right.floorToDouble(), bounds.bottom.floorToDouble());
    if (inside.isEmpty) return;
    final tile = ui.Path()..addRect(inside);
    if (ui.Path.combine(ui.PathOperation.difference, tile, shape).getBounds().isEmpty) {
      output.add(inside);
      return;
    }
    if (remaining == 0 || (inside.width <= 1 && inside.height <= 1)) return;
    final x = inside.center.dx.floorToDouble(), y = inside.center.dy.floorToDouble();
    final parts = inside.width >= inside.height
        ? [ui.Rect.fromLTRB(inside.left, inside.top, x, inside.bottom), ui.Rect.fromLTRB(x, inside.top, inside.right, inside.bottom)]
        : [ui.Rect.fromLTRB(inside.left, inside.top, inside.right, y), ui.Rect.fromLTRB(inside.left, y, inside.right, inside.bottom)];
    for (final part in parts) {
      if (!part.isEmpty) subdivide(ui.Path.combine(ui.PathOperation.intersect, shape, ui.Path()..addRect(part)), remaining - 1);
    }
  }

  subdivide(area, 8);
}
