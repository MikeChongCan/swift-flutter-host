part of 'scene.dart';

extension _PaintGeometry on SceneNode {
  bool get singleDraw => switch (kind) {
    NodeKind.color => true,
    NodeKind.shape => !innerShadow && shape!.isSingleDraw,
    NodeKind.image => image!.caps == EdgeInsets.zero,
    _ => false,
  };

  bool get plainLeaf => singleDraw && children.isEmpty && shadow == null && layer == null &&
      shaderEffects.isEmpty && _clip == null && transferRoles & 4 == 0;

  ui.Offset get paintPosition => frame.topLeft + ui.Offset(offsetX, offsetY);

  ui.Rect drawingClip(ui.Size size) {
    final padding = textRendererPadding ?? EdgeInsets.zero;
    return ui.Rect.fromLTRB(-padding.left, -padding.top, size.width + padding.right, size.height + padding.bottom);
  }
}

// A mask's color has no effect on the result. A single opaque fill supplies
// geometry alone. Keep its identity and placement for cached backdrop inputs.
typedef _MaskClip = ({ui.Rect rect, WireShape? shape, bool group});

extension _SceneBounds on Scene {
  _MaskClip? _maskClip(SceneNode node, SceneNode mask, ui.Offset? origin, double opacity) {
    if (mask.children.length != 1 || mask.totalOpacity != 1 || mask.isTransformed ||
        mask.transferRoles & 4 != 0 || mask.shadow != null || mask.shaderEffects.isNotEmpty) return null;
    final child = mask.children.first;
    if (!child.plainLeaf || child.isTransformed || child.totalOpacity != 1) return null;
    final shape = child.shape;
    if (child.kind == NodeKind.shape) {
      if (!shape!.antialiased || shape.stroke != null || shape.fill?.solidColor?.a != 1) return null;
    } else if (child.kind != NodeKind.color || child.color!.a != 1) {
      return null;
    }
    // Filters need pixels beyond the edge. Embedded widgets can split the
    // picture. Both cases continue to composite the completed destination.
    for (final content in node.children) {
      if (content != mask && !content.plainLeaf) return null;
    }
    final position = mask.paintPosition + child.paintPosition;
    final (delta, size) = origin == null ? (ui.Offset.zero, child.frame.size) : _snap(origin + position, child.frame.size);
    // Antialias overlapping fills together or the lower one bleeds through.
    final grouped = node.children.length > 2 && (shape != null || origin == null || opacity < 1);
    return (rect: (position + delta) & size, shape: shape, group: grouped);
  }

  // Geometry is local to the drawing operation. In particular, SwiftUI frames
  // propose a size, they do not clip the resulting path or its children.
  ui.Rect _leafBounds(SceneNode node, ui.Size size) {
    final box = ui.Offset.zero & size;
    if (node.drawing case final drawing?) return drawing.paintBounds(size, pixelRatio, node.drawingClip(size));
    if (node.shape case final shape?) return shape.paintBounds(size);
    if (node.text case final text?) {
      final glyphs = node.painting!.paintBounds(pixelRatio);
      if (node._digits == null && node._textSelection == null) return glyphs;
      return box.inflate(text.font.size).expandToInclude(glyphs);
    }
    if (node.symbol case final symbol?) {
      return box.inflate(math.max(size.shortestSide / 2, symbol.size));
    }
    if (node.kind == NodeKind.unsupported) return box.expandToInclude(const ui.Rect.fromLTWH(0, 0, 204, 20));
    return box;
  }

  // A null extent is unknown, a zero extent is known to be empty. Only visit
  // descendants when an effect actually needs an offscreen target.
  ui.Rect? _childBounds(SceneNode child, ui.Offset? origin) {
    final position = child.paintPosition;
    final local = _localBounds(child, child.isTransformed || origin == null ? null : origin + position);
    return child.isTransformed ? transformBounds(local, child.toParent.storage) : local?.shift(position);
  }

  ui.Rect? _childrenBounds(SceneNode node, ui.Offset? origin) {
    ui.Rect? result = ui.Rect.zero;
    for (final child in node.children) {
      final ink = _childBounds(child, origin);
      if (child.isMaskSource) {
        // dstIn leaves only the intersection, including any overflow.
        return ink == null ? result : result?.intersect(ink) ?? ink;
      }
      if (ink == null) {
        result = null;
      } else if (!ink.isEmpty && result != null) {
        result = result.isEmpty ? ink : result.expandToInclude(ink);
      }
    }
    return result;
  }

  ui.Rect? _localBounds(SceneNode node, ui.Offset? origin) {
    final (shift, size) = _paintPlacement(node, origin);
    final box = shift & size;
    final scroll = node.scrollOffset;
    final copies = node.backgroundExtension;
    ui.Rect? ink;
    if (copies != null) {
      ink = ui.Rect.fromLTRB(-copies.left, -copies.top, size.width + copies.right, size.height + copies.bottom).shift(shift);
    } else if (node.scroll?.clips == true) {
      ink = box;
    } else {
      ink = _childrenBounds(node, origin == null ? null : origin - scroll)?.shift(-scroll);
      void add(ui.Rect rect) {
        if (ink != null && !rect.isEmpty) ink = ink!.isEmpty ? rect : ink!.expandToInclude(rect);
      }
      if (node.drawsItself) add(_leafBounds(node, size).shift(shift));
      if (node.scroll != null || node.kind == NodeKind.texture || node.kind == NodeKind.textField) add(box);
      if (node.glass case final glass?) add(glass.path.inSize(glass.pathSize, size).path.getBounds().shift(shift));
      if (node._clip case final clip?) {
        final bounds = clip.inSize(node.frame.size, size).path.getBounds().shift(shift);
        ink = ink?.intersect(bounds) ?? bounds;
      }
      if (node.children.any((child) => child.gesture?.isMoving == true)) {
        add(box.inflate(14));
      }
    }
    if (node.shadow case final shadow? when !node.innerShadow && shadow.color.a > 0 && ink?.isEmpty == false) {
      ink = ink!.expandToInclude(ink!.shift(shadow.offset).inflate(3 * shadow.radius));
    }
    if (node.layer case final layer? when layer.sigma > 0 && ink?.isEmpty != true) {
      ink = layer.opaque ? box : ink?.inflate(3 * layer.sigma);
    }
    for (final effect in node.shaderEffects) {
      final area = effect.area(size).shift(shift);
      ink = ink?.expandToInclude(area) ?? area;
    }
    return ink;
  }

  (ui.Offset, ui.Size) _paintPlacement(SceneNode node, ui.Offset? origin) {
    if (origin != null && (node.drawsItself || node._clip != null || node.backgroundExtension != null || node.kind == NodeKind.scroll)) {
      return _snap(origin, node.frame.size);
    }
    return (ui.Offset.zero, node.frame.size);
  }
}
