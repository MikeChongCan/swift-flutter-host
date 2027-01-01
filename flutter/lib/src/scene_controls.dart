part of 'scene.dart';

// This cache has no page pixels. It describes stationary, independent
// controls and the nodes whose changes could invalidate that conclusion.
class _FixedControls {
  _FixedControls(this.surfaces, this.dependencies, this.ratio);

  final Map<int, GlassSurface> surfaces;
  final Set<int> dependencies;
  final double ratio;
}

extension _ControlPlacement on Scene {
  Map<int, GlassSurface> _placeControls() {
    if (_sheets.isNotEmpty || _movingRows.isNotEmpty || _plusDarkerNodes.isNotEmpty ||
        heldButton.value != null || localDrag.value != null) return _composeGlass();
    final retained = _fixedControls;
    if (retained != null && retained.ratio == pixelRatio && retained.surfaces.length == _glassNodes.length) {
      return retained.surfaces;
    }

    _fixedControls = null;
    final surfaces = _composeGlass();
    if (surfaces.isEmpty || surfaces.length != _glassNodes.length) return surfaces;

    // Track each path up to the root, including ancestors that set clips
    // and sibling order. A scroll view below a control can change freely.
    bool stable(SceneNode n) => n.scroll == null && !n.isTransformed && n.layer == null && n.shadow == null &&
        n.shaderEffects.isEmpty && n.backgroundExtension == null && !n._needsClipMask &&
        n.gesture == null && n.transferRoles == 0 && n.field == null && n.kind != NodeKind.texture &&
        n._digits == null && n.text?.isSelectable != true && !_symbolFrames.containsKey(n.id);
    final branches = <int>{};
    for (final node in _glassNodes) {
      if (node.glass!.container != 0 || node.glass!.reduceTransparency) return surfaces;
      for (SceneNode? n = node; n != null && branches.add(n.id); n = n.parent) {
        if (!stable(n) || n.totalOpacity != 1 || n.drawsItself) return surfaces;
      }
    }

    // In paint order, only the ink between the first and last control
    // can make their inputs differ. Check whole subtrees, since a label
    // or shadow can extend outside the bounds of its button.
    final dependencies = {...branches};
    bool watch(SceneNode n) => dependencies.add(n.id) && stable(n) && n.children.every(watch);
    final ink = <ui.Rect>[];
    var remaining = surfaces.length;
    bool independent(SceneNode n) {
      if (remaining == 0) return true;
      if (!branches.contains(n.id)) {
        if (remaining == surfaces.length) return true;
        if (!watch(n)) return false;
        final origin = n.position;
        final bounds = _localBounds(n, origin);
        if (bounds == null || !bounds.isFinite) return false;
        if (!bounds.isEmpty) ink.add(bounds.shift(origin));
        return true;
      }
      if (surfaces[n.id] case final surface?) {
        if (ink.any(surface.sampleBounds.overlaps)) return false;
        ink.add(surface.bounds);
        remaining--;
      }
      return n.children.every(independent);
    }

    if (independent(root) && remaining == 0) {
      _fixedControls = _FixedControls(surfaces, dependencies, pixelRatio);
    }
    return surfaces;
  }

  // Keep the real Flutter scrollbar in its own layer if it cannot affect
  // any sample. Enclose both possible sides of the track. The thumb spans
  // at most the visible fraction or its minimum length, plus the margins.
  bool _indicatorMissesControls(SceneNode node) {
    final scroll = node.scroll!;
    if (!scroll.isVertical || scroll.isHorizontal || scroll.canRefresh || scroll.isRefreshing ||
        !scroll.showsVerticalIndicator || node.hasMaskAncestor || node.visibleOpacity != 1) return false;
    for (SceneNode? n = node; n != null; n = n.parent) {
      if (n.isTransformed) return false;
    }
    final h = node.frame.height, content = scroll.extent.height;
    final top = scroll.indicatorInsets.top, bottom = scroll.indicatorInsets.bottom;
    if (!content.isFinite || content <= h || top < 0 || bottom < 0 || top + bottom >= h) return false;
    final track = h - top - bottom;
    final fraction = (node.scrollOffset.dy / (content - h)).clamp(0.0, 1.0);
    final y = top + fraction * track;
    final limit = math.max(ScrollContent.minThumbLength, track * h / content) + 2 * ScrollContent.thumbMargin;
    final ink = ui.Rect.fromLTRB(0, y - limit, node.frame.width, y + limit).shift(node.position).inflate(2);
    return !_glassFrame.values.any((s) => s.sampleBounds.overlaps(ink));
  }
}
